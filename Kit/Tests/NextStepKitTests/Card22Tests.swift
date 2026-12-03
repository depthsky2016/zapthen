import XCTest
import ImageIO
import UniformTypeIdentifiers
@testable import NextStepKit

/// 0.22.0 卡 22：输入归一层、结果值模型、字段级出错、E1～E10 算错修复（期望值来自 `docs/research/2026-10-29-小工具审查复算/verify_022.py` 的独立复算）。
@MainActor
final class Card22Tests: XCTestCase {
    let tz = TimeZone(identifier: "Asia/Shanghai")!
    func ctx(_ y: Int = 2026, _ m: Int = 10, _ d: Int = 29) -> ToolContext {
        var c = Calendar(identifier: .gregorian); c.timeZone = tz
        return ToolContext(now: c.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!, timeZone: tz, rates: .bundled, holidays: .bundled, language: "zh-Hans")
    }
    func compute(_ t: ToolID, _ v: [String: String]) -> ToolOutput? { ToolEngine.compute(t, values: v, ctx: ctx()) }
    func line(_ o: ToolOutput, _ label: String) -> String { o.lines.first { $0.label == label }?.value ?? "" }

    // MARK: H1 归一层

    func testNormalizerChineseNumbers() {
        let cases: [(String, String)] = [
            ("三百万", "300万"), ("八五折", "8.5折"), ("八折", "8折"), ("一百五", "150"), ("两千五", "2500"), ("三万五", "35000"), ("三万", "3万"),
            ("二零二六年", "2026年"), ("一万五千", "15000"), ("三点五万", "3.5万"), ("一百零五", "105"), ("二十", "20"), ("十五", "15"),
            ("三百万三十年", "300万30年"), ("下午三点", "下午3点"), ("一亿两千万", "12000万"),
        ]
        for (a, b) in cases { XCTAssertEqual(QueryNormalizer.normalize(a), b, a) }
        for keep in ["五一", "三八", "六一", "周五", "星期三", "万一", "千万别"] { XCTAssertEqual(QueryNormalizer.normalize(keep), keep, "不是数量，不改：\(keep)") }
    }

    func testNormalizerShellAndConnectors() {
        XCTAssertEqual(QueryNormalizer.normalize("100美元能换多少人民币"), "100美元 换成 人民币")
        XCTAssertEqual(QueryNormalizer.normalize("100港币合多少人民币"), "100港币 换成 人民币")
        XCTAssertEqual(QueryNormalizer.normalize("帮我算一下100欧元等于多少人民币"), "100欧元等于多少人民币")
        XCTAssertEqual(QueryNormalizer.normalize("请问1,234美元换多少人民币吧"), "1234美元 换成 人民币")
        XCTAssertEqual(QueryNormalizer.normalize("100欧元大概多少钱"), "100欧元多少钱")
        XCTAssertEqual(QueryNormalizer.normalize("计算器"), "计算器", "「计算」开头的词不是口语壳")
        XCTAssertEqual(QueryNormalizer.normalize("20000,300"), "20000,300", "不是千分位的逗号不动")
    }

    func testOriginalSentenceWinsOverNormalized() {
        // 节日别名「五一」「十一」不会被当成数字；原句能解析就不用归一后的句子
        XCTAssertEqual(ToolParser.parse("十一放几天", ctx: ctx())?.values["festival"], "国庆节")
        XCTAssertEqual(ToolParser.parse("五一放几天", ctx: ctx())?.values["festival"], "劳动节")
    }

    // MARK: H2 结果值模型

    func testFXValueModel() throws {
        let m = try XCTUnwrap(ToolParser.parse("100 美元", ctx: ctx()))
        let rate = ctx().rates.rate(from: "USD", to: "CNY")!
        XCTAssertEqual(m.output.copyPlain, String(format: "%.2f", 100 * rate), "回车：纯数字，没有千分位和币种")
        XCTAssertEqual(m.output.copyWithUnit, m.output.answer); XCTAssertTrue(m.output.answer.hasSuffix(" CNY"))
        XCTAssertEqual(m.output.copyEquation, "100 USD = " + m.output.answer)
        XCTAssertEqual(m.output.alternatives.map(\.label), ["EUR", "JPY", "HKD", "GBP"], "0.23.0：常用币种全列（面板里只显示前 3 个）")
        XCTAssertEqual(m.output.alternatives[1].answer, Fmt.money(100 * ctx().rates.rate(from: "USD", to: "JPY")!, 0) + " JPY")
        let big = try XCTUnwrap(ToolParser.parse("1,234 USD to CNY", ctx: ctx()))
        XCTAssertFalse(big.output.copyPlain.contains(","))
        XCTAssertTrue(big.output.answer.contains(","), "带单位的版本保留千分位")
    }

