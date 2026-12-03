import XCTest
@testable import NextStepKit

/// 0.23.0 卡 23：规则表生效期、房贷（裸数字按常识、首付、LPR 加点、提前还款）、个税（劳务报酬、年度汇算）、日期、折扣、自由计算合计…
/// 期望值来自 `docs/research/2026-10-29-小工具审查复算/verify_023.py` 的独立复算。
@MainActor
final class Card23Tests: XCTestCase {
    let tz = TimeZone(identifier: "Asia/Shanghai")!
    /// 2026-10-29 12:00（周四）
    func ctx(_ y: Int = 2026, _ m: Int = 10, _ d: Int = 29) -> ToolContext {
        var c = Calendar(identifier: .gregorian); c.timeZone = tz
        return ToolContext(now: c.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!, timeZone: tz, rates: .bundled, holidays: .bundled, language: "zh-Hans")
    }
    func compute(_ t: ToolID, _ v: [String: String]) -> ToolOutput? { ToolEngine.compute(t, values: v, ctx: ctx()) }
    func line(_ o: ToolOutput, _ label: String) -> String { o.lines.first { $0.label == label }?.value ?? "" }
    func parse(_ q: String) -> ToolMatch? { ToolParser.parse(q, ctx: ctx()) }

    // MARK: H7 规则表

    func testRulesExpiry() throws {
        let out = try XCTUnwrap(compute(.mortgage, ["amount": "300", "years": "30", "crate": "3.5"]))
        XCTAssertTrue(out.notes.contains { $0.hasPrefix("规则生效期：") && $0.contains("5 年期以上 LPR 2026-10-20 ~ 2026-11-19") }, "\(out.notes)")
        XCTAssertFalse(out.notes.contains { $0.hasPrefix("规则可能已更新") }, "LPR 11-19 前有效")
        let late = try XCTUnwrap(ToolEngine.compute(.mortgage, values: ["amount": "300", "years": "30", "crate": "3.5"], ctx: ctx(2026, 12, 5)))
        XCTAssertTrue(late.notes.contains { $0.hasPrefix("规则可能已更新") && $0.contains("5 年期以上 LPR") }, "\(late.notes)")
        XCTAssertTrue(ToolRules.insuranceCap.isExpired(on: "2026-10-29"), "社保基数上限 2026-06-30 到期")
        XCTAssertFalse(ToolRules.bonusSeparate.isExpired(on: "2027-12-31")); XCTAssertTrue(ToolRules.bonusSeparate.isExpired(on: "2028-01-01"))
    }

    // MARK: 房贷：裸数字按常识

    func testMortgageBareAmountCommonSense() throws {
        let m = try XCTUnwrap(parse("房贷 300 30年"))
        XCTAssertEqual(m.tool, .mortgage); XCTAssertEqual(m.values["amount"], "300"); XCTAssertEqual(m.values["assumed"], "wan")
        XCTAssertEqual(m.output.answer, "13,471.34 元/月", "和「房贷 300万 30年 3.5%」同一个数")
        XCTAssertEqual(m.output.alternatives.first?.answer, "按 300 万算", "附加行让用户看见假设")
        XCTAssertEqual(parse("房贷 5000 30年")?.values["amount"], "5000", "5000 仍按万")
        XCTAssertEqual(parse("房贷 10000 30年")?.values["amount"], "1", "10000 按元 = 1 万")
        XCTAssertEqual(parse("房贷 3000000 30年")?.values["amount"], "300"); XCTAssertNil(parse("房贷 3000000 30年")?.values["assumed"], "按元不用说明")
        XCTAssertNil(parse("房贷 5001 30年"), "5001 ～ 9999 不猜"); XCTAssertNil(parse("房贷 9999 30年"))
        XCTAssertEqual(ToolParser.partial("房贷 8000 30年", ctx: ctx())?.reason, "贷款金额要写上单位，比如 300万")
        XCTAssertNil(parse("房贷 300万 30年")?.values["assumed"], "写了万不用说明")
        // E5：月供 8000 仍按元，不被当成 8000 万
        let e5 = try XCTUnwrap(parse("月供 8000")); XCTAssertEqual(e5.values["goal"], "amount"); XCTAssertEqual(e5.output.answer, "178.16 万元")
        XCTAssertEqual(parse("月供8000能贷多少")?.values["payment"], "8000")
        // 组合贷里的裸数字同样处理
        let combo = try XCTUnwrap(parse("组合贷 商贷100 公积金50 30年")); XCTAssertEqual(combo.values["camount"], "100"); XCTAssertEqual(combo.values["famount"], "50")
        XCTAssertEqual(combo.output.alternatives.first?.answer, "按 150 万算")
        // 窗口 / 面板行带出附加行
        let rows = PanelSearch.run(query: "房贷 300 30年", sources: PanelSearchSources(toolContext: ctx()))
        XCTAssertEqual(rows.first?.extraLines.first?.replacingOccurrences(of: "\u{00A0}", with: " "), "按 300 万算")
    }

    // MARK: 房贷：首付 / LPR 加点

    func testDownPaymentAndLPR() throws {
        let a = try XCTUnwrap(parse("房价500万 首付3成 30年 3.5%"))
        XCTAssertEqual(a.values["goal"], "price"); XCTAssertEqual(a.values["downPct"], "30"); XCTAssertEqual(a.output.answer, "15,716.56 元/月", "贷款 350 万")
        XCTAssertTrue(a.output.alternatives.contains { $0.answer.contains("贷款 350 万") }, "\(a.output.alternatives)")
        XCTAssertEqual(try XCTUnwrap(parse("房价 800万 首付30% 30年")).output.answer, "25,146.50 元/月")
        XCTAssertEqual(try XCTUnwrap(parse("房价500万 首付150万 30年")).values["downPct"], "30")
        let dflt = try XCTUnwrap(parse("房价500万 30年")); XCTAssertEqual(dflt.output.alternatives.first?.answer, "首付没写，按 30% 算")
        let l = try XCTUnwrap(parse("房贷 300万 30年 LPR+20bp"))
        XCTAssertEqual(l.values["lprBp"], "20"); XCTAssertEqual(l.output.answer, "13,808.49 元/月"); XCTAssertTrue(l.output.notes.first?.contains("LPR 3.5% + 20 基点 = 3.7%") == true, "\(l.output.notes)")
        XCTAssertEqual(try XCTUnwrap(parse("房贷 300万 30年 lpr 减 30 个基点")).output.answer, "12,974.01 元/月")
        XCTAssertEqual(try XCTUnwrap(parse("房贷 300万 30年 LPR-30bp")).values["lprBp"], "-30")
        // 窗口字段：加点覆盖利率；超范围有原因
        XCTAssertEqual(try XCTUnwrap(compute(.mortgage, ["amount": "300", "years": "30", "crate": "9", "lprBp": "20"])).answer, "13,808.49 元/月")
        XCTAssertEqual(ToolEngine.issues(.mortgage, values: ["lprBp": "500"], ctx: ctx())["lprBp"], "加点要在 −300～300 基点之间")
        XCTAssertNotNil(ToolEngine.issues(.mortgage, values: ["goal": "price", "type": "combo"], ctx: ctx())["type"])
    }

