import Foundation

// 节假日 / 调休 / 农历。放假安排来自国办公告（holiday-cn 数据，内置 + 每日更新）；农历用系统的农历日历算，离线可用。
// 没有当年放假数据的年份（国办通常 11～12 月才公布下一年），节日日期仍按规则算出，放假天数标「尚未公布」。

// MARK: - 农历

enum Lunar {
    struct Info: Equatable {
        let cycleYear: Int      // 干支纪年序号 1...60
        let month: Int
        let day: Int
        let isLeap: Bool
    }

    static let stems = ["甲", "乙", "丙", "丁", "戊", "己", "庚", "辛", "壬", "癸"]
    static let branches = ["子", "丑", "寅", "卯", "辰", "巳", "午", "未", "申", "酉", "戌", "亥"]
    static let zodiacs = ["鼠", "牛", "虎", "兔", "龙", "蛇", "马", "羊", "猴", "鸡", "狗", "猪"]
    static let monthNames = ["正", "二", "三", "四", "五", "六", "七", "八", "九", "十", "冬", "腊"]
    static let dayNames = ["初一", "初二", "初三", "初四", "初五", "初六", "初七", "初八", "初九", "初十", "十一", "十二", "十三", "十四", "十五", "十六", "十七", "十八", "十九", "二十",
                           "廿一", "廿二", "廿三", "廿四", "廿五", "廿六", "廿七", "廿八", "廿九", "三十"]

    static func calendar(_ tz: TimeZone) -> Calendar {
        var c = Calendar(identifier: .chinese)
        c.timeZone = tz
        return c
    }

    static func info(_ date: Date, tz: TimeZone) -> Info {
        let c = calendar(tz).dateComponents([.year, .month, .day], from: date)
        let leap = calendar(tz).dateComponents([.month], from: date).isLeapMonth ?? false
        return Info(cycleYear: c.year ?? 1, month: c.month ?? 1, day: c.day ?? 1, isLeap: leap)
    }

    static func monthName(_ m: Int, leap: Bool) -> String { (leap ? "闰" : "") + monthNames[(m - 1) % 12] + "月" }
    static func dayName(_ d: Int) -> String { dayNames[(d - 1) % 30] }
    static func describe(_ i: Info) -> String { monthName(i.month, leap: i.isLeap) + dayName(i.day) }
    static func yearName(_ i: Info) -> String { stems[(i.cycleYear - 1) % 10] + branches[(i.cycleYear - 1) % 12] + "年" }
    static func zodiac(_ i: Info) -> String { zodiacs[(i.cycleYear - 1) % 12] }

    /// 阳历某一年里，农历 month / day（非闰月）对应的那一天；没有（比如腊月三十在小月）返回 nil
    static func solar(inYear year: Int, month: Int, day: Int, ctx: ToolContext) -> Date? {
        let cal = ctx.calendar
        let lc = calendar(ctx.timeZone)
        guard var d = cal.date(from: DateComponents(year: year, month: 1, day: 1, hour: 12)) else { return nil }
        for _ in 0..<367 {
            if cal.component(.year, from: d) != year { break }
            let c = lc.dateComponents([.month, .day], from: d)
            if c.month == month, c.day == day, c.isLeapMonth != true { return cal.startOfDay(for: d) }
            guard let n = cal.date(byAdding: .day, value: 1, to: d) else { break }
            d = n
        }
        return nil
    }
}

// MARK: - 节日表

struct Festival {
    enum Rule { case solar(Int, Int), lunar(Int, Int), eve, qingming, nth(month: Int, weekday: Int, n: Int) }
    let key: String            // 中文名
    let en: String
    let aliases: [String]
    let rule: Rule
    /// holiday-cn 里的名字（法定放假的才有）
    let official: String?
}

