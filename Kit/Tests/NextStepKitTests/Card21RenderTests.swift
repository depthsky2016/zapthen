import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit
@testable import ItemsCore

/// 0.21.0 卡 21 离屏出图：笔记页（左列表右编辑，含标题 / 列表 / 待办 / 粗体 / 引用 / 代码块 / 图片的一条示例）、空状态、新建后的空白编辑区，
/// 中英 × 深浅，零窗口上屏。全部是示例文字与程序生成的色块图片；临时库，不碰真实目录、通用剪贴板、云盘。
/// 设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。
@MainActor
final class Card21RenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card21-render-\(ProcessInfo.processInfo.processIdentifier)")
    }

    private func render<V: View>(_ view: V, size: CGSize, dark: Bool, lang: String, name: String) throws {
        let host = NSHostingView(rootView: AnyView(view.environment(\.colorScheme, dark ? .dark : .light).frame(width: size.width, height: size.height)))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)       // 不 orderFront
        window.appearance = host.appearance
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.6))
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.3))
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(png.count, 4_000, "\(lang)/\(name) 渲染结果过小，疑似空白")
        let dir = outDir.appendingPathComponent(lang, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try png.write(to: dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        host.rootView = AnyView(EmptyView()); window.contentView = nil
    }

    private func sample(_ w: Int, _ h: Int) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGradient(starting: NSColor(deviceRed: 0.96, green: 0.58, blue: 0.50, alpha: 1), ending: NSColor(deviceRed: 0.45, green: 0.55, blue: 0.85, alpha: 1))?
            .draw(in: NSRect(x: 0, y: 0, width: w, height: h), angle: 35)
        NSColor.white.withAlphaComponent(0.55).setFill()
        NSBezierPath(roundedRect: NSRect(x: CGFloat(w) * 0.2, y: CGFloat(h) * 0.3, width: CGFloat(w) * 0.6, height: CGFloat(h) * 0.4), xRadius: 18, yRadius: 18).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    private func fixture(_ lang: String, notes: Bool) throws -> (LibraryModel, URL, String?) {
        let zh = lang == "zh-Hans"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card21-fixture-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        let now = Date()
        let model = LibraryModel(store: store, vault: MemoryVault(), defaults: UserDefaults(suiteName: "card21r.\(UUID().uuidString)")!, now: { now }, tab: .notes)
        guard notes else { return (model, dir, nil) }
        var heroID: String?
        func add(_ text: String, ago: TimeInterval, image: Data? = nil, pinned: Bool = false) throws {
            let r = try store.saveNote(NoteDraft(text: text, image: image), app: nil, page: nil, now: now.addingTimeInterval(-ago))
            if pinned { try store.items.setPinned(id: r.id, true) }
            if heroID == nil { heroID = r.id }
        }
        let hero = zh ? """
        # 本周产品周报

        这周把**笔记本**做完了：*新建*、~~纯文本~~ 实时渲染的 Markdown，详见 [官网](https://example.com)。

        ## 待办
        - [x] 新建笔记入口
        - [x] 粘贴网页保留格式
        - [ ] 真机试一遍

        ## 想法
        - 标题、列表、`代码` 直接写
        1. 先写下来
        2. 再慢慢整理

        > 好记性不如烂笔头

        ```
        let note = "Markdown"
        ```

        ![封面](attachments/DEMO)
        """ : """
        # Weekly product update

        This week the **notebook** shipped: *new note*, ~~plain text~~ live-rendered Markdown, see the [site](https://example.com).

        ## To do
        - [x] New note entry points
        - [x] Keep formatting when pasting from the web
        - [ ] Try it on a real Mac

        ## Ideas
        - Headings, lists and `code` right as you type
        1. Write it down
        2. Tidy up later

        > A short pencil beats a long memory

        ```
        let note = "Markdown"
        ```

        ![Cover](attachments/DEMO)
        """
        // 主示例放最前（最后修改最新），其余几条垫在列表里
        try add(zh ? "会议纪要\n下午三点评审，确认排期" : "Meeting notes\nReview at 3 pm, confirm the schedule", ago: 3_600 * 30)
        try add(zh ? "- [ ] 买牛奶\n- [ ] 取快递" : "- [ ] Buy milk\n- [ ] Pick up parcel", ago: 3_600 * 8)
        try add(zh ? "# 读书摘记\n**重要**：先想清楚再动手" : "# Reading notes\n**Important**: think before you build", ago: 3_600 * 3, pinned: true)
        heroID = nil
        let img = sample(640, 360)
        let r = try store.saveNote(NoteDraft(text: hero, image: img), app: nil, page: nil, now: now.addingTimeInterval(-90))
        var item = try XCTUnwrap(try store.items.item(id: r.id))
        item.text = hero.replacingOccurrences(of: "attachments/DEMO", with: try XCTUnwrap(item.attachments.first).path)
        try store.items.put(item)
        model.reload()
        return (model, dir, r.id)
    }

    func testRenderNotesPage() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            for dark in [false, true] {
                try autoreleasepool {
                    let (model, dir, hero) = try fixture(lang, notes: true)
                    defer { try? FileManager.default.removeItem(at: dir) }
                    model.selection = [try! XCTUnwrap(hero)]
                    try render(LibraryView(model: model), size: CGSize(width: 900, height: 700), dark: dark, lang: lang, name: "n1-笔记页-左列表右编辑")
                }
            }
        }
    }

    func testRenderEmptyAndNewBlank() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            for dark in [false, true] {
                try autoreleasepool {
                    let (model, dir, _) = try fixture(lang, notes: false)
                    defer { try? FileManager.default.removeItem(at: dir) }
                    try render(LibraryView(model: model), size: CGSize(width: 900, height: 560), dark: dark, lang: lang, name: "n2-空状态")
                }
                try autoreleasepool {
                    let (model, dir, _) = try fixture(lang, notes: true)
                    defer { try? FileManager.default.removeItem(at: dir) }
                    model.newNote(via: .button)
                    try render(LibraryView(model: model), size: CGSize(width: 900, height: 560), dark: dark, lang: lang, name: "n3-新建后的空白编辑区")
                }
            }
        }
    }
}
