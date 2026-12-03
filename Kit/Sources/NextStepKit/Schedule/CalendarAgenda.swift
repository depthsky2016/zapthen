import Foundation
import AppKit

// 0.37.0（卡 37）：日程读取 → 「下一场会」「会前提醒」「入会」「日历有会时安静」。
// 读日历只在这一处：App 层把 EventKit 接成 `AgendaSource`（授权走底座的可选授权 `OptionalPermissions.use(.calendarRead)`），Kit 里只有纯逻辑和缓存，单测用假读取器。
// 隐私：日程标题只留在内存里给本机显示，不进遥测、不进日志正文；不写、不上传任何日程内容。每分钟读一次（统一调度 `calendar.agenda`），菜单展开时再刷新。

public struct AgendaEvent: Equatable, Sendable {
    public var id: String
    public var title: String
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    /// 除自己以外有没有别的参与人
    public var hasOtherAttendees: Bool
    /// 地址、备注、网址三处的原文（认会议链接用）
    public var linkSources: [String]
    /// 自己拒绝了 / 日程取消了：不算
    public var declined: Bool
    public var cancelled: Bool
    /// 0.53.0：参会人数（含自己；没有参与人名单的日程是 0）。只给在线工具包的 meetings 能力用，名字和标题不外给
    public var attendeeCount: Int

    public init(id: String, title: String, start: Date, end: Date, isAllDay: Bool = false, hasOtherAttendees: Bool = false, linkSources: [String] = [],
                declined: Bool = false, cancelled: Bool = false, attendeeCount: Int = 0) {
        self.id = id; self.title = title; self.start = start; self.end = end; self.isAllDay = isAllDay; self.hasOtherAttendees = hasOtherAttendees
        self.linkSources = linkSources; self.declined = declined; self.cancelled = cancelled; self.attendeeCount = attendeeCount
    }

    /// 算数的日程：有具体时间、没取消、自己没拒绝
    public var counts: Bool { !isAllDay && !declined && !cancelled }
    /// 入会链接
    public var joinURL: URL? { MeetingLinks.firstLink(in: linkSources) }
    /// 「有会」：有别的参与人，或者带会议链接（只有自己的提醒类日程不算）
    public var isMeeting: Bool { counts && (hasOtherAttendees || joinURL != nil) }
}

/// 常见视频会议链接的识别。正则在数据文件 `MeetingLinkPatterns.json`
public enum MeetingLinks {
    static let patterns: [NSRegularExpression] = {
        guard let url = Bundle.module.url(forResource: "MeetingLinkPatterns", withExtension: "json"), let d = try? Data(contentsOf: url),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], let list = obj["patterns"] as? [[String: Any]] else { return [] }
        return list.compactMap { ($0["regex"] as? String).flatMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) } }
    }()

    /// 这几段文字里出现的第一个会议链接（按文字顺序找；同一段里按位置最前的）
    public static func firstLink(in texts: [String]) -> URL? {
        for text in texts where !text.isEmpty {
            let range = NSRange(text.startIndex..., in: text)
            var best: (Int, String)?
            for rx in patterns {
                if let m = rx.firstMatch(in: text, options: [], range: range), let r = Range(m.range, in: text), best == nil || m.range.location < best!.0 {
                    best = (m.range.location, String(text[r]))
                }
            }
            if let (_, s) = best, let u = URL(string: s.trimmingCharacters(in: CharacterSet(charactersIn: ".,;，。；"))) { return u }
        }
        return nil
    }
}

/// 日程读取器（App 层用 EventKit 实现；单测用假的）
public protocol AgendaSource {
    /// [from, to) 内与这段时间有交集的日程
    func events(from: Date, to: Date) -> [AgendaEvent]
}

@MainActor
public final class CalendarAgendaService: ObservableObject {
    public static let shared = CalendarAgendaService()
    public static let tickID = "calendar.agenda"
    /// 往前看多久（读到正在进行的会）/ 往后看多久
    public static let lookBack: TimeInterval = 12 * 3600
    public static let lookAhead: TimeInterval = 36 * 3600
    /// 缓存多久之内不重读
    public static let freshness: TimeInterval = 20

