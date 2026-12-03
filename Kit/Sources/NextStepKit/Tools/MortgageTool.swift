import Foundation

// 房贷月供：商贷 / 公积金 / 组合，等额本息 / 等额本金。利率只是默认值，用户可改（实际利率以合同为准）。
// 默认：商贷 3.5%（5 年期以上 LPR，2026-10-20 的单一来源数据），公积金 2.6%（5 年以上）。

enum MortgageTool {
    static let defaultCommercialRate = 3.5
    static let defaultFundRate = 2.6

    struct Row { var payment: Double; var principal: Double; var interest: Double; var remaining: Double }

    /// 逐月还款表。annualRatePercent 是年利率（%）。
    static func schedule(principal: Double, annualRatePercent: Double, months n: Int, annuity: Bool) -> [Row] {
        guard principal > 0, n > 0 else { return [] }
        let r = annualRatePercent / 100 / 12
        var rows: [Row] = []
        var balance = principal
        if annuity {
            let pay = r == 0 ? principal / Double(n) : principal * r * pow(1 + r, Double(n)) / (pow(1 + r, Double(n)) - 1)
            for i in 0..<n {
                let interest = balance * r
                var prin = pay - interest
                if i == n - 1 { prin = balance }                       // 最后一期把尾差收掉
                balance = max(0, balance - prin)
                rows.append(Row(payment: prin + interest, principal: prin, interest: interest, remaining: balance))
            }
        } else {
            let prin = principal / Double(n)
            for _ in 0..<n {
                let interest = balance * r
                balance = max(0, balance - prin)
                rows.append(Row(payment: prin + interest, principal: prin, interest: interest, remaining: balance))
            }
        }
        return rows
    }

    static func defaults(_ ctx: ToolContext) -> [String: String] {
        ["goal": "payment", "type": "commercial", "method": "annuity", "amount": "100", "camount": "100", "famount": "50", "years": "30", "payment": "8000",
         "crate": Fmt.trimmed(defaultCommercialRate, 2), "frate": Fmt.trimmed(defaultFundRate, 2), "lprBp": "",
         "price": "500", "downPct": "30", "prepayAt": "36", "prepayAmt": "20", "prepayMode": "shorten"]
    }

    static func fields(_ v: [String: String], _ ctx: ToolContext) -> [ToolField] {
        [
            ToolField("goal", L("算什么"), .choice([ToolChoice("payment", L("贷款额 → 月供")), ToolChoice("price", L("房价 + 首付 → 月供")), ToolChoice("amount", L("月供 → 能贷多少")), ToolChoice("prepay", L("提前还款 → 省多少利息"))])),
            ToolField("type", L("贷款类型"), .choice([ToolChoice("commercial", L("商业贷款")), ToolChoice("fund", L("公积金贷款")), ToolChoice("combo", L("组合贷款"))])),
            ToolField("method", L("还款方式"), .choice([ToolChoice("annuity", L("等额本息")), ToolChoice("principal", L("等额本金"))]), visibleWhen: ["goal": ["payment", "price", "prepay"]]),
            ToolField("price", L("房价"), .number, suffix: L("万元"), visibleWhen: ["goal": ["price"]]),
            ToolField("downPct", L("首付比例（三成填 30）"), .number, suffix: "%", visibleWhen: ["goal": ["price"]]),
            ToolField("amount", L("贷款金额"), .number, suffix: L("万元"), visibleWhen: ["goal": ["payment", "prepay"], "type": ["commercial", "fund"]]),
            ToolField("camount", L("商贷金额"), .number, suffix: L("万元"), visibleWhen: ["goal": ["payment"], "type": ["combo"]]),
            ToolField("famount", L("公积金金额"), .number, suffix: L("万元"), visibleWhen: ["goal": ["payment"], "type": ["combo"]]),
            ToolField("payment", L("每月能还"), .number, suffix: L("元"), visibleWhen: ["goal": ["amount"]]),
            ToolField("years", L("贷款年限"), .number, suffix: L("年")),
            ToolField("lprBp", L("LPR 加点（可不填）"), .number, suffix: L("基点（减点填负数）"), visibleWhen: ["type": ["commercial", "combo"]]),
            ToolField("crate", L("商贷利率"), .number, suffix: "%", visibleWhen: ["type": ["commercial", "combo"]]),
            ToolField("frate", L("公积金利率"), .number, suffix: "%", visibleWhen: ["type": ["fund", "combo"]]),
            ToolField("prepayAt", L("已还了"), .number, suffix: L("期后一次还"), visibleWhen: ["goal": ["prepay"]]),
            ToolField("prepayAmt", L("一次还"), .number, suffix: L("万元"), visibleWhen: ["goal": ["prepay"]]),
            ToolField("prepayMode", L("还完之后"), .choice([ToolChoice("shorten", L("月供不变，缩短年限")), ToolChoice("reduce", L("年限不变，减少月供"))]), visibleWhen: ["goal": ["prepay"]]),
        ]
    }

