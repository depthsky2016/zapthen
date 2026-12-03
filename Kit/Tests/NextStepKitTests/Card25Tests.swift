import XCTest
@testable import NextStepKit
@testable import ItemsCore

/// 0.25.0（卡 25）：随手面板首页「一个对象一行」的预算 / 展开交互、常用 App 名字缩短、设置新分页与设置搜索落页。纯逻辑。
@MainActor
final class Card25Tests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func note(_ i: Int) -> ItemRecord { ItemRecord(id: "n\(i)", kind: .note, text: "示例笔记 \(i)", created: now.addingTimeInterval(-Double(i) * 3600)) }
    private func shortcut(_ i: Int) -> ToolShortcut {
        ToolShortcut(id: "t\(i)", tool: .mortgage, values: [:], title: "房贷 300 万 30 年 \(i)", answer: "13,471", plain: "13471", isFavorite: false)
    }
    private let pins = [PinnedEntry(kind: .app, name: "备忘录", value: "com.apple.Notes"),
                        PinnedEntry(kind: .url, name: "示例看板", value: "https://example.com/board"),
                        PinnedEntry(kind: .shortcut, name: "整理桌面", value: "整理桌面")]

    private func fullest(options: HomeOptions = HomeOptions(), pinned: [PinnedEntry]? = nil, recents: Int = 2, notes: Int = 0,
                         clipAge: TimeInterval = 5, page: Bool = true) -> EntryModel {
        var inputs = EntryInputs(clipboard: .init(text: "下周三下午三点和示例公司的产品评审会", changedAt: now.addingTimeInterval(-clipAge)),
                                 clipActions: [.translate, .ask, .flomo, .copy, .google],
                                 page: page ? EntryPage(target: .web(url: "https://example.com/post", title: "示例文章：如何写好一份周报"), source: .current, app: "com.apple.Safari") : nil,
                                 installedBrowsers: BrowserCatalog.all, pinned: pinned ?? pins,
                                 recentNotes: (0..<notes).map(note))
        inputs.toolRecents = (0..<recents).map(shortcut)
        inputs.home = options
        return EntryModel(inputs, now: now)
    }

    // MARK: 预算：行数 ≤ 6、分组标题 ≤ 2、没有空方块

    private static let bannedSymbols: Set<String> = ["app", "app.dashed", "square", "square.dashed", "checkmark.square", "rectangle", ""]

    private func assertBudget(_ m: EntryModel, _ msg: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertLessThanOrEqual(m.lines.count, HomeLayout.lineLimit, "行数 \(msg)", file: file, line: line)
        XCTAssertLessThanOrEqual(HomeLayout.headers(m.lines).count, 2, "分组标题 \(msg)", file: file, line: line)
        for l in m.lines {
            XCTAssertFalse(Self.bannedSymbols.contains(l.symbol), "不许出现像复选框的空方块：\(l.title) \(l.symbol) \(msg)", file: file, line: line)
            XCTAssertFalse(l.actions.isEmpty, file: file, line: line)
        }
        XCTAssertEqual(m.lines.map(\.id), Array(m.lines.indices), file: file, line: line)
        XCTAssertEqual(m.lines.compactMap(\.digit), m.lines.indices.map { $0 + 1 }, "编号按行序重排 \(msg)", file: file, line: line)
    }

    func testFullestHomeIsWithinBudget() {
        let m = fullest()
        assertBudget(m)
        XCTAssertEqual(m.lines.count, 4, "0.26.0：常用入口进了上方网格，列表只剩刚复制 + 当前页面 + 2 条算过")
        XCTAssertEqual(HomeLayout.headers(m.lines).map(\.label), [L("此刻"), L("最近")])
        XCTAssertEqual(m.lines.prefix(2).map(\.group), [.nearby, .nearby])
        XCTAssertEqual(m.lines[0].primary.command, .clipAction(.translate), "回车执行最可能的动作")
        XCTAssertEqual(m.lines[0].actionName, "翻译")
        XCTAssertTrue(m.lines[0].expandable)
        XCTAssertFalse(m.lines.contains { $0.primary.zone == .pinned }, "列表里不再有常用入口行")
    }

    func testListFillsToSixWithoutPinned() {
        let m = fullest(recents: 4, notes: 3)
        assertBudget(m)
        XCTAssertEqual(m.lines.count, 6)
        XCTAssertEqual(HomeLayout.headers(m.lines).map(\.label), [L("此刻"), L("最近")])
    }

    func testBudgetHoldsForEveryCombination() {
        for clip in [true, false] { for page in [true, false] { for np in 0...8 { for notes in 0...4 { for rec in 0...4 {
            let all = (0..<np).map { PinnedEntry(kind: .url, name: "站点 \($0)", value: "https://example.com/\($0)") }
            var inputs = EntryInputs(clipboard: clip ? .init(text: "示例文字", changedAt: now) : nil, clipActions: [.translate, .copy],
                                     page: page ? EntryPage(target: .web(url: "https://example.com/p", title: "示例"), source: .current, app: nil) : nil,
                                     pinned: all, recentNotes: (0..<notes).map(note))
            inputs.toolRecents = (0..<rec).map(shortcut)
            inputs.toolFavorites = (0..<rec).map(shortcut)
            inputs.selection = np == 3 ? "选中的一句话" : nil
            inputs.selectionActions = [.translate, .copy]
            assertBudget(EntryModel(inputs, now: now), "clip=\(clip) page=\(page) pinned=\(np) notes=\(notes) rec=\(rec)")
        } } } } }
    }

    func testOnlyFrequentOnlyNearbyAndEmpty() {
        let frequent = fullest(pinned: pins, recents: 2, clipAge: 9999, page: false)
        assertBudget(frequent)
        XCTAssertEqual(HomeLayout.headers(frequent.lines).map(\.label), [L("最近")], "只有常用：只有一个分组标题")
        XCTAssertEqual(frequent.lines.count, 2)
        let nearby = fullest(pinned: [], recents: 0)
        assertBudget(nearby)
        XCTAssertEqual(HomeLayout.headers(nearby.lines).map(\.label), [L("此刻")])
        let empty = fullest(pinned: [], recents: 0, clipAge: 9999, page: false)
        XCTAssertTrue(empty.lines.isEmpty)
        XCTAssertNotNil(empty.emptyHint, "全空：给一句提示")
    }

    func testClipOlderThanTenMinutesIsNotShown() {
        XCTAssertTrue(fullest(clipAge: 599).lines.contains { $0.primary.zone == .clip })
        XCTAssertFalse(fullest(clipAge: 601).lines.contains { $0.primary.zone == .clip }, "超过 10 分钟的刚复制不显示")
        XCTAssertEqual(EntryModel.freshness, 600)
    }

    func testHiddenClipHasNoLine() {
        var inputs = EntryInputs(clipboard: .init(text: "sk-secret-secret-secret", hidden: true, changedAt: now), pinned: [])
        inputs.home = HomeOptions()
        let m = EntryModel(inputs, now: now)
        XCTAssertTrue(m.lines.isEmpty, "隐藏的内容不上首页")
    }

    func testMetaIsTimeOnly() {
        let m = fullest(notes: 2, page: false)
        for l in m.lines where l.symbol == "note.text" {
            let meta = l.meta ?? ""
            XCTAssertFalse(meta.isEmpty)
            XCTAssertFalse(meta.contains("·") || meta.contains("."), "元信息只写时间，不带来源域名：\(meta)")
        }
        let clip = m.lines.first { $0.primary.zone == .clip }
        XCTAssertEqual(clip?.meta, L("刚刚"))
    }

    func testHomeOptionsSwitchBlocksAndDefaultToOn() {
        let suite = UserDefaults(suiteName: "zapthen.c25.opts.\(UUID().uuidString)")!
        XCTAssertEqual(HomeOptions.load(suite), HomeOptions(), "默认值保持原有行为：全开")
        let bar = BarSettings(defaults: suite)
        bar.homeOptions = HomeOptions(showApps: false, showClip: false, showPage: false, showRecent: false)
        XCTAssertEqual(HomeOptions.load(suite), HomeOptions(showApps: false, showClip: false, showPage: false, showRecent: false))
        let m = fullest(options: HomeOptions(showApps: true, showClip: false, showPage: false, showRecent: true), notes: 2)
        XCTAssertEqual(m.lines.map(\.symbol).filter { $0 == "doc.on.clipboard" || $0 == "globe" }.count, 0)
        XCTAssertEqual(m.lines.count, 4, "只剩 2 条笔记 + 2 条算过")
        XCTAssertTrue(m.lines.allSatisfy { $0.group == .frequent })
    }

    // MARK: 展开：→ / Tab 展开全部动作，回车执行最可能的

    func testExpandCollapseAndChoose() {
        let m = fullest()
        var chosen: [(EntryRow, Int)] = []
        m.onChoose = { chosen.append(($0, $1)) }
        XCTAssertEqual(m.cursor, .line(0))
        m.homeChooseHighlighted()
        XCTAssertEqual(chosen.last?.0.command, .clipAction(.translate))
        m.homeExpand()
        XCTAssertEqual(m.expanded, 0)
        XCTAssertEqual(m.cursor, .action(line: 0, index: 0))
        XCTAssertEqual(m.visibleCursors.count, m.lines.count + m.lines[0].actions.count)
        m.homeMove(2)
        m.homeChooseHighlighted()
        XCTAssertEqual(chosen.last?.0.command, .clipAction(.flomo), "展开后在动作上回车执行那个动作")
        XCTAssertTrue(m.homeCollapse())
        XCTAssertEqual(m.cursor, .line(0))
        XCTAssertNil(m.expanded)
        XCTAssertFalse(m.homeCollapse())
        // 没有更多动作的行（最近算过）不展开
        m.cursor = .line(2); m.homeExpand()
        XCTAssertNil(m.expanded)
    }

    func testDigitChoosesLinePrimary() {
        let m = fullest()
        var got: EntryRow?
        m.onChoose = { r, _ in got = r }
        m.homeChooseDigit(3)
        XCTAssertEqual(got?.zone, .toolRecent)
        got = nil
        m.homeChooseDigit(9)
        XCTAssertNil(got)
    }

    func testKeysOnHomeExpandTabEscape() {
        let m = fullest()
        let home = PanelHomeModel(entry: m)
        var closed = false
        home.onClose = { closed = true }
        func key(_ code: UInt16) -> Bool { home.handle(HomeKey(keyCode: code)) }
        XCTAssertTrue(key(124))                                   // →
        XCTAssertEqual(m.expanded, 0)
        XCTAssertTrue(key(125)); XCTAssertEqual(m.cursor, .action(line: 0, index: 1))
        XCTAssertTrue(key(123)); XCTAssertNil(m.expanded, "← 收起")
        XCTAssertTrue(key(48)); XCTAssertEqual(m.expanded, 0, "Tab 展开")
        XCTAssertTrue(key(48)); XCTAssertNil(m.expanded, "Tab 再按收起")
        XCTAssertTrue(key(124))
        XCTAssertTrue(key(53)); XCTAssertNil(m.expanded); XCTAssertFalse(closed, "Esc 先收起展开的行")
        XCTAssertTrue(key(53)); XCTAssertTrue(closed, "再按 Esc 关面板")
    }

    func testExpandingNotifiesHomeForResize() {
        let m = fullest()
        let home = PanelHomeModel(entry: m)
        var fired = 0
        let sub = home.objectWillChange.sink { fired += 1 }
        m.homeExpand()
        XCTAssertGreaterThan(fired, 0, "面板控制器只订阅 home：展开要转发出去才会重算高度")
        sub.cancel()
    }

    // MARK: 常用 App 一排：名字缩短

    func testAppChipNames() {
        XCTAssertEqual(AppChipName.short("Microsoft Edge"), "Edge")
        XCTAssertEqual(AppChipName.short("Microsoft Word"), "Word")
        XCTAssertEqual(AppChipName.short("Google Chrome"), "Chrome")
        XCTAssertEqual(AppChipName.short("Adobe Photoshop 2026"), "Photoshop", "去厂商词后按词截，单个词放得下就整词保留")
        XCTAssertEqual(AppChipName.short("备忘录"), "备忘录")
        XCTAssertEqual(AppChipName.short("Safari"), "Safari")
        XCTAssertEqual(AppChipName.short("Final Cut Pro"), "Final")
        XCTAssertFalse(AppChipName.short("Microsoft PowerPoint").hasSuffix("…") && AppChipName.short("Microsoft PowerPoint").count < 5, "不截半个词")
        for n in ["Microsoft Remote Desktop", "Visual Studio Code", "Google Chrome Canary", "网易云音乐", "Adobe Illustrator"] {
            let s = AppChipName.short(n)
            XCTAssertLessThanOrEqual(AppChipName.units(s.replacingOccurrences(of: "…", with: "")), AppChipName.singleWordMaxUnits, n)
        }
    }

    // MARK: 设置：6 页、遥测口径、搜索落页

    func testSixPagesAndTelemetryNames() {
        XCTAssertEqual(SettingsRootView.Page.allCases.map(\.rawValue), ["general", "permissions", "shortcuts", "since", "selection", "panel", "clipboard", "notes", "shelf", "tools", "health", "ai", "menubar", "quotes", "web"])
        XCTAssertEqual(SettingsPageName.allowed, Set(SettingsRootView.Page.allCases.map(\.rawValue)))
        for p in SettingsRootView.Page.allCases {
            XCTAssertEqual(TelemetryEvent.settingsPage(page: p.rawValue).properties["page"] as? String, p.rawValue)
        }
        for old in ["call", "afterSelect", "library"] { XCTAssertEqual(TelemetryEvent.settingsPage(page: old).properties["page"] as? String, "other", "旧页名不再放行：\(old)") }
        XCTAssertEqual(TelemetryEvent.settingChange(field: .homeClip, value: "off").properties["value"] as? String, "off")
        XCTAssertEqual(TelemetryEvent.settingChange(field: .homeApps, value: "我的").properties["value"] as? String, "other")
    }

    /// 方案第四节表：20 条常见需求，每条搜得到、并且落在表里的那一页；每个设置项都至少有一个别名
    func testTwentyCommonNeedsLandOnTheRightPage() {
        let cases: [(need: String, queries: [String], page: SettingsRootView.Page)] = [
            ("改面板快捷键", ["改面板快捷键", "面板快捷键"], .panel),
            ("关小条", ["关小条", "小条"], .selection),
            ("加 flomo", ["加 flomo", "flomo"], .selection),
            ("开截图", ["开截图", "截图"], .clipboard),
            ("加汇率币种", ["加汇率币种", "汇率常用币种", "币种"], .tools),
            ("改粘贴列表快捷键", ["改粘贴列表快捷键", "粘贴列表快捷键", "粘贴列表"], .clipboard),
            ("关开机启动", ["关开机启动", "开机启动"], .general),
            ("改语言", ["改语言", "语言"], .general),
            ("网页快开加站点", ["网页快开加站点", "加站点", "网页快开"], .tools),
            ("按住右键时长", ["按住右键时长", "按住多久"], .panel),
            ("读不到选中改用拷贝", ["读不到选中改用拷贝", "拷贝"], .selection),
            ("摘录格式", ["摘录格式", "摘录"], .selection),
            ("清空算过的历史", ["清空算过的历史", "清空历史"], .tools),
            ("片段缩写展开", ["片段缩写展开", "缩写"], .clipboard),
            ("复制网址去跟踪参数", ["复制网址去跟踪参数", "跟踪参数"], .clipboard),
            ("每日导出", ["每日导出", "导出"], .clipboard),
            ("哪些 App 不出现", ["哪些 App 不出现", "不出现"], .general),
            ("翻译用什么", ["翻译用什么", "翻译用"], .ai),
            ("AI 读取笔记", ["AI 读取笔记", "ai 读取"], .ai),
            ("常用入口", ["常用入口"], .panel),
        ]
        XCTAssertEqual(cases.count, 20)
        for c in cases {
            for q in c.queries {
                let rows = PanelSearch.run(query: q, sources: PanelSearchSources(apps: [], settings: []))
                let own = rows.compactMap { r -> (String, String?)? in if case .zapthenSettings(let page, let focus) = r.command { return (page, focus) }; return nil }
                XCTAssertFalse(own.isEmpty, "搜不到：\(c.need) ← 「\(q)」")
                XCTAssertEqual(own.first?.0, c.page.rawValue, "\(c.need) ← 「\(q)」应落在 \(c.page.rawValue)，实际 \(own.first?.0 ?? "无")")
            }
        }
    }

    func testSearchingShortcutListsEveryHotkeyOnItsOwnPage() {
        let rows = PanelSearch.run(query: "快捷键", sources: PanelSearchSources(apps: [], settings: []))
        let pages = rows.compactMap { r -> String? in if case .zapthenSettings(let page, _) = r.command { return page }; return nil }
        XCTAssertEqual(Set(pages), ["selection", "panel", "clipboard", "general", "tools"], "搜「快捷键」列出全部：小条 / 面板 / 粘贴列表 / 截图各回到自己的页；0.28.0 起通用（总览、打开设置）和小工具（窗口、各工具）也有")
    }

    func testEverySettingsItemHasATargetPageAndNoOldPageTitles() {
        let titles = Set(SettingsRootView.Page.allCases.map(\.title))
        XCTAssertEqual(titles.count, 6)
        for old in ["快捷键与手势", "动作", "扩展", "面板"] { XCTAssertFalse(titles.contains(old), "「\(old)」不再作栏目名") }
        for it in ZapthenSettingsIndex.items { XCTAssertFalse(it.title.isEmpty); XCTAssertTrue(SettingsRootView.Page.allCases.contains(it.page)) }
        for p in ToolPlugin.allCases {
            let item = ZapthenSettingsIndex.items.first { $0.focus == p.rawValue && $0.title == p.title }
            XCTAssertEqual(item?.page, p.ownSettingsPage ?? .tools, p.rawValue)
        }
    }

    func testPlaceholderAndPageSubtitlesAreSentencesNotCatalogs() {
        XCTAssertEqual(L("搜索或算一下"), "搜索或算一下")
        Localizer.languageOverride = "en"
        defer { Localizer.languageOverride = "zh-Hans" }
        XCTAssertEqual(L("搜索或算一下"), "Search or calculate")
    }
}
