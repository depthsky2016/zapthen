import Foundation

// 0.37.0（卡 37）：倒数日。用户自己加的日子（名字 + 日期 + 是否每年重复）+ 四个内置预置项（下一个法定假日、春节、年底、本周五，用户可删）。
// 和现有日期工具的关系：日期工具（面板里打「到元旦几天」）是一次性问答，不记任何东西；倒数日是常驻的——记住日子、「今天」一行一瞥就看到、到那天当天出一条安静通知。
// 节假日和春节取自 0.36 迁好的节假日数据与农历规则（`HolidayTable` / `Festivals`），不另存一份。列表只存本机（`UserListStore`），不进同步。

public enum CountdownPreset: String, Codable, CaseIterable, Sendable {
    case nextHoliday, springFestival, yearEnd, thisFriday
}

public struct CountdownItem: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    /// 自己加的日子的名字（预置项为空，显示名按语言现取）。只在本机显示，不进遥测和日志
    public var name: String
    /// yyyy-MM-dd；预置项为空
    public var date: String
    public var yearly: Bool
    public var preset: CountdownPreset?

    public init(id: String = UUID().uuidString, name: String, date: String, yearly: Bool, preset: CountdownPreset? = nil) {
        self.id = id; self.name = name; self.date = date; self.yearly = yearly; self.preset = preset
    }
    public static func preset(_ p: CountdownPreset) -> CountdownItem { CountdownItem(id: "preset-\(p.rawValue)", name: "", date: "", yearly: false, preset: p) }
}

/// 算好的一项：显示名、目标日、还有几天（今天 = 0，已过 < 0）
public struct CountdownResult: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var date: Date
    public var days: Int
    public var isPreset: Bool
}

public enum CountdownEngine {
    /// 解析 yyyy-MM-dd
    public static func parse(_ s: String, calendar: Calendar) -> (y: Int, m: Int, d: Int)? {
        let p = s.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, (1...12).contains(p[1]), (1...31).contains(p[2]) else { return nil }
        return (p[0], p[1], p[2])
    }

    public static func isLeap(_ y: Int) -> Bool { (y % 4 == 0 && y % 100 != 0) || y % 400 == 0 }

    /// 每年重复的日子在 `year` 年落在哪天：2 月 29 日在非闰年落 2 月 28 日
    public static func yearlyDate(month: Int, day: Int, year: Int, calendar: Calendar) -> Date? {
        var d = day
        if month == 2, day == 29, !isLeap(year) { d = 28 }
        return calendar.date(from: DateComponents(year: year, month: month, day: d))
    }

    public static func days(from today: Date, to target: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: today), to: calendar.startOfDay(for: target)).day ?? 0
    }

    /// 算一项。算不出（日期坏了、预置项数据缺）返回 nil
    public static func resolve(_ item: CountdownItem, now: Date, calendar: Calendar, holidays: HolidayTable, language: String) -> CountdownResult? {
        let today = calendar.startOfDay(for: now)
        let ctx = ToolContext(now: now, timeZone: calendar.timeZone, holidays: holidays, language: language)
        func result(_ name: String, _ date: Date) -> CountdownResult {
            CountdownResult(id: item.id, name: name, date: date, days: days(from: today, to: date, calendar: calendar), isPreset: item.preset != nil)
        }
        if let p = item.preset {
            switch p {
            case .springFestival:
                guard let f = Festivals.lookup("春节"), let d = Festivals.next(f, ctx: ctx) else { return nil }
                return result(Festivals.name(f, ctx), d)
            case .yearEnd:
                let y = calendar.component(.year, from: today)
                guard let d = calendar.date(from: DateComponents(year: y, month: 12, day: 31)) else { return nil }
                return result(L("年底"), d)
            case .thisFriday:
                // 本周五：今天是周五就是今天；周六、周日算下一个周五（周一到周四算这周的周五）
                let wd = calendar.component(.weekday, from: today)        // 1 = 周日 … 6 = 周五，7 = 周六
                let add = (6 - wd + 7) % 7
                guard let d = calendar.date(byAdding: .day, value: add, to: today) else { return nil }
                return result(L("本周五"), d)
            case .nextHoliday:
                return nextHoliday(today: today, calendar: calendar, ctx: ctx).map { result($0.name, $0.date) }
            }
        }
        guard let ymd = parse(item.date, calendar: calendar) else { return nil }
        if item.yearly {
            // 每年重复：从「今年和设定那年里较晚的一个」起，找第一个不早于今天的
            let start = max(ymd.y, calendar.component(.year, from: today))
            for y in [start, start + 1] {
                if let d = yearlyDate(month: ymd.m, day: ymd.d, year: y, calendar: calendar), d >= today { return result(item.name, d) }
            }
            return nil
        }
        return calendar.date(from: DateComponents(year: ymd.y, month: ymd.m, day: ymd.d)).map { result(item.name, $0) }
    }

    /// 下一个法定假日：节假日表里今天或之后开始的第一段放假（今天正在放假也算，天数 0）；表里没有就按规则找最近的法定节日
    static func nextHoliday(today: Date, calendar: Calendar, ctx: ToolContext) -> (name: String, date: Date)? {
        let y = calendar.component(.year, from: today)
        let key = Fmt.ymd(today, calendar)
        for yy in [y, y + 1] {
            for p in ctx.holidays.periods(year: yy, calendar: calendar) where p.end >= key {
                guard let start = Fmt.parseYMD(p.start, calendar) else { continue }
                return (HolidayTool.dayName(p.name, ctx), max(start, today))
            }
        }
        let legal = Festivals.all.filter { $0.official != nil }
        guard let (f, d) = legal.compactMap({ f in Festivals.next(f, ctx: ctx).map { (f, $0) } }).min(by: { $0.1 < $1.1 }) else { return nil }
        return (Festivals.name(f, ctx), d)
    }

    // MARK: 文案

    /// 「距春节 12 天」；今天「今天是春节」；已过「春节 已过 3 天」
    public static func line(_ r: CountdownResult) -> String {
        if r.days > 0 { return L("距%1$@ %2$lld 天", r.name, r.days) }
        if r.days == 0 { return L("今天是%@", r.name) }
        return L("%1$@ 已过 %2$lld 天", r.name, -r.days)
    }
}

