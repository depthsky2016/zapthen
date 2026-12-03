import Foundation

public struct ChatMessage: Codable, Equatable, Sendable {
    public var role: String
    public var content: String
    public init(role: String, content: String) { self.role = role; self.content = content }
}

public enum SSEEvent: Equatable {
    case delta(String)
    case done
    case ignore
}

/// OpenAI 兼容 Chat Completions 的流式解析
public enum SSE {
    public static func parse(line: String) -> SSEEvent {
        guard line.hasPrefix("data:") else { return .ignore }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { return .done }
        guard let data = payload.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let delta = choices.first?["delta"] as? [String: Any],
              let content = delta["content"] as? String, !content.isEmpty
        else { return .ignore }
        return .delta(content)
    }
}

public enum LLMError: LocalizedError, Equatable {
    case noAPIKey
    case quota
    case http(Int, String)
    /// 0.70.0：Zapthen 免费额度服务端的错误码（次数用完 / 暂停 / 太长…）
    case free(String)

    public var errorDescription: String? {
        switch self {
        case .noAPIKey: L("还没有模型密钥：菜单栏 → 设置… 里填入 API Key")
        case .quota: L("中转站额度不足，请先充值")
        case .http(let code, let msg): L("模型接口返回 %lld：%@", code, msg)
        case .free(let code): FreeQuota.message(for: code)
        }
    }

    /// 从错误响应体里认出额度不足
    public static func fromResponse(status: Int, body: Data) -> LLMError {
        let text = String(data: body, encoding: .utf8) ?? ""
        if text.contains("insufficient_user_quota") { return .quota }
        var message = text
        if let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
           let err = obj["error"] as? [String: Any] {
            if let code = err["code"] as? String, FreeQuota.codes.contains(code) { return .free(code) }
            if let m = err["message"] as? String { message = m }
        }
        return .http(status, String(message.prefix(160)))
    }
}

/// 流式对话的抽象，测试里换成假的
public protocol ChatStreaming: Sendable {
    func stream(messages: [ChatMessage]) -> AsyncThrowingStream<String, Error>
    /// 输入上限（字）。nil = 不限；本机模型上下文小，要截（默认实现见 LocalModel.swift）
    var inputLimit: Int? { get }
}

public final class LLMClient: ChatStreaming, @unchecked Sendable {
    /// 默认指向 DeepSeek 官方；设置里可以改成任何 OpenAI 兼容的接口地址（defaults 的 llmBaseURL / llmModel）
    public static let defaultBaseURL = "https://api.deepseek.com/v1"
    public static let defaultModel = "deepseek-chat"

    private let baseURL: String
    private let model: String
    private let apiKey: @Sendable () -> String?
    private let session: URLSession
    /// 0.70.0：拿到响应头时回调（免费额度读「今天还剩几次」）
    private let onResponse: (@Sendable (HTTPURLResponse) -> Void)?

    public init(baseURL: String = LLMClient.defaultBaseURL, model: String = LLMClient.defaultModel,
                session: URLSession = .shared, apiKey: @escaping @Sendable () -> String?,
                onResponse: (@Sendable (HTTPURLResponse) -> Void)? = nil) {
        self.baseURL = baseURL
        self.model = model
        self.session = session
        self.apiKey = apiKey
        self.onResponse = onResponse
    }

    public func makeRequest(messages: [ChatMessage], key: String) throws -> URLRequest {
        var req = URLRequest(url: URL(string: baseURL + "/chat/completions")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": model, "stream": true,
            "messages": messages.map { ["role": $0.role, "content": $0.content] },
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    public func stream(messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let key = apiKey(), !key.isEmpty else { throw LLMError.noAPIKey }
                    let req = try makeRequest(messages: messages, key: key)
                    let (bytes, response) = try await session.bytes(for: req)
                    if let http = response as? HTTPURLResponse { onResponse?(http) }
                    if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                        var body = Data()
                        for try await b in bytes { body.append(b); if body.count > 4096 { break } }
                        throw LLMError.fromResponse(status: http.statusCode, body: body)
                    }
                    for try await line in bytes.lines {
                        switch SSE.parse(line: line) {
                        case .delta(let s): continuation.yield(s)
                        case .done: continuation.finish(); return
                        case .ignore: continue
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// 「问一下」「翻译」的提示词
public enum Prompts {
    /// 回答语言跟界面语言走（简体中文界面与旧版文案一致）。提示词本身不本地化。
    static var answerLanguage: String {
        switch Localizer.effectiveLanguage {
        case "zh-Hans": "中文"
        case "zh-Hant": "繁体中文"
        case "ja": "日语"
        case "ko": "韩语"
        case "de": "德语"
        case "fr": "法语"
        case "es": "西班牙语"
        default: "英文"
        }
    }

    public static var ask: String {
        """
        你是用户 Mac 上的划词助手。用户刚选中了一段文字，想知道它是什么、怎么理解。\
        用\(answerLanguage)回答，先给结论，再补必要的背景；简洁，不寒暄，不加免责声明。若是代码或命令，解释它做什么、有什么风险。
        """
    }

    public static func translateSystem(for text: String) -> String {
        let toEnglish = ContentClassifier.classify(text).has(.chinese) && !ContentClassifier.classify(text).has(.english)
        return toEnglish
            ? "把用户给的文字翻译成自然、地道的英文。只输出译文，不解释。"
            : "把用户给的文字翻译成自然、通顺的简体中文。只输出译文，不解释；专有名词保留原文并在首次出现时括注。"
    }

    public static func askMessages(selection: String, app: String?) -> [ChatMessage] {
        var user = "选中的文字：\n\(selection)"
        if let app { user += "\n\n（来自：\(app)）" }
        return [.init(role: "system", content: ask), .init(role: "user", content: user)]
    }

    public static func translateMessages(selection: String) -> [ChatMessage] {
        [.init(role: "system", content: translateSystem(for: selection)), .init(role: "user", content: selection)]
    }
}
