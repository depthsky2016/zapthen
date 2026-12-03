import XCTest
@testable import NextStepKit

/// 0.31.0（卡 31）：提醒引擎。每个场景的时刻都和 `scripts/verify_reminder_engine.py`（独立复算）逐条对上。纯逻辑，假时钟、假空闲，不碰系统通知和真实磁盘。
final class Card31EngineTests: XCTestCase {
    static let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Shanghai")!; return c }()
    static let base = cal.date(from: DateComponents(year: 2026, month: 10, day: 30))!      // 周五 00:00

    /// 当天第 h:m:s（day = 1 是次日）
    static func at(_ h: Int, _ m: Int = 0, _ s: Int = 0, day: Int = 0) -> TimeInterval { TimeInterval(day * 86400 + h * 3600 + m * 60 + s) }

    struct Fire: Equatable { var t: TimeInterval; var kinds: [ReminderKind] }

    final class Sim {
        let eng: ReminderEngine
        var fires: [Fire] = []
        var naturals: [TimeInterval] = []
        var prompts: [(t: TimeInterval, kind: ReminderKind, minutes: Int)] = []
        var missed: [(ReminderKind, TimeInterval)] = []
        var paused: [PauseReason] = []

        init(water: Int? = nil, sit: Int? = nil, quiet: Bool = true) {
            var s = HealthSettings()
            if let w = water { s.water.enabled = true; s.water.intervalMinutes = w }
            if let v = sit { s.sit.enabled = true; s.sit.intervalMinutes = v }
            s.quietEnabled = quiet
            eng = ReminderEngine(settings: s, calendar: Card31EngineTests.cal)
            eng.signals = PauseSignals([ScheduleSignal(settings: s)])
        }

        func date(_ t: TimeInterval) -> Date { Card31EngineTests.base.addingTimeInterval(t) }

        func tick(_ t: TimeInterval, idle: TimeInterval, responder: ((Sim, TimeInterval, [ReminderKind]) -> Void)? = nil) {
            for e in eng.tick(now: date(t), idle: idle) {
                switch e {
                case .nudge(let n): fires.append(Fire(t: t, kinds: n.kinds)); responder?(self, t, n.kinds)
                case .naturalRest: naturals.append(t)
                case .missed(let k): missed.append((k, t))
                case .retunePrompt(let k, let m): prompts.append((t, k, m))
                case .paused(let r): paused.append(r)
                default: break
                }
            }
        }

        func snooze(_ kinds: [ReminderKind], _ t: TimeInterval) {
            for e in eng.respond(.snooze, kinds: kinds, now: date(t)) { if case .retunePrompt(let k, let m) = e { prompts.append((t, k, m)) } }
        }

        /// idle(t) == nil：这一刻机器睡着，不 tick
        func run(from: TimeInterval, to: TimeInterval, idle: (TimeInterval) -> TimeInterval?, responder: ((Sim, TimeInterval, [ReminderKind]) -> Void)? = nil) {
            var t = from
            while t <= to { if let i = idle(t) { tick(t, idle: i, responder: responder) }; t += 15 }
        }
    }

    private func at(_ h: Int, _ m: Int = 0, _ s: Int = 0, day: Int = 0) -> TimeInterval { Self.at(h, m, s, day: day) }

    // MARK: S1 合盖

    func testWaterReclocksAfterLidClosed() {
        let s = Sim(water: 60)
        s.run(from: at(9), to: at(13)) { t in (t > self.at(9, 40) && t < self.at(10, 10)) ? nil : 0 }
        XCTAssertEqual(s.fires.first { $0.t > self.at(9, 40) }?.t, at(10, 30), "0.54.0：合盖 30 分钟只冻结不清零，接着累计，10:30 到点；不补发 10:00 那条")
        let base = Sim(water: 60)
        base.run(from: at(9), to: at(13)) { _ in 0 }
        XCTAssertEqual(base.fires.first?.t, at(10), "对照：不合盖 10:00")
    }

    // MARK: S2 久坐离开 5:00 / 4:59
    // 卡 58 改写：离开期间也按真实时间累计，所以人从 9:30 起离开（离开前已连续用 30 分钟），不再像旧模型那样从 9:44 起离开
    // （旧模型空闲超过 60 秒就停止累计，9:44 离开 5:00 → 9:49 自然休息、10:34 到点；新模型 9:45 就已经满 45 分钟，会在离开期间到点）

    private func away(_ T: TimeInterval) -> (TimeInterval) -> TimeInterval? {
        { t in t <= self.at(9, 30) ? 0 : (t <= self.at(9, 30) + T ? t - self.at(9, 30) : 0) }
    }

    func testSitRestAtExactlyFiveMinutesClears() {
        let s = Sim(sit: 45)
        // 0.54.0：只是键鼠空闲是弱信号，要到休息阈值的 3 倍（15 分钟）才算离开
        s.run(from: at(9), to: at(12), idle: away(900))
        XCTAssertEqual(s.naturals, [at(9, 45)], "空闲 15:00：记一次自然休息，不弹提示")
        XCTAssertEqual(s.fires.first?.t, at(10, 30), "清零后重新用满 45 分钟")
    }

