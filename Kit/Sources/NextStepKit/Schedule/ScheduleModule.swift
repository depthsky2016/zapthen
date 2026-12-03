import SwiftUI
import AppKit

// 0.37.0（卡 37）：「健康与日程」模块在底座上的全部注册。这个文件是唯一的接线处——模块不另造窗口、菜单节、定时器、联网层、权限请求：
//   浮层      护眼柔光 / 角落小卡 / 遮罩（Health/RestVisuals.swift）、健康统计小窗                → OverlayHost
//   规则      护眼、下班、午休、会前提醒、倒数日当天                                              → ReminderKindRegistry（规则声明在各自文件里）
//   打扰策略  柔光 / 遮罩只属环境类；会前提醒、倒数日当天是用户设定类，开会时只出安静通知            → DisturbPolicy / NotificationGate
//   信号      日历有会时安静：SignalReaders.calendarBusy 接到日程缓存（App/SystemSignalReaders.swift）  → SystemSignalBus
//   授权      打开「下一场会」/「日历有会时安静」才请求日历读取                                       → OptionalPermissions.use
//   读数      下一场会、倒数日、健康进度                                                            → ReadoutCenter（喂「今天」一行、菜单、搜索）
//   菜单      读数节「下一场会」                                                                    → MenuSectionRegistry
//   命令      现在休息、开会模式、入会、健康统计、倒数日管理                                          → CommandTable
//   口令      休息 / 休息 10 分钟、几点下班、倒数日、倒数 春节、还有多久放假、下一场会                  → PanelProviderRegistry
//   列表      倒数日                                                                              → UserListStore
//   周期      日程每分钟读一次                                                                      → TickScheduler

@MainActor
public enum ScheduleModule {
    /// App 层接的：打开设置窗口、底部轻提示
    public static var openSettings: () -> Void = {}
    public static var showMessage: (String) -> Void = { _ in }

    public static let joinID = "meeting.join", restID = "health.restNow", modeID = "health.meetingMode", statsID = "health.stats"
    public static let countdownManageID = "countdown.manage", meetingSettingsID = "meeting.settings"

    public static func install(center: ReminderCenter = .shared, agenda: CalendarAgendaService = .shared, countdown: CountdownCenter = .shared,
                               commands: CommandTable = .shared, providers: PanelProviderRegistry = .shared, readouts: ReadoutCenter = .shared,
                               menus: MenuSectionRegistry = .shared, scheduler: TickScheduler = .shared, hooks: PluginHooks = .shared,
                               permissions: OptionalPermissions = .shared, overlay: OverlayHost = .shared) {
        wireCenter(center: center, agenda: agenda, countdown: countdown)
        registerReadouts(center: center, agenda: agenda, countdown: countdown, readouts: readouts)
        registerMenu(agenda: agenda, menus: menus, permissions: permissions, commands: commands)
        registerCommands(center: center, agenda: agenda, commands: commands, overlay: overlay)
        registerProviders(center: center, agenda: agenda, countdown: countdown, providers: providers, permissions: permissions)
        registerHooks(center: center, agenda: agenda, countdown: countdown, hooks: hooks, permissions: permissions, scheduler: scheduler)
        scheduler.subscribe(TickSubscription(id: CalendarAgendaService.tickID, visibleInterval: 30, hiddenInterval: 60, catchUpOnWake: true,
                                             isActive: { agendaWanted(center: center, permissions: permissions) },
                                             run: { _ in agenda.refresh() }))
    }

    /// 日程要不要读：「下一场会」加载了，或者「日历有会时安静」开着（且健康提醒加载了）——并且日历读取已授权
    static func agendaWanted(center: ReminderCenter, permissions: OptionalPermissions) -> Bool {
        guard permissions.state(.calendarRead) == .granted else { return false }
        return center.isLoaded(.nextMeeting) || (center.isLoaded(.health) && center.settings.autoPause.calendarBusy)
    }

    // MARK: 提醒中心

