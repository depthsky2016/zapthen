import Foundation
import SQLite3

/// 条目表的读写。两种用法：
/// - 主 App：`Store` 把自己的连接和锁借给它（`init(sharing:…)`），所有写入走同一条连接；
/// - 命令行小程序 zapthen-mcp：自己打开库，默认只读（`mode=ro`），只有 `remember` 才开读写连接、单条事务。
public final class ItemsDB: @unchecked Sendable {
    private var db: OpaquePointer?
    private let lock: NSRecursiveLock
    private let owns: Bool
    /// 数据库所在目录；附件的相对路径相对于它
    public let baseDirectory: URL

    public static let schema: [String] = [
        """
        CREATE TABLE IF NOT EXISTS items (
            seq INTEGER PRIMARY KEY AUTOINCREMENT,
            id TEXT NOT NULL UNIQUE,
            kind TEXT NOT NULL,
            text TEXT NOT NULL DEFAULT '',
            attachments TEXT NOT NULL DEFAULT '[]',
            app TEXT,
            app_name TEXT,
            url TEXT,
            title TEXT,
            created REAL NOT NULL,
            updated REAL NOT NULL,
            tags TEXT NOT NULL DEFAULT '[]',
            extra TEXT NOT NULL DEFAULT '{}'
        )
        """,
        "CREATE INDEX IF NOT EXISTS idx_items_created ON items(created)",
        "CREATE INDEX IF NOT EXISTS idx_items_kind ON items(kind, created)",
        // 全文索引：trigram 分词，中英文都能子串命中（少于 3 个字的查询走 LIKE，见 search）
        "CREATE VIRTUAL TABLE IF NOT EXISTS items_fts USING fts5(text, content='items', content_rowid='seq', tokenize='trigram')",
        """
        CREATE TRIGGER IF NOT EXISTS items_ai AFTER INSERT ON items BEGIN
            INSERT INTO items_fts(rowid, text) VALUES (new.seq, new.text);
        END
        """,
        """
        CREATE TRIGGER IF NOT EXISTS items_ad AFTER DELETE ON items BEGIN
            INSERT INTO items_fts(items_fts, rowid, text) VALUES ('delete', old.seq, old.text);
        END
        """,
        """
        CREATE TRIGGER IF NOT EXISTS items_au AFTER UPDATE OF text ON items BEGIN
            INSERT INTO items_fts(items_fts, rowid, text) VALUES ('delete', old.seq, old.text);
            INSERT INTO items_fts(rowid, text) VALUES (new.seq, new.text);
        END
        """,
        // 键值：主 App 与 zapthen-mcp 共读的开关（ai_access）、回填标记、导出进度
        "CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)",
    ]

    public enum MetaKey {
        public static let aiAccess = "ai_access"
        public static let backfilled = "items_backfilled"
        public static let exportLastRun = "export_last_run"
    }

    /// 自己打开。readOnly 时先用 SQLITE_OPEN_READONLY（等同 mode=ro），不会建表也不会写。
    /// WAL 模式的库在 Zapthen 没开着时没有 -wal / -shm 文件，只读连接打不开（unable to open database file）：
    /// 这时改用读写打开（不带 CREATE）并立刻 `PRAGMA query_only = ON`，仍然不能写，只是允许 SQLite 建共享内存文件。
    public init(path: String, readOnly: Bool, busyTimeoutMs: Int32 = 2000) throws {
        self.lock = NSRecursiveLock()
        self.owns = true
        self.baseDirectory = URL(fileURLWithPath: path).deletingLastPathComponent()
        func open(_ flags: Int32) -> Bool {
            if sqlite3_open_v2(path, &db, flags | SQLITE_OPEN_FULLMUTEX, nil) != SQLITE_OK { sqlite3_close(db); db = nil; return false }
            sqlite3_busy_timeout(db, busyTimeoutMs)
            return true
        }
        if !readOnly {
            guard open(SQLITE_OPEN_READWRITE) else { throw ItemsError.open("unable to open \(path)") }
            return
        }
        var usable = open(SQLITE_OPEN_READONLY)
        if usable {
            // 打开是惰性的：真正读一下才知道能不能用
            var stmt: OpaquePointer?
            usable = sqlite3_prepare_v2(db, "SELECT 1 FROM sqlite_master LIMIT 1", -1, &stmt, nil) == SQLITE_OK
            if usable { usable = sqlite3_step(stmt) != SQLITE_CANTOPEN }
            sqlite3_finalize(stmt)
            if !usable { sqlite3_close(db); db = nil }
        }
        if !usable {
            guard open(SQLITE_OPEN_READWRITE) else { throw ItemsError.open("unable to open \(path)") }
            sqlite3_exec(db, "PRAGMA query_only = ON", nil, nil, nil)
        }
    }