    func testSitAtFourFiftyNineKeepsStreak() {
        let s = Sim(sit: 45)
        s.run(from: at(9), to: at(12), idle: away(299))
        XCTAssertTrue(s.naturals.isEmpty)
        XCTAssertEqual(s.fires.first?.t, at(9, 45), "空闲 4:59 不算休息，累计接着走，9:45 满 45 分钟")
    }

    // MARK: S3 合并与顺延

    func testSimultaneousDueMergesIntoOneSitFirst() {
        let s = Sim(water: 60, sit: 60)
        s.run(from: at(9), to: at(11)) { _ in 0 }
        XCTAssertEqual(s.fires.first, Fire(t: at(10), kinds: [.sit, .water]))
        let n = ReminderCenter.notice(for: Nudge(id: "x", kinds: [.sit, .water], sitMinutes: 60, cups: 2, goal: 8, at: Date()), settings: HealthSettings())
        XCTAssertEqual(n.category, .merged)
        XCTAssertFalse(n.sound, "默认不出声")
        XCTAssertEqual(n.body, L("站起来走走，顺便喝杯水"))
    }

    func testMinGapDefersTheLaterRuleNotDropsIt() {
        let s = Sim(water: 60)
        var t = at(9)
        while t <= at(11, 30) {
            if t == at(9, 21) { s.eng.setEnabled(.sit, true) }
            s.tick(t, idle: 0); t += 15
        }
        XCTAssertEqual(s.fires.prefix(3).map(\.t), [at(10), at(10, 10), at(10, 55)])
        XCTAssertEqual(s.fires.prefix(2).map(\.kinds), [[.water], [.sit]], "久坐 10:06 到点，距喝水不满 10 分钟 → 推到 10:10")
    }

    // MARK: S4 稍后 / 无响应的退避

    func testThreeSnoozesRelaxIntervalAndAskOnce() {
        let s = Sim(water: 60)
        var n = 0
        s.run(from: at(9), to: at(14), idle: { _ in 0 }) { sim, t, kinds in n += 1; if n <= 3 { sim.snooze(kinds, t) } }
        XCTAssertEqual(s.fires.prefix(5).map(\.t), [at(10), at(10, 10), at(10, 20), at(10, 30), at(12)])
        XCTAssertEqual(s.prompts.count, 1, "只问一次")
        XCTAssertEqual(s.prompts.first?.t, at(10, 20))
        XCTAssertEqual(s.prompts.first?.minutes, 90, "60 × 1.5 = 90")
        XCTAssertEqual(s.fires[4].t - s.fires[3].t, 90 * 60)
    }

    /// 0.54.0：没响应不算躲避：用户没看到不等于提醒太勤，间隔不放宽，也不问
    func testIgnoredNudgesNeverRelax() {
        let s = Sim(water: 60)
        s.run(from: at(9), to: at(16)) { _ in 0 }
        XCTAssertEqual(s.fires.prefix(6).map(\.t), [at(10), at(11), at(12), at(13), at(14), at(15)])
        XCTAssertEqual(s.missed.prefix(3).map(\.1), [at(11), at(12), at(13)])
        XCTAssertTrue(s.prompts.isEmpty)
    }

    func testRetuneAnswers() {
        let s = Sim(water: 60)
        s.eng.memory[.water] = { var m = RuleMemory(); m.relaxed = true; m.asked = true; return m }()
        XCTAssertEqual(s.eng.effectiveSeconds(.water), 90 * 60)
        s.eng.respond(.retuneYes, kinds: [.water], now: s.date(0))
        XCTAssertEqual(s.eng.settings.water.intervalMinutes, 90, "改成每 90 分钟：设置里的间隔就是 90")
        XCTAssertFalse(s.eng.mem(.water).relaxed)
        s.eng.memory[.water] = { var m = RuleMemory(); m.relaxed = true; m.asked = true; return m }()
        s.eng.respond(.retuneNo, kinds: [.water], now: s.date(0))
        XCTAssertEqual(s.eng.settings.water.intervalMinutes, 90)
        XCTAssertFalse(s.eng.mem(.water).relaxed, "不用：回到设置里的间隔")
        XCTAssertEqual(ReminderEngine.relaxedMinutes(45), 70)
    }

    // MARK: S5 夜间静默跨午夜

    func testQuietHoursAcrossMidnight() {
        let a = Sim(water: 60)
        a.run(from: at(20, 50), to: at(23)) { _ in 0 }
        XCTAssertEqual(a.fires.first?.t, at(21, 50), "21:50 到点：正常响")
        let b = Sim(water: 60)
        b.run(from: at(21, 5), to: at(23)) { _ in 0 }
        XCTAssertTrue(b.fires.isEmpty, "22:05 到点：在静默里，不响")
        XCTAssertEqual(b.paused.first, .quietHours)
        let c = Sim(water: 60)
        c.run(from: at(21, 5), to: at(10, day: 1)) { _ in 0 }
        XCTAssertEqual(c.fires.first?.t, at(9, day: 1), "次日 08:00 解除后重新计时：09:00")
    }

