import Foundation

// 0.53.0（卡 56）包级状态：开关、设置值、私有存储。
// 隐私：设置值（月薪、上下班时间…）只存本机，不进遥测、不上传（Telemetry 的 allowedKeys 里没有任何值字段，单测断言）。

public final class PackStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let directory: URL?
    private let lock = NSLock()
    private var kvs: [String: PackKV] = [:]

    public init(defaults: UserDefaults = .standard, directory: URL? = nil) { self.defaults = defaults; self.directory = directory }

    private func onKey(_ id: String) -> String { "pack.\(id).on" }
    private func settingsKey(_ id: String) -> String { "pack.\(id).settings" }
    private func menuKey(_ id: String) -> String { "pack.\(id).readoutInMenu" }

    /// 包开关：用户动过按用户的；没动过按目录里的 `defaultOn`
    public func isOn(_ id: String, defaultOn: Bool) -> Bool {
        defaults.object(forKey: onKey(id)) == nil ? defaultOn : defaults.bool(forKey: onKey(id))
    }
    public func setOn(_ id: String, _ on: Bool) { defaults.set(on, forKey: onKey(id)) }

    /// 读数要不要出现在菜单下拉里（默认要；菜单栏读数是另一回事，默认关）
    public func readoutInMenu(_ id: String) -> Bool { defaults.object(forKey: menuKey(id)) == nil ? true : defaults.bool(forKey: menuKey(id)) }
    public func setReadoutInMenu(_ id: String, _ on: Bool) { defaults.set(on, forKey: menuKey(id)) }

    public func settings(_ id: String) -> [String: String] { (defaults.dictionary(forKey: settingsKey(id)) as? [String: String]) ?? [:] }
    public func setSetting(_ id: String, key: String, value: String) {
        var s = settings(id)
        if value.isEmpty { s[key] = nil } else { s[key] = String(value.prefix(200)) }
        defaults.set(s, forKey: settingsKey(id))
    }

    /// 设置值补上清单里的默认值
    public func effectiveSettings(_ m: PackManifest) -> [String: String] {
        var out = settings(m.id)
        for f in m.settings where (out[f.id] ?? "").isEmpty { out[f.id] = f.defaultValue }
        return out
    }

    // MARK: 工作档案（所有包共用，只读给包）

    private var profileKey: String { "packs.workProfile" }
    public func workProfileInput() -> PackWorkProfileInput {
        var out = PackWorkProfileInput()
        let d = (defaults.dictionary(forKey: profileKey) as? [String: String]) ?? [:]
        for k in PackWorkProfileInput.keys { out[k] = d[k] ?? "" }
        return out
    }
    public func setWorkProfile(key: String, value: String) {
        guard PackWorkProfileInput.keys.contains(key) else { return }
        var d = (defaults.dictionary(forKey: profileKey) as? [String: String]) ?? [:]
        if value.isEmpty { d[key] = nil } else { d[key] = String(value.prefix(40)) }
        defaults.set(d, forKey: profileKey)
    }

    public func kv(_ id: String) -> PackKV {
        lock.lock(); defer { lock.unlock() }
        if let k = kvs[id] { return k }
        let k = PackKV(packID: id, directory: directory)
        kvs[id] = k
        return k
    }

    /// 卸载时清掉这个包留下的设置与私有存储
    public func forget(_ id: String) {
        defaults.removeObject(forKey: onKey(id)); defaults.removeObject(forKey: settingsKey(id)); defaults.removeObject(forKey: menuKey(id))
        kv(id).clear()
    }
}
