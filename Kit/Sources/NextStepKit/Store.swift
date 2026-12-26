import Foundation
import SQLite3
import ItemsCore

public struct TodayStats: Equatable, Sendable {
    /// 今天经过面板的选中条数（不含 dry 探针）
    public var count: Int
    /// 其中已经做出选择的条数
    public var chosen: Int
    /// 排第一就是所选的条数
    public var hits: Int

    public init(count: Int, chosen: Int, hits: Int) { self.count = count; self.chosen = chosen; self.hits = hits }

    /// 命中率 = 排第一就是所选 / 已做出选择；没有样本时为 nil
    public var hitRate: Double? { chosen > 0 ? Double(hits) / Double(chosen) : nil }
}

public struct BarAppSummary: Equatable, Sendable {
    public var app: String
    public var shown: Int
    public var misses: Int
    public var avgLatencyMs: Double?
    /// 弹出率 = 弹出 /（弹出 + 漏弹）。漏弹只在用户手动补按快捷键时才记，所以这是上界估计。
    public var popRate: Double? { shown + misses > 0 ? Double(shown) / Double(shown + misses) : nil }
}

public enum StoreError: Error { case open(String), sql(String) }

/// 本地 SQLite：每次选中一行。单进程使用，内部加锁。
public final class Store: @unchecked Sendable {
    var db: OpaquePointer?
    /// 递归锁：积累层（ItemsDB）借用同一条连接和同一把锁，Store 的方法持锁时可以直接调它
    let lock = NSRecursiveLock()
    public let path: String
    /// 卡 14：条目表（积累层）。与旧表共用这条连接
    public private(set) var items: ItemsDB!
    /// 哪些来源 App 的内容不进条目（「不弹小条的 App」）。单测里换成固定集合
    public var excludedApps: () -> Set<String> = { Set(BarSettings().excluded) }
    /// 0.59.0：剪贴板历史保留多久（1 天 / 7 天 / 30 天 / 永久）。默认每次淘汰时现读用户设置，
    /// 改设置立刻生效；单测里换成固定档位。
    public var clipRetention: () -> ClipRetention = { BarSettings().clipRetention }
    /// 卡 15：剪贴板图片总量上限（默认 1 GB；单测里改小）
    public var clipImageBudget = ClipImagePolicy.totalLimit

    public static var defaultPath: String {
        AppIdentity.supportDirectory().appendingPathComponent(AppIdentity.databaseFileName).path
    }

