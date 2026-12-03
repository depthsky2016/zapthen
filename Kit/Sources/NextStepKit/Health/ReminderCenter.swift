import Foundation
import Combine

// 0.31.0（卡 31）：提醒中心。把引擎、本机存储、一次性提醒队列和「发通知」接在一起。
// 所有系统相关的东西（时钟、空闲秒数、发通知、读节假日）都是注入的闭包：App 层只负责每 15 秒调一次 `tick()` 并把通知真正发出去，
// 单测直接换假时钟、假空闲、假通知出口，全程不碰系统通知和真实磁盘。

/// 要发出去的一条通知（文案已按当前语言取好）
public struct ReminderNotice: Equatable, Sendable {
    /// 通知类别。开放的：规则种类在注册表里声明自己的类别，下面五个是内置的
    public struct Category: RawRepresentable, Hashable, Sendable, CaseIterable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let water = Category(rawValue: "zapthen.water"), sit = Category(rawValue: "zapthen.sit"), merged = Category(rawValue: "zapthen.merged")
        public static let later = Category(rawValue: "zapthen.later"), retune = Category(rawValue: "zapthen.retune")
        public static var allCases: [Category] { ReminderKindRegistry.shared.categories }
    }
    public struct Button: Equatable, Sendable { public let id: String; public let title: String }

    public var id: String
    public var category: Category
    public var title: String
    public var body: String
    /// 轻提示音（系统通知提示音）；默认 false = 不出声
    public var sound: Bool
    public var info: [String: String]
    /// 打扰类别：出门前过 `DisturbPolicy`
    public var disturb: DisturbClass
    /// 打扰策略说要改成安静通知（不出声、不亮屏）
    public var quiet: Bool

    public init(id: String, category: Category, title: String, body: String, sound: Bool, info: [String: String], disturb: DisturbClass = .ambient, quiet: Bool = false) {
        self.id = id; self.category = category; self.title = title; self.body = body; self.sound = sound; self.info = info; self.disturb = disturb; self.quiet = quiet
    }

    /// 每类通知上的按钮。点按钮直接记账，不打开任何窗口。按钮和「点了记什么」都在注册表里
    public static func buttons(_ c: Category, retuneMinutes: Int = 0, registry: ReminderKindRegistry = .shared) -> [Button] {
        registry.categorySpec(c)?.items(retuneMinutes).map(\.button) ?? []
    }
}

@MainActor
public final class ReminderCenter: ObservableObject {
    public static let shared: ReminderCenter = {
        // 单测里（XCTest 注入了环境）用临时目录，绝不读写 作者 的真实文件
        let inTest = ToolPluginStore.testOverride != nil
        let store = inTest ? HealthStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-health-shared-\(getpid())", isDirectory: true)) : HealthStore.live()
        return ReminderCenter(store: store, bus: .shared, gate: .shared)
    }()

    @Published public private(set) var settings: HealthSettings
    @Published public private(set) var snapshot = HealthSnapshot()
    @Published public private(set) var pending: [LaterReminder] = []
    /// 通知被系统拒绝了（设置里给一句说明）。App 层写入
    @Published public var notificationsDenied = false

    public let store: HealthStore
    public let engine: ReminderEngine
    public var calendar: Calendar { engine.calendar }
    public var now: () -> Date
    /// 距上次键盘 / 鼠标输入多少秒（只读秒数，不看内容）
    public var idle: () -> TimeInterval = { 0 }
    public var isHealthLoaded: () -> Bool = { ToolPluginStore().isEnabled(.health) }
    public var isTimerLoaded: () -> Bool = { ToolPluginStore().isEnabled(.timer) }
    /// 0.37.0：别的小工具（倒数日、下一场会）加载了没有
    public var loadedPlugins: () -> Set<ToolPlugin> = { ToolPluginStore().enabled }
    /// 0.37.0：屏幕上的形式（柔光、角落小卡、遮罩）由谁来放；单测换成记录器
    public lazy var visuals: RestVisualPresenting = RestVisualController.shared
    /// 0.37.0：会前提醒读到的此刻之后的日程（只含开始时间；标题不在这里）
    public var upcomingEvents: () -> [BeforeEventTrigger.Event] = { [] }
    /// 0.37.0：会前提醒这一次的日程标题与有没有入会链接（只在本机用于通知，不进遥测和日志）
    public var meetingInfo: (Date) -> (title: String, hasLink: Bool)? = { _ in nil }
    /// 0.37.0：倒数日要提醒的日子（只含日期）和当天到日子的名字
    public var countdownDays: () -> [Date] = { [] }
    public var countdownNames: (Date) -> [String] = { _ in [] }
    /// 0.37.0：执行命令表里的命令（通知上的「入会」按钮）；单测换成记录器
    public var runCommand: (String) -> Void = { _ = CommandTable.shared.run(commandID: $0, via: .menu) }

