import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 卡 11 离屏出图：「连同前面 N 段一起」提示、「已合成一篇」提示、链接上的「复制标题和链接」小条、
/// 设置里「复制网址时去掉跟踪参数」与「摘录格式」三选一，中英 × 深浅，零窗口上屏。图里全是示例文字。
/// 设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。
@MainActor
final class Card11RenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card11-render-\(ProcessInfo.processInfo.processIdentifier)")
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

    func testRenderNoticesAndLinkBar() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            for dark in [false, true] {
                let offer = PanelModel(selection: "", sourceApp: nil, ranking: [])
                offer.mode = .notice(L("已摘录，带上了出处"))
                offer.noticeAction = NoticeAction(label: L("连同前面 %lld 段一起", 2)) {}
                try render(PanelRootView(model: offer), dark: dark, lang: lang, name: "k1-提示-连同前面N段")
                let done = PanelModel(selection: "", sourceApp: nil, ranking: [])
                done.mode = .notice(L("已合成一篇：%lld 段 + 出处", 3))
                try render(PanelRootView(model: done), dark: dark, lang: lang, name: "k2-提示-已合成一篇")
                let bar = BarModel(items: [BarItem(action: .copy, label: L("复制标题和链接"), symbol: "link")])
                bar.showsLabels = true
                try render(BarView(model: bar), dark: dark, lang: lang, name: "k3-小条-复制标题和链接")
                let bare = BarModel(items: [BarItem(action: .copy, label: L("复制链接"), symbol: "link")])
                bare.showsLabels = true
                try render(BarView(model: bare), dark: dark, lang: lang, name: "k3b-小条-复制链接")
                let copied = PanelModel(selection: "", sourceApp: nil, ranking: [])
                copied.mode = .notice(L("已复制标题和链接"))
                try render(PanelRootView(model: copied), dark: dark, lang: lang, name: "k4-提示-已复制标题和链接")
            }
        }
    }

    func testRenderSettings() throws {
        _ = Self.installIcon
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card11-settings-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
            let suite = UserDefaults(suiteName: "zapthen.card11.\(UUID().uuidString)")!
            let clipModel = ClipboardSettingsModel(store: store, vault: MemoryVault(), defaults: suite)
            XCTAssertTrue(clipModel.linkCleanOn, "默认开")
            for dark in [false, true] {
                let root = SettingsRootView(make: { SettingsView(section: $0, defaults: suite, packReady: true, packStatus: { true }, clipboard: clipModel) },
                                            model: ActionsSettingsModel(store: ActionConfigStore(url: dir.appendingPathComponent("a.json")), defaults: suite),
                                            library: ExtensionLibraryModel(), page: .clipboard, height: 820)
                try render(root, dark: dark, lang: lang, name: "k5-设置-剪贴板页-链接清洗")
            }
            for format in ExcerptFormat.allCases {
                let fs = UserDefaults(suiteName: "zapthen.card11.f.\(UUID().uuidString)")!
                BarSettings(defaults: fs).excerptFormat = format
                let model = ActionsSettingsModel(store: ActionConfigStore(url: dir.appendingPathComponent("f-\(format.rawValue).json")), defaults: fs)
                for dark in [false, true] {
                    let root = SettingsRootView(make: { SettingsView(section: $0, defaults: fs, packReady: true, packStatus: { true }) },
                                                model: model, library: ExtensionLibraryModel(), page: .actions, height: 980)
                    try render(root, dark: dark, lang: lang, name: "k6-设置-摘录格式-\(format.rawValue)")
                }
            }
        }
    }
}
