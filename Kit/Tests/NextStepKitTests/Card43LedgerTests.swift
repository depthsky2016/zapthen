import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

// 0.42.0 卡 43「全模块收口」：全开总账。
// 作者 把 0.31～0.42 这批功能全部打开时，要的是一个安静、一致、不卡的 Zapthen：菜单顺序对、首页不挤、开会时一起闭嘴、不乱联网、CPU 低。
// 这里把所有插件全部加载、所有规则全部打开，在同一个世界里逐条断言（设计 `docs/research/2026-10-30-0.34至0.41系统设计.md` 第四节的验收表）。
// 联网一律是假传输，时间一律是假时钟，不碰真实设备、真实通知和真实剪贴板。

// MARK: - 总世界

@MainActor
final class LedgerWorld {
    static let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Shanghai")!; return c }()
    /// 2026-11-03 周二 10:30（A 股开市、不是节假日）
    static func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: mi))! }

    final class Box: @unchecked Sendable {
        var mic = false, mirror = false, fullscreen = false, focus = false
    }
    final class VisualRecorder: RestVisualPresenting {
        var presented: [VisualRequest] = []
        func present(_ request: VisualRequest, respond: @escaping (VisualOutcome, Bool) -> Void) { presented.append(request) }
        func startRest(seconds: Int, scrim: Bool, respond: @escaping (VisualOutcome, Bool) -> Void) { presented.append(VisualRequest(id: "rest", kinds: [], glow: false, scrim: scrim, card: true, seconds: seconds)) }
        func showGlowHint(accept: @escaping () -> Void) {}
        func dismissAll() {}
    }
    struct Source: AgendaSource {
        var list: [AgendaEvent]
        func events(from: Date, to: Date) -> [AgendaEvent] { list.filter { $0.end > from && $0.start < to } }
    }
    struct CountingFetcher: ToolsFetching {
        let counter: LockedCounter
        let hosts: LockedHosts
        func data(from url: URL) async throws -> Data { counter.bump(); hosts.add(url.host ?? ""); throw URLError(.notConnectedToInternet) }
    }
    final class LockedHosts: @unchecked Sendable {
        private let lock = NSLock(); private var list: [String] = []
        func add(_ h: String) { lock.lock(); list.append(h); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return list }
    }

    var loaded: Set<ToolPlugin>
    let clock: FakeClock
    let driver = ManualDriver()
    var sched: TickScheduler!
    let commands = CommandTable()
    let providers = PanelProviderRegistry()
    var readouts: ReadoutCenter!
    var menus: MenuSectionRegistry!
    var hooks: PluginHooks!
    var perms: OptionalPermissions!
    var overlay: OverlayHost!
    let box = Box()
    var bus: SystemSignalBus!
    let gate = NotificationGate()
    var center: ReminderCenter!
    var agenda: CalendarAgendaService!
    var countdown: CountdownCenter!
    var service: QuoteService!
    var quotes: QuoteModule!
    var system: SystemModule!
    var daily: DailyModule!
    var manager: WebSiteManager!
    var shortcuts: ShortcutCenter!
    let fake = FakeSystem()
    let quoteTransport = FixtureTransport()
    let iconTransport = IconTransport()
    let dataCounter = LockedCounter()
    let dataHosts = LockedHosts()
    var toolsData: ToolsDataService!
    let visuals = VisualRecorder()
    var posted: [OutgoingNotification] = []
    let dir: URL
    var meetingTitle = "示例产品评审"
    var messages: [String] = []

    init(loaded: Set<ToolPlugin> = Set(ToolPlugin.allCases), auth: AuthState = .granted, withMeeting: Bool = true, watchlist: Int = 0, sites: Int = 0) async {
        self.loaded = loaded
        clock = FakeClock(Self.date(2026, 11, 3, 10, 30))
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("card43-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ud = { UserDefaults(suiteName: "card43.\(UUID().uuidString)")! }
        let ld: () -> Set<ToolPlugin> = { [unowned self] in self.loaded }
        sched = TickScheduler(driver: driver, plugins: ld, now: { [unowned self] in clock.now })
        readouts = ReadoutCenter(plugins: ld)
        menus = MenuSectionRegistry(plugins: ld)
        hooks = PluginHooks(plugins: ld, center: NotificationCenter(), scheduler: { [unowned self] in sched })
        let backend = FakeAuthBackend()
        backend.status = [.calendarRead: auth, .notifications: .granted, .automation: .granted, .bluetooth: .granted]
        perms = OptionalPermissions(defaults: ud(), backend: backend)
        perms.track = { _ in }
        overlay = OverlayHost(store: OverlayFrameStore(defaults: ud()), presenter: .offscreen, screens: { [OverlayScreen(id: 0, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))] }, mouse: { .zero }, reduceMotion: { true })
        await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in
            var left = 2
            perms.refresh([.calendarRead, .notifications]) { _, _ in left -= 1; if left == 0 { k.resume() } }
        }

        // 提醒中心 + 总线
        var r = SignalReaders(); r.ownPID = 1
        let b = box
        r.micInUse = { b.mic }; r.mirrored = { b.mirror }; r.frontFullscreen = { b.fullscreen }; r.focusOn = { b.focus }
        bus = SystemSignalBus(readers: r)
        center = ReminderCenter(store: HealthStore(directory: dir.appendingPathComponent("health", isDirectory: true)), now: { [unowned self] in clock.now }, calendar: Self.cal, bus: bus, gate: gate)
        center.isHealthLoaded = { [unowned self] in self.loaded.contains(.health) }
        center.isTimerLoaded = { [unowned self] in self.loaded.contains(.timer) }
        center.loadedPlugins = ld
        center.isWorkday = { _ in true }
        center.track = { _ in }
        center.visuals = visuals
        gate.poster = { [unowned self] in posted.append($0) }
        gate.state = { [unowned self] in center.disturbState() }
        center.modify { $0.quietEnabled = false; $0.autoPause.focus = true; $0.autoPause.calendarBusy = true }
        center.refresh()

        // 日程与倒数日
        let events = withMeeting ? [AgendaEvent(id: "m", title: meetingTitle, start: Self.date(2026, 11, 3, 11, 0), end: Self.date(2026, 11, 3, 12, 0), hasOtherAttendees: true, linkSources: ["https://vc.feishu.cn/j/123"])] : []
        agenda = CalendarAgendaService(source: Source(list: events), now: { [unowned self] in clock.now })
        agenda.isAuthorized = { auth == .granted }
        agenda.refresh()
        countdown = CountdownCenter(store: UserListStore<CountdownItem>(name: "countdown", directory: dir.appendingPathComponent("cd", isDirectory: true)), defaults: ud())
        countdown.now = { [unowned self] in clock.now }; countdown.calendar = { Self.cal }; countdown.holidays = { HolidayTable.bundled }; countdown.language = { "zh-Hans" }
        countdown.add(name: "示例旅行", date: Self.date(2026, 11, 20), yearly: false)

        // 数据：汇率与节假日（假抓取器，数出请求次数和主机）
        toolsData = ToolsDataService(directory: nil, fetcher: CountingFetcher(counter: dataCounter, hosts: dataHosts))

        ScheduleModule.install(center: center, agenda: agenda, countdown: countdown, commands: commands, providers: providers, readouts: readouts, menus: menus,
                               scheduler: sched, hooks: hooks, permissions: perms, overlay: overlay)

        // 行情
        let qs = QuoteSettings(defaults: ud(), region: { "CN" })
        service = QuoteService(client: DataSourceClient(transport: quoteTransport), directory: dir.appendingPathComponent("q", isDirectory: true), settings: qs, now: { [unowned self] in clock.now })
        quotes = QuoteModule(service: service, registry: providers, commands: commands, menus: menus, scheduler: sched, hooks: hooks, readouts: readouts)
        quotes.track = { _ in }
        quotes.install(message: { _ in }, openPanel: { _ in })
        let sample = ["sh600519", "sz000001", "sh600036", "sh601318", "sz000858"]
        for code in sample.prefix(watchlist) { service.add(QuoteRef(market: .cn, code: code)) }

        // 系统包
        let sset = SystemSettings(defaults: ud())
        sset.finderHintShown = true
        system = SystemModule(settings: sset, hub: SystemMeterHub(), runner: SpeedTestRunner(now: { [unowned self] in clock.now }), commands: commands, registry: providers, menus: menus, scheduler: sched,
                              hooks: hooks, readouts: readouts, permissions: perms, dots: StatusDotCenter(), bus: bus, plugins: ld, defaults: ud())
        system.message = { [unowned self] in messages.append($0) }
        system.track = { _ in }
        system.now = { [unowned self] in clock.now }
        system.timeZone = { Self.cal.timeZone }
        system.language = { "zh-Hans" }
        fake.devices = Dev.all; fake.defaultOut = 1; fake.defaultIn = 2; fake.muteSupported[2] = false
        system.install(port: fake, meters: fake)

        // 每日一点
        let dset = DailySettings(defaults: ud())
        daily = DailyModule(settings: dset, commands: commands, registry: providers, readouts: readouts, hooks: hooks, plugins: ld, storeDirectory: dir.appendingPathComponent("daily", isDirectory: true), rng: DailySeededRNG(seed: 7))
        daily.now = { [unowned self] in clock.now }
        daily.language = { "zh-Hans" }
        daily.calendar = Self.cal
        daily.track = { _ in }
        daily.install()

        // 文本 / 取色 / 钉住
        TextToolsModule.install(registry: TextTransformRegistry(), providers: providers, commands: commands)
        ColorToolModule.install(commands: commands, providers: providers)
        PinModule.install(commands: commands)

        // 网站面板
        let sd = ud()
        shortcuts = ShortcutCenter(defaults: sd, plugins: ld, pinned: { [] }, system: { [] })
        manager = WebSiteManager(directory: dir.appendingPathComponent("web", isDirectory: true), pinned: PinnedEntryStore(defaults: sd), shortcuts: ShortcutStore(defaults: sd), frames: OverlayFrameStore(defaults: sd),
                                 overlay: { [unowned self] in self.overlay }, client: DataSourceClient(transport: iconTransport))
        manager.track = { _ in }
        WebPanelModule.install(manager: manager, commands: commands, providers: providers, hooks: hooks, scheduler: sched, overlay: overlay, permissions: perms, gate: gate, shortcuts: shortcuts)
        manager.pool = WebSessionPool(isShown: { [unowned self] in overlay.isShown("web." + $0) }, makeSession: { WebSession(site: $0, initialURL: URL(string: "about:blank")) })
        if sites > 0 { hooks.start(); for i in 0..<sites { _ = try? manager.add(name: "示例站点\(i)", urlText: "https://example\(i).test", mobile: true, from: .custom).get() } }

        // 菜单：健康一节 + 命令表一节（和 AppDelegate.registerMenuSections 一样）
        menus.register(HealthMenuSection.make(state: { [unowned self] in HealthMenuSection.State(snapshot: center.snapshot, manuallyPaused: center.isManuallyPaused, now: clock.now, calendar: Self.cal) },
                                              commands: commands, openSettings: {}))
        menus.register(commands.menuSection(plugins: ld))
        Self.keep.append(self)
    }

    /// 模块里有静态单例和异步任务会在测试结束后还回调到这个世界：整个测试进程里不释放
    static var keep: [LedgerWorld] = []

    /// 把假时钟推到 target：每次底层定时器到点就醒一次
    func advance(by seconds: TimeInterval) {
        let target = clock.now.addingTimeInterval(seconds)
        while let at = driver.armed, at <= target {
            clock.now = max(clock.now, at)
            driver.fireNow()
        }
        clock.now = target
    }

    /// 把这批功能都打到「最满」：喝水 / 久坐 / 护眼 / 下班 / 午休 / 会前提醒 / 倒数日全开，自选 5 只进下拉，读数全进下拉
    func turnEverythingOn() {
        for k in ReminderKind.allCases { center.setRuleEnabled(k, true) }
        system.settings.setInMenu("net", true); system.settings.setInMenu("cpu", true); system.settings.setInMenu("memory", true)
        system.settings.setInMenu("worldclock", true); system.settings.setInMenu("progress", true)
        center.refresh()
    }

    var allLoaded: Set<ToolPlugin> { Set(ToolPlugin.allCases) }
}

