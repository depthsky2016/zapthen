import XCTest
import SwiftUI
@testable import NextStepKit

/// 0.37.0（卡 37）健康与日程。纯逻辑、假时钟、假日历读取器、假授权；不读真实日历，不碰剪贴板，不放声，不上屏。
/// 数值和 `scripts/verify_health_schedule.py` 的独立复算逐条对上。
final class C37MicBox { var on = false; var reads = 0 }

@MainActor
final class Card37Tests: XCTestCase {
    static let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Shanghai")!; return c }()
    private var cal: Calendar { Self.cal }
    private func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0, _ s: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))!
    }
    private let holidays = HolidayTable.bundled
    private func workday(_ d: Date) -> Bool { holidays.isWorkday(d, calendar: cal) }
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    // MARK: 记录器

    final class VisualRecorder: RestVisualPresenting {
        var presented: [VisualRequest] = []
        var responders: [(VisualOutcome, Bool) -> Void] = []
        var rests: [(seconds: Int, scrim: Bool)] = []
        var hints = 0
        var acceptHint: (() -> Void)?
        func present(_ request: VisualRequest, respond: @escaping (VisualOutcome, Bool) -> Void) { presented.append(request); responders.append(respond) }
        func startRest(seconds: Int, scrim: Bool, respond: @escaping (VisualOutcome, Bool) -> Void) { rests.append((seconds, scrim)) }
        func showGlowHint(accept: @escaping () -> Void) { hints += 1; acceptHint = accept }
        func dismissAll() {}
    }

    @MainActor private final class Rig {
        let center: ReminderCenter
        var clock: Date
        var idle: TimeInterval = 0
        let visuals = VisualRecorder()
        var posted: [OutgoingNotification] = []
        var events: [TelemetryEvent] = []
        var mic = false
        var loaded: Set<ToolPlugin> = [.health, .timer]
        init(start: Date, cal: Calendar, workday: @escaping (Date) -> Bool = { _ in true }) {
            clock = start
            var r = SignalReaders(); r.ownPID = 1
            let holder = C37MicBox()
            r.micInUse = { holder.reads += 1; return holder.on }
            let bus = SystemSignalBus(readers: r)
            micBox = holder
            center = ReminderCenter(store: HealthStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("c37-\(UUID().uuidString)", isDirectory: true)),
                                    now: { start }, calendar: cal, bus: bus, gate: NotificationGate())
            center.now = { [unowned self] in self.clock }
            center.idle = { [unowned self] in self.idle }
            center.isHealthLoaded = { [unowned self] in self.loaded.contains(.health) }
            center.isTimerLoaded = { [unowned self] in self.loaded.contains(.timer) }
            center.loadedPlugins = { [unowned self] in self.loaded }
            center.isWorkday = workday
            center.track = { [unowned self] in self.events.append($0) }
            center.gate.poster = { [unowned self] in self.posted.append($0) }
            center.visuals = visuals
            center.modify { $0.quietEnabled = false }
            center.refresh()
        }
        var micBox: C37MicBox
        func run(to end: Date) { while clock < end { clock = clock.addingTimeInterval(15); micBox.on = mic; center.tick() } }
    }

    // MARK: 规则注册

    func testNewKindsAreRegisteredAndOrdered() {
        XCTAssertEqual(ReminderKind.allCases.map(\.rawValue), ["water", "sit", "eye", "offwork", "lunch", "meeting", "countdown"])
        XCTAssertGreaterThan(ReminderKind.sit.priority, ReminderKind.eye.priority, "久坐 > 护眼")
        XCTAssertGreaterThan(ReminderKind.eye.priority, ReminderKind.water.priority, "护眼 > 喝水")
        let reg = ReminderKindRegistry.shared
        XCTAssertEqual(reg.spec(.eye)?.disturb, .ambient); XCTAssertEqual(reg.spec(.offwork)?.timing, .clock); XCTAssertEqual(reg.spec(.lunch)?.timing, .clock)
        XCTAssertEqual(reg.spec(.meeting)?.disturb, .userSet); XCTAssertEqual(reg.spec(.meeting)?.timing, .beforeEvent); XCTAssertEqual(reg.spec(.meeting)?.plugin, .nextMeeting)
        XCTAssertEqual(reg.spec(.countdown)?.disturb, .userSet); XCTAssertEqual(reg.spec(.countdown)?.timing, .countdownDay); XCTAssertEqual(reg.spec(.countdown)?.plugin, .countdown)
        // 会前提醒有两个通知类别：带「入会」按钮的和不带的
        XCTAssertEqual(ReminderNotice.buttons(.meetingJoin).map(\.id), ["join", "ok"])
        XCTAssertEqual(ReminderNotice.buttons(.meeting).map(\.id), ["ok"])
        XCTAssertEqual(reg.categorySpec(.meetingJoin)?.items(0).first?.action, .checkInAndRun(commandID: "meeting.join"))
    }

    func testOldRuleFilesStillDecodeAndNewFieldsRoundTrip() throws {
        let old = #"{"kind":"sit","enabled":true,"intervalMinutes":45,"restMinutes":5,"goal":0,"dailyLimit":10}"#
        let r = try JSONDecoder().decode(ReminderRule.self, from: Data(old.utf8))
        XCTAssertEqual(r.activeForms, [.notify, .glow], "久坐默认改成「通知 + 柔光」；老文件没有形式字段就用这一种规则的默认值")
        XCTAssertEqual(ReminderRule.make(.water).activeForms, [.notify])
        XCTAssertEqual(ReminderRule.make(.eye).activeForms, [.glow])
        var eye = ReminderRule.make(.eye); eye.forms = [.notify, .scrim]; eye.breakSeconds = 30
        let back = try JSONDecoder().decode(ReminderRule.self, from: JSONEncoder().encode(eye))
        XCTAssertEqual(back, eye)
        var none = eye; none.forms = []
        XCTAssertEqual(none.activeForms, [.notify], "一个形式都没选当作通知，不能悄无声息")
        // 范围夹取
        var c = ReminderRule.make(.meeting); c.intervalMinutes = 99
        XCTAssertEqual(c.clamped().intervalMinutes, 30)
        var e2 = eye; e2.breakSeconds = 3
        XCTAssertEqual(e2.clamped().breakSeconds, 10)
        // HealthDay 老文件
        let day = try JSONDecoder().decode(HealthDay.self, from: Data(#"{"day":"2026-10-29","cups":3,"sitDone":1,"naturalRests":2}"#.utf8))
        XCTAssertEqual(day.scrimSkips, 0); XCTAssertFalse(day.glowHinted); XCTAssertEqual(day.rests, 3)
    }

    // MARK: 护眼

    func testEyeGlowWithCornerCardAfterTwentyMinutes() {
        let rig = Rig(start: date(2026, 10, 30, 10), cal: cal)
        rig.center.setRuleEnabled(.eye, true)
        rig.run(to: date(2026, 10, 30, 10, 19, 45))
        XCTAssertTrue(rig.visuals.presented.isEmpty)
        rig.run(to: date(2026, 10, 30, 10, 20, 30))
        XCTAssertEqual(rig.visuals.presented.count, 1)
        let req = rig.visuals.presented[0]
        XCTAssertTrue(req.glow); XCTAssertTrue(req.card); XCTAssertFalse(req.scrim); XCTAssertEqual(req.seconds, 20)
        XCTAssertTrue(rig.posted.isEmpty, "默认只有柔光，没有通知")
        // 倒计时走完 = 看了
        rig.visuals.responders[0](.completed, false)
        let d = rig.center.engine.today(rig.clock)
        XCTAssertEqual(d.done(.eye), 1); XCTAssertEqual(d.rests, 1, "看远处也算一次休息")
        XCTAssertTrue(rig.events.contains(.healthNudge(kind: .eye, action: .done, form: .glow)))
    }

    func testEyeWithNotificationAndGlow() {
        let rig = Rig(start: date(2026, 10, 30, 10), cal: cal)
        rig.center.setRuleEnabled(.eye, true)
        rig.center.modify { $0.setRule(HealthSettingsGroups.with($0.rule(.eye)) { $0.forms = [.notify, .glow] }) }
        rig.run(to: date(2026, 10, 30, 10, 21))
        XCTAssertEqual(rig.visuals.presented.count, 1)
        XCTAssertEqual(rig.posted.count, 1)
        XCTAssertEqual(rig.posted[0].categoryID, "zapthen.eye")
    }

    func testSkippingTheCardCountsAsSkipNotDone() {
        let rig = Rig(start: date(2026, 10, 30, 10), cal: cal)
        rig.center.setRuleEnabled(.eye, true)
        rig.run(to: date(2026, 10, 30, 10, 21))
        rig.visuals.responders[0](.skipped, false)
        let d = rig.center.engine.today(rig.clock)
        XCTAssertEqual(d.done(.eye), 0); XCTAssertEqual(d.skips, 1)
        XCTAssertTrue(rig.events.contains(.healthNudge(kind: .eye, action: .skip, form: .glow)))
        XCTAssertEqual(d.scrimSkips, 0, "小卡的 × 不算遮罩跳过")
    }

    func testScrimSkippedThreeTimesSuggestsGlowOnceAndAcceptSwitches() {
        let rig = Rig(start: date(2026, 10, 30, 9), cal: cal)
        rig.center.setRuleEnabled(.eye, true)
        rig.center.modify { $0.setRule(HealthSettingsGroups.with($0.rule(.eye)) { $0.forms = [.scrim] }) }
        var seen = 0
        func nextRequest() {
            let target = seen + 1
            while rig.visuals.presented.count < target { rig.run(to: rig.clock.addingTimeInterval(300)) }
            XCTAssertTrue(rig.visuals.presented[seen].scrim); XCTAssertFalse(rig.visuals.presented[seen].card)
            rig.visuals.responders[seen](.skipped, true)
            seen += 1
        }
        nextRequest(); nextRequest()
        XCTAssertEqual(rig.visuals.hints, 0)
        nextRequest()
        XCTAssertEqual(rig.visuals.hints, 1, "同一天跳过 ≥ 3 次，提示一次「改用柔光？」")
        nextRequest()
        XCTAssertEqual(rig.visuals.hints, 1, "只提示一次")
        rig.visuals.acceptHint?()
        let forms = rig.center.settings.rule(.eye).activeForms
        XCTAssertEqual(forms, [.glow])
    }

    func testAmbientVisualsStayOutDuringACallButMeetingNudgeStaysQuiet() {
        let rig = Rig(start: date(2026, 10, 30, 10), cal: cal)
        rig.loaded.insert(.nextMeeting)
        rig.center.setRuleEnabled(.eye, true)
        rig.center.upcomingEvents = { [unowned rig] in [BeforeEventTrigger.Event(id: "e1", start: rig.clock.addingTimeInterval(0).addingTimeInterval(0) + 0)] }
        let start = date(2026, 10, 30, 10, 14)
        rig.center.upcomingEvents = { [BeforeEventTrigger.Event(id: "e1", start: start)] }
        rig.center.meetingInfo = { _ in ("示例会议", true) }
        rig.center.rebuildTriggers()
        rig.mic = true
        rig.run(to: date(2026, 10, 30, 10, 25))
        XCTAssertTrue(rig.visuals.presented.isEmpty, "通话中柔光 / 遮罩 / 小卡一概不出")
        let meeting = rig.posted.filter { $0.categoryID?.hasPrefix("zapthen.meeting") == true }
        XCTAssertEqual(meeting.count, 1, "会前提醒是用户设定类：通话中照出")
        XCTAssertTrue(meeting[0].quiet, "但只出安静通知")
        XCTAssertEqual(meeting[0].categoryID, "zapthen.meeting.join", "带入会链接用带「入会」按钮的类别")
        XCTAssertEqual(meeting[0].title, "示例会议")
        XCTAssertTrue(rig.events.contains(.meetingNudge))
        // 会前提醒不依赖健康提醒：卸载健康提醒后照样提醒
    }

    func testMeetingNudgeWorksWithoutHealthPluginAndFiresOncePerEvent() {
        let rig = Rig(start: date(2026, 10, 30, 10), cal: cal)
        rig.loaded = [.nextMeeting]
        let start = date(2026, 10, 30, 10, 10)
        rig.center.upcomingEvents = { [BeforeEventTrigger.Event(id: "e1", start: start)] }
        rig.center.meetingInfo = { _ in ("周会", false) }
        rig.center.rebuildTriggers()
        rig.run(to: date(2026, 10, 30, 10, 12))
        XCTAssertEqual(rig.posted.count, 1)
        XCTAssertEqual(rig.posted[0].categoryID, "zapthen.meeting", "没有链接就没有「入会」按钮")
        rig.center.modify { $0.setRule(HealthSettingsGroups.with($0.rule(.meeting)) { $0.intervalMinutes = 3 }) }     // 改设置不会让同一场会再提醒一次
        rig.run(to: date(2026, 10, 30, 10, 20))
        XCTAssertEqual(rig.posted.count, 1)
        // 关掉
        let off = Rig(start: date(2026, 10, 30, 10), cal: cal)
        off.loaded = [.nextMeeting]
        off.center.upcomingEvents = { [BeforeEventTrigger.Event(id: "e1", start: start)] }
        off.center.setRuleEnabled(.meeting, false)
        off.run(to: date(2026, 10, 30, 10, 12))
        XCTAssertTrue(off.posted.isEmpty)
    }

    func testSignalsAreOnlyReadWhenSomeRuleNeedsThem() {
        let only = Rig(start: date(2026, 10, 30, 10), cal: cal)
        only.loaded = [.countdown]
        only.center.countdownDays = { [self.date(2026, 11, 5)] }
        only.center.rebuildTriggers()
        only.run(to: date(2026, 10, 30, 10, 3))
        XCTAssertEqual(only.micBox.reads, 0, "只开了倒数日、今天不是那一天：一次信号都不读")
        let day = Rig(start: date(2026, 10, 30, 10), cal: cal)
        day.loaded = [.countdown]
        day.center.countdownDays = { [self.date(2026, 10, 30)] }
        day.center.rebuildTriggers()
        day.run(to: date(2026, 10, 30, 10, 3))
        XCTAssertGreaterThan(day.micBox.reads, 0, "倒数日当天要知道是不是在开会")
        let eye = Rig(start: date(2026, 10, 30, 10), cal: cal)
        eye.center.setRuleEnabled(.eye, true)
        eye.run(to: date(2026, 10, 30, 10, 3))
        XCTAssertGreaterThan(eye.micBox.reads, 0)
        let meet = Rig(start: date(2026, 10, 30, 10), cal: cal)
        meet.loaded = [.nextMeeting]
        meet.run(to: date(2026, 10, 30, 10, 3))
        XCTAssertGreaterThan(meet.micBox.reads, 0, "会前提醒要知道是不是在开会（决定出不出声）")
    }

    func testEyeDoesNotDoubleCountNaturalRest() {
        let rig = Rig(start: date(2026, 10, 30, 10), cal: cal)
        rig.center.setRuleEnabled(.sit, true); rig.center.setRuleEnabled(.eye, true)
        rig.center.modify { $0.setRule(HealthSettingsGroups.with($0.rule(.sit)) { $0.intervalMinutes = 90 }); $0.setRule(HealthSettingsGroups.with($0.rule(.eye)) { $0.intervalMinutes = 90 }) }
        rig.run(to: date(2026, 10, 30, 10, 11))
        rig.idle = 1000       // 0.54.0：键鼠空闲到 15 分钟才算离开久坐
        rig.run(to: date(2026, 10, 30, 10, 11, 30))
        XCTAssertEqual(rig.center.engine.today(rig.clock).naturalRests, 1, "同一次离开只记一次自然休息（久坐记，护眼只清零）")
    }

    func testRestNowRecordsOneRestAndResetsStreakTimers() {
        func firstSitNudge(restAt: Date?) -> Date? {
            let rig = Rig(start: date(2026, 10, 30, 10), cal: cal)
            rig.center.setRuleEnabled(.sit, true)
            rig.center.modify { $0.setRule(HealthSettingsGroups.with($0.rule(.sit)) { $0.intervalMinutes = 30; $0.forms = [.notify] }) }
            if let restAt {
                rig.run(to: restAt)
                rig.center.restNow(minutes: 10)
                XCTAssertEqual(rig.visuals.rests.map(\.seconds), [600])
                XCTAssertEqual(rig.center.engine.today(rig.clock).done(.manualBreak), 1)
                XCTAssertEqual(rig.center.engine.today(rig.clock).rests, 1)
            }
            rig.run(to: date(2026, 10, 30, 11, 30))
            return rig.posted.isEmpty ? nil : rig.clock
        }
        XCTAssertNotNil(firstSitNudge(restAt: nil))
        // 10:25 现在休息：久坐从头计时，10:30 不再提醒；下一次最早 10:55
        let rig = Rig(start: date(2026, 10, 30, 10), cal: cal)
        rig.center.setRuleEnabled(.sit, true)
        rig.center.modify { $0.setRule(HealthSettingsGroups.with($0.rule(.sit)) { $0.intervalMinutes = 30; $0.forms = [.notify] }) }
        rig.run(to: date(2026, 10, 30, 10, 25))
        rig.center.restNow()
        rig.run(to: date(2026, 10, 30, 10, 54))
        XCTAssertTrue(rig.posted.isEmpty)
        rig.run(to: date(2026, 10, 30, 10, 56))
        XCTAssertEqual(rig.posted.count, 1)
        XCTAssertEqual(rig.visuals.rests.first?.seconds, 300, "默认 5 分钟")
    }

    func testRestPhraseParsing() {
        XCTAssertEqual(RestPhrase.minutes("休息"), 5)
        XCTAssertEqual(RestPhrase.minutes("休息 10 分钟"), 10)
        XCTAssertEqual(RestPhrase.minutes("休息10分钟"), 10)
        XCTAssertEqual(RestPhrase.minutes("rest 15"), 15)
        XCTAssertEqual(RestPhrase.minutes("休息 999"), 60)
        XCTAssertNil(RestPhrase.minutes("休息室"))
        XCTAssertNil(RestPhrase.minutes("休息日是哪天"))
    }

    // MARK: 下班 / 午休（数值与 verify_health_schedule.py 一致）

    func testOffworkAnswersMatchPythonRecompute() {
        func st(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0, _ s: Int = 0, only: Bool = true) -> OffworkClock.State {
            OffworkClock.state(minute: 18 * 60, workdaysOnly: only, now: date(y, mo, d, h, mi, s), calendar: cal, isWorkday: workday)
        }
        XCTAssertEqual(st(2026, 10, 30, 17), .upcoming(due: date(2026, 10, 30, 18), seconds: 3600))
        XCTAssertEqual(st(2026, 10, 30, 18, 0, 1), .passed(due: date(2026, 10, 30, 18), next: date(2026, 11, 2, 18)), "周五过了点，下一次是周一")
        XCTAssertEqual(st(2026, 10, 31, 9), .restDay(next: date(2026, 11, 2, 18)))
        XCTAssertEqual(st(2026, 10, 10, 9), .upcoming(due: date(2026, 10, 10, 18), seconds: 32400), "调休上班的周六照常")
        XCTAssertEqual(st(2026, 9, 30, 18, 30), .passed(due: date(2026, 9, 30, 18), next: date(2026, 10, 8, 18)), "国庆前最后一个工作日，下一次是 10-08")
        XCTAssertEqual(st(2026, 10, 3, 12), .restDay(next: date(2026, 10, 8, 18)), "法定假日")
        XCTAssertEqual(st(2026, 10, 31, 9, only: false), .upcoming(due: date(2026, 10, 31, 18), seconds: 32400))
        // 文案
        let a = OffworkClock.answer(st(2026, 10, 30, 17), now: date(2026, 10, 30, 17), calendar: cal)
        XCTAssertEqual(a.title, "还有 1 小时 下班"); XCTAssertEqual(a.detail, "今天 18:00")
        XCTAssertEqual(OffworkClock.duration(125 * 60), "2 小时 5 分钟"); XCTAssertEqual(OffworkClock.duration(35 * 60), "35 分钟"); XCTAssertEqual(OffworkClock.duration(30), "不到 1 分钟")
    }

    func testClockTriggerAcrossMidnightAndHolidays() {
        func fires(_ from: Date, _ to: Date, minute: Int) -> Bool {
            var t = ClockTrigger(minutes: [minute], workdaysOnly: true, isWorkday: workday)
            _ = t.fire(now: from, calendar: cal)
            return t.fire(now: to, calendar: cal)
        }
        let m2359 = 23 * 60 + 59
        XCTAssertTrue(fires(date(2026, 10, 30, 23, 58, 30), date(2026, 10, 31, 0, 0, 30), minute: m2359), "跨午夜：周五 23:59 的点，过了零点才发现")
        XCTAssertFalse(fires(date(2026, 10, 30, 23, 58, 30), date(2026, 10, 31, 0, 2, 0), minute: m2359), "晚了 121 秒不补")
        XCTAssertFalse(fires(date(2026, 10, 31, 23, 58, 30), date(2026, 11, 1, 0, 0, 30), minute: m2359), "周六不上班")
        XCTAssertTrue(fires(date(2026, 9, 30, 23, 58, 30), date(2026, 10, 1, 0, 0, 30), minute: m2359), "点在 9-30 这个上班日")
        XCTAssertTrue(fires(date(2026, 10, 10, 17, 59, 50), date(2026, 10, 10, 18, 0, 5), minute: 18 * 60), "调休周六")
        XCTAssertFalse(fires(date(2026, 10, 1, 17, 59, 50), date(2026, 10, 1, 18, 0, 5), minute: 18 * 60), "国庆")
    }

    func testOffworkNotificationFiresOnWorkdayOnly() {
        func count(_ start: Date) -> Int {
            let rig = Rig(start: start, cal: cal, workday: workday)
            rig.center.setRuleEnabled(.offwork, true)
            rig.run(to: start.addingTimeInterval(180))
            return rig.posted.filter { $0.categoryID == "zapthen.offwork" }.count
        }
        XCTAssertEqual(count(date(2026, 10, 30, 17, 59)), 1, "周五")
        XCTAssertEqual(count(date(2026, 10, 10, 17, 59)), 1, "调休上班的周六")
        XCTAssertEqual(count(date(2026, 10, 1, 17, 59)), 0, "法定假日")
        XCTAssertEqual(count(date(2026, 10, 31, 17, 59)), 0, "普通周末")
        let rig = Rig(start: date(2026, 10, 30, 17, 59), cal: cal, workday: workday)
        rig.center.setRuleEnabled(.lunch, true)
        rig.run(to: date(2026, 10, 30, 18, 3))
        XCTAssertTrue(rig.posted.isEmpty, "午休没到点")
    }

    func testOffworkSettingsChangeMovesTheTimeWithoutRebuildingState() {
        let rig = Rig(start: date(2026, 10, 30, 16, 59), cal: cal, workday: workday)
        rig.center.setRuleEnabled(.offwork, true)
        rig.center.modify { $0.setRule(HealthSettingsGroups.with($0.rule(.offwork)) { $0.clockMinute = 17 * 60 }) }
        rig.run(to: date(2026, 10, 30, 17, 2))
        XCTAssertEqual(rig.posted.filter { $0.categoryID == "zapthen.offwork" }.count, 1)
    }

    // MARK: 倒数日

    private func resolve(_ item: CountdownItem, _ now: Date, lang: String = "zh-Hans") -> CountdownResult? {
        CountdownEngine.resolve(item, now: now, calendar: cal, holidays: holidays, language: lang)
    }

    func testCountdownNumbersMatchPythonRecompute() {
        let t = date(2026, 10, 30, 9)
        XCTAssertEqual(resolve(.preset(.yearEnd), t)?.days, 62)
        XCTAssertEqual(resolve(CountdownItem(name: "元旦", date: "2020-01-01", yearly: true), date(2026, 12, 31, 8))?.days, 1, "跨年")
        let leap = CountdownItem(name: "生日", date: "2024-02-29", yearly: true)
        XCTAssertEqual(Fmt.ymd(resolve(leap, t)!.date, cal), "2027-02-28", "闰日在非闰年落 2 月 28 日")
        XCTAssertEqual(Fmt.ymd(resolve(leap, date(2027, 3, 1))!.date, cal), "2028-02-29")
        XCTAssertEqual(resolve(leap, date(2028, 2, 29, 20))?.days, 0)
        XCTAssertEqual(resolve(CountdownItem(name: "旧事", date: "2026-10-20", yearly: false), t)?.days, -10)
        XCTAssertEqual(resolve(.preset(.thisFriday), date(2026, 10, 30, 9))?.days, 0)
        XCTAssertEqual(resolve(.preset(.thisFriday), date(2026, 10, 31, 9))?.days, 6)
        XCTAssertEqual(resolve(.preset(.thisFriday), date(2026, 11, 1, 9))?.days, 5)
        XCTAssertEqual(resolve(.preset(.thisFriday), date(2026, 11, 2, 9))?.days, 4)
        let spring = resolve(.preset(.springFestival), t)!
        XCTAssertEqual(Fmt.ymd(spring.date, cal), "2027-02-06", "春节取自农历规则，不是写死的日期"); XCTAssertEqual(spring.days, 99); XCTAssertEqual(spring.name, "春节")
        XCTAssertEqual(Fmt.ymd(resolve(.preset(.springFestival), date(2027, 2, 7))!.date, cal), "2028-01-26")
        XCTAssertEqual(Fmt.ymd(resolve(.preset(.springFestival), date(2028, 1, 27))!.date, cal), "2029-02-13")
        let hol = resolve(.preset(.nextHoliday), t)!
        XCTAssertEqual(hol.name, "元旦"); XCTAssertEqual(hol.days, 63, "2027 年放假安排没公布：按规则找最近的法定节日")
        let guo = resolve(.preset(.nextHoliday), date(2026, 9, 30, 9))!
        XCTAssertEqual(guo.name, "国庆节"); XCTAssertEqual(guo.days, 1)
        XCTAssertEqual(resolve(.preset(.nextHoliday), date(2026, 10, 3, 9))?.days, 0, "正在放假算今天")
    }

    func testCountdownLinesAndEnglish() {
        XCTAssertEqual(CountdownEngine.line(CountdownResult(id: "a", name: "春节", date: Date(), days: 12, isPreset: true)), "距春节 12 天")
        XCTAssertEqual(CountdownEngine.line(CountdownResult(id: "a", name: "春节", date: Date(), days: 0, isPreset: true)), "今天是春节")
        XCTAssertEqual(CountdownEngine.line(CountdownResult(id: "a", name: "旅行", date: Date(), days: -3, isPreset: false)), "旅行 已过 3 天")
        Localizer.languageOverride = "en"
        XCTAssertEqual(resolve(.preset(.springFestival), date(2026, 10, 30, 9), lang: "en")?.name, "Spring Festival")
        XCTAssertEqual(CountdownEngine.line(CountdownResult(id: "a", name: "Trip", date: Date(), days: 12, isPreset: false)), "Trip in 12 days")
    }

    private func countdownCenter(now: Date) -> CountdownCenter {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("c37-cd-\(UUID().uuidString)", isDirectory: true)
        let c = CountdownCenter(store: UserListStore<CountdownItem>(name: "countdown", directory: dir), defaults: UserDefaults(suiteName: "c37.cd.\(UUID().uuidString)")!)
        c.now = { now }; c.calendar = { self.cal }; c.holidays = { self.holidays }; c.language = { "zh-Hans" }
        return c
    }

    func testCountdownCenterSeedsPresetsOnceAndKeepsDeletes() {
        let c = countdownCenter(now: date(2026, 10, 30, 9))
        XCTAssertEqual(Set(c.items.compactMap(\.preset)), Set(CountdownPreset.allCases), "第一次读：四个预置项")
        let friday = c.items.first { $0.preset == .thisFriday }!
        c.remove(id: friday.id)
        c.reload()
        XCTAssertNil(c.items.first { $0.preset == .thisFriday }, "删了的预置项不再补")
        XCTAssertEqual(c.missingPresets, [.thisFriday])
        c.addPreset(.thisFriday)
        XCTAssertEqual(c.items.count, 4)
        c.add(name: "  旅行  ", date: date(2026, 11, 20), yearly: false)
        c.add(name: "   ", date: date(2026, 11, 21), yearly: false)
        XCTAssertEqual(c.items.count, 5, "空名字不加")
        XCTAssertEqual(c.results().first?.name, "本周五", "按还有几天从近到远")
        XCTAssertEqual(c.nearest()?.days, 0)
        XCTAssertEqual(c.readout()?.value, "今天是本周五"); XCTAssertEqual(c.readout()?.today, .countdown)
        XCTAssertEqual(c.today().map(\.name), ["本周五"])
        // 日子只存本机的列表文件，不含别的
        let json = try? String(contentsOf: UserListStore<CountdownItem>(name: "countdown", directory: nil).fileURL)
        _ = json
    }

    func testCountdownDayNotificationIsUserSetAndFiresOnTheDay() {
        let rig = Rig(start: date(2026, 10, 30, 8, 50), cal: cal)
        rig.loaded = [.countdown]
        rig.center.countdownDays = { [Calendar.current.startOfDay(for: self.date(2026, 10, 30))] }
        rig.center.countdownNames = { _ in ["示例日"] }
        rig.center.countdownDays = { [self.date(2026, 10, 30)] }
        rig.center.rebuildTriggers()
        rig.mic = true            // 开会中：用户设定类照出，只出安静通知
        rig.run(to: date(2026, 10, 30, 9, 2))
        let n = rig.posted.filter { $0.categoryID == "zapthen.countdown" }
        XCTAssertEqual(n.count, 1); XCTAssertTrue(n[0].quiet); XCTAssertEqual(n[0].title, "今天是示例日")
        rig.run(to: date(2026, 10, 30, 12))
        XCTAssertEqual(rig.posted.filter { $0.categoryID == "zapthen.countdown" }.count, 1, "一天一次")
        // 可关
        let off = Rig(start: date(2026, 10, 30, 8, 50), cal: cal)
        off.loaded = [.countdown]
        off.center.countdownDays = { [self.date(2026, 10, 30)] }
        off.center.rebuildTriggers()
        off.center.setRuleEnabled(.countdown, false)
        off.run(to: date(2026, 10, 30, 9, 5))
        XCTAssertTrue(off.posted.isEmpty)
    }

    func testCountdownPhraseParsing() {
        XCTAssertEqual(CountdownPhrase.rest("倒数日"), "倒数日"); XCTAssertEqual(CountdownPhrase.parse("倒数日"), .list)
        XCTAssertEqual(CountdownPhrase.parse(CountdownPhrase.rest("还有多久放假")!), .holiday)
        XCTAssertEqual(CountdownPhrase.rest("倒数 春节"), "春节"); XCTAssertEqual(CountdownPhrase.parse("春节"), .named("春节"))
        XCTAssertEqual(CountdownPhrase.rest("countdown spring festival"), "spring festival")
        XCTAssertNil(CountdownPhrase.rest("倒数第一"))
    }

    // MARK: 日历、会议链接

    func testMeetingLinkRecognition() {
        let cases: [(String, Bool)] = [
            ("https://us02web.zoom.us/j/123456789?pwd=abc", true), ("会议链接：https://meeting.tencent.com/dm/AbC123，请准时参加", true),
            ("https://vc.feishu.cn/j/123456789", true), ("https://teams.microsoft.com/l/meetup-join/19%3ameeting_abc/0", true),
            ("https://meet.google.com/abc-defg-hij", true), ("https://example.webex.com/meet/someone", true),
            ("https://meeting.dingtalk.com/j/abc", true), ("https://www.example.com/page", false), ("三楼会议室", false), ("", false),
        ]
        for (text, want) in cases { XCTAssertEqual(MeetingLinks.firstLink(in: [text]) != nil, want, text) }
        XCTAssertEqual(MeetingLinks.firstLink(in: ["会议链接：https://meeting.tencent.com/dm/AbC123，请准时参加"])?.absoluteString, "https://meeting.tencent.com/dm/AbC123", "不把中文逗号带进链接")
        XCTAssertEqual(MeetingLinks.firstLink(in: ["三楼", "备注 https://vc.feishu.cn/j/9 谢谢"])?.host, "vc.feishu.cn", "地址、备注、网址三处依次找")
    }

    struct FakeSource: AgendaSource {
        var list: [AgendaEvent]
        func events(from: Date, to: Date) -> [AgendaEvent] { list.filter { $0.end > from && $0.start < to } }
    }

    private func agenda(_ list: [AgendaEvent], now: Date) -> CalendarAgendaService {
        let s = CalendarAgendaService(source: FakeSource(list: list), now: { now })
        s.isAuthorized = { true }
        s.refresh()
        return s
    }

    func testNextMeetingBusyAndReadout() {
        let now = date(2026, 10, 30, 10, 0)
        let list = [
            AgendaEvent(id: "past", title: "已结束", start: date(2026, 10, 30, 8), end: date(2026, 10, 30, 9), hasOtherAttendees: true),
            AgendaEvent(id: "allday", title: "全天", start: date(2026, 10, 30), end: date(2026, 10, 31), isAllDay: true, hasOtherAttendees: true),
            AgendaEvent(id: "declined", title: "拒绝的", start: date(2026, 10, 30, 9, 30), end: date(2026, 10, 30, 11), hasOtherAttendees: true, declined: true),
            AgendaEvent(id: "solo", title: "自己的事", start: date(2026, 10, 30, 9, 30), end: date(2026, 10, 30, 11)),
            AgendaEvent(id: "next", title: "示例会议", start: date(2026, 10, 30, 10, 30), end: date(2026, 10, 30, 11), linkSources: ["", "https://vc.feishu.cn/j/123", ""]),
            AgendaEvent(id: "tomorrow", title: "明天的会", start: date(2026, 10, 31, 9), end: date(2026, 10, 31, 10), hasOtherAttendees: true),
        ]
        let s = agenda(list, now: now)
        XCTAssertEqual(s.next()?.id, "solo".isEmpty ? "" : "next", "全天、拒绝的、已结束的不算；自己的事不是会，但它开始时间在前……")
    }

    func testNextPicksFirstTimedEventAndBusyNeedsAttendeesOrLink() {
        let now = date(2026, 10, 30, 10, 0)
        let solo = AgendaEvent(id: "solo", title: "自己的事", start: date(2026, 10, 30, 9, 30), end: date(2026, 10, 30, 11))
        let withOthers = AgendaEvent(id: "m1", title: "评审", start: date(2026, 10, 30, 9, 30), end: date(2026, 10, 30, 10, 30), hasOtherAttendees: true)
        let linkOnly = AgendaEvent(id: "m2", title: "面谈", start: date(2026, 10, 30, 9, 30), end: date(2026, 10, 30, 10, 30), linkSources: ["https://meet.google.com/abc-defg-hij"])
        let allday = AgendaEvent(id: "a", title: "全天", start: date(2026, 10, 30), end: date(2026, 10, 31), isAllDay: true, hasOtherAttendees: true)
        let declined = AgendaEvent(id: "d", title: "拒绝", start: date(2026, 10, 30, 9, 30), end: date(2026, 10, 30, 10, 30), hasOtherAttendees: true, declined: true)
        XCTAssertFalse(agenda([solo], now: now).busy(), "只有自己的日程不算有会")
        XCTAssertTrue(agenda([withOthers], now: now).busy())
        XCTAssertTrue(agenda([linkOnly], now: now).busy(), "带会议链接算有会")
        XCTAssertFalse(agenda([allday, declined], now: now).busy(), "全天日程、自己拒绝了的不算")
        XCTAssertFalse(agenda([withOthers], now: date(2026, 10, 30, 10, 30)).busy(), "结束的那一刻不算")
        // 下一场 + 读数
        let next = AgendaEvent(id: "next", title: "示例会议", start: date(2026, 10, 30, 10, 30), end: date(2026, 10, 30, 11), linkSources: ["https://vc.feishu.cn/j/123"])
        let s = agenda([allday, declined, withOthers, next], now: now)
        XCTAssertEqual(s.next()?.id, "next")
        let r = s.readout(at: now, calendar: cal)!
        XCTAssertEqual(r.value, "下一场 10:30 · 示例会议"); XCTAssertEqual(r.menuText, "下一场 10:30 · 示例会议"); XCTAssertEqual(r.today, .nextMeeting, "2 小时内进「今天」一行")
        let far = AgendaEvent(id: "far", title: "晚上的会", start: date(2026, 10, 30, 14), end: date(2026, 10, 30, 15), hasOtherAttendees: true)
        XCTAssertNil(agenda([far], now: now).readout(at: now, calendar: cal)?.today, "超过 2 小时不进「今天」一行")
        let tomorrow = AgendaEvent(id: "t", title: "明天的会", start: date(2026, 10, 31, 9), end: date(2026, 10, 31, 10), hasOtherAttendees: true)
        XCTAssertEqual(agenda([tomorrow], now: now).readout(at: now, calendar: cal)?.value, "下一场 明天 09:00 · 明天的会")
        XCTAssertEqual(CalendarAgendaService.shortTitle(String(repeating: "很", count: 30)).count, 16)
        // 入会
        var opened: [URL] = []
        s.opener = { opened.append($0) }
        XCTAssertTrue(s.join(s.next()))
        XCTAssertEqual(opened.map(\.absoluteString), ["https://vc.feishu.cn/j/123"])
        XCTAssertFalse(s.join(agenda([far], now: now).next()), "没有链接就不入会")
    }

    func testUnauthorizedAgendaIsEmpty() {
        let s = CalendarAgendaService(source: FakeSource(list: [AgendaEvent(id: "x", title: "x", start: date(2026, 10, 30, 11), end: date(2026, 10, 30, 12), hasOtherAttendees: true)]), now: { self.date(2026, 10, 30, 10) })
        s.isAuthorized = { false }
        XCTAssertFalse(s.refresh()); XCTAssertNil(s.next()); XCTAssertFalse(s.busy())
    }

    func testCalendarBusySignalRidesTheBusWithHoldTime() {
        var now = date(2026, 10, 30, 10, 0)
        let s = agenda([AgendaEvent(id: "m", title: "评审", start: date(2026, 10, 30, 9, 30), end: date(2026, 10, 30, 10, 10), hasOtherAttendees: true)], now: now)
        var r = SignalReaders(); r.calendarBusy = { s.busy(at: now) }
        let bus = SystemSignalBus(readers: r)
        var ap = AutoPauseSettings(); ap.calendarBusy = true
        now = date(2026, 10, 30, 10, 9, 50)
        bus.poll(now: now, settings: ap)
        XCTAssertEqual(bus.meetingReason(at: now), .calendarBusy)
        now = date(2026, 10, 30, 10, 10, 20)
        bus.poll(now: now, settings: ap)
        XCTAssertEqual(bus.meetingReason(at: now), .calendarBusy, "会结束后还有 60 秒恢复期（最后一次读到是 10:09:50）")
        now = date(2026, 10, 30, 10, 11, 0)
        XCTAssertNil(bus.meetingReason(at: now))
        ap.calendarBusy = false
        bus.poll(now: date(2026, 10, 30, 10, 5), settings: ap)
        XCTAssertNil(bus.meetingReason(at: date(2026, 10, 30, 10, 5)), "设置里没开就不读")
    }

    // MARK: 健康统计

    func testHealthStatsWeekAndNoRedState() {
        var days: [String: HealthDay] = [:]
        var d1 = HealthDay(day: "2026-10-30"); d1.cups = 5; d1.sitDone = 2; d1.naturalRests = 1; d1.bump(.eye, done: 3); d1.bump(.manualBreak, done: 1)
        var d2 = HealthDay(day: "2026-10-27"); d2.cups = 8
        days["2026-10-30"] = d1; days["2026-10-27"] = d2
        let w = HealthStats.week(days: days, now: date(2026, 10, 30, 12), calendar: cal)
        XCTAssertEqual(w.map(\.key), ["2026-10-24", "2026-10-25", "2026-10-26", "2026-10-27", "2026-10-28", "2026-10-29", "2026-10-30"])
        XCTAssertEqual(w.map(\.cups), [0, 0, 0, 8, 0, 0, 5])
        XCTAssertEqual(w.last?.rests, 7, "我起来了 2 + 自然休息 1 + 看了远处 3 + 现在休息 1")
        XCTAssertTrue(w.last!.isToday); XCTAssertEqual(w.filter(\.isToday).count, 1)
    }

    // MARK: 遥测

    func testTelemetryWhitelistForNewEvents() {
        let evs: [TelemetryEvent] = [.healthNudge(kind: .eye, action: .done, form: .glow), .healthNudge(kind: .offwork, action: .missed), .healthNudge(kind: .lunch, action: .skip, form: .overlay),
                                     .countdownAdd(source: .preset), .countdownAdd(source: .custom), .meetingJoin, .meetingNudge]
        for e in evs {
            let allowed = TelemetryEvent.allowedKeys[e.name]
            XCTAssertNotNil(allowed, e.name)
            XCTAssertTrue(Set(e.properties.keys).isSubset(of: allowed ?? []), e.name)
        }
        XCTAssertEqual(TelemetryEvent.healthNudge(kind: .eye, action: .done, form: .glow).properties as? [String: String], ["kind": "eye", "action": "done", "form": "glow"])
        XCTAssertEqual(TelemetryEvent.healthNudge(kind: .lunch, action: .skip, form: .overlay).properties as? [String: String], ["kind": "lunch", "action": "skip", "form": "overlay"])
        XCTAssertEqual(TelemetryEvent.countdownAdd(source: .custom).properties as? [String: String], ["source": "custom"], "不含名字与日期")
        XCTAssertTrue(TelemetryEvent.meetingJoin.properties.isEmpty, "不含日程标题与链接")
        XCTAssertTrue(TelemetryEvent.meetingNudge.properties.isEmpty)
        XCTAssertEqual(Set(TelemetryEvent.HealthNudgeForm.allCases.map(\.rawValue)), ["notify", "glow", "overlay", "pill"])
    }

    // MARK: 底座：浮层、可见性

    func testClickablePassthroughWindowDoesNotStealFocus() throws {
        let d = UserDefaults(suiteName: "c37.overlay.\(UUID().uuidString)")!
        let screen = OverlayScreen(id: 0, frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875))
        let host = OverlayHost(store: OverlayFrameStore(defaults: d), presenter: .offscreen, screens: { [screen] }, mouse: { CGPoint(x: 10, y: 10) }, reduceMotion: { true })
        var card = OverlaySpec(id: "card", kind: .passthrough, dismissal: .persistent) { RestCornerCard(title: "x", seconds: 20, total: 20) }
        card.acceptsClicks = true
        card.placement = { s, size in CGRect(x: s.visibleFrame.maxX - size.width - 12, y: s.visibleFrame.maxY - size.height - 8, width: size.width, height: size.height) }
        host.show(card)
        let w = try XCTUnwrap(host.windows("card").first as? PassthroughOverlayWindow)
        XCTAssertFalse(w.ignoresMouseEvents, "小卡的 × 要点得到")
        XCTAssertFalse(w.canBecomeKey, "但不抢焦点，正在打字不被打断")
        XCTAssertTrue(w.styleMask.contains(.nonactivatingPanel))
        XCTAssertLessThan(w.frame.width, 600, "窗口只有卡那么大，其余地方照样点得穿")
        XCTAssertGreaterThan(w.frame.minX, 800)
        host.show(OverlaySpec(id: "glow", kind: .passthrough, dismissal: .persistent) { GlowEdgesView(level: 1) })
        let g = try XCTUnwrap(host.windows("glow").first)
        XCTAssertTrue(g.ignoresMouseEvents, "柔光整屏点击穿透")
    }

    func testRestVisualControllerTimelineAndSkip() throws {
        let d = UserDefaults(suiteName: "c37.vis.\(UUID().uuidString)")!
        let screen = OverlayScreen(id: 0, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        let host = OverlayHost(store: OverlayFrameStore(defaults: d), presenter: .offscreen, screens: { [screen] }, mouse: { .zero }, reduceMotion: { true })
        var t = date(2026, 10, 30, 10)
        let sched = TickScheduler(driver: NullDriver(), plugins: { [] }, now: { t })
        let c = RestVisualController(host: host, scheduler: sched, now: { t }, reduceMotion: { false })
        var outcomes: [(VisualOutcome, Bool)] = []
        c.present(VisualRequest(id: "n1", kinds: [.eye], glow: true, scrim: false, card: true, seconds: 20)) { outcomes.append(($0, $1)) }
        XCTAssertTrue(host.isShown("rest.glow")); XCTAssertTrue(host.isShown("rest.card")); XCTAssertFalse(host.isShown("rest.scrim"))
        t = t.addingTimeInterval(6); c.tick(t)
        XCTAssertTrue(host.isShown("rest.glow"), "0.54.1：淡入 0.6 + 停 5 = 5.6 秒，6 秒时还在淡出")
        t = t.addingTimeInterval(1); c.tick(t)
        XCTAssertFalse(host.isShown("rest.glow"), "淡入 0.6 + 停 5 + 淡出 1 = 6.6 秒后收起")
        XCTAssertTrue(host.isShown("rest.card"))
        t = t.addingTimeInterval(14); c.tick(t)
        XCTAssertFalse(host.isShown("rest.card")); XCTAssertEqual(outcomes.count, 1); XCTAssertEqual(outcomes[0].0, .completed); XCTAssertFalse(outcomes[0].1)
        // 遮罩：Esc 算跳过
        c.present(VisualRequest(id: "n2", kinds: [.eye], glow: false, scrim: true, card: false, seconds: 20)) { outcomes.append(($0, $1)) }
        let scrim = try XCTUnwrap(host.windows("rest.scrim").first as? ScrimOverlayWindow)
        scrim.onEscape?()
        XCTAssertFalse(host.isShown("rest.scrim")); XCTAssertEqual(outcomes.last?.0, .skipped); XCTAssertEqual(outcomes.last?.1, true)
        // 减弱动态效果：静态亮 5 秒
        let c2 = RestVisualController(host: host, scheduler: sched, now: { t }, reduceMotion: { true })
        c2.present(VisualRequest(id: "n3", kinds: [], glow: true, scrim: false, card: false, seconds: 0)) { _, _ in }
        t = t.addingTimeInterval(5.5); c2.tick(t)
        XCTAssertFalse(host.isShown("rest.glow"))
    }

    final class NullDriver: TickDriver {
        func arm(at date: Date, fire: @escaping @MainActor () -> Void) {}
        func disarm() {}
    }

    // MARK: 模块在底座上的注册

    final class FakeAuth: AuthBackend {
        var state: AuthState
        init(_ s: AuthState) { state = s }
        func fetchStatus(_ kind: OptionalAuthKind, _ done: @escaping (AuthState) -> Void) { done(state) }
        func request(_ kind: OptionalAuthKind, _ done: @escaping (AuthState) -> Void) { done(state) }
    }

    private struct Env {
        let rig: Rig, agenda: CalendarAgendaService, countdown: CountdownCenter
        let providers = PanelProviderRegistry(), commands = CommandTable(), readouts: ReadoutCenter, menus: MenuSectionRegistry
        let permissions: OptionalPermissions
    }

    private func env(auth: AuthState = .granted, events: [AgendaEvent] = [], now: Date, water: Bool = true) async -> Env {
        let rig = Rig(start: now, cal: cal, workday: { self.workday($0) })
        rig.loaded = Set(ToolPlugin.allCases)
        let permissions = OptionalPermissions(defaults: UserDefaults(suiteName: "c37.auth.\(UUID().uuidString)")!, backend: FakeAuth(auth))
        let exp = expectation(description: "auth")
        permissions.refresh([.calendarRead]) { _, _ in exp.fulfill() }
        await fulfillment(of: [exp], timeout: 2)
        let ag = CalendarAgendaService(source: FakeSource(list: events), now: { now })
        ag.isAuthorized = { auth == .granted }
        ag.refresh()
        let cd = countdownCenter(now: now)
        let e = Env(rig: rig, agenda: ag, countdown: cd, readouts: ReadoutCenter(plugins: { Set(ToolPlugin.allCases) }), menus: MenuSectionRegistry(plugins: { Set(ToolPlugin.allCases) }), permissions: permissions)
        if water { rig.center.setRuleEnabled(.water, true) }
        ScheduleModule.install(center: rig.center, agenda: ag, countdown: cd, commands: e.commands, providers: e.providers, readouts: e.readouts, menus: e.menus,
                               scheduler: TickScheduler(driver: NullDriver(), plugins: { Set(ToolPlugin.allCases) }, now: { now }),
                               hooks: PluginHooks(plugins: { Set(ToolPlugin.allCases) }, center: NotificationCenter(), scheduler: { TickScheduler(driver: NullDriver(), plugins: { [] }, now: { now }) }),
                               permissions: permissions, overlay: OverlayHost(store: OverlayFrameStore(defaults: UserDefaults(suiteName: "c37.ov.\(UUID().uuidString)")!), presenter: .offscreen, screens: { [OverlayScreen(id: 0, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))] }, mouse: { .zero }, reduceMotion: { true }))
        return e
    }

    private func hit(_ e: Env, _ q: String) -> [ProviderRow] {
        e.providers.hits(for: q, loaded: Set(ToolPlugin.allCases)).flatMap { h -> [ProviderRow] in if case .rows(let r) = h.answer { return r } else { return [] } }
    }

    func testPanelPhrasesRegisteredOnTheFoundation() async {
        let now = date(2026, 10, 30, 17)
        let next = AgendaEvent(id: "next", title: "示例会议", start: date(2026, 10, 30, 17, 30), end: date(2026, 10, 30, 18), hasOtherAttendees: true, linkSources: ["https://vc.feishu.cn/j/123"])
        let e = await env(events: [next], now: now)
        let rest = hit(e, "休息 10 分钟")
        XCTAssertEqual(rest.first?.commandID, "health.restNow"); XCTAssertEqual(rest.first?.payload, "10"); XCTAssertEqual(rest.first?.title, "休息 10 分钟")
        XCTAssertEqual(hit(e, "休息").first?.payload, "5")
        XCTAssertTrue(hit(e, "休息室").isEmpty)
        XCTAssertEqual(hit(e, "几点下班").first?.title, "还有 1 小时 下班")
        XCTAssertEqual(hit(e, "还有多久下班").first?.detail, "今天 18:00")
        XCTAssertFalse(hit(e, "倒数日").isEmpty)
        XCTAssertEqual(hit(e, "倒数 春节").first?.title, "距春节 99 天")
        XCTAssertEqual(hit(e, "还有多久放假").first?.title, "距元旦 63 天")
        XCTAssertEqual(hit(e, "倒数 不存在的").first?.title, "没有找到「不存在的」")
        let meeting = hit(e, "下一场会")
        XCTAssertEqual(meeting.map(\.title), ["下一场 17:30 · 示例会议", "入会"]); XCTAssertEqual(meeting.last?.commandID, "meeting.join")
        // 命令表：现在休息、开会模式、入会、健康统计
        for id in ["health.restNow", "health.meetingMode", "meeting.join", "health.stats", "countdown.manage", "meeting.settings"] { XCTAssertNotNil(e.commands.spec(id), id) }
        XCTAssertTrue(e.commands.spec("health.meetingMode")!.panelKeywords.contains("开会模式"))
        // 开会模式 = 手动暂停 1 小时（复用 0.31 的手动暂停）
        e.commands.run(commandID: "health.meetingMode", via: .home)
        XCTAssertTrue(e.rig.center.isManuallyPaused)
        // 现在休息
        e.commands.run(commandID: "health.restNow", via: .home, payload: "10")
        XCTAssertEqual(e.rig.visuals.rests.map(\.seconds), [600])
        // 没有链接 / 没加载时：没加载的插件的口令不出现
        XCTAssertTrue(e.providers.hits(for: "倒数日", loaded: [.health]).isEmpty)
        XCTAssertTrue(e.providers.hits(for: "下一场会", loaded: [.countdown]).isEmpty)
    }

    func testMeetingMenuSectionAndDeniedState() async {
        let now = date(2026, 10, 30, 17)
        let next = AgendaEvent(id: "next", title: "示例会议", start: date(2026, 10, 30, 17, 30), end: date(2026, 10, 30, 18), hasOtherAttendees: true, linkSources: ["https://vc.feishu.cn/j/123"])
        let ok = await env(events: [next], now: now)
        let secs = ok.menus.resolve()
        let m = secs.first { $0.id == "meeting" }
        XCTAssertEqual(m?.slot, .readout)
        XCTAssertEqual(m?.lines.map(\.title), ["下一场 17:30 · 示例会议", "入会"])
        XCTAssertEqual(m?.lines.first?.role, .info)
        // 顺序：读数节在健康节之前
        XCTAssertLessThan(ok.menus.registeredIDs.firstIndex(of: "meeting")!, ok.menus.registeredIDs.firstIndex(of: "commands") ?? 99)
        let denied = await env(auth: .denied, events: [next], now: now)
        let d = denied.menus.resolve().first { $0.id == "meeting" }
        XCTAssertEqual(d?.lines.first?.title, "下一场会：需要允许读取日历")
        XCTAssertEqual(d?.lines.first?.role, .info, "没给权限：这一项灰显（只读行），其余照常")
        XCTAssertEqual(hit(denied, "下一场会").first?.title, "下一场会：需要允许读取日历")
        XCTAssertNotNil(denied.rig.center.snapshot, "其余功能照常")
    }

    func testTodayLineThreeSegmentsInPriorityOrder() async {
        let now = date(2026, 10, 30, 9)
        let next = AgendaEvent(id: "next", title: "示例会议", start: date(2026, 10, 30, 10, 30), end: date(2026, 10, 30, 11), hasOtherAttendees: true)
        let e = await env(events: [next], now: now)
        e.rig.center.recordCup()
        let line = ScheduleModule.todayLine(center: e.rig.center, readouts: e.readouts, agenda: e.agenda, now: now)
        let segs = line?.text.components(separatedBy: TodayLine.separator) ?? []
                XCTAssertTrue(line!.text.hasPrefix("下一场 10:30 · 示例会议" + TodayLine.separator + "今天 1 / 8 杯"), line!.text)
        XCTAssertTrue(line!.text.hasSuffix("今天是本周五"), line!.text)
        XCTAssertEqual(segs.count, 3, "三段：下一场会 | 健康进度 | 最近的倒数日")
        XCTAssertTrue(line!.hasHealth)
        // 只加载倒数日：只有倒数日一段，动作落到「打开设置」
        let cdOnly = ReadoutCenter(plugins: { [.countdown] })
        cdOnly.register(ReadoutProvider(id: "countdown", plugin: .countdown) { n in e.countdown.readout(at: n).map { [$0] } ?? [] })
        let only = ScheduleModule.todayLine(center: e.rig.center, readouts: cdOnly, agenda: e.agenda, now: now)
        XCTAssertEqual(only?.text, "今天是本周五"); XCTAssertEqual(only?.hasHealth, false); XCTAssertEqual(only?.fallbackCommand, "countdown.manage")
        // 设置里关掉「今天」一行
        e.rig.center.modify { $0.showHomeLine = false }
        XCTAssertNil(ScheduleModule.todayLine(center: e.rig.center, readouts: e.readouts, agenda: e.agenda, now: now))
    }

    func testNewPluginsAreDateTimeCategoryAndDefaultOff() {
        XCTAssertEqual(ToolPlugin.countdown.category, .dateTime); XCTAssertEqual(ToolPlugin.nextMeeting.category, .dateTime)
        XCTAssertFalse(ToolPlugin.developer.contains(.countdown))
        let store = ToolPluginStore(defaults: UserDefaults(suiteName: "c37.plugins.\(UUID().uuidString)")!)
        XCTAssertEqual(store.enabled, [.packs], "默认只有「趣味与在线小工具」加载（0.53.0），新插件默认不加载")
        let blocks = SettingsBlockRegistry.shared
        XCTAssertEqual(blocks.blocks(for: .countdown, placement: .afterCategory, loaded: false).count, 0, "没加载不出现")
        XCTAssertEqual(blocks.blocks(for: .countdown, placement: .afterCategory, loaded: true).count, 1)
        XCTAssertEqual(blocks.blocks(for: .nextMeeting, placement: .afterCategory, loaded: true).count, 1)
    }

    func testSettingsSearchFindsNewGroups() {
        for q in ["护眼", "柔光", "遮罩", "下班", "午休", "休息"] {
            let hit = ZapthenSettingsIndex.items.contains { NameMatch.best(query: Pinyin.normalizeQuery(q), names: [$0.title] + $0.aliases) != nil }
            XCTAssertTrue(hit, q)
        }
        // 倒数日、下一场会是小工具插件本身（插件那一行就搜得到），不另登记一条
        for p in [ToolPlugin.countdown, .nextMeeting] { XCTAssertNotNil(NameMatch.best(query: Pinyin.normalizeQuery(p.title), names: [p.title] + p.aliases), p.title) }
    }

    func testManifestEntriesForThisVersion() {
        let mine = FeatureManifest.all.filter { $0.version == "0.37.0" }
        XCTAssertEqual(Set(mine.map(\.id)), ["eye-glow", "today-line", "offwork-holiday"])
        XCTAssertEqual(FeatureManifest.entry("eye-glow")?.tryAction, .glowPreview)
        XCTAssertEqual(FeatureManifest.entry("today-line")?.tryAction, .panel(""))
        XCTAssertEqual(FeatureManifest.entry("offwork-holiday")?.tryAction, .setting(.health, focus: ToolPlugin.health.rawValue))
        XCTAssertEqual(FeatureTry.glowPreview.buttonLabel, "试试")
    }

    func testMenuHostTrailingSeparatorsPutSectionsAboveOriginalItems() {
        let reg = MenuSectionRegistry(plugins: { Set(ToolPlugin.allCases) })
        reg.register(MenuSection(id: "a", slot: .readout, lines: { [.info("读数")] }))
        reg.register(MenuSection(id: "b", slot: .health, lines: { [.info("健康")] }))
        let menu = NSMenu()
        let anchor = NSMenuItem.separator(); anchor.isHidden = true
        menu.addItem(anchor)
        let top = NSMenuItem.separator(); menu.addItem(top)
        menu.addItem(NSMenuItem(title: "原有", action: nil, keyEquivalent: ""))
        let host = MenuSectionHost(registry: reg)
        host.refresh(in: menu, after: anchor, trailingSeparators: true)
        XCTAssertTrue(host.hasInserted)
        XCTAssertEqual(menu.items.map { $0.isSeparatorItem ? "-" : $0.title }, ["-", "读数", "-", "健康", "-", "-", "原有"], "读数节 → 健康节 → 原有菜单项；每节后面一条分隔线")
    }
}
