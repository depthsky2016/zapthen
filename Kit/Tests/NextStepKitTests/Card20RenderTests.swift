import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 卡 20（0.20.0）离屏出图：面板里小工具结果行 / 「打开房贷计算器」行、「小工具」窗口各工具、设置「面板」页新列表，中英 × 深浅，零窗口上屏。
/// 全部是示例数字与固定的「现在」（2026-10-29）。设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。
@MainActor
final class Card20RenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card20-render-\(ProcessInfo.processInfo.processIdentifier)")
    }

    private func render<V: View>(_ view: V, dark: Bool, lang: String, name: String) throws {
        try autoreleasepool { try renderOnce(view, dark: dark, lang: lang, name: name) }
    }

    private func renderOnce<V: View>(_ view: V, dark: Bool, lang: String, name: String) throws {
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
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        defer { host.rootView = AnyView(EmptyView()); window.contentView = nil }          // 渲染用的视图图用完就放掉：一个进程里攒太多 SwiftUI 图会撑爆 AttributeGraph 的表
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(png.count, 4_000, "\(lang)/\(name) 渲染结果过小，疑似空白")
        let dir = outDir.appendingPathComponent(lang, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try png.write(to: dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }

    private func ctx(_ lang: String) -> ToolContext {
        let tz = TimeZone(identifier: "Asia/Shanghai")!
        var c = Calendar(identifier: .gregorian); c.timeZone = tz
        return ToolContext(now: c.date(from: DateComponents(year: 2026, month: 10, day: 29, hour: 12))!, timeZone: tz, rates: .bundled, holidays: .bundled, language: lang)
    }

    private func panel(_ query: String, _ ctx: ToolContext) -> PanelRootView {
        let entry = EntryModel(EntryInputs(), now: ctx.now)
        let home = PanelHomeModel(entry: entry, sources: PanelSearchSources(now: ctx.now, toolContext: ctx))
        home.query = query
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = entry; model.home = home; model.mode = .home
        return PanelRootView(model: model)
    }

    private func windowModel(_ ctx: ToolContext) -> ToolsWindowModel {
        let suite = UserDefaults(suiteName: "zapthen.c20.\(UUID().uuidString)")!
        let pad = CalcPadModel(store: CalcPadStore(defaults: suite), initialText: "")
        let ps = ToolPluginStore(defaults: suite)
        for p in ToolPlugin.daily { ps.set(p, true) }
        return ToolsWindowModel(store: ToolsPrefsStore(defaults: suite), calc: pad, plugins: ToolPluginsModel(store: ps), context: { ctx })
    }

    func testRenderPanelToolRows() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let c = ctx(lang)
            let queries: [(String, String)] = [
                ("p1-汇率", zh ? "100 美元" : "100 usd to cny"), ("p2-日期", zh ? "到元旦几天" : "days until jan 1"),
                ("p3-折扣", zh ? "200 打8折" : "20% off 250"), ("p4-大写", zh ? "大写 12345.67" : "rmb capital 12345.67"),
                ("p5-打开房贷计算器", zh ? "房贷" : "mortgage"),
            ]
            for (name, q) in queries {
                let root = panel(q, c)
                let rows = root.model.home!.results
                XCTAssertFalse(rows.isEmpty, "\(lang) \(q)")
                if name != "p5-打开房贷计算器" { XCTAssertEqual(rows.first?.kind, .tool, "\(lang) \(q)") } else { XCTAssertEqual(rows.first?.kind, .toolOpen, "\(lang) \(q)") }
                for dark in [false, true] { try render(root, dark: dark, lang: lang, name: name) }
            }
        }
    }

    func testRenderToolsWindow() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let c = ctx(lang)
            let scenarios: [(String, ToolID, [String: String], Bool, String?)] = [
                ("w1-汇率", .fx, ["amount": "100", "from": "USD", "to": "CNY"], false, nil),
                ("w2-房贷-含明细", .mortgage, ["type": "commercial", "method": "annuity", "amount": "300", "years": "30", "crate": "3.5"], true, nil),
                ("w3-个税-含明细", .tax, ["mode": "salary", "salary": "30000", "insMode": "amount", "insAmount": "4500", "special": "2000"], true, nil),
                ("w4-日期", .date, ["mode": "between", "from": "2026-10-29", "to": "2027-01-01"], false, nil),
                ("w5-自由计算", .calc, [:], false, "// \(zh ? "报销" : "expenses")\nprice = 128\nprice * 3\nans + 15.5\n5 km \(zh ? "转" : "to") mi\n3 GB in MB\n100 c to f"),
            ]
            for (name, tool, values, table, pad) in scenarios {
                let model = windowModel(c)
                if let pad { model.calc.text = pad }
                model.open(tool, values: tool == .calc ? nil : values)
                model.showTable = table
                if tool != .calc { XCTAssertNotNil(model.output, "\(lang) \(name)") }
                for dark in [false, true] { try render(ToolsWindowView(model: model).frame(width: 780, height: tool == .mortgage || tool == .tax ? 760 : 560), dark: dark, lang: lang, name: name) }
            }
        }
    }

    func testRenderSettingsPanelPage() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-c20-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let suite = UserDefaults(suiteName: "zapthen.c20s.\(UUID().uuidString)")!
            let model = ActionsSettingsModel(store: ActionConfigStore(url: dir.appendingPathComponent("\(lang).json")), defaults: suite)
            let perms = PermissionsModel(initial: [.fullDisk: .granted], autoRefresh: false)
            for dark in [false, true] {
                try render(PanelSettingsPage(model: model, permissions: perms, bar: BarSettings(defaults: suite), tryPanel: { _ in }, rightTapConflicts: { [] }).frame(width: 640, height: 1500).background(ZapthenStyle.pageBackground).tint(ZapthenStyle.controlTint),
                           dark: dark, lang: lang, name: "s1-设置-面板页")
            }
        }
    }

    /// 追加：扩展库里的「小工具」一节（默认全关 / 加载了几个）、「小工具」窗口空状态（一个都没加载）、开始卡里「挑几个常用的小工具」
    func testRenderPluginSectionAndEmptyWindow() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let c = ctx(lang)
            let fresh = UserDefaults(suiteName: "zapthen.c20p.\(UUID().uuidString)")!
            let off = ToolPluginsModel(store: ToolPluginStore(defaults: fresh))
            let some = UserDefaults(suiteName: "zapthen.c20p2.\(UUID().uuidString)")!
            let on = ToolPluginsModel(store: ToolPluginStore(defaults: some))
            for p in [ToolPlugin.fx, .mortgage, .tax, .json] { on.set(p, true) }
            // 空状态窗口：一个都没加载，只剩自由计算和「添加小工具…」
            let pad = CalcPadModel(store: CalcPadStore(defaults: fresh), initialText: "")
            let empty = ToolsWindowModel(store: ToolsPrefsStore(defaults: fresh), calc: pad, plugins: off, context: { c })
            XCTAssertEqual(empty.visibleOrder, [.calc])
            // 开始卡：十个日常工具胶囊，默认全不选
            let card = OnboardingCard(accessibility: .granted, right: .constant(true), clip: .constant(true), login: .constant(false), cloud: nil, plugins: off, start: {}, dismiss: {})
            for dark in [false, true] {
                try render(ToolsSettingsPage(plugins: off, tryPanel: { _ in }).padding(28).frame(width: 640).background(ZapthenStyle.pageBackground).tint(ZapthenStyle.controlTint), dark: dark, lang: lang, name: "e1-扩展-小工具一节-默认全关")
                try render(ToolsSettingsPage(plugins: on, tryPanel: { _ in }).padding(28).frame(width: 640).background(ZapthenStyle.pageBackground).tint(ZapthenStyle.controlTint), dark: dark, lang: lang, name: "e2-扩展-小工具一节-加载了几个")
                try render(ToolsWindowView(model: empty).frame(width: 780, height: 460), dark: dark, lang: lang, name: "w6-小工具窗口-空状态")
                try render(card.padding(20).frame(width: 640).background(ZapthenStyle.pageBackground).tint(ZapthenStyle.controlTint), dark: dark, lang: lang, name: "e3-开始卡-挑几个小工具")
            }
        }
    }
}
