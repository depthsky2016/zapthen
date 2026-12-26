import Foundation
import SQLite3
import ItemsCore

// 0.71.0 剪贴板标签：给记录分组，带标签的一直留着。
// 标签的名字、颜色、先后在 `clip_tags` 表里；哪条记录有哪些标签，记在条目表早就有的 `tags` 列（一直空着没用过）里，存名字。
// 老库只多一张空表，原来的记录一条不动；退回旧版也照样打得开（旧版不认识这张表，也不读 tags）。
// 只存本机：剪贴板条目不进同步和云盘；进不进得来由原有的隐私规则决定，标签不改那一层。

public enum ClipTagColor: String, CaseIterable, Sendable {
    case red, orange, yellow, green, blue, purple, gray
    public var title: String {
        switch self {
        case .red: L("红"); case .orange: L("橙"); case .yellow: L("黄"); case .green: L("绿"); case .blue: L("蓝"); case .purple: L("紫"); case .gray: L("灰")
        }
    }
}

public struct ClipTag: Identifiable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var color: ClipTagColor
    /// 此刻有几条记录带着它
    public var count: Int

    public static let maxNameLength = 24, limit = 30
    static func clean(_ raw: String) -> String {
        String(raw.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(maxNameLength))
    }
}

public enum ClipTagProblem: Error, Equatable, Sendable { case empty, duplicate, full }

extension Store {
    func createClipTagTable() throws {
        try exec("CREATE TABLE IF NOT EXISTS clip_tags (id TEXT PRIMARY KEY, name TEXT NOT NULL, color TEXT NOT NULL, sort_order INTEGER NOT NULL DEFAULT 0, created REAL NOT NULL)")
        // 淘汰历史时每次都要问「哪些带标签」：只索引带标签的那几条，历史再多也不变慢
        try exec("CREATE INDEX IF NOT EXISTS idx_items_tagged ON items(kind) WHERE tags <> '[]'")
    }

    public func clipTags() throws -> [ClipTag] {
        lock.lock(); defer { lock.unlock() }
        var counts: [String: Int] = [:]
        try stepRows("SELECT j.value, COUNT(*) FROM items, json_each(items.tags) AS j WHERE items.kind = 'clip' AND items.tags <> '[]' GROUP BY j.value", []) { s in
            if let n = sqlite3_column_text(s, 0) { counts[String(cString: n)] = Int(sqlite3_column_int64(s, 1)) }
        }
        var out: [ClipTag] = []
        try stepRows("SELECT id, name, color FROM clip_tags ORDER BY sort_order ASC, created ASC", []) { s in
            let name = String(cString: sqlite3_column_text(s, 1))
            out.append(ClipTag(id: String(cString: sqlite3_column_text(s, 0)), name: name,
                               color: ClipTagColor(rawValue: String(cString: sqlite3_column_text(s, 2))) ?? .gray, count: counts[name] ?? 0))
        }
        return out
    }

