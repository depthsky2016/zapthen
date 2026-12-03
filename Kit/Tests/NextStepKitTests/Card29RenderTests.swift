import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit
@testable import ItemsCore

/// 0.29.0 卡 29 离屏出图：开始卡三步（未开始 / 做完一步 / 全部完成挑小工具）、首页「试试」行、首页「这次更新」行与展开小页（从 0.27 升级 /
/// 从 0.16 跨多版 / 含被清掉的保留键）、三个场景提示、设置里的「新」标记与侧栏圆点、菜单栏菜单项、「关于」里的更新内容、⌘Z 被拒的录制器和启动清理后的提示。
/// 中英 × 深浅，零窗口上屏。设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。
@MainActor
final class Card29RenderTests: XCTestCase {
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
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card29-render-\(ProcessInfo.processInfo.processIdentifier)")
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

    private func suite() -> UserDefaults { UserDefaults(suiteName: "zapthen.c29.\(UUID().uuidString)")! }

    private func state(_ d: UserDefaults, from last: String?, current: String = "0.29.0") -> WhatsNewState {
        let s = WhatsNewState(defaults: d, current: current, now: { self.now })
        s.bootstrap(lastVersion: last, existingUser: last != nil)
        return s
    }

    private func chips(_ lang: String) -> [AppChip] {
        [("Notes", "备忘录", "Notes"), ("Calendar", "日历", "Calendar"), ("Reminders", "提醒事项", "Reminders"), ("Mail", "邮件", "Mail"),
         ("Maps", "地图", "Maps"), ("Music", "音乐", "Music"), ("Photos", "照片", "Photos"), ("Weather", "天气", "Weather")].compactMap { a -> AppChip? in
            let path = "/System/Applications/\(a.0).app"
            guard FileManager.default.fileExists(atPath: path) else { return nil }
            return AppChip(id: "com.apple.\(a.0)", name: lang == "zh-Hans" ? a.1 : a.2, path: path)
        }
    }

    /// 首页：可摆一行提示、可带访达文件 / 剪贴板里的图
    private func home(_ lang: String, banner: HomeBanner? = nil, news: WhatsNewState? = nil, clipImage: Bool = false, files: [String] = [], page: Bool = true, recents: Int = 2) -> PanelHomeModel {
        let zh = lang == "zh-Hans"
        let pins = [PinnedEntry(kind: .app, name: zh ? "日历" : "Calendar", value: "com.apple.Calendar"),
                    PinnedEntry(kind: .url, name: zh ? "示例看板" : "Example board", value: "https://example.com/board"),
                    PinnedEntry(kind: .shortcut, name: zh ? "整理桌面" : "Tidy desktop", value: "Tidy desktop")]
        var inputs = EntryInputs(
            clipboard: clipImage ? .init(text: nil, changedAt: now.addingTimeInterval(-40), image: .init(thumbPath: nil, size: "1280×720"))
                                 : .init(text: zh ? "下周三下午三点和示例公司的产品评审会" : "Product review with Example Co. next Wednesday at 3 pm", changedAt: now.addingTimeInterval(-40)),
            clipActions: [.translate, .ask, .flomo, .copy, .google],
            page: page ? EntryPage(target: .web(url: "https://example.com/articles/42", title: zh ? "示例文章：如何写好一份周报" : "Example article: writing a good weekly report"), source: .current, app: "com.apple.Safari") : nil,
            installedBrowsers: BrowserCatalog.all, pinned: pins)
        inputs.toolRecents = (0..<recents).map { i in
            ToolShortcut(id: "s\(i)", tool: .mortgage, values: ["amount": "\(300 + i * 100)"], title: zh ? "房贷 \(300 + i * 100) 万 30 年" : "Mortgage \(3 + i)M 30 years",
                         answer: i == 0 ? "13,471" : "17,961", plain: i == 0 ? "13471" : "17961", isFavorite: false)
        }
        inputs.filePaths = files
        inputs.banner = banner
        let entry = EntryModel(inputs, now: now)
        let h = PanelHomeModel(entry: entry, chips: chips(lang))
        h.appIconPath = { id in id.hasPrefix("com.apple.") ? "/System/Applications/" + String(id.dropFirst("com.apple.".count)) + ".app" : nil }
        h.news = news
        return h
    }

