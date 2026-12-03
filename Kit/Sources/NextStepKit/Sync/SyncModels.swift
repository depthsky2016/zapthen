import Foundation
import CryptoKit

// 卡 19（0.19.0）：同步文件夹。这个文件是日志里一行的形状：JSON 值、版本号、变更记录。
// 格式全文见 docs/sync-format.md。这里没有任何系统调用，纯数据。

/// 日志里的任意 JSON 值。Codable，键排序后输出，同一个值永远编码成同一串字节（算哈希用）。
public enum JSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else if let v = try? c.decode([String: JSONValue].self) { self = .object(v) }
        else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "unsupported JSON value") }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }

    public var stringValue: String? { if case .string(let v) = self { return v }; return nil }
    public var boolValue: Bool? { if case .bool(let v) = self { return v }; return nil }
    public var numberValue: Double? { if case .number(let v) = self { return v }; return nil }
    public var arrayValue: [JSONValue]? { if case .array(let v) = self { return v }; return nil }
    public var objectValue: [String: JSONValue]? { if case .object(let v) = self { return v }; return nil }
    public var stringArray: [String]? {
        guard let a = arrayValue else { return nil }
        let s = a.compactMap(\.stringValue)
        return s.count == a.count ? s : nil
    }
    public subscript(key: String) -> JSONValue? { objectValue?[key] }

    /// 稳定的字节串：键排序、不转义斜杠
    public var canonical: Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? enc.encode(self)) ?? Data()
    }

    public var digest: String { SHA256.hash(data: canonical).map { String(format: "%02x", $0) }.joined() }

    /// 任意可编码值 → JSONValue
    public static func of<T: Encodable>(_ v: T) -> JSONValue? {
        guard let d = try? JSONEncoder().encode(v) else { return nil }
        return try? JSONDecoder().decode(JSONValue.self, from: d)
    }

    public func decoded<T: Decodable>(_ t: T.Type) -> T? { try? JSONDecoder().decode(t, from: canonical) }
}

/// 一条记录的版本：改动时间 + 设备 UUID。比大小就是"后写赢"，时间戳相同时按设备 UUID 定序。
public struct SyncVersion: Equatable, Comparable, Sendable {
    public var u: Double
    public var d: String
    public init(u: Double, d: String) { self.u = (u * 1000).rounded() / 1000; self.d = d }

    public static func < (a: SyncVersion, b: SyncVersion) -> Bool { a.u != b.u ? a.u < b.u : a.d < b.d }

    /// 写进库和日志的字符串形式 `1793000000.123|<uuid>`
    public var text: String { String(format: "%.3f", u) + "|" + d }

    public init?(text: String) {
        guard let bar = text.firstIndex(of: "|"), let u = Double(text[..<bar]) else { return nil }
        self.init(u: u, d: String(text[text.index(after: bar)...]))
    }
}

public enum SyncTable: String, CaseIterable, Sendable {
    case snippet, entry, setting, action, note, excerpt
}

/// 日志里的一行
public struct SyncOp: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case upsert, delete }
    /// 格式版本；读到比自己新的行就跳过
    public var v: Int
    public var t: String
    public var id: String
    public var op: Kind
    public var u: Double
    public var d: String
    /// 作者改之前看到的版本（`SyncVersion.text`）；判断"是在我这份的基础上改的"还是"两边各改各的"
    public var b: String?
    public var data: JSONValue?

    public static let currentFormat = 1

    public init(t: SyncTable, id: String, op: Kind, version: SyncVersion, base: String?, data: JSONValue?) {
        self.v = Self.currentFormat; self.t = t.rawValue; self.id = id; self.op = op; self.u = version.u; self.d = version.d; self.b = base; self.data = data
    }

    public var version: SyncVersion { SyncVersion(u: u, d: d) }
    public var table: SyncTable? { SyncTable(rawValue: t) }

    public func line() -> Data? {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard var d = try? enc.encode(self) else { return nil }
        d.append(0x0A)
        return d
    }
}

/// 一台 Mac 的名片 `device.json`
public struct SyncDeviceCard: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var app: String
    public var format: Int
    /// 这台 Mac 上次同步时的笔记 / 片段 / 摘录条数（新装时「找到你之前存的 N 条笔记、M 个片段」读它；没变不重写）
    public var notes: Int?
    public var snippets: Int?
    public var excerpts: Int?
}

/// 同步失败的原因（设置页显示一行提示，遥测只记这个枚举）
public enum SyncFailure: String, Sendable {
    case folderMissing = "folder_missing"
    case notWritable = "not_writable"
    case other
}

/// 一次同步的结果
public struct SyncReport: Equatable, Sendable {
    public var ok = true
    public var failure: SyncFailure?
    public var wroteOps = 0
    public var appliedOps = 0
    public var otherDevices = 0
    /// 其他 Mac 的名字（设置页显示「已和 某某 保持一致」）
    public var otherDeviceNames: [String] = []
    /// 这台 Mac 是不是「写人能读的文件」的那一台（有几台 Mac 时只让一台写，免得云盘里出现冲突副本）
    public var isWriter = true
    /// 这一轮重写 / 新写的人能读的文件数
    public var mirrorWritten = 0
    /// 这一轮从别的 Mac 合并进来的新片段 / 新笔记 / 新摘录（本地原来没有的）
    public var mergedSnippets = 0
    public var mergedNotes = 0
    public var conflictCopies = 0
    /// 这是不是打开同步后的第一轮
    public var firstRun = false
    /// 还有文件在云盘里没下载 / 附件还没到，下一轮再读
    public var waiting = 0
    public var skippedLines = 0
    /// 卡 53：别的 Mac 发来、但它那个版本根本看不到这条记录的删除（回声），没有照做
    public var ignoredDeletes = 0
    public init() {}
}
