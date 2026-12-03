import XCTest
import AppKit
@testable import NextStepKit

/// 面板窗口本身：放到屏幕外（不上屏）量尺寸、层级、是否抢前台
@MainActor
final class PanelControllerTests: XCTestCase {
    private func makeModel() -> PanelModel {
        let ranking = Ranker.rank(profile: ContentClassifier.classify("serendipity"), app: "com.apple.Safari").map(\.action)
        return PanelModel(selection: "serendipity", sourceApp: "Safari", ranking: ranking)
    }

    func testListPanelSizeAndNoActivation() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let frontBefore = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let c = PanelController()
        c.clampsToScreen = false
        c.show(model: makeModel(), near: NSPoint(x: -30000, y: -30000))
        defer { c.close() }
        XCTAssertGreaterThan(c.frame.width, 340, "宽度 = 面板 340 + 阴影边距")
        XCTAssertGreaterThan(c.frame.height, 300, "九行列表高度应当 > 300")
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, frontBefore, "不能抢前台")
        XCTAssertTrue(c.isVisible)
        let settle = expectation(description: "window server settles")      // 让窗口服务器收到窗口
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { settle.fulfill() }
        wait(for: [settle], timeout: 3)
        // 窗口服务器那边也确实有这个窗口：层级 popUpMenu(101)，尺寸与 frame 一致
        let mine = (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? [])
            .filter { ($0[kCGWindowNumber as String] as? Int) == c.windowNumber }
        XCTAssertEqual(mine.count, 1, "窗口服务器里应当有这个面板窗口")
        XCTAssertEqual(mine.first?[kCGWindowLayer as String] as? Int, 101, "层级应是 popUpMenu")
        if let b = mine.first?[kCGWindowBounds as String] as? [String: Any] {
            XCTAssertEqual(b["Width"] as? Double ?? 0, c.frame.width, accuracy: 1)
            XCTAssertEqual(b["Height"] as? Double ?? 0, c.frame.height, accuracy: 1)
        }
    }

    /// 面板每次关闭都留下原因，真机上「面板怎么没了」靠它回读（outside-click / esc / notice-timeout / replaced / …）
    func testCloseReasonIsRecordedAndLogged() {
        _ = NSApplication.shared
        let c = PanelController()
        c.clampsToScreen = false
        var logged: [String] = []
        c.onCloseLogged = { logged.append($0) }
        c.show(model: makeModel(), near: NSPoint(x: -30000, y: -30000))
        c.show(model: makeModel(), near: NSPoint(x: -30000, y: -30000))      // 替换
        XCTAssertEqual(c.lastCloseReason, "replaced")
        c.close(reason: "outside-click")
        XCTAssertEqual(c.lastCloseReason, "outside-click")
        c.close(reason: "again")                                              // 已经关了，不重复记
        XCTAssertEqual(logged, ["replaced", "outside-click"])
    }

    func testAskModeResizes() {
        _ = NSApplication.shared
        let c = PanelController()
        c.clampsToScreen = false
        let model = makeModel()
        c.show(model: model, near: NSPoint(x: -30000, y: -30000))
        defer { c.close() }
        let listWidth = c.frame.width
        model.ask = AskModel(kind: .ask, client: FakeStreamer(pieces: []), initialMessages: [])
        model.mode = .ask(.ask)
        let exp = expectation(description: "resized")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { exp.fulfill() }
        wait(for: [exp], timeout: 2)
        XCTAssertGreaterThan(c.frame.width, listWidth)
        XCTAssertEqual(c.frame.width, PanelMetrics.askSize.width + PanelMetrics.shadowInset * 2, accuracy: 1)
    }

    func testPlacementFollowsMouseAndClamps() {
        let screen = NSRect(x: 0, y: 25, width: 1440, height: 875)       // 可见区域（去掉菜单栏）
        let size = NSSize(width: 376, height: 435)
        let inset = PanelMetrics.shadowInset
        // 屏幕中间：内容左上角在鼠标右下 6pt
        let mid = PanelPlacement.origin(size: size, mouse: NSPoint(x: 700, y: 600), visibleFrame: screen)
        XCTAssertEqual(mid.x + inset, 706, accuracy: 0.5)
        XCTAssertEqual(mid.y + size.height - inset, 594, accuracy: 0.5)
        // 右下角：整块内容都在屏幕内
        let br = PanelPlacement.origin(size: size, mouse: NSPoint(x: 1430, y: 40), visibleFrame: screen)
        XCTAssertLessThanOrEqual(br.x + size.width - inset, screen.maxX)
        XCTAssertGreaterThanOrEqual(br.y + inset, screen.minY)
        // 左上角
        let tl = PanelPlacement.origin(size: size, mouse: NSPoint(x: 2, y: 899), visibleFrame: screen)
        XCTAssertGreaterThanOrEqual(tl.x + inset, screen.minX)
        XCTAssertLessThanOrEqual(tl.y + size.height - inset, screen.maxY)
        // 不夹时原样放（自检把它放到屏幕外用）
        XCTAssertLessThan(PanelPlacement.origin(size: size, mouse: NSPoint(x: -30000, y: -30000), visibleFrame: screen, clamp: false).x, -29000)
    }
}