    private static func wireCenter(center: ReminderCenter, agenda: CalendarAgendaService, countdown: CountdownCenter) {
        center.upcomingEvents = { agenda.upcoming().map { BeforeEventTrigger.Event(id: "\($0.id)@\(Int($0.start.timeIntervalSince1970))", start: $0.start) } }
        center.meetingInfo = { t in
            let lead = TimeInterval(center.settings.rule(.meeting).intervalMinutes * 60 + 60)
            let e = agenda.events.first { $0.start > t.addingTimeInterval(-60) && $0.start <= t.addingTimeInterval(lead) } ?? agenda.next(at: t)
            return e.map { ($0.title, $0.joinURL != nil) }
        }
        center.countdownDays = { countdown.upcomingDays() }
        center.countdownNames = { t in countdown.today(at: t).map(\.name) }
        countdown.onChange = { center.rebuildTriggers() }
        center.rebuildTriggers()
    }

    // MARK: 读数

    private static func registerReadouts(center: ReminderCenter, agenda: CalendarAgendaService, countdown: CountdownCenter, readouts: ReadoutCenter) {
        readouts.register(ReadoutProvider(id: "health", plugin: .health) { now in
            ReadoutProviders.health(center.snapshot, paused: center.isManuallyPaused, now: now, calendar: center.calendar).map { [$0] } ?? []
        })
        readouts.register(ReadoutProvider(id: "meeting", plugin: .nextMeeting) { now in agenda.readout(at: now, calendar: center.calendar).map { [$0] } ?? [] })
        readouts.register(ReadoutProvider(id: "countdown", plugin: .countdown) { now in countdown.readout(at: now).map { [$0] } ?? [] })
    }

    /// 面板首页「今天」一行：下一场会（2 小时内）→ 健康进度 → 最近的倒数日，最多三段
    public static func todayLine(center: ReminderCenter = .shared, readouts: ReadoutCenter = .shared, agenda: CalendarAgendaService = .shared, now: Date) -> HealthHomeLine? {
        let rs = readouts.readouts(now: now)
        guard var line = TodayLine.make(rs, paused: center.isManuallyPaused, hasWater: center.snapshot.waterEnabled, showHomeLine: center.settings.showHomeLine) else { return nil }
        let slots = Set(rs.compactMap(\.today))
        line.hasHealth = slots.contains(.health)
        line.glyph = HealthGlyph.symbol(center.snapshot)
        line.canJoin = slots.contains(.nextMeeting) && agenda.next(at: now)?.joinURL != nil
        line.fallbackCommand = fallbackCommand(for: slots)
        return line
    }

    /// 「今天」一行没有可做的动作时，回车去哪一页设置：有下一场会 → 下一场会设置；有倒数日 → 倒数日；只有时间进度 / 今天的日子（0.40.0）→ 时间进度设置，
    /// 不能落到没加载的倒数日上
    public static func fallbackCommand(for slots: Set<Readout.TodaySlot>) -> String {
        if slots.contains(.nextMeeting) { return meetingSettingsID }
        if slots.contains(.countdown) || !(slots.contains(.timeProgress) || slots.contains(.dayName)) { return countdownManageID }
        return "system.timesettings"
    }

    // MARK: 菜单

    private static func registerMenu(agenda: CalendarAgendaService, menus: MenuSectionRegistry, permissions: OptionalPermissions, commands: CommandTable) {
        menus.register(MenuSection(id: "meeting", slot: .readout, plugin: .nextMeeting, maxLines: 3, lines: {
            // 没给日历权限：这一项灰显，其余照常
            guard permissions.state(.calendarRead) == .granted else {
                var out: [MenuLine] = [.info(L("下一场会：需要允许读取日历"))]
                if let row = permissions.statusRow(.calendarRead) {
                    out.append(MenuLine(title: L("去系统设置允许…")) { if let u = URL(string: row.settingsURL) { NSWorkspace.shared.open(u) } })
                } else {
                    out.append(MenuLine(title: L("允许读取日历…")) { permissions.use(.calendarRead) { _ in agenda.refresh() } })
                }
                return out
            }
            agenda.refreshIfStale()
            guard let r = agenda.readout() else { return [.info(L("接下来没有日程"))] }
            var out: [MenuLine] = [.info(r.menuText)]
            if agenda.next()?.joinURL != nil { out.append(MenuLine(title: L("入会"), symbol: "video") { commands.run(commandID: joinID, via: .menu) }) }
            return out
        }))
    }

