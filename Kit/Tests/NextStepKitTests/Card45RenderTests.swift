import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 卡 45「搜索底座 + 本地文件」离屏出图：设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/<名>-<light|dark>.png`（中英 × 深浅），否则只做非空断言。
/// 示例文件名全是编出来的，路径是假的（`/Users/示例/…`），不含任何真实文件或目录名。
@MainActor
final class Card45RenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private struct Names: Sendable {
        let query: String, scoped: String
        let files: [(String, String)]        // (文件名, 所在文件夹)
        let projects: [(String, String)]
        var preview: String
    }
    private func names(_ lang: String) -> Names {
        lang == "en"
            ? Names(query: "report", scoped: "f report",
                    files: [("Quarterly Report 2026.pdf", "~/Documents/Finance"), ("Report Draft.docx", "~/Documents/Drafts"), ("report-template.xlsx", "~/Desktop"),
                            ("Annual Report", "~/Documents/Archive"), ("Site Visit Report.pages", "~/Downloads"), ("Old Report 2019.pdf", "~/Documents/Archive"), ("Report Notes.md", "~/Documents/Notes")],
                    projects: [("demo-site", "~/Code"), ("notes-app", "~/Code"), ("report-tool", "~/Code/tools")], preview: "Quarterly Report")
            : Names(query: "报告", scoped: "f 报告",
                    files: [("2026 季度报告.pdf", "~/Documents/财务"), ("报告初稿.docx", "~/Documents/草稿"), ("报告模板.xlsx", "~/Desktop"),
                            ("年度报告", "~/Documents/归档"), ("调研报告.pages", "~/Downloads"), ("2019 旧报告.pdf", "~/Documents/归档"), ("报告笔记.md", "~/Documents/笔记")],
                    projects: [("示例网站", "~/代码"), ("笔记应用", "~/代码"), ("报告工具", "~/代码/工具")], preview: "季度报告")
    }

    private nonisolated func hits(_ list: [(String, String)], folder: Bool = false, tier: Double = 90) -> [SearchHit] {
        list.enumerated().map { i, f in
            let path = "/Users/示例/" + String(f.1.dropFirst(2)) + "/" + f.0
            return SearchHit(key: path, title: f.0, detail: f.1, symbol: folder ? "folder" : "doc", iconPath: path, tier: tier - Double(i) * 2, recency: Date(timeIntervalSince1970: 1_800_000_000 - Double(i) * 86_400),
                             commandID: folder ? "search.openProject" : "search.open", payload: path, filePath: path)
        }
    }

    private struct Rig {
        let registry: SearchSourceRegistry
        let providers: PanelProviderRegistry
    }
    private func rig(_ lang: String, hang: Bool = false, authorized: Bool = true, projects: Bool = true) -> Rig {
        let d = UserDefaults(suiteName: "c45r.\(UUID().uuidString)")!
        let reg = SearchSourceRegistry(defaults: d)
        let n = names(lang)
        let files = FakeSource(id: "file", prefixes: ["f", "文件"], scopeNames: ["文件"])
        files.slowRun = hang ? FakeSource.hang : { q in ["最近", "recent"].contains(q.text) ? [] : self.hits(n.files) }
        files.titleText = L("文件")
        reg.register(files)
        if projects {
            let backend = FakeBackend()
            backend.items = n.projects.enumerated().map { i, p in
                FileIndexItem(path: "/Users/示例/" + String(p.1.dropFirst(2)) + "/" + p.0, isDirectory: true, lastUsed: Date().addingTimeInterval(-Double(i) * 86_400))
            }
            reg.register(RecentProjectSource(backend: backend, home: "/Users/示例", scopes: { ["/Users/示例"] }, isProject: { _ in true }))
        }
        let providers = PanelProviderRegistry()
        reg.install(into: providers)
        if !authorized {
            let backend = FakeBackend()
            reg.register(LocalFileSource(backend: backend, isAuthorized: { false }))
            reg.install(into: providers)
        }
        return Rig(registry: reg, providers: providers)
    }

    private func home(_ r: Rig, query: String) -> PanelHomeModel {
        var src = PanelSearchSources(now: Date(), toolContext: ToolContext(enabled: []))
        src.providers = r.providers; src.searchSources = r.registry
        let h = PanelHomeModel(entry: EntryModel(EntryInputs(), now: Date()), chips: [], sources: src)
        h.scheduler = { _, _ in }
        h.pinService = PinService(store: PinnedEntryStore(defaults: UserDefaults(suiteName: "c45rp.\(UUID().uuidString)")!))
        h.query = query
        return h
    }

    private func panel(_ h: PanelHomeModel) -> some View {
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = h.entry; model.home = h; model.mode = .home
        return PanelRootView(model: model).padding(16)
    }

    private func settle(_ h: PanelHomeModel, until: () -> Bool) async {
        let end = Date().addingTimeInterval(3)
        while Date() < end, !until() { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    private func previewImage(_ title: String) -> NSImage {
        let img = NSImage(size: NSSize(width: 320, height: 200))
        img.lockFocus()
        NSColor(calibratedWhite: 0.97, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: 320, height: 200).fill()
        NSColor(calibratedRed: 0.20, green: 0.27, blue: 0.45, alpha: 1).setFill(); NSRect(x: 24, y: 150, width: 160, height: 22).fill()
        (title as NSString).draw(at: NSPoint(x: 30, y: 152), withAttributes: [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.white])
        NSColor(calibratedWhite: 0.80, alpha: 1).setFill()
        for i in 0..<6 { NSRect(x: 24, y: 120 - CGFloat(i) * 16, width: CGFloat(260 - (i % 3) * 40), height: 8).fill() }
        img.unlockFocus()
        return img
    }

    // MARK: 打字出文件组：占位 → 回填

    func testRenderTypingFilesPlaceholderAndFilled() async throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let n = names(lang)
            let ph = home(rig(lang, hang: true), query: n.query)
            XCTAssertTrue(ph.results.contains { $0.providerKey != nil })
            for dark in [false, true] { try RenderHarness.onDesktop(panel(ph), dark: dark, lang: lang, name: "01-打字出文件组-占位（回填前）", pad: 12) }
            ph.closeSearch()
            let filled = home(rig(lang), query: n.query)
            await settle(filled) { filled.results.contains { $0.filePath != nil } }
            XCTAssertEqual(filled.results.filter { $0.filePath != nil && $0.symbol == "doc" }.count, 5 + 0 * 1)
            for dark in [false, true] { try RenderHarness.onDesktop(panel(filled), dark: dark, lang: lang, name: "02-打字出文件组-回填后（最多 5 条 + 还有 N 个）", pad: 12) }
        }
        Localizer.languageOverride = "zh-Hans"
    }

    func testRenderScopeAndExpandedActionsAndPreview() async throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let n = names(lang)
            let scoped = home(rig(lang), query: n.scoped)
            await settle(scoped) { scoped.results.filter { $0.filePath != nil }.count >= 7 }
            for dark in [false, true] { try RenderHarness.onDesktop(panel(scoped), dark: dark, lang: lang, name: "03-f 范围（只搜文件，不限 5 条）", pad: 12) }

            let exp = home(rig(lang), query: n.query)
            await settle(exp) { exp.results.contains { $0.filePath != nil } }
            let i = try XCTUnwrap(exp.results.firstIndex { $0.filePath != nil })
            exp.highlighted = i
            exp.openShelfMenu(row: i, startWithSend: false)
            for dark in [false, true] { try RenderHarness.onDesktop(panel(exp), dark: dark, lang: lang, name: "04-文件行展开动作", pad: 12) }

            let pv = home(rig(lang), query: n.query)
            await settle(pv) { pv.results.contains { $0.filePath != nil } }
            let j = try XCTUnwrap(pv.results.firstIndex { $0.filePath != nil })
            pv.highlighted = j
            pv.openShelfMenu(row: j, startWithSend: false)
            let img = previewImage(n.preview)
            pv.thumbnailLoader = { _ in img }
            XCTAssertTrue(pv.handle(HomeKey(keyCode: 49, characters: " ")))
            await settle(pv) { pv.previewImage != nil }
            XCTAssertNotNil(pv.previewImage)
            for dark in [false, true] { try RenderHarness.onDesktop(panel(pv), dark: dark, lang: lang, name: "05-空格预览", pad: 12) }
        }
        Localizer.languageOverride = "zh-Hans"
    }

    func testRenderRecentProjectsAndFirstUseAuthorization() async throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let recent = home(rig(lang), query: lang == "en" ? "recent" : "最近")
            await settle(recent) { recent.results.contains { $0.filePath != nil } }
            XCTAssertEqual(recent.results.filter { $0.filePath != nil }.count, 3)
            XCTAssertNotNil(recent.results[recent.highlighted].filePath, "打「最近」：高亮落在最近的项目上")
            for dark in [false, true] { try RenderHarness.onDesktop(panel(recent), dark: dark, lang: lang, name: "06-最近项目", pad: 12) }

            let auth = home(rig(lang, authorized: false), query: names(lang).query)
            XCTAssertTrue(auth.results.contains { $0.title == L("开启文件搜索") })
            for dark in [false, true] { try RenderHarness.onDesktop(panel(auth), dark: dark, lang: lang, name: "07-第一次用：开启文件搜索", pad: 12) }
        }
        Localizer.languageOverride = "zh-Hans"
    }

    // MARK: 设置：搜索范围

    func testRenderSettingsSearchSources() throws {
        let module = SearchModule()
        SettingsBlockRegistry.shared.registerSearchBlocks(module: module)
        try RenderHarness.eachVariant { lang, dark in
            let d = UserDefaults(suiteName: "c45rs.\(UUID().uuidString)")!
            let reg = SearchSourceRegistry(defaults: d)
            let backend = FakeBackend()
            reg.register(LocalFileSource(backend: backend)); reg.register(RecentProjectSource(backend: backend)); reg.register(MailSource(backend: backend, fullDiskGranted: { false }))
            reg.setEnabled("mail", true)
            SearchAccess.filesGranted = false
            let page = SettingsScroll(title: L("随手面板"), subtitle: L("按住右键或按快捷键叫出来。")) {
                SearchSourcesGroup(registry: reg)
            }
            .frame(width: 594, height: 560).background(ZapthenStyle.pageBackground).tint(ZapthenStyle.controlTint)
            try RenderHarness.capture(page, dark: dark, lang: lang, name: "08-设置-搜索范围")
        }
    }
}