    // MARK: 房贷：提前还款（verify_023.py）

    func testPrepay() throws {
        let base = ["goal": "prepay", "amount": "100", "years": "30", "crate": "3.5", "prepayAt": "36", "prepayAmt": "20"]
        let s = try XCTUnwrap(compute(.mortgage, base.merging(["prepayMode": "shorten"]) { $1 }))
        XCTAssertEqual(s.answer, "省利息 244,051.78 元"); XCTAssertEqual(s.copyPlain, "244051.78")
        XCTAssertEqual(line(s, "还款前剩余本金"), "940,354.16 元"); XCTAssertEqual(line(s, "还款后剩余本金"), "740,354.16 元")
        XCTAssertEqual(line(s, "剩余期数"), "226 期（少 98 期，约 8 年 2 个月）"); XCTAssertEqual(line(s, "原总利息"), "616,560.88 元")
        let r = try XCTUnwrap(compute(.mortgage, base.merging(["prepayMode": "reduce"]) { $1 }))
        XCTAssertEqual(r.answer, "省利息 109,437.63 元"); XCTAssertEqual(line(r, "新每月还款"), "3,535.39 元"); XCTAssertEqual(line(r, "每月少还"), "955.05 元")
        let p1 = try XCTUnwrap(compute(.mortgage, ["goal": "prepay", "method": "principal", "amount": "200", "years": "20", "crate": "4", "prepayAt": "60", "prepayAmt": "50", "prepayMode": "shorten"]))
        XCTAssertEqual(p1.answer, "省利息 250,833.33 元"); XCTAssertEqual(line(p1, "剩余期数"), "120 期（少 60 期，约 5 年）")
        let p2 = try XCTUnwrap(compute(.mortgage, ["goal": "prepay", "method": "principal", "amount": "200", "years": "20", "crate": "4", "prepayAt": "60", "prepayAmt": "50", "prepayMode": "reduce"]))
        XCTAssertEqual(p2.answer, "省利息 150,833.33 元"); XCTAssertEqual(line(p2, "新首月还款"), "8,888.89 元")
        // 出错有原因
        let big = ToolEngine.issues(.mortgage, values: base.merging(["prepayAmt": "95"]) { $1 }, ctx: ctx())
        XCTAssertEqual(big["prepayAmt"], "一次还的金额要小于当时的剩余本金 94.04 万")
        XCTAssertEqual(ToolEngine.issues(.mortgage, values: base.merging(["prepayAt": "360"]) { $1 }, ctx: ctx())["prepayAt"], "已还期数要是 1～359 之间的整数")
        // 一句话
        let m = try XCTUnwrap(parse("提前还款 房贷100万 30年 3.5% 第36期 一次还20万 缩短年限"))
        XCTAssertEqual(m.values["goal"], "prepay"); XCTAssertEqual(m.values["prepayAt"], "36"); XCTAssertEqual(m.values["prepayAmt"], "20"); XCTAssertEqual(m.output.answer, "省利息 244,051.78 元")
        XCTAssertEqual(try XCTUnwrap(parse("房贷100万 30年 3.5% 已还3年 提前还20万 减少月供")).output.answer, "省利息 109,437.63 元")
        XCTAssertEqual(ToolParser.partial("提前还款 房贷100万 30年 第36期", ctx: ctx())?.tool, .mortgage, "没写还多少：打开窗口补")
    }

    // MARK: 个税：劳务报酬 / 年度汇算（A16）

    func testLaborRemuneration() throws {
        for (x, tax, rate) in [("3000", "440.00", "20%"), ("4000", "640.00", "20%"), ("4001", "640.16", "20%"), ("8000", "1,280.00", "20%"), ("30000", "5,200.00", "30%"),
                               ("60000", "12,400.00", "30%"), ("100000", "25,000.00", "40%")] {
            let o = try XCTUnwrap(compute(.tax, ["mode": "labor", "labor": x]), x)
            XCTAssertEqual(o.answer, "预扣个税 \(tax) 元", x); XCTAssertEqual(line(o, "预扣率"), rate, x)
        }
        XCTAssertEqual(try XCTUnwrap(compute(.tax, ["mode": "labor", "labor": "8000"])).copyPlain, "1280.00")
        XCTAssertEqual(line(try XCTUnwrap(compute(.tax, ["mode": "labor", "labor": "8000"])), "到手"), "6,720.00")
        let m = try XCTUnwrap(parse("劳务报酬 8000 个税")); XCTAssertEqual(m.tool, .tax); XCTAssertEqual(m.values["mode"], "labor"); XCTAssertEqual(m.output.answer, "预扣个税 1,280.00 元")
        XCTAssertEqual(try XCTUnwrap(parse("劳务费3万个税")).output.answer, "预扣个税 5,200.00 元")
        XCTAssertNil(ToolEngine.issues(.tax, values: ["mode": "labor", "labor": "8000"], ctx: ctx())["labor"])
        XCTAssertEqual(ToolEngine.issues(.tax, values: ["mode": "labor", "labor": "abc"], ctx: ctx())["labor"], "劳务报酬要是数字，单位元")
    }

    func testAnnualReconcile() throws {
        let base = ["mode": "annual", "income": "300000", "annualIns": "52500", "annualSpecial": "24000", "prepaid": "20000"]
        let a = try XCTUnwrap(compute(.tax, base))
        XCTAssertEqual(a.answer, "应退税 4,220.00 元"); XCTAssertEqual(line(a, "应纳税所得额"), "163,500.00"); XCTAssertEqual(line(a, "综合所得应缴个税"), "15,780.00"); XCTAssertEqual(a.copyPlain, "-4220.00")
        XCTAssertEqual(try XCTUnwrap(compute(.tax, base.merging(["income": "240000", "annualIns": "42000", "prepaid": "12000"]) { $1 })).answer, "应退税 3,120.00 元")
        let b = try XCTUnwrap(compute(.tax, base.merging(["annualBonus": "60000", "prepaid": "30000"]) { $1 }))
        XCTAssertEqual(b.answer, "应退税 8,430.00 元"); XCTAssertEqual(line(b, "全年应缴合计"), "21,570.00")
        let owe = try XCTUnwrap(compute(.tax, base.merging(["prepaid": "10000"]) { $1 })); XCTAssertEqual(owe.answer, "应补税 5,780.00 元")
        let m = try XCTUnwrap(parse("年度汇算 全年收入30万 五险一金5.25万 专项2.4万 已预缴2万"))
        XCTAssertEqual(m.values["mode"], "annual"); XCTAssertEqual(m.output.answer, "应退税 4,220.00 元")
        let short = try XCTUnwrap(parse("汇算 收入30万 已预缴2万"))
        XCTAssertEqual(short.output.alternatives.first?.answer, "五险一金、专项附加扣除没写的，按 0 算")
        XCTAssertEqual(ToolParser.partial("汇算 收入30万", ctx: ctx())?.reason, "全年已预缴的个税要写上，没有就填 0")
        XCTAssertTrue(a.notes.contains { $0.hasPrefix("规则生效期：") && $0.contains("个税年度汇算") })
    }