    // MARK: 命令

    private static func registerCommands(center: ReminderCenter, agenda: CalendarAgendaService, commands: CommandTable, overlay: OverlayHost) {
        commands.register(CommandSpec(id: joinID, title: { L("入会") }, symbol: "video", plugin: .nextMeeting, panelKeywords: ["入会", "加入会议", "join meeting"], inMenu: false) { call in
            agenda.refreshIfStale()
            if !agenda.join(agenda.next()) { showMessage(L("下一场会没有入会链接")) }
        })
        commands.register(CommandSpec(id: restID, title: { L("现在休息一下") }, symbol: "cup.and.saucer", plugin: .health, panelKeywords: ["现在休息", "现在休息一下", "rest now"]) { call in
            let m = Int(call.payload) ?? 5
            center.restNow(minutes: m)
        })
        commands.register(CommandSpec(id: modeID, title: { L("开会模式") }, symbol: "person.2.wave.2", plugin: .health, panelKeywords: ["开会模式", "meeting mode"]) { _ in
            // 手动暂停 1 小时（复用 0.31 的手动暂停）
            center.pauseOneHour()
            showMessage(L("提醒已暂停 1 小时"))
        })
        commands.register(CommandSpec(id: statsID, title: { L("健康统计") }, symbol: "chart.bar", plugin: .health, panelKeywords: ["健康统计", "休息统计", "health stats"]) { _ in
            showStats(center: center, overlay: overlay)
        })
        commands.register(CommandSpec(id: countdownManageID, title: { L("倒数日") }, symbol: "calendar.badge.clock", plugin: .countdown, canPin: true, canBind: false) { _ in
            SettingsNavigator.shared.open(.tools, focus: ToolPlugin.countdown.rawValue); openSettings()
        })
        commands.register(CommandSpec(id: meetingSettingsID, title: { L("下一场会设置") }, symbol: "video", plugin: .nextMeeting, canPin: false, canBind: false) { _ in
            SettingsNavigator.shared.open(.tools, focus: ToolPlugin.nextMeeting.rawValue); openSettings()
        })
    }

    public static func statsContent(center: ReminderCenter) -> HealthStatsView {
        center.refresh()
        return HealthStatsView(stats: HealthStats.week(days: center.engine.days, now: center.now(), calendar: center.calendar), calendar: center.calendar)
    }

    static func showStats(center: ReminderCenter, overlay: OverlayHost) {
        let view = statsContent(center: center)
        var spec = OverlaySpec(id: statsID, kind: .interactive, dismissal: .transient) { view }
        spec.defaultSize = CGSize(width: 400, height: 380)
        spec.resizable = false
        overlay.show(spec)
    }

    // MARK: 口令