    /// 0.23.0 A12：商贷利率。填了「LPR 加点」就按 LPR + 加点（基点，100 基点 = 1%）算，否则用填的利率
    static func commercialRate(_ v: [String: String]) -> Double? {
        if (v["lprBp"] ?? "").trimmingCharacters(in: .whitespaces).isEmpty == false, let bp = Num.parse(v["lprBp"]) { return abs(bp) <= 300 ? ToolRules.lpr5y.value! + bp / 100 : nil }
        return Num.parse(v["crate"])
    }

    /// 贷款类型对应的利率（组合贷用 commercialRate / frate 各自取）
    static func rate(_ v: [String: String]) -> Double? { (v["type"] ?? "commercial") == "fund" ? Num.parse(v["frate"]) : commercialRate(v) }

    static func ruleList(_ v: [String: String]) -> [ToolRule] {
        var r: [ToolRule] = []
        if (v["type"] ?? "commercial") != "fund" { r.append(ToolRules.lpr5y) }
        if (v["type"] ?? "commercial") != "commercial" { r.append(ToolRules.fundRate5y) }
        return r
    }

    /// 月供反推可贷额度（等额本息）：P = 月供 × ((1+r)^n − 1) / (r × (1+r)^n)，零利率 = 月供 × n
    static func affordable(payment: Double, annualRatePercent: Double, months n: Int) -> Double {
        let r = annualRatePercent / 100 / 12
        if r == 0 { return payment * Double(n) }
        let g = pow(1 + r, Double(n))
        return payment * (g - 1) / (r * g)
    }

    static func computeReverse(_ v: [String: String], years: Double, _ ctx: ToolContext) -> ToolOutput? {
        let months = Int(years) * 12
        guard let pay = Num.parse(v["payment"]), pay > 0, pay <= 1e8 else { return nil }
        guard let rate = rate(v), rate >= 0, rate <= 30 else { return nil }
        let p = affordable(payment: pay, annualRatePercent: rate, months: months)
        let wan = p / 10_000
        let answer = Fmt.money(wan) + " " + L("万元")
        let rateText = Fmt.trimmed(rate, 3) + "%"
        let summary = L("月供 %1$@ · %2$@ 年 · %3$@ → 能贷约 %4$@", Fmt.money(pay, 0), Fmt.trimmed(years, 0), rateText, answer)
        let total = pay * Double(months)
        let lines: [ToolOutput.Line] = [
            .init(L("能贷额度"), Fmt.money(p) + " " + L("元")), .init(L("每月还款"), Fmt.money(pay) + " " + L("元")),
            .init(L("还款总额"), Fmt.money(total) + " " + L("元")), .init(L("总利息"), Fmt.money(total - p) + " " + L("元")), .init(L("还款期数"), L("%@ 期", String(months))),
        ]
        return ToolOutput(answer: answer, summary: summary, lines: lines,
                          notes: [L("按等额本息反推，利率是参考值（商贷 5 年期以上 LPR 3.5%），请改成合同里的利率。")] + ToolRules.notes(ruleList(v), ctx: ctx),
                          plain: String(format: "%.2f", wan), equation: summary)
    }

    /// 一句话里做过的假设（"wan" 裸数字按万算、"down30" 首付没写按三成）：结果下面加一行让用户看得见
    static func assumptionAlts(_ v: [String: String], wan: Double?) -> [ToolOutput.Alt] {
        let set = Set((v["assumed"] ?? "").split(separator: ",").map(String.init))
        var out: [ToolOutput.Alt] = []
        if set.contains("wan"), let wan { out.append(.init("assume-wan", L("按 %@ 万算", Fmt.grouped(wan, maxDecimals: 2)))) }
        if set.contains("down30") { out.append(.init("assume-down", L("首付没写，按 30% 算"))) }
        return out
    }

