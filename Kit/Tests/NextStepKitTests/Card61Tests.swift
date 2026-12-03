import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 0.54.0 提醒舞台与引擎：提醒是状态，等停顿才出，没响应不放宽，看东西不算离开，人走开自己结束。
@MainActor
final class Card61Tests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func item(_ kinds: [ReminderKind] = [.water], id: String = "a") -> StageItem {
        let n = ReminderNotice(id: id, category: .water, title: "喝杯水", body: "今天 3 / 8 杯", sound: false, info: [:])
        return StageItem(id: id, kinds: kinds, details: [:], notice: n, buttons: ReminderNotice.buttons(.water))
    }

    // MARK: 舞台

    func testWaitsForPauseThenExpandsThenCollapses() {
        let s = NudgeStage()
        s.enter(item(), now: t0)
        XCTAssertEqual(s.display, .none)
        s.tick(now: t0.addingTimeInterval(10), idle: 0.3, blocked: false, hovering: false)
        XCTAssertEqual(s.display, .none, "还在打字，不出")
        let e = s.tick(now: t0.addingTimeInterval(20), idle: 3, blocked: false, hovering: false)
        XCTAssertEqual(s.display, .pill)
        XCTAssertEqual(e.count, 1, "第一次展开报一次 arrived")
        s.tick(now: t0.addingTimeInterval(33), idle: 3, blocked: false, hovering: false)
        XCTAssertEqual(s.display, .pill)
        s.tick(now: t0.addingTimeInterval(35), idle: 3, blocked: false, hovering: false)
        XCTAssertEqual(s.display, .chip, "14 秒后缩成小标记，人还没回应就不走")
    }

    func testKeepTypingStillShowsAfterMaxWait() {
        let s = NudgeStage()
        s.enter(item(), now: t0)
        s.tick(now: t0.addingTimeInterval(91), idle: 0.1, blocked: false, hovering: false)
        XCTAssertEqual(s.display, .pill, "一直打字也最多等 90 秒")
    }

    func testHoverKeepsPillAndChipExpandsOnHover() {
        let s = NudgeStage()
        s.enter(item(), now: t0)
        s.tick(now: t0.addingTimeInterval(1), idle: 5, blocked: false, hovering: false)
        s.tick(now: t0.addingTimeInterval(60), idle: 5, blocked: false, hovering: true)
        XCTAssertEqual(s.display, .pill, "鼠标放上去不收")
        s.tick(now: t0.addingTimeInterval(80), idle: 5, blocked: false, hovering: false)
        XCTAssertEqual(s.display, .chip)
        s.tick(now: t0.addingTimeInterval(90), idle: 5, blocked: false, hovering: true)
        XCTAssertEqual(s.display, .pill)
    }

    func testReExpandsTwiceThenExpiresAfterAnHour() {
        let s = NudgeStage()
        s.enter(item(), now: t0)
        s.tick(now: t0.addingTimeInterval(1), idle: 5, blocked: false, hovering: false)
        s.tick(now: t0.addingTimeInterval(20), idle: 5, blocked: false, hovering: false)
        XCTAssertEqual(s.display, .chip)
        s.tick(now: t0.addingTimeInterval(601), idle: 0.2, blocked: false, hovering: false)
        XCTAssertEqual(s.display, .chip, "10 分钟到了也要等停顿")
        s.tick(now: t0.addingTimeInterval(605), idle: 3, blocked: false, hovering: false)
        XCTAssertEqual(s.display, .pill)
        s.tick(now: t0.addingTimeInterval(625), idle: 3, blocked: false, hovering: false)
        s.tick(now: t0.addingTimeInterval(1501), idle: 3, blocked: false, hovering: false)
        XCTAssertEqual(s.display, .pill)
        XCTAssertEqual(s.showRounds, 3)
        s.tick(now: t0.addingTimeInterval(1520), idle: 3, blocked: false, hovering: false)
        s.tick(now: t0.addingTimeInterval(3000), idle: 3, blocked: false, hovering: false)
        XCTAssertEqual(s.display, .chip, "第三次之后不再展开")
        let e = s.tick(now: t0.addingTimeInterval(3601), idle: 3, blocked: false, hovering: false)
        XCTAssertNil(s.item)
        XCTAssertEqual(s.display, .none)
        guard case .expired(_, let rounds, _)? = e.first else { return XCTFail("应该过期") }
        XCTAssertEqual(rounds, 3)
    }

    func testBlockedHidesAndComesBack() {
        let s = NudgeStage()
        s.enter(item(), now: t0)
        s.tick(now: t0.addingTimeInterval(1), idle: 5, blocked: false, hovering: false)
        XCTAssertEqual(s.display, .pill)
        s.tick(now: t0.addingTimeInterval(2), idle: 5, blocked: true, hovering: false)
        XCTAssertEqual(s.display, .none, "开会时隐藏")
        XCTAssertNotNil(s.item, "隐藏不是结束")
        s.tick(now: t0.addingTimeInterval(600), idle: 5, blocked: false, hovering: false)
        XCTAssertNotEqual(s.display, .none, "结束后回来")
    }

    func testResolvePartOfMergedKeepsRest() {
        let s = NudgeStage()
        s.enter(item([.sit, .water]), now: t0)
        s.tick(now: t0.addingTimeInterval(1), idle: 5, blocked: false, hovering: false)
        XCTAssertNotNil(s.resolve([.sit], now: t0.addingTimeInterval(2)))
        XCTAssertEqual(s.item?.kinds, [.water])
        XCTAssertNil(s.resolve([.sit], now: t0.addingTimeInterval(3)), "不在舞台上")
        s.resolve([.water], now: t0.addingTimeInterval(4), ack: "记下了")
        XCTAssertNil(s.item)
        XCTAssertEqual(s.display, .ack("记下了"))
        s.tick(now: t0.addingTimeInterval(6), idle: 5, blocked: false, hovering: false)
        XCTAssertEqual(s.display, .none, "回执自己收起")
        XCTAssertFalse(s.isActive)
    }

    func testAwayHoldsUntilBackThenShowsAtOnce() {
        let s = NudgeStage()
        s.enter(item(), now: t0)
        s.tick(now: t0.addingTimeInterval(120), idle: 200, blocked: false, hovering: false)
        XCTAssertEqual(s.display, .none, "人不在：不出，免得白白走完 14 秒")
        s.tick(now: t0.addingTimeInterval(240), idle: 320, blocked: false, hovering: false)
        XCTAssertEqual(s.display, .none, "等多久都不算超时")
        s.tick(now: t0.addingTimeInterval(241), idle: 0.2, blocked: false, hovering: false)
        XCTAssertEqual(s.display, .pill, "人回来就出")
    }

    func testPillDoesNotCountDownWhileAway() {
        let s = NudgeStage()
        s.enter(item(), now: t0)
        s.tick(now: t0.addingTimeInterval(1), idle: 5, blocked: false, hovering: false)
        XCTAssertEqual(s.display, .pill)
        s.tick(now: t0.addingTimeInterval(100), idle: 100, blocked: false, hovering: false)
        XCTAssertEqual(s.display, .pill, "走开时不收")
        s.tick(now: t0.addingTimeInterval(110), idle: 1, blocked: false, hovering: false)
        XCTAssertEqual(s.display, .pill, "回来还有 14 秒")
        s.tick(now: t0.addingTimeInterval(125), idle: 1, blocked: false, hovering: false)
        XCTAssertEqual(s.display, .chip)
    }

    // MARK: 信号误判

    func testShortDictationIsNotACall() {
        var r = SignalReaders()
        var mic = true
        r.micInUse = { mic }
        let bus = SystemSignalBus(readers: r)
        bus.micGrace = 90
        let s = AutoPauseSettings()
        bus.poll(now: t0, settings: s)
        bus.poll(now: t0.addingTimeInterval(15), settings: s)
        XCTAssertNil(bus.meetingReason(at: t0.addingTimeInterval(15)), "说一句话不算通话")
        mic = false
        bus.poll(now: t0.addingTimeInterval(30), settings: s)
        mic = true
        bus.poll(now: t0.addingTimeInterval(45), settings: s)
        bus.poll(now: t0.addingTimeInterval(120), settings: s)
        XCTAssertNil(bus.meetingReason(at: t0.addingTimeInterval(120)), "断过要重新算")
        bus.poll(now: t0.addingTimeInterval(135), settings: s)
        XCTAssertEqual(bus.meetingReason(at: t0.addingTimeInterval(135)), .call, "连续 90 秒才算")
    }

    func testAudioContextIsNotVideo() {
        let audio = PowerHold(pid: 329, bundleID: nil, type: "PreventUserIdleDisplaySleep", name: "com.apple.audio.context15387.preventuseridledisplaysleep", appName: nil, startedAt: nil)
        XCTAssertNil(PowerAssertionFilter.holder([audio], ignoring: [], ownPID: 1), "听歌、提示音不算看视频")
        let video = PowerHold(pid: 900, bundleID: "com.google.Chrome", type: "PreventUserIdleDisplaySleep", name: "Video Wake Lock", appName: "Chrome", startedAt: nil)
        XCTAssertNotNil(PowerAssertionFilter.holder([audio, video], ignoring: [], ownPID: 1))
    }

    // MARK: 几何

    func testGeometry() {
        let scr = OverlayScreen(id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 945))
        let pill = NudgeGeometry.pill(size: CGSize(width: 500, height: 84), screen: scr)
        XCTAssertEqual(pill.midX, 756); XCTAssertEqual(pill.maxY, 945, "贴着菜单栏下沿")
        let chip = NudgeGeometry.chip(size: CGSize(width: 60, height: 20), screen: scr, notchRight: nil)
        XCTAssertGreaterThanOrEqual(chip.minY, 945, "小标记整个在菜单栏那一条里，不遮窗口")
        XCTAssertLessThanOrEqual(chip.maxY, 982)
        let notch = NudgeGeometry.chip(size: CGSize(width: 60, height: 20), screen: scr, notchRight: 840)
        XCTAssertEqual(notch.minX, 848, "有刘海放在刘海右边")
        let hidden = OverlayScreen(id: 2, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 982))
        XCTAssertEqual(NudgeGeometry.chip(size: CGSize(width: 60, height: 20), screen: hidden, notchRight: nil).maxY, 982, "菜单栏自动隐藏时贴上沿")
    }

    // MARK: 引擎

    private func engine() -> ReminderEngine {
        var s = HealthSettings()
        s.quietEnabled = false
        for k in [ReminderKind.water, .sit] { var r = s.rule(k); r.enabled = true; s.setRule(r) }
        return ReminderEngine(settings: s, calendar: Calendar(identifier: .gregorian))
    }

    /// 从 t 起每 15 秒 tick 一次，走 minutes 分钟，闲 idle 由闭包给
    private func run(_ e: ReminderEngine, from t: inout Date, minutes: Double, idle: (Double) -> Double = { _ in 5 }) -> [EngineEvent] {
        var out: [EngineEvent] = []
        var passed = 0.0
        while passed < minutes * 60 {
            t = t.addingTimeInterval(15); passed += 15
            out += e.tick(now: t, idle: idle(passed))
        }
        return out
    }

    private func nudges(_ ev: [EngineEvent], _ k: ReminderKind) -> Int {
        ev.filter { if case .nudge(let n) = $0 { return n.kinds.contains(k) }; return false }.count
    }

    func testReadingWithoutTouchingDoesNotResetSit() {
        let e = engine()
        var t = t0
        _ = e.tick(now: t, idle: 0)
        // 每 12 分钟才碰一次键鼠（看长文、等 AI）：不算离开，45 分钟照样到点
        let ev = run(e, from: &t, minutes: 50) { p in p.truncatingRemainder(dividingBy: 720) }
        XCTAssertGreaterThanOrEqual(nudges(ev, .sit), 1)
        XCTAssertFalse(ev.contains(.naturalRest))
    }

    func testIdleFifteenMinutesResetsSit() {
        let e = engine()
        var t = t0
        _ = e.tick(now: t, idle: 0)
        _ = run(e, from: &t, minutes: 30)
        let ev = run(e, from: &t, minutes: 16) { p in p }
        XCTAssertTrue(ev.contains(.naturalRest))
        XCTAssertEqual(nudges(ev, .sit), 0)
    }

    func testNoResponseNeverRelaxes() {
        let e = engine()
        var t = t0
        _ = e.tick(now: t, idle: 0)
        let ev = run(e, from: &t, minutes: 300)
        XCTAssertGreaterThanOrEqual(nudges(ev, .water), 4)
        XCTAssertFalse(e.mem(.water).relaxed, "没响应不代表嫌勤")
        XCTAssertEqual(e.mem(.water).dodges, 0)
        XCTAssertFalse(ev.contains { if case .retunePrompt = $0 { return true }; return false })
    }

    func testExplicitSnoozesStillRelax() {
        let e = engine()
        for _ in 0..<3 { _ = e.respond(.snooze, kinds: [.water], now: t0) }
        XCTAssertTrue(e.mem(.water).relaxed)
    }

    func testLeavingAfterNudgeFinishesIt() {
        let e = engine()
        var t = t0
        _ = e.tick(now: t, idle: 0)
        let before = run(e, from: &t, minutes: 46)
        XCTAssertGreaterThanOrEqual(nudges(before, .sit), 1)
        e.signals = PauseSignals([FixedSignal()])
        let ev = run(e, from: &t, minutes: 6)
        XCTAssertTrue(ev.contains(.restedAfterNudge(.sit)), "锁屏 5 分钟：提醒自己结束")
        XCTAssertEqual(e.today(t).sitDone, 1)
    }

    func testWaterFreezesWhileAwayAndOnlyResetsAfterAnInterval() {
        let e = engine()
        var t = t0
        _ = e.tick(now: t, idle: 0)
        _ = run(e, from: &t, minutes: 40)
        _ = run(e, from: &t, minutes: 30) { p in p }     // 走开 30 分钟
        let c = e.exportTiming().counters["water"] ?? 0
        XCTAssertGreaterThan(c, 40 * 60, "走开 30 分钟不清零")
        XCTAssertLessThan(c, 56 * 60, "超过 15 分钟的部分不累计")
        _ = run(e, from: &t, minutes: 62) { p in p }     // 走开超过一个间隔
        XCTAssertEqual(e.exportTiming().counters["water"] ?? 0, 0)
    }

    func testOldRelaxedStateClearedOnce() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-c61-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HealthStore(directory: dir)
        var f = HealthFile()
        var m = RuleMemory(); m.relaxed = true; m.asked = true; m.dodges = 2
        f.memory = ["water": m]
        store.save(f)
        let c = ReminderCenter(store: store)
        XCTAssertFalse(c.engine.mem(.water).relaxed)
        c.saveOnExit()
        XCTAssertEqual(store.load().noticeVersion, 1)
    }

    // MARK: 中心：舞台接线

    private func center() -> (ReminderCenter, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-c61-\(UUID().uuidString)", isDirectory: true)
        let c = ReminderCenter(store: HealthStore(directory: dir), now: { [t0] in t0 })
        c.isHealthLoaded = { true }
        c.stageEnabled = true
        return (c, dir)
    }

    func testButtonFinishesThroughSameAccounting() {
        let (c, dir) = center()
        defer { try? FileManager.default.removeItem(at: dir) }
        var tracked: [TelemetryEvent] = []
        c.track = { tracked.append($0) }
        c.setRuleEnabled(.water, true)
        var delivered = 0
        c.deliver = { _ in delivered += 1 }
        c.handle(.nudge(Nudge(id: "n1", kinds: [.water], details: ["water": NudgeDetail(done: 2, goal: 8)], at: t0)), at: t0)
        XCTAssertEqual(delivered, 0, "胶囊样式不再发系统通知")
        XCTAssertEqual(c.stage.item?.kinds, [.water])
        c.stageButton("done")
        XCTAssertNil(c.stage.item)
        XCTAssertEqual(c.engine.today(t0).cups, 1)
        XCTAssertTrue(tracked.contains { $0.name == "health_stage" })
        if case .ack = c.stage.display {} else { XCTFail("点完有回执") }
    }

    func testSystemStyleStillNotifies() {
        let (c, dir) = center()
        defer { try? FileManager.default.removeItem(at: dir) }
        c.setRuleEnabled(.water, true)
        c.modify { $0.noticeStyle = .system }
        var delivered = 0
        c.deliver = { _ in delivered += 1 }
        c.handle(.nudge(Nudge(id: "n1", kinds: [.water], details: [:], at: t0)), at: t0)
        XCTAssertEqual(delivered, 1)
        XCTAssertNil(c.stage.item)
    }

    func testRecordCupFromElsewhereClearsPill() {
        let (c, dir) = center()
        defer { try? FileManager.default.removeItem(at: dir) }
        c.setRuleEnabled(.water, true)
        c.handle(.nudge(Nudge(id: "n1", kinds: [.water], details: [:], at: t0)), at: t0)
        c.recordCup()
        XCTAssertNil(c.stage.item, "用快捷键记了一杯，胶囊跟着走")
    }

    func testSecondKindMergesIntoStage() {
        let (c, dir) = center()
        defer { try? FileManager.default.removeItem(at: dir) }
        c.setRuleEnabled(.water, true); c.setRuleEnabled(.sit, true)
        c.handle(.nudge(Nudge(id: "n1", kinds: [.water], details: [:], at: t0)), at: t0)
        c.handle(.nudge(Nudge(id: "n2", kinds: [.sit], details: ["sit": NudgeDetail(minutes: 45)], at: t0)), at: t0)
        XCTAssertEqual(c.stage.item?.kinds, [.sit, .water], "优先级高的在前")
        XCTAssertEqual(c.stage.item?.buttons.count, 4)
    }

    func testEyeGoesToStageWithGlowAndRealSeconds() {
        let (c, dir) = center()
        defer { try? FileManager.default.removeItem(at: dir) }
        c.setRuleEnabled(.eye, true)
        c.engine.setEnabled(.eye, true)
        let t = c.engine.settings.rule(.eye)
        c.handle(.nudge(Nudge(id: "n1", kinds: [.eye], details: ["eye": NudgeDetail(minutes: t.breakSeconds)], at: t0)), at: t0)
        XCTAssertEqual(c.stage.item?.kinds, [.eye], "护眼不再只有柔光")
        XCTAssertEqual(c.stage.item?.glow, true)
        XCTAssertEqual(c.stage.item?.notice.body, L("看远处 %lld 秒", 20))
    }

    func testEngineGivesEyeSecondsNotInterval() {
        var s = HealthSettings(); s.quietEnabled = false
        var r = s.rule(.eye); r.enabled = true; r.intervalMinutes = 20; r.breakSeconds = 25; s.setRule(r)
        let e = ReminderEngine(settings: s, calendar: Calendar(identifier: .gregorian))
        var t = t0
        _ = e.tick(now: t, idle: 0)
        let ev = run(e, from: &t, minutes: 21)
        guard case .nudge(let n)? = ev.first(where: { if case .nudge = $0 { return true }; return false }) else { return XCTFail("应该到点") }
        XCTAssertEqual(n.detail(.eye).minutes, 25)
    }

    func testPreviewShowsAtOnce() {
        let (c, dir) = center()
        defer { try? FileManager.default.removeItem(at: dir) }
        c.previewStage(.eye)
        XCTAssertEqual(c.stage.display, .pill, "点「试一下」不等停顿")
    }

    func testPreviewLeavesNoRecord() {
        let (c, dir) = center()
        defer { try? FileManager.default.removeItem(at: dir) }
        c.previewStage()
        XCTAssertEqual(c.stage.item?.preview, true)
        c.stageButton("done")
        XCTAssertEqual(c.engine.today(t0).cups, 0)
    }

    // MARK: 设置路由

    func testHealthRoutesToOwnPage() {
        let nav = SettingsNavigator.shared
        nav.open(.tools, focus: ToolPlugin.health.rawValue)
        XCTAssertEqual(nav.page, .health); XCTAssertNil(nav.focusPlugin)
        nav.open(.tools, focus: "health#autopause")
        XCTAssertEqual(nav.page, .health)
        XCTAssertEqual(nav.focusRow, ToolLifecycle.anchorKey(.health, "autopause"))
        nav.go(.tools, focus: .health)
        XCTAssertEqual(nav.page, .health)
        nav.page = nil; nav.focusRow = nil
    }

    func testEveryIndexedFocusHasAPage() {
        for i in ZapthenSettingsIndex.items where i.focus == ToolPlugin.health.rawValue { XCTAssertEqual(i.page, .health, i.title) }
        XCTAssertEqual(ZapthenSettingsIndex.items.first { $0.title == L("文件架") }?.page, .shelf)
        XCTAssertEqual(ZapthenSettingsIndex.items.first { $0.title == L("权限") }?.page, .permissions)
    }

    // MARK: 遥测

    func testStageEventCarriesOnlyBuckets() {
        let e = TelemetryEvent.healthStage(outcome: .auto, rounds: .init(count: 5), wait: .init(seconds: 700))
        XCTAssertEqual(e.name, "health_stage")
        XCTAssertEqual(e.properties["rounds"] as? String, "3+")
        XCTAssertEqual(e.properties["wait"] as? String, "5-15m")
        XCTAssertEqual(Set(e.properties.keys), ["outcome", "rounds", "wait"])
    }
}

private struct FixedSignal: PauseSignal {
    func reason(at now: Date, calendar: Calendar) -> PauseReason? { .locked }
}

@MainActor
final class LaunchPlanTests: XCTestCase {
    func testRunsInOrderYieldingBetweenStepsAndTimesEach() {
        var queue: [@MainActor () -> Void] = []
        let plan = LaunchPlan(schedule: { queue.append($0) })
        var ran: [String] = []
        var finished = false
        plan.add("a") { ran.append("a") }
        plan.add([("b", { ran.append("b") }), ("c", { ran.append("c") })])
        plan.start { finished = true }
        XCTAssertTrue(ran.isEmpty, "start 本身不做事：先把主线程还给 AppKit")
        var yields = 0
        while !queue.isEmpty { let w = queue.removeFirst(); w(); yields += 1; if ran.count < 3 { XCTAssertEqual(ran.count, yields - 1 + (yields > 0 ? 1 : 0)) } }
        XCTAssertEqual(ran, ["a", "b", "c"])
        XCTAssertTrue(finished)
        XCTAssertEqual(plan.timings.map(\.name), ["a", "b", "c"])
        XCTAssertGreaterThanOrEqual(yields, 4, "每步之间都让出一次")
    }
}
