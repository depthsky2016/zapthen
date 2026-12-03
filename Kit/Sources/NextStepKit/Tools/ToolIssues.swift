import Foundation

// 0.22.0 H4：算不出结果时说清楚为什么。以前 compute 失败只返回 nil，窗口里只剩一句「填好上面的内容」。
// 这里按工具逐个字段检查（和各工具 compute 里的卡口一一对应），返回 [字段 id: 原因]；窗口在出错的字段下标红写这句话，
// 面板里「打开 X（已填…）」那一行的第二行也用第一条原因。compute 能出结果时返回空。

extension ToolEngine {
    public static func issues(_ tool: ToolID, values v: [String: String], ctx: ToolContext) -> [String: String] {
        let full = normalized(tool, values: v, ctx: ctx)
        guard compute(tool, values: v, ctx: ctx) == nil else { return [:] }
        var out: [String: String]
        switch tool {
        case .fx: out = fxIssues(full, ctx)
        case .date: out = dateIssues(full, ctx)
        case .mortgage: out = mortgageIssues(full)
        case .tax: out = taxIssues(full)
        case .holiday: out = holidayIssues(full, ctx)
        case .unit: out = Num.parse(full["value"]) == nil ? ["value": L("数值要是数字")] : [:]
        case .timezone: out = timezoneIssues(full, ctx)
        case .percent: out = percentIssues(full)
        case .rmb: out = RMB.upper(full["amount"] ?? "") == nil ? ["amount": L("金额要是数字，最多两位小数，不超过 9999 万亿")] : [:]
        case .random: out = randomIssues(full)
        case .wordcount: out = (full["text"] ?? "").isEmpty ? ["text": L("先粘贴要统计的文字")] : ["text": L("文字太长了，最多 100 万个字符")]
        case .dev: out = DevTool.issues(full, ctx)
        case .timestamp: out = ["input": L("写成 10 / 13 位时间戳，或 2026-10-29 20:30:00 这样的日期时间")]
        case .calc: out = [:]
        }
        return out
    }

    private static func randomIssues(_ v: [String: String]) -> [String: String] {
        var out: [String: String] = [:]
        switch v["kind"] ?? "number" {
        case "coin": if !(RandomTool.intValue(v["coins"]).map { (1...20).contains($0) } ?? false) { out["coins"] = L("次数要是 1～20 的整数") }
        case "dice":
            if !(RandomTool.intValue(v["dice"]).map { (1...20).contains($0) } ?? false) { out["dice"] = L("骰子个数要是 1～20 的整数") }
        case "draw":
            let n = RandomTool.splitOptions(v["options"] ?? "").count
            if n < 2 { out["options"] = L("至少写两个选项，用空格或逗号隔开") }
            else if !(RandomTool.intValue(v["drawCount"]).map { (1...min(n, 50)).contains($0) } ?? false) { out["drawCount"] = L("要抽 1～%@ 个", String(min(n, 50))) }
        default:
            let lo = Num.parse(v["min"]), hi = Num.parse(v["max"])
            if lo == nil { out["min"] = L("最小值要是数字") }
            if hi == nil { out["max"] = L("最大值要是数字") }
            if let lo, let hi, lo > hi { out["max"] = L("最大值要不小于最小值") }
            if !(RandomTool.intValue(v["count"]).map { (1...100).contains($0) } ?? false) { out["count"] = L("个数要是 1～100 的整数") }
            else if out.isEmpty, v["unique"] == "1", let lo, let hi, let n = RandomTool.intValue(v["count"]) {
                if lo != lo.rounded() || hi != hi.rounded() { out["unique"] = L("小数没法不重复，请选「可以重复」") }
                else if Double(n) > hi - lo + 1 { out["count"] = L("范围里只有 %@ 个数，抽不了这么多不重复的", Fmt.grouped(hi - lo + 1, maxDecimals: 0)) }
            }
        }
        return out
    }

    private static func fxIssues(_ v: [String: String], _ ctx: ToolContext) -> [String: String] {
        guard let a = Num.parse(v["amount"]) else { return ["amount": L("金额要是数字")] }
        if abs(a) >= 1e15 { return ["amount": L("金额太大了")] }
        if ctx.rates.rate(from: v["from"] ?? "", to: v["to"] ?? "") == nil { return ["to": L("没有这个币种的汇率")] }
        return [:]
    }

