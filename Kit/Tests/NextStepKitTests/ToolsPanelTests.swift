import XCTest
@testable import NextStepKit

/// 0.20.0：面板里的小工具行（结果行 / 打开行）、按键（回车复制、⌘回车贴、→ Tab 展开）、窗口状态（预填 / 记住 / 排序 / 隐藏）、示例句自洽、遥测白名单。
@MainActor
final class ToolsPanelTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    func ctx(_ lang: String = "zh-Hans") -> ToolContext {
        let tz = TimeZone(identifier: "Asia/Shanghai")!
        var c = Calendar(identifier: .gregorian); c.timeZone = tz
        return ToolContext(now: c.date(from: DateComponents(year: 2026, month: 10, day: 29, hour: 12))!, timeZone: tz, rates: .bundled, holidays: .bundled, language: lang)
    }

    func run(_ q: String) -> [SearchRow] { PanelSearch.run(query: q, sources: PanelSearchSources(toolContext: ctx())) }

    func testSentenceGivesToolResultRowFirst() {
        let rows = run("100 美元")
        XCTAssertEqual(rows.first?.kind, .tool)
        guard case .toolResult(let tool, let answer, let values)? = rows.first?.command else { return XCTFail("不是工具结果行") }
        XCTAssertEqual(tool, .fx); XCTAssertTrue(answer.hasSuffix(" CNY")); XCTAssertEqual(values["from"], "USD")
        XCTAssertEqual(rows.first?.title, answer)
        XCTAssertTrue(rows.first!.detail.contains("100 USD = ") && rows.first!.detail.contains("汇率 10-29"), rows.first!.detail)
        XCTAssertEqual(PanelSearch.topIndex(rows), 0)
        XCTAssertFalse(rows.contains { $0.kind == .calc }, "不和算式重复")
    }

    func testArithmeticStaysCalcAndNoToolRow() {
        let rows = run("12*3+4")
        XCTAssertEqual(rows.first?.kind, .calc)
        XCTAssertFalse(rows.contains { $0.kind == .tool })
        XCTAssertEqual(rows.first?.title, "40")
    }

    func testToolNamesGiveOpenRowsIncludingPinyinInitials() {
        func open(_ q: String) -> [ToolID?] {
            run(q).compactMap { r -> ToolID?? in if case .openTool(let t, _) = r.command { return .some(t) } else { return nil } }.map { $0 }
        }
        XCTAssertEqual(open("房贷").first, .some(.mortgage))
        XCTAssertEqual(run("房贷").first?.title, "打开房贷计算器")
        XCTAssertFalse(run("房贷").contains { $0.kind == .tool }, "只有两个字不出结果，出打开行")
        for (q, t) in [("汇率", ToolID.fx), ("个税", .tax), ("日期", .date), ("倒数日", .date), ("时区", .timezone), ("大写", .rmb), ("计算器", .calc), ("稿纸", .calc),
                       ("单位换算", .unit), ("折扣", .percent), ("时间戳", .timestamp), ("节假日", .holiday), ("hl", .fx), ("fd", .mortgage), ("gs", .tax), ("rq", .date), ("sq", .timezone), ("mortgage", .mortgage), ("timezone", .timezone)] {
            XCTAssertTrue(open(q).contains(.some(t)), "\(q) → \(t)")
        }
        XCTAssertEqual(run("农历").first?.kind, .tool, "只写「农历」直接给今天的农历")
        XCTAssertTrue(open("小工具").contains(.none), "总入口")
        XCTAssertTrue(open("tools").contains(.none))
        XCTAssertTrue(run("d").filter { $0.kind == .toolOpen }.isEmpty, "单个字母不出一堆工具")
        XCTAssertLessThanOrEqual(run("jisuan").filter { $0.kind == .toolOpen }.count, 3)
    }

    func testKeysOnToolRow() {
        let entry = EntryModel(EntryInputs())
        let home = PanelHomeModel(entry: entry, sources: PanelSearchSources(toolContext: ctx()))
        var chosen: [SearchCommand] = [], pasted: [SearchCommand] = [], expanded: [SearchCommand] = [], notes = 0
        home.onChooseResult = { r, _, _ in chosen.append(r.command) }
        home.onPasteTool = { r, _ in pasted.append(r.command) }
        home.onExpandTool = { r, _ in expanded.append(r.command) }
        home.onQuickNote = { _, _ in notes += 1 }
        home.query = "200 打8折"
        XCTAssertEqual(home.results.first?.kind, .tool)
        XCTAssertTrue(home.handle(HomeKey(keyCode: 36)))
        if case .toolResult(let t, let a, _)? = chosen.first { XCTAssertEqual(t, .percent); XCTAssertEqual(a, "160") } else { XCTFail("回车没选中工具结果") }
        XCTAssertTrue(home.handle(HomeKey(keyCode: 36, command: true)))
        XCTAssertEqual(pasted.count, 1); XCTAssertEqual(notes, 0, "⌘回车在工具行上是贴到前台，不是记笔记")
        XCTAssertTrue(home.handle(HomeKey(keyCode: 48)))
        XCTAssertEqual(expanded.count, 1, "Tab 展开")
        home.caretAtEnd = { false }
        XCTAssertFalse(home.handle(HomeKey(keyCode: 124)), "光标不在末尾时 → 还是移动光标")
        home.caretAtEnd = { true }
        XCTAssertTrue(home.handle(HomeKey(keyCode: 124)))
        XCTAssertEqual(expanded.count, 2)
        XCTAssertFalse(home.handle(HomeKey(keyCode: 124, command: true)))
        // 普通搜索行上 Tab / → 不处理；算式行 ⌘回车仍是开自由计算
        var pad: [String] = []
        home.onOpenCalcPad = { pad.append($0) }
        home.query = "12*3+4"
        XCTAssertFalse(home.handle(HomeKey(keyCode: 48)))
        XCTAssertTrue(home.handle(HomeKey(keyCode: 36, command: true)))
        XCTAssertEqual(pad, ["12*3+4"])
        // 打开行：回车打开工具。0.30.0 起 Tab 展开它的动作（打开 / 固定到常驻快捷方式），在「打开」上回车仍是打开
        home.query = "房贷"
        chosen = []
        XCTAssertTrue(home.handle(HomeKey(keyCode: 48)))
        XCTAssertNotNil(home.expandedResult, "Tab 展开动作")
        XCTAssertTrue(home.handle(HomeKey(keyCode: 126)))
        XCTAssertTrue(home.handle(HomeKey(keyCode: 36)))
        if case .openTool(let t, _)? = chosen.first { XCTAssertEqual(t, .mortgage) } else { XCTFail("「打开」上回车没打开工具") }
        chosen = []
        XCTAssertTrue(home.handle(HomeKey(keyCode: 36)))
        if case .openTool(let t, _)? = chosen.first { XCTAssertEqual(t, .mortgage) } else { XCTFail("回车没打开工具") }
    }

    // MARK: 窗口状态

    func makeModel(_ suite: UserDefaults, ctx c: ToolContext, enabled: Set<ToolPlugin> = Set(ToolPlugin.daily)) -> ToolsWindowModel {
        let ps = ToolPluginStore(defaults: suite)
        for p in enabled { ps.set(p, true) }
        return ToolsWindowModel(store: ToolsPrefsStore(defaults: suite), calc: CalcPadModel(store: CalcPadStore(defaults: suite), initialText: ""),
                                plugins: ToolPluginsModel(store: ps), context: { c })
    }

    func testWindowPrefillRecomputeAndRemember() {
        let name = "zapthen.c20.model.\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: name)!
        defer { suite.removePersistentDomain(forName: name) }
        let c = ctx()
        let m = makeModel(suite, ctx: c)
        var uses: [String] = []
        m.onUse = { t, mode in uses.append("\(t.rawValue):\(mode.rawValue)") }
        m.open(.mortgage, values: ToolParser.parse("房贷 300万 30年 3.5%", ctx: c)!.values)
        XCTAssertEqual(m.selected, .mortgage)
        XCTAssertEqual(m.output?.answer, "13,471.34 元/月", "一句话的数字预填进了表单")
        XCTAssertEqual(uses, ["mortgage:nl"])
        m.set("years", "20")
        XCTAssertNotEqual(m.output?.answer, "13,471.34 元/月", "改一个数结果立刻变")
        m.set("years", "25"); m.set("crate", "4")
        XCTAssertEqual(uses, ["mortgage:nl"], "同一个工具本次打开只记一次")
        // 下次打开还记得
        let again = makeModel(suite, ctx: c)
        XCTAssertEqual(again.selected, .mortgage)
        XCTAssertEqual(again.value("years"), "25"); XCTAssertEqual(again.value("crate"), "4"); XCTAssertEqual(again.value("amount"), "300")
        XCTAssertEqual(again.output?.answer, m.output?.answer)
    }

    func testWindowDoesNotRememberTimeFields() {
        let name = "zapthen.c20.volatile.\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: name)!
        defer { suite.removePersistentDomain(forName: name) }
        let m = makeModel(suite, ctx: ctx())
        m.select(.date)
        m.set("from", "2020-01-01"); m.set("to", "2020-03-01"); m.set("workdays", "1")
        let later = ToolContext(now: ctx().now.addingTimeInterval(86400 * 3), timeZone: ctx().timeZone, rates: .bundled, holidays: .bundled, language: "zh-Hans")
        let again = makeModel(suite, ctx: later)
        XCTAssertEqual(again.value("workdays"), "1", "选项记住")
        XCTAssertEqual(again.value("from"), "2026-11-01", "日期不记，取新的今天")
    }

    func testWindowListsOnlyLoadedToolsAndFreeCalcLast() {
        let name = "zapthen.c20.order.\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: name)!
        defer { suite.removePersistentDomain(forName: name) }
        let none = makeModel(suite, ctx: ctx(), enabled: [])
        XCTAssertEqual(none.visibleOrder, [.calc], "一个都没加载：只剩自由计算")
        XCTAssertFalse(none.hasLoadedTools)
        XCTAssertEqual(none.selected, .calc)
        none.select(.fx)
        XCTAssertEqual(none.selected, .calc, "没加载的工具选不中")
        none.open(.mortgage, values: ["amount": "100"])
        XCTAssertEqual(none.selected, .calc)
        // 加载几个
        none.plugins.set(.fx, true); none.plugins.set(.mortgage, true); none.plugins.set(.rmb, true)
        XCTAssertEqual(none.visibleOrder, [.fx, .mortgage, .rmb, .calc])
        none.move(from: IndexSet(integer: 2), to: 0)
        XCTAssertEqual(none.visibleOrder, [.rmb, .fx, .mortgage, .calc])
        none.move(from: IndexSet(integer: 0), to: 99)
        XCTAssertEqual(none.visibleOrder.last, .calc, "自由计算永远最后")
        none.select(.fx)
        XCTAssertEqual(none.selected, .fx)
        let again = makeModel(suite, ctx: ctx(), enabled: [])
        XCTAssertEqual(again.visibleOrder, none.visibleOrder, "排序记得住；加载状态也记得住")
        // 卸载正在看的工具：回到自由计算
        again.select(.mortgage)
        again.plugins.set(.mortgage, false)
        let exp = expectation(description: "unloaded")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { exp.fulfill() }
        wait(for: [exp], timeout: 2)
        XCTAssertEqual(again.selected, .calc)
        XCTAssertFalse(again.visibleOrder.contains(.mortgage))
        // 单位换算切类别，单位跟着换
        again.plugins.set(.unit, true)
        again.select(.unit)
        again.set("cat", "2")
        XCTAssertEqual(Units.category(Units.find(again.value("from"))!.unit), 2)
        XCTAssertNotNil(again.output)
    }

    func testWindowCopyAndFreeCalcSeed() {
        let name = "zapthen.c20.copy.\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: name)!
        defer { suite.removePersistentDomain(forName: name) }
        let m = makeModel(suite, ctx: ctx())
        var copied: [String] = []
        m.onCopy = { copied.append($0) }
        m.select(.fx)
        m.copyAnswer()
        XCTAssertEqual(copied.count, 1); XCTAssertEqual(copied[0], m.output?.copyPlain, "窗口的复制按钮和面板回车一致：纯数字"); XCTAssertFalse(copied[0].hasSuffix(" CNY")); XCTAssertTrue(m.copied)
        m.copyAnswer(.withUnit); XCTAssertTrue(copied[1].hasSuffix(" CNY"))
        m.open(.calc, seed: "12*3+4")
        XCTAssertEqual(m.selected, .calc); XCTAssertEqual(m.calc.text, "12*3+4")
        m.open(.calc, seed: "5 km to mi")
        XCTAssertEqual(m.calc.text, "12*3+4\n5 km to mi")
    }

    // MARK: 自洽

    func testExamplesParseToTheirOwnToolInBothLanguages() {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let c = ctx(lang)
            for tool in ToolID.defaultOrder where tool != .calc {
                XCTAssertFalse(tool.examples.isEmpty)
                for ex in tool.examples { XCTAssertEqual(ToolParser.parse(ex, ctx: c)?.tool, tool, "\(lang) \(tool.rawValue): \(ex)") }
            }
        }
    }

    /// 0.25.0：设置里不再有静态清单，每个工具一行带「试试」；日常工具的例句要能被解析，每个小工具都落在一个设置分组里
    func testToolsPageRowsHaveTryQueryAndGroup() {
        let c = ctx("zh-Hans")
        for p in ToolPlugin.daily {
            XCTAssertNotNil(p.tryQuery, p.rawValue)
            XCTAssertEqual(ToolParser.parse(p.tryQuery ?? "", ctx: c)?.tool, p.tool, p.rawValue)
        }
        let grouped = ToolCategory.allCases.flatMap { ToolPlugin.plugins(in: $0) }
        XCTAssertEqual(Set(grouped), Set(ToolPlugin.allCases))
        XCTAssertEqual(grouped.count, ToolPlugin.allCases.count, "每个小工具只在一个分组里")
        XCTAssertTrue(ZapthenSettingsIndex.items.contains { $0.title == "小工具" && $0.page == .tools })
    }

    func testToolTelemetryCarriesNoNumbers() {
        let e = TelemetryEvent.toolUse(tool: .mortgage, via: .window, mode: .form)
        XCTAssertEqual(e.name, "tool_use")
        XCTAssertEqual(e.properties as? [String: String], ["tool": "mortgage", "via": "window", "mode": "form"])
        let r = TelemetryEvent.ratesFetch(result: .ok, source: "frankfurter")
        XCTAssertEqual(r.name, "rates_fetch"); XCTAssertEqual(r.properties as? [String: String], ["result": "ok", "source": "frankfurter"])
        XCTAssertEqual(TelemetryEvent.ratesFetch(result: .fail, source: "https://evil.example/x?y=1").properties["source"] as? String, "other", "自由字符串收成 other")
        XCTAssertTrue(Set(e.properties.keys).isSubset(of: TelemetryEvent.allowedKeys["tool_use"]!))
    }
}
