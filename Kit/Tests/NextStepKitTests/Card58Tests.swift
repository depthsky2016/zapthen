import XCTest
@testable import NextStepKit

/// 0.53.1（卡 58）：健康提醒的计时改成「人在不在」。
/// 离开时长 = max(键鼠空闲, 这一段锁屏 / 睡眠 / 屏保已持续多久, 两次 tick 隔很久时的这段间隔)；小于各规则自己的离开阈值就按真实时间累计，达到阈值才清零；
/// 开会类信号不碰计时，只决定「现在能不能出」；计时落盘，重启后接着计；遥测发送失败的批次留着重发；health_day 带 max_streak。
/// 时钟、空闲、信号、存储全是假的，不碰系统状态。
final class Card58Tests: XCTestCase {
    private static let cal = Card31EngineTests.cal
    private func at(_ h: Int, _ m: Int = 0, _ s: Int = 0) -> TimeInterval { Card31EngineTests.at(h, m, s) }
    private typealias Sim = Card31EngineTests.Sim

    private final class Switch: PauseSignal {
        var reason: PauseReason?
        func reason(at now: Date, calendar: Calendar) -> PauseReason? { reason }
    }

    private func sim(water: Int? = nil, sit: Int? = 45) -> (Sim, Switch, SystemStateSignal) {
        let s = Sim(water: water, sit: sit)
        let sw = Switch(), sys = SystemStateSignal()
        s.eng.signals = PauseSignals([sys, sw, ScheduleSignal(settings: s.eng.settings)])
        return (s, sw, sys)
    }

    /// 锁屏 [a, b)：这段时间空闲从 0 涨起（人刚走），其余时间有输入
    private func lockIdle(_ a: TimeInterval, _ b: TimeInterval, _ t: TimeInterval) -> TimeInterval { (t >= a && t < b) ? t - a : 0 }

    // MARK: 退出标准 1：五个场景

    /// 每 3 分钟碰一次键鼠，连续 50 分钟：第 45 分钟久坐到点（旧模型空闲超过 60 秒就不计时，永远攒不满）
    func testInputEveryThreeMinutesFiresAtFortyFive() {
        let s = Sim(sit: 45)
        s.run(from: at(9), to: at(9, 50)) { t in (t - self.at(9)).truncatingRemainder(dividingBy: 180) }
        XCTAssertEqual(s.fires.map(\.t), [at(9, 45)])
        XCTAssertEqual(s.fires.first?.kinds, [.sit])
        XCTAssertTrue(s.naturals.isEmpty, "最长一次空闲 2 分 45 秒，没到 5 分钟，不算休息")
    }

    /// 第 10 分钟锁屏 30 秒：不清零，9:45 照常到点
    func testThirtySecondLockKeepsCount() {
        let (s, _, sys) = sim()
        s.run(from: at(9), to: at(10)) { t in
            sys.locked = t >= self.at(9, 10) && t < self.at(9, 10, 30)
            return self.lockIdle(self.at(9, 10), self.at(9, 10, 30), t)
        }
        XCTAssertEqual(s.fires.first?.t, at(9, 45))
        XCTAssertTrue(s.naturals.isEmpty)
    }

    /// 第 20 分钟重启（新建 ReminderCenter 读回落盘）：接着计，不从头来；停机超过休息阈值才清零
    @MainActor func testRestartContinuesCountAndLongDowntimeResets() {
        // 重启只停 45 秒
        let quick = Rig(start: day(9))
        quick.center.setRuleEnabled(.sit, true)
        quick.run(to: day(9, 20))
        quick.center.saveOnExit()
        let again = Rig(start: day(9, 20, 45), store: quick.store)
        again.run(to: day(9, 50))
        XCTAssertEqual(again.firedAt.first?.timeIntervalSince(day(9)) ?? 0, 2700, accuracy: 30, "重启前已累计 20 分钟，重启后接着算：9:45 到点")

        // 停机 6 分钟（大于久坐休息阈值 5 分钟）：清零，从恢复起重新算 45 分钟
        let long = Rig(start: day(9))
        long.center.setRuleEnabled(.sit, true)
        long.run(to: day(9, 20))
        long.center.saveOnExit()
        let later = Rig(start: day(9, 26), store: long.store)
        later.run(to: day(11))
        XCTAssertEqual(later.firedAt.first?.timeIntervalSince(day(9, 26)) ?? 0, 2700, accuracy: 30, "停机 6 分钟按离开处理：重新用满 45 分钟")
    }