    func testTaxRulesNotes() throws {
        let bonus = try XCTUnwrap(compute(.tax, ["mode": "bonus", "bonus": "60000"]))
        XCTAssertTrue(bonus.notes.contains { $0.contains("年终奖单独计税 2022-01-01 ~ 2027-12-31") }, "\(bonus.notes)")
        XCTAssertFalse(bonus.notes.contains { $0.hasPrefix("规则可能已更新") })
        let late = try XCTUnwrap(ToolEngine.compute(.tax, values: ["mode": "bonus", "bonus": "60000"], ctx: ctx(2028, 2, 1)))
        XCTAssertTrue(late.notes.contains { $0.hasPrefix("规则可能已更新") && $0.contains("年终奖单独计税") }, "\(late.notes)")
        let salary = try XCTUnwrap(compute(.tax, ["mode": "salary", "salary": "50000"]))
        XCTAssertTrue(salary.notes.contains { $0.hasPrefix("规则可能已更新") && $0.contains("五险一金缴费基数上限") }, "社保基数上限 2026-06-30 已过：\(salary.notes)")
    }

    // MARK: 日期：星期几 / 第几周 / 相对说法（A17，verify_023.py）

    func testWeekdayAndWeekNumber() throws {
        func ans(_ q: String) -> String? { parse(q)?.output.answer }
        XCTAssertEqual(ans("今天第几周"), "第 44 周"); XCTAssertEqual(ans("今天是今年第几天"), "今年第 302 天"); XCTAssertEqual(ans("2026-12-25 是星期几"), "星期五")
        XCTAssertEqual(ans("12月25日是星期几"), "星期五"); XCTAssertEqual(ans("明天是星期几"), "星期五"); XCTAssertEqual(ans("2027-01-01是第几周"), "2026 年第 53 周", "ISO 周年跨年")
        XCTAssertEqual(ans("2024-12-30 第几周"), "2025 年第 1 周"); XCTAssertEqual(ans("2024-02-29是周几"), "星期四")
        XCTAssertEqual(ans("下周五是几号"), "2026-11-06 星期五"); XCTAssertEqual(ans("本周日是几号"), "2026-11-01 星期日"); XCTAssertEqual(ans("上周一是几号"), "2026-10-19 星期一")
        XCTAssertEqual(ans("周五是几号"), "2026-10-30 星期五", "只写周几：今天或之后最近的那天"); XCTAssertEqual(ans("下个月底是几号"), "2026-11-30 星期一")
        let m = try XCTUnwrap(parse("今天第几周"))
        XCTAssertEqual(m.tool, .date); XCTAssertEqual(m.values["mode"], "weekday"); XCTAssertEqual(m.output.copyPlain, "44")
        XCTAssertEqual(line(m.output, "星期"), "星期四"); XCTAssertEqual(line(m.output, "今年第几天"), "第 302 天（今年还剩 63 天）")
        XCTAssertEqual(m.output.summary, "2026-10-29 星期四 · 第 44 周 · 今年第 302 天")
        // 月底还有几天 / 年底还有几天
        XCTAssertEqual(ans("月底还有几天"), "2 天"); XCTAssertEqual(ans("年底还有多少天"), "63 天"); XCTAssertEqual(ans("到下周五还有几天"), "8 天")
        // 原有说法不受影响
        XCTAssertEqual(ans("100天后是几号"), "2027-02-06 周六"); XCTAssertEqual(parse("今天+90天")?.values["mode"], "add")
        XCTAssertNil(parse("你好是星期几吗哈哈哈")); XCTAssertEqual(ans("第几周"), "第 44 周", "只问第几周就是今天")
    }

    func testWeekdayWindowFields() {
        let o = compute(.date, ["mode": "weekday", "on": "2026-12-25", "ask": "date"])
        XCTAssertEqual(o?.answer, "2026-12-25 星期五")
        XCTAssertEqual(ToolEngine.issues(.date, values: ["mode": "weekday", "on": "xx"], ctx: ctx())["on"], "日期不对，写成 2026-10-29 这样")
        XCTAssertTrue(ToolEngine.fields(.date, values: ["mode": "weekday"], ctx: ctx()).contains { $0.id == "ask" })
    }

    // MARK: 折扣：中文折数、反推几折、满减（A22）

    func testDiscountFoldsAndFullCut() throws {
        func ans(_ q: String) -> String? { parse(q)?.output.answer }
        XCTAssertEqual(ans("200打八折"), "160"); XCTAssertEqual(ans("200 八五折"), "170"); XCTAssertEqual(ans("原价200 九五折"), "190"); XCTAssertEqual(ans("200 半价"), "100"); XCTAssertEqual(ans("200 对折"), "100")
        // 反推几折
        XCTAssertEqual(ans("原价200 现价160 打几折"), "8 折"); XCTAssertEqual(ans("200 现价 160 几折"), "8 折"); XCTAssertEqual(ans("200降到160是几折"), "8 折")
        XCTAssertEqual(ans("原价299 现价199 是几折"), "6.66 折"); XCTAssertEqual(ans("原价100现价85打几折"), "8.5 折")
        let f = try XCTUnwrap(parse("原价200 现价160 打几折")); XCTAssertEqual(f.output.copyPlain, "8"); XCTAssertEqual(line(f.output, "便宜了"), "20%")
        XCTAssertNil(parse("原价100 现价200 打几折"), "现价比原价高不是打折")
        // 满减
        let a = try XCTUnwrap(parse("满300减50 买800")); XCTAssertEqual(a.values["mode"], "fullcut"); XCTAssertEqual(a.output.answer, "750"); XCTAssertEqual(line(a.output, "相当于"), "9.38 折")
        XCTAssertEqual(ans("800 满300减50"), "750"); XCTAssertEqual(ans("每满100减10 850"), "770"); XCTAssertEqual(ans("满300减50 买300"), "250")
        XCTAssertEqual(ans("满300减50 买200"), "200", "没到门槛"); XCTAssertTrue(parse("满300减50 买200")!.output.notes.first?.contains("还差 100 元") == true)
        XCTAssertEqual(ans("满300减50 相当于几折"), "250"); XCTAssertEqual(line(try XCTUnwrap(parse("满300减50 相当于几折")).output, "相当于"), "8.33 折", "按刚好满 300 算")
        XCTAssertEqual(ToolEngine.issues(.percent, values: ["mode": "fullcut", "thr": "50", "cut": "60"], ctx: ctx())["cut"], "减的钱要小于门槛")
        XCTAssertEqual(ToolEngine.issues(.percent, values: ["mode": "foldOf", "a": "100", "b": "200"], ctx: ctx())["b"], "现价比原价还高，不是打折")
        XCTAssertEqual(try XCTUnwrap(compute(.percent, ["mode": "fullcut", "a": "850", "thr": "100", "cut": "10", "every": "1"])).answer, "770")
        XCTAssertNil(parse("满减")); XCTAssertNil(parse("满分100"))
    }

