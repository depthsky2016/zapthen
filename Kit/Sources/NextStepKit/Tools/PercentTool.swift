import Foundation

// 百分比 / 折扣 / 涨跌幅。一句话：`200 打8折`、`15% of 85`、`从80到100涨了多少`、`涨了12%到120原来多少`、`30 是 120 的百分之几`。

enum PercentTool {
    static let modes = ["discount", "foldOf", "fullcut", "percentOf", "adjust", "change", "ratio", "original"]

    static func defaults(_ ctx: ToolContext) -> [String: String] { ["mode": "discount", "a": "200", "b": "8", "thr": "300", "cut": "50", "every": "0"] }

    static func fields(_ v: [String: String], _ ctx: ToolContext) -> [ToolField] {
        let mode = v["mode"] ?? "discount"
        let a: ToolField, b: ToolField
        switch mode {
        case "percentOf": a = ToolField("a", L("数"), .number); b = ToolField("b", L("百分比"), .number, suffix: "%")
        case "adjust": a = ToolField("a", L("数"), .number); b = ToolField("b", L("增减百分比（减少填负数）"), .number, suffix: "%")
        case "change": a = ToolField("a", L("原值"), .number); b = ToolField("b", L("新值"), .number)
        case "ratio": a = ToolField("a", L("部分"), .number); b = ToolField("b", L("整体"), .number)
        case "original": a = ToolField("a", L("现值"), .number); b = ToolField("b", L("涨跌幅（跌填负数）"), .number, suffix: "%")
        case "foldOf": a = ToolField("a", L("原价"), .number); b = ToolField("b", L("现价"), .number)
        case "fullcut": a = ToolField("a", L("消费金额"), .number, suffix: L("元")); b = ToolField("b", "", .number)
        default: a = ToolField("a", L("原价"), .number); b = ToolField("b", L("几折"), .number, suffix: L("折"))
        }
        var fullcutFields: [ToolField] = []
        if mode == "fullcut" {
            fullcutFields = [ToolField("thr", L("满"), .number, suffix: L("元")), ToolField("cut", L("减"), .number, suffix: L("元")),
                             ToolField("every", L("减法"), .choice([ToolChoice("0", L("满一次减一次")), ToolChoice("1", L("每满一次减一次（上不封顶）"))]))]
        }
        return [
            ToolField("mode", L("算什么"), .choice([ToolChoice("discount", L("打折后多少钱")), ToolChoice("foldOf", L("原价现价 → 打了几折")), ToolChoice("fullcut", L("满减后多少钱")), ToolChoice("percentOf", L("一个数的百分之几")), ToolChoice("adjust", L("一个数涨 / 降百分之几")),
                                                   ToolChoice("change", L("从 A 到 B 涨跌多少")), ToolChoice("ratio", L("A 是 B 的百分之几")), ToolChoice("original", L("涨跌之后反推原值"))])),
            a,
        ] + (mode == "fullcut" ? fullcutFields : [b])
    }

    static func g(_ v: Double) -> String { Fmt.grouped(v, maxDecimals: 2) }

    static func compute(_ v: [String: String], _ ctx: ToolContext) -> ToolOutput? {
        if (v["mode"] ?? "") == "fullcut" { return computeFullcut(v) }
        guard let a = Num.parse(v["a"]), let b = Num.parse(v["b"]), abs(a) < 1e15, abs(b) < 1e15 else { return nil }
        switch v["mode"] ?? "discount" {
        case "foldOf":
            guard a > 0, b >= 0, b <= a else { return nil }
            let fold = b / a * 10
            let foldText = Fmt.trimmed(fold, 2) + " " + L("折")
            return ToolOutput(answer: foldText, summary: L("原价 %1$@ 现价 %2$@ → %3$@ · 省 %4$@（便宜 %5$@）", g(a), g(b), foldText, g(a - b), Fmt.trimmed((1 - b / a) * 100, 2) + "%"),
                              lines: [.init(L("原价"), g(a)), .init(L("现价"), g(b)), .init(L("折扣"), foldText), .init(L("省下"), g(a - b)), .init(L("便宜了"), Fmt.trimmed((1 - b / a) * 100, 2) + "%")],
                              plain: Fmt.trimmed(fold, 2), equation: L("原价 %1$@ 现价 %2$@", g(a), g(b)) + " = " + foldText)
        case "discount":
            let fold = b > 10 ? b / 10 : b                        // 85 折 = 8.5 折
            guard fold > 0 else { return nil }
            let r = a * fold / 10
            return ToolOutput(answer: g(r), summary: L("%1$@ 打 %2$@ 折 = %3$@ · 省 %4$@", g(a), Fmt.trimmed(fold, 2), g(r), g(a - r)),
                              lines: [.init(L("原价"), g(a)), .init(L("折后价"), g(r)), .init(L("省下"), g(a - r))])
        case "percentOf":
            let r = a * b / 100
            return ToolOutput(answer: g(r), summary: L("%1$@ 的 %2$@ = %3$@", g(a), Fmt.trimmed(b, 4) + "%", g(r)), lines: [.init(L("结果"), g(r))])
        case "adjust":
            let r = a * (1 + b / 100)
            return ToolOutput(answer: g(r), summary: "\(g(a)) \(b >= 0 ? "+" : "−") \(Fmt.trimmed(abs(b), 4))% = \(g(r))", lines: [.init(L("结果"), g(r)), .init(L("变化量"), g(r - a))])
        case "change":
            guard a != 0 else { return nil }
            let p = (b - a) / abs(a) * 100
            let txt = (p >= 0 ? "+" : "−") + Fmt.trimmed(abs(p), 2) + "%"
            return ToolOutput(answer: txt, summary: L("从 %1$@ 到 %2$@，%3$@", g(a), g(b), p >= 0 ? L("涨了 %@", Fmt.trimmed(abs(p), 2) + "%") : L("跌了 %@", Fmt.trimmed(abs(p), 2) + "%")),
                              lines: [.init(L("涨跌幅"), txt), .init(L("变化量"), g(b - a))])
        case "ratio":
            guard b != 0 else { return nil }
            let p = a / b * 100
            return ToolOutput(answer: Fmt.trimmed(p, 2) + "%", summary: L("%1$@ 占 %2$@ 的 %3$@", g(a), g(b), Fmt.trimmed(p, 2) + "%"), lines: [.init(L("占比"), Fmt.trimmed(p, 2) + "%")])
        default:
            guard 1 + b / 100 != 0 else { return nil }
            let r = a / (1 + b / 100)
            return ToolOutput(answer: g(r), summary: L("现值 %1$@，涨跌幅 %2$@ → 原值 %3$@", g(a), (b >= 0 ? "+" : "−") + Fmt.trimmed(abs(b), 4) + "%", g(r)), lines: [.init(L("原值"), g(r)), .init(L("变化量"), g(a - r))])
        }
    }

