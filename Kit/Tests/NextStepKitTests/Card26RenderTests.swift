import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit
@testable import ItemsCore

/// 0.26.0 卡 26 离屏出图：随手面板大图标首页（最满 / 网格键盘高亮）、访达选中文件的面板（1 个 PDF / 3 个 PDF / 2 张图 / 混选 / 没加载插件的「去加载」）、设置「随手面板」「小工具」长图、设置搜索跳到「更多」里的项，
/// 中英 × 深浅，零窗口上屏。示例内容只用系统自带 App 与虚构文字。设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。
@MainActor
final class Card26RenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card26-render-\(ProcessInfo.processInfo.processIdentifier)")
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

    // MARK: 数据

    private let now = Date()
    private static let sysApps: [(file: String, zh: String, en: String)] = [
        ("Notes", "备忘录", "Notes"), ("Calendar", "日历", "Calendar"), ("Reminders", "提醒事项", "Reminders"), ("Mail", "邮件", "Mail"),
        ("Messages", "信息", "Messages"), ("Maps", "地图", "Maps"), ("Music", "音乐", "Music"), ("Photos", "照片", "Photos"),
        ("FaceTime", "FaceTime 通话", "FaceTime"), ("Contacts", "通讯录", "Contacts"), ("Books", "图书", "Books"), ("Stocks", "股市", "Stocks"),
        ("Weather", "天气", "Weather"), ("Preview", "预览", "Preview"), ("TextEdit", "文本编辑", "TextEdit"), ("Calculator", "计算器", "Calculator"),
        ("Clock", "时钟", "Clock"), ("Home", "家庭", "Home"),
    ]
    private func chips(_ lang: String, count: Int) -> [AppChip] {
        Self.sysApps.compactMap { a -> AppChip? in
            let path = "/System/Applications/\(a.file).app"
            guard FileManager.default.fileExists(atPath: path) else { return nil }
            return AppChip(id: "com.apple.\(a.file)", name: lang == "zh-Hans" ? a.zh : a.en, path: path)
        }.prefix(count).map { $0 }
    }

    private func home(_ lang: String, clip: Bool = true, page: Bool = true, recents: Int = 2, pinned: Int = 3, chipCount: Int = 16,
                      files: [String] = [], fileTools: Set<ToolPlugin> = [], imageTools: Bool = false) -> PanelHomeModel {
        let zh = lang == "zh-Hans"
        let allPins = [PinnedEntry(kind: .app, name: zh ? "日历" : "Calendar", value: "com.apple.Calendar"),
                       PinnedEntry(kind: .url, name: zh ? "示例看板" : "Example board", value: "https://example.com/board"),
                       PinnedEntry(kind: .shortcut, name: zh ? "整理桌面" : "Tidy desktop", value: "Tidy desktop")]
        var inputs = EntryInputs(
            clipboard: clip ? .init(text: zh ? "下周三下午三点和示例公司的产品评审会" : "Product review with Example Co. next Wednesday at 3 pm", changedAt: now.addingTimeInterval(-40)) : nil,
            clipActions: [.translate, .ask, .flomo, .copy, .google],
            page: page ? EntryPage(target: .web(url: "https://example.com/articles/42", title: zh ? "示例文章：如何写好一份周报" : "Example article: writing a good weekly report"), source: .current, app: "com.apple.Safari") : nil,
            installedBrowsers: BrowserCatalog.all, pinned: Array(allPins.prefix(pinned)))
        func sc(_ i: Int) -> ToolShortcut {
            ToolShortcut(id: "s\(i)", tool: .mortgage, values: ["amount": "\(300 + i * 100)"], title: zh ? "房贷 \(300 + i * 100) 万 30 年" : "Mortgage \(3 + i)M 30 years",
                         answer: i == 0 ? "13,471" : "17,961", plain: i == 0 ? "13471" : "17961", isFavorite: false)
        }
        inputs.toolRecents = (0..<recents).map(sc)
        inputs.filePaths = files
        inputs.imagePaths = files.filter { ImageTools.isImage(URL(fileURLWithPath: $0)) }
        inputs.fileTools = fileTools
        inputs.imageToolsEnabled = imageTools
        let entry = EntryModel(inputs, now: now)
        let h = PanelHomeModel(entry: entry, chips: chips(lang, count: chipCount))
        h.appIconPath = { id in id.hasPrefix("com.apple.") ? "/System/Applications/" + String(id.dropFirst("com.apple.".count)) + ".app" : nil }
        return h
    }

    private func panel(_ home: PanelHomeModel) -> PanelRootView {
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = home.entry; model.home = home; model.mode = .home
        return PanelRootView(model: model)
    }

    // MARK: B. 大面板首页

    func testRenderBigHome() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let full = home(lang)
            XCTAssertEqual(full.grid.count, 16)
            XCTAssertEqual(full.grid.filter(\.isPinned).count, 3)
            let kb = home(lang); kb.gridCursor = 2
            let few = home(lang, chipCount: 5)
            for dark in [false, true] {
                try render(panel(full), dark: dark, lang: lang, name: "b1-首页-最满-网格16个含3个固定", backdrop: true)
                try render(panel(kb), dark: dark, lang: lang, name: "b2-首页-网格键盘高亮", backdrop: true)
                try render(panel(few), dark: dark, lang: lang, name: "b3-首页-网格只有8个", backdrop: true)
            }
        }
    }

    func testRenderTypingResultsAtBigSize() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let c = ToolContext(now: now, timeZone: TimeZone(identifier: "Asia/Shanghai")!, rates: .bundled, holidays: .bundled, language: lang)
            let entry = EntryModel(EntryInputs(), now: now)
            var s = PanelSearchSources(apps: [], now: now, toolContext: c)
            s.webShortcuts = WebShortcutCatalog.builtins
            let h = PanelHomeModel(entry: entry, sources: s)
            h.query = zh ? "房贷 300 30年" : "mortgage 300 30 years"
            for dark in [false, true] { try render(panel(h), dark: dark, lang: lang, name: "b4-打字后-结果行放大", backdrop: true) }
        }
    }

    // MARK: A. 访达选中文件的面板

    func testRenderFinderFileStates() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            func f(_ n: String) -> String { "/Users/example/Documents/" + n }
            let pdf = zh ? "示例报告.pdf" : "Sample report.pdf"
            let all: Set<ToolPlugin> = [.pdf, .pdfImage, .cutout, .rename]
            let cases: [(String, PanelHomeModel)] = [
                ("a1-访达选中1个PDF", home(lang, clip: false, page: false, recents: 0, files: [f(pdf)], fileTools: all)),
                ("a2-访达选中3个PDF", home(lang, clip: false, page: false, recents: 0, files: [f("a.pdf"), f("b.pdf"), f("c.pdf")], fileTools: all)),
                ("a3-访达选中2张图", home(lang, clip: false, page: false, recents: 0, files: [f("one.png"), f("two.jpg")], fileTools: all, imageTools: true)),
                ("a4-访达混选", home(lang, clip: false, page: false, recents: 0, files: [f("one.png"), f(pdf), f("notes.txt")], fileTools: all, imageTools: true)),
                ("a5-没加载插件-去加载", home(lang, clip: true, page: false, recents: 0, files: [f(pdf)])),
            ]
            for (name, h) in cases {
                if name.hasPrefix("a5") { XCTAssertEqual(h.entry.rows.first(where: { if case .fileToolsHint = $0.command { true } else { false } })?.command, .fileToolsHint(.pdf)) }
                for dark in [false, true] { try render(panel(h), dark: dark, lang: lang, name: name, backdrop: true) }
            }
            // 展开一个文件行的全部动作
            let ex = home(lang, clip: false, page: false, recents: 0, files: [f(pdf)], fileTools: all)
            ex.entry.homeExpand()
            for dark in [false, true] { try render(panel(ex), dark: dark, lang: lang, name: "a1b-访达选中1个PDF-展开全部动作", backdrop: true) }
        }
    }

    // MARK: 设置

    func testRenderSettingsPagesAndMoreJump() throws {
        _ = Self.installIcon
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-c26-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        let login = SettingsView.LoginItemHook(isEnabled: { true }, set: { _ in true })
        let update = SettingsView.UpdateHook(autoCheck: { true }, setAutoCheck: { _ in }, lastCheck: { self.now.addingTimeInterval(-3600 * 5) }, checkNow: {}, version: "0.26.0")
        let all: [PermissionItem: PermissionStatus] = [.accessibility: .granted, .reminders: .granted, .notes: .granted, .fullDisk: .granted]
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let suite = UserDefaults(suiteName: "zapthen.c26.\(UUID().uuidString)")!
            suite.set(true, forKey: BarSettings.rightPressKey)
            suite.set(true, forKey: BarSettings.clipHistoryKey)
            suite.set(true, forKey: OnboardingState.doneKey)
            let ps = PinnedEntryStore(defaults: suite)
            _ = ps.add(PinnedEntry(kind: .app, name: zh ? "日历" : "Calendar", value: "com.apple.iCal"))
            _ = ps.add(PinnedEntry(kind: .url, name: zh ? "示例看板" : "Example board", value: "https://example.com/board"))
            _ = ps.add(PinnedEntry(kind: .shortcut, name: zh ? "整理桌面" : "Tidy desktop", value: "Tidy desktop"))
            let plugins = ToolPluginsModel(store: ToolPluginStore(defaults: suite))
            for p in [ToolPlugin.fx, .mortgage, .pdf, .image] { plugins.set(p, true) }
            let clip = ClipboardSettingsModel(store: store, vault: MemoryVault(), defaults: suite)
            let cfg = dir.appendingPathComponent("\(lang)-actions.json")
            func root(_ page: SettingsRootView.Page, _ h: CGFloat) -> SettingsRootView {
                SettingsRootView(make: { SettingsView(section: $0, defaults: suite, login: login, update: update, hasCredential: { _ in true }, packReady: true,
                                                      packStatus: { true }, clipboard: clip, rightTapConflicts: { [] }, onboarding: false) },
                                 model: ActionsSettingsModel(store: ActionConfigStore(url: cfg), defaults: suite),
                                 library: ExtensionLibraryModel(store: ExtensionCatalogStore(cacheURL: dir.appendingPathComponent("\(lang)-ext.json"), fetch: { _ in throw URLError(.notConnectedToInternet) }), catalog: .builtin),
                                 ai: AIAccessModel(store: store, helperPath: "/Applications/Zapthen.app/Contents/Helpers/zapthen-mcp"), page: page, height: h,
                                 permissions: PermissionsModel(initial: all, autoRefresh: false), tryPanel: { _ in }, plugins: plugins)
            }
            for dark in [false, true] {
                try render(root(.panel, 1560), dark: dark, lang: lang, name: "s1-设置-随手面板")
                try render(root(.tools, 2500), dark: dark, lang: lang, name: "s2-设置-小工具")
            }
            // 设置搜索跳到「更多」里的项：先设定位，再建页面——「更多」自动展开、那一行淡底高亮
            for (key, page, name) in [(SettingsFocus.linkClean, SettingsRootView.Page.clipboard, "s3-搜索跳到更多-复制网址去跟踪参数"),
                                      (SettingsFocus.copyFallback, .selection, "s3b-搜索跳到更多-读不到选中改用拷贝"),
                                      (SettingsFocus.onboarding, .general, "s3c-搜索跳到更多-重新看开始卡")] {
                SettingsNavigator.shared.focusRow = key
                defer { SettingsNavigator.shared.focusRow = nil }
                for dark in [false, true] { try render(root(page, page == .selection ? 2300 : (page == .general ? 1500 : 1400)), dark: dark, lang: lang, name: name) }
            }
        }
    }
}
