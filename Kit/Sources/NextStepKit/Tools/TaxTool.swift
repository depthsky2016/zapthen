import Foundation

// 个税 / 税后工资：居民个人综合所得（月薪，累计预扣法）和全年一次性奖金（年终奖，单独计税 / 并入综合所得对比）。
// 税率表是现行法定七级超额累进（年），年终奖按月换算税率表。五险一金按比例算时，缴费基数封顶（0.22.0：默认 35,283 元/月，一线城市量级，可改），手填金额则原样用。
// 0.22.0：「税后 / 到手」反推税前（二分法）；年终奖并入对比用带符号的全年应纳税所得额（低收入时负数先抵扣奖金）；年终奖落在盲区时提示。

enum TaxTool {
    static let threshold = 5000.0                 // 每月基本减除费用
    /// (年应纳税所得额上限, 税率, 速算扣除数)
    static let annualBrackets: [(Double, Double, Double)] = [
        (36_000, 0.03, 0), (144_000, 0.10, 2_520), (300_000, 0.20, 16_920), (420_000, 0.25, 31_920),
        (660_000, 0.30, 52_920), (960_000, 0.35, 85_920), (.infinity, 0.45, 181_920),
    ]
    /// 年终奖单独计税：奖金 ÷ 12 对照月度税率表
    static let bonusBrackets: [(Double, Double, Double)] = [
        (3_000, 0.03, 0), (12_000, 0.10, 210), (25_000, 0.20, 1_410), (35_000, 0.25, 2_660),
        (55_000, 0.30, 4_410), (80_000, 0.35, 7_160), (.infinity, 0.45, 15_160),
    ]

    static func annualTax(_ taxable: Double) -> (tax: Double, rate: Double) {
        guard taxable > 0 else { return (0, 0) }
        for (limit, rate, quick) in annualBrackets where taxable <= limit { return (taxable * rate - quick, rate) }
        return (0, 0)
    }

    static func bonusTax(_ bonus: Double) -> (tax: Double, rate: Double) {
        guard bonus > 0 else { return (0, 0) }
        let monthly = bonus / 12
        for (limit, rate, quick) in bonusBrackets where monthly <= limit { return (bonus * rate - quick, rate) }
        return (0, 0)
    }

    /// 劳务报酬（居民个人）每次预扣：≤4000 减 800，>4000 减 20%；三级预扣率 20% / 30%（速算 2000）/ 40%（速算 7000）
    static func laborTax(_ income: Double) -> (taxable: Double, deduction: Double, rate: Double, tax: Double) {
        let deduction = income <= 4000 ? min(800, income) : income * 0.2
        let taxable = max(0, income - deduction)
        let (rate, quick): (Double, Double) = taxable <= 20_000 ? (0.2, 0) : (taxable <= 50_000 ? (0.3, 2_000) : (0.4, 7_000))
        return (taxable, deduction, rate, taxable * rate - quick)
    }

    /// 月薪逐月累计预扣：返回 12 个月每月的个税
    static func monthlyTaxes(salary: Double, insurance: Double, special: Double) -> [Double] {
        let perMonth = max(0, salary - insurance - threshold - special)
        var prev = 0.0
        var out: [Double] = []
        for k in 1...12 {
            let cum = annualTax(perMonth * Double(k)).tax
            out.append(cum - prev)
            prev = cum
        }
        return out
    }

    /// 五险一金缴费基数上限的默认值（元/月）：2025 年北京口径 35,283，一线城市量级的近似；各地每年 7 月调整，所以界面上可改
    static let defaultInsuranceCap = ToolRules.insuranceCap.value!

    static func defaults(_ ctx: ToolContext) -> [String: String] {
        ["mode": "salary", "salary": "20000", "net": "15000", "insMode": "rate", "insRate": "17.5", "insCap": Fmt.trimmed(defaultInsuranceCap, 0), "insAmount": "3500", "special": "0", "bonus": "60000", "bonusSalary": "0",
         "labor": "8000", "income": "300000", "annualIns": "52500", "annualSpecial": "24000", "annualBonus": "", "prepaid": "20000"]
    }