    private static func registerProviders(center: ReminderCenter, agenda: CalendarAgendaService, countdown: CountdownCenter, providers: PanelProviderRegistry, permissions: OptionalPermissions) {
        // 休息 / 休息 10 分钟
        providers.register(PanelProvider(id: "schedule.rest", plugin: .health, match: .custom { q in RestPhrase.minutes(q).map { String($0) } }) { rest, _ in
            let m = Int(rest) ?? 5
            return .rows([ProviderRow(title: m == 5 ? L("现在休息一下") : L("休息 %lld 分钟", m), detail: L("久坐和护眼从头计时 · 回车开始"), symbol: "cup.and.saucer", score: 969,
                                      commandID: restID, payload: String(m))])
        })
        // 几点下班 / 还有多久下班
        providers.register(PanelProvider(id: "schedule.offwork", plugin: .health, match: .keyword(OffworkPhrases.words)) { _, _ in
            MainActor.assumeIsolated {
                let r = center.settings.rule(.offwork)
                let now = center.now()
                let s = OffworkClock.state(minute: r.clockMinute, workdaysOnly: r.workdaysOnly, now: now, calendar: center.calendar, isWorkday: center.isWorkday)
                let a = OffworkClock.answer(s, now: now, calendar: center.calendar)
                return .rows([ProviderRow(title: a.title, detail: a.detail.isEmpty ? L("下班") : a.detail, symbol: "moon.stars", score: 969)])
            }
        })
        // 倒数日 / 还有多久放假 / 倒数 春节
        providers.register(PanelProvider(id: "schedule.countdown", plugin: .countdown, match: .custom { q in CountdownPhrase.rest(q) }) { rest, _ in
            MainActor.assumeIsolated {
                let all = countdown.results()
                switch CountdownPhrase.parse(rest) {
                case .list:
                    let rows = all.prefix(5).map { ProviderRow(title: CountdownEngine.line($0), detail: L("倒数日"), symbol: "calendar.badge.clock", score: 969, commandID: countdownManageID) }
                    return .rows(rows.isEmpty ? [ProviderRow(title: L("还没有倒数日"), detail: L("在设置里添加"), symbol: "calendar.badge.clock", score: 969, commandID: countdownManageID)] : rows)
                case .holiday:
                    guard let item = countdown.items.first(where: { $0.preset == .nextHoliday }) ?? Optional(CountdownItem.preset(.nextHoliday)),
                          let r = CountdownEngine.resolve(item, now: countdown.now(), calendar: countdown.calendar(), holidays: countdown.holidays(), language: countdown.language()) else { return nil }
                    return .rows([ProviderRow(title: CountdownEngine.line(r), detail: L("下一个法定假日"), symbol: "calendar.badge.clock", score: 969, commandID: countdownManageID)])
                case .named(let name):
                    if let r = all.first(where: { $0.name.localizedCaseInsensitiveContains(name) }) ?? namedFestival(name, countdown: countdown) {
                        return .rows([ProviderRow(title: CountdownEngine.line(r), detail: L("倒数日"), symbol: "calendar.badge.clock", score: 969, commandID: countdownManageID)])
                    }
                    return .rows([ProviderRow(title: L("没有找到「%@」", name), detail: L("在设置里添加"), symbol: "calendar.badge.clock", score: 969, commandID: countdownManageID)])
                }
            }
        })
        // 下一场会
        providers.register(PanelProvider(id: "schedule.meeting", plugin: .nextMeeting, match: .keyword(MeetingPhrases.words)) { _, _ in
            MainActor.assumeIsolated {
                guard permissions.state(.calendarRead) == .granted else {
                    return .rows([ProviderRow(title: L("下一场会：需要允许读取日历"), detail: AuthTable.spec(.calendarRead).degradedText(), symbol: "video", score: 969, commandID: meetingSettingsID)])
                }
                agenda.refreshIfStale()
                guard let r = agenda.readout(calendar: center.calendar) else { return .rows([ProviderRow(title: L("接下来没有日程"), detail: L("下一场会"), symbol: "video", score: 969)]) }
                var rows = [ProviderRow(title: r.searchTitle, detail: L("下一场会"), symbol: "video", score: 969)]
                if agenda.next()?.joinURL != nil { rows.append(ProviderRow(title: L("入会"), detail: L("用默认浏览器或会议 App 打开"), symbol: "video.fill", score: 968, commandID: joinID)) }
                return .rows(rows)
            }
        })
    }