enum Festivals {
    static let all: [Festival] = [
        Festival(key: "元旦", en: "New Year's Day", aliases: ["元旦", "元旦节", "新年", "new year", "new year's day"], rule: .solar(1, 1), official: "元旦"),
        Festival(key: "春节", en: "Spring Festival", aliases: ["春节", "过年", "大年初一", "农历新年", "spring festival", "chinese new year", "cny"], rule: .lunar(1, 1), official: "春节"),
        Festival(key: "元宵节", en: "Lantern Festival", aliases: ["元宵", "元宵节", "lantern festival"], rule: .lunar(1, 15), official: nil),
        Festival(key: "清明节", en: "Qingming Festival", aliases: ["清明", "清明节", "qingming"], rule: .qingming, official: "清明节"),
        Festival(key: "劳动节", en: "Labor Day", aliases: ["五一", "劳动节", "五一劳动节", "labor day", "labour day", "may day"], rule: .solar(5, 1), official: "劳动节"),
        Festival(key: "端午节", en: "Dragon Boat Festival", aliases: ["端午", "端午节", "dragon boat", "dragon boat festival"], rule: .lunar(5, 5), official: "端午节"),
        Festival(key: "七夕", en: "Qixi Festival", aliases: ["七夕", "七夕节", "qixi"], rule: .lunar(7, 7), official: nil),
        Festival(key: "中秋节", en: "Mid-Autumn Festival", aliases: ["中秋", "中秋节", "mid-autumn", "mid-autumn festival", "mid autumn"], rule: .lunar(8, 15), official: "中秋节"),
        Festival(key: "国庆节", en: "National Day", aliases: ["国庆", "国庆节", "十一", "national day"], rule: .solar(10, 1), official: "国庆节"),
        Festival(key: "重阳节", en: "Double Ninth Festival", aliases: ["重阳", "重阳节", "double ninth"], rule: .lunar(9, 9), official: nil),
        Festival(key: "除夕", en: "Chinese New Year's Eve", aliases: ["除夕", "大年三十", "new year's eve cn"], rule: .eve, official: nil),
        Festival(key: "腊八节", en: "Laba Festival", aliases: ["腊八", "腊八节"], rule: .lunar(12, 8), official: nil),
        Festival(key: "圣诞节", en: "Christmas", aliases: ["圣诞", "圣诞节", "christmas", "xmas"], rule: .solar(12, 25), official: nil),
        Festival(key: "平安夜", en: "Christmas Eve", aliases: ["平安夜", "christmas eve"], rule: .solar(12, 24), official: nil),
        Festival(key: "情人节", en: "Valentine's Day", aliases: ["情人节", "valentine", "valentine's day", "valentines day"], rule: .solar(2, 14), official: nil),
        Festival(key: "妇女节", en: "Women's Day", aliases: ["妇女节", "三八", "三八妇女节", "women's day"], rule: .solar(3, 8), official: nil),
        Festival(key: "青年节", en: "Youth Day", aliases: ["青年节", "五四"], rule: .solar(5, 4), official: nil),
        Festival(key: "儿童节", en: "Children's Day", aliases: ["儿童节", "六一", "children's day"], rule: .solar(6, 1), official: nil),
        Festival(key: "建军节", en: "Army Day", aliases: ["建军节", "八一"], rule: .solar(8, 1), official: nil),
        Festival(key: "教师节", en: "Teachers' Day", aliases: ["教师节"], rule: .solar(9, 10), official: nil),
        Festival(key: "万圣节", en: "Halloween", aliases: ["万圣节", "halloween"], rule: .solar(10, 31), official: nil),
        Festival(key: "双十一", en: "Singles' Day", aliases: ["双十一", "双11", "光棍节", "singles day"], rule: .solar(11, 11), official: nil),
        Festival(key: "618", en: "618 Shopping Festival", aliases: ["618", "六一八"], rule: .solar(6, 18), official: nil),
        Festival(key: "感恩节", en: "Thanksgiving", aliases: ["感恩节", "thanksgiving"], rule: .nth(month: 11, weekday: 5, n: 4), official: nil),
        Festival(key: "母亲节", en: "Mother's Day", aliases: ["母亲节", "mother's day", "mothers day"], rule: .nth(month: 5, weekday: 1, n: 2), official: nil),
        Festival(key: "父亲节", en: "Father's Day", aliases: ["父亲节", "father's day", "fathers day"], rule: .nth(month: 6, weekday: 1, n: 3), official: nil),
    ]

