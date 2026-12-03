import Foundation

// 0.41.0（卡 41）底座补充：文本变换注册表。
// 以前：一个「选中一段文字就能转成别的样子」的动作要在三处各实现一次——选中文字小条、面板口令、粘贴列表（再加命令表），每处各写触发、各写执行。
// 现在：一个变换 = 注册一份 `TextTransformSpec`（名字、图标、所属插件、面板口令前缀、变换函数），注册一次，三处出口自动出现：
//   ① 选中文字小条：不新增按钮，进「添加更多动作」的可选列表（`barPresets`，点「添加」才进小条）；
//   ② 面板口令：「繁 你好」「拼音 你好」「密码 16」（`panelProviders`，每个变换一个口令提供者，回车复制结果）；
//   ③ 粘贴列表 / 面板剪贴板行的 → 展开（`sendOptions`，「换格式」：转换后直接贴回原来的输入框）。
// 所属插件没加载，三处都不出现。不需要输入文字的变换（密码）`needsInput == false`，只有面板口令和命令表这一条路，小条和粘贴列表没有输入可转。
// 变换函数本身（ICU / CFStringTransform / SecRandomCopyBytes）只许出现在 `TextTools/`，别处不许另写一份（foundation_guard 规则 12）。

/// 遥测里的变换种类：固定枚举，不含任何文字
public enum TextTransformKind: String, CaseIterable, Sendable {
    case hant, hans, password
    case pinyinTone = "pinyin_tone", pinyinPlain = "pinyin_plain", pinyinInitials = "pinyin_initials"
}

public struct TextTransformOutput: Equatable, Sendable {
    public var text: String
    /// 结果旁的一行小字（已经是当前界面语言），比如拼音的「多音字可能不准」
    public var note: String?
    /// 结果是机密（密码）：复制时带自有标记，不进剪贴板历史，不进最近算过
    public var secret: Bool
    public init(text: String, note: String? = nil, secret: Bool = false) { self.text = text; self.note = note; self.secret = secret }
}

public struct TextTransformSpec {
    public let id: String
    public let kind: TextTransformKind
    public let plugin: ToolPlugin
    /// 名字 / 一句说明：中文键，显示时经 L
    public let titleKey: String
    public let summaryKey: String
    public let symbol: String
    /// 面板口令前缀（匹配数据，不是界面文案）：前缀后面要空一格再写内容
    public let prefixes: [String]
    /// 「添加更多动作」里搜索用的别名
    public let keywords: [String]
    /// 需要一段输入文字（繁简、拼音）；不需要的（密码）只出现在面板口令里
    public let needsInput: Bool
    /// 0.43.0：面板口令里这一行的加分（用户选的默认形式排在最前）；读用户设置，所以是闭包
    public let panelBonus: @Sendable () -> Double
    /// input = 要转的文字（或口令里前缀后面的部分）；失败 / 这段文字没法这样处理返回 nil
    public let apply: (_ input: String) -> TextTransformOutput?

    public init(id: String, kind: TextTransformKind, plugin: ToolPlugin, titleKey: String, summaryKey: String, symbol: String, prefixes: [String],
                keywords: [String] = [], needsInput: Bool = true, panelBonus: @escaping @Sendable () -> Double = { 0 }, apply: @escaping (_ input: String) -> TextTransformOutput?) {
        self.id = id; self.kind = kind; self.plugin = plugin; self.titleKey = titleKey; self.summaryKey = summaryKey; self.symbol = symbol
        self.prefixes = prefixes.map { $0.lowercased() }; self.keywords = keywords; self.needsInput = needsInput; self.panelBonus = panelBonus; self.apply = apply
    }

    public var title: String { L(titleKey) }

    /// 小条上「添加更多动作」里这张卡的 id（也是自定义动作的 presetID）
    public var presetID: String { Self.presetPrefix + id }
    public static let presetPrefix = "transform:"
    /// 命令表里「把结果复制出来」这条命令的 id
    public var commandID: String { "text.run." + id }
    /// 粘贴列表的 → 展开里这一行的路线 id
    public var sendID: String { Self.sendPrefix + id }
    public static let sendPrefix = "text."

    /// 面板口令：整句以某个前缀开头，且前缀后面空一格（或全角空格）再跟内容；返回前缀后面的部分。`needsInput == false` 的前缀后面可以什么都不写
    public func rest(of query: String) -> String? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = q.lowercased()
        for p in prefixes where lower.hasPrefix(p) {
            let tail = q.dropFirst(p.count)
            if tail.isEmpty { return needsInput ? nil : "" }
            guard let f = tail.first, f == " " || f == "\u{3000}" else { continue }
            let rest = tail.trimmingCharacters(in: .whitespacesAndNewlines)
            if rest.isEmpty { return needsInput ? nil : "" }
            return rest
        }
        return nil
    }
}

public final class TextTransformRegistry: @unchecked Sendable {
    public static let shared = TextTransformRegistry()
    private let lock = NSLock()
    private var list: [TextTransformSpec] = []
    public init() {}

    /// 登记（同一个 id 再登记 = 替换）。注册一次，小条、面板、粘贴列表三处自动出现
    public func register(_ spec: TextTransformSpec) {
        lock.lock(); defer { lock.unlock() }
        list.removeAll { $0.id == spec.id }
        list.append(spec)
    }
    public func unregister(_ id: String) { lock.lock(); list.removeAll { $0.id == id }; lock.unlock() }
    public var specs: [TextTransformSpec] { lock.lock(); defer { lock.unlock() }; return list }
    public func spec(_ id: String) -> TextTransformSpec? { specs.first { $0.id == id } }
    public func specs(loaded: Set<ToolPlugin>) -> [TextTransformSpec] { specs.filter { loaded.contains($0.plugin) } }

    // MARK: 出口一：选中文字小条 →「添加更多动作」里的可选卡（只有已加载插件的）

    public func barPresets(loaded: Set<ToolPlugin>) -> [ExtensionPreset] {
        specs(loaded: loaded).filter(\.needsInput).map { s in
            ExtensionPreset(id: s.presetID, name: s.titleKey, symbol: s.symbol, urlTemplate: "", category: LKey("文本"), summary: s.summaryKey,
                            keywords: s.keywords, transformID: s.id)
        }
    }

    // MARK: 出口二：面板口令（每个变换一个提供者；回车走命令表复制结果）

    public func panelProviders() -> [PanelProvider] {
        specs.map { s in
            PanelProvider(id: "text." + s.id, plugin: s.plugin, match: .custom { q in s.rest(of: q) }) { rest, _ in
                guard let out = s.apply(rest) else { return nil }
                let detail = [s.title, out.note].compactMap { $0 }.joined(separator: " · ")
                // 密码这类机密：结果行不画进「复制了什么」的任何记录，只在回车时带自有标记写进剪贴板
                return .rows([ProviderRow(title: out.text, detail: detail, symbol: s.symbol, score: 960 + s.panelBonus(), commandID: s.commandID, payload: out.text)])
            }
        }
    }

    // MARK: 出口三：粘贴列表 / 面板剪贴板行的 → 展开（「换格式」）

    public func sendOptions(loaded: Set<ToolPlugin>) -> [SendOption] {
        specs(loaded: loaded).filter(\.needsInput).map { s in
            SendOption(route: .extra(s.sendID), title: s.title, symbol: s.symbol, textOnly: true)
        }
    }
}