// MARK: - 1. 菜单栏下拉

@MainActor
final class Card43MenuLedgerTests: XCTestCase {
    func testMenuOrderAndLineCapsWhenEverythingIsOn() async {
        let w = await LedgerWorld(watchlist: 5)
        w.turnEverythingOn()
        // 每节自己的原始行数（上限前）：用来写进卡里的总账
        var raw: [String: Int] = [:]
        for s in w.menus.registeredIDs { raw[s] = 0 }
        let resolved = w.menus.resolve()
        let ids = resolved.map(\.id)
        // 顺序：读数节（下一场会 → 价格 → 读数 → 时间）→ 健康节 → 系统开关节
        let slotOrder = resolved.map(\.slot.rawValue)
        XCTAssertEqual(slotOrder, slotOrder.sorted(), "读数节 → 健康节 → 系统开关节")
        XCTAssertEqual(ids.first, "meeting", "下一场会排在最前")
        if let m = ids.firstIndex(of: "meeting"), let p = ids.firstIndex(of: "prices") { XCTAssertLessThan(m, p) }
        if let p = ids.firstIndex(of: "prices"), let h = ids.firstIndex(of: "health") { XCTAssertLessThan(p, h) }
        if let h = ids.firstIndex(of: "health"), let s = ids.firstIndex(of: "system-switches") { XCTAssertLessThan(h, s) }
        // 每节行数在上限内；合计 ≤ 12
        let total = resolved.map(\.lines.count).reduce(0, +)
        XCTAssertLessThanOrEqual(total, MenuSectionRegistry.totalLineBudget, "新增行合计 ≤ 12")
        for s in resolved { XCTAssertLessThanOrEqual(s.lines.count, s.id == "prices" ? 5 : MenuSectionRegistry.defaultMaxLines + (s.id == "system-switches" ? 2 : 0), s.id) }
        // 全开时一节都不被整节挤掉（0.42.0 的裁剪规则：每节先保留第一行）
        for want in ["meeting", "prices", "health", "system-switches"] { XCTAssertTrue(ids.contains(want), "全开时 \(want) 不能被整节挤掉：\(ids)") }
        print("【总账-菜单】节:行 =", resolved.map { "\($0.id):\($0.lines.count)" }.joined(separator: " "), "合计", total)
    }

