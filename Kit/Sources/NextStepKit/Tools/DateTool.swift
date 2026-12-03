import Foundation

// 日期：倒数日 / 两个日期相隔多少天 / 几天后是哪天（可只算工作日，含调休）。
// 一句话：`到元旦几天`、`2026-12-25 距今`、`3月8日到6月1日`、`今天+90天`、`100天前是几号`、`3 个月后`、`100 days ago`。

struct DateRef {
    let date: Date
    /// 没写年份（「3月8日」「元旦」）：倒数日取下一次，两个日期之间取同一年
    let recurring: Bool
}

enum DateExpr {
    static let months: [String: Int] = ["jan": 1, "january": 1, "feb": 2, "february": 2, "mar": 3, "march": 3, "apr": 4, "april": 4, "may": 5, "jun": 6, "june": 6,
                                        "jul": 7, "july": 7, "aug": 8, "august": 8, "sep": 9, "sept": 9, "september": 9, "oct": 10, "october": 10, "nov": 11, "november": 11, "dec": 12, "december": 12]

    /// `s` 已经过 Norm.text
    static func parse(_ s: String, _ ctx: ToolContext) -> DateRef? {
        let cal = ctx.calendar
        let today = ctx.today
        let t = s.trimmingCharacters(in: .whitespaces)
        func shift(_ n: Int) -> DateRef? { cal.date(byAdding: .day, value: n, to: today).map { DateRef(date: $0, recurring: false) } }
        switch t {
        case "今天", "今日", "today", "现在", "此刻", "now", "今": return DateRef(date: today, recurring: false)
        case "明天", "明日", "tomorrow": return shift(1)
        case "后天": return shift(2)
        case "昨天", "昨日", "yesterday": return shift(-1)
        case "前天": return shift(-2)
        default: break
        }
        if let g = Rx.full(#"(\d{4})\s*[-/.年]\s*(\d{1,2})\s*[-/.月]\s*(\d{1,2})\s*[日号]?"#, t), let y = Int(g[1]!), let m = Int(g[2]!), let d = Int(g[3]!) {
            return make(y, m, d, cal, recurring: false)
        }
        if let g = Rx.full(#"(\d{1,2})\s*月\s*(\d{1,2})\s*[日号]?"#, t), let m = Int(g[1]!), let d = Int(g[2]!) {
            return make(cal.component(.year, from: ctx.now), m, d, cal, recurring: true)
        }
        // 英文：dec 25 / december 25 2026 / 25 dec
        if let g = Rx.full(#"([a-z]{3,9})\.?\s+(\d{1,2})(?:st|nd|rd|th)?(?:,?\s*(\d{4}))?"#, t), let m = months[g[1]!], let d = Int(g[2]!) {
            return make(g[3].flatMap { Int($0) } ?? cal.component(.year, from: ctx.now), m, d, cal, recurring: g[3] == nil)
        }
        if let g = Rx.full(#"(\d{1,2})(?:st|nd|rd|th)?\s+([a-z]{3,9})\.?(?:,?\s*(\d{4}))?"#, t), let m = months[g[2]!], let d = Int(g[1]!) {
            return make(g[3].flatMap { Int($0) } ?? cal.component(.year, from: ctx.now), m, d, cal, recurring: g[3] == nil)
        }
        // 0.23.0 A17：相对说法——下周五 / 本周日 / 周五 / 月底 / 下月底 / 年底 / 下个月15号 / 15号
        if let d = relative(t, ctx) { return DateRef(date: d, recurring: false) }
        // 节日：元旦 / 2027 春节 / 明年国庆
        var year: Int?
        var name = t
        if let g = Rx.first(#"^(\d{4})\s*年?\s*"#, t) { year = Int(g[1]!); name = String(t.dropFirst(g[0]!.count)) }
        else if t.hasPrefix("明年") { year = cal.component(.year, from: ctx.now) + 1; name = String(t.dropFirst(2)) }
        else if t.hasPrefix("今年") { year = cal.component(.year, from: ctx.now); name = String(t.dropFirst(2)) }
        if let f = Festivals.lookup(name) {
            if let y = year { return Festivals.date(of: f, year: y, ctx: ctx).map { DateRef(date: $0, recurring: false) } }
            if let d = Festivals.next(f, ctx: ctx) { return DateRef(date: d, recurring: true) }
        }
        return nil
    }


    private static let weekdayIndex: [Character: Int] = ["一": 2, "二": 3, "三": 4, "四": 5, "五": 6, "六": 7, "日": 1, "天": 1, "1": 2, "2": 3, "3": 4, "4": 5, "5": 6, "6": 7, "7": 1]

    /// 周一开头的一周里，第 n 个星期几的日期（offsetWeeks：0 本周，1 下周，-1 上周）
    private static func weekday(_ idx: Int, weeksFromNow: Int, _ ctx: ToolContext) -> Date? {
        let cal = ctx.calendar
        let today = ctx.today
        let wd = cal.component(.weekday, from: today)             // 1 = 周日
        let sinceMonday = (wd + 5) % 7                            // 周一 0 … 周日 6
        guard let monday = cal.date(byAdding: .day, value: -sinceMonday, to: today) else { return nil }
        let target = (idx + 5) % 7                                // 同样换成周一 0 … 周日 6
        return cal.date(byAdding: .day, value: weeksFromNow * 7 + target, to: monday)
    }

    private static func monthEnd(offset: Int, _ ctx: ToolContext) -> Date? {
        let cal = ctx.calendar
        guard let first = cal.date(from: cal.dateComponents([.year, .month], from: ctx.today)),
              let startOfTarget = cal.date(byAdding: .month, value: offset, to: first),
              let nextStart = cal.date(byAdding: .month, value: 1, to: startOfTarget) else { return nil }
        return cal.date(byAdding: .day, value: -1, to: nextStart)
    }

    static func relative(_ t: String, _ ctx: ToolContext) -> Date? {
        let cal = ctx.calendar
        if let g = Rx.full(#"(本|这|下|上|下下)\s*(?:个)?\s*(?:周|星期|礼拜)\s*([一二三四五六日天1-7])"#, t), let w = g[1], let c = g[2]?.first, let idx = weekdayIndex[c] {
            let k = ["本": 0, "这": 0, "下": 1, "上": -1, "下下": 2][w] ?? 0
            return weekday(idx, weeksFromNow: k, ctx)
        }
        if let g = Rx.full(#"(?:周|星期|礼拜)\s*([一二三四五六日天])"#, t), let c = g[1]?.first, let idx = weekdayIndex[c], let this = weekday(idx, weeksFromNow: 0, ctx) {
            return this >= ctx.today ? this : weekday(idx, weeksFromNow: 1, ctx)         // 只写周几：今天或之后最近的那一天
        }
        if let g = Rx.full(#"(本|这个?|下个?|上个?)?\s*月\s*(?:底|末|最后一天)"#, t) {
            let off = (g[1] ?? "").hasPrefix("下") ? 1 : ((g[1] ?? "").hasPrefix("上") ? -1 : 0)
            return monthEnd(offset: off, ctx)
        }
        if Rx.full(#"(?:本|今)?年\s*(?:底|末|最后一天)"#, t) != nil {
            return cal.date(from: DateComponents(year: cal.component(.year, from: ctx.now), month: 12, day: 31))
        }
        if let g = Rx.full(#"(本|这个?|下个?|上个?)\s*月\s*(\d{1,2})\s*[号日]"#, t), let w = g[1], let d = Int(g[2] ?? "") {
            let off = w.hasPrefix("下") ? 1 : (w.hasPrefix("上") ? -1 : 0)
            guard let first = cal.date(from: cal.dateComponents([.year, .month], from: ctx.today)), let base = cal.date(byAdding: .month, value: off, to: first),
                  (1...31).contains(d) else { return nil }
            var c = cal.dateComponents([.year, .month], from: base); c.day = d
            guard let date = cal.date(from: c), cal.component(.month, from: date) == c.month else { return nil }
            return date
        }
        // 只写「15号」：本月的 15 号，已经过了就是下个月的
        if let g = Rx.full(#"(\d{1,2})\s*[号日]"#, t), let d = Int(g[1] ?? ""), (1...31).contains(d) {
            for off in 0...2 {
                guard let first = cal.date(from: cal.dateComponents([.year, .month], from: ctx.today)), let base = cal.date(byAdding: .month, value: off, to: first) else { return nil }
                var c = cal.dateComponents([.year, .month], from: base); c.day = d
                if let date = cal.date(from: c), cal.component(.month, from: date) == c.month, date >= ctx.today { return date }
            }
        }
        return nil
    }

    private static func make(_ y: Int, _ m: Int, _ d: Int, _ cal: Calendar, recurring: Bool) -> DateRef? {
        guard (1...12).contains(m), (1...31).contains(d), (1900...2200).contains(y) else { return nil }
        var c = DateComponents(); c.year = y; c.month = m; c.day = d
        guard let date = cal.date(from: c), cal.dateComponents([.month, .day], from: date) == DateComponents(month: m, day: d) else { return nil }
        return DateRef(date: date, recurring: recurring)
    }
}

enum DateTool {
    static func defaults(_ ctx: ToolContext) -> [String: String] {
        let today = Fmt.ymd(ctx.today, ctx.calendar)
        let ny = ctx.calendar.date(from: DateComponents(year: ctx.calendar.component(.year, from: ctx.now) + 1, month: 1, day: 1)).map { Fmt.ymd($0, ctx.calendar) } ?? today
        return ["mode": "between", "from": today, "to": ny, "workdays": "0", "n": "100", "unit": "day", "dir": "after", "ask": "weekday"]
    }

