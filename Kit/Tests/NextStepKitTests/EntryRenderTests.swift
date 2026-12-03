import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 卡 09（0.12.0）离屏出图：入口面板五个场景、剪贴板列表顶上的「刚才看的那页」、设置里的常用入口（列表与添加表单），
/// 中英 × 深浅，零窗口上屏。图里全是示例文字、示例网址和示例路径。
/// 设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。
@MainActor
final class EntryRenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-entry-render-\(ProcessInfo.processInfo.processIdentifier)")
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

    func testRenderEntryPanels() throws {
        let now = Date()
        let actions: [ActionID] = [.translate, .ask, .flomo, .copy, .google]
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let clip = EntryInputs.Clipboard(text: zh ? "下周三下午三点和示例公司的产品评审会" : "Product review with Example Co. next Wednesday at 3 pm", changedAt: now.addingTimeInterval(-40))
            let web = EntryPage(target: .web(url: "https://example.com/articles/42", title: zh ? "示例文章：如何写好一份周报" : "Example article: writing a good weekly report"), source: .current, app: "com.apple.Safari")
            let recent = EntryPage(target: .web(url: "https://example.com/articles/42", title: zh ? "示例文章：如何写好一份周报" : "Example article: writing a good weekly report"), source: .recent, app: "com.google.Chrome")
            let file = EntryPage(target: .file(path: "/Users/example/Documents/" + (zh ? "季度报告.pdf" : "quarterly-report.pdf")), source: .current, app: "com.apple.Preview")
            let pinned = [PinnedEntry(kind: .url, name: zh ? "示例看板" : "Example board", value: "https://example.com/board"),
                          PinnedEntry(kind: .app, name: zh ? "示例计算器" : "Example Calculator", value: "com.example.calc"),
                          PinnedEntry(kind: .shortcut, name: zh ? "整理桌面" : "Tidy desktop", value: "Tidy desktop")]
            let browsers = BrowserCatalog.all
            let scenarios: [(String, EntryInputs)] = [
                ("e1-刚复制+网页", EntryInputs(clipboard: clip, clipActions: actions, page: web, installedBrowsers: browsers, pinned: pinned)),
                ("e2-只有文件", EntryInputs(clipboard: nil, clipActions: actions, page: file, installedBrowsers: browsers)),
                ("e3-只有固定入口", EntryInputs(clipboard: nil, clipActions: actions, pinned: pinned)),
                ("e4-只有刚才看的那页", EntryInputs(clipboard: nil, clipActions: actions, page: recent, installedBrowsers: browsers)),
                ("e5-全空", EntryInputs()),
                ("e6-刚复制的已隐藏", EntryInputs(clipboard: .init(text: nil, hidden: true, changedAt: now), clipActions: actions, pinned: Array(pinned.prefix(1)))),
            ]
            for dark in [false, true] {
                for (name, inputs) in scenarios {
                    let entry = EntryModel(inputs, now: now)
                    let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
                    model.entry = entry
                    model.mode = .entry
                    try render(PanelRootView(model: model), dark: dark, lang: lang, name: name)
                }
            }
        }
    }

    func testRenderClipListWithRecentPage() throws {
        let now = Date()
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let page = RecentPage(title: zh ? "示例文章：如何写好一份周报" : "Example article: writing a good weekly report", url: "https://example.com/articles/42",
                                  app: "com.apple.Safari", capturedAt: now.addingTimeInterval(-150))
            let clips = [ClipItem(id: 1, text: zh ? "周五下午三点开会" : "Meeting Friday at 3 pm", app: "com.apple.Notes", timestamp: now.addingTimeInterval(-90), useCount: 0),
                         ClipItem(id: 2, text: "https://example.com/pricing", app: "com.apple.Safari", timestamp: now.addingTimeInterval(-600), useCount: 0)]
            for dark in [false, true] {
                let list = ClipListModel(historyEnabled: true, currentPreview: zh ? "示例文字" : "Sample text", clips: clips, recentPage: page, now: now)
                let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
                model.clips = list
                model.mode = .clips
                try render(PanelRootView(model: model), dark: dark, lang: lang, name: "c1-剪贴板列表-顶上刚才看的那页")
            }
        }
    }

    func testRenderSettingsPinned() throws {
        _ = Self.installIcon
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-entry-settings-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let suite = UserDefaults(suiteName: "zapthen.entry.\(UUID().uuidString)")!
            let store = PinnedEntryStore(defaults: suite)
            store.add(PinnedEntry(kind: .url, name: zh ? "示例看板" : "Example board", value: "https://example.com/board"))
            store.add(PinnedEntry(kind: .app, name: zh ? "示例计算器" : "Example Calculator", value: "com.example.calc"))
            store.add(PinnedEntry(kind: .shortcut, name: zh ? "整理桌面" : "Tidy desktop", value: "Tidy desktop"))
            let model = ActionsSettingsModel(store: ActionConfigStore(url: dir.appendingPathComponent("a.json")), defaults: suite)
            XCTAssertEqual(model.pinned.count, 3)
            for dark in [false, true] {
                let root = SettingsRootView(make: { SettingsView(section: $0, defaults: suite, packReady: true, packStatus: { true }) },
                                            model: model, library: ExtensionLibraryModel(), page: .actions, height: 1250)
                try render(root, dark: dark, lang: lang, name: "s1-设置-动作页-常用入口")
                try render(PinnedEntryEditor(save: { _, _ in }, cancel: {}).background(Color(nsColor: .windowBackgroundColor)), dark: dark, lang: lang, name: "s2-设置-添加常用入口")
            }
        }
    }
}
