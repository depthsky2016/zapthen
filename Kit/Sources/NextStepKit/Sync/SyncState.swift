import Foundation
import SQLite3

// 卡 19：同步引擎记在本机库里的两张小表。
// sync_state：每条记录"上次同步时的样子"（内容哈希 + 版本 + 作者当时的基线版本 + 是不是墓碑）；本地现状和它比，就知道哪些是新改的、哪些是删掉的。
// sync_files：别的 Mac 的每个日志文件读到第几个字节。
// 两张表只在打开同步后才有行；关着同步时是空表，不影响任何功能。

struct SyncStateRow: Equatable {
    var table: String
    var id: String
    var hash: String
    var version: SyncVersion
    var base: String?
    var deleted: Bool
}

extension Store {
    func createSyncTables() throws {
        try exec("""
        CREATE TABLE IF NOT EXISTS sync_state (
            tbl TEXT NOT NULL,
            id TEXT NOT NULL,
            hash TEXT NOT NULL,
            ver TEXT NOT NULL,
            base TEXT,
            deleted INTEGER NOT NULL DEFAULT 0,
            PRIMARY KEY (tbl, id)
        )
        """)
        try exec("""
        CREATE TABLE IF NOT EXISTS sync_files (
            dev TEXT NOT NULL,
            file TEXT NOT NULL,
            off INTEGER NOT NULL DEFAULT 0,
            PRIMARY KEY (dev, file)
        )
        """)
    }

    func syncStateRows() -> [SyncStateRow] {
        lock.lock(); defer { lock.unlock() }
        var out: [SyncStateRow] = []
        try? stepRows("SELECT tbl, id, hash, ver, base, deleted FROM sync_state", []) { s in
            func str(_ i: Int32) -> String? { sqlite3_column_text(s, i).map { String(cString: $0) } }
            guard let v = SyncVersion(text: str(3) ?? "") else { return }
            out.append(SyncStateRow(table: str(0) ?? "", id: str(1) ?? "", hash: str(2) ?? "", version: v, base: str(4), deleted: sqlite3_column_int64(s, 5) != 0))
        }
        return out
    }

    func putSyncState(_ r: SyncStateRow) {
        lock.lock(); defer { lock.unlock() }
        try? run("""
        INSERT INTO sync_state (tbl, id, hash, ver, base, deleted) VALUES (?, ?, ?, ?, ?, ?)
        ON CONFLICT(tbl, id) DO UPDATE SET hash = excluded.hash, ver = excluded.ver, base = excluded.base, deleted = excluded.deleted
        """, [.text(r.table), .text(r.id), .text(r.hash), .text(r.version.text), .optText(r.base), .int(r.deleted ? 1 : 0)])
    }

    func deleteSyncState(table: String, id: String) {
        lock.lock(); defer { lock.unlock() }
        try? run("DELETE FROM sync_state WHERE tbl = ? AND id = ?", [.text(table), .text(id)])
    }

    func syncFileOffsets() -> [String: Int64] {
        lock.lock(); defer { lock.unlock() }
        var out: [String: Int64] = [:]
        try? stepRows("SELECT dev, file, off FROM sync_files", []) { s in
            out[String(cString: sqlite3_column_text(s, 0)) + "/" + String(cString: sqlite3_column_text(s, 1))] = sqlite3_column_int64(s, 2)
        }
        return out
    }

    func setSyncFileOffset(device: String, file: String, offset: Int64) {
        lock.lock(); defer { lock.unlock() }
        try? run("""
        INSERT INTO sync_files (dev, file, off) VALUES (?, ?, ?) ON CONFLICT(dev, file) DO UPDATE SET off = excluded.off
        """, [.text(device), .text(file), .int(offset)])
    }

    func dropSyncFileOffsets(device: String, keeping files: Set<String>) {
        lock.lock(); defer { lock.unlock() }
        var stale: [String] = []
        try? stepRows("SELECT file FROM sync_files WHERE dev = ?", [.text(device)]) { s in
            let f = String(cString: sqlite3_column_text(s, 0))
            if !files.contains(f) { stale.append(f) }
        }
        for f in stale { try? run("DELETE FROM sync_files WHERE dev = ? AND file = ?", [.text(device), .text(f)]) }
    }

    /// 换了同步位置或关掉同步重开：忘掉"上次同步时的样子"和读到哪，下一轮按首次处理
    public func resetSyncState() {
        lock.lock(); defer { lock.unlock() }
        try? run("DELETE FROM sync_state", [])
        try? run("DELETE FROM sync_files", [])
    }

    public func syncStateCount() -> Int {
        lock.lock(); defer { lock.unlock() }
        return Int((try? scalarInt("SELECT COUNT(*) FROM sync_state")) ?? 0)
    }
}
