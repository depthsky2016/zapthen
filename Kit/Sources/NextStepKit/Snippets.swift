import Foundation
import SQLite3

/// 密钥片段正文的存放处。真实实现是钥匙串（`Credentials`），单测注入内存版。
public protocol SecretVault: AnyObject {
    func get(_ account: String) -> String?
    @discardableResult func set(_ value: String, account: String) -> Bool
    @discardableResult func delete(_ account: String) -> Bool
}

public final class KeychainVault: SecretVault {
    public init() {}
    public func get(_ account: String) -> String? { Credentials.get(account) }
    public func set(_ value: String, account: String) -> Bool { Credentials.set(value, account: account) }
    public func delete(_ account: String) -> Bool { Credentials.delete(account) }
}

public final class MemoryVault: SecretVault {
    public private(set) var items: [String: String] = [:]
    public init() {}
    public func get(_ account: String) -> String? { items[account] }
    public func set(_ value: String, account: String) -> Bool { items[account] = value; return true }
    public func delete(_ account: String) -> Bool { items[account] = nil; return true }
}

/// 常用片段：标题、正文、「这是密钥」。**标了密钥的，正文只进钥匙串**（account `snippet.<id>`），数据库里只有标题。
public final class SnippetService {
    public static func vaultAccount(_ id: String) -> String { "snippet." + id }

    private let store: Store
    private let vault: SecretVault
    public init(store: Store, vault: SecretVault = KeychainVault()) { self.store = store; self.vault = vault }

    public func list() -> [SnippetRecord] { (try? store.snippets()) ?? [] }

    /// 有缩写的片段（给展开引擎）
    public func abbreviations() -> [AbbrEntry] { list().compactMap { r in r.abbr.map { AbbrEntry(id: r.id, abbr: $0) } } }

    /// 编辑页用：这条缩写和别的片段冲不冲突（selfID = 正在编辑的那条，不和自己比）
    public func abbrProblem(_ abbr: String, selfID: String?) -> SnippetAbbr.Problem? {
        SnippetAbbr.validate(abbr, others: list().filter { $0.id != selfID }.compactMap { r in r.abbr.map { (r.title, $0) } })
    }

    /// 片段增删改之后发出，展开引擎据此重读缩写表（只带"变了"这个事实，不带内容）
    public static let didChange = Notification.Name("zapthenSnippetsDidChange")
    private func changed() { NotificationCenter.default.post(name: Self.didChange, object: nil) }

    /// 新增。返回 nil = 写入失败（钥匙串拒绝时不留半条）。
    @discardableResult
    public func add(title: String, body: String, isSecret: Bool, pinned: Bool = false, abbr: String? = nil) -> SnippetRecord? {
        let id = UUID().uuidString.lowercased()
        let order = (list().map(\.order).max() ?? -1) + 1
        let a = abbr.map(SnippetAbbr.normalize).flatMap { $0.isEmpty ? nil : $0 }
        if let a, abbrProblem(a, selfID: nil) != nil { return nil }
        let rec = SnippetRecord(id: id, title: title, body: isSecret ? "" : body, isSecret: isSecret, pinned: pinned, order: order, abbr: a)
        if isSecret, !vault.set(body, account: Self.vaultAccount(id)) { return nil }
        do { try store.upsertSnippet(rec) } catch { if isSecret { vault.delete(Self.vaultAccount(id)) }; return nil }
        changed()
        return rec
    }

    /// 改标题 / 正文 / 密钥开关。`body` 为 nil = 正文不改（密钥片段编辑时留空）。
    /// 密钥开关切换时正文在数据库与钥匙串之间搬家，不在数据库里留明文。
    @discardableResult
    public func update(id: String, title: String, body: String?, isSecret: Bool, pinned: Bool, abbr: String?? = .none) -> Bool {
        guard let old = list().first(where: { $0.id == id }) else { return false }
        var rec = old
        rec.title = title; rec.pinned = pinned; rec.isSecret = isSecret
        if let newAbbr = abbr {                                  // .none = 不改；.some(nil) = 清掉缩写
            let a = newAbbr.map(SnippetAbbr.normalize).flatMap { $0.isEmpty ? nil : $0 }
            if let a, abbrProblem(a, selfID: id) != nil { return false }
            rec.abbr = a
        }
        let current = body ?? self.body(of: old) ?? ""
        if isSecret {
            if body != nil || !old.isSecret { guard vault.set(current, account: Self.vaultAccount(id)) else { return false } }
            rec.body = ""
        } else {
            vault.delete(Self.vaultAccount(id))
            rec.body = current
        }
        let ok = (try? store.upsertSnippet(rec)) != nil
        if ok { changed() }
        return ok
    }

    public func delete(id: String) {
        vault.delete(Self.vaultAccount(id))
        try? store.deleteSnippet(id: id)
        changed()
    }

    public func setPinned(id: String, _ pinned: Bool) {
        guard var rec = list().first(where: { $0.id == id }) else { return }
        rec.pinned = pinned
        try? store.upsertSnippet(rec)
        changed()
    }

