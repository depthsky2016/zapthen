import Foundation

// MARK: AI 指令：提示词 → 用户自己的模型跑一次 → 整形 → 复制
//
// 与「问一下」的区别：这里要的是「一段能直接粘走的结果」，不是对话。所以不流式（等整段回来再复制，不会复制到半截），
// 结果再经本地整形（提示词写得再好，模型也会偶尔加引号、多说一行），失败原因落成固定枚举。

/// 结果整形方式。nil = 只去首尾空白与代码块围栏。
public enum AIPostprocess: String, Codable, Sendable {
    case wechatRemark = "wechat-remark"
}

/// 提示词模板：`{text}` 换成选中文字，`{app}` 换成来源 App 名。
public enum AIPrompt {
    public static let placeholders = ["{text}", "{app}"]
    /// 选中文字太长时截断，免得一次把整篇文章发给模型
    public static let maxTextLength = 4000
    public static let maxPromptLength = 4000

    /// nil 表示合法
    public static func validate(_ prompt: String) -> String? {
        let t = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return L("请填提示词") }
        if !t.contains("{text}") { return L("提示词里要有 {text}（会换成选中的文字）") }
        if t.count > maxPromptLength { return L("提示词太长了") }
        return nil
    }

    public static func render(_ template: String, text: String, app: String?) -> String {
        template
            .replacingOccurrences(of: "{app}", with: app ?? "")
            .replacingOccurrences(of: "{text}", with: String(text.prefix(maxTextLength)))
    }

    /// 新建 AI 指令时编辑页里预填的模板
    public static let defaultTemplate = """
        请按下面的要求处理我选中的文字，只输出结果本身，不要解释，不要加引号。

        要求：把它整理成一句话的摘要。

        选中的文字：
        {text}
        """

    /// 预设「微信备注」的提示词
    public static let wechatRemark = """
        我在微信里加了一位新朋友，下面是对方发来的自我介绍。请整理成一行微信备注，格式严格为：姓名丨公司丨岗位

        规则：
        - 分隔符是「丨」（U+4E28），不是竖线 |。
        - 缺哪一项，就省略那一项和它前后的分隔符；不要写「未知」，不要编造介绍里没有的信息。
        - 公司写常用简称（如「字节跳动」，不写「北京字节跳动科技有限公司」）；岗位保留原样，去掉「负责」「担任」这类动词。
        - 介绍里有多个人时，只写自称「我」的那一位。
        - 只输出这一行，不加引号，不加解释，不换行。

        对方的介绍：
        {text}
        """
}

public enum AIFailure: Equatable, Sendable {
    case noModel
    case timeout
    case apiError(String)
    case emptyResult
    /// 本机模型的说明（拒答 / 太长 / 语言不支持），已经是给用户看的中文
    case local(String)
    /// 0.70.0：免费额度的错误码（次数用完 / 暂停 / 太长）
    case free(String)

    public var message: String {
        switch self {
        case .noModel: LocalModelText.unavailable(LocalModelStatus.current == .available ? .notEligible : LocalModelStatus.current)
        case .timeout: L("模型这次没有及时回应，稍后再试一次")
        case .apiError(let why): L("模型接口出错：%@", why)
        case .emptyResult: L("模型没有给出结果，换个说法或再试一次")
        case .local(let why): why
        case .free(let code): FreeQuota.message(for: code)
        }
    }

    /// 遥测用的失败原因：只有枚举，没有任何文字内容
    public var telemetryReason: TelemetryEvent.FailReason {
        switch self {
        case .noModel: .noModel
        case .timeout: .timeout
        case .apiError: .apiError
        case .emptyResult: .emptyResult
        case .local: .apiError
        case .free(let code): code.hasPrefix("quota") ? .quota : .apiError
        }
    }
}

public enum AIOutcome: Equatable, Sendable {
    /// note：整形时做过的事，需要告诉用户（如「已截短」）
    case success(text: String, note: String?)
    case failure(AIFailure)
    case cancelled

