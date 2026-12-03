import XCTest
@testable import NextStepKit

/// 0.52.0（卡 54）：健康提醒不再被「长期防休眠的 App」误判暂停 + 统一的 tool_invoke 事件。
/// 读取器、时钟、存储全是假的；不碰系统状态、不发任何真实事件。
@MainActor
final class Card54Tests: XCTestCase {
    private let cal = Card31EngineTests.cal
    private func d(_ h: Int, _ m: Int = 0, day: Int = 30) -> Date { cal.date(from: DateComponents(year: 2026, month: 10, day: day, hour: h, minute: m))! }
    private func tempStore() -> HealthStore {
        HealthStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("card54-\(UUID().uuidString)", isDirectory: true))
    }

    // MARK: A1 持有者归属

    func testOuterAppPathCoversHelperAndLoginItemProcesses() {
        XCTAssertEqual(AppOwnerPath.outerApp(ofExecutable: "/Applications/UURemote.app/Contents/Helpers/UURemoteServer"), "/Applications/UURemote.app")
        XCTAssertEqual(AppOwnerPath.outerApp(ofExecutable: "/Applications/Foo.app/Contents/Library/LoginItems/FooHelper.app/Contents/MacOS/FooHelper"), "/Applications/Foo.app", "嵌套的 Helper.app 归到最外层")
        XCTAssertEqual(AppOwnerPath.outerApp(ofExecutable: "/Library/PrivilegedHelperTools/ChromeRemoteDesktopHost.app/Contents/MacOS/remoting_me2me_host"), "/Library/PrivilegedHelperTools/ChromeRemoteDesktopHost.app")
        XCTAssertNil(AppOwnerPath.outerApp(ofExecutable: "/usr/bin/caffeinate"), "命令行工具不在任何 App 里")
        XCTAssertNil(AppOwnerPath.outerApp(ofExecutable: ""))
    }

    // MARK: A2 默认远程控制名单 + 迁移

    func testDefaultRemoteListIsDataFileAndIgnoredByDefault() {
        XCTAssertTrue(RemoteControlApps.ids.contains("com.netease.uuremote"))
        for id in ["com.teamviewer.TeamViewer", "com.philandro.anydesk", "tv.parsec.www", "com.carriez.rustdesk", "com.google.chromeremotedesktop.me2me-host"] { XCTAssertTrue(RemoteControlApps.ids.contains(id), id) }
        XCTAssertEqual(RemoteControlApps.ids.count, Set(RemoteControlApps.ids).count, "不重复")
        let s = AutoPauseSettings()
        XCTAssertTrue(s.ignoredAssertionApps.contains(AppIdentity.bundleID))
        XCTAssertTrue(RemoteControlApps.ids.allSatisfy(s.ignoredAssertionApps.contains))
        // Helper 进程（路径解析后拿到外层 App 的 bundle id）持有显示器断言：不算在看视频
        let uu = PowerHold(pid: 1136, bundleID: "com.netease.uuremote", type: "PreventUserIdleDisplaySleep", name: "UURemote")
        XCTAssertFalse(PowerAssertionFilter.holdsDisplay([uu], ignoring: s.ignoredAssertionApps, ownPID: 1))
        // 没有 bundle id 的持有者（命令行工具）照常算
        let cli = PowerHold(pid: 5, bundleID: nil, type: "PreventUserIdleDisplaySleep", name: "caffeinate -d")
        XCTAssertTrue(PowerAssertionFilter.holdsDisplay([cli], ignoring: s.ignoredAssertionApps, ownPID: 1))
    }

    func testLegacySettingsMergeDefaultsOnceAndKeepUserDeletions() throws {
        // 0.51 的 health.json：只有 Zapthen 自己，没有版本标记
        let legacy = #"{"ignoredAssertionApps":["com.apple.Safari"]}"#
        var s = try JSONDecoder().decode(AutoPauseSettings.self, from: Data(legacy.utf8))
        XCTAssertTrue(s.ignoredAssertionApps.contains("com.apple.Safari"), "只加不删")
        XCTAssertTrue(s.ignoredAssertionApps.contains("com.netease.uuremote"))
        XCTAssertEqual(s.ignoredDefaultsVersion, RemoteControlApps.version)
        // 用户把 UU 远程删掉，存盘再读：不再加回
        s.ignoredAssertionApps.removeAll { $0 == "com.netease.uuremote" }
        let again = try JSONDecoder().decode(AutoPauseSettings.self, from: JSONEncoder().encode(s))
        XCTAssertFalse(again.ignoredAssertionApps.contains("com.netease.uuremote"))
        XCTAssertEqual(again.ignoredAssertionApps, s.ignoredAssertionApps)
        // 完全没有这个键的老文件
        let empty = try JSONDecoder().decode(AutoPauseSettings.self, from: Data("{}".utf8))
        XCTAssertTrue(empty.ignoredAssertionApps.contains(AppIdentity.bundleID) && empty.ignoredAssertionApps.contains("com.netease.uuremote"))
    }

    // MARK: A3 连续持有超过 2 小时不算

    func testLongHoldIsNotWatchingVideo() {
        let now = d(12)
        let video = PowerHold(pid: 9, bundleID: "com.example.player", type: "PreventUserIdleDisplaySleep", name: "Playing", startedAt: now.addingTimeInterval(-3600))
        XCTAssertTrue(PowerAssertionFilter.holdsDisplay([video], ignoring: [], ownPID: 1, now: now), "持有 1 小时：还算在看")
        var old = video; old.startedAt = now.addingTimeInterval(-(PowerAssertionFilter.longHold + 1))
        XCTAssertFalse(PowerAssertionFilter.holdsDisplay([old], ignoring: [], ownPID: 1, now: now), "持有超过 2 小时：不算")
        XCTAssertEqual(PowerAssertionFilter.longHold, 7200)
        // 系统没给创建时间：用总线第一次看到的时间
        var noStart = video; noStart.startedAt = nil
        XCTAssertFalse(PowerAssertionFilter.holdsDisplay([noStart], ignoring: [], ownPID: 1, now: now, firstSeen: [noStart.key: now.addingTimeInterval(-7300)]))
        XCTAssertTrue(PowerAssertionFilter.holdsDisplay([noStart], ignoring: [], ownPID: 1, now: now, firstSeen: [noStart.key: now.addingTimeInterval(-7000)]))
    }

    func testBusDropsHolderAfterTwoHoursWithoutStartTime() {
        var r = SignalReaders()
        r.ownPID = 1
        r.assertions = { [PowerHold(pid: 9, bundleID: "com.example.tool", type: "PreventUserIdleDisplaySleep", name: "x", appName: "示例工具")] }
        let bus = SystemSignalBus(readers: r)
        let s = AutoPauseSettings()
        bus.poll(now: d(9), settings: s)
        XCTAssertEqual(bus.meetingReason(at: d(9)), .displayAssertion)
        XCTAssertEqual(bus.displayHolder?.appName, "示例工具")
        bus.poll(now: d(10, 59), settings: s); XCTAssertEqual(bus.meetingReason(at: d(10, 59)), .displayAssertion, "不到 2 小时")
        bus.poll(now: d(11, 1), settings: s)
        // 超过 2 小时之后不再成立（60 秒恢复期过后彻底结束）
        XCTAssertNil(bus.meetingReason(at: d(11, 3)))
        XCTAssertNil(bus.displayHolder)
    }

    func testHolderCategoryNeverNamesTheApp() {
        let remote = PowerHold(pid: 1, bundleID: "com.netease.uuremote", type: "PreventUserIdleDisplaySleep")
        XCTAssertEqual(PowerAssertionFilter.category(remote, ignoring: []), "known_remote")
        XCTAssertEqual(PowerAssertionFilter.category(PowerHold(pid: 1, bundleID: "com.example.x", type: "t"), ignoring: ["com.example.x"]), "ignored")
        XCTAssertEqual(PowerAssertionFilter.category(PowerHold(pid: 1, bundleID: "com.example.x", type: "t"), ignoring: []), "other")
        XCTAssertEqual(PowerAssertionFilter.category(PowerHold(pid: 1, bundleID: nil, type: "t"), ignoring: []), "other")
    }

    // MARK: A4 暂停原因看得见 + 一键忽略

    @MainActor private final class Rig {
        let center: ReminderCenter
        var clock: Date
        var events: [TelemetryEvent] = []
        var holds: [PowerHold] = []
        init(store: HealthStore, start: Date, cal: Calendar) {
            clock = start
            var r = SignalReaders()
            r.ownPID = 1
            let bus = SystemSignalBus(readers: r)
            center = ReminderCenter(store: store, now: { start }, calendar: cal, bus: bus)
            bus.readers.assertions = { [unowned self] in self.holds }
            center.now = { [unowned self] in self.clock }
            center.idle = { 0 }
            center.isHealthLoaded = { true }
            center.isTimerLoaded = { false }
            center.deliver = { _ in }
            center.track = { [unowned self] in self.events.append($0) }
            center.isWorkday = { _ in true }
            center.refresh()
        }
        func run(to end: Date) { while clock < end { clock = clock.addingTimeInterval(15); center.tick() } }
    }

    func testPausedByDisplayAssertionShowsHolderAndIgnoreResumesImmediately() {
        let rig = Rig(store: tempStore(), start: d(9), cal: cal)
        rig.holds = [PowerHold(pid: 9, bundleID: "com.example.tool", type: "PreventUserIdleDisplaySleep", name: "x", appName: "示例工具")]
        rig.center.setRuleEnabled(.water, true)
        rig.run(to: d(9, 5))
        let snap = rig.center.snapshot
        XCTAssertEqual(snap.pausedReason, .displayAssertion)
        XCTAssertEqual(snap.pauseHolderName, "示例工具")
        XCTAssertEqual(HealthText.reason(snap), L("已暂停：%@ 在阻止屏幕休眠", "示例工具"))
        // 菜单：多一行「忽略这个 App」
        var ignored = false
        let lines = HealthMenuSection.lines(.init(snapshot: snap, manuallyPaused: false, now: d(9, 5), calendar: cal), commands: CommandTable(), ignoreHolder: { rig.center.ignorePauseHolder(); ignored = true }, openSettings: {})
        XCTAssertEqual(lines.map(\.title).count, 4)
        XCTAssertTrue(lines.map(\.title).contains(L("忽略这个 App")))
        lines.first { $0.title == L("忽略这个 App") }?.run?()
        XCTAssertTrue(ignored)
        XCTAssertTrue(rig.center.settings.autoPause.ignoredAssertionApps.contains("com.example.tool"))
        XCTAssertNil(rig.center.snapshot.pausedReason, "忽略后立刻复算：不等 60 秒恢复期")
        XCTAssertNil(rig.center.snapshot.pauseHolderName)
        // 不再暂停时的菜单没有那一行
        let calm = HealthMenuSection.lines(.init(snapshot: rig.center.snapshot, manuallyPaused: false, now: d(9, 6), calendar: cal), commands: CommandTable(), openSettings: {})
        XCTAssertEqual(calm.count, 3)
    }

    func testRemoteControlHolderNeverPausesWithDefaultSettings() {
        let rig = Rig(store: tempStore(), start: d(9), cal: cal)
        rig.holds = [PowerHold(pid: 1136, bundleID: "com.netease.uuremote", type: "PreventUserIdleDisplaySleep", name: "UURemote", appName: "UURemote")]
        rig.center.setRuleEnabled(.water, true)
        rig.run(to: d(11))
        XCTAssertNil(rig.center.snapshot.pausedReason)
        XCTAssertFalse(rig.events.contains { if case .healthPause = $0 { true } else { false } })
        XCTAssertGreaterThan(rig.center.snapshot.kinds["water"]?.nudges ?? 0, 0, "到点照常提醒")
    }

    // MARK: A5 统计计数

    func testNudgeCountsAreWrittenBackToDisk() {
        let store = tempStore()
        let rig = Rig(store: store, start: d(9), cal: cal)
        rig.center.setRuleEnabled(.water, true)
        rig.run(to: d(11))
        let inMemory = rig.center.engine.today(rig.clock).waterNudges
        XCTAssertGreaterThan(inMemory, 0, "提醒发出后引擎记了次数")
        let onDisk = store.load().days.first { $0.day == rig.center.engine.dayKey(rig.clock) }
        XCTAssertEqual(onDisk?.waterNudges, inMemory, "落盘的计数 = 引擎里的计数")
        // 手动记一杯（health_nudge done）不增加「提醒次数」：本机 10-31～11-02 的 10 条 health_nudge 就是记杯 + 自然休息，不是提醒
        let before = rig.center.engine.today(rig.clock).waterNudges
        rig.center.recordCup()
        XCTAssertEqual(rig.center.engine.today(rig.clock).waterNudges, before)
        XCTAssertEqual(store.load().days.first?.cups, 1)
    }

    // MARK: B2 暂停结束 + B3 每日汇总

    func testHealthResumePairsWithPauseAndDayReportAfterMidnight() {
        let rig = Rig(store: tempStore(), start: d(9), cal: cal)
        rig.center.setRuleEnabled(.water, true)
        rig.holds = [PowerHold(pid: 9, bundleID: "com.example.tool", type: "PreventUserIdleDisplaySleep", name: "x")]
        rig.run(to: d(9, 10))
        rig.holds = []
        rig.run(to: d(10, 30))
        let pauses = rig.events.compactMap { e -> (PauseReason, TelemetryEvent.HealthHolder?)? in if case .healthPause(let r, let h) = e { (r, h) } else { nil } }
        XCTAssertEqual(pauses.count, 1)
        XCTAssertEqual(pauses.first?.0, .displayAssertion)
        XCTAssertEqual(pauses.first?.1, .other)
        let resumes = rig.events.compactMap { e -> (PauseReason, TelemetryEvent.DurationBucket)? in if case .healthResume(let r, let b) = e { (r, b) } else { nil } }
        XCTAssertEqual(resumes.count, 1, "一次暂停一次结束")
        XCTAssertEqual(resumes.first?.0, .displayAssertion)
        XCTAssertEqual(resumes.first?.1, .m5to30, "暂停约 11 分钟（10 分钟 + 60 秒恢复期）")
        // 跨天：第二天第一次 tick 补报前一天
        rig.run(to: d(0, 1, day: 31))
        let days = rig.events.compactMap { e -> (Int, Int, TelemetryEvent.PausedShare)? in if case .healthDay(let r, let n, let p, _, _, _) = e { (r, n, p) } else { nil } }
        XCTAssertEqual(days.count, 1)
        XCTAssertEqual(days.first?.0, 1)
        XCTAssertGreaterThan(days.first?.1 ?? 0, 0)
        XCTAssertNotEqual(days.first?.2, TelemetryEvent.PausedShare.high)
        // 同一天不重复报
        rig.run(to: d(5, day: 31))
        XCTAssertEqual(rig.events.filter { $0.name == "health_day" }.count, 1)
    }

    func testBucketsAndShares() {
        XCTAssertEqual(TelemetryEvent.DurationBucket(seconds: 100), .under5m)
        XCTAssertEqual(TelemetryEvent.DurationBucket(seconds: 300), .m5to30)
        XCTAssertEqual(TelemetryEvent.DurationBucket(seconds: 1800), .m30to2h)
        XCTAssertEqual(TelemetryEvent.DurationBucket(seconds: 7200), .h2to8)
        XCTAssertEqual(TelemetryEvent.DurationBucket(seconds: 30000), .h8plus)
        XCTAssertEqual(TelemetryEvent.PausedShare(share: 0), .zero)
        XCTAssertEqual(TelemetryEvent.PausedShare(share: 0.1), .under25)
        XCTAssertEqual(TelemetryEvent.PausedShare(share: 0.5), .mid)
        XCTAssertEqual(TelemetryEvent.PausedShare(share: 0.9), .high)
    }

    // MARK: B1 tool_invoke

    func testToolInvokePropertiesAreWhitelistedAndNeverCarryNames() {
        let junk = ["微信 WeChat", "com.tencent.xinWeChat", "https://a.com/x", "我的文件.pdf", ""]
        for s in junk {
            let p = TelemetryEvent.toolInvoke(tool: s, entry: .panel, result: .ok).properties
            XCTAssertEqual(p["tool"] as? String, "other", s)
            XCTAssertNil(p["reason"])
        }
        let ok = TelemetryEvent.toolInvoke(tool: "quotes", entry: .hotkey, result: .unready, reason: .noHandler).properties
        XCTAssertEqual(ok["tool"] as? String, "quotes")
        XCTAssertEqual(ok["reason"] as? String, "no_handler")
        XCTAssertEqual(TelemetryEvent.toolInvoke(tool: "core", entry: .menu, result: .ok).properties["tool"] as? String, "core")
        // 每个插件 id 都能原样过白名单
        for p in ToolPlugin.allCases { XCTAssertEqual(TelemetryEvent.toolInvoke(tool: p.rawValue, entry: .home, result: .ok).properties["tool"] as? String, p.rawValue) }
        for e in TelemetryEvent.toolInvoke(tool: "health", entry: .window, result: .cancel, reason: .other).properties.keys { XCTAssertTrue(TelemetryEvent.allowedKeys["tool_invoke"]!.contains(e)) }
        // health_pause 的 holder 只有三个类别
        XCTAssertEqual(Set(TelemetryEvent.HealthHolder.allCases.map(\.rawValue)), ["known_remote", "ignored", "other"])
        let hp = TelemetryEvent.healthPause(reason: .displayAssertion, holder: .knownRemote).properties
        XCTAssertEqual(hp["holder"] as? String, "known_remote")
        XCTAssertNil(TelemetryEvent.healthPause(reason: .manual).properties["holder"])
        let hd = TelemetryEvent.healthDay(enabledRules: 3, nudges: 7, pausedShare: .mid).properties
        XCTAssertEqual(Set(hd.keys), ["enabled_rules", "nudges", "paused_share", "pauses", "top_reason", "max_streak"])
        XCTAssertEqual(hd["paused_share"] as? String, "25-75%")
    }

    private final class Sink: TelemetrySink {
        var sent: [(String, [String: Any])] = []
        func send(event: String, properties: [String: Any]) { sent.append((event, properties)) }
        func flush() {}
    }

    func testToolInvokeIsRateLimitedPerToolEntryResult() {
        var t = Date(timeIntervalSince1970: 1_800_000_000)
        let tel = Telemetry(defaults: UserDefaults(suiteName: "card54-\(UUID().uuidString)")!, clock: { t })
        let sink = Sink(); tel.sink = sink
        for _ in 0..<12 { tel.track(.toolInvoke(tool: "health", entry: .panel, result: .ok)) }
        XCTAssertEqual(sink.sent.filter { $0.0 == "tool_invoke" }.count, Telemetry.invokePerMinute, "同一 tool+entry+result 每分钟最多 5 条")
        tel.track(.toolInvoke(tool: "health", entry: .hotkey, result: .ok))
        tel.track(.toolInvoke(tool: "health", entry: .panel, result: .unready, reason: .noHandler))
        XCTAssertEqual(sink.sent.count, Telemetry.invokePerMinute + 2, "换入口或换结果各算各的")
        t = t.addingTimeInterval(61)
        tel.track(.toolInvoke(tool: "health", entry: .panel, result: .ok))
        XCTAssertEqual(sink.sent.count, Telemetry.invokePerMinute + 3, "过了一分钟重新放行")
        // 其他事件不受限流影响
        for _ in 0..<10 { tel.track(.meetingJoin) }
        XCTAssertEqual(sink.sent.filter { $0.0 == "meeting_join" }.count, 10)
    }

    func testCommandTableEmitsExactlyOneToolInvokePerRun() {
        let table = CommandTable()
        var events: [TelemetryEvent] = []
        table.track = { events.append($0) }
        var ran = 0
        table.handle(["healthCup", "healthPause", "keepAwakeToggle", "showPanel"]) { _ in ran += 1 }
        table.register(CommandSpec(id: "demo.q", title: { "x" }, symbol: "star", plugin: .quotes) { _ in ran += 1 })
        table.register(CommandSpec(id: "demo.core", title: { "x" }, symbol: "star") { _ in ran += 1 })
        XCTAssertTrue(table.run(.healthCup, via: .home))
        XCTAssertTrue(table.run(.healthPause, via: .menu))
        XCTAssertTrue(table.run(.keepAwakeToggle, via: .hotkey))
        XCTAssertTrue(table.run(.showPanel, via: .entry))
        XCTAssertTrue(table.run(commandID: "demo.q", via: .pinned))
        XCTAssertTrue(table.run(.command("demo.core"), via: .home))
        XCTAssertEqual(ran, 6)
        let expected: [TelemetryEvent] = [
            .toolInvoke(tool: "health", entry: .home, result: .ok), .toolInvoke(tool: "health", entry: .menu, result: .ok),
            .toolInvoke(tool: "keepAwake", entry: .hotkey, result: .ok), .toolInvoke(tool: "core", entry: .panel, result: .ok),
            .toolInvoke(tool: "quotes", entry: .pinned, result: .ok), .toolInvoke(tool: "core", entry: .home, result: .ok),
        ]
        XCTAssertEqual(events, expected, "每条命令执行恰好一条，且只有 tool_invoke")
        // 找不到执行闭包：返回 false，记一条 unready
        events = []
        XCTAssertFalse(table.run(.openShelf, via: .menu))
        XCTAssertFalse(table.run(.command("nope"), via: .menu))
        XCTAssertEqual(events, [.toolInvoke(tool: "core", entry: .menu, result: .unready, reason: .noHandler), .toolInvoke(tool: "core", entry: .menu, result: .unready, reason: .noHandler)])
    }
}
