import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit
@testable import ItemsCore

/// 卡 18（0.18.0）离屏出图：设置 7 页、开始卡、权限组（全未授权 / 部分 / 全授权）、动作页「未就绪」、快捷键冲突，
/// 中英 × 深浅，零窗口上屏。全部是示例内容。设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。
@MainActor
final class Card18RenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card18-render-\(ProcessInfo.processInfo.processIdentifier)")
    }

    private func render<V: View>(_ view: V, dark: Bool, lang: String, name: String) throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)   // 不 orderFront
        window.appearance = host.appearance
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25))
        host.layoutSubtreeIfNeeded()
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(png.count, 4_000, "\(lang)/\(name) 渲染结果过小，疑似空白")
        let dir = outDir.appendingPathComponent(lang, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try png.write(to: dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }

    private func offlineLibrary() -> ExtensionLibraryModel {
        let store = ExtensionCatalogStore(cacheURL: FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-c18-ext-\(UUID().uuidString).json"),
                                          fetch: { _ in throw URLError(.notConnectedToInternet) })
        return ExtensionLibraryModel(store: store, catalog: .builtin)
    }

    func testRenderSettingsSevenPages() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-c18-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        let now = Date()
        for i in 0..<14 { try store.items.insert(ItemRecord(kind: .note, text: "n\(i)", created: now)) }
        for i in 0..<31 { try store.items.insert(ItemRecord(kind: .excerpt, text: "e\(i)", created: now)) }
        for i in 0..<52 { try store.items.insert(ItemRecord(kind: .selection, text: "s\(i)", created: now)) }
        let login = SettingsView.LoginItemHook(isEnabled: { false }, set: { _ in true })
        let update = SettingsView.UpdateHook(autoCheck: { true }, setAutoCheck: { _ in }, lastCheck: { now.addingTimeInterval(-3600 * 5) }, checkNow: {}, version: "0.18.0")
        let diagnostics = SettingsView.DiagnosticsHook(summary: { L("小条：累计弹出 %lld 次 · 漏弹 %lld 次", 128, 3) }, revealData: {})
        let notReady = ActionAvailability(dayOneInstalled: { false }, flomoConfigured: { false }, notesState: { .notConnected })
        let notReadySystem = SystemSnapshot(notes: .notConnected, dayOneInstalled: false, flomoConfigured: false)

        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            // 一台干净的新装（开始卡 + 权限全未授权）
            let fresh = UserDefaults(suiteName: "zapthen.c18.fresh.\(UUID().uuidString)")!
            // 老用户、两个快捷键撞了（叫出来页标红）
            let used = UserDefaults(suiteName: "zapthen.c18.used.\(UUID().uuidString)")!
            used.set(true, forKey: BarSettings.rightPressKey)
            used.set(9, forKey: BarSettings.panelHotkeyCodeKey); used.set(Int(HotKeySpec.control | HotKeySpec.option), forKey: BarSettings.panelHotkeyModsKey)   // = ⌃⌥V，和粘贴列表撞
            used.set(true, forKey: BarSettings.clipHistoryKey)
            let pinnedStore = PinnedEntryStore(defaults: used)
            _ = pinnedStore.add(PinnedEntry(kind: .url, name: zh ? "示例工作台" : "Example dashboard", value: "https://example.com/board"))
            _ = pinnedStore.add(PinnedEntry(kind: .app, name: zh ? "备忘录" : "Notes", value: "com.apple.Notes"))
            let cfg = dir.appendingPathComponent("\(lang)-actions.json")
            let clip = ClipboardSettingsModel(store: store, vault: MemoryVault(), defaults: used)

            func root(_ page: SettingsRootView.Page, defaults: UserDefaults, perms: [PermissionItem: PermissionStatus], onboarding: Bool, advanced: Bool = false,
                      availability: ActionAvailability = .allReady, system: SystemSnapshot = SystemSnapshot(), height: CGFloat = 1000) -> SettingsRootView {
                let ai = AIAccessModel(store: store, helperPath: "/Applications/Zapthen.app/Contents/Helpers/zapthen-mcp")
                return SettingsRootView(make: { SettingsView(section: $0, defaults: defaults, login: login, update: update, hasCredential: { _ in true }, packReady: true,
                                                             packStatus: { true }, clipboard: clip, rightTapConflicts: { [] }, onboarding: onboarding, advancedOpen: advanced) },
                                        model: ActionsSettingsModel(store: ActionConfigStore(url: cfg), defaults: defaults, availability: availability),
                                        library: offlineLibrary(), ai: ai, page: page, height: height,
                                        permissions: PermissionsModel(initial: perms, system: system, autoRefresh: false), diagnostics: diagnostics)
            }
            let none: [PermissionItem: PermissionStatus] = [.accessibility: .missing, .reminders: .missing, .notes: .missing, .fullDisk: .missing]
            let some: [PermissionItem: PermissionStatus] = [.accessibility: .granted, .reminders: .granted, .notes: .missing, .fullDisk: .missing]
            let all: [PermissionItem: PermissionStatus] = [.accessibility: .granted, .reminders: .granted, .notes: .granted, .fullDisk: .granted]

            for dark in [false, true] {
                try render(root(.general, defaults: fresh, perms: none, onboarding: true, height: 1020), dark: dark, lang: lang, name: "01a-通用-开始卡+权限全未授权")
                try render(root(.general, defaults: used, perms: some, onboarding: false, height: 900), dark: dark, lang: lang, name: "01b-通用-权限部分授权")
                try render(root(.general, defaults: used, perms: all, onboarding: false, advanced: true, height: 1040), dark: dark, lang: lang, name: "01c-通用-权限全授权+高级展开")
                try render(root(.panel, defaults: used, perms: all, onboarding: false, height: 960), dark: dark, lang: lang, name: "02-叫出来-快捷键冲突标红")
                try render(root(.selection, defaults: used, perms: all, onboarding: false, availability: notReady, system: notReadySystem, height: 1500), dark: dark, lang: lang, name: "03-选中之后-动作未就绪")
                try render(root(.tools, defaults: used, perms: all, onboarding: false, height: 760), dark: dark, lang: lang, name: "04-扩展库")
                try render(root(.panel, defaults: used, perms: some, onboarding: false, height: 1080), dark: dark, lang: lang, name: "05-随手面板-旧")
                try render(root(.clipboard, defaults: used, perms: all, onboarding: false, height: 880), dark: dark, lang: lang, name: "06-剪贴板与笔记")
                try render(root(.ai, defaults: used, perms: all, onboarding: false, height: 900), dark: dark, lang: lang, name: "07-AI与翻译")
            }
        }
    }

    /// 片段编辑：缩写栏（正常 / 重复提示）
    func testRenderSnippetEditorWithAbbreviation() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-c18s-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let store = try Store(path: dir.appendingPathComponent("t-\(lang).sqlite").path)      // 每种语言一个库：缩写不能跨语言重复
            let suite = UserDefaults(suiteName: "zapthen.c18s.\(UUID().uuidString)")!
            let model = LibraryModel(store: store, vault: MemoryVault(), defaults: suite, tab: .snippets)
            for (t, b, a) in [(zh ? "今天的日期" : "Today’s date", "{date}", ";dd"), (zh ? "公司地址" : "Office address", zh ? "示例路 88 号\n示例大厦 12 层" : "88 Example Road\nExample Tower, 12F", ";addr"),
                              (zh ? "回复模板" : "Reply template", zh ? "你好，{cursor}\n\n谢谢" : "Hello, {cursor}\n\nThanks", ";hi")] {
                _ = model.service.add(title: t, body: b, isSecret: false, pinned: true, abbr: a)
            }
            model.reload()
            model.selection = [try XCTUnwrap(model.snippets.first { $0.abbr == ";hi" }).id]
            for dark in [false, true] { try render(LibraryView(model: model).frame(width: 900, height: 620), dark: dark, lang: lang, name: "08-片段编辑-缩写栏") }
            model.draft.abbr = ";dd"
            XCTAssertNotNil(model.abbrProblem)
            for dark in [false, true] { try render(LibraryView(model: model).frame(width: 900, height: 620), dark: dark, lang: lang, name: "08b-片段编辑-缩写重复提示") }
        }
    }
}
