import Foundation

public enum FlomoResult: Equatable, Sendable {
    /// dry-run：只构造了请求，没有发出去
    case dryRun(content: String)
    case sent
    /// reason：遥测用。没填地址 = not_connected（用户还没设置）；flomo 回了非 0 = api_error；连不上 = network
    case failed(String, reason: TelemetryEvent.FailReason)
}

/// flomo 记录。dry-run 时只返回将要发送的内容，绝不发网络请求（测试一律用 dry-run）。
public struct FlomoClient: Sendable {
    public var webhook: @Sendable () -> String?
    public var dry: Bool
    public var session: URLSession

    public init(dry: Bool, session: URLSession = .shared, webhook: @escaping @Sendable () -> String? = { Credentials.get(Credentials.flomoAccount) }) {
        self.dry = dry
        self.session = session
        self.webhook = webhook
    }

    public func send(text: String, app: String?, url: String?, title: String? = nil) async -> FlomoResult {
        let content = ActionLinks.flomoContent(text: text, app: app, url: url, title: title)
        if dry { return .dryRun(content: content) }
        guard let hook = webhook(), let endpoint = URL(string: hook) else {
            return .failed(L("还没填 flomo 地址：到 Zapthen 设置 → 动作 →「记到哪里」，在 flomo 那一行填上 Webhook"), reason: .notConnected)
        }
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["content": content])
        do {
            let (data, _) = try await session.data(for: req)
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], (obj["code"] as? Int) == 0 {
                return .sent
            }
            return .failed(String(data: data, encoding: .utf8).map { String($0.prefix(120)) } ?? L("未知错误"), reason: .apiError)
        } catch {
            return .failed(error.localizedDescription, reason: .network)
        }
    }
}
