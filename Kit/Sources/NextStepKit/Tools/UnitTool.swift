import Foundation

// 单位换算（沿用 0.17 的 Units，补了中式长度、面积、体积、速度）。
// 一句话：`5 km 转 mi`、`180cm 多少英尺`、`100 斤 kg`、`32°F 摄氏`、`1 亩 平米`。

enum UnitTool {
    static func categoryTitle(_ c: Int) -> String {
        switch c {
        case 0: L("长度")
        case 1: L("重量")
        case 2: L("温度")
        case 3: L("数据大小")
        case 4: L("时间")
        case 5: L("面积")
        case 6: L("体积")
        default: L("速度")
        }
    }

    static func label(_ d: Units.Def) -> String {
        let cn = d.names.first { $0.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF } }
        if let cn, cn != d.display { return d.display + " · " + cn }
        return d.display
    }

    /// 每一类里最常用的几个目标（附加行从这里挑）；键是 Units.category 的编号
    static let commonTargets: [Int: [String]] = [
        0: ["m", "km", "cm", "mi", "ft"], 1: ["kg", "斤", "lb", "g"], 2: ["c", "f", "k"], 3: ["mb", "gb", "kb"], 4: ["min", "h", "s"],
        5: ["m2", "亩", "ha"], 6: ["l", "ml", "gal"], 7: ["km/h", "m/s", "mph"],
    ]

    static func defaults(_ ctx: ToolContext) -> [String: String] { ["cat": "0", "value": "1", "from": "km", "to": "mi"] }

    static func fields(_ v: [String: String], _ ctx: ToolContext) -> [ToolField] {
        let cat = Int(v["cat"] ?? "0") ?? 0
        let units = Units.defs(inCategory: cat).map { ToolChoice($0.names[0], label($0)) }
        // 0.24.0 A19：「换成」里多几个复合写法（尺 + 寸、ft + in、小时 + 分钟…）
        let compound = UnitCompound.pairs(inCategory: cat).map { p in
            ToolChoice(p.key, (Units.find(p.big)?.display ?? p.big) + " + " + (Units.find(p.small)?.display ?? p.small))
        }
        return [
            ToolField("cat", L("类别"), .choice(Units.categoryIDs.map { ToolChoice(String($0), categoryTitle($0)) })),
            ToolField("value", L("数值"), .number),
            ToolField("from", L("从"), .choice(units)),
            ToolField("to", L("换成"), .choice(units + compound)),
        ]
    }

    static func computeCompound(_ x: Double, from f: Units.Def, key: String) -> ToolOutput? {
        guard let p = UnitCompound.pair(key), Units.category(f.unit) == p.category, let r = UnitCompound.render(value: x, from: f, pair: p) else { return nil }
        let src = Calculator.format(x) + " " + f.display
        return ToolOutput(answer: r.text, summary: "\(src) = \(r.text)", lines: [.init(L("结果"), r.text)], plain: r.text, equation: "\(src) = \(r.text)")
    }

    static func compute(_ v: [String: String], _ ctx: ToolContext) -> ToolOutput? {
        if (v["to"] ?? "").contains("+"), let x = Num.parse(v["value"]), let f = Units.find(v["from"] ?? "") { return computeCompound(x, from: f, key: v["to"]!) }
        guard let x = Num.parse(v["value"]), let f = Units.find(v["from"] ?? ""), let t = Units.find(v["to"] ?? ""), Units.category(f.unit) == Units.category(t.unit) else { return nil }
        let out = Measurement<Dimension>(value: x, unit: f.unit).converted(to: t.unit).value
        guard out.isFinite else { return nil }
        let r = Calculator.roundSignificant(abs(out) < 1e-9 ? 0 : out, digits: 6)
        let answer = Calculator.format(r) + " " + t.display
        let inv = Measurement<Dimension>(value: 1, unit: t.unit).converted(to: f.unit).value
        var lines = [ToolOutput.Line(L("结果"), answer)]
        if Units.category(f.unit) != 2 { lines.append(.init(L("换算关系"), "1 \(f.display) = \(Calculator.format(Calculator.roundSignificant(Measurement<Dimension>(value: 1, unit: f.unit).converted(to: t.unit).value, digits: 6))) \(t.display)")); _ = inv }
        // 0.22.0：再附两个同类的常用目标（100 斤 → 公斤 之外再给磅、克）
        var alts: [ToolOutput.Alt] = []
        for name in commonTargets[Units.category(f.unit)] ?? [] where alts.count < 2 {
            guard let d = Units.find(name), d.names[0] != f.names[0], d.names[0] != t.names[0] else { continue }
            let o = Measurement<Dimension>(value: x, unit: f.unit).converted(to: d.unit).value
            guard o.isFinite else { continue }
            alts.append(.init(d.display, Calculator.format(Calculator.roundSignificant(abs(o) < 1e-9 ? 0 : o, digits: 6)) + " " + d.display))
        }
        return ToolOutput(answer: answer, summary: "\(Calculator.format(x)) \(f.display) = \(answer)", lines: lines, plain: Calculator.format(r), alternatives: alts)
    }

    // MARK: 一句话

    static func parse(_ raw: String, _ ctx: ToolContext) -> [String: String]? {
        var s = Norm.text(raw)
        guard s.count <= 40, s.first?.isNumber == true || s.first == "-" || s.first == "." else { return nil }
        if let c = UnitCompound.parse(s, ctx) { return c }
        // 「多少」「是多少」「等于多少」当连接词
        s = s.replacingOccurrences(of: #"\s*(?:等于多少|是多少|等于几|是几|多少|几)\s*(?=[^\d\s])"#, with: " to ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s*(?:等于多少|是多少|多少|是几|几)\??$"#, with: "", options: .regularExpression)
        var parsed = Units.parse(s)
        if parsed == nil {
            // 没有连接词：最后一个词是目标单位（100 斤 kg / 32°f 摄氏）
            let parts = s.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            if parts.count >= 2 { parsed = Units.parse(parts.dropLast().joined(separator: " ") + " to " + parts.last!) }
        }
        guard let p = parsed, p.from.names[0] != p.to.names[0] else { return nil }
        return ["cat": String(Units.category(p.from.unit)), "value": Fmt.trimmed(p.value, 8), "from": p.from.names[0], "to": p.to.names[0]]
    }
}
