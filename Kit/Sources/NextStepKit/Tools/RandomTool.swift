import Foundation

// 0.23.0 随机：随机数 / 抛硬币 / 骰子 / 抽签。一句话：`随机数 1-100`、`抛硬币`、`掷2个骰子`、`3d6`、`抽签 火锅 烧烤 日料`。
// 随机来自 seed（字符串里的整数）：同一个 seed 永远得到同一个结果，所以单测可复现、「展开到窗口」不会换结果；
// seed 为 0 或空时用此刻的毫秒数当 seed，窗口里点「再来一次」就是换一个新 seed。

enum RandomTool {
    /// SplitMix64：够用、可复现、不依赖系统随机数
    struct Rng {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        /// [0, n) 的均匀整数（拒绝采样，避免取模偏差）
        mutating func below(_ n: UInt64) -> UInt64 {
            guard n > 1 else { return 0 }
            let limit = UInt64.max - UInt64.max % n
            while true { let x = next(); if x < limit { return x % n } }
        }
        mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    }

    /// 选项之间的分隔：中文 / 日文用顿号，其余语言用逗号
    static var listSep: String { let l = Localizer.effectiveLanguage; return l.hasPrefix("zh") || l.hasPrefix("ja") ? "、" : ", " }

    static let sidesChoices = ["4", "6", "8", "10", "12", "20", "100"]

    static func defaults(_ ctx: ToolContext) -> [String: String] {
        ["kind": "number", "min": "1", "max": "100", "count": "1", "unique": "0", "dice": "1", "sides": "6", "coins": "1", "options": "", "drawCount": "1", "seed": "0"]
    }

    static func fields(_ v: [String: String], _ ctx: ToolContext) -> [ToolField] {
        [
            ToolField("kind", L("摇什么"), .choice([ToolChoice("number", L("随机数")), ToolChoice("coin", L("抛硬币")), ToolChoice("dice", L("骰子")), ToolChoice("draw", L("抽签（从几个选项里选）"))])),
            ToolField("min", L("最小"), .number, visibleWhen: ["kind": ["number"]]),
            ToolField("max", L("最大"), .number, visibleWhen: ["kind": ["number"]]),
            ToolField("count", L("要几个"), .number, suffix: L("个（最多 100）"), visibleWhen: ["kind": ["number"]]),
            ToolField("unique", L("能不能重复"), .choice([ToolChoice("0", L("可以重复")), ToolChoice("1", L("不重复"))]), visibleWhen: ["kind": ["number"]]),
            ToolField("dice", L("几个骰子"), .number, suffix: L("个（最多 20）"), visibleWhen: ["kind": ["dice"]]),
            ToolField("sides", L("几面的"), .choice(sidesChoices.map { ToolChoice($0, L("%@ 面", $0)) }), visibleWhen: ["kind": ["dice"]]),
            ToolField("coins", L("抛几次"), .number, suffix: L("次（最多 20）"), visibleWhen: ["kind": ["coin"]]),
            ToolField("options", L("选项"), .text, placeholder: L("用空格或逗号隔开，比如 火锅 烧烤 日料"), visibleWhen: ["kind": ["draw"]]),
            ToolField("drawCount", L("抽几个"), .number, suffix: L("个"), visibleWhen: ["kind": ["draw"]]),
            ToolField("seed", "", .roll),
        ]
    }

    static func rng(_ v: [String: String], _ ctx: ToolContext) -> Rng {
        let given = UInt64(v["seed"] ?? "") ?? 0
        return Rng(state: given != 0 ? given : UInt64(max(0, ctx.now.timeIntervalSince1970 * 1000)) &* 0x2545_F491_4F6C_DD1D &+ 1)
    }

    static func splitOptions(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: " ,，、;；/|\n\t　")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func intValue(_ s: String?) -> Int? {
        guard let d = Num.parse(s), d == d.rounded(), abs(d) < 1e12 else { return nil }
        return Int(d)
    }

