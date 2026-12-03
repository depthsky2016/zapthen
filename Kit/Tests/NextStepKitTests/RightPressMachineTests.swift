import XCTest
import CoreGraphics
@testable import NextStepKit

/// 「长按右键」状态机（0.10.0 build 24）。只喂抽象事件，不构造、不投递任何真实鼠标事件。
final class RightPressMachineTests: XCTestCase {
    private let safari = "com.apple.Safari"
    private let p = CGPoint(x: 100, y: 200)

    private func pressed(_ m: inout RightPressMachine, app: String? = "com.apple.Safari", at t: TimeInterval = 10) -> RightPressMachine.Output {
        m.handle(.down, point: p, frontApp: app, own: false, now: t)
    }

    func testDownIsSwallowedAndArmsDefaultTimer() {
        var m = RightPressMachine()
        let out = pressed(&m)
        XCTAssertFalse(out.pass, "按下先吞住")
        XCTAssertFalse(out.repostDown)
        XCTAssertEqual(out.arm?.after, 0.3, "默认按住 0.3 秒（卡 15）")
        XCTAssertEqual(RightPressMachine.defaultHoldDelay, 0.3)
    }

    func testShortPressRepostsDownExactlyOnceThenPassesUp() {
        var m = RightPressMachine()
        let token = pressed(&m).arm!.token
        let up = m.handle(.up, point: p, frontApp: safari, own: false, now: 10.12)
        XCTAssertTrue(up.pass, "真实的抬起放行")
        XCTAssertTrue(up.repostDown, "补发被吞的按下")
        XCTAssertEqual(up.outcome, .shortPress)
        XCTAssertEqual(up.heldMs, 120)
        XCTAssertNil(m.holdElapsed(token: token, now: 10.5), "抬起后定时器到点不再出面板")
        let again = m.handle(.up, point: p, frontApp: safari, own: false, now: 10.6)
        XCTAssertEqual(again, RightPressMachine.Output(pass: true), "多余的抬起原样放行，不会再补发")
    }

    func testLongPressFiresAtDownPointAndSwallowsTheUp() {
        var m = RightPressMachine()
        let token = pressed(&m).arm!.token
        _ = m.handle(.dragged, point: CGPoint(x: 103, y: 202), frontApp: safari, own: false, now: 10.2)
        let fired = m.holdElapsed(token: token, now: 10.5)
        XCTAssertEqual(fired?.fire, p, "面板出在按下点")
        XCTAssertEqual(fired?.outcome, .longPress)
        XCTAssertEqual(fired?.driftPt, 4)
        XCTAssertFalse(fired!.repostDown, "长按不补发，系统右键菜单不出")
        XCTAssertNil(m.holdElapsed(token: token, now: 10.6), "一次按下只出一次")
        let drag = m.handle(.dragged, point: CGPoint(x: 160, y: 200), frontApp: safari, own: false, now: 10.7)
        XCTAssertFalse(drag.pass)
        let up = m.handle(.up, point: p, frontApp: safari, own: false, now: 10.8)
        XCTAssertFalse(up.pass, "随后的抬起吞掉")
        XCTAssertFalse(up.repostDown)
    }

    func testSmallDriftKeepsWaitingAndIsSwallowed() {
        // 触控板物理按下时指针会漂（build 23 真机左键：0.5 s 内最多 28pt）；阈值内的拖动不交给系统、不作废长按
        var m = RightPressMachine()
        let token = pressed(&m).arm!.token
        let drag = m.handle(.dragged, point: CGPoint(x: 100 + 28, y: 200), frontApp: safari, own: false, now: 10.3)
        XCTAssertFalse(drag.pass)
        XCTAssertFalse(drag.repostDown)
        XCTAssertEqual(m.holdElapsed(token: token, now: 10.5)?.outcome, .longPress)
    }

