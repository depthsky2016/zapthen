import XCTest
import SwiftUI
import AppKit
import WebKit
@testable import NextStepKit
@testable import ItemsCore

/// 0.39.0 卡 39 离屏出图：网站小窗（内容是本地示例 HTML 的快照，标题「示例网站」，不联网）、打不开的友好页、设置里展开的网站列表（3 个示例网站）、
/// 添加网站（模板列表 + 自己填）、面板里打网站名出行与行展开动作、常驻快捷方式里固定的两个网站（首字母方块）。
/// 中英 × 深浅，零窗口上屏。设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。
/// 示例网站名只用虚构的；不出现任何真实网站的页面截图和 logo（模板列表里的名字是「添加网站」这一处该有的）。
@MainActor
final class Card39RenderTests: XCTestCase {
    private var dir: URL!
    private var defaults: UserDefaults!
    private var manager: WebSiteManager!
    private var savedCenter: ShortcutCenter!
    private var storeIDs: [UUID] = []

    override func setUp() {
        savedCenter = ShortcutCenter.shared
        NewMarkCenter.shared.autoView = false
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("card39-render-\(UUID().uuidString)")
        defaults = UserDefaults(suiteName: "card39r-\(UUID().uuidString)")!
    }

    override func tearDown() async throws {
        Localizer.languageOverride = "zh-Hans"
        ShortcutCenter.shared = savedCenter
        NewMarkCenter.shared.autoView = true
        NewMarkCenter.shared.state = nil
        WebPanelModule.unregisterSites(.shared)
        for id in storeIDs { await WebSiteManager.eraseStore(id) }
        try? FileManager.default.removeItem(at: dir)
    }

    // MARK: 世界

    private func names(_ lang: String) -> [String] { lang == "zh-Hans" ? ["示例网站", "我的博客", "行情看板"] : ["Sample Site", "My Blog", "Dashboard"] }

