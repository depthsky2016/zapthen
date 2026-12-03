import XCTest
@testable import NextStepKit

/// 0.52.1（卡 55）：健康提醒的暂停只冻结不清零 + 聊天兼会议的 App 要开麦才算开会 + 遥测 health_fired / health_day.pauses / top_reason。
/// 0.53.1（卡 58）：计时模型改成「人在不在」，开会类信号不碰计时（照常累计、到点被挡住就顺延）、没有 maxFreeze；锁屏不再无条件清零。下面几条断言按新模型改写，旧断言在各条注释里。
/// 时钟、信号、存储全是假的；不碰系统状态、不发任何真实事件。
@MainActor
final class Card55Tests: XCTestCase {
    private let cal = Card31EngineTests.cal
    private func d(_ h: Int, _ m: Int = 0, day: Int = 30) -> Date { cal.date(from: DateComponents(year: 2026, month: 10, day: day, hour: h, minute: m))! }
    private func at(_ h: Int, _ m: Int = 0, _ s: Int = 0) -> TimeInterval { Card31EngineTests.at(h, m, s) }

    /// 测试用的可控信号：reason 非 nil 就挡住
    private final class Switch: PauseSignal {
        var reason: PauseReason?
        func reason(at now: Date, calendar: Calendar) -> PauseReason? { reason }
    }

    private func sim(sit: Int = 45) -> (Card31EngineTests.Sim, Switch, SystemStateSignal) {
        let s = Card31EngineTests.Sim(sit: sit)
        let sw = Switch(), sys = SystemStateSignal()
        s.eng.signals = PauseSignals([sys, sw, ScheduleSignal(settings: s.eng.settings)])
        return (s, sw, sys)
    }

    // MARK: A.4 引擎

    /// 45 分钟里穿插 20 次 15～120 秒的开会类暂停（轮流 meeting_app / call / fullscreen）：仍按「用满 45 分钟」提醒，不被清零
    /// 卡 58 改写：开会类不碰计时，累计照走。旧断言「到点 = 开始 + 45 分钟 + 其间被挡住的时间（冻结）」→ 新断言「到点 = 开始 + 45 分钟（9:45），遇上挡住就顺延到解除后 60 秒内」
    func testTwentyShortMeetingPausesStillFireOnTime() {
        let (s, sw, _) = sim()
        let reasons: [PauseReason] = [.meetingApp, .call, .fullscreen]
        // 第 k 次暂停：开始 9:00 + 100 + 130k 秒，持续 15 + (k % 8) × 15 秒（15～120）
        func window(_ k: Int) -> (TimeInterval, TimeInterval) { let b = at(9) + 100 + 130 * Double(k); return (b, b + 15 + Double(k % 8) * 15) }
        s.run(from: at(9), to: at(11)) { t in
            sw.reason = (0..<20).first { let w = window($0); return t >= w.0 && t < w.1 }.map { reasons[$0 % 3] }
            return 0
        }
        let fire = s.fires.first?.t
        XCTAssertNotNil(fire, "20 次短暂停没有把计时清零，45 分钟用满照常提醒")
        if let f = fire {
            XCTAssertGreaterThanOrEqual(f, at(9) + 2700, "不会早于 9:45")
            XCTAssertLessThanOrEqual(f, at(9) + 2700 + 120 + ReminderEngine.settle + 15, "9:45 恰好被挡住最多顺延到：那次暂停结束 + 60 秒")
        }
    }

    /// 锁屏 1 分钟：人没走，不清零（卡 58 改写；旧断言「锁屏清零，从解锁起重新算 45 分钟」）。锁屏 6 分钟（≥ 久坐休息阈值 5 分钟）才清零
    func testLockedUnderRestMinutesKeepsCountAndSixMinutesResets() {
        let (s, _, sys) = sim()
        s.run(from: at(9), to: at(11, 30)) { t in
            sys.locked = t >= self.at(9, 30) && t < self.at(9, 31)
            return 0
        }
        XCTAssertEqual(s.fires.first?.t ?? 0, at(9) + 2700, accuracy: 20, "锁屏 1 分钟不清零，9:45 照常到点")
        let (k, _, ksys) = sim()
        k.run(from: at(9), to: at(11, 30)) { t in
            ksys.locked = t >= self.at(9, 30) && t < self.at(9, 36)
            return 0
        }
        XCTAssertEqual(k.fires.first?.t ?? 0, at(9, 36) + 2700, accuracy: 45, "锁屏 6 分钟：久坐清零，从解锁起重新算 45 分钟")
    }