    func testDragBeyondThresholdRepostsThenPassesEverything() {
        var m = RightPressMachine()
        let token = pressed(&m).arm!.token
        let far = CGPoint(x: 100 + RightPressMachine.dragThreshold + 1, y: 200)
        let drag = m.handle(.dragged, point: far, frontApp: safari, own: false, now: 10.1)
        XCTAssertTrue(drag.pass)
        XCTAssertTrue(drag.repostDown, "先补发按下，再放行这次拖动")
        XCTAssertEqual(drag.outcome, .dragPass)
        XCTAssertNil(m.holdElapsed(token: token, now: 10.5), "拖开后不再出面板")
        let more = m.handle(.dragged, point: CGPoint(x: 300, y: 300), frontApp: safari, own: false, now: 10.6)
        XCTAssertEqual(more, RightPressMachine.Output(pass: true), "之后的拖动原样放行、不再补发")
        let up = m.handle(.up, point: p, frontApp: safari, own: false, now: 10.7)
        XCTAssertEqual(up, RightPressMachine.Output(pass: true))
    }

    func testOwnMarkedEventsPassWithoutTouchingState() {
        var m = RightPressMachine()
        let token = pressed(&m).arm!.token
        XCTAssertEqual(m.handle(.down, point: p, frontApp: safari, own: true, now: 10.1), RightPressMachine.Output(pass: true))
        XCTAssertEqual(m.handle(.up, point: p, frontApp: safari, own: true, now: 10.1), RightPressMachine.Output(pass: true))
        XCTAssertEqual(m.holdElapsed(token: token, now: 10.5)?.outcome, .longPress, "自家补发的事件不影响正在等的那次按下")
    }

    func testPassThroughAppsAreZeroDelay() {
        var m = RightPressMachine(config: .init(passThrough: ["org.blenderfoundation.blender"]))
        let down = pressed(&m, app: "org.blenderfoundation.blender")
        XCTAssertTrue(down.pass, "名单 App 按下当场放行")
        XCTAssertNil(down.arm, "不起定时器")
        XCTAssertFalse(down.repostDown, "没吞就不补发")
        XCTAssertEqual(down.outcome, .excludedPass)
        XCTAssertEqual(m.handle(.dragged, point: CGPoint(x: 400, y: 400), frontApp: nil, own: false, now: 10.1), RightPressMachine.Output(pass: true))
        XCTAssertEqual(m.handle(.up, point: p, frontApp: nil, own: false, now: 10.2), RightPressMachine.Output(pass: true))
    }

    func testPausedPassesThrough() {
        let now = Date(timeIntervalSince1970: 1_000)
        var m = RightPressMachine(config: .init(pausedUntil: now.addingTimeInterval(60)))
        let down = m.handle(.down, point: p, frontApp: safari, own: false, now: 10, date: now)
        XCTAssertTrue(down.pass)
        XCTAssertEqual(down.outcome, .pausedPass)
    }

    func testUnmatchedUpOrDragPasses() {
        // 监听装上之前就按着的右键：抬起和拖动都原样放行
        var m = RightPressMachine()
        XCTAssertEqual(m.handle(.dragged, point: p, frontApp: safari, own: false, now: 1), RightPressMachine.Output(pass: true))
        XCTAssertEqual(m.handle(.up, point: p, frontApp: safari, own: false, now: 1), RightPressMachine.Output(pass: true))
    }

    func testStaleTimerIgnored() {
        var m = RightPressMachine()
        let first = pressed(&m).arm!.token
        _ = m.handle(.up, point: p, frontApp: safari, own: false, now: 10.1)
        let second = pressed(&m, at: 11).arm!.token
        XCTAssertNotEqual(first, second)
        XCTAssertNil(m.holdElapsed(token: first, now: 11.2), "上一次按下的定时器到点不算")
        XCTAssertEqual(m.holdElapsed(token: second, now: 11.5)?.outcome, .longPress)
    }

    func testThirdTimeoutWithinTenMinutesAutoDisables() {
        var m = RightPressMachine()
        let t = Date(timeIntervalSince1970: 0)
        XCTAssertFalse(m.tapTimedOut(at: t))
        XCTAssertFalse(m.tapTimedOut(at: t.addingTimeInterval(300)))
        XCTAssertTrue(m.tapTimedOut(at: t.addingTimeInterval(599)), "10 分钟内第 3 次")

        var spread = RightPressMachine()
        XCTAssertFalse(spread.tapTimedOut(at: t))
        XCTAssertFalse(spread.tapTimedOut(at: t.addingTimeInterval(400)))
        XCTAssertFalse(spread.tapTimedOut(at: t.addingTimeInterval(700)), "第 1 次已滑出 10 分钟窗口")
    }

