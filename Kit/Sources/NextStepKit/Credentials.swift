import Foundation
import Security

/// 钥匙串里的凭据。条目由 App 自己写入（--seed-credentials），运行时读取不会弹授权框。
public enum Credentials {
    public static let service = AppIdentity.bundleID
    public static let llmAccount = "llm-api-key"
    public static let flomoAccount = "flomo-webhook"

    /// 只查条目是否存在（不取秘密，不触发授权弹窗）。
    public static func exists(_ account: String, service: String = Credentials.service) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    public static func get(_ account: String, service: String = Credentials.service) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    public static func set(_ value: String, account: String, service: String = Credentials.service) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    public static func delete(_ account: String, service: String = Credentials.service) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    // MARK: 种子

    /// 从 opencode 的 auth.json 里取某个 provider 的 key（默认 DeepSeek 官方）
    public static func llmKey(fromAuthJSON data: Data, provider: String = "deepseek") -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entry = obj[provider] as? [String: Any],
              let key = entry["key"] as? String, !key.isEmpty else { return nil }
        return key
    }

    /// 命令行 `--seed-credentials`：模型 key 来自 opencode 的 auth.json，flomo webhook 来自环境变量
    /// ZAPTHEN_FLOMO_URL（不走命令行参数）。只打印是否成功，不打印任何值。
    public static func seed(authJSONPath: String = NSString(string: "~/.local/share/opencode/auth.json").expandingTildeInPath,
                            environment: [String: String] = ProcessInfo.processInfo.environment) -> [String] {
        var report: [String] = []
        let provider = environment["ZAPTHEN_LLM_PROVIDER"] ?? "deepseek"
        if let data = FileManager.default.contents(atPath: authJSONPath), let key = llmKey(fromAuthJSON: data, provider: provider) {
            report.append("llm-api-key(\(provider)): " + (set(key, account: llmAccount) ? "ok" : "FAILED"))
        } else {
            report.append("llm-api-key: FAILED (auth.json 里没有 \(provider) 的 key)")
        }
        if let url = environment["ZAPTHEN_FLOMO_URL"], url.hasPrefix("https://flomoapp.com/") {
            report.append("flomo-webhook: " + (set(url, account: flomoAccount) ? "ok" : "FAILED"))
        } else {
            report.append("flomo-webhook: skipped (ZAPTHEN_FLOMO_URL 未设置)")
        }
        return report
    }
}