    /// 借用 Store 的连接和锁（锁必须是同一把递归锁）
    public init(sharing db: OpaquePointer?, lock: NSRecursiveLock, baseDirectory: URL) {
        self.db = db; self.lock = lock; self.owns = false; self.baseDirectory = baseDirectory
    }

    deinit { if owns { sqlite3_close(db) } }

    // MARK: 写

    public func insert(_ r: ItemRecord) throws {
        lock.lock(); defer { lock.unlock() }
        try insertLocked(r)
        if r.kind == .note || r.kind == .excerpt { notifyChanged() }
    }

    /// 卡 19：笔记 / 摘录有增删改时发出（同步文件夹据此在 5 秒内安排一次同步）；只带"变了"这个事实，不带内容
    private func notifyChanged() { NotificationCenter.default.post(name: .zapthenItemsDidChange, object: nil) }

    /// 卡 19：同步用——按 id 整条写入（有就覆盖，没有就新增），保留调用方给的 created / updated
    public func put(_ r: ItemRecord) throws {
        lock.lock(); defer { lock.unlock() }
        try run("""
        UPDATE items SET kind = ?, text = ?, attachments = ?, app = ?, app_name = ?, url = ?, title = ?, created = ?, updated = ?, tags = ?, extra = ?
        WHERE id = ?
        """, [.text(r.kind.rawValue), .text(r.text), .text(Self.json(r.attachments)), .opt(r.app), .opt(r.appName), .opt(r.url), .opt(r.title),
              .real(r.created.timeIntervalSince1970), .real(r.updated.timeIntervalSince1970), .text(Self.json(r.tags)), .text(Self.json(r.extra)), .text(r.id)])
        if sqlite3_changes(db) == 0 { try insertLocked(r) }
        notifyChanged()
    }

    /// 卡 19：同步用——某几类条目的全部记录（不设条数上限）
    public func all(kinds: [ItemKind]) throws -> [ItemRecord] {
        lock.lock(); defer { lock.unlock() }
        var out: [ItemRecord] = []
        let marks = kinds.map { _ in "?" }.joined(separator: ",")
        try rows("SELECT \(Self.columns) FROM items WHERE kind IN (\(marks)) ORDER BY created ASC, seq ASC", kinds.map { .text($0.rawValue) }) { out.append(Self.record($0)) }
        return out
    }

    private func insertLocked(_ r: ItemRecord) throws {
        try run("""
        INSERT INTO items (id, kind, text, attachments, app, app_name, url, title, created, updated, tags, extra)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """, [.text(r.id), .text(r.kind.rawValue), .text(r.text), .text(Self.json(r.attachments)), .opt(r.app), .opt(r.appName),
              .opt(r.url), .opt(r.title), .real(r.created.timeIntervalSince1970), .real(r.updated.timeIntervalSince1970),
              .text(Self.json(r.tags)), .text(Self.json(r.extra))])
    }

    /// 剪贴板条目：同文已有就把那条挪到最新（时间、来源 App 更新，上一次的网页出处清掉，等新的读到再补）。返回 (id, 是否新增)
    @discardableResult
    public func upsertClip(text: String, app: String?, appName: String?, at date: Date = Date()) throws -> (id: String, inserted: Bool) {
        lock.lock(); defer { lock.unlock() }
        var existing: String?
        try rows("SELECT id FROM items WHERE kind = 'clip' AND text = ? ORDER BY created DESC LIMIT 1", [.text(text)]) { existing = Self.str($0, 0) }
        if let id = existing {
            try run("UPDATE items SET created = ?, updated = ?, app = ?, app_name = ?, url = NULL, title = NULL WHERE id = ?",
                    [.real(date.timeIntervalSince1970), .real(date.timeIntervalSince1970), .opt(app), .opt(appName), .text(id)])
            return (id, false)
        }
        let r = ItemRecord(kind: .clip, text: text, app: app, appName: appName, created: date)
        try insertLocked(r)
        return (r.id, true)
    }

