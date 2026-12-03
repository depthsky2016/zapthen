import Foundation

// 人民币大写：12345.67 → 壹万贰仟叁佰肆拾伍元陆角柒分。按财务写法：零的处理、角分、整。
// 一句话：`大写 12345.67`、`12345.67 转大写`、`人民币大写 100`。

enum RMB {
    static let digits = ["零", "壹", "贰", "叁", "肆", "伍", "陆", "柒", "捌", "玖"]
    static let groupUnits = ["", "万", "亿", "万亿"]

    /// 四位一组（1…9999）：仟佰拾，内部的零合并成一个
    static func group(_ g: Int) -> String {
        let ds = [g / 1000, g / 100 % 10, g / 10 % 10, g % 10]
        let units = ["仟", "佰", "拾", ""]
        var s = ""
        var zero = false
        for (d, u) in zip(ds, units) {
            if d == 0 { if !s.isEmpty { zero = true } } else {
                if zero { s += "零"; zero = false }
                s += digits[d] + u
            }
        }
        return s
    }

    static func integer(_ n: Int64) -> String {
        var groups: [Int] = []
        var x = n
        for _ in 0..<4 { groups.append(Int(x % 10_000)); x /= 10_000 }
        var out = ""
        var pendingZero = false
        for gi in stride(from: 3, through: 0, by: -1) {
            let g = groups[gi]
            if g == 0 { if !out.isEmpty { pendingZero = true }; continue }
            if !out.isEmpty && (pendingZero || g < 1000) { out += "零" }
            out += group(g) + groupUnits[gi]
            pendingZero = false
        }
        return out
    }

    /// 金额（元，最多两位小数，多的四舍五入）→ 大写；负数、太大、不是数字返回 nil
    static func upper(_ text: String) -> String? {
        let t = Norm.halfWidth(text).replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        guard t.range(of: #"^\d+(\.\d+)?$"#, options: .regularExpression) != nil, var d = Decimal(string: t) else { return nil }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &d, 2, .plain)
        guard rounded < Decimal(string: "10000000000000000")! else { return nil }
        let c = NSDecimalNumber(decimal: rounded * 100).int64Value
        if c == 0 { return "零元整" }
        let yuan = c / 100
        let jiao = Int(c / 10 % 10), fen = Int(c % 10)
        var s = yuan > 0 ? integer(yuan) + "元" : ""
        if jiao == 0 && fen == 0 { s += "整" } else {
            if jiao > 0 { s += digits[jiao] + "角" } else if yuan > 0 { s += "零" }
            if fen > 0 { s += digits[fen] + "分" } else { s += "整" }
        }
        return s
    }
}

enum RMBTool {
    static func defaults(_ ctx: ToolContext) -> [String: String] { ["amount": "12345.67"] }

    static func fields(_ v: [String: String], _ ctx: ToolContext) -> [ToolField] {
        [ToolField("amount", L("金额"), .text, suffix: L("元"), placeholder: "12345.67")]
    }

    static func compute(_ v: [String: String], _ ctx: ToolContext) -> ToolOutput? {
        guard let amount = v["amount"], let up = RMB.upper(amount) else { return nil }
        let shown = Num.parse(amount.replacingOccurrences(of: ",", with: "")).map { Fmt.money($0) } ?? amount
        return ToolOutput(answer: up, summary: shown + " " + L("元") + " → " + up, lines: [.init(L("金额"), shown), .init(L("大写"), up)],
                          notes: [L("最多算到分，多出的小数四舍五入。")], plain: up, equation: shown + " " + L("元") + " = " + up)
    }

    static func parse(_ raw: String, _ ctx: ToolContext) -> [String: String]? {
        let s = Norm.text(raw)
        guard s.count <= 40, s.contains("大写") || Rx.first(#"uppercase|capitals?\b"#, s) != nil else { return nil }
        // 0.22.0：数字后可带「万 / 千 / 亿 / k / w」（3万 大写 = 30000）
        let num = #"(\d[\d,]*(?:\.\d+)?)\s*(万|千|亿|k|w)?"#
        func amount(_ g: [String?]) -> String? {
            guard let a = g[1], let n = Num.parse(a) else { return nil }
            let v = n * Num.scale(g[2])
            let text = g[2] == nil ? a.replacingOccurrences(of: ",", with: "") : Fmt.trimmed(v, 2)
            return RMB.upper(text) != nil ? text : nil
        }
        if let g = Rx.full(#"(?:rmb|cny|yuan)?\s*(?:uppercase|capitals?|in capitals)\s*[:：]?\s*"# + num, s) ?? Rx.full(num + #"\s*(?:rmb|cny|yuan)?\s*(?:to|in)?\s*(?:uppercase|capitals?)"#, s),
           let a = amount(g) { return ["amount": a] }
        if let g = Rx.full(#"(?:帮我)?(?:把)?\s*(?:人民币|金额|数字)?大写\s*[:：]?\s*(?:人民币)?\s*"# + num + #"\s*(?:元|块|块钱)?"#, s), let a = amount(g) { return ["amount": a] }
        if let g = Rx.full(#"(?:帮我)?(?:把)?\s*"# + num + #"\s*(?:元|块|块钱)?\s*(?:转成?|转换成?|换成|变成)?\s*(?:人民币)?(?:金额)?大写(?:金额)?"#, s), let a = amount(g) { return ["amount": a] }
        return nil
    }
}