    func testPlainValueDerivation() {
        XCTAssertEqual(ToolOutput.plainValue(of: "13,471.34 元/月"), "13471.34")
        XCTAssertEqual(ToolOutput.plainValue(of: "160"), "160")
        XCTAssertEqual(ToolOutput.plainValue(of: "+25%"), "+25")
        XCTAssertEqual(ToolOutput.plainValue(of: "2027-01-27 周三"), "2027-01-27 周三", "日期原样")
        XCTAssertEqual(ToolOutput.plainValue(of: "00:00"), "00:00")
        XCTAssertEqual(ToolOutput.plainValue(of: "壹佰元整"), "壹佰元整")
        XCTAssertEqual(ToolOutput.plainValue(of: "3.10686 mi"), "3.10686")
        XCTAssertEqual(ToolOutput.plainValue(of: "7 天"), "7")
    }

    func testEveryToolOutputHasSaneCopies() throws {
        let c = ctx()
        for tool in ToolID.defaultOrder where tool != .calc && tool != .wordcount && tool != .dev {      // 字数统计、开发者工具要先有文字
            let out = try XCTUnwrap(ToolEngine.compute(tool, values: [:], ctx: c), tool.rawValue)
            XCTAssertFalse(out.copyPlain.isEmpty, tool.rawValue); XCTAssertFalse(out.copyEquation.isEmpty, tool.rawValue)
            XCTAssertFalse(out.copyPlain.contains(" 元/月"), tool.rawValue)
        }
        let date = try XCTUnwrap(ToolParser.parse("90天后", ctx: c))
        XCTAssertEqual(date.output.copyPlain, "2027-01-27", "日期：回车复制日期本身，不带星期")
        XCTAssertEqual(date.output.answer, "2027-01-27 周三")
        let rmb = try XCTUnwrap(ToolParser.parse("大写 100", ctx: c))
        XCTAssertEqual(rmb.output.copyPlain, "壹佰元整")
        let u = try XCTUnwrap(ToolParser.parse("100 斤 kg", ctx: c))
        XCTAssertEqual(u.output.copyPlain, "50"); XCTAssertEqual(u.output.copyWithUnit, "50 kg"); XCTAssertEqual(u.output.copyEquation, "100 斤 = 50 kg")
        XCTAssertEqual(u.output.alternatives.count, 2, "再附两个同类常用单位")
        XCTAssertEqual(u.output.alternatives.map(\.label), ["lb", "g"].map { l in Units.find(l)!.display })
    }

    func testTableTSV() throws {
        let m = try XCTUnwrap(compute(.mortgage, ["amount": "300", "years": "30", "crate": "3.5"]))
        let tsv = try XCTUnwrap(m.table).tsv
        let rows = tsv.components(separatedBy: "\n")
        XCTAssertEqual(rows.count, 361)
        XCTAssertEqual(rows[0], "期数\t还款\t本金\t利息\t剩余本金")
        XCTAssertTrue(rows[1].hasPrefix("1\t13471.34\t"), rows[1])
        XCTAssertFalse(tsv.contains(","), "数字单元格去掉千分位，贴进表格软件是数字")
        XCTAssertEqual(rows[1].components(separatedBy: "\t").count, 5)
        let t = ToolOutput.Table(header: ["a", "b"], rows: [["x\ty", "1,234.50"], ["-5", "文字,带逗号"]])
        XCTAssertEqual(t.tsv, "a\tb\nx y\t1234.50\n-5\t文字,带逗号")
    }

    // MARK: E1 / A8 百分号

    func testPercentSemanticsInExpressions() {
        let cases: [(String, String)] = [("200-10%", "180"), ("200+10%", "220"), ("100+10%+10%", "121"), ("1000-5%-5%", "902.5"), ("200*10%", "20"), ("50%*200", "100"),
                                         ("10%+5%", "0.15"), ("100-20%", "80"), ("80+25%", "100"), ("200-10%*2", "199.8")]
        for (e, want) in cases { XCTAssertEqual(Calculator.evaluate(e), want, e) }
        // 自由计算同改
        let r = ScratchPad.evaluate("200-10%\n200+10%\nans+10%").map(\.result)
        XCTAssertEqual(r, ["180", "220", "242"])
        XCTAssertEqual(PanelSearch.run(query: "200-10%", sources: PanelSearchSources(toolContext: ctx())).first?.title, "180")
    }

