import Foundation

// 0.41.0（卡 41）：繁简、拼音、密码在底座上的全部注册。这个文件是唯一的接线处——模块不另造窗口、定时器、联网层、权限请求：
//   变换      六个变换登记进文本变换注册表一次，小条（添加更多动作）/ 面板口令 / 粘贴列表（换格式）三处自动出现   → TextTransformRegistry
//   口令      「繁 你好」「简 你好」「拼音 你好」「密码 16」，每个变换一个提供者，回车复制结果                       → PanelProviderRegistry（B9）
//   命令      每个变换一条「复制结果」命令（带随行文字）                                                         → CommandTable（B4）
// 没加载对应插件时：三处出口都不出现，面板不解析这几个口令，不读不写任何文件，不联网。

@MainActor
public enum TextToolsModule {
    /// App 层接的：把文字写进剪贴板（secret = 带自有标记，剪贴板历史不记）、底部轻提示
    public static var writeText: (_ text: String, _ secret: Bool) -> Void = { _, _ in }
    public static var showMessage: (String) -> Void = { _ in }
    /// 遥测出口：测试换成记录器
    public static var track: (TelemetryEvent) -> Void = { Telemetry.shared.track($0) }

    /// 面板口令前缀（匹配数据）：中文、各语言常用写法都认；前缀后面要空一格
    public static let panelPrefixes = (hant: ["繁体", "繁體", "繁", "traditional"], hans: ["简体", "簡體", "简", "simplified"],
                                       pinyin: ["拼音", "pinyin", "py"], password: ["密码", "密碼", "password", "pwd"])

    /// 设置里「试试」按钮填进面板的例句：中日韩界面用中文口令，其余语言用英文口令（例句里的汉字是要转的内容）
    nonisolated public static func tryQuery(_ plugin: ToolPlugin) -> String? {
        let cjk = ["zh-Hans", "zh-Hant", "ja", "ko"].contains(Localizer.effectiveLanguage)
        switch plugin {
        case .chineseConvert: return cjk ? "繁 你好" : "traditional 你好"
        case .pinyin: return cjk ? "拼音 你好" : "pinyin 你好"
        case .password: return cjk ? "密码 16" : "password 16"
        default: return nil
        }
    }

