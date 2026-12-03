import XCTest
@testable import NextStepKit

final class SelectionDetectorTests: XCTestCase {
    private let safari = "com.apple.Safari"
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

    private func drag(_ d: inout SelectionDetector, from a: CGPoint = CGPoint(x: 100, y: 500), to b: CGPoint = CGPoint(x: 260, y: 500),
                      app: String? = "com.apple.Safari", now: Date? = nil) -> [SelectionDetector.Command] {
        let n = now ?? t0
        _ = d.handle(.mouseDown(clickCount: 1, point: a), frontApp: app, now: n)
        _ = d.handle(.mouseDragged(point: CGPoint(x: (a.x + b.x) / 2, y: a.y)), frontApp: app, now: n)
        return d.handle(.mouseUp(clickCount: 1, point: b, shift: false), frontApp: app, now: n)
    }

    /// 读到一次字，走完 read → show
    private func show(_ d: inout SelectionDetector, text: String, cmds: [SelectionDetector.Command], app: String? = "com.apple.Safari") -> [SelectionDetector.Command] {
        guard case .read(let token, _)? = cmds.first else { XCTFail("应当先要求读选区：\(cmds)"); return [] }
        return d.readFinished(token: token, result: .text(text), frontApp: app, now: t0)
    }

    func testDragSelectReadsAfterDebounceThenShows() {
        var d = SelectionDetector()
        let cmds = drag(&d)
        guard case .read(_, let after)? = cmds.first, cmds.count == 1 else { return XCTFail("\(cmds)") }
        XCTAssertGreaterThanOrEqual(after, 0.06); XCTAssertLessThanOrEqual(after, 0.1, "去抖 60～100 ms")
        let shown = show(&d, text: "serendipity", cmds: cmds)
        XCTAssertEqual(shown, [.show(text: "serendipity", down: pt(100, 500), up: pt(260, 500), app: safari)])
        XCTAssertTrue(d.isBarVisible)
    }

    func testDoubleClickWordShows() {
        var d = SelectionDetector()
        _ = d.handle(.mouseDown(clickCount: 1, point: pt(50, 50)), frontApp: safari, now: t0)
        _ = d.handle(.mouseUp(clickCount: 1, point: pt(50, 50), shift: false), frontApp: safari, now: t0)
        _ = d.handle(.mouseDown(clickCount: 2, point: pt(50, 50)), frontApp: safari, now: t0)
        let cmds = d.handle(.mouseUp(clickCount: 2, point: pt(50, 50), shift: false), frontApp: safari, now: t0)
        XCTAssertEqual(show(&d, text: "word", cmds: cmds).count, 1)
    }

    func testTripleClickLineShows() {
        var d = SelectionDetector()
        _ = d.handle(.mouseDown(clickCount: 3, point: pt(50, 50)), frontApp: safari, now: t0)
        let cmds = d.handle(.mouseUp(clickCount: 3, point: pt(50, 50), shift: false), frontApp: safari, now: t0)
        XCTAssertEqual(show(&d, text: "整行文字", cmds: cmds).count, 1)
    }

    func testShiftClickExtendsSelection() {
        var d = SelectionDetector()
        _ = d.handle(.mouseDown(clickCount: 1, point: pt(50, 50)), frontApp: safari, now: t0)
        let cmds = d.handle(.mouseUp(clickCount: 1, point: pt(50, 50), shift: true), frontApp: safari, now: t0)
        XCTAssertEqual(cmds.count, 1)
    }

    func testPlainClickNeverReads() {
        var d = SelectionDetector()
        _ = d.handle(.mouseDown(clickCount: 1, point: pt(50, 50)), frontApp: safari, now: t0)
        XCTAssertEqual(d.handle(.mouseUp(clickCount: 1, point: pt(51, 50), shift: false), frontApp: safari, now: t0), [], "单击是取消选中，不读")
        // 抖动不足阈值也算单击
        _ = d.handle(.mouseDown(clickCount: 1, point: pt(50, 50)), frontApp: safari, now: t0)
        _ = d.handle(.mouseDragged(point: pt(52, 51)), frontApp: safari, now: t0)
        XCTAssertEqual(d.handle(.mouseUp(clickCount: 1, point: pt(52, 51), shift: false), frontApp: safari, now: t0), [])
    }

    func testClickElsewhereHides() {
        var d = SelectionDetector()
        _ = show(&d, text: "abc", cmds: drag(&d))
        XCTAssertEqual(d.handle(.mouseDown(clickCount: 1, point: pt(900, 900)), frontApp: safari, now: t0), [.hide(.mouseDown)])
        XCTAssertFalse(d.isBarVisible)
    }