    /// 卡 15：剪贴板里的图片条目。同一张图（extra.hash 相同）只挪到最新；attachment 为 nil = 「图片过大未保存」（extra.image = too_large）。
    @discardableResult
    public func upsertClipImage(attachment: ItemAttachment?, hash: String, bytes: Int, text: String, app: String?, appName: String?,
                                at date: Date = Date()) throws -> (id: String, inserted: Bool) {
        lock.lock(); defer { lock.unlock() }
        var existing: String?
        try rows("SELECT id FROM items WHERE kind = 'clip' AND json_extract(extra, '$.hash') = ? ORDER BY created DESC LIMIT 1", [.text(hash)]) { existing = Self.str($0, 0) }
        if let id = existing {
            try run("UPDATE items SET created = ?, updated = ?, app = ?, app_name = ?, url = NULL, title = NULL WHERE id = ?",
                    [.real(date.timeIntervalSince1970), .real(date.timeIntervalSince1970), .opt(app), .opt(appName), .text(id)])
            return (id, false)
        }
        var extra = ["hash": hash, "bytes": String(bytes)]
        if attachment == nil { extra["image"] = "too_large" }
        let r = ItemRecord(kind: .clip, text: text, attachments: attachment.map { [$0] } ?? [], app: app, appName: appName, created: date, extra: extra)
        try insertLocked(r)
        return (r.id, true)
    }

    /// 同一张图（hash 相同）再次被复制 / 贴出：只把已有条目挪到最新，返回条目 id；没有这条返回 nil
    @discardableResult
    public func touchClipImage(hash: String, app: String?, appName: String?, at date: Date) throws -> String? {
        lock.lock(); defer { lock.unlock() }
        var existing: String?
        try rows("SELECT id FROM items WHERE kind = 'clip' AND json_extract(extra, '$.hash') = ? ORDER BY created DESC LIMIT 1", [.text(hash)]) { existing = Self.str($0, 0) }
        guard let id = existing else { return nil }
        try run("UPDATE items SET created = ?, updated = ?, app = COALESCE(?, app), app_name = COALESCE(?, app_name) WHERE id = ?",
                [.real(date.timeIntervalSince1970), .real(date.timeIntervalSince1970), .opt(app), .opt(appName), .text(id)])
        return id
    }

    /// 固定 / 取消固定（extra.pinned）。固定的条目不受保留期到期和图片总量淘汰影响
    public func setPinned(id: String, _ pinned: Bool) throws {
        lock.lock(); defer { lock.unlock() }
        if pinned { try run("UPDATE items SET extra = json_set(extra, '$.pinned', '1') WHERE id = ?", [.text(id)]) }
        else { try run("UPDATE items SET extra = json_remove(extra, '$.pinned') WHERE id = ?", [.text(id)]) }
    }

    /// 剪贴板窗口的「来源 App」下拉：某一类条目里出现过的来源（bundle id、显示名、条数），条数多的在前
    public func appChoices(kind: ItemKind) throws -> [(app: String, name: String, count: Int)] {
        lock.lock(); defer { lock.unlock() }
        var out: [(String, String, Int)] = []
        try rows("SELECT app, COALESCE(app_name, app), COUNT(*) FROM items WHERE kind = ? AND app IS NOT NULL AND app <> '' GROUP BY app ORDER BY 3 DESC, 2 ASC",
                 [.text(kind.rawValue)]) { out.append((Self.str($0, 0) ?? "", Self.str($0, 1) ?? "", Int(sqlite3_column_int64($0, 2)))) }
        return out
    }

    /// 给已有条目补网页出处（剪贴板条目先写 App，网页标题 / 链接异步读到再补）
    public func setProvenance(id: String, url: String?, title: String?) throws {
        lock.lock(); defer { lock.unlock() }
        try run("UPDATE items SET url = COALESCE(?, url), title = COALESCE(?, title) WHERE id = ?", [.opt(url), .opt(title), .text(id)])
    }

    @discardableResult
    public func updateText(id: String, text: String, at date: Date = Date()) throws -> Bool {
        lock.lock(); defer { lock.unlock() }
        try run("UPDATE items SET text = ?, updated = ? WHERE id = ?", [.text(text), .real(date.timeIntervalSince1970), .text(id)])
        let changed = sqlite3_changes(db) > 0
        if changed { notifyChanged() }
        return changed
    }