    static func computeFullcut(_ v: [String: String]) -> ToolOutput? {
        guard let a = Num.parse(v["a"]), a > 0, a < 1e12, let thr = Num.parse(v["thr"]), thr > 0, let cut = Num.parse(v["cut"]), cut > 0, cut < thr else { return nil }
        let every = v["every"] == "1"
        let times = a >= thr ? (every ? Int(a / thr) : 1) : 0
        let saved = Double(times) * cut
        let pay = a - saved
        let fold = pay / a * 10
        let rule = (every ? L("每满 %1$@ 减 %2$@", g(thr), g(cut)) : L("满 %1$@ 减 %2$@", g(thr), g(cut)))
        var lines: [ToolOutput.Line] = [.init(L("消费金额"), g(a)), .init(L("优惠"), rule), .init(L("减去"), g(saved)), .init(L("实付"), g(pay)), .init(L("相当于"), Fmt.trimmed(fold, 2) + " " + L("折"))]
        var notes: [String] = []
        if times == 0 { lines.append(.init(L("还差"), g(thr - a))); notes.append(L("还差 %@ 元才能减，凑够再减 %@。", g(thr - a), g(cut))) }
        let full = L("%1$@ 元 %2$@ → 实付 %3$@（省 %4$@，相当于 %5$@ 折）", g(a), rule, g(pay), g(saved), Fmt.trimmed(fold, 2))
        return ToolOutput(answer: g(pay), summary: full, lines: lines, notes: notes, plain: Fmt.trimmed(pay, 2), equation: g(a) + " " + rule + " = " + g(pay),
                          alternatives: [.init(L("省"), L("省 %@ 元", g(saved))), .init(L("折"), L("相当于 %@ 折", Fmt.trimmed(fold, 2)))])
    }

    // MARK: 一句话

    private static let n = #"(\d+(?:\.\d+)?)"#