    static func compute(_ v: [String: String], _ ctx: ToolContext) -> ToolOutput? {
        var r = rng(v, ctx)
        switch v["kind"] ?? "number" {
        case "coin":
            guard let n = intValue(v["coins"]), (1...20).contains(n) else { return nil }
            let heads = L("正面"), tails = L("反面")
            let flips = (0..<n).map { _ in r.below(2) == 0 }
            let h = flips.filter { $0 }.count
            let seq = flips.map { $0 ? heads : tails }.joined(separator: " ")
            let answer = n == 1 ? seq : L("%1$@ 次正面，%2$@ 次反面", String(h), String(n - h))
            return ToolOutput(answer: answer, summary: n == 1 ? L("抛一次硬币 → %@", seq) : L("抛 %1$@ 次硬币 → %2$@", String(n), seq),
                              lines: [.init(L("结果"), seq)], plain: answer, equation: L("抛硬币") + " = " + answer)
        case "dice":
            guard let n = intValue(v["dice"]), (1...20).contains(n), let s = intValue(v["sides"]), (2...1000).contains(s) else { return nil }
            let rolls = (0..<n).map { _ in Int(r.below(UInt64(s))) + 1 }
            let total = rolls.reduce(0, +)
            let detail = rolls.map(String.init).joined(separator: " + ")
            let answer = String(total)
            return ToolOutput(answer: answer, summary: n == 1 ? L("掷一个 %@ 面骰子 → %@", String(s), answer) : L("掷 %1$@ 个 %2$@ 面骰子 → %3$@ = %4$@", String(n), String(s), detail, answer),
                              lines: n == 1 ? [] : [.init(L("每个骰子"), detail), .init(L("合计"), answer)], plain: answer, equation: "\(n)d\(s) = \(answer)")
        case "draw":
            let options = splitOptions(v["options"] ?? "")
            guard options.count >= 2, options.count <= 500, let k = intValue(v["drawCount"]), (1...min(options.count, 50)).contains(k) else { return nil }
            var pool = Array(options.indices)
            var picked: [String] = []
            for _ in 0..<k { let i = Int(r.below(UInt64(pool.count))); picked.append(options[pool.remove(at: i)]) }
            let answer = picked.joined(separator: listSep)
            return ToolOutput(answer: answer, summary: L("从 %1$@ 个选项里抽 %2$@ 个 → %3$@", String(options.count), String(k), answer),
                              lines: [.init(L("选项"), options.joined(separator: listSep)), .init(L("抽到"), answer)], plain: answer, equation: L("抽签") + " = " + answer)
        default:
            guard let lo = Num.parse(v["min"]), let hi = Num.parse(v["max"]), let n = intValue(v["count"]), (1...100).contains(n), lo <= hi, abs(lo) < 1e12, abs(hi) < 1e12 else { return nil }
            let integral = lo == lo.rounded() && hi == hi.rounded()
            var values: [String] = []
            if integral {
                let span = UInt64(hi - lo) + 1
                if v["unique"] == "1" {
                    guard UInt64(n) <= span else { return nil }
                    var order: [Int64] = [], seen = Set<Int64>()
                    while order.count < n { let x = Int64(lo) + Int64(r.below(span)); if seen.insert(x).inserted { order.append(x) } }
                    values = order.map(String.init)
                } else {
                    values = (0..<n).map { _ in String(Int64(lo) + Int64(r.below(span))) }
                }
            } else {
                guard v["unique"] != "1" else { return nil }
                values = (0..<n).map { _ in Fmt.trimmed(((lo + (hi - lo) * r.unit()) * 100).rounded() / 100, 2) }
            }
            let answer = values.joined(separator: ", ")
            let range = Fmt.trimmed(lo, 4) + " ~ " + Fmt.trimmed(hi, 4)
            return ToolOutput(answer: answer, summary: n == 1 ? L("在 %@ 之间随机一个 → %@", range, answer) : L("在 %1$@ 之间随机 %2$@ 个 → %3$@", range, String(n), answer),
                              lines: n == 1 ? [] : [.init(L("结果"), answer)], plain: answer, equation: L("随机 %@", range) + " = " + answer)
        }
    }

    // MARK: 一句话