    /// 这个小工具此刻加载了没有（健康、计时器沿用原来可注入的两个闭包）
    public func isLoaded(_ p: ToolPlugin) -> Bool {
        switch p {
        case .health: isHealthLoaded()
        case .timer: isTimerLoaded()
        default: loadedPlugins().contains(p)
        }
    }
    /// 出口。默认走通知出口（打扰策略）；单测直接换成收集器
    public lazy var deliver: (ReminderNotice) -> Void = { [unowned self] n in self.gate.send(OutgoingNotification(n)) }
    /// 第一次打开任一条规则或建第一条一次性提醒时，请求通知权限
    public var requestAuthorization: () -> Void = {}
    public var track: (TelemetryEvent) -> Void = { Telemetry.shared.track($0) }
    public var isWorkday: (Date) -> Bool = { ToolsDataService.shared.holidays.isWorkday($0, calendar: .current) }

    /// 系统信号总线：锁屏 / 睡眠 / 屏保、麦克风、投屏、全屏、显示器休眠断言、会议 App、专注…（读取器由 App 层注入，单测注入假的）
    public let bus: SystemSignalBus
    /// 通知出口：所有通知出门前都过打扰策略
    public let gate: NotificationGate
    public var system: SystemStateSignal { bus.state }
    public let manual = ManualPauseSignal()
    /// 0.54.0：提醒舞台。`stageEnabled` 由 App 接上屏幕后打开；没打开时（单测、离屏）照旧走 `deliver`
    public let stage = NudgeStage()
    public var stageEnabled = false
    public var stageHovering: () -> Bool = { false }
    public var stageSync: () -> Void = {}
    private var pausedTracked = Set<String>()
    /// 0.52.0：已经报过 health_pause、还没报 health_resume 的原因（两个事件一一对应）
    private var pauseReported = Set<String>()
    /// 0.52.0：前一天的汇总已经报到哪一天（存在 health.json 里）
    private var dayReported: String?
    private var lastPersist: Date?
    /// 0.37.0：最近一次响应来自哪种形式（遥测 health_nudge 的 form）
    var lastResponseForm: TelemetryEvent.HealthNudgeForm = .notify

