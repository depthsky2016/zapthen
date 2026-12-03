import XCTest
@testable import NextStepKit

/// 内存钥匙串：单测不碰真实钥匙串。`denyRead` 模拟用户在系统授权框里点了「拒绝」。
private final class MemorySecrets: SecretStore {
    var items: [String: String] = [:]
    var denyRead = false
    private func k(_ s: String, _ a: String) -> String { s + "|" + a }
    func exists(service: String, account: String) -> Bool { items[k(service, account)] != nil }
    func get(service: String, account: String) -> String? { denyRead ? nil : items[k(service, account)] }
    func set(_ value: String, service: String, account: String) -> Bool { items[k(service, account)] = value; return true }
}

final class LegacyMigrationTests: XCTestCase {
    private var root: URL!
    private var legacyDir: URL!
    private var newDir: URL!
    private var defaults: UserDefaults!
    private var suite: String!
    private let secrets = MemorySecrets()

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-migration-\(UUID().uuidString)")
        legacyDir = root.appendingPathComponent("NextStep", isDirectory: true)
        newDir = root.appendingPathComponent("Zapthen", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        suite = "zapthen-test-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: suite)
    }

    private func write(_ name: String, _ text: String, in dir: URL? = nil) throws {
        try text.write(to: (dir ?? legacyDir).appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    private func read(_ name: String, in dir: URL? = nil) -> String? {
        try? String(contentsOf: (dir ?? newDir).appendingPathComponent(name), encoding: .utf8)
    }
    private func migration(legacyDefaults: [String: Any] = [:]) -> LegacyMigration {
        LegacyMigration(legacyDefaults: legacyDefaults, newDefaults: defaults, legacySupport: legacyDir, newSupport: newDir,
                        secrets: secrets, legacyService: "legacy.service", newService: "new.service")
    }

    // MARK: defaults

    func testDefaultsCopiedOnceAndNeverOverwrite() {
        defaults.set("kept", forKey: "llmModel")                       // 新域里已有的值永远不被覆盖
        let m = migration(legacyDefaults: ["llmModel": "old", "translateEngine": "system", "barEnabled": false])
        let first = m.runFast()
        XCTAssertEqual(Set(first.defaultsCopied), ["translateEngine", "barEnabled"])
        XCTAssertEqual(defaults.string(forKey: "llmModel"), "kept")
        XCTAssertEqual(defaults.string(forKey: "translateEngine"), "system")
        XCTAssertEqual(defaults.object(forKey: "barEnabled") as? Bool, false)
        // 第二次：标记已写，什么都不再动（用户在新版里改过的值不会被旧值冲回去）
        defaults.set("user-changed", forKey: "translateEngine")
        let second = m.runFast()
        XCTAssertTrue(second.defaultsCopied.isEmpty)
        XCTAssertEqual(defaults.string(forKey: "translateEngine"), "user-changed")
    }

    // MARK: 文件

    func testFilesMovedAndSqliteTripletRenamed() throws {
        try write("nextstep.sqlite", "DB"); try write("nextstep.sqlite-wal", "WAL"); try write("nextstep.sqlite-shm", "SHM")
        try write("actions.json", "{\"custom\":[]}"); try write("extensions-cache.json", "{}")
        let report = migration().runFast()
        XCTAssertEqual(read("zapthen.sqlite"), "DB")
        XCTAssertEqual(read("zapthen.sqlite-wal"), "WAL")
        XCTAssertEqual(read("zapthen.sqlite-shm"), "SHM")
        XCTAssertEqual(read("actions.json"), "{\"custom\":[]}")
        XCTAssertEqual(read("extensions-cache.json"), "{}")
        XCTAssertNil(read("nextstep.sqlite"), "旧文件名不应带进新目录")
        XCTAssertEqual(Set(report.filesCopied), ["zapthen.sqlite", "actions.json", "extensions-cache.json"])
        XCTAssertEqual(read("nextstep.sqlite", in: legacyDir), "DB", "旧目录原样保留作备份")
    }

    func testFilesNeverOverwriteExistingNewData() throws {
        try write("nextstep.sqlite", "OLD-DB"); try write("actions.json", "OLD-ACTIONS")
        try FileManager.default.createDirectory(at: newDir, withIntermediateDirectories: true)
        try write("zapthen.sqlite", "NEW-DB", in: newDir); try write("actions.json", "NEW-ACTIONS", in: newDir)
        let report = migration().runFast()
        XCTAssertEqual(read("zapthen.sqlite"), "NEW-DB")
        XCTAssertEqual(read("actions.json"), "NEW-ACTIONS")
        XCTAssertTrue(report.filesCopied.isEmpty)
    }

    func testRunningTwiceIsIdempotent() throws {
        try write("nextstep.sqlite", "DB"); try write("actions.json", "A")
        let m = migration(legacyDefaults: ["k": 1])
        _ = m.runFast()
        try write("actions.json", "A-edited-in-new-app", in: newDir)     // 用户在新版里又改了
        let again = m.runFast()
        XCTAssertFalse(again.didAnything)
        XCTAssertEqual(read("actions.json"), "A-edited-in-new-app")
        XCTAssertEqual(read("zapthen.sqlite"), "DB")
    }

    func testNoLegacyDirectoryIsANoOp() {
        try? FileManager.default.removeItem(at: legacyDir)
        let report = migration().runFast()
        XCTAssertTrue(report.filesCopied.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: newDir.appendingPathComponent("zapthen.sqlite").path))
    }

    func testMigratedSqliteOpensAndKeepsRows() throws {
        // 真数据库：用 Store 写一行，改名成旧文件名放进旧目录，迁移后用 Store 打开新文件读回
        let old = legacyDir.appendingPathComponent("nextstep.sqlite").path
        let store = try Store(path: old)
        let req = SelectRequest(text: "keep me", app: "com.apple.Safari", url: nil, dry: false)
        let profile = ContentClassifier.classify("keep me")
        let id = try store.insert(request: req, profile: profile, ranking: Ranker.rank(profile: profile, app: nil).map(\.action))
        _ = migration().runFast()
        let migrated = try Store(path: newDir.appendingPathComponent("zapthen.sqlite").path)
        XCTAssertEqual(try migrated.record(id: id)?.text, "keep me")
    }

    // MARK: 钥匙串

    func testSecretsMigratedWithoutTouchingExistingNewOnes() {
        secrets.items["legacy.service|llm-api-key"] = "old-llm"
        secrets.items["legacy.service|flomo-webhook"] = "old-flomo"
        secrets.items["new.service|flomo-webhook"] = "new-flomo"        // 新的已有，不覆盖
        let m = migration()
        XCTAssertEqual(m.pendingSecretAccounts(), ["llm-api-key"])
        let report = m.runSecrets()
        XCTAssertEqual(report.secretsMigrated, ["llm-api-key"])
        XCTAssertEqual(secrets.items["new.service|llm-api-key"], "old-llm")
        XCTAssertEqual(secrets.items["new.service|flomo-webhook"], "new-flomo")
        XCTAssertEqual(secrets.items["legacy.service|llm-api-key"], "old-llm", "旧条目保留")
        XCTAssertTrue(defaults.bool(forKey: LegacyMigration.secretsMarker))
        XCTAssertTrue(m.pendingSecretAccounts().isEmpty)
        XCTAssertTrue(m.runSecrets().secretsMigrated.isEmpty, "第二次什么都不做")
    }

    func testDeniedKeychainPromptStaysPendingAndDoesNotSetMarker() {
        secrets.items["legacy.service|llm-api-key"] = "old-llm"
        secrets.denyRead = true
        let m = migration()
        let report = m.runSecrets()
        XCTAssertEqual(report.secretsPending, ["llm-api-key"])
        XCTAssertFalse(defaults.bool(forKey: LegacyMigration.secretsMarker))
        XCTAssertEqual(m.pendingSecretAccounts(), ["llm-api-key"], "菜单里还会出现「导入旧版密钥…」")
        secrets.denyRead = false                                         // 用户再点一次并允许
        XCTAssertEqual(m.runSecrets().secretsMigrated, ["llm-api-key"])
        XCTAssertTrue(defaults.bool(forKey: LegacyMigration.secretsMarker))
    }

    func testNoLegacySecretsMeansNothingPending() {
        let m = migration()
        XCTAssertTrue(m.pendingSecretAccounts().isEmpty)
        XCTAssertTrue(m.runSecrets().secretsPending.isEmpty)
    }

    // MARK: 身份常量

    func testIdentityConstants() {
        XCTAssertEqual(AppIdentity.bundleID, "dev.local.zapthen")
        XCTAssertEqual(Credentials.service, "dev.local.zapthen")
        XCTAssertEqual(AppIdentity.urlSchemes, ["zapthen", "nextstep"])
        XCTAssertTrue(Store.defaultPath.hasSuffix("/Zapthen/zapthen.sqlite"))
        XCTAssertTrue(ActionConfigStore.defaultURL.path.hasSuffix("/Zapthen/actions.json"))
    }

    func testBothURLSchemesParse() {
        for scheme in ["zapthen", "nextstep", "NextStep"] {
            let url = URL(string: "\(scheme)://select?text=hello")!
            XCTAssertEqual((try? SelectionURL.parse(url).get())?.text, "hello", scheme)
        }
        XCTAssertEqual(SelectionURL.parse(URL(string: "other://select?text=x")!), .failure(.wrongScheme))
    }
}