    // MARK: 提前还款（A11）

    struct PrepayResult {
        var originalInterest: Double, paidInterest: Double, balanceBefore: Double, balanceAfter: Double
        var newInterestAfter: Double, newMonths: Int, newPayment: Double, originalPayment: Double
        var saved: Double { originalInterest - (paidInterest + newInterestAfter) }
    }

    /// 已还 k 期后一次还 X 元；shorten = 月供不变缩短期数，否则期数不变重算月供。X 要小于当时的剩余本金
    static func prepay(principal P: Double, annualRatePercent: Double, months n: Int, annuity: Bool, at k: Int, amount X: Double, shorten: Bool) -> PrepayResult? {
        guard P > 0, n > 1, k >= 1, k < n, X > 0 else { return nil }
        let rows = schedule(principal: P, annualRatePercent: annualRatePercent, months: n, annuity: annuity)
        let r = annualRatePercent / 100 / 12
        let balance = rows[k - 1].remaining
        guard X < balance - 0.005 else { return nil }
        let after = balance - X
        let rem = n - k
        let original = rows.reduce(0) { $0 + $1.interest }
        let paid = rows[0..<k].reduce(0) { $0 + $1.interest }
        var res = PrepayResult(originalInterest: original, paidInterest: paid, balanceBefore: balance, balanceAfter: after, newInterestAfter: 0, newMonths: rem, newPayment: 0, originalPayment: rows[0].payment)
        if annuity {
            if shorten {
                let pay = rows[0].payment
                var bal = after, m = 0, interest = 0.0
                while bal > 0.005, m < 1200 {
                    let i = bal * r
                    if pay <= i + 1e-9 { return nil }
                    let used = min(pay, bal + i)
                    bal -= used - i; interest += i; m += 1
                }
                res.newMonths = m; res.newInterestAfter = interest; res.newPayment = pay
            } else {
                let pay = r == 0 ? after / Double(rem) : after * r * pow(1 + r, Double(rem)) / (pow(1 + r, Double(rem)) - 1)
                res.newPayment = pay; res.newInterestAfter = pay * Double(rem) - after
            }
        } else {
            let p0 = P / Double(n)
            if shorten {
                let m = Int((after / p0 - 1e-9).rounded(.up))
                var bal = after, interest = 0.0
                for _ in 0..<max(m, 0) { interest += bal * r; bal = max(0, bal - p0) }
                res.newMonths = m; res.newInterestAfter = interest; res.newPayment = p0 + after * r
            } else {
                let p1 = after / Double(rem)
                res.newInterestAfter = r * after * Double(rem + 1) / 2
                res.newPayment = p1 + after * r
            }
        }
        return res
    }