    /// 「倒数 国庆」这类：列表里没有的节日按节日表算
    static func namedFestival(_ name: String, countdown: CountdownCenter) -> CountdownResult? {
        guard let f = Festivals.lookup(name) else { return nil }
        let now = countdown.now(), cal = countdown.calendar()
        let ctx = ToolContext(now: now, timeZone: cal.timeZone, holidays: countdown.holidays(), language: countdown.language())
        guard let d = Festivals.next(f, ctx: ctx) else { return nil }
        return CountdownResult(id: "festival-\(f.key)", name: Festivals.name(f, ctx), date: d, days: CountdownEngine.days(from: now, to: d, calendar: cal), isPreset: true)
    }

    // MARK: 插件钩子

    private static func registerHooks(center: ReminderCenter, agenda: CalendarAgendaService, countdown: CountdownCenter, hooks: PluginHooks, permissions: OptionalPermissions, scheduler: TickScheduler) {
        let loadMeeting: @MainActor () -> Void = {
            permissions.use(.calendarRead) { granted in
                if granted { agenda.refresh() }
                center.refresh()
                scheduler.poke()            // 刚授权：日程订阅现在才有活
            }
            if center.settings.rule(.meeting).enabled { center.requestAuthorization() }
        }
        hooks.register(PluginHook(plugin: .nextMeeting, onStart: { agenda.refresh() }, onLoad: loadMeeting,
                                  onUnload: { if !agendaWanted(center: center, permissions: permissions) { agenda.clear() }; center.refresh() }))
        let loadCountdown: @MainActor () -> Void = {
            countdown.reload(); center.rebuildTriggers()
            if center.settings.rule(.countdown).enabled { center.requestAuthorization() }
        }
        hooks.register(PluginHook(plugin: .countdown, onStart: { countdown.reload(); center.rebuildTriggers() }, onLoad: loadCountdown))
    }

    // 口令里的「现在休息」
    public static func previewGlow(center: ReminderCenter = .shared) { center.previewGlow() }
}

// MARK: 口令的识别（匹配数据，不是界面文案）

enum RestPhrase {
    /// 「休息」→ 5；「休息 10 分钟」「休息10分钟」「rest 10」→ 10；不是这个口令 → nil
    static func minutes(_ q: String) -> Int? {
        let t = q.trimmingCharacters(in: .whitespaces).lowercased()
        let rx = try? NSRegularExpression(pattern: #"^(?:休息|rest)\s*(?:(\d{1,3})\s*(?:分钟|分|min|mins|minutes?)?)?$"#)
        guard let m = rx?.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) else { return nil }
        if let r = Range(m.range(at: 1), in: t), let v = Int(t[r]) { return min(max(v, 1), 60) }
        return 5
    }
}

enum OffworkPhrases {
    static let words = ["几点下班", "还有多久下班", "还有多久下班?", "下班还有多久", "什么时候下班", "离下班还有多久", "when do i get off", "time until off work"]
}

enum MeetingPhrases {
    static let words = ["下一场会", "下一个会", "下个会", "下一场会议", "next meeting", "next call"]
}

enum CountdownPhrase {
    enum Parsed: Equatable { case list, holiday, named(String) }
    static let listWords: Set<String> = ["倒数日", "倒数", "倒计时日", "countdown", "countdowns"]
    static let holidayWords: Set<String> = ["还有多久放假", "还有几天放假", "距离放假", "什么时候放假", "放假还有多久", "下一个假期", "how long until holiday", "next holiday"]

    /// 是这一类口令就返回 rest（整句或「倒数 X」里的 X），否则 nil
    static func rest(_ q: String) -> String? {
        let t = q.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = t.lowercased()
        if listWords.contains(lower) || holidayWords.contains(lower) { return t }
        for p in ["倒数 ", "倒数日 ", "countdown "] where lower.hasPrefix(p) { return String(t.dropFirst(p.count)).trimmingCharacters(in: .whitespaces) }
        return nil
    }

    static func parse(_ rest: String) -> Parsed {
        let lower = rest.lowercased()
        if holidayWords.contains(lower) { return .holiday }
        if listWords.contains(lower) || rest.isEmpty { return .list }
        return .named(rest)
    }
}
