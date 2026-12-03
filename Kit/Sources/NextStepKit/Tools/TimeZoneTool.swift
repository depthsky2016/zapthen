import Foundation

// 时区 / 世界时钟。一句话：`纽约现在几点`、`下午3点 北京 转 旧金山`、`3pm beijing to sf`、`东京时间`。
// 夏令时由系统时区库处理，不自己算。

enum TimeZoneTool {
    typealias City = TimeZoneCities.City

    static let common = ["Asia/Shanghai", "Asia/Tokyo", "Europe/London", "America/New_York", "America/Los_Angeles"]

    static func city(_ id: String) -> City? { TimeZoneCities.canonical[id] }
    static func name(_ c: City, _ ctx: ToolContext) -> String { ctx.isChinese ? c.zh : c.en }

    static func zone(_ id: String, _ ctx: ToolContext) -> TimeZone? { id == "local" ? ctx.timeZone : TimeZone(identifier: id) }

    /// 显示名：用户说的城市名（fromName / toName，存的是那个叫法）优先，其次这个时区的代表城市，再次时区 id 最后一段
    static func displayName(_ id: String, called alias: String?, _ ctx: ToolContext) -> String {
        if id == "local" { return L("本机") }
        if let alias, let c = TimeZoneCities.city(named: alias), c.id == id { return name(c, ctx) }
        if let alias, let x = TimeZoneCities.systemAliases.first(where: { $0.alias == alias && $0.id == id }) { return x.name }
        if let c = city(id) { return name(c, ctx) }
        return id.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? id
    }

    static func defaults(_ ctx: ToolContext) -> [String: String] {
        let f = DateFormatter()
        f.timeZone = ctx.timeZone; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "HH:mm"
        return ["time": f.string(from: ctx.now), "date": Fmt.ymd(ctx.today, ctx.calendar), "from": "local", "to": "America/New_York"]
    }

    static func fields(_ v: [String: String], _ ctx: ToolContext) -> [ToolField] {
        var ids = TimeZoneCities.zoneIDs
        for k in ["from", "to"] { if let x = v[k], x != "local", !ids.contains(x), TimeZone(identifier: x) != nil { ids.append(x) } }
        let cs = [ToolChoice("local", L("本机时区"))] + ids.map { ToolChoice($0, displayName($0, called: nil, ctx)) }
        return [
            ToolField("date", L("日期"), .date),
            ToolField("time", L("时间"), .text, placeholder: "15:00"),
            ToolField("from", L("从"), .choice(cs)),
            ToolField("to", L("换成"), .choice(cs)),
        ]
    }

    static func offsetText(_ z: TimeZone, at d: Date) -> String {
        let s = z.secondsFromGMT(for: d)
        let h = abs(s) / 3600, m = abs(s) % 3600 / 60
        return "UTC" + (s < 0 ? "-" : "+") + String(format: "%02d:%02d", h, m)
    }

