import Foundation
import SQLite3
import ItemsCore

/// 剪贴板历史里的一条（纯文本）
public struct ClipItem: Equatable, Sendable, Identifiable {
    public var id: Int64
    public var text: String
    public var app: String?
    public var timestamp: Date
    public var useCount: Int
    /// 卡 15：这一条是图片（text 为空，或同时存在的网址文字）
    public var image: ClipImage?

    public init(id: Int64, text: String, app: String?, timestamp: Date, useCount: Int, image: ClipImage? = nil) {
        self.id = id; self.text = text; self.app = app; self.timestamp = timestamp; self.useCount = useCount; self.image = image
    }
}

/// 一条常用片段。密钥片段的正文不在数据库里，只在钥匙串（account `snippet.<id>`），这里 `body` 恒为空。
public struct SnippetRecord: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var body: String
    public var isSecret: Bool
    public var pinned: Bool
    public var order: Int
    /// 卡 18：输入这串字符自动展开成正文（可空；未删除的片段里不重复）
    public var abbr: String?
    /// 卡 18：最近一次改动的时间（0.19.0 同步文件夹按它合并）
    public var updated: Double
    /// 卡 18：软删（同步需要墓碑）；`snippets()` 不返回已删除的
    public var deleted: Bool

    public init(id: String, title: String, body: String, isSecret: Bool, pinned: Bool, order: Int,
                abbr: String? = nil, updated: Double = 0, deleted: Bool = false) {
        self.id = id; self.title = title; self.body = body; self.isSecret = isSecret; self.pinned = pinned; self.order = order
        self.abbr = abbr; self.updated = updated; self.deleted = deleted
    }
}

public enum ClipRecordResult: Equatable, Sendable { case inserted, deduped }

extension Store {
    /// 默认档位（30 天）的时长，保留给旧单测与文档引用。**实际淘汰一律以 `Store.clipRetention()` 为准**：
    /// 用户可在设置里选 1 天 / 7 天 / 30 天 / 永久。0.59.0 起也不再按条数删历史（原 300 条上限取消），
    /// 图片另有单张 20 MB / 总量 1 GB 的护栏，仍由 `enforceImageBudgetLocked` 负责。
    public static let clipMaxAge: TimeInterval = 30 * 86_400
    /// 面板 / 搜索一次载入多少条最近历史。**只影响内存与速度，不是存储上限，也不删数据**；
    /// 要按 id 取更早的记录请用 `clips(ids:)`。
    public static let clipFetchLimit = 2_000

    func createClipTables() throws {
        try exec("""
        CREATE TABLE IF NOT EXISTS clips (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            text TEXT NOT NULL,
            app TEXT,
            ts REAL NOT NULL,
            use_count INTEGER NOT NULL DEFAULT 0
        )
        """)
        try exec("CREATE INDEX IF NOT EXISTS idx_clips_ts ON clips(ts)")
        // 卡 15：图片列。img_state：0 = 文字，1 = 图片已保存，2 = 图片过大未保存
        var have = Set<String>()
        try stepRows("PRAGMA table_info(clips)", []) { have.insert(String(cString: sqlite3_column_text($0, 1))) }
        for (col, def) in [("img_path", "TEXT"), ("img_thumb", "TEXT"), ("img_w", "INTEGER"), ("img_h", "INTEGER"), ("img_bytes", "INTEGER"),
                           ("img_hash", "TEXT"), ("img_state", "INTEGER NOT NULL DEFAULT 0")] where !have.contains(col) {
            try exec("ALTER TABLE clips ADD COLUMN \(col) \(def)")
        }
        try exec("CREATE INDEX IF NOT EXISTS idx_clips_imghash ON clips(img_hash)")
        try exec("""
        CREATE TABLE IF NOT EXISTS snippets (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            body TEXT NOT NULL DEFAULT '',
            secret INTEGER NOT NULL DEFAULT 0,
            pinned INTEGER NOT NULL DEFAULT 0,
            sort_order INTEGER NOT NULL DEFAULT 0,
            created REAL NOT NULL
        )
        """)
        // 卡 18：缩写 + 同步字段（updated / deleted 软删）。老库 ALTER 迁移
        var cols = Set<String>()
        try stepRows("PRAGMA table_info(snippets)", []) { cols.insert(String(cString: sqlite3_column_text($0, 1))) }
        for (col, def) in [("abbr", "TEXT"), ("updated", "REAL NOT NULL DEFAULT 0"), ("deleted", "INTEGER NOT NULL DEFAULT 0")] where !cols.contains(col) {
            try exec("ALTER TABLE snippets ADD COLUMN \(col) \(def)")
        }
        try exec("UPDATE snippets SET updated = created WHERE updated = 0")
    }