    private static func dateIssues(_ v: [String: String], _ ctx: ToolContext) -> [String: String] {
        let cal = ctx.calendar
        var out: [String: String] = [:]
        if v["mode"] == "weekday" {
            if Fmt.parseYMD(v["on"] ?? "", cal) == nil { out["on"] = L("日期不对，写成 2026-10-29 这样") } else { out["on"] = L("日期要在 1900～2200 年之间") }
            return out
        }
        if Fmt.parseYMD(v["from"] ?? "", cal) == nil { out["from"] = L("起始日期不对，写成 2026-10-29 这样") }
        if v["mode"] == "add" {
            guard let n = Int(v["n"] ?? ""), n >= 0 else { out["n"] = L("数量要是 0 或更大的整数"); return out }
            if n > 100_000 { out["n"] = L("数量最多 100000") }
            else if (v["unit"] ?? "") == "workday", n > 5000 { out["n"] = L("按工作日算，最多 5000 个") }
        } else {
            if Fmt.parseYMD(v["to"] ?? "", cal) == nil { out["to"] = L("结束日期不对，写成 2026-10-29 这样") }
            else if out["from"] == nil, let a = Fmt.parseYMD(v["from"] ?? "", cal), let b = Fmt.parseYMD(v["to"] ?? "", cal),
                    abs(cal.dateComponents([.day], from: a, to: b).day ?? 0) > 365 * 200 { out["to"] = L("两个日期隔得太远了（最多 200 年）") }
        }
        return out
    }

    private static func mortgageIssues(_ v: [String: String]) -> [String: String] {
        var out: [String: String] = [:]
        if let y = Num.parse(v["years"]) { if y < 1 || y > 50 || y != y.rounded() { out["years"] = L("年限要是 1～50 的整数") } } else { out["years"] = L("年限要是 1～50 的整数") }
        func rate(_ key: String) { if let r = Num.parse(v[key]) { if r < 0 || r > 30 { out[key] = L("利率要在 0～30 之间") } } else { out[key] = L("利率要是数字，比如 3.5") } }
        func wan(_ key: String, allowZero: Bool = false) {
            let t = (v[key] ?? "").trimmingCharacters(in: .whitespaces)
            if t.isEmpty { out[key] = L("贷款金额要写上单位，比如 300万"); return }
            guard let a = Num.parse(t) else { out[key] = L("金额要是数字，单位万元"); return }
            if a < 0 || (a == 0 && !allowZero) { out[key] = L("金额要大于 0") } else if a * 10_000 > 1e10 { out[key] = L("金额太大了") }
        }
        let type = v["type"] ?? "commercial"
        // 商贷利率：填了 LPR 加点就查加点，否则查利率本身
        func commercialRate() {
            if !(v["lprBp"] ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
                if let bp = Num.parse(v["lprBp"]) { if abs(bp) > 300 { out["lprBp"] = L("加点要在 −300～300 基点之间") } } else { out["lprBp"] = L("加点要是数字，比如 20 或 −30") }
            } else { rate("crate") }
        }
        let goal = v["goal"] ?? "payment"
        if goal == "amount" {
            if let p = Num.parse(v["payment"]) { if p <= 0 || p > 1e8 { out["payment"] = L("月供要大于 0") } } else { out["payment"] = L("月供要是数字，单位元") }
            if type == "fund" { rate("frate") } else { commercialRate() }
            return out
        }
        if goal == "price" || goal == "prepay", type == "combo" {
            out["type"] = goal == "price" ? L("房价 + 首付算贷款额时，请选商业贷款或公积金贷款") : L("提前还款请选商业贷款或公积金贷款")
            return out
        }
        if goal == "price" {
            if let p = Num.parse(v["price"]) { if p <= 0 || p * 10_000 > 1e10 { out["price"] = L("房价要大于 0，单位万元") } } else { out["price"] = L("房价要是数字，单位万元") }
            if let d = Num.parse(v["downPct"]) { if d < 0 || d >= 100 { out["downPct"] = L("首付比例要在 0～100 之间，比如 30") } } else { out["downPct"] = L("首付比例要是数字，比如 30") }
            if type == "fund" { rate("frate") } else { commercialRate() }
            return out
        }
        if goal == "prepay" {
            wan("amount")
            if type == "fund" { rate("frate") } else { commercialRate() }
            let n = Int(Num.parse(v["years"]) ?? 0) * 12
            if let k = Num.parse(v["prepayAt"]) {
                if k < 1 || k != k.rounded() || (n > 0 && Int(k) >= n) { out["prepayAt"] = n > 0 ? L("已还期数要是 1～%@ 之间的整数", String(n - 1)) : L("已还期数要是整数") }
            } else { out["prepayAt"] = L("已还期数要是整数") }
            if let x = Num.parse(v["prepayAmt"]) {
                if x <= 0 { out["prepayAmt"] = L("一次还的金额要大于 0") }
                else if out.isEmpty, let amt = Num.parse(v["amount"]), let r = MortgageTool.rate(v), let k = Num.parse(v["prepayAt"]) {
                    let rows = MortgageTool.schedule(principal: amt * 10_000, annualRatePercent: r, months: n, annuity: (v["method"] ?? "annuity") == "annuity")
                    if rows.indices.contains(Int(k) - 1), x * 10_000 >= rows[Int(k) - 1].remaining - 0.005 {
                        out["prepayAmt"] = L("一次还的金额要小于当时的剩余本金 %@ 万", Fmt.grouped(rows[Int(k) - 1].remaining / 10_000, maxDecimals: 2))
                    }
                }
            } else { out["prepayAmt"] = (v["prepayAmt"] ?? "").isEmpty ? L("一次还多少要写上，比如 20万") : L("金额要是数字，单位万元") }
            return out
        }
        switch type {
        case "combo":
            wan("camount", allowZero: true); wan("famount", allowZero: true)
            if out["camount"] == nil, out["famount"] == nil, (Num.parse(v["camount"]) ?? 0) + (Num.parse(v["famount"]) ?? 0) <= 0 { out["camount"] = L("商贷和公积金至少要有一项大于 0") }
            commercialRate(); rate("frate")
        case "fund": wan("amount"); rate("frate")
        default: wan("amount"); commercialRate()
        }
        return out
    }