    /// 没有走退出流程（崩溃 / 被杀）也不丢：落盘每 5 分钟一次，读回的最后 tick 时间不会比崩溃早 5 分钟以上
    @MainActor func testPeriodicPersistKeepsTimingWithoutExitSave() {
        let r = Rig(start: day(9))
        r.center.setRuleEnabled(.sit, true)
        r.run(to: day(9, 20, 30))
        let t = r.store.load().timing
        XCTAssertNotNil(t)
        XCTAssertGreaterThan(t?.savedAt ?? .distantPast, day(9, 15))
        XCTAssertEqual(t?.counters["sit"] ?? 0, day(9, 20).timeIntervalSince(day(9)), accuracy: 330, "累计跟着一起落盘")
    }

    /// 会议 App 在前台 60 分钟：期间不提醒，累计照走；解除后 60 秒内发久坐
    func testMeetingAppSixtyMinutesThenFiresWithinOneMinute() {
        let (s, sw, _) = sim()
        s.run(from: at(9), to: at(10, 40)) { t in
            sw.reason = (t >= self.at(9, 10) && t < self.at(10, 10)) ? .meetingApp : nil
            return 0
        }
        let f = s.fires.first?.t ?? 0
        XCTAssertFalse(s.fires.contains { $0.t < self.at(10, 10) }, "开会期间不出")
        XCTAssertGreaterThan(f, at(10, 10))
        XCTAssertLessThanOrEqual(f - at(10, 10), ReminderEngine.settle, "解除后 60 秒内发出：累计早就满了")
        XCTAssertEqual(s.fires.count, 1)
    }

    /// 锁屏 6 分钟：久坐清零并记一次自然休息，喝水不清零（阈值 10 分钟）；锁屏 11 分钟喝水也清零
    func testSixMinuteLockResetsSitNotWater() {
        let (s, _, sys) = sim(water: 60, sit: 45)
        s.run(from: at(9), to: at(11)) { t in
            sys.locked = t >= self.at(9, 30) && t < self.at(9, 36)
            return self.lockIdle(self.at(9, 30), self.at(9, 36), t)
        }
        XCTAssertEqual(s.naturals.count, 1, "锁屏满 5 分钟记一次自然休息（离开前连续用了 30 分钟）")
        XCTAssertEqual(s.naturals.first ?? 0, at(9, 35), accuracy: 15, "锁屏开始按读到它的上一格算，最多早一格")
        XCTAssertEqual(s.fires.first, Card31EngineTests.Fire(t: at(10), kinds: [.water]), "喝水没清零：10:00 照常")
        XCTAssertEqual(s.fires.dropFirst().first?.kinds, [.sit])
        XCTAssertEqual(s.fires.dropFirst().first?.t ?? 0, at(9, 36) + 2700, accuracy: 30, "久坐从解锁起重新算 45 分钟")

        let (w, _, wsys) = sim(water: 60, sit: nil)
        w.run(from: at(9), to: at(12)) { t in
            wsys.locked = t >= self.at(9, 30) && t < self.at(9, 41)
            return self.lockIdle(self.at(9, 30), self.at(9, 41), t)
        }
        XCTAssertEqual(w.fires.first?.t ?? 0, at(10), accuracy: 30, "0.54.0：锁屏 11 分钟，喝水照走：15 分钟内不冻结，超过一个间隔才清零")
    }