    func scalarInt(_ sql: String, _ binds: [Bind]) throws -> Int64 {
        var v: Int64 = 0
        try stepRows(sql, binds) { v = sqlite3_column_int64($0, 0) }
        return v
    }

    // MARK: 历史

    /// 记一条。同文去重：已有就把那条挪到最上面（更新时间和来源）；写完顺手淘汰超限的。
    @discardableResult
    public func recordClip(text: String, app: String?, at date: Date = Date()) throws -> ClipRecordResult {
        lock.lock(); defer { lock.unlock() }
        let existing = try scalarInt("SELECT COUNT(*) FROM clips WHERE text = ? AND img_state = 0", [.text(text)])
        let result: ClipRecordResult
        if existing > 0 {
            try run("UPDATE clips SET ts = ?, app = ? WHERE text = ? AND img_state = 0", [.real(date.timeIntervalSince1970), .optText(app), .text(text)])
            result = .deduped
        } else {
            try run("INSERT INTO clips (text, app, ts) VALUES (?, ?, ?)", [.text(text), .optText(app), .real(date.timeIntervalSince1970)])
            result = .inserted
        }
        try pruneClipsLocked(now: date)
        return result
    }

    /// 自己写进剪贴板的内容再次被看到：只把已有的那条挪到最上面，不新增。返回有没有这条。
    @discardableResult
    public func bumpClip(text: String, at date: Date = Date()) throws -> Bool {
        lock.lock(); defer { lock.unlock() }
        let n = try scalarInt("SELECT COUNT(*) FROM clips WHERE text = ? AND img_state = 0", [.text(text)])
        guard n > 0 else { return false }
        try run("UPDATE clips SET ts = ? WHERE text = ? AND img_state = 0", [.real(date.timeIntervalSince1970), .text(text)])
        return true
    }

    public func recentClips(limit: Int = 9) throws -> [ClipItem] {
        lock.lock(); defer { lock.unlock() }
        var out: [ClipItem] = []
        try stepRows("SELECT id, text, app, ts, use_count, img_state, img_path, img_thumb, img_w, img_h, img_bytes, img_hash FROM clips ORDER BY ts DESC, id DESC LIMIT ?", [.int(Int64(limit))]) { s in
            func str(_ i: Int32) -> String? { sqlite3_column_text(s, i).map { String(cString: $0) } }
            var image: ClipImage?
            let state = sqlite3_column_int64(s, 5)
            if state > 0 {
                image = ClipImage(path: str(6) ?? "", thumb: str(7), width: Int(sqlite3_column_int64(s, 8)), height: Int(sqlite3_column_int64(s, 9)),
                                  bytes: Int(sqlite3_column_int64(s, 10)), hash: str(11) ?? "", tooLarge: state == 2)
            }
            out.append(ClipItem(id: sqlite3_column_int64(s, 0), text: str(1) ?? "", app: str(2),
                                timestamp: Date(timeIntervalSince1970: sqlite3_column_double(s, 3)),
                                useCount: Int(sqlite3_column_int64(s, 4)), image: image))
        }
        return out
    }

    /// 按 id 精确取（剪贴板窗口里多选「发送…」用）。0.59.0 起历史不再按条数删，
    /// 比 `clipFetchLimit` 更早的记录也能取到，不依赖「最近 N 条」窗口。分批是防 SQLite 绑定变量上限。
    public func clips(ids: [Int64]) throws -> [ClipItem] {
        guard !ids.isEmpty else { return [] }
        lock.lock(); defer { lock.unlock() }
        var out: [ClipItem] = []
        for start in stride(from: 0, to: ids.count, by: 400) {
            let part = Array(ids[start..<min(start + 400, ids.count)])
            let marks = Array(repeating: "?", count: part.count).joined(separator: ",")
            try stepRows("SELECT id, text, app, ts, use_count, img_state, img_path, img_thumb, img_w, img_h, img_bytes, img_hash FROM clips WHERE id IN (\(marks))",
                         part.map { Bind.int($0) }) { s in
                func str(_ i: Int32) -> String? { sqlite3_column_text(s, i).map { String(cString: $0) } }
                var image: ClipImage?
                let state = sqlite3_column_int64(s, 5)
                if state > 0 {
                    image = ClipImage(path: str(6) ?? "", thumb: str(7), width: Int(sqlite3_column_int64(s, 8)), height: Int(sqlite3_column_int64(s, 9)),
                                      bytes: Int(sqlite3_column_int64(s, 10)), hash: str(11) ?? "", tooLarge: state == 2)
                }
                out.append(ClipItem(id: sqlite3_column_int64(s, 0), text: str(1) ?? "", app: str(2),
                                    timestamp: Date(timeIntervalSince1970: sqlite3_column_double(s, 3)),
                                    useCount: Int(sqlite3_column_int64(s, 4)), image: image))
            }
        }
        return out
    }

