import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit
@testable import ItemsCore

/// 0.30.0 卡 30 离屏出图：常驻快捷方式网格混排 Zapthen 功能与 App、悬停「固定」按钮、已固定标记、键盘高亮、结果行展开里的「固定到常驻快捷方式」、
/// 固定后的提示、满了的提示、设置里添加弹出页的「Zapthen 功能」页签与搜索、设置列表里的 Zapthen 功能行。
/// 中英 × 深浅，零窗口上屏。设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。示例只用系统自带 App 与虚构内容。
@MainActor
final class Card30RenderTests: XCTestCase {
    private var savedCenter: ShortcutCenter!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() {
        savedCenter = ShortcutCenter.shared
        NewMarkCenter.shared.autoView = false
    }
    override func tearDown() {
        Localizer.languageOverride = "zh-Hans"
        ShortcutCenter.shared = savedCenter
        NewMarkCenter.shared.autoView = true
        NewMarkCenter.shared.state = nil
    }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card30-render-\(ProcessInfo.processInfo.processIdentifier)")
    }

    private static let installIcon: Void = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("App/Assets.xcassets/AppIcon.appiconset/icon_256x256@2x.png")
        if let img = NSImage(contentsOf: url) { img.setName("AppIcon") }
    }()

    private func capture<V: View>(_ view: V, dark: Bool, lang: String, name: String) throws {
        try RenderHarness.capture(view, dark: dark, lang: lang, name: name)
    }

    private func onDesktop<V: View>(_ view: V, dark: Bool, lang: String, name: String, pad: CGFloat = 8) throws {
        try capture(view.padding(pad).background(Card27RenderTests.Desktop(dark: dark).blur(radius: 9)), dark: dark, lang: lang, name: name)
    }

    // MARK: 世界

    private func suite() -> UserDefaults { UserDefaults(suiteName: "zapthen.c30.\(UUID().uuidString)")! }
    private let plugins: Set<ToolPlugin> = [.fx, .mortgage, .timer, .ocr]

    private func setCenter(_ d: UserDefaults) {
        ShortcutCenter.shared = ShortcutCenter(defaults: d, plugins: { self.plugins }, pinned: { PinnedEntryStore(defaults: d).load() }, system: { [] })
    }

    private func path(_ name: String) -> String { "/System/Applications/\(name).app" }

    private func chips(_ lang: String, skipping: Set<String> = []) -> [AppChip] {
        [("Mail", "邮件", "Mail"), ("Maps", "地图", "Maps"), ("Music", "音乐", "Music"), ("Photos", "照片", "Photos"),
         ("Weather", "天气", "Weather"), ("Reminders", "提醒事项", "Reminders"), ("Stocks", "股市", "Stocks"), ("Books", "图书", "Books")].compactMap { a -> AppChip? in
            guard FileManager.default.fileExists(atPath: path(a.0)), !skipping.contains(a.0) else { return nil }
            return AppChip(id: "com.apple.\(a.0)", name: lang == "zh-Hans" ? a.1 : a.2, path: path(a.0))
        }
    }

    private func feature(_ id: String) -> PinnedEntry {
        let c = PinnedFeature.command(id: id, ctx: ShortcutContext(plugins: plugins, pinned: [], panelEnabled: true, screenshotEnabled: true))!
        return PinnedFeature.entry(for: c)
    }

    private func sources(_ lang: String) -> PanelSearchSources {
        let zh = lang == "zh-Hans"
        var s = PanelSearchSources(apps: [AppEntry(path: path("Calendar"), bundleID: "com.apple.Calendar", names: zh ? ["日历", "Calendar"] : ["Calendar", "日历"])],
                                   now: now)
        s.toolContext = ToolContext(now: now, language: lang, enabled: plugins)
        return s
    }

    /// 首页：固定区 3 个 Zapthen 功能 + App 混排，后面是自动补的 App
    private func home(_ lang: String, pins: [PinnedEntry]? = nil, defaults d: UserDefaults? = nil) -> PanelHomeModel {
        let zh = lang == "zh-Hans"
        let d = d ?? suite()
        let seeds = pins ?? [PinnedEntry(kind: .app, name: zh ? "日历" : "Calendar", value: "com.apple.Calendar"),
                             feature(ShortcutID.openNotes), feature(ShortcutID.clip), feature(ShortcutID.tool(.fx)),
                             PinnedEntry(kind: .url, name: zh ? "示例看板" : "Example board", value: "https://example.com/board")]
        let store = PinnedEntryStore(defaults: d)
        store.saveAll(seeds)
        var inputs = EntryInputs(clipboard: .init(text: zh ? "下周三下午三点和示例公司的产品评审会" : "Product review with Example Co. next Wednesday at 3 pm", changedAt: now.addingTimeInterval(-40)),
                                 clipActions: [.translate, .copy], pinned: store.load())
        inputs.toolRecents = [ToolShortcut(id: "s0", tool: .mortgage, values: ["amount": "300"], title: zh ? "房贷 300 万 30 年" : "Mortgage 3M 30 years",
                                           answer: "13,471", plain: "13471", isFavorite: false)]
        let h = PanelHomeModel(entry: EntryModel(inputs, now: now), chips: chips(lang), sources: sources(lang))
        h.pinService = PinService(store: store)
        h.scheduler = { _, _ in }
        h.appIconPath = { id in id.hasPrefix("com.apple.") ? self.path(String(id.dropFirst("com.apple.".count))) : nil }
        return h
    }

    private func panel(_ home: PanelHomeModel) -> PanelRootView {
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = home.entry; model.home = home; model.mode = .home
        return PanelRootView(model: model)
    }

    // MARK: 面板

    func testRenderPanelStates() throws {
        _ = Self.installIcon
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            for dark in [false, true] {
                // 1 网格混排：3 个 Zapthen 功能 + App + 网址，后面自动补；已固定的带小标记
                try onDesktop(panel(home(lang)), dark: dark, lang: lang, name: "01-网格混排与已固定标记")
                // 2a 悬停在自动补的格子：右上角出「固定」
                let a = home(lang); a.gridHoverPreview = 6
                try onDesktop(panel(a), dark: dark, lang: lang, name: "02a-悬停自动补的格子出固定按钮")
                // 2b 悬停在已固定的格子：按钮变成「取消固定」
                let b = home(lang); b.gridHoverPreview = 1
                try onDesktop(panel(b), dark: dark, lang: lang, name: "02b-悬停已固定的格子出取消固定")
                // 3 键盘高亮（⌘D 切换固定）
                let k = home(lang); k.gridCursor = 2
                try onDesktop(panel(k), dark: dark, lang: lang, name: "03-键盘停在笔记功能上")
                // 5 固定后的提示（真的点一次）
                let t = home(lang); t.togglePin(gridIndex: 6)
                XCTAssertEqual(t.pinToast?.message, L("已固定到常驻快捷方式"))
                try onDesktop(panel(t), dark: dark, lang: lang, name: "05-固定后的提示")
                // 5b 取消固定后的提示
                let u = home(lang); u.togglePin(gridIndex: 0)
                try onDesktop(panel(u), dark: dark, lang: lang, name: "05b-取消固定后的提示")
            }
        }
    }

    func testRenderResultExpandAndFull() throws {
        _ = Self.installIcon
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            for dark in [false, true] {
                // 4a App 结果行：高亮时底栏提示 →，展开后两个动作
                let r = home(lang, pins: [feature(ShortcutID.openNotes), feature(ShortcutID.clip), feature(ShortcutID.tool(.fx))])
                r.caretAtEnd = { true }
                r.query = zh ? "日历" : "Calendar"
                try onDesktop(panel(r), dark: dark, lang: lang, name: "04a-结果行-App-高亮")
                r.caretAtEnd = { true }       // 渲染时输入框把它换成了自己的，重新给
                XCTAssertTrue(r.handle(HomeKey(keyCode: 124)))
                try onDesktop(panel(r), dark: dark, lang: lang, name: "04b-结果行-App-展开固定到常驻快捷方式")
                // 4c Zapthen 功能结果行：新建笔记
                let n = home(lang)
                n.caretAtEnd = { true }
                n.query = zh ? "新建笔记" : "new note"
                XCTAssertTrue(n.handle(HomeKey(keyCode: 124)))
                try onDesktop(panel(n), dark: dark, lang: lang, name: "04c-结果行-Zapthen功能-展开")
                // 4d 已固定的结果行展开 = 取消固定
                let seeds = [PinnedEntry(kind: .app, name: zh ? "日历" : "Calendar", value: "com.apple.Calendar")]
                let p = home(lang, pins: seeds)
                p.caretAtEnd = { true }
                p.query = zh ? "日历" : "Calendar"
                XCTAssertTrue(p.handle(HomeKey(keyCode: 124)))
                try onDesktop(panel(p), dark: dark, lang: lang, name: "04d-结果行-已固定-展开取消固定")
                // 6 满了：16 个都固定了，再固定一个
                let full = (0..<16).map { PinnedEntry(kind: .url, name: (zh ? "示例站点 " : "Example site ") + "\($0 + 1)", value: "https://example.com/\($0)") }
                let f = home(lang, pins: full)
                f.caretAtEnd = { true }
                f.query = zh ? "日历" : "Calendar"
                f.togglePin(row: f.results.first { if case .app = $0.command { true } else { false } }!)
                XCTAssertEqual(f.pinToast?.message, L("常驻快捷方式满了，先取消一个"))
                try onDesktop(panel(f), dark: dark, lang: lang, name: "06-满了的提示")
            }
        }
    }

    // MARK: 设置

    func testRenderSettingsPickerAndList() throws {
        _ = Self.installIcon
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-c30-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        let login = SettingsView.LoginItemHook(isEnabled: { true }, set: { _ in true })
        let update = SettingsView.UpdateHook(autoCheck: { true }, setAutoCheck: { _ in }, lastCheck: { self.now.addingTimeInterval(-3600 * 5) }, checkNow: {}, version: "0.30.0")
        let all: [PermissionItem: PermissionStatus] = [.accessibility: .granted, .reminders: .granted, .notes: .granted, .fullDisk: .granted]
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let d = suite()
            d.set(true, forKey: BarSettings.rightPressKey)
            d.set(true, forKey: BarSettings.clipHistoryKey)
            d.set(true, forKey: OnboardingState.doneKey)
            setCenter(d)
            let ps = PinnedEntryStore(defaults: d)
            _ = ps.add(PinnedEntry(kind: .app, name: zh ? "日历" : "Calendar", value: "com.apple.iCal"))
            _ = ps.add(feature(ShortcutID.openNotes))
            _ = ps.add(feature(ShortcutID.clip))
            _ = ps.add(feature(ShortcutID.tool(.fx)))
            // 对应小工具没加载的功能：数据留着，设置里标「未加载」
            _ = ps.add(PinnedEntry(kind: .feature, name: zh ? "PDF 合并、拆分、压缩" : "PDF merge, split, compress", value: ShortcutID.tool(.pdf)))
            _ = ps.add(PinnedEntry(kind: .url, name: zh ? "示例看板" : "Example board", value: "https://example.com/board"))
            let pluginModel = ToolPluginsModel(store: ToolPluginStore(defaults: d))
            for p in plugins { pluginModel.set(p, true) }
            let clip = ClipboardSettingsModel(store: store, vault: MemoryVault(), defaults: d)
            let cfg = dir.appendingPathComponent("\(lang)-actions.json")
            func root(_ page: SettingsRootView.Page, _ h: CGFloat) -> SettingsRootView {
                SettingsRootView(make: { SettingsView(section: $0, defaults: d, login: login, update: update, hasCredential: { _ in true }, packReady: true,
                                                      packStatus: { true }, clipboard: clip, rightTapConflicts: { [] }, onboarding: false) },
                                 model: ActionsSettingsModel(store: ActionConfigStore(url: cfg), defaults: d),
                                 library: ExtensionLibraryModel(store: ExtensionCatalogStore(cacheURL: dir.appendingPathComponent("\(lang)-ext.json"), fetch: { _ in throw URLError(.notConnectedToInternet) }), catalog: .builtin),
                                 ai: AIAccessModel(store: store, helperPath: "/Applications/Zapthen.app/Contents/Helpers/zapthen-mcp"), page: page, height: h,
                                 permissions: PermissionsModel(initial: all, autoRefresh: false), tryPanel: { _ in }, plugins: pluginModel)
            }
            for dark in [false, true] {
                try capture(root(.panel, 1560), dark: dark, lang: lang, name: "07-设置-常驻快捷方式含Zapthen功能行")
                try capture(PinnedEntryEditor(startKind: .feature, save: { _, _ in }, cancel: {}).background(ZapthenStyle.pageBackground),
                            dark: dark, lang: lang, name: "08a-添加弹出页-Zapthen功能页签")
                try capture(PinnedEntryEditor(startKind: .feature, featureQuery: zh ? "笔记" : "note", save: { _, _ in }, cancel: {}).background(ZapthenStyle.pageBackground),
                            dark: dark, lang: lang, name: "08b-添加弹出页-搜索")
            }
        }
    }
}