/// 倒数日列表（只存本机）+ 预置项的初始写入
@MainActor
public final class CountdownCenter: ObservableObject {
    public static let shared = CountdownCenter(store: UserListStore<CountdownItem>(name: "countdown", version: 1))

    private let store: UserListStore<CountdownItem>
    private let defaults: UserDefaults
    public var now: () -> Date = { Date() }
    public var calendar: () -> Calendar = { .current }
    public var holidays: () -> HolidayTable = { ToolsDataService.shared.holidays }
    public var language: () -> String = { Localizer.effectiveLanguage }
    /// 列表变了之后（提醒的触发器要重算日子）
    public var onChange: () -> Void = {}
    @Published public private(set) var items: [CountdownItem] = []

    public init(store: UserListStore<CountdownItem>, defaults: UserDefaults = .standard) {
        self.store = store; self.defaults = defaults
        reload()
    }

    private static let seededKey = "countdown.presetsSeeded"

    /// 第一次读：把四个预置项写进列表（以后用户删了就不再补）
    public func reload() {
        if !defaults.bool(forKey: Self.seededKey), store.isAvailable {
            // view-guard-ok: 记下「预置项已写入过」，由 reload() 调用，不在视图 body 里
            defaults.set(true, forKey: Self.seededKey)
            store.update { list in
                for p in CountdownPreset.allCases where !list.contains(where: { $0.preset == p }) { list.append(.preset(p)) }
            }
        }
        items = store.load()
    }

    public func add(name: String, date: Date, yearly: Bool) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        let ymd = Fmt.ymd(date, calendar())
        store.update { $0.append(CountdownItem(name: String(n.prefix(40)), date: ymd, yearly: yearly)) }
        Telemetry.shared.track(.countdownAdd(source: .custom))
        reload(); onChange()
    }

    /// 加回一个被删掉的预置项
    public func addPreset(_ p: CountdownPreset) {
        store.update { if !$0.contains(where: { $0.preset == p }) { $0.append(.preset(p)) } }
        Telemetry.shared.track(.countdownAdd(source: .preset))
        reload(); onChange()
    }

    public func remove(id: String) {
        store.update { $0.removeAll { $0.id == id } }
        reload(); onChange()
    }

    public var missingPresets: [CountdownPreset] { CountdownPreset.allCases.filter { p in !items.contains { $0.preset == p } } }

    /// 算好的全部项，按还有几天从近到远排（已过的排最后）
    public func results(at t: Date? = nil) -> [CountdownResult] {
        let t = t ?? now()
        let r = items.compactMap { CountdownEngine.resolve($0, now: t, calendar: calendar(), holidays: holidays(), language: language()) }
        return r.filter { $0.days >= 0 }.sorted { $0.days < $1.days } + r.filter { $0.days < 0 }.sorted { $0.days > $1.days }
    }

    /// 最近的一个（今天或之后）
    public func nearest(at t: Date? = nil) -> CountdownResult? { results(at: t).first { $0.days >= 0 } }

    /// 今天到日子的（给当天的安静通知）
    public func today(at t: Date? = nil) -> [CountdownResult] { results(at: t).filter { $0.days == 0 } }

    /// 触发器要盯的日子：各项的下一个目标日（只含日期）
    public func upcomingDays(at t: Date? = nil) -> [Date] { results(at: t).filter { $0.days >= 0 }.map(\.date) }

    /// 「今天」一行里的一段
    public func readout(at t: Date? = nil) -> Readout? {
        let t = t ?? now()
        guard let n = nearest(at: t) else { return nil }
        return Readout(id: "countdown", title: L("倒数日"), value: CountdownEngine.line(n), updatedAt: t, source: .countdown, today: .countdown)
    }
}