    static let aliasIndex: [String: Festival] = {
        var m: [String: Festival] = [:]
        for f in all { for a in f.aliases { m[a.lowercased()] = f } }
        return m
    }()

    static func lookup(_ token: String) -> Festival? {
        let t = token.trimmingCharacters(in: .whitespaces).lowercased()
        guard !t.isEmpty, t.count <= 24 else { return nil }
        return aliasIndex[t]
    }

    static func name(_ f: Festival, _ ctx: ToolContext) -> String { ctx.isChinese ? f.key : f.en }

    /// holiday-cn 把同时放假的节日写在一起（「国庆节、中秋节」）：这一段放假里有没有这个官方节日名
    static func period(_ name: String, includes official: String) -> Bool { name.components(separatedBy: "、").contains(official) }

    static func date(of f: Festival, year: Int, ctx: ToolContext) -> Date? {
        let cal = ctx.calendar
        switch f.rule {
        case .solar(let m, let d): return cal.date(from: DateComponents(year: year, month: m, day: d))
        case .lunar(let m, let d): return Lunar.solar(inYear: year, month: m, day: d, ctx: ctx)
        case .eve: return Lunar.solar(inYear: year, month: 1, day: 1, ctx: ctx).flatMap { cal.date(byAdding: .day, value: -1, to: $0) }
        case .qingming:
            // 寿星公式：21 世纪（含 2000）系数 4.81，20 世纪 5.59（0.22.0 修：以前 1901～1999 年也用 4.81，早了一天）
            let y = year % 100
            let c = year >= 2000 ? 4.81 : 5.59
            let day = Int(Double(y) * 0.2422 + c) - y / 4
            return cal.date(from: DateComponents(year: year, month: 4, day: day))
        case .nth(let month, let weekday, let n):
            guard let first = cal.date(from: DateComponents(year: year, month: month, day: 1)) else { return nil }
            let w = cal.component(.weekday, from: first)
            let offset = (weekday - w + 7) % 7 + (n - 1) * 7
            return cal.date(byAdding: .day, value: offset, to: first)
        }
    }

    /// 今天或今天之后最近的一次
    static func next(_ f: Festival, ctx: ToolContext) -> Date? {
        let y = ctx.calendar.component(.year, from: ctx.now)
        for yy in [y, y + 1] { if let d = date(of: f, year: yy, ctx: ctx), d >= ctx.today { return d } }
        return nil
    }
}

// MARK: - 工具

enum HolidayTool {
    static func defaults(_ ctx: ToolContext) -> [String: String] {
        let cal = ctx.calendar
        let y = cal.component(.year, from: ctx.now)
        return ["mode": "festival", "festival": "国庆节", "year": String(y), "date": Fmt.ymd(ctx.today, cal), "lmonth": "8", "lday": "15"]
    }

    static func fields(_ v: [String: String], _ ctx: ToolContext) -> [ToolField] {
        let fest = Festivals.all.map { ToolChoice($0.key, Festivals.name($0, ctx)) }
        let months = (1...12).map { ToolChoice(String($0), Lunar.monthName($0, leap: false)) }
        let days = (1...30).map { ToolChoice(String($0), Lunar.dayName($0)) }
        return [
            ToolField("mode", L("查什么"), .choice([ToolChoice("festival", L("节日日期与放假")), ToolChoice("lunar", L("某天的农历")), ToolChoice("tosolar", L("农历是阳历几号")), ToolChoice("next", L("下一个法定节假日"))])),
            ToolField("festival", L("节日"), .choice(fest), visibleWhen: ["mode": ["festival"]]),
            ToolField("year", L("年份"), .number, suffix: nil, visibleWhen: ["mode": ["festival", "tosolar"]]),
            ToolField("date", L("日期"), .date, visibleWhen: ["mode": ["lunar"]]),
            ToolField("lmonth", L("农历月"), .choice(months), visibleWhen: ["mode": ["tosolar"]]),
            ToolField("lday", L("农历日"), .choice(days), visibleWhen: ["mode": ["tosolar"]]),
        ]
    }

