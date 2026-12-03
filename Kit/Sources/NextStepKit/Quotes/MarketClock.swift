import Foundation

// 0.38.0（卡 38）行情：休市判定。
// 以数据里的「最后成交时间」为准，时间表只作参考：时间表说在交易时段、但最后成交已经很久没动了 = 今天没开市（节假日不用逐个维护）；
// 时间表说不在交易时段 = 休市。A 股的节假日复用节假日小工具的数据（放假的工作日、调休上班的周末都不开市）。
// 港股免费行情有约 15 分钟延迟，界面标「延迟」。币永不休市。

public enum MarketClock {
    /// 交易时段（当地时间的分钟数，左闭右开）
    public static func sessions(_ m: QuoteMarket) -> [(Int, Int)] {
        switch m {
        case .cn: [(9 * 60 + 30, 11 * 60 + 30), (13 * 60, 15 * 60)]
        case .hk: [(9 * 60 + 30, 12 * 60), (13 * 60, 16 * 60)]
        case .us: [(9 * 60 + 30, 16 * 60)]
        case .crypto: [(0, 24 * 60)]
        }
    }

    /// 最后成交离现在多久以内还算「正在成交」
    public static func staleLimit(_ m: QuoteMarket) -> TimeInterval {
        switch m {
        case .cn: 10 * 60
        case .hk: 25 * 60        // 免费行情延迟约 15 分钟，再留 10 分钟余量
        case .us: 15 * 60
        case .crypto: .infinity
        }
    }

    public static func isDelayed(_ m: QuoteMarket) -> Bool { m == .hk }

    private static func calendar(_ m: QuoteMarket) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = m.timeZone
        return c
    }

    /// A 股这一天开不开市：工作日且不是法定放假。数据没有这一年时只看周末
    public static func isCNTradingDay(_ date: Date, holidays: HolidayTable) -> Bool {
        let cal = calendar(.cn)
        let wd = cal.component(.weekday, from: date)
        if wd == 1 || wd == 7 { return false }
        if let d = holidays.days[Fmt.ymd(date, cal)], d.isOff { return false }
        return true
    }

    /// 时间表上此刻是否在交易时段（`slack` 分钟：开盘前、收盘后多算几分钟，给轮询用）
    public static func inSession(_ m: QuoteMarket, at now: Date, holidays: HolidayTable, slackMinutes: Int = 0) -> Bool {
        if m == .crypto { return true }
        let cal = calendar(m)
        let wd = cal.component(.weekday, from: now)
        if wd == 1 || wd == 7 { return false }
        if m == .cn, !isCNTradingDay(now, holidays: holidays) { return false }
        let c = cal.dateComponents([.hour, .minute], from: now)
        let minute = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        return sessions(m).contains { minute >= $0.0 - slackMinutes && minute < $0.1 + slackMinutes }
    }

    /// 这条报价此刻的状态
    public static func phase(_ q: Quote, now: Date, holidays: HolidayTable) -> MarketPhase {
        let m = q.ref.market
        if q.halted { return .halted }
        if m == .crypto { return .open }
        guard inSession(m, at: now, holidays: holidays) else { return .closed }
        if let t = q.time { return now.timeIntervalSince(t) <= staleLimit(m) ? .open : .closed }
        return .open
    }

    /// 要不要轮询：任何一个市场此刻（含前后几分钟）在时段里就要；币永远要
    public static func anyOpen(markets: Set<QuoteMarket>, at now: Date, holidays: HolidayTable) -> Bool {
        markets.contains { inSession($0, at: now, holidays: holidays, slackMinutes: 5) }
    }
}