    func testThousandsAndScaleWordsInExpressions() {
        XCTAssertEqual(Calculator.evaluate("1,234+1"), "1235"); XCTAssertEqual(Calculator.evaluate("1,234,567*2"), "2469134")
        XCTAssertEqual(Calculator.evaluate("3万*12"), "360000"); XCTAssertEqual(Calculator.evaluate("3.5k*2"), "7000"); XCTAssertEqual(Calculator.evaluate("2.5亿/1万"), "25000")
        XCTAssertNil(Calculator.evaluate("3万"), "光一个数不是算式")
        XCTAssertNil(Calculator.evaluate("1,234"))
    }

    // MARK: E2 / A15 年终奖并入对比 + 盲区

    func testBonusMergeNegativeBaseAndBlindZone() throws {
        func bonus(_ b: String, _ s: String) -> ToolOutput { compute(.tax, ["mode": "bonus", "bonus": b, "bonusSalary": s])! }
        let low = bonus("20000", "3000")
        XCTAssertEqual(line(low, "并入综合所得 · 个税"), "0.00", "E2：月薪低于起征点，负的部分先抵扣奖金"); XCTAssertEqual(line(low, "单独计税 · 个税"), "600.00（3%）"); XCTAssertEqual(line(low, "更省的方式"), "并入综合所得")
        let b = bonus("30000", "6000")
        XCTAssertEqual(line(b, "并入综合所得 · 个税"), "882.00"); XCTAssertEqual(line(b, "单独计税 · 个税"), "900.00（3%）"); XCTAssertEqual(line(b, "更省的方式"), "并入综合所得")
        XCTAssertEqual(line(bonus("60000", "20000"), "并入综合所得 · 个税"), "11,400.00")
        // 盲区
        let z = bonus("36001", "0")
        XCTAssertTrue(line(z, "盲区提示").contains("36,000") && line(z, "盲区提示").contains("2,309.10"), line(z, "盲区提示"))
        XCTAssertTrue(z.notes.contains { $0.contains("少发 1 元") }, z.notes.joined())
        XCTAssertTrue(line(bonus("150000", "0"), "盲区提示").contains("8,400.00"))
        XCTAssertEqual(line(bonus("60000", "0"), "盲区提示"), "", "不在盲区不提示")
        XCTAssertEqual(line(bonus("36000", "0"), "盲区提示"), "", "刚好在临界点上不算")
    }

    // MARK: E3 / A14 五险一金基数封顶

    func testInsuranceCap() throws {
        let o50 = try XCTUnwrap(compute(.tax, ["mode": "salary", "salary": "50000"]))
        XCTAssertEqual(o50.answer, "36,587.83 元/月"); XCTAssertEqual(line(o50, "全年个税"), "86,851.71"); XCTAssertTrue(line(o50, "五险一金（个人）").hasPrefix("6,174.5"))
        let o100 = try XCTUnwrap(compute(.tax, ["mode": "salary", "salary": "100000"]))
        XCTAssertEqual(o100.answer, "69,014.01 元/月"); XCTAssertEqual(line(o100, "全年个税"), "297,737.57")
        XCTAssertEqual(try XCTUnwrap(compute(.tax, ["mode": "salary", "salary": "20000"])).answer, "15,560.00 元/月", "低于上限的不受影响")
        // 上限可改：填 0 = 不封顶（以前的算法）
        XCTAssertEqual(try XCTUnwrap(compute(.tax, ["mode": "salary", "salary": "50000", "insCap": "0"])).answer, "34,785.00 元/月")
        XCTAssertEqual(try XCTUnwrap(compute(.tax, ["mode": "salary", "salary": "100000", "insCap": "0"])).answer, "62,535.00 元/月")
        XCTAssertTrue(o50.notes.contains { $0.contains("封顶 35,283") })
        // 手填金额不封顶
        XCTAssertEqual(line(try XCTUnwrap(compute(.tax, ["mode": "salary", "salary": "50000", "insMode": "amount", "insAmount": "8750", "special": "3000"])), "全年个税"), "67,830.00")
    }

    // MARK: E4 / A13 税后反推税前

