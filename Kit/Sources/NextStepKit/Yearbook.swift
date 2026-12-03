import Foundation
import SQLite3

// 2026-12-02「装上以来」数据层（卡 `docs/tasks/2026-12-02-卡-装上以来-实装.md`）。
// 前一版按年截断（「这一年」），Zapthen 10-19 才有第一版、今年只有六周记录，改成不按年：起点是库里第一条记录，终点是现在。
// 规则见 `_playbook/养成系设计.md` 第二、三节：只增不减、不设连续、只说事实。
//
// 分两层：
// - `Store.yearbookSources()` 只读时间戳、动作 ID 和计数，**SQL 里不出现 text / app / url / title 任何一列**；
// - `Yearbook.build(...)` 纯函数，输入里本来就没有内容，输出也就只有数字和动作 ID。
//
// 各表的记录在不在（0.70.x）：
// - selections：不淘汰，从库建立那天起全在 →「做完的一步」、按月、最忙的一天、最晚的一次、常用动作都从这里算；
// - bar_log：不淘汰 → 小条弹出次数；
// - clips：按用户设的保留期淘汰（默认 30 天），同文去重只挪时间 → 行数不能当累计。改用自增序号（sqlite_sequence）
//   = 库建立以来新存进来的条数（清空历史也不回退，同一段反复复制只算一次）；
// - app_usage：只留 14 天，health.json 只留 90 天 → 不进这一页，按月累计表（MonthlyTally.swift）从这一版起替明年存着。

/// 一次做完的一步：时间 + 动作 ID（不带选中的文字）
public struct YearbookStep: Equatable, Sendable {
    public var at: Date
    public var action: String
    public init(at: Date, action: String) { self.at = at; self.action = action }
}

/// 健康记账的一天（只有数字）
public struct YearbookHealthDay: Equatable, Sendable {
    public var day: Date
    public var cups: Int
    public var rests: Int
    public init(day: Date, cups: Int, rests: Int) { self.day = day; self.cups = cups; self.rests = rests }
}

/// 数据层的输入：全部是时间戳、动作 ID 和计数
public struct YearbookSources: Equatable, Sendable {
    /// 选中后做了选择的那些（dry 探针不算）
    public var steps: [YearbookStep] = []
    /// 小条弹出（dry 不算）
    public var barShown: [Date] = []
    /// 剪贴板表里现存行的时间（被保留期淘汰过，只能当下限）
    public var clipTimes: [Date] = []
    /// 剪贴板表的自增序号：库建立以来新存进来的条数
    public var clipSequence: Int = 0
    /// 面板打开（app_usage，只留 14 天）
    public var panelOpens: [Date] = []
    /// 健康记账（只留 90 天）
    public var health: [YearbookHealthDay] = []
    /// 库里最早一条记录的时间（选中 / 小条 / 剪贴板取最早），代表「从这天起有记录」
    public var storeStart: Date?

    public init(steps: [YearbookStep] = [], barShown: [Date] = [], clipTimes: [Date] = [], clipSequence: Int = 0,
                panelOpens: [Date] = [], health: [YearbookHealthDay] = [], storeStart: Date? = nil) {
        self.steps = steps; self.barShown = barShown; self.clipTimes = clipTimes; self.clipSequence = clipSequence
        self.panelOpens = panelOpens; self.health = health; self.storeStart = storeStart
    }
}

/// 「装上以来」：从第一条记录到现在的累计。类型名沿用 Yearbook，明年的年度图也从这里（加按月累计表）出。
public struct Yearbook: Equatable, Codable, Sendable {
    public enum Metric: String, Codable, Sendable, CaseIterable {
        /// 选中后一步做完
        case steps
        /// 存进剪贴板历史的条数（新存的，去重后）
        case clipsSaved
        /// 小条弹出
        case barShown
        /// 打开面板（只有最近 14 天，不进大数）
        case panelOpens
    }

    public struct Tally: Equatable, Codable, Sendable {
        public var metric: Metric
        public var count: Int
        /// 这个数从哪天开始有记录
        public var since: Date?
        /// true = 只是下限（记录被淘汰过 / 保留期很短）
        public var partial: Bool
    }

    public struct ActionTally: Equatable, Codable, Sendable {
        /// 动作 ID（`ActionID.rawValue`）；显示名由界面层用 `ActionCatalog.title(_:)` 取，内置动作和用户自己起的名字都只是动作名
        public var action: String
        public var count: Int
    }

    public struct DayFact: Equatable, Codable, Sendable {
        public var day: Date
        public var count: Int
    }