    func testRawDemandIsWhatTheCardSays() async {
        let w = await LedgerWorld(watchlist: 5)
        w.turnEverythingOn()
        var sum = 0
        var table: [String] = []
        for s in w.menusSnapshotRaw() { sum += s.count; table.append("\(s.id)=\(s.count)") }
        print("【总账-菜单-原始行数】", table.joined(separator: " "), "合计", sum)
        XCTAssertGreaterThan(sum, MenuSectionRegistry.totalLineBudget, "全开的原始需求超过 12 行：必须靠裁剪规则兜住")
    }

    func testNotLoadedPluginsLeaveNoSectionAtAll() async {
        let w = await LedgerWorld(loaded: [], watchlist: 0)
        XCTAssertTrue(w.menus.resolve().isEmpty, "一个插件都没加载：菜单里没有任何新增节")
    }

    func testTrimKeepsFirstLineOfEverySectionThenFillsFromTop() {
        // 0.42.0 裁剪规则的边界：读数节再多也不挤掉健康节、系统开关节
        let r = MenuSectionRegistry(plugins: { [] })
        func sec(_ id: String, _ slot: MenuSlot, _ n: Int, order: Int = 0, max: Int = 5) -> MenuSection {
            MenuSection(id: id, slot: slot, order: order, maxLines: max, lines: { (0..<n).map { MenuLine.info("\(id)-\($0)") } })
        }
        r.register(sec("meeting", .readout, 2)); r.register(sec("prices", .readout, 5, order: 10)); r.register(sec("meters", .readout, 3, order: 20)); r.register(sec("time", .readout, 2, order: 30))
        r.register(sec("health", .health, 3)); r.register(sec("switch", .system, 5))
        let out = r.resolve()
        XCTAssertEqual(out.map(\.id), ["meeting", "prices", "meters", "time", "health", "switch"])
        // 6 节先各 1 行，剩 6 行从上往下补：meeting +1、prices +4、meters +1
        XCTAssertEqual(out.map(\.lines.count), [2, 5, 2, 1, 1, 1])
        XCTAssertEqual(out.map(\.lines.count).reduce(0, +), 12)
        // 没超 12 行时和以前完全一样
        let r2 = MenuSectionRegistry(plugins: { [] })
        r2.register(sec("a", .readout, 2)); r2.register(sec("b", .health, 3)); r2.register(sec("c", .system, 4))
        XCTAssertEqual(r2.resolve().map(\.lines.count), [2, 3, 4], "合计 9 行没超 12：每节原样")
        // 节数比 12 还多：从上往下每节 1 行，多出来的节不出
        let r3 = MenuSectionRegistry(plugins: { [] })
        for i in 0..<15 { r3.register(sec("s\(i)", .readout, 2, order: i)) }
        XCTAssertEqual(r3.resolve().count, 12)
    }
}

extension LedgerWorld {
    /// 每节的原始行数（只按每节自己的上限截断，不做 12 行的合计裁剪）
    func menusSnapshotRaw() -> [(id: String, count: Int)] {
        var out: [(String, Int)] = []
        for id in menus.registeredIDs {
            if let s = menus.rawLines(id) { out.append((id, s)) }
        }
        return out
    }
}

// MARK: - 2. 「今天」一行

@MainActor
final class Card43TodayLedgerTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    /// 行内可用宽度的近似：面板 640 − 列表两侧 6 − 行内边距 24 − 图标块 28 − 图标与文字 12 − 文字与右侧 8
    static let chrome: CGFloat = PanelMetrics.homeWidth - 2 * ZSpace.inset - 24 - 28 - 12 - 8

    func width(_ s: String, size: CGFloat = ZSize.row, weight: NSFont.Weight = .regular) -> CGFloat {
        NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)]).size().width
    }

    func testAtMostThreeSegmentsInPriorityOrderAndNeutralSeparator() async {
        let w = await LedgerWorld()
        w.turnEverythingOn()
        w.center.recordCup(); w.center.recordCup(); w.center.recordCup()
        w.system.settings.setInMenu("progress", true)
        let line = ScheduleModule.todayLine(center: w.center, readouts: w.readouts, agenda: w.agenda, now: w.clock.now)
        let text = line?.text ?? ""
        let segs = text.components(separatedBy: TodayLine.separator)
        XCTAssertLessThanOrEqual(segs.count, 3, text)
        XCTAssertEqual(segs.count, 3, "下一场会 → 健康 → 倒数日；时间进度、今天的日子排在后面被挤掉：\(text)")
        XCTAssertTrue(segs[0].hasPrefix("下一场"), "第一段是下一场会：\(segs[0])")
        XCTAssertTrue(segs[1].hasPrefix("今天 3 / 8 杯"), "第二段是健康：\(segs[1])")
        XCTAssertFalse(text.contains("|"), "段间不画竖线：像开发者界面")
        XCTAssertEqual(TodayLine.separator.unicodeScalars.map(\.value), [0x2003, 0x2003], "两个全角空格宽的留白")
        XCTAssertEqual(TodayLine.symbol, "calendar", "中性的日历图标，不再借用健康的水滴")
        // 首页那一行的图标（0.45.0 起按内容取：喝水水滴、久坐、护眼，不再是日历）
        var inputs = EntryInputs(); inputs.healthLine = line
        let home = EntryModel(inputs, now: w.clock.now)
        XCTAssertEqual(home.lines.first?.symbol, line?.glyph)
    }

    func testEightLanguagesLongestLineStaysInsideThePanel() async {
        let w = await LedgerWorld()
        w.turnEverythingOn()
        w.center.recordCup(); w.center.recordCup(); w.center.recordCup()
        w.countdown.language = { Localizer.effectiveLanguage }
        var report: [String] = []
        for lang in ["zh-Hans", "zh-Hant", "en", "ja", "ko", "de", "fr", "es"] {
            Localizer.languageOverride = lang
            w.center.refresh()
            let line = ScheduleModule.todayLine(center: w.center, readouts: w.readouts, agenda: w.agenda, now: w.clock.now)
            let text = line?.text ?? ""
            let segs = text.components(separatedBy: TodayLine.separator)
            let full = width(text)
            let firstTwo = width(segs.prefix(2).joined(separator: TodayLine.separator))
            let action = line?.hasWater == true ? L("记一杯水") : L("暂停提醒 1 小时")
            let trailing = width(action, size: ZSize.meta, weight: .medium) + ZSpace.s2 + 22
            report.append("\(lang): 全行 \(Int(full)) 前两段 \(Int(firstTwo)) 可用 \(Int(Self.chrome)) 选中时可用 \(Int(Self.chrome - trailing))")
            XCTAssertLessThanOrEqual(segs.count, 3, lang)
            // 单行 + 省略号（HomeLineView: lineLimit(1) + truncationMode(.tail)）：不换行、不撑宽面板。没选中时前两段（最高优先级的）必须完整放下；
            // 选中时右侧多出动作名，法 / 德 / 西语的最长写法会把第二段的尾巴截成省略号，第三段（倒数日）本来就是最先被省的
            XCTAssertLessThanOrEqual(firstTwo, Self.chrome, "\(lang)：没选中时下一场会和健康两段也放不下 \(text)")
            if lang == "zh-Hans" || lang == "zh-Hant" || lang == "en" || lang == "ja" || lang == "ko" {
                XCTAssertLessThanOrEqual(firstTwo, Self.chrome - trailing, "\(lang)：选中时前两段放不下 \(text)")
            }
        }
        print("【总账-今天一行-8语宽度(pt)】\n" + report.joined(separator: "\n"))
    }
}