    func testGrossFromNet() throws {
        for (net, gross) in [("8000", "9,818.18"), ("15000", "19,245.79"), ("20000", "26,651.52"), ("30000", "40,961.19"), ("50000", "69,389.91")] {
            let o = try XCTUnwrap(compute(.tax, ["mode": "gross", "net": net]), net)
            XCTAssertEqual(o.answer, "税前约 \(gross) 元/月", net)
            XCTAssertEqual(o.copyPlain, gross.replacingOccurrences(of: ",", with: ""))
            // 回算：用反推出的税前月薪正向算，到手应该回到输入
            let back = try XCTUnwrap(compute(.tax, ["mode": "salary", "salary": o.copyPlain]))
            XCTAssertEqual(Double(back.copyPlain)!, Double(net)!, accuracy: 0.01)
        }
        // 一句话入口
        for (s, net) in [("税后2万", "20000"), ("到手15000要税前多少", "15000"), ("税后一万五", "15000"), ("税后 8000 要多少税前", "8000")] {
            let m = try XCTUnwrap(ToolParser.parse(s, ctx: ctx()), s)
            XCTAssertEqual(m.values["mode"], "gross", s); XCTAssertEqual(m.values["net"], net, s)
        }
        XCTAssertEqual(ToolParser.parse("月薪 30000 到手", ctx: ctx())?.values["mode"], "salary", "数字在前、到手在后：仍是正向")
        XCTAssertEqual(ToolParser.parse("税前 25000 税后", ctx: ctx())?.values["mode"], "salary")
        XCTAssertEqual(try XCTUnwrap(compute(.tax, ["mode": "gross", "net": "20000"])).lines.first?.label, "平均每月到手")
    }

    // MARK: E5 / A12 月供反推 + 裸数字

    func testAffordableAmountFromPayment() throws {
        let a = try XCTUnwrap(compute(.mortgage, ["goal": "amount", "payment": "8000", "years": "30", "crate": "3.5"]))
        XCTAssertEqual(a.answer, "178.16 万元"); XCTAssertEqual(a.copyPlain, "178.16"); XCTAssertEqual(line(a, "能贷额度"), "1,781,559.88 元")
        XCTAssertEqual(try XCTUnwrap(compute(.mortgage, ["goal": "amount", "payment": "10000", "years": "30", "crate": "3.5"])).answer, "222.69 万元")
        XCTAssertEqual(try XCTUnwrap(compute(.mortgage, ["goal": "amount", "payment": "15000", "years": "25", "crate": "3.5"])).answer, "299.63 万元")
        XCTAssertEqual(try XCTUnwrap(compute(.mortgage, ["goal": "amount", "payment": "8000", "years": "30", "crate": "0"])).answer, "288.00 万元", "零利率")
        // 反推出的贷款额，正向算月供应回到 8000
        let fwd = try XCTUnwrap(compute(.mortgage, ["amount": "178.155988", "years": "30", "crate": "3.5"]))
        XCTAssertEqual(Double(fwd.copyPlain)!, 8000, accuracy: 0.01)
        let m = try XCTUnwrap(ToolParser.parse("月供8000", ctx: ctx()))
        XCTAssertEqual(m.values["goal"], "amount"); XCTAssertEqual(m.output.answer, "178.16 万元", "默认 30 年 3.5%")
        XCTAssertEqual(ToolParser.parse("房贷 300万 月供8000", ctx: ctx())?.values["goal"] ?? "payment", "payment", "有贷款额就是正向")
    }

    func testBareNumbersAreNotWan() {
        XCTAssertNil(ToolParser.parse("房贷 8000 30年", ctx: ctx()), "8000 是 8000 万还是 8000 元？不猜（0.23.0：≤5000 按万、≥10000 按元，中间不猜）")
        let p = ToolParser.partial("房贷 8000 30年", ctx: ctx())
        XCTAssertEqual(p?.tool, .mortgage); XCTAssertEqual(p?.values["years"], "30"); XCTAssertEqual(p?.values["amount"], "")
        XCTAssertEqual(p?.reason, "贷款金额要写上单位，比如 300万")
        XCTAssertEqual(ToolParser.parse("房贷 3000000 30年", ctx: ctx())?.values["amount"], "300", "大于一万当元")
    }

    // MARK: E7 日期