    // MARK: 自由计算：合计与复制全部（A9）/ 汇率常用币种（A10）

    func testScratchPadTotals() {
        let r = ScratchPad.evaluate("// 报销\n打车 =  35.5\n12.5\n100\n合计\n\n20\n30\nsum\nsum\n")
        XCTAssertEqual(r.map(\.result), [nil, "35.5", "12.5", "100", "148", nil, "20", "30", "50", nil, nil])
        XCTAssertTrue(r[4].isTotal)
        XCTAssertEqual(ScratchPad.evaluate("10\n20\nTotal\nans*2").map(\.result), ["10", "20", "30", "60"], "合计之后 ans 是合计")
        XCTAssertEqual(ScratchPad.evaluate("合计").map(\.result), [nil], "上面没有数就没有合计")
        let u = ScratchPad.evaluate("5 km 转 mi\n10 km 转 mi\n合计")
        XCTAssertEqual(u[2].unit, "mi"); XCTAssertEqual(u[2].result, Calculator.format(u[0].value! + u[1].value!) + " mi")
        XCTAssertEqual(ScratchPad.allResults(ScratchPad.evaluate("1+1\n\n3*3\n合计")), "2\n9\n9")
    }

    func testCalcPadCopyAll() {
        let name = "zapthen.c23.calc.\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: name)!
        defer { suite.removePersistentDomain(forName: name) }
        let m = CalcPadModel(store: CalcPadStore(defaults: suite), initialText: "35\n65\n合计")
        var copied = ""
        m.onCopy = { copied = $0 }
        XCTAssertTrue(m.copyAll()); XCTAssertEqual(copied, "35\n65\n100")
        XCTAssertFalse(CalcPadModel(store: CalcPadStore(defaults: suite), initialText: "// 空").copyAll())
    }

    func testFXCommonCurrencies() throws {
        let name = "zapthen.c23.fx.\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: name)!
        defer { suite.removePersistentDomain(forName: name) }
        let store = FXCommonStore(defaults: suite)
        XCTAssertEqual(store.codes, ["CNY", "USD", "EUR", "JPY", "HKD", "GBP"]); XCTAssertFalse(store.isCustom)
        store.set(["THB", "KRW", "XXX", "THB", "SGD"])
        XCTAssertEqual(store.codes, ["THB", "KRW", "SGD"]); XCTAssertTrue(store.isCustom)
        store.toggle("KRW"); XCTAssertEqual(store.codes, ["THB", "SGD"])
        store.toggle("USD"); XCTAssertEqual(store.codes, ["THB", "SGD", "USD"])
        var c = ctx(); c.fxCommon = store.codes
        let out = try XCTUnwrap(ToolParser.parse("100美元换多少人民币", ctx: c)?.output)
        XCTAssertEqual(out.alternatives.map(\.label), ["THB", "SGD"], "排掉已经出现的美元")
        let rows = PanelSearch.run(query: "100美元换多少人民币", sources: PanelSearchSources(toolContext: c))
        XCTAssertEqual(rows.first?.extraLines.count, 2)
        store.reset(); XCTAssertEqual(store.codes.first, "CNY")
        var wide = ctx(); wide.fxCommon = ["EUR", "JPY", "HKD", "GBP", "KRW", "THB"]
        XCTAssertEqual(ToolParser.parse("100美元换多少人民币", ctx: wide)?.output.alternatives.count, 6, "窗口里全列，面板里只取前 3")
        XCTAssertEqual(PanelSearch.run(query: "100美元换多少人民币", sources: PanelSearchSources(toolContext: wide)).first?.extraLines.count, 3)
    }

    // MARK: 历史与常用（A3）

    func suite() -> (UserDefaults, () -> Void) {
        let name = "zapthen.c23.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        return (d, { d.removePersistentDomain(forName: name) })
    }

    func testHistoryStoreRecordsDedupesAndLimits() {
        let (d, done) = suite(); defer { done() }
        let h = ToolHistoryStore(defaults: d)
        let t0 = Date(timeIntervalSince1970: 1_000)
        h.record(.mortgage, values: ["amount": "300", "years": "30"], now: t0)
        h.record(.fx, values: ["amount": "100", "from": "USD", "to": "CNY"], now: t0 + 1)
        h.record(.mortgage, values: ["amount": "300", "years": "30", "assumed": "wan"], now: t0 + 2)       // assumed 不算参数：和第一条同一条
        XCTAssertEqual(h.history().map(\.tool), [.mortgage, .fx], "同样参数只留一条，挪到最前")
        for i in 0..<60 { h.record(.percent, values: ["a": "\(i)", "b": "8"], now: t0 + Double(10 + i)) }
        XCTAssertEqual(h.recent(.percent).count, 50, "每个工具最多 50 条"); XCTAssertEqual(h.recent(.percent).first?.values["a"], "59")
        XCTAssertEqual(h.recent(.mortgage).count, 1, "别的工具不受影响")
        h.record(.calc, values: ["x": "1"]); XCTAssertTrue(h.recent(.calc).isEmpty, "自由计算不记")
        h.isEnabled = false
        h.record(.rmb, values: ["amount": "1"]); XCTAssertTrue(h.recent(.rmb).isEmpty, "关了不再记"); XCTAssertEqual(h.recent(.percent).count, 50, "已有的保留")
        h.clearHistory(); XCTAssertTrue(h.history().isEmpty)
        XCTAssertTrue(ToolHistoryStore(defaults: UserDefaults(suiteName: "zapthen.c23.never")!).isEnabled, "默认开")
    }