// MARK: - 3. 打扰一致性

@MainActor
final class Card43DisturbLedgerTests: XCTestCase {
    enum Situation: String, CaseIterable { case meeting, projecting, fullscreen, focus }

    func set(_ w: LedgerWorld, _ s: Situation?) {
        w.box.mic = s == .meeting; w.box.mirror = s == .projecting; w.box.fullscreen = s == .fullscreen; w.box.focus = s == .focus
        w.bus.poll(now: w.clock.now, settings: w.center.settings.autoPause)
    }

    func notice(_ w: LedgerWorld, kind: ReminderKind) -> OutgoingNotification {
        let spec = ReminderKindRegistry.shared.spec(kind)!
        let t = spec.notice(NudgeDetail(minutes: 20, done: 1, goal: 8, text: "示例", flag: true))
        return OutgoingNotification(id: "ledger." + kind.rawValue, title: t.title, body: t.body, categoryID: spec.category.rawValue, disturb: spec.disturb)
    }

    func testClassTableMatchesTheDesign() {
        let reg = ReminderKindRegistry.shared
        for k in ["water", "sit", "eye", "offwork", "lunch"] { XCTAssertEqual(reg.spec(forID: k)?.disturb, .ambient, "环境类：\(k)") }
        for k in ["meeting", "countdown"] { XCTAssertEqual(reg.spec(forID: k)?.disturb, .userSet, "用户设定类：\(k)") }
        XCTAssertEqual(reg.categorySpec(.later)?.disturb, .userSet, "稍后提醒是用户设定类")
        // 计时器到点：App 层源码里写的是 .userAction
        let timer = try? String(contentsOf: Self.zapthenRoot.appendingPathComponent("App/TimerController.swift"), encoding: .utf8)
        XCTAssertTrue(timer?.contains("disturb: .userAction") == true, "计时器到点：用户刚动手的")
        let web = try? String(contentsOf: Self.zapthenRoot.appendingPathComponent("Kit/Sources/NextStepKit/Web/WebPanelModule.swift"), encoding: .utf8)
        XCTAssertTrue(web?.contains("disturb: .userAction") == true, "下载完成：用户刚动手的")
        let quote = try? String(contentsOf: Self.zapthenRoot.appendingPathComponent("Kit/Sources/NextStepKit/Quotes/QuoteModule.swift"), encoding: .utf8)
        XCTAssertTrue(quote?.contains("disturb: .userSet") == true, "到价：用户设定类")
    }

