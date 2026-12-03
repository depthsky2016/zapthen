import Foundation
import NaturalLanguage
import Translation

// MARK: 翻译通道：开箱即用优先，自己的模型是高级选项

/// 用户在设置里选的翻译引擎。auto = 用户填过自己的模型就用它（尊重已有配置），否则系统翻译，再不行才提示。
public enum TranslateEngine: String, CaseIterable, Sendable {
    case auto, system, model
    public static let defaultsKey = "translateEngine"
    public var title: String {
        switch self {
        case .auto: L("自动")
        case .system: L("系统翻译（本机离线）")
        case .model: L("我自己的模型")
        }
    }
    /// 设置页那一行「现在会用什么、能不能用」。packReady 为 nil 表示还在查。
    public static func status(engine: TranslateEngine, hasModelKey: Bool, packReady: Bool?, model: String) -> (text: String, ok: Bool) {
        let m = model.trimmingCharacters(in: .whitespacesAndNewlines)
        switch engine {
        case .auto:
            if hasModelKey { return (L("现在用你的模型翻译（%@）", m), true) }
            return systemStatus(packReady)
        case .system: return systemStatus(packReady)
        case .model:
            return hasModelKey ? (L("现在用你的模型翻译（%@）", m), true) : (L("还没填 API Key，翻译不会成功：请在下面填写"), false)
        }
    }

    private static func systemStatus(_ packReady: Bool?) -> (text: String, ok: Bool) {
        switch packReady {
        case .some(true): return (L("现在用系统翻译（本机离线，语言包已就绪）"), true)
        case .some(false): return (L("语言包还没装，翻译不会成功：请先下载，或填入自己的模型"), false)
        case .none: return (L("正在检查语言包…"), true)
        }
    }

    public static func current(_ defaults: UserDefaults = .standard) -> TranslateEngine {
        TranslateEngine(rawValue: defaults.string(forKey: defaultsKey) ?? "") ?? .auto
    }
}

public protocol TranslationChannel: Sendable {
    var id: String { get }
    /// 是否能聊天追问（系统翻译只能翻译一段文字，不能追问）
    var supportsFollowUp: Bool { get }
    /// 这段文字现在能不能走这条通道。只允许做本机查询，不联网。
    func canHandle(text: String) async -> Bool
    func translate(text: String, messages: [ChatMessage]) -> AsyncThrowingStream<String, Error>
}

public enum TranslationError: LocalizedError, Equatable {
    case nothingAvailable

    public var errorDescription: String? {
        switch self {
        case .nothingAvailable:
            L("这段文字现在翻译不了：没认出它的语言，或对应的系统翻译语言包还没装。点菜单栏 Zapthen →「下载翻译语言包…」装一次（之后离线可用，选中的文字不出本机）。")
        }
    }
}

/// 把几条通道串起来：按顺序取第一条「能处理」的；它在出第一个字之前失败就换下一条。
public final class RoutedTranslator: ChatStreaming, @unchecked Sendable {
    private let channels: @Sendable () -> [TranslationChannel]

    public init(channels: @escaping @Sendable () -> [TranslationChannel]) { self.channels = channels }

    /// 按引擎设置排通道：model 只用自己的模型；system 只用系统；auto 见 `TranslateEngine`
    public static func order(engine: TranslateEngine, system: TranslationChannel, model: TranslationChannel,
                             hasOwnModel: Bool) -> [TranslationChannel] {
        switch engine {
        case .system: return [system]
        case .model: return [model]
        case .auto: return hasOwnModel ? [model, system] : [system, model]
        }
    }