    /// 删一条，返回它带的附件（调用方负责删文件）
    @discardableResult
    public func delete(id: String) throws -> [ItemAttachment] {
        lock.lock(); defer { lock.unlock() }
        let attachments = try item(id: id)?.attachments ?? []
        try run("DELETE FROM items WHERE id = ?", [.text(id)])
        notifyChanged()
        return attachments
    }

    /// 整类清空，返回被删条目带的附件
    @discardableResult
    public func deleteAll(kind: ItemKind, keepTagged: Bool = false) throws -> [ItemAttachment] {
        lock.lock(); defer { lock.unlock() }
        var files: [ItemAttachment] = []
        try rows("SELECT attachments FROM items WHERE kind = ? AND attachments <> '[]'" + (keepTagged ? " AND tags = '[]'" : ""), [.text(kind.rawValue)]) {
            files += Self.decode([ItemAttachment].self, Self.str($0, 0)) ?? []
        }
        try run("DELETE FROM items WHERE kind = ?" + (keepTagged ? " AND tags = '[]'" : ""), [.text(kind.rawValue)])
        if kind == .note || kind == .excerpt { notifyChanged() }
        return files
    }

    /// 固定的、带标签的（0.71.0）都不参与自动淘汰
    static let notPinned = "COALESCE(json_extract(extra, '$.pinned'), '') <> '1' AND tags = '[]'"

    /// 剪贴板历史到期（1 天 / 7 天 / 30 天，由用户在设置里选）同步删对应的条目（固定的留着）。
    /// 「永久」档不会调用这里。返回被删条目带的附件，调用方负责删文件
    @discardableResult
    public func pruneClipItems(olderThan cutoff: Date) throws -> [ItemAttachment] {
        lock.lock(); defer { lock.unlock() }
        return try deleteClipItems("created < ?", [.real(cutoff.timeIntervalSince1970)])
    }

    /// 历史被淘汰（超过条数上限 / 清空）后，把已经不在 `clips` 表里的剪贴板条目一并删掉（固定的留着）。
    /// 文字条目按正文对，图片条目按 extra.hash 对 `clips.img_hash`。返回被删条目带的附件
    @discardableResult
    public func pruneClipItemsMissingFromHistory() throws -> [ItemAttachment] {
        lock.lock(); defer { lock.unlock() }
        var files = try deleteClipItems("attachments = '[]' AND json_extract(extra, '$.hash') IS NULL AND text NOT IN (SELECT text FROM clips)", [])
        files += try deleteClipItems("json_extract(extra, '$.hash') IS NOT NULL AND json_extract(extra, '$.hash') NOT IN (SELECT img_hash FROM clips WHERE img_hash IS NOT NULL)", [])
        return files
    }

    /// 按 extra.hash 删剪贴板图片条目（图片总量淘汰、窗口里删除用），返回附件
    @discardableResult
    public func deleteClipItems(hashes: [String]) throws -> [ItemAttachment] {
        lock.lock(); defer { lock.unlock() }
        var files: [ItemAttachment] = []
        for h in hashes { files += try deleteClipItems("json_extract(extra, '$.hash') = ?", [.text(h)], includePinned: true) }
        return files
    }

    private func deleteClipItems(_ condition: String, _ binds: [Bind], includePinned: Bool = false) throws -> [ItemAttachment] {
        let guardPinned = includePinned ? "" : " AND " + Self.notPinned
        var files: [ItemAttachment] = []
        try rows("SELECT attachments FROM items WHERE kind = 'clip' AND attachments <> '[]' AND " + condition + guardPinned, binds) {
            files += Self.decode([ItemAttachment].self, Self.str($0, 0)) ?? []
        }
        try run("DELETE FROM items WHERE kind = 'clip' AND " + condition + guardPinned, binds)
        return files
    }

    /// 固定条目引用的附件路径（图片总量淘汰、到期删文件时跳过它们）
    public func pinnedAttachmentPaths() throws -> Set<String> {
        lock.lock(); defer { lock.unlock() }
        var out = Set<String>()
        try rows("SELECT attachments FROM items WHERE attachments <> '[]' AND (json_extract(extra, '$.pinned') = '1' OR (kind = 'clip' AND tags <> '[]'))", []) {
            for a in Self.decode([ItemAttachment].self, Self.str($0, 0)) ?? [] { out.insert(a.path) }
        }
        return out
    }

