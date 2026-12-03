import Foundation

/// 要写进系统「提醒事项」的一条
public struct ReminderDraft: Equatable, Sendable {
    public var title: String
    public var notes: String?
    /// 识别出的截止时间；只有日期时不带 hour / minute
    public var due: DateComponents?
    /// 出处网址（写进提醒事项的「URL」字段，只放行 http / https）
    public var url: String?
}

public enum ReminderDraftBuilder {
    /// 标题 = 第一行（≤ 200 字）；备注 = 超出标题的全文 + 「来自 App · 时间」；网址进 URL 字段
    public static func make(text: String, app: String?, url: String?,
                            now: Date = Date(), calendar: Calendar = .current) -> ReminderDraft {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = ActionLinks.oneLine(trimmed, limit: 200)
        var notes: [String] = []
        if trimmed != title { notes.append(trimmed) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = calendar.timeZone; f.dateFormat = "yyyy-MM-dd HH:mm"
        let stamp = f.string(from: now)
        if let app, !app.isEmpty { notes.append(L("来自 %@ · %@", app, stamp)) } else { notes.append(L("记于 %@", stamp)) }
        return ReminderDraft(title: title, notes: notes.joined(separator: "\n\n"),
                             due: DateExtractor.extract(from: trimmed, now: now, calendar: calendar),
                             url: Provenance.cleanURL(url))
    }
}

/// 卡 18：要写进系统日历的一条（没装 Fantastical 时「加日程」用）
public struct CalendarDraft: Equatable, Sendable {
    public var title: String
    public var notes: String?
    public var start: Date
    public var end: Date
    public var allDay: Bool
    /// 选中的文字里认出了日期（没认出时放在下一个整点，由用户到日历里改）
    public var dateRecognized: Bool
    public var url: String?
}

public enum CalendarDraftBuilder {
    public static let defaultDuration: TimeInterval = 3600