    public init(path: String) throws {
        self.path = path
        if sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) != SQLITE_OK {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            throw StoreError.open(msg)
        }
        sqlite3_busy_timeout(db, 3000)
        try exec("PRAGMA journal_mode=WAL")
        try exec("""
        CREATE TABLE IF NOT EXISTS selections (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            ts REAL NOT NULL,
            text TEXT NOT NULL,
            app TEXT,
            url TEXT,
            source TEXT NOT NULL DEFAULT 'popclip',
            dry INTEGER NOT NULL DEFAULT 0,
            kinds TEXT NOT NULL DEFAULT '',
            ranking TEXT NOT NULL DEFAULT '[]',
            chosen TEXT,
            chosen_rank INTEGER
        )
        """)
        try exec("CREATE INDEX IF NOT EXISTS idx_sel_ts ON selections(ts)")
        try exec("""
        CREATE TABLE IF NOT EXISTS archives (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            selection_id INTEGER NOT NULL,
            ts REAL NOT NULL,
            kind TEXT NOT NULL,
            transcript TEXT NOT NULL
        )
        """)
        // 小条事件：shown = 小条弹出（含鼠标抬起到出现的毫秒数），miss = 没弹、3 秒内用户按了快捷键
        try exec("""
        CREATE TABLE IF NOT EXISTS bar_log (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            ts REAL NOT NULL,
            event TEXT NOT NULL,
            app TEXT,
            reason TEXT,
            latency_ms INTEGER,
            dry INTEGER NOT NULL DEFAULT 0
        )
        """)
        try exec("CREATE INDEX IF NOT EXISTS idx_bar_ts ON bar_log(ts)")
        try createClipTables()
        try createAppUsageTable()
        try createSyncTables()
        for sql in ItemsDB.schema { try exec(sql) }
        try createClipTagTable()
        // 2026-12-02 装上以来：按月累计表（只存数字）。增量建表，失败不挡打开
        createMonthlyTallyTables()
        items = ItemsDB(sharing: db, lock: lock, baseDirectory: URL(fileURLWithPath: path).deletingLastPathComponent())
    }

    deinit { sqlite3_close(db) }

    // MARK: 写

    @discardableResult
    public func insert(request: SelectRequest, profile: ContentProfile, ranking: [ActionID], at date: Date = Date()) throws -> Int64 {
        lock.lock(); defer { lock.unlock() }
        let kinds = ContentKind.allCases.filter { profile.kinds.contains($0) }.map(\.rawValue).joined(separator: ",")
        let rankingJSON = String(data: try JSONEncoder().encode(ranking.map(\.rawValue)), encoding: .utf8) ?? "[]"
        try run("""
        INSERT INTO selections (ts, text, app, url, source, dry, kinds, ranking)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        """, [.real(date.timeIntervalSince1970), .text(request.text), .optText(request.app), .optText(request.url),
              .text(request.source), .int(request.dry ? 1 : 0), .text(kinds), .text(rankingJSON)])
        return sqlite3_last_insert_rowid(db)
    }

    /// 用户做出选择：记下选的动作和它在列表里排第几（从 1 开始）
    public func markChosen(id: Int64, action: ActionID, rank: Int) throws {
        lock.lock(); defer { lock.unlock() }
        try run("UPDATE selections SET chosen = ?, chosen_rank = ? WHERE id = ?",
                [.text(action.rawValue), .int(Int64(rank)), .int(id)])
        recordSelectionItemLocked(id: id, action: action, rank: rank)
    }

    /// 「问一下 / 翻译」的对话存档
    @discardableResult
    public func archive(selectionID: Int64, kind: String, transcript: String, at date: Date = Date()) throws -> Int64 {
        lock.lock(); defer { lock.unlock() }
        try run("INSERT INTO archives (selection_id, ts, kind, transcript) VALUES (?, ?, ?, ?)",
                [.int(selectionID), .real(date.timeIntervalSince1970), .text(kind), .text(transcript)])
        return sqlite3_last_insert_rowid(db)
    }

    /// 小条事件。event 取 "shown" / "miss"。
    public func logBar(event: String, app: String?, reason: String? = nil, latencyMs: Int? = nil, dry: Bool = false, at date: Date = Date()) throws {
        lock.lock(); defer { lock.unlock() }
        try run("INSERT INTO bar_log (ts, event, app, reason, latency_ms, dry) VALUES (?, ?, ?, ?, ?, ?)",
                [.real(date.timeIntervalSince1970), .text(event), .optText(app), .optText(reason),
                 latencyMs.map { .int(Int64($0)) } ?? .optText(nil), .int(dry ? 1 : 0)])
    }

    // MARK: 读

    /// 按来源 App 汇总小条：弹出次数、漏弹次数、平均出现延迟。dry 探针不算。
    public func barSummary() throws -> [BarAppSummary] {
        lock.lock(); defer { lock.unlock() }
        var out: [BarAppSummary] = []
        try stepRows("""
        SELECT COALESCE(app, '(未知)'),
               SUM(CASE WHEN event = 'shown' THEN 1 ELSE 0 END),
               SUM(CASE WHEN event = 'miss' THEN 1 ELSE 0 END),
               AVG(CASE WHEN event = 'shown' THEN latency_ms END)
        FROM bar_log WHERE dry = 0 GROUP BY COALESCE(app, '(未知)') ORDER BY 3 DESC, 2 DESC
        """, []) { s in
            out.append(BarAppSummary(app: String(cString: sqlite3_column_text(s, 0)),
                                     shown: Int(sqlite3_column_int64(s, 1)), misses: Int(sqlite3_column_int64(s, 2)),
                                     avgLatencyMs: sqlite3_column_type(s, 3) == SQLITE_NULL ? nil : sqlite3_column_double(s, 3)))
        }
        return out
    }

    public func record(id: Int64) throws -> SelectionRecord? {
        lock.lock(); defer { lock.unlock() }
        return try query("SELECT id, ts, text, app, url, source, dry, kinds, ranking, chosen, chosen_rank FROM selections WHERE id = ?",
                         [.int(id)]).first
    }

    public func archiveCount() throws -> Int {
        lock.lock(); defer { lock.unlock() }
        return Int(try scalarInt("SELECT COUNT(*) FROM archives"))
    }

    /// 今天的条数和命中率。dry=1 的探针行不算。
    public func todayStats(now: Date = Date(), calendar: Calendar = .current) throws -> TodayStats {
        lock.lock(); defer { lock.unlock() }
        let start = calendar.startOfDay(for: now).timeIntervalSince1970
        let end = start + 86_400
        let count = try scalarInt("SELECT COUNT(*) FROM selections WHERE dry = 0 AND ts >= \(start) AND ts < \(end)")
        let chosen = try scalarInt("SELECT COUNT(*) FROM selections WHERE dry = 0 AND chosen IS NOT NULL AND ts >= \(start) AND ts < \(end)")
        let hits = try scalarInt("SELECT COUNT(*) FROM selections WHERE dry = 0 AND chosen_rank = 1 AND ts >= \(start) AND ts < \(end)")
        return TodayStats(count: Int(count), chosen: Int(chosen), hits: Int(hits))
    }

    /// 给排序用的历史：同来源 App × 同主类型 / 只看主类型。dry 行不算。
    public func history(app: String?, primary: ContentKind) throws -> HistoryStats {
        lock.lock(); defer { lock.unlock() }
        func counts(_ whereApp: Bool) throws -> [ActionID: Int] {
            var sql = "SELECT chosen, COUNT(*), kinds FROM selections WHERE dry = 0 AND chosen IS NOT NULL"
            var binds: [Bind] = []
            if whereApp {
                if let app { sql += " AND app = ?"; binds.append(.text(app)) } else { sql += " AND app IS NULL" }
            }
            sql += " GROUP BY chosen, kinds"
            var out: [ActionID: Int] = [:]
            try stepRows(sql, binds) { stmt in
                guard let c = sqlite3_column_text(stmt, 0) else { return }
                let action = ActionID(rawValue: String(cString: c))
                let n = Int(sqlite3_column_int64(stmt, 1))
                let kindsStr = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
                let kinds = Set(kindsStr.split(separator: ",").compactMap { ContentKind(rawValue: String($0)) })
                if ContentProfile(kinds: kinds).primary == primary { out[action, default: 0] += n }
            }
            return out
        }
        return HistoryStats(contextual: try counts(true), global: try counts(false))
    }

    // MARK: SQLite 小工具

    enum Bind {
        case int(Int64), real(Double), text(String), optText(String?)
    }

    func exec(_ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &err) != SQLITE_OK {
            let msg = err.map { String(cString: $0) } ?? "exec failed"
            sqlite3_free(err)
            throw StoreError.sql(msg)
        }
    }

    func prepare(_ sql: String, _ binds: [Bind]) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw StoreError.sql(String(cString: sqlite3_errmsg(db)))
        }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, b) in binds.enumerated() {
            let idx = Int32(i + 1)
            switch b {
            case .int(let v): sqlite3_bind_int64(stmt, idx, v)
            case .real(let v): sqlite3_bind_double(stmt, idx, v)
            case .text(let v): sqlite3_bind_text(stmt, idx, v, -1, transient)
            case .optText(let v):
                if let v { sqlite3_bind_text(stmt, idx, v, -1, transient) } else { sqlite3_bind_null(stmt, idx) }
            }
        }
        return stmt
    }

    func run(_ sql: String, _ binds: [Bind]) throws {
        let stmt = try prepare(sql, binds)
        defer { sqlite3_finalize(stmt) }
        if sqlite3_step(stmt) != SQLITE_DONE { throw StoreError.sql(String(cString: sqlite3_errmsg(db))) }
    }

    func stepRows(_ sql: String, _ binds: [Bind], _ row: (OpaquePointer) throws -> Void) throws {
        let stmt = try prepare(sql, binds)
        defer { sqlite3_finalize(stmt) }
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW { try row(stmt) } else if rc == SQLITE_DONE { break } else {
                throw StoreError.sql(String(cString: sqlite3_errmsg(db)))
            }
        }
    }

    func scalarInt(_ sql: String) throws -> Int64 {
        var v: Int64 = 0
        try stepRows(sql, []) { v = sqlite3_column_int64($0, 0) }
        return v
    }

    private func query(_ sql: String, _ binds: [Bind]) throws -> [SelectionRecord] {
        var rows: [SelectionRecord] = []
        try stepRows(sql, binds) { s in
            func str(_ i: Int32) -> String? { sqlite3_column_text(s, i).map { String(cString: $0) } }
            let kinds = (str(7) ?? "").split(separator: ",").compactMap { ContentKind(rawValue: String($0)) }
            let rankingRaw = (try? JSONDecoder().decode([String].self, from: Data((str(8) ?? "[]").utf8))) ?? []
            rows.append(SelectionRecord(
                id: sqlite3_column_int64(s, 0),
                timestamp: Date(timeIntervalSince1970: sqlite3_column_double(s, 1)),
                text: str(2) ?? "", app: str(3), url: str(4), source: str(5) ?? "",
                dry: sqlite3_column_int64(s, 6) != 0,
                kinds: kinds,
                ranking: rankingRaw.map { ActionID(rawValue: $0) },
                chosen: str(9).map { ActionID(rawValue: $0) },
                chosenRank: sqlite3_column_type(s, 10) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(s, 10))))
        }
        return rows
    }
}
