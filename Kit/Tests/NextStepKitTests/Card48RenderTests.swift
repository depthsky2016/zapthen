import XCTest
import SwiftUI
import AppKit
import ItemsCore
@testable import NextStepKit

/// 卡 48 离屏出图：全套图标网格（4 倍 + 28pt 行）。设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/卡48/`。
@MainActor
final class Card48RenderTests: XCTestCase {
    private var ids: [String] { ZIconData.all.keys.sorted { a, b in
        let order = ["cat": 0, "tool": 1, "obj": 2]
        let pa = order[String(a.prefix(while: { $0 != "." }))] ?? 3, pb = order[String(b.prefix(while: { $0 != "." }))] ?? 3
        return pa == pb ? a < b : pa < pb } }

    func testRenderIconGrids() throws {
        for dark in [false, true] {
            let grid = LazyVGrid(columns: Array(repeating: GridItem(.fixed(96), spacing: 14), count: 9), spacing: 14) {
                ForEach(ids, id: \.self) { id in
                    VStack(spacing: 4) { ZIcon(id: id, size: 96); Text(id).font(.system(size: 9)).foregroundStyle(ZapthenStyle.text3) }
                }
            }.padding(24).frame(width: 9 * 96 + 8 * 14 + 48).background(dark ? Color(white: 0.12) : Color(white: 0.95))
            try RenderHarness.capture(grid, dark: dark, lang: "zh-Hans", name: "icons-4x", subdir: "卡48")
            let rows = VStack(alignment: .leading, spacing: 2) {
                ForEach(ids, id: \.self) { id in HStack(spacing: 10) { ZIcon(id: id, size: 28); Text(id).font(.system(size: 12)) }.frame(width: 190, alignment: .leading) }
            }.padding(16).background(dark ? Color(white: 0.12) : Color(white: 0.97))
            try RenderHarness.capture(rows, dark: dark, lang: "zh-Hans", name: "icons-28pt-rows", subdir: "卡48")
        }
    }

    // MARK: 接入后的真界面（首页最满 / 搜索结果一屏 / 设置小工具页）

    private let now = Date()

    private func sys(_ file: String, _ zh: String, _ en: String, _ lang: String) -> (AppEntry, AppChip) {
        let path = "/System/Applications/\(file).app", id = "com.apple.\(file)"
        let name = lang == "zh-Hans" ? zh : en
        return (AppEntry(path: path, bundleID: id, names: [name]), AppChip(id: id, name: name, path: path))
    }

    private func seededStore() throws -> SiteIconStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("c48-site-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let img = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { r in
            NSColor(calibratedRed: 0.10, green: 0.45, blue: 0.95, alpha: 1).setFill(); NSBezierPath(roundedRect: r, xRadius: 14, yRadius: 14).fill()
            NSColor.white.setFill(); NSBezierPath(ovalIn: r.insetBy(dx: 18, dy: 18)).fill(); return true
        }
        let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
        try rep.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent("example.com.img"))
        let s = SiteIconStore(dir: dir); return s
    }

    private func fullestHome(lang: String) -> PanelHomeModel {
        let zh = lang == "zh-Hans"
        let cat = [sys("Notes", "备忘录", "Notes", lang), sys("Calendar", "日历", "Calendar", lang), sys("Mail", "邮件", "Mail", lang)]
        var inputs = EntryInputs(pinned: [])
        inputs.clipboard = .init(text: zh ? "下周三下午三点的产品评审会" : "Product review next Wednesday at 3 pm", changedAt: now.addingTimeInterval(-120))
        inputs.clipActions = [.translate, .ask, .flomo, .copy]
        inputs.page = EntryPage(target: .web(url: "https://example.com/post", title: zh ? "示例文章：如何写好周报" : "Example article: writing a weekly report"), source: .current, app: "com.apple.Safari")
        inputs.installedBrowsers = BrowserCatalog.all
        var water = HealthHomeLine(text: zh ? "今天 1 / 8 杯 · 下一次 15:15" : "Today 1 / 8 cups · next at 15:15", paused: false, hasWater: true)
        water.glyph = "drop.fill"
        inputs.healthLine = water
        inputs.recentNotes = [ItemRecord(id: "n1", kind: .note, text: zh ? "想在这里做一个测试集的工具" : "An idea for a small test-set tool", created: now.addingTimeInterval(-82_000))]
        let entry = EntryModel(inputs, now: now)
        return PanelHomeModel(entry: entry, chips: cat.map(\.1), sources: PanelSearchSources(apps: cat.map(\.0), entryRows: entry.rows, now: now))
    }

    private func panel(_ h: PanelHomeModel) -> some View {
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = h.entry; model.home = h; model.mode = .home
        return PanelRootView(model: model)
    }

    private func searchHome(_ query: String) -> PanelHomeModel {
        let src = PanelSearchSources(now: now, toolContext: ToolContext(enabled: Set(ToolPlugin.allCases)))
        let home = PanelHomeModel(entry: EntryModel(EntryInputs(), now: now), chips: [], sources: src)
        home.scheduler = { _, _ in }
        home.pinService = PinService(store: PinnedEntryStore(defaults: UserDefaults(suiteName: "c48.\(UUID().uuidString)")!))
        home.query = query
        return home
    }

    func testRenderIntegratedScreens() throws {
        let old = SiteIconStore.shared
        SiteIconStore.shared = try seededStore()
        defer { SiteIconStore.shared = old }
        try RenderHarness.eachVariant { lang, dark in
            try RenderHarness.onDesktop(panel(fullestHome(lang: lang)), dark: dark, lang: lang, name: "a1-首页最满", pad: 24, subdir: "卡48")
            for (q, tag) in [("100 usd", "a2-搜索-汇率"), ("打开", "a3-搜索-打开小工具")] {
                try RenderHarness.onDesktop(panel(searchHome(q)), dark: dark, lang: lang, name: tag, pad: 24, subdir: "卡48")
            }
            let uses: [ToolPlugin: Int] = [.fx: 12, .date: 3, .unit: 1, .timer: 5, .json: 2, .qr: 1, .ocr: 4, .percent: 2]
            let suite = UserDefaults(suiteName: "zapthen.c48.\(UUID().uuidString)")!
            let model = ToolPluginsModel(store: ToolPluginStore(defaults: suite))
            for p in [ToolPlugin.fx, .date, .unit, .timer, .json, .qr, .ocr, .percent, .mortgage, .tax, .uuid] { model.set(p, true) }
            let page = ToolsSettingsPage(plugins: model, tryPanel: { _ in }, uses: uses, misses: [.network: 3])
                .frame(width: 594, height: 900).background(ZapthenStyle.pageBackground).tint(ZapthenStyle.controlTint)
            try RenderHarness.capture(page, dark: dark, lang: lang, name: "a4-设置-小工具页", subdir: "卡48")
        }
    }
}