    static func fields(_ v: [String: String], _ ctx: ToolContext) -> [ToolField] {
        [
            ToolField("mode", L("算什么"), .choice([ToolChoice("between", L("两个日期相隔多少天")), ToolChoice("add", L("几天后（前）是哪天")), ToolChoice("weekday", L("某天是星期几、第几周"))])),
            ToolField("from", L("起始日期"), .date, visibleWhen: ["mode": ["between", "add"]]),
            ToolField("on", L("日期"), .date, visibleWhen: ["mode": ["weekday"]]),
            ToolField("ask", L("问什么"), .choice([ToolChoice("weekday", L("星期几")), ToolChoice("week", L("第几周")), ToolChoice("doy", L("今年第几天")), ToolChoice("date", L("几月几号"))]), visibleWhen: ["mode": ["weekday"]]),
            ToolField("to", L("结束日期"), .date, visibleWhen: ["mode": ["between"]]),
            ToolField("workdays", L("天数算法"), .choice([ToolChoice("0", L("全部天数")), ToolChoice("1", L("只算工作日（含调休）"))]), visibleWhen: ["mode": ["between"]]),
            ToolField("n", L("数量"), .number, visibleWhen: ["mode": ["add"]]),
            ToolField("unit", L("单位"), .choice([ToolChoice("day", L("天")), ToolChoice("week", L("周")), ToolChoice("month", L("个月")), ToolChoice("year", L("年")), ToolChoice("workday", L("个工作日"))]), visibleWhen: ["mode": ["add"]]),
            ToolField("dir", L("方向"), .choice([ToolChoice("after", L("之后")), ToolChoice("before", L("之前"))]), visibleWhen: ["mode": ["add"]]),
        ]
    }

