import Foundation
import SQLite3

// 卡 12（0.13.0）：常用 App 一排。数据来源是前台切换通知，只在本机库里记 bundle ID 与时间，不进遥测、不出本机。
// 排序 = 最近 14 天被切到前台的次数 × 时间衰减（半衰期 3 天）；排除 Zapthen 自己和当前前台 App。

public struct AppUsageEvent: Equatable, Sendable {
    public enum Kind: String, Sendable { case front, panelOpen = "panel_open" }
    public var bundle: String
    public var kind: Kind
    public var at: Date
    public init(bundle: String, kind: Kind, at: Date) { self.bundle = bundle; self.kind = kind; self.at = at }
}

public enum RecentAppRanker {
    public static let window: TimeInterval = 14 * 86_400
    public static let halfLife: TimeInterval = 3 * 86_400
    /// 一排至少要有几个才显示
    public static let minimumToShow = 3
    public static let maximum = 16

    static func weight(age: TimeInterval) -> Double { pow(0.5, max(age, 0) / halfLife) }

    /// 常用 App：只算「切到前台」，窗口外的不算；exclude = Zapthen 自己 + 当前前台；isAvailable 过滤掉已经卸载的
    public static func top(events: [AppUsageEvent], now: Date, exclude: Set<String>, limit: Int = maximum,
                           isAvailable: (String) -> Bool = { _ in true }) -> [String] {
        var score: [String: Double] = [:]
        var last: [String: Date] = [:]
        for e in events where e.kind == .front && !exclude.contains(e.bundle) {
            let age = now.timeIntervalSince(e.at)
            guard age <= window, age > -60 else { continue }
            score[e.bundle, default: 0] += weight(age: age)
            if (last[e.bundle] ?? .distantPast) < e.at { last[e.bundle] = e.at }
        }
        let ordered = score.keys.sorted {
            score[$0]! != score[$1]! ? score[$0]! > score[$1]! : ((last[$0] ?? .distantPast) != (last[$1] ?? .distantPast) ? last[$0]! > last[$1]! : $0 < $1)
        }
        return Array(ordered.filter(isAvailable).prefix(limit))
    }

    /// 搜索同分时的排序加成（0...9）：从面板打开的次数权重 2 倍，加上前台次数，都带衰减
    public static func bonuses(events: [AppUsageEvent], now: Date) -> [String: Double] {
        var score: [String: Double] = [:]
        for e in events {
            let age = now.timeIntervalSince(e.at)
            guard age <= window else { continue }
            score[e.bundle, default: 0] += weight(age: age) * (e.kind == .panelOpen ? 2 : 1)
        }
        return score.mapValues { min($0, 9) }
    }
}

extension Store {
    func createAppUsageTable() throws {
        try exec("""
        CREATE TABLE IF NOT EXISTS app_usage (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            ts REAL NOT NULL,
            bundle TEXT NOT NULL,
            kind TEXT NOT NULL
        )
        """)
        try exec("CREATE INDEX IF NOT EXISTS idx_app_usage_ts ON app_usage(ts)")
    }

    /// 记一次（切到前台 / 从面板打开）。顺手清掉 14 天前的。
    public func logAppUsage(bundle: String, kind: AppUsageEvent.Kind, at date: Date = Date()) throws {
        lock.lock(); defer { lock.unlock() }
        try run("INSERT INTO app_usage (ts, bundle, kind) VALUES (?, ?, ?)", [.real(date.timeIntervalSince1970), .text(bundle), .text(kind.rawValue)])
        try run("DELETE FROM app_usage WHERE ts < ?", [.real(date.timeIntervalSince1970 - RecentAppRanker.window)])
    }

    public func appUsage(since: Date) throws -> [AppUsageEvent] {
        lock.lock(); defer { lock.unlock() }
        var out: [AppUsageEvent] = []
        try stepRows("SELECT bundle, kind, ts FROM app_usage WHERE ts >= ? ORDER BY ts", [.real(since.timeIntervalSince1970)]) { s in
            let kind = sqlite3_column_text(s, 1).map { String(cString: $0) } ?? ""
            out.append(AppUsageEvent(bundle: sqlite3_column_text(s, 0).map { String(cString: $0) } ?? "",
                                     kind: AppUsageEvent.Kind(rawValue: kind) ?? .front,
                                     at: Date(timeIntervalSince1970: sqlite3_column_double(s, 2))))
        }
        return out
    }

    public func appUsageCount() throws -> Int {
        lock.lock(); defer { lock.unlock() }
        return Int(try scalarInt("SELECT COUNT(*) FROM app_usage"))
    }
}
