import Foundation
import SQLite3

// 2026-12-02「装上以来」卡第 5 条：按月累计表，替明年的年度图先把数存下来。
// 有些记录只留很短（面板打开 14 天、剪贴明细按保留期默认 30 天、健康 90 天），不存就没了。
//
// - 只存数字：月份（yyyy-MM）× 指标名 × 次数。指标名是固定的几个，加上「step:<动作 ID>」；不存任何内容、来源 App、网址、标题。不上传。
// - 增量迁移：只 `CREATE TABLE IF NOT EXISTS` 两张新表，不改老表；建表失败（例如同名表结构不对）不影响 Store 打开和原有功能。
// - 重复执行不重复计数：
//   - 不淘汰的表（selections、bar_log）每次按月重算，用 MAX 写回（只增不减，重复跑结果一样）；
//   - 会淘汰的表（clips、app_usage、health.json）记一个水位（自增 id / 已记到哪一天），只累加水位之后的，水位和累加在同一个事务里提交。
// - 剪贴条数沿用自增序号的口径：新存进来一条算一条，同一段反复复制只挪时间、不算新的；序号里已被淘汰、看不到时间的那部分，
//   第一次补历史时记在库里第一条记录所在的月（只能这样估，见卡的交回报告）。

public enum MonthlyTallyMetric {
    public static let steps = "step"
    public static let barShown = "bar_shown"
    public static let panelOpens = "panel_open"
    public static let clipsSaved = "clip_saved"
    public static let water = "water"
    public static let rests = "rest"
    /// 每个动作各做了多少次：`step:<ActionID.rawValue>`
    public static func step(_ action: String) -> String { "step:" + action }
}

extension Store {
    static let monthlyTallySchema = [
        "CREATE TABLE IF NOT EXISTS monthly_tally (month TEXT NOT NULL, metric TEXT NOT NULL, count INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (month, metric))",
        "CREATE TABLE IF NOT EXISTS tally_marks (name TEXT PRIMARY KEY, value TEXT NOT NULL)",
    ]

    /// Store 打开时调用；失败只记日志，返回 false，不抛给 init
    @discardableResult
    func createMonthlyTallyTables() -> Bool {
        do { for sql in Self.monthlyTallySchema { try exec(sql) }; return true }
        catch { Log.error("tally", "按月累计表建表失败 \(error)"); return false }
    }

