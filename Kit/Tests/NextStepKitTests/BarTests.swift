import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

@MainActor
final class BarTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 25, width: 1440, height: 875)
    private let size = CGSize(width: 330, height: 60)     // 含阴影边距

    // MARK: 小条位置（锚点 = 鼠标抬起点）

    private let inset = BarPlacement.shadowInset
    private func content(_ o: CGPoint) -> CGRect {
        CGRect(x: o.x + inset, y: o.y + inset, width: size.width - inset * 2, height: size.height - inset * 2)
    }
    /// 系统箭头光标：热点在左上，向右下延伸约 12×20
    private func cursor(_ up: CGPoint) -> CGRect { CGRect(x: up.x, y: up.y - 20, width: 12, height: 20) }
    private func firstIconCenterX(_ o: CGPoint) -> CGFloat { o.x + inset + BarPlacement.firstItemCenterOffset }
    private func place(_ down: CGPoint, _ up: CGPoint, in v: CGRect? = nil) -> CGPoint {
        BarPlacement.origin(size: size, down: down, up: up, visibleFrame: v ?? screen)
    }
    /// 通用断言：不盖光标、第一个图标离抬起点水平很近、整条在可见区域内
    private func assertSane(_ o: CGPoint, up: CGPoint, in v: CGRect? = nil, file: StaticString = #filePath, line: UInt = #line) {
        let v = v ?? screen
        let c = content(o)
        XCTAssertFalse(c.intersects(cursor(up)), "小条不能盖住光标", file: file, line: line)
        XCTAssertGreaterThanOrEqual(c.minX, v.minX, file: file, line: line)
        XCTAssertLessThanOrEqual(c.maxX, v.maxX, file: file, line: line)
        XCTAssertGreaterThanOrEqual(c.minY, v.minY, file: file, line: line)
        XCTAssertLessThanOrEqual(c.maxY, v.maxY, file: file, line: line)
    }

    func testDragDownMultiLineBarBelowEnd() {
        // 向下拖选三行：按下 y=700（上），抬起 y=640（下）→ 条在抬起点下方，不盖光标
        let down = CGPoint(x: 300, y: 700), up = CGPoint(x: 500, y: 640)
        let o = place(down, up)
        XCTAssertLessThanOrEqual(content(o).maxY, up.y - 22 + 0.5, "内容顶边在抬起点下方至少 22pt")
        XCTAssertEqual(firstIconCenterX(o), up.x + BarPlacement.firstItemBias, accuracy: 0.5)
        assertSane(o, up: up)
    }

    func testDragUpBarAboveEnd() {
        // 向上拖：抬起点比按下点高 → 条在抬起点上方 12pt
        let down = CGPoint(x: 500, y: 400), up = CGPoint(x: 300, y: 460)
        let o = place(down, up)
        XCTAssertEqual(content(o).minY, up.y + BarPlacement.aboveGap, accuracy: 0.5)
        XCTAssertEqual(firstIconCenterX(o), up.x + BarPlacement.firstItemBias, accuracy: 0.5)
        assertSane(o, up: up)
    }

    func testSameLineLeftToRightAndRightToLeftBothBelow() {
        let y: CGFloat = 500
        let ltr = place(CGPoint(x: 400, y: y), CGPoint(x: 600, y: y))
        let rtl = place(CGPoint(x: 600, y: y), CGPoint(x: 400, y: y))
        XCTAssertLessThanOrEqual(content(ltr).maxY, y - 22 + 0.5)
        XCTAssertLessThanOrEqual(content(rtl).maxY, y - 22 + 0.5)
        XCTAssertEqual(firstIconCenterX(ltr), 600 + BarPlacement.firstItemBias, accuracy: 0.5)
        XCTAssertEqual(firstIconCenterX(rtl), 400 + BarPlacement.firstItemBias, accuracy: 0.5, "右到左拖选，顺序也不反转，第一个图标仍对准抬起点")
        assertSane(ltr, up: CGPoint(x: 600, y: y)); assertSane(rtl, up: CGPoint(x: 400, y: y))
    }

    func testSameLineJitterTreatedAsSameLine() {
        // 行内手抖向上 5pt 仍按同一行放下方
        let o = place(CGPoint(x: 400, y: 500), CGPoint(x: 600, y: 505))
        XCTAssertLessThanOrEqual(content(o).maxY, 505 - 22 + 0.5)
    }

    func testDoubleClickIsSameLineBelow() {
        let p = CGPoint(x: 700, y: 500)
        let o = place(p, p)
        XCTAssertLessThanOrEqual(content(o).maxY, p.y - 22 + 0.5)
        assertSane(o, up: p)
    }

    func testBottomEdgeFlipsAbove() {
        // 下方放不下（抬起点贴近屏幕底边）→ 翻到上方，仍不盖光标
        let up = CGPoint(x: 600, y: screen.minY + 30)
        let o = place(CGPoint(x: 400, y: up.y), up)
        XCTAssertEqual(content(o).minY, up.y + BarPlacement.aboveGap, accuracy: 0.5)
        assertSane(o, up: up)
    }

    func testTopEdgeDragUpFlipsBelow() {
        let up = CGPoint(x: 600, y: screen.maxY - 8)
        let o = place(CGPoint(x: 600, y: up.y - 60), up)
        XCTAssertLessThanOrEqual(content(o).maxY, up.y - 22 + 0.5)
        assertSane(o, up: up)
    }

    func testTopEdgeSameLineStaysBelow() {
        let up = CGPoint(x: 800, y: screen.maxY - 8)
        let o = place(CGPoint(x: 700, y: up.y), up)
        XCTAssertLessThanOrEqual(content(o).maxY, up.y - 22 + 0.5)
        assertSane(o, up: up)
    }

    func testSidesClampWithoutReorderingAndNeverCoverCursor() {
        let right = CGPoint(x: 1436, y: 400), left = CGPoint(x: 3, y: 400)
        let r = place(CGPoint(x: 1300, y: 400), right), l = place(CGPoint(x: 100, y: 400), left)
        assertSane(r, up: right); assertSane(l, up: left)
        XCTAssertEqual(content(r).maxX, screen.maxX - 0.0, accuracy: 4.5, "贴右缘整体左移")
        XCTAssertEqual(content(l).minX, screen.minX, accuracy: 4.5, "贴左缘整体右移")
    }

    func testMultiScreenUsesGivenVisibleFrame() {
        // 副屏在主屏左侧（负 x）、更高；抬起点在副屏底边附近，按副屏 visibleFrame 翻转
        let second = CGRect(x: -1920, y: 100, width: 1920, height: 1000)
        let up = CGPoint(x: -1000, y: 130)
        let o = place(CGPoint(x: -1200, y: 130), up, in: second)
        assertSane(o, up: up, in: second)
        XCTAssertEqual(content(o).minY, up.y + BarPlacement.aboveGap, accuracy: 0.5)
        let up2 = CGPoint(x: -1000, y: 600)
        let o2 = place(CGPoint(x: -1200, y: 640), up2, in: second)
        XCTAssertLessThanOrEqual(content(o2).maxY, up2.y - 22 + 0.5)
        XCTAssertEqual(firstIconCenterX(o2), up2.x + BarPlacement.firstItemBias, accuracy: 0.5)
    }

    func testMouseStaysNearBarSoAwayThresholdIsNotTripped() {
        // 条离抬起点最多 24pt；鼠标继续往下移 100pt 仍远小于 180pt 的「离开」阈值
        let up = CGPoint(x: 500, y: 640)
        let o = place(CGPoint(x: 300, y: 700), up)
        let r = content(o)
        XCTAssertLessThan(BarPlacement.distance(from: up, to: r), 30)
        XCTAssertLessThan(BarPlacement.distance(from: CGPoint(x: up.x, y: up.y - 100), to: r), 180)
    }

    func testDistanceToRect() {
        let r = CGRect(x: 100, y: 100, width: 200, height: 30)
        XCTAssertEqual(BarPlacement.distance(from: CGPoint(x: 150, y: 110), to: r), 0)
        XCTAssertEqual(BarPlacement.distance(from: CGPoint(x: 150, y: 190), to: r), 60, accuracy: 0.01)
        XCTAssertEqual(BarPlacement.distance(from: CGPoint(x: 340, y: 170), to: r), 40 * 1.4142, accuracy: 0.1)
    }

    func testBarModelKeepsFourAndShortNames() {
        let m = BarModel(ranking: ActionID.allCases)
        XCTAssertEqual(m.items.count, 4)
        XCTAssertEqual(m.items.first?.label, ActionID.allCases[0].shortTitle)
    }

    /// 小条窗口放屏幕外：非激活、不能成为 key、层级 popUpMenu(101)、窗口服务器里可见、前台不变
    func testBarWindowNeverTakesFocus() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let frontBefore = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let c = BarController()
        c.clampsToScreen = false
        c.show(model: BarModel(ranking: [.ask, .translate, .flomo, .copy]), down: CGPoint(x: -30000, y: -30000), up: CGPoint(x: -29800, y: -30000))
        defer { c.hide() }
        XCTAssertTrue(c.isVisible)
        XCTAssertFalse(c.canBecomeKey, "小条不拿键盘")
        XCTAssertFalse(NSApp.isActive)
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, frontBefore, "不能抢前台")
        let settle = expectation(description: "settle")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { settle.fulfill() }
        wait(for: [settle], timeout: 3)
        let mine = (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? [])
            .filter { ($0[kCGWindowNumber as String] as? Int) == c.windowNumber }
        XCTAssertEqual(mine.count, 1)
        XCTAssertEqual(mine.first?[kCGWindowLayer as String] as? Int, 101)
        XCTAssertGreaterThan(c.frame.width, 120)
        XCTAssertLessThan(c.frame.height, 70, "小条是一条，不是面板")
    }

    // MARK: 离屏出图

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("nextstep-render-\(ProcessInfo.processInfo.processIdentifier)")
    }

    private func render(_ model: BarModel, dark: Bool, name: String) throws {
        let backdrop = dark ? Color(red: 0.11, green: 0.12, blue: 0.14) : Color(red: 0.97, green: 0.97, blue: 0.96)
        let root = BarView(model: model).environment(\.colorScheme, dark ? .dark : .light).background(backdrop)
        let host = NSHostingView(rootView: root)
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        window.appearance = host.appearance
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(png.count, 2_500, "\(name) 渲染结果过小，疑似空白")
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        try png.write(to: outDir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }

    func testRenderBars() throws {
        for dark in [false, true] {
            try render(BarModel(ranking: [.ask, .translate, .copy]), dark: dark, name: "bar-01-三个动作")
            try render(BarModel(ranking: [.todo, .calendar, .flomo, .ask]), dark: dark, name: "bar-02-四个动作")
            try render(BarModel(items: [
                BarItem(action: .todo, label: "加到提醒事项并设为下周三下午三点截止"),
                BarItem(action: .flomo, label: "记到 flomo 并附上来源网址"),
                BarItem(action: .ask), BarItem(action: .copy),
            ]), dark: dark, name: "bar-03-长文案（悬停提示，条上不显示）")
        }
    }
}