    // MARK: 读

    public func item(id: String) throws -> ItemRecord? {
        lock.lock(); defer { lock.unlock() }
        var out: ItemRecord?
        try rows("SELECT \(Self.columns) FROM items WHERE id = ?", [.text(id)]) { out = Self.record($0) }
        return out
    }

    public func recent(kind: ItemKind? = nil, limit: Int = 20) throws -> [ItemRecord] {
        try search(ItemQuery(kind: kind, limit: limit))
    }

    public func search(_ q: ItemQuery) throws -> [ItemRecord] {
        lock.lock(); defer { lock.unlock() }
        var sql = "SELECT \(Self.columns) FROM items WHERE 1 = 1"
        var binds: [Bind] = []
        if let kind = q.kind { sql += " AND kind = ?"; binds.append(.text(kind.rawValue)) }
        if let shape = q.shape {
            let image = "(attachments <> '[]' OR json_extract(extra, '$.image') IS NOT NULL)"
            let link = "(text GLOB 'http*://*' AND text NOT GLOB '*[ ' || char(9) || char(10) || char(13) || ']*')"
            switch shape {
            case .image: sql += " AND " + image
            case .link: sql += " AND NOT " + image + " AND " + link
            case .text: sql += " AND NOT " + image + " AND NOT " + link
            }
        }
        if q.pinnedOnly { sql += " AND json_extract(extra, '$.pinned') = '1'" }
        if let tag = q.tag { sql += " AND EXISTS (SELECT 1 FROM json_each(items.tags) WHERE value = ?)"; binds.append(.text(tag)) }
        if let since = q.since { sql += " AND created >= ?"; binds.append(.real(since.timeIntervalSince1970)) }
        if let until = q.until { sql += " AND created <= ?"; binds.append(.real(until.timeIntervalSince1970)) }
        if let app = q.app?.trimmingCharacters(in: .whitespacesAndNewlines), !app.isEmpty {
            sql += " AND (app = ? COLLATE NOCASE OR app_name LIKE ? ESCAPE '\\')"
            binds += [.text(app), .text("%" + Self.likeEscape(app) + "%")]
        }
        if let site = q.site?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !site.isEmpty {
            sql += " AND (url LIKE ? ESCAPE '\\' OR url LIKE ? ESCAPE '\\')"
            let s = Self.likeEscape(site)
            binds += [.text("%://" + s + "%"), .text("%." + s + "%")]
        }
        for token in (q.query ?? "").split(whereSeparator: { $0.isWhitespace }).map(String.init) {
            if token.unicodeScalars.count >= 3 {
                sql += " AND seq IN (SELECT rowid FROM items_fts WHERE items_fts MATCH ?)"
                binds.append(.text("\"" + token.replacingOccurrences(of: "\"", with: "\"\"") + "\""))
            } else {
                sql += " AND text LIKE ? ESCAPE '\\'"
                binds.append(.text("%" + Self.likeEscape(token) + "%"))
            }
        }
        sql += " ORDER BY created DESC, seq DESC LIMIT ?"
        binds.append(.int(Int64(min(max(q.limit, 1), ItemQuery.maxLimit))))
        var out: [ItemRecord] = []
        try rows(sql, binds) { out.append(Self.record($0)) }
        return out
    }

    /// 一段时间内的全部条目，时间从早到晚（每日导出用，不设条数上限）
    public func between(_ from: Date, _ to: Date) throws -> [ItemRecord] {
        lock.lock(); defer { lock.unlock() }
        var out: [ItemRecord] = []
        try rows("SELECT \(Self.columns) FROM items WHERE created >= ? AND created < ? ORDER BY created ASC, seq ASC",
                 [.real(from.timeIntervalSince1970), .real(to.timeIntervalSince1970)]) { out.append(Self.record($0)) }
        return out
    }

    public func total() throws -> Int {
        lock.lock(); defer { lock.unlock() }
        return Int(try scalar("SELECT COUNT(*) FROM items"))
    }

