import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 卡 10 离屏出图：小条里的「摘录」、「已摘录」提示、设置里的「摘录格式」，中英 × 深浅，零窗口上屏。图里全是示例文字。
/// 设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。
@MainActor
final class ExcerptRenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-excerpt-render-\(ProcessInfo.processInfo.processIdentifier)")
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

    func testRenderExcerptBarAndNotices() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            // 浏览器里选一段话：默认配置排出来的小条（4 格，摘录紧挨在复制前）
            let ranking = Ranker.rank(profile: ContentClassifier.classify("这是一句比较长的中文句子，来自网页上的一段话。"),
                                      app: "com.apple.Safari", hasSourceURL: true).map(\.action)
            let order = Ranker.barOrder(ranking, count: 4, smartRanking: true, excerptVisible: true)
            XCTAssertTrue(order.prefix(4).contains(.excerpt))
            let icons = BarModel(ranking: order, count: 4)
            let labeled = BarModel(ranking: order, count: 4)
            labeled.showsLabels = true
            for dark in [false, true] {
                try render(BarView(model: icons), dark: dark, lang: lang, name: "e1-小条-网页选中")
                try render(BarView(model: labeled), dark: dark, lang: lang, name: "e1b-小条-带文字标签")
                let ok = PanelModel(selection: "", sourceApp: nil, ranking: [])
                ok.mode = .notice(L("已摘录，带上了出处"))
                try render(PanelRootView(model: ok), dark: dark, lang: lang, name: "e2-提示-已摘录")
                let none = PanelModel(selection: "", sourceApp: nil, ranking: [])
                none.mode = .notice(L("已复制（没找到出处）"))
                try render(PanelRootView(model: none), dark: dark, lang: lang, name: "e2b-提示-没找到出处")
            }
        }
    }

    func testRenderExcerptFormatSetting() throws {
        _ = Self.installIcon
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let cfg = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-excerpt-cfg-\(UUID().uuidString)")
            for format in [ExcerptFormat.quote, .markdown] {
                let suite = UserDefaults(suiteName: "zapthen.excerpt.\(UUID().uuidString)")!
                BarSettings(defaults: suite).excerptFormat = format
                let model = ActionsSettingsModel(store: ActionConfigStore(url: cfg.appendingPathComponent("a-\(format.rawValue).json")), defaults: suite)
                for dark in [false, true] {
                    let root = SettingsRootView(make: { SettingsView(section: $0, defaults: suite, packReady: true, packStatus: { true }) },
                                                model: model, library: ExtensionLibraryModel(), page: .actions, height: 980)
                    try render(root, dark: dark, lang: lang, name: "e3-设置-摘录格式-\(format.rawValue)")
                }
            }
        }
    }
}