    static func fields(_ v: [String: String], _ ctx: ToolContext) -> [ToolField] {
        [
            ToolField("mode", L("算什么"), .choice([ToolChoice("salary", L("月薪 · 税后到手")), ToolChoice("gross", L("税后到手 · 反推税前月薪")), ToolChoice("bonus", L("年终奖")), ToolChoice("labor", L("劳务报酬 · 预扣个税")), ToolChoice("annual", L("年度汇算 · 应补 / 应退"))])),
            ToolField("salary", L("税前月薪"), .number, suffix: L("元"), visibleWhen: ["mode": ["salary"]]),
            ToolField("net", L("想要的平均每月到手"), .number, suffix: L("元"), visibleWhen: ["mode": ["gross"]]),
            ToolField("insMode", L("五险一金"), .choice([ToolChoice("rate", L("按比例")), ToolChoice("amount", L("手填金额"))]), visibleWhen: ["mode": ["salary", "gross"]]),
            ToolField("insRate", L("个人缴纳比例"), .number, suffix: "%", visibleWhen: ["mode": ["salary", "gross"], "insMode": ["rate"]]),
            ToolField("insCap", L("缴费基数上限"), .number, suffix: L("元/月（0 = 不封顶）"), visibleWhen: ["mode": ["salary", "gross"], "insMode": ["rate"]]),
            ToolField("insAmount", L("个人缴纳金额"), .number, suffix: L("元/月"), visibleWhen: ["mode": ["salary", "gross"], "insMode": ["amount"]]),
            ToolField("special", L("专项附加扣除"), .number, suffix: L("元/月"), visibleWhen: ["mode": ["salary", "gross", "bonus"]]),
            ToolField("bonus", L("年终奖"), .number, suffix: L("元"), visibleWhen: ["mode": ["bonus"]]),
            ToolField("bonusSalary", L("税前月薪（对比用，可不填）"), .number, suffix: L("元"), visibleWhen: ["mode": ["bonus"]]),
            ToolField("labor", L("这一次的劳务报酬"), .number, suffix: L("元（税前）"), visibleWhen: ["mode": ["labor"]]),
            ToolField("income", L("全年综合收入"), .number, suffix: L("元（工资、劳务等，不含单独计税的年终奖）"), visibleWhen: ["mode": ["annual"]]),
            ToolField("annualIns", L("全年五险一金（个人）"), .number, suffix: L("元"), visibleWhen: ["mode": ["annual"]]),
            ToolField("annualSpecial", L("全年专项附加扣除"), .number, suffix: L("元"), visibleWhen: ["mode": ["annual"]]),
            ToolField("annualBonus", L("年终奖（单独计税，可不填）"), .number, suffix: L("元"), visibleWhen: ["mode": ["annual"]]),
            ToolField("prepaid", L("全年已预缴的个税"), .number, suffix: L("元（含年终奖已缴的）"), visibleWhen: ["mode": ["annual"]]),
        ]
    }

    /// 个人五险一金：按比例时，缴费基数 = min(月薪, 上限)；手填金额原样
    static func insurance(_ v: [String: String], salary: Double) -> Double? {
        if (v["insMode"] ?? "rate") == "amount" { return Num.parse(v["insAmount"]) }
        guard let rate = Num.parse(v["insRate"]) else { return nil }
        let cap = Num.parse(v["insCap"]) ?? defaultInsuranceCap
        let base = cap > 0 ? min(salary, cap) : salary
        return base * rate / 100
    }

    /// 平均每月到手（累计预扣法，12 个月平均）
    static func averageNet(salary: Double, insurance ins: Double, special: Double) -> Double {
        let annual = monthlyTaxes(salary: salary, insurance: ins, special: special).reduce(0, +)
        return ((salary - ins) * 12 - annual) / 12
    }

    /// 税后反推税前：二分。到手随税前单调增（边际税率 < 100%），封顶的五险一金也不破坏单调
    static func solveGross(net: Double, v: [String: String], special: Double) -> Double? {
        guard net > 0, net < 1e8 else { return nil }
        func f(_ s: Double) -> Double? { insurance(v, salary: s).map { averageNet(salary: s, insurance: min($0, s), special: special) } }
        var lo = net, hi = max(net * 3, 10_000)
        guard let flo = f(lo), flo <= net + 0.005 else { return net }            // 税前等于到手（没有扣的）
        while let fh = f(hi), fh < net { hi *= 2; if hi > 1e9 { return nil } }
        for _ in 0..<200 {
            let mid = (lo + hi) / 2
            guard let fm = f(mid) else { return nil }
            if fm < net { lo = mid } else { hi = mid }
            if hi - lo < 0.0001 { break }
        }
        return ((lo + hi) / 2 * 100).rounded() / 100
    }