    /// 0.23.0 A17：某天是星期几 / 第几周（ISO，周一开头、含 1 月 4 日的那周是第 1 周）/ 今年第几天
    static func computeWeekday(_ v: [String: String], _ ctx: ToolContext) -> ToolOutput? {
        let cal = ctx.calendar
        guard let d = Fmt.parseYMD(v["on"] ?? "", cal), (1900...2200).contains(cal.component(.year, from: d)) else { return nil }
        var iso = Calendar(identifier: .iso8601); iso.timeZone = ctx.timeZone
        let week = iso.component(.weekOfYear, from: d), weekYear = iso.component(.yearForWeekOfYear, from: d)
        let doy = cal.ordinality(of: .day, in: .year, for: d) ?? 0
        let daysInYear = cal.range(of: .day, in: .year, for: d)?.count ?? 365
        let f = DateFormatter(); f.locale = ctx.locale; f.timeZone = ctx.timeZone; f.setLocalizedDateFormatFromTemplate("EEEE")
        let full = f.string(from: d)
        let ymd = Fmt.ymd(d, cal)
        let weekText = weekYear == cal.component(.year, from: d) ? L("第 %@ 周", String(week)) : L("%1$@ 年第 %2$@ 周", String(weekYear), String(week))
        let doyText = L("第 %@ 天", String(doy))
        let diff = cal.dateComponents([.day], from: ctx.today, to: d).day ?? 0
        let rel = diff == 0 ? L("就是今天") : (diff > 0 ? L("距今还有 %@ 天", String(diff)) : L("已过 %@ 天", String(-diff)))
        let summary = "\(ymd) \(full) · \(weekText) · " + L("今年") + doyText
        let (answer, plain): (String, String)
        switch v["ask"] ?? "weekday" {
        case "week": (answer, plain) = (weekText, String(week))
        case "doy": (answer, plain) = (L("今年") + doyText, String(doy))
        case "date": (answer, plain) = (ymd + " " + full, ymd)
        default: (answer, plain) = (full, full)
        }
        let lines: [ToolOutput.Line] = [.init(L("日期"), ymd), .init(L("星期"), full), .init(L("第几周"), weekText), .init(L("今年第几天"), doyText + "（" + L("今年还剩 %@ 天", String(daysInYear - doy)) + "）"), .init(L("和今天相比"), rel)]
        return ToolOutput(answer: answer, summary: summary, lines: lines, notes: [L("第几周按国际标准（周一开头，含 1 月 4 日的那周是第 1 周）；各单位自己的算法可能不同。")],
                          plain: plain, equation: ymd + " = " + answer)
    }

