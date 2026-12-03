import Foundation

// 0.40.0（卡 40）时间读数的纯逻辑：二十四节气（离线）、年 / 月 / 周 / 人生进度、今天的日子、世界时钟。
// 节气算法：太阳视黄经（Meeus《Astronomical Algorithms》第 25 章低精度公式，精度约 0.01 度、折合约 15 分钟）按每 15 度求根。
// scripts/verify_system_pack.py 是独立的 Python 实现，对香港天文台 2026、2027 年对照表逐项核对（48 项全部一致，最近一项离午夜 16 分钟）。

public enum SolarTerms {
    /// 小寒起算，每项 +15°，冬至收尾（黄经 285° … 270°）
    public static let names = [LKey("小寒"), LKey("大寒"), LKey("立春"), LKey("雨水"), LKey("惊蛰"), LKey("春分"), LKey("清明"), LKey("谷雨"), LKey("立夏"), LKey("小满"), LKey("芒种"), LKey("夏至"),
                               LKey("小暑"), LKey("大暑"), LKey("立秋"), LKey("处暑"), LKey("白露"), LKey("秋分"), LKey("寒露"), LKey("霜降"), LKey("立冬"), LKey("小雪"), LKey("大雪"), LKey("冬至")]
    static let longitudes: [Double] = [285, 300, 315, 330, 345, 0, 15, 30, 45, 60, 75, 90, 105, 120, 135, 150, 165, 180, 195, 210, 225, 240, 255, 270]
    /// 求根的起点（只用来给二分划范围，±3 天）
    static let approx: [(Int, Int)] = [(1, 5), (1, 20), (2, 4), (2, 19), (3, 5), (3, 20), (4, 5), (4, 20), (5, 5), (5, 21), (6, 5), (6, 21),
                                       (7, 7), (7, 23), (8, 7), (8, 23), (9, 7), (9, 23), (10, 8), (10, 23), (11, 7), (11, 22), (12, 7), (12, 22)]

    /// 8 语界面里显示的名字（键是中文，L 翻译）
    public static func localizedName(_ i: Int) -> String { L(names[i]) }

    static func julianDay(_ date: Date) -> Double { date.timeIntervalSince1970 / 86400 + 2440587.5 }

    /// TT − UT（秒），2005～2050 多项式（Espenak & Meeus）
    static func deltaT(_ year: Int) -> Double { let t = Double(year - 2000); return 62.92 + 0.32217 * t + 0.005589 * t * t }

    /// 太阳视黄经（度）
    static func apparentLongitude(jde: Double) -> Double {
        let t = (jde - 2451545.0) / 36525
        let l0 = 280.46646 + 36000.76983 * t + 0.0003032 * t * t
        let m = (357.52911 + 35999.05029 * t - 0.0001537 * t * t) * .pi / 180
        let c = (1.914602 - 0.004817 * t - 0.000014 * t * t) * sin(m) + (0.019993 - 0.000101 * t) * sin(2 * m) + 0.000289 * sin(3 * m)
        let omega = (125.04 - 1934.136 * t) * .pi / 180
        var lon = (l0 + c - 0.00569 - 0.00478 * sin(omega)).truncatingRemainder(dividingBy: 360)
        if lon < 0 { lon += 360 }
        return lon
    }

    static func angleDiff(_ a: Double, _ b: Double) -> Double {
        var d = (a - b + 180).truncatingRemainder(dividingBy: 360)
        if d < 0 { d += 360 }
        return d - 180
    }

    /// 某一年 24 个节气的时刻（UTC 绝对时刻），按节气序号排
    public static func instants(year: Int) -> [Date] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let dt = deltaT(year)
        return (0..<24).map { i in
            let guess = cal.date(from: DateComponents(year: year, month: approx[i].0, day: approx[i].1))!
            var lo = guess.addingTimeInterval(-3 * 86400), hi = guess.addingTimeInterval(3 * 86400)
            for _ in 0..<60 {
                let mid = Date(timeIntervalSince1970: (lo.timeIntervalSince1970 + hi.timeIntervalSince1970) / 2)
                let lon = apparentLongitude(jde: julianDay(mid) + dt / 86400)
                if angleDiff(lon, longitudes[i]) < 0 { lo = mid } else { hi = mid }
            }
            return Date(timeIntervalSince1970: (lo.timeIntervalSince1970 + hi.timeIntervalSince1970) / 2)
        }
    }

    /// 某一天（按 `calendar` 的时区）有没有节气：返回节气序号
    public static func term(on day: Date, calendar: Calendar) -> Int? {
        let y = calendar.component(.year, from: day)
        for yy in [y - 1, y, y + 1] where yy >= 1900 {
            for (i, t) in instants(year: yy).enumerated() where calendar.isDate(t, inSameDayAs: day) { return i }
        }
        return nil
    }
}

// MARK: 时间进度

public enum TimeProgress {
    public enum Kind: String, CaseIterable, Sendable { case year, month, week, life }

    static func fraction(_ interval: DateInterval, at now: Date) -> Double {
        guard interval.duration > 0 else { return 0 }
        return min(1, max(0, now.timeIntervalSince(interval.start) / interval.duration))
    }