    public func counts() throws -> [ItemKind: Int] {
        lock.lock(); defer { lock.unlock() }
        var out: [ItemKind: Int] = [:]
        try rows("SELECT kind, COUNT(*) FROM items GROUP BY kind", []) {
            if let k = ItemKind(rawValue: Self.str($0, 0) ?? "") { out[k] = Int(sqlite3_column_int64($0, 1)) }
        }
        return out
    }

    /// 按网站 / App 聚合计数（`list_sources`）
    public func sources(since: Date? = nil, top: Int = 30) throws -> ItemSources {
        lock.lock(); defer { lock.unlock() }
        var sites: [String: Int] = [:], apps: [String: Int] = [:], kinds: [String: Int] = [:]
        try rows("SELECT kind, app, app_name, url FROM items WHERE created >= ?", [.real(since?.timeIntervalSince1970 ?? 0)]) { s in
            kinds[Self.str(s, 0) ?? "?", default: 0] += 1
            if let site = ItemRecord.host(of: Self.str(s, 3)) { sites[site, default: 0] += 1 }
            if let name = Self.str(s, 2) ?? Self.str(s, 1) { apps[name, default: 0] += 1 }
        }
        func ranked(_ d: [String: Int]) -> [ItemSourceCount] {
            d.map { ItemSourceCount(name: $0.key, count: $0.value) }
                .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }.prefix(top).map { $0 }
        }
        return ItemSources(sites: ranked(sites), apps: ranked(apps), byKind: kinds)
    }

    // MARK: 键值

    public func meta(_ key: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        var v: String?
        try? rows("SELECT value FROM meta WHERE key = ?", [.text(key)]) { v = Self.str($0, 0) }
        return v
    }

    public func setMeta(_ key: String, _ value: String) throws {
        lock.lock(); defer { lock.unlock() }
        try run("INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value", [.text(key), .text(value)])
    }

    /// 总开关「让 AI 读取我的积累」：没写过就是开
    public var aiAccessEnabled: Bool { meta(MetaKey.aiAccess) != "0" }

    public func setAIAccess(_ on: Bool) throws { try setMeta(MetaKey.aiAccess, on ? "1" : "0") }

    // MARK: 回填

    /// 首次升级：把现有 clips、selections（dry=0 且有 chosen）一次性变成条目。幂等（meta 标记 + 事务）。
    /// 返回 nil = 之前已经回填过。appName 把 bundle id 换成显示名（App 层注入）；
    /// allow(文字, 来源 App) 为 false 的不回填（命中敏感规则 / 来自「不弹小条的 App」），计入 skipped。
    public func backfillLegacy(appName: (String) -> String? = { _ in nil },
                               allow: (String, String?) -> Bool = { _, _ in true }) throws -> (clip: Int, selection: Int, skipped: Int)? {
        lock.lock(); defer { lock.unlock() }
        if meta(MetaKey.backfilled) == "1" { return nil }
        try exec("BEGIN IMMEDIATE")
        do {
            var clipRows: [(String, String?, Double)] = []
            try rows("SELECT text, app, ts FROM clips ORDER BY ts ASC, id ASC", []) { clipRows.append((Self.str($0, 0) ?? "", Self.str($0, 1), sqlite3_column_double($0, 2))) }
            var skipped = 0
            var clipCount = 0, selCount = 0
            for (text, app, ts) in clipRows {
                guard allow(text, app) else { skipped += 1; continue }
                clipCount += 1
                try insertLocked(ItemRecord(kind: .clip, text: text, app: app, appName: app.flatMap(appName), created: Date(timeIntervalSince1970: ts)))
            }
            var selRows: [(String, String?, String?, Double, String, Int?)] = []
            try rows("SELECT text, app, url, ts, chosen, chosen_rank FROM selections WHERE dry = 0 AND chosen IS NOT NULL AND chosen <> '' ORDER BY ts ASC, id ASC", []) {
                selRows.append((Self.str($0, 0) ?? "", Self.str($0, 1), Self.str($0, 2), sqlite3_column_double($0, 3), Self.str($0, 4) ?? "",
                                sqlite3_column_type($0, 5) == SQLITE_NULL ? nil : Int(sqlite3_column_int64($0, 5))))
            }
            for (text, app, url, ts, chosen, rank) in selRows {
                guard allow(text, app) else { skipped += 1; continue }
                selCount += 1
                var extra = ["action": chosen]
                if let rank { extra["rank"] = String(rank) }
                try insertLocked(ItemRecord(kind: .selection, text: text, app: app, appName: app.flatMap(appName), url: url,
                                            created: Date(timeIntervalSince1970: ts), extra: extra))
            }
            try run("INSERT INTO meta (key, value) VALUES (?, '1') ON CONFLICT(key) DO UPDATE SET value = '1'", [.text(MetaKey.backfilled)])
            try exec("COMMIT")
            return (clipCount, selCount, skipped)
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    // MARK: AI 写入口（remember）

    /// AI 的「记一下」：只写一条 note，出处记为 app = "ai"。单条事务。
    @discardableResult
    public func remember(text: String, tags: [String] = [], url: String? = nil, title: String? = nil, at date: Date = Date()) throws -> String {
        lock.lock(); defer { lock.unlock() }
        let r = ItemRecord(kind: .note, text: text, app: "ai", appName: "AI", url: url, title: title, created: date, tags: tags)
        try exec("BEGIN IMMEDIATE")
        do { try insertLocked(r); try exec("COMMIT") } catch { try? exec("ROLLBACK"); throw error }
        return r.id
    }

    // MARK: SQLite 小工具

    enum Bind { case int(Int64), real(Double), text(String), opt(String?) }

    static let columns = "id, kind, text, attachments, app, app_name, url, title, created, updated, tags, extra"

    static func str(_ s: OpaquePointer, _ i: Int32) -> String? { sqlite3_column_text(s, i).map { String(cString: $0) } }

    static func record(_ s: OpaquePointer) -> ItemRecord {
        ItemRecord(id: str(s, 0) ?? "", kind: ItemKind(rawValue: str(s, 1) ?? "") ?? .note, text: str(s, 2) ?? "",
                   attachments: decode([ItemAttachment].self, str(s, 3)) ?? [], app: str(s, 4), appName: str(s, 5), url: str(s, 6), title: str(s, 7),
                   created: Date(timeIntervalSince1970: sqlite3_column_double(s, 8)), updated: Date(timeIntervalSince1970: sqlite3_column_double(s, 9)),
                   tags: decode([String].self, str(s, 10)) ?? [], extra: decode([String: String].self, str(s, 11)) ?? [:])
    }

    static func json<T: Encodable>(_ v: T) -> String {
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? enc.encode(v)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }

    static func decode<T: Decodable>(_ t: T.Type, _ s: String?) -> T? {
        s.flatMap { try? JSONDecoder().decode(t, from: Data($0.utf8)) }
    }

    static func likeEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
    }

    private func fail() -> ItemsError {
        let msg = String(cString: sqlite3_errmsg(db))
        return msg.contains("no such table") ? .missingTable : .sql(msg)
    }

    private func exec(_ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &err) != SQLITE_OK {
            let msg = err.map { String(cString: $0) } ?? "exec failed"
            sqlite3_free(err)
            throw msg.contains("no such table") ? ItemsError.missingTable : ItemsError.sql(msg)
        }
    }

    private func prepare(_ sql: String, _ binds: [Bind]) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw fail() }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, b) in binds.enumerated() {
            let idx = Int32(i + 1)
            switch b {
            case .int(let v): sqlite3_bind_int64(stmt, idx, v)
            case .real(let v): sqlite3_bind_double(stmt, idx, v)
            case .text(let v): sqlite3_bind_text(stmt, idx, v, -1, transient)
            case .opt(let v): if let v { sqlite3_bind_text(stmt, idx, v, -1, transient) } else { sqlite3_bind_null(stmt, idx) }
            }
        }
        return stmt
    }

    private func run(_ sql: String, _ binds: [Bind]) throws {
        let stmt = try prepare(sql, binds)
        defer { sqlite3_finalize(stmt) }
        if sqlite3_step(stmt) != SQLITE_DONE { throw fail() }
    }

    private func rows(_ sql: String, _ binds: [Bind], _ row: (OpaquePointer) throws -> Void) throws {
        let stmt = try prepare(sql, binds)
        defer { sqlite3_finalize(stmt) }
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW { try row(stmt) } else if rc == SQLITE_DONE { break } else { throw fail() }
        }
    }

    private func scalar(_ sql: String) throws -> Int64 {
        var v: Int64 = 0
        try rows(sql, []) { v = sqlite3_column_int64($0, 0) }
        return v
    }
}
