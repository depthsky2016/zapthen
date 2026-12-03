import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit
@testable import ItemsCore

/// 卡 14（0.15.0）离屏出图：面板「记一下」一行、⌥回车带刚复制的提示、搜索结果含「笔记」组、不打字时「最近笔记」一区、
/// 笔记小窗（含附件缩略图）、设置「AI」页，中英 × 深浅，零窗口上屏。示例文字、示例网址。
/// 设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。
@MainActor
final class Card14RenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card14-render-\(ProcessInfo.processInfo.processIdentifier)")
    }

    private func render<V: View>(_ view: V, dark: Bool, lang: String, name: String) throws {
        let backdrop = dark ? Color(red: 0.11, green: 0.12, blue: 0.14) : Color(red: 0.93, green: 0.94, blue: 0.95)
        let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light).padding(10).background(backdrop))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)   // 不 orderFront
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

    private let now = Date()

    private func sys(_ file: String, _ zh: String, _ en: String, _ lang: String) -> (AppEntry, AppChip) {
        let path = "/System/Applications/\(file).app"
        let id = "com.apple.\(file)"
        return (AppEntry(path: path, bundleID: id, names: lang == "zh-Hans" ? [zh, en] : [en, zh]), AppChip(id: id, name: lang == "zh-Hans" ? zh : en, path: path))
    }

    private func notes(_ lang: String) -> [ItemRecord] {
        let zh = lang == "zh-Hans"
        return [
            ItemRecord(kind: .note, text: zh ? "周五前给示例公司回报价" : "Send Example Co. the quote before Friday", app: "com.apple.Safari", appName: "Safari",
                       url: "https://www.example.com/quote", title: zh ? "示例报价单" : "Example quote sheet", created: now.addingTimeInterval(-600)),
            ItemRecord(kind: .note, text: zh ? "报价里要写清楚交付周期（示例）" : "Spell out the delivery time in the quote (sample)", app: "com.apple.Notes", appName: zh ? "备忘录" : "Notes",
                       created: now.addingTimeInterval(-3 * 3600)),
            ItemRecord(kind: .note, text: zh ? "看一下这篇文章" : "Read this article", app: "com.apple.Safari", appName: "Safari",
                       url: "https://example.com/articles/42", created: now.addingTimeInterval(-26 * 3600)),
        ]
    }

    private func home(lang: String, query: String, fresh: String? = nil, withRecentNotes: Bool = false, withNotes: Bool = false) -> PanelHomeModel {
        let zh = lang == "zh-Hans"
        let cat = [sys("Notes", "备忘录", "Notes", lang), sys("Calendar", "日历", "Calendar", lang), sys("Reminders", "提醒事项", "Reminders", lang),
                   sys("Mail", "邮件", "Mail", lang), sys("Maps", "地图", "Maps", lang), sys("Music", "音乐", "Music", lang)]
        let inputs = EntryInputs(
            clipboard: .init(text: zh ? "周五下午的产品评审会（示例）" : "Product review on Friday afternoon (sample)", changedAt: now.addingTimeInterval(-40)),
            clipActions: [.copy, .ask],
            page: EntryPage(target: .web(url: "https://example.com/articles/42", title: zh ? "示例文章：如何写好一份周报" : "Example article: writing a good weekly report"), source: .current, app: "com.apple.Safari"),
            installedBrowsers: BrowserCatalog.all,
            pinned: [PinnedEntry(kind: .url, name: zh ? "示例看板" : "Example board", value: "https://example.com/board")],
            recentNotes: withRecentNotes ? notes(lang) : [])
        let entry = EntryModel(inputs, now: now)
        let clips = [ClipItem(id: 1, text: zh ? "把报价发给示例公司" : "Send the quote to Example Co.", app: "com.apple.Safari", timestamp: now.addingTimeInterval(-7200), useCount: 0)]
        let m = PanelHomeModel(entry: entry, chips: cat.map(\.1),
                               sources: PanelSearchSources(apps: cat.map(\.0), entryRows: entry.rows, clips: clips, notes: withNotes ? notes(lang) : [], freshClipPreview: fresh, now: now))
        m.query = query
        return m
    }

    private func panel(_ home: PanelHomeModel) -> some View {
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = home.entry
        model.home = home
        model.mode = .home
        return PanelRootView(model: model)
    }

    func testRenderPanels() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let typed = zh ? "周五前给 A 回报价" : "Send A the quote before Friday"
            let freshLink = "https://example.com/articles/42"
            for dark in [false, true] {
                let h1 = home(lang: lang, query: typed)
                XCTAssertEqual(h1.results.first?.command, .fallbackNote(query: typed))
                try render(panel(h1), dark: dark, lang: lang, name: "n1-面板-记一下一行")
                let h2 = home(lang: lang, query: typed, fresh: freshLink)
                XCTAssertTrue(h2.results[0].detail.contains("example.com"), h2.results[0].detail)
                try render(panel(h2), dark: dark, lang: lang, name: "n2-面板-⌥回车带刚复制的")
                let h3 = home(lang: lang, query: zh ? "报价" : "quote", withNotes: true)
                XCTAssertEqual(h3.results.filter { $0.kind == .note }.count, 2)
                try render(panel(h3), dark: dark, lang: lang, name: "n3-搜索结果含笔记组")
                let h4 = home(lang: lang, query: "", withRecentNotes: true)
                try render(panel(h4), dark: dark, lang: lang, name: "n4-不打字-最近笔记")
                let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
                model.mode = .notice(zh ? "已记下" : "Saved")
                try render(PanelRootView(model: model), dark: dark, lang: lang, name: "n5-已记下提示")
            }
        }
    }

    func testRenderNoteWindowWithAttachment() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("card14-att-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let img = NSImage(size: NSSize(width: 160, height: 120), flipped: false) { rect in
            NSColor(calibratedRed: 0.36, green: 0.55, blue: 0.85, alpha: 1).setFill(); rect.fill()
            NSColor.white.withAlphaComponent(0.85).setFill(); NSBezierPath(roundedRect: rect.insetBy(dx: 30, dy: 30), xRadius: 8, yRadius: 8).fill()
            return true
        }
        let png = NSBitmapImageRep(data: img.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        try png.write(to: tmp.appendingPathComponent("a.png"))
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let item = ItemRecord(kind: .note, text: zh ? "周五前给示例公司回报价\n附：对方发来的截图" : "Send Example Co. the quote before Friday\nAttached: the screenshot they sent",
                                  attachments: [ItemAttachment(path: "a.png", type: "image/png", size: png.count)], app: "com.apple.Safari", appName: "Safari",
                                  url: "https://www.example.com/quote", title: zh ? "示例报价单" : "Example quote sheet", created: now.addingTimeInterval(-600))
            for dark in [false, true] {
                let w = ItemWindowModel(item: item)
                w.attachmentURL = { tmp.appendingPathComponent($0.path) }
                let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
                model.itemWindow = w
                model.mode = .item
                try render(PanelRootView(model: model), dark: dark, lang: lang, name: "n6-笔记小窗-含附件缩略图")
            }
        }
    }

    func testRenderSettingsAIPage() throws {
        _ = Self.installIcon
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("card14-ai-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        for i in 0..<14 { try store.items.insert(ItemRecord(kind: .note, text: "n\(i)", created: now)) }
        for i in 0..<31 { try store.items.insert(ItemRecord(kind: .excerpt, text: "e\(i)", created: now)) }
        for i in 0..<52 { try store.items.insert(ItemRecord(kind: .selection, text: "s\(i)", created: now)) }
        for i in 0..<120 { try store.items.insert(ItemRecord(kind: .clip, text: "c\(i)", created: now)) }
        let suite = UserDefaults(suiteName: "zapthen.card14.\(UUID().uuidString)")!
        let cfg = dir.appendingPathComponent("a.json")
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let ai = AIAccessModel(store: store, helperPath: "/Applications/Zapthen.app/Contents/Helpers/zapthen-mcp")
            XCTAssertEqual(ai.total, 217)
            XCTAssertEqual(ai.claudeCodeCommand, "claude mcp add --scope user zapthen -- /Applications/Zapthen.app/Contents/Helpers/zapthen-mcp")
            XCTAssertTrue(ai.claudeDesktopJSON.contains("\"command\": \"/Applications/Zapthen.app/Contents/Helpers/zapthen-mcp\""))
            let model = ActionsSettingsModel(store: ActionConfigStore(url: cfg), defaults: suite)
            for dark in [false, true] {
                let root = SettingsRootView(make: { SettingsView(section: $0, defaults: suite, packReady: true, packStatus: { true }) },
                                            model: model, library: ExtensionLibraryModel(), ai: ai, page: .ai, height: 1080)
                try render(root, dark: dark, lang: lang, name: "n7-设置-AI页")
            }
        }
    }
}