    /// 在成功结果上再加一句说明（已有说明时两句都留）
    public func addingNote(_ extra: String) -> AIOutcome {
        guard case .success(let text, let note) = self else { return self }
        return .success(text: text, note: note.map { $0 + "；" + extra } ?? extra)
    }
}

private struct AITimeout: Error {}

extension ChatStreaming {
    /// 把流式回答收成整段（AI 指令用）；超时抛 AITimeout
    func collect(_ messages: [ChatMessage], timeout: TimeInterval) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask {
                var out = ""
                for try await piece in self.stream(messages: messages) { out += piece }
                return out
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(max(timeout, 0.01) * 1_000_000_000))
                throw AITimeout()
            }
            defer { group.cancelAll() }
            return try await group.next() ?? ""
        }
    }
}

public enum AIRunner {
    static let system = "你是 Mac 划词工具里的文字处理助手。严格按用户的要求处理给出的文字，只输出结果本身：不寒暄，不解释，不加引号和标题。"

    public static func messages(for action: CustomAction, text: String, app: String?, fromImage: Bool = false, prominent: [String] = []) -> [ChatMessage] {
        var user = AIPrompt.render(action.prompt, text: text, app: app)
        // 用户已添加的「微信备注」存的是添加时那份提示词，长度、品牌名、图片这几条规则在运行时补上，旧的也生效
        if action.post == .wechatRemark { user += "\n\n" + WeChatRemark.extraRules(fromImage: fromImage, prominent: prominent) }
        return [.init(role: "system", content: system), .init(role: "user", content: user)]
    }

    public static func run(_ action: CustomAction, text: String, app: String?, fromImage: Bool = false, prominent: [String] = [], client: ChatStreaming,
                           timeout: TimeInterval = 30) async -> AIOutcome {
        let (input, clipped) = clipInput(text, client: client)
        let outcome = await run(messages: messages(for: action, text: input, app: app, fromImage: fromImage, prominent: prominent), post: action.post, client: client, timeout: timeout)
        return clipped ? outcome.addingNote(L("这段太长，只处理了前面 %lld 字", Int64(input.count))) : outcome
    }

    /// 本机模型上下文小：超过上限就截前面一段，并告诉用户
    public static func clipInput(_ text: String, client: ChatStreaming) -> (text: String, clipped: Bool) {
        guard let limit = client.inputLimit, text.count > limit else { return (text, false) }
        return (String(text.prefix(limit)), true)
    }

    /// 按给定的整段对话跑一次（第一次 / 接着改都走这里）
    public static func run(messages: [ChatMessage], post: AIPostprocess?, client: ChatStreaming, timeout: TimeInterval = 30) async -> AIOutcome {
        let raw: String
        do {
            raw = try await client.collect(messages, timeout: timeout)
        } catch is CancellationError {
            return .cancelled
        } catch is AITimeout {
            return .failure(.timeout)
        } catch LLMError.noAPIKey {
            return .failure(.noModel)
        } catch LocalModelError.unavailable {
            return .failure(.noModel)
        } catch LLMError.free(let code) {
            return .failure(.free(code))
        } catch {
            if Task.isCancelled { return .cancelled }
            let why = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return .failure(error is LocalModelError ? .local(why) : .apiError(String(why.prefix(120))))
        }
        if Task.isCancelled { return .cancelled }
        return shape(raw, post: post)
    }

    /// 「接着改」四个快捷改法发给模型的要求（提示词，不本地化）
    public enum RefineAsk {
        public static let shorter = "更短一些，保留关键信息"
        public static let formal = "语气更正式、更礼貌"
        public static let casual = "更口语、更自然，像平时说话"
        public static let toChinese = "翻译成自然通顺的简体中文"
        public static let toEnglish = "翻译成自然地道的英文"
    }

    /// 「接着改」：在原来的对话后面接上一版结果和这次的要求
    public static func refineMessages(_ history: [ChatMessage], previous: String, instruction: String) -> [ChatMessage] {
        history + [
            .init(role: "assistant", content: previous),
            .init(role: "user", content: "按这个要求改你上一次的结果：\(instruction)\n只输出改好的结果本身，不要解释，不要加引号。"),
        ]
    }