    public struct MonthFact: Equatable, Codable, Sendable {
        public var year: Int
        public var month: Int
        /// 这个月做完的步数（有记录但没用 = 0）
        public var count: Int
    }

    public struct HealthFact: Equatable, Codable, Sendable {
        public var cups: Int
        public var rests: Int
        public var since: Date
    }

    /// 最多三个大数，固定顺序（做完的步 → 剪贴 → 小条），为 0 的不出
    public var headline: [Tally]
    /// 全部数（含不进大数的）
    public var tallies: [Tally]
    /// 最常用的三个动作
    public var topActions: [ActionTally]
    /// 第一条记录所在的月到这个月，每月一项；跨不到两个自然月（只有一个月的记录）时为空，界面不画柱子
    public var months: [MonthFact]
    public var busiestDay: DayFact?
    /// 最晚的一次（凌晨 5 点前算前一天的深夜）
    public var latestStep: Date?
    /// 用过的天数（不是连续天）
    public var activeDays: Int
    /// 最近 90 天的健康提醒（不进大数）
    public var recentHealth: HealthFact?
    /// 最早有记录的那天；nil = 没有任何记录
    public var recordsStart: Date?

    public var isEmpty: Bool { headline.isEmpty && topActions.isEmpty }

    public func count(_ m: Metric) -> Int { tallies.first { $0.metric == m }?.count ?? 0 }

    /// 凌晨几点前算「前一天的深夜」
    public static let lateNightCutoffHour = 5
    /// 选中后一步做完不到这么多次，不显示这一页的入口
    public static let entryThreshold = 20
    /// 柱子最多画最近几个月
    public static let maxMonths = 12

    /// 入口出不出：只看「选中后一步做完」的次数
    public static func entryVisible(steps: Int) -> Bool { steps >= entryThreshold }

    public static func build(sources s: YearbookSources, now: Date, calendar: Calendar) -> Yearbook {
        func upToNow(_ d: Date) -> Bool { d <= now }
        let steps = s.steps.filter { upToNow($0.at) }
        let bar = s.barShown.filter(upToNow)
        let clipRows = s.clipTimes.filter(upToNow)
        let panel = s.panelOpens.filter(upToNow)

        let recordsStart = [steps.map(\.at).min(), bar.min(), clipRows.min(), s.storeStart.flatMap { upToNow($0) ? $0 : nil }]
            .compactMap { $0 }.min()

        // 剪贴：自增序号 = 库建立以来新存进来的条数，装上以来正好用它；序号读不到（老库没有 sqlite_sequence 行）时退回现存行数当下限
        let clipExact = s.clipSequence >= clipRows.count && s.clipSequence > 0
        let clipCount = clipExact ? s.clipSequence : clipRows.count
        let clipSince: Date? = clipExact ? (s.storeStart ?? clipRows.min()) : clipRows.min()

        var tallies: [Tally] = []
        if !steps.isEmpty { tallies.append(Tally(metric: .steps, count: steps.count, since: steps.map(\.at).min(), partial: false)) }
        if clipCount > 0 { tallies.append(Tally(metric: .clipsSaved, count: clipCount, since: clipSince, partial: !clipExact)) }
        if !bar.isEmpty { tallies.append(Tally(metric: .barShown, count: bar.count, since: bar.min(), partial: false)) }
        if !panel.isEmpty { tallies.append(Tally(metric: .panelOpens, count: panel.count, since: panel.min(), partial: true)) }
        let headline = Array(tallies.filter { $0.metric != .panelOpens }.prefix(3))

        // 常用动作：次数多的在前，同数按 ID 排，保证稳定
        var byAction: [String: Int] = [:]
        for st in steps { byAction[st.action, default: 0] += 1 }
        let topActions = byAction.map { ActionTally(action: $0.key, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.action < $1.action }
            .prefix(3)

        // 按月：第一条记录所在的月到这个月，不按年截断；只有一个月的记录不画
        var months: [MonthFact] = []
        if let start = recordsStart {
            var byMonth: [Int: Int] = [:]
            for st in steps {
                let c = calendar.dateComponents([.year, .month], from: st.at)
                byMonth[(c.year ?? 0) * 12 + (c.month ?? 1) - 1, default: 0] += 1
            }
            let a = calendar.dateComponents([.year, .month], from: start), b = calendar.dateComponents([.year, .month], from: now)
            let first = (a.year ?? 0) * 12 + (a.month ?? 1) - 1, last = (b.year ?? 0) * 12 + (b.month ?? 1) - 1
            if last > first {
                for k in max(first, last - maxMonths + 1)...last {
                    months.append(MonthFact(year: k / 12, month: k % 12 + 1, count: byMonth[k] ?? 0))
                }
            }
        }

        var byDay: [Date: Int] = [:]
        for st in steps { byDay[calendar.startOfDay(for: st.at), default: 0] += 1 }
        let busiest = byDay.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }   // 同数取更早那天
            .map { DayFact(day: $0.key, count: $0.value) }

        // 最晚的一次：把凌晨 0～5 点挪到 24～29 点再比
        func lateKey(_ d: Date) -> Int {
            let c = calendar.dateComponents([.hour, .minute, .second], from: d)
            var h = c.hour ?? 0
            if h < lateNightCutoffHour { h += 24 }
            return h * 3600 + (c.minute ?? 0) * 60 + (c.second ?? 0)
        }
        let latest = steps.max { lateKey($0.at) != lateKey($1.at) ? lateKey($0.at) < lateKey($1.at) : $0.at > $1.at }?.at

        // 健康：今天往前 90 天
        let healthFrom = calendar.date(byAdding: .day, value: -89, to: calendar.startOfDay(for: now)) ?? now
        let recentHealthDays = s.health.filter { $0.day >= healthFrom && $0.day <= now }
        let cups = recentHealthDays.reduce(0) { $0 + $1.cups }, rests = recentHealthDays.reduce(0) { $0 + $1.rests }
        let health: HealthFact? = (cups + rests) > 0 ? HealthFact(cups: cups, rests: rests, since: recentHealthDays.map(\.day).min() ?? healthFrom) : nil

        return Yearbook(headline: headline, tallies: tallies, topActions: Array(topActions), months: months,
                        busiestDay: busiest, latestStep: latest, activeDays: byDay.count, recentHealth: health, recordsStart: recordsStart)
    }
}

