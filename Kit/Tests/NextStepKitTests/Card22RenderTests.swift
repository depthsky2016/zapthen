import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 0.22.0 卡 22 离屏出图：面板结果行带附加行、「打开 X（已填…）」兜底行、端口说明行、窗口字段级出错提示、粘贴列表首行「截一张贴进来」、
/// 截图后小条、文字识别结果、设置里的截图开关，中英 × 深浅，零窗口上屏。示例数字与固定的「现在」（2026-10-29），不含真实文件夹名与数据。
/// 设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。
@MainActor
final class Card22RenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card22-render-\(ProcessInfo.processInfo.processIdentifier)")
    }

    private func render<V: View>(_ view: V, dark: Bool, lang: String, name: String) throws {
        try autoreleasepool {
            let host = NSHostingView(rootView: AnyView(view.environment(\.colorScheme, dark ? .dark : .light)))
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
            XCTAssertGreaterThan(png.count, 4_000, "\(lang)/\(name) 渲染结果过小，疑似空白")
            let dir = outDir.appendingPathComponent(lang, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try png.write(to: dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
    }

    private func ctx(_ lang: String) -> ToolContext {
        let tz = TimeZone(identifier: "Asia/Shanghai")!
        var c = Calendar(identifier: .gregorian); c.timeZone = tz
        return ToolContext(now: c.date(from: DateComponents(year: 2026, month: 10, day: 29, hour: 12))!, timeZone: tz, rates: .bundled, holidays: .bundled, language: lang)
    }

    private func panel(_ query: String, _ c: ToolContext, portLookup: @escaping (Int) -> [PortProcess] = { _ in [] }) -> PanelRootView {
        let entry = EntryModel(EntryInputs(), now: c.now)
        let home = PanelHomeModel(entry: entry, sources: PanelSearchSources(now: c.now, portLookup: portLookup, toolContext: c))
        home.query = query
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = entry; model.home = home; model.mode = .home
        return PanelRootView(model: model)
    }

    func testRenderPanelRows() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let c = ctx(lang)
            let scenarios: [(String, String, SearchKind)] = [
                ("p1-结果行带附加行", zh ? "100美元换多少人民币" : "100 usd to cny", .tool),
                ("p2-打开X已填兜底行", zh ? "房贷 8000 30年" : "mortgage 8000 30 years", .toolOpen),
                ("p3-单位附加行", zh ? "100 斤是多少 kg" : "100 lb to kg", .tool),
                ("p4-端口说明", zh ? "端口 3000" : "port 3000", .process),
                ("p5-月供反推", zh ? "月供8000能贷多少" : "payment 8000 mortgage", .tool),
                ("p6-百分号算式", "200-10%", .calc),
            ]
            for (name, q, kind) in scenarios {
                let root = panel(q, c)
                let rows = root.model.home!.results
                if name == "p5-月供反推" && !zh { continue }                       // 英文说法暂无月供反推句式，只出中文图
                XCTAssertEqual(rows.first?.kind, kind, "\(lang) \(q) → \(rows.map(\.title))")
                for dark in [false, true] { try render(root, dark: dark, lang: lang, name: name) }
            }
        }
    }

    func testRenderWindowFieldErrors() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let c = ctx(lang)
            let suite = UserDefaults(suiteName: "zapthen.c22r.\(UUID().uuidString)")!
            let ps = ToolPluginStore(defaults: suite)
            for p in ToolPlugin.daily { ps.set(p, true) }
            let model = ToolsWindowModel(store: ToolsPrefsStore(defaults: suite), calc: CalcPadModel(store: CalcPadStore(defaults: suite), initialText: ""), plugins: ToolPluginsModel(store: ps), context: { c })
            model.open(.mortgage, values: ["type": "commercial", "method": "annuity", "amount": "300", "years": "2.5", "crate": "31"])
            XCTAssertNil(model.output); XCTAssertEqual(model.issues.count, 2)
            for dark in [false, true] { try render(ToolsWindowView(model: model).frame(width: 780, height: 560), dark: dark, lang: lang, name: "w1-窗口字段出错提示") }
            model.open(.fx, values: ["amount": "100", "from": "USD", "to": "CNY"])
            for dark in [false, true] { try render(ToolsWindowView(model: model).frame(width: 780, height: 560), dark: dark, lang: lang, name: "w2-窗口结果带附加行与复制菜单") }
        }
    }

    func testRenderPasteListBarAndOCR() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let list = ClipListModel(historyEnabled: true, currentPreview: zh ? "周五下午三点评审" : "Review on Friday at 3 pm",
                                     clips: [ClipItem(id: 1, text: zh ? "会议室 B 座 12 层" : "Room 12, Building B", app: "com.apple.Safari", timestamp: Date().addingTimeInterval(-300), useCount: 0),
                                             ClipItem(id: 2, text: "https://example.com/spec", app: "com.apple.Safari", timestamp: Date().addingTimeInterval(-1200), useCount: 0)],
                                     screenshotEnabled: true)
            XCTAssertTrue(list.rows.first?.kind == .screenshot)
            let pasteModel = PanelModel(selection: "", sourceApp: nil, ranking: [])
            pasteModel.clips = list; pasteModel.mode = .clips
            let bar = BarModel(items: ScreenshotBarAction.available(ocrLoaded: true).map { BarItem(action: ActionID(rawValue: $0.rawValue), label: $0.label, symbol: $0.symbol) })
            bar.showsLabels = true
            let text = zh ? "本周五 15:00\n会议室 B 座 12 层\n请带上笔记本电脑" : "Friday 15:00\nRoom 12, Building B\nPlease bring your laptop"
            let result = ToolResultModel(title: L("识别出的文字"), symbol: "text.viewfinder", body: .text(text, detail: nil),
                                         buttons: [ToolResultModel.Button(id: "c", title: L("复制"), symbol: "doc.on.doc", primary: true) {}, ToolResultModel.Button(id: "n", title: L("记成笔记"), symbol: "note.text") {}])
            let ocrModel = PanelModel(selection: "", sourceApp: nil, ranking: [])
            ocrModel.toolResult = result; ocrModel.mode = .tool
            for dark in [false, true] {
                try render(PanelRootView(model: pasteModel), dark: dark, lang: lang, name: "c1-粘贴列表首行截一张贴进来")
                try render(BarView(model: bar), dark: dark, lang: lang, name: "c2-截图后小条")
                try render(PanelRootView(model: ocrModel), dark: dark, lang: lang, name: "c3-文字识别结果")
            }
        }
    }

    func testRenderScreenshotSettings() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-c22s-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
            let suite = UserDefaults(suiteName: "zapthen.c22s.\(UUID().uuidString)")!
            suite.set(true, forKey: BarSettings.clipHistoryKey)
            suite.set(true, forKey: BarSettings.screenshotEnabledKey)
            suite.set(0, forKey: BarSettings.screenshotHotkeyCodeKey); suite.set(Int(HotKeySpec.option | HotKeySpec.shift), forKey: BarSettings.screenshotHotkeyModsKey)
            let model = ClipboardSettingsModel(store: store, vault: MemoryVault(), defaults: suite)
            for dark in [false, true] {
                let root = SettingsRootView(make: { SettingsView(section: $0, defaults: suite, packReady: true, packStatus: { true }, clipboard: model) },
                                            model: ActionsSettingsModel(store: ActionConfigStore(url: dir.appendingPathComponent("a.json"))),
                                            library: ExtensionLibraryModel(), page: .clipboard, height: 980)
                try render(root, dark: dark, lang: lang, name: "s1-设置-截图开关")
            }
        }
    }
}