    static func compute(_ v: [String: String], _ ctx: ToolContext) -> ToolOutput? {
        let cal = ctx.calendar
        switch v["mode"] ?? "festival" {
        case "next": return nextHoliday(ctx)
        case "lunar":
            guard let d = Fmt.parseYMD(v["date"] ?? "", cal) else { return nil }
            return lunarOutput(d, ctx)
        case "tosolar":
            guard let y = Int(v["year"] ?? ""), (1901...2099).contains(y), let m = Int(v["lmonth"] ?? ""), let dd = Int(v["lday"] ?? ""),
                  let d = Lunar.solar(inYear: y, month: m, day: dd, ctx: ctx) else { return nil }
            let name = Lunar.monthName(m, leap: false) + Lunar.dayName(dd)
            let ymd = Fmt.ymd(d, cal)
            return ToolOutput(answer: ymd + " " + Fmt.weekday(d, ctx), summary: L("%1$@年农历%2$@ = %3$@", String(y), name, ymd),
                              lines: [.init(L("阳历"), ymd), .init(L("星期"), Fmt.weekday(d, ctx)), .init(L("农历"), name)])
        default:
            guard let key = v["festival"], let f = Festivals.all.first(where: { $0.key == key }), let y = Int(v["year"] ?? ""), (1901...2099).contains(y) else { return nil }
            return festivalOutput(f, year: y, ctx: ctx)
        }
    }

    static func lunarOutput(_ d: Date, _ ctx: ToolContext) -> ToolOutput {
        let cal = ctx.calendar
        let i = Lunar.info(d, tz: ctx.timeZone)
        let text = Lunar.describe(i)
        let ymd = Fmt.ymd(d, cal)
        var lines = [ToolOutput.Line(L("农历"), Lunar.yearName(i) + " " + text), .init(L("生肖"), Lunar.zodiac(i)), .init(L("星期"), Fmt.weekday(d, ctx))]
        if let day = ctx.holidays.days[ymd] { lines.append(.init(L("放假安排"), day.isOff ? L("放假") + " · " + dayName(day.name, ctx) : L("调休上班") + " · " + dayName(day.name, ctx))) }
        return ToolOutput(answer: text, summary: "\(ymd) · \(Lunar.yearName(i)) \(text) · \(Fmt.weekday(d, ctx))", lines: lines)
    }

    /// holiday-cn 的节日名 → 当前语言
    static func dayName(_ official: String, _ ctx: ToolContext) -> String {
        // 合并的节日名（国庆节、中秋节）逐个翻译
        let parts = official.components(separatedBy: "、")
        let names = parts.map { part in Festivals.all.first(where: { $0.official == part }).map { Festivals.name($0, ctx) } ?? part }
        return names.joined(separator: ctx.isChinese ? "、" : " & ")
    }

    static func festivalOutput(_ f: Festival, year: Int, ctx: ToolContext) -> ToolOutput? {
        let cal = ctx.calendar
        guard let date = Festivals.date(of: f, year: year, ctx: ctx) else { return nil }
        let name = Festivals.name(f, ctx)
        let ymd = Fmt.ymd(date, cal)
        let lunar = Lunar.describe(Lunar.info(date, tz: ctx.timeZone))
        var lines = [ToolOutput.Line(L("节日"), name), .init(L("阳历"), ymd + " " + Fmt.weekday(date, ctx)), .init(L("农历"), lunar)]
        if let official = f.official {
            if let p = ctx.holidays.periods(year: year, calendar: cal).first(where: { Festivals.period($0.name, includes: official) }) {
                let a = Fmt.parseYMD(p.start, cal), b = Fmt.parseYMD(p.end, cal)
                let range = (a.map { Fmt.md($0, cal) } ?? p.start) + " ~ " + (b.map { Fmt.md($0, cal) } ?? p.end)
                lines.append(.init(L("放假"), L("%@ 天", String(p.days)) + " · " + range))
                var summary = L("%1$@ %2$@年 放假 %3$@ 天（%4$@）", name, String(year), String(p.days), range)
                if !p.workdays.isEmpty {
                    let w = p.workdays.map { s -> String in
                        guard let d = Fmt.parseYMD(s, cal) else { return s }
                        return Fmt.md(d, cal) + "（" + Fmt.weekday(d, ctx) + "）"
                    }.joined(separator: "、")
                    lines.append(.init(L("调休上班"), w))
                    summary += " · " + L("调休上班 %@", w)
                }
                return ToolOutput(answer: L("%@ 天", String(p.days)), summary: summary, lines: lines, notes: [L("按国务院办公厅公告，以官方最新通知为准。")])
            }
            lines.append(.init(L("放假"), L("%@ 年的放假安排尚未公布", String(year))))
            return ToolOutput(answer: ymd + " " + Fmt.weekday(date, ctx), summary: L("%1$@ %2$@ · 放假安排尚未公布", name, ymd),
                              lines: lines, notes: [L("国务院办公厅一般在 11～12 月公布下一年的安排。")])
        }
        return ToolOutput(answer: ymd + " " + Fmt.weekday(date, ctx), summary: "\(name) · \(ymd) · \(Fmt.weekday(date, ctx)) · \(lunar)", lines: lines)
    }

