import XCTest
@testable import NextStepKit

/// 0.35.0（卡 35）B6：系统信号总线与打扰策略。读取器全是假的，单测不读真实系统状态。
@MainActor
final class Card35SignalsTests: XCTestCase {
    private let cal = Card35RulesTests.cal
    private func date(_ h: Int, _ m: Int = 0, _ s: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: h, minute: m, second: s))! }

    // MARK: 电源断言：只认「禁止显示器休眠」

    /// 调研附录的本机探针（2026-10-30 15:37）：这台机器长期持有的系统休眠类断言
    static let appendixAssertions: [PowerHold] = [
        PowerHold(pid: 858, bundleID: "com.example.remote", type: "PreventUserIdleSystemSleep", name: "Remote control"),
        PowerHold(pid: 55143, bundleID: "com.example.electron", type: "NoIdleSleepAssertion", name: "Electron"),
        PowerHold(pid: 350, bundleID: nil, type: "PreventUserIdleSystemSleep", name: "powerd"),
        PowerHold(pid: 406, bundleID: nil, type: "UserIsActive", name: "WindowServer"),
    ]
    /// 本卡开工时（21:2x）在本机重读的一份，多了两条 UserIsActive
    static let todayAssertions: [PowerHold] = [
        PowerHold(pid: 406, bundleID: nil, type: "UserIsActive", name: "iohideventsystem"),
        PowerHold(pid: 858, bundleID: "com.example.remote", type: "PreventUserIdleSystemSleep", name: "Disable Idle System Sleep"),
        PowerHold(pid: 901, bundleID: nil, type: "UserIsActive", name: "Wake Up Display"),
        PowerHold(pid: 901, bundleID: nil, type: "UserIsActive", name: "Wake Up Display"),
        PowerHold(pid: 55143, bundleID: "com.example.electron", type: "NoIdleSleepAssertion", name: "Electron"),
    ]

    func testLocalMachineAssertionListIsNotAMeeting() {
        for list in [Self.appendixAssertions, Self.todayAssertions] {
            XCTAssertFalse(PowerAssertionFilter.holdsDisplay(list, ignoring: [AppIdentity.bundleID], ownPID: 1), "本机当前断言列表下不应判定为开会")
        }
        // 总线走完整条路径也一样：永远不进入「开会」
        let r = readers(assertions: Self.appendixAssertions)
        let bus = SystemSignalBus(readers: r)
        for i in 0..<20 { bus.poll(now: date(10).addingTimeInterval(TimeInterval(i * 15)), settings: AutoPauseSettings()) }
        XCTAssertNil(bus.meetingReason(at: date(10, 5)))
    }

    func testOwnKeepAwakeAndIgnoredAppsAreNotAMeeting() {
        let own = PowerHold(pid: 4242, bundleID: AppIdentity.bundleID, type: "PreventUserIdleDisplaySleep", name: "Zapthen keep awake")
        XCTAssertFalse(PowerAssertionFilter.holdsDisplay([own], ignoring: [], ownPID: 4242), "自己的进程号：不算")
        XCTAssertFalse(PowerAssertionFilter.holdsDisplay([own], ignoring: [AppIdentity.bundleID], ownPID: 1), "默认忽略名单里有 Zapthen 自己")
        let video = PowerHold(pid: 777, bundleID: "com.example.player", type: "PreventUserIdleDisplaySleep", name: "Playing")
        XCTAssertTrue(PowerAssertionFilter.holdsDisplay(Self.appendixAssertions + [own, video], ignoring: [AppIdentity.bundleID], ownPID: 1), "别的 App 持有禁止显示器休眠才算")
        XCTAssertFalse(PowerAssertionFilter.holdsDisplay([video], ignoring: ["com.example.player"], ownPID: 1), "用户把它加进忽略名单")
        for t in ["NoDisplaySleepAssertion", "NoDisplaySleep", "PreventUserIdleDisplaySleep"] {
            XCTAssertTrue(PowerAssertionFilter.holdsDisplay([PowerHold(pid: 9, bundleID: "x.y", type: t)], ignoring: [], ownPID: 1), t)
        }
    }

    // MARK: 每个信号一个假读取器

    private final class Box { var mic = false, mirror = false, full = false, front: String?, focus = false, cal = false; var assertions: [PowerHold] = [] }
    private func readers(assertions: [PowerHold] = [], box: Box = Box()) -> SignalReaders {
        var r = SignalReaders()
        r.ownPID = 1
        r.micInUse = { box.mic }; r.mirrored = { box.mirror }; r.frontFullscreen = { box.full }
        r.assertions = { box.assertions.isEmpty ? assertions : box.assertions }
        r.frontBundleID = { box.front }; r.focusOn = { box.focus }; r.calendarBusy = { box.cal }
        return r
    }

    func testEachSignalMapsToItsOwnReason() {
        let box = Box()
        let bus = SystemSignalBus(readers: readers(box: box))
        let s = AutoPauseSettings()
        var now = date(10)
        func poll() { bus.poll(now: now, settings: s) }
        poll(); XCTAssertNil(bus.meetingReason(at: now))
        box.mic = true; poll(); XCTAssertEqual(bus.meetingReason(at: now), .call); box.mic = false
        now = now.addingTimeInterval(120); box.mirror = true; poll(); XCTAssertEqual(bus.meetingReason(at: now), .mirror); box.mirror = false
        now = now.addingTimeInterval(120); box.full = true; poll(); XCTAssertEqual(bus.meetingReason(at: now), .fullscreen); box.full = false
        now = now.addingTimeInterval(120); box.assertions = [PowerHold(pid: 7, bundleID: "a.b", type: "PreventUserIdleDisplaySleep")]; poll()
        XCTAssertEqual(bus.meetingReason(at: now), .displayAssertion); box.assertions = []
        now = now.addingTimeInterval(120); box.front = MeetingApps.defaultIDs.first; poll(); XCTAssertEqual(bus.meetingReason(at: now), .meetingApp); box.front = nil
        now = now.addingTimeInterval(120); box.focus = true; poll(); XCTAssertNil(bus.meetingReason(at: now), "专注默认关")
        var on = s; on.focus = true
        bus.poll(now: now, settings: on); XCTAssertEqual(bus.meetingReason(at: now), .focus); box.focus = false
        now = now.addingTimeInterval(120); box.cal = true; bus.poll(now: now, settings: on); XCTAssertNil(bus.meetingReason(at: now), "日历忙：接口在，默认关，0.37 才有真读取")
        var cal = on; cal.calendarBusy = true
        bus.poll(now: now, settings: cal); XCTAssertEqual(bus.meetingReason(at: now), .calendarBusy)
    }

    func testPerSignalSwitchesTurnReadingOffImmediately() {
        let box = Box(); box.mic = true; box.mirror = true
        let bus = SystemSignalBus(readers: readers(box: box))
        var s = AutoPauseSettings()
        bus.poll(now: date(10), settings: s)
        XCTAssertEqual(bus.meetingReason(at: date(10)), .call)
        s.call = false
        bus.apply(s)       // 关掉麦克风这一项：立刻清掉，不用等下一次读取
        XCTAssertEqual(bus.meetingReason(at: date(10)), .mirror)
        s.mirror = false; bus.apply(s)
        XCTAssertNil(bus.meetingReason(at: date(10, 0, 1)))
    }

    func testMeetingAppFrontOnlyCountsListedApps() {
        let box = Box(); box.front = "com.example.notes"
        let bus = SystemSignalBus(readers: readers(box: box))
        var s = AutoPauseSettings()
        bus.poll(now: date(10), settings: s); XCTAssertNil(bus.meetingReason(at: date(10)))
        s.meetingApps.append("com.example.notes")
        bus.poll(now: date(10, 0, 15), settings: s); XCTAssertEqual(bus.meetingReason(at: date(10, 0, 15)), .meetingApp, "名单可编辑")
    }

    // MARK: 恢复：开会类信号消失 60 秒后才算结束

    func testMeetingEndsOnlySixtySecondsAfterTheSignalDisappears() {
        let box = Box(); box.mic = true
        let bus = SystemSignalBus(readers: readers(box: box))
        let s = AutoPauseSettings()
        let t0 = date(10)
        bus.poll(now: t0, settings: s)                               // 最后一次读到「在通话」
        box.mic = false
        let after: [(Int, Bool)] = [(0, true), (15, true), (45, true), (59, true), (60, false), (61, false), (120, false)]
        for (sec, expected) in after {
            let now = t0.addingTimeInterval(TimeInterval(sec))
            bus.poll(now: now, settings: s)
            XCTAssertEqual(bus.meetingActive(at: now), expected, "信号消失后第 \(sec) 秒")
        }
        // 恢复期里预计的解除时间 = 最后一次读到 + 60 秒
        box.mic = true; bus.poll(now: t0.addingTimeInterval(200), settings: s); box.mic = false
        XCTAssertNil(bus.meetingResumeTime(at: t0.addingTimeInterval(200)), "还读得到：不知道什么时候结束")
        bus.poll(now: t0.addingTimeInterval(215), settings: s)
        XCTAssertEqual(bus.meetingResumeTime(at: t0.addingTimeInterval(215)), t0.addingTimeInterval(260))
        // 两个信号接力：A 消失后 B 接上，算一场，直到最后一个消失满 60 秒
        let box2 = Box(); box2.mic = true
        let b2 = SystemSignalBus(readers: readers(box: box2))
        b2.poll(now: t0, settings: s); box2.mic = false; box2.mirror = true
        b2.poll(now: t0.addingTimeInterval(30), settings: s); box2.mirror = false
        b2.poll(now: t0.addingTimeInterval(45), settings: s)
        XCTAssertTrue(b2.meetingActive(at: t0.addingTimeInterval(89)))
        XCTAssertFalse(b2.meetingActive(at: t0.addingTimeInterval(90)))
    }

    func testSignalCatalogIsOpenAndCoversEveryReason() {
        let raw = PauseReason.allCases.map(\.rawValue)
        XCTAssertEqual(Set(raw), ["asleep", "locked", "screensaver", "manual", "call", "mirror", "fullscreen", "display_assertion", "meeting_app", "focus", "calendar_busy", "quiet", "hours", "workday"])
        for r in PauseReason.allCases { XCTAssertFalse(SignalCatalog.label(r).isEmpty, r.rawValue); XCTAssertNotEqual(SignalCatalog.label(r), r.rawValue) }
        XCTAssertEqual(SignalCatalog.label(.call), L("已暂停：正在通话"))
        XCTAssertEqual(SignalCatalog.label(.locked), L("屏幕已锁定"), "老原因的文字一字不变")
        XCTAssertEqual(SignalCatalog.label(PauseReason("future")), "future", "开放：没登记的类别不崩")
        // 遥测值域：已登记的原样记，没登记的记 other；只记类别
        XCTAssertEqual(TelemetryEvent.healthPause(reason: .call).properties["reason"] as? String, "call")
        XCTAssertEqual(TelemetryEvent.healthPause(reason: .displayAssertion).properties["reason"] as? String, "display_assertion")
        XCTAssertEqual(TelemetryEvent.healthPause(reason: PauseReason("Zoom.us")).properties["reason"] as? String, "other")
        XCTAssertEqual(Set(TelemetryEvent.healthPause(reason: .call).properties.keys), ["reason"])
        XCTAssertTrue(["call", "mirror", "fullscreen", "display_assertion", "meeting_app", "focus", "manual", "locked"].allSatisfy { SignalCatalog.telemetryNames.contains($0) })
    }

    func testMeetingAppsDataFileIsOnlyBundleIDs() throws {
        XCTAssertGreaterThanOrEqual(MeetingApps.defaultIDs.count, 8)
        let rx = try NSRegularExpression(pattern: #"^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$"#)
        for id in MeetingApps.defaultIDs { XCTAssertNotNil(rx.firstMatch(in: id, range: NSRange(location: 0, length: id.utf16.count)), id) }
        XCTAssertEqual(Set(MeetingApps.defaultIDs).count, MeetingApps.defaultIDs.count)
    }

    func testBusEventsForAudioAndAppearance() {
        let bus = SystemSignalBus()
        var got: [SignalEvent] = []
        let token = bus.subscribe { got.append($0) }
        bus.post(.audioDevicesChanged); bus.post(.appearanceChanged)
        bus.unsubscribe(token); bus.post(.audioDevicesChanged)
        XCTAssertEqual(got, [.audioDevicesChanged, .appearanceChanged])
    }

    // MARK: 提醒中心：喝水在开会时自动安静（信号 v2 生效）

    private func tempStore() -> HealthStore { HealthStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("card35-\(UUID().uuidString)", isDirectory: true)) }

    @MainActor private final class Rig {
        let center: ReminderCenter
        var clock: Date
        let box = Box()
        var posted: [OutgoingNotification] = []
        var suppressed: [OutgoingNotification] = []
        var events: [TelemetryEvent] = []
        init(start: Date, cal: Calendar, store: HealthStore) {
            clock = start
            var r = SignalReaders(); r.ownPID = 1
            let box = self.box
            r.micInUse = { box.mic }; r.mirrored = { box.mirror }; r.frontFullscreen = { box.full }; r.frontBundleID = { box.front }
            let bus = SystemSignalBus(readers: r)
            center = ReminderCenter(store: store, now: { start }, calendar: cal, bus: bus, gate: NotificationGate())
            center.now = { [unowned self] in self.clock }
            center.idle = { 0 }
            center.isHealthLoaded = { true }; center.isTimerLoaded = { true }
            center.isWorkday = { _ in true }
            center.track = { [unowned self] in self.events.append($0) }
            center.gate.poster = { [unowned self] in self.posted.append($0) }
            center.gate.onSuppressed = { [unowned self] in self.suppressed.append($0) }
            center.refresh()
        }
        func run(to end: Date) { while clock < end { clock = clock.addingTimeInterval(15); center.tick() } }
    }

    func testWaterReminderStaysQuietDuringACallAndComesBackAfterwards() {
        let rig = Rig(start: date(10), cal: cal, store: tempStore())
        rig.center.setRuleEnabled(.water, true)
        rig.center.modify { $0.water.intervalMinutes = 15 }
        // 没有会议的对照：10:00 起算，15 分钟到点 → 10:15:00 响
        let control = Rig(start: date(10), cal: cal, store: tempStore())
        control.center.setRuleEnabled(.water, true); control.center.modify { $0.water.intervalMinutes = 15 }
        control.run(to: date(10, 30))
        XCTAssertEqual(control.posted.count, 1)
        // 10:05～10:19:45 在通话
        rig.run(to: date(10, 5))
        rig.box.mic = true
        rig.run(to: date(10, 19, 45))
        XCTAssertTrue(rig.posted.isEmpty, "通话中一条也不出")
        XCTAssertEqual(rig.center.snapshot.pausedReason, .call)
        XCTAssertTrue(rig.events.contains(.healthPause(reason: .call)))
        rig.box.mic = false
        rig.run(to: date(10, 20, 30))
        XCTAssertEqual(rig.center.snapshot.pausedReason, .call, "信号消失后还有 60 秒恢复期（最后一次读到是 10:19:45）")
        // 0.53.1（卡 58）：开会类不碰计时、照常累计。10:15 满 15 分钟时正在通话，信号消失后总线再保持 60 秒（10:20:45 解除），解除后过 60 秒（10:21:45）才出
        // （卡 55 的旧断言：冻结，通话前已累计 5 分钟，恢复后再攒 10 分钟 = 10:30:45 才到点）
        rig.run(to: date(10, 21, 30))
        XCTAssertTrue(rig.posted.isEmpty, "解除后还要等 60 秒才出：10:21:45")
        rig.run(to: date(10, 22))
        XCTAssertEqual(rig.posted.count, 1)
        XCTAssertEqual(rig.posted.first?.title, L("喝杯水"))
        XCTAssertFalse(rig.posted[0].quiet)
        // 过后不补发：会议期间到点的那一条没有被攒着（下一条 10:21:45 + 15 分钟 = 10:36:45；卡 58 前是 10:31 + 15 分钟，核到 10:40）
        rig.run(to: date(10, 36))
        XCTAssertEqual(rig.posted.count, 1)
    }

    // MARK: 打扰策略逐格

    func testDisturbPolicyEveryCell() {
        let states: [(String, DisturbState)] = [
            ("平时", .calm),
            ("开会 / 投屏 / 全屏 / 专注", DisturbState(meeting: true)),
            ("夜间静默", DisturbState(quiet: true)),
            ("时段外", DisturbState(outsideHours: true)),
            ("非工作日", DisturbState(notWorkday: true)),
            ("开会又夜间", DisturbState(meeting: true, quiet: true)),
        ]
        // 期望表（系统设计第四节第 1 条）：[环境类, 用户设定类, 用户刚动手的] 的结论
        let expected: [String: [DisturbVerdict]] = [
            "平时": [.show, .show, .show],
            "开会 / 投屏 / 全屏 / 专注": [.suppress, .quiet, .show],
            "夜间静默": [.suppress, .quiet, .show],
            "时段外": [.suppress, .show, .show],
            "非工作日": [.suppress, .show, .show],
            "开会又夜间": [.suppress, .quiet, .show],
        ]
        for (name, st) in states {
            for (i, cls) in [DisturbClass.ambient, .userSet, .userAction].enumerated() {
                let d = DisturbPolicy.decide(cls, st, soundOptedIn: true)
                XCTAssertEqual(d.verdict, expected[name]![i], "\(cls) · \(name)")
                // 柔光和遮罩只属于环境类，并且只有「出」的时候才有
                XCTAssertEqual(d.allowGlow || d.allowScrim, cls == .ambient && d.verdict == .show, "\(cls) · \(name) 柔光 / 遮罩")
                // 声音只能逐条打开；安静通知和不出的一律没有
                XCTAssertEqual(d.allowSound, d.verdict == .show, "\(cls) · \(name) 声音")
                XCTAssertFalse(DisturbPolicy.decide(cls, st, soundOptedIn: false).allowSound, "默认不出声 \(cls) · \(name)")
            }
        }
    }

    // MARK: 所有通知出门前都过它

    func testEveryNotificationGoesThroughTheGate() {
        let rig = Rig(start: date(10), cal: cal, store: tempStore())
        rig.center.modify { $0.softSound = true }
        // 稍后提醒（用户设定类）：开会时照出，但只出安静通知，没有声音
        rig.center.createLater(text: "关火", due: date(10, 10))
        rig.box.mic = true
        rig.run(to: date(10, 11))
        XCTAssertEqual(rig.posted.count, 1)
        XCTAssertTrue(rig.posted[0].quiet, "开会：改成安静通知")
        XCTAssertFalse(rig.posted[0].sound)
        XCTAssertEqual(rig.posted[0].disturb, .userSet)
        XCTAssertEqual(rig.center.gate.log.last?.verdict, .quiet)
        // 平时：同样一条稍后提醒照常出，softSound 开着就响一下
        let calm = Rig(start: date(10), cal: cal, store: tempStore())
        calm.center.modify { $0.softSound = true }
        calm.center.createLater(text: "关火", due: date(10, 10))
        calm.run(to: date(10, 11))
        XCTAssertEqual(calm.posted.count, 1)
        XCTAssertFalse(calm.posted[0].quiet); XCTAssertTrue(calm.posted[0].sound)
        // 夜间静默：用户设定类照出安静通知；环境类被拦（过后不补发）
        let night = Rig(start: date(23), cal: cal, store: tempStore())
        night.center.createLater(text: "起夜", due: date(23, 5))
        night.run(to: date(23, 6))
        XCTAssertEqual(night.posted.count, 1); XCTAssertTrue(night.posted[0].quiet)
        let gate = NotificationGate()
        var out: [OutgoingNotification] = [], dropped: [OutgoingNotification] = []
        gate.state = { DisturbState(meeting: true) }
        gate.poster = { out.append($0) }; gate.onSuppressed = { dropped.append($0) }
        gate.send(OutgoingNotification(id: "a", title: "喝杯水", body: "", disturb: .ambient))
        gate.send(OutgoingNotification(id: "u", title: "计时器到点", body: "", disturb: .userAction))
        XCTAssertEqual(dropped.map(\.id), ["a"], "环境类被拦")
        XCTAssertEqual(out.map(\.id), ["u"]); XCTAssertFalse(out[0].quiet, "计时器到点：照旧")
    }

    func testNoModuleBypassesTheGateInSources() throws {
        // 与 foundation_guard.sh 同一条规则的单测版：App 和 Kit 里除出口本身外，没有直接 add 系统通知的地方
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var hits: [String] = []
        for dir in ["App", "Kit/Sources/NextStepKit"] {
            let en = FileManager.default.enumerator(at: root.appendingPathComponent(dir), includingPropertiesForKeys: nil)
            while let next = en?.nextObject() {
                guard let u = next as? URL, u.pathExtension == "swift", u.lastPathComponent != "NotificationOutlet.swift" else { continue }
                let text = try String(contentsOf: u, encoding: .utf8)
                for (i, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                    let code = line.components(separatedBy: "//").first ?? ""
                    if code.contains("UNUserNotificationCenter.current().add(") || code.contains(".add(UNNotificationRequest") { hits.append("\(u.lastPathComponent):\(i + 1)") }
                }
            }
        }
        XCTAssertEqual(hits, [])
    }
}