    private static func taxIssues(_ v: [String: String]) -> [String: String] {
        var out: [String: String] = [:]
        let mode = v["mode"] ?? "salary"
        if mode == "labor" {
            if let r = Num.parse(v["labor"]) { if r <= 0 || r > 1e9 { out["labor"] = L("劳务报酬要大于 0") } } else { out["labor"] = L("劳务报酬要是数字，单位元") }
            return out
        }
        if mode == "annual" {
            if let r = Num.parse(v["income"]) { if r <= 0 { out["income"] = L("全年收入要大于 0") } } else { out["income"] = L("全年收入要是数字，单位元") }
            for (k, name) in [("annualIns", L("五险一金")), ("annualSpecial", L("专项附加扣除"))] {
                if let x = Num.parse(v[k]) { if x < 0 { out[k] = L("%@不能是负数", name) } } else { out[k] = L("要是数字，没有就填 0") }
            }
            if (v["prepaid"] ?? "").trimmingCharacters(in: .whitespaces).isEmpty { out["prepaid"] = L("全年已预缴的个税要写上，没有就填 0") }
            else if let x = Num.parse(v["prepaid"]) { if x < 0 { out["prepaid"] = L("已预缴不能是负数") } } else { out["prepaid"] = L("要是数字，单位元") }
            let b = (v["annualBonus"] ?? "").trimmingCharacters(in: .whitespaces)
            if !b.isEmpty { if let x = Num.parse(b) { if x < 0 { out["annualBonus"] = L("年终奖不能是负数") } } else { out["annualBonus"] = L("年终奖要是数字") } }
            return out
        }
        if mode != "bonus" {
            if (v["insMode"] ?? "rate") == "amount" { if Num.parse(v["insAmount"]) == nil { out["insAmount"] = L("金额要是数字") } }
            else {
                if Num.parse(v["insRate"]) == nil { out["insRate"] = L("比例要是数字，比如 17.5") }
                if Num.parse(v["insCap"]) == nil { out["insCap"] = L("上限要是数字，0 表示不封顶") }
            }
        }
        if let s = Num.parse(v["special"]) { if s < 0 { out["special"] = L("专项附加扣除不能是负数") } } else if mode != "bonus" || !(v["special"] ?? "").isEmpty { out["special"] = L("要是数字") }
        switch mode {
        case "bonus":
            if let b = Num.parse(v["bonus"]) { if b <= 0 || b > 1e9 { out["bonus"] = L("年终奖要大于 0") } } else { out["bonus"] = L("年终奖要是数字") }
        case "gross":
            if let n = Num.parse(v["net"]) { if n <= 0 || n >= 1e8 { out["net"] = L("到手金额要大于 0") } } else { out["net"] = L("到手金额要是数字") }
        default:
            if let s = Num.parse(v["salary"]) {
                if s <= 0 || s > 1e8 { out["salary"] = L("月薪要大于 0") }
                else if out["insAmount"] == nil, out["insRate"] == nil, let ins = TaxTool.insurance(v, salary: s), ins > s { out["insAmount"] = L("五险一金不能超过月薪") }
            } else { out["salary"] = L("月薪要是数字") }
        }
        return out
    }

