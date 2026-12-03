import Foundation

// 0.31.0（卡 31）：自动暂停信号。协议 + v1 实现。0.35.0 起开会类信号（麦克风 / 投屏 / 全屏 / 断言 / 会议 App / 专注）由 `SystemSignalBus`（Foundation/SystemSignals.swift）读取，经 `BusMeetingSignal` 挂进来。
// v1 只做：锁屏 / 睡眠 / 屏保（系统状态，App 层写进 `SystemStateSignal`）、夜间静默、提醒时段、只在工作日、手动暂停 1 小时。
// 空闲秒数不是暂停信号，是计时的输入（`ReminderEngine.tick(idle:)`），只读「距上次输入多少秒」，绝不监听按键内容。

/// 暂停原因 = 信号类别。开放的（0.35.0 起）：新信号在 `SignalCatalog` 里登记一份定义即可，不改这个类型
public struct PauseReason: RawRepresentable, Hashable, Codable, Sendable, CaseIterable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ id: String) { rawValue = id }

    // 0.31～0.34 的七种（原始值不变：它们同时是遥测 health_pause 的取值）
    public static let asleep = PauseReason("asleep"), locked = PauseReason("locked"), screensaver = PauseReason("screensaver")
    public static let quietHours = PauseReason("quiet"), outsideHours = PauseReason("hours"), notWorkday = PauseReason("workday"), manual = PauseReason("manual")
    // 0.35.0：开会类信号
    public static let call = PauseReason("call"), mirror = PauseReason("mirror"), fullscreen = PauseReason("fullscreen")
    public static let displayAssertion = PauseReason("display_assertion"), meetingApp = PauseReason("meeting_app"), focus = PauseReason("focus")
    /// 日历忙：只建接口和假实现，真读取 0.37 做
    public static let calendarBusy = PauseReason("calendar_busy")

    public static var allCases: [PauseReason] { SignalCatalog.all.map(\.kind) }
}

public protocol PauseSignal {
    /// 此刻这条信号要不要暂停；nil = 不拦
    func reason(at now: Date, calendar: Calendar) -> PauseReason?
    /// 尽力给出这条信号预计在什么时候解除（给「下一次提醒」估时间用）；不知道就 nil
    func resumeTime(at now: Date, calendar: Calendar) -> Date?
}

extension PauseSignal {
    public func resumeTime(at now: Date, calendar: Calendar) -> Date? { nil }
}

/// 开会类信号：开会、通话、投屏、全屏看东西、专注时它们成立。消失 60 秒后才算结束（总线里做）
public struct BusMeetingSignal: PauseSignal {
    public let bus: SystemSignalBus
    public init(bus: SystemSignalBus) { self.bus = bus }
    public func reason(at now: Date, calendar: Calendar) -> PauseReason? { bus.meetingReason(at: now) }
    public func resumeTime(at now: Date, calendar: Calendar) -> Date? { bus.meetingResumeTime(at: now) }
}

/// 一组信号：任一成立就暂停
public struct PauseSignals {
    public var list: [PauseSignal]
    public init(_ list: [PauseSignal] = []) { self.list = list }

    public func current(at now: Date, calendar: Calendar) -> PauseReason? {
        for s in list { if let r = s.reason(at: now, calendar: calendar) { return r } }
        return nil
    }

    /// 0.53.1：此刻成立的全部原因（按列表顺序）；`current` 是它的第一个
    public func all(at now: Date, calendar: Calendar) -> [PauseReason] {
        list.compactMap { $0.reason(at: now, calendar: calendar) }
    }

    public func resumeTime(at now: Date, calendar: Calendar) -> Date? {
        for s in list where s.reason(at: now, calendar: calendar) != nil { return s.resumeTime(at: now, calendar: calendar) }
        return nil
    }
}

/// 睡眠 / 锁屏 / 屏保：App 层听 NSWorkspace 与分布式通知，把状态写进来
public final class SystemStateSignal: PauseSignal {
    public var asleep = false, locked = false, screensaver = false
    public init() {}
    public func reason(at now: Date, calendar: Calendar) -> PauseReason? {
        if asleep { return .asleep }
        if locked { return .locked }
        if screensaver { return .screensaver }
        return nil
    }
}

/// 手动「暂停提醒 1 小时」
public final class ManualPauseSignal: PauseSignal {
    public var until: Date?
    public init(until: Date? = nil) { self.until = until }
    public func reason(at now: Date, calendar: Calendar) -> PauseReason? { (until.map { now < $0 }) == true ? .manual : nil }
    public func resumeTime(at now: Date, calendar: Calendar) -> Date? { until }
}

/// 提醒时段 + 夜间静默 + 只在工作日
public struct ScheduleSignal: PauseSignal {
    public var settings: HealthSettings
    /// 这一天上不上班（App 层接节假日 / 调休数据；默认只看周末）
    public var isWorkday: (Date) -> Bool

    public init(settings: HealthSettings, isWorkday: @escaping (Date) -> Bool = { _ in true }) {
        self.settings = settings; self.isWorkday = isWorkday
    }

    /// 一天里的第几分钟落在 [start, end) 里；start > end 表示跨午夜
    public static func inRange(_ m: Int, _ start: Int, _ end: Int) -> Bool {
        if start == end { return false }
        return start < end ? (m >= start && m < end) : (m >= start || m < end)
    }

    /// 三种「时间上不该打扰」各自成不成立（打扰策略要分开看）
    public func state(at now: Date, calendar: Calendar) -> (notWorkday: Bool, quiet: Bool, outsideHours: Bool) {
        let c = calendar.dateComponents([.hour, .minute], from: now)
        let m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        return (settings.workdaysOnly && !isWorkday(now),
                settings.quietEnabled && Self.inRange(m, settings.quietStartMinute, settings.quietEndMinute),
                !(settings.activeStartMinute <= 0 && settings.activeEndMinute >= 24 * 60) && !Self.inRange(m, settings.activeStartMinute, settings.activeEndMinute))
    }

    public func reason(at now: Date, calendar: Calendar) -> PauseReason? {
        let st = state(at: now, calendar: calendar)
        if st.notWorkday { return .notWorkday }
        if st.quiet { return .quietHours }
        if st.outsideHours { return .outsideHours }
        return nil
    }

    public func resumeTime(at now: Date, calendar: Calendar) -> Date? {
        let start = calendar.startOfDay(for: now)
        let c = calendar.dateComponents([.hour, .minute], from: now)
        let m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        switch reason(at: now, calendar: calendar) {
        case .quietHours?:
            let end = settings.quietEndMinute
            let day = m < end ? start : calendar.date(byAdding: .day, value: 1, to: start) ?? start
            return calendar.date(byAdding: .minute, value: end, to: day)
        case .outsideHours?:
            let s = settings.activeStartMinute
            let day = m < s ? start : calendar.date(byAdding: .day, value: 1, to: start) ?? start
            return calendar.date(byAdding: .minute, value: s, to: day)
        default: return nil
        }
    }
}
