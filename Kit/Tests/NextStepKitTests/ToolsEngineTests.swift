import XCTest
@testable import NextStepKit

/// 0.20.0 小工具引擎：一句话解析器正反例、各工具数值、数据解析与兜底。纯逻辑：不联网（夹具 / 内置快照）、不碰剪贴板。
final class ToolsEngineTests: XCTestCase {
    let tz = TimeZone(identifier: "Asia/Shanghai")!

    /// 2026-10-29 12:00（北京时间）
    func ctx(_ y: Int = 2026, _ m: Int = 10, _ d: Int = 29, hour: Int = 12) -> ToolContext {
        var c = Calendar(identifier: .gregorian); c.timeZone = tz
        return ToolContext(now: c.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!, timeZone: tz, rates: .bundled, holidays: .bundled, language: "zh-Hans")
    }

    func match(_ s: String, _ c: ToolContext? = nil, file: StaticString = #filePath, line: UInt = #line) -> ToolMatch? {
        let m = ToolParser.parse(s, ctx: c ?? ctx())
        return m
    }

    func answer(_ s: String, _ tool: ToolID, _ c: ToolContext? = nil, file: StaticString = #filePath, line: UInt = #line) -> String? {
        guard let m = match(s, c) else { XCTFail("没识别出：\(s)", file: file, line: line); return nil }
        XCTAssertEqual(m.tool, tool, s, file: file, line: line)
        return m.output.answer
    }

    // MARK: 汇率

    func testFXExamplesAndVariants() {
        let c = ctx()
        let usdcny = c.rates.rate(from: "USD", to: "CNY")!
        let expect = Fmt.money(100 * usdcny) + " CNY"
        for s in ["100 美元", "100 usd to cny", "100 USD", "100美金", "100刀", "100 dollars to yuan", "100 美元 转 人民币", "100 美元等于多少人民币", "100 usd in cny", "100 美元多少钱"] {
            XCTAssertEqual(answer(s, .fx), expect, s)
        }
        let jpycny = c.rates.rate(from: "JPY", to: "CNY")!
        XCTAssertEqual(answer("5000 日元多少人民币", .fx), Fmt.money(5000 * jpycny) + " CNY")
        XCTAssertEqual(answer("$129", .fx), Fmt.money(129 * usdcny) + " CNY")
        XCTAssertEqual(answer("￥100", .fx), Fmt.money(100 * c.rates.rate(from: "CNY", to: "USD")!, 2) + " USD")
        let eurusd = c.rates.rate(from: "EUR", to: "USD")!
        XCTAssertEqual(answer("€200 in USD", .fx), Fmt.money(200 * eurusd) + " USD")
        XCTAssertEqual(answer("200欧元转日元", .fx), Fmt.money(200 * c.rates.rate(from: "EUR", to: "JPY")!, 0) + " JPY")     // 日元不带小数
        XCTAssertEqual(answer("1万 日元", .fx), Fmt.money(10_000 * jpycny) + " CNY")
        XCTAssertEqual(answer("100 人民币", .fx), Fmt.money(100 * c.rates.rate(from: "CNY", to: "USD")!) + " USD")
        let m = match("100 美元")!
        XCTAssertEqual(m.values["amount"], "100"); XCTAssertEqual(m.values["from"], "USD"); XCTAssertEqual(m.values["to"], "CNY")
        XCTAssertTrue(m.output.summary.contains("100 USD = "), m.output.summary)
        XCTAssertTrue(m.output.summary.contains("汇率 10-29"), m.output.summary)
    }

    func testFXNegatives() {
        for s in ["100", "100 m", "100 abc", "2026-12-25", "房贷", "usd", "美元", "100 美元 转 火星币", "1.5", "hello 100 usd"] { XCTAssertNotEqual(match(s)?.tool, .fx, s) }
        XCTAssertNil(match("100 美元 转 美元"))
    }

    func testFXStaleMark() {
        let fresh = ctx(2026, 10, 31)           // 数据 10-29，晚 2 天
        XCTAssertFalse(match("100 美元", fresh)!.output.summary.contains("可能过时"))
        let stale = ctx(2026, 11, 3)            // 晚 5 天
        XCTAssertTrue(match("100 美元", stale)!.output.summary.contains("可能过时"))
        XCTAssertTrue(stale.rates.isStale(now: stale.now, calendar: stale.calendar))
        XCTAssertFalse(fresh.rates.isStale(now: fresh.now, calendar: fresh.calendar))
    }

    func testFallbackDataIsUsable() {
        let r = RateTable.bundled
        XCTAssertGreaterThan(r.rates.count, 30)
        XCTAssertEqual(r.rates["USD"], 1)
        XCTAssertNotNil(r.rate(from: "USD", to: "CNY")); XCTAssertNotNil(r.rate(from: "JPY", to: "EUR"))
        XCTAssertEqual(r.rate(from: "CNY", to: "USD")! * r.rate(from: "USD", to: "CNY")!, 1, accuracy: 1e-9)
        for c in FXTool.codes { XCTAssertNotNil(r.rates[c], c) }
        let h = HolidayTable.bundled
        XCTAssertTrue(h.hasYear(2025) && h.hasYear(2026))
        XCTAssertEqual(h.days["2026-10-01"]?.isOff, true)
        XCTAssertEqual(h.days["2026-10-10"]?.isOff, false)
    }