    /// 下一个法定节假日（今天在假期里也算）
    static func nextHoliday(_ ctx: ToolContext) -> ToolOutput? {
        let cal = ctx.calendar
        let y = cal.component(.year, from: ctx.now)
        let todayKey = Fmt.ymd(ctx.today, cal)
        var best: (HolidayTable.Period, Date)?
        for yy in [y, y + 1] {
            for p in ctx.holidays.periods(year: yy, calendar: cal) where p.end >= todayKey {
                if let d = Fmt.parseYMD(p.start, cal) { best = (p, d); break }
            }
            if best != nil { break }
        }
        if let (p, start) = best {
            let name = dayName(p.name, ctx)
            let n = cal.dateComponents([.day], from: ctx.today, to: start).day ?? 0
            let range = (Fmt.parseYMD(p.start, cal).map { Fmt.md($0, cal) } ?? p.start) + " ~ " + (Fmt.parseYMD(p.end, cal).map { Fmt.md($0, cal) } ?? p.end)
            let ans = n <= 0 ? L("%@ 正在放假", name) : L("%1$@ · %2$@ 天后", name, String(n))
            return ToolOutput(answer: ans, summary: L("%1$@ %2$@，共 %3$@ 天", name, range, String(p.days)),
                              lines: [.init(L("节日"), name), .init(L("放假"), range + " · " + L("%@ 天", String(p.days)))],
                              notes: [L("按国务院办公厅公告，以官方最新通知为准。")])
        }
        // 当年已过、下一年还没公布：按规则找最近的法定节日
        let legal = Festivals.all.filter { $0.official != nil }
        let upcoming = legal.compactMap { f in Festivals.next(f, ctx: ctx).map { (f, $0) } }.min { $0.1 < $1.1 }
        guard let (f, d) = upcoming else { return nil }
        let n = cal.dateComponents([.day], from: ctx.today, to: d).day ?? 0
        let name = Festivals.name(f, ctx)
        return ToolOutput(answer: L("%1$@ · %2$@ 天后", name, String(n)), summary: L("%1$@ %2$@ · 放假安排尚未公布", name, Fmt.ymd(d, cal)),
                          lines: [.init(L("节日"), name), .init(L("阳历"), Fmt.ymd(d, cal) + " " + Fmt.weekday(d, ctx))],
                          notes: [L("国务院办公厅一般在 11～12 月公布下一年的安排。")])
    }

    // MARK: 一句话

    private static let cueHoliday = #"放(?:几|多少)天|放假|假期|调休|休几天|休息几天|几号|是哪天|哪天|什么时候|何时|日期|how many days|day off|days off|when is|date"#