    static var zapthenRoot: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() }

    func testAmbientSourcesAreSilentInEveryQuietSituation() async {
        let w = await LedgerWorld()
        for s in Situation.allCases {
            set(w, s)
            XCTAssertTrue(w.center.disturbState().meeting, s.rawValue)
            for k in ["water", "sit", "eye", "offwork", "lunch"] {
                let d = w.gate.send(notice(w, kind: ReminderKind(id: k)))
                XCTAssertEqual(d.verdict, .suppress, "\(s) × \(k)")
                XCTAssertFalse(d.allowGlow || d.allowScrim || d.allowSound, "\(s) × \(k)")
            }
        }
        XCTAssertTrue(w.posted.isEmpty, "环境类：一条都没出")
        set(w, nil)
        w.clock.advance(120)          // 过了 60 秒恢复期
        set(w, nil)
        XCTAssertEqual(w.gate.send(notice(w, kind: .water)).verdict, .show, "对照：信号都消失（并过了 60 秒恢复期）后，环境类正常出")
    }

    func testRealTicksWaterAndSitStayQuietInMeetingAndSpeakWithoutOne() async {
        for s in [nil] + Situation.allCases.map({ Optional($0) }) {
            let w = await LedgerWorld()
            w.center.setRuleEnabled(.water, true); w.center.setRuleEnabled(.sit, true); w.center.setRuleEnabled(.eye, true)
            set(w, s)
            for _ in 0..<(8 * 60 * 4) { w.clock.advance(15); if let s { set(w, s) }; w.center.tick() }          // 8 小时每 15 秒一拍
            let ambient = w.posted.filter { $0.disturb == .ambient }
            if s == nil { XCTAssertFalse(ambient.isEmpty, "对照：没有任何开会类信号时，喝水 / 久坐 / 护眼正常出") }
            else {
                XCTAssertTrue(ambient.isEmpty, "\(s!.rawValue)：环境类提醒一条都不出，过后不补发（出了 \(ambient.map(\.id))）")
                XCTAssertTrue(w.visuals.presented.isEmpty, "\(s!.rawValue)：也没有柔光 / 遮罩 / 小卡")
                XCTAssertTrue(w.posted.allSatisfy { $0.quiet }, "\(s!.rawValue)：剩下的（会前提醒等用户设定类）只出安静通知")
            }
        }
    }

    func testUserSetSourcesGoOutQuietlyAndNeverWithGlowScrimOrSound() async {
        let w = await LedgerWorld()
        for s in Situation.allCases {
            set(w, s)
            for k in ["meeting", "countdown"] {
                let d = w.gate.send(notice(w, kind: ReminderKind(id: k)))
                XCTAssertEqual(d.verdict, .quiet, "\(s) × \(k)")
                XCTAssertFalse(d.allowGlow || d.allowScrim || d.allowSound, "\(s) × \(k)")
            }
        }
        XCTAssertEqual(w.posted.count, Situation.allCases.count * 2); XCTAssertTrue(w.posted.allSatisfy(\.quiet))
        // 稍后提醒（真实路径：建一条、到点、过门）
        for s in Situation.allCases {
            let w2 = await LedgerWorld()
            set(w2, s)
            _ = w2.center.createLater(text: "示例事项", due: w2.clock.now.addingTimeInterval(30))
            w2.clock.advance(60); set(w2, s); w2.center.tick()
            XCTAssertEqual(w2.posted.count, 1, "稍后提醒 × \(s)")
            XCTAssertEqual(w2.posted.first?.quiet, true, "稍后提醒 × \(s)：只出安静通知")
        }
        // 到价（真实路径：QuoteModule.fireAlert 走全 App 唯一的门）
        let shared = NotificationGate.shared
        let (oldState, oldPoster) = (shared.state, shared.poster)
        defer { shared.state = oldState; shared.poster = oldPoster }
        var out: [OutgoingNotification] = []
        shared.poster = { out.append($0) }
        for s in Situation.allCases {
            let w3 = await LedgerWorld()
            set(w3, s)
            shared.state = { w3.center.disturbState() }
            let ref = QuoteRef(market: .cn, code: "sh600519")
            w3.quotes.fireAlert(AlertRule(ref: ref, level: 100, direction: "up"), Quote(ref: ref, name: "示例", price: 101, source: "t"))
        }
        XCTAssertEqual(out.count, Situation.allCases.count, "到价：四种状态下照出")
        XCTAssertTrue(out.allSatisfy { $0.quiet && !$0.sound }, "到价：只出安静通知")
    }

    func testUserActionSourcesStayAsTheyAre() async {
        let w = await LedgerWorld()
        for s in Situation.allCases {
            set(w, s)
            let d = w.gate.send(OutgoingNotification(id: "zapthen.timer.x", title: "时间到", body: "", sound: false, disturb: .userAction))
            XCTAssertEqual(d.verdict, .show, "计时器 × \(s)")
            WebPanelModule.downloadFinished(URL(fileURLWithPath: "/tmp/示例.zip"), permissions: w.perms, gate: w.gate)
        }
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(w.posted.filter { $0.id.hasPrefix("zapthen.timer") }.count, 4)
        XCTAssertEqual(w.posted.filter { $0.id.hasPrefix("web.download") }.count, 4, "下载完成 × 四种状态照旧")
        XCTAssertTrue(w.posted.allSatisfy { !$0.quiet })
    }
}

// MARK: - 4. 零联网与调度总账

@MainActor
final class Card43NetworkAndSchedulerLedgerTests: XCTestCase {
    var savedOverride: Set<ToolPlugin>?
    override func setUp() { savedOverride = ToolPluginStore.testOverride }
    override func tearDown() { ToolPluginStore.testOverride = savedOverride }

    /// 和 App 层 `startToolsData` 一样接标准订阅与「马上看一眼」
    func wireStandard(_ w: LedgerWorld) {
        StandardTicks.install(on: w.sched, reminders: w.center, plugins: { [unowned w] in w.loaded },
                              hooks: .init(timerActive: { false }, timerTick: {}, keepAwakeActive: { false }, keepAwakeTick: {}, reminderTick: { [unowned w] in w.center.tick() },
                                           refreshData: { [unowned w] in _ = w.toolsData.refreshIfDue(now: w.clock.now, enabled: w.loaded) }))
        w.hooks.start()
        _ = w.toolsData.refreshIfDue(now: w.clock.now, enabled: w.loaded)           // 启动时那一次
    }

    func totalRequests(_ w: LedgerWorld) -> Int { w.dataCounter.value + w.quoteTransport.requests.count + w.iconTransport.count }

    func testNothingLoadedMeansZeroRequestsAndZeroWakeupsForTenMinutes() async throws {
        ToolPluginStore.testOverride = []
        let w = await LedgerWorld(loaded: [])
        wireStandard(w)
        w.advance(by: 600)
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(totalRequests(w), 0, "所有插件都没加载：零请求")
        XCTAssertEqual(w.sched.wakeCount, 0, "零唤醒"); XCTAssertEqual(w.sched.armCount, 0); XCTAssertNil(w.driver.armed)
        XCTAssertTrue(w.sched.runCounts.isEmpty)
        XCTAssertTrue(w.posted.isEmpty)
    }

    func testEverythingLoadedButNothingChosenOnlyDailyRatesAndHolidays() async throws {
        ToolPluginStore.testOverride = Set(ToolPlugin.allCases)
        let w = await LedgerWorld(watchlist: 0, sites: 0)           // 没有自选、没有网站；读数没有订阅者（面板与菜单都不可见）
        wireStandard(w)
        try await Task.sleep(nanoseconds: 300_000_000)
        let afterLaunch = totalRequests(w)
        XCTAssertEqual(w.quoteTransport.requests.count, 0, "没有自选：行情零请求（0.42.0 修：加载时不再顺手拉一次币安全量价）")
        XCTAssertEqual(w.iconTransport.count, 0, "没有网站：零图标请求")
        let allowedHosts: Set<String> = ["api.frankfurter.dev", "cdn.jsdelivr.net"]
        XCTAssertTrue(Set(w.dataHosts.all).isSubset(of: allowedHosts), "只许汇率 / 节假日的两个域名：\(Set(w.dataHosts.all))")
        XCTAssertGreaterThan(afterLaunch, 0, "对照：汇率 / 节假日启动时那一次是有的")
        // 之后 10 分钟（假时钟）：不再有任何请求
        w.advance(by: 600)
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(totalRequests(w), afterLaunch, "之后 10 分钟零请求")
        print("【总账-联网】全加载、无自选无网站：启动 \(afterLaunch) 次请求（域名 \(Set(w.dataHosts.all).sorted())，汇率主备各至多 1 次 + 节假日按年），之后 10 分钟 0 次")
        // 每天一次：数据订阅是每小时看一眼，真正拉取要距上次成功 20 小时以上
        XCTAssertEqual(ToolsDataService.interval, 20 * 3600)
    }