    static func monthKey(_ d: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month], from: d)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }

    /// 把现有记录折算进按月累计表。启动时和每小时调一次；重复调用不重复计数。
    /// health：当时的健康记账（只用到每天的杯数、休息次数）；今天还没过完，不记，等明天再记。
    public func syncMonthlyTally(health: HealthFile? = nil, now: Date = Date(), calendar: Calendar = .current) throws {
        lock.lock(); defer { lock.unlock() }
        try exec("BEGIN IMMEDIATE")
        do {
            try syncMonthlyTallyLocked(health: health, now: now, calendar: calendar)
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    private func mark(_ name: String) throws -> String? {
        var v: String?
        try stepRows("SELECT value FROM tally_marks WHERE name = ?", [.text(name)]) { v = sqlite3_column_text($0, 0).map { String(cString: $0) } }
        return v
    }

    private func setMark(_ name: String, _ value: String) throws {
        try run("INSERT INTO tally_marks (name, value) VALUES (?, ?) ON CONFLICT(name) DO UPDATE SET value = excluded.value", [.text(name), .text(value)])
    }

    private func tallyMax(_ month: String, _ metric: String, _ n: Int) throws {
        try run("INSERT INTO monthly_tally (month, metric, count) VALUES (?, ?, ?) ON CONFLICT(month, metric) DO UPDATE SET count = MAX(count, excluded.count)",
                [.text(month), .text(metric), .int(Int64(n))])
    }

    private func tallyAdd(_ month: String, _ metric: String, _ n: Int) throws {
        guard n > 0 else { return }
        try run("INSERT INTO monthly_tally (month, metric, count) VALUES (?, ?, ?) ON CONFLICT(month, metric) DO UPDATE SET count = count + excluded.count",
                [.text(month), .text(metric), .int(Int64(n))])
    }

    private func syncMonthlyTallyLocked(health: HealthFile?, now: Date, calendar: Calendar) throws {
        func month(_ ts: Double) -> String { Self.monthKey(Date(timeIntervalSince1970: ts), calendar: calendar) }

        // 1. 做完的一步：不淘汰，按月重算，MAX 写回
        var steps: [String: Int] = [:], perAction: [String: [String: Int]] = [:]
        try stepRows("SELECT ts, chosen FROM selections WHERE dry = 0 AND chosen IS NOT NULL", []) { s in
            let m = month(sqlite3_column_double(s, 0))
            steps[m, default: 0] += 1
            if let c = sqlite3_column_text(s, 1) { perAction[m, default: [:]][String(cString: c), default: 0] += 1 }
        }
        for (m, n) in steps { try tallyMax(m, MonthlyTallyMetric.steps, n) }
        for (m, acts) in perAction { for (a, n) in acts { try tallyMax(m, MonthlyTallyMetric.step(a), n) } }

        // 2. 小条弹出：不淘汰，同上
        var bar: [String: Int] = [:]
        try stepRows("SELECT ts FROM bar_log WHERE dry = 0 AND event = 'shown'", []) { bar[month(sqlite3_column_double($0, 0)), default: 0] += 1 }
        for (m, n) in bar { try tallyMax(m, MonthlyTallyMetric.barShown, n) }

        // 3. 面板打开：只留 14 天，按自增 id 记水位
        let panelMark = Int64(try mark("panel_open_id") ?? "0") ?? 0
        var panel: [String: Int] = [:], panelTop = panelMark
        try stepRows("SELECT id, ts FROM app_usage WHERE kind = 'panel_open' AND id > ?", [.int(panelMark)]) { s in
            panel[month(sqlite3_column_double(s, 1)), default: 0] += 1
            panelTop = max(panelTop, sqlite3_column_int64(s, 0))
        }
        for (m, n) in panel { try tallyAdd(m, MonthlyTallyMetric.panelOpens, n) }
        if panelTop > panelMark { try setMark("panel_open_id", String(panelTop)) }

        // 4. 剪贴：自增序号口径。水位 = 已记过的最大序号
        var seq: Int64 = 0
        try stepRows("SELECT seq FROM sqlite_sequence WHERE name = 'clips'", []) { seq = sqlite3_column_int64($0, 0) }
        let clipMarkRaw = try mark("clip_seq")
        let clipMark = Int64(clipMarkRaw ?? "0") ?? 0
        if seq > clipMark {
            var clips: [String: Int] = [:], seen: Int64 = 0
            try stepRows("SELECT ts FROM clips WHERE id > ? AND id <= ?", [.int(clipMark), .int(seq)]) { s in
                clips[month(sqlite3_column_double(s, 0)), default: 0] += 1
                seen += 1
            }
            for (m, n) in clips { try tallyAdd(m, MonthlyTallyMetric.clipsSaved, n) }
            // 序号里有、表里已经淘汰掉的：第一次补历史时记在第一条记录所在的月，之后（两次同步之间就被淘汰的）记在这个月
            let gone = Int(seq - clipMark - seen)
            if gone > 0 {
                var anchor = month(now.timeIntervalSince1970)
                if clipMarkRaw == nil {
                    var firsts: [Double] = []
                    for sql in ["SELECT MIN(ts) FROM selections WHERE dry = 0", "SELECT MIN(ts) FROM bar_log WHERE dry = 0", "SELECT MIN(ts) FROM clips"] {
                        try stepRows(sql, []) { if sqlite3_column_type($0, 0) != SQLITE_NULL { firsts.append(sqlite3_column_double($0, 0)) } }
                    }
                    if let f = firsts.min() { anchor = month(f) }
                }
                try tallyAdd(anchor, MonthlyTallyMetric.clipsSaved, gone)
            }
            try setMark("clip_seq", String(seq))
        }

        // 5. 健康：只记已经过完的日子（今天之前），水位 = 已记到哪一天（yyyy-MM-dd 字符串比较即时间先后）
        if let health {
            let today: String = {
                let c = calendar.dateComponents([.year, .month, .day], from: now)
                return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
            }()
            let healthMark = try mark("health_day") ?? ""
            var top = healthMark
            for d in health.days where d.day > healthMark && d.day < today && d.day.count == 10 {
                let m = String(d.day.prefix(7))
                try tallyAdd(m, MonthlyTallyMetric.water, d.cups)
                try tallyAdd(m, MonthlyTallyMetric.rests, d.rests)
                top = max(top, d.day)
            }
            if top > healthMark { try setMark("health_day", top) }
        }
    }

    /// 读回按月累计：月份 → 指标 → 次数
    public func monthlyTally() throws -> [String: [String: Int]] {
        lock.lock(); defer { lock.unlock() }
        var out: [String: [String: Int]] = [:]
        try stepRows("SELECT month, metric, count FROM monthly_tally", []) { s in
            guard let m = sqlite3_column_text(s, 0), let k = sqlite3_column_text(s, 1) else { return }
            out[String(cString: m), default: [:]][String(cString: k)] = Int(sqlite3_column_int64(s, 2))
        }
        return out
    }
}
