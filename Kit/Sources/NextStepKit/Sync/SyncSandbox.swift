import Foundation
import ItemsCore

/// 卡 19：模拟"一台 Mac"的夹具——自己的数据库、自己的 UserDefaults 套件、内存钥匙串、自己的 actions.json、自己的时钟。
/// 单测和 `--sync-selftest` 共用：全部落在临时目录里，不碰真实数据库、真实钥匙串、真实云盘目录。
public final class SyncSandbox {
    public let dir: URL
    public let store: Store
    public let defaults: UserDefaults
    public let vault = MemoryVault()
    public let actionStore: ActionConfigStore
    public let deviceID: String
    public let name: String
    public var clock: Date
    public let snippets: SnippetService
    private let suite: String
    private let rolloverBytes: Int

    public init(name: String, deviceID: String, base: URL, clock: Date = Date(timeIntervalSince1970: 1_793_000_000), rolloverBytes: Int = 2_000_000) throws {
        self.name = name; self.deviceID = deviceID; self.clock = clock; self.rolloverBytes = rolloverBytes
        dir = base.appendingPathComponent("mac-" + name, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try Store(path: dir.appendingPathComponent("zapthen.sqlite").path)
        suite = "zapthen.sync.sandbox." + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)!
        actionStore = ActionConfigStore(url: dir.appendingPathComponent("actions.json"))
        snippets = SnippetService(store: store, vault: vault)
    }

    public var env: SyncEnvironment {
        SyncEnvironment(store: store, defaults: defaults, vault: vault, actionStore: actionStore, deviceID: deviceID, deviceName: name,
                        appVersion: "sandbox", now: { [unowned self] in self.clock }, rolloverBytes: rolloverBytes)
    }

    public func engine(location: URL) -> SyncEngine { SyncEngine(env: env, location: location) }

    public func advance(_ seconds: TimeInterval = 10) { clock = clock.addingTimeInterval(seconds) }

    /// 只清 UserDefaults 套件。临时目录由调用方在这个对象释放（数据库连接关掉）之后再删，免得 SQLite 报"文件在使用中被删除"
    public func cleanup() {
        defaults.removePersistentDomain(forName: suite)
    }

    // MARK: 造数据（时间戳走本机时钟，结果可重复）

    @discardableResult
    public func addSnippet(id: String, title: String, body: String, secret: Bool = false, abbr: String? = nil, order: Int = 0) -> SnippetRecord {
        let r = SnippetRecord(id: id, title: title, body: secret ? "" : body, isSecret: secret, pinned: true, order: order, abbr: abbr)
        if secret { vault.set(body, account: SnippetService.vaultAccount(id)) }
        try? store.upsertSnippet(r, at: clock)
        return r
    }

    public func editSnippetBody(id: String, body: String) {
        guard var r = (try? store.snippets())?.first(where: { $0.id == id }) else { return }
        r.body = body
        try? store.upsertSnippet(r, at: clock)
    }

    public func deleteSnippet(id: String) { vault.delete(SnippetService.vaultAccount(id)); try? store.deleteSnippet(id: id, at: clock) }

    @discardableResult
    public func addNote(id: String, text: String, image: Data? = nil, kind: ItemKind = .note) -> ItemRecord {
        var atts: [ItemAttachment] = []
        if let image, let a = AttachmentStore(root: store.items.baseDirectory).save(image, now: clock) { atts = [a] }
        let r = ItemRecord(id: id, kind: kind, text: text, attachments: atts, created: clock)
        try? store.items.insert(r)
        return r
    }

    public func editNote(id: String, text: String) { _ = try? store.items.updateText(id: id, text: text, at: clock) }
    public func note(_ id: String) -> ItemRecord? { try? store.items.item(id: id) }
    public func notes() -> [ItemRecord] { (try? store.items.all(kinds: [.note])) ?? [] }
}