    func testWorkdaysIncludeStartAndBothDayCounts() throws {
        let one = try XCTUnwrap(compute(.date, ["mode": "between", "from": "2026-03-09", "to": "2026-03-13", "workdays": "1"]))
        XCTAssertEqual(one.answer, "5 个工作日", "周一到周五请 5 天假")
        let span = try XCTUnwrap(compute(.date, ["mode": "between", "from": "2026-03-08", "to": "2026-03-10"]))
        XCTAssertEqual(span.answer, "2 天"); XCTAssertEqual(line(span, "含首尾天数"), "3 天"); XCTAssertTrue(span.summary.contains("含首尾 3 天"), span.summary)
        XCTAssertEqual(try XCTUnwrap(compute(.date, ["mode": "between", "from": "2026-09-28", "to": "2026-10-12", "workdays": "1"])).answer, "7 个工作日")
        XCTAssertEqual(try XCTUnwrap(compute(.date, ["mode": "between", "from": "2026-03-09", "to": "2026-03-09", "workdays": "1"])).answer, "1 个工作日", "同一天（工作日）算 1 天")
    }

    // MARK: E8 时间戳

    func testTimestampMillisMicrosNanos() throws {
        let ms = try XCTUnwrap(ToolParser.parse("1730000000123", ctx: ctx()))
        XCTAssertEqual(ms.output.answer, "2024-10-27 11:33:20.123"); XCTAssertEqual(line(ms.output, "毫秒"), "1730000000123"); XCTAssertEqual(line(ms.output, "秒"), "1730000000")
        let us = try XCTUnwrap(ToolParser.parse("1730000000123456", ctx: ctx()))
        XCTAssertEqual(us.output.answer, "2024-10-27 11:33:20.123456"); XCTAssertEqual(line(us.output, "微秒"), "1730000000123456")
        let ns = try XCTUnwrap(ToolParser.parse("1730000000123456789", ctx: ctx()))
        XCTAssertEqual(ns.output.answer, "2024-10-27 11:33:20.123456789"); XCTAssertEqual(line(ns.output, "纳秒"), "1730000000123456789")
        XCTAssertEqual(try XCTUnwrap(ToolParser.parse("1730000000500", ctx: ctx())).output.answer, "2024-10-27 11:33:20.5", "末尾的 0 去掉")
        XCTAssertEqual(try XCTUnwrap(ToolParser.parse("1730000000000", ctx: ctx())).output.answer, "2024-10-27 11:33:20", "整秒不带小数")
        XCTAssertFalse(line(ms.output, "相对现在").isEmpty)
        XCTAssertNil(TimeTool.nanoseconds(from: "1730000000123456789012")); XCTAssertNil(TimeTool.nanoseconds(from: "17300000001"))
        XCTAssertNotNil(TimeTool.timestamp(from: "1700000000123456"))
    }

    // MARK: E9 清明

    func testQingmingTwentiethCentury() {
        let c = ctx()
        func qm(_ y: Int) -> String? { Festivals.lookup("清明").flatMap { Festivals.date(of: $0, year: y, ctx: c) }.map { Fmt.md($0, c.calendar) } }
        // 与太阳黄经 15° 的独立复算一致（verify_022.py：1901～2099 共 199 年 0 处不符，旧公式 77 处不符）
        for (y, want) in [(1950, "04-05"), (1980, "04-04"), (1990, "04-05"), (1999, "04-05"), (2000, "04-04"), (2008, "04-04"), (2026, "04-05"), (2027, "04-05")] { XCTAssertEqual(qm(y), want, "\(y)") }
    }

    // MARK: E10 图片压缩变大不生成