    private func checkName(_ raw: String, except id: String?) throws -> String {
        let name = ClipTag.clean(raw)
        if name.isEmpty { throw ClipTagProblem.empty }
        if try clipTags().contains(where: { $0.id != id && $0.name.compare(name, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame }) { throw ClipTagProblem.duplicate }
        return name
    }

    /// 新建一个标签，排在最后。color 不给就取还没用过的第一种颜色
    @discardableResult
    public func addClipTag(name raw: String, color: ClipTagColor? = nil, at date: Date = Date()) throws -> ClipTag {
        lock.lock(); defer { lock.unlock() }
        let name = try checkName(raw, except: nil)
        let have = try clipTags()
        guard have.count < ClipTag.limit else { throw ClipTagProblem.full }
        let used = Set(have.map(\.color))
        let c = color ?? ClipTagColor.allCases.first { !used.contains($0) } ?? ClipTagColor.allCases[have.count % ClipTagColor.allCases.count]
        let id = UUID().uuidString
        try run("INSERT INTO clip_tags (id, name, color, sort_order, created) VALUES (?, ?, ?, (SELECT COALESCE(MAX(sort_order), 0) + 1 FROM clip_tags), ?)",
                [.text(id), .text(name), .text(c.rawValue), .real(date.timeIntervalSince1970)])
        return ClipTag(id: id, name: name, color: c, count: 0)
    }

    /// 改名、换颜色。改名时带着它的记录一起改，在一个事务里
    public func updateClipTag(id: String, name raw: String, color: ClipTagColor) throws {
        lock.lock(); defer { lock.unlock() }
        guard let old = try clipTags().first(where: { $0.id == id }) else { return }
        let name = try checkName(raw, except: id)
        try transaction {
            try run("UPDATE clip_tags SET name = ?, color = ? WHERE id = ?", [.text(name), .text(color.rawValue), .text(id)])
            if name != old.name { try rewriteTags(having: old.name) { $0.map { $0 == old.name ? name : $0 } } }
        }
    }

    /// 删标签：记录留着，只是不再带它；之后照常按保留期清理
    public func deleteClipTag(id: String) throws {
        lock.lock(); defer { lock.unlock() }
        guard let old = try clipTags().first(where: { $0.id == id }) else { return }
        try transaction {
            try run("DELETE FROM clip_tags WHERE id = ?", [.text(id)])
            try rewriteTags(having: old.name) { $0.filter { $0 != old.name } }
        }
    }

    public func setClipTagOrder(_ ids: [String]) throws {
        lock.lock(); defer { lock.unlock() }
        try transaction { for (i, id) in ids.enumerated() { try run("UPDATE clip_tags SET sort_order = ? WHERE id = ?", [.int(Int64(i + 1)), .text(id)]) } }
    }

    /// 给几条剪贴板记录加上 / 去掉一个标签
    public func setClipTag(_ name: String, on: Bool, itemIDs: [String]) throws {
        lock.lock(); defer { lock.unlock() }
        try transaction {
            for id in itemIDs {
                guard let item = try items.item(id: id), item.kind == .clip, item.tags.contains(name) != on else { continue }
                try writeTags(on ? item.tags + [name] : item.tags.filter { $0 != name }, id: id)
            }
        }
    }

    /// 带标签的有几条（清空历史时留下它们）
    public func taggedClipCount() throws -> Int {
        lock.lock(); defer { lock.unlock() }
        return Int(try scalarInt("SELECT COUNT(*) FROM items WHERE kind = 'clip' AND tags <> '[]'", []))
    }

    /// `clips` 历史表里对应着带标签条目的那些行：淘汰和清空时跳过
    static let clipIsTagged = """
    ((img_state = 0 AND text IN (SELECT text FROM items WHERE kind = 'clip' AND tags <> '[]' AND json_extract(extra, '$.hash') IS NULL))
     OR (img_hash IS NOT NULL AND img_hash IN (SELECT json_extract(extra, '$.hash') FROM items WHERE kind = 'clip' AND tags <> '[]' AND json_extract(extra, '$.hash') IS NOT NULL)))
    """

    private func writeTags(_ tags: [String], id: String) throws {
        let json = String(data: try JSONEncoder().encode(tags), encoding: .utf8) ?? "[]"
        try run("UPDATE items SET tags = ? WHERE id = ?", [.text(json), .text(id)])
    }

    private func rewriteTags(having name: String, _ change: ([String]) -> [String]) throws {
        var hits: [(String, [String])] = []
        try stepRows("SELECT id, tags FROM items WHERE kind = 'clip' AND tags <> '[]' AND EXISTS (SELECT 1 FROM json_each(items.tags) WHERE value = ?)", [.text(name)]) { s in
            let tags = sqlite3_column_text(s, 1).flatMap { try? JSONDecoder().decode([String].self, from: Data(String(cString: $0).utf8)) } ?? []
            hits.append((String(cString: sqlite3_column_text(s, 0)), tags))
        }
        for (id, tags) in hits { try writeTags(change(tags), id: id) }
    }

    private func transaction(_ body: () throws -> Void) throws {
        try exec("BEGIN IMMEDIATE")
        do { try body(); try exec("COMMIT") } catch { try? exec("ROLLBACK"); throw error }
    }
}