    public func clipCount() throws -> Int {
        lock.lock(); defer { lock.unlock() }
        return Int(try scalarInt("SELECT COUNT(*) FROM clips"))
    }

    public func markClipUsed(id: Int64) throws {
        lock.lock(); defer { lock.unlock() }
        try run("UPDATE clips SET use_count = use_count + 1 WHERE id = ?", [.int(id)])
    }

    public func clearClips() throws {
        lock.lock(); defer { lock.unlock() }
        var paths: [String] = []
        // 0.71.0：带标签的是用户自己归好的，清空历史不动它们
        try stepRows("SELECT img_path FROM clips WHERE img_state = 1 AND img_path IS NOT NULL AND NOT \(Self.clipIsTagged)", []) { paths.append(String(cString: sqlite3_column_text($0, 0))) }
        try run("DELETE FROM clips WHERE NOT \(Self.clipIsTagged)", [])
        let files = (try? items.deleteAll(kind: .clip, keepTagged: true)) ?? []        // 卡 14：积累层里的剪贴板条目跟历史同生共死
        let images = ClipImageStore(root: items.baseDirectory)
        for p in paths { images.remove(p) }
        images.remove(files)
    }

    /// 单测与设置页「立即整理」用；record 时会自动跑
    public func pruneClips(now: Date = Date()) throws {
        lock.lock(); defer { lock.unlock() }
        try pruneClipsLocked(now: now)
    }

    private func pruneClipsLocked(now: Date) throws {
        // 0.59.0：保留期由用户选（1 天 / 7 天 / 30 天 / 永久）。nil = 永久，整段按时间淘汰跳过；
        // 任何档位都不按条数删。卡 15：先记下到期图片文件，行删掉之后再删文件（固定的条目引用的文件留着）。
        let maxAge = clipRetention().maxAge
        let pinned = (try? items.pinnedAttachmentPaths()) ?? []
        let images = ClipImageStore(root: items.baseDirectory)
        if let maxAge {
            let cutoff = now.timeIntervalSince1970 - maxAge
            var victims: [String] = []
            try stepRows("""
            SELECT img_path FROM clips WHERE img_state = 1 AND img_path IS NOT NULL AND ts < ? AND NOT \(Self.clipIsTagged)
            """, [.real(cutoff)]) { victims.append(String(cString: sqlite3_column_text($0, 0))) }
            try run("DELETE FROM clips WHERE ts < ? AND NOT \(Self.clipIsTagged)", [.real(cutoff)])
            for p in victims where !pinned.contains(p) { images.remove(p) }
            // 卡 14：剪贴板条目跟历史同一个保留设置，到期就同步删；note / excerpt / selection 不受影响
            images.remove((try? items.pruneClipItems(olderThan: now.addingTimeInterval(-maxAge))) ?? [])
        }
        // 没有历史行的孤儿条目每档都清（用户手动删过的记录留下的残件）
        images.remove((try? items.pruneClipItemsMissingFromHistory()) ?? [])
    }

    // MARK: 图片（卡 15）

