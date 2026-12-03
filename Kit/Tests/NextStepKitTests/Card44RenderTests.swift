import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 0.43.0 卡 44 离屏出图：小工具列表新样式（开关 + 用法 + 试试 + 设置…）、两个详情页（行情、网站面板）、结果行展开末尾的「设置…」、
/// 网站小窗顶栏（切换器展开、图钉、齿轮）、常驻快捷方式里的「网站」格。中英 × 深浅，零窗口上屏。
/// 设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。示例网站名全是虚构的。
@MainActor
final class Card44RenderTests: XCTestCase {
    private var dir: URL!
    private var defaults: UserDefaults!
    private var manager: WebSiteManager!
    private var savedCenter: ShortcutCenter!
    private var storeIDs: [UUID] = []

    override func setUp() {
        savedCenter = ShortcutCenter.shared
        NewMarkCenter.shared.autoView = false
    }

    override func tearDown() async throws {
        Localizer.languageOverride = "zh-Hans"
        ShortcutCenter.shared = savedCenter
        NewMarkCenter.shared.autoView = true
        NewMarkCenter.shared.state = nil
        WebPanelModule.unregisterSites(.shared)
        CommandTable.shared.unregister(WebPanelModule.openCommandID)
        for id in storeIDs { await WebSiteManager.eraseStore(id) }
        try? FileManager.default.removeItem(at: dir)
    }

    private func names(_ lang: String) -> [String] { lang == "zh-Hans" ? ["示例网站", "我的博客", "行情看板"] : ["Sample Site", "My Blog", "Dashboard"] }