    public init(store: HealthStore, now: @escaping () -> Date = { Date() }, calendar: Calendar = .current,
                bus: SystemSignalBus = SystemSignalBus(), gate: NotificationGate = NotificationGate()) {
        self.store = store
        self.now = now
        self.bus = bus
        self.gate = gate
        let f = store.load()
        var mem: [ReminderKind: RuleMemory] = [:]
        for (k, v) in f.memory { if let kind = ReminderKind(rawValue: k) { mem[kind] = v } }
        // 0.54.0：旧版把没看到的提醒算成躲避，放宽了间隔。一次性还原
        if f.noticeVersion < 1 { for k in mem.keys { mem[k]?.relaxed = false; mem[k]?.asked = false; mem[k]?.dodges = 0 } }
        engine = ReminderEngine(settings: f.settings, memory: mem, days: Dictionary(f.days.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a }), calendar: calendar)
        if let t = f.timing { engine.restoreTiming(t) }      // 0.53.1：重启（升级）后接着计，停机时长由第一次 tick 当离开时长算
        settings = f.settings
        pending = f.later.sorted { $0.due < $1.due }
        manual.until = f.pausedUntil
        dayReported = f.dayReported
        rebuildSignals()
        gate.state = { [weak self] in self?.disturbState() ?? .calm }
        engine.isLoaded = { [weak self] kind in
            guard let self else { return true }
            return self.isLoaded(ReminderKindRegistry.shared.spec(kind)?.plugin ?? .health)
        }
        engine.detailExtras = { [weak self] kind, now in self?.extras(kind, now) ?? ("", false) }
        rebuildTriggers()
        refresh()
    }

    // MARK: 固定钟点、会前、倒数日的触发器

    /// 把设置里的下班 / 午休钟点、会前提前量、倒数日的日子接到引擎的触发器上。已有的触发器只改参数、不重建（会前提醒记着哪些日程提醒过了，重建会重复提醒）
    public func rebuildTriggers() {
        let workday: (Date) -> Bool = { [weak self] d in self?.isWorkday(d) ?? true }
        for kind in [ReminderKind.offwork, .lunch] {
            let r = engine.settings.rule(kind)
            if var t = engine.triggers[kind.rawValue] as? ClockTrigger {
                t.minutes = [r.clockMinute]; t.workdaysOnly = r.workdaysOnly
                engine.triggers[kind.rawValue] = t
            } else {
                engine.triggers[kind.rawValue] = ClockTrigger(minutes: [r.clockMinute], workdaysOnly: r.workdaysOnly, isWorkday: workday)
            }
        }
        let lead = engine.settings.rule(.meeting).intervalMinutes
        if var t = engine.triggers[ReminderKind.meeting.rawValue] as? BeforeEventTrigger {
            t.leadMinutes = lead
            engine.triggers[ReminderKind.meeting.rawValue] = t
        } else {
            engine.triggers[ReminderKind.meeting.rawValue] = BeforeEventTrigger(leadMinutes: lead, events: { [weak self] in self?.upcomingEvents() ?? [] })
        }
        let days = countdownDays()
        if var t = engine.triggers[ReminderKind.countdown.rawValue] as? CountdownDayTrigger {
            t.days = days
            engine.triggers[ReminderKind.countdown.rawValue] = t
        } else {
            engine.triggers[ReminderKind.countdown.rawValue] = CountdownDayTrigger(days: days, atMinute: 9 * 60)
        }
    }

    private func extras(_ kind: ReminderKind, _ now: Date) -> (text: String, flag: Bool) {
        switch kind {
        case .meeting: return meetingInfo(now).map { ($0.title, $0.hasLink) } ?? ("", false)
        case .countdown: return (countdownNames(now).joined(separator: "\u{3001}"), false)
        default: return ("", false)
        }
    }

    private var scheduleSignal: ScheduleSignal {
        let wd = isWorkday
        return ScheduleSignal(settings: engine.settings, isWorkday: { [weak self] d in (self?.isWorkday ?? wd)(d) })
    }

    /// 暂停信号的顺序：系统状态（睡眠 / 锁屏 / 屏保）→ 手动暂停 → 开会类（总线）→ 时段 / 夜间 / 工作日
    private func rebuildSignals() {
        bus.apply(engine.settings.autoPause)
        engine.signals = PauseSignals([system, manual, BusMeetingSignal(bus: bus), scheduleSignal])
    }

    /// 此刻的打扰状态：开会类信号（含 60 秒恢复期）、夜间静默、时段外、非工作日
    public func disturbState(at t: Date? = nil) -> DisturbState {
        let t = t ?? now()
        let sch = scheduleSignal.state(at: t, calendar: calendar)
        return DisturbState(meeting: bus.meetingActive(at: t), quiet: sch.quiet, outsideHours: sch.outsideHours, notWorkday: sch.notWorkday)
    }

    // MARK: 存取

    func persist() {
        var f = HealthFile()
        f.settings = engine.settings
        f.memory = Dictionary(uniqueKeysWithValues: engine.memory.map { ($0.key.rawValue, $0.value) })
        engine.prune(now: now())
        f.days = engine.days.values.sorted { $0.day < $1.day }
        f.later = pending
        f.pausedUntil = manual.until
        f.dayReported = dayReported
        f.timing = engine.exportTiming()
        f.noticeVersion = 1
        store.save(f)
        lastPersist = now()
    }

    /// 0.53.1：退出前落一次盘（计时累计 + 最后一次 tick 的时间），升级重启后接着计
    public func saveOnExit() { persist() }

    public func refresh() {
        settings = engine.settings
        var snap = engine.snapshot(now: now())
        // 0.52.0：暂停是「在看视频或演示」时，补上是哪个 App 在阻止屏幕休眠（只在本机界面用）
        if snap.pausedReason == .displayAssertion, let h = bus.displayHolder {
            snap.pauseHolderName = h.appName
            snap.pauseHolderBundleID = h.bundleID
        }
        snapshot = snap
    }

    /// 0.52.0：「忽略这个 App」——把让提醒一直暂停的那个 App 加进忽略名单，立刻按新名单重算（不等 60 秒恢复期）
    public func ignorePauseHolder() {
        guard let id = snapshot.pauseHolderBundleID, !id.isEmpty else { return }
        modify { s in if !s.autoPause.ignoredAssertionApps.contains(id) { s.autoPause.ignoredAssertionApps.append(id) } }
        bus.forget(.displayAssertion)
        bus.poll(now: now(), settings: engine.settings.autoPause)
        refresh()
    }

    // MARK: 设置

    public func setRuleEnabled(_ kind: ReminderKind, _ on: Bool) {
        let was = engine.settings.rule(kind).enabled
        engine.setEnabled(kind, on)
        if !on { leaveStage([kind], at: now()) }
        rebuildSignals()
        rebuildTriggers()
        if on, !was {
            if (ReminderKindRegistry.shared.spec(kind)?.plugin ?? .health) == .health { track(.healthRuleEnabled(kind: kind)) }
            // 0.54.0：胶囊不需要系统通知权限，健康规则不再为它弹授权框
            if !(stageEnabled && engine.settings.noticeStyle == .pill && isHealthKind(kind)) { requestAuthorization() }
        }
        persist(); refresh()
    }

    /// 改间隔、目标、时段、声音等。传入完整设置，引擎自己判断哪些要作废放宽状态
    public func update(_ s: HealthSettings) {
        var s = s
        for (k, r) in s.rules { s.rules[k] = r.clamped() }
        s.activeStartMinute = min(max(s.activeStartMinute, 0), 24 * 60)
        s.activeEndMinute = min(max(s.activeEndMinute, 0), 24 * 60)
        engine.update(s)
        rebuildSignals()
        rebuildTriggers()
        persist(); refresh()
    }

    public func modify(_ change: (inout HealthSettings) -> Void) {
        var s = engine.settings
        change(&s)
        update(s)
    }

    public func clearHistory() {
        engine.days = [:]
        engine.memory = [:]
        persist(); refresh()
    }

    // MARK: 手动暂停、记一杯

    public func pauseOneHour() {
        manual.until = now().addingTimeInterval(3600)
        trackPause(.manual)
        persist(); refresh()
    }

    public func resume() {
        manual.until = nil
        persist(); refresh()
    }

    public var isManuallyPaused: Bool { (manual.until.map { now() < $0 }) == true }

    public func recordCup() {
        engine.recordCup(now: now())
        track(.healthNudge(kind: .water, action: .done))
        leaveStage([.water], at: now(), outcome: .done)
        persist(); refresh()
    }

    // MARK: tick

    /// 每 15 秒调一次
    public func tick() {
        let t = now()
        var changed = false
        // 信号只在有人用得到的时候读：有开着的规则（所属小工具已加载），或者有等着响的稍后提醒
        let loadedRules = engine.settings.enabledKinds(in: engine.registry).filter { isLoaded(engine.registry.spec($0)?.plugin ?? .health) }
        let anyRule = !loadedRules.isEmpty
        // 信号只有「环境类规则」和「会前提醒」用得着（决定出不出、出不出声）；只有倒数日时一次都不读
        // 倒数日只在「当天」才要知道是不是在开会（决定出不出声），其余的日子一次都不读
        let countdownToday = loadedRules.contains(.countdown) && countdownDays().contains { calendar.isDate($0, inSameDayAs: t) }
        let needSignals = countdownToday || loadedRules.contains { engine.registry.spec($0).map { $0.disturb == .ambient || $0.plugin == .nextMeeting } ?? true }
        if needSignals || (isTimerLoaded() && !pending.isEmpty) { bus.poll(now: t, settings: engine.settings.autoPause) }
        if anyRule {
            let events = engine.tick(now: t, idle: idle())
            if !events.isEmpty { changed = true }
            for e in events { handle(e, at: t) }
        }
        if isTimerLoaded() { changed = fireLater(at: t) || changed }
        reportYesterdayIfNeeded(at: t)
        // 暂停时长的记账每 15 秒都在涨，没有别的事件时每 5 分钟落盘一次，退出重开不丢
        if anyRule, !changed, lastPersist.map({ t.timeIntervalSince($0) >= 300 }) ?? true { changed = true }
        if changed { persist() }
        refresh()
    }

    /// 0.52.0：每天第一次 tick 补报前一天的汇总（health_day）。前一天没有「规则开着」的记账就不报
    func reportYesterdayIfNeeded(at t: Date) {
        let today = engine.dayKey(t)
        guard dayReported != today, isHealthLoaded() else { return }
        dayReported = today
        guard let y = calendar.date(byAdding: .day, value: -1, to: t), let day = engine.days[engine.dayKey(y)], day.watchedSeconds > 0 else { return }
        let rules = engine.settings.enabledKinds(in: engine.registry).filter { isHealthKind($0) }.count
        guard rules > 0 else { return }
        let nudges = day.tallies.filter { ReminderKind(rawValue: $0.key).map(isHealthKind) ?? false }.values.reduce(0) { $0 + $1.nudges }
        let top = day.pauseSecondsByReason.max { ($0.value, $0.key) < ($1.value, $1.key) }.map { PauseReason($0.key) }
        track(.healthDay(enabledRules: rules, nudges: nudges, pausedShare: .init(share: day.pausedSeconds / day.watchedSeconds), pauses: .init(count: day.pauseCount), topReason: top,
                         maxStreak: .init(seconds: day.maxSitStreak)))
        persist()
    }

    func handle(_ e: EngineEvent, at t: Date) {
        switch e {
        case .nudge(let n):
            let health = n.kinds.filter(isHealthKind)
            if !health.isEmpty { track(.healthFired(kinds: health)) }
            present(n, at: t)
        case .retunePrompt(let kind, let minutes):
            let n = ReminderNotice(id: "retune-\(kind.rawValue)-\(Int(t.timeIntervalSince1970))", category: .retune,
                                   title: L("要不要改成每 %lld 分钟？", minutes), body: L("提醒来得有点勤的话，可以放宽一点。"),
                                   sound: false, info: ["kind": kind.rawValue, "minutes": String(minutes)], disturb: .ambient)
            if stageEnabled, engine.settings.noticeStyle == .pill, stage.item == nil {
                stage.enter(StageItem(id: n.id, kinds: [kind], details: [:], notice: n, buttons: ReminderNotice.buttons(.retune, retuneMinutes: minutes)), now: t)
                stageSync()
            } else { deliver(n) }
        case .missed(let kind): if isHealthKind(kind) { track(.healthNudge(kind: kind, action: .missed)) }
        case .naturalRest: track(.healthNudge(kind: .sit, action: .natural))
        case .restedAfterNudge(let kind):
            if isHealthKind(kind) { track(.healthNudge(kind: kind, action: .auto, form: .pill)) }
            leaveStage([kind], at: t, outcome: .auto)
        case .paused(let reason): trackPause(reason)
        case .resumed(let reason, let seconds):
            if pauseReported.remove(reason.rawValue) != nil { track(.healthResume(reason: reason, duration: .init(seconds: seconds))) }
        case .responded(let kind, let action):
            guard isHealthKind(kind) else { break }
            switch action {
            case .done: track(.healthNudge(kind: kind, action: .done, form: lastResponseForm))
            case .snooze: track(.healthNudge(kind: kind, action: .snooze))
            case .skipToday: track(.healthNudge(kind: kind, action: .skipToday))
            case .skip: track(.healthNudge(kind: kind, action: .skip, form: lastResponseForm))
            case .retuneYes, .retuneNo: break
            }
        }
    }

    private func trackPause(_ reason: PauseReason) {
        let key = engine.dayKey(now()) + reason.rawValue
        guard pausedTracked.insert(key).inserted else { return }
        pauseReported.insert(reason.rawValue)
        // 持有者只记类别（已知远程控制软件 / 在忽略名单 / 其他），不记是哪个 App
        let holder: TelemetryEvent.HealthHolder? = reason == .displayAssertion ? bus.displayHolder.map {
            switch PowerAssertionFilter.category($0, ignoring: engine.settings.autoPause.ignoredAssertionApps) {
            case "known_remote": .knownRemote
            case "ignored": .ignored
            default: .other
            }
        } : nil
        track(.healthPause(reason: reason, holder: holder))
    }

    // MARK: 通知文案

    nonisolated public static func notice(for n: Nudge, settings: HealthSettings, registry: ReminderKindRegistry = .shared) -> ReminderNotice {
        let info = ["kinds": n.kinds.map(\.rawValue).joined(separator: ",")]
        let specs = n.kinds.compactMap { registry.spec($0) }
        guard let top = specs.first else { return ReminderNotice(id: n.id, category: .water, title: "", body: "", sound: false, info: info) }
        let topText = top.notice(n.detail(top.kind))
        if n.isMerged {
            let m = registry.mergeSpec(for: n.kinds)
            let disturb: DisturbClass = specs.contains { $0.disturb == .ambient } ? .ambient : top.disturb
            return ReminderNotice(id: n.id, category: m.category, title: topText.title, body: m.body(), sound: settings.softSound, info: info, disturb: disturb)
        }
        let category = top.noticeCategory?(n.detail(top.kind)) ?? top.category
        return ReminderNotice(id: n.id, category: category, title: topText.title, body: topText.body, sound: settings.softSound, info: info, disturb: top.disturb)
    }

    // MARK: 通知上的按钮

    /// App 层收到按钮点击：category 是通知类别，actionID 是 `ReminderNotice.buttons` 里的 id，info 原样带回。返回这次有了结果的规则
    @discardableResult
    public func handleResponse(category: ReminderNotice.Category, actionID: String, info: [String: String]) -> [ReminderKind] {
        let t = now()
        let kinds = (info["kinds"] ?? "").split(separator: ",").compactMap { ReminderKind(rawValue: String($0)) }
        var events: [EngineEvent] = []
        var resolved: [ReminderKind] = []
        let item = ReminderKindRegistry.shared.categorySpec(category)?.items(0).first { $0.button.id == actionID }
        switch item?.action {
        case .checkIn(let result, let only)?:
            let target = only.flatMap { ReminderKind(rawValue: $0) }.map { [$0] } ?? kinds
            let action: NudgeAction = result == .done ? .done : (result == .snooze ? .snooze : .skipToday)
            events = engine.respond(action, kinds: target, now: t)
            resolved = target
        case .checkInAndRun(let commandID)?:
            events = engine.respond(.done, kinds: kinds, now: t)
            resolved = kinds
            runCommand(commandID)
        case .retune(let yes)?:
            guard let kind = info["kind"].flatMap(ReminderKind.init(rawValue:)) else { return [] }
            events = engine.respond(yes ? .retuneYes : .retuneNo, kinds: [kind], now: t)
            resolved = [kind]
        case .laterSnooze?:
            if let text = info["text"] { _ = createLater(text: text, due: t.addingTimeInterval(ReminderEngine.snoozeSeconds), silently: true) }
        case .laterAcknowledge?, nil: break
        }
        for e in events { handle(e, at: t) }
        persist(); refresh()
        return resolved
    }

    // MARK: 稍后提醒我

    @discardableResult
    public func createLater(text: String, due: Date, silently: Bool = false) -> LaterReminder {
        let r = LaterReminder(text: text, due: due, created: now())
        pending.append(r)
        pending.sort { $0.due < $1.due }
        if !silently { track(.laterReminder(action: .created)); requestAuthorization() }
        persist()
        return r
    }

    public func cancelLater(id: String) {
        guard pending.contains(where: { $0.id == id }) else { return }
        pending.removeAll { $0.id == id }
        track(.laterReminder(action: .cancelled))
        persist()
    }

    /// 到点的发通知；退出 / 睡眠期间错过的补一条「错过了」。返回有没有变化
    private func fireLater(at t: Date) -> Bool {
        var changed = false
        for r in pending {
            switch LaterReminderClock.verdict(r, now: t) {
            case .notYet: continue
            case .fire:
                deliver(ReminderNotice(id: "later-\(r.id)", category: .later, title: L("提醒"), body: r.text, sound: engine.settings.softSound, info: ["text": r.text], disturb: .userSet))
                track(.laterReminder(action: .fired))
            case .missed:
                let hm = LaterReminderParser.whenText(r.due, now: t, calendar: calendar)
                deliver(ReminderNotice(id: "later-\(r.id)", category: .later, title: L("提醒"), body: L("错过了：%1$@（%2$@）", r.text, hm), sound: engine.settings.softSound, info: ["text": r.text], disturb: .userSet))
                track(.laterReminder(action: .missed))
            }
            pending.removeAll { $0.id == r.id }
            changed = true
        }
        return changed
    }
}
