import Foundation

/// 钥匙串读写的抽象：生产走真实钥匙串，单测注入内存实现（不碰真实钥匙串）。
public protocol SecretStore {
    /// 只查条目是否存在，不取秘密本身（不触发授权弹窗）。
    func exists(service: String, account: String) -> Bool
    func get(service: String, account: String) -> String?
    @discardableResult func set(_ value: String, service: String, account: String) -> Bool
}

public struct KeychainSecretStore: SecretStore {
    public init() {}
    public func exists(service: String, account: String) -> Bool {
        Credentials.exists(account, service: service)
    }
    public func get(service: String, account: String) -> String? { Credentials.get(account, service: service) }
    public func set(_ value: String, service: String, account: String) -> Bool {
        Credentials.set(value, account: account, service: service)
    }
}

public struct MigrationReport: Equatable {
    public var defaultsCopied: [String] = []
    public var filesCopied: [String] = []
    public var secretsMigrated: [String] = []
    public var secretsPending: [String] = []
    public var skipped: [String] = []

    public var summary: String {
        "defaults=\(defaultsCopied.count) files=\(filesCopied.joined(separator: ",")) "
            + "secretsMigrated=\(secretsMigrated.joined(separator: ",")) secretsPending=\(secretsPending.joined(separator: ",")) "
            + "skipped=\(skipped.joined(separator: ","))"
    }
    public var didAnything: Bool { !defaultsCopied.isEmpty || !filesCopied.isEmpty || !secretsMigrated.isEmpty }
}

/// 0.5.0 改名 Zapthen（Bundle ID com.gatheon.nextstep → dev.local.zapthen）后，把旧数据带过来：
/// UserDefaults 旧域、Application Support/NextStep 下的数据、钥匙串旧 service 下的密钥。
/// 全部幂等：已有的新数据永远不被覆盖，重复运行不产生副作用；旧数据原样保留作备份。
/// 所有外部依赖（旧域内容、目录、钥匙串、defaults）都由调用方注入，单测不碰真实环境。
public struct LegacyMigration {
    public static let defaultsMarker = "legacyMigration.defaults.v1"
    public static let secretsMarker = "legacyMigration.secrets.v1"
    public static let secretAccounts = [Credentials.llmAccount, Credentials.flomoAccount]

    let legacyDefaults: [String: Any]
    let newDefaults: UserDefaults
    let legacySupport: URL
    let newSupport: URL
    let secrets: SecretStore
    let legacyService: String
    let newService: String

    public init(legacyDefaults: [String: Any], newDefaults: UserDefaults, legacySupport: URL, newSupport: URL,
                secrets: SecretStore, legacyService: String = AppIdentity.legacyBundleID, newService: String = Credentials.service) {
        self.legacyDefaults = legacyDefaults
        self.newDefaults = newDefaults
        self.legacySupport = legacySupport
        self.newSupport = newSupport
        self.secrets = secrets
        self.legacyService = legacyService
        self.newService = newService
    }

    /// 生产环境的默认装配。
    public static func production() -> LegacyMigration {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return LegacyMigration(
            legacyDefaults: UserDefaults.standard.persistentDomain(forName: AppIdentity.legacyBundleID) ?? [:],
            newDefaults: .standard,
            legacySupport: base.appendingPathComponent(AppIdentity.legacySupportDirName, isDirectory: true),
            newSupport: AppIdentity.supportDirectory(),
            secrets: KeychainSecretStore())
    }

    // MARK: 快速部分（启动路径、数据库打开之前）：defaults + 文件

    @discardableResult
    public func runFast() -> MigrationReport {
        var report = MigrationReport()
        migrateDefaults(&report)
        migrateFiles(&report)
        return report
    }

    private func migrateDefaults(_ report: inout MigrationReport) {
        if newDefaults.bool(forKey: Self.defaultsMarker) { report.skipped.append("defaults(done)"); return }
        for (key, value) in legacyDefaults.sorted(by: { $0.key < $1.key }) where newDefaults.object(forKey: key) == nil {
            newDefaults.set(value, forKey: key)
            report.defaultsCopied.append(key)
        }
        newDefaults.set(true, forKey: Self.defaultsMarker)
    }

    private func migrateFiles(_ report: inout MigrationReport) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: legacySupport.path) else { report.skipped.append("files(no legacy dir)"); return }
        try? fm.createDirectory(at: newSupport, withIntermediateDirectories: true)

        // SQLite 三件套整体搬：主库不存在才搬；任一份失败就回滚这一组，不留半套。
        let newMain = newSupport.appendingPathComponent(AppIdentity.databaseFileName)
        let oldMain = legacySupport.appendingPathComponent(AppIdentity.legacyDatabaseFileName)
        let sqliteSuffixes = ["", "-wal", "-shm"]
        if fm.fileExists(atPath: oldMain.path), !fm.fileExists(atPath: newMain.path) {
            var copied: [URL] = []
            var ok = true
            for suffix in sqliteSuffixes {
                let src = URL(fileURLWithPath: oldMain.path + suffix)
                let dst = URL(fileURLWithPath: newMain.path + suffix)
                guard fm.fileExists(atPath: src.path) else { continue }
                do { try fm.copyItem(at: src, to: dst); copied.append(dst) } catch { ok = false; break }
            }
            if ok { report.filesCopied.append(AppIdentity.databaseFileName) } else {
                copied.forEach { try? fm.removeItem(at: $0) }
                report.skipped.append("sqlite(copy failed, rolled back)")
            }
        }

        // 其余文件（actions.json、extensions-cache.json…）同名搬；已存在不覆盖。
        let oldSqliteNames = Set(sqliteSuffixes.map { AppIdentity.legacyDatabaseFileName + $0 })
        let items = (try? fm.contentsOfDirectory(at: legacySupport, includingPropertiesForKeys: [.isRegularFileKey])) ?? []
        for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = item.lastPathComponent
            guard !oldSqliteNames.contains(name), !name.hasPrefix(".") else { continue }
            let isFile = (try? item.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
            guard isFile else { continue }
            let dst = newSupport.appendingPathComponent(name)
            if fm.fileExists(atPath: dst.path) { continue }
            if (try? fm.copyItem(at: item, to: dst)) != nil { report.filesCopied.append(name) }
        }
    }

    // MARK: 钥匙串（后台线程；读旧条目可能弹系统授权框）

    /// 还有哪些账号：旧 service 里有、新 service 里没有。只查是否存在，不读秘密，不弹框。
    public func pendingSecretAccounts() -> [String] {
        Self.secretAccounts.filter {
            secrets.exists(service: legacyService, account: $0) && !secrets.exists(service: newService, account: $0)
        }
    }

    @discardableResult
    public func runSecrets() -> MigrationReport {
        var report = MigrationReport()
        for account in Self.secretAccounts {
            if secrets.exists(service: newService, account: account) { continue }          // 新的已有，不覆盖
            guard secrets.exists(service: legacyService, account: account) else { continue }
            if let value = secrets.get(service: legacyService, account: account), !value.isEmpty,
               secrets.set(value, service: newService, account: account) {
                report.secretsMigrated.append(account)
            } else {
                report.secretsPending.append(account)        // 用户拒绝了授权框，或读不到
            }
        }
        if report.secretsPending.isEmpty { newDefaults.set(true, forKey: Self.secretsMarker) }
        return report
    }
}