    static func compute(_ v: [String: String], _ ctx: ToolContext) -> ToolOutput? {
        if v["mode"] == "weekday" { return computeWeekday(v, ctx) }
        let cal = ctx.calendar
        guard let from = Fmt.parseYMD(v["from"] ?? "", cal) else { return nil }
        if v["mode"] == "add" {
            guard let n = Int(v["n"] ?? ""), n >= 0, n <= 100_000 else { return nil }
            let unit = v["unit"] ?? "day"
            let sign = (v["dir"] ?? "after") == "before" ? -1 : 1
            let result: Date?
            switch unit {
            case "week": result = cal.date(byAdding: .day, value: sign * n * 7, to: from)
            case "month": result = cal.date(byAdding: .month, value: sign * n, to: from)
            case "year": result = cal.date(byAdding: .year, value: sign * n, to: from)
            case "workday":
                guard n <= 5000 else { return nil }
                var d = from, left = n
                while left > 0 {
                    guard let nx = cal.date(byAdding: .day, value: sign, to: d) else { return nil }
                    d = nx
                    if ctx.holidays.isWorkday(d, calendar: cal) { left -= 1 }
                }
                result = d
            default: result = cal.date(byAdding: .day, value: sign * n, to: from)
            }
            guard let r = result else { return nil }
            let unitLabel = ["week": L("周"), "month": L("个月"), "year": L("年"), "workday": L("个工作日")][unit] ?? L("天")
            let ymd = Fmt.ymd(r, cal)
            let ans = ymd + " " + Fmt.weekday(r, ctx)
            let fromToday = cal.dateComponents([.day], from: ctx.today, to: r).day ?? 0
            let rel = fromToday == 0 ? L("就是今天") : (fromToday > 0 ? L("距今还有 %@ 天", String(fromToday)) : L("已过 %@ 天", String(-fromToday)))
            return ToolOutput(answer: ans, summary: "\(Fmt.ymd(from, cal)) \(sign > 0 ? "+" : "−") \(n) \(unitLabel) = \(ymd)",
                              lines: [.init(L("日期"), ymd), .init(L("星期"), Fmt.weekday(r, ctx)), .init(L("和今天相比"), rel)], plain: ymd)
        }
        guard let to = Fmt.parseYMD(v["to"] ?? "", cal), let n = cal.dateComponents([.day], from: from, to: to).day, abs(n) <= 365 * 200 else { return nil }
        let (a, b) = n >= 0 ? (from, to) : (to, from)
        let span = abs(n)
        // 工作日：含起始日和结束日（请假、排期最常见的问法：周一到周五 = 5 个工作日）
        var work = 0
        if span <= 20_000 {
            var d = a
            for i in 0...span {
                if i > 0 { guard let nx = cal.date(byAdding: .day, value: 1, to: d) else { break }; d = nx }
                if ctx.holidays.isWorkday(d, calendar: cal) { work += 1 }
            }
        }
        let ymdA = Fmt.ymd(from, cal), ymdB = Fmt.ymd(to, cal)
        let workMode = v["workdays"] == "1"
        let ans = workMode ? L("%@ 个工作日", String(work)) : L("%@ 天", String(span))
        let todayKey = ctx.today
        let summary: String
        if from == todayKey && n > 0 { summary = "\(ymdA) → \(ymdB) · " + L("还有 %@ 天", String(span)) }
        else if from == todayKey && n < 0 { summary = "\(ymdB) → \(ymdA) · " + L("已过 %@ 天", String(span)) }
        else if n == 0 { summary = ymdA + " · " + L("同一天") }
        else { summary = "\(ymdA) → \(ymdB) · " + L("相隔 %1$@ 天（含首尾 %2$@ 天）", String(span), String(span + 1)) }
        let parts = cal.dateComponents([.year, .month, .day], from: a, to: b)
        var human: [String] = []
        if let y = parts.year, y > 0 { human.append(L("%@ 年", String(y))) }
        if let m = parts.month, m > 0 { human.append(L("%@ 个月", String(m))) }
        if let d = parts.day, d > 0 { human.append(L("%@ 天", String(d))) }
        var lines = [ToolOutput.Line(L("相隔天数"), L("%@ 天", String(span))),
                     .init(L("含首尾天数"), L("%@ 天", String(span + 1))),
                     .init(L("约合"), "\(span / 7) " + L("周") + " \(span % 7) " + L("天")),
                     .init(L("按年月日"), human.isEmpty ? L("%@ 天", "0") : human.joined(separator: " ")),
                     .init(L("其中工作日（含首尾）"), L("%@ 天", String(work)))]
        lines.append(.init(L("起止"), "\(ymdA) \(Fmt.weekday(from, ctx)) → \(ymdB) \(Fmt.weekday(to, ctx))"))
        let years = Set([cal.component(.year, from: a), cal.component(.year, from: b)])
        let missing = years.filter { !ctx.holidays.hasYear($0) }
        let notes = [L("工作日含起始日和结束日，按周末与国办放假、调休安排计算。")] + (missing.isEmpty ? [] : [L("%@ 年的放假安排尚未公布，只按周末计算。", missing.sorted().map(String.init).joined(separator: "、"))])
        let eq = "\(ymdA) → \(ymdB) = " + ans
        return ToolOutput(answer: ans, summary: summary, lines: lines, notes: notes, plain: String(workMode ? work : span), equation: eq)
    }

