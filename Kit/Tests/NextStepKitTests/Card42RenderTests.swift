import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 卡 42「每日一点」离屏出图：设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/<名>-<light|dark>.png`（中英 × 深浅），否则只做非空断言。
/// 内容全是内容包里的单词和公版诗词，没有任何真实文件夹名。
@MainActor
final class Card42RenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private func home(placeholder: String?, query: String = "", rig: Card42Tests.Rig? = nil) -> PanelHomeModel {
        var src = PanelSearchSources(now: Date(), toolContext: ToolContext(enabled: [.spark]))
        if let rig { src.providers = rig.registry }
        let h = PanelHomeModel(entry: EntryModel(EntryInputs(), now: Date()), chips: [], sources: src)
        h.scheduler = { _, _ in }
        h.pinService = PinService(store: PinnedEntryStore(defaults: UserDefaults(suiteName: "c42r.\(UUID().uuidString)")!))
        h.dailyPlaceholder = placeholder
        if !query.isEmpty { h.query = query }
        return h
    }

    private func panel(_ h: PanelHomeModel) -> some View {
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = h.entry; model.home = h; model.mode = .home
        return PanelRootView(model: model).padding(16)
    }

    private func rig(lang: String, poems: Bool = false) -> Card42Tests.Rig {
        let r = Card42Tests.Rig(language: lang)
        r.settings.setOn(.poems, poems)
        return r
    }

    private func entryPlaceholder(_ id: String, in source: DailySourceID) throws -> String {
        let e = try XCTUnwrap(DailyPack.bundled(source)?.entries.first { $0.id == id || $0.primary.hasPrefix(id) })
        return DailyFit.placeholder(e.placeholderLine)
    }

    // MARK: 占位符：单词 / 诗词

    func testRenderPlaceholders() throws {
        try RenderHarness.eachVariant { lang, dark in
            let word = try entryPlaceholder("w-serendipity", in: .words)
            let poem = try entryPlaceholder("春眠不觉晓", in: .poems)
            try RenderHarness.onDesktop(panel(home(placeholder: word)), dark: dark, lang: lang, name: "01-占位符-单词", pad: 12)
            try RenderHarness.onDesktop(panel(home(placeholder: poem)), dark: dark, lang: lang, name: "02-占位符-诗词", pad: 12)
            try RenderHarness.onDesktop(panel(home(placeholder: nil)), dark: dark, lang: lang, name: "03-占位符-插件没加载（不变）", pad: 12)
            try RenderHarness.onDesktop(panel(home(placeholder: word, query: "se")), dark: dark, lang: lang, name: "04-占位符-一打字就让开", pad: 12)
        }
    }

    // MARK: 八种界面语言：最长文案不溢出

    /// 一行搜索框（和面板里同一个 SearchField），每行一种语言
    private struct Row: View {
        let label: String
        let model: PanelHomeModel
        var body: some View {
            HStack(spacing: 12) {
                Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).frame(width: 64, alignment: .trailing)
                HStack(spacing: ZSpace.s3) {
                    Image(systemName: "magnifyingglass").font(.system(size: ZSize.query)).foregroundStyle(ZapthenStyle.text2)
                    SearchField(model: model).frame(height: 30)
                }
                .padding(.horizontal, ZSpace.s5).frame(width: PanelMetrics.homeWidth, height: ZRow.search)
                .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
            }
        }
    }

    /// 内容包里最长的单词行和诗词行（按宽度）
    private func longest() throws -> (word: String, poem: String) {
        let font = NSFont.systemFont(ofSize: PanelMetrics.searchFontSize)
        let w = try XCTUnwrap(DailyPack.bundled(.words)?.entries.map(\.placeholderLine).max { DailyFit.width($0, font: font) < DailyFit.width($1, font: font) })
        let p = try XCTUnwrap(DailyPack.bundled(.poems)?.entries.map(\.placeholderLine).max { DailyFit.width($0, font: font) < DailyFit.width($1, font: font) })
        return (w, p)
    }

    func testPlaceholderNeverOverflowsInAllEightLanguages() throws {
        let font = NSFont.systemFont(ofSize: PanelMetrics.searchFontSize)
        let (w, p) = try longest()
        // 内容槽：最长的单词行 / 诗词行截断后一定不超宽，且超长的确实带「…」
        for line in [w, p] {
            let fitted = DailyFit.placeholder(line)
            XCTAssertLessThanOrEqual(DailyFit.width(fitted, font: font), DailyFit.placeholderWidth + 0.5)
            if DailyFit.width(line, font: font) > DailyFit.placeholderWidth { XCTAssertTrue(fitted.hasSuffix("…"), fitted) }
        }
        // 没有内容的 6 种语言（和插件没加载时一样）：标准占位符本身不溢出
        for lang in ["zh-Hans", "zh-Hant", "en", "ja", "ko", "de", "fr", "es"] {
            Localizer.languageOverride = lang
            let s = L("搜索或算一下")
            XCTAssertLessThan(DailyFit.width(s, font: font), DailyFit.placeholderWidth, "\(lang): \(s)")
        }
    }

    func testRenderEightLanguageMosaic() throws {
        let (w, p) = try longest()
        let langs = [("zh-Hans", "简体"), ("zh-Hant", "繁體"), ("en", "English"), ("ja", "日本語"), ("ko", "한국어"), ("de", "Deutsch"), ("fr", "Français"), ("es", "Español")]
        try RenderHarness.eachVariant(languages: ["zh-Hans", "en"]) { lang, dark in
            var rows: [(String, String)] = []
            for (code, name) in langs {
                Localizer.languageOverride = code
                // 中文界面：内容槽最长的单词行 + 最长的诗词行；其它语言没有内容，显示标准占位符
                if code.hasPrefix("zh") {
                    rows.append((name + "·词", DailyFit.placeholder(w))); rows.append((name + "·诗", DailyFit.placeholder(p)))
                } else { rows.append((name, L("搜索或算一下"))) }
            }
            Localizer.languageOverride = lang
            let models = rows.map { (label: $0.0, model: self.home(placeholder: $0.1)) }
            let views = VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(models.enumerated()), id: \.offset) { _, r in Row(label: r.label, model: r.model) }
            }
            try RenderHarness.onDesktop(views, dark: dark, lang: lang, name: "05-八语言最长占位符", pad: 16)
        }
    }

    // MARK: 口令整张卡、展开动作

    func testRenderCardsAndExpanded() throws {
        try RenderHarness.eachVariant { lang, dark in
            let r = rig(lang: "zh-Hans", poems: true)
            _ = r.module.placeholder(now: r.clock.now)
            let wordHome = home(placeholder: nil, query: "单词", rig: r)
            try RenderHarness.onDesktop(panel(wordHome), dark: dark, lang: lang, name: "06-口令-单词整卡", pad: 12)
            let poemHome = home(placeholder: nil, query: "诗词", rig: r)
            try RenderHarness.onDesktop(panel(poemHome), dark: dark, lang: lang, name: "07-口令-诗词整卡", pad: 12)
            let wordExp = home(placeholder: nil, query: "单词", rig: r)
            if let i = wordExp.results.firstIndex(where: { !$0.actions.isEmpty }) { wordExp.toggleExpand(row: i) }
            XCTAssertNotNil(wordExp.expandedResult)
            try RenderHarness.onDesktop(panel(wordExp), dark: dark, lang: lang, name: "08-展开动作-单词", pad: 12)
            let poemExp = home(placeholder: nil, query: "诗词", rig: r)
            if let i = poemExp.results.firstIndex(where: { !$0.actions.isEmpty }) { poemExp.toggleExpand(row: i) }
            try RenderHarness.onDesktop(panel(poemExp), dark: dark, lang: lang, name: "09-展开动作-诗词", pad: 12)
        }
    }

    // MARK: 设置展开

    func testRenderSettingsExpanded() throws {
        try RenderHarness.eachVariant { lang, dark in
            let r = rig(lang: lang)
            _ = r.module.placeholder(now: r.clock.now)
            r.commands.run(commandID: "daily.known", via: .hotkey)
            let page = SettingsScroll(title: L("小工具"), subtitle: L("在面板里打一句话就能算、能做。")) {
                SettingsGroup(L("日期时间")) {
                    SettingsRow(L("每日一点"), detail: nil) {
                        HStack(spacing: ZSpace.s3) {
                            Text(L("单词")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text3)
                            Button(L("试试")) {}
                            Toggle("", isOn: .constant(true)).labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
                        }
                    }
                    DailySettingsRows(module: r.module)
                }
            }
            .frame(width: 594, height: 420).background(ZapthenStyle.pageBackground).tint(ZapthenStyle.controlTint)
            try RenderHarness.capture(page, dark: dark, lang: lang, name: "10-设置-每日一点展开")
        }
    }
}
