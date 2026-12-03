import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 卡 51 离屏出图：首页（网格里有「搜文件」）、文件范围里搜「报告」（只有一个胶囊）、普通搜索「报告」（搜索框里没有按钮）。
/// 进程内渲染，零窗口上屏。设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/卡51/<语言>/`。文件名与路径全是编出来的示例，不含真实目录名。
@MainActor
final class Card51RenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private func items(_ lang: String) -> [(String, String)] {
        lang == "en"
            ? [("Quarterly Report 2026.pdf", "Finance"), ("Report Draft.docx", "Drafts"), ("report-template.xlsx", "Templates"), ("Annual Report.pdf", "Archive"), ("Site Visit Report.pages", "Visits")]
            : [("2026 季度报告.pdf", "财务"), ("报告初稿.docx", "草稿"), ("报告模板.xlsx", "模板"), ("年度报告.pdf", "归档"), ("调研报告.pages", "调研")]
    }

    private func home(_ lang: String, query: String, pinned: Bool = false) -> PanelHomeModel {
        let backend = FakeBackend()
        backend.items = items(lang).enumerated().map { i, f in
            FileIndexItem(path: "/Users/示例/\(f.1)/\(f.0)", lastUsed: Date().addingTimeInterval(-Double(i) * 86_400))
        }
        let reg = SearchSourceRegistry(defaults: UserDefaults(suiteName: "c51r.\(UUID().uuidString)")!)
        reg.register(LocalFileSource(backend: backend, isAuthorized: { true }, scopes: { ["/Users/示例"] }))
        let providers = PanelProviderRegistry()
        reg.install(into: providers)
        var src = PanelSearchSources(now: Date(), toolContext: ToolContext(enabled: []))
        src.providers = providers; src.searchSources = reg
        let h = PanelHomeModel(entry: EntryModel(EntryInputs(), now: Date()), chips: [], sources: src)
        h.scheduler = { _, _ in }
        h.pinService = PinService(store: PinnedEntryStore(defaults: UserDefaults(suiteName: "c51rp.\(UUID().uuidString)")!))
        if pinned {
            let zh = lang != "en"
            h.setPinned([
                PinnedEntry(kind: .app, name: zh ? "备忘录" : "Notes", value: "com.apple.Notes"),
                PinnedEntry(kind: .app, name: zh ? "日历" : "Calendar", value: "com.apple.iCal"),
                PinnedEntry(kind: .app, name: zh ? "提醒事项" : "Reminders", value: "com.apple.reminders"),
                PinnedEntry(kind: .feature, name: zh ? "小浏览器" : "Mini Browser", value: WebPanelModule.miniCommandID),
                PinnedEntry(kind: .feature, name: zh ? "搜文件" : "Search Files", value: SearchModule.scopeCommandID),
            ])
        }
        h.query = query
        return h
    }

    private func panel(_ h: PanelHomeModel) -> some View {
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = h.entry; model.home = h; model.mode = .home
        return PanelRootView(model: model).padding(16)
    }

    private func settle(_ until: () -> Bool) async {
        let end = Date().addingTimeInterval(3)
        while Date() < end, !until() { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    func testRenderHomeScopedAndPlain() async throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let q = lang == "en" ? "report" : "报告"

            let h = home(lang, query: "", pinned: true)
            XCTAssertTrue(h.grid.contains { $0.name == (lang == "en" ? "Search Files" : "搜文件") }, "首页网格里有「搜文件」")
            XCTAssertNil(h.scopeCapsuleTitle)
            for dark in [false, true] { try RenderHarness.onDesktop(panel(h), dark: dark, lang: lang, name: "a1-首页（网格里有搜文件）", pad: 12, subdir: "卡51") }

            let s = home(lang, query: "f " + q, pinned: true)
            await settle { s.results.contains { $0.filePath != nil } }
            XCTAssertEqual(s.scopeCapsuleTitle, L("文件"))
            for dark in [false, true] { try RenderHarness.onDesktop(panel(s), dark: dark, lang: lang, name: "a2-文件范围里搜报告（只有一个胶囊）", pad: 12, subdir: "卡51") }

            let p = home(lang, query: q, pinned: true)
            await settle { p.results.contains { $0.command == .providerAction(id: SearchScopeCommand.id, payload: "f " + q) } }
            XCTAssertNil(p.scopeCapsuleTitle, "普通搜索框里没有任何按钮")
            for dark in [false, true] { try RenderHarness.onDesktop(panel(p), dark: dark, lang: lang, name: "a3-普通搜索报告（框里无按钮）", pad: 12, subdir: "卡51") }
        }
    }
}
