import Foundation

/// 产品身份常量。0.5.0 起改名 Zapthen（Bundle ID、数据目录、钥匙串 service 同步换），旧名只用来做迁移。
public enum AppIdentity {
    public static let productName = "Zapthen"
    /// 用户可见的联系邮箱（官网、设置页「关于」共用；与 Gatheon 脱钩，2026-10-20）
    public static let contactEmail = "zapthen@zapthen.com"
    public static let bundleID = "dev.local.zapthen"
    public static let legacyBundleID = "com.gatheon.nextstep"
    public static let supportDirName = "Zapthen"
    public static let legacySupportDirName = "NextStep"
    public static let databaseFileName = "zapthen.sqlite"
    public static let legacyDatabaseFileName = "nextstep.sqlite"
    /// `zapthen://` 是新 scheme；`nextstep://` 保留给 PopClip 扩展和旧集成。
    public static let urlSchemes: Set<String> = ["zapthen", "nextstep"]

    /// `~/Library/Application Support/Zapthen/`（创建目录）。`base` 供测试注入。
    public static func supportDirectory(base: URL? = nil) -> URL {
        let root = base ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = root.appendingPathComponent(supportDirName, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
