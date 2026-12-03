import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 卡 12（0.13.0）离屏出图：随手面板不打字三态（四层齐全 / 只有常用 App 一排 / 全空）、打字后五态（App 命中 / 系统设置命中 / 算式 / 剪贴板命中 / 兜底三条）、
/// 设置页触摸板说明，中英 × 深浅，零窗口上屏。图里全是系统自带 App 的名字和示例文字。
/// 设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。
@MainActor
final class PanelHomeRenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-home-render-\(ProcessInfo.processInfo.processIdentifier)")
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
    /// 系统自带 App：真实路径出真实图标，名字写死（不依赖本机语言）
    private func sys(_ file: String, _ zh: String, _ en: String, _ lang: String) -> (AppEntry, AppChip) {
        let path = "/System/Applications/\(file).app"
        let name = lang == "zh-Hans" ? zh : en
        let id = "com.apple.\(file)"
        return (AppEntry(path: path, bundleID: id, names: lang == "zh-Hans" ? [zh, en] : [en, zh]), AppChip(id: id, name: name, path: path))
    }

    private func catalog(_ lang: String) -> [(AppEntry, AppChip)] {
        [sys("Notes", "备忘录", "Notes", lang), sys("Calendar", "日历", "Calendar", lang), sys("Reminders", "提醒事项", "Reminders", lang),
         sys("Mail", "邮件", "Mail", lang), sys("Messages", "信息", "Messages", lang), sys("Maps", "地图", "Maps", lang),
         sys("Music", "音乐", "Music", lang), sys("Photos", "照片", "Photos", lang)]
    }

    private func homeModel(lang: String, chips: Int, withEntry: Bool, query: String = "", clips: [ClipItem] = []) -> PanelHomeModel {
        let zh = lang == "zh-Hans"
        let cat = catalog(lang)
        var inputs = EntryInputs()
        if withEntry {
            inputs = EntryInputs(
                clipboard: .init(text: zh ? "下周三下午三点和示例公司的产品评审会" : "Product review with Example Co. next Wednesday at 3 pm", changedAt: now.addingTimeInterval(-40)),
                clipActions: [.translate, .ask, .flomo, .copy, .google],
                page: EntryPage(target: .web(url: "https://example.com/articles/42", title: zh ? "示例文章：如何写好一份周报" : "Example article: writing a good weekly report"), source: .current, app: "com.apple.Safari"),
                installedBrowsers: BrowserCatalog.all,
                pinned: [PinnedEntry(kind: .url, name: zh ? "示例看板" : "Example board", value: "https://example.com/board"),
                         PinnedEntry(kind: .shortcut, name: zh ? "整理桌面" : "Tidy desktop", value: "Tidy desktop")])
        }
        let entry = EntryModel(inputs, now: now)
        let sources = PanelSearchSources(apps: cat.map(\.0), appBonus: ["com.apple.Notes": 5], entryRows: entry.rows, clips: clips, now: now)
        let home = PanelHomeModel(entry: entry, chips: Array(cat.map(\.1).prefix(chips)), sources: sources)
        home.query = query
        return home
    }

    private func panel(_ home: PanelHomeModel) -> some View {
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = home.entry
        model.home = home
        model.mode = .home
        return PanelRootView(model: model)
    }

    func testRenderHomePanels() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let clips = [ClipItem(id: 1, text: zh ? "示例周报：本周完成三件事" : "Sample weekly report: three things done this week", app: "com.apple.Notes", timestamp: now.addingTimeInterval(-600), useCount: 0),
                         ClipItem(id: 2, text: zh ? "周报模板（示例）" : "Weekly report template (sample)", app: "com.apple.TextEdit", timestamp: now.addingTimeInterval(-7200), useCount: 0)]
            let scenarios: [(String, PanelHomeModel)] = [
                ("h1-不打字-四层齐全", homeModel(lang: lang, chips: 8, withEntry: true)),
                ("h2-不打字-只有常用App一排", homeModel(lang: lang, chips: 8, withEntry: false)),
                ("h3-不打字-全空", homeModel(lang: lang, chips: 0, withEntry: false)),
                ("t1-打字-App命中", homeModel(lang: lang, chips: 8, withEntry: true, query: zh ? "bwl" : "notes")),
                ("t2-打字-系统设置命中", homeModel(lang: lang, chips: 8, withEntry: true, query: zh ? "蓝牙" : "bluetooth")),
                ("t3-打字-算式", homeModel(lang: lang, chips: 8, withEntry: true, query: "12*3+4")),
                ("t4-打字-剪贴板命中", homeModel(lang: lang, chips: 8, withEntry: true, query: zh ? "周报" : "report", clips: clips)),
                ("t5-打字-兜底三条", homeModel(lang: lang, chips: 8, withEntry: true, query: "zzzz")),
            ]
            for dark in [false, true] {
                for (name, home) in scenarios { try render(panel(home), dark: dark, lang: lang, name: name) }
            }
            // 结果的基本断言：每个打字场景的高亮行类别符合预期
            let kinds = scenarios.dropFirst(3).map { $0.1.results.isEmpty ? "-" : $0.1.results[$0.1.highlighted].kind.rawValue }
            XCTAssertEqual(kinds, ["app", "settings", "calc", "clip", "fallback"], lang)
        }
    }

    func testRenderSettingsTrackpadNote() throws {
        _ = Self.installIcon
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let cfg = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-home-cfg-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: cfg) }
            let suite = UserDefaults(suiteName: "zapthen.home.\(UUID().uuidString)")!
            BarSettings(defaults: suite).rightPressEnabled = true
            let model = ActionsSettingsModel(store: ActionConfigStore(url: cfg.appendingPathComponent("a.json")), defaults: suite)
            for dark in [false, true] {
                let root = SettingsRootView(make: { SettingsView(section: $0, defaults: suite, packReady: true, packStatus: { true }) },
                                            model: model, library: ExtensionLibraryModel(), page: .general, height: 760)
                try render(root, dark: dark, lang: lang, name: "s1-设置-通用-触摸板说明")
            }
        }
    }
}