    static func parse(_ raw: String, _ ctx: ToolContext) -> [String: String]? {
        let s = Norm.text(raw)
        guard s.count <= 40, !s.isEmpty else { return nil }
        let cal = ctx.calendar
        let year = cal.component(.year, from: ctx.now)
        // 下一个节假日
        if Rx.full(#"(?:下个|下一个|最近的?|接下来的?|next)\s*(?:法定)?(?:节假日|假期|节日|holiday)(?:是什么|是哪天|是哪个|是什么时候|是几号)?"#, s) != nil { return ["mode": "next"] }
        // 农历 → 阳历：农历八月十五 / 农历正月初一 / 2027 农历八月十五
        if let g = Rx.full(#"(?:(\d{4})\s*年?\s*)?(?:农历|阴历|lunar)\s*(闰)?(正|十[一二]?|[二三四五六七八九]|冬|腊)月\s*(初[一二三四五六七八九十]|十[一二三四五六七八九]|二十|廿[一二三四五六七八九]|三十)(?:是?阳历几号|是?几号|是哪天|是什么时候)?"#, s),
           g[2] == nil, let mt = g[3], let dt = g[4], let m = lunarMonth(mt), let d = Lunar.dayNames.firstIndex(of: dt).map({ $0 + 1 }) {
            var y = Int(g[1] ?? "") ?? year
            if g[1] == nil, let this = Lunar.solar(inYear: y, month: m, day: d, ctx: ctx), this < ctx.today { y += 1 }
            return ["mode": "tosolar", "year": String(y), "lmonth": String(m), "lday": String(d)]
        }
        // 某天的农历：今天农历几号 / 明天农历 / 2026-10-29 农历 / 今天是农历几号
        if let g = Rx.full(#"(.*?)\s*(?:是|的)?\s*(?:农历|阴历|lunar)\s*(?:日期|几号|是几号|多少|几月几号|是什么|是哪天|date)?\s*\??"#, s), let base = g[1] {
            let b = base.trimmingCharacters(in: .whitespaces)
            if b.isEmpty { return ["mode": "lunar", "date": Fmt.ymd(ctx.today, cal)] }
            if let r = DateExpr.parse(b, ctx) { return ["mode": "lunar", "date": Fmt.ymd(r.date, cal)] }
        }
        // 节日：国庆放几天 / 2027 春节 / 中秋节几号
        var y = year
        var body = s
        var hasYear = false
        if let g = Rx.first(#"^(\d{4})\s*年?\s*"#, body) { y = Int(g[1]!) ?? year; hasYear = true; body = String(body.dropFirst(g[0]!.count)) }
        else if body.hasPrefix("明年") { y = year + 1; hasYear = true; body.removeFirst(2) }
        else if body.hasPrefix("今年") { hasYear = true; body.removeFirst(2) }
        else if body.hasPrefix("去年") { y = year - 1; hasYear = true; body.removeFirst(2) }
        else if let g = Rx.first(#"^next year\s*"#, body) { y = year + 1; hasYear = true; body = String(body.dropFirst(g[0]!.count)) }
        body = body.trimmingCharacters(in: .whitespaces)
        var hadCue = false
        if let re = try? NSRegularExpression(pattern: "(?:" + cueHoliday + #")\s*\??$"#, options: [.caseInsensitive]) {
            let ns = body as NSString
            if re.firstMatch(in: body, range: NSRange(location: 0, length: ns.length)) != nil { hadCue = true }
            body = re.stringByReplacingMatches(in: body, range: NSRange(location: 0, length: ns.length), withTemplate: "").trimmingCharacters(in: .whitespaces)
        }
        body = body.replacingOccurrences(of: #"^(?:is|the|when is)\s+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s*(?:是|的|在|有)$"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        // 单独一个「春节」「国庆」太泛（多半是想算倒数日），要有年份或问法才出
        guard hadCue || hasYear, let f = Festivals.lookup(body) else { return nil }
        var yy = y
        // 今年已过：给明年的日期（明年的放假安排还没公布就写「尚未公布」），不再翻出已经过去的今年
        if !hasYear, let d = Festivals.date(of: f, year: y, ctx: ctx), d < ctx.today { yy = y + 1 }
        return ["mode": "festival", "festival": f.key, "year": String(yy)]
    }

    static func lunarMonth(_ s: String) -> Int? {
        switch s {
        case "十一": return 11
        case "十二": return 12
        default: return Lunar.monthNames.firstIndex(of: s).map { $0 + 1 } ?? cnNumber(s)
        }
    }

    /// 一至十 → 1…10
    static func cnNumber(_ s: String) -> Int? {
        let digits = ["一", "二", "三", "四", "五", "六", "七", "八", "九", "十"]
        return digits.firstIndex(of: s).map { $0 + 1 }
    }
}