    // MARK: 其余边界

    /// 离开前连续用的时间不到 10 分钟，离开 5 分钟以上只清零，不记自然休息
    func testShortStreakBeforeLeavingIsNotARest() {
        let (s, _, sys) = sim()
        s.run(from: at(9), to: at(9, 30)) { t in
            sys.locked = t >= self.at(9, 5) && t < self.at(9, 12)
            return self.lockIdle(self.at(9, 5), self.at(9, 12), t)
        }
        XCTAssertTrue(s.naturals.isEmpty, "只用了 5 分钟就走，不算一次自然休息")
    }

    /// 睡眠（两次 tick 隔了很久）：隔的这段时间当离开时长。3 分钟不到久坐阈值，累计接着走；6 分钟清零
    func testSleepGapCountsAsAwayTime() {
        let s = Sim(sit: 45)
        s.run(from: at(9), to: at(11)) { t in (t > self.at(9, 20) && t < self.at(9, 23)) ? nil : 0 }
        XCTAssertEqual(s.fires.first?.t, at(9, 45), "睡了 3 分钟：久坐接着计")
        let k = Sim(sit: 45)
        k.run(from: at(9), to: at(11)) { t in (t > self.at(9, 20) && t < self.at(9, 26)) ? nil : 0 }
        XCTAssertEqual(k.fires.first?.t ?? 0, at(9, 26) + 2700, accuracy: 30, "睡了 6 分钟：当离开处理，重新算 45 分钟")
        XCTAssertEqual(k.naturals.count, 1)
    }

    /// 夜间静默 / 手动暂停仍是「不提醒」：清零、不累计，解除后重新计时
    func testUserSetPauseStillResets() {
        let (s, _, _) = sim()
        let manual = ManualPauseSignal()
        s.eng.signals = PauseSignals([manual])
        manual.until = s.date(at(9, 30))
        s.run(from: at(9), to: at(11)) { _ in 0 }
        XCTAssertEqual(s.fires.first?.t ?? 0, at(9, 30) + 2700, accuracy: 30, "手动暂停到 9:30：解除后重新用满 45 分钟")
    }

    /// 护眼：0.54.0 起键鼠空闲到 6 分钟（休息阈值 3 倍）才清零，期间不记自然休息
    func testEyeResetsAtTwoMinutesIdle() {
        let s = Sim(sit: nil)
        s.eng.setEnabled(.eye, true)
        s.eng.settings.setRule({ var r = s.eng.settings.rule(.eye); r.intervalMinutes = 20; return r }())
        s.run(from: at(9), to: at(10)) { t in
            // 每 7 分钟碰一次：空闲涨到 6 分 45 秒，每次都 ≥ 6 分钟 → 护眼一直清零
            (t - self.at(9)).truncatingRemainder(dividingBy: 420)
        }
        XCTAssertTrue(s.fires.isEmpty)
        XCTAssertTrue(s.naturals.isEmpty, "护眼只清零，不记自然休息")
    }

    func testEngineTimingExportAndRestore() {
        let s = Sim(water: 60, sit: 45)
        s.run(from: at(9), to: at(9, 20)) { _ in 0 }
        let saved = s.eng.exportTiming()
        XCTAssertEqual(saved.counters["sit"] ?? 0, 1200, accuracy: 1)
        XCTAssertEqual(saved.counters["water"] ?? 0, 1200, accuracy: 1)
        XCTAssertEqual(saved.savedAt, s.date(at(9, 20)))
        let r = Sim(water: 60, sit: 45)
        r.eng.restoreTiming(saved)
        r.run(from: at(9, 20, 15), to: at(10, 5)) { _ in 0 }
        XCTAssertEqual(r.fires.first?.t, at(9, 45), "读回后接着计")
        // 旧文件没有 timing：从头算
        let fresh = Sim(sit: 45)
        fresh.run(from: at(9, 20), to: at(11)) { _ in 0 }
        XCTAssertEqual(fresh.fires.first?.t, at(10, 5))
    }

