import AppKit

public enum AppNames {
    /// 视图里反复要问「这个 App 装没装 / 叫什么 / 图标是什么」（名单每行一次，body 每次重算都问），
    /// 这里记 30 秒，免得每次重算都去问 LaunchServices、读磁盘。
    private final class Cache: @unchecked Sendable {
        struct Entry { let url: URL?; let name: String?; let icon: NSImage?; let at: Date }
        private let lock = NSLock()
        private var entries: [String: Entry] = [:]
        func entry(_ id: String) -> Entry {
            lock.lock(); defer { lock.unlock() }
            if let e = entries[id], Date().timeIntervalSince(e.at) < 30 { return e }
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            let name = url.map { u -> String in
                let n = FileManager.default.displayName(atPath: u.path)
                return n.hasSuffix(".app") ? String(n.dropLast(4)) : n
            }
            let icon = url.map { NSWorkspace.shared.icon(forFile: $0.path) }
            let e = Entry(url: url, name: name, icon: icon, at: Date())
            entries[id] = e
            return e
        }
    }
    private static let cache = Cache()

    public static func isInstalled(_ bundleID: String) -> Bool { cache.entry(bundleID).url != nil }

    /// 装了就返回它自己的图标；没装返回 nil
    public static func icon(_ bundleID: String) -> NSImage? { cache.entry(bundleID).icon }

    /// 默认名单里那些 App 的常见名字（没装时界面上用；装了的走系统显示名）
    public static func knownName(_ bundleID: String) -> String? {
        switch bundleID {
        case "com.1password.1password": "1Password"
        case "com.agilebits.onepassword7": "1Password 7"
        case "com.apple.keychainaccess": L("钥匙串访问")
        case "com.apple.Passwords": L("密码")
        case "com.tencent.xinWeChat": L("微信")
        default: nil
        }
    }

    /// bundle id → 本地化的 App 显示名（「邮件」「访达」）；认不出就原样返回 bundle id；nil / 空串返回 nil
    public static func display(_ bundleID: String?) -> String? {
        guard let id = bundleID?.trimmingCharacters(in: .whitespaces), !id.isEmpty else { return nil }
        return cache.entry(id).name ?? id
    }
}