extension Store {
    /// 只读地取「装上以来」要的时间戳、动作 ID 和计数。不读任何内容列。
    public func yearbookSources(health: HealthFile? = nil, calendar: Calendar = .current) throws -> YearbookSources {
        lock.lock(); defer { lock.unlock() }
        var s = YearbookSources()
        try stepRows("SELECT ts, chosen FROM selections WHERE dry = 0 AND chosen IS NOT NULL ORDER BY ts", []) { st in
            s.steps.append(YearbookStep(at: Date(timeIntervalSince1970: sqlite3_column_double(st, 0)),
                                        action: sqlite3_column_text(st, 1).map { String(cString: $0) } ?? ""))
        }
        try stepRows("SELECT ts FROM bar_log WHERE dry = 0 AND event = 'shown'", []) { s.barShown.append(Date(timeIntervalSince1970: sqlite3_column_double($0, 0))) }
        try stepRows("SELECT ts FROM clips", []) { s.clipTimes.append(Date(timeIntervalSince1970: sqlite3_column_double($0, 0))) }
        try stepRows("SELECT seq FROM sqlite_sequence WHERE name = 'clips'", []) { s.clipSequence = Int(sqlite3_column_int64($0, 0)) }
        try stepRows("SELECT ts FROM app_usage WHERE kind = 'panel_open'", []) { s.panelOpens.append(Date(timeIntervalSince1970: sqlite3_column_double($0, 0))) }
        var firsts: [Double] = []
        for sql in ["SELECT MIN(ts) FROM selections WHERE dry = 0", "SELECT MIN(ts) FROM bar_log WHERE dry = 0", "SELECT MIN(ts) FROM clips"] {
            try stepRows(sql, []) { if sqlite3_column_type($0, 0) != SQLITE_NULL { firsts.append(sqlite3_column_double($0, 0)) } }
        }
        s.storeStart = firsts.min().map { Date(timeIntervalSince1970: $0) }
        if let health { s.health = Self.healthDays(health, calendar: calendar) }
        return s
    }

    /// 入口门槛只要一个数：选中后一步做完多少次（便宜，设置窗口打开时现查）
    public func completedStepCount() -> Int {
        lock.lock(); defer { lock.unlock() }
        return Int((try? scalarInt("SELECT COUNT(*) FROM selections WHERE dry = 0 AND chosen IS NOT NULL")) ?? 0)
    }

    static func healthDays(_ health: HealthFile, calendar: Calendar) -> [YearbookHealthDay] {
        let f = DateFormatter()
        f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return health.days.compactMap { d in f.date(from: d.day).map { YearbookHealthDay(day: $0, cups: d.cups, rests: d.rests) } }
    }
}
