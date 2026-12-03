import Foundation

// 0.53.0（卡 56 追加）共用「工作档案」：月薪 / 时薪、每月计薪天数、上班 / 下班时间、午休、币种。
// 用户只填一次，所有趣味小工具（上班赚钱、带薪如厕、赚回来换算…）通过 `ctx.workProfile.get()` 只读同一份；
// 存本机（UserDefaults），不同步、不进遥测、不上传（Telemetry 没有任何值字段，单测断言）。
// 下班 / 午休没填时，取「健康提醒」里的下班 / 午休规则（用户在那边设过的钟点），再没有就用 18:00 和 12:00–13:00。

/// 用户填的原文（空 = 用默认）
public struct PackWorkProfileInput: Equatable, Sendable {
    public var monthlySalary = ""
    public var hourlyWage = ""
    public var workdaysPerMonth = ""
    public var startTime = ""
    public var endTime = ""
    /// "yes"（扣除，默认）/ "no"
    public var lunch = ""
    public var currency = ""
    public init() {}

    public static let keys = ["monthlySalary", "hourlyWage", "workdaysPerMonth", "startTime", "endTime", "lunch", "currency"]
    public subscript(key: String) -> String {
        get {
            switch key {
            case "monthlySalary": monthlySalary
            case "hourlyWage": hourlyWage
            case "workdaysPerMonth": workdaysPerMonth
            case "startTime": startTime
            case "endTime": endTime
            case "lunch": lunch
            case "currency": currency
            default: ""
            }
        }
        set {
            switch key {
            case "monthlySalary": monthlySalary = newValue
            case "hourlyWage": hourlyWage = newValue
            case "workdaysPerMonth": workdaysPerMonth = newValue
            case "startTime": startTime = newValue
            case "endTime": endTime = newValue
            case "lunch": lunch = newValue
            case "currency": currency = newValue
            default: break
            }
        }
    }
}

/// 解析好、补齐默认值的工作档案（包拿到的就是它）
public struct PackWorkProfile: Equatable, Sendable {
    public var monthlySalary: Double
    public var hourlyWage: Double
    public var workdaysPerMonth: Double
    public var startMinute: Int
    public var endMinute: Int
    /// 午休区间（分钟）；不扣除 = nil
    public var lunch: (start: Int, end: Int)?
    public var currency: String

    public static func == (a: PackWorkProfile, b: PackWorkProfile) -> Bool {
        a.monthlySalary == b.monthlySalary && a.hourlyWage == b.hourlyWage && a.workdaysPerMonth == b.workdaysPerMonth && a.startMinute == b.startMinute
            && a.endMinute == b.endMinute && a.lunch?.start == b.lunch?.start && a.lunch?.end == b.lunch?.end && a.currency == b.currency
    }

    /// "9:30" / "09:30" / "9" / "09.30" → 分钟；不合格 nil
    public static func parseClock(_ s: String) -> Int? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard let m = t.range(of: #"^(\d{1,2})\s*(?:[:：.]\s*(\d{2}))?$"#, options: .regularExpression) else { return nil }
        let parts = t[m].split(whereSeparator: { ":：.".contains($0) }).map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard let h = parts.first ?? nil else { return nil }
        let mi = parts.count > 1 ? (parts[1] ?? 0) : 0
        guard h <= 24, mi < 60, h * 60 + mi <= 1440 else { return nil }
        return h * 60 + mi
    }

    static func number(_ s: String) -> Double {
        let v = Double(s.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)) ?? 0
        return v.isFinite ? v : 0
    }

    /// 月薪和时薪都没填 → nil（包自己出「先填一下月薪」）。offwork / lunchRule 是「健康提醒」里设了的钟点（没设 nil）
    public static func resolve(_ i: PackWorkProfileInput, offwork: Int?, lunchRule: (start: Int, end: Int)?) -> PackWorkProfile? {
        let monthly = number(i.monthlySalary), hourly = number(i.hourlyWage)
        guard monthly > 0 || hourly > 0 else { return nil }
        let days = number(i.workdaysPerMonth)
        let start = parseClock(i.startTime) ?? 540
        var end = parseClock(i.endTime) ?? offwork ?? 1080
        if end <= start { end = start + 480 }
        var lunch: (Int, Int)?
        if i.lunch != "no" {
            let l = lunchRule ?? (720, 780)
            let a = max(l.start, start), b = min(l.end, end)
            if b > a { lunch = (a, b) }
        }
        return PackWorkProfile(monthlySalary: monthly, hourlyWage: hourly, workdaysPerMonth: days > 0 ? days : 21.75, startMinute: start, endMinute: end,
                               lunch: lunch, currency: i.currency.isEmpty ? "\u{00A5}" : String(i.currency.prefix(4)))
    }

    /// 交给 JS 的形状
    var json: [String: Any] {
        ["monthlySalary": monthlySalary, "hourlyWage": hourlyWage, "workdaysPerMonth": workdaysPerMonth, "startMinute": startMinute, "endMinute": endMinute,
         "lunchStart": lunch.map { $0.start as Any } ?? NSNull(), "lunchEnd": lunch.map { $0.end as Any } ?? NSNull(), "currency": currency]
    }
}

/// 一场会议：只有开始、结束、参会人数（没有标题、人名、地点）
public struct PackMeeting: Equatable, Sendable {
    public var start: Date
    public var end: Date
    public var attendees: Int
    public init(start: Date, end: Date, attendees: Int) { self.start = start; self.end = end; self.attendees = attendees }
}
