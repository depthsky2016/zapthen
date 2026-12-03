import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit
@testable import ItemsCore

/// 设置侧栏改名（2026-10-29）：页名用名词，一眼看出里面管什么。
/// 断言页名（中 / 英）；设置 NEXTSTEP_RENDER_DIR 时离屏出「侧栏 + 每页标题区」的图（中英 × 深浅），零窗口上屏。
@MainActor
final class SidebarRenameRenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    func testPageTitles() {
        let want: [(SettingsRootView.Page, String, String)] = [
            (.general, "通用", "General"), (.selection, "选中文字", "Selected Text"), (.panel, "随手面板", "Quick Panel"),
            (.clipboard, "剪贴板与笔记", "Clipboard & Notes"), (.tools, "小工具", "Tools"), (.ai, "AI 与翻译", "AI & Translation")]
        for (lang, idx) in [("zh-Hans", 1), ("en", 2)] {
            Localizer.languageOverride = lang
            for w in want { XCTAssertEqual(w.0.title, idx == 1 ? w.1 : w.2, "\(lang) \(w.0)") }
        }
    }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-sidebar-render-\(ProcessInfo.processInfo.processIdentifier)")
    }

    private func render<V: View>(_ view: V, dark: Bool, lang: String, name: String) throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light))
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

    func testRenderSidebarAndPageTitles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-sbr-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        let login = SettingsView.LoginItemHook(isEnabled: { false }, set: { _ in true })
        let update = SettingsView.UpdateHook(autoCheck: { true }, setAutoCheck: { _ in }, lastCheck: { Date().addingTimeInterval(-3600 * 5) }, checkNow: {}, version: "0.19.0")
        let pages: [(SettingsRootView.Page, String)] = [(.general, "1-通用"), (.selection, "2-选中文字"), (.panel, "3-随手面板"),
                                                        (.clipboard, "4-剪贴板与笔记"), (.tools, "5-小工具"), (.ai, "6-AI与翻译")]
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let suite = UserDefaults(suiteName: "zapthen.sbr.\(UUID().uuidString)")!
            suite.set(true, forKey: OnboardingState.doneKey)
            let clip = ClipboardSettingsModel(store: store, vault: MemoryVault(), defaults: suite)
            for (page, name) in pages {
                let store2 = ExtensionCatalogStore(cacheURL: dir.appendingPathComponent("\(lang)-\(name).json"), fetch: { _ in throw URLError(.notConnectedToInternet) })
                let root = SettingsRootView(
                    make: { SettingsView(section: $0, defaults: suite, login: login, update: update, hasCredential: { _ in true }, packReady: true,
                                         packStatus: { true }, clipboard: clip, rightTapConflicts: { [] }, onboarding: false) },
                    model: ActionsSettingsModel(store: ActionConfigStore(url: dir.appendingPathComponent("\(lang)-actions.json")), defaults: suite),
                    library: ExtensionLibraryModel(store: store2, catalog: .builtin),
                    page: page,
                    permissions: PermissionsModel(initial: [.accessibility: .granted, .reminders: .granted, .notes: .granted, .fullDisk: .granted], autoRefresh: false))
                for dark in [false, true] { try render(root, dark: dark, lang: lang, name: name) }
            }
        }
    }
}