    func testFavoritesAndShortcuts() throws {
        let (d, done) = suite(); defer { done() }
        let h = ToolHistoryStore(defaults: d)
        let v = ["amount": "300", "years": "30", "crate": "3.5"]
        XCTAssertTrue(h.addFavorite(.mortgage, values: v, name: "我的房贷"))
        XCTAssertTrue(h.isFavorite(.mortgage, values: v)); XCTAssertFalse(h.isFavorite(.mortgage, values: ["amount": "200"]))
        h.record(.mortgage, values: v); h.record(.tax, values: ["mode": "salary", "salary": "20000"])
        let favs = h.favoriteShortcuts(ctx: ctx()); XCTAssertEqual(favs.count, 1)
        XCTAssertEqual(favs[0].title, "我的房贷"); XCTAssertEqual(favs[0].answer, "13,471.34 元/月"); XCTAssertEqual(favs[0].plain, "13471.34")
        let recents = h.recentShortcuts(ctx: ctx())
        XCTAssertEqual(recents.map(\.tool), [.tax], "已经在常用里的不重复列在最近")
        XCTAssertTrue(recents[0].title.hasPrefix("个税计算器 · "), recents[0].title)
        // 没加载的工具不出现
        var only = ctx(); only.enabled = [.tax]
        XCTAssertTrue(h.favoriteShortcuts(ctx: only).isEmpty); XCTAssertEqual(h.recentShortcuts(ctx: only).count, 1)
        h.rename(id: h.favorites()[0].id, to: "房贷A"); XCTAssertEqual(h.favoriteShortcuts(ctx: ctx()).first?.title, "房贷A")
        h.removeFavorite(.mortgage, values: v); XCTAssertTrue(h.favorites().isEmpty)
        for i in 0..<ToolHistoryStore.favoriteLimit { XCTAssertTrue(h.addFavorite(.percent, values: ["a": "\(i)", "b": "8"], name: nil)) }
        XCTAssertFalse(h.addFavorite(.percent, values: ["a": "999", "b": "8"], name: nil), "最多 20 个")
    }

    func testEntryModelShowsFavoritesAndRecents() throws {
        let (d, done) = suite(); defer { done() }
        let h = ToolHistoryStore(defaults: d)
        h.addFavorite(.mortgage, values: ["amount": "300", "years": "30", "crate": "3.5"], name: "我的房贷")
        h.record(.fx, values: ["amount": "100", "from": "USD", "to": "CNY"])
        var inputs = EntryInputs(pinned: [PinnedEntry(kind: .url, name: "示例站点", value: "https://example.com")])
        inputs.toolFavorites = h.favoriteShortcuts(ctx: ctx()); inputs.toolRecents = h.recentShortcuts(ctx: ctx())
        let m = EntryModel(inputs)
        XCTAssertEqual(m.sections.map(\.label), ["我的常用", "最近算过", "常用入口"])
        XCTAssertEqual(m.rows.map(\.zone), [.toolFavorite, .toolRecent, .pinned])
        XCTAssertEqual(m.rows[0].title, "我的房贷"); XCTAssertEqual(m.rows[0].detail, "13,471.34 元/月")
        if case .toolRecent(let sc) = m.rows[1].command { XCTAssertEqual(sc.tool, .fx) } else { XCTFail("不是最近算过") }
        XCTAssertEqual(m.rows[2].digit, 3)
        XCTAssertEqual(EntryModel(EntryInputs()).sections.count, 0, "没有就不出现")
    }

    func testWindowModelRecordsOnCopyAndFavorite() throws {
        let (d, done) = suite(); defer { done() }
        let ps = ToolPluginStore(defaults: d); ps.set(.mortgage, true); ps.set(.percent, true)
        let model = ToolsWindowModel(store: ToolsPrefsStore(defaults: d), calc: CalcPadModel(store: CalcPadStore(defaults: d), initialText: ""), plugins: ToolPluginsModel(store: ps),
                                     history: ToolHistoryStore(defaults: d), context: { self.ctx() })
        var copied: [String] = [], favSaved: [ToolID] = [], used = 0
        model.onCopy = { copied.append($0) }; model.onFavoriteSaved = { favSaved.append($0) }; model.onHistoryUsed = { used += 1 }
        model.open(.mortgage, values: ["amount": "300", "years": "30", "crate": "3.5"])
        XCTAssertTrue(model.recentShortcuts.isEmpty, "只是打开不算用过")
        model.copyAnswer()
        XCTAssertEqual(copied, ["13471.34"]); XCTAssertEqual(model.recentShortcuts.count, 1); XCTAssertEqual(model.recentShortcuts[0].answer, "13,471.34 元/月")
        XCTAssertFalse(model.isFavorite)
        XCTAssertTrue(model.toggleFavorite(name: "我的房贷"))
        XCTAssertTrue(model.isFavorite); XCTAssertEqual(favSaved, [.mortgage]); XCTAssertEqual(model.favoriteShortcuts.first?.title, "我的房贷")
        // 换个工具再从常用里点回来
        model.open(.percent, values: ["mode": "discount", "a": "200", "b": "8"])
        XCTAssertEqual(model.selected, .percent)
        model.apply(try XCTUnwrap(model.favoriteShortcuts.first))
        XCTAssertEqual(model.selected, .mortgage); XCTAssertEqual(model.output?.answer, "13,471.34 元/月"); XCTAssertEqual(used, 1)
        XCTAssertTrue(model.toggleFavorite(), "再点一次取消"); XCTAssertFalse(model.isFavorite); XCTAssertTrue(model.favoriteShortcuts.isEmpty)
        model.clearHistory(); XCTAssertTrue(model.recentShortcuts.isEmpty)
    }

    func testPanelSaveFavoriteKey() {
        let home = PanelHomeModel(entry: EntryModel(EntryInputs()), sources: PanelSearchSources(toolContext: ctx()))
        var saved: SearchRow?
        home.onSaveFavorite = { row, _ in saved = row }
        XCTAssertFalse(home.handle(HomeKey(keyCode: 2, command: true)), "没打字不处理")
        home.query = "12*3"
        XCTAssertFalse(home.handle(HomeKey(keyCode: 2, command: true)), "算式行不能存常用")
        home.query = "房贷 300万 30年 3.5%"
        XCTAssertTrue(home.handle(HomeKey(keyCode: 2, command: true)))
        if case .toolResult(let tool, _, _) = saved?.command { XCTAssertEqual(tool, .mortgage) } else { XCTFail("没存到") }
        XCTAssertFalse(home.handle(HomeKey(keyCode: 2, command: false)))
    }