    func testSchedulerLedgerWakeupsPerMinuteWithEverythingLoadedAndPanelHidden() async throws {
        ToolPluginStore.testOverride = Set(ToolPlugin.allCases)
        let w = await LedgerWorld(watchlist: 2)
        wireStandard(w)
        let ref = QuoteRef(market: .cn, code: "sh600519")
        XCTAssertNotNil(w.service.addAlert(ref, level: 2000, currentPrice: 1500), "一条到价提醒：面板不可见时只有它在后台轮询")
        XCTAssertTrue(w.service.pollRefs(visible: false).count == 1 && w.service.pollRefs(visible: true).count == 2)
        w.system.toggleMic()                                         // Zapthen 把麦克风静音着（mic.state 订阅有活）
        XCTAssertTrue(MicMutedFlag.shared.value)
        defer { MicMutedFlag.shared.value = false }
        w.sched.poke()
        let before = w.sched.wakeCount
        XCTAssertFalse(w.sched.isVisible)
        w.advance(by: 600)
        let runs = w.sched.runCounts
        let wakes = w.sched.wakeCount - before
        // 理论值（见任务卡，Python 复算）：reminder.tick 每 15 秒、calendar.agenda 每 60 秒、quotes.poll 不可见每 30 秒（开市）、mic.state 每 30 秒
        XCTAssertEqual(runs[StandardTicks.reminderID], 40); XCTAssertEqual(runs[CalendarAgendaService.tickID], 10)
        XCTAssertEqual(runs["quotes.poll"], 20); XCTAssertEqual(runs["mic.state"], 20)
        for quiet in [StandardTicks.timerID, StandardTicks.keepAwakeID, "bar.slow", SystemMeterHub.tickID, WebPanelModule.releaseTickID, RestVisualController.tickID] {
            XCTAssertNil(runs[quiet], "\(quiet) 此刻没有活，零唤醒")
        }
        let theory = 600 / 15 + 600 / 60 + 600 / 30 + 600 / 30
        XCTAssertEqual(theory, 90)
        XCTAssertLessThanOrEqual(wakes, theory, "合并后的唤醒次数不超过各订阅次数之和")
        XCTAssertEqual(wakes, 40, "四个订阅的间隔都是 15 秒的整数倍，同一时刻到点的合并在一次唤醒里：10 分钟只醒 40 次（每分钟 4 次）")
        print("【总账-调度】10 分钟 全加载 面板不可见 自选 2 只 + 麦克风静音着：订阅运行次数", runs.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "), "；底层唤醒", wakes, "次（每分钟", Double(wakes) / 10, "）；理论上限", theory)
    }

    func testNoModuleOpensItsOwnTimer() throws {
        // foundation_guard 规则 9 管着整个 Kit：模块目录里不许出现 Timer.scheduledTimer / Timer( / makeTimerSource
        let root = Card43DisturbLedgerTests.zapthenRoot.appendingPathComponent("Kit/Sources/NextStepKit", isDirectory: true)
        let batch = ["Quotes", "Web", "System", "Daily", "ColorTools", "TextTools", "Schedule", "Health"]
        let rx = try NSRegularExpression(pattern: #"Timer\.scheduledTimer|Timer\(timeInterval|Timer\(fire|DispatchSource\.makeTimerSource|CFRunLoopAddTimer|URLSession\.shared"#)
        for d in batch {
            let dir = root.appendingPathComponent(d)
            for f in (try FileManager.default.contentsOfDirectory(atPath: dir.path)) where f.hasSuffix(".swift") {
                let text = try String(contentsOf: dir.appendingPathComponent(f), encoding: .utf8)
                for line in text.components(separatedBy: "\n") where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                    XCTAssertNil(rx.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)), "\(d)/\(f) 自开定时器或直连网络：\(line)")
                }
            }
        }
    }
}

// MARK: - 5. 麦克风静音：重启后红点接上

@MainActor
final class Card43MicRestoreTests: XCTestCase {
    static func iso() -> UserDefaults { UserDefaults(suiteName: "card43.mic.\(UUID().uuidString)")! }
    func testRelaunchWhileStillMutedRestoresTheDot() async {
        let defaults = Card43MicRestoreTests.iso()
        func launch(_ fake: FakeSystem) -> (SystemModule, TickScheduler, ManualDriver, FakeClock) {
            MicMutedFlag.shared.value = false
            let clock = FakeClock(), driver = ManualDriver()
            let loaded: Set<ToolPlugin> = [.systemSwitch]
            let sched = TickScheduler(driver: driver, plugins: { loaded }, now: { clock.now })
            let hooks = PluginHooks(plugins: { loaded }, center: NotificationCenter(), scheduler: { sched })
            let settings = SystemSettings(defaults: defaults)
            let m = SystemModule(settings: settings, hub: SystemMeterHub(), runner: SpeedTestRunner(now: { clock.now }), commands: CommandTable(), registry: PanelProviderRegistry(), menus: MenuSectionRegistry(plugins: { loaded }),
                                 scheduler: sched, hooks: hooks, readouts: ReadoutCenter(plugins: { loaded }), permissions: OptionalPermissions(defaults: Card43MicRestoreTests.iso(), backend: FakeAuthBackend()), dots: StatusDotCenter(), bus: SystemSignalBus(),
                                 plugins: { loaded }, defaults: defaults)
            m.track = { _ in }; m.message = { _ in }
            m.install(port: fake, meters: fake)
            hooks.start()
            return (m, sched, driver, clock)
        }
        // 第一次启动：静音
        let fake = FakeSystem(); fake.devices = Dev.all; fake.defaultOut = 1; fake.defaultIn = 2; fake.muteSupported[2] = false
        let (m1, _, _, _) = launch(fake)
        m1.toggleMic()
        XCTAssertTrue(MicMutedFlag.shared.value, "静音后红点亮")
        // 退出（不取消静音）：麦克风仍静音；重启
        let (m2, sched2, driver2, clock2) = launch(fake)
        XCTAssertTrue(MicMutedFlag.shared.value, "重启后启动时读到仍静音、且是 Zapthen 静音的：红点恢复")
        XCTAssertNotNil(m2.port)
        XCTAssertTrue(sched2.subscriptionIDs.contains(SystemModule.micStateTickID))
        // 启动那一刻设备清单还没枚举好（读不到）：红点晚一拍由 mic.state 订阅追上，不依赖用户再按一次
        MicMutedFlag.shared.value = false
        sched2.poke()
        let wakesBefore = sched2.wakeCount
        let until = clock2.now.addingTimeInterval(60)
        while let at = driver2.armed, at <= until { clock2.now = max(clock2.now, at); driver2.fireNow() }
        XCTAssertGreaterThan(sched2.wakeCount, wakesBefore)
        XCTAssertTrue(MicMutedFlag.shared.value, "盯一眼之后红点接上")
        // 取消静音后：没有记录，订阅没活，不再唤醒
        m2.toggleMic()
        XCTAssertFalse(MicMutedFlag.shared.value)
        let w = sched2.wakeCount
        let end = clock2.now.addingTimeInterval(600)
        while let at = driver2.armed, at <= end { clock2.now = max(clock2.now, at); driver2.fireNow() }
        XCTAssertEqual(sched2.wakeCount, w, "取消静音后零唤醒")
        MicMutedFlag.shared.value = false
    }

