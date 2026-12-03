import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 多语言离屏出图（卡 07）：同一套界面按语言各出一遍，零窗口上屏。
/// 设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`；不设就写临时目录，只做非空断言。
@MainActor
final class LocalizedRenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-l10n-render-\(ProcessInfo.processInfo.processIdentifier)")
    }

    private func render<V: View>(_ view: V, dark: Bool, lang: String, name: String) throws {
        // 0.29.0：每次出图后释放宿主视图（和 Card28RenderTests 一样），否则一个进程里攒几百张图，SwiftUI 属性图的内存表会撑爆（signal 6）
        try autoreleasepool { try renderOne(view, dark: dark, lang: lang, name: name) }
    }

    private func renderOne<V: View>(_ view: V, dark: Bool, lang: String, name: String) throws {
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
        defer { window.contentView = nil }
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(png.count, 2_500, "\(lang)/\(name) 渲染结果过小，疑似空白")
        let dir = outDir.appendingPathComponent(lang, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try png.write(to: dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }

    /// 装上真实图标，品牌卡才像线上（测试进程里没有 App 的 asset catalog）
    private static let installIcon: Void = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("App/Assets.xcassets/AppIcon.appiconset/icon_256x256@2x.png")
        if let img = NSImage(contentsOf: url) { img.setName("AppIcon") }
    }()

    /// 设置窗口整体（含顶部页签），五个状态 × 深浅色
    private func settingsPages(lang: String, tall: Bool = false) throws {
        _ = Self.installIcon
        Localizer.languageOverride = lang
        let suite = UserDefaults(suiteName: "zapthen.win.\(UUID().uuidString)")!
        suite.set("https://api.deepseek.com/v1", forKey: "llmBaseURL")
        suite.set("deepseek-chat", forKey: "llmModel")
        let hook = SettingsView.UpdateHook(autoCheck: { true }, setAutoCheck: { _ in }, lastCheck: { Date().addingTimeInterval(-3600 * 5) }, checkNow: {}, version: "0.5.3")
        let login = SettingsView.LoginItemHook(isEnabled: { false }, set: { _ in true })
        let cfgDir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-win-cfg-\(UUID().uuidString)")
        let pages: [(SettingsRootView.Page, String, Bool, Bool)] = [
            (.general, "w1-通用", true, true), (.actions, "w2-动作", true, true), (.library, "w2b-扩展库", true, true), (.translate, "w3-服务-语言包没装", false, false),
            (.translate, "w3b-服务-已就绪", true, true), (.apps, "w4-应用", true, true)]
        for (page, name, ready, hasKey) in pages {
            for dark in [false, true] {
                let root = SettingsRootView(make: { SettingsView(section: $0, defaults: suite, login: login, update: hook, hasCredential: { _ in hasKey }, packReady: ready, packStatus: { ready }) },
                                            model: ActionsSettingsModel(store: ActionConfigStore(url: cfgDir.appendingPathComponent("actions.json"))), library: offlineLibrary(), page: page, height: tall ? 1250 : SettingsRootView.size.height)
                try render(root, dark: dark, lang: lang, name: tall ? name + "-长图" : name)
            }
        }
        // 扩展库页的几种状态（页面主体，不含窗口外壳）：默认热门 / 某一分类 / 搜索命中 / 搜索无结果
        let actions = ActionsSettingsModel(store: ActionConfigStore(url: cfgDir.appendingPathComponent("lib.json")))
        actions.add(ExtensionCatalog.builtin.items.first { $0.id == "perplexity" }!)
        actions.setHidden(.flomo, true)          // 让「记到 flomo」卡片显示成未添加（用户把它隐藏了），其余内置动作是「已添加」
        let library = ExtensionCatalog.builtin.withBuiltinActions()
        let cats = library.categories
        var states: [(String, LibraryTab, String)] = [("05-扩展库-热门", .featured, ""), ("05-扩展库-全部", .all, ""),
                                                       ("05-扩展库-搜索", .featured, "tyc"), ("05-扩展库-搜索-备忘录", .featured, "备忘录"),
                                                       ("05-扩展库-搜索-notes", .featured, "notes"), ("05-扩展库-搜索-mail", .featured, "mail"), ("05-扩展库-搜索无结果", .featured, "zzzqq")]
        for (i, c) in cats.enumerated() { states.append(("05-扩展库-分类\(String(format: "%02d", i + 1))", .category(c), "")) }
        for dark in [false, true] {
            for (name, tab, q) in states {
                try render(ExtensionLibraryContent(model: actions, catalog: library, tab: tab, query: q)
                    .frame(width: SettingsRootView.size.width - SettingsRootView.sidebarWidth, height: tall ? 1400 : 640)
                    .background(ZapthenStyle.pageBackground), dark: dark, lang: lang, name: tall ? name + "-长图" : name)
            }
        }
    }

    private func offlineLibrary() -> ExtensionLibraryModel {
        let store = ExtensionCatalogStore(cacheURL: FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-render-ext-\(UUID().uuidString).json"),
                                          fetch: { _ in throw URLError(.notConnectedToInternet) })
        return ExtensionLibraryModel(store: store, catalog: .builtin)   // 初始化时会合进内置动作卡
    }

    private func barAndPanel(lang: String) throws {
        Localizer.languageOverride = lang
        let text = "serendipity"
        let ranking = Ranker.rank(profile: ContentClassifier.classify(text), app: "com.apple.Safari").map(\.action)
        for dark in [false, true] {
            try render(BarView(model: BarModel(ranking: ranking, count: 4)), dark: dark, lang: lang, name: "06-小条")
            try render(PanelRootView(model: PanelModel(selection: text, sourceApp: "com.apple.Safari", ranking: ranking)), dark: dark, lang: lang, name: "07-面板")
            let notice = PanelModel(selection: text, sourceApp: nil, ranking: ranking)
            notice.mode = .notice(L("已记到 flomo"))
            try render(PanelRootView(model: notice), dark: dark, lang: lang, name: "08-提示")
        }
    }

    /// 中英两套（卡 07 退出标准 3）
    func testRenderChineseAndEnglish() throws {
        for lang in ["zh-Hans", "en"] { try settingsPages(lang: lang); try settingsPages(lang: lang, tall: true); try barAndPanel(lang: lang) }
    }

    /// 最长文案的语言（德）与 CJK 另一种（日）、再各出韩 / 法 / 西 / 繁体设置页，肉眼看窄控件
    func testRenderOtherLanguages() throws {
        for lang in ["ja", "de"] { try settingsPages(lang: lang); try settingsPages(lang: lang, tall: true); try barAndPanel(lang: lang) }
        for lang in ["ko", "fr", "es", "zh-Hant"] { try settingsPages(lang: lang) }
    }
}