    public static func shape(_ raw: String, for action: CustomAction) -> AIOutcome { shape(raw, post: action.post) }

    /// 本地整形：去围栏 / 引号 / 多余行，按预设规范格式
    public static func shape(_ raw: String, post: AIPostprocess?) -> AIOutcome {
        switch post {
        case .wechatRemark:
            guard let r = WeChatRemark.clean(raw) else { return .failure(.emptyResult) }
            return .success(text: r.text, note: r.truncated ? L("备注太长，已截短（微信备注有长度上限）") : nil)
        case nil:
            let t = AIOutput.stripFences(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? .failure(.emptyResult) : .success(text: t, note: nil)
        }
    }
}

public enum AIOutput {
    /// 去掉模型爱加的 ``` 围栏（连同语言标记行）
    public static func stripFences(_ s: String) -> String {
        var lines = s.components(separatedBy: "\n")
        while let f = lines.first, f.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeFirst() }
        while let l = lines.last, l.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        if let f = lines.first, f.trimmingCharacters(in: .whitespaces).hasPrefix("```") { lines.removeFirst() }
        if let l = lines.last, l.trimmingCharacters(in: .whitespaces).hasPrefix("```") { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    /// 成对的引号 / 书名号整体包住时去掉
    static func stripOuterQuotes(_ s: String) -> String {
        let pairs: [(Character, Character)] = [("\"", "\""), ("“", "”"), ("「", "」"), ("『", "』"), ("'", "'"), ("‘", "’"), ("`", "`"), ("《", "》")]
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        var changed = true
        while changed, t.count >= 2 {
            changed = false
            for (a, b) in pairs where t.first == a && t.last == b {
                t = String(t.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
                changed = true
            }
        }
        return t
    }
}

/// 微信备注：「姓名丨公司丨岗位」一行，分隔符 U+4E28，缺项省略，超长从岗位 → 公司截短。
public enum WeChatRemark {
    public static let separator = "丨"                   // U+4E28
    /// 备注长度上限，单位：汉字等全角字符算 2，其余算 1。
    /// 2026-11-16 改成 32（16 个汉字）：作者 在 Mac 微信实测，约 50 的两条（「Anna Wong丨Pinewood Wisdom Inc.丨Capital Market VP」等）
    /// 粘贴进备注不对，24 的「胡珍妮丨唯快资山丨合伙人」正常；与 2018 年爱范儿「备注名限制 16」一致。原来的 64 来自第三方测试，不成立。
    /// 官方仍未说明，实测不对时只改这一个数。
    public static let maxWidth = 32

    /// 运行时补在提示词后面的规则：长度上限（让模型自己挑简称，而不是事后硬截）；文字来自图片时提醒有错字、交叉印证
    public static func extraRules(fromImage: Bool, prominent: [String] = []) -> String {
        var rules = [
            "「公司」一项优先写对方的品牌或产品名（大家平时叫的那个名字，名片上通常是 Logo 旁边、字号最大的那个），它和营业执照上的公司名不一样时用品牌名；只有找不到品牌名时才用公司简称。不要把英文公司名自己音译成中文。",
            "长度硬上限：整行不超过 \(maxWidth / 2) 个汉字（英文字母、数字、空格、符号算半个，分隔符「丨」算一个汉字）。",
            "放不下时依次压缩：公司改用最短的常用简称或品牌名（去掉「有限公司」「科技」「Inc.」「Co., Ltd.」这类后缀）；岗位改用最短说法（如「创始人兼首席执行官」写「创始人CEO」，「Capital Market VP」写「资本市场VP」）；还放不下就去掉岗位。",
            "介绍里中英文都有时，姓名、公司、岗位用中文；姓名只写一种，有中文名就只写中文名，不带英文名。",
        ]
        if fromImage {
            if !prominent.isEmpty {
                rules.append("名片上字号最大的几行是：" + prominent.map { "「\($0)」" }.joined(separator: "、") + "。其中不是人名的那个通常就是品牌或产品名。")
            }
            rules.append("这段文字是从名片或截图上自动识别出来的，可能有错字、漏字和无关的行（地址、标语、二维码旁的乱码）。姓名里的汉字只能照抄识别出来的，不许根据拼音、英文名或邮箱前缀改字或补字（同音字太多，「xiaodi」可能是「箫笛」也可能是「晓迪」）；识别结果里没有中文名就写英文名。公司识别得明显不通的中文（如「资山」「料技」），改用品牌名、英文名或网址里能确认的写法，确实无法确定就省略那一项，不要猜。")
        }
        return "补充规则：\n" + rules.map { "- " + $0 }.joined(separator: "\n")
    }

    /// 模型常把「丨」写成这些
    private static let separatorLookalikes: Set<Character> = ["|", "｜", "│", "¦", "┃", "∣", "丨"]
    private static let placeholders: Set<String> = ["未知", "无", "暂无", "未提供", "不详", "n/a", "na", "none", "null", "-", "—", "–", "/"]
    private static let labelPrefixes = ["备注：", "备注:", "备注名：", "备注名:", "微信备注：", "微信备注:", "输出：", "输出:", "结果：", "结果:"]

    public static func clean(_ raw: String) -> (text: String, truncated: Bool)? {
        let body = AIOutput.stripFences(raw)
        // 只取第一条非空行（模型有时会在下面补一句解释）
        guard let first = body.components(separatedBy: .newlines).map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty }) else { return nil }
        var line = AIOutput.stripOuterQuotes(first)
        for p in labelPrefixes where line.hasPrefix(p) { line = String(line.dropFirst(p.count)); break }
        line = AIOutput.stripOuterQuotes(line)
        let unified = String(line.map { separatorLookalikes.contains($0) ? Character(separator) : $0 })
        var segments = unified.components(separatedBy: separator)
            .map { AIOutput.stripOuterQuotes($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !placeholders.contains($0.lowercased()) }
        guard !segments.isEmpty else { return nil }
        let truncated = fit(&segments)
        return (segments.joined(separator: separator), truncated)
    }

    public static func width(_ s: String) -> Int { s.unicodeScalars.reduce(0) { $0 + scalarWidth($1) } }

    private static func scalarWidth(_ u: Unicode.Scalar) -> Int {
        switch u.value {
        case 0x1100...0x115F, 0x2E80...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE6F, 0xFF00...0xFF60, 0xFFE0...0xFFE6,
             0x3000...0x303F, 0x2026, 0x20000...0x2FFFD: return 2
        default: return 1
        }
    }

    /// 公司名里可以去掉的后缀（长的在前）
    static let companySuffixes = ["科技股份有限公司", "科技有限责任公司", "科技有限公司", "股份有限公司", "有限责任公司", "有限公司", "集团", "科技",
                                  "Technology Co., Ltd.", "Technology Co., Ltd", "Technology Co. Ltd.", "Technology Co. Ltd", "Co., Ltd.", "Co., Ltd", "Co. Ltd.", "Co. Ltd",
                                  "Inc.", "Inc", "Ltd.", "Ltd", "LLC", "Limited", "Technology", "Technologies", "Group"]

    /// 放得下就原样。放不下（模型没守住长度）依次：公司去掉「有限公司」「Inc.」这类后缀 → 去掉岗位 → 截短最后一段；姓名那一段不动。返回是否动过。
    static func fit(_ segments: inout [String]) -> Bool {
        func total() -> Int { width(segments.joined(separator: separator)) }
        guard total() > maxWidth else { return false }
        if segments.count >= 2 {
            var company = segments[1]
            var stripped = true
            while stripped {
                stripped = false
                for suffix in companySuffixes where company.count > suffix.count && company.lowercased().hasSuffix(suffix.lowercased()) {
                    company = String(company.dropLast(suffix.count)).trimmingCharacters(in: CharacterSet(charactersIn: " ,，.")); stripped = true; break
                }
            }
            if !company.isEmpty { segments[1] = company }
        }
        if total() > maxWidth, segments.count >= 3 { segments.removeLast(segments.count - 2) }
        while total() > maxWidth, segments.count > 1 {
            let last = segments.count - 1
            let others = width(segments[..<last].joined(separator: separator) + separator)
            let room = maxWidth - others
            let cut = prefix(segments[last], width: room - width("…"))
            if room <= 0 || cut.count < 2 { segments.removeLast() } else { segments[last] = cut + "…"; break }
        }
        if segments.count == 1, width(segments[0]) > maxWidth { segments[0] = prefix(segments[0], width: maxWidth - width("…")) + "…" }
        return true
    }

    private static func prefix(_ s: String, width w: Int) -> String {
        var used = 0, out = ""
        for ch in s {
            let cw = ch.unicodeScalars.reduce(0) { $0 + scalarWidth($1) }
            if used + cw > w { break }
            used += cw; out.append(ch)
        }
        return out
    }
}

/// 选中的文字像不像一段自我介绍（给「微信备注」加分用）。宁可漏，不要滥：要有明确线索才算。
public enum SelfIntroDetector {
    static let keywords = ["我是", "我叫", "我姓", "本人", "目前在", "就职", "任职", "负责", "担任", "创始人", "合伙人", "联合创始", "公司", "岗位", "职位", "职务", "来自",
                           "经理", "总监", "工程师", "架构师", "总裁", "主管", "负责人", "设计师", "投资人", "研究员", "顾问", "很高兴认识", "幸会", "请多关照", "多多指教", "my name is", "i'm ", "i am ", "i work", "i’m ", "title", "founder", "ceo", "cto", "coo", "vp of", "manager at"]
    private static let phone = try! NSRegularExpression(pattern: #"(?<![0-9])1[3-9][0-9]{9}(?![0-9])"#)
    private static let email = try! NSRegularExpression(pattern: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#)

    public static func looksLikeIntro(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (6...1500).contains(t.count) else { return false }
        let range = NSRange(t.startIndex..., in: t)
        if phone.firstMatch(in: t, range: range) != nil || email.firstMatch(in: t, range: range) != nil { return true }
        let lower = t.lowercased()
        return keywords.contains { lower.contains($0) }
    }
}

/// 内置的 AI 指令预设（扩展库里的展示卡 + 一键添加）
public enum AIPresets {
    public static let wechatRemarkID = "wechat-remark"

    /// 预设 id → 生成动作用的参数。名称是中文键（添加时经 L）
    struct Spec { let id: String; let name: String; let symbol: String; let prompt: String; let post: AIPostprocess? }
    static let specs: [Spec] = [
        Spec(id: wechatRemarkID, name: LKey("微信备注"), symbol: "person.text.rectangle", prompt: AIPrompt.wechatRemark, post: .wechatRemark),
        Spec(id: "ai-summarize", name: LKey("AI 总结"), symbol: "text.alignleft", prompt: common("把下面的文字总结成最多三句话，抓结论和数字，用原文的语言。"), post: nil),
        Spec(id: "ai-explain", name: LKey("AI 解释"), symbol: "lightbulb", prompt: common("用通俗的话解释下面这段内容（可能是术语、代码、报错或一段话）：先一句话说它是什么，再说关键点；不超过 150 字，用中文。"), post: nil),
        Spec(id: "ai-polish", name: LKey("AI 润色"), symbol: "wand.and.stars", prompt: common("在不改变原意、不增删信息的前提下润色下面的文字，让它更通顺自然；保持原文的语言和语气；只给润色后的全文。"), post: nil),
        Spec(id: "ai-reply", name: LKey("AI 回复草稿"), symbol: "arrowshape.turn.up.left", prompt: common("下面是我收到的一段消息，来自「{app}」。替我写一条可以直接发出的回复：简短、礼貌、直接回应对方的问题或请求；语言与对方一致；不要编造我没提供的事实，缺信息就用一句话反问。"), post: nil),
    ]

    /// 通用提示词骨架：要求 + 选中的文字
    private static func common(_ ask: String) -> String { "请按下面的要求处理我选中的文字，只输出结果本身，不要解释，不要加引号。\n\n要求：\(ask)\n\n选中的文字：\n{text}" }

    /// 扩展库里的展示卡（只在 App 里合进来，不进线上 JSON）
    public static let cards: [ExtensionPreset] = [
        ExtensionPreset(id: wechatRemarkID, name: LKey("微信备注"), symbol: "person.text.rectangle", urlTemplate: "",
                        category: LKey("邮件与通信"), summary: LKey("选中对方的自我介绍，生成一行备注并复制"),
                        note: LKey("用你在 设置 → AI 与翻译 里配置的模型；添加后可以在「选中文字」页点铅笔改提示词"),
                        keywords: ["微信", "WeChat", "备注", "通讯录", "名片", "好友", "联系人", "AI", "自我介绍", "remark", "contact"],
                        featured: true, aiPreset: true),
        ExtensionPreset(id: "ai-summarize", name: LKey("AI 总结"), symbol: "text.alignleft", urlTemplate: "",
                        category: LKey("AI 助手"), summary: LKey("选中长文，三句话讲完重点"),
                        note: LKey("用你在 设置 → AI 与翻译 里配置的模型；结果自动复制，在输入框里选中时可一键替换"),
                        keywords: ["总结","摘要","概括","summary","tldr","AI"], featured: false, aiPreset: true),
        ExtensionPreset(id: "ai-explain", name: LKey("AI 解释"), symbol: "lightbulb", urlTemplate: "",
                        category: LKey("AI 助手"), summary: LKey("看不懂的术语、代码、报错，用大白话讲清楚"),
                        note: LKey("用你在 设置 → AI 与翻译 里配置的模型；结果自动复制，在输入框里选中时可一键替换"),
                        keywords: ["解释","看不懂","术语","报错","explain","AI"], featured: false, aiPreset: true),
        ExtensionPreset(id: "ai-polish", name: LKey("AI 润色"), symbol: "wand.and.stars", urlTemplate: "",
                        category: LKey("AI 助手"), summary: LKey("保持原意，让文字更通顺，可直接替换原文"),
                        note: LKey("用你在 设置 → AI 与翻译 里配置的模型；结果自动复制，在输入框里选中时可一键替换"),
                        keywords: ["润色","改写","修改","优化","polish","rewrite","AI"], featured: false, aiPreset: true),
        ExtensionPreset(id: "ai-reply", name: LKey("AI 回复草稿"), symbol: "arrowshape.turn.up.left", urlTemplate: "",
                        category: LKey("AI 助手"), summary: LKey("选中对方的消息，生成一条能直接发的回复"),
                        note: LKey("用你在 设置 → AI 与翻译 里配置的模型；结果自动复制，在输入框里选中时可一键替换"),
                        keywords: ["回复","回信","reply","邮件","消息","AI"], featured: false, aiPreset: true),
    ]

    /// 0.69.0：内置「改写」用的提示词（不进扩展库、不存进用户的动作列表）
    public static let rewritePrompt = common("这是我自己写、还没发出去的一段文字，来自「{app}」。改写得更通顺、清楚：不改变原意，不增删事实，保持原文的语言；语气符合那个场合（聊天像聊天，邮件像邮件），不要变得客套。只给改写后的全文。")

    public static var rewrite: CustomAction {
        .ai(name: L("改写"), symbol: "wand.and.stars", prompt: rewritePrompt, presetID: "rewrite", post: nil)
    }

    public static func action(forPreset id: String) -> CustomAction? {
        guard let s = specs.first(where: { $0.id == id }) else { return nil }
        return .ai(name: L(s.name), symbol: s.symbol, prompt: s.prompt, presetID: s.id, post: s.post)
    }
}