    func testCompressThatWouldGrowIsDropped() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-c22-img-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func makeImage(_ size: Int, noise: Bool) -> CGImage {
            var px = [UInt8](repeating: 0, count: size * size * 4)
            var g = SystemRandomNumberGenerator()
            for i in 0..<size * size {
                let v = noise ? UInt8.random(in: 0...255, using: &g) : UInt8(truncatingIfNeeded: (i % size) * 255 / size)
                px[i * 4] = v; px[i * 4 + 1] = noise ? UInt8.random(in: 0...255, using: &g) : v; px[i * 4 + 2] = noise ? UInt8.random(in: 0...255, using: &g) : 128; px[i * 4 + 3] = 255
            }
            let ctx = CGContext(data: &px, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            return ctx.makeImage()!
        }
        func write(_ img: CGImage, _ name: String, type: UTType, quality: Double?) -> URL {
            let url = dir.appendingPathComponent(name)
            let d = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(d, img, quality.map { [kCGImageDestinationLossyCompressionQuality: $0] as CFDictionary })
            XCTAssertTrue(CGImageDestinationFinalize(d))
            return url
        }
        // 已经压得很狠的 JPEG（质量 0.05）：再按 80% 压只会变大
        let tiny = write(makeImage(64, noise: false), "tiny.jpg", type: .jpeg, quality: 0.05)
        let r1 = ImageTools.run([tiny], op: .compress)
        XCTAssertTrue(r1.outputs.isEmpty); XCTAssertEqual(r1.notSmaller, 1); XCTAssertEqual(r1.failed, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("tiny-压缩.jpg").path), "变大的不留文件")
        XCTAssertEqual(ImageTools.summary(r1), "这张图已经是最小了，没有生成新文件")
        // 噪点 PNG 压成 JPEG：明显变小，照常生成，提示写前后大小
        let big = write(makeImage(300, noise: true), "noise.png", type: .png, quality: nil)
        let r2 = ImageTools.run([big], op: .compress)
        XCTAssertEqual(r2.outputs.count, 1); XCTAssertEqual(r2.items.first?.name, "noise.png"); XCTAssertLessThan(r2.items[0].after, r2.items[0].before)
        XCTAssertTrue(ImageTools.summary(r2).contains("noise.png"), ImageTools.summary(r2))
        let both = ImageTools.run([tiny, big], op: .compress)
        XCTAssertEqual(both.notSmaller, 1); XCTAssertEqual(both.outputs.count, 1)
        XCTAssertTrue(ImageTools.summary(both).contains("已经是最小"), ImageTools.summary(both))
    }

    // MARK: H4 字段级出错 + 面板兜底行 + 命令说明

    func testFieldLevelIssues() {
        let c = ctx()
        func issues(_ t: ToolID, _ v: [String: String]) -> [String: String] { ToolEngine.issues(t, values: v, ctx: c) }
        XCTAssertEqual(issues(.mortgage, ["years": "2.5"])["years"], "年限要是 1～50 的整数")
        XCTAssertEqual(issues(.mortgage, ["crate": "31"])["crate"], "利率要在 0～30 之间")
        XCTAssertEqual(issues(.mortgage, ["amount": "0"])["amount"], "金额要大于 0")
        XCTAssertEqual(issues(.fx, ["amount": "abc"])["amount"], "金额要是数字")
        XCTAssertEqual(issues(.percent, ["mode": "change", "a": "0", "b": "5"])["a"], "原值不能是 0")
        XCTAssertEqual(issues(.percent, ["mode": "ratio", "a": "5", "b": "0"])["b"], "整体不能是 0")
        XCTAssertEqual(issues(.tax, ["mode": "salary", "salary": "5000", "insMode": "amount", "insAmount": "6000"])["insAmount"], "五险一金不能超过月薪")
        XCTAssertEqual(issues(.date, ["mode": "between", "from": "2026-13-01", "to": "2026-01-01"])["from"], "起始日期不对，写成 2026-10-29 这样")
        XCTAssertEqual(issues(.timezone, ["time": "25:00", "date": "2026-10-29", "from": "local", "to": "Asia/Tokyo"])["time"], "时间要写成 15:00 这样（24 小时制）")
        XCTAssertEqual(issues(.rmb, ["amount": "-5"])["amount"], "金额要是数字，最多两位小数，不超过 9999 万亿")
        XCTAssertEqual(issues(.holiday, ["mode": "tosolar", "year": "2026", "lmonth": "2", "lday": "30"])["lday"], "这一年的农历没有这一天")
        XCTAssertNotNil(issues(.timestamp, ["input": "abc"])["input"])
        XCTAssertTrue(issues(.mortgage, ["years": "30"]).isEmpty, "能算出来就没有问题")
        // 每个工具默认值都没有问题（能出结果）
        for t in ToolID.defaultOrder where t != .calc && t != .wordcount && t != .dev { XCTAssertTrue(issues(t, [:]).isEmpty, t.rawValue) }
        // 每个算不出来的情况都能给出至少一条原因
        for (t, v) in [(ToolID.mortgage, ["years": "0"]), (.fx, ["amount": ""]), (.tax, ["salary": "-1"]), (.unit, ["value": "x"]), (.percent, ["a": "", "b": "1"]), (.date, ["mode": "add", "n": "-1"])] as [(ToolID, [String: String])] {
            XCTAssertNil(ToolEngine.compute(t, values: v, ctx: c), "\(t.rawValue) \(v)")
            XCTAssertFalse(issues(t, v).isEmpty, "\(t.rawValue) \(v) 算不出来却没说原因")
        }
    }

    func testPartialRowInPanel() throws {
        func run(_ q: String, enabled: Set<ToolPlugin> = Set(ToolPlugin.allCases)) -> [SearchRow] {
            var c = ctx(); c.enabled = enabled
            return PanelSearch.run(query: q, sources: PanelSearchSources(toolContext: c))
        }
        let rows = run("房贷 8000 30年")
        let first = try XCTUnwrap(rows.first)
        XCTAssertEqual(first.kind, .toolOpen)
        guard case .openToolPrefilled(let tool, let values) = first.command else { return XCTFail("不是兜底行") }
        XCTAssertEqual(tool, .mortgage); XCTAssertEqual(values["years"], "30")
        XCTAssertTrue(first.title.hasPrefix("打开房贷计算器（已填"), first.title); XCTAssertTrue(first.title.contains("30"), first.title)
        XCTAssertEqual(first.detail, "贷款金额要写上单位，比如 300万")
        XCTAssertEqual(PanelSearch.topIndex(rows), 0)
        // 没加载这个工具：不出现
        XCTAssertFalse(run("房贷 8000 30年", enabled: []).contains { if case .openToolPrefilled = $0.command { return true }; return false })
        // 能算出来的不出兜底行；普通文字不出
        XCTAssertFalse(run("房贷 300万 30年").contains { if case .openToolPrefilled = $0.command { return true }; return false })
        XCTAssertFalse(run("你好").contains { if case .openToolPrefilled = $0.command { return true }; return false })
        // 窗口：预填后字段下有原因
        let name = "zapthen.c22.window.\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: name)!
        defer { suite.removePersistentDomain(forName: name) }
        let ps = ToolPluginStore(defaults: suite); ps.set(.mortgage, true)
        let model = ToolsWindowModel(store: ToolsPrefsStore(defaults: suite), calc: CalcPadModel(store: CalcPadStore(defaults: suite), initialText: ""), plugins: ToolPluginsModel(store: ps), context: { self.ctx() })
        model.open(.mortgage, values: values)
        XCTAssertNil(model.output); XCTAssertEqual(model.issues["amount"], "贷款金额要写上单位，比如 300万")
        model.set("amount", "300")
        XCTAssertNotNil(model.output); XCTAssertTrue(model.issues.isEmpty)
        model.set("years", "2.5")
        XCTAssertEqual(model.issues["years"], "年限要是 1～50 的整数")
    }

    func testCommandNoticesA27() {
        let src = PanelSearchSources(runningApps: [RunningAppRef(pid: 100, bundleID: "com.x", name: "微信")], ownPID: 1,
                                     portLookup: { $0 == 8080 ? [PortProcess(pid: 1, command: "launchd", uid: 0)] : [] }, currentUID: 501)
        func titles(_ q: String) -> [String] { PanelSearch.run(query: q, sources: src).filter { $0.kind == .process }.map(\.title) }
        XCTAssertEqual(titles("端口 3000"), ["没有程序在用端口 3000"])
        XCTAssertEqual(titles("端口 8080"), ["端口 8080 被系统或其他账户的程序占用"])
        XCTAssertEqual(titles("关闭 不存在的软件"), ["没有找到名叫「不存在的软件」的运行中的 App"])
        XCTAssertEqual(titles("关闭 微信").count, 1)
        var c = ctx(); c.enabled = []
        XCTAssertTrue(PanelSearch.run(query: "端口 3000", sources: PanelSearchSources(portLookup: { _ in [] }, toolContext: c)).filter { $0.kind == .process }.isEmpty, "没加载这个工具不出现")
    }

    // MARK: 面板键

    func testCopyVariantKeys() {
        let entry = EntryModel(EntryInputs())
        let home = PanelHomeModel(entry: entry, sources: PanelSearchSources(toolContext: ctx()))
        var chosen: [SearchCommand] = [], variants: [(String, ToolCopyVariant)] = []
        home.onChooseResult = { r, _, _ in chosen.append(r.command) }
        home.onCopyVariant = { r, v in variants.append((r.title, v)) }
        home.query = "100 美元"
        let row = home.results[0]
        XCTAssertEqual(row.copyPlain, String(format: "%.2f", 100 * ctx().rates.rate(from: "USD", to: "CNY")!)); XCTAssertEqual(row.extraLines.count, 3)
        XCTAssertTrue(home.handle(HomeKey(keyCode: 36, option: true))); XCTAssertTrue(home.handle(HomeKey(keyCode: 36, shift: true)))
        XCTAssertEqual(variants.map(\.1), [.withUnit, .equation]); XCTAssertEqual(chosen.count, 0)
        XCTAssertTrue(home.handle(HomeKey(keyCode: 36))); XCTAssertEqual(chosen.count, 1, "回车仍走原来的选择，AppController 里复制 copyPlain")
        home.query = "200+10%"
        XCTAssertEqual(home.results[0].copyEquation, "200+10% = 220")
        variants = []
        XCTAssertTrue(home.handle(HomeKey(keyCode: 36, shift: true))); XCTAssertEqual(variants.map(\.1), [.equation])
        var notes = 0
        home.onQuickNote = { _, _ in notes += 1 }
        XCTAssertTrue(home.handle(HomeKey(keyCode: 36, option: true))); XCTAssertEqual(notes, 1, "算式行 ⌥回车仍是记笔记")
    }

    // MARK: 笔记显示打磨

    func testNoteDisplayPlan() {
        let text = "- [ ] 买菜\n- [x] 交电费\n- 苹果\n![](attachments/a.png)\n![](attachments/missing.png)\n普通一行"
        let doc = MarkdownScan.scan(text)
        let ns = text as NSString
        let plan = NoteDisplayPlan.build(doc: doc, text: ns, caret: nil, imageExists: { $0 == "attachments/a.png" })
        // 待办：「- 」藏、「[」画成方框、「 ]」藏
        XCTAssertEqual(plan[0], .hide); XCTAssertEqual(plan[1], .hide); XCTAssertEqual(plan[2], .box(done: false)); XCTAssertEqual(plan[3], .hide); XCTAssertEqual(plan[4], .hide); XCTAssertNil(plan[5], "「]」后面的空格留着当间距")
        let l2 = (text as NSString).range(of: "- [x]").location
        XCTAssertEqual(plan[l2 + 2], .box(done: true)); XCTAssertEqual(plan[l2 + 3], .hide)
        let l3 = ns.range(of: "- 苹果").location
        XCTAssertEqual(plan[l3], .bullet); XCTAssertNil(plan[l3 + 1])
        // 图片行：图在才藏路径
        let img = ns.range(of: "![](attachments/a.png)")
        for i in 0..<img.length { XCTAssertEqual(plan[img.location + i], .hide) }
        let missing = ns.range(of: "![](attachments/missing.png)")
        XCTAssertNil(plan[missing.location], "找不到图片文件时不藏路径")
        // 光标所在行原样显示
        let caret = NoteDisplayPlan.build(doc: doc, text: ns, caret: 3, imageExists: { _ in true })
        XCTAssertNil(caret[0]); XCTAssertNil(caret[2]); XCTAssertEqual(caret[l3], .bullet)
        // 普通文字、有序列表、引用不动（0.23.0：标题前的 # 也藏，见 Card23NotesTests）
        XCTAssertTrue(NoteDisplayPlan.build(doc: MarkdownScan.scan("1. 一\n> 引用\n普通"), text: "1. 一\n> 引用\n普通" as NSString, caret: nil, imageExists: { _ in true }).isEmpty)
    }

    func testNoteEditorHidesSymbolsButKeepsText() throws {
        let tv = NoteNSTextView.make()
        tv.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        let img = NSImage(size: NSSize(width: 40, height: 30))
        tv.imageResolver = { $0 == "attachments/a.png" ? img : nil }
        let text = "- [ ] 买菜\n- 苹果\n![](attachments/a.png)"
        tv.load(text)
        XCTAssertEqual(tv.string, text, "存盘内容不变")
        let layout = try XCTUnwrap(tv.layoutManager); let container = try XCTUnwrap(tv.textContainer)
        layout.ensureLayout(for: container)
        func prop(_ charIndex: Int) -> NSLayoutManager.GlyphProperty { layout.propertyForGlyph(at: layout.glyphIndexForCharacter(at: charIndex)) }
        XCTAssertTrue(prop(0).contains(.null), "待办的「- 」不显示")
        XCTAssertFalse(prop(2).contains(.null), "方框那个字形显示")
        let ns = text as NSString
        XCTAssertTrue(prop(ns.range(of: "attachments").location).contains(.null), "图片路径不显示")
        XCTAssertFalse(prop(ns.range(of: "买菜").location).contains(.null))
        // 光标在待办那一行（编辑器有焦点时）：原样显示
        tv.setSelectedRange(NSRange(location: 3, length: 0))
        tv.glyphDisplay.plan = NoteDisplayPlan.build(doc: MarkdownScan.scan(text), text: ns, caret: 3, imageExists: { _ in true })
        XCTAssertNil(tv.glyphDisplay.plan[0])
    }
}