    // MARK: 一句话

    private static let unitRx = #"(个?工作日|个?工作天|business days?|work ?days?|天|日|周|星期|个星期|个月|月|年|days?|weeks?|months?|years?)"#

    private static func unitKey(_ u: String) -> String {
        let s = u.lowercased()
        if s.contains("工作") || s.contains("business") || s.contains("work") { return "workday" }
        if s.contains("周") || s.contains("星期") || s.hasPrefix("week") { return "week" }
        if s.contains("月") || s.hasPrefix("month") { return "month" }
        if s.contains("年") || s.hasPrefix("year") { return "year" }
        return "day"
    }

    static func parse(_ raw: String, _ ctx: ToolContext) -> [String: String]? {
        let s = Norm.text(raw)
        guard s.count <= 50, !s.isEmpty else { return nil }
        let cal = ctx.calendar
        func addValues(_ base: Date, _ n: Int, _ unit: String, _ before: Bool) -> [String: String]? {
            guard n >= 0, n <= 100_000 else { return nil }
            return ["mode": "add", "from": Fmt.ymd(base, cal), "n": String(n), "unit": unitKey(unit), "dir": before ? "before" : "after"]
        }
        func baseDate(_ b: String?) -> Date? {
            guard let b, !b.trimmingCharacters(in: .whitespaces).isEmpty else { return ctx.today }
            return DateExpr.parse(b.trimmingCharacters(in: .whitespaces), ctx)?.date
        }
        // 加减：今天+90天 / 2026-10-29 + 100 天 / 今天加90天 / 今天减3个月
        if let g = Rx.full(#"(.*?)\s*(\+|-|加上|加|减去|减)\s*(\d+)\s*"# + unitRx + #"(?:是?几号|是?哪天|是?哪一天|是?星期几|是?周几)?\s*\??"#, s), let n = Int(g[3]!) {
            // 没有起点时必须明确写「今天」，免得「-3 天」之类被当成日期计算
            let b = (g[1] ?? "").trimmingCharacters(in: .whitespaces)
            if !b.isEmpty, let base = DateExpr.parse(b, ctx)?.date { return addValues(base, n, g[4]!, ["-", "减", "减去"].contains(g[2]!)) }
        }
        // 之后 / 之前：100天前是几号 / 90天后 / 3个月后 / 2026-10-29 的 100 天后
        if let g = Rx.full(#"(?:(.*?)\s*的?\s*)?(\d+)\s*"# + unitRx + #"\s*(后|前|之后|之前|以后|以前)(?:是?几号|是?哪天|是?哪一天|是?星期几|是?周几|的日期)?\s*\??"#, s),
           let base = baseDate(g[1]), let n = Int(g[2]!) {
            return addValues(base, n, g[3]!, ["前", "之前", "以前"].contains(g[4]!))
        }
        // 英文：100 days ago / in 90 days / 90 days from now|today
        if let g = Rx.full(#"(\d+)\s*"# + unitRx + #"\s*(ago)"#, s), let n = Int(g[1]!) { return addValues(ctx.today, n, g[2]!, true) }
        if let g = Rx.full(#"(?:in\s+)?(\d+)\s*"# + unitRx + #"(?:\s*(?:from now|from today|later))?"#, s), let n = Int(g[1]!),
           s.hasPrefix("in ") || s.contains("from now") || s.contains("from today") || s.hasSuffix("later") { return addValues(ctx.today, n, g[2]!, false) }
        // 0.23.0 A17：星期几 / 第几周 / 第几天 / 下周五是几号
        func weekdayValues(_ expr: String?, ask: String) -> [String: String]? {
            let e = (expr ?? "").trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"[是的在]$"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            let base: Date?
            if e.isEmpty || ["本周", "这周", "本星期", "这个星期", "这星期", "本礼拜", "这个礼拜"].contains(e) { base = ctx.today }
            else { base = DateExpr.parse(e, ctx)?.date }
            guard let base else { return nil }
            return ["mode": "weekday", "on": Fmt.ymd(base, cal), "ask": ask]
        }
        if let g = Rx.full(#"(.*?)\s*(?:今年)?(?:是)?第几周\s*(?:了)?\s*\??"#, s), let out = weekdayValues(g[1], ask: "week") { return out }
        if let g = Rx.full(#"(.*?)\s*(?:是)?\s*(?:今年)?第几天\s*(?:了)?\s*\??"#, s), let out = weekdayValues(g[1], ask: "doy") { return out }
        if let g = Rx.full(#"(?:what day (?:of the week )?is\s+)?(.+?)\s*(?:是|is)?\s*(?:星期几|周几|礼拜几|什么星期|a what day)\s*\??"#, s), let out = weekdayValues(g[1], ask: "weekday"), !(g[1] ?? "").isEmpty { return out }
        if let g = Rx.full(#"what day (?:of the week )?is\s+(.+?)\s*\??"#, s), let out = weekdayValues(g[1], ask: "weekday") { return out }
        if let g = Rx.full(#"(.+?)\s*(?:是|在)?\s*(?:几号|几月几号|哪天|哪一天|什么日期)\s*\??"#, s), let e = g[1], !e.isEmpty, DateExpr.parse(e.trimmingCharacters(in: .whitespaces), ctx) != nil,
           let out = weekdayValues(e, ask: "date") { return out }
        // 两个日期：3月8日到6月1日 / 2026-01-01 到 2026-10-29 多少天 / from 3/8 ...
        let tail = #"\s*(?:之间)?(?:相隔|间隔|差)?(?:有|是)?(?:多少天|几天|多久|多少个?工作日|几个?工作日|有多少天|是多少天|的工作日|工作日|天数|days|how many days)?\s*\??"#
        if let g = Rx.full(#"(?:从|自|from)?\s*(.+?)\s*(?:到|至|~|～|→|until|to|和|与)\s*(.+?)"# + tail, s), let a = DateExpr.parse(g[1]!.trimmingCharacters(in: .whitespaces), ctx),
           var b = DateExpr.parse(g[2]!.trimmingCharacters(in: .whitespaces), ctx) {
            // 两个都没写年份：结束早于开始就算到下一年
            if a.recurring && b.recurring && b.date < a.date, let nb = cal.date(byAdding: .year, value: 1, to: b.date) { b = DateRef(date: nb, recurring: true) }
            // 两个都是节日名之类的 recurring，也按「今天之后的下一次」各自算好，不再调整
            let workMode = s.contains("工作日") || s.contains("workday") || s.contains("business")
            return ["mode": "between", "from": Fmt.ymd(a.date, cal), "to": Fmt.ymd(b.date, cal), "workdays": workMode ? "1" : "0"]
        }
        // 倒数日：到元旦几天 / 距离国庆还有几天 / 离春节还有多久 / 2026-12-25 距今 / 元旦还有几天
        let lead = #"(?:距离|距|离|到|until|days until|days to|countdown to|倒数日?)?\s*"#
        let trail = #"(?:\s*(?:还有几天|还有多少天|还有多久|还有几日|还剩几天|还剩多少天|还有|几天|多少天|多久|距今|倒数日?|剩几天|days left|days away|days|left|away))?\s*\??"#
        let hasCue = Rx.first(#"距|离|到|倒数|几天|多少天|多久|还有|还剩|until|days|left|away"#, s) != nil
        if hasCue, let g = Rx.full(lead + #"(.+?)"# + trail, s), let t = DateExpr.parse(g[1]!.trimmingCharacters(in: .whitespaces), ctx) {
            let workMode = s.contains("工作日")
            var target = t.date
            if t.recurring, target < ctx.today, let n = cal.date(byAdding: .year, value: 1, to: target) { target = n }       // 没写年份：取下一次
            return ["mode": "between", "from": Fmt.ymd(ctx.today, cal), "to": Fmt.ymd(target, cal), "workdays": workMode ? "1" : "0"]
        }
        return nil
    }
}
