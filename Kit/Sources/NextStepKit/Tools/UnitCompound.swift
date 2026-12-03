import Foundation

// 0.24.0 A19：单位的复合写法。
//   输入：「1米75」「5尺3」「1小时20分」「3斤半」「5 ft 11 in」「5'11"」「一个半小时」——几个量拼在一起，换算前先合成一个数。
//   输出：「180cm 是几尺几寸」「1.75m 换成 ft in」——结果拆成大单位 + 小单位两段。
// 小单位省略时按下表补（1米75 = 1米 + 75厘米，5尺3 = 5尺 + 3寸）；「半」= 大单位的一半（3斤半 = 3.5斤）。

enum UnitCompound {
    /// 复合输出的单位对。key 同时是窗口里「换成」下拉的取值
    struct Pair { let key: String; let big: String; let small: String; let ratio: Double; let decimals: Int; let category: Int }

    static let pairs: [Pair] = [
        Pair(key: "尺+寸", big: "尺", small: "寸", ratio: 10, decimals: 1, category: 0),
        Pair(key: "ft+in", big: "ft", small: "in", ratio: 12, decimals: 1, category: 0),
        Pair(key: "m+cm", big: "m", small: "cm", ratio: 100, decimals: 1, category: 0),
        Pair(key: "斤+两", big: "斤", small: "两", ratio: 10, decimals: 1, category: 1),
        Pair(key: "lb+oz", big: "lb", small: "oz", ratio: 16, decimals: 1, category: 1),
        Pair(key: "kg+g", big: "kg", small: "g", ratio: 1000, decimals: 0, category: 1),
        Pair(key: "h+min", big: "h", small: "min", ratio: 60, decimals: 0, category: 4),
        Pair(key: "min+s", big: "min", small: "s", ratio: 60, decimals: 0, category: 4),
        Pair(key: "d+h", big: "d", small: "h", ratio: 24, decimals: 0, category: 4),
    ]

    static func pair(_ key: String) -> Pair? { pairs.first { $0.key == key } }
    static func pairs(inCategory c: Int) -> [Pair] { pairs.filter { $0.category == c } }

    /// 大单位后面直接跟数字、没写小单位时补什么
    static let implicitSmall: [String: String] = [
        "米": "厘米", "m": "cm", "尺": "寸", "小时": "分钟", "h": "min", "分钟": "秒", "min": "s", "斤": "两", "英尺": "英寸", "ft": "in",
        "磅": "盎司", "lb": "oz", "公里": "米", "km": "m", "公斤": "克", "kg": "g",
    ]

