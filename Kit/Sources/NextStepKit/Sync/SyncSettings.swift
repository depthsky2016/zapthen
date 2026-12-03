import Foundation

// 卡 19：哪些设置可以跟着同步走。只有下面这张白名单里的键会写进日志、也只有这些键会从日志里读回来。
// 不在白名单里的（快捷键、权限相关状态、模型 API Key、开机自启、首启状态、遥测编号、设备 UUID……）既不会出现在日志里，
// 就算别人的日志里写了也不会被应用。

public enum SyncSettings {
    public enum ValueKind { case bool, string, stringArray }

    /// UserDefaults 里可以同步的键
    public static let defaultsKeys: [String: ValueKind] = [
        BarSettings.excludedKey: .stringArray,            // 不弹小条的 App 名单
        BarSettings.copyFallbackKey: .stringArray,        // 读不到选中文字时改用拷贝的 App
        BarSettings.excerptFormatKey: .string,            // 摘录格式
        BarSettings.linkCleanKey: .bool,                  // 复制网址去跟踪参数
        BarSettings.snippetExpandKey: .bool,              // 片段缩写展开开关
        SearchEngine.defaultsKey: .string,                // 搜索用
        TranslateEngine.defaultsKey: .string,             // 翻译用
        "llmBaseURL": .string,                            // 自己的模型：接口地址（不含密钥）
        "llmModel": .string,                              // 自己的模型：模型名
    ]

    /// actions.json 里可以同步的几项；记录 id 前缀 `actions.`
    public static let actionPrefIDs = ["actions.order", "actions.hidden", "actions.smartRanking", "actions.barCount"]

    public static func isSyncable(_ id: String) -> Bool { defaultsKeys[id] != nil || actionPrefIDs.contains(id) }

    /// 读本机的值；没设过（= 用默认值）、类型不对、看起来像密钥的返回 nil
    public static func read(_ key: String, defaults: UserDefaults) -> JSONValue? {
        guard let kind = defaultsKeys[key], let raw = defaults.object(forKey: key) else { return nil }
        switch kind {
        case .bool: return (raw as? Bool).map(JSONValue.bool)
        case .string:
            guard let s = raw as? String, !looksSecret(s) else { return nil }
            return .string(s)
        case .stringArray:
            guard let a = raw as? [String] else { return nil }
            return .array(a.map(JSONValue.string))
        }
    }

    /// 写进本机；值的类型不对、不在白名单里返回 false
    @discardableResult
    public static func write(_ key: String, _ value: JSONValue, defaults: UserDefaults) -> Bool {
        guard let kind = defaultsKeys[key] else { return false }
        switch (kind, value) {
        case (.bool, .bool(let b)): defaults.set(b, forKey: key)
        case (.string, .string(let s)):
            guard !looksSecret(s) else { return false }
            defaults.set(s, forKey: key)
        case (.stringArray, _):
            guard let a = value.stringArray else { return false }
            defaults.set(a, forKey: key)
        default: return false
        }
        return true
    }

    public static func reset(_ key: String, defaults: UserDefaults) { defaults.removeObject(forKey: key) }

    /// 接口地址里带了账号口令或 key 参数的，不同步
    static func looksSecret(_ s: String) -> Bool {
        let l = s.lowercased()
        if l.contains("@") && l.contains("://") { return true }
        return ["key=", "token=", "secret=", "password=", "sk-"].contains { l.contains($0) }
    }

    /// 自定义动作的参数名看起来是密钥的，值不同步（另一台 Mac 上提示去填）
    static func isSecretParamName(_ name: String) -> Bool {
        let l = name.lowercased()
        return ["key", "token", "secret", "password", "passwd", "pwd", "auth"].contains { l.contains($0) }
    }
}