    static func computePrepay(_ v: [String: String], years: Double, _ ctx: ToolContext) -> ToolOutput? {
        let type = v["type"] ?? "commercial"
        guard type != "combo", let amt = Num.parse(v["amount"]), amt > 0, amt * 10_000 <= 1e10, let rate = rate(v), rate >= 0, rate <= 30,
              let kd = Num.parse(v["prepayAt"]), kd == kd.rounded(), let X = Num.parse(v["prepayAmt"]) else { return nil }
        let n = Int(years) * 12, k = Int(kd)
        let annuity = (v["method"] ?? "annuity") == "annuity"
        let shorten = (v["prepayMode"] ?? "shorten") == "shorten"
        guard let r = prepay(principal: amt * 10_000, annualRatePercent: rate, months: n, annuity: annuity, at: k, amount: X * 10_000, shorten: shorten) else { return nil }
        let yuan = L("元")
        let rateText = Fmt.trimmed(rate, 3) + "%"
        let answer = L("省利息 %@ 元", Fmt.money(r.saved))
        let cut = n - k - r.newMonths
        func span(_ m: Int) -> String { m >= 12 ? (m % 12 == 0 ? L("%@ 年", String(m / 12)) : L("%1$@ 年 %2$@ 个月", String(m / 12), String(m % 12))) : L("%@ 个月", String(m)) }
        var lines: [ToolOutput.Line] = [
            .init(annuity ? L("原每月还款") : L("原首月还款"), Fmt.money(r.originalPayment) + " " + yuan),
            .init(L("已还期数"), L("%@ 期", String(k))),
            .init(L("一次还款"), Fmt.money(X * 10_000) + " " + yuan),
            .init(L("还款前剩余本金"), Fmt.money(r.balanceBefore) + " " + yuan),
            .init(L("还款后剩余本金"), Fmt.money(r.balanceAfter) + " " + yuan),
        ]
        let summary: String
        if shorten {
            lines.append(.init(annuity ? L("月供（不变）") : L("每月本金（不变）"), Fmt.money(annuity ? r.newPayment : amt * 10_000 / Double(n)) + " " + yuan))
            lines.append(.init(L("剩余期数"), L("%1$@ 期（少 %2$@ 期，约 %3$@）", String(r.newMonths), String(cut), span(max(cut, 0)))))
            summary = L("贷款 %1$@ 万 · %2$@ 年 · %3$@ · 已还 %4$@ 期后一次还 %5$@ 万 · 月供不变，少还 %6$@ 期", Fmt.grouped(amt, maxDecimals: 2), Fmt.trimmed(years, 0), rateText, String(k), Fmt.grouped(X, maxDecimals: 2), String(cut))
        } else {
            lines.append(.init(annuity ? L("新每月还款") : L("新首月还款"), Fmt.money(r.newPayment) + " " + yuan))
            lines.append(.init(annuity ? L("每月少还") : L("首月少还"), Fmt.money(r.originalPayment - r.newPayment) + " " + yuan))
            lines.append(.init(L("剩余期数"), L("%@ 期（不变）", String(n - k))))
            summary = L("贷款 %1$@ 万 · %2$@ 年 · %3$@ · 已还 %4$@ 期后一次还 %5$@ 万 · 年限不变，月供降到 %6$@", Fmt.grouped(amt, maxDecimals: 2), Fmt.trimmed(years, 0), rateText, String(k), Fmt.grouped(X, maxDecimals: 2), Fmt.money(r.newPayment))
        }
        lines.append(.init(L("原总利息"), Fmt.money(r.originalInterest) + " " + yuan))
        lines.append(.init(L("提前还款后总利息"), Fmt.money(r.paidInterest + r.newInterestAfter) + " " + yuan))
        lines.append(.init(L("省下的利息"), Fmt.money(r.saved) + " " + yuan))
        var alts: [ToolOutput.Alt] = [.init(L("省利息"), Fmt.moneyShort(r.saved))]
        alts.append(shorten ? .init(L("少还"), L("少还 %@ 期", String(cut))) : .init(L("新月供"), Fmt.money(r.newPayment) + " " + L("元/月")))
        alts = assumptionAlts(v, wan: amt) + alts
        return ToolOutput(answer: answer, summary: summary, lines: lines,
                          notes: [L("按每月还款日后一次性还款估算，不含违约金和手续费；银行实际规则以合同为准。")] + ToolRules.notes(ruleList(v), ctx: ctx),
                          plain: String(format: "%.2f", r.saved), equation: summary + " = " + answer, alternatives: alts)
    }