    // MARK: 其余规则

    func testSnoozeAndSkipTodayAndDailyLimitAndGoal() {
        let s = Sim(water: 15)
        s.eng.settings.water.dailyLimit = 3
        s.run(from: at(9), to: at(12)) { _ in 0 }
        XCTAssertEqual(s.fires.count, 3, "每日上限")
        let g = Sim(water: 60)
        for _ in 0..<8 { g.eng.recordCup(now: g.date(at(9))) }
        g.run(from: at(9), to: at(13)) { _ in 0 }
        XCTAssertTrue(g.fires.isEmpty, "满 8 杯当天停提")
        XCTAssertEqual(g.eng.snapshot(now: g.date(at(9))).waterFull, true)
        let k = Sim(water: 60)
        k.run(from: at(9), to: at(10)) { _ in 0 }
        k.eng.respond(.skipToday, kinds: [.water], now: k.date(at(10)))
        k.run(from: at(10, 0, 15), to: at(20)) { _ in 0 }
        XCTAssertEqual(k.fires.count, 1, "今天不提醒：到午夜")
        k.run(from: at(0, day: 1), to: at(10, 30, day: 1)) { _ in 0 }
        XCTAssertGreaterThan(k.fires.count, 1, "次日恢复")
    }

    func testDoneRecordsCupAndResetsClock() {
        let s = Sim(water: 60)
        s.run(from: at(9), to: at(10)) { _ in 0 }
        s.eng.respond(.done, kinds: [.water], now: s.date(at(10)))
        XCTAssertEqual(s.eng.today(s.date(at(10))).cups, 1)
        s.run(from: at(10, 0, 15), to: at(11, 5)) { _ in 0 }
        XCTAssertEqual(s.fires.map(\.t), [at(10), at(11)])
    }

    func testSystemPauseResetsAndDoesNotCatchUp() {
        let s = Sim(water: 60)
        let system = SystemStateSignal()
        s.eng.signals = PauseSignals([system])
        s.run(from: at(9), to: at(9, 50)) { _ in 0 }
        system.locked = true
        s.run(from: at(9, 50, 15), to: at(10, 20)) { _ in 0 }
        system.locked = false
        s.run(from: at(10, 20, 15), to: at(12)) { _ in 0 }
        XCTAssertEqual(s.paused, [.locked])
        XCTAssertEqual(s.fires.first?.t, at(10, 21, 15), "0.54.0：喝水不因锁屏清零；到点时被挡住，解锁过 settle 出")
    }

    func testManualPauseAndSnapshotNextDue() {
        let s = Sim(water: 60)
        let manual = ManualPauseSignal()
        s.eng.signals = PauseSignals([manual])
        s.run(from: at(9), to: at(9, 30)) { _ in 0 }
        manual.until = s.date(at(10, 30))
        let snap = s.eng.snapshot(now: s.date(at(9, 30)))
        XCTAssertEqual(snap.pausedReason, .manual)
        XCTAssertEqual(snap.nextDue, s.date(at(11, 30)), "暂停到 10:30，解除后重新计时 60 分钟")
        s.run(from: at(9, 30, 15), to: at(12)) { _ in 0 }
        XCTAssertEqual(s.fires.first?.t, at(11, 30))
    }

    func testScheduleSignalWorkdayWindowAndWrap() {
        var set = HealthSettings()
        set.workdaysOnly = true
        let sig = ScheduleSignal(settings: set, isWorkday: { Self.cal.component(.weekday, from: $0) != 7 })
        let sat = Self.cal.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 12))!
        XCTAssertEqual(sig.reason(at: sat, calendar: Self.cal), .notWorkday)
        var w = HealthSettings(); w.quietEnabled = false; w.activeStartMinute = 9 * 60; w.activeEndMinute = 18 * 60
        let win = ScheduleSignal(settings: w)
        XCTAssertEqual(win.reason(at: Self.cal.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: 8, minute: 59))!, calendar: Self.cal), .outsideHours)
        XCTAssertNil(win.reason(at: Self.cal.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: 9))!, calendar: Self.cal))
        XCTAssertEqual(win.reason(at: Self.cal.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: 18))!, calendar: Self.cal), .outsideHours)
        XCTAssertTrue(ScheduleSignal.inRange(23 * 60, 22 * 60, 8 * 60)); XCTAssertTrue(ScheduleSignal.inRange(60, 22 * 60, 8 * 60)); XCTAssertFalse(ScheduleSignal.inRange(12 * 60, 22 * 60, 8 * 60))
    }

    func testRetentionPrunesOldDays() {
        let s = Sim(water: 60)
        s.eng.days["2026-01-01"] = HealthDay(day: "2026-01-01")
        s.eng.days["2026-10-29"] = HealthDay(day: "2026-10-29")
        s.eng.prune(now: s.date(at(9)))
        XCTAssertNil(s.eng.days["2026-01-01"]); XCTAssertNotNil(s.eng.days["2026-10-29"])
    }
}