    func testScrollHides() {
        var d = SelectionDetector()
        _ = show(&d, text: "abc", cmds: drag(&d))
        XCTAssertEqual(d.handle(.scroll, frontApp: safari, now: t0), [.hide(.scroll)])
    }

    func testEscAndOtherKeysHide() {
        var d = SelectionDetector()
        _ = show(&d, text: "abc", cmds: drag(&d))
        XCTAssertEqual(d.handle(.keyDown(keyCode: 53), frontApp: safari, now: t0), [.hide(.esc)])
        _ = show(&d, text: "abc", cmds: drag(&d))
        XCTAssertEqual(d.handle(.keyDown(keyCode: 0), frontApp: safari, now: t0), [.hide(.key)])
    }

    func testAppSwitchAndMouseAwayHide() {
        var d = SelectionDetector()
        _ = show(&d, text: "abc", cmds: drag(&d))
        XCTAssertEqual(d.handle(.mouseMoved(distanceFromBar: 40), frontApp: safari, now: t0), [], "靠近小条不消失")
        XCTAssertEqual(d.handle(.mouseMoved(distanceFromBar: 400), frontApp: safari, now: t0), [.hide(.mouseAway)])
        _ = show(&d, text: "abc", cmds: drag(&d))
        XCTAssertEqual(d.handle(.appActivated(bundleID: "com.apple.mail"), frontApp: "com.apple.mail", now: t0), [.hide(.appSwitch)])
    }

    func testLateAppActivationDoesNotSwallowPendingRead() {
        var d = SelectionDetector()
        guard case .read(let token, _)? = drag(&d).first else { return XCTFail() }
        XCTAssertEqual(d.handle(.appActivated(bundleID: safari), frontApp: safari, now: t0), [])
        XCTAssertEqual(d.readFinished(token: token, result: .text("abc"), frontApp: safari, now: t0).count, 1)
    }

    func testHideIsSilentWhenNothingVisible() {
        var d = SelectionDetector()
        XCTAssertEqual(d.handle(.scroll, frontApp: safari, now: t0), [])
        XCTAssertEqual(d.handle(.keyDown(keyCode: 53), frontApp: safari, now: t0), [])
    }

    func testUnchangedSelectionDoesNotReshow() {
        var d = SelectionDetector()
        let cmds = drag(&d)
        guard case .read(let token, _)? = cmds.first else { return XCTFail() }
        XCTAssertEqual(d.readFinished(token: token, result: .text("abc"), frontApp: safari, now: t0).count, 1)
        // 同一手势又读到一次同样的字（例如 App 补发了选区变化通知）
        XCTAssertEqual(d.readFinished(token: token, result: .text("abc"), frontApp: safari, now: t0), [])
        // 字变了就更新
        XCTAssertEqual(d.readFinished(token: token, result: .text("abcd"), frontApp: safari, now: t0).count, 1)
    }

    func testExcludedAppNeverReads() {
        var d = SelectionDetector(config: .init(excluded: ["com.1password.1password"]))
        XCTAssertEqual(drag(&d, app: "com.1password.1password"), [])
        XCTAssertFalse(d.isBarVisible)
        XCTAssertEqual(drag(&d, app: safari).count, 1, "别的 App 不受影响")
    }

    func testOwnAppDisabledAndPausedNeverRead() {
        var d = SelectionDetector()
        XCTAssertEqual(drag(&d, app: AppIdentity.bundleID), [], "NextStep 自己的窗口不弹")
        d.config.enabled = false
        XCTAssertEqual(drag(&d), [])
        d.config.enabled = true
        d.config.pausedUntil = t0.addingTimeInterval(3600)
        XCTAssertEqual(drag(&d), [], "暂停期内不弹")
        XCTAssertEqual(drag(&d, now: t0.addingTimeInterval(3601)).count, 1, "暂停到点自动恢复")
    }

    func testEmptyReadRetriesOnceThenGivesUp() {
        var d = SelectionDetector()
        guard case .read(let token, _)? = drag(&d).first else { return XCTFail() }
        let retry = d.readFinished(token: token, result: .empty(reason: "no-selection"), frontApp: safari, now: t0)
        XCTAssertEqual(retry, [.read(token: token, after: SelectionDetector.retryDelay)])
        XCTAssertEqual(d.readFinished(token: token, result: .empty(reason: "no-selection"), frontApp: safari, now: t0), [])
        XCTAssertFalse(d.isBarVisible)
    }

