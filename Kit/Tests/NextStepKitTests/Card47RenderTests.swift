import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit
import ItemsCore

/// 卡 47 离屏出图：首页「最满 / 只有最近 / 含密钥行」× 中英 × 深浅，两种说明行方案各一套并量面板高度；设置小工具页顶部能力地图 + 列表。
/// 设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`。图里只有系统自带 App 和假数据（sk-test…），没有真实目录。
@MainActor
final class Card47RenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans"; HomeLinesView.defaultDetailStyle = .allLines }
    private let now = Date()

    private func sys(_ file: String, _ zh: String, _ en: String, _ lang: String) -> (AppEntry, AppChip) {
        let path = "/System/Applications/\(file).app", id = "com.apple.\(file)"
        let name = lang == "zh-Hans" ? zh : en
        return (AppEntry(path: path, bundleID: id, names: [name]), AppChip(id: id, name: name, path: path))
    }

    private enum Scenario { case fullest, recentOnly, secret }

    private func home(_ s: Scenario, lang: String) -> PanelHomeModel {
        let zh = lang == "zh-Hans"
        let cat = [sys("Notes", "备忘录", "Notes", lang), sys("Calendar", "日历", "Calendar", lang), sys("Reminders", "提醒事项", "Reminders", lang),
                   sys("Mail", "邮件", "Mail", lang), sys("Maps", "地图", "Maps", lang), sys("Music", "音乐", "Music", lang)]
        var inputs = EntryInputs(pinned: [])
        func note(_ i: Int, _ text: String, ago: Double) -> ItemRecord { ItemRecord(id: "n\(i)", kind: .note, text: text, created: now.addingTimeInterval(-ago)) }
        func sc(_ i: Int, _ title: String, _ answer: String) -> ToolShortcut { ToolShortcut(id: "s\(i)", tool: .mortgage, values: ["a": "\(i)"], title: title, answer: answer, plain: answer, isFavorite: false) }
        var water = HealthHomeLine(text: zh ? "今天 1 / 8 杯 · 下一次 15:15" : "Today 1 / 8 cups · next at 15:15", paused: false, hasWater: true)
        water.glyph = "drop.fill"
        switch s {
        case .fullest:
            inputs.clipboard = .init(text: zh ? "下周三下午三点的产品评审会" : "Product review next Wednesday at 3 pm", changedAt: now.addingTimeInterval(-120))
            inputs.clipActions = [.translate, .ask, .flomo, .copy]
            inputs.page = EntryPage(target: .web(url: "https://example.com/post", title: zh ? "示例文章：如何写好周报" : "Example article: writing a weekly report"), source: .current, app: "com.apple.Safari")
            inputs.installedBrowsers = BrowserCatalog.all
            inputs.healthLine = water
            inputs.recentNotes = [note(1, zh ? "想在这里做一个测试集的工具" : "An idea for a small test-set tool", ago: 82_000)]
        case .recentOnly:
            inputs.healthLine = water
            inputs.recentNotes = [note(1, zh ? "想在这里做一个测试集的工具" : "An idea for a small test-set tool", ago: 82_000),
                                  note(2, zh ? "今天这个天气怎么样" : "How is the weather today", ago: 172_000)]
            inputs.toolRecents = [sc(1, zh ? "房贷 300 万 30 年" : "Mortgage 3M 30 years", "14,200")]
        case .secret:
            inputs.healthLine = water
            inputs.recentNotes = [note(1, zh ? "想在这里做一个测试集的工具" : "An idea for a small test-set tool", ago: 82_000),
                                  note(2, "sk-test5de0aa11bb22cc33dd44ee55ff66227a", ago: 90_000),
                                  note(3, zh ? "今天这个天气怎么样" : "How is the weather today", ago: 172_000)]
        }
        let entry = EntryModel(inputs, now: now)
        let sources = PanelSearchSources(apps: cat.map(\.0), entryRows: entry.rows, now: now)
        return PanelHomeModel(entry: entry, chips: cat.map(\.1), sources: sources)
    }

    private func panel(_ h: PanelHomeModel) -> some View {
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = h.entry; model.home = h; model.mode = .home
        return PanelRootView(model: model)
    }

    private func fitHeight<V: View>(_ v: V) -> CGFloat {
        let host = NSHostingView(rootView: v.environment(\.colorScheme, .light))
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    private func shot<V: View>(_ v: V, dark: Bool, lang: String, name: String) throws {
        try RenderHarness.onDesktop(v, dark: dark, lang: lang, name: name, pad: 24, subdir: "卡47")
    }

    func testRenderHomeScenariosBothStyles() throws {
        var report: [String] = []
        for (style, tag) in [(HomeDetailStyle.highlightedOnly, "B"), (.allLines, "A")] {
            HomeLinesView.defaultDetailStyle = style
            try RenderHarness.eachVariant { lang, dark in
                for (sc, name) in [(Scenario.fullest, "h1-最满"), (.recentOnly, "h2-只有最近"), (.secret, "h3-含密钥行")] {
                    try shot(panel(home(sc, lang: lang)), dark: dark, lang: lang, name: "\(name)-\(tag)")
                }
            }
            Localizer.languageOverride = "zh-Hans"
            for (sc, name) in [(Scenario.fullest, "最满"), (.recentOnly, "只有最近"), (.secret, "含密钥行")] {
                let h = home(sc, lang: "zh-Hans")
                let height = fitHeight(panel(h))
                report.append("\(tag) \(name) lines=\(h.entry.lines.count) height=\(Int(height))")
            }
        }
        // 基准 = 现版本（行都是 40pt）：方案 A 的高度减去每行多出的 6pt
        HomeLinesView.defaultDetailStyle = .allLines
        let aFull = fitHeight(panel(home(.fullest, lang: "zh-Hans"))), n = Double(home(.fullest, lang: "zh-Hans").entry.lines.count)
        HomeLinesView.defaultDetailStyle = .highlightedOnly
        defer { HomeLinesView.defaultDetailStyle = .allLines }
        let bFull = fitHeight(panel(home(.fullest, lang: "zh-Hans")))
        let base = aFull - CGFloat(n) * (ZRow.panelWithDetail - ZRow.panel)
        report.append(String(format: "基准(40pt 行) 最满=%.0f  方案A=%.0f (%.1f%%)  方案B=%.0f (%.1f%%)", base, aFull, aFull / base * 100, bFull, bFull / base * 100))
        let dir = RenderHarness.outDir.appendingPathComponent("卡47-高度.txt")
        try? FileManager.default.createDirectory(at: dir.deletingLastPathComponent(), withIntermediateDirectories: true)
        try report.joined(separator: "\n").write(to: dir, atomically: true, encoding: .utf8)
        print("CARD47-HEIGHT\n" + report.joined(separator: "\n"))
        XCTAssertLessThanOrEqual(bFull / base, 1.15, "方案 B 不超过现高 115%")
    }

    func testRenderToolsSettings() throws {
        let uses: [ToolPlugin: Int] = [.fx: 12, .date: 3, .unit: 1, .timer: 5, .json: 2, .qr: 1, .ocr: 4, .percent: 2]
        let misses: [ToolPlugin: Int] = [.network: 3, .hash: 1]
        try RenderHarness.eachVariant { lang, dark in
            let suite = UserDefaults(suiteName: "zapthen.c47.\(UUID().uuidString)")!
            let model = ToolPluginsModel(store: ToolPluginStore(defaults: suite))
            for p in [ToolPlugin.fx, .date, .unit, .timer, .json, .qr, .ocr, .percent, .mortgage, .tax, .uuid] { model.set(p, true) }
            let page = ToolsSettingsPage(plugins: model, tryPanel: { _ in }, uses: uses, misses: misses)
                .frame(width: 594, height: 900).background(ZapthenStyle.pageBackground).tint(ZapthenStyle.controlTint)
            try RenderHarness.capture(page, dark: dark, lang: lang, name: "s1-设置-小工具页顶部", subdir: "卡47")
            let calc = ToolsSettingsPage(plugins: model, tryPanel: { _ in }, filter: ToolFilter(category: .calc), uses: uses, misses: misses)
                .frame(width: 594, height: 560).background(ZapthenStyle.pageBackground).tint(ZapthenStyle.controlTint)
            try RenderHarness.capture(calc, dark: dark, lang: lang, name: "s2-设置-小工具页-计算类列表", subdir: "卡47")
            let line = ToolReachLine(reach: ToolReach.build(enabled: [.fx], uses: uses, misses: [:])).padding(20).frame(width: 594).background(ZapthenStyle.pageBackground)
            try RenderHarness.capture(line, dark: dark, lang: lang, name: "s3-设置-通用页入口行", subdir: "卡47")
        }
    }
}
