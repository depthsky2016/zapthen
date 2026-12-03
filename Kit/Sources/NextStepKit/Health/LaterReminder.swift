import Foundation

// 0.31.0（卡 31）：稍后提醒我（一次性提醒）。
// 分工（单测 `testTimerVsLaterSplit`）：带事情内容的「30 分钟后提醒我关火」「下午 3 点提醒我开会」「明天 9 点提醒我交报告」→ 一次性提醒；
// 不带内容的「倒计时 5 分钟」「5分钟后提醒我」→ 仍是计时器（TimerParser，行为不变）。
// 时间复用 `TimerParser.duration`（几分钟后）和 `DateExtractor`（几点 / 明天 / 周五），认不出时间就不建，不猜。

public struct LaterReminder: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var text: String
    public var due: Date
    public var created: Date
    public init(id: String = UUID().uuidString, text: String, due: Date, created: Date) {
        self.id = id; self.text = text; self.due = due; self.created = created
    }
}

public struct LaterDraft: Equatable, Sendable {
    public var text: String
    public var due: Date
}

public enum LaterReminderParser {
    public static let maxTextLength = 80
    /// 「提醒我一下」这类没有事情内容的收尾词：不算内容，交给计时器
    static let fillers: Set<String> = ["", "一下", "下", "吧", "哦", "啊", "呀", "呢", "一声", "me"]
    static let keywordRx = try! NSRegularExpression(pattern: #"提醒我|叫我|喊我|remind me"#, options: [.caseInsensitive])

    public static func parse(_ raw: String, now: Date, calendar: Calendar = .current) -> LaterDraft? {
        let ns = raw as NSString
        guard ns.length <= 120, let m = keywordRx.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let keyword = ns.substring(with: m.range).lowercased()
        let pre = ns.substring(to: m.range.location)
        let post = ns.substring(from: m.range.location + m.range.length)
        if keyword == "remind me" { return parseEnglish(post, now: now, calendar: calendar) }

        let text = clean(post)
        guard !fillers.contains(text), text.count <= maxTextLength, let due = time(in: pre, now: now, calendar: calendar) else { return nil }
        return LaterDraft(text: text, due: due)
    }

    /// remind me in 30 minutes to turn off the stove / remind me to call mom in 30 minutes / remind me to call mom at 3pm
    private static func parseEnglish(_ rest: String, now: Date, calendar: Calendar) -> LaterDraft? {
        let s = rest.trimmingCharacters(in: .whitespaces)
        if let g = Rx.full(#"(in\s+.+?)\s+to\s+(.+)"#, s), let t = g[1], let body = g[2] {
            return english(body, timePart: t, now: now, calendar: calendar)
        }
        if let g = Rx.full(#"to\s+(.+?)\s+((?:in|at)\s+.+)"#, s), let body = g[1], let t = g[2] {
            return english(body, timePart: t, now: now, calendar: calendar)
        }
        return nil
    }

    private static func english(_ body: String, timePart: String, now: Date, calendar: Calendar) -> LaterDraft? {
        let text = clean(body)
        guard !fillers.contains(text.lowercased()), text.count <= maxTextLength, let due = time(in: timePart, now: now, calendar: calendar) else { return nil }
        return LaterDraft(text: text, due: due)
    }

    private static func clean(_ s: String) -> String {
        s.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n，,。.：:；;！!").union(.whitespacesAndNewlines))
    }

    /// 一段话里写的提醒时间：先看「几分钟后」，再看「几点 / 明天几点」；都认不出 → nil
    static func time(in part: String, now: Date, calendar: Calendar) -> Date? {
        let s = QueryNormalizer.chineseNumbers(Norm.text(part))
        if let seconds = TimerParser.duration(in: s), (1...TimerSession.maxSeconds).contains(seconds) {
            return now.addingTimeInterval(TimeInterval(seconds))
        }
        guard let c = DateExtractor.extract(from: s, now: now, calendar: calendar), c.hour != nil,
              let due = (c.calendar ?? calendar).date(from: c), due > now else { return nil }
        return due
    }

    /// 「15:30」「明天 09:00」「11月3日 09:00」
    public static func whenText(_ due: Date, now: Date, calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: Localizer.effectiveLanguage); f.calendar = calendar; f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate("HHmm")
        let hm = f.string(from: due)
        if calendar.isDate(due, inSameDayAs: now) { return hm }
        if let t = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(due, inSameDayAs: t) { return L("明天 %@", hm) }
        f.setLocalizedDateFormatFromTemplate("MMMd")
        return f.string(from: due) + " " + hm
    }
}

/// 一次性提醒的到点判断：App 退出 / 机器睡着期间错过的，回来补一条「错过了」
public enum LaterReminderClock {
    /// 到点后多久之内发现算「准时」（15 秒一次的 tick 会有些误差）
    public static let onTimeWindow: TimeInterval = 120
    /// 面板「提醒」列表：最多 5 条，多的折叠成「还有 N 条」
    public static let listLimit = 5

    public enum Verdict: Equatable, Sendable { case notYet, fire, missed }

    public static func verdict(_ r: LaterReminder, now: Date) -> Verdict {
        if now < r.due { return .notYet }
        return now.timeIntervalSince(r.due) <= onTimeWindow ? .fire : .missed
    }
}