    /// 年终奖单独计税的盲区：奖金刚过某个档位的临界点，多发一点反而到手更少。返回 (临界奖金, 到手差)
    static let bonusEdges: [Double] = [36_000, 144_000, 300_000, 420_000, 660_000, 960_000]
    static func blindZone(bonus b: Double) -> (edge: Double, loss: Double)? {
        func net(_ x: Double) -> Double { x - bonusTax(x).tax }
        let nb = net(b)
        for e in bonusEdges.reversed() where b > e && net(e) > nb { return (e, net(e) - nb) }
        return nil
    }

    static func compute(_ v: [String: String], _ ctx: ToolContext) -> ToolOutput? {
        let year = String(ctx.calendar.component(.year, from: ctx.now))
        let note = L("按 %@ 年个税规则估算，实际以单位代扣和个人所得税 App 为准。", year)
        func withRules(_ n: [String], _ rules: [ToolRule]) -> [String] { n + ToolRules.notes(rules, ctx: ctx) }
        let mode = v["mode"] ?? "salary"
        if mode == "bonus" {
            guard let b = Num.parse(v["bonus"]), b > 0, b <= 1e9 else { return nil }
            let sep = bonusTax(b)
            var lines: [ToolOutput.Line] = [
                .init(L("年终奖"), Fmt.money(b)),
                .init(L("单独计税 · 个税"), Fmt.money(sep.tax) + "（" + Fmt.trimmed(sep.rate * 100, 0) + "%）"),
                .init(L("单独计税 · 到手"), Fmt.money(b - sep.tax)),
            ]
            var summary = L("年终奖 %1$@ 单独计税：个税 %2$@，到手 %3$@", Fmt.money(b), Fmt.money(sep.tax), Fmt.money(b - sep.tax))
            var notes = [note]
            if let s = Num.parse(v["bonusSalary"]), s > 0 {
                let ins = insurance(v, salary: s) ?? 0
                // 全年其它收入的应纳税所得额可以是负数（月薪低于起征点）：负的部分先抵扣年终奖，不能直接截成 0
                let base = (s - ins - threshold - (Num.parse(v["special"]) ?? 0)) * 12
                let merged = annualTax(max(0, base + b)).tax - annualTax(max(0, base)).tax
                lines.append(.init(L("并入综合所得 · 个税"), Fmt.money(merged)))
                lines.append(.init(L("并入综合所得 · 到手"), Fmt.money(b - merged)))
                lines.append(.init(L("更省的方式"), merged < sep.tax ? L("并入综合所得") : L("单独计税")))
                notes.append(L("对比按月薪、五险一金比例和专项附加扣除估算。"))
                summary += " · " + (merged < sep.tax ? L("并入综合所得更省") : L("单独计税更省"))
            }
            if let z = blindZone(bonus: b) {
                let tip = L("发 %1$@ 元到手 %2$@，比发 %3$@ 元还多 %4$@ 元", Fmt.money(z.edge, 0), Fmt.money(z.edge - bonusTax(z.edge).tax), Fmt.money(b, 0), Fmt.money(z.loss))
                lines.append(.init(L("盲区提示"), tip))
                notes.append(L("年终奖刚超过临界点时，多发的钱不够补多缴的税：少发 %@ 元，到手反而更多。", Fmt.money(b - z.edge, 0)))
            }
            let net = b - sep.tax
            return ToolOutput(answer: Fmt.money(net), summary: summary, lines: lines, notes: withRules(notes, [ToolRules.bonusSeparate, ToolRules.incomeTaxTable]),
                              plain: String(format: "%.2f", net), equation: L("年终奖 %@ 单独计税", Fmt.money(b)) + " = " + Fmt.money(net))
        }
        if mode == "labor" {
            guard let r = Num.parse(v["labor"]), r > 0, r <= 1e9 else { return nil }
            let lt = laborTax(r)
            let net = r - lt.tax
            let lines: [ToolOutput.Line] = [
                .init(L("劳务报酬（税前）"), Fmt.money(r)), .init(L("减除费用"), lt.deduction > 0 ? Fmt.money(lt.deduction) : "0"),
                .init(L("应纳税所得额"), Fmt.money(lt.taxable)), .init(L("预扣率"), Fmt.trimmed(lt.rate * 100, 0) + "%"),
                .init(L("预扣个税"), Fmt.money(lt.tax)), .init(L("到手"), Fmt.money(net)),
            ]
            let summary = L("劳务报酬 %1$@ → 预扣个税 %2$@（%3$@），到手 %4$@", Fmt.money(r), Fmt.money(lt.tax), Fmt.trimmed(lt.rate * 100, 0) + "%", Fmt.money(net))
            return ToolOutput(answer: L("预扣个税 %@ 元", Fmt.money(lt.tax)), summary: summary, lines: lines,
                              notes: [L("每次收入不超过 4000 元减 800 元，超过 4000 元减 20%；预扣是平时先交的，年度汇算时多退少补。"), note] + ToolRules.notes([ToolRules.laborPrepay], ctx: ctx),
                              plain: String(format: "%.2f", lt.tax), equation: L("劳务报酬 %@ 预扣个税", Fmt.money(r)) + " = " + Fmt.money(lt.tax),
                              alternatives: [.init(L("到手"), Fmt.moneyShort(net))])
        }
        if mode == "annual" {
            guard let income = Num.parse(v["income"]), income > 0, income <= 1e10, let ins = Num.parse(v["annualIns"]), ins >= 0,
                  let sp = Num.parse(v["annualSpecial"]), sp >= 0, let prepaid = Num.parse(v["prepaid"]), prepaid >= 0 else { return nil }
            let bonusText = (v["annualBonus"] ?? "").trimmingCharacters(in: .whitespaces)
            let bonus = bonusText.isEmpty ? 0 : (Num.parse(bonusText) ?? -1)
            guard bonus >= 0, bonus <= 1e9 else { return nil }
            let taxable = max(0, income - threshold * 12 - ins - sp)
            let a = annualTax(taxable)
            let bt = bonus > 0 ? bonusTax(bonus).tax : 0
            let total = a.tax + bt
            let diff = total - prepaid
            let answer = diff >= 0 ? L("应补税 %@ 元", Fmt.money(diff)) : L("应退税 %@ 元", Fmt.money(-diff))
            var lines: [ToolOutput.Line] = [
                .init(L("全年综合收入"), Fmt.money(income)), .init(L("基本减除费用"), Fmt.money(threshold * 12)),
                .init(L("五险一金 + 专项附加扣除"), Fmt.money(ins + sp)), .init(L("应纳税所得额"), Fmt.money(taxable)),
                .init(L("适用税率"), Fmt.trimmed(a.rate * 100, 0) + "%"), .init(L("综合所得应缴个税"), Fmt.money(a.tax)),
            ]
            if bonus > 0 { lines.append(.init(L("年终奖单独计税"), Fmt.money(bt))) }
            lines.append(.init(L("全年应缴合计"), Fmt.money(total)))
            lines.append(.init(L("已预缴"), Fmt.money(prepaid)))
            lines.append(.init(diff >= 0 ? L("应补") : L("应退"), Fmt.money(abs(diff))))
            let summary = L("全年收入 %1$@ → 应缴 %2$@，已预缴 %3$@ → ", Fmt.money(income, 0), Fmt.money(total), Fmt.money(prepaid)) + answer
            var notes = [L("次年 3 月 1 日至 6 月 30 日办理汇算；这里只估算综合所得，没算大病医疗、捐赠、个人养老金等其他扣除。"), note]
            if bonus > 0 { notes.append(L("年终奖按单独计税算入；若选择并入综合所得，结果会不同。")) }
            notes += ToolRules.notes([ToolRules.incomeTaxTable, ToolRules.annualReconcile] + (bonus > 0 ? [ToolRules.bonusSeparate] : []), ctx: ctx)
            let zero: [ToolOutput.Alt] = v["assumed"] == "zero" ? [.init("assume-zero", L("五险一金、专项附加扣除没写的，按 0 算"))] : []
            return ToolOutput(answer: answer, summary: summary, lines: lines, notes: notes,
                              plain: String(format: "%.2f", diff), equation: summary,
                              alternatives: zero + [.init(L("全年应缴合计"), Fmt.moneyShort(total)), .init(L("已预缴"), Fmt.moneyShort(prepaid))])
        }
        guard let special = Num.parse(v["special"]), special >= 0 else { return nil }
        if mode == "gross" {
            guard let net = Num.parse(v["net"]), let gross = solveGross(net: net, v: v, special: special) else { return nil }
            var forward = v
            forward["mode"] = "salary"; forward["salary"] = Fmt.trimmed(gross, 2)
            guard let f = compute(forward, ctx) else { return nil }
            let answer = L("税前约 %@ 元/月", Fmt.money(gross))
            let summary = L("想要平均每月到手 %1$@ → 税前月薪约 %2$@", Fmt.money(net), Fmt.money(gross))
            return ToolOutput(answer: answer, summary: summary, lines: f.lines, table: f.table, notes: [note] + f.notes.dropFirst(),
                              plain: String(format: "%.2f", gross), equation: summary)
        }
        guard let salary = Num.parse(v["salary"]), salary > 0, salary <= 1e8, let ins = insurance(v, salary: salary), ins >= 0, ins <= salary else { return nil }
        let taxes = monthlyTaxes(salary: salary, insurance: ins, special: special)
        let annual = taxes.reduce(0, +)
        let afterIns = salary - ins
        let avgNet = (afterIns * 12 - annual) / 12
        let taxable = max(0, (salary - ins - threshold - special) * 12)
        let top = annualTax(taxable).rate
        let insNote = (v["insMode"] ?? "rate") == "rate" ? "（" + (v["insRate"] ?? "") + "%）" : ""
        let summary = L("月薪 %1$@ · 五险一金 %2$@%3$@ · 专项扣除 %4$@ → 全年个税 %5$@", Fmt.money(salary, 0), Fmt.money(ins, 0), insNote, Fmt.money(special, 0), Fmt.money(annual))
        let lines: [ToolOutput.Line] = [
            .init(L("平均每月到手"), Fmt.money(avgNet)),
            .init(L("税前月薪"), Fmt.money(salary)),
            .init(L("五险一金（个人）"), Fmt.money(ins)),
            .init(L("专项附加扣除"), Fmt.money(special)),
            .init(L("每月基本减除费用"), Fmt.money(threshold)),
            .init(L("全年应纳税所得额"), Fmt.money(taxable)),
            .init(L("年末适用税率"), Fmt.trimmed(top * 100, 0) + "%"),
            .init(L("全年个税"), Fmt.money(annual)),
            .init(L("全年到手"), Fmt.money(afterIns * 12 - annual)),
            .init(L("首月到手"), Fmt.money(afterIns - taxes[0])),
            .init(L("12 月到手"), Fmt.money(afterIns - taxes[11])),
        ]
        let table = ToolOutput.Table(header: [L("月份"), L("当月个税"), L("到手")],
                                     rows: taxes.enumerated().map { [String($0.offset + 1), Fmt.money($0.element), Fmt.money(afterIns - $0.element)] })
        var notes = [note, L("按累计预扣法逐月计算：收入不变时，前几个月个税少、后几个月多，全年合计相同。")]
        if (v["insMode"] ?? "rate") == "rate" {
            let cap = Num.parse(v["insCap"]) ?? defaultInsuranceCap
            notes.append(cap > 0 && salary > cap ? L("五险一金按比例 %1$@ 估算，缴费基数封顶 %2$@ 元/月（一线城市量级，各地每年 7 月调整，可改）。", (v["insRate"] ?? "") + "%", Fmt.money(cap, 0))
                                                   : L("五险一金默认按 17.5% 估算（养老 8 + 医疗 2 + 失业 0.5 + 公积金 7），各地基数与比例不同，可改。"))
        }
        notes += ToolRules.notes([ToolRules.incomeTaxTable, ToolRules.taxThreshold] + ((v["insMode"] ?? "rate") == "rate" ? [ToolRules.insuranceCap] : []), ctx: ctx)
        return ToolOutput(answer: Fmt.money(avgNet) + " " + L("元/月"), summary: summary, lines: lines, table: table, notes: notes,
                          plain: String(format: "%.2f", avgNet),
                          equation: L("月薪 %1$@ 税后平均每月", Fmt.money(salary, 0)) + " = " + Fmt.money(avgNet) + " " + L("元/月"),
                          alternatives: [.init(L("全年个税"), Fmt.moneyShort(annual)), .init(L("全年到手"), Fmt.moneyShort(afterIns * 12 - annual))])
    }

