import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 0.34.0 卡 34：B1 浮层层。窗口属性（层级、穿透、key 能力）用单测断言，全程 `presenter: .offscreen`，一个窗口也不上屏。
@MainActor
final class Card34OverlayTests: XCTestCase {
    private let left = OverlayScreen(id: 0, frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875))
    private let right = OverlayScreen(id: 1, frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080), visibleFrame: CGRect(x: 1440, y: 0, width: 1920, height: 1055))
    private var screens: [OverlayScreen] = []
    private var mouse = CGPoint(x: 100, y: 100)

    override func setUp() { screens = [left, right]; mouse = CGPoint(x: 100, y: 100) }
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private func host(reduceMotion: Bool = true) -> OverlayHost {
        let d = UserDefaults(suiteName: "c34.overlay.\(UUID().uuidString)")!
        return OverlayHost(store: OverlayFrameStore(defaults: d), presenter: .offscreen, screens: { [unowned self] in self.screens }, mouse: { [unowned self] in self.mouse }, reduceMotion: { reduceMotion })
    }

    private func spec(_ id: String, _ kind: OverlayKind, screens s: OverlayScreens = .underMouse) -> OverlaySpec {
        var sp = OverlaySpec(id: id, kind: kind, dismissal: .persistent) { Text(id).padding(20) }
        sp.screens = s
        return sp
    }

    // MARK: 三种形态的窗口属性

    func testInteractiveWindowProperties() throws {
        let h = host()
        h.show(spec("web", .interactive))
        let w = try XCTUnwrap(h.windows("web").first as? InteractiveOverlayWindow)
        XCTAssertTrue(w.canBecomeKey, "能成为 key，键盘（含输入法）进得来")
        XCTAssertFalse(w.canBecomeMain)
        XCTAssertTrue(w.styleMask.contains(.nonactivatingPanel), "不激活 Zapthen，源 App 保持前台")
        XCTAssertTrue(w.styleMask.contains(.resizable))
        XCTAssertTrue(w.isMovableByWindowBackground)
        XCTAssertFalse(w.ignoresMouseEvents)
        XCTAssertEqual(w.level, .floating)
        XCTAssertTrue(w.collectionBehavior.contains(.ignoresCycle))
        XCTAssertFalse(w.hasShadow, "阴影由 panelSurface 画")
        XCTAssertFalse(w.isOpaque)
    }

    func testPassthroughWindowProperties() throws {
        let h = host()
        h.show(spec("glow", .passthrough))
        let w = try XCTUnwrap(h.windows("glow").first as? PassthroughOverlayWindow)
        XCTAssertTrue(w.ignoresMouseEvents, "点击穿透")
        XCTAssertFalse(w.canBecomeKey, "不抢焦点")
        XCTAssertFalse(w.canBecomeMain)
        XCTAssertTrue(w.collectionBehavior.contains(.ignoresCycle), "不进窗口循环")
        XCTAssertTrue(w.collectionBehavior.contains(.stationary), "不进调度中心的窗口缩略图")
        XCTAssertTrue(w.collectionBehavior.contains(.canJoinAllSpaces))
        XCTAssertEqual(w.level, .popUpMenu)
        XCTAssertTrue(w.styleMask.contains(.nonactivatingPanel))
    }

    func testScrimWindowProperties() throws {
        let h = host()
        mouse = CGPoint(x: 1500, y: 200)           // 鼠标在右边那块屏
        h.show(spec("rest", .scrim))
        let w = try XCTUnwrap(h.windows("rest").first as? ScrimOverlayWindow)
        XCTAssertEqual(w.frame, right.frame, "盖住鼠标所在屏")
        XCTAssertTrue(w.canBecomeKey, "接 Esc")
        XCTAssertFalse(w.ignoresMouseEvents, "接点击")
        XCTAssertEqual(w.level, .screenSaver)
        XCTAssertTrue(w.collectionBehavior.contains(.stationary))
    }

    func testScrimOnlyReactsToEscapeAndClick() throws {
        let h = host()
        var dismissed = 0, clicked = 0
        var sp = spec("rest", .scrim)
        sp.onDismiss = { dismissed += 1 }
        sp.onClick = { clicked += 1 }
        h.show(sp)
        let w = try XCTUnwrap(h.windows("rest").first as? ScrimOverlayWindow)
        func key(_ code: UInt16, _ chars: String) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
        }
        w.keyDown(with: key(0, "a")); w.keyDown(with: key(36, "\r")); w.keyDown(with: key(49, " "))
        XCTAssertTrue(h.isShown("rest"), "别的键一概不理、不读内容")
        XCTAssertEqual(dismissed, 0)
        w.keyDown(with: key(53, "\u{1b}"))
        XCTAssertFalse(h.isShown("rest"), "Esc 收起")
        XCTAssertEqual(dismissed, 1)
        h.show(sp)
        let w2 = try XCTUnwrap(h.windows("rest").first as? ScrimOverlayWindow)
        w2.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        XCTAssertEqual(clicked, 1)
        XCTAssertFalse(h.isShown("rest"), "点一下也收起")
    }

    func testInteractiveEscapeDismisses() throws {
        let h = host()
        var dismissed = false
        var sp = spec("web", .interactive)
        sp.onDismiss = { dismissed = true }
        h.show(sp)
        let w = try XCTUnwrap(h.windows("web").first as? InteractiveOverlayWindow)
        w.cancelOperation(nil)
        XCTAssertFalse(h.isShown("web"))
        XCTAssertTrue(dismissed)
    }

    // MARK: 多实例、多屏

    func testManyInstancesCoexistByID() {
        let h = host()
        h.show(spec("a", .interactive)); h.show(spec("b", .interactive)); h.show(spec("glow", .passthrough)); h.show(spec("rest", .scrim))
        XCTAssertEqual(h.shownIDs, ["a", "b", "glow", "rest"])
        h.hide("a")
        XCTAssertEqual(h.shownIDs, ["b", "glow", "rest"])
        h.show(spec("b", .interactive))                 // 同一个 id 再显示 = 带到最前，不新开窗口
        XCTAssertEqual(h.windows("b").count, 1)
        h.hideAll()
        XCTAssertTrue(h.shownIDs.isEmpty)
    }

    func testPassthroughUnderMouseVersusEveryScreen() {
        let h = host()
        mouse = CGPoint(x: 2000, y: 300)
        h.show(spec("one", .passthrough, screens: .underMouse))
        h.show(spec("all", .passthrough, screens: .every))
        XCTAssertEqual(h.windows("one").map(\.frame), [right.frame])
        XCTAssertEqual(h.windows("all").map(\.frame), [left.frame, right.frame])
    }

    func testScreenRemovalRebuildsPassthroughAndClampsInteractive() throws {
        let h = host()
        h.show(spec("all", .passthrough, screens: .every))
        var sp = spec("web", .interactive)
        sp.defaultSize = CGSize(width: 400, height: 300)
        mouse = CGPoint(x: 2000, y: 300)
        h.show(sp)
        let w = try XCTUnwrap(h.windows("web").first)
        XCTAssertTrue(right.visibleFrame.contains(w.frame), "小窗在鼠标所在屏")
        screens = [left]                                // 拔掉右边那块屏
        h.screensChanged()
        XCTAssertEqual(h.windows("all").map(\.frame), [left.frame], "每屏一个：按剩下的屏重建")
        XCTAssertTrue(left.visibleFrame.contains(try XCTUnwrap(h.windows("web").first).frame), "小窗被夹回可见区")
        screens = [left, right]
        h.screensChanged()
        XCTAssertEqual(h.windows("all").count, 2, "屏幕回来：再建一个")
    }

    // MARK: 位置与大小记忆

    func testFrameIsRememberedByID() throws {
        let d = UserDefaults(suiteName: "c34.overlay.\(UUID().uuidString)")!
        let store = OverlayFrameStore(defaults: d)
        func make() -> OverlayHost { OverlayHost(store: store, presenter: .offscreen, screens: { [unowned self] in self.screens }, mouse: { [unowned self] in self.mouse }, reduceMotion: { true }) }
        let h1 = make()
        h1.show(spec("web", .interactive))
        let moved = CGRect(x: 300, y: 200, width: 500, height: 420)
        store.save("web", moved)
        h1.hide("web")
        let h2 = make()
        h2.show(spec("web", .interactive))
        XCTAssertEqual(h2.windows("web").first?.frame, moved, "下次打开回到上次的位置和大小")
        h2.show(spec("other", .interactive))
        XCTAssertNotEqual(h2.windows("other").first?.frame, moved, "按 id 记，别的 id 不受影响")
    }

    func testClampPureFunction() {
        let visible = [left.visibleFrame]
        let inside = CGRect(x: 100, y: 100, width: 400, height: 300)
        XCTAssertEqual(OverlayGeometry.clamp(inside, to: visible), inside)
        let gone = CGRect(x: 2500, y: 400, width: 400, height: 300)           // 原来在已拔掉的屏上
        let c = OverlayGeometry.clamp(gone, to: visible)
        XCTAssertTrue(left.visibleFrame.contains(c))
        XCTAssertEqual(c.size, gone.size)
        let huge = CGRect(x: -50, y: -50, width: 5000, height: 4000)
        let ch = OverlayGeometry.clamp(huge, to: visible)
        XCTAssertLessThanOrEqual(ch.width, left.visibleFrame.width)
        XCTAssertLessThanOrEqual(ch.height, left.visibleFrame.height)
        XCTAssertTrue(left.visibleFrame.contains(ch))
    }

    // MARK: 拖放提示迁移（卡 33 的 ShelfDropHint 改用穿透浮层）

    func testShelfDropHintPlacementMatchesLegacyFormula() {
        let anchor = CGRect(x: 1300, y: 876, width: 60, height: 24)
        let size = CGSize(width: 300, height: 120)
        let f = OverlayGeometry.belowWindow(anchor, size: size)
        XCTAssertEqual(f.origin.x, anchor.midX - size.width / 2)
        XCTAssertEqual(f.origin.y, anchor.minY - size.height + PanelMetrics.shadowInset - 2, "和 0.33 里 ShelfDropHint.show 的算式一致")
        XCTAssertEqual(f.size, size)
    }

    // MARK: 守卫：浮层层里不调用 NSApp.activate

    func testOverlayHostNeverActivatesApp() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/NextStepKit/Foundation/OverlayHost.swift")
        let code = try String(contentsOf: url, encoding: .utf8)
        let lines = code.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
        XCTAssertFalse(lines.contains { $0.contains(".activate(") }, "浮层层不许 NSApp.activate")
    }

    // MARK: 离屏出图：三种形态，中英 × 深浅

    private struct Sample: View {
        let title: String, detail: String, symbol: String
        var body: some View {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 20)).foregroundStyle(ZapthenStyle.text1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: ZSize.row, weight: .medium)).foregroundStyle(ZapthenStyle.text1)
                    Text(detail).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2)
                }
            }.padding(18).frame(minWidth: 260, alignment: .leading)
        }
    }

    func testRenderThreeKinds() throws {
        try RenderHarness.eachVariant { lang, dark in
            let zh = lang == "zh-Hans"
            try RenderHarness.overlay(.interactive, content: Sample(title: zh ? "示例小窗" : "Sample window", detail: zh ? "可拖、可缩、能打字，Esc 收起" : "Drag, resize, type; Esc closes", symbol: "macwindow").frame(width: 320, height: 160),
                                      dark: dark, lang: lang, name: "浮层-1可交互小窗")
            try RenderHarness.overlay(.passthrough, content: Sample(title: zh ? "示例穿透浮层" : "Sample passthrough", detail: zh ? "点击穿透，不抢焦点" : "Clicks pass through; no focus", symbol: "sparkles").panelSurface().padding(PanelMetrics.shadowInset),
                                      dark: dark, lang: lang, name: "浮层-2穿透浮层")
            try RenderHarness.overlay(.scrim, content: Sample(title: zh ? "示例整屏遮罩" : "Sample full-screen scrim", detail: zh ? "按 Esc 或点一下收起" : "Press Esc or click to close", symbol: "moon.zzz").environment(\.colorScheme, .dark),
                                      dark: dark, lang: lang, name: "浮层-3整屏遮罩")
        }
    }
}
