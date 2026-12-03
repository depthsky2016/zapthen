import Foundation

// 0.36.0（卡 36）底座 B9 之三：用户列表容器。
// 后面的模块都有「用户自己维护的一张列表」（网站、自选、到价规则、倒数日）。以前各起一个 JSON 或塞 UserDefaults 大 JSON，容错、原子写、损坏处理各写各的。
// 现在一张列表 = 一个 `UserListStore<Item>`，放在 `~/Library/Application Support/Zapthen/<列表名>.json`：
//   - 带版本号：文件版本比当前低，交给 `migrate` 升到当前；比当前高（降级回旧版）也不丢，原样保留并保持高版本号；
//   - 逐条容错解码：认不出的条目（新版本多出的字段 / 种类）**原样保留不丢**，下次保存时写回去（参照 `PinnedEntryStore`）；
//   - 原子写；整份文件坏了（不是合法 JSON / 形状不对）改名成 `<列表名>.json.corrupt-<时间>` 保留，从空列表重新开始；
//   - 测试注入临时目录；并发读改写安全（`update` 在锁里读—改—写）；
//   - 本机 / 云盘标记：本卡只有「本机」实现，`.cloud` 留接口（设计第七节第 2 条：新列表一律只存本机）。选了 `.cloud` 现在不可用，读写都是空操作。
// 健康（`health.json`）、文件架（`文件架/index.json`）各自的存储不动。

public enum ListStorage: String, Sendable {
    case local
    /// 留接口：以后要跨 Mac 同步时实现。现在 `isAvailable == false`，读写都不做事
    case cloud
}

public final class UserListStore<Item: Codable & Sendable>: @unchecked Sendable {
    public let name: String
    /// 当前代码认的版本号
    public let version: Int
    public let storage: ListStorage
    public let fileURL: URL

    /// 把旧版本文件里的原始条目升到当前版本：参数是文件里的版本号和原始条目，返回升级后的原始条目
    public typealias Migrate = @Sendable (_ fromVersion: Int, _ items: [[String: Any]]) -> [[String: Any]]

    private let lock = NSLock()
    private let migrate: Migrate

    /// `directory` 默认是 `~/Library/Application Support/Zapthen/`；测试传临时目录
    public init(name: String, version: Int = 1, storage: ListStorage = .local, directory: URL? = nil, migrate: @escaping Migrate = { _, items in items }) {
        self.name = name; self.version = version; self.storage = storage; self.migrate = migrate
        self.fileURL = (directory ?? AppIdentity.supportDirectory()).appendingPathComponent("\(name).json")
    }

    public var isAvailable: Bool { storage == .local }

    // MARK: 读

    /// 认得的条目（按文件里的顺序）
    public func load() -> [Item] {
        lock.lock(); defer { lock.unlock() }
        return read().known
    }

    /// 认不出、被原样保留的条目数
    public var unknownCount: Int {
        lock.lock(); defer { lock.unlock() }
        return read().unknown.count
    }

    // MARK: 写

    /// 整份换掉认得的条目；认不出的条目原样保留，排在后面
    public func save(_ items: [Item]) {
        update { $0 = items }
    }

    /// 在锁里读—改—写：并发调用不会互相覆盖
    @discardableResult
    public func update(_ change: (inout [Item]) -> Void) -> [Item] {
        lock.lock(); defer { lock.unlock() }
        guard isAvailable else { return [] }
        let cur = read()
        var items = cur.known
        change(&items)
        write(known: items, unknown: cur.unknown, fileVersion: cur.fileVersion)
        return items
    }

    // MARK: 文件

    private struct Parsed { var known: [Item]; var unknown: [[String: Any]]; var fileVersion: Int }

    private func read() -> Parsed {
        guard isAvailable, let data = try? Data(contentsOf: fileURL) else { return Parsed(known: [], unknown: [], fileVersion: version) }
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let raw = obj["items"] as? [Any] else {
            quarantine()
            return Parsed(known: [], unknown: [], fileVersion: version)
        }
        let fileVersion = (obj["version"] as? Int) ?? 1
        var objects = raw.compactMap { $0 as? [String: Any] }
        if fileVersion < version { objects = migrate(fileVersion, objects) }
        var known: [Item] = [], unknown: [[String: Any]] = []
        for o in objects {
            if let d = try? JSONSerialization.data(withJSONObject: o), let item = try? JSONDecoder().decode(Item.self, from: d) { known.append(item) } else { unknown.append(o) }
        }
        return Parsed(known: known, unknown: unknown, fileVersion: max(fileVersion, version))
    }

    private func write(known: [Item], unknown: [[String: Any]], fileVersion: Int) {
        var objects: [Any] = known.compactMap { (try? JSONEncoder().encode($0)).flatMap { try? JSONSerialization.jsonObject(with: $0) } }
        objects += unknown
        let doc: [String: Any] = ["version": max(fileVersion, version), "storage": storage.rawValue, "items": objects]
        guard let d = try? JSONSerialization.data(withJSONObject: doc, options: [.sortedKeys]) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: fileURL, options: .atomic)
    }

    /// 整份文件坏了：改名保留（和 `actions.json` 一样），不删
    private func quarantine() {
        let stamp = Int(Date().timeIntervalSince1970)
        var target = fileURL.deletingLastPathComponent().appendingPathComponent("\(name).json.corrupt-\(stamp)")
        var n = 1
        while FileManager.default.fileExists(atPath: target.path) { n += 1; target = fileURL.deletingLastPathComponent().appendingPathComponent("\(name).json.corrupt-\(stamp)-\(n)") }
        try? FileManager.default.moveItem(at: fileURL, to: target)
    }
}