    // MARK: 存取

    func testHealthFileTimingRoundTripAndOldFileLoads() throws {
        var f = HealthFile()
        f.timing = TimingState(counters: ["sit": 1234, "water": 60], savedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let again = try JSONDecoder.health.decode(HealthFile.self, from: JSONEncoder.health.encode(f))
        XCTAssertEqual(again.timing, f.timing)
        let old = try JSONDecoder.health.decode(HealthFile.self, from: Data(#"{"days":[],"memory":{}}"#.utf8))
        XCTAssertNil(old.timing)
        var day = HealthDay(day: "2026-11-03")
        day.maxSitStreak = 2111
        let d2 = try JSONDecoder().decode(HealthDay.self, from: JSONEncoder().encode(day))
        XCTAssertEqual(d2.maxSitStreak, 2111)
        XCTAssertEqual(try JSONDecoder().decode(HealthDay.self, from: Data(#"{"day":"2026-10-29"}"#.utf8)).maxSitStreak, 0)
    }

    // MARK: 遥测

    func testHealthDayMaxStreakIsWhitelistedAndBucketed() {
        let p = TelemetryEvent.healthDay(enabledRules: 2, nudges: 0, pausedShare: .zero, maxStreak: .m30to45).properties
        XCTAssertEqual(Set(p.keys), ["enabled_rules", "nudges", "paused_share", "pauses", "top_reason", "max_streak"])
        XCTAssertEqual(p["max_streak"] as? String, "30-45m")
        for k in p.keys { XCTAssertTrue(TelemetryEvent.allowedKeys["health_day"]!.contains(k), k) }
        XCTAssertEqual(TelemetryEvent.allowedKeys["health_day"]?.count, 6)
        XCTAssertEqual(TelemetryEvent.healthDay(enabledRules: 1, nudges: 0, pausedShare: .zero).properties["max_streak"] as? String, "<15m")
        let cases: [(Double, String)] = [(0, "<15m"), (899, "<15m"), (900, "15-30m"), (1799, "15-30m"), (1800, "30-45m"), (2699, "30-45m"), (2700, "45m+"), (99999, "45m+")]
        for (v, want) in cases { XCTAssertEqual(TelemetryEvent.StreakBucket(seconds: v).rawValue, want, "\(v)") }
        XCTAssertEqual(Set(TelemetryEvent.StreakBucket.allCases.map(\.rawValue)), ["<15m", "15-30m", "30-45m", "45m+"])
    }

    /// 第一次 transport 失败（回调 false），第二次打包时同一事件连同新事件一起发出；成功后不再重发
    func testPostHogResendsFailedBatchOnNextDrain() {
        var bodies: [[String]] = []
        var results = [false, true, true]
        let sink = PostHogSink(host: "https://stats.example.com", apiKey: "k", appVersion: "1", buildKind: "release", distinctId: "x",
                               resultTransport: { req, done in
            bodies.append(Self.names(req))
            done(results.removeFirst())
        })
        sink.send(event: "health_day", properties: ["max_streak": "45m+"])
        sink.flushForTest()
        XCTAssertEqual(bodies, [["health_day"]])
        XCTAssertEqual(sink.unsentCountForTest, 1, "失败的批次留在内存里")
        sink.send(event: "next", properties: [:])
        sink.flushForTest()
        XCTAssertEqual(bodies.last, ["health_day", "next"], "下一次打包时同一事件先于新事件发出")
        XCTAssertEqual(sink.unsentCountForTest, 0)
        sink.flushForTest()
        sink.send(event: "third", properties: [:])
        sink.flushForTest()
        XCTAssertEqual(bodies.last, ["third"], "发成功的不再重发")
    }

    /// 一直发不出去：最多留 200 条，超出丢最旧的
    func testPostHogKeepsAtMostTwoHundredNewestUnsent() {
        var last: [String] = []
        let sink = PostHogSink(host: "https://stats.example.com", apiKey: "k", appVersion: "1", buildKind: "release", distinctId: "x",
                               resultTransport: { req, done in last = Self.names(req); done(false) })
        for i in 0..<250 { sink.send(event: "e\(i)", properties: [:]) }
        sink.flushForTest()
        sink.flushForTest(drain: false)
        XCTAssertEqual(sink.unsentCountForTest, PostHogSink.retainLimit)
        sink.send(event: "last", properties: [:])
        sink.flushForTest()
        XCTAssertTrue(last.contains("last"))
        XCTAssertFalse(last.contains("e0"), "最旧的已经丢了")
        XCTAssertTrue(last.contains("e249"))
        XCTAssertEqual(last.count, PostHogSink.retainLimit + 1, "200 条旧的 + 1 条新的")
        XCTAssertEqual(last, last.sorted { Self.order($0) < Self.order($1) }, "按发生顺序重发")
    }

    /// 旧写法的注入（只收请求、没有结果）照常用，当作发成功
    func testLegacyTransportInjectionStillWorks() {
        var n = 0
        let sink = PostHogSink(host: "https://stats.example.com", apiKey: "k", appVersion: "1", buildKind: "release", distinctId: "x", transport: { _ in n += 1 })
        sink.send(event: "a", properties: [:])
        sink.flushForTest()
        XCTAssertEqual(n, 1)
        XCTAssertEqual(sink.unsentCountForTest, 0)
    }

    private static func names(_ req: URLRequest) -> [String] {
        guard let d = req.httpBody, let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let b = obj["batch"] as? [[String: Any]] else { return [] }
        return b.compactMap { $0["event"] as? String }
    }
    private static func order(_ name: String) -> Int { name == "last" ? 1000 : Int(name.dropFirst()) ?? -1 }

    // MARK: 提醒中心（真实落盘 + 假时钟）

    private func day(_ h: Int, _ m: Int = 0, _ s: Int = 0) -> Date { Self.cal.date(from: DateComponents(year: 2026, month: 11, day: 3, hour: h, minute: m, second: s))! }

    @MainActor private final class Rig {
        let center: ReminderCenter
        let store: HealthStore
        var clock: Date
        var firedAt: [Date] = []
        var events: [TelemetryEvent] = []
        init(start: Date, store: HealthStore? = nil) {
            clock = start
            self.store = store ?? HealthStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("card58-\(UUID().uuidString)", isDirectory: true))
            center = ReminderCenter(store: self.store, now: { start }, calendar: Card58Tests.cal, bus: SystemSignalBus())
            center.now = { [unowned self] in self.clock }
            center.idle = { 0 }
            center.isHealthLoaded = { true }
            center.isTimerLoaded = { false }
            center.deliver = { [unowned self] _ in self.firedAt.append(self.clock) }
            center.track = { [unowned self] in self.events.append($0) }
            center.isWorkday = { _ in true }
            center.refresh()
        }
        func run(to end: Date) { while clock < end { clock = clock.addingTimeInterval(15); center.tick() } }
    }

    /// 前一天久坐计时到过 45 分钟 → 次日补报的 health_day 带 max_streak = 45m+
    @MainActor func testHealthDayReportsMaxStreak() {
        let r = Rig(start: day(9))
        r.center.setRuleEnabled(.sit, true)
        r.run(to: day(9, 50))
        XCTAssertEqual(r.center.engine.today(r.clock).maxSitStreak, 2700, accuracy: 1)
        r.run(to: Self.cal.date(from: DateComponents(year: 2026, month: 11, day: 4, hour: 0, minute: 1))!)
        let streaks = r.events.compactMap { e -> TelemetryEvent.StreakBucket? in if case .healthDay(_, _, _, _, _, let s) = e { s } else { nil } }
        XCTAssertEqual(streaks, [.over45])
    }
}