    func testTimeoutDropsThePendingPress() {
        var m = RightPressMachine()
        let token = pressed(&m).arm!.token
        _ = m.tapTimedOut(at: Date())
        XCTAssertNil(m.holdElapsed(token: token, now: 10.5))
        XCTAssertEqual(m.handle(.up, point: p, frontApp: safari, own: false, now: 10.6), RightPressMachine.Output(pass: true))
    }

    func testDefaultPassThroughCoversExcludedAppsAndDragApps() {
        let d = UserDefaults(suiteName: "zapthen.rightpress.\(UUID().uuidString)")!
        let s = BarSettings(defaults: d)
        XCTAssertTrue(s.rightPressPassThrough.contains("com.1password.1password"), "不弹小条的 App 也不拦右键")
        XCTAssertTrue(s.rightPressPassThrough.contains("org.blenderfoundation.blender"))
        XCTAssertTrue(s.rightPressPassThrough.contains("com.parallels.desktop.console"))
    }
}

/// 别的进程在拦右键（如 uTools 超级面板）：设置里要提示先关掉它
final class RightTapConflictTests: XCTestCase {
    private let down = UInt64(1) << UInt64(CGEventType.rightMouseDown.rawValue)
    private let up = UInt64(1) << UInt64(CGEventType.rightMouseUp.rawValue)
    private let key = UInt64(1) << UInt64(CGEventType.keyDown.rawValue)

    func testOnlyOtherActiveEnabledRightDownTapsCount() {
        let taps: [RightTapConflict.Tap] = [
            .init(pid: 10, listenOnly: false, enabled: true, mask: down | up),      // uTools：可拦截右键 → 冲突
            .init(pid: 10, listenOnly: false, enabled: true, mask: down),           // 同一进程第二个 → 去重
            .init(pid: 11, listenOnly: true, enabled: true, mask: down),            // 只听不拦 → 不冲突
            .init(pid: 12, listenOnly: false, enabled: false, mask: down),          // 停用 → 不冲突
            .init(pid: 13, listenOnly: false, enabled: true, mask: key),            // 只拦键盘 → 不冲突
            .init(pid: 99, listenOnly: false, enabled: true, mask: down),           // 自己 → 不算
        ]
        XCTAssertEqual(RightTapConflict.conflictingPIDs(taps, ownPID: 99), [10])
    }
}

/// 左键按住（build 22～23）撤掉后，开关值迁到「长按右键」
final class RightPressMigrationTests: XCTestCase {
    private func fresh() -> UserDefaults {
        let name = "zapthen.migrate.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    func testOldSwitchUntouchedOn0_10_0BecomesOn() {
        // 作者 本机：barLongPress 从没改过（默认开），上次运行的是 0.10.0 候选
        let d = fresh()
        d.set("0.10.0", forKey: Telemetry.lastVersionKey)
        let s = BarSettings(defaults: d)
        XCTAssertEqual(s.migrateLegacyLongPress(), true)
        XCTAssertTrue(s.rightPressEnabled)
        XCTAssertNil(s.migrateLegacyLongPress(), "只迁一次")
    }

    func testExplicitOldValueIsCopiedAndOldKeyRemoved() {
        for old in [true, false] {
            let d = fresh()
            d.set(old, forKey: BarSettings.legacyLongPressKey)
            let s = BarSettings(defaults: d)
            XCTAssertEqual(s.migrateLegacyLongPress(), old)
            XCTAssertEqual(s.rightPressEnabled, old)
            XCTAssertNil(d.object(forKey: BarSettings.legacyLongPressKey))
        }
    }

    func testFreshInstallAndOldVersionsStayOff() {
        for prev in [nil, "0.9.0"] as [String?] {
            let d = fresh()
            if let prev { d.set(prev, forKey: Telemetry.lastVersionKey) }
            let s = BarSettings(defaults: d)
            XCTAssertEqual(s.migrateLegacyLongPress(), false)
            XCTAssertFalse(s.rightPressEnabled)
            // 新装用户第二次启动时「上次版本」已是 0.10.0：不能再被当成老用户打开
            d.set("0.10.0", forKey: Telemetry.lastVersionKey)
            XCTAssertNil(s.migrateLegacyLongPress())
            XCTAssertFalse(s.rightPressEnabled)
        }
    }
}