    func testHistoryTelemetry() {
        let evs: [TelemetryEvent] = [.toolHistoryUsed(source: .panelRecent), .toolHistoryUsed(source: .panelFavorite), .toolHistoryUsed(source: .windowMenu),
                                     .toolFavoriteSaved(tool: .mortgage, via: .panel), .toolFavoriteSaved(tool: .tax, via: .window),
                                     .timerStarted(kind: .pomodoro), .randomUsed(kind: .draw), .wordCountUsed(via: .panel), .settingChange(field: .toolHistory, value: "off")]
        for e in evs { XCTAssertTrue(Set(e.properties.keys).isSubset(of: TelemetryEvent.allowedKeys[e.name] ?? []), e.name) }
        XCTAssertEqual(TelemetryEvent.toolHistoryUsed(source: .panelRecent).properties["source"] as? String, "panel_recent")
        XCTAssertEqual(TelemetryEvent.timerStarted(kind: .countdown).properties.count, 1, "只记类型")
        XCTAssertEqual(TelemetryEvent.randomUsed(kind: .coin).properties["kind"] as? String, "coin")
    }

    // MARK: 随机（verify_023.py 的 SplitMix64 独立重算）

    func testRandomIsReproducibleBySeed() throws {
        func out(_ v: [String: String]) -> ToolOutput? { compute(.random, v) }
        XCTAssertEqual(out(["kind": "number", "min": "1", "max": "100", "count": "5", "seed": "42"])?.answer, "14, 92, 59, 65, 51")
        XCTAssertEqual(out(["kind": "dice", "dice": "2", "sides": "6", "seed": "42"])?.answer, "4"); XCTAssertEqual(out(["kind": "dice", "dice": "2", "sides": "6", "seed": "42"])?.lines.first?.value, "2 + 2")
        XCTAssertEqual(out(["kind": "coin", "coins": "3", "seed": "42"])?.summary, "抛 3 次硬币 → 反面 反面 正面")
        XCTAssertEqual(out(["kind": "draw", "options": "A B C D E", "drawCount": "2", "seed": "7"])?.answer, "C、A")
        XCTAssertEqual(out(["kind": "number", "min": "1", "max": "10", "count": "5", "unique": "1", "seed": "5"])?.answer, "9, 5, 4, 10, 2")
        XCTAssertEqual(out(["kind": "number", "min": "1", "max": "100", "seed": "42"])?.answer, "14", "同 seed 同结果")
        XCTAssertNotEqual(out(["kind": "number", "min": "1", "max": "100", "seed": "43"])?.answer, "14")
        // seed 为 0：用此刻时间，不同时刻结果不同
        XCTAssertNotEqual(compute(.random, ["seed": "0"])?.answer, ToolEngine.compute(.random, values: ["seed": "0"], ctx: ctx(2026, 11, 3))?.answer)
        // 边界
        XCTAssertNil(out(["kind": "number", "min": "5", "max": "1"])); XCTAssertNil(out(["kind": "number", "min": "1", "max": "3", "count": "5", "unique": "1"]))
        XCTAssertEqual(out(["kind": "number", "min": "7", "max": "7", "count": "3"])?.answer, "7, 7, 7"); XCTAssertNil(out(["kind": "draw", "options": "只有一个"]))
        let dec = try XCTUnwrap(out(["kind": "number", "min": "0.5", "max": "1.5", "seed": "42"]))
        XCTAssertTrue((0.5...1.5).contains(Double(dec.answer)!), dec.answer)
        // 统计性质：1000 次骰子每个点数都出现，且均匀度合理
        var counts = [Int](repeating: 0, count: 6)
        for i in 1...1000 { counts[Int(compute(.random, ["kind": "dice", "dice": "1", "sides": "6", "seed": String(i)])!.answer)! - 1] += 1 }
        XCTAssertTrue(counts.allSatisfy { $0 > 120 && $0 < 220 }, "\(counts)")
        // 窗口出错说原因
        XCTAssertEqual(ToolEngine.issues(.random, values: ["kind": "draw", "options": "A"], ctx: ctx())["options"], "至少写两个选项，用空格或逗号隔开")
        XCTAssertEqual(ToolEngine.issues(.random, values: ["kind": "number", "min": "1", "max": "3", "count": "5", "unique": "1"], ctx: ctx())["count"], "范围里只有 3 个数，抽不了这么多不重复的")
    }

    func testRandomSentences() throws {
        func m(_ q: String) -> ToolMatch? { parse(q) }
        XCTAssertEqual(m("随机数 1-100")?.values["max"], "100"); XCTAssertEqual(m("随机数 1-100")?.values["kind"], "number")
        XCTAssertEqual(m("随机 5 到 20")?.values["min"], "5"); XCTAssertEqual(m("1到10的随机数")?.values["max"], "10"); XCTAssertEqual(m("随机5个1-100不重复")?.values["unique"], "1")
        XCTAssertEqual(m("random number 1-6")?.values["max"], "6"); XCTAssertEqual(m("随机数")?.values["max"], "100", "只写随机数：1～100")
        XCTAssertEqual(m("抛硬币")?.values["kind"], "coin"); XCTAssertEqual(m("扔3次硬币")?.values["coins"], "3"); XCTAssertEqual(m("flip a coin")?.values["kind"], "coin")
        XCTAssertEqual(m("掷骰子")?.values["dice"], "1"); XCTAssertEqual(m("掷2个骰子")?.values["dice"], "2"); XCTAssertEqual(m("3d6")?.values["sides"], "6"); XCTAssertEqual(m("3d6")?.values["dice"], "3")
        XCTAssertEqual(m("d20")?.values["sides"], "20"); XCTAssertEqual(m("掷两个骰子")?.values["dice"], "2")
        let d = try XCTUnwrap(m("抽签 火锅 烧烤 日料")); XCTAssertEqual(d.values["kind"], "draw"); XCTAssertEqual(d.values["options"], "火锅 烧烤 日料"); XCTAssertTrue(["火锅", "烧烤", "日料"].contains(d.output.answer))
        XCTAssertEqual(m("帮我选一个 火锅,烧烤，日料")?.values["options"], "火锅 烧烤 日料"); XCTAssertEqual(m("随机选 A B C D 抽2个")?.values["drawCount"], "2")
        XCTAssertNil(m("抽签")); XCTAssertNil(m("抽签 只有一个")); XCTAssertNil(m("随便聊聊")); XCTAssertNil(m("d")); XCTAssertNil(m("硬币和纸币的区别是什么我不知道呢"))
        // 展开到窗口：seed 在 values 里，结果不变
        let a = try XCTUnwrap(m("随机数 1-100")); XCTAssertEqual(compute(.random, a.values)?.answer, a.output.answer)
        // 没加载就不出现
        var off = ctx(); off.enabled = []
        XCTAssertNil(ToolParser.parse("抛硬币", ctx: off)); XCTAssertNil(ToolParser.parse("字数 你好世界", ctx: off))
    }

