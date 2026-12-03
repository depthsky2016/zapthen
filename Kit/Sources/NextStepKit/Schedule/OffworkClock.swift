import Foundation

// 0.37.0（卡 37）：「几点下班」「还有多久下班」的回答。纯函数：钟点、是否只在工作日、此刻、谁来判断上不上班都传进来。
// 和下班 / 午休的提醒（`ClockTrigger`）用同一套日子判断：周五照常，调休上班的周六照常，法定假日和普通周末不上班；钟点可以跨午夜。

public enum OffworkClock {
    public enum State: Equatable, Sendable {
        /// 今天还没到：到点时间、还有多少秒
        case upcoming(due: Date, seconds: Int)
        /// 今天已经过了点
        case passed(due: Date, next: Date?)
        /// 今天不上班
        case restDay(next: Date?)
    }

    public static func state(minute: Int, workdaysOnly: Bool, now: Date, calendar: Calendar, isWorkday: @escaping (Date) -> Bool) -> State {
        let trigger = ClockTrigger(minutes: [minute], workdaysOnly: workdaysOnly, isWorkday: isWorkday)
        let next = trigger.nextDue(after: now, calendar: calendar)
        let day = calendar.startOfDay(for: now)
        guard !workdaysOnly || isWorkday(day), let due = calendar.date(byAdding: .minute, value: minute, to: day) else { return .restDay(next: next) }
        if now < due { return .upcoming(due: due, seconds: Int(due.timeIntervalSince(now))) }
        return .passed(due: due, next: next)
    }

    /// 「2 小时 5 分钟」「35 分钟」「不到 1 分钟」
    public static func duration(_ seconds: Int) -> String {
        let m = (seconds + 59) / 60
        if seconds < 60 { return L("不到 1 分钟") }
        if m >= 60 { return m % 60 == 0 ? L("%lld 小时", m / 60) : L("%1$lld 小时 %2$lld 分钟", m / 60, m % 60) }
        return L("%lld 分钟", m)
    }

    /// 面板回答：标题 +（可选）第二行
    public static func answer(_ s: State, now: Date, calendar: Calendar) -> (title: String, detail: String) {
        func hm(_ d: Date) -> String { HealthText.hm(d, calendar: calendar) }
        switch s {
        case .upcoming(let due, let sec): return (L("还有 %@ 下班", duration(sec)), L("今天 %@", hm(due)))
        case .passed(let due, let next):
            return (L("今天 %@ 已经下班了", hm(due)), next.map { L("下一次 %@", LaterReminderParser.whenText($0, now: now, calendar: calendar)) } ?? "")
        case .restDay(let next):
            return (L("今天不上班"), next.map { L("下一次 %@", LaterReminderParser.whenText($0, now: now, calendar: calendar)) } ?? "")
        }
    }
}
