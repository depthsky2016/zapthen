import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit
@testable import ItemsCore

/// 0.28.0 卡 28 离屏出图：通用页「全部快捷键」总览、截图组录制器（正常 / 和系统冲突 / 和内部冲突）、小工具行展开里的快捷键、
/// 常驻快捷方式编辑里的快捷键、小工具页（全部 / 某一分类 / 搜索 / 只看已开启 / 空结果）、小工具窗口分类与搜索、开始卡分类挑选。
/// 中英 × 深浅，零窗口上屏。设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。
@MainActor
final class Card28RenderTests: XCTestCase {
    private var savedCenter: ShortcutCenter!
    override func setUp() { savedCenter = ShortcutCenter.shared }
    override func tearDown() { Localizer.languageOverride = "zh-Hans"; ShortcutCenter.shared = savedCenter }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card28-render-\(ProcessInfo.processInfo.processIdentifier)")
    }

    private static let installIcon: Void = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("App/Assets.xcassets/AppIcon.appiconset/icon_256x256@2x.png")
        if let img = NSImage(contentsOf: url) { img.setName("AppIcon") }
    }()

    private func capture<V: View>(_ view: V, dark: Bool, lang: String, name: String, size: CGSize? = nil) throws {
        try RenderHarness.capture(view, dark: dark, lang: lang, name: name, size: size)
    }

    private let optShiftA = HotKeySpec(keyCode: 0, modifiers: HotKeySpec.option | HotKeySpec.shift)
    private let cmdSpace = HotKeySpec(keyCode: 49, modifiers: HotKeySpec.cmd)

    private struct World {
        let suite: UserDefaults
        let plugins: ToolPluginsModel
        let center: ShortcutCenter
    }

    /// 一个有内容的世界：加载了几个小工具、几个常驻快捷方式、一部分快捷键已设；系统快捷键是固定的示例，不读这台机器的
    private func world(zh: Bool, loaded: [ToolPlugin], screenshotConflict: Bool = false) -> World {
        let suite = UserDefaults(suiteName: "zapthen.c28.\(UUID().uuidString)")!
        suite.set(true, forKey: BarSettings.rightPressKey)
        suite.set(true, forKey: BarSettings.clipHistoryKey)
        suite.set(true, forKey: OnboardingState.doneKey)
        suite.set(true, forKey: BarSettings.screenshotEnabledKey)
        let ps = PinnedEntryStore(defaults: suite)
        _ = ps.add(PinnedEntry(id: "pin-a", kind: .app, name: zh ? "日历" : "Calendar", value: "com.apple.iCal"))
        _ = ps.add(PinnedEntry(id: "pin-b", kind: .url, name: zh ? "示例看板" : "Example board", value: "https://example.com/board"))
        _ = ps.add(PinnedEntry(id: "pin-c", kind: .shortcut, name: zh ? "整理桌面" : "Tidy desktop", value: "Tidy desktop"))
        let plugins = ToolPluginsModel(store: ToolPluginStore(defaults: suite))
        for p in loaded { plugins.set(p, true) }
        let system = [SystemHotkey(id: 64, name: L("系统搜索"), spec: cmdSpace),
                      SystemHotkey(id: 28, name: L("截屏"), spec: HotKeySpec(keyCode: 20, modifiers: HotKeySpec.shift | HotKeySpec.cmd)),
                      SystemHotkey(id: 61, name: L("下一个输入法"), spec: HotKeySpec(keyCode: 49, modifiers: HotKeySpec.control | HotKeySpec.option))]
        let center = ShortcutCenter(defaults: suite, plugins: { plugins.enabled }, pinned: { PinnedEntryStore(defaults: suite).load() }, system: { system })
        let store = center.store
        store.set(id: ShortcutID.newNote, HotKeySpec(keyCode: 45, modifiers: HotKeySpec.option | HotKeySpec.shift))                 // ⌥⇧N
        store.set(id: ShortcutID.openTools, HotKeySpec(keyCode: 17, modifiers: HotKeySpec.option | HotKeySpec.shift))               // ⌥⇧T
        store.set(id: ShortcutID.ocr, HotKeySpec(keyCode: 15, modifiers: HotKeySpec.option | HotKeySpec.shift))                     // ⌥⇧R
        store.set(id: ShortcutID.tool(.fx), HotKeySpec(keyCode: 3, modifiers: HotKeySpec.option | HotKeySpec.shift))                // ⌥⇧F
        store.set(id: ShortcutID.timerStart, HotKeySpec(keyCode: 35, modifiers: HotKeySpec.option | HotKeySpec.shift))              // ⌥⇧P
        store.set(id: ShortcutID.pinned("pin-b"), HotKeySpec(keyCode: 11, modifiers: HotKeySpec.option | HotKeySpec.shift))        // ⌥⇧B
        if screenshotConflict { store.set(id: ShortcutID.screenshot, cmdSpace) } else { store.set(id: ShortcutID.screenshot, optShiftA) }
        ShortcutCenter.shared = center
        return World(suite: suite, plugins: plugins, center: center)
    }

    private func settingsRoot(_ w: World, store: Store, page: SettingsRootView.Page, height: CGFloat, dir: URL, lang: String) -> SettingsRootView {
        let login = SettingsView.LoginItemHook(isEnabled: { true }, set: { _ in true })
        let update = SettingsView.UpdateHook(autoCheck: { true }, setAutoCheck: { _ in }, lastCheck: { Date().addingTimeInterval(-3600 * 5) }, checkNow: {}, version: "0.28.0")
        let all: [PermissionItem: PermissionStatus] = [.accessibility: .granted, .reminders: .granted, .notes: .granted, .fullDisk: .granted]
        let clip = ClipboardSettingsModel(store: store, vault: MemoryVault(), defaults: w.suite)
        return SettingsRootView(make: { SettingsView(section: $0, defaults: w.suite, login: login, update: update, hasCredential: { _ in true }, packReady: true,
                                                     packStatus: { true }, clipboard: clip, rightTapConflicts: { [] }, onboarding: false) },
                                model: ActionsSettingsModel(store: ActionConfigStore(url: dir.appendingPathComponent("\(lang)-actions.json")), defaults: w.suite),
                                library: ExtensionLibraryModel(store: ExtensionCatalogStore(cacheURL: dir.appendingPathComponent("\(lang)-ext.json"), fetch: { _ in throw URLError(.notConnectedToInternet) }), catalog: .builtin),
                                ai: AIAccessModel(store: store, helperPath: "/Applications/Zapthen.app/Contents/Helpers/zapthen-mcp"), page: page, height: height,
                                permissions: PermissionsModel(initial: all, autoRefresh: false), tryPanel: { _ in }, plugins: w.plugins)
    }

    // MARK: 1. 总览、截图组录制器（三种状态）、整页

    func testRenderOverviewAndRecorders() throws {
        _ = Self.installIcon
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-c28-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        let loaded: [ToolPlugin] = [.fx, .mortgage, .date, .timer, .ocr, .json, .keepAwake]
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            for dark in [false, true] {
                // 通用页整页（含「全部快捷键」总览）
                let w = world(zh: zh, loaded: loaded)
                try capture(settingsRoot(w, store: store, page: .general, height: 1640, dir: dir, lang: lang), dark: dark, lang: lang, name: "01-通用页-全部快捷键总览")
                // 截图组录制器三种状态
                func group(_ w: World, title: String) -> some View {
                    SettingsGroup(title) {
                        ShortcutRecorderRow(id: ShortcutID.screenshot, title: L("截图快捷键"), detail: L("默认不占用任何组合键。想用就录一个，比如 ⌥⇧A。"))
                    }
                    .padding(24).frame(width: 600).background(ZapthenStyle.pageBackground)
                }
                let normal = world(zh: zh, loaded: loaded)
                try capture(group(normal, title: zh ? "截图 · 正常" : "Screenshot · normal"), dark: dark, lang: lang, name: "02a-截图录制器-正常")
                let sys = world(zh: zh, loaded: loaded, screenshotConflict: true)
                try capture(group(sys, title: zh ? "截图 · 和系统撞了（仍可保存）" : "Screenshot · system conflict (still allowed)"), dark: dark, lang: lang, name: "02b-截图录制器-和系统冲突")
                let inner = world(zh: zh, loaded: loaded)
                inner.center.store.set(id: ShortcutID.screenshot, .clipDefault)      // 老数据：和粘贴列表的默认键一样
                try capture(group(inner, title: zh ? "截图 · 和内部撞了（新录的不保存，老数据标红）" : "Screenshot · internal conflict (new ones rejected, old data flagged)"), dark: dark, lang: lang, name: "02c-截图录制器-和内部冲突")
            }
        }
    }

    // MARK: 2. 小工具页：全部 / 分类 / 搜索 / 只看已开启 / 空结果 / 行展开里的快捷键

    private func toolsPage(_ w: World, filter: ToolFilter = .none, expanded: Set<ToolPlugin> = []) -> some View {
        ToolsSettingsPage(plugins: w.plugins, tryPanel: { _ in }, filter: filter, expanded: expanded)
            .frame(width: 594).background(ZapthenStyle.pageBackground).tint(ZapthenStyle.controlTint)
    }

    func testRenderToolsPage() throws {
        _ = Self.installIcon
        let loaded: [ToolPlugin] = [.fx, .mortgage, .date, .timer, .ocr, .json, .keepAwake]
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            for dark in [false, true] {
                let w = world(zh: zh, loaded: loaded)
                try capture(toolsPage(w), dark: dark, lang: lang, name: "03a-小工具页-全部", size: CGSize(width: 594, height: 1700))
                try capture(toolsPage(w, expanded: [.fx, .timer, .ocr]), dark: dark, lang: lang, name: "03b-小工具页-行展开里的快捷键", size: CGSize(width: 594, height: 1500))
                try capture(toolsPage(w, filter: ToolFilter(category: .dateTime)), dark: dark, lang: lang, name: "03c-小工具页-分类日期时间", size: CGSize(width: 594, height: 560))
                try capture(toolsPage(w, filter: ToolFilter(query: zh ? "hl" : "mort")), dark: dark, lang: lang, name: "03d-小工具页-搜索", size: CGSize(width: 594, height: 520))
                try capture(toolsPage(w, filter: ToolFilter(onlyEnabled: true), expanded: [.fx]), dark: dark, lang: lang, name: "03e-小工具页-只看已开启", size: CGSize(width: 594, height: 1000))
                try capture(toolsPage(w, filter: ToolFilter(query: "zzzz")), dark: dark, lang: lang, name: "03f-小工具页-空结果", size: CGSize(width: 594, height: 420))
            }
        }
    }

    // MARK: 3. 常驻快捷方式编辑

    func testRenderPinnedEditor() throws {
        _ = Self.installIcon
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            for dark in [false, true] {
                let w = world(zh: zh, loaded: [])
                let entry = PinnedEntry(id: "pin-b", kind: .url, name: zh ? "示例看板" : "Example board", value: "https://example.com/board")
                let editor = PinnedEntryEditor(initial: entry, hotkey: w.center.spec(ShortcutID.pinned("pin-b")), save: { _, _ in }, cancel: {})
                    .background(Color(nsColor: .windowBackgroundColor))
                try capture(editor, dark: dark, lang: lang, name: "04-常驻快捷方式编辑-快捷键")
            }
        }
    }

    // MARK: 4. 小工具窗口：分类与搜索

    private func windowModel(loaded: [ToolPlugin]) -> ToolsWindowModel {
        let suite = UserDefaults(suiteName: "zapthen.c28.win.\(UUID().uuidString)")!
        let tz = TimeZone(identifier: "Asia/Shanghai")!
        var cal = Calendar(identifier: .gregorian); cal.timeZone = tz
        let ctx = ToolContext(now: cal.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: 12))!, timeZone: tz, rates: .bundled, holidays: .bundled, language: Localizer.effectiveLanguage)
        let ps = ToolPluginStore(defaults: suite)
        for p in loaded { ps.set(p, true) }
        let m = ToolsWindowModel(store: ToolsPrefsStore(defaults: suite), calc: CalcPadModel(store: CalcPadStore(defaults: suite), initialText: ""),
                                 plugins: ToolPluginsModel(store: ps), context: { ctx })
        m.open(.fx, values: ["amount": "100", "from": "USD", "to": "CNY"])
        return m
    }

    func testRenderToolsWindow() throws {
        let loaded: [ToolPlugin] = [.fx, .mortgage, .tax, .unit, .date, .holiday, .timezone, .json, .hash]
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            for dark in [false, true] {
                let all = windowModel(loaded: loaded)
                try capture(ToolsWindowView(model: all), dark: dark, lang: lang, name: "05a-小工具窗口-分类页签", size: CGSize(width: 780, height: 560))
                let cat = windowModel(loaded: loaded)
                cat.category = .dateTime
                try capture(ToolsWindowView(model: cat), dark: dark, lang: lang, name: "05b-小工具窗口-分类日期时间", size: CGSize(width: 780, height: 560))
                let search = windowModel(loaded: loaded)
                search.filter = lang == "zh-Hans" ? "hl" : "tax"
                try capture(ToolsWindowView(model: search), dark: dark, lang: lang, name: "05c-小工具窗口-搜索", size: CGSize(width: 780, height: 560))
                let none = windowModel(loaded: loaded)
                none.filter = "zzzz"
                try capture(ToolsWindowView(model: none), dark: dark, lang: lang, name: "05d-小工具窗口-空结果", size: CGSize(width: 780, height: 560))
            }
        }
    }

    // MARK: 5. 开始卡：挑小工具按分类

    func testRenderOnboardingPicker() throws {
        _ = Self.installIcon
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            for dark in [false, true] {
                let suite = UserDefaults(suiteName: "zapthen.c28.ob.\(UUID().uuidString)")!
                let plugins = ToolPluginsModel(store: ToolPluginStore(defaults: suite))
                plugins.set(.fx, true); plugins.set(.holiday, true)
                let card = OnboardingCard(accessibility: .granted, right: .constant(true), clip: .constant(true), login: .constant(true), restore: nil, cloud: nil,
                                          plugins: plugins, start: {}, dismiss: {})
                    .padding(24).frame(width: 594).background(ZapthenStyle.pageBackground)
                try capture(card, dark: dark, lang: lang, name: "06-开始卡-按分类挑小工具")
            }
        }
    }
}