    /// 开会类挡住多久都不清零（卡 58 改写；旧断言：maxFreeze = 2 小时，单次挡住超过 2 小时清零）。
    /// 挡住期间不提醒；挡了 2 小时 10 分钟，9:45 的到点顺延到解除后 60 秒
    func testLongMeetingBlockNeverResets() {
        let (s, sw, _) = sim()
        s.run(from: at(9), to: at(14)) { t in
            sw.reason = (t >= self.at(9, 10) && t < self.at(11, 20)) ? .meetingApp : nil
            return 0
        }
        XCTAssertFalse(s.fires.contains { $0.t < self.at(11, 20) }, "挡住期间不提醒")
        XCTAssertEqual(s.fires.first?.t ?? 0, at(11, 20) + ReminderEngine.settle, accuracy: 20, "开了 2 小时的会：到点早就满了，解除后过 60 秒立刻提醒")

        let (k, kw, _) = sim()
        k.run(from: at(9), to: at(14)) { t in
            kw.reason = (t >= self.at(9, 10) && t < self.at(10, 40)) ? .meetingApp : nil
            return 0
        }
        XCTAssertEqual(k.fires.first?.t ?? 0, at(10, 40) + ReminderEngine.settle, accuracy: 20, "挡了 1 小时 30 分钟：同样解除后 60 秒提醒")
    }

    /// 开会类挡住期间照常累计（卡 58 改写；旧断言「冻结：暂停前用了 20 分钟，暂停 30 分钟，解除后只需再用 25 分钟」）。
    /// 9:20～9:50 开会，9:45 到点被挡住，9:50 解除后 60 秒提醒
    func testMeetingKeepsCountingWhilePaused() {
        let (s, sw, _) = sim()
        s.run(from: at(9), to: at(11)) { t in
            sw.reason = (t >= self.at(9, 20) && t < self.at(9, 50)) ? .fullscreen : nil
            return 0
        }
        XCTAssertFalse(s.fires.contains { $0.t < self.at(9, 50) }, "挡住期间不提醒")
        XCTAssertEqual(s.fires.first?.t ?? 0, at(9, 50) + ReminderEngine.settle, accuracy: 20, "9:45 到点时被挡住，9:50 解除后 60 秒提醒")
    }

    /// 冻结期间到点：解除后过 settle 就提醒
    func testDueDuringFreezeFiresAfterSettle() {
        let (s, sw, _) = sim(sit: 20)
        s.run(from: at(9), to: at(10)) { t in
            sw.reason = (t >= self.at(9, 19) && t < self.at(9, 40)) ? .meetingApp : nil
            return 0
        }
        XCTAssertEqual(s.fires.first?.t ?? 0, at(9, 40) + ReminderEngine.settle, accuracy: 20, "9:20 到点时正被挡住，9:40 解除后过 60 秒就提醒")
    }

    /// 开会类挡住期间空闲够久：照旧清零（人真的离开了）。0.54.0 改写：空闲 9:25～9:41 涨到 16 分钟，≥ 15 分钟时清零，9:41 回来后从头算，9:41 + 45 分钟到点
    func testIdleStillResetsWhileFrozen() {
        let (s, sw, _) = sim()
        s.run(from: at(9), to: at(11)) { t in
            sw.reason = (t >= self.at(9, 20) && t < self.at(9, 45)) ? .fullscreen : nil
            // 暂停的 9:25 起，人离开 16 分钟
            if t >= self.at(9, 25) && t < self.at(9, 41) { return t - self.at(9, 25) + 15 }
            return 0
        }
        XCTAssertEqual(s.fires.first?.t ?? 0, at(9, 41) + 2700, accuracy: 30, "空闲够久清零了：回来后重新攒 45 分钟")
    }

    // MARK: B 会议 App 分类

