import Foundation

// 0.31.0（卡 31）：健康提醒与一次性提醒的本机存储。
// 一个 JSON 文件（Application Support/Zapthen/health.json），保留 90 天，设置里可清除。
// **不进「存到云盘」同步**：CloudMirror 只镜像条目库里的笔记 / 摘录 / 片段 / 常驻快捷方式，这个文件不在它的范围里，也不写任何云盘目录。
// 单测一律传临时目录。

public struct HealthFile: Codable, Equatable, Sendable {
    public var settings = HealthSettings()
    public var memory: [String: RuleMemory] = [:]
    public var days: [HealthDay] = []
    public var later: [LaterReminder] = []
    /// 手动「暂停提醒 1 小时」的截止时间
    public var pausedUntil: Date?
    /// 0.52.0：前一天的汇总（遥测 health_day）已经报到哪一天
    public var dayReported: String?
    /// 0.53.1（卡 58）：各条规则的计时累计 + 最后一次 tick 的时间，重启后读回
    public var timing: TimingState?
    /// 0.54.0：提醒体系的版本。旧版把「没响应」算成躲避，自动放宽过间隔；升到 1 时清掉一次
    public var noticeVersion = 0
    public init() {}

    private enum Keys: String, CodingKey { case settings, memory, days, later, pausedUntil, dayReported, timing, noticeVersion }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        settings = (try? c.decodeIfPresent(HealthSettings.self, forKey: .settings)) ?? HealthSettings()
        memory = (try? c.decodeIfPresent([String: RuleMemory].self, forKey: .memory)) ?? [:]
        days = (try? c.decodeIfPresent([HealthDay].self, forKey: .days)) ?? []
        later = (try? c.decodeIfPresent([LaterReminder].self, forKey: .later)) ?? []
        pausedUntil = try? c.decodeIfPresent(Date.self, forKey: .pausedUntil)
        dayReported = try? c.decodeIfPresent(String.self, forKey: .dayReported)
        timing = try? c.decodeIfPresent(TimingState.self, forKey: .timing)
        noticeVersion = (try? c.decodeIfPresent(Int.self, forKey: .noticeVersion)) ?? 0
    }
}

public final class HealthStore {
    public static let fileName = "health.json"
    public let url: URL

    public init(directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        url = directory.appendingPathComponent(Self.fileName)
    }

    /// 真实位置：~/Library/Application Support/Zapthen/health.json
    public static func live() -> HealthStore { HealthStore(directory: AppIdentity.supportDirectory()) }

    public func load() -> HealthFile {
        guard let d = try? Data(contentsOf: url), let f = try? JSONDecoder.health.decode(HealthFile.self, from: d) else { return HealthFile() }
        return f
    }

    public func save(_ f: HealthFile) {
        guard let d = try? JSONEncoder.health.encode(f) else { return }
        try? d.write(to: url, options: .atomic)
    }

    /// 「清除健康记录」：只清每天的记账和放宽 / 询问状态，不动设置，也不动已经排好的一次性提醒
    public func clearHistory() {
        var f = load()
        f.days = []
        f.memory = [:]
        save(f)
    }
}

extension JSONEncoder {
    static var health: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970; e.outputFormatting = [.sortedKeys]; return e }
}
extension JSONDecoder {
    static var health: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970; return d }
}