    /// 六个内置变换（也是三处出口的全部材料）
    public static func builtinSpecs() -> [TextTransformSpec] {
        return [
            TextTransformSpec(id: "hant", kind: .hant, plugin: .chineseConvert, titleKey: LKey("转繁体"), summaryKey: LKey("选中的简体文字转成繁体，只转字形，在本机完成"),
                              symbol: "character.textbox", prefixes: panelPrefixes.hant, keywords: ["繁体", "繁體", "简转繁", "traditional chinese", "hant"]) { s in
                ChineseText.toTraditional(s).map { TextTransformOutput(text: $0) }
            },
            TextTransformSpec(id: "hans", kind: .hans, plugin: .chineseConvert, titleKey: LKey("转简体"), summaryKey: LKey("选中的繁体文字转成简体，只转字形，在本机完成"),
                              symbol: "character.textbox", prefixes: panelPrefixes.hans, keywords: ["简体", "簡體", "繁转简", "simplified chinese", "hans"]) { s in
                ChineseText.toSimplified(s).map { TextTransformOutput(text: $0) }
            },
            TextTransformSpec(id: "pinyin.tone", kind: .pinyinTone, plugin: .pinyin, titleKey: LKey("转拼音（带声调）"), summaryKey: LKey("选中的汉字转成带声调的拼音，在本机完成"),
                              symbol: "textformat.characters", prefixes: panelPrefixes.pinyin, keywords: ["拼音", "声调", "pinyin", "tones"], panelBonus: { ToolDefaults.pinyinForm() == .tone ? 5 : 0 }) { s in
                PinyinText.withTones(s).map { TextTransformOutput(text: $0, note: L("多音字可能不准")) }
            },
            TextTransformSpec(id: "pinyin.plain", kind: .pinyinPlain, plugin: .pinyin, titleKey: LKey("转拼音（无声调）"), summaryKey: LKey("选中的汉字转成不带声调的拼音，在本机完成"),
                              symbol: "textformat.characters", prefixes: panelPrefixes.pinyin, keywords: ["拼音", "无声调", "pinyin"], panelBonus: { ToolDefaults.pinyinForm() == .plain ? 5 : 0 }) { s in
                PinyinText.plain(s).map { TextTransformOutput(text: $0, note: L("多音字可能不准")) }
            },
            TextTransformSpec(id: "pinyin.initials", kind: .pinyinInitials, plugin: .pinyin, titleKey: LKey("转拼音首字母"), summaryKey: LKey("选中的汉字取每个字拼音的第一个字母，在本机完成"),
                              symbol: "textformat.characters", prefixes: panelPrefixes.pinyin, keywords: ["拼音", "首字母", "缩写", "initials", "pinyin"], panelBonus: { ToolDefaults.pinyinForm() == .initials ? 5 : 0 }) { s in
                PinyinText.initials(s).map { TextTransformOutput(text: $0, note: L("多音字可能不准")) }
            },
            TextTransformSpec(id: "password", kind: .password, plugin: .password, titleKey: LKey("生成密码"), summaryKey: LKey("一句话生成随机密码，不进剪贴板历史"),
                              symbol: "key", prefixes: panelPrefixes.password, keywords: ["密码", "password", "random password"], needsInput: false) { rest in
                let options = PasswordOptions.parse(rest)
                guard let p = PasswordGenerator.generate(options) else { return nil }
                let note = options.symbols ? L("%lld 位 · 回车复制，不进剪贴板历史", options.length) : L("%lld 位 · 不含符号 · 回车复制，不进剪贴板历史", options.length)
                return TextTransformOutput(text: p, note: note, secret: true)
            },
        ]
    }

    /// 登记变换、面板口令、命令。启动时调一次；测试传自己的注册表
    public static func install(registry: TextTransformRegistry = .shared, providers: PanelProviderRegistry = .shared, commands: CommandTable = .shared) {
        for spec in builtinSpecs() { registry.register(spec) }
        for p in registry.panelProviders() { providers.register(p) }
        for spec in registry.specs {
            // 0.42.0 收口：不需要输入的（生成密码）是一个完整动作——可以固定、可以绑键，按下就生成一个并复制；要输入文字的（转繁体、拼音）只在结果行 / 小条上用，带着结果文字执行
            let standalone = !spec.needsInput
            commands.register(CommandSpec(id: spec.commandID, title: { spec.title }, symbol: spec.symbol, plugin: spec.plugin, canPin: standalone, canBind: standalone) { call in
                if standalone, call.payload.isEmpty {
                    if let out = spec.apply("") { copyResult(out.text, spec: spec) }
                    return
                }
                copyResult(call.payload, spec: spec)
            })
        }
    }

    /// 把一个变换的结果复制出去。密码带自有标记（剪贴板历史不记）；遥测只记变换种类
    public static func copyResult(_ text: String, spec: TextTransformSpec) {
        guard !text.isEmpty else { return }
        let secret = spec.kind == .password
        writeText(text, secret)
        track(.textTransform(kind: spec.kind))
        showMessage(secret ? L("已复制，不会留在剪贴板历史里") : L("已复制"))
    }

    /// 小条 / 粘贴列表用：跑一个变换。变换所属的插件没加载返回 nil（调用方当作这个动作不可用）
    public static func run(_ id: String, text: String, loaded: Set<ToolPlugin>, registry: TextTransformRegistry = .shared) -> (spec: TextTransformSpec, output: TextTransformOutput)? {
        guard let spec = registry.spec(id), loaded.contains(spec.plugin), spec.needsInput else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxInput, let out = spec.apply(trimmed) else { return nil }
        return (spec, out)
    }

    /// 一次最多转多少字：免得选中整篇文章把小条卡住
    public static let maxInput = 20_000
}