    func testChatMeetingAppsNeedMicOthersOnlyNeedFront() {
        XCTAssertTrue(MeetingApps.requiresMicIDs.contains("com.electron.lark"))
        for id in ["com.alibaba.DingTalkMac", "com.tencent.WeWorkMac", "com.microsoft.teams2", "com.microsoft.teams", "Cisco-Systems.Spark", "com.cisco.webexmeetingsapp"] { XCTAssertTrue(MeetingApps.requiresMicIDs.contains(id), id) }
        for id in ["us.zoom.xos", "com.tencent.meeting", "com.apple.FaceTime", "com.apple.iWork.Keynote", "com.microsoft.Powerpoint", "com.obsproject.obs-studio"] { XCTAssertFalse(MeetingApps.requiresMicIDs.contains(id), id) }
        XCTAssertTrue(MeetingApps.requiresMicIDs.isSubset(of: Set(MeetingApps.defaultIDs)), "类别名单里的都在默认名单里")

        var front: String? = nil, mic = false
        var r = SignalReaders()
        r.frontBundleID = { front }
        r.micInUse = { mic }
        let bus = SystemSignalBus(readers: r)
        var s = AutoPauseSettings()
        s.call = false   // 隔离出「会议 App」这一个信号（打开时麦克风本身就是「通话」）
        s.meetingApps.append("com.example.custom")
        let t = d(10)
        func reason() -> PauseReason? { bus.poll(now: t, settings: s); return bus.meetingReason(at: t) }

        front = "com.electron.lark"; mic = false
        XCTAssertNil(reason(), "飞书在前台、麦克风空闲：只是在聊天，不算开会")
        mic = true
        XCTAssertEqual(reason(), .meetingApp, "飞书在前台且麦克风在用：算开会")
        front = "us.zoom.xos"; mic = false; bus.forget(.meetingApp)
        XCTAssertEqual(reason(), .meetingApp, "Zoom 在前台、麦克风空闲：算（纯会议 App 在前台即算）")
        front = "com.example.custom"; bus.forget(.meetingApp)
        XCTAssertEqual(reason(), .meetingApp, "用户自己加的 App 默认在前台即算")
        front = "com.apple.Safari"; bus.forget(.meetingApp)
        XCTAssertNil(reason())
    }

    // MARK: C 遥测

    func testTelemetryHealthFiredAndDayFieldsAreWhitelisted() {
        let fired = TelemetryEvent.healthFired(kinds: [.water, .sit]).properties
        XCTAssertEqual(Set(fired.keys), ["kinds"])
        XCTAssertEqual(fired["kinds"] as? String, "sit+water", "排序后用 + 连接，只记规则种类")
        XCTAssertEqual(TelemetryEvent.healthFired(kinds: [ReminderKind(id: "我的自定义提醒")]).properties["kinds"] as? String, "other", "不认识的种类不带原文")
        XCTAssertEqual(TelemetryEvent.healthFired(kinds: [.water]).name, "health_fired")
        XCTAssertEqual(TelemetryEvent.allowedKeys["health_fired"], ["kinds"])

        let day = TelemetryEvent.healthDay(enabledRules: 3, nudges: 2, pausedShare: .mid, pauses: .some, topReason: .meetingApp).properties
        XCTAssertEqual(Set(day.keys), ["enabled_rules", "nudges", "paused_share", "pauses", "top_reason", "max_streak"])
        XCTAssertEqual(day["pauses"] as? String, "6-20")
        XCTAssertEqual(day["top_reason"] as? String, "meeting_app")
        for k in day.keys { XCTAssertTrue(TelemetryEvent.allowedKeys["health_day"]!.contains(k), k) }
        // top_reason 只取信号目录里的名字：App 名 / bundle id 一律记 other；没有暂停记 none
        for junk in ["com.electron.lark", "飞书", "https://a.com"] {
            XCTAssertEqual(TelemetryEvent.healthDay(enabledRules: 1, nudges: 0, pausedShare: .high, pauses: .lots, topReason: PauseReason(junk)).properties["top_reason"] as? String, "other", junk)
        }
        XCTAssertEqual(TelemetryEvent.healthDay(enabledRules: 1, nudges: 0, pausedShare: .zero).properties["top_reason"] as? String, "none")
        XCTAssertEqual(TelemetryEvent.healthDay(enabledRules: 1, nudges: 0, pausedShare: .zero).properties["pauses"] as? String, "0")
        // 分档
        let cases: [(Int, String)] = [(0, "0"), (1, "1-5"), (5, "1-5"), (6, "6-20"), (20, "6-20"), (21, "21-50"), (50, "21-50"), (51, "50+")]
        for (n, want) in cases { XCTAssertEqual(TelemetryEvent.PauseCountBucket(count: n).rawValue, want, "\(n)") }
        XCTAssertEqual(Set(TelemetryEvent.PauseCountBucket.allCases.map(\.rawValue)), ["0", "1-5", "6-20", "21-50", "50+"])
    }