    private func world(_ lang: String) throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("card44-render-\(UUID().uuidString)")
        defaults = UserDefaults(suiteName: "card44r-\(UUID().uuidString)")!
        let transport = IconTransport(); transport.status = 404
        manager = WebSiteManager(directory: dir, pinned: PinnedEntryStore(defaults: defaults), shortcuts: ShortcutStore(defaults: defaults), frames: OverlayFrameStore(defaults: defaults),
                                 client: DataSourceClient(transport: transport))
        manager.track = { _ in }
        let hosts = ["sample.example.com", "blog.example.org", "board.example.net"]
        for (i, n) in names(lang).enumerated() { storeIDs.append(try manager.add(name: n, urlText: hosts[i], mobile: i != 2, from: .custom).get().storeID) }
        ShortcutCenter.shared = ShortcutCenter(defaults: defaults, plugins: { [.web] }, pinned: { PinnedEntryStore(defaults: self.defaults).load() }, system: { [] })
    }

    private func settingsPage(_ plugins: ToolPluginsModel, filter: ToolFilter = .none, detail: ToolPlugin? = nil, height: CGFloat) -> some View {
        ToolsSettingsPage(plugins: plugins, tryPanel: { _ in }, filter: filter, detail: detail)
            .environment(\.webSiteManager, manager)
            .frame(width: 594, height: height).background(ZapthenStyle.pageBackground).tint(ZapthenStyle.controlTint)
    }

    private func loadedModel(_ list: [ToolPlugin]) -> ToolPluginsModel {
        let d = UserDefaults(suiteName: "card44p-\(UUID().uuidString)")!
        let m = ToolPluginsModel(store: ToolPluginStore(defaults: d))
        for p in list { m.set(p, true) }
        return m
    }

    // MARK: 1. 小工具列表 + 两个详情页

    func testRenderToolListAndDetailPages() throws {
        let loaded: [ToolPlugin] = [.fx, .web, .quotes, .health, .json, .timer, .keepAwake, .colorPick, .password, .pinyin, .chineseConvert]
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            try world(lang)
            let plugins = loadedModel(loaded)
            for dark in [false, true] {
                try RenderHarness.capture(settingsPage(plugins, filter: ToolFilter(onlyEnabled: true), height: 1250), dark: dark, lang: lang, name: "01-小工具列表-开关用法试试设置")
                try RenderHarness.capture(settingsPage(plugins, detail: .quotes, height: 880), dark: dark, lang: lang, name: "02-详情页-行情")
                try RenderHarness.capture(settingsPage(plugins, detail: .web, height: 700), dark: dark, lang: lang, name: "03-详情页-网站面板")
                try RenderHarness.capture(settingsPage(plugins, detail: .colorPick, height: 520), dark: dark, lang: lang, name: "04-详情页-屏幕取色（新增默认值）")
            }
            WebPanelModule.unregisterSites(.shared)
        }
    }

    // MARK: 2. 结果行展开末尾的「设置…」+ 常驻快捷方式里的「网站」格

    private func home(_ lang: String, pins: [PinnedEntry] = [], query: String = "") -> PanelHomeModel {
        let registry = PanelProviderRegistry()
        WebPanelModule.registerProvider(manager: manager, providers: registry)
        WebPanelModule.sync(manager: manager, commands: .shared, overlay: OverlayHost(presenter: .offscreen), shortcuts: ShortcutCenter.shared)
        CommandTable.shared.register(CommandSpec(id: WebPanelModule.openCommandID, title: { L("打开网站面板") }, symbol: "globe", plugin: .web) { _ in })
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

    func testRenderResultRowSettingsAndEntryTile() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            try world(lang)
            let q = lang == "zh-Hans" ? "示例" : "sample"
            let pins = [PinnedEntry(kind: .feature, name: L("新建笔记"), value: ShortcutID.newNote), PinnedEntry(kind: .feature, name: L("剪贴板"), value: ShortcutID.clip),
                        PinnedEntry(kind: .feature, name: L("截图"), value: ShortcutID.screenshot), PinnedEntry(kind: .feature, name: L("网站"), value: WebPanelModule.openCommandID)]
            for dark in [false, true] {
                let b = home(lang, query: q)
                b.settingsPluginFor = { _ in .web }
                let idx = try XCTUnwrap(b.results.firstIndex { $0.title == names(lang)[0] })
                b.highlighted = idx
                b.toggleExpand(row: idx)
                XCTAssertEqual(b.expandedResult, idx)
                XCTAssertEqual(b.expansionActions(b.results[idx]).last?.title, L("设置…"))
                try RenderHarness.onDesktop(panel(b), dark: dark, lang: lang, name: "05-结果行展开-末尾设置")
                let c = home(lang, pins: pins)
                try RenderHarness.onDesktop(panel(c), dark: dark, lang: lang, name: "06-常驻快捷方式里的网站格")
            }
            WebPanelModule.unregisterSites(.shared)
        }
    }

    // MARK: 3. 网站小窗顶栏：切换器展开、图钉、齿轮

    private func windowFrame(_ lang: String, open: Bool, keepOpen: Bool) -> some View {
        let sites = manager.sites.map { WebSwitcherItem(id: $0.id, name: $0.name) }
        return WebPanelFrame(name: names(lang)[0], sites: sites, currentID: sites[0].id, switcherOpen: .constant(open), switchTo: { _ in }, addSite: {},
                             keepOpen: keepOpen, toggleKeepOpen: {}, openSettings: {},
                             canGoBack: true, back: {}, reload: {}, openInBrowser: {}, close: {}, dismissHint: {}) {
            Color(nsColor: .windowBackgroundColor).overlay(Text(lang == "zh-Hans" ? "（网页内容）" : "(page content)").foregroundStyle(ZapthenStyle.text3))
        }
        .environment(\.webSiteManager, manager)
        .frame(width: 390, height: 420)
    }

    func testRenderWebWindowTopBar() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            try world(lang)
            for dark in [false, true] {
                try RenderHarness.overlay(.interactive, content: windowFrame(lang, open: false, keepOpen: false), dark: dark, lang: lang, name: "07-小窗顶栏-齿轮与图钉", screen: CGSize(width: 470, height: 490))
                try RenderHarness.overlay(.interactive, content: windowFrame(lang, open: true, keepOpen: false), dark: dark, lang: lang, name: "08-小窗顶栏-切换器展开", screen: CGSize(width: 470, height: 490))
                try RenderHarness.overlay(.interactive, content: windowFrame(lang, open: false, keepOpen: true), dark: dark, lang: lang, name: "09-小窗顶栏-别收起已打开", screen: CGSize(width: 470, height: 490))
            }
        }
    }
}