    /// 周从周一起算（和国内日历一致）
    public static func calendar(_ tz: TimeZone = .current) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = tz; c.firstWeekday = 2; c.minimumDaysInFirstWeek = 4
        return c
    }

    public static func year(_ now: Date, _ cal: Calendar) -> Double { cal.dateInterval(of: .year, for: now).map { fraction($0, at: now) } ?? 0 }
    public static func month(_ now: Date, _ cal: Calendar) -> Double { cal.dateInterval(of: .month, for: now).map { fraction($0, at: now) } ?? 0 }
    public static func week(_ now: Date, _ cal: Calendar) -> Double { cal.dateInterval(of: .weekOfYear, for: now).map { fraction($0, at: now) } ?? 0 }
    /// 人生进度：从出生那年 1 月 1 日起，按 80 年算（只用一个出生年，不问月日）
    public static let lifeSpanYears = 80
    public static func life(birthYear: Int, now: Date, _ cal: Calendar) -> Double {
        guard let start = cal.date(from: DateComponents(year: birthYear, month: 1, day: 1)), let end = cal.date(byAdding: .year, value: lifeSpanYears, to: start) else { return 0 }
        return fraction(DateInterval(start: start, end: end), at: now)
    }

    /// 取整数百分比：向下取整，没走完之前不显示 100
    public static func percent(_ f: Double) -> Int { min(100, Int((f * 100).rounded(.down))) }

    public static func value(_ kind: Kind, now: Date, birthYear: Int?, _ cal: Calendar) -> Double? {
        switch kind {
        case .year: year(now, cal)
        case .month: month(now, cal)
        case .week: week(now, cal)
        case .life: birthYear.map { life(birthYear: $0, now: now, cal) }
        }
    }

    /// 长写法（面板、菜单、「今天」一行）
    public static func text(_ kind: Kind, percent p: Int) -> String {
        switch kind {
        case .year: L("今年已过 %lld%%", p)
        case .month: L("本月已过 %lld%%", p)
        case .week: L("本周已过 %lld%%", p)
        case .life: L("人生已过 %lld%%", p)
        }
    }
    /// 短写法（菜单栏旁）
    public static func barText(_ kind: Kind, percent p: Int) -> String {
        switch kind {
        case .year: L("今年 %lld%%", p)
        case .month: L("本月 %lld%%", p)
        case .week: L("本周 %lld%%", p)
        case .life: L("人生 %lld%%", p)
        }
    }
    public static func title(_ kind: Kind) -> String {
        switch kind {
        case .year: L("年进度")
        case .month: L("月进度")
        case .week: L("周进度")
        case .life: L("人生进度")
        }
    }
}

// MARK: 今天的日子

public enum DayNames {
    /// 今天的节日（节假日数据里有的）和节气，没有就是空
    public static func names(on now: Date, tz: TimeZone, language: String) -> [String] {
        let ctx = ToolContext(now: now, timeZone: tz, language: language)
        let cal = ctx.calendar
        var out: [String] = []
        let skip: Set<String> = ["618", "双十一"]            // 购物节不当作「今天的日子」
        let year = cal.component(.year, from: now)
        for f in Festivals.all where !skip.contains(f.key) {
            if let d = Festivals.date(of: f, year: year, ctx: ctx), cal.isDate(d, inSameDayAs: now) { out.append(Festivals.name(f, ctx)) }
        }
        if let i = SolarTerms.term(on: now, calendar: cal) { out.append(SolarTerms.localizedName(i)) }
        return out
    }

    public static func text(_ names: [String]) -> String? {
        guard !names.isEmpty else { return nil }
        return L("今天是%@", names.joined(separator: "、"))
    }
    public static func barText(_ names: [String]) -> String? { names.first }
}

// MARK: 世界时钟

public enum WorldClock {
    public static let maxCities = 2

    /// 一座城市当下的钟点文字：「纽约 03:45」；认不出的时区返回 nil
    public static func entry(zoneID: String, now: Date, language: String) -> (name: String, time: String)? {
        guard let tz = TimeZone(identifier: zoneID) else { return nil }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = tz
        let time = String(format: "%02d:%02d", cal.component(.hour, from: now), cal.component(.minute, from: now))
        let city = TimeZoneCities.canonical[zoneID]
        let name = city.map { language.hasPrefix("zh") ? $0.zh : $0.en } ?? zoneID.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? zoneID
        return (name, time)
    }

    public static func text(zoneIDs: [String], now: Date, language: String) -> String? {
        let parts = zoneIDs.prefix(maxCities).compactMap { entry(zoneID: $0, now: now, language: language).map { "\($0.name) \($0.time)" } }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// 菜单栏旁只放第一座城市
    public static func barText(zoneIDs: [String], now: Date, language: String) -> String? {
        zoneIDs.first.flatMap { entry(zoneID: $0, now: now, language: language) }.map { "\($0.name) \($0.time)" }
    }

    /// 设置里可选的城市：按时区去重，取各时区的主名
    public static var choices: [(id: String, zh: String, en: String)] {
        var seen = Set<String>(), out: [(String, String, String)] = []
        for c in TimeZoneCities.cities where !seen.contains(c.id) {
            seen.insert(c.id); out.append((c.id, TimeZoneCities.canonical[c.id]?.zh ?? c.zh, TimeZoneCities.canonical[c.id]?.en ?? c.en))
        }
        return out
    }
}