    static func compute(_ v: [String: String], _ ctx: ToolContext) -> ToolOutput? {
        guard let years = Num.parse(v["years"]), years >= 1, years <= 50, years == years.rounded() else { return nil }
        var v = v
        let goal = v["goal"] ?? "payment"
        if goal == "amount" { return computeReverse(v, years: years, ctx) }
        if goal == "prepay" { return computePrepay(v, years: years, ctx) }
        var extra: [ToolOutput.Alt] = []
        if goal == "price" {
            guard (v["type"] ?? "commercial") != "combo", let price = Num.parse(v["price"]), price > 0, let down = Num.parse(v["downPct"]), down >= 0, down < 100 else { return nil }
            let loan = price * (100 - down) / 100
            v["amount"] = Fmt.trimmed(loan, 6)
            extra.append(.init("loan", L("房价 %1$@ 万，首付 %2$@ 万（%3$@），贷款 %4$@ 万", Fmt.grouped(price, maxDecimals: 2), Fmt.grouped(price - loan, maxDecimals: 2), Fmt.trimmed(down, 2) + "%", Fmt.grouped(loan, maxDecimals: 2))))
        }
        let months = Int(years) * 12
        let annuity = (v["method"] ?? "annuity") == "annuity"
        let type = v["type"] ?? "commercial"
        var parts: [(label: String, principal: Double, rate: Double)] = []
        switch type {
        case "combo":
            guard let ca = Num.parse(v["camount"]), let fa = Num.parse(v["famount"]), ca >= 0, fa >= 0, ca + fa > 0,
                  let cr = commercialRate(v), let fr = Num.parse(v["frate"]) else { return nil }
            if ca > 0 { parts.append((L("商贷"), ca * 10_000, cr)) }
            if fa > 0 { parts.append((L("公积金"), fa * 10_000, fr)) }
        case "fund":
            guard let a = Num.parse(v["amount"]), a > 0, let r = Num.parse(v["frate"]) else { return nil }
            parts.append((L("公积金"), a * 10_000, r))
        default:
            guard let a = Num.parse(v["amount"]), a > 0, let r = commercialRate(v) else { return nil }
            parts.append((L("商贷"), a * 10_000, r))
        }
        guard parts.allSatisfy({ $0.principal <= 1e10 && $0.rate >= 0 && $0.rate <= 30 }) else { return nil }
        let schedules = parts.map { schedule(principal: $0.principal, annualRatePercent: $0.rate, months: months, annuity: annuity) }
        var rows = [Row](repeating: Row(payment: 0, principal: 0, interest: 0, remaining: 0), count: months)
        for s in schedules { for (i, r) in s.enumerated() { rows[i].payment += r.payment; rows[i].principal += r.principal; rows[i].interest += r.interest; rows[i].remaining += r.remaining } }
        let total = rows.reduce(0) { $0 + $1.payment }
        let principalTotal = parts.reduce(0) { $0 + $1.principal }
        let interest = total - principalTotal
        let first = rows[0].payment
        let method = annuity ? L("等额本息") : L("等额本金")
        let rateText = parts.map { Fmt.trimmed($0.rate, 3) + "%" }.joined(separator: " + ")
        let amountText = Fmt.grouped(principalTotal / 10_000, maxDecimals: 2)
        let answer = Fmt.money(first) + " " + L("元/月")
        let summary = L("贷款 %1$@ 万 · %2$@ 年 · %3$@ · %4$@", amountText, Fmt.trimmed(years, 0), rateText, method)
            + " · " + (annuity ? L("月供") : L("首月")) + " " + Fmt.money(first) + " · " + L("总利息") + " " + Fmt.money(interest)
        var lines: [ToolOutput.Line] = []
        lines.append(.init(annuity ? L("每月还款") : L("首月还款"), Fmt.money(first) + " " + L("元")))
        if !annuity {
            lines.append(.init(L("每月递减"), Fmt.money(rows[0].payment - rows[1 < months ? 1 : 0].payment) + " " + L("元")))
            lines.append(.init(L("末月还款"), Fmt.money(rows[months - 1].payment) + " " + L("元")))
        }
        lines.append(.init(L("贷款总额"), Fmt.money(principalTotal) + " " + L("元")))
        lines.append(.init(L("总利息"), Fmt.money(interest) + " " + L("元")))
        lines.append(.init(L("还款总额"), Fmt.money(total) + " " + L("元")))
        lines.append(.init(L("还款期数"), L("%@ 期", String(months))))
        if parts.count == 2 {
            for (i, p) in parts.enumerated() { lines.append(.init(p.label + " " + (annuity ? L("月供") : L("首月")), Fmt.money(schedules[i][0].payment) + " " + L("元"))) }
        }
        let table = ToolOutput.Table(header: [L("期数"), L("还款"), L("本金"), L("利息"), L("剩余本金")],
                                     rows: rows.enumerated().map { [String($0.offset + 1), Fmt.money($0.element.payment), Fmt.money($0.element.principal), Fmt.money($0.element.interest), Fmt.money($0.element.remaining)] })
        var alts = assumptionAlts(v, wan: principalTotal / 10_000) + extra
        alts += [.init(L("总利息"), Fmt.moneyShort(interest)), .init(L("总还款"), Fmt.moneyShort(total))]
        var notes = [L("默认利率是参考值（商贷按 5 年期以上 LPR 3.5%，2026-10-20；公积金 5 年以上 2.6%），请改成合同里的利率。")]
        if type != "fund", (v["lprBp"] ?? "").trimmingCharacters(in: .whitespaces).isEmpty == false, let bp = Num.parse(v["lprBp"]) {
            notes.insert(L("商贷利率按 LPR %1$@ %2$@ %3$@ 基点 = %4$@ 算。", Fmt.trimmed(ToolRules.lpr5y.value!, 2) + "%", bp >= 0 ? "+" : "−", Fmt.trimmed(abs(bp), 1), Fmt.trimmed(ToolRules.lpr5y.value! + bp / 100, 3) + "%"), at: 0)
        }
        notes += ToolRules.notes(ruleList(v), ctx: ctx)
        return ToolOutput(answer: answer, summary: summary, lines: lines, table: table, notes: notes,
                          plain: String(format: "%.2f", first),
                          equation: L("贷款 %1$@ 万 · %2$@ 年 · %3$@ · %4$@", amountText, Fmt.trimmed(years, 0), rateText, method) + " = " + answer, alternatives: alts)
    }

