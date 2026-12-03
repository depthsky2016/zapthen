import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit
@testable import ItemsCore

/// 0.37.0 卡 37 离屏出图：柔光 + 角落小卡、休息遮罩、「改用柔光？」提示、设置（护眼 / 下班 / 久坐形式 / 倒数日 / 下一场会）、菜单（读数节 + 健康节，前后对比）、
/// 「今天」一行三段（含最长语言）、健康统计 7 天图、倒数日列表与口令结果、下一场会口令结果（含「入会」）、日历授权被拒的灰显。中英 × 深浅，零窗口上屏。
/// 系统菜单、系统通知画不出来：样张是等比近似，图下方有注明。设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。示例会议名、倒数日名只用示例。
@MainActor
final class Card37RenderTests: XCTestCase {
    private let cal = Card37Tests.cal
    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: 9, minute: 0))! }
    private func date(_ d: Int, _ h: Int, _ m: Int = 0, month: Int = 10) -> Date { cal.date(from: DateComponents(year: 2026, month: month, day: d, hour: h, minute: m))! }
    override func setUp() { NewMarkCenter.shared.autoView = false }
    override func tearDown() { Localizer.languageOverride = "zh-Hans"; NewMarkCenter.shared.autoView = true; NewMarkCenter.shared.state = nil }

    private func tempCenter() -> ReminderCenter {
        let c = ReminderCenter(store: HealthStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("c37r-\(UUID().uuidString)")), now: { self.now }, calendar: cal)
        c.isWorkday = { _ in true }
        c.loadedPlugins = { Set(ToolPlugin.allCases) }
        return c
    }

    private func caption(_ v: some View, _ lang: String, _ zh: String, _ en: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            v
            Text(lang == "zh-Hans" ? zh : en).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3)
        }
    }

    private struct MenuMock: View {
        let lines: [(String, Bool)]
        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                    if l.0 == "—" { Rectangle().fill(ZapthenStyle.hairline).frame(height: 1).padding(.vertical, 4) }
                    else {
                        Text(l.0).font(.system(size: 13)).foregroundStyle(l.1 ? ZapthenStyle.text3 : ZapthenStyle.text1)
                            .padding(.horizontal, 12).padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.vertical, 6).frame(width: 300)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.regularMaterial))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(ZapthenStyle.hairline, lineWidth: 0.5))
        }
    }

    // MARK: 世界

    private struct Fake: AgendaSource { var list: [AgendaEvent]; func events(from: Date, to: Date) -> [AgendaEvent] { list } }
    private final class Auth: AuthBackend {
        let s: AuthState; init(_ s: AuthState) { self.s = s }
        func fetchStatus(_ kind: OptionalAuthKind, _ done: @escaping (AuthState) -> Void) { done(s) }
        func request(_ kind: OptionalAuthKind, _ done: @escaping (AuthState) -> Void) { done(s) }
    }
    private final class Null: TickDriver { func arm(at date: Date, fire: @escaping @MainActor () -> Void) {}; func disarm() {} }

    struct World {
        let center: ReminderCenter, agenda: CalendarAgendaService, countdown: CountdownCenter
        let providers = PanelProviderRegistry(), readouts: ReadoutCenter, menus: MenuSectionRegistry, permissions: OptionalPermissions
    }

    private func world(auth: AuthState = .granted, exp: XCTestExpectation? = nil) async -> World {
        let center = tempCenter()
        center.setRuleEnabled(.water, true)
        center.recordCup(); center.recordCup(); center.recordCup()
        let events = [AgendaEvent(id: "m", title: Localizer.effectiveLanguage == "zh-Hans" ? "示例产品评审" : "Example product review", start: date(30, 10, 30), end: date(30, 11, 30), hasOtherAttendees: true,
                                  linkSources: ["https://vc.feishu.cn/j/123456789"])]
        let ag = CalendarAgendaService(source: Fake(list: events), now: { self.now })
        ag.isAuthorized = { auth == .granted }
        ag.refresh()
        let perms = OptionalPermissions(defaults: UserDefaults(suiteName: "c37r.\(UUID().uuidString)")!, backend: Auth(auth))
        let e = expectation(description: "auth")
        perms.refresh([.calendarRead]) { _, _ in e.fulfill() }
        await fulfillment(of: [e], timeout: 2)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("c37r-cd-\(UUID().uuidString)", isDirectory: true)
        let cd = CountdownCenter(store: UserListStore<CountdownItem>(name: "countdown", directory: dir), defaults: UserDefaults(suiteName: "c37r.cd.\(UUID().uuidString)")!)
        cd.now = { self.now }; cd.calendar = { self.cal }; cd.holidays = { HolidayTable.bundled }; cd.language = { Localizer.effectiveLanguage }
        cd.add(name: Localizer.effectiveLanguage == "zh-Hans" ? "示例旅行" : "Example trip", date: date(20, 9, month: 11), yearly: false)
        let w = World(center: center, agenda: ag, countdown: cd, readouts: ReadoutCenter(plugins: { Set(ToolPlugin.allCases) }), menus: MenuSectionRegistry(plugins: { Set(ToolPlugin.allCases) }), permissions: perms)
        ScheduleModule.install(center: center, agenda: ag, countdown: cd, commands: CommandTable(), providers: w.providers, readouts: w.readouts, menus: w.menus,
                               scheduler: TickScheduler(driver: Null(), plugins: { Set(ToolPlugin.allCases) }, now: { self.now }),
                               hooks: PluginHooks(plugins: { Set(ToolPlugin.allCases) }, center: NotificationCenter(), scheduler: { TickScheduler(driver: Null(), plugins: { [] }, now: { self.now }) }),
                               permissions: perms, overlay: OverlayHost(store: OverlayFrameStore(defaults: UserDefaults(suiteName: "c37r.ov.\(UUID().uuidString)")!), presenter: .offscreen, screens: { [OverlayScreen(id: 0, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))] }, mouse: { .zero }, reduceMotion: { true }))
        return w
    }

    private func panel(_ w: World, query: String = "", line: HealthHomeLine? = nil) -> PanelRootView {
        let lang = Localizer.effectiveLanguage
        var inputs = EntryInputs(clipboard: .init(text: lang == "zh-Hans" ? "下周三下午三点和示例公司的产品评审会" : "Product review with Example Co. next Wednesday at 3 pm", changedAt: now.addingTimeInterval(-40)),
                                 clipActions: [.translate, .copy], pinned: [])
        inputs.healthLine = line ?? ScheduleModule.todayLine(center: w.center, readouts: w.readouts, agenda: w.agenda, now: now)
        var src = PanelSearchSources(now: now, toolContext: ToolContext(now: now, timeZone: cal.timeZone, holidays: .bundled, language: lang, enabled: Set(ToolPlugin.allCases)))
        src.calendar = cal; src.providers = w.providers
        src.health = w.center.snapshot
        let home = PanelHomeModel(entry: EntryModel(inputs, now: now), chips: [], sources: src)
        home.scheduler = { _, _ in }
        home.pinService = PinService(store: PinnedEntryStore(defaults: UserDefaults(suiteName: "c37r.pin.\(UUID().uuidString)")!))
        if !query.isEmpty { home.query = query }
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = home.entry; model.home = home; model.mode = .home
        return PanelRootView(model: model)
    }

    private func eachLang(_ body: (String) async throws -> Void) async rethrows {
        defer { Localizer.languageOverride = "zh-Hans" }
        for lang in RenderHarness.languages { Localizer.languageOverride = lang; try await body(lang) }
    }

    // MARK: 屏幕上的形式

    func testRenderGlowCornerCardScrimAndHint() throws {
        RenderHarness.eachVariant { lang, dark in
            let stage = ZStack(alignment: .topTrailing) {
                Card27RenderTests.Desktop(dark: dark).blur(radius: 9)
                GlowEdgesView(level: 1)
                RestCornerCard(title: L("看远处，%lld 秒", 20), seconds: 14, total: 20).padding(.top, 8).padding(.trailing, 4)
            }.frame(width: 760, height: 460).clipped()
            try? RenderHarness.capture(caption(stage, lang, "柔光（四边内缘约 24pt）+ 角落小卡（圆环倒计时，× 跳过）；桌面是示意图", "Glow on the screen edges + corner card (ring countdown, × to skip); desktop is a mock"),
                                       dark: dark, lang: lang, name: "01-柔光与角落小卡")
            try? RenderHarness.overlay(.scrim, content: RestScrimView(title: L("看远处，%lld 秒", 20), detail: L("让眼睛离开屏幕一会儿"), seconds: 14, total: 20), dark: dark, lang: lang, name: "02-休息遮罩", screen: CGSize(width: 760, height: 460))
            try? RenderHarness.onDesktop(GlowHintCard(), dark: dark, lang: lang, name: "03-改用柔光提示", pad: 28)
            try? RenderHarness.onDesktop(RestCornerCard(title: L("休息一下"), seconds: 240, total: 300), dark: dark, lang: lang, name: "03b-现在休息-角落小卡", pad: 28)
        }
    }

    // MARK: 设置

    func testRenderSettingsEyeOffworkSitAndSchedule() async throws {
        try await eachLang { lang in
            let w = await world()
            w.center.setRuleEnabled(.sit, true); w.center.setRuleEnabled(.eye, true); w.center.setRuleEnabled(.offwork, true); w.center.setRuleEnabled(.lunch, true)
            w.center.modify { $0.setRule(HealthSettingsGroups.with($0.rule(.eye)) { $0.forms = [.glow, .scrim] }) }
            w.center.modify { $0.autoPause.calendarBusy = true }
            let g = HealthSettingsGroups(center: w.center)
            let s = w.center.settings
            for dark in [false, true] {
                try RenderHarness.capture(VStack(alignment: .leading, spacing: 0) { g.rule(.eye, s) }.frame(width: 640).padding(.vertical, 12).background(ZapthenStyle.pageBackground), dark: dark, lang: lang, name: "04a-设置-护眼")
                try RenderHarness.capture(VStack(alignment: .leading, spacing: 0) { OffworkGroup(center: w.center) }.frame(width: 640).padding(.vertical, 12).background(ZapthenStyle.pageBackground), dark: dark, lang: lang, name: "04b-设置-下班午休")
                try RenderHarness.capture(VStack(alignment: .leading, spacing: 0) { g.rule(.sit, s) }.frame(width: 640).padding(.vertical, 12).background(ZapthenStyle.pageBackground), dark: dark, lang: lang, name: "04c-设置-久坐-形式")
                try RenderHarness.capture(VStack(alignment: .leading, spacing: 0) { AutoPauseGroups(center: w.center) }.frame(width: 640).padding(.vertical, 12).background(ZapthenStyle.pageBackground), dark: dark, lang: lang, name: "04d-设置-自动暂停-日历有会时")
                try RenderHarness.capture(VStack(alignment: .leading, spacing: 0) { MeetingSettingsGroup(center: w.center, agenda: w.agenda) }.frame(width: 640).padding(.vertical, 12).background(ZapthenStyle.pageBackground), dark: dark, lang: lang, name: "04e-设置-下一场会")
            }
        }
    }

    // MARK: 菜单与「今天」一行

    func testRenderMenuBeforeAndAfter() async throws {
        try await eachLang { lang in
            let w = await world()
            let health = HealthMenuSection.lines(HealthMenuSection.State(snapshot: w.center.snapshot, manuallyPaused: false, now: now, calendar: cal), commands: CommandTable(), openSettings: {}).map(\.title)
            let meeting = w.menus.resolve().first { $0.id == "meeting" }?.lines.map(\.title) ?? []
            XCTAssertEqual(meeting.count, 2)
            let original = [L("随手面板"), L("粘贴列表"), L("新建笔记"), L("小工具")]
            let tail = [(L("小条设置…"), false), ("—", false), (L("设置…"), false)]
            for dark in [false, true] {
                let before = [(original[0], false), (original[1], false), (original[2], false), (original[3], false), ("—", false), (health[0], true), (health[1], false), (health[2], false)] + tail
                let after = [(meeting[0], true), (meeting[1], false), ("—", false), (health[0], true), (health[1], false), (health[2], false), ("—", false), (original[0], false), (original[1], false), (original[2], false), (original[3], false)] + tail
                try RenderHarness.onDesktop(caption(MenuMock(lines: before), lang, "之前（0.36）：健康节在原有菜单项下面。近似图：系统菜单不能离屏渲染", "Before (0.36): health section below the original items. Approximation: menus can’t be rendered offscreen"), dark: dark, lang: lang, name: "05a-菜单-之前", pad: 8)
                try RenderHarness.onDesktop(caption(MenuMock(lines: after), lang, "之后（0.37）：读数节（下一场会）→ 健康节 → 原有菜单项。近似图：系统菜单不能离屏渲染", "After (0.37): readout section (next meeting) → health → original items. Approximation: menus can’t be rendered offscreen"), dark: dark, lang: lang, name: "05b-菜单-读数节与健康节", pad: 8)
            }
        }
    }

    func testRenderTodayLineAndLongestLanguageNoOverflow() async throws {
        try await eachLang { lang in
            let w = await world()
            for dark in [false, true] { try RenderHarness.onDesktop(panel(w), dark: dark, lang: lang, name: "06-今天一行-三段") }
        }
        // 8 种语言：同一份三段内容，面板宽度一致 = 都没有撑出去（超长走省略号）；最长的那种语言单独出图
        var widths: [String: Int] = [:], longest: (String, Int) = ("", 0)
        for lang in ["zh-Hans", "zh-Hant", "en", "ja", "ko", "de", "fr", "es"] {
            Localizer.languageOverride = lang
            let w = await world()
            let line = ScheduleModule.todayLine(center: w.center, readouts: w.readouts, agenda: w.agenda, now: now)
            XCTAssertEqual((line?.text.components(separatedBy: TodayLine.separator).count ?? 0) >= 2, true, lang)
            if (line?.text.count ?? 0) > longest.1 { longest = (lang, line?.text.count ?? 0) }
            let data = try RenderHarness.png(panel(w), dark: false)
            widths[lang] = NSBitmapImageRep(data: data)?.pixelsWide ?? 0
            if lang == "de" || lang == "fr" { _ = try RenderHarness.capture(panel(w), dark: false, lang: "en", name: "06b-今天一行-\(lang)") }
        }
        Localizer.languageOverride = "zh-Hans"
        XCTAssertEqual(Set(widths.values).count, 1, "八种语言面板一样宽，今天一行没有把它撑出去：\(widths)")
        print("今天一行最长的语言：\(longest)")
    }

    // MARK: 统计、倒数日、口令结果

    func testRenderStatsCountdownMeetingAndDenied() async throws {
        try await eachLang { lang in
            let w = await world()
            var days: [String: HealthDay] = [:]
            let sample: [(Int, Int, Int)] = [(0, 6, 4), (1, 8, 5), (2, 4, 3), (3, 7, 6), (4, 0, 0), (5, 5, 4), (6, 3, 2)]
            for (back, cups, rests) in sample {
                let d = cal.date(byAdding: .day, value: -(6 - back), to: cal.startOfDay(for: now))!
                var hd = HealthDay(day: Fmt.ymd(d, cal)); hd.cups = cups; hd.sitDone = rests; days[hd.day] = hd
            }
            let stats = HealthStats.week(days: days, now: now, calendar: cal)
            for dark in [false, true] {
                try RenderHarness.onDesktop(HealthStatsView(stats: stats, calendar: cal).panelSurface().padding(PanelMetrics.shadowInset), dark: dark, lang: lang, name: "07-健康统计-7天")
                try RenderHarness.capture(VStack(alignment: .leading, spacing: 0) { CountdownSettingsGroup(center: w.center, countdown: w.countdown) }.frame(width: 640).padding(.vertical, 12).background(ZapthenStyle.pageBackground), dark: dark, lang: lang, name: "08a-倒数日-列表")
                try RenderHarness.onDesktop(panel(w, query: lang == "zh-Hans" ? "倒数日" : "countdown"), dark: dark, lang: lang, name: "08b-倒数日-口令")
                try RenderHarness.onDesktop(panel(w, query: lang == "zh-Hans" ? "倒数 春节" : "countdown spring festival"), dark: dark, lang: lang, name: "08c-倒数日-倒数春节")
                try RenderHarness.onDesktop(panel(w, query: lang == "zh-Hans" ? "还有多久放假" : "next holiday"), dark: dark, lang: lang, name: "08d-倒数日-还有多久放假")
                try RenderHarness.onDesktop(panel(w, query: lang == "zh-Hans" ? "下一场会" : "next meeting"), dark: dark, lang: lang, name: "09-下一场会-口令结果与入会")
                try RenderHarness.onDesktop(panel(w, query: lang == "zh-Hans" ? "几点下班" : "when do i get off"), dark: dark, lang: lang, name: "09b-几点下班")
                try RenderHarness.onDesktop(panel(w, query: lang == "zh-Hans" ? "休息 10 分钟" : "rest 10"), dark: dark, lang: lang, name: "09c-休息10分钟")
            }
            // 日历授权被拒：灰显，其余照常
            let denied = await world(auth: .denied)
            let lines = denied.menus.resolve().first { $0.id == "meeting" }?.lines.map(\.title) ?? []
            XCTAssertEqual(lines.first, L("下一场会：需要允许读取日历"))
            for dark in [false, true] {
                try RenderHarness.onDesktop(caption(MenuMock(lines: [(lines[0], true), (lines[1], false), ("—", false), (HealthText.line(denied.center.snapshot, paused: false, now: now, calendar: cal), true), (L("暂停提醒 1 小时"), false)]), lang, "没给日历权限：「下一场会」灰显，健康等其余照常。近似图", "Calendar access denied: “Next meeting” is grayed out, everything else works. Approximation"), dark: dark, lang: lang, name: "10a-日历被拒-菜单", pad: 8)
                if let row = denied.permissions.statusRow(.calendarRead, state: .denied) {
                    try RenderHarness.capture(VStack(alignment: .leading, spacing: 0) { SettingsGroup(L("下一场会")) { AuthStatusRowView(row: row) } }.frame(width: 640).padding(.vertical, 12).background(ZapthenStyle.pageBackground), dark: dark, lang: lang, name: "10b-日历被拒-设置状态行")
                }
                try RenderHarness.onDesktop(panel(denied, query: lang == "zh-Hans" ? "下一场会" : "next meeting"), dark: dark, lang: lang, name: "10c-日历被拒-口令")
            }
        }
    }
}