    @MainActor private final class Rig {
        let center: ReminderCenter
        var clock: Date
        var events: [TelemetryEvent] = []
        var reason: PauseReason?
        let box = Box()
        init(start: Date, cal: Calendar) {
            clock = start
            let store = HealthStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("card55-\(UUID().uuidString)", isDirectory: true))
            var r = SignalReaders()
            r.micInUse = { [box] in box.mic }
            r.frontFullscreen = { [box] in box.fullscreen }
            let bus = SystemSignalBus(readers: r)
            center = ReminderCenter(store: store, now: { start }, calendar: cal, bus: bus)
            center.now = { [unowned self] in self.clock }
            center.idle = { 0 }
            center.isHealthLoaded = { true }
            center.isTimerLoaded = { false }
            center.deliver = { _ in }
            center.track = { [unowned self] in self.events.append($0) }
            center.isWorkday = { _ in true }
            center.refresh()
        }
        func run(to end: Date) {
            while clock < end { clock = clock.addingTimeInterval(15); box.mic = reason == .call; box.fullscreen = reason == .fullscreen; center.tick() }
        }
    }
    private final class Box { var mic = false, fullscreen = false }

    /// 提醒真的发出时记一条 health_fired；次日补报的 health_day 带当天暂停次数档位与时长最长的原因
    func testFiredEventAndDayPauseSummary() {
        let rig = Rig(start: d(9), cal: cal)
        rig.center.setRuleEnabled(.sit, true)
        // 9:00 起每 5 分钟读到 1 分钟麦克风或全屏（总线再保持 60 秒），call 占三分之二
        var t = d(9)
        var n = 0
        while t < d(12) {
            rig.reason = nil; rig.run(to: t.addingTimeInterval(240))
            rig.reason = n % 3 == 0 ? .fullscreen : .call; rig.run(to: t.addingTimeInterval(300))
            t = t.addingTimeInterval(300); n += 1
        }
        rig.reason = nil
        let fired = rig.events.compactMap { e -> [ReminderKind]? in if case .healthFired(let k) = e { k } else { nil } }
        XCTAssertGreaterThan(fired.count, 0, "暂停频繁也照样发出提醒")
        XCTAssertTrue(fired.allSatisfy { $0 == [.sit] })
        XCTAssertEqual(rig.center.engine.today(rig.clock).sitNudges, fired.count, "health_fired 与引擎记的提醒次数一一对应")
        rig.run(to: d(0, 1, day: 31))
        let days = rig.events.compactMap { e -> (TelemetryEvent.PauseCountBucket, PauseReason?)? in if case .healthDay(_, _, _, let p, let r, _) = e { (p, r) } else { nil } }
        XCTAssertEqual(days.count, 1)
        XCTAssertEqual(days.first?.0, .many, "9:00～12:00 36 次暂停 → 21-50 档")
        XCTAssertEqual(days.first?.1, .call, "call 挡的时间最长")
    }

    func testHealthDayPauseFieldsRoundTripAndOldFilesStillLoad() throws {
        var day = HealthDay(day: "2026-10-30")
        day.pauseCount = 7; day.pauseSecondsByReason = ["call": 120, "fullscreen": 30]
        let again = try JSONDecoder().decode(HealthDay.self, from: JSONEncoder().encode(day))
        XCTAssertEqual(again.pauseCount, 7)
        XCTAssertEqual(again.pauseSecondsByReason["call"], 120)
        let old = try JSONDecoder().decode(HealthDay.self, from: Data(#"{"day":"2026-10-29","cups":3,"watchedSeconds":100,"pausedSeconds":10}"#.utf8))
        XCTAssertEqual(old.pauseCount, 0)
        XCTAssertTrue(old.pauseSecondsByReason.isEmpty)
    }
}