    private static func holidayIssues(_ v: [String: String], _ ctx: ToolContext) -> [String: String] {
        switch v["mode"] ?? "festival" {
        case "lunar": return Fmt.parseYMD(v["date"] ?? "", ctx.calendar) == nil ? ["date": L("日期不对，写成 2026-10-29 这样")] : [:]
        case "tosolar":
            guard let y = Int(v["year"] ?? ""), (1901...2099).contains(y) else { return ["year": L("年份要在 1901～2099 之间")] }
            return ["lday": L("这一年的农历没有这一天")]
        case "next": return [:]
        default:
            guard let y = Int(v["year"] ?? ""), (1901...2099).contains(y) else { return ["year": L("年份要在 1901～2099 之间")] }
            return ["festival": L("这一年算不出这个节日")]
        }
    }

    private static func timezoneIssues(_ v: [String: String], _ ctx: ToolContext) -> [String: String] {
        var out: [String: String] = [:]
        if Rx.full(#"\s*(\d{1,2})[:：](\d{2})\s*"#, v["time"] ?? "").flatMap({ g in Int(g[1] ?? "").flatMap { h in Int(g[2] ?? "").map { (0...23).contains(h) && (0...59).contains($0) } } }) != true {
            out["time"] = L("时间要写成 15:00 这样（24 小时制）")
        }
        if Fmt.parseYMD(v["date"] ?? "", ctx.calendar) == nil { out["date"] = L("日期不对，写成 2026-10-29 这样") }
        return out
    }

    private static func percentIssues(_ v: [String: String]) -> [String: String] {
        var out: [String: String] = [:]
        if (v["mode"] ?? "") == "fullcut" {
            if let a = Num.parse(v["a"]) { if a <= 0 { out["a"] = L("消费金额要大于 0") } } else { out["a"] = L("要是数字") }
            let thr = Num.parse(v["thr"])
            if let t = thr { if t <= 0 { out["thr"] = L("门槛要大于 0") } } else { out["thr"] = L("要是数字") }
            if let c = Num.parse(v["cut"]) { if c <= 0 { out["cut"] = L("减的钱要大于 0") } else if let t = thr, c >= t { out["cut"] = L("减的钱要小于门槛") } } else { out["cut"] = L("要是数字") }
            return out
        }
        if (v["mode"] ?? "") == "foldOf" {
            if let a = Num.parse(v["a"]) { if a <= 0 { out["a"] = L("原价要大于 0") } } else { out["a"] = L("要是数字") }
            if let b = Num.parse(v["b"]) { if b < 0 { out["b"] = L("现价不能是负数") } else if let a = Num.parse(v["a"]), b > a { out["b"] = L("现价比原价还高，不是打折") } } else { out["b"] = L("要是数字") }
            return out
        }
        if Num.parse(v["a"]) == nil { out["a"] = L("要是数字") }
        if let b = Num.parse(v["b"]) {
            switch v["mode"] ?? "discount" {
            case "discount": if b <= 0 { out["b"] = L("折数要大于 0，比如 8 或 8.5") }
            case "ratio": if b == 0 { out["b"] = L("整体不能是 0") }
            case "original": if 1 + b / 100 == 0 { out["b"] = L("涨跌幅不能是 −100%") }
            default: break
            }
        } else { out["b"] = L("要是数字") }
        if (v["mode"] ?? "") == "change", Num.parse(v["a"]) == 0 { out["a"] = L("原值不能是 0") }
        return out
    }
}