    func testRateParsers() {
        let v2 = #"[{"date":"2026-10-29","base":"USD","quote":"CNY","rate":6.6},{"date":"2026-10-28","base":"USD","quote":"EUR","rate":0.9},{"date":"2026-10-29","base":"USD","quote":"JPY","rate":150},{"date":"2026-10-29","base":"USD","quote":"GBP","rate":0.75},{"date":"2026-10-29","base":"USD","quote":"HKD","rate":7.8},{"date":"2026-10-29","base":"USD","quote":"KRW","rate":1300},{"date":"2026-10-29","base":"USD","quote":"AUD","rate":1.4},{"date":"2026-10-29","base":"USD","quote":"CAD","rate":1.4},{"date":"2026-10-29","base":"USD","quote":"CHF","rate":0.8},{"date":"2026-10-29","base":"USD","quote":"SGD","rate":1.3}]"#
        let t2 = RateTable.parseFrankfurter(Data(v2.utf8))
        XCTAssertEqual(t2?.date, "2026-10-29"); XCTAssertEqual(t2?.rates["USD"], 1); XCTAssertEqual(t2?.rates["CNY"], 6.6); XCTAssertEqual(t2?.source, "frankfurter")
        let v1 = #"{"amount":1.0,"base":"EUR","date":"2026-10-28","rates":{"USD":1.1,"CNY":7.2,"JPY":160,"GBP":0.84,"HKD":8.6,"KRW":1450,"AUD":1.6,"CAD":1.5,"CHF":0.9}}"#
        let t1 = RateTable.parseFrankfurter(Data(v1.utf8))
        XCTAssertEqual(t1?.rates["USD"], 1)                                       // 基准换成美元
        XCTAssertEqual(t1!.rates["CNY"]!, 7.2 / 1.1, accuracy: 1e-9)
        let fz = #"{"date":"2026-10-28","usd":{"cny":6.66,"eur":0.89,"jpy":157,"gbp":0.75,"hkd":7.8,"krw":1340,"aud":1.4,"cad":1.4,"chf":0.83,"sgd":1.28,"usd":1}}"#
        let tf = RateTable.parseFawaz(Data(fz.utf8))
        XCTAssertEqual(tf?.source, "fawazahmed0"); XCTAssertEqual(tf?.rates["CNY"], 6.66); XCTAssertEqual(tf?.date, "2026-10-28")
        XCTAssertNil(RateTable.parseFrankfurter(Data("{}".utf8)))
        XCTAssertNil(RateTable.parseFrankfurter(Data("<html>".utf8)))
        XCTAssertNil(RateTable.parseFawaz(Data(#"{"date":"2026-10-28","usd":{"cny":6.6}}"#.utf8)), "币种太少不算一份可用的表")
        let hol = #"{"year":2027,"days":[{"name":"元旦","date":"2027-01-01","isOffDay":true},{"name":"元旦","date":"2027-01-02","isOffDay":true}]}"#
        let p = HolidayTable.parseHolidayCN(Data(hol.utf8))
        XCTAssertEqual(p?.year, 2027); XCTAssertEqual(p?.days.count, 2)
        XCTAssertNil(HolidayTable.parseHolidayCN(Data("Not Found".utf8)))
    }

    final class ResultBox: @unchecked Sendable { var value: ToolsFetchResult? }

    struct FakeFetcher: ToolsFetching {
        var responses: [String: Data]
        func data(from url: URL) async throws -> Data {
            if let d = responses.first(where: { url.absoluteString.contains($0.key) })?.value { return d }
            throw URLError(.cannotConnectToHost)
        }
    }

    func testDataServiceRefreshAndFallback() async {
        let fz = #"{"date":"2026-10-30","usd":{"cny":6.5,"eur":0.89,"jpy":157,"gbp":0.75,"hkd":7.8,"krw":1340,"aud":1.4,"cad":1.4,"chf":0.83,"sgd":1.28,"usd":1}}"#
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-tools-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        // 第一个源失败，退到第二个
        let svc = ToolsDataService(directory: dir, fetcher: FakeFetcher(responses: ["currency-api": Data(fz.utf8)]))
        XCTAssertEqual(svc.rates.source, "bundled")
        await svc.refreshRates(now: Date(), onRates: nil)
        XCTAssertEqual(svc.rates.source, "fawazahmed0"); XCTAssertEqual(svc.rates.date, "2026-10-30"); XCTAssertEqual(svc.rates.rates["CNY"], 6.5)
        XCTAssertNotNil(svc.rates.rates["TRY"], "新表没有的币种用旧表补")
        // 重新启动：读回上次存的
        let again = ToolsDataService(directory: dir, fetcher: FakeFetcher(responses: [:]))
        XCTAssertEqual(again.rates.rates["CNY"], 6.5)
        // 全部失败：继续用现有的，不崩
        let offline = ToolsDataService(directory: nil, fetcher: FakeFetcher(responses: [:]))
        let box = ResultBox()
        await offline.refreshRates(now: Date(), onRates: { r, _ in box.value = r })
        XCTAssertEqual(box.value, .fail); XCTAssertEqual(offline.rates.source, "bundled"); XCTAssertNotNil(offline.rates.rate(from: "USD", to: "CNY"))
        // 节假日
        let h = #"{"year":2027,"days":[{"name":"元旦","date":"2027-01-01","isOffDay":true},{"name":"元旦","date":"2027-01-02","isOffDay":true},{"name":"元旦","date":"2027-01-03","isOffDay":true}]}"#
        let hs = ToolsDataService(directory: dir, fetcher: FakeFetcher(responses: ["2027.json": Data(h.utf8)]))
        await hs.refreshHolidays(now: ctx().now)
        XCTAssertTrue(hs.holidays.hasYear(2027)); XCTAssertTrue(hs.holidays.hasYear(2026))
        XCTAssertEqual(hs.holidays.periods(year: 2027, calendar: ctx().calendar).first?.days, 3)
    }

    // MARK: 日期

    func testDateExamples() {
        XCTAssertEqual(answer("到元旦几天", .date), "64 天")
        XCTAssertEqual(answer("距离国庆还有几天", .date), "337 天")
        XCTAssertEqual(answer("离春节还有多久", .date), "100 天")
        XCTAssertEqual(answer("2026-12-25 距今", .date), "57 天")
        XCTAssertEqual(answer("3月8日到6月1日", .date), "85 天")
        XCTAssertEqual(answer("今天+90天", .date), "2027-01-27 周三")
        XCTAssertEqual(answer("100天前是几号", .date), "2026-07-21 周二")
        XCTAssertEqual(answer("90天后", .date), "2027-01-27 周三")
        XCTAssertEqual(answer("3个月后", .date), "2027-01-29 周五")
        XCTAssertEqual(answer("2周后", .date), "2026-11-12 周四")
        XCTAssertEqual(answer("100 days ago", .date), "2026-07-21 周二")
        XCTAssertEqual(answer("in 90 days", .date), "2027-01-27 周三")
        XCTAssertEqual(answer("2026-10-29 + 100天", .date), "2027-02-06 周六")
        XCTAssertEqual(answer("今天减3个月", .date), "2026-07-29 周三")
        XCTAssertEqual(answer("元旦还有几天", .date), "64 天")
        XCTAssertEqual(answer("2026-01-01 到 2026-10-29", .date), "301 天")
        XCTAssertEqual(answer("days until dec 25", .date), "57 天")
        XCTAssertEqual(match("到元旦几天")?.values["from"], "2026-10-29")
        XCTAssertEqual(match("到元旦几天")?.values["to"], "2027-01-01")
    }

    func testDateLeapYearAndYearBoundary() {
        let c = ctx()
        func between(_ a: String, _ b: String) -> String? { DateTool.compute(ToolEngine.normalized(.date, values: ["mode": "between", "from": a, "to": b], ctx: c), c)?.answer }
        XCTAssertEqual(between("2023-12-31", "2024-12-31"), "366 天")                 // 闰年
        XCTAssertEqual(between("2025-12-31", "2026-12-31"), "365 天")
        XCTAssertEqual(between("2026-12-30", "2027-01-02"), "3 天")                   // 跨年
        XCTAssertEqual(between("2027-01-02", "2026-12-30"), "3 天")                   // 倒过来也是正数
        func add(_ a: String, _ n: String, _ unit: String = "day", _ dir: String = "after") -> String? {
            DateTool.compute(ToolEngine.normalized(.date, values: ["mode": "add", "from": a, "n": n, "unit": unit, "dir": dir], ctx: c), c)?.answer.components(separatedBy: " ").first
        }
        XCTAssertEqual(add("2024-02-28", "2"), "2024-03-01")
        XCTAssertEqual(add("2023-02-28", "2"), "2023-03-02")
        XCTAssertEqual(add("2024-02-29", "1", "year"), "2025-02-28")
        XCTAssertEqual(add("2026-01-31", "1", "month"), "2026-02-28")
        XCTAssertEqual(add("2026-12-31", "1"), "2027-01-01")
        XCTAssertEqual(add("2027-01-01", "1", "day", "before"), "2026-12-31")
    }

    func testDateWorkdaysUseHolidayTable() {
        let c = ctx()
        // 国庆 10-01～10-07 放假，09-20、10-10 是调休上班日：09-29 起到 10-12，上班的是 09-30、10-08、10-09、10-10、10-12 和 09-29
        let v = ToolEngine.normalized(.date, values: ["mode": "between", "from": "2026-09-28", "to": "2026-10-12", "workdays": "1"], ctx: c)
        XCTAssertEqual(DateTool.compute(v, c)?.answer, "7 个工作日", "0.22.0 E7：工作日含起始日（09-28 周一也算）")
        let add = ToolEngine.normalized(.date, values: ["mode": "add", "from": "2026-09-30", "n": "1", "unit": "workday", "dir": "after"], ctx: c)
        XCTAssertEqual(DateTool.compute(add, c)?.answer.components(separatedBy: " ").first, "2026-10-08", "放假期间不算工作日")
        XCTAssertTrue(c.holidays.isWorkday(Fmt.parseYMD("2026-10-10", c.calendar)!, calendar: c.calendar), "周六调休上班")
        XCTAssertFalse(c.holidays.isWorkday(Fmt.parseYMD("2026-10-03", c.calendar)!, calendar: c.calendar))
        XCTAssertEqual(match("2026-09-28到2026-10-12有多少个工作日")?.values["workdays"], "1")
    }

    func testDateNegatives() {
        for s in ["100", "hello", "1到10", "房贷", "今天", "100天", "明天吃什么", "abc 到 def"] { XCTAssertNotEqual(match(s)?.tool, .date, s) }
    }

    // MARK: 房贷

    func mortgage(_ amount: String, _ years: String, _ rate: String, _ method: String = "annuity", type: String = "commercial") -> ToolOutput {
        let v = ["type": type, "method": method, "amount": amount, "years": years, "crate": rate, "frate": rate]
        return MortgageTool.compute(ToolEngine.normalized(.mortgage, values: v, ctx: ctx()), ctx())!
    }

    func line(_ o: ToolOutput, _ label: String) -> String { o.lines.first { $0.label == label }?.value ?? "" }

    func testMortgageAnnuityAgainstPublicCalculators() {
        // 公开房贷计算器常用数值：100 万 30 年 4.9% 月供 5307.27；300 万 30 年 3.5% 月供 13471.34；100 万 20 年 4.1% 月供 6112.63
        let a = mortgage("100", "30", "4.9")
        XCTAssertEqual(a.answer, "5,307.27 元/月")
        XCTAssertEqual(line(a, "总利息"), "910,616.19 元")
        XCTAssertEqual(line(a, "还款总额"), "1,910,616.19 元")
        let b = mortgage("300", "30", "3.5")
        XCTAssertEqual(b.answer, "13,471.34 元/月"); XCTAssertEqual(line(b, "总利息"), "1,849,682.63 元")
        let c = mortgage("100", "20", "4.1")
        XCTAssertEqual(c.answer, "6,112.63 元/月"); XCTAssertEqual(line(c, "总利息"), "467,030.25 元")
        XCTAssertEqual(a.table?.rows.count, 360)
        XCTAssertEqual(a.table?.rows.last?[4], "0.00", "最后一期还完")
        let sumPrincipal = a.table!.rows.reduce(0.0) { $0 + Double($1[2].replacingOccurrences(of: ",", with: ""))! }
        XCTAssertEqual(sumPrincipal, 1_000_000, accuracy: 0.5)
    }

    func testMortgageEqualPrincipalAndCombo() {
        let p = mortgage("100", "30", "4.9", "principal")
        XCTAssertEqual(p.answer, "6,861.11 元/月")                                 // 首月
        XCTAssertEqual(line(p, "总利息"), "737,041.67 元")
        XCTAssertEqual(line(p, "每月递减"), "11.34 元")
        let p2 = mortgage("200", "20", "3.5", "principal")
        XCTAssertEqual(p2.answer, "14,166.67 元/月"); XCTAssertEqual(line(p2, "总利息"), "702,916.67 元")
        // 组合：商贷 100 万 3.5% + 公积金 50 万 2.6%，30 年
        let v = ["type": "combo", "method": "annuity", "camount": "100", "famount": "50", "years": "30", "crate": "3.5", "frate": "2.6"]
        let combo = MortgageTool.compute(ToolEngine.normalized(.mortgage, values: v, ctx: ctx()), ctx())!
        XCTAssertEqual(combo.answer, "6,492.15 元/月"); XCTAssertEqual(line(combo, "总利息"), "837,172.36 元")
        let zero = mortgage("120", "10", "0")
        XCTAssertEqual(zero.answer, "10,000.00 元/月")                             // 零利率不除零
        XCTAssertNil(MortgageTool.compute(ToolEngine.normalized(.mortgage, values: ["amount": "0"], ctx: ctx()), ctx()))
        XCTAssertNil(MortgageTool.compute(ToolEngine.normalized(.mortgage, values: ["years": "100"], ctx: ctx()), ctx()))
    }

    func testMortgageSentences() {
        let m = match("房贷 300万 30年 3.5%")!
        XCTAssertEqual(m.tool, .mortgage); XCTAssertEqual(m.values["amount"], "300"); XCTAssertEqual(m.values["years"], "30"); XCTAssertEqual(m.values["crate"], "3.5")
        XCTAssertEqual(m.output.answer, "13,471.34 元/月")
        XCTAssertEqual(answer("贷款300万30年月供", .mortgage), "13,471.34 元/月")
        XCTAssertEqual(match("商贷 200万 20年 等额本金")?.values["method"], "principal")
        XCTAssertEqual(match("公积金 100万 30年")?.values["type"], "fund")
        XCTAssertEqual(match("mortgage 500000 30 years 6%")?.values["amount"], "50")
        XCTAssertEqual(match("房贷 300")?.values["amount"], "300", "0.23.0：≤5000 的裸数字按万，并在结果下写明「按 300 万算」")
        XCTAssertNil(match("房贷 8000"), "5001～9999 说不清，不猜")
        XCTAssertEqual(ToolParser.partial("房贷 8000 30年", ctx: ctx())?.tool, .mortgage, "面板给「打开房贷（已填…）」")
        XCTAssertEqual(match("按揭 1.2亿 30年")?.values["amount"], "12000")
        let combo = match("组合贷 商贷100万 公积金50万 30年")
        XCTAssertEqual(combo?.values["type"], "combo")
        for s in ["房贷", "mortgage", "贷款", "月供", "公积金", "房贷计算器"] { XCTAssertNil(match(s), s) }
    }

    // MARK: 个税

    func tax(_ salary: String, _ ins: String, _ special: String) -> ToolOutput {
        let v = ["mode": "salary", "salary": salary, "insMode": "amount", "insAmount": ins, "special": special]
        return TaxTool.compute(ToolEngine.normalized(.tax, values: v, ctx: ctx()), ctx())!
    }

    func testTaxMonthlyAgainstPublicCalculators() {
        // 累计预扣法，对照公开个税计算器：月薪 1 万（五险一金 1750）全年个税 1380；3 万（4500、专项 2000）27480；8 千 1080；5 万（8750、3000）67830
        let a = tax("10000", "1750", "0")
        XCTAssertEqual(line(a, "全年个税"), "1,380.00"); XCTAssertEqual(a.answer, "8,135.00 元/月")
        XCTAssertEqual(a.table?.rows[0][1], "97.50")
        let b = tax("30000", "4500", "2000")
        XCTAssertEqual(line(b, "全年个税"), "27,480.00"); XCTAssertEqual(b.answer, "23,210.00 元/月")
        XCTAssertEqual(b.table?.rows[0][1], "555.00"); XCTAssertEqual(b.table?.rows[1][1], "625.00"); XCTAssertEqual(b.table?.rows[2][1], "1,850.00")
        let c = tax("8000", "0", "0")
        XCTAssertEqual(line(c, "全年个税"), "1,080.00"); XCTAssertEqual(c.answer, "7,910.00 元/月")
        let d = tax("50000", "8750", "3000")
        XCTAssertEqual(line(d, "全年个税"), "67,830.00"); XCTAssertEqual(d.answer, "35,597.50 元/月")
        XCTAssertEqual(line(tax("5000", "0", "0"), "全年个税"), "0.00", "没到起征点")
        // 逐月合计 = 全年
        let sum = b.table!.rows.reduce(0.0) { $0 + Double($1[1].replacingOccurrences(of: ",", with: ""))! }
        XCTAssertEqual(sum, 27_480, accuracy: 0.001)
    }

    func testTaxBonus() {
        func bonus(_ b: String, salary: String = "0") -> ToolOutput {
            TaxTool.compute(ToolEngine.normalized(.tax, values: ["mode": "bonus", "bonus": b, "bonusSalary": salary], ctx: ctx()), ctx())!
        }
        XCTAssertEqual(bonus("60000").lines[1].value, "5,790.00（10%）")             // 60000/12=5000 → 10%，速算 210
        XCTAssertEqual(bonus("60000").answer, "54,210.00")
        XCTAssertEqual(bonus("36000").lines[1].value, "1,080.00（3%）")
        XCTAssertEqual(bonus("144000").lines[1].value, "14,190.00（10%）")
        XCTAssertEqual(bonus("300000").lines[1].value, "58,590.00（20%）")
        let cmp = bonus("60000", salary: "20000")
        XCTAssertEqual(line(cmp, "并入综合所得 · 个税"), "11,400.00")                // 月薪 2 万、五险一金默认 17.5%
        XCTAssertEqual(line(cmp, "更省的方式"), "单独计税")
    }

    func testTaxSentences() {
        XCTAssertEqual(match("月薪 30000 到手")?.tool, .tax); XCTAssertEqual(match("月薪 30000 到手")?.values["salary"], "30000")
        let m = match("月薪3万 五险一金4500 专项扣除2000")!
        XCTAssertEqual(m.values["salary"], "30000"); XCTAssertEqual(m.values["insAmount"], "4500"); XCTAssertEqual(m.values["special"], "2000"); XCTAssertEqual(m.values["insMode"], "amount")
        XCTAssertEqual(m.output.answer, "23,210.00 元/月")
        XCTAssertEqual(match("年终奖 60000 个税")?.values["mode"], "bonus")
        XCTAssertEqual(match("年终奖 60000 个税")?.output.answer, "54,210.00")
        XCTAssertEqual(match("税前 25000 税后")?.tool, .tax)
        XCTAssertEqual(match("salary 30000 after tax")?.tool, .tax)
        XCTAssertEqual(match("工资 1.2万 到手")?.values["salary"], "12000")
        for s in ["个税", "月薪", "税后", "30000", "工资", "年终奖"] { XCTAssertNil(match(s), s) }
    }

    // MARK: 节假日与农历

    func testLunarAndFestivalDates() {
        let c = ctx()
        XCTAssertEqual(Lunar.describe(Lunar.info(Fmt.parseYMD("2026-02-17", c.calendar)!, tz: tz)), "正月初一")
        XCTAssertEqual(Lunar.describe(Lunar.info(Fmt.parseYMD("2026-09-25", c.calendar)!, tz: tz)), "八月十五")
        XCTAssertEqual(Lunar.yearName(Lunar.info(Fmt.parseYMD("2026-02-17", c.calendar)!, tz: tz)), "丙午年")
        XCTAssertEqual(Lunar.zodiac(Lunar.info(Fmt.parseYMD("2026-02-17", c.calendar)!, tz: tz)), "马")
        func d(_ name: String, _ y: Int) -> String? { Festivals.lookup(name).flatMap { Festivals.date(of: $0, year: y, ctx: c) }.map { Fmt.ymd($0, c.calendar) } }
        XCTAssertEqual(d("春节", 2026), "2026-02-17"); XCTAssertEqual(d("春节", 2027), "2027-02-06"); XCTAssertEqual(d("中秋", 2026), "2026-09-25")
        XCTAssertEqual(d("中秋", 2027), "2027-09-15"); XCTAssertEqual(d("端午", 2026), "2026-06-19"); XCTAssertEqual(d("除夕", 2027), "2027-02-05")
        XCTAssertEqual(d("清明", 2026), "2026-04-05"); XCTAssertEqual(d("感恩节", 2026), "2026-11-26"); XCTAssertEqual(d("母亲节", 2026), "2026-05-10")
        XCTAssertEqual(d("国庆", 2026), "2026-10-01")
    }

    func testHolidaySentences() {
        let a = match("国庆放几天")!
        XCTAssertEqual(a.tool, .holiday); XCTAssertEqual(a.output.answer, "2027-10-01 周五", "0.22.0 A18：今年已过：给明年的日期")
        XCTAssertTrue(a.output.summary.contains("尚未公布"), a.output.summary)
        let thisYear = match("2026 国庆放几天")!
        XCTAssertEqual(thisYear.output.answer, "7 天")
        XCTAssertTrue(thisYear.output.summary.contains("09-20") && thisYear.output.summary.contains("10-10"), thisYear.output.summary)   // 调休上班日
        XCTAssertTrue(thisYear.output.summary.contains("10-01 ~ 10-07"), thisYear.output.summary)
        XCTAssertEqual(answer("2026 春节放几天", .holiday), "9 天")
        XCTAssertTrue(match("2027 国庆放几天")!.output.summary.contains("尚未公布"))
        XCTAssertEqual(answer("2027 春节", .holiday), "2027-02-06 周六")
        XCTAssertTrue(match("中秋节几号")!.output.summary.contains("2027-09-15"), "今年已过：给明年的日期")
        XCTAssertTrue(match("2026 中秋节几号")!.output.summary.contains("09-25 ~ 09-27"))
        XCTAssertEqual(answer("农历", .holiday), Lunar.describe(Lunar.info(ctx().today, tz: tz)))
        XCTAssertTrue(answer("下个节假日", .holiday)!.contains("元旦"))
        XCTAssertTrue(answer("下个节假日", .holiday)!.contains("64"))
        XCTAssertEqual(answer("农历八月十五", .holiday), "2027-09-15 周三")
        XCTAssertEqual(answer("2026 农历八月十五", .holiday), "2026-09-25 周五")
        XCTAssertEqual(answer("农历正月初一", .holiday), "2027-02-06 周六")
        XCTAssertEqual(answer("今天农历几号", .holiday), Lunar.describe(Lunar.info(ctx().today, tz: tz)))
        XCTAssertEqual(answer("2026-02-17 农历", .holiday), "正月初一")
        XCTAssertEqual(answer("明天农历", .holiday), Lunar.describe(Lunar.info(ctx().calendar.date(byAdding: .day, value: 1, to: ctx().today)!, tz: tz)))
        XCTAssertEqual(answer("2026 五一放几天", .holiday), "5 天")
        XCTAssertEqual(answer("2025 国庆放几天", .holiday), "8 天", "E6：内置数据里 2025 年的名字是「国庆节、中秋节」，以前精确比较查不到")
        XCTAssertEqual(answer("2025 中秋放几天", .holiday), "8 天")
        for s in ["春节", "国庆", "放假", "农历十三月初一", "hello"] { XCTAssertNotEqual(match(s)?.tool, .holiday, s) }
    }

    func testHolidayPeriodsFromTable() {
        let c = ctx()
        let ps = c.holidays.periods(year: 2026, calendar: c.calendar)
        XCTAssertEqual(ps.map(\.name), ["元旦", "春节", "清明节", "劳动节", "端午节", "中秋节", "国庆节"])
        XCTAssertEqual(ps.first { $0.name == "国庆节" }?.days, 7)
        XCTAssertEqual(ps.first { $0.name == "春节" }?.workdays, ["2026-02-14", "2026-02-28"])
    }

    // MARK: 单位

    func testUnitSentences() {
        XCTAssertEqual(answer("5 km 转 mi", .unit), "3.10686 mi")
        XCTAssertEqual(answer("5 km to mi", .unit), "3.10686 mi")
        XCTAssertEqual(answer("180cm 多少英尺", .unit), "5.90551 ft")
        XCTAssertEqual(answer("100 斤 kg", .unit), "50 kg")
        XCTAssertEqual(answer("100 斤是多少 kg", .unit), "50 kg")
        XCTAssertEqual(answer("32°F 摄氏", .unit), "0 °C")
        XCTAssertEqual(answer("3 GB in MB", .unit), "3000 MB")
        XCTAssertEqual(answer("10 kg to lb", .unit), "22.0462 lb")
        XCTAssertEqual(answer("1 亩 平米", .unit), "666.667 m²")
        XCTAssertEqual(answer("1 尺 cm", .unit), "33.3333 cm")
        XCTAssertEqual(answer("1 gal 转 升", .unit), "3.78541 L")
        XCTAssertEqual(answer("100 km/h 转 mph", .unit), "62.1371 mph")
        XCTAssertEqual(answer("2 小时 转 分钟", .unit), "120 min")
        for s in ["5 km", "100", "5 km 转 kg", "3 apples", "100 m"] { XCTAssertNotEqual(match(s)?.tool, .unit, s) }
    }

    func testUnitFormSwitchesCategory() {
        let c = ctx()
        let v = ToolEngine.normalized(.unit, values: ["cat": "2", "from": "km", "to": "mi", "value": "100"], ctx: c)
        XCTAssertEqual(Units.category(Units.find(v["from"]!)!.unit), 2, "换了类别，不属于它的单位自动换成这一类的第一项")
        XCTAssertEqual(ToolEngine.compute(.unit, values: ["cat": "2", "value": "100", "from": "c", "to": "f"], ctx: c)?.answer, "212 °F")
    }

    // MARK: 时区

    func testTimeZoneSentences() {
        XCTAssertEqual(answer("纽约现在几点", .timezone), "00:00")                  // 北京 10-29 12:00 = 04:00 UTC = 纽约 00:00（夏令时 UTC-4）
        XCTAssertEqual(answer("下午3点 北京 转 旧金山", .timezone), "00:00")          // 15:00 CST = 07:00 UTC = 00:00 PDT
        XCTAssertEqual(answer("3pm beijing to sf", .timezone), "00:00")
        XCTAssertEqual(answer("北京下午3点是旧金山几点", .timezone), "00:00")
        XCTAssertEqual(answer("晚上11点 北京 转 纽约", .timezone), "11:00")
        XCTAssertEqual(answer("早上2点 北京 转 纽约", .timezone), "14:00 (−1d)")
        XCTAssertEqual(answer("东京时间", .timezone), "13:00")
        XCTAssertEqual(answer("what time is it in london", .timezone), "04:00")      // 10-29 仍是英国夏令时结束之后：UTC+0，12:00 CST = 04:00
        XCTAssertEqual(answer("9:30 上海 转 东京", .timezone), "10:30")
        XCTAssertEqual(answer("5pm ldn in sf", .timezone), "10:00")
        XCTAssertEqual(match("下午3点 北京 转 旧金山")?.values["to"], "America/Los_Angeles")
        for s in ["东京", "3pm", "北京烤鸭", "下午3点", "上海 北京"] { XCTAssertNotEqual(match(s)?.tool, .timezone, s) }
    }

    func testTimeZoneDaylightSaving() {
        let c = ctx()
        func ny(_ date: String) -> String? { TimeZoneTool.compute(ToolEngine.normalized(.timezone, values: ["date": date, "time": "15:00", "from": "Asia/Shanghai", "to": "America/New_York"], ctx: c), c)?.answer }
        XCTAssertEqual(ny("2026-03-01"), "02:00")          // 冬令时 UTC-5
        XCTAssertEqual(ny("2026-03-15"), "03:00")          // 夏令时 UTC-4（3 月 8 日切换）
        XCTAssertEqual(ny("2026-11-02"), "02:00")          // 11 月 1 日切回冬令时
        func uk(_ date: String) -> String? { TimeZoneTool.compute(ToolEngine.normalized(.timezone, values: ["date": date, "time": "12:00", "from": "Europe/London", "to": "Asia/Shanghai"], ctx: c), c)?.answer }
        XCTAssertEqual(uk("2026-01-15"), "20:00"); XCTAssertEqual(uk("2026-07-15"), "19:00")
        XCTAssertNil(TimeZoneTool.compute(["date": "2026-01-01", "time": "25:00", "from": "local", "to": "Asia/Tokyo"], c))
    }

    // MARK: 百分比

    func testPercentSentences() {
        XCTAssertEqual(answer("200 打8折", .percent), "160")
        XCTAssertEqual(answer("原价200 打7.5折", .percent), "150")
        XCTAssertEqual(answer("200 85折", .percent), "170")
        XCTAssertEqual(answer("15% of 85", .percent), "12.75")
        XCTAssertEqual(answer("120 的 15%", .percent), "18")
        XCTAssertEqual(answer("从80到100涨了多少", .percent), "+25%")
        XCTAssertEqual(answer("from 100 to 80", .percent), "−20%")
        XCTAssertEqual(answer("涨了12%到120原来多少", .percent), "107.14")
        XCTAssertEqual(answer("降了20%到80原价多少", .percent), "100")
        XCTAssertEqual(answer("30 是 120 的百分之几", .percent), "25%")
        XCTAssertEqual(answer("200 减 15%", .percent), "170")
        XCTAssertEqual(answer("80 加 15%", .percent), "92")
        XCTAssertEqual(answer("20% off 80", .percent), "64")
        XCTAssertEqual(answer("what is 15% of 85", .percent), "12.75")
        for s in ["100%", "8折", "折扣", "15%", "200 打折"] { XCTAssertNotEqual(match(s)?.tool, .percent, s) }
    }

    // MARK: 人民币大写

    func testRMBUpper() {
        let cases: [(String, String)] = [
            ("12345.67", "壹万贰仟叁佰肆拾伍元陆角柒分"), ("0", "零元整"), ("100", "壹佰元整"), ("10001", "壹万零壹元整"), ("1010", "壹仟零壹拾元整"),
            ("0.5", "伍角整"), ("1.05", "壹元零伍分"), ("0.05", "伍分"), ("1.5", "壹元伍角整"), ("100000", "壹拾万元整"), ("100000000", "壹亿元整"),
            ("1000000000000", "壹万亿元整"), ("100010000", "壹亿零壹万元整"), ("100001000", "壹亿零壹仟元整"), ("2000000", "贰佰万元整"), ("1.999", "贰元整"),
            ("10", "壹拾元整"), ("11", "壹拾壹元整"), ("1,000.50", "壹仟元伍角整"), ("1000000.5", "壹佰万元伍角整"), ("123456789012", "壹仟贰佰叁拾肆亿伍仟陆佰柒拾捌万玖仟零壹拾贰元整"),
            ("10000100", "壹仟万零壹佰元整"), ("1000000100", "壹拾亿零壹佰元整"), ("9999999999999999.99", "玖仟玖佰玖拾玖万亿玖仟玖佰玖拾玖亿玖仟玖佰玖拾玖万玖仟玖佰玖拾玖元玖角玖分"),
        ]
        for (n, want) in cases { XCTAssertEqual(RMB.upper(n), want, n) }
        for bad in ["-5", "abc", "", "1e5", "99999999999999999"] { XCTAssertNil(RMB.upper(bad), bad) }
    }

    func testRMBSentences() {
        XCTAssertEqual(answer("大写 12345.67", .rmb), "壹万贰仟叁佰肆拾伍元陆角柒分")
        XCTAssertEqual(answer("12345.67 转大写", .rmb), "壹万贰仟叁佰肆拾伍元陆角柒分")
        XCTAssertEqual(answer("人民币大写 100", .rmb), "壹佰元整")
        XCTAssertEqual(answer("金额大写 1,000.50", .rmb), "壹仟元伍角整")
        XCTAssertEqual(answer("100元大写", .rmb), "壹佰元整")
        XCTAssertEqual(answer("大写：88", .rmb), "捌拾捌元整")
        for s in ["大写", "12345", "大写 abc"] { XCTAssertNotEqual(match(s)?.tool, .rmb, s) }
    }

    // MARK: 时间戳

    func testTimestampSentences() {
        XCTAssertEqual(answer("1730000000", .timestamp), "2024-10-27 11:33:20")
        XCTAssertEqual(answer("1730000000000", .timestamp), "2024-10-27 11:33:20")
        XCTAssertEqual(answer("1730000000 转日期", .timestamp), "2024-10-27 11:33:20")
        let secs = Int(ctx().calendar.date(from: DateComponents(year: 2026, month: 10, day: 29, hour: 20, minute: 30))!.timeIntervalSince1970)
        XCTAssertEqual(answer("时间戳 2026-10-29 20:30", .timestamp), String(secs))
        XCTAssertEqual(answer("2026-10-29 20:30:00 转时间戳", .timestamp), String(secs))
        XCTAssertEqual(answer("timestamp 2026-10-29 20:30", .timestamp), String(secs))
        XCTAssertEqual(answer("现在时间戳", .timestamp), String(Int(ctx().now.timeIntervalSince1970)))
        for s in ["13812345678", "123456", "2999999999", "12345678901234567", "0000000000", "2026-10-29 20:30", "时间戳"] { XCTAssertNotEqual(match(s)?.tool, .timestamp, s) }
    }

    // MARK: 总体

    func testPlainTextAndArithmeticAreNotTools() {
        for s in ["hello world", "微信", "12*3+4", "50%", "你好", "", "   ", "a b c", "1+1", "3.14", "明天开会"] { XCTAssertNil(match(s), s) }
        XCTAssertNil(match(String(repeating: "1", count: 200)))
        XCTAssertNil(match("100 美元\n100 日元"))
    }

    func testEveryToolHasAtLeastTwoSentences() {
        let samples: [ToolID: [String]] = [
            .fx: ["100 美元", "5000 日元多少人民币"], .date: ["到元旦几天", "今天+90天"], .mortgage: ["房贷 300万 30年 3.5%", "公积金 100万 30年"],
            .tax: ["月薪 30000 到手", "年终奖 60000 个税"], .holiday: ["国庆放几天", "农历八月十五"], .unit: ["5 km 转 mi", "100 斤 kg"],
            .timezone: ["纽约现在几点", "下午3点 北京 转 旧金山"], .percent: ["200 打8折", "15% of 85"], .rmb: ["大写 12345.67", "100 大写"], .timestamp: ["1730000000", "时间戳 2026-10-29 20:30"],
        ]
        for (tool, ss) in samples { for s in ss { XCTAssertEqual(match(s)?.tool, tool, s) } }
    }

    func testFormsHaveDefaultsAndCompute() {
        let c = ctx()
        for tool in ToolID.allCases where tool != .calc && tool != .wordcount && tool != .dev {      // 字数统计、开发者工具要先有文字
            let v = ToolEngine.defaults(tool, ctx: c)
            let out = ToolEngine.compute(tool, values: v, ctx: c)
            // 节假日默认是「国庆节 2026」，其余默认值都能直接算出结果
            XCTAssertNotNil(out, tool.rawValue)
            let fields = ToolEngine.fields(tool, values: ToolEngine.normalized(tool, values: v, ctx: c), ctx: c)
            XCTAssertFalse(fields.isEmpty, tool.rawValue)
            for f in fields { if case .choice(let cs) = f.kind { XCTAssertFalse(cs.isEmpty, "\(tool.rawValue).\(f.id)") } }
        }
    }

    func testOpenToolAliasesAreDistinctAndTitled() {
        for t in ToolID.allCases { XCTAssertFalse(t.title.isEmpty); XCTAssertFalse(t.aliases.isEmpty); XCTAssertFalse(t.symbol.isEmpty) }
        XCTAssertEqual(Set(ToolID.defaultOrder), Set(ToolID.allCases))
    }
}