    /// 三个示例网站；第一个有一张（合成的）站点图标，另外两个画首字母方块
    private func world(_ lang: String) throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("card39-render-\(UUID().uuidString)")
        defaults = UserDefaults(suiteName: "card39r-\(UUID().uuidString)")!
        let transport = IconTransport(); transport.status = 404
        manager = WebSiteManager(directory: dir, pinned: PinnedEntryStore(defaults: defaults), shortcuts: ShortcutStore(defaults: defaults), frames: OverlayFrameStore(defaults: defaults),
                                 client: DataSourceClient(transport: transport))
        manager.track = { _ in }
        let hosts = ["sample.example.com", "blog.example.org", "board.example.net"]
        for (i, n) in names(lang).enumerated() { storeIDs.append(try manager.add(name: n, urlText: hosts[i], mobile: i != 2, from: .custom).get().storeID) }
        let id = manager.sites[0].id
        try FileManager.default.createDirectory(at: manager.iconDirectory, withIntermediateDirectories: true)
        try syntheticIcon().write(to: manager.iconURL(id))
        ShortcutCenter.shared = ShortcutCenter(defaults: defaults, plugins: { [.web] }, pinned: { PinnedEntryStore(defaults: self.defaults).load() }, system: { [] })
    }

    private func syntheticIcon() -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(red: 0.96, green: 0.56, blue: 0.24, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: 6, y: 6, width: 52, height: 52)).fill()
        NSColor.white.setFill()
        NSBezierPath(roundedRect: NSRect(x: 24, y: 20, width: 16, height: 24), xRadius: 4, yRadius: 4).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    // MARK: 本地示例页的快照（真的用 WKWebView 画出来，再贴进小窗；零窗口上屏）

    private func sampleHTML(_ lang: String, dark: Bool) -> String {
        let zh = lang == "zh-Hans"
        let title = zh ? "示例网站" : "Sample Site", sub = zh ? "示例内容，不联网" : "Sample content, offline"
        let bg = dark ? "#16181d" : "#f4f5f7", card = dark ? "#222630" : "#ffffff", ink = dark ? "#e8ecf3" : "#1d2430", mute = dark ? "#8b94a5" : "#6b7587", line = dark ? "#2d3341" : "#e6e9ef"
        let cards = (1...5).map { i in
            "<div class='c'><div class='a'></div><div class='t'><b>\(zh ? "示例用户 \(i)" : "Example user \(i)")</b><span>\(zh ? "刚刚" : "just now")</span><p>\(zh ? "这是一条示例内容，用来看小窗里手机宽的排版。" : "A sample post to show the phone-width layout in the window.")</p><i></i></div></div>"
        }.joined()
        return """
        <html><head><meta name='viewport' content='width=device-width,initial-scale=1'><title>\(title)</title><style>
        body{margin:0;background:\(bg);color:\(ink);font:15px -apple-system,system-ui,sans-serif}
        h1{margin:0;padding:18px 16px 4px;font-size:20px}.s{padding:0 16px 12px;color:\(mute);font-size:13px}
        .c{display:flex;gap:10px;margin:0 12px 10px;padding:12px;background:\(card);border:1px solid \(line);border-radius:12px}
        .a{flex:none;width:36px;height:36px;border-radius:18px;background:linear-gradient(135deg,#8fb7ff,#5e86e6)}
        .t{flex:1}.t span{margin-left:8px;color:\(mute);font-size:12px}.t p{margin:4px 0 8px;line-height:1.45}.t i{display:block;height:90px;border-radius:8px;background:\(dark ? "#2b3140" : "#e9edf5")}
        </style></head><body><h1>\(title)</h1><div class='s'>\(sub)</div>\(cards)</body></html>
        """
    }

    private final class Loaded: NSObject, WKNavigationDelegate {
        var done = false
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done = true }
    }

    private func snapshot(lang: String, dark: Bool, size: CGSize) async -> NSImage? {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: cfg)
        web.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: true)      // 不 orderFront
        window.contentView = web
        let loaded = Loaded()
        web.navigationDelegate = loaded
        web.loadHTMLString(sampleHTML(lang, dark: dark), baseURL: nil)
        let end = Date().addingTimeInterval(10)
        while !loaded.done, Date() < end { try? await Task.sleep(nanoseconds: 30_000_000) }
        try? await Task.sleep(nanoseconds: 300_000_000)
        let cfgSnap = WKSnapshotConfiguration()
        cfgSnap.rect = CGRect(origin: .zero, size: size)
        let img = try? await web.takeSnapshot(configuration: cfgSnap)
        window.contentView = nil
        return img
    }

    private func samplePage(_ lang: String, dark: Bool, size: CGSize) async -> AnyView {
        if let img = await snapshot(lang: lang, dark: dark, size: size) {
            return AnyView(Image(nsImage: img).resizable().frame(width: size.width, height: size.height))
        }
        return AnyView(Color.gray.frame(width: size.width, height: size.height))
    }

    // MARK: 小窗

    private func frameView(_ name: String, web: AnyView, hint: Bool = false, failed: Bool = false, canGoBack: Bool = false, loading: Bool = false) -> some View {
        WebPanelFrame(name: name, canGoBack: canGoBack, loading: loading, progress: 0.62, showHint: hint, failed: failed,
                      back: {}, reload: {}, openInBrowser: {}, close: {}, dismissHint: {}) { web }
            .frame(width: 390, height: 720)
    }

    func testRenderWindowAndFailedPage() async throws {
        for lang in ["zh-Hans", "en"] {
            for dark in [false, true] {
                Localizer.languageOverride = lang
                let name = lang == "zh-Hans" ? "示例网站" : "Sample Site"
                let page = await samplePage(lang, dark: dark, size: CGSize(width: 390, height: 720 - 37))
                try RenderHarness.overlay(.interactive, content: frameView(name, web: page, canGoBack: true), dark: dark, lang: lang, name: "01-小窗-手机宽", screen: CGSize(width: 470, height: 790), subdir: nil)
                let hintPage = await samplePage(lang, dark: dark, size: CGSize(width: 390, height: 720 - 37 - 38))
                try RenderHarness.overlay(.interactive, content: frameView(name, web: hintPage, hint: true, loading: true), dark: dark, lang: lang, name: "01b-小窗-登录提示与加载条", screen: CGSize(width: 470, height: 790))
                try RenderHarness.overlay(.interactive, content: frameView(name, web: AnyView(Color.clear), failed: true), dark: dark, lang: lang, name: "02-打不开友好页", screen: CGSize(width: 470, height: 790))
                Localizer.languageOverride = "zh-Hans"
            }
        }
    }

    // MARK: 设置

    private func settings<V: View>(_ v: V) -> some View {
        VStack(alignment: .leading, spacing: 0) { v }.frame(width: 640).padding(.vertical, 12).background(ZapthenStyle.pageBackground)
    }

    func testRenderSettings() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            try world(lang)
            let site = manager.sites[1]
            for dark in [false, true] {
                try RenderHarness.capture(settings(SettingsGroup(ToolCategory.resident.title) {
                    SettingsRow(ToolPlugin.web.title, symbol: ToolPlugin.web.symbol, help: ToolPlugin.web.summary) { Button(L("试试")) {} }
                    WebPanelSettingsList(manager: manager)
                }).environment(\.webSiteManager, manager), dark: dark, lang: lang, name: "03a-设置-网站列表")
                try RenderHarness.capture(settings(SettingsGroup(ToolCategory.resident.title) { WebPanelSettingsList(manager: manager, expanded: site.id) }).environment(\.webSiteManager, manager),
                                          dark: dark, lang: lang, name: "03b-设置-展开一个网站")
                try RenderHarness.capture(settings(SettingsGroup(ToolCategory.resident.title) { WebPanelSettingsList(manager: manager, expanded: site.id, confirm: .init(siteID: site.id, kind: .remove)) }).environment(\.webSiteManager, manager),
                                          dark: dark, lang: lang, name: "03c-设置-删除前确认一次")
                try RenderHarness.capture(settings(SettingsGroup(ToolCategory.resident.title) { WebPanelSettingsList(manager: manager, adding: true) }).environment(\.webSiteManager, manager),
                                          dark: dark, lang: lang, name: "04-添加网站-模板列表与自己填")
                try RenderHarness.capture(settings(SettingsGroup(ToolCategory.resident.title) { WebAddSiteView(manager: manager, initialProblem: L("网址要以 https:// 开头"), done: {}) }).environment(\.webSiteManager, manager),
                                          dark: dark, lang: lang, name: "04b-添加网站-填错了的提示")
            }
        }
    }

    // MARK: 面板

    private func home(_ lang: String, pins: [PinnedEntry] = [], query: String = "") -> PanelHomeModel {
        let registry = PanelProviderRegistry()
        WebPanelModule.registerProvider(manager: manager, providers: registry)
        WebPanelModule.sync(manager: manager, commands: .shared, overlay: OverlayHost(presenter: .offscreen), shortcuts: ShortcutCenter.shared)
        let store = PinnedEntryStore(defaults: defaults)
        store.saveAll(pins)
        var src = PanelSearchSources(now: Date(timeIntervalSince1970: 1_800_000_000))
        src.toolContext = ToolContext(now: Date(timeIntervalSince1970: 1_800_000_000), language: lang, enabled: [.web])
        src.providers = registry
        let h = PanelHomeModel(entry: EntryModel(EntryInputs(pinned: store.load()), now: Date(timeIntervalSince1970: 1_800_000_000)), chips: [], sources: src)
        h.pinService = PinService(store: store)
        h.scheduler = { _, _ in }
        if !query.isEmpty { h.query = query }
        return h
    }

    private func panel(_ home: PanelHomeModel) -> some View {
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = home.entry; model.home = home; model.mode = .home
        return PanelRootView(model: model).environment(\.webSiteManager, manager)
    }

    func testRenderPanelRowsAndPinnedSites() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            try world(lang)
            let q = lang == "zh-Hans" ? "示例" : "sample"
            let pins = manager.sites.suffix(2).map { PinnedEntry(kind: .feature, name: $0.name, value: $0.commandID) }
            for dark in [false, true] {
                let a = home(lang, query: q)
                XCTAssertTrue(a.results.contains { $0.title == names(lang)[0] }, "打网站名出网站行")
                try RenderHarness.onDesktop(panel(a), dark: dark, lang: lang, name: "05-面板打网站名出行")
                let b = home(lang, query: q)
                let idx = try XCTUnwrap(b.results.firstIndex { $0.title == names(lang)[0] })
                b.highlighted = idx
                b.toggleExpand(row: idx)
                XCTAssertEqual(b.expandedResult, idx)
                try RenderHarness.onDesktop(panel(b), dark: dark, lang: lang, name: "06-行展开-打开-用默认浏览器打开-固定")
                let c = home(lang, pins: pins)
                try RenderHarness.onDesktop(panel(c), dark: dark, lang: lang, name: "07-常驻快捷方式里固定了两个网站")
            }
            WebPanelModule.unregisterSites(.shared)
        }
    }
}