    // MARK: 一句话

    static let keywordRx = #"房贷|贷款|月供|按揭|商贷|公积金|组合贷|mortgage|loan|home loan|提前还款|提前还贷|提前还|首付|房价|lpr"#

    static func parse(_ raw: String, _ ctx: ToolContext) -> [String: String]? {
        var s = QueryNormalizer.thousands(Norm.text(raw))
        guard s.count <= 70, Rx.first(keywordRx, s) != nil else { return nil }
        func take(_ pattern: String) -> [String?]? {
            guard let g = Rx.first(pattern, s), let whole = g[0], let r = s.range(of: whole) else { return nil }
            s.replaceSubrange(r, with: " ")
            return g
        }
        var out: [String: String] = [:]
        var assumed: [String] = []
        // 0.23.0 A12：LPR 加点——「LPR+20bp」「lpr 减 30 个基点」「LPR」本身（加点为 0）
        var lprBp: Double?
        if let g = take(#"lpr\s*(?:(\+|加上|加|上浮|-|−|减去|减|下浮)\s*(\d+(?:\.\d+)?)\s*(?:个)?\s*(?:bps?|基点|点)?)?"#) {
            if let sign = g[1], let n = Num.parse(g[2]) { lprBp = ["-", "−", "减去", "减", "下浮"].contains(sign) ? -n : n } else { lprBp = 0 }
        }
        // 年限：30年 / 30 years
        var years: Double?
        if let g = take(#"(\d+)\s*(?:年|years?|yrs?)"#) { years = Num.parse(g[1]) }
        // 提前还款：「第36期」「还了3年」「已还36个月」+「一次还20万」+ 缩短年限 / 减少月供
        let isPrepay = Rx.first(#"提前还|一次还|prepay|早还"#, s) != nil
        var prepayAt: Double?, prepayAmt: Double?
        if isPrepay {
            if let g = take(#"(?:第|已还了?|还了)\s*(\d+)\s*(?:个月|期)"#) { prepayAt = Num.parse(g[1]) }
            else if let g = take(#"(?:第|已还了?|还了)\s*(\d+)\s*年"#) { prepayAt = Num.parse(g[1]).map { $0 * 12 } }
            if let g = take(#"(?:提前还|一次性?还|早还|还)\s*(\d+(?:\.\d+)?)\s*(万|亿|w|千|k|元)?"#), let n = Num.parse(g[1]) {
                switch (g[2] ?? "").lowercased() {
                case "万", "w": prepayAmt = n
                case "亿": prepayAmt = n * 10_000
                case "千", "k": prepayAmt = n / 10
                case "元": prepayAmt = n / 10_000
                default: prepayAmt = n >= 10_000 ? n / 10_000 : n
                }
            }
            if Rx.first(#"减少月供|降月供|月供减少|年限不变|月供降|减月供"#, s) != nil { out["prepayMode"] = "reduce" }
            else if Rx.first(#"缩短|月供不变|少还几年|缩年限"#, s) != nil { out["prepayMode"] = "shorten" }
        }
        // 房价 + 首付：「房价500万 首付3成」「首付30%」「首付150万」
        var price: Double?
        var down: Double?
        if let g = take(#"(?:房价|总价|房子)\s*(\d+(?:\.\d+)?)\s*(万|亿|w|元)?"#), let n = Num.parse(g[1]) {
            switch (g[2] ?? "").lowercased() {
            case "亿": price = n * 10_000
            case "元": price = n / 10_000
            case "万", "w": price = n
            default: if n >= 10_000 { price = n / 10_000 } else { price = n; assumed.append("wan") }
            }
        }
        if let g = take(#"首付\s*(\d+(?:\.\d+)?)\s*(成|%|万|元|w)?"#), let n = Num.parse(g[1]) {
            switch (g[2] ?? "").lowercased() {
            case "成": down = n * 10
            case "万", "w": if let price { down = n / price * 100 }
            case "元": if let price { down = n / 10_000 / price * 100 }
            default: down = n <= 100 ? n : nil
            }
        }
        // 利率：3.5% / 利率3.5
        var rate: Double?
        if let g = take(#"(?:利率\s*)?(\d+(?:\.\d+)?)\s*%"#) ?? take(#"利率\s*(\d+(?:\.\d+)?)"#) { rate = Num.parse(g[1]) }
        // 月供在前面的写法：月供 8000 / 月供一万（归一后 1万）→ 反推能贷多少（等额本息）
        var payment: Double?
        if let g = take(#"(?:月供|每月还款|每月能还|每月还|月还|月付)\s*(?:不超过|不到|大概|大约|约|是|为|[:：])?\s*(\d+(?:\.\d+)?)\s*(万|k|千|w)?"#), let n = Num.parse(g[1]) { payment = n * Num.scale(g[2]) }
        // 0.23.0：贷款金额的槽位里，裸数字 ≤ 5000 按「万」算，≥ 10000 按「元」算，两者之间说不清（不猜）。按万推断时在结果下加一行「按 N 万算」
        func amountWan(_ n: Double, _ unit: String?) -> Double? {
            switch (unit ?? "").lowercased() {
            case "万", "w": return n
            case "亿": return n * 10_000
            case "元": return n / 10_000
            case "千", "k": return n / 10
            default:
                if n >= 10_000 { return n / 10_000 }
                if n <= 5000 { if !assumed.contains("wan") { assumed.append("wan") }; return n }
                return nil
            }
        }
        let num = #"(\d+(?:\.\d+)?)\s*(万|亿|w|k|千|元)?"#
        if let price {
            out["goal"] = "price"
            out["price"] = Fmt.trimmed(price, 4)
            if let down { out["downPct"] = Fmt.trimmed(down, 4) } else { assumed.append("down30") }
        } else if isPrepay {
            out["goal"] = "prepay"
            if s.contains("公积金") { out["type"] = "fund" }
            if let g = Rx.first(num, s), let n = Num.parse(g[1]) { out["amount"] = amountWan(n, g[2]).map { Fmt.trimmed($0, 4) } ?? "" }
            if let prepayAt { out["prepayAt"] = Fmt.trimmed(prepayAt, 0) }
            if let prepayAmt { out["prepayAmt"] = Fmt.trimmed(prepayAmt, 4) } else { out["prepayAmt"] = "" }
        } else {
            let c = Rx.first(#"商贷\s*"# + num, s), f = Rx.first(#"公积金(?:贷款?)?\s*"# + num, s)
            if let c, let f, let cn = Num.parse(c[1]), let fn = Num.parse(f[1]) {
                out["type"] = "combo"
                out["camount"] = amountWan(cn, c[2]).map { Fmt.trimmed($0, 4) } ?? ""
                out["famount"] = amountWan(fn, f[2]).map { Fmt.trimmed($0, 4) } ?? ""
            } else {
                if s.contains("公积金") { out["type"] = "fund" }
                if s.contains("组合") { return nil }
                if let g = Rx.first(num, s), let n = Num.parse(g[1]) {
                    // 房贷 300万 月供 8000：有贷款额就是正向（月供那个数不用）
                    out["amount"] = amountWan(n, g[2]).map { Fmt.trimmed($0, 4) } ?? ""
                } else if let payment {
                    out["goal"] = "amount"
                    out["payment"] = Fmt.trimmed(payment, 2)
                } else { return nil }
            }
        }
        if s.contains("本金") { out["method"] = "principal" }
        if let y = years { out["years"] = Fmt.trimmed(y, 0) }
        if let bp = lprBp, out["type"] != "fund" { out["lprBp"] = Fmt.trimmed(bp, 2) }
        else if let r = rate {
            if out["type"] == "fund" { out["frate"] = Fmt.trimmed(r, 3) } else { out["crate"] = Fmt.trimmed(r, 3) }
        }
        if !assumed.isEmpty { out["assumed"] = assumed.joined(separator: ",") }
        return out
    }
}