    func testUserWhoNeverMutedHasNoMicTickAtAll() {
        let defaults = Card43MicRestoreTests.iso()
        let fake = FakeSystem(); fake.devices = Dev.all; fake.defaultOut = 1; fake.defaultIn = 2; fake.muteSupported[2] = false
        let engine = MicMuteEngine(port: fake, defaults: defaults)
        XCTAssertFalse(engine.hasRecord())
        XCTAssertTrue(engine.mute()); XCTAssertTrue(engine.hasRecord())
        XCTAssertTrue(engine.unmute()); XCTAssertFalse(engine.hasRecord())
    }
}

// MARK: - 6. 设置搜索覆盖

@MainActor
final class Card43SearchLedgerTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    /// 这一批每个新功能的关键词 → 应该搜到的设置项所属插件（focus）。中文 + 英文各一
    static let table: [(feature: String, keywords: [String], focus: String)] = [
        ("喝水提醒", ["喝水", "water"], "health"),
        ("久坐提醒", ["久坐", "sit"], "health"),
        ("护眼提醒", ["护眼", "eye care"], "health"),
        ("柔光 / 遮罩", ["柔光", "遮罩", "glow"], "health"),
        ("下班 / 午休", ["下班", "午休", "off work"], "health"),
        ("现在休息", ["现在休息", "rest"], "health"),
        ("开会时安静", ["自动暂停", "开会", "meeting"], "health"),
        ("健康统计", ["健康统计", "health"], "health"),
        ("倒数日", ["倒数日", "放假", "countdown"], "countdown"),
        ("下一场会 / 会前提醒", ["下一场会", "会前提醒", "next meeting"], "nextMeeting"),
        ("行情", ["行情", "股票", "quotes", "stocks"], "quotes"),
        ("自选 / 到价提醒", ["自选", "到价提醒", "watchlist", "price alert"], "quotes"),
        ("网站面板", ["网站面板", "网站", "web panel"], "web"),
        ("清除登录数据", ["清除登录数据", "login data"], "web"),
        ("系统开关", ["系统开关", "switches"], "systemSwitch"),
        ("系统读数", ["系统读数"], "systemReadout"),
        ("菜单栏读数", ["菜单栏读数", "menu bar readout"], "menuBarTidy"),
        ("时间进度 / 人生进度", ["时间进度", "人生进度", "life progress"], "timeProgress"),
        ("繁简转换", ["繁简", "繁体", "chinese convert"], "chineseConvert"),
        ("拼音", ["拼音", "pinyin"], "pinyin"),
        ("随机密码", ["密码", "password"], "password"),
        ("取色", ["取色", "color picker"], "colorPick"),
        ("钉在屏幕上", ["钉住", "钉在屏幕上", "pin to screen"], "pinScreen"),
        ("每日一点", ["每日一点", "每日一词", "背单词"], "spark"),
    ]

    func hits(_ q: String) -> [ZapthenSettingsItem] {
        let nq = Pinyin.normalizeQuery(q)
        return ZapthenSettingsIndex.items.filter { it in (NameMatch.best(query: nq, names: [it.title] + it.aliases) ?? 0) >= 70 }
    }

    func testEveryNewFeatureKeywordFindsItsSettings() {
        var missing: [String] = []
        for row in Self.table {
            for k in row.keywords {
                let hs = hits(k)
                if !hs.contains(where: { $0.focus == row.focus }) { missing.append("\(row.feature)「\(k)」→ \(row.focus)（命中 \(hs.map { $0.title }.prefix(4))）") }
            }
        }
        XCTAssertTrue(missing.isEmpty, "搜不到：\n" + missing.joined(separator: "\n"))
        print("【总账-设置搜索】功能 \(Self.table.count) 项，关键词 \(Self.table.reduce(0) { $0 + $1.keywords.count }) 个，全部命中")
    }
}

// MARK: - 7. 命令表覆盖

@MainActor
final class Card43CommandLedgerTests: XCTestCase {
    /// 内部辅助命令（面板口令的承接、设置跳转），不是用户动作：不要求能固定、能绑键
    static let helpers: Set<String> = ["web.mini.open", "system.output.set", "system.input.set", "system.bluetooth.set", "system.bluetooth.allow", "system.authsettings",
                                       WebPanelModule.openExternalID, ScheduleModule.meetingSettingsID, ScheduleModule.countdownManageID,
                                       // 行情结果行上的动作：必须带着某一只的代码才能执行（加入 / 移出自选、置顶、设到价提醒），不是无参数的用户动作
                                       "quotes.add", "quotes.remove", "quotes.top", "quotes.alert",
                                       "system.timesettings", "system.readoutsettings",
                                       // 每日一点结果行上的动作：必须带着那一条的编号
                                       "daily.copy", "daily.save",
                                       // 取色结果卡上的「复制」：带着那个颜色值
                                       ColorToolModule.copyCommandID,
                                       // 文本变换的结果行动作：带着转好的文字执行（生成密码不在此列，它是完整动作）
                                       "text.run.hans", "text.run.hant", "text.run.pinyin.plain", "text.run.pinyin.tone", "text.run.pinyin.initials"]

