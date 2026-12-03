import Foundation

// 0.35.0（卡 35）底座 B5：不靠「使用时间累计」的四种触发器。
// 喝水（间隔）和久坐（连续使用）靠引擎自己累计空闲 / 在用的时间；下面四种按「钟点 / 事件 / 数值 / 日期」到点：
//   ClockTrigger        固定钟点（下班、午休），可只在工作日、跟随节假日与调休
//   BeforeEventTrigger  事件前 N 分钟（会前提醒）
//   ThresholdTrigger    数值穿越阈值（到价），去抖，一次性触发后要重新打开
//   CountdownDayTrigger 倒数日当天
// 触发器是纯值类型，时钟由调用方传入。到点后引擎走和「稍后」同一条路（合并、最小间隔、每日上限、响应、打扰策略全部共用）。
// 本卡只有单测，没有界面；模块卡在自己的文件里造一个触发器并注册规则种类即可。

public protocol RuleTrigger {
    /// 这一刻到点吗。到点返回 true，并记住「已触发」，同一次不会重复
    mutating func fire(now: Date, calendar: Calendar) -> Bool
    /// 预计的下一次到点时间（给「下一次提醒」估时间用）；不知道就 nil
    func nextDue(after now: Date, calendar: Calendar) -> Date?
}

// MARK: 固定钟点

public struct ClockTrigger: RuleTrigger {
    /// 到点后多久之内发现算「准时」；睡眠 / 退出期间错过的不补发（环境类提醒的「过后不补发」）
    public static let onTimeWindow: TimeInterval = 120

    /// 一天里的第几分钟，可以有多个（11:50 午休、18:00 下班）
    public var minutes: [Int]
    /// 只在工作日（跟随法定节假日与调休：`isWorkday` 由调用方接数据）
    public var workdaysOnly: Bool
    public var isWorkday: (Date) -> Bool
    private var lastChecked: Date?

    public init(minutes: [Int], workdaysOnly: Bool = false, isWorkday: @escaping (Date) -> Bool = { _ in true }) {
        self.minutes = minutes.sorted(); self.workdaysOnly = workdaysOnly; self.isWorkday = isWorkday
    }

    /// 某一天的某个钟点；这一天不上班（且只在工作日）时没有
    private func slot(day: Date, minute: Int, calendar: Calendar) -> Date? {
        if workdaysOnly, !isWorkday(day) { return nil }
        return calendar.date(byAdding: .minute, value: minute, to: calendar.startOfDay(for: day))
    }

    public mutating func fire(now: Date, calendar: Calendar) -> Bool {
        defer { lastChecked = now }
        guard let from = lastChecked else { return false }
        guard let today = Optional(calendar.startOfDay(for: now)), let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else { return false }
        for day in [yesterday, today] {
            for m in minutes {
                guard let s = slot(day: day, minute: m, calendar: calendar) else { continue }
                if s > from, s <= now, now.timeIntervalSince(s) <= Self.onTimeWindow { return true }
            }
        }
        return false
    }

    public func nextDue(after now: Date, calendar: Calendar) -> Date? {
        let start = calendar.startOfDay(for: now)
        for offset in 0...14 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: start) else { continue }
            for m in minutes {
                if let s = slot(day: day, minute: m, calendar: calendar), s > now { return s }
            }
        }
        return nil
    }
}

// MARK: 事件前 N 分钟

public struct BeforeEventTrigger: RuleTrigger {
    public struct Event: Equatable, Sendable {
        public var id: String
        public var start: Date
        public init(id: String, start: Date) { self.id = id; self.start = start }
    }
    /// 提前多少分钟
    public var leadMinutes: Int
    /// 此刻之后的事件（调用方现取；本卡不读日历，0.37 接）
    public var events: () -> [Event]
    private var fired: Set<String> = []

    public init(leadMinutes: Int, events: @escaping () -> [Event]) { self.leadMinutes = leadMinutes; self.events = events }

    /// 进入 [开始 − 提前量, 开始) 的事件各提醒一次；开始之后才发现的（睡眠、没开 App）不补
    public mutating func fire(now: Date, calendar: Calendar) -> Bool {
        var hit = false
        for e in events() where !fired.contains(e.id) {
            let from = e.start.addingTimeInterval(-TimeInterval(leadMinutes * 60))
            if now >= from, now < e.start { fired.insert(e.id); hit = true }
        }
        return hit
    }

    public func nextDue(after now: Date, calendar: Calendar) -> Date? {
        events().filter { !fired.contains($0.id) }.map { $0.start.addingTimeInterval(-TimeInterval(leadMinutes * 60)) }.filter { $0 > now }.min()
    }
}

// MARK: 阈值穿越

public struct ThresholdTrigger: RuleTrigger {
    public enum Direction: String, Sendable { case up, down, either }
    private enum Side { case above, below }

    public var level: Double
    public var direction: Direction
    /// 去抖：新的一侧要连续待够这么久才算穿越（价格在线上来回抖不重复触发）
    public var debounce: TimeInterval
    /// 一次性：触发后不再触发，直到用户重新打开（`rearm()`）
    public private(set) var armed = true
    private var confirmed: Side?
    private var candidate: (side: Side, since: Date)?
    private var pending = false

    public init(level: Double, direction: Direction = .either, debounce: TimeInterval = 30) {
        self.level = level; self.direction = direction; self.debounce = debounce
    }

    /// 喂一个最新的数值（价格）。第一个数值只定下「现在在哪一侧」，不触发
    public mutating func feed(_ value: Double, at now: Date) {
        let side: Side = value >= level ? .above : .below
        guard let c = confirmed else { confirmed = side; return }
        if side == c { candidate = nil; return }
        if candidate?.side != side { candidate = (side, now) }
        if let cand = candidate, now.timeIntervalSince(cand.since) >= debounce {
            confirmed = side; candidate = nil
            let wanted = direction == .either || (direction == .up && side == .above) || (direction == .down && side == .below)
            if wanted, armed { pending = true }
        }
    }

    public mutating func fire(now: Date, calendar: Calendar) -> Bool {
        guard pending, armed else { return false }
        pending = false; armed = false
        return true
    }

    /// 用户重新打开这条到价提醒
    public mutating func rearm() { armed = true; pending = false }

    public func nextDue(after now: Date, calendar: Calendar) -> Date? { nil }
}

// MARK: 倒数日

public struct CountdownDayTrigger: RuleTrigger {
    /// 目标日期（只看年月日）
    public var days: [Date]
    /// 当天几点提醒（一天里的第几分钟）；App 当天晚些才打开也补这一次（用户自己设的日子，不能漏）
    public var atMinute: Int
    private var firedDays: Set<String> = []

    public init(days: [Date], atMinute: Int = 9 * 60) { self.days = days; self.atMinute = atMinute }

    private func key(_ d: Date, _ cal: Calendar) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public mutating func fire(now: Date, calendar: Calendar) -> Bool {
        let today = key(now, calendar)
        guard days.contains(where: { key($0, calendar) == today }), !firedDays.contains(today) else { return false }
        let at = calendar.date(byAdding: .minute, value: atMinute, to: calendar.startOfDay(for: now)) ?? now
        guard now >= at else { return false }
        firedDays.insert(today)
        return true
    }

    public func nextDue(after now: Date, calendar: Calendar) -> Date? {
        days.compactMap { d -> Date? in
            guard !firedDays.contains(key(d, calendar)) else { return nil }
            return calendar.date(byAdding: .minute, value: atMinute, to: calendar.startOfDay(for: d))
        }.filter { $0 > now }.min()
    }
}