    // MARK: 一句话

    static func parse(_ raw: String, _ ctx: ToolContext) -> [String: String]? {
        var s = Norm.text(raw)
        guard s.count <= 60 else { return nil }
        // 0.23.0 A16：劳务报酬 / 年度汇算
        let isAnnual = Rx.first(#"汇算|退税|补税|应补|应退|tax refund"#, s) != nil
        let isLabor = !isAnnual && Rx.first(#"劳务报酬|劳务费|劳务|稿酬|稿费"#, s) != nil
        let isBonus = !isAnnual && !isLabor && Rx.first(#"年终奖|bonus|year-end|十三薪|年底奖"#, s) != nil
        let isSalary = Rx.first(#"月薪|税前|工资|薪资|薪水|salary|个税|税后|到手|take.?home|after tax|net pay"#, s) != nil
        guard isBonus || isSalary || isLabor || isAnnual else { return nil }
        let num = #"(\d+(?:\.\d+)?)\s*(万|k|千|w)?"#
        func take(_ pattern: String) -> Double? {
            guard let g = Rx.first(pattern, s), let whole = g[0], let r = s.range(of: whole), let n = Num.parse(g[1]) else { return nil }
            s.replaceSubrange(r, with: " ")
            return n * Num.scale(g[2])
        }
        let ins = take(#"(?:五险一金|社保公积金|社保|五险|insurance)\s*"# + num)
        let special = take(#"(?:专项附加扣除|专项扣除|专项附加|专项|扣除|deduction)\s*"# + num)
        if isLabor {
            guard let n = take(#"(?:劳务报酬|劳务费|劳务|稿酬|稿费)\s*[:：]?\s*"# + num) ?? (Rx.first(num, s)).flatMap({ g -> Double? in Num.parse(g[1]).map { $0 * Num.scale(g[2]) } }), n >= 1 else { return nil }
            return ["mode": "labor", "labor": Fmt.trimmed(n, 2)]
        }
        if isAnnual {
            var out: [String: String] = ["mode": "annual"]
            let bonus = take(#"(?:年终奖|bonus)\s*[:：]?\s*"# + num)
            let prepaid = take(#"(?:已预缴|已经预缴|已缴|预缴)\s*(?:个税|税款|税)?\s*[:：]?\s*"# + num)
            let income = take(#"(?:全年综合收入|全年收入|年收入|综合收入|年薪|收入)\s*[:：]?\s*"# + num)
            if let income { out["income"] = Fmt.trimmed(income, 2) } else if let g = Rx.first(num, s), let n = Num.parse(g[1]) { out["income"] = Fmt.trimmed(n * Num.scale(g[2]), 2) }
            out["prepaid"] = prepaid.map { Fmt.trimmed($0, 2) } ?? ""
            if ins == nil || special == nil { out["assumed"] = "zero" }
            out["annualIns"] = Fmt.trimmed(ins ?? 0, 2)
            out["annualSpecial"] = Fmt.trimmed(special ?? 0, 2)
            if let bonus { out["annualBonus"] = Fmt.trimmed(bonus, 2) }
            return out["income"] == nil ? nil : out
        }
        // 税后 / 到手写在数字前面：这个数是「想要的到手」，反推税前（月薪 30000 到手 = 数字在前，仍是正向）
        var reverse = false
        if !isBonus, let numR = Rx.first(num, s)?[0].flatMap({ s.range(of: $0) }), let cue = Rx.first(#"税后|到手|take.?home|after tax|net pay"#, s)?[0].flatMap({ s.range(of: $0) }), cue.lowerBound < numR.lowerBound {
            reverse = true
        }
        var out: [String: String] = [:]
        if isBonus {
            // 年终奖 8万 月薪 2万：两个数分别进奖金和对比用的月薪
            let salaryPart = take(#"(?:税前月薪|月薪|工资|薪资|薪水|salary)\s*"# + num)
            let bonus = take(#"(?:年终奖|bonus|year-end bonus|year-end|年底奖)\s*[:：]?\s*"# + num) ?? take(num + #"\s*的?\s*(?:年终奖|bonus)"#)
            guard let n = bonus ?? (Rx.first(num, s)).flatMap({ g -> Double? in Num.parse(g[1]).map { $0 * Num.scale(g[2]) } }), n >= 1 else { return nil }
            out["mode"] = "bonus"
            out["bonus"] = Fmt.trimmed(n, 2)
            if let salaryPart { out["bonusSalary"] = Fmt.trimmed(salaryPart, 2) }
        } else {
            guard let g = Rx.first(num, s), let n0 = Num.parse(g[1]) else { return nil }
            let n = n0 * Num.scale(g[2])
            guard n >= 1 else { return nil }
            if reverse {
                out["mode"] = "gross"
                out["net"] = Fmt.trimmed(n, 2)
            } else {
                out["mode"] = "salary"
                out["salary"] = Fmt.trimmed(n, 2)
            }
            if let ins { out["insMode"] = "amount"; out["insAmount"] = Fmt.trimmed(ins, 2) }
        }
        if let special { out["special"] = Fmt.trimmed(special, 2) }
        return out
    }
}
