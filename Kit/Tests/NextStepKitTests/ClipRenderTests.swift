import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 卡 08 离屏出图：剪贴板列表（历史关着 / 有历史与片段 / 密钥片段）、「复制这段字」小条与提示、设置「剪贴板」页，
/// 中英 × 深浅各一套，零窗口上屏。图里全是示例文字，没有真实文件夹名、密钥或复制内容。
/// 设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。
@MainActor
final class ClipRenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-clip-render-\(ProcessInfo.processInfo.processIdentifier)")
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

    private struct Sample {
        let clips: [(String, String)]       // 文字, 来源 App
        let snippets: [(String, String, Bool)]
        let current: String
        let unselectable: String
    }

    private func sample(_ lang: String) -> Sample {
        lang == "en"
        ? Sample(clips: [("Meeting notes: Q4 launch plan", "com.apple.Notes"), ("https://example.com/pricing", "com.apple.Safari"),
                         ("Invoice 2041 · total 1,280 CNY", "com.apple.mail"), ("Let's sync on Friday at 3 pm", "com.apple.TextEdit"),
                         ("brew install --cask example-app", "com.apple.Terminal"), ("Remember to book the venue", "com.apple.Notes"),
                         ("Thanks for the update!", "com.apple.mail"), ("Dear team, please find the draft attached.", "com.apple.mail"),
                         ("example.com/docs/getting-started", "com.apple.Safari")],
                 snippets: [("Home address", "12 Example Street, Sample City", false), ("Demo API key", "", true), ("Reply: running late", "Running ~10 min late, sorry!", false)],
                 current: "Draft v2 – please review", unselectable: "Couldn't connect to the server")
        : Sample(clips: [("Q4 发布会议纪要", "com.apple.Notes"), ("https://example.com/pricing", "com.apple.Safari"),
                         ("发票 2041 · 合计 1,280 元", "com.apple.mail"), ("周五下午三点对一下方案", "com.apple.TextEdit"),
                         ("brew install --cask example-app", "com.apple.Terminal"), ("记得订会议室", "com.apple.Notes"),
                         ("谢谢，收到了！", "com.apple.mail"), ("各位好，草稿见附件，请查收。", "com.apple.mail"),
                         ("example.com/docs/getting-started", "com.apple.Safari")],
                 snippets: [("家庭住址", "示例市示例路 12 号", false), ("演示用 API 密钥", "", true), ("回复：稍晚到", "我晚到十分钟左右，抱歉！", false)],
                 current: "方案第二版，请过目", unselectable: "无法连接到服务器")
    }

    private func clipsModel(history: Bool, secretRows: Bool, lang: String) -> PanelModel {
        let s = sample(lang)
        let now = Date()
        let clips = s.clips.enumerated().map { ClipItem(id: Int64($0.offset + 1), text: $0.element.0, app: $0.element.1, timestamp: now.addingTimeInterval(-Double($0.offset * $0.offset + 1) * 90), useCount: 0) }
        let snippets = s.snippets.enumerated().map { SnippetRecord(id: "s\($0.offset)", title: $0.element.0, body: $0.element.1, isSecret: $0.element.2, pinned: true, order: $0.offset) }
        let list = ClipListModel(historyEnabled: history, currentPreview: secretRows ? nil : s.current, currentHidden: secretRows,
                                 clips: secretRows ? Array(clips.prefix(2)) : clips, snippets: snippets, now: now)
        if secretRows { list.highlighted = list.rows.firstIndex { $0.secret } ?? 0 }
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.clips = list
        model.mode = .clips
        return model
    }

    private func copyBar(_ lang: String) -> BarView {
        let m = BarModel(items: [BarItem(action: .copy, label: L("复制这段字"), symbol: "doc.on.doc")])
        m.showsLabels = true
        return BarView(model: m)
    }

    func testRenderClipboardStates() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let s = sample(lang)
            for dark in [false, true] {
                try render(PanelRootView(model: clipsModel(history: false, secretRows: false, lang: lang)), dark: dark, lang: lang, name: "c1-列表-历史关着")
                try render(PanelRootView(model: clipsModel(history: true, secretRows: false, lang: lang)), dark: dark, lang: lang, name: "c2-列表-有历史与片段")
                try render(PanelRootView(model: clipsModel(history: true, secretRows: true, lang: lang)), dark: dark, lang: lang, name: "c3-列表-密钥片段")
                try render(copyBar(lang), dark: dark, lang: lang, name: "c4-复制这段字-小条")
                let notice = PanelModel(selection: "", sourceApp: nil, ranking: [])
                notice.mode = .notice(L("已复制 %lld 字", s.unselectable.count))
                try render(PanelRootView(model: notice), dark: dark, lang: lang, name: "c5-复制这段字-已复制提示")
                let paste = PanelModel(selection: "", sourceApp: nil, ranking: [])
                paste.mode = .notice(L("这里不能粘贴，已放进剪贴板"))
                try render(PanelRootView(model: paste), dark: dark, lang: lang, name: "c6-不能粘贴提示")
            }
        }
    }

    func testRenderClipboardSettingsPage() throws {
        _ = Self.installIcon
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let s = sample(lang)
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-clip-settings-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
            for (i, c) in s.clips.enumerated() { _ = try store.recordClip(text: c.0, app: c.1, at: Date().addingTimeInterval(-Double(i) * 60)) }
            let suite = UserDefaults(suiteName: "zapthen.clip.\(UUID().uuidString)")!
            suite.set(true, forKey: BarSettings.clipHistoryKey)
            let model = ClipboardSettingsModel(store: store, vault: MemoryVault(), defaults: suite)
            model.reload()
            let cfg = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-clip-cfg-\(UUID().uuidString)")
            for dark in [false, true] {
                let root = SettingsRootView(make: { SettingsView(section: $0, defaults: suite, packReady: true, packStatus: { true }, clipboard: model) },
                                            model: ActionsSettingsModel(store: ActionConfigStore(url: cfg.appendingPathComponent("a.json"))),
                                            library: ExtensionLibraryModel(), page: .clipboard, height: 820)
                try render(root, dark: dark, lang: lang, name: "c7-设置-剪贴板页")
            }
            try? FileManager.default.removeItem(at: dir)
        }
    }
}
