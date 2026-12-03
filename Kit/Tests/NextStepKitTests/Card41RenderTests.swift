import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 0.41.0 卡 41 离屏出图：面板里「繁 / 拼音 / 密码」的结果、小条「添加更多动作」里的新项、粘贴列表「换格式」、取色结果卡与最近取过、
/// 钉住的文字小窗与图片小窗（垫桌面）、设置里文本类 / 图片类就地展开的用法示例。中英 × 深浅，零窗口上屏。
/// 设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。示例文字和图片全部是虚构的，不出现真实文件夹名。
@MainActor
final class Card41RenderTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var tmp: URL!

    override func setUp() {
        NewMarkCenter.shared.autoView = false
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("card41-render-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDown() {
        Localizer.languageOverride = "zh-Hans"
        NewMarkCenter.shared.autoView = true
        NewMarkCenter.shared.state = nil
        ColorToolModule.recent = RecentColorStore()
        try? FileManager.default.removeItem(at: tmp)
    }

    // MARK: 世界

    private let allText: Set<ToolPlugin> = [.chineseConvert, .pinyin, .password, .colorPick, .pinScreen]

    private func registries() -> (TextTransformRegistry, PanelProviderRegistry, CommandTable) {
        let r = TextTransformRegistry(), p = PanelProviderRegistry(), c = CommandTable()
        TextToolsModule.install(registry: r, providers: p, commands: c)
        ColorToolModule.install(commands: c, providers: p)
        return (r, p, c)
    }

    private func home(_ providers: PanelProviderRegistry, query: String, lang: String) -> PanelHomeModel {
        let suite = UserDefaults(suiteName: "c41r.\(UUID().uuidString)")!
        var src = PanelSearchSources(now: now)
        src.toolContext = ToolContext(now: now, language: lang, enabled: allText)
        src.providers = providers
        let h = PanelHomeModel(entry: EntryModel(EntryInputs(pinned: []), now: now), chips: [], sources: src)
        h.pinService = PinService(store: PinnedEntryStore(defaults: suite))
        h.scheduler = { _, _ in }
        h.query = query
        return h
    }

    private func panel(_ home: PanelHomeModel) -> some View {
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = home.entry; model.home = home; model.mode = .home
        return PanelRootView(model: model)
    }

    private func q(_ lang: String, zh: String, en: String) -> String { lang == "zh-Hans" ? zh : en }

    // MARK: 面板口令

    func testRenderPanelCommands() throws {
        for lang in RenderHarness.languages {
            Localizer.languageOverride = lang
            let (_, providers, _) = registries()
            for dark in [false, true] {
                let hant = home(providers, query: q(lang, zh: "繁 软件开发，头发", en: "traditional 软件开发，头发"), lang: lang)
                XCTAssertTrue(hant.results.contains { $0.title == "軟件開發，頭髮" })
                try RenderHarness.onDesktop(panel(hant), dark: dark, lang: lang, name: "01a-面板-繁体")
                let py = home(providers, query: q(lang, zh: "拼音 你好世界", en: "pinyin 你好世界"), lang: lang)
                XCTAssertEqual(py.results.prefix(3).map(\.title), ["nǐ hǎo shì jiè", "ni hao shi jie", "nhsj"])
                try RenderHarness.onDesktop(panel(py), dark: dark, lang: lang, name: "01b-面板-拼音三种")
                let pwd = home(providers, query: q(lang, zh: "密码 16", en: "password 16"), lang: lang)
                XCTAssertEqual(pwd.results.first?.title.count, 16)
                try RenderHarness.onDesktop(panel(pwd), dark: dark, lang: lang, name: "01c-面板-密码16")
            }
        }
    }

    // MARK: 小条：添加更多动作

    func testRenderBarLibraryCards() throws {
        for lang in RenderHarness.languages {
            Localizer.languageOverride = lang
            let (registry, _, _) = registries()
            let m = ActionsSettingsModel(store: ActionConfigStore(url: tmp.appendingPathComponent("actions-\(lang).json")), defaults: UserDefaults(suiteName: "c41r.\(UUID().uuidString)")!)
            let catalog = ExtensionCatalog.builtin.withBuiltinActions(BuiltinActionCards.presets + registry.barPresets(loaded: allText))
            for dark in [false, true] {
                try RenderHarness.capture(ExtensionLibraryContent(model: m, catalog: catalog, tab: .category(LKey("文本"))).frame(width: 624, height: 520).background(ZapthenStyle.pageBackground),
                                          dark: dark, lang: lang, name: "02a-添加更多动作-文本类新项")
                try RenderHarness.capture(ExtensionLibraryContent(model: m, catalog: catalog, query: q(lang, zh: "拼音", en: "pinyin")).frame(width: 624, height: 520).background(ZapthenStyle.pageBackground),
                                          dark: dark, lang: lang, name: "02b-添加更多动作-搜拼音")
            }
            // 加了「转繁体」之后动作页里的样子
            m.add(try XCTUnwrap(registry.barPresets(loaded: allText).first { $0.transformID == "hant" }))
            for dark in [false, true] {
                try RenderHarness.capture(SelectionSettingsPage.preview(model: m).frame(width: 624, height: 1040).background(ZapthenStyle.pageBackground), dark: dark, lang: lang, name: "02c-动作页-已添加转繁体")
            }
        }
    }

    // MARK: 粘贴列表：换格式

    func testRenderClipListConvertFormat() throws {
        for lang in RenderHarness.languages {
            Localizer.languageOverride = lang
            let (registry, _, _) = registries()
            let extras = ClipSendExtras.options(loaded: allText, registry: registry)
            let items = [ClipItem(id: 9, text: q(lang, zh: "软件开发周报，头发长了", en: "软件开发周报，头发长了"), app: nil, timestamp: now.addingTimeInterval(-120), useCount: 0),
                         ClipItem(id: 8, text: q(lang, zh: "订单号 EX-20261030", en: "Order EX-20261030"), app: nil, timestamp: now.addingTimeInterval(-300), useCount: 0),
                         ClipItem(id: 7, text: q(lang, zh: "周五之前把报价发过来", en: "Send the quote before Friday"), app: nil, timestamp: now.addingTimeInterval(-900), useCount: 0)]
            for dark in [false, true] {
                let list = ClipListModel(historyEnabled: true, currentPreview: nil, clips: items, snippets: [], now: now, pasteTargetName: q(lang, zh: "备忘录", en: "Notes"), qrEnabled: true, sendExtras: extras)
                list.highlighted = try XCTUnwrap(list.rows.firstIndex { if case .history(let id) = $0.kind { return id == 9 } else { return false } })
                XCTAssertTrue(list.openSend())
                let titles = try XCTUnwrap(list.sending).options.map(\.title)
                XCTAssertTrue(titles.contains(L("转繁体")) && titles.contains(L("钉在屏幕上")))
                let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
                model.clips = list; model.mode = .clips
                try RenderHarness.onDesktop(PanelRootView(model: model), dark: dark, lang: lang, name: "03-粘贴列表-换格式与钉在屏幕上")
            }
        }
    }

    // MARK: 取色

    func testRenderColorCardAndRecent() throws {
        for lang in RenderHarness.languages {
            Localizer.languageOverride = lang
            ColorToolModule.recent = RecentColorStore(directory: tmp.appendingPathComponent("colors-\(lang)"))
            for c in [RGB8(r: 30, g: 144, b: 255), RGB8(r: 250, g: 128, b: 114), RGB8(r: 18, g: 52, b: 86), RGB8(r: 255, g: 254, b: 1)] { ColorToolModule.recent.add(c) }
            let (_, providers, _) = registries()
            let card = ColorToolModule.card(for: RGB8(r: 30, g: 144, b: 255))
            for dark in [false, true] {
                try RenderHarness.overlay(.interactive, content: ToolResultView(model: card).frame(width: 340), dark: dark, lang: lang, name: "04a-取色结果卡-多格式", screen: CGSize(width: 440, height: 400))
                let h = home(providers, query: q(lang, zh: "取色", en: "color picker"), lang: lang)
                XCTAssertEqual(h.results.count, 5, "第一行取色 + 4 个最近颜色：\(h.results.map(\.title))")
                try RenderHarness.onDesktop(panel(h), dark: dark, lang: lang, name: "04b-面板-取色与最近取过")
                let e = home(providers, query: q(lang, zh: "取色", en: "color picker"), lang: lang)
                e.highlighted = 1
                e.toggleExpand(row: 1)
                XCTAssertEqual(e.expandedResult, 1)
                try RenderHarness.onDesktop(panel(e), dark: dark, lang: lang, name: "04c-面板-最近颜色展开其他格式")
            }
        }
    }

    // MARK: 钉住的小窗

    private func desktopPhoto() -> Data {
        let w = 640, h = 420
        let img = NSImage(size: NSSize(width: w, height: h))
        img.lockFocus()
        NSGradient(colors: [NSColor(srgbRed: 0.55, green: 0.72, blue: 0.92, alpha: 1), NSColor(srgbRed: 0.93, green: 0.80, blue: 0.62, alpha: 1)])!.draw(in: NSRect(x: 0, y: 0, width: w, height: h), angle: 35)
        NSColor.white.withAlphaComponent(0.75).setFill()
        NSBezierPath(ovalIn: NSRect(x: 420, y: 250, width: 110, height: 110)).fill()
        NSColor(srgbRed: 0.25, green: 0.45, blue: 0.35, alpha: 0.85).setFill()
        NSBezierPath(roundedRect: NSRect(x: 60, y: 60, width: 300, height: 120), xRadius: 18, yRadius: 18).fill()
        img.unlockFocus()
        return NSBitmapImageRep(data: img.tiffRepresentation!)!.representation(using: .png, properties: [:])!
    }

    func testRenderPinnedWindows() throws {
        let photo = desktopPhoto()
        for lang in RenderHarness.languages {
            Localizer.languageOverride = lang
            let note = q(lang, zh: "周五评审会：\n1. 先看数据，再看方案\n2. 报价单发给示例同事\n3. 会后更新周报", en: "Friday review:\n1. Data first, then the plan\n2. Send the quote to the Example team\n3. Update the weekly report after")
            let short = q(lang, zh: "订单号 EX-20261030", en: "Order EX-20261030")
            for dark in [false, true] {
                let t = PinGeometry.size(for: .text(note))
                try RenderHarness.overlay(.interactive, content: PinnedContentView(content: .text(note), close: {}).frame(width: t.width, height: t.height), dark: dark, lang: lang, name: "05a-钉住-文字小窗", screen: CGSize(width: 420, height: 300))
                let s = PinGeometry.size(for: .text(short))
                try RenderHarness.overlay(.interactive, content: PinnedContentView(content: .text(short), close: {}).frame(width: s.width, height: s.height), dark: dark, lang: lang, name: "05b-钉住-短文字小窗", screen: CGSize(width: 320, height: 200))
                let i = PinGeometry.size(for: .image(photo))
                XCTAssertLessThanOrEqual(i.width, 376)
                try RenderHarness.overlay(.interactive, content: PinnedContentView(content: .image(photo), close: {}).frame(width: i.width, height: i.height), dark: dark, lang: lang, name: "05c-钉住-图片小窗", screen: CGSize(width: 460, height: 360))
            }
        }
    }

    // MARK: 设置

    func testRenderSettingsTextAndImage() throws {
        for lang in RenderHarness.languages {
            Localizer.languageOverride = lang
            let suite = UserDefaults(suiteName: "c41s.\(UUID().uuidString)")!
            let plugins = ToolPluginsModel(store: ToolPluginStore(defaults: suite))
            for p in allText { plugins.set(p, true) }
            for dark in [false, true] {
                try RenderHarness.capture(ToolsSettingsPage(plugins: plugins, tryPanel: { _ in }, filter: ToolFilter(category: .text)).frame(width: 640, height: 900).background(ZapthenStyle.pageBackground),
                                          dark: dark, lang: lang, name: "06a-设置-文本类")
                try RenderHarness.capture(ToolsSettingsPage(plugins: plugins, tryPanel: { _ in }, filter: ToolFilter(category: .image)).frame(width: 640, height: 1000).background(ZapthenStyle.pageBackground),
                                          dark: dark, lang: lang, name: "06b-设置-图片类")
            }
        }
    }
}