    public static func make(text: String, app: String?, url: String?, now: Date = Date(), calendar: Calendar = .current) -> CalendarDraft {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = ActionLinks.oneLine(trimmed, limit: 200)
        var notes: [String] = []
        if trimmed != title { notes.append(trimmed) }
        if let src = ActionLinks.sourceLine(app: app, url: nil) { notes.append(src) }
        var start = now, allDay = false, recognized = false
        if let c = DateExtractor.extract(from: trimmed, now: now, calendar: calendar), let day = (c.calendar ?? calendar).date(from: c) {
            recognized = true
            start = day
            allDay = c.hour == nil
        } else {
            let next = calendar.nextDate(after: now, matching: DateComponents(minute: 0, second: 0), matchingPolicy: .nextTime) ?? now.addingTimeInterval(3600)
            start = next
        }
        let end = allDay ? start : start.addingTimeInterval(defaultDuration)
        return CalendarDraft(title: title, notes: notes.isEmpty ? nil : notes.joined(separator: "\n\n"), start: start, end: end,
                             allDay: allDay, dateRecognized: recognized, url: Provenance.cleanURL(url))
    }
}

/// 从选中文字里认出日期时间：中文口语规则优先，认不出再交给系统的日期识别（英文等）。
public enum DateExtractor {
    private static func re(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.caseInsensitive]) }

    private static let relativeDay = re(#"(大后天|后天|明天|明日|今天|今日)"#)
    private static let weekday = re(#"(下下周|下下个星期|下周|下个星期|下礼拜|这周|本周|这个星期|周|星期|礼拜)\s*([一二三四五六日天1-7])"#)
    private static let monthDay = re(#"(?:(\d{4})\s*[-/.年]\s*)?(\d{1,2})\s*[-/.月]\s*(\d{1,2})\s*[日号]?"#)
    private static let clock = re(#"(\d{1,2})\s*[:：]\s*(\d{2})"#)
    private static let periodBeforeClock = re(#"(凌晨|早上|早晨|上午|中午|下午|傍晚|晚上)\s*\d{1,2}\s*[:：]\s*\d{2}"#)
    private static let hourWord = re(#"(凌晨|早上|早晨|上午|中午|下午|傍晚|晚上)?\s*(\d{1,2}|[一二两三四五六七八九十]{1,3})\s*点\s*(半|(\d{1,2})\s*分?)?"#)
    private static let englishTime = re(#"\b(\d{1,2})(?::(\d{2}))?\s*(am|pm)\b"#)
    // 英文日期和中文规则一样按 now 算：只认 3 pm 不认 Friday 时，日期会落成今天（2026-11-28 录宣传片时发现）
    private static let englishRelativeDay = re(#"\b(day after tomorrow|tomorrow|today|tonight)\b"#)
    private static let englishWeekday = re(#"\b(next\s+|this\s+)?(mon|tues|wednes|thurs|fri|satur|sun)day\b"#)

    public static func extract(from text: String, now: Date = Date(), calendar inCal: Calendar = .current) -> DateComponents? {
        var cal = inCal
        cal.firstWeekday = 2
        let today = cal.startOfDay(for: now)
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)

        func group(_ m: NSTextCheckingResult, _ i: Int) -> String? {
            let r = m.range(at: i)
            return r.location == NSNotFound ? nil : ns.substring(with: r)
        }
        func addDays(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: today)! }
        func mondayIndex(_ d: Date) -> Int { (cal.component(.weekday, from: d) + 5) % 7 + 1 }   // 周一=1 … 周日=7

        // ---- 日期
        var day: Date?
        if let m = relativeDay.firstMatch(in: text, range: full), let w = group(m, 1) {
            day = addDays(["今天": 0, "今日": 0, "明天": 1, "明日": 1, "后天": 2, "大后天": 3][w] ?? 0)
        } else if let m = weekday.firstMatch(in: text, range: full), let prefix = group(m, 1), let w = group(m, 2) {
            let target = ["一": 1, "二": 2, "三": 3, "四": 4, "五": 5, "六": 6, "日": 7, "天": 7,
                          "1": 1, "2": 2, "3": 3, "4": 4, "5": 5, "6": 6, "7": 7][w] ?? 1
            let todayIdx = mondayIndex(today)
            switch prefix {
            case "下下周", "下下个星期": day = addDays(14 + target - todayIdx)
            case "下周", "下个星期", "下礼拜": day = addDays(7 + target - todayIdx)
            case "这周", "本周", "这个星期": day = addDays(target - todayIdx)
            default: day = addDays((target - todayIdx + 7) % 7)                    // 单说「周五」：今天及以后最近的一个
            }
        } else if let m = englishRelativeDay.firstMatch(in: text, range: full), let w = group(m, 1)?.lowercased() {
            day = addDays(["today": 0, "tonight": 0, "tomorrow": 1, "day after tomorrow": 2][w] ?? 0)
        } else if let m = englishWeekday.firstMatch(in: text, range: full), let w = group(m, 2)?.lowercased() {
            let target = ["mon": 1, "tues": 2, "wednes": 3, "thurs": 4, "fri": 5, "satur": 6, "sun": 7][w] ?? 1
            let todayIdx = mondayIndex(today)
            switch group(m, 1)?.lowercased().trimmingCharacters(in: .whitespaces) {
            case "next": day = addDays(7 + target - todayIdx)                       // 同「下周五」
            case "this": day = addDays(target - todayIdx)                           // 同「这周五」
            default: day = addDays((target - todayIdx + 7) % 7)                     // 同单说「周五」
            }
        } else if let m = monthDay.firstMatch(in: text, range: full),
                  let mo = group(m, 2).flatMap(Int.init), let d = group(m, 3).flatMap(Int.init), (1...12).contains(mo), (1...31).contains(d) {
            let explicitYear = group(m, 1).flatMap(Int.init)
            var comps = DateComponents(year: explicitYear ?? cal.component(.year, from: today), month: mo, day: d)
            if var date = cal.date(from: comps) {
                if explicitYear == nil, date < today { comps.year! += 1; date = cal.date(from: comps) ?? date }
                day = date
            }
        }

        // ---- 时间
        var hour: Int?, minute = 0
        if let m = clock.firstMatch(in: text, range: full), let h = group(m, 1).flatMap(Int.init), let mi = group(m, 2).flatMap(Int.init), h < 24, mi < 60 {
            hour = h; minute = mi
            if let pm = periodBeforeClock.firstMatch(in: text, range: full), let period = group(pm, 1) {
                if ["下午", "晚上", "傍晚"].contains(period), h < 12 { hour = h + 12 }
                else if period == "中午", h < 11 { hour = h + 12 }
            }
        } else if let m = hourWord.firstMatch(in: text, range: full), let hs = group(m, 2), var h = number(hs), h <= 24 {
            switch group(m, 1) {
            case "下午", "晚上", "傍晚": if h < 12 { h += 12 }
            case "中午": if h < 11 { h += 12 }
            case "凌晨": if h == 12 { h = 0 }
            default: break
            }
            hour = h
            if let tail = group(m, 3) { minute = tail == "半" ? 30 : (group(m, 4).flatMap(Int.init) ?? 0) }
        } else if let m = englishTime.firstMatch(in: text, range: full), var h = group(m, 1).flatMap(Int.init), let ap = group(m, 3)?.lowercased() {
            if ap == "pm", h < 12 { h += 12 } else if ap == "am", h == 12 { h = 0 }
            hour = h; minute = group(m, 2).flatMap(Int.init) ?? 0
        }

        // ---- 中文规则都没认出来：交给系统的日期识别（英文 next week 等）
        if day == nil, hour == nil {
            guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
                  let match = detector.firstMatch(in: text, range: full), let date = match.date, date >= today else { return nil }
            var c = cal.dateComponents([.year, .month, .day], from: date)
            let timeToken = re(#"\d{1,2}:\d{2}|\d\s*(am|pm)\b"#).firstMatch(in: text, range: full) != nil
            if timeToken { c.hour = cal.component(.hour, from: date); c.minute = cal.component(.minute, from: date) }
            c.calendar = cal
            return c
        }

        // 只有时间没有日期：今天；今天这个点已过就算明天
        if day == nil, let h = hour {
            let candidate = cal.date(bySettingHour: h, minute: minute, second: 0, of: today)!
            day = candidate > now ? today : addDays(1)
        }
        guard let day else { return nil }
        var c = cal.dateComponents([.year, .month, .day], from: day)
        if let h = hour { c.hour = h; c.minute = minute }
        c.calendar = cal
        return c
    }

    /// 「10月23日 15:00」；只有日期时「10月23日」
    public static func describe(_ c: DateComponents) -> String {
        var s = ""
        if let cal = c.calendar ?? Optional(Calendar.current), let d = cal.date(from: DateComponents(year: c.year ?? cal.component(.year, from: Date()), month: c.month, day: c.day)) {
            let f = DateFormatter(); f.locale = Locale(identifier: Localizer.effectiveLanguage); f.calendar = cal
            f.setLocalizedDateFormatFromTemplate("MMMd")
            s = f.string(from: d)
        }
        if let h = c.hour { s += String(format: " %02d:%02d", h, c.minute ?? 0) }
        return s
    }

    private static func number(_ s: String) -> Int? {
        if let n = Int(s) { return n }
        let digits: [Character: Int] = ["一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        if s == "十" { return 10 }
        if s.hasPrefix("十"), let u = s.last.flatMap({ digits[$0] }) { return 10 + u }
        if s.hasSuffix("十"), let t = s.first.flatMap({ digits[$0] }) { return t * 10 }
        if s.count == 3, s.dropFirst().first == "十", let t = s.first.flatMap({ digits[$0] }), let u = s.last.flatMap({ digits[$0] }) { return t * 10 + u }
        return s.count == 1 ? s.first.flatMap { digits[$0] } : nil
    }
}
