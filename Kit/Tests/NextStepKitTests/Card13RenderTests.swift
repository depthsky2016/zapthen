import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 卡 13（0.14.0）离屏出图：快捷键唤起的随手面板（无选中 / 有选中文字两态）、设置里「用快捷键打开面板」一行（正常 / 登记失败提示两态），中英 × 深浅，零窗口上屏。
/// 设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。示例文字与系统自带 App。
@MainActor
final class Card13RenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans"; PanelHotkeyStatus.shared.result = .off }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card13-render-\(ProcessInfo.processInfo.processIdentifier)")
    }

    private func render<V: View>(_ view: V, dark: Bool, lang: String, name: String) throws {
        let backdrop = dark ? Color(red: 0.11, green: 0.12, blue: 0.14) : Color(red: 0.93, green: 0.94, blue: 0.95)
        let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light).padding(10).background(backdrop))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)   // 不 orderFront
        window.appearance = host.appearance
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(png.count, 2_500, "\(lang)/\(name) 渲染结果过小，疑似空白")
        let dir = outDir.appendingPathComponent(lang, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try png.write(to: dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }

    private static let installIcon: Void = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("App/Assets.xcassets/AppIcon.appiconset/icon_256x256@2x.png")
        if let img = NSImage(contentsOf: url) { img.setName("AppIcon") }
    }()

    private let now = Date()

    private func sys(_ file: String, _ zh: String, _ en: String, _ lang: String) -> (AppEntry, AppChip) {
        let path = "/System/Applications/\(file).app"
        let id = "com.apple.\(file)"
        return (AppEntry(path: path, bundleID: id, names: lang == "zh-Hans" ? [zh, en] : [en, zh]), AppChip(id: id, name: lang == "zh-Hans" ? zh : en, path: path))
    }

    private func home(lang: String, selection: Bool) -> PanelHomeModel {
        let zh = lang == "zh-Hans"
        let cat = [sys("Notes", "备忘录", "Notes", lang), sys("Calendar", "日历", "Calendar", lang), sys("Reminders", "提醒事项", "Reminders", lang),
                   sys("Mail", "邮件", "Mail", lang), sys("Maps", "地图", "Maps", lang), sys("Music", "音乐", "Music", lang)]
        let inputs = EntryInputs(
            clipboard: .init(text: zh ? "周五下午的产品评审会（示例）" : "Product review on Friday afternoon (sample)", changedAt: now.addingTimeInterval(-40)),
            clipActions: [.copy, .ask],
            selection: selection ? (zh ? "下周三下午三点和示例公司的产品评审会" : "Product review with Example Co. next Wednesday at 3 pm") : nil,
            selectionActions: selection ? [.translate, .ask, .flomo, .copy, .google] : [],
            page: EntryPage(target: .web(url: "https://example.com/articles/42", title: zh ? "示例文章：如何写好一份周报" : "Example article: writing a good weekly report"), source: .current, app: "com.apple.Safari"),
            installedBrowsers: BrowserCatalog.all,
            pinned: [PinnedEntry(kind: .url, name: zh ? "示例看板" : "Example board", value: "https://example.com/board")])
        let entry = EntryModel(inputs, now: now)
        return PanelHomeModel(entry: entry, chips: cat.map(\.1), sources: PanelSearchSources(apps: cat.map(\.0), entryRows: entry.rows, now: now))
    }

    private func panel(_ home: PanelHomeModel) -> some View {
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = home.entry
        model.home = home
        model.mode = .home
        return PanelRootView(model: model)
    }

    func testRenderHotkeyPanels() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            for dark in [false, true] {
                try render(panel(home(lang: lang, selection: false)), dark: dark, lang: lang, name: "k1-快捷键唤起-无选中")
                try render(panel(home(lang: lang, selection: true)), dark: dark, lang: lang, name: "k2-快捷键唤起-有选中文字")
            }
        }
    }

    func testRenderSettingsHotkeyRow() throws {
        _ = Self.installIcon
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let cfg = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card13-cfg-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: cfg) }
            let suite = UserDefaults(suiteName: "zapthen.card13.\(UUID().uuidString)")!
            let model = ActionsSettingsModel(store: ActionConfigStore(url: cfg.appendingPathComponent("a.json")), defaults: suite)
            for (name, result) in [("k3-设置-快捷键-正常", PanelHotkey.Registration.registered), ("k4-设置-快捷键-未生效提示", .failed)] {
                PanelHotkeyStatus.shared.result = result
                for dark in [false, true] {
                    let root = SettingsRootView(make: { SettingsView(section: $0, defaults: suite, packReady: true, packStatus: { true }) },
                                                model: model, library: ExtensionLibraryModel(), page: .general, height: 820)
                    try render(root, dark: dark, lang: lang, name: name)
                }
            }
        }
    }
}
