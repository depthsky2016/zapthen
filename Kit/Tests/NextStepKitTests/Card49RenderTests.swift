import XCTest
import SwiftUI
import AppKit
import ItemsCore
@testable import NextStepKit

/// 卡 49 离屏出图：设置六页、小浏览器空白页、面板输入「w 天气」与「example.com」。进程内渲染，零窗口上屏。
/// 设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/卡49/<语言>/`。图里只用示例站和系统自带 App，不出现真实目录名和密钥。
@MainActor
final class Card49RenderTests: XCTestCase {
    private static let installIcon: Void = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("App/Assets.xcassets/AppIcon.appiconset/icon_256x256@2x.png")
        if let img = NSImage(contentsOf: url) { img.setName("AppIcon") }
    }()

    private let now = Date()

    private func exampleSites(_ manager: WebSiteManager, zh: Bool) {
        let list: [(String, String)] = zh
            ? [("示例行情", "https://quotes.example.com"), ("示例笔记", "https://notes.example.org"), ("示例社区", "https://social.example.net"), ("Example Board", "https://board.example.com")]
            : [("Example Quotes", "https://quotes.example.com"), ("Example Notes", "https://notes.example.org"), ("Example Social", "https://social.example.net"), ("Example Board", "https://board.example.com")]
        manager.list.update { $0 = list.map { WebSite(name: $0.0, urlString: $0.1) } }
        manager.reload()
    }

    private func tempManager() -> WebSiteManager {
        WebSiteManager(directory: FileManager.default.temporaryDirectory.appendingPathComponent("c49-web-\(UUID().uuidString)", isDirectory: true))
    }

    // MARK: 设置六页

    func testRenderSettingsSixPages() throws {
        _ = Self.installIcon
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-c49-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        let login = SettingsView.LoginItemHook(isEnabled: { true }, set: { _ in true })
        let update = SettingsView.UpdateHook(autoCheck: { true }, setAutoCheck: { _ in }, lastCheck: { self.now.addingTimeInterval(-3600 * 5) }, checkNow: {}, version: "0.47.0")
        let all: [PermissionItem: PermissionStatus] = [.accessibility: .granted, .reminders: .granted, .notes: .granted, .fullDisk: .granted]
        let heights: [SettingsRootView.Page: CGFloat] = [.general: 1120, .selection: 1700, .panel: 940, .clipboard: 720, .tools: 1840, .ai: 720]
        let names: [SettingsRootView.Page: String] = [.general: "a1-设置-通用", .selection: "a3-设置-选中文字", .panel: "a4-设置-随手面板",
                                                       .clipboard: "a5-设置-剪贴板与笔记", .tools: "a2-设置-小工具", .ai: "a6-设置-AI与翻译"]
        let saved = Localizer.languageOverride
        defer { Localizer.languageOverride = saved }
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let suite = UserDefaults(suiteName: "zapthen.c49.\(UUID().uuidString)")!
            suite.set(true, forKey: BarSettings.rightPressKey)
            suite.set(true, forKey: BarSettings.clipHistoryKey)
            suite.set(true, forKey: OnboardingState.doneKey)
            let ps = PinnedEntryStore(defaults: suite)
            _ = ps.add(PinnedEntry(kind: .app, name: zh ? "日历" : "Calendar", value: "com.apple.iCal"))
            _ = ps.add(PinnedEntry(kind: .url, name: zh ? "示例看板" : "Example board", value: "https://board.example.com/home"))
            _ = ps.add(PinnedEntry(kind: .feature, name: zh ? "小浏览器" : "Mini Browser", value: WebPanelModule.miniCommandID))
            let plugins = ToolPluginsModel(store: ToolPluginStore(defaults: suite))
            for p in [ToolPlugin.fx, .mortgage, .pdf, .image, .web, .quotes, .health] { plugins.set(p, true) }
            let clip = ClipboardSettingsModel(store: store, vault: MemoryVault(), defaults: suite)
            let cfgURL = dir.appendingPathComponent("\(lang)-actions.json")
            var cfg = ActionConfig.default
            cfg.custom = [
                CustomAction(name: zh ? "查企业" : "Company lookup", symbol: "building.2", urlTemplate: "https://lookup.example.com/search?key={text}"),
                CustomAction(name: zh ? "查文献" : "Papers", symbol: "link", urlTemplate: "https://papers.example.org/?q={text}"),
                CustomAction(name: zh ? "下一步 AI 摘要" : "AI summary", symbol: "sparkles", urlTemplate: "", kind: .ai, prompt: "{text}"),
                CustomAction(name: "Obsidian", symbol: "link", urlTemplate: "obsidian://new?vault={param:vault}&content={text}"),
            ]
            cfg.order += cfg.custom.map(\.id)
            XCTAssertTrue(ActionConfigStore(url: cfgURL).save(cfg))
            func root(_ page: SettingsRootView.Page, _ h: CGFloat) -> SettingsRootView {
                SettingsRootView(make: { SettingsView(section: $0, defaults: suite, login: login, update: update, hasCredential: { _ in true }, packReady: true,
                                                      packStatus: { true }, clipboard: clip, rightTapConflicts: { [] }, onboarding: false) },
                                 model: ActionsSettingsModel(store: ActionConfigStore(url: cfgURL), defaults: suite),
                                 library: ExtensionLibraryModel(store: ExtensionCatalogStore(cacheURL: dir.appendingPathComponent("\(lang)-ext.json"), fetch: { _ in throw URLError(.notConnectedToInternet) }), catalog: .builtin),
                                 ai: AIAccessModel(store: store, helperPath: "/Applications/Zapthen.app/Contents/Helpers/zapthen-mcp"), page: page, height: h,
                                 permissions: PermissionsModel(initial: all, autoRefresh: false), tryPanel: { _ in }, plugins: plugins)
            }
            for dark in [false, true] {
                for page in SettingsRootView.Page.allCases where heights[page] != nil {
                    try RenderHarness.capture(root(page, heights[page]!), dark: dark, lang: lang, name: names[page]!, subdir: "卡49")
                }
            }
        }
    }

    // MARK: 网站面板设置（顶上「打开空白页」+ 示例网站）

    func testRenderWebPanelSettings() throws {
        let manager = tempManager()
        let saved = Localizer.languageOverride
        defer { Localizer.languageOverride = saved }
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            exampleSites(manager, zh: lang == "zh-Hans")
            let page = ScrollView { SettingsGroup(L("网站面板")) { WebPanelSettingsList(manager: manager) } }
                .environment(\.webSiteManager, manager)
                .frame(width: 594, height: 420).background(ZapthenStyle.pageBackground).tint(ZapthenStyle.controlTint)
            for dark in [false, true] { try RenderHarness.capture(page, dark: dark, lang: lang, name: "b1-设置-网站面板", subdir: "卡49") }
        }
    }

    // MARK: 小浏览器空白页

    private func miniFrame(manager: WebSiteManager, address: String) -> some View {
        MiniBrowserFrame(address: .constant(address), blank: true, canAddSite: false, submit: {}, back: {}, reload: {}, openInBrowser: {}, addSite: {}, toggleKeepOpen: {}, close: {}) {
            MiniNewTabView(sites: manager.sites, recents: ["https://docs.example.com/guide/start", "https://news.example.org/today", "https://example.net/"], canAdd: true,
                           openSite: { _ in }, openRecent: { _ in }, addSite: {}, clearRecents: {})
                .environment(\.webSiteManager, manager)
        }
        .environment(\.webSiteManager, manager)
        .frame(width: 390, height: 520)
    }

    func testRenderMiniBrowserBlank() throws {
        let manager = tempManager()
        let saved = Localizer.languageOverride
        defer { Localizer.languageOverride = saved }
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            exampleSites(manager, zh: lang == "zh-Hans")
            for dark in [false, true] {
                try RenderHarness.overlay(.interactive, content: miniFrame(manager: manager, address: ""), dark: dark, lang: lang, name: "c1-小浏览器-空白页", screen: CGSize(width: 470, height: 600), subdir: "卡49")
            }
        }
    }

    // MARK: 面板：w 天气 / example.com

    private func searchHome(_ query: String) -> PanelHomeModel {
        let src = PanelSearchSources(now: now, toolContext: ToolContext(enabled: Set(ToolPlugin.allCases)))
        let home = PanelHomeModel(entry: EntryModel(EntryInputs(), now: now), chips: [], sources: src)
        home.scheduler = { _, _ in }
        home.pinService = PinService(store: PinnedEntryStore(defaults: UserDefaults(suiteName: "c49.\(UUID().uuidString)")!))
        home.query = query
        return home
    }

    func testRenderPanelMiniRows() throws {
        WebPanelModule.registerMiniProvider(manager: tempManager(), providers: .shared)
        defer { PanelProviderRegistry.shared.unregister(WebPanelModule.miniProviderID) }
        let saved = Localizer.languageOverride
        defer { Localizer.languageOverride = saved }
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            for (q, tag) in [("w 天气", "d1-面板-w天气"), ("example.com", "d2-面板-网址")] {
                let h = searchHome(q)
                XCTAssertTrue(h.results.contains { $0.title == L("在小浏览器里打开") }, "\(q) 应出「在小浏览器里打开」")
                let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
                model.entry = h.entry; model.home = h; model.mode = .home
                for dark in [false, true] { try RenderHarness.onDesktop(PanelRootView(model: model), dark: dark, lang: lang, name: tag, pad: 24, subdir: "卡49") }
            }
        }
    }
}