    private func panel(_ home: PanelHomeModel) -> PanelRootView {
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = home.entry; model.home = home; model.mode = .home
        return PanelRootView(model: model)
    }

    private func cursorOnBanner(_ h: PanelHomeModel) { h.entry.cursor = .line(0) }

    // MARK: 1. 开始卡

    func testRenderOnboardingCard() throws {
        _ = Self.installIcon
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            for dark in [false, true] {
                for (name, steps) in [("01a-开始卡-未开始", [OnboardingStep]()), ("01b-开始卡-做完一步", [.bar]), ("01c-开始卡-三步做完挑小工具", OnboardingStep.allCases)] {
                    let d = suite()
                    ShortcutCenter.shared = ShortcutCenter(defaults: d, plugins: { [] }, pinned: { [] }, system: { [] })
                    let p = OnboardingProgress(defaults: d)
                    for s in steps { p.mark(s) }
                    let plugins = ToolPluginsModel(store: ToolPluginStore(defaults: d))
                    plugins.set(.fx, true); plugins.set(.holiday, true)
                    let card = OnboardingCard(accessibility: .granted, right: .constant(true), clip: .constant(true), login: .constant(true),
                                              plugins: plugins, progress: p, demo: { _ in }, start: {}, dismiss: {})
                        .padding(24).frame(width: 594).background(ZapthenStyle.pageBackground)
                    try capture(card, dark: dark, lang: lang, name: name)
                }
            }
        }
    }

    // MARK: 2. 首页「试试」行 + 3. 这次更新

    func testRenderHomeBannersAndNewsPage() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            // 试试：新装第一周
            let fresh = state(suite(), from: nil)
            let tryBanner = try XCTUnwrap(fresh.pickBanner(BannerContext()))
            XCTAssertEqual(tryBanner.kind, .tryIt)
            let tryHome = home(lang, banner: tryBanner, news: fresh)
            // 这次更新：从 0.27 升级
            let up27 = state(suite(), from: "0.27.0")
            let b27 = try XCTUnwrap(up27.pickBanner(BannerContext()))
            XCTAssertEqual(b27.kind, .news)
            let row27 = home(lang, banner: b27, news: up27); cursorOnBanner(row27)
            let page27 = home(lang, banner: b27, news: up27); page27.openNews()
            // 从 0.16 跨多版
            let up16 = state(suite(), from: "0.16.0")
            let b16 = try XCTUnwrap(up16.pickBanner(BannerContext()))
            let page16 = home(lang, banner: b16, news: up16); page16.openNews()
            // 从 0.28 升上来：启动时清掉了 ⌘Z，小页第一条是这个修正
            let dz = suite()
            ShortcutCenter.shared = ShortcutCenter(defaults: dz, plugins: { [] }, pinned: { [] }, system: { [] })
            dz.set(6, forKey: BarSettings.hotkeyCodeKey); dz.set(256, forKey: BarSettings.hotkeyModsKey)
            ShortcutCenter.shared.purgeReserved()
            let up28 = state(dz, from: "0.28.0")
            let b28 = try XCTUnwrap(up28.pickBanner(BannerContext()))
            let row28 = home(lang, banner: b28, news: up28); cursorOnBanner(row28)
            let page28 = home(lang, banner: b28, news: up28); page28.openNews()
            for dark in [false, true] {
                try onDesktop(panel(tryHome), dark: dark, lang: lang, name: "02-首页-试试行")
                try onDesktop(panel(row27), dark: dark, lang: lang, name: "03a-首页-这次更新行-从0.27")
                try onDesktop(panel(page27), dark: dark, lang: lang, name: "03b-这次更新小页-从0.27")
                try onDesktop(panel(page16), dark: dark, lang: lang, name: "03c-这次更新小页-从0.16跨多版")
                try onDesktop(panel(row28), dark: dark, lang: lang, name: "03d-首页-这次更新行-含快捷键修正")
                try onDesktop(panel(page28), dark: dark, lang: lang, name: "03e-这次更新小页-含快捷键修正")
            }
        }
    }

    // MARK: 4. 三个场景提示

    func testRenderSceneTips() throws {
        let pdf = "/Users/example/Documents/Sample report.pdf"
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            func tip(_ ctx: BannerContext, screenshot: Bool = false) throws -> (HomeBanner, WhatsNewState) {
                let s = state(suite(), from: "0.20.0")
                if screenshot { s.noteScreenshotUI() }
                let b = try XCTUnwrap(s.pickBanner(ctx))
                XCTAssertEqual(b.kind, .tip)
                return (b, s)
            }
            let (bPDF, sPDF) = try tip(BannerContext(finderPDF: true))
            let finder = home(lang, banner: bPDF, news: sPDF, files: [pdf], page: false, recents: 0); cursorOnBanner(finder)
            let (bImg, sImg) = try tip(BannerContext(clipboardImage: true))
            let clipImg = home(lang, banner: bImg, news: sImg, clipImage: true, page: false, recents: 0); cursorOnBanner(clipImg)
            let (bShot, sShot) = try tip(BannerContext(), screenshot: true)
            let shot = home(lang, banner: bShot, news: sShot, page: true, recents: 1); cursorOnBanner(shot)
            for dark in [false, true] {
                try onDesktop(panel(finder), dark: dark, lang: lang, name: "04a-场景提示-访达里按住PDF")
                try onDesktop(panel(clipImg), dark: dark, lang: lang, name: "04b-场景提示-复制图片后打开面板")
                try onDesktop(panel(shot), dark: dark, lang: lang, name: "04c-场景提示-按了系统截屏键")
            }
        }
    }

    // MARK: 5. 设置里的「新」标记与侧栏圆点

    func testRenderNewMarksInSettings() throws {
        _ = Self.installIcon
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-c29-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        let login = SettingsView.LoginItemHook(isEnabled: { true }, set: { _ in true })
        let update = SettingsView.UpdateHook(autoCheck: { true }, setAutoCheck: { _ in }, lastCheck: { self.now.addingTimeInterval(-3600 * 5) }, checkNow: {}, version: "0.29.0")
        let all: [PermissionItem: PermissionStatus] = [.accessibility: .granted, .reminders: .granted, .notes: .granted, .fullDisk: .granted]
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let d = suite()
            d.set(true, forKey: BarSettings.rightPressKey); d.set(true, forKey: BarSettings.clipHistoryKey); d.set(true, forKey: OnboardingState.doneKey)
            ShortcutCenter.shared = ShortcutCenter(defaults: d, plugins: { [] }, pinned: { [] }, system: { [] })
            let ps = PinnedEntryStore(defaults: d)
            _ = ps.add(PinnedEntry(kind: .app, name: zh ? "日历" : "Calendar", value: "com.apple.iCal"))
            let plugins = ToolPluginsModel(store: ToolPluginStore(defaults: d))
            for p in [ToolPlugin.fx, .mortgage] { plugins.set(p, true) }
            let clip = ClipboardSettingsModel(store: store, vault: MemoryVault(), defaults: d)
            let cfg = dir.appendingPathComponent("\(lang)-actions.json")
            func root(_ page: SettingsRootView.Page, _ h: CGFloat) -> SettingsRootView {
                SettingsRootView(make: { SettingsView(section: $0, defaults: d, login: login, update: update, hasCredential: { _ in true }, packReady: true,
                                                      packStatus: { true }, clipboard: clip, rightTapConflicts: { [] }, onboarding: false) },
                                 model: ActionsSettingsModel(store: ActionConfigStore(url: cfg), defaults: d),
                                 library: ExtensionLibraryModel(store: ExtensionCatalogStore(cacheURL: dir.appendingPathComponent("\(lang)-ext.json"), fetch: { _ in throw URLError(.notConnectedToInternet) }), catalog: .builtin),
                                 ai: AIAccessModel(store: store, helperPath: "/Applications/Zapthen.app/Contents/Helpers/zapthen-mcp"), page: page, height: h,
                                 permissions: PermissionsModel(initial: all, autoRefresh: false), tryPanel: { _ in }, plugins: plugins)
            }
            for dark in [false, true] {
                // 从 0.27 升上来：通用页的「全部快捷键」「提示我新功能」「更新内容」带「新」，侧栏「通用」有小圆点
                NewMarkCenter.shared.state = state(suite(), from: "0.27.0")
                try capture(root(.general, 1560), dark: dark, lang: lang, name: "05a-设置-通用-新标记与侧栏圆点")
                // 从 0.20 跨多版：小工具页每个新工具那一行都带「新」，侧栏「小工具」「通用」有圆点
                NewMarkCenter.shared.state = state(suite(), from: "0.20.0")
                try capture(root(.tools, 1840), dark: dark, lang: lang, name: "05b-设置-小工具-新标记与侧栏圆点")
            }
        }
    }

    // MARK: 6. 菜单栏菜单（示意：真实菜单是系统 NSMenu，这里按同样的条目与顺序画）

    private struct MenuMock: View {
        let items: [(String, Bool)]
        let highlight: Int?
        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, it in
                    if it.0 == "-" { Divider().padding(.vertical, 4) }
                    else {
                        Text(it.0).font(.system(size: 13)).foregroundStyle(highlight == i ? Color.white : Color.primary)
                            .padding(.horizontal, 10).padding(.vertical, 3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 5).fill(highlight == i ? Color.accentColor : Color.clear))
                    }
                }
            }
            .padding(6).frame(width: 260)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(nsColor: .windowBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
        }
    }

    func testRenderMenuBarItem() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let items: [(String, Bool)] = [(L("这次更新了什么"), true), ("-", false), (L("随手面板"), true), (L("粘贴列表"), true), (L("新建笔记"), true), (L("小工具"), true), ("-", false),
                                           (L("选中后自动弹出小条"), true), (L("设置…"), true), (L("检查更新…"), true), ("-", false), (L("退出 Zapthen"), true)]
            for dark in [false, true] { try onDesktop(MenuMock(items: items, highlight: 0), dark: dark, lang: lang, name: "06-菜单栏-这次更新了什么", pad: 14) }
        }
    }

    // MARK: 7. 「关于」里的更新内容

    func testRenderReleaseNotes() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            for dark in [false, true] { try capture(ReleaseNotesSheet(done: {}, versions: Array(ReleaseNotes.all(language: lang).prefix(4))), dark: dark, lang: lang, name: "07-关于-更新内容") }
        }
    }

    // MARK: 8. ⌘Z 被拒、启动清理后的提示

    func testRenderReservedShortcut() throws {
        _ = Self.installIcon
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            // 被拒：录了 ⌘Z
            let d1 = suite()
            ShortcutCenter.shared = ShortcutCenter(defaults: d1, plugins: { [] }, pinned: { [] }, system: { [] })
            let name = try XCTUnwrap(ReservedShortcuts.name(HotKeySpec(keyCode: 6, modifiers: HotKeySpec.cmd)))
            let rejected = SettingsGroup(L("小条")) {
                ShortcutRecorderRow(id: ShortcutID.call, title: L("对选中文字直接出动作列表"), previewRejected: .reserved(name))
            }.padding(24).frame(width: 594).background(ZapthenStyle.pageBackground)
            // 清理后：老数据 hotkeyCode=6 / hotkeyMods=256 在启动时被清掉
            let d2 = suite()
            ShortcutCenter.shared = ShortcutCenter(defaults: d2, plugins: { [] }, pinned: { [] }, system: { [] })
            d2.set(6, forKey: BarSettings.hotkeyCodeKey); d2.set(256, forKey: BarSettings.hotkeyModsKey)
            XCTAssertEqual(ShortcutCenter.shared.purgeReserved().count, 1)
            let notice = SettingsGroup(L("小条")) {
                ShortcutRecorderRow(id: ShortcutID.call, title: L("对选中文字直接出动作列表"))
            }.padding(24).frame(width: 594).background(ZapthenStyle.pageBackground)
            for dark in [false, true] {
                ShortcutCenter.shared = ShortcutCenter(defaults: d1, plugins: { [] }, pinned: { [] }, system: { [] })
                try capture(rejected, dark: dark, lang: lang, name: "08a-录制器-⌘Z被拒")
                ShortcutCenter.shared = ShortcutCenter(defaults: d2, plugins: { [] }, pinned: { [] }, system: { [] })
                try capture(notice, dark: dark, lang: lang, name: "08b-录制器-启动清理后的提示")
            }
        }
    }
}