    public var source: AgendaSource?
    public var now: () -> Date
    /// 日历读取授权给了没有（默认看底座的可选授权）
    public var isAuthorized: () -> Bool = { OptionalPermissions.shared.state(.calendarRead) == .granted }
    /// 打开入会链接（默认走系统：用默认浏览器或对应 App 打开）
    public var opener: (URL) -> Void = { NSWorkspace.shared.open($0) }

    @Published public private(set) var events: [AgendaEvent] = []
    @Published public private(set) var lastRead: Date?

    public init(source: AgendaSource? = nil, now: @escaping () -> Date = { Date() }) { self.source = source; self.now = now }

    /// 读一遍。没授权 / 没有读取器就清空
    @discardableResult
    public func refresh() -> Bool {
        let t = now()
        guard isAuthorized(), let source else { events = []; lastRead = nil; return false }
        events = source.events(from: t.addingTimeInterval(-Self.lookBack), to: t.addingTimeInterval(Self.lookAhead)).filter(\.counts).sorted { $0.start < $1.start }
        lastRead = t
        return true
    }

    /// 0.53.0：今天（按 calendar 的本地日）的会议，只给在线工具包的 meetings 能力用。**只在日历读取已经授权时返回**，否则 nil（从不触发授权请求）；
    /// 自己单独查一次今天整天（常规缓存只往前看 12 小时），30 秒内不重查
    public func meetingsToday(calendar: Calendar) -> [AgendaEvent]? {
        guard isAuthorized(), let source else { todayCache = nil; return nil }
        let t = now()
        let day = calendar.startOfDay(for: t)
        if let c = todayCache, c.day == day, t.timeIntervalSince(c.at) < 30 { return c.events }
        guard let end = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
        let list = source.events(from: day, to: end).filter { $0.isMeeting }.sorted { $0.start < $1.start }
        todayCache = (day, t, list)
        return list
    }
    private var todayCache: (day: Date, at: Date, events: [AgendaEvent])?

    /// 不再需要日程（插件卸载、授权没了）：清空缓存，标题不留在内存里
    public func clear() { events = []; lastRead = nil; todayCache = nil }

    /// 缓存还新就不重读（菜单、面板展开时调）
    public func refreshIfStale() {
        if let l = lastRead, now().timeIntervalSince(l) < Self.freshness { return }
        refresh()
    }

    /// 下一场（开始时间在此刻之后的第一场）
    public func next(at t: Date? = nil) -> AgendaEvent? {
        let t = t ?? now()
        return events.first { $0.start > t }
    }

    /// 此刻正在进行的会（有别的参与人或带链接的）
    public func busyEvent(at t: Date? = nil) -> AgendaEvent? {
        let t = t ?? now()
        return events.first { $0.isMeeting && $0.start <= t && t < $0.end }
    }
    public func busy(at t: Date? = nil) -> Bool { busyEvent(at: t) != nil }

    /// 会前提醒用的：此刻之后的日程
    public func upcoming(after t: Date? = nil) -> [AgendaEvent] {
        let t = t ?? now()
        return events.filter { $0.start > t }
    }

    public func join(_ event: AgendaEvent?) -> Bool {
        guard let url = event?.joinURL else { return false }
        opener(url)
        Telemetry.shared.track(.meetingJoin)
        return true
    }

    // MARK: 读数

    /// 「下一场 10:30 · 示例会议」；明天的写「明天 09:30」。标题太长截短（菜单、首页都放得下）
    public func readout(at t: Date? = nil, calendar: Calendar = .current) -> Readout? {
        let t = t ?? now()
        guard let e = next(at: t) else { return nil }
        let when = LaterReminderParser.whenText(e.start, now: t, calendar: calendar)
        let within2h = e.start.timeIntervalSince(t) <= 2 * 3600
        return Readout(id: "meeting", title: L("下一场会"), value: L("下一场 %1$@ · %2$@", when, Self.shortTitle(e.title)), tone: .neutral, updatedAt: lastRead ?? t,
                       staleAfter: 180, source: .nextMeeting, today: within2h ? .nextMeeting : nil)
    }

    public static func shortTitle(_ s: String, limit: Int = 16) -> String {
        let one = s.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return one.count <= limit ? one : String(one.prefix(limit - 1)) + "…"
    }
}