    // MARK: 字数统计（verify_023.py）

    func testWordCount() throws {
        let a = try XCTUnwrap(compute(.wordcount, ["text": "你好，世界！Hello world 2026 年有 3.5 万人。"]))
        XCTAssertEqual(a.answer, "12 字"); XCTAssertEqual(line(a, "中文字数"), "8"); XCTAssertEqual(line(a, "英文词数"), "4"); XCTAssertEqual(line(a, "字符数（含空格）"), "33"); XCTAssertEqual(line(a, "字符数（不含空格）"), "28")
        XCTAssertEqual(a.copyPlain, "12")
        let b = try XCTUnwrap(compute(.wordcount, ["text": "第一段 abc\n\n第二段 It's well-known.\n"]))
        XCTAssertEqual(b.answer, "9 字"); XCTAssertEqual(line(b, "行数"), "3"); XCTAssertEqual(line(b, "段落数"), "2"); XCTAssertEqual(line(b, "字符数（含空格）"), "27"); XCTAssertEqual(line(b, "字符数（不含空格）"), "24")
        XCTAssertNil(compute(.wordcount, ["text": ""])); XCTAssertEqual(ToolEngine.issues(.wordcount, values: ["text": ""], ctx: ctx())["text"], "先粘贴要统计的文字")
        // 面板：关键词 + 文字，文字可以超过 80 字
        let m = try XCTUnwrap(parse("字数 你好世界 abc")); XCTAssertEqual(m.tool, .wordcount); XCTAssertEqual(m.output.answer, "5 字")
        let long = String(repeating: "中", count: 200)
        XCTAssertEqual(parse("字数统计 " + long)?.output.answer, "200 字"); XCTAssertEqual(parse("wc hello world")?.output.answer, "2 字"); XCTAssertEqual(parse("数字数 一二三四五")?.output.answer, "5 字")
        XCTAssertNil(parse("字数")); XCTAssertNil(parse("字数是什么意思"), "关键词后面要有空格或冒号才算命令")
        // 只写关键词：用剪贴板里的字
        var src = PanelSearchSources(toolContext: ctx()); src.clipboardText = "剪贴板里有八个汉字加abc"
        let rows = PanelSearch.run(query: "字数统计", sources: src)
        XCTAssertEqual(rows.first?.kind, .tool); XCTAssertEqual(rows.first?.title, "11 字"); XCTAssertTrue(rows.first?.detail.hasPrefix("剪贴板里的文字") == true)
        src.clipboardText = nil; XCTAssertNotEqual(PanelSearch.run(query: "字数统计", sources: src).first?.kind, .tool, "剪贴板没有文字：不出结果行")
        // 选中文字：小条动作
        let tool = DevToolRunner.run(.wordCount, text: "这是一段选中的文字，一共有这么多字。")
        XCTAssertEqual(tool?.primary, "16 字")
        XCTAssertTrue(DevToolDetector.inject(into: [.copy], text: String(repeating: "字", count: 30), enabled: [.wordcount]).contains(.tool(.wordCount)))
        XCTAssertFalse(DevToolDetector.inject(into: [.copy], text: String(repeating: "字", count: 30), enabled: []).contains(.tool(.wordCount)), "没加载不出")
        XCTAssertFalse(DevToolDetector.inject(into: [.copy], text: "短文字", enabled: [.wordcount]).contains(.tool(.wordCount)))
        // 窗口不存文字
        XCTAssertTrue(ToolEngine.volatileFields[.wordcount]?.contains("text") == true)
        let (d, done) = suite(); defer { done() }
        let h = ToolHistoryStore(defaults: d); h.record(.wordcount, values: ["text": "私人"]); h.record(.random, values: ["kind": "coin"])
        XCTAssertTrue(h.history().isEmpty); XCTAssertFalse(h.addFavorite(.wordcount, values: ["text": "私人"], name: nil))
    }

    func testNewPluginsDefaultOff() {
        let (d, done) = suite(); defer { done() }
        ToolPluginStore.testOverride = nil; defer { ToolPluginStore.testOverride = Set(ToolPlugin.allCases) }
        let store = ToolPluginStore(defaults: d)
        XCTAssertEqual(store.enabled, [.packs], "默认只有「趣味与在线小工具」加载（0.53.0），其余一个都不加载")
        XCTAssertTrue([ToolPlugin.random, .wordcount, .timer].allSatisfy { ToolPlugin.allCases.contains($0) })
        XCTAssertTrue(ToolPlugin.daily.contains(.random) && ToolPlugin.daily.contains(.wordcount)); XCTAssertFalse(ToolPlugin.daily.contains(.timer)); XCTAssertEqual(ToolPlugin.timerGroup, [.timer])
        XCTAssertFalse(ToolPlugin.developer.contains(.timer))
        // 没加载：面板、入口都没有
        let none = ToolContext(now: ctx().now, timeZone: tz, language: "zh-Hans", enabled: [])
        for q in ["抛硬币", "随机数 1-100", "字数 你好", "计时器", "倒计时 5分钟", "番茄钟", "抽签 a b"] {
            XCTAssertTrue(PanelSearch.run(query: q, sources: PanelSearchSources(toolContext: none)).filter { [.tool, .toolOpen].contains($0.kind) }.isEmpty, q)
        }
        let on = ToolContext(now: ctx().now, timeZone: tz, language: "zh-Hans", enabled: [.random])
        XCTAssertTrue(PanelSearch.run(query: "随机数", sources: PanelSearchSources(toolContext: on)).contains { $0.kind == .tool || $0.kind == .toolOpen })
        XCTAssertFalse(ToolsWindowModel(store: ToolsPrefsStore(defaults: d), calc: CalcPadModel(store: CalcPadStore(defaults: d), initialText: ""), plugins: ToolPluginsModel(store: store), history: ToolHistoryStore(defaults: d), context: { self.ctx() }).visibleOrder.contains(.random))
    }

    // MARK: 计时器