    static func parse(_ raw: String, _ ctx: ToolContext) -> [String: String]? {
        let s = QueryNormalizer.chineseNumbers(Norm.text(raw))        // 「两个骰子」「抽三个」这类中文数字先转成阿拉伯数字（口语壳不剥，「帮我选」是关键词）
        guard s.count <= 120, !s.isEmpty else { return nil }
        let seed = String(UInt64(max(0, ctx.now.timeIntervalSince1970 * 1000)) % 1_000_000_007 + 1)
        func with(_ v: [String: String]) -> [String: String] { v.merging(["seed": seed]) { $1 } }
        // 抛硬币
        if let g = Rx.first(#"抛|扔|丢|掷|翻|flip|toss"#, s), g[0] != nil, Rx.first(#"硬币|coin|正反"#, s) != nil {
            let n = Rx.first(#"(\d+)\s*(?:次|个|枚|coins?|times)"#, s).flatMap { Num.parse($0[1]) }.map { Int($0) } ?? 1
            return with(["kind": "coin", "coins": String(n)])
        }
        if Rx.full(#"(?:硬币|coin flip|coin toss|toss a coin|flip a coin|heads or tails|正反面)"#, s) != nil { return with(["kind": "coin", "coins": "1"]) }
        // 骰子：掷骰子 / 2个骰子 / 3d6 / d20
        if let g = Rx.full(#"(\d{0,2})\s*d\s*(\d{1,3})"#, s), let sides = g[2], let sd = Int(sides), sd >= 2 {
            return with(["kind": "dice", "dice": (g[1] ?? "").isEmpty ? "1" : g[1]!, "sides": sides])
        }
        if Rx.first(#"骰子|色子|骰|dice|roll a die"#, s) != nil, Rx.first(#"随机数|抽签"#, s) == nil {
            let n = Rx.first(#"(\d+)\s*(?:个|颗|枚|dice|d)"#, s).flatMap { Num.parse($0[1]) }.map { Int($0) } ?? 1
            let sides = Rx.first(#"(\d+)\s*面"#, s).flatMap { Num.parse($0[1]) }.map { Int($0) } ?? 6
            return with(["kind": "dice", "dice": String(n), "sides": String(sides)])
        }
        // 抽签：抽签 A B C / 随机选 A B C / 帮我选 A B C / pick one A B C
        if let g = Rx.first(#"^(?:帮我|请)?\s*(?:抽签|随机选择?|随机抽取?|随便选|帮我选\s*1\s*个|帮我选|帮我挑|帮我抽|选\s*1\s*个|抽\s*1\s*个|pick one(?: of)?|choose one(?: of)?|draw)\s*(?:[:：])?\s*(.*)$"#, s), let rest = g[1] {
            var text = rest, k = 1
            if let c = Rx.first(#"(?:抽|选|挑)\s*(\d+)\s*个"#, text), let n = Num.parse(c[1]), let whole = c[0], let r = text.range(of: whole) { k = Int(n); text.replaceSubrange(r, with: " ") }
            let opts = splitOptions(text)
            guard opts.count >= 2 else { return nil }
            return with(["kind": "draw", "options": opts.joined(separator: " "), "drawCount": String(min(k, opts.count))])
        }
        // 随机数：随机数 1-100 / 随机 1到100 / 1到100的随机数 / 随机5个1-100
        if Rx.first(#"随机数|随机整数|摇号|随机抽数|random number|random int|random\b|随机"#, s) != nil {
            var lo = "1", hi = "100", count = "1", unique = "0"
            if let g = Rx.first(#"(-?\d+(?:\.\d+)?)\s*(?:-|~|～|到|至|to|—|–|~)\s*(-?\d+(?:\.\d+)?)"#, s) { lo = g[1]!; hi = g[2]! }
            else if let g = Rx.first(#"(?:0\s*到|小于等于|不超过|最大|max)\s*(\d+)"#, s) { lo = "0"; hi = g[1]! }
            if let g = Rx.first(#"(\d+)\s*个"#, s) { count = g[1]! }
            if Rx.first(#"不重复|不能重复|unique|无重复"#, s) != nil { unique = "1" }
            guard Num.parse(lo) != nil, Num.parse(hi) != nil else { return nil }
            return with(["kind": "number", "min": lo, "max": hi, "count": count, "unique": unique])
        }
        return nil
    }
}
