import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit
@testable import ItemsCore

/// 0.71.0 离屏出图：备用搜索（面板 + 设置 + 添加）、菜单栏下拉设置、剪贴板标签。示例内容全是虚构的。
@MainActor
final class Card62RenderTests: XCTestCase {
    private func dir() -> URL { let d = FileManager.default.temporaryDirectory.appendingPathComponent("z62-\(UUID().uuidString)"); try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); return d }
    private func suite() -> UserDefaults { UserDefaults(suiteName: "card62r-\(UUID().uuidString)")! }

    private func fallback(_ lang: String) -> FallbackSettingsModel {
        let m = FallbackSettingsModel(store: FallbackStore(directory: dir(), defaults: suite(), language: { lang }), track: { _, _ in })
        for id in lang == "zh-Hans" ? ["taobao", "jd", "bilibili"] : ["amazon", "youtube", "google-maps"] { let p = FallbackPresets.preset(id)!; m.add(p); m.moveToTop(id: m.items.first { $0.template == p.urlTemplate }!.id) }
        return m
    }

    func testRenderFallback() throws {
        try RenderHarness.eachVariant { lang, dark in
            let zh = lang == "zh-Hans"
            let m = fallback(lang)
            var s = PanelSearchSources(settings: [], toolContext: ToolContext(enabled: []))
            s.fallbacks = m.items.filter(\.on)
            let entry = EntryModel(EntryInputs())
            let home = PanelHomeModel(entry: entry, sources: s); home.query = zh ? "降噪耳机" : "noise cancelling headphones"
            let pm = PanelModel(selection: "", sourceApp: nil, ranking: []); pm.entry = entry; pm.home = home; pm.mode = .home
            try RenderHarness.onDesktop(PanelRootView(model: pm), dark: dark, lang: lang, name: "a1-面板-备用搜索")
            let page = VStack { FallbackSearchGroup(model: ActionsSettingsModel(store: ActionConfigStore(url: dir().appendingPathComponent("a.json")), defaults: suite()), fallback: m) }
                .padding(20).frame(width: 640).background(ZapthenStyle.pageBackground)
            try RenderHarness.capture(page, dark: dark, lang: lang, name: "a2-设置-备用搜索")
            try RenderHarness.capture(FallbackAddSheet(model: m, done: {}).background(ZapthenStyle.pageBackground), dark: dark, lang: lang, name: "a3-添加-常用网站")
            try RenderHarness.capture(FallbackAddSheet(model: m, custom: true, done: {}).background(ZapthenStyle.pageBackground), dark: dark, lang: lang, name: "a4-添加-自己填")
        }
    }

    func testRenderMenuSettings() throws {
        try RenderHarness.eachVariant { lang, dark in
            let m = MenuListModel(store: MenuListStore(directory: dir()), track: { _ in })
            m.add(MenuEntry(PinnedEntry(kind: .url, name: lang == "zh-Hans" ? "示例看板" : "Example board", value: "https://example.com/board")))
            m.add(MenuEntry(PinnedEntry(kind: .app, name: lang == "zh-Hans" ? "日历" : "Calendar", value: "com.apple.iCal")))
            let page = VStack { MenuListGroup(model: m) }.padding(20).frame(width: 640).background(ZapthenStyle.pageBackground)
            try RenderHarness.capture(page, dark: dark, lang: lang, name: "b1-设置-下拉菜单")
        }
    }

    func testRenderTags() throws {
        for lang in ["zh-Hans", "en", "de"] {
            Localizer.languageOverride = lang; defer { Localizer.languageOverride = "zh-Hans" }
            let zh = lang == "zh-Hans", now = Date()
            let s = try Store(path: dir().appendingPathComponent("t.sqlite").path); s.excludedApps = { [] }
            let texts = zh ? ["收到，我看完后今天回复你。", "https://www.example.com/products/desk", "把记下来的东西放在一个地方，找的时候一搜就到。", "示例路 88 号示例大厦 12 层", "会议纪要：下周二上午评审，准备三页材料", "swift test --filter LibraryTests"]
                : ["Got it — I’ll read it and reply today.", "https://www.example.com/products/desk", "Keep everything in one place and find it with one search.", "88 Example Road, Example Tower, 12F", "Meeting notes: review next Tuesday, three pages needed", "swift test --filter LibraryTests"]
            var ids: [String] = []
            for (i, t) in texts.enumerated() { let d = now.addingTimeInterval(-Double(i) * 1_700 - 60); try s.recordClip(text: t, app: "com.apple.Notes", at: d); ids.append(s.recordClipItem(text: t, app: "com.apple.Notes", at: d)!) }
            let m = LibraryModel(store: s, vault: MemoryVault(), defaults: suite(), now: { now }, tab: .clipboard)
            func shot(_ name: String) throws { for dark in [false, true] { try RenderHarness.capture(LibraryView(model: m), dark: dark, lang: lang, name: name, size: CGSize(width: 900, height: 560)) } }
            try shot("c1-剪贴板-还没有标签")
            for (n, c, hits) in [(zh ? "常用回复" : "Replies", ClipTagColor.green, [0, 3]), (zh ? "正在用" : "In use", .orange, [0, 1, 4]), (zh ? "有用的链接" : "Useful links", .red, [1])] {
                m.createTag(name: n, color: c, applying: false)
                try s.setClipTag(n, on: true, itemIDs: hits.map { ids[$0] })
            }
            m.createTag(name: zh ? "空的" : "Empty", applying: false)
            m.reload(); m.selection = [ids[0]]
            try shot("c2-剪贴板-有标签")
            m.tagFilter = m.tags[1].id; m.selection = [ids[1]]
            try shot("c3-剪贴板-只看一个标签")
            m.tagFilter = m.tags[3].id
            try shot("c4-标签-空")
            m.tagFilter = nil; m.selection = [ids[0], ids[1]]
            for dark in [false, true] {
                try RenderHarness.capture(TagPicker(model: m, done: {}).background(ZapthenStyle.pageBackground), dark: dark, lang: lang, name: "c5-加标签")
                try RenderHarness.capture(TagEditor(name: m.tags[0].name, color: .green, saveTitle: L("保存"), save: { _, _ in nil }).background(ZapthenStyle.pageBackground), dark: dark, lang: lang, name: "c6-改名和颜色")
            }
        }
    }
}