    public func stream(messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let text = messages.last(where: { $0.role == "user" })?.content ?? ""
                // 多于一轮用户发言 = 追问，只有能聊天的通道接得住
                let followUp = messages.filter { $0.role == "user" }.count > 1
                var lastError: Error?
                for ch in channels() where !followUp || ch.supportsFollowUp {
                    if Task.isCancelled { break }
                    guard await ch.canHandle(text: text) else { continue }
                    var produced = false
                    do {
                        for try await piece in ch.translate(text: text, messages: messages) {
                            produced = true
                            continuation.yield(piece)
                        }
                        continuation.finish()
                        return
                    } catch {
                        if produced { continuation.finish(throwing: error); return }
                        lastError = error
                    }
                }
                continuation.finish(throwing: lastError ?? TranslationError.nothingAvailable)
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// 用户自己的模型（OpenAI 兼容）。只有填了 key 才算「能处理」。
public struct ModelTranslationChannel: TranslationChannel {
    public let id = "model"
    public let supportsFollowUp = true
    private let client: ChatStreaming
    private let hasKey: @Sendable () -> Bool

    public init(client: ChatStreaming, hasKey: @escaping @Sendable () -> Bool) {
        self.client = client
        self.hasKey = hasKey
    }

    public func canHandle(text: String) async -> Bool { hasKey() }
    public func translate(text: String, messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        client.stream(messages: messages)
    }
}

/// macOS 系统翻译（Translation 框架）：本机离线、不出机、不要 key。语言包要先下载好（系统设置 → 语言与地区 → 翻译语言）；
/// 没下载就算「不能处理」，由路由换下一条。不弹任何下载界面，不抢前台。
public struct SystemTranslationChannel: TranslationChannel {
    public let id = "system"
    public let supportsFollowUp = false

    /// 真正翻译一次（测试里换成假的）
    public typealias Attempt = @Sendable (Plan, String) async throws -> String
    private let attempt: Attempt
    private let warmRetryDelays: [Duration]
    private let status: @Sendable (Plan) async -> LanguageAvailability.Status

    /// - warmRetryDelays：系统翻译服务刚被唤起时会把已装好的包报成 notInstalled，按这几档等一下再试同一个方向
    public init(status: @escaping @Sendable (Plan) async -> LanguageAvailability.Status = { await LanguageAvailability().status(from: $0.source, to: $0.target) },
                warmRetryDelays: [Duration] = [.milliseconds(400), .milliseconds(700), .milliseconds(1100)],
                attempt: @escaping Attempt = SystemTranslationChannel.systemAttempt) {
        self.warmRetryDelays = warmRetryDelays
        self.status = status
        self.attempt = attempt
    }

    public static let systemAttempt: Attempt = { plan, text in
        // installedSource：只用本机已有的包，没装就抛错，不弹下载界面
        let session = TranslationSession(installedSource: plan.source, target: plan.target)
        return try await session.translate(text).targetText
    }

    /// 系统翻译服务（translationd）闲一阵就退出，下次被唤起的头几百毫秒里，翻译本身也会把已装好的包报成 notInstalled
    /// （2026-11-18 本机日志：19:43:33.97 进程冷启动，34.51 翻译报 notInstalled，紧接着再选一次就成功）。
    public static func isColdStartMiss(_ error: Error) -> Bool {
        String(describing: error).contains("notInstalled")
    }

    /// 小条弹出时先把系统翻译服务叫醒，等用户点「翻译」时它已经就绪。只做本机查询，20 秒内最多一次
    public static func warmUp(now: Date = Date()) {
        guard WarmUpClock.shared.shouldFire(at: now) else { return }
        Task.detached(priority: .utility) {
            _ = await LanguageAvailability().status(from: Locale.Language(identifier: "en"), to: Locale.Language(identifier: "zh-Hans"))
        }
    }

    final class WarmUpClock: @unchecked Sendable {
        static let shared = WarmUpClock()
        private let lock = NSLock()
        private var last: Date?
        let interval: TimeInterval = 20
        func shouldFire(at now: Date) -> Bool {
            lock.lock(); defer { lock.unlock() }
            if let last, now.timeIntervalSince(last) < interval { return false }
            last = now
            return true
        }
    }

    public struct Plan: Equatable, Sendable {
        public var source: Locale.Language
        public var target: Locale.Language
    }

    /// 方向：识别出的源语言是中文就译成英文，其余（含日文、韩文）译成简体中文。nil = 无法判断源语言或源 = 目标
    public static func plan(for text: String) -> Plan? {
        let rec = NLLanguageRecognizer()
        rec.processString(text)
        guard let dom = rec.dominantLanguage, dom != .undetermined else { return nil }
        let source = Locale.Language(identifier: dom.rawValue)
        let toEnglish = source.languageCode == Locale.LanguageCode("zh")
        let target = Locale.Language(identifier: toEnglish ? "en" : "zh-Hans")
        if source.languageCode == target.languageCode { return nil }
        return Plan(source: source, target: target)
    }

    /// 候选方向，按可信度排：NL 识别的前几名，再补一个按文字种类的兜底（短词、专有名词识别常常不准）
    public static func candidatePlans(for text: String) -> [Plan] {
        var codes: [String] = []
        let rec = NLLanguageRecognizer()
        rec.processString(text)
        for (lang, conf) in rec.languageHypotheses(withMaximum: 4).sorted(by: { $0.value > $1.value }) where conf >= 0.1 && lang != .undetermined {
            codes.append(lang.rawValue)
        }
        var hasHan = false, hasKana = false, hasHangul = false, hasLatin = false
        for u in text.unicodeScalars {
            switch u.value {
            case 0x4E00...0x9FFF, 0x3400...0x4DBF: hasHan = true
            case 0x3040...0x30FF: hasKana = true
            case 0xAC00...0xD7AF: hasHangul = true
            case 0x41...0x5A, 0x61...0x7A: hasLatin = true
            default: break
            }
        }
        if hasKana { codes.append("ja") } else if hasHan { codes.append("zh-Hans") }
        if hasHangul { codes.append("ko") }
        if hasLatin { codes.append("en") }
        var seen = Set<String>()
        var out: [Plan] = []
        for c in codes {
            let source = Locale.Language(identifier: c)
            guard let sc = source.languageCode?.identifier, seen.insert(sc).inserted else { continue }
            let toEnglish = sc == "zh"
            let target = Locale.Language(identifier: toEnglish ? "en" : "zh-Hans")
            if source.languageCode == target.languageCode { continue }
            out.append(Plan(source: source, target: target))
        }
        return out
    }

    /// 能试的方向：已装好的排前面，其次是「系统说支持、但这一刻没报已装」的。
    /// 不拿状态查询当闸门：翻译服务隔一阵没用，第一次查会把已装好的包报成未就绪（2026-11-10 实测：同一段 447 字英文，
    /// 第一次查 316ms 返回 🟡 被判「没装」报错，20 秒后同样的查询 6ms 返回已装、翻译成功）。真正说了算的是下面那次翻译本身
    public static func usablePlans(for text: String,
                                   status: (Plan) async -> LanguageAvailability.Status = { await LanguageAvailability().status(from: $0.source, to: $0.target) }) async -> [Plan] {
        var installed: [Plan] = [], maybe: [Plan] = []
        for plan in candidatePlans(for: text) {
            switch await status(plan) {
            case .installed: installed.append(plan)
            case .supported: maybe.append(plan)
            default: break
            }
        }
        return installed + maybe
    }

    /// 只查不下载：设置页、语言包页显示「装好没有」。没装的结果隔一会儿再问，躲开上面那种刚醒时的误报
    public static func packInstalled(_ pairs: [(Locale.Language, Locale.Language)]) async -> Bool {
        for attempt in 0..<3 {
            var all = true
            for (s, t) in pairs where await LanguageAvailability().status(from: s, to: t) != .installed { all = false; break }
            if all { return true }
            if attempt < 2 { try? await Task.sleep(for: .milliseconds(600)) }
        }
        return false
    }

    public func canHandle(text: String) async -> Bool { !(await Self.usablePlans(for: text, status: status)).isEmpty }

    public func translate(text: String, messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let plans = await Self.usablePlans(for: text, status: status)
                // 冷启动重试的额度整次共用：服务醒了之后其余方向的回答就是真的，不再等
                var delays = warmRetryDelays[...]
                for (i, plan) in plans.enumerated() {
                    while !Task.isCancelled {
                        do {
                            let out = try await attempt(plan, text)
                            if i > 0 || delays.count < warmRetryDelays.count {
                                Log.info("translate", "系统翻译 成功 方向\(i + 1) 冷启动重试\(warmRetryDelays.count - delays.count)次")
                            }
                            continuation.yield(out)
                            continuation.finish()
                            return
                        } catch {
                            Log.info("translate", "系统翻译 方向\(plan.source.minimalIdentifier)→\(plan.target.minimalIdentifier) 失败 \(String(describing: error).prefix(80))")
                            guard Self.isColdStartMiss(error), let wait = delays.popFirst() else { break }
                            try? await Task.sleep(for: wait)
                        }
                    }
                    if Task.isCancelled { break }
                }
                Log.info("translate", "系统翻译 不可用 候选=\(plans.count)")
                continuation.finish(throwing: TranslationError.nothingAvailable)
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// 0.58.6：点「问一下」/ 翻译时要不要先去设置填模型。问一下只能用模型；翻译只有引擎选了「只用模型」才必须有密钥
public enum ModelSetup {
    /// 0.69.0：问一下 / 改写在没填 key 时用 Mac 自带的本机模型，本机也用不了才算「要配置」
    public static func needed(for action: ActionID, hasKey: Bool, engine: TranslateEngine, local: LocalModelStatus = .current,
                              freeEnabled: Bool = FreeQuota.enabled) -> Bool {
        guard !hasKey else { return false }
        switch action {
        case .ask, .rewrite: return local != .available && !freeEnabled
        case .translate: return engine == .model
        default: return false
        }
    }
}
