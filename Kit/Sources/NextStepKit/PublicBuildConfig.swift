import Foundation

/// 公开仓库自行构建的配置读取：所有指向官方服务的地址、密钥都不写在源码里，由构建参数写进 Info.plist。
/// 键缺失、为空、或不是 https 地址，一律当作「没配置」：对应功能不发任何请求，设置里也不显示对应的开关。
public enum BuildConfig {
    /// 读 Info.plist 里的一个字符串；缺失、空串、以及没被替换的 `$(...)` 占位都返回 nil
    public static func string(_ key: String, bundle: Bundle = .main) -> String? {
        guard let raw = bundle.object(forInfoDictionaryKey: key) as? String else { return nil }
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.hasPrefix("$(") else { return nil }
        return s
    }

    /// 读 Info.plist 里的一个 https 地址
    public static func httpsURL(_ key: String, bundle: Bundle = .main) -> URL? {
        guard let s = string(key, bundle: bundle), let url = URL(string: s), url.scheme == "https", url.host != nil else { return nil }
        return url
    }

    public static let telemetryHostKey = "ZapthenTelemetryHost"
    public static let telemetryKeyKey = "ZapthenTelemetryKey"
    public static let packCatalogKey = "ZapthenPackCatalogURL"
    public static let extensionCatalogKey = "ZapthenExtensionCatalogURL"

    /// 统计地址和写入 key 同时有，才算配置了统计
    public static var telemetryConfigured: Bool {
        httpsURL(telemetryHostKey) != nil && string(telemetryKeyKey) != nil
    }

    /// 没有配置时的占位地址：scheme 不是 https，调用方据此直接不请求
    static let unconfigured = URL(string: "unconfigured:/")!
}