    static func parse(_ raw: String, _ ctx: ToolContext) -> [String: String]? {
        let s = Norm.text(raw).replacingOccurrences(of: #"(?<=\d),(?=\d{3})"#, with: "", options: .regularExpression)
        guard s.count <= 60, !s.isEmpty else { return nil }
        func out(_ mode: String, _ a: String?, _ b: String?) -> [String: String]? {
            guard let a, let b, Num.parse(a) != nil, Num.parse(b) != nil else { return nil }
            return ["mode": mode, "a": a, "b": b]
        }
        let tail = #"\s*(?:是?多少钱?|是多少|多少|是几|等于多少|=?\??)?\s*"#
        // 0.23.0 A22：满减——满300减50 买800 / 800 满300减50 / 每满100减10 / 满300减50 相当于几折
        if let g = Rx.first(#"(每)?满\s*"# + n + #"\s*(?:元|块)?\s*(?:就|可以|可)?减\s*"# + n, s), let whole = g[0], let thr = g[2], let cut = g[3] {
            let rest = s.replacingOccurrences(of: whole, with: " ")
            let amount = Rx.first(n, rest)?[1] ?? thr
            guard Num.parse(amount) != nil, Rx.first(#"[a-z\u4e00-\u9fa5]"#, rest.replacingOccurrences(of: #"买|消费|花|共|总共|合计|一共|元|块|钱|相当于|折扣|几折|多少|是|打|实付|要|付|\?|？"#, with: "", options: .regularExpression)) == nil else { return nil }
            return ["mode": "fullcut", "a": amount, "thr": thr, "cut": cut, "every": g[1] != nil ? "1" : "0"]
        }
        // 反推几折：原价200 现价160 打几折 / 200 现价 160 几折 / 200降到160是几折
        if let g = Rx.full(#"(?:原价|价格|原来)?\s*"# + n + #"\s*(?:元|块)?\s*,?\s*(?:现价|现在|折后|售价|卖|降到|降至|变成|变为|优惠到|只要|减到)\s*"# + n + #"\s*(?:元|块)?\s*,?\s*(?:是|打|算)?\s*(?:几折|多少折|折扣是?多少|折扣|打几折|多少折扣)\s*\??"#, s) { return out("foldOf", g[1], g[2]) }
        // 半价 / 对折 / 五折：200 半价
        if let g = Rx.full(n + #"\s*(?:元|块)?\s*(?:半价|对折)"# + tail, s) { return out("discount", g[1], "5") }
        // 折扣：200 打8折 / 原价200 打7.5折 / 200元 8折
        if let g = Rx.full(#"(?:原价|价格|售价)?\s*"# + n + #"\s*(?:元|块|块钱)?\s*(?:打个?|享受?|直降)?\s*"# + n + #"\s*折"# + tail, s) { return out("discount", g[1], g[2]) }
        // 20% off 80 / 80 20% off
        if let g = Rx.full(n + #"\s*%\s*off\s*(?:of\s*)?"# + n, s), let p = g[1] { return out("adjust", g[2], "-" + p) }
        if let g = Rx.full(n + #"\s*(?:with\s*)?"# + n + #"\s*%\s*off"#, s), let p = g[2] { return out("adjust", g[1], "-" + p) }
        // 15% of 85 / 85 的 15% / what is 15% of 85
        if let g = Rx.full(#"(?:what is\s*|what's\s*)?"# + n + #"\s*%\s*(?:of|的)\s*"# + n + tail, s) { return out("percentOf", g[2], g[1]) }
        if let g = Rx.full(n + #"\s*的\s*"# + n + #"\s*%"# + tail, s) { return out("percentOf", g[1], g[2]) }
        // 原价反推：涨了12%到120原来多少 / 降了20%之后80原价多少
        if let g = Rx.full(#"(涨|增长|增加|上涨|升|提高|降|跌|减少|下降|降低)了?\s*"# + n + #"\s*%\s*(?:到|后是?|之后是?|变成|是)\s*"# + n + #"\s*,?\s*(?:原来|原价|原值|之前|以前)\s*(?:是)?(?:多少钱?)?"#, s),
           let w = g[1], let p = g[2] {
            let down = ["降", "跌", "减少", "下降", "降低"].contains(w)
            return out("original", g[3], (down ? "-" : "") + p)
        }
        // 涨跌幅：从80到100涨了多少 / from 80 to 100 / 80 涨到 100
        if let g = Rx.full(#"(?:从|自|from)\s*"# + n + #"\s*(?:到|涨到|涨至|增长到|升到|降到|跌到|变成|至|to)\s*"# + n + #"\s*(?:涨了|增长了|变化了|涨幅|降幅|变化|跌了|涨跌幅|changed?|percent|%)?\s*(?:多少|百分之几|多少个?百分点|几)?\s*\??"#, s) { return out("change", g[1], g[2]) }
        if let g = Rx.full(n + #"\s*(?:涨到|涨至|增长到|升到|降到|跌到|降至|跌至)\s*"# + n + #"\s*(?:涨了|跌了|涨幅|降幅|涨跌幅)?\s*(?:多少|百分之几|几)?\s*\??"#, s) { return out("change", g[1], g[2]) }
        // 占比：30 是 120 的百分之几 / 30 占 120 多少
        if let g = Rx.full(n + #"\s*(?:是|占)\s*"# + n + #"\s*的?\s*(?:百分之几|百分比|多少|几成|多少%|多少百分比)\s*\??"#, s) { return out("ratio", g[1], g[2]) }
        if let g = Rx.full(n + #"\s*is what percent of\s*"# + n, s) { return out("ratio", g[1], g[2]) }
        // 加减百分比：200 减 15% / 80 加 15% / 100 涨 20%
        if let g = Rx.full(n + #"\s*(加上|加|涨|涨了|增加|上涨|提高|plus)\s*"# + n + #"\s*%"# + tail, s) { return out("adjust", g[1], g[3]) }
        if let g = Rx.full(n + #"\s*(减去|减|降|降了|减少|下降|降低|minus)\s*"# + n + #"\s*%"# + tail, s), let p = g[3] { return out("adjust", g[1], "-" + p) }
        return nil
    }
}
