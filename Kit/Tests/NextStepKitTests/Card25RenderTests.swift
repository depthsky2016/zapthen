import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit
@testable import ItemsCore

/// 0.25.0 卡 25 离屏出图：设置 6 页长图、随手面板首页（最满 / 只有常用 / 只有眼前 / 全空）、→ 展开态、附加行与时区打磨，
/// 中英 × 深浅，零窗口上屏。示例内容只用系统自带 App 与虚构文字。设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。
@MainActor
final class Card25RenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card25-render-\(ProcessInfo.processInfo.processIdentifier)")
    }

    private static let installIcon: Void = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("App/Assets.xcassets/AppIcon.appiconset/icon_256x256@2x.png")
        if let img = NSImage(contentsOf: url) { img.setName("AppIcon") }
    }()

    private func render<V: View>(_ view: V, dark: Bool, lang: String, name: String, backdrop: Bool = false) throws {
        try autoreleasepool {
            let bg = dark ? Color(red: 0.11, green: 0.12, blue: 0.14) : Color(red: 0.93, green: 0.94, blue: 0.95)
            let content: AnyView = backdrop ? AnyView(view.padding(10).background(bg)) : AnyView(view)
            let host = NSHostingView(rootView: AnyView(content.environment(\.colorScheme, dark ? .dark : .light)))
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
            window.appearance = host.appearance
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            let size = host.fittingSize
            host.frame = NSRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25))
            host.layoutSubtreeIfNeeded()
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = size
            host.cacheDisplay(in: host.bounds, to: rep)
            defer { host.rootView = AnyView(EmptyView()); window.contentView = nil }
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            XCTAssertGreaterThan(png.count, 2_500, "\(lang)/\(name) 渲染结果过小，疑似空白")
            let dir = outDir.appendingPathComponent(lang, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try png.write(to: dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
    }

    // MARK: 随手面板首页

    private let now = Date()
    private func sys(_ file: String, _ zh: String, _ en: String, _ lang: String) -> (AppEntry, AppChip) {
        let path = "/System/Applications/\(file).app"
        let id = "com.apple.\(file)"
        let name = lang == "zh-Hans" ? zh : en
        return (AppEntry(path: path, bundleID: id, names: lang == "zh-Hans" ? [zh, en] : [en, zh]), AppChip(id: id, name: name, path: path))
    }
    private func chips(_ lang: String) -> [AppChip] {
        [sys("Notes", "备忘录", "Notes", lang), sys("Calendar", "日历", "Calendar", lang), sys("Reminders", "提醒事项", "Reminders", lang),
         sys("Mail", "邮件", "Mail", lang), sys("Messages", "信息", "Messages", lang), sys("Maps", "地图", "Maps", lang),
         sys("Music", "音乐", "Music", lang), sys("Photos", "照片", "Photos", lang)].map(\.1)
    }

    private func homeModel(_ lang: String, clip: Bool, page: Bool, pinned: Bool, notes: Int = 0, recents: Int = 0, favorites: Int = 0, chipCount: Int = 8) -> PanelHomeModel {
        let zh = lang == "zh-Hans"
        var inputs = EntryInputs(
            clipboard: clip ? .init(text: zh ? "下周三下午三点和示例公司的产品评审会" : "Product review with Example Co. next Wednesday at 3 pm", changedAt: now.addingTimeInterval(-40)) : nil,
            clipActions: [.translate, .ask, .flomo, .copy, .google],
            page: page ? EntryPage(target: .web(url: "https://example.com/articles/42", title: zh ? "示例文章：如何写好一份周报" : "Example article: writing a good weekly report"), source: .current, app: "com.apple.Safari") : nil,
            installedBrowsers: BrowserCatalog.all,
            pinned: pinned ? [PinnedEntry(kind: .app, name: zh ? "日历" : "Calendar", value: "com.apple.iCal"),
                              PinnedEntry(kind: .url, name: zh ? "示例看板" : "Example board", value: "https://example.com/board"),
                              PinnedEntry(kind: .shortcut, name: zh ? "整理桌面" : "Tidy desktop", value: "Tidy desktop")] : [],
            recentNotes: (0..<notes).map { ItemRecord(id: "n\($0)", kind: .note, text: zh ? "示例笔记：周会要点 \($0 + 1)" : "Sample note: weekly meeting points \($0 + 1)", created: now.addingTimeInterval(-Double($0 + 1) * 7200)) })
        func sc(_ i: Int, _ title: String, _ answer: String) -> ToolShortcut { ToolShortcut(id: "s\(i)", tool: .mortgage, values: ["amount": "\(300 + i * 100)"], title: title, answer: answer, plain: answer, isFavorite: false) }
        inputs.toolRecents = (0..<recents).map { sc($0, zh ? "房贷 300 万 30 年" : "Mortgage 3M 30 years", "13,471") }
        inputs.toolFavorites = (0..<favorites).map { sc(10 + $0, zh ? "税后 2 万" : "Net of 20k", "16,115") }
        let entry = EntryModel(inputs, now: now)
        let home = PanelHomeModel(entry: entry, chips: Array(chips(lang).prefix(chipCount)))
        home.appIconPath = { id in id.hasPrefix("com.apple.") ? "/System/Applications/" + (id == "com.apple.iCal" ? "Calendar" : String(id.dropFirst("com.apple.".count))) + ".app" : nil }
        return home
    }

    private func panel(_ home: PanelHomeModel) -> PanelRootView {
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = home.entry; model.home = home; model.mode = .home
        return PanelRootView(model: model)
    }

    func testRenderHomeStates() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let full = homeModel(lang, clip: true, page: true, pinned: true, recents: 2)
            XCTAssertEqual(full.entry.lines.count, 4, "0.26.0：常用入口进了网格，列表最满 4 行")
            let expanded = homeModel(lang, clip: true, page: true, pinned: true, recents: 2)
            expanded.entry.homeExpand()
            expanded.entry.homeMove(1)
            let pages: [(String, PanelHomeModel)] = [
                ("p1-首页-最满", full),
                ("p2-首页-只有常用", homeModel(lang, clip: false, page: false, pinned: true, notes: 2, recents: 1)),
                ("p3-首页-只有眼前", homeModel(lang, clip: true, page: true, pinned: false)),
                ("p4-首页-全空", homeModel(lang, clip: false, page: false, pinned: false, chipCount: 0)),
                ("p5-首页-展开全部动作", expanded),
                ("p6-首页-收起常用App一排", homeModel(lang, clip: true, page: true, pinned: true, recents: 2, chipCount: 0)),
            ]
            for dark in [false, true] { for (name, home) in pages { try render(panel(home), dark: dark, lang: lang, name: name, backdrop: true) } }
            XCTAssertNotNil(pages[3].1.entry.emptyHint)
        }
    }

    // MARK: 附加行与时区

    private func ctx(_ lang: String) -> ToolContext {
        let tz = TimeZone(identifier: "Asia/Shanghai")!
        var c = Calendar(identifier: .gregorian); c.timeZone = tz
        return ToolContext(now: c.date(from: DateComponents(year: 2026, month: 10, day: 29, hour: 12))!, timeZone: tz, rates: .bundled, holidays: .bundled, language: lang)
    }

    private func typed(_ query: String, _ c: ToolContext) -> PanelRootView {
        let entry = EntryModel(EntryInputs(), now: c.now)
        var s = PanelSearchSources(now: c.now, toolContext: c)
        s.webShortcuts = WebShortcutCatalog.builtins
        let home = PanelHomeModel(entry: entry, sources: s)
        home.query = query
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = entry; model.home = home; model.mode = .home
        return PanelRootView(model: model)
    }

    func testRenderPolishedExtraLinesAndTimeZone() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let c = ctx(lang)
            let mort = typed(zh ? "房贷 300 30年" : "mortgage 300 30 years", c)
            let tz = typed(zh ? "纽约晚上8点是北京几点" : "8pm new york to beijing", c)
            let row = try XCTUnwrap(tz.model.home?.results.first)
            XCTAssertEqual(row.kind, .tool)
            XCTAssertFalse(row.detail.contains("UTC"), "时区第二行不再带 UTC 偏移：\(row.detail)")
            XCTAssertFalse(row.detail.contains("时差 +") || row.detail.contains("时差 -") || row.detail.contains("+12") || row.detail.contains("-12"), "也不带正负号：\(row.detail)")
            XCTAssertTrue(row.detail.contains("\u{00A0}"), "数字与单位之间不换行：\(row.detail)")
            XCTAssertEqual(mort.model.home?.results.first?.kind, .tool)
            for dark in [false, true] {
                try render(mort, dark: dark, lang: lang, name: "q1-附加行-正文字体等宽数字", backdrop: true)
                try render(tz, dark: dark, lang: lang, name: "q2-时区-第二行只留时差", backdrop: true)
            }
        }
    }

    // MARK: 设置 6 页长图

    private func offlineLibrary() -> ExtensionLibraryModel {
        let store = ExtensionCatalogStore(cacheURL: FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-c25-ext-\(UUID().uuidString).json"),
                                          fetch: { _ in throw URLError(.notConnectedToInternet) })
        return ExtensionLibraryModel(store: store, catalog: .builtin)
    }

    func testRenderSettingsSixPages() throws {
        _ = Self.installIcon
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-c25-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        for i in 0..<14 { try store.items.insert(ItemRecord(kind: .note, text: "n\(i)", created: now)) }
        for i in 0..<31 { try store.items.insert(ItemRecord(kind: .excerpt, text: "e\(i)", created: now)) }
        let login = SettingsView.LoginItemHook(isEnabled: { true }, set: { _ in true })
        let update = SettingsView.UpdateHook(autoCheck: { true }, setAutoCheck: { _ in }, lastCheck: { self.now.addingTimeInterval(-3600 * 5) }, checkNow: {}, version: "0.25.0")
        let diagnostics = SettingsView.DiagnosticsHook(summary: { L("小条：累计弹出 %lld 次 · 漏弹 %lld 次", 128, 3) }, revealData: {})
        let all: [PermissionItem: PermissionStatus] = [.accessibility: .granted, .reminders: .granted, .notes: .granted, .fullDisk: .granted]
        let heights: [(SettingsRootView.Page, String, CGFloat)] = [
            (.general, "s1-通用", 1160), (.selection, "s2-选中文字", 2150), (.panel, "s3-随手面板", 1560),
            (.clipboard, "s4-剪贴板与笔记", 1280), (.tools, "s5-小工具", 2350), (.ai, "s6-AI与翻译", 1100)]
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let suite = UserDefaults(suiteName: "zapthen.c25.\(UUID().uuidString)")!
            suite.set(true, forKey: BarSettings.rightPressKey)
            suite.set(true, forKey: BarSettings.clipHistoryKey)
            suite.set(true, forKey: BarSettings.screenshotEnabledKey)
            suite.set(true, forKey: OnboardingState.doneKey)
            let ps = PinnedEntryStore(defaults: suite)
            _ = ps.add(PinnedEntry(kind: .app, name: zh ? "日历" : "Calendar", value: "com.apple.iCal"))
            _ = ps.add(PinnedEntry(kind: .url, name: zh ? "示例看板" : "Example board", value: "https://example.com/board"))
            _ = ps.add(PinnedEntry(kind: .shortcut, name: zh ? "整理桌面" : "Tidy desktop", value: "Tidy desktop"))
            let plugins = ToolPluginsModel(store: ToolPluginStore(defaults: suite))
            for p in [ToolPlugin.fx, .mortgage, .tax, .date, .timer, .webShortcut, .json] { plugins.set(p, true) }
            let clip = ClipboardSettingsModel(store: store, vault: MemoryVault(), defaults: suite)
            let cfg = dir.appendingPathComponent("\(lang)-actions.json")
            for (page, name, h) in heights {
                for dark in [false, true] {
                    let ai = AIAccessModel(store: store, helperPath: "/Applications/Zapthen.app/Contents/Helpers/zapthen-mcp")
                    let root = SettingsRootView(make: { SettingsView(section: $0, defaults: suite, login: login, update: update, hasCredential: { _ in true }, packReady: true,
                                                                     packStatus: { true }, clipboard: clip, rightTapConflicts: { [] }, onboarding: false) },
                                                model: ActionsSettingsModel(store: ActionConfigStore(url: cfg), defaults: suite),
                                                library: offlineLibrary(), ai: ai, page: page, height: h,
                                                permissions: PermissionsModel(initial: all, autoRefresh: false), diagnostics: diagnostics,
                                                tryPanel: { _ in }, plugins: plugins)
                    try render(root, dark: dark, lang: lang, name: name)
                }
            }
            // 「更多」展开后的样子（通用页）
            for dark in [false, true] {
                let root = SettingsRootView(make: { SettingsView(section: $0, defaults: suite, login: login, update: update, hasCredential: { _ in true }, packReady: true,
                                                                 packStatus: { true }, clipboard: clip, rightTapConflicts: { [] }, onboarding: false, advancedOpen: true) },
                                            model: ActionsSettingsModel(store: ActionConfigStore(url: cfg), defaults: suite),
                                            library: offlineLibrary(), ai: AIAccessModel(store: store, helperPath: "/Applications/Zapthen.app/Contents/Helpers/zapthen-mcp"),
                                            page: .general, height: 1500, permissions: PermissionsModel(initial: all, autoRefresh: false), diagnostics: diagnostics, plugins: plugins)
                try render(root, dark: dark, lang: lang, name: "s1b-通用-更多展开")
            }
            // 「添加更多动作…」弹出页
            for dark in [false, true] {
                let m = ActionsSettingsModel(store: ActionConfigStore(url: dir.appendingPathComponent("\(lang)-lib.json")), defaults: suite)
                try render(ExtensionLibrarySheet(model: m, library: offlineLibrary(), permissions: PermissionsModel(initial: all, autoRefresh: false)).background(ZapthenStyle.pageBackground),
                           dark: dark, lang: lang, name: "s2b-添加更多动作弹出页")
            }
        }
    }
}