    func testTimerParser() {
        func spec(_ q: String) -> TimerSpec? { TimerParser.parse(q) }
        XCTAssertEqual(spec("倒计时 5分钟"), TimerSpec(kind: .countdown, seconds: 300)); XCTAssertEqual(spec("倒计时五分钟"), TimerSpec(kind: .countdown, seconds: 300))
        XCTAssertEqual(spec("25分钟计时"), TimerSpec(kind: .countdown, seconds: 1500)); XCTAssertEqual(spec("5分钟后提醒我"), TimerSpec(kind: .countdown, seconds: 300))
        XCTAssertEqual(spec("倒计时 1小时30分"), TimerSpec(kind: .countdown, seconds: 5400)); XCTAssertEqual(spec("倒计时90秒"), TimerSpec(kind: .countdown, seconds: 90))
        XCTAssertEqual(spec("半小时后叫我"), TimerSpec(kind: .countdown, seconds: 1800)); XCTAssertEqual(spec("倒计时一个半小时"), TimerSpec(kind: .countdown, seconds: 5400))
        XCTAssertEqual(spec("timer 10 min"), TimerSpec(kind: .countdown, seconds: 600)); XCTAssertEqual(spec("countdown 2h"), TimerSpec(kind: .countdown, seconds: 7200))
        XCTAssertEqual(spec("秒表"), TimerSpec(kind: .stopwatch)); XCTAssertEqual(spec("stopwatch"), TimerSpec(kind: .stopwatch))
        XCTAssertEqual(spec("番茄钟"), TimerSpec(kind: .pomodoro, seconds: nil)); XCTAssertEqual(spec("番茄钟 30分钟"), TimerSpec(kind: .pomodoro, seconds: 1800))
        XCTAssertEqual(spec("番茄钟")?.title, "番茄钟 25 分钟"); XCTAssertEqual(spec("倒计时 5分钟")?.title, "倒计时 5 分钟"); XCTAssertEqual(spec("倒计时1小时30分")?.title, "倒计时 1 小时 30 分钟")
        XCTAssertNil(spec("倒计时")); XCTAssertNil(spec("计时器")); XCTAssertNil(spec("倒计时 0分钟")); XCTAssertNil(spec("提醒我开会")); XCTAssertNil(spec("5分钟")); XCTAssertNil(spec("倒计时 48小时"))
    }

    func testTimerSessionMath() throws {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var c = TimerSession(spec: TimerSpec(kind: .countdown, seconds: 300), now: t0)
        XCTAssertEqual(c.display(at: t0), "05:00"); XCTAssertEqual(c.display(at: t0 + 61), "03:59"); XCTAssertEqual(c.remaining(at: t0 + 299.4), 1); XCTAssertFalse(c.isDone(at: t0 + 299)); XCTAssertTrue(c.isDone(at: t0 + 300))
        c.pause(at: t0 + 100)
        XCTAssertEqual(c.display(at: t0 + 500), "03:20", "暂停时读数不动"); XCTAssertFalse(c.isDone(at: t0 + 9999), "暂停中不会到点")
        c.resume(at: t0 + 500)
        XCTAssertEqual(c.display(at: t0 + 500), "03:20"); XCTAssertEqual(c.display(at: t0 + 600), "01:40"); XCTAssertTrue(c.isDone(at: t0 + 700))
        let w = TimerSession(spec: TimerSpec(kind: .stopwatch), now: t0)
        XCTAssertEqual(w.display(at: t0 + 3725), "1:02:05"); XCTAssertNil(w.remaining(at: t0)); XCTAssertFalse(w.isDone(at: t0 + 99999))
        // 番茄钟：专注 25 → 休息 5 → 专注 → … 第 4 轮后长休息 15；接着上一段的终点走
        var p = TimerSession(spec: TimerSpec(kind: .pomodoro), now: t0)
        XCTAssertEqual(p.phase, .focus); XCTAssertEqual(p.duration, 1500); XCTAssertEqual(p.phaseTitle, "专注 · 第 1 轮")
        var seen: [(PomodoroPhase, Int, Int)] = []
        for _ in 0..<8 { seen.append((p.phase, p.round, p.duration)); p = try XCTUnwrap(p.nextPhase()) }
        XCTAssertEqual(seen.map(\.0), [.focus, .shortBreak, .focus, .shortBreak, .focus, .shortBreak, .focus, .longBreak])
        XCTAssertEqual(seen.map(\.2), [1500, 300, 1500, 300, 1500, 300, 1500, 900]); XCTAssertEqual(seen.map(\.1), [1, 1, 2, 2, 3, 3, 4, 4])
        XCTAssertEqual(p.round, 5); XCTAssertEqual(p.phase, .focus); XCTAssertEqual(p.startedAt, t0 + Double(1500 * 4 + 300 * 3 + 900), "每一段从上一段终点接着走，不丢时间")
        XCTAssertEqual(c.finishText().title, "时间到"); XCTAssertEqual(TimerSession(spec: TimerSpec(kind: .pomodoro), now: t0).finishText().title, "该休息了")
        // 存取
        let (d, done) = suite(); defer { done() }
        let store = TimerStore(defaults: d)
        XCTAssertNil(store.load()); store.save(p); XCTAssertEqual(store.load(), p); store.save(nil); XCTAssertNil(store.load())
        XCTAssertEqual(TimerFormat.clock(0), "00:00"); XCTAssertEqual(TimerFormat.clock(3599), "59:59"); XCTAssertEqual(TimerFormat.clock(-5), "00:00")
    }

    func testTimerPanelRowsOnlyWhenLoaded() throws {
        func rows(_ q: String, enabled: Set<ToolPlugin> = [.timer], session: TimerSession? = nil) -> [SearchRow] {
            var src = PanelSearchSources(toolContext: ToolContext(now: ctx().now, timeZone: tz, language: "zh-Hans", enabled: enabled)); src.timerSession = session
            return PanelSearch.run(query: q, sources: src)
        }
        let r = rows("倒计时 5分钟")
        XCTAssertEqual(r.first?.title, "倒计时 5 分钟"); XCTAssertEqual(PanelSearch.topIndex(r), 0)
        if case .timerStart(let spec) = r.first?.command { XCTAssertEqual(spec.seconds, 300) } else { XCTFail("不是开始计时") }
        XCTAssertTrue(rows("倒计时 5分钟", enabled: []).allSatisfy { if case .timerStart = $0.command { return false }; return true }, "没加载：不出现")
        let quick = rows("番茄钟"); XCTAssertTrue(quick.contains { if case .timerStart(let s) = $0.command { return s.kind == .pomodoro }; return false })
        let hub = rows("计时器"); XCTAssertEqual(hub.filter { if case .timerStart = $0.command { return true }; return false }.count, 3, "搜工具名：列出三个快捷开始")
        var sess = TimerSession(spec: TimerSpec(kind: .countdown, seconds: 600), now: ctx().now)
        let running = rows("计时", session: sess)
        XCTAssertTrue(running.contains { if case .timerAction(.stop) = $0.command { return true }; return false })
        XCTAssertTrue(running.contains { if case .timerAction(.pause) = $0.command { return true }; return false })
        sess.pause(at: ctx().now)
        XCTAssertTrue(rows("计时", session: sess).contains { if case .timerAction(.resume) = $0.command { return true }; return false })
        XCTAssertFalse(rows("微信", session: sess).contains { if case .timerAction = $0.command { return true }; return false }, "别的搜索不带计时操作")
    }
}
