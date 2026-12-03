import XCTest
@testable import NextStepKit

/// 0.35.0（卡 35）B5：通用提醒规则。纯逻辑、假时钟。数值和 `scripts/verify_foundation_signals.py` 的独立复算逐条对上。
final class Card35RulesTests: XCTestCase {
    static let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Shanghai")!; return c }()
    private var cal: Calendar { Self.cal }
    private func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0, _ s: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))!
    }

    /// 一种假规则：只写自己的声明，不碰引擎、设置、通知、响应
    private func spec(_ id: String, _ timing: RuleTiming, _ disturb: DisturbClass, priority: Int = 5, rest: Int = 2) -> ReminderKindSpec {
        let kind = ReminderKind(id: id)
        return ReminderKindSpec(kind: kind, priority: priority, symbol: "bell", title: { id }, timing: timing, disturb: disturb,
                                category: .init(rawValue: "test." + id), buttons: ReminderKindSpec.standardButtons { "ok-" + id },
                                mergedDoneButton: .init(id: id + ".done", title: { "done-" + id }, result: .done), mergedLine: { "line-" + id },
                                defaults: ReminderRule(kind: kind, enabled: false, intervalMinutes: 20, restMinutes: rest, goal: 0, dailyLimit: 30),
                                usesRest: true, notice: { _ in (id, id) })
    }

    private func engine(_ registry: ReminderKindRegistry, rules: [ReminderRule], signals: [PauseSignal] = []) -> ReminderEngine {
        var s = HealthSettings()
        s.quietEnabled = false
        for r in rules { s.setRule(r) }
        return ReminderEngine(settings: s, signals: PauseSignals(signals), calendar: cal, registry: registry)
    }

    private func rule(_ id: String, interval: Int = 20, rest: Int = 2) -> ReminderRule {
        ReminderRule(kind: ReminderKind(id: id), enabled: true, intervalMinutes: interval, restMinutes: rest, goal: 0, dailyLimit: 30)
    }

    /// 按 15 秒一格推到 end，收集每次提醒的时刻
    private func run(_ e: ReminderEngine, from: Date, to end: Date, idle: TimeInterval = 0, each: ((Date) -> Void)? = nil) -> [(Date, [String])] {
        var out: [(Date, [String])] = []
        var t = from
        while t <= end {
            each?(t)
            for ev in e.tick(now: t, idle: idle) { if case .nudge(let n) = ev { out.append((t, n.kinds.map(\.rawValue))) } }
            t = t.addingTimeInterval(15)
        }
        return out
    }

    // MARK: 注册表：内置两种规则

    func testBuiltinKindsComeFromTheRegistry() {
        XCTAssertEqual(ReminderKind.allCases.map(\.rawValue), ["water", "sit", "eye", "offwork", "lunch", "meeting", "countdown"], "0.37.0 起：护眼、下班、午休、会前提醒、倒数日")
        XCTAssertEqual(ReminderKind.water.timing, .interval)
        XCTAssertEqual(ReminderKind.sit.timing, .activeStreak)
        XCTAssertEqual(ReminderKind.sit.priority, 3, "久坐 > 护眼 > 喝水：0.37.0 护眼占了 2")
        XCTAssertNil(ReminderKind(rawValue: "unknown"), "存储里读到不认识的规则就丢掉")
        // 每种规则声明自己的通知类别、按钮和「按钮 → 打卡结果」
        let water = ReminderKindRegistry.shared.spec(.water)!
        XCTAssertEqual(water.buttons.map(\.id), ["done", "snooze", "skip"])
        XCTAssertEqual(water.buttons.map(\.result), [.done, .snooze, .skipToday])
        XCTAssertEqual(ReminderNotice.Category.allCases.map(\.rawValue).sorted(),
                       ["zapthen.countdown", "zapthen.eye", "zapthen.later", "zapthen.lunch", "zapthen.meeting", "zapthen.meeting.join", "zapthen.merged", "zapthen.offwork", "zapthen.retune", "zapthen.sit", "zapthen.water"])
    }

    func testNewKindIsOneSpecAndNothingElse() {
        // 加一种规则 = 注册一份 spec。通知类别、按钮、合并通知的类别都自动出现，引擎不用改
        let reg = ReminderKindRegistry(specs: [spec("eye", .activeStreak, .ambient, priority: 3)] + [WaterRule.spec, SitRule.spec], merges: [SitRule.mergeWithWater])
        XCTAssertTrue(reg.categories.contains(.init(rawValue: "test.eye")))
        XCTAssertEqual(ReminderNotice.buttons(.init(rawValue: "test.eye"), registry: reg).map(\.id), ["done", "snooze", "skip"])
        // 没有登记过的组合：自动生成合并类别，按钮按优先级排，完成按钮用各自声明的 id
        let m = reg.mergeSpec(for: [ReminderKind(id: "eye"), .water])
        XCTAssertEqual(m.category.rawValue, "zapthen.merged.eye+water")
        XCTAssertEqual(ReminderNotice.buttons(m.category, registry: reg).map(\.id), ["eye.done", "drank", "snooze", "skip"])
        XCTAssertEqual(m.body(), "line-eye · " + L("喝杯水"))
        // 登记过的组合保持原样（四个按钮）
        XCTAssertEqual(ReminderNotice.buttons(.merged).map(\.id), ["done", "drank", "snooze", "skip"])
    }

    func testSettingsAndHistoryKeepOldFileFormat() throws {
        // 0.31～0.34 的老文件：water / sit 两个键、HealthDay 四个老键
        let old = """
        {"water":{"kind":"water","enabled":true,"intervalMinutes":50,"restMinutes":0,"goal":6,"dailyLimit":12},
         "sit":{"kind":"sit","enabled":false,"intervalMinutes":45,"restMinutes":5,"goal":0,"dailyLimit":10},
         "quietEnabled":false,"softSound":true}
        """
        let s = try JSONDecoder().decode(HealthSettings.self, from: Data(old.utf8))
        XCTAssertTrue(s.water.enabled); XCTAssertEqual(s.water.intervalMinutes, 50); XCTAssertEqual(s.water.goal, 6)
        XCTAssertFalse(s.quietEnabled); XCTAssertTrue(s.softSound)
        XCTAssertEqual(s.autoPause, AutoPauseSettings(), "老文件没有自动暂停：用默认")
        let day = try JSONDecoder().decode(HealthDay.self, from: Data(#"{"day":"2026-10-29","cups":3,"waterNudges":4,"sitNudges":2,"sitDone":1,"naturalRests":2,"snoozes":1,"skips":0}"#.utf8))
        XCTAssertEqual(day.cups, 3); XCTAssertEqual(day.waterNudges, 4); XCTAssertEqual(day.sitNudges, 2); XCTAssertEqual(day.sitDone, 1); XCTAssertEqual(day.rests, 3)
        // 写回去还是老键（降级回 0.34 不丢记账），新规则放进 tallies
        var d2 = day
        d2.bump(ReminderKind(id: "eye"), nudge: 1, done: 1)
        let json = String(decoding: try JSONEncoder().encode(d2), as: UTF8.self)
        for key in ["\"cups\":3", "\"waterNudges\":4", "\"sitNudges\":2", "\"sitDone\":1", "\"tallies\""] { XCTAssertTrue(json.contains(key), key) }
        XCTAssertEqual(try JSONDecoder().decode(HealthDay.self, from: Data(json.utf8)), d2)
        // 不认识的规则种类放在 more 里：丢掉那一条，不让整份设置失败
        let withMore = #"{"water":{"kind":"water","enabled":true,"intervalMinutes":60,"restMinutes":0,"goal":8,"dailyLimit":12},"more":{"ghost":{"kind":"ghost","enabled":true,"intervalMinutes":1,"restMinutes":1,"goal":0,"dailyLimit":1}}}"#
        let s2 = try JSONDecoder().decode(HealthSettings.self, from: Data(withMore.utf8))
        XCTAssertTrue(s2.water.enabled)
        XCTAssertNil(s2.rules["ghost"])
    }

    // MARK: 连续使用（护眼，新规则，只有单测没有界面）

    func testActiveStreakEyeRuleFiresAfterExactlyTwentyMinutes() {
        let eye = spec("eye", .activeStreak, .ambient)
        let reg = ReminderKindRegistry(specs: [eye])
        let e = engine(reg, rules: [rule("eye", interval: 20)])
        let t0 = date(2026, 10, 30, 10)
        let fires = run(e, from: t0, to: t0.addingTimeInterval(2500))
        // 第一格 dt = 0，之后每 15 秒累计 15 秒：1200 秒时到点，之后每 1200 秒一次（不响应的话第二次到点是 2400 秒）
        XCTAssertEqual(fires.map { Int($0.0.timeIntervalSince(t0)) }, [1200, 2400])
    }

    func testIdleRestClearsStreakAndRecordsNaturalRest() {
        let reg = ReminderKindRegistry(specs: [spec("eye", .activeStreak, .ambient)])
        let e = engine(reg, rules: [rule("eye", interval: 20, rest: 2)])
        let t0 = date(2026, 10, 30, 10)
        var naturals = 0
        var firstFire: Date?
        var t = t0
        // 连续用 600 秒，然后离开：idle 从 0 起每格涨 15 秒，到 360 秒（键鼠空闲是弱信号：休息阈值的 3 倍）清零并记一次自然休息；1005 秒回来
        while t <= t0.addingTimeInterval(3000) {
            let away = t >= t0.addingTimeInterval(600) && t < t0.addingTimeInterval(1000)
            let idle: TimeInterval = away ? t.timeIntervalSince(t0.addingTimeInterval(600)) : 0
            for ev in e.tick(now: t, idle: idle) {
                if case .naturalRest = ev { naturals += 1 }
                if case .nudge = ev, firstFire == nil { firstFire = t }
            }
            t = t.addingTimeInterval(15)
        }
        XCTAssertEqual(naturals, 1)
        XCTAssertEqual(firstFire.map { Int($0.timeIntervalSince(t0)) }, 2190, "回来那一格（1005）记 15 秒，再 79 格满 1200 秒")
    }

    // MARK: 固定钟点（下班 / 午休）：只在工作日，跟随调休

    /// 假调休表：2026 国庆 10/1–10/7 放假；9/20（周日）、10/10（周六）上班
    private func isWorkday(_ d: Date) -> Bool {
        let c = cal.dateComponents([.year, .month, .day, .weekday], from: d)
        if c.month == 10, let day = c.day, (1...7).contains(day) { return false }
        if c.month == 10, c.day == 10 { return true }
        if c.month == 9, c.day == 20 { return true }
        return c.weekday != 1 && c.weekday != 7
    }

    func testClockTriggerAcrossHolidayAndMakeUpDay() {
        var t = ClockTrigger(minutes: [18 * 60], workdaysOnly: true, isWorkday: isWorkday)
        func fireOn(_ y: Int, _ m: Int, _ d: Int) -> Bool {
            var hit = false
            var now = date(y, m, d, 17, 59, 0)
            _ = t.fire(now: now, calendar: cal)
            while now <= date(y, m, d, 18, 1, 0) { now = now.addingTimeInterval(15); if t.fire(now: now, calendar: cal) { hit = true } }
            return hit
        }
        XCTAssertTrue(fireOn(2026, 9, 30), "周三正常上班")
        XCTAssertFalse(fireOn(2026, 10, 2), "国庆假期（周五）不响")
        XCTAssertFalse(fireOn(2026, 10, 3), "周六放假")
        XCTAssertFalse(fireOn(2026, 10, 9 + 2), "10/11 周日")
        XCTAssertTrue(fireOn(2026, 10, 10), "10/10 周六调休上班，照响")
        XCTAssertTrue(fireOn(2026, 9, 20), "9/20 周日调休上班，照响")
        var free = ClockTrigger(minutes: [18 * 60], workdaysOnly: false)
        _ = free.fire(now: date(2026, 10, 3, 17, 59), calendar: cal)
        XCTAssertTrue(free.fire(now: date(2026, 10, 3, 18, 0, 10), calendar: cal), "不限工作日的钟点：假期也响")
    }

    func testClockTriggerDoesNotBackfillAfterSleep() {
        var t = ClockTrigger(minutes: [12 * 60 + 30])
        _ = t.fire(now: date(2026, 10, 30, 12, 0), calendar: cal)
        // 合盖睡到 12:40 才醒：错过 10 分钟，超过准时窗口（120 秒），不补
        XCTAssertFalse(t.fire(now: date(2026, 10, 30, 12, 40), calendar: cal))
        var u = ClockTrigger(minutes: [12 * 60 + 30])
        _ = u.fire(now: date(2026, 10, 30, 12, 29, 50), calendar: cal)
        XCTAssertTrue(u.fire(now: date(2026, 10, 30, 12, 31, 29), calendar: cal), "晚了 89 秒仍算准时")
        var v = ClockTrigger(minutes: [12 * 60 + 30])
        _ = v.fire(now: date(2026, 10, 30, 12, 29, 50), calendar: cal)
        XCTAssertFalse(v.fire(now: date(2026, 10, 30, 12, 32, 31), calendar: cal), "晚了 151 秒不补")
        XCTAssertEqual(ClockTrigger(minutes: [18 * 60], workdaysOnly: true, isWorkday: isWorkday).nextDue(after: date(2026, 10, 1, 9), calendar: cal), date(2026, 10, 8, 18), "放假一直到 10/8，下一次是 10/8 18:00")
    }

    func testOffWorkAmbientKindIsSuppressedBySignalsButUserSetIsNot() {
        // 下班（环境类）在被信号暂停时不响；会前提醒（用户设定类）照常判断（出不出、怎么出由打扰策略在出口决定）
        let off = spec("offwork", .clock, .ambient), meet = spec("meeting", .beforeEvent, .userSet)
        let reg = ReminderKindRegistry(specs: [off, meet])
        let paused = ManualPauseSignal(until: date(2026, 10, 30, 23))
        let e = engine(reg, rules: [rule("offwork"), rule("meeting")], signals: [paused])
        e.triggers["offwork"] = ClockTrigger(minutes: [18 * 60])
        e.triggers["meeting"] = BeforeEventTrigger(leadMinutes: 5, events: { [self] in [.init(id: "m1", start: date(2026, 10, 30, 18, 5))] })
        let fires = run(e, from: date(2026, 10, 30, 17, 58), to: date(2026, 10, 30, 18, 3))
        XCTAssertEqual(fires.map { $0.1 }, [["meeting"]], "只有用户设定类的会前提醒出来")
        XCTAssertEqual(fires.first.map { Int($0.0.timeIntervalSince(date(2026, 10, 30, 18))) }, 0, "提前 5 分钟 = 18:00:00")
        // 同样的设置不被暂停：两条一起到点，合并成一条，优先级高的在前
        let e2 = engine(reg, rules: [rule("offwork"), rule("meeting")])
        e2.triggers["offwork"] = ClockTrigger(minutes: [18 * 60])
        e2.triggers["meeting"] = BeforeEventTrigger(leadMinutes: 5, events: { [self] in [.init(id: "m1", start: date(2026, 10, 30, 18, 5))] })
        let fires2 = run(e2, from: date(2026, 10, 30, 17, 58), to: date(2026, 10, 30, 18, 3))
        // 0.37.0：环境类和用户设定类各合成各的（打扰策略对它们的待遇不同，合进一条会让会前提醒被当成环境类拦掉）；同一时刻到点，环境类在前
        XCTAssertEqual(fires2.map { $0.1 }, [["offwork"], ["meeting"]])
    }

    // MARK: 事件前 N 分钟 / 阈值穿越 / 倒数日

    func testBeforeEventFiresOncePerEventAndNeverAfterStart() {
        let start = date(2026, 10, 30, 14)
        var t = BeforeEventTrigger(leadMinutes: 10, events: { [.init(id: "a", start: start)] })
        XCTAssertFalse(t.fire(now: date(2026, 10, 30, 13, 49, 59), calendar: cal))
        XCTAssertTrue(t.fire(now: date(2026, 10, 30, 13, 50), calendar: cal), "正好提前 10 分钟")
        XCTAssertFalse(t.fire(now: date(2026, 10, 30, 13, 55), calendar: cal), "同一场只提醒一次")
        var late = BeforeEventTrigger(leadMinutes: 10, events: { [.init(id: "a", start: start)] })
        XCTAssertFalse(late.fire(now: date(2026, 10, 30, 14, 0), calendar: cal), "已经开始：不补")
        XCTAssertEqual(BeforeEventTrigger(leadMinutes: 10, events: { [.init(id: "a", start: start)] }).nextDue(after: date(2026, 10, 30, 9), calendar: cal), date(2026, 10, 30, 13, 50))
    }

    func testThresholdCrossingDebounceAndRearm() {
        var t = ThresholdTrigger(level: 100, direction: .up, debounce: 30)
        let t0 = date(2026, 10, 30, 10)
        func at(_ s: Int) -> Date { t0.addingTimeInterval(TimeInterval(s)) }
        t.feed(98, at: at(0))                      // 第一个数值只定下「在线下面」
        XCTAssertFalse(t.fire(now: at(0), calendar: cal))
        t.feed(101, at: at(5)); t.feed(99, at: at(20))      // 抖了一下又掉回去：没待够 30 秒
        t.feed(101, at: at(25)); t.feed(102, at: at(54))    // 从 25 秒起待在线上，54 秒时才 29 秒
        XCTAssertFalse(t.fire(now: at(54), calendar: cal))
        t.feed(102, at: at(55))                    // 整 30 秒
        XCTAssertTrue(t.fire(now: at(55), calendar: cal))
        t.feed(99, at: at(100)); t.feed(99, at: at(140)); t.feed(103, at: at(150)); t.feed(103, at: at(200))
        XCTAssertFalse(t.fire(now: at(200), calendar: cal), "一次性：触发后不再触发，直到重新打开")
        XCTAssertFalse(t.armed)
        t.rearm()
        t.feed(99, at: at(300)); t.feed(99, at: at(340)); t.feed(105, at: at(350)); t.feed(105, at: at(380))
        XCTAssertTrue(t.fire(now: at(380), calendar: cal), "重新打开后可以再次触发")
        // 方向：只盯向上时，向下穿越不触发
        var d = ThresholdTrigger(level: 100, direction: .up, debounce: 0)
        d.feed(105, at: at(0)); d.feed(95, at: at(1))
        XCTAssertFalse(d.fire(now: at(1), calendar: cal))
        var either = ThresholdTrigger(level: 100, direction: .either, debounce: 0)
        either.feed(105, at: at(0)); either.feed(95, at: at(1))
        XCTAssertTrue(either.fire(now: at(1), calendar: cal))
    }

    func testCountdownDayFiresOnceOnTheDayEvenIfOpenedLate() {
        var t = CountdownDayTrigger(days: [date(2026, 11, 11)], atMinute: 9 * 60)
        XCTAssertFalse(t.fire(now: date(2026, 11, 10, 23, 59), calendar: cal))
        XCTAssertFalse(t.fire(now: date(2026, 11, 11, 8, 59), calendar: cal))
        XCTAssertTrue(t.fire(now: date(2026, 11, 11, 15, 0), calendar: cal), "当天下午才打开 App：补这一次")
        XCTAssertFalse(t.fire(now: date(2026, 11, 11, 15, 1), calendar: cal))
        XCTAssertFalse(t.fire(now: date(2026, 11, 12, 9, 0), calendar: cal))
    }

    // MARK: 迁移：喝水、久坐的文案与按钮由注册表给出，和 0.34 一字不差

    func testWaterAndSitNoticesComeFromSpecs() {
        let s = HealthSettings()
        let now = Date()
        let water = ReminderCenter.notice(for: Nudge(id: "w", kinds: [.water], details: ["water": NudgeDetail(minutes: 60, done: 3, goal: 8)], at: now), settings: s)
        XCTAssertEqual(water.title, L("喝杯水")); XCTAssertEqual(water.body, L("今天 %1$lld / %2$lld 杯", 3, 8)); XCTAssertEqual(water.category, .water); XCTAssertEqual(water.disturb, .ambient)
        let merged = ReminderCenter.notice(for: Nudge(id: "m", kinds: [.sit, .water], sitMinutes: 45, cups: 3, goal: 8, at: now), settings: s)
        XCTAssertEqual(merged.title, L("已连续用电脑 %lld 分钟", 45)); XCTAssertEqual(merged.body, L("站起来走走，顺便喝杯水")); XCTAssertEqual(merged.category, .merged)
        XCTAssertEqual(merged.info["kinds"], "sit,water")
    }

    func testRelaxedMinutesBoundaries() {
        // 与 scripts/verify_foundation_signals.py 一致：×1.5 取整到 5 分钟
        XCTAssertEqual([60, 45, 15, 20, 240].map(ReminderEngine.relaxedMinutes), [90, 70, 25, 30, 360])
    }

    func testAutoPauseIsFoundInSettingsSearch() {
        for q in ["自动暂停", "开会", "投屏", "专注"] {
            var src = PanelSearchSources(now: Date(), toolContext: ToolContext(now: Date(), timeZone: cal.timeZone, language: "zh-Hans", enabled: []))
            src.calendar = cal
            let rows = PanelSearch.run(query: q, sources: src)
            XCTAssertTrue(rows.contains { if case .zapthenSettings(_, let focus) = $0.command { focus.map { $0 == ToolPlugin.health.rawValue || $0.hasPrefix(ToolPlugin.health.rawValue + "#") } ?? false } else { false } }, "设置搜索搜不到「\(q)」")
        }
    }
}