    /// 说「几尺几寸」「ft in」这类复合输出的叫法
    static let targetPatterns: [(String, String)] = [
        (#"几\s*尺\s*几\s*寸|尺\s*寸|尺\s*加\s*寸"#, "尺+寸"),
        (#"几\s*英尺\s*几\s*英寸|英尺\s*(?:和|加)?\s*英寸|ft\s*(?:and\s*)?in|feet\s*(?:and\s*)?inch(?:es)?"#, "ft+in"),
        (#"几\s*米\s*几\s*厘米|米\s*(?:和|加)?\s*厘米"#, "m+cm"),
        (#"几\s*斤\s*几\s*两|斤\s*(?:和|加)?\s*两"#, "斤+两"),
        (#"几\s*磅\s*几\s*盎司|磅\s*(?:和|加)?\s*盎司|lbs?\s*(?:and\s*)?oz|pounds?\s*(?:and\s*)?ounces?"#, "lb+oz"),
        (#"几\s*公斤\s*几\s*克|公斤\s*(?:和|加)?\s*克"#, "kg+g"),
        (#"几\s*个?\s*小时\s*几\s*分钟?|小时\s*(?:和|加)?\s*分钟?|h\s*(?:and\s*)?min|hours?\s*(?:and\s*)?minutes?"#, "h+min"),
        (#"几\s*分钟?\s*几\s*秒|分钟?\s*(?:和|加)?\s*秒|min\s*(?:and\s*)?s(?:ec)?"#, "min+s"),
        (#"几\s*天\s*几\s*小时|天\s*(?:和|加)?\s*小时"#, "d+h"),
    ]

    private static let connectorRx = try! NSRegularExpression(pattern: #"^(?:to|in|as|=>|->|→|=|转换成|换算成|换算为|折算成|折合成?|转成|转为|转|换成|等于多少|等于几|等于|是多少|是几|多少|几)\s*"#, options: [.caseInsensitive])

    // MARK: 单位前缀识别

    /// 句子开头是哪个单位（最长匹配）；英文名后面不能紧跟字母
    static func unitPrefix(_ s: String) -> (def: Units.Def, length: Int)? {
        var best: (Units.Def, Int)?
        let lower = s.lowercased()
        for d in Units.table {
            for n in d.names {
                guard lower.hasPrefix(n), n.count > (best?.1 ?? 0) else { continue }
                if n.unicodeScalars.allSatisfy({ $0.isASCII && CharacterSet.letters.contains($0) }) {
                    let after = lower.dropFirst(n.count).first
                    if let a = after, a.isASCII, a.isLetter { continue }
                }
                best = (d, n.count)
            }
        }
        return best.map { ($0.0, $0.1) }
    }

    static func number(_ s: String) -> (Double, Int)? {
        guard let g = Rx.first(#"^\d+(?:\.\d+)?"#, s), let t = g[0], let v = Double(t) else { return nil }
        return (v, t.count)
    }

    static func skipSpaces(_ s: String) -> String { String(s.drop(while: { $0 == " " })) }

    // MARK: 输入：一个数量（可能是复合的）

    struct Quantity { let value: Double; let unit: Units.Def; let rest: String; let compound: Bool; var small: Units.Def? = nil }

    /// 开头的数量。单个「数 + 单位」也认（为了「180cm 是几尺几寸」）；返回的 compound 说明有没有拼合
    static func leadingQuantity(_ raw: String) -> Quantity? {
        var s = raw.replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "′", with: "'")
            .replacingOccurrences(of: "”", with: "\"").replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "″", with: "\"")
        s = s.trimmingCharacters(in: .whitespaces)
        // 5'11" / 5' / 11"
        if let g = Rx.first(#"^(\d+(?:\.\d+)?)\s*'\s*(?:(\d+(?:\.\d+)?)\s*"?)?"#, s), let whole = g[0], let ft = Num.parse(g[1]), let feet = Units.find("ft"), let inch = Units.find("inch") {
            let rest = String(s.dropFirst(whole.count))
            if let inchesText = g[2], let i = Num.parse(inchesText) {
                return Quantity(value: ft + Measurement<Dimension>(value: i, unit: inch.unit).converted(to: feet.unit).value, unit: feet, rest: rest, compound: true)
            }
            return Quantity(value: ft, unit: feet, rest: rest, compound: false)
        }
        if let g = Rx.first(#"^(\d+(?:\.\d+)?)\s*""#, s), let whole = g[0], let n = Num.parse(g[1]), let inch = Units.find("inch") {
            return Quantity(value: n, unit: inch, rest: String(s.dropFirst(whole.count)), compound: false)
        }
        guard let (n1, l1) = number(s) else { return nil }
        var rest = skipSpaces(String(s.dropFirst(l1)))
        // 一个半小时：1个半小时 = 1.5 小时
        var halfBeforeUnit = false
        if rest.hasPrefix("个半") { halfBeforeUnit = true; rest = String(rest.dropFirst(2)) }
        guard let (u1, lu1) = unitPrefix(rest) else { return nil }
        rest = skipSpaces(String(rest.dropFirst(lu1)))
        if halfBeforeUnit { return Quantity(value: n1 + 0.5, unit: u1, rest: rest, compound: true) }
        // 3斤半 / 1米半
        if rest.hasPrefix("半") {
            return Quantity(value: n1 + 0.5, unit: u1, rest: skipSpaces(String(rest.dropFirst(1))), compound: true)
        }
        // 后面接第二段：数字 + 小单位（或省略小单位）
        if let (n2, l2) = number(rest) {
            let afterNum = skipSpaces(String(rest.dropFirst(l2)))
            var small: Units.Def?
            var tail = afterNum
            if let (u2, lu2) = unitPrefix(afterNum) {
                small = u2
                tail = skipSpaces(String(afterNum.dropFirst(lu2)))
            } else if let name = u1.names.compactMap({ implicitSmall[$0] }).first, let d = Units.find(name), startsAtBoundary(afterNum) {
                small = d
            }
            guard let u2 = small, Units.category(u2.unit) == Units.category(u1.unit), u2.names[0] != u1.names[0] else { return nil }
            // 小单位必须真的比大单位小，否则不是复合（「5 km 3 m」可以，「3 m 5 km」不行）
            let ratio = Measurement<Dimension>(value: 1, unit: u1.unit).converted(to: u2.unit).value
            guard ratio > 1 else { return nil }
            let total = n1 + Measurement<Dimension>(value: n2, unit: u2.unit).converted(to: u1.unit).value
            return Quantity(value: total, unit: u1, rest: tail, compound: true, small: u2)
        }
        return Quantity(value: n1, unit: u1, rest: rest, compound: false)
    }

    /// 补小单位时，数字后面要么没有东西，要么是连接词（1米75 转 尺），不能是别的字
    private static func startsAtBoundary(_ s: String) -> Bool {
        if s.isEmpty { return true }
        let r = NSRange(s.startIndex..., in: s)
        return connectorRx.firstMatch(in: s, range: r).map { $0.range.length > 0 } ?? false
    }

    // MARK: 一句话

    /// 复合写法的整句解析：值同普通单位换算（cat / value / from / to），`to` 可以是复合输出的 key（「尺+寸」）
    static func parse(_ s: String, _ ctx: ToolContext) -> [String: String]? {
        guard let q = leadingQuantity(s) else { return nil }
        let tRaw = q.rest.replacingOccurrences(of: #"[?？。.!！]+$"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        var t = q.rest.trimmingCharacters(in: .whitespaces)
        var stripped = false
        while let m = connectorRx.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), m.range.length > 0, let r = Range(m.range, in: t) {
            t.removeSubrange(r); t = t.trimmingCharacters(in: .whitespaces); stripped = true
        }
        t = t.replacingOccurrences(of: #"[?？。.!！]+$"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        let cat = Units.category(q.unit.unit)
        func result(_ to: String) -> [String: String] { ["cat": String(cat), "value": Fmt.trimmed(q.value, 8), "from": q.unit.names[0], "to": to] }
        // 复合输出
        for (pattern, key) in targetPatterns where Rx.full(pattern, t) != nil || Rx.full(pattern, tRaw) != nil || Rx.full("(?:是|=|等于)?\\s*" + pattern, tRaw) != nil {
            guard let p = pair(key), p.category == cat else { return nil }
            return result(key)
        }
        if !q.compound { return nil }       // 单个数 + 单位 + 普通目标，仍走原来的解析
        if t.isEmpty {
            // 没写目标：挑一个常用的（1米75 → cm）。有连接词却没目标（「1米75 转」）不算
            guard !stripped else { return nil }
            // 拼了小单位的（1米75、1小时20分）就换成那个小单位；只有「半」的（3斤半）挑常用目标
            if let small = q.small { return result(small.names[0]) }
            let used = Set([q.unit.names[0]])
            for name in UnitTool.commonTargets[cat] ?? [] {
                guard let d = Units.find(name), !used.contains(d.names[0]) else { continue }
                return result(d.names[0])
            }
            return nil
        }
        guard let to = Units.find(t), Units.category(to.unit) == cat, to.names[0] != q.unit.names[0] else { return nil }
        return result(to.names[0])
    }

    // MARK: 复合输出的计算

    /// value（单位 from）→ 「5 尺 4 寸」。返回 (答案, 大单位数, 小单位数)
    static func render(value: Double, from: Units.Def, pair p: Pair) -> (text: String, big: Int, small: Double)? {
        guard value >= 0, value.isFinite, value < 1e12, let big = Units.find(p.big), let small = Units.find(p.small) else { return nil }
        let inBig = Measurement<Dimension>(value: value, unit: from.unit).converted(to: big.unit).value
        var whole = inBig.rounded(.down)
        let scale = pow(10.0, Double(p.decimals))
        var rest = ((inBig - whole) * p.ratio * scale).rounded() / scale
        if rest >= p.ratio { whole += 1; rest -= p.ratio }
        let w = Int(whole)
        let restText = Fmt.trimmed(rest, p.decimals)
        let text = rest == 0 ? "\(w) \(big.display)" : "\(w) \(big.display) \(restText) \(small.display)"
        return (text, w, rest)
    }
}