    func testEveryActionOfTheBatchCanBePinnedAndBound() async {
        let w = await LedgerWorld(sites: 1)
        let ctx = ShortcutContext(plugins: Set(ToolPlugin.allCases), pinned: [], panelEnabled: true, screenshotEnabled: true)
        let cmds = ShortcutRegistry.commands(ctx, table: w.commands)
        let byID = Dictionary(uniqueKeysWithValues: cmds.map { ($0.id, $0) })
        var user: [String] = [], bad: [String] = []
        for spec in w.commands.specs where !Self.helpers.contains(spec.id) {
            user.append(spec.id)
            guard let c = byID[spec.id] else { bad.append("\(spec.id)：不在快捷键 / 固定列表里"); continue }
            if !c.canBind { bad.append("\(spec.id)：不能绑键") }
            if !PinnedFeature.isPinnable(c) { bad.append("\(spec.id)：不能固定到常驻快捷方式") }
        }
        XCTAssertTrue(bad.isEmpty, bad.joined(separator: "\n"))
        // 这一批的每个动作都在表里
        let expected = ["health.restNow", "health.meetingMode", "health.stats", "meeting.join"] + SystemToggleKind.allCases.map(\.commandID)
        for id in expected { XCTAssertTrue(user.contains(id), "\(id) 没登记") }
        XCTAssertTrue(user.contains { $0.hasPrefix("site.") }, "网站：每站一条命令")
        XCTAssertTrue(user.contains { $0.hasPrefix("quotes.") }, "行情命令")
        XCTAssertTrue(user.contains { $0.hasPrefix("text.") || $0.contains("transform") || $0.hasPrefix("color") || $0.hasPrefix("pin") }, "文本 / 取色 / 钉住命令")
        // 例外三条：两个设置跳转，加上网站「用默认浏览器打开」，它们不是动作
        for h in Self.helpers { XCTAssertNotNil(w.commands.spec(h) ?? (h == WebPanelModule.openExternalID ? w.commands.spec(h) : nil), h) }
        print("【总账-命令表】本批用户动作 \(user.count) 条，全部能固定、能绑键；辅助命令 \(Self.helpers.count) 条豁免（设置跳转 / 口令承接）：", user.sorted().joined(separator: " "))
    }

    func testUnloadedPluginsAppearNowhere() async {
        ToolPluginStore.testOverride = []
        defer { ToolPluginStore.testOverride = Set(ToolPlugin.allCases) }
        let w = await LedgerWorld(loaded: [], sites: 0)
        let ctx = ShortcutContext(plugins: [], pinned: [], panelEnabled: true, screenshotEnabled: false)
        let ids = Set(w.commands.specs.map(\.id))
        let shown = Set(ShortcutRegistry.commands(ctx, table: w.commands).map(\.id))
        XCTAssertTrue(ids.intersection(shown).isEmpty, "没加载：快捷键与固定列表里没有这一批的命令 \(ids.intersection(shown))")
        XCTAssertTrue(w.commands.panelEntries(plugins: []).isEmpty, "面板口令里也没有")
        XCTAssertTrue(w.providers.hits(for: "静音", loaded: []).isEmpty && w.providers.hits(for: "btc", loaded: []).isEmpty)
    }
}

// MARK: - 8. 收口修复：行情行 + 出前后图

@MainActor
final class Card43PolishTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    func testWatchlistRowsDropTheRedundantTagButSearchResultsKeepIt() {
        let ref = QuoteRef(market: .cn, code: "sh600519")
        let q = Quote(ref: ref, name: "示例", price: 1500, source: "t")
        let c = QuoteRows.Context(now: LedgerWorld.date(2026, 11, 3, 10, 30), holidays: .bundled, settings: QuoteSettings(defaults: UserDefaults(suiteName: "c43.q.\(UUID().uuidString)")!, region: { "CN" }),
                                  catalog: .shared, usdCNY: nil, zh: true)
        let list = QuoteRows.row(q, inWatch: true, intraday: [], daily: [], tagWatch: false, c)
        let found = QuoteRows.row(q, inWatch: true, intraday: [], daily: [], c)
        XCTAssertFalse(list.detail.contains("已在自选"), "自选列表每一行都在自选，不再逐行标：\(list.detail)")
        XCTAssertTrue(found.detail.contains("已在自选"), "搜索结果里仍标：\(found.detail)")
    }

    func testFooterForProviderRowsIsAboutTheirOwnActions() {
        let ref = QuoteRef(market: .cn, code: "sh600519")
        var row = SearchRow(id: 0, kind: .action, command: .providerAction(id: "quotes.add", payload: "x"), title: "示例", detail: "", symbol: "chart", iconPath: nil, score: 1, digit: 1)
        XCTAssertTrue(row.fromProvider)
        row.actions = [ProviderAction(title: "加入自选", symbol: "star", commandID: "quotes.add", payload: ref.payload)]
        XCTAssertTrue(row.fromProvider)
        let plain = SearchRow(id: 1, kind: .action, command: .healthCup, title: "记一杯水", detail: "", symbol: "drop", iconPath: nil, score: 1, digit: 2)
        XCTAssertFalse(plain.fromProvider, "别的行仍用原来的提示")
    }

    func testRenderTodayLineBeforeAndAfter() async throws {
        let w = await LedgerWorld()
        w.turnEverythingOn()
        w.center.recordCup(); w.center.recordCup(); w.center.recordCup()
        try await withEachLanguage { lang in
            w.center.refresh()
            let line = try XCTUnwrap(ScheduleModule.todayLine(center: w.center, readouts: w.readouts, agenda: w.agenda, now: w.clock.now))
            var inputs = EntryInputs(); inputs.healthLine = line
            let after = try XCTUnwrap(EntryModel(inputs, now: w.clock.now).lines.first)
            // 出之前：竖线分隔 + 水滴图标
            let oldText = line.text.replacingOccurrences(of: TodayLine.separator, with: " | ")
            let before = HomeLine(id: 0, group: after.group, symbol: "drop", appBundleID: nil, title: oldText, meta: nil, thumbPath: nil, actions: after.actions, actionName: after.actionName, digit: nil)
            for dark in [false, true] {
                for (tag, hl) in [("未选中", false), ("选中", true)] {
                    func stage(_ l: HomeLine) -> some View {
                        VStack(spacing: 1) { HomeLineView(line: l, highlighted: hl, expanded: false, iconPath: { _ in nil }) }
                            .padding(ZSpace.inset).frame(width: PanelMetrics.homeWidth - 24).background(ZapthenStyle.pageBackground)
                    }
                    try RenderHarness.capture(stage(before), dark: dark, lang: lang, name: "01-今天一行-前-\(tag)")
                    try RenderHarness.capture(stage(after), dark: dark, lang: lang, name: "01-今天一行-后-\(tag)")
                }
            }
        }
    }

    func testRenderFooterBeforeAndAfter() throws {
        try RenderHarness.eachVariant { lang, dark in
            func bar(_ t: String) -> some View { KeyHintBar(text: t).frame(width: PanelMetrics.homeWidth - 24).background(ZapthenStyle.pageBackground) }
            try RenderHarness.capture(bar(L("↩ 执行 · ⌘↩ 记成笔记 · ⌥↩ 连同刚复制的 · Esc 清空")), dark: dark, lang: lang, name: "02-行情底栏-前")
            try RenderHarness.capture(bar(L("↩ 执行 · → 展开 · Esc 清空")), dark: dark, lang: lang, name: "02-行情底栏-后")
        }
    }

    private func withEachLanguage(_ body: (String) async throws -> Void) async throws {
        defer { Localizer.languageOverride = "zh-Hans" }
        for lang in ["zh-Hans", "en"] { Localizer.languageOverride = lang; try await body(lang) }
    }
}
