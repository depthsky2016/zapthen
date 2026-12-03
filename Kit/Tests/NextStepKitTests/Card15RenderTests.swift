import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit
@testable import ItemsCore

/// 卡 15（0.16.0）离屏出图：「剪贴板与笔记」窗口四个标签、粘贴列表里的图片缩略图、设置「剪贴板」与「按住多久」，中英 × 深浅，零窗口上屏。
/// 示例文字、示例网址、程序生成的色块图片；临时库、内存假剪贴板，不碰真实目录和通用剪贴板。
/// 设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。
@MainActor
final class Card15RenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card15-render-\(ProcessInfo.processInfo.processIdentifier)")
    }

    private func render<V: View>(_ view: V, size: CGSize? = nil, dark: Bool, lang: String, name: String) throws {
        let backdrop = dark ? Color(red: 0.11, green: 0.12, blue: 0.14) : Color(red: 0.93, green: 0.94, blue: 0.95)
        let content = view.environment(\.colorScheme, dark ? .dark : .light)
        let host: NSHostingView<AnyView>
        if let size {
            host = NSHostingView(rootView: AnyView(content.frame(width: size.width, height: size.height)))
        } else {
            host = NSHostingView(rootView: AnyView(content.padding(10).background(backdrop)))
        }
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)   // 不 orderFront
        window.appearance = host.appearance
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let fit = size ?? host.fittingSize
        host.frame = NSRect(origin: .zero, size: fit)
        host.layoutSubtreeIfNeeded()
        // List（NSTableView）的行在下一轮主循环才建出来：让主循环转一小会儿再取像（窗口始终不上屏）
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.35))
        host.layoutSubtreeIfNeeded()
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(fit.width) * 2, pixelsHigh: Int(fit.height) * 2,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = fit
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(png.count, 2_500, "\(lang)/\(name) 渲染结果过小，疑似空白")
        let dir = outDir.appendingPathComponent(lang, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try png.write(to: dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }

    private static let installIcon: Void = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("App/Assets.xcassets/AppIcon.appiconset/icon_256x256@2x.png")
        if let img = NSImage(contentsOf: url) { img.setName("AppIcon") }
    }()

    /// 程序生成的渐变图（示例图片）
    private func sample(_ w: Int, _ h: Int, _ a: NSColor, _ b: NSColor) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGradient(starting: a, ending: b)?.draw(in: NSRect(x: 0, y: 0, width: w, height: h), angle: 35)
        NSColor.white.withAlphaComponent(0.55).setFill()
        NSBezierPath(roundedRect: NSRect(x: CGFloat(w) * 0.18, y: CGFloat(h) * 0.30, width: CGFloat(w) * 0.64, height: CGFloat(h) * 0.40), xRadius: 18, yRadius: 18).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    private struct Fixture {
        let dir: URL
        let store: Store
        let model: LibraryModel
        let suite: UserDefaults
    }

    private func fixture(_ lang: String, tab: LibraryWindowTab) throws -> Fixture {
        let zh = lang == "zh-Hans"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card15-fixture-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        store.excludedApps = { [] }
        let now = Date()
        var clock = now.addingTimeInterval(-3_600 * 5)
        let pb = FakeClipPasteboard()
        var front: String? = "com.apple.Safari"
        let rec = ClipRecorder(pasteboard: pb, store: store, frontApp: { front }, excludedApps: { [] }, now: { clock })
        rec.baseline()
        func text(_ t: String, _ app: String, ago: TimeInterval) { front = app; clock = now.addingTimeInterval(-ago); pb.set(t, types: [ClipMarkers.plainText]); rec.poll() }
        func image(_ d: Data, _ app: String, ago: TimeInterval) { front = app; clock = now.addingTimeInterval(-ago); pb.setImage(d); rec.poll() }
        text(zh ? "示例公司的报价方案 v3，周五前给对方回复" : "Example Co. pricing proposal v3 — reply before Friday", "com.apple.Notes", ago: 9_000)
        image(sample(900, 560, NSColor(calibratedRed: 0.95, green: 0.55, blue: 0.40, alpha: 1), NSColor(calibratedRed: 0.40, green: 0.35, blue: 0.75, alpha: 1)), "com.apple.Safari", ago: 5_400)
        text("https://www.example.com/products/zapthen", "com.apple.Safari", ago: 3_000)
        image(sample(640, 640, NSColor(calibratedRed: 0.25, green: 0.70, blue: 0.60, alpha: 1), NSColor(calibratedRed: 0.95, green: 0.85, blue: 0.40, alpha: 1)), "com.apple.Preview", ago: 1_200)
        text(zh ? "会议纪要：下周二上午评审，需要准备三页材料" : "Meeting notes: review next Tuesday morning, three pages needed", "com.apple.Notes", ago: 300)
        // 笔记 / 摘录
        _ = try store.saveNote(NoteDraft(text: zh ? "周五前给示例公司回报价\n要点：含税、分两期付款" : "Send Example Co. the quote before Friday\nKey points: tax included, two payments"),
                               app: "com.apple.Safari", page: PageRef(title: zh ? "示例报价单" : "Example quote sheet", url: "https://www.example.com/quote"), now: now.addingTimeInterval(-600))
        _ = try store.saveNote(NoteDraft(text: zh ? "想法：把常用回复存成片段" : "Idea: keep common replies as snippets"), app: nil, page: nil, now: now.addingTimeInterval(-7_200))
        let src = Provenance.Source(title: zh ? "示例文章：怎样整理资料" : "Example article: organising notes", url: "https://www.example.com/post", app: "Safari")
        _ = store.recordExcerptItem(text: zh ? "把记下来的东西放在一个地方，找的时候一搜就到。" : "Keep everything you save in one place, and find it with one search.", source: src, app: "com.apple.Safari", at: now.addingTimeInterval(-1_800))
        _ = store.recordExcerptItem(text: zh ? "每周回看一次摘录，比一次读很多篇更有用。" : "Reviewing excerpts weekly beats reading many pieces at once.", source: src, app: "com.apple.Safari", at: now.addingTimeInterval(-9_000))
        let suite = UserDefaults(suiteName: "zapthen.card15.render.\(UUID().uuidString)")!
        suite.set(true, forKey: BarSettings.clipHistoryKey)
        let vault = MemoryVault()
        let model = LibraryModel(store: store, vault: vault, defaults: suite, now: { now }, tab: tab)
        for (t, b, secret) in [(zh ? "常用回复：收到" : "Reply: received", zh ? "收到，我看完后今天回复你。" : "Got it — I’ll read it and reply today.", false),
                               (zh ? "公司地址" : "Office address", zh ? "示例路 88 号\n示例大厦 12 层" : "88 Example Road\nExample Tower, 12F", false),
                               (zh ? "测试令牌" : "Test token", "demo-secret-value-0000", true)] {
            _ = model.service.add(title: t, body: b, isSecret: secret, pinned: true)
        }
        model.reload()
        return Fixture(dir: dir, store: store, model: model, suite: suite)
    }

    func testRenderWindowTabs() throws {
        _ = Self.installIcon
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            for tab in LibraryWindowTab.allCases {
                let f = try fixture(lang, tab: tab)
                defer { try? FileManager.default.removeItem(at: f.dir) }
                switch tab {
                case .clipboard:
                    f.model.selection = [try XCTUnwrap(f.model.rows.first { $0.shape == .image }).id]
                    XCTAssertEqual(f.model.rows.count, 5)
                case .notes:
                    f.model.selection = [try XCTUnwrap(f.model.rows.first).id]
                case .excerpts:
                    f.model.selection = [try XCTUnwrap(f.model.rows.first).id]
                case .snippets:
                    f.model.selection = [try XCTUnwrap(f.model.snippets.first { $0.isSecret }).id]
                }
                let names: [LibraryWindowTab: String] = [.clipboard: "w1-窗口-剪贴板-图片预览", .notes: "w2-窗口-笔记-编辑", .excerpts: "w3-窗口-摘录", .snippets: "w4-窗口-片段-密钥"]
                for dark in [false, true] {
                    try render(LibraryView(model: f.model), size: CGSize(width: 900, height: 620), dark: dark, lang: lang, name: names[tab]!)
                }
                if tab == .clipboard {
                    // 文字条目的预览、筛选后的列表
                    f.model.typeFilter = .text
                    f.model.selection = [try XCTUnwrap(f.model.rows.first).id]
                    for dark in [false, true] { try render(LibraryView(model: f.model), size: CGSize(width: 900, height: 620), dark: dark, lang: lang, name: "w1b-窗口-剪贴板-文字筛选") }
                }
            }
        }
    }

    func testRenderPasteListWithImages() throws {
        _ = Self.installIcon
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let f = try fixture(lang, tab: .clipboard)
            defer { try? FileManager.default.removeItem(at: f.dir) }
            let clips = try f.store.recentClips(limit: 9)
            XCTAssertEqual(clips.filter { $0.image != nil }.count, 2)
            let list = ClipListModel(historyEnabled: true, currentPreview: lang == "zh-Hans" ? "刚复制的一句话" : "A sentence just copied", clips: clips,
                                     snippets: f.model.service.list(), now: Date(), imageRoot: f.store.items.baseDirectory)
            for dark in [false, true] {
                let m = PanelModel(selection: "", sourceApp: nil, ranking: [])
                m.clips = list; m.mode = .clips
                try render(PanelRootView(model: m), dark: dark, lang: lang, name: "w5-粘贴列表-图片缩略图")
            }
        }
    }

    func testRenderFreshImageInEntryPanel() throws {
        _ = Self.installIcon
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let f = try fixture(lang, tab: .clipboard)
            defer { try? FileManager.default.removeItem(at: f.dir) }
            let latest = try XCTUnwrap(try f.store.recentClips(limit: 50).first { $0.image != nil }?.image)
            let now = Date()
            let inputs = EntryInputs(clipboard: .init(text: nil, changedAt: now.addingTimeInterval(-8),
                                                      image: .init(thumbPath: f.store.items.baseDirectory.appendingPathComponent(try XCTUnwrap(latest.thumb)).path, size: latest.sizeText)))
            let entry = EntryModel(inputs, now: now)
            let home = PanelHomeModel(entry: entry, chips: [], sources: PanelSearchSources())
            for dark in [false, true] {
                let m = PanelModel(selection: "", sourceApp: nil, ranking: [])
                m.entry = entry; m.home = home; m.mode = .home
                try render(PanelRootView(model: m), dark: dark, lang: lang, name: "w6-随手面板-刚复制的图片")
            }
        }
    }

    func testRenderSettingsPages() throws {
        _ = Self.installIcon
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let f = try fixture(lang, tab: .clipboard)
            defer { try? FileManager.default.removeItem(at: f.dir) }
            f.suite.set(true, forKey: BarSettings.rightPressKey)
            let clipModel = ClipboardSettingsModel(store: f.store, vault: MemoryVault(), defaults: f.suite)
            let cfg = f.dir.appendingPathComponent("cfg")
            for dark in [false, true] {
                for (page, name, height) in [(SettingsRootView.Page.clipboard, "w7-设置-剪贴板", CGFloat(760)), (.general, "w8-设置-通用-按住多久", CGFloat(900))] {
                    let root = SettingsRootView(make: { SettingsView(section: $0, defaults: f.suite, packReady: true, packStatus: { true }, clipboard: clipModel, rightTapConflicts: { [] }) },
                                                model: ActionsSettingsModel(store: ActionConfigStore(url: cfg.appendingPathComponent("a.json")), defaults: f.suite),
                                                library: ExtensionLibraryModel(), page: page, height: height)
                    try render(root, dark: dark, lang: lang, name: name)
                }
            }
        }
    }
}