    /// 拖动排序后的全量顺序
    public func reorder(_ ids: [String]) { try? store.setSnippetOrder(ids); changed() }

    /// 取出可以贴的正文：密钥片段读钥匙串（读不到返回 nil）
    public func body(of rec: SnippetRecord) -> String? {
        rec.isSecret ? vault.get(Self.vaultAccount(rec.id)) : rec.body
    }
}

/// 从 Shotbox 导入片段。只读：先把库连同 -wal / -shm 复制到临时目录，再用只读方式打开副本，不碰对方的文件。
public enum ShotboxImport {
    public static var defaultDatabase: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Shotbox/shotbox.db")
    }

    public struct Report: Equatable, Sendable {
        public var imported = 0
        public var skippedDuplicate = 0
        public var markedSecret = 0
        public var failed = false
        /// 失败原因（诊断日志与设置页提示用，不含片段内容）：no-database / copy-failed / open-failed / query-failed / write-failed
        public var failure: String?
    }

    struct Row { var title: String; var body: String; var pinned: Bool }

    /// 已有「标题 + 非密钥正文」相同的片段，或同标题的密钥片段，算重复，跳过（可重复点导入）。
    @discardableResult
    public static func run(from database: URL = defaultDatabase, into service: SnippetService) -> Report {
        var report = Report()
        Log.info("import", "Shotbox 导入开始 库\(FileManager.default.fileExists(atPath: database.path) ? "存在" : "不存在")")
        let read = readRows(database)
        guard case .success(let rows) = read else {
            if case .failure(let why) = read { report.failure = why.rawValue }
            report.failed = true
            Log.error("import", "Shotbox 导入失败 原因=\(report.failure ?? "?")")
            return report
        }
        let existing = service.list()
        for row in rows {
            let secret = ClipPrivacy.classify(row.body) == .secret || ClipPrivacy.classify(row.body) == .card
            let title = row.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? String(row.body.prefix(24)) : row.title
            if existing.contains(where: { $0.title == title && ($0.isSecret || $0.body == row.body) }) {
                report.skippedDuplicate += 1
                continue
            }
            if service.add(title: title, body: row.body, isSecret: secret, pinned: row.pinned) != nil {
                report.imported += 1
                if secret { report.markedSecret += 1 }
            } else { report.failed = true; report.failure = "write-failed" }
        }
        Log.info("import", "Shotbox 导入结束 读到=\(rows.count) 导入=\(report.imported) 其中密钥=\(report.markedSecret) 重复跳过=\(report.skippedDuplicate) 写入失败=\(report.failure == nil ? "无" : "有")")
        return report
    }

    enum ReadFailure: String, Error { case noDatabase = "no-database", copyFailed = "copy-failed", openFailed = "open-failed", queryFailed = "query-failed" }

    /// 🔴 打开的是**我们自己的临时副本**，用读写方式：Shotbox 是 WAL 库，Shotbox 没开着库时目录里没有 -shm，
    /// 只读打开一个没有 -shm 的 WAL 库会在第一条查询报 SQLITE_CANTOPEN（0.10.0 build 22 真机「点了导入没反应」的根因）。
    /// 源文件只被复制（读），从不打开。
    static func readRows(_ database: URL) -> Result<[Row], ReadFailure> {
        let fm = FileManager.default
        guard fm.fileExists(atPath: database.path) else { return .failure(.noDatabase) }
        let tmp = fm.temporaryDirectory.appendingPathComponent("zapthen-shotbox-import-\(UUID().uuidString)", isDirectory: true)
        guard (try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)) != nil else { return .failure(.copyFailed) }
        defer { try? fm.removeItem(at: tmp) }
        let copy = tmp.appendingPathComponent("shotbox.db")
        for suffix in ["", "-wal", "-shm"] {
            let src = URL(fileURLWithPath: database.path + suffix)
            if fm.fileExists(atPath: src.path) { try? fm.copyItem(at: src, to: URL(fileURLWithPath: copy.path + suffix)) }
        }
        guard fm.fileExists(atPath: copy.path) else { return .failure(.copyFailed) }
        var db: OpaquePointer?
        guard sqlite3_open_v2(copy.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let db else {
            sqlite3_close(db)
            return .failure(.openFailed)
        }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT title, body, pinned FROM snippets ORDER BY pinned DESC, id ASC", -1, &stmt, nil) == SQLITE_OK, let stmt else {
            Log.error("import", "Shotbox 查询失败 sqlite=\(sqlite3_extended_errcode(db)) \(String(cString: sqlite3_errmsg(db)))")
            return .failure(.queryFailed)
        }
        defer { sqlite3_finalize(stmt) }
        var rows: [Row] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let body = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
            guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            rows.append(Row(title: sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? "", body: body,
                            pinned: sqlite3_column_int64(stmt, 2) != 0))
        }
        return .success(rows)
    }
}