    func testStaleReadIsDropped() {
        var d = SelectionDetector()
        guard case .read(let token, _)? = drag(&d).first else { return XCTFail() }
        _ = d.handle(.scroll, frontApp: safari, now: t0)         // 读的途中又有事件
        XCTAssertEqual(d.readFinished(token: token, result: .text("abc"), frontApp: safari, now: t0), [])
        XCTAssertFalse(d.isBarVisible)
    }

    func testNewMouseDownCancelsPendingRead() {
        var d = SelectionDetector()
        guard case .read(let token, _)? = drag(&d).first else { return XCTFail() }
        _ = d.handle(.mouseDown(clickCount: 1, point: pt(5, 5)), frontApp: safari, now: t0)
        XCTAssertEqual(d.readFinished(token: token, result: .text("abc"), frontApp: safari, now: t0), [])
    }

    func testBarDismissedAllowsSameTextAgain() {
        var d = SelectionDetector()
        _ = show(&d, text: "abc", cmds: drag(&d))
        d.barDismissed()
        XCTAssertEqual(show(&d, text: "abc", cmds: drag(&d)).count, 1)
    }

    // MARK: 漏弹

    func testMissRecordedWhenHotkeyFollowsFailedRead() {
        var d = SelectionDetector()
        guard case .read(let token, _)? = drag(&d, app: "com.microsoft.VSCode").first else { return XCTFail() }
        _ = d.readFinished(token: token, result: .empty(reason: "no-selection"), frontApp: "com.microsoft.VSCode", now: t0)
        _ = d.readFinished(token: token, result: .empty(reason: "no-selection"), frontApp: "com.microsoft.VSCode", now: t0)
        let miss = d.hotkeyPressed(now: t0.addingTimeInterval(1.2))
        XCTAssertEqual(miss, .init(app: "com.microsoft.VSCode", reason: "no-selection", ageMs: 1200))
        XCTAssertNil(d.hotkeyPressed(now: t0.addingTimeInterval(1.3)), "一次手势只记一次")
    }

    func testNoMissWhenBarWasShownOrTooLate() {
        var d = SelectionDetector()
        _ = show(&d, text: "abc", cmds: drag(&d))
        XCTAssertNil(d.hotkeyPressed(now: t0.addingTimeInterval(1)), "小条弹出过，不算漏弹")
        guard case .read(let token, _)? = drag(&d).first else { return XCTFail() }
        _ = d.readFinished(token: token, result: .unavailable(reason: "not-trusted"), frontApp: safari, now: t0)
        XCTAssertNil(d.hotkeyPressed(now: t0.addingTimeInterval(3.5)), "超过 3 秒不算")
    }

    func testMissForExcludedAndIgnoredTarget() {
        var d = SelectionDetector(config: .init(excluded: ["com.apple.Terminal"]))
        _ = drag(&d, app: "com.apple.Terminal")
        XCTAssertEqual(d.hotkeyPressed(now: t0.addingTimeInterval(1))?.reason, "excluded")
        guard case .read(let token, _)? = drag(&d).first else { return XCTFail() }
        _ = d.readFinished(token: token, result: .ignored(reason: "non-text-target"), frontApp: safari, now: t0)
        XCTAssertNil(d.hotkeyPressed(now: t0.addingTimeInterval(1)), "拖的是按钮或窗口，不算漏弹")
    }

    // 左键按住（卡 08）在 build 24 撤掉后留下的两条：自家弹的「复制这段字」小条照样能被下一次点击收掉；右键不算选择的开始

    func testExternalBarIsDismissedByNextClick() {
        var d = SelectionDetector()
        d.barShownExternally()
        XCTAssertTrue(d.isBarVisible)
        XCTAssertEqual(d.handle(.mouseDown(clickCount: 1, point: CGPoint(x: 9, y: 9)), frontApp: safari, now: t0), [.hide(.mouseDown)])
    }

    func testRightClickThenLeftClickIsNotASelection() {
        var d = SelectionDetector()
        _ = d.handle(.mouseDown(clickCount: 1, point: .zero), frontApp: safari, now: t0)
        XCTAssertEqual(d.handle(.secondaryMouseDown(point: .zero), frontApp: safari, now: t0), [])
        XCTAssertEqual(d.handle(.mouseUp(clickCount: 1, point: CGPoint(x: 40, y: 0), shift: false), frontApp: safari, now: t0), [],
                       "右键作废了左键按下，随后的抬起不读选区")
        _ = d.handle(.mouseDown(clickCount: 1, point: .zero), frontApp: safari, now: t0)
        XCTAssertEqual(d.handle(.mouseUp(clickCount: 1, point: .zero, shift: false), frontApp: safari, now: t0), [])
    }
}
