import Foundation
import FoundationModels

// 0.69.0：没填自己的模型时，用 Mac 自带的 Apple 本机模型（Foundation Models）。免 key、不花钱、不离开这台 Mac。
// 设计与场景见 docs/research/2026-11-27-0.69-AI三项-用户场景与交互链.md。
// 路由：填了自己的模型 → 自己的；没填 → 本机模型；本机也用不了 → 按原因给出口（ModelRoute.unavailable）。

/// 本机模型现在能不能用
public enum LocalModelStatus: String, Sendable, Equatable {
    case available
    /// 设置里没打开 Apple 智能
    case notEnabled
    /// 打开了，模型还在下载
    case notReady
    /// 这台 Mac 不支持
    case notEligible

    public static var current: LocalModelStatus {
        if let forced = UserDefaults.standard.string(forKey: "localModelForceStatus").flatMap(LocalModelStatus.init(rawValue:)) { return forced }   // 自测用
        switch SystemLanguageModel.default.availability {
        case .available: return .available
        case .unavailable(.appleIntelligenceNotEnabled): return .notEnabled
        case .unavailable(.modelNotReady): return .notReady
        default: return .notEligible
        }
    }
}

/// 这次用的是哪个模型（结果卡上的小字、遥测的 model 字段）
public enum ModelKind: String, Sendable, Equatable {
    case own, local, free
}

/// 本机模型的错误：一律中文说明，不显示框架的英文原文
public enum LocalModelError: LocalizedError, Equatable {
    case unavailable(LocalModelStatus)
    case guardrail
    case tooLong
    case unsupportedLanguage
    case other

    public var errorDescription: String? {
        switch self {
        case .unavailable(let s): LocalModelText.unavailable(s)
        case .guardrail: L("Mac 自带的模型不处理这段内容，换成自己的模型试试（设置 → AI 与翻译）")
        case .tooLong: L("这段太长了，Mac 自带的模型处理不了；选短一点，或换成自己的模型")
        case .unsupportedLanguage: L("Mac 自带的模型还不支持这种语言，换成自己的模型试试")
        case .other: L("Mac 自带的模型这次没答出来，再试一次")
        }
    }
}

public enum LocalModelText {
    public static func unavailable(_ s: LocalModelStatus) -> String {
        switch s {
        case .available: ""
        case .notEnabled: L("还没有可用的模型：打开 Mac 的 Apple 智能就能直接用，或者在 设置 → AI 与翻译 填一个你自己的模型")
        case .notReady: L("Mac 自带的模型还在下载，稍后再试；也可以在 设置 → AI 与翻译 填一个你自己的模型")
        case .notEligible: L("还没有配置模型：到 设置 → AI 与翻译，填一个你自己的模型")
        }
    }

    /// 结果卡角上的小字
    public static let badge = LKey("本机模型")
}

/// 用 Apple 本机模型实现的流式对话。system 消息当 instructions，其余拼成一段提示词（追问 / 接着改时带上前几轮）。
public final class LocalModelClient: ChatStreaming, @unchecked Sendable {
    /// 本机模型上下文约 4k token；中文一个字约 1 token，留出指令和回答的余量
    public static let inputLimit = 3000

    public init() {}

    public var inputLimit: Int? { Self.inputLimit }

    /// 把对话拆成 instructions + 一段提示词。只有一条用户消息时原样发；多轮时按「之前 / 这次」标出来。
    public static func split(_ messages: [ChatMessage]) -> (instructions: String, prompt: String) {
        let instructions = messages.filter { $0.role == "system" }.map(\.content).joined(separator: "\n\n")
        let rest = messages.filter { $0.role != "system" }
        guard rest.count > 1 else { return (instructions, clip(rest.first?.content ?? "", limit: inputLimit)) }
        // 多轮：最前面那条（原文）最长，按比例截；后面几轮通常很短
        var parts: [String] = []
        for (i, m) in rest.enumerated() {
            let label = m.role == "assistant" ? "你上一次的回答：" : (i == 0 ? "" : "我接着说：")
            let body = i == 0 ? clip(m.content, limit: inputLimit * 2 / 3) : clip(m.content, limit: inputLimit / 3)
            parts.append(label.isEmpty ? body : label + "\n" + body)
        }
        return (instructions, parts.joined(separator: "\n\n"))
    }

    static func clip(_ s: String, limit: Int) -> String { s.count > limit ? String(s.prefix(limit)) : s }

    public func stream(messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let status = LocalModelStatus.current
                    guard status == .available else { throw LocalModelError.unavailable(status) }
                    let (instructions, prompt) = Self.split(messages)
                    let session = LanguageModelSession(instructions: instructions.isEmpty ? nil : instructions)
                    var sent = ""
                    for try await snapshot in session.streamResponse(to: prompt) {
                        let full = snapshot.content
                        // 快照是累计的全文：只把新增的部分交出去
                        if full.hasPrefix(sent) {
                            let delta = String(full.dropFirst(sent.count))
                            if !delta.isEmpty { continuation.yield(delta) }
                        }
                        sent = full
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: CancellationError())
                } catch let e as LocalModelError {
                    continuation.finish(throwing: e)
                } catch {
                    continuation.finish(throwing: Self.map(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// 框架错误 → 中文说明
    static func map(_ error: Error) -> LocalModelError {
        if let e = error as? LanguageModelSession.GenerationError {
            switch e {
            case .guardrailViolation, .refusal: return .guardrail
            case .exceededContextWindowSize: return .tooLong
            case .unsupportedLanguageOrLocale: return .unsupportedLanguage
            case .assetsUnavailable: return .unavailable(.notReady)
            default: return .other
            }
        }
        if #available(macOS 27.0, *), let e = error as? LanguageModelError {
            switch e {
            case .guardrailViolation, .refusal: return .guardrail
            case .contextSizeExceeded: return .tooLong
            case .unsupportedLanguageOrLocale: return .unsupportedLanguage
            default: return .other
            }
        }
        return .other
    }
}

/// 这次该用哪个模型
public enum ModelRoute: Equatable {
    case own
    case local
    /// 官方发行版的免费额度（公开版恒不可用，见 FreeQuota.swift）
    case free
    case unavailable(LocalModelStatus)

    /// 顺序：自己的模型 → Apple 本机模型（免费、不出这台 Mac）→ Zapthen 免费额度 → 都不行
    public static func resolve(hasKey: Bool, local: LocalModelStatus = .current, freeEnabled: Bool = FreeQuota.enabled) -> ModelRoute {
        if hasKey { return .own }
        if local == .available { return .local }
        return freeEnabled ? .free : .unavailable(local)
    }

    public var kind: ModelKind? {
        switch self {
        case .own: .own
        case .local: .local
        case .free: .free
        case .unavailable: nil
        }
    }
}

extension ChatStreaming {
    /// 输入上限（字）。nil = 不限（自己的模型按 AIPrompt.maxTextLength 截）
    public var inputLimit: Int? { nil }
}