    static func compute(_ v: [String: String], _ ctx: ToolContext) -> ToolOutput? {
        guard let fz = zone(v["from"] ?? "", ctx), let tz = zone(v["to"] ?? "", ctx), let tm = Rx.full(#"\s*(\d{1,2})[:：](\d{2})\s*"#, v["time"] ?? ""),
              let h = Int(tm[1]!), let m = Int(tm[2]!), (0...23).contains(h), (0...59).contains(m) else { return nil }
        // 日期按「从」那个时区的日历日解释
        let p = (v["date"] ?? "").split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        var fcal = Calendar(identifier: .gregorian); fcal.timeZone = fz
        var tcal = Calendar(identifier: .gregorian); tcal.timeZone = tz
        guard let instant = fcal.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: h, minute: m)) else { return nil }
        func hm(_ d: Date, _ c: Calendar) -> String { String(format: "%02d:%02d", c.component(.hour, from: d), c.component(.minute, from: d)) }
        func dayShift(_ d: Date, _ c: Calendar) -> Int {
            let a = fcal.dateComponents([.year, .month, .day], from: instant), b = c.dateComponents([.year, .month, .day], from: d)
            var base = Calendar(identifier: .gregorian); base.timeZone = TimeZone(identifier: "UTC")!
            guard let da = base.date(from: a), let db = base.date(from: b) else { return 0 }
            return base.dateComponents([.day], from: da, to: db).day ?? 0
        }
        func tag(_ n: Int) -> String { n == 0 ? "" : " (\(n > 0 ? "+" : "−")\(abs(n))d)" }
        let shift = dayShift(instant, tcal)
        let answer = hm(instant, tcal) + tag(shift)
        let fromName = displayName(v["from"] ?? "", called: v["fromName"], ctx), toName = displayName(v["to"] ?? "", called: v["toName"], ctx)
        let diffH = Double(tz.secondsFromGMT(for: instant) - fz.secondsFromGMT(for: instant)) / 3600
        let ymdT = Fmt.ymd(instant, tcal)
        // 0.25.0：第二行只留「时差 12 小时」（不带 UTC 偏移与正负号，数字和单位之间用不换行空格，「小时」不会单独折到下一行）
        let summary = "\(fromName) \(String(format: "%02d:%02d", h, m)) → \(toName) \(answer) · " + L("时差 %@ 小时", Fmt.trimmed(abs(diffH), 1)).replacingOccurrences(of: " ", with: "\u{00A0}")
        var lines = [ToolOutput.Line(L("换算结果"), "\(ymdT) \(hm(instant, tcal)) · \(toName)"), .init(L("时差"), (diffH >= 0 ? "+" : "") + Fmt.trimmed(diffH, 1) + " " + L("小时"))]
        for id in common {
            guard id != v["from"], id != v["to"], let z = TimeZone(identifier: id), let c = city(id) else { continue }
            var cc = Calendar(identifier: .gregorian); cc.timeZone = z
            lines.append(.init(name(c, ctx), hm(instant, cc) + tag(dayShift(instant, cc))))
        }
        var notes = [L("夏令时按系统时区库自动处理。")]
        if v["abbr"] == "1" { notes.append(L("EST、PST 这类缩写按当地时间算（含夏令时），不是固定的 UTC 偏移。")) }
        return ToolOutput(answer: answer, summary: summary, lines: lines, notes: notes,
                          plain: hm(instant, tcal), equation: "\(fromName) \(String(format: "%02d:%02d", h, m)) = \(toName) \(answer)",
                          alternatives: lines.dropFirst(2).map { .init($0.label, $0.value) })
    }

    // MARK: 一句话

    struct Hit { let range: Range<String.Index>; let id: String; let key: String }

    private static let sortedAliases: [(alias: String, id: String)] = {
        var out: [(String, String)] = []
        for c in TimeZoneCities.cities { for a in c.aliases { out.append((a, c.id)) } }
        for x in TimeZoneCities.systemAliases { out.append((x.alias, x.id)) }
        return out.sorted { $0.0.count > $1.0.count }
    }()

    static func findCities(_ s: String) -> [Hit] {
        var hits: [Hit] = []
        for (alias, id) in sortedAliases {
            guard s.contains(alias) else { continue }
            var from = s.startIndex
            while let r = s.range(of: alias, range: from..<s.endIndex) {
                from = r.upperBound
                if alias.unicodeScalars.allSatisfy({ $0.isASCII }) {
                    let before = r.lowerBound > s.startIndex ? s[s.index(before: r.lowerBound)] : " "
                    let after = r.upperBound < s.endIndex ? s[r.upperBound] : " "
                    if before.isASCII && before.isLetter || after.isASCII && after.isLetter { continue }
                }
                if hits.contains(where: { $0.range.overlaps(r) }) { continue }
                hits.append(Hit(range: r, id: id, key: alias))
            }
        }
        return hits.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// 返回 (HH:mm, 去掉时间词后的剩余文字)
    static func findTime(_ s: String) -> (String, String)? {
        func adj(_ h: Int, _ period: String?, _ ampm: String?) -> Int {
            if let ampm { return ampm == "pm" ? (h % 12) + 12 : h % 12 }
            switch period ?? "" {
            case "下午", "傍晚", "晚上", "夜里", "夜间": return h < 12 ? h + 12 : h
            case "中午": return h < 11 ? h + 12 : h
            case "凌晨": return h == 12 ? 0 : h
            default: return h
            }
        }
        func result(_ g: [String?], _ h: Int, _ m: Int) -> (String, String)? {
            guard (0...23).contains(h), (0...59).contains(m), let whole = g[0], let r = s.range(of: whole) else { return nil }
            var rest = s; rest.removeSubrange(r)
            return (String(format: "%02d:%02d", h, m), rest)
        }
        if let g = Rx.first(#"(凌晨|早上|早晨|上午|中午|下午|傍晚|晚上|夜里|夜间)?\s*(\d{1,2})[:：](\d{2})\s*(am|pm)?"#, s), let h0 = Int(g[2]!), let m = Int(g[3]!) { return result(g, adj(h0, g[1], g[4]), m) }
        if let g = Rx.first(#"(\d{1,2})(?:[:：](\d{2}))?\s*(am|pm)\b"#, s), let h0 = Int(g[1]!), (1...12).contains(h0) { return result(g, adj(h0, nil, g[3]), Int(g[2] ?? "0") ?? 0) }
        if let g = Rx.first(#"(凌晨|早上|早晨|上午|中午|下午|傍晚|晚上|夜里|夜间)?\s*(\d{1,2})\s*[点點时時](?:\s*(\d{1,2})\s*分?|半)?"#, s), let h0 = Int(g[2]!) {
            let m = g[0]!.hasSuffix("半") ? 30 : (Int(g[3] ?? "0") ?? 0)
            return result(g, adj(h0, g[1], nil), m)
        }
        return nil
    }

    /// 城市前面紧挨着「转 / 换成 / 到 / 是 / to / in」——它是目标城市，不是时刻所在的城市
    private static let targetCue = try! NSRegularExpression(pattern: #"(?:转|转成|换成|换算成|换算为|换算|折合|到|是|=|→|->|\bto|\bin|\bat)\s*$"#)

    static func parse(_ raw: String, _ ctx: ToolContext) -> [String: String]? {
        let s = Norm.text(raw)
        guard s.count <= 60, !s.isEmpty else { return nil }
        let hits = findCities(s)
        guard !hits.isEmpty else { return nil }
        let time = findTime(s)
        let cue = Rx.first(#"几点|几时|什么时间|时间|现在|当前|目前|多少点|what time|time in|time is|time|now"#, s) != nil
        let connector = Rx.first(#"转|换成|换算|到|是|=|→|->|\bto\b|\bin\b|\bat\b"#, time?.1 ?? s) != nil
        let abbr = hits.contains { TimeZoneCities.abbreviations.contains($0.key) }
        var out = ["date": Fmt.ymd(ctx.today, ctx.calendar), "abbr": hits.contains { TimeZoneCities.usAbbreviations.contains($0.key) } ? "1" : "0"]
        let hhmm: String = time?.0 ?? TimeZoneTool.defaults(ctx)["time"]!
        out["time"] = hhmm
        func setDate(inZone id: String) {
            guard let z = TimeZone(identifier: id) else { return }
            var c = Calendar(identifier: .gregorian); c.timeZone = z
            out["date"] = Fmt.ymd(ctx.now, c)
        }
        if hits.count >= 2 {
            guard time != nil || cue else { return nil }
            out["from"] = hits[0].id; out["to"] = hits[1].id; out["fromName"] = hits[0].key; out["toName"] = hits[1].key
            if time == nil {
                // 现在：「从」那个城市此刻的日期与时间
                guard let fz = TimeZone(identifier: hits[0].id) else { return nil }
                var c = Calendar(identifier: .gregorian); c.timeZone = fz
                out["date"] = Fmt.ymd(ctx.now, c)
                out["time"] = String(format: "%02d:%02d", c.component(.hour, from: ctx.now), c.component(.minute, from: ctx.now))
            } else { setDate(inZone: hits[0].id) }
            return out
        }
        guard hits.count == 1 else { return nil }
        let h = hits[0]
        if time != nil {
            guard connector || cue || abbr else { return nil }
            let before = String(s[..<h.range.lowerBound])
            let isTarget = targetCue.firstMatch(in: before, range: NSRange(before.startIndex..., in: before)).map { $0.range.length > 0 } ?? false
            if isTarget { out["from"] = "local"; out["to"] = h.id; out["toName"] = h.key }
            else { out["from"] = h.id; out["to"] = "local"; out["fromName"] = h.key; setDate(inZone: h.id) }
            return out
        }
        guard cue else { return nil }
        out["from"] = "local"; out["to"] = h.id; out["toName"] = h.key
        return out
    }
}