    /// 记一张图。同一张图（哈希相同）只挪到最上面；写完顺手淘汰到期的、超限的，再把图片总量压到上限以内
    @discardableResult
    public func recordClipImage(_ image: ClipImage, text: String = "", app: String?, at date: Date = Date()) throws -> ClipRecordResult {
        lock.lock(); defer { lock.unlock() }
        let existing = try scalarInt("SELECT COUNT(*) FROM clips WHERE img_hash = ?", [.text(image.hash)])
        let result: ClipRecordResult
        if existing > 0 {
            try run("UPDATE clips SET ts = ?, app = ? WHERE img_hash = ?", [.real(date.timeIntervalSince1970), .optText(app), .text(image.hash)])
            result = .deduped
        } else {
            try run("""
            INSERT INTO clips (text, app, ts, img_path, img_thumb, img_w, img_h, img_bytes, img_hash, img_state)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, [.text(text), .optText(app), .real(date.timeIntervalSince1970), .optText(image.tooLarge ? nil : image.path), .optText(image.thumb),
                  .int(Int64(image.width)), .int(Int64(image.height)), .int(Int64(image.bytes)), .text(image.hash), .int(image.tooLarge ? 2 : 1)])
            result = .inserted
        }
        try pruneClipsLocked(now: date)
        try enforceImageBudgetLocked()
        return result
    }

    /// 这张图（哈希）已经在历史里就挪到最上面，返回 true；自己写进剪贴板的图再次被看到、同一张图再次被复制都走这里
    @discardableResult
    public func bumpClipImage(hash: String, app: String? = nil, at date: Date = Date()) throws -> Bool {
        lock.lock(); defer { lock.unlock() }
        let n = try scalarInt("SELECT COUNT(*) FROM clips WHERE img_hash = ?", [.text(hash)])
        guard n > 0 else { return false }
        if let app { try run("UPDATE clips SET ts = ?, app = ? WHERE img_hash = ?", [.real(date.timeIntervalSince1970), .text(app), .text(hash)]) }
        else { try run("UPDATE clips SET ts = ? WHERE img_hash = ?", [.real(date.timeIntervalSince1970), .text(hash)]) }
        return true
    }

    /// 已保存的图片总字节数
    public func clipImageBytes() throws -> Int {
        lock.lock(); defer { lock.unlock() }
        return Int(try scalarInt("SELECT COALESCE(SUM(img_bytes), 0) FROM clips WHERE img_state = 1"))
    }

    /// 图片总量超过上限就从最旧的删起：行、条目、文件一起删（固定的跳过）
    private func enforceImageBudgetLocked() throws {
        var total = Int(try scalarInt("SELECT COALESCE(SUM(img_bytes), 0) FROM clips WHERE img_state = 1"))
        guard total > clipImageBudget else { return }
        var rows: [(id: Int64, path: String, hash: String, bytes: Int)] = []
        try stepRows("SELECT id, img_path, img_hash, img_bytes FROM clips WHERE img_state = 1 AND img_path IS NOT NULL ORDER BY ts ASC, id ASC", []) { s in
            rows.append((sqlite3_column_int64(s, 0), String(cString: sqlite3_column_text(s, 1)), String(cString: sqlite3_column_text(s, 2)), Int(sqlite3_column_int64(s, 3))))
        }
        let pinned = (try? items.pinnedAttachmentPaths()) ?? []
        let images = ClipImageStore(root: items.baseDirectory)
        for r in rows where total > clipImageBudget && !pinned.contains(r.path) {
            try run("DELETE FROM clips WHERE id = ?", [.int(r.id)])
            images.remove(r.path)
            images.remove((try? items.deleteClipItems(hashes: [r.hash])) ?? [])
            total -= r.bytes
        }
    }

    /// 剪贴板窗口里删一条：历史行、积累层条目、图片文件一起删
    public func deleteClipItem(id: String) {
        lock.lock(); defer { lock.unlock() }
        guard let item = try? items.item(id: id), item.kind == .clip else { return }
        let images = ClipImageStore(root: items.baseDirectory)
        if let hash = item.extra["hash"] {
            var paths: [String] = []
            try? stepRows("SELECT img_path FROM clips WHERE img_hash = ? AND img_path IS NOT NULL", [.text(hash)]) { paths.append(String(cString: sqlite3_column_text($0, 0))) }
            try? run("DELETE FROM clips WHERE img_hash = ?", [.text(hash)])
            for p in paths { images.remove(p) }
        } else {
            try? run("DELETE FROM clips WHERE text = ? AND img_state = 0", [.text(item.text)])
        }
        images.remove((try? items.delete(id: id)) ?? [])
    }

    // MARK: 片段

    public func snippets() throws -> [SnippetRecord] { try snippetRows(includeDeleted: false) }

    /// 含已删除的（墓碑），给 0.19.0 同步文件夹用
    public func snippetsIncludingDeleted() throws -> [SnippetRecord] { try snippetRows(includeDeleted: true) }

    private func snippetRows(includeDeleted: Bool) throws -> [SnippetRecord] {
        lock.lock(); defer { lock.unlock() }
        var out: [SnippetRecord] = []
        let sql = "SELECT id, title, body, secret, pinned, sort_order, abbr, updated, deleted FROM snippets"
            + (includeDeleted ? "" : " WHERE deleted = 0") + " ORDER BY pinned DESC, sort_order ASC, created ASC"
        try stepRows(sql, []) { s in
            out.append(SnippetRecord(id: String(cString: sqlite3_column_text(s, 0)), title: String(cString: sqlite3_column_text(s, 1)),
                                     body: sqlite3_column_text(s, 2).map { String(cString: $0) } ?? "",
                                     isSecret: sqlite3_column_int64(s, 3) != 0, pinned: sqlite3_column_int64(s, 4) != 0,
                                     order: Int(sqlite3_column_int64(s, 5)),
                                     abbr: sqlite3_column_text(s, 6).map { String(cString: $0) }.flatMap { $0.isEmpty ? nil : $0 },
                                     updated: sqlite3_column_double(s, 7), deleted: sqlite3_column_int64(s, 8) != 0))
        }
        return out
    }

    /// 新增或整行覆盖。调用方（SnippetService）保证密钥片段的 `body` 传空串。
    public func upsertSnippet(_ r: SnippetRecord, at date: Date = Date()) throws {
        lock.lock(); defer { lock.unlock() }
        let exists = try scalarInt("SELECT COUNT(*) FROM snippets WHERE id = ?", [.text(r.id)])
        let stamp = date.timeIntervalSince1970
        if exists > 0 {
            try run("UPDATE snippets SET title = ?, body = ?, secret = ?, pinned = ?, sort_order = ?, abbr = ?, updated = ?, deleted = ? WHERE id = ?",
                    [.text(r.title), .text(r.body), .int(r.isSecret ? 1 : 0), .int(r.pinned ? 1 : 0), .int(Int64(r.order)),
                     .optText(r.abbr), .real(stamp), .int(r.deleted ? 1 : 0), .text(r.id)])
        } else {
            try run("INSERT INTO snippets (id, title, body, secret, pinned, sort_order, created, abbr, updated, deleted) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                    [.text(r.id), .text(r.title), .text(r.body), .int(r.isSecret ? 1 : 0), .int(r.pinned ? 1 : 0),
                     .int(Int64(r.order)), .real(stamp), .optText(r.abbr), .real(stamp), .int(r.deleted ? 1 : 0)])
        }
    }

    /// 软删：行留着当墓碑（0.19.0 同步要传播删除），正文和缩写清掉，列表与展开都不再看见它
    public func deleteSnippet(id: String, at date: Date = Date()) throws {
        lock.lock(); defer { lock.unlock() }
        try run("UPDATE snippets SET deleted = 1, body = '', abbr = NULL, updated = ? WHERE id = ?", [.real(date.timeIntervalSince1970), .text(id)])
    }

    public func setSnippetOrder(_ ids: [String]) throws {
        lock.lock(); defer { lock.unlock() }
        for (i, id) in ids.enumerated() { try run("UPDATE snippets SET sort_order = ? WHERE id = ?", [.int(Int64(i)), .text(id)]) }
    }

    /// 卡 19：同步用——按给定的全部字段写入（含 updated / deleted），不改时间戳。有就覆盖，没有就新增。
    public func putSnippetRaw(_ r: SnippetRecord) throws {
        lock.lock(); defer { lock.unlock() }
        let exists = try scalarInt("SELECT COUNT(*) FROM snippets WHERE id = ?", [.text(r.id)])
        if exists > 0 {
            try run("UPDATE snippets SET title = ?, body = ?, secret = ?, pinned = ?, sort_order = ?, abbr = ?, updated = ?, deleted = ? WHERE id = ?",
                    [.text(r.title), .text(r.body), .int(r.isSecret ? 1 : 0), .int(r.pinned ? 1 : 0), .int(Int64(r.order)),
                     .optText(r.abbr), .real(r.updated), .int(r.deleted ? 1 : 0), .text(r.id)])
        } else {
            try run("INSERT INTO snippets (id, title, body, secret, pinned, sort_order, created, abbr, updated, deleted) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                    [.text(r.id), .text(r.title), .text(r.body), .int(r.isSecret ? 1 : 0), .int(r.pinned ? 1 : 0),
                     .int(Int64(r.order)), .real(r.updated), .optText(r.abbr), .real(r.updated), .int(r.deleted ? 1 : 0)])
        }
    }
}
