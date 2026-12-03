import Foundation

// MARK: 自定义动作（先只支持 URL 模板）

/// 模板里一个 `{param:名称}` 对应的用户参数：值由用户填（添加预设时的小表单，或动作编辑页）。
public struct ActionParam: Codable, Equatable, Sendable {
    public var name: String
    /// 表单里显示的说明（中文键，显示时经 L）；手写模板里的参数没有说明，界面退回显示名称
    public var label: String?
    public var value: String
    /// 必填：留空就不能保存、点动作时提示去补。选填留空时，模板里含它的那一项查询参数整项去掉。
    public var required: Bool

    public init(name: String, label: String? = nil, value: String = "", required: Bool = true) {
        self.name = name; self.label = label; self.value = value; self.required = required
    }

    private enum Keys: String, CodingKey { case name, label, value, required }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        name = try c.decode(String.self, forKey: .name)
        label = try c.decodeIfPresent(String.self, forKey: .label)
        value = try c.decodeIfPresent(String.self, forKey: .value) ?? ""
        required = try c.decodeIfPresent(Bool.self, forKey: .required) ?? true
    }

    public var isMissing: Bool { required && value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// 一个用户自己加的动作：
/// - 网址：把选中文字填进 URL 模板，用默认浏览器 / 对应 App 打开；
/// - AI 指令：把选中文字填进提示词，交给用户自己的模型跑一次，结果自动复制到剪贴板。
public struct CustomAction: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case url, ai, transform }

    public var id: String
    public var name: String
    /// SF Symbol 名；不存在时界面回退成 link
    public var symbol: String
    public var urlTemplate: String
    /// 旧版配置没有这一项，缺省就是网址
    public var kind: Kind
    /// AI 指令的提示词：`{text}` 换成选中文字，`{app}` 换成来源 App 名
    public var prompt: String
    /// AI 指令结果的整形方式（预设写入，编辑页不露出）；nil = 只去首尾空白与代码块围栏
    public var post: AIPostprocess?
    /// 由扩展库一键添加时记下预设 id，用来判断「已添加」；手填的为 nil
    public var presetID: String?
    /// 模板里 `{param:名称}` 的取值；旧版配置没有这一项
    public var params: [ActionParam]
    /// 0.41.0：文本变换类动作用哪个变换（文本变换注册表里的 id）；其余为 nil
    public var transform: String?

    public init(id: String = CustomAction.newID(), name: String, symbol: String = "link", urlTemplate: String,
                presetID: String? = nil, params: [ActionParam] = [],
                kind: Kind = .url, prompt: String = "", post: AIPostprocess? = nil, transform: String? = nil) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.urlTemplate = urlTemplate
        self.presetID = presetID
        self.params = params
        self.kind = kind
        self.prompt = prompt
        self.post = post
        self.transform = transform
    }

    /// 新建一个 AI 指令（urlTemplate 留空）
    public static func ai(name: String, symbol: String = "sparkles", prompt: String, presetID: String? = nil, post: AIPostprocess? = nil) -> CustomAction {
        CustomAction(name: name, symbol: symbol, urlTemplate: "", presetID: presetID, kind: .ai, prompt: prompt, post: post)
    }

    /// 0.41.0：由文本变换注册表来的动作（转繁体、转拼音…）；点它 = 把选中文字交给那个变换
    public static func textTransform(id: String, name: String, symbol: String, presetID: String) -> CustomAction {
        CustomAction(name: name, symbol: symbol, urlTemplate: "", presetID: presetID, kind: .transform, transform: id)
    }

    public var isAI: Bool { kind == .ai }
    public var isTransform: Bool { kind == .transform }

    private enum Keys: String, CodingKey { case id, name, symbol, urlTemplate, presetID, params, kind, prompt, post, transform }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        symbol = try c.decode(String.self, forKey: .symbol)
        urlTemplate = try c.decodeIfPresent(String.self, forKey: .urlTemplate) ?? ""
        presetID = try c.decodeIfPresent(String.self, forKey: .presetID)
        params = try c.decodeIfPresent([ActionParam].self, forKey: .params) ?? []
        kind = (try? c.decodeIfPresent(Kind.self, forKey: .kind)) ?? .url
        prompt = try c.decodeIfPresent(String.self, forKey: .prompt) ?? ""
        post = try? c.decodeIfPresent(AIPostprocess.self, forKey: .post)
        transform = try c.decodeIfPresent(String.self, forKey: .transform)
    }

    public static func newID() -> String { ActionID.customPrefix + UUID().uuidString.lowercased() }
    public var actionID: ActionID { ActionID(rawValue: id) }

    /// 名称、图标、模板都合法，必填参数都填了，才算可用
    public var validationError: String? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return L("请填一个名称") }
        if kind == .ai { return AIPrompt.validate(prompt) }
        if kind == .transform { return (transform ?? "").isEmpty ? L("缺少要用的变换") : nil }
        if let e = URLTemplate.validate(urlTemplate) { return e }
        for n in URLTemplate.paramNames(in: urlTemplate) {
            if let p = params.first(where: { $0.name == n }), p.isMissing { return L("请填写「%@」", L(p.label ?? n)) }
        }
        return nil
    }

    /// 名称 → 取值，展开模板时用
    public var paramValues: [String: String] { Dictionary(params.map { ($0.name, $0.value) }, uniquingKeysWith: { a, _ in a }) }

    /// 对齐模板里的 `{param:…}`：保留已有的，补上新出现的（手写的参数当选填），丢掉模板里已经没有的
    public func syncedParams() -> [ActionParam] {
        URLTemplate.paramNames(in: urlTemplate).map { n in
            params.first(where: { $0.name == n }) ?? ActionParam(name: n, required: false)
        }
    }
}

/// URL 模板：`{text}` 换成选中文字，`{url}` 换成来源页面地址（没有就是空），`{param:名称}` 换成用户填的参数。
/// 三者都做严格的百分号编码。
public enum URLTemplate {
    public static let placeholders = ["{text}", "{url}"]
    /// 这些协议不允许：打开本地文件、执行脚本、内嵌数据，以及会直接发起远程登录 / 挂载 / 改系统设置的协议
    static let blockedSchemes: Set<String> = ["file", "javascript", "data", "vbscript", "about", "blob", "ftp",
                                              "ssh", "sftp", "telnet", "vnc", "smb", "afp", "x-apple.systempreferences"]
    /// 没有 `://` 的写法（`mailto:` 这类）只放行这几个：都是交给系统默认 App 起草邮件 / 拨号 / 发信息，不会直接执行什么。
    /// 与 scripts/extract_extensions.py 的 OPAQUE_SCHEMES 保持一致（单测对照）。
    public static let opaqueSchemes: Set<String> = ["mailto", "tel", "sms", "facetime", "facetime-audio"]
    /// 选中文字太长时截断，避免 URL 超长被浏览器或服务端拒绝
    public static let maxTextLength = 2000
    public static let maxParamValueLength = 500
    static let maxParamNameLength = 32

    private static let paramToken = try! NSRegularExpression(pattern: #"\{param:([\p{L}\p{N}_-]{1,32})\}"#)

    /// 名称只能是字母、数字、下划线、短横线，1～32 个字符
    public static func isValidParamName(_ s: String) -> Bool {
        (1...maxParamNameLength).contains(s.count) && s.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
    }

    /// 模板里出现的参数名，按首次出现的先后、去重
    public static func paramNames(in template: String) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for m in paramToken.matches(in: template, range: NSRange(template.startIndex..., in: template)) {
            guard let r = Range(m.range(at: 1), in: template) else { continue }
            let n = String(template[r])
            if seen.insert(n).inserted { out.append(n) }
        }
        return out
    }

    /// 写了 `{param:` 却不是合法 token（名称含空格、缺右花括号……）
    static func hasMalformedParam(_ template: String) -> Bool {
        template.components(separatedBy: "{param:").count - 1
            != paramToken.numberOfMatches(in: template, range: NSRange(template.startIndex..., in: template))
    }

    /// 链接开头的 scheme（`[A-Za-z][A-Za-z0-9+.-]*` 后跟冒号）；没有就是 nil
    static func scheme(of t: String) -> String? {
        guard let colon = t.firstIndex(of: ":") else { return nil }
        let s = t[t.startIndex..<colon]
        guard let f = s.first, f.isASCII, f.isLetter,
              s.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+.-".contains($0)) }) else { return nil }
        return s.lowercased()
    }

    /// nil 表示合法；否则返回给用户看的原因
    public static func validate(_ template: String) -> String? {
        let t = template.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return L("请填 URL 模板") }
        if t.contains(where: { $0.isWhitespace }) { return L("模板里不能有空格") }
        // `{param:…}` 只是用户填的值，不能代替 {text} / {url}：动作的意义是处理选中的内容
        guard placeholders.contains(where: { t.contains($0) }) else { return L("模板里要有 {text}（会换成选中的文字）") }
        if hasMalformedParam(t) { return L("参数要写成 {param:vault} 这样，名称只能用字母、数字、下划线或短横线") }
        let probe = replaceParams(in: t) { _ in "p" }
        guard let sample = expand(probe, text: "x", pageURL: "https://example.com"),
              let scheme = scheme(of: t), sample.scheme?.lowercased() == scheme else {
            return L("不是有效的链接，应形如 https://…?q={text}")
        }
        if blockedSchemes.contains(scheme) { return L("不支持 %@:// 协议", scheme) }
        if t.dropFirst(scheme.count + 1).hasPrefix("//") {
            if ["http", "https"].contains(scheme), (sample.host ?? "").isEmpty { return L("缺少域名") }
        } else if !opaqueSchemes.contains(scheme) {
            return L("不支持 %@: 这种链接，不带 // 的写法只放行 mailto: tel: sms: facetime:", scheme)
        }
        return nil
    }

    /// 把每个 `{param:名称}` 换成 transform(名称)
    static func replaceParams(in template: String, _ transform: (String) -> String) -> String {
        var out = template
        for m in paramToken.matches(in: template, range: NSRange(template.startIndex..., in: template)).reversed() {
            guard let whole = Range(m.range, in: out), let r = Range(m.range(at: 1), in: out) else { continue }
            out.replaceSubrange(whole, with: transform(String(out[r])))
        }
        return out
    }

    public static func expand(_ template: String, text: String, pageURL: String?, params: [String: String] = [:]) -> URL? {
        let t = template.trimmingCharacters(in: .whitespacesAndNewlines)
        let clipped = String(text.prefix(maxTextLength))
        let out = fill(t, params: params)
            .replacingOccurrences(of: "{text}", with: encode(clipped))
            .replacingOccurrences(of: "{url}", with: encode(pageURL ?? ""))
        return URL(string: out)
    }

    /// 填 `{param:…}`：有值就编码后填入；留空时，如果它在查询串里，就把整个 `名称=值` 项去掉（`&vault=`、`?vault=&` 都不留痕迹）
    static func fill(_ template: String, params: [String: String]) -> String {
        var s = template
        for name in paramNames(in: template) {
            let token = "{param:\(name)}"
            let value = String((params[name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxParamValueLength))
            if !value.isEmpty { s = s.replacingOccurrences(of: token, with: encode(value)); continue }
            while let r = s.range(of: token) { s.replaceSubrange(dropRange(around: r, in: s), with: "") }
        }
        return s
    }

    /// 含该 token 的查询项应删掉的范围；token 不在查询串里（如 `mailto:{param:x}` 的路径位置）只删 token 本身
    private static func dropRange(around token: Range<String.Index>, in s: String) -> Range<String.Index> {
        guard let sep = s[..<token.lowerBound].lastIndex(where: { "?&#".contains($0) }), s[sep] != "#" else { return token }
        let end = s[token.upperBound...].firstIndex(where: { "&#".contains($0) }) ?? s.endIndex
        if s[sep] == "&" { return sep..<end }
        // 第一项（前面是 ?）：后面还有项就连同它后面的 & 一起删，保留 ?；没有别的项就把 ? 也删掉
        if end < s.endIndex, s[end] == "&" { return s.index(after: sep)..<s.index(after: end) }
        return sep..<end
    }

    /// 只保留 RFC 3986 的 unreserved 字符，其余全部编码（& = + ? # 空格 都会被编码）
    static func encode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}

// MARK: 动作配置

/// 「动作」页的全部设置。存成 Application Support 下的 actions.json。
///
/// 排序语义（写进 product-thinking）：
/// - `smartRanking == true`（默认）：`order` 是**基线权重**，再叠加内容类型、来源 App、历史频次；
/// - `smartRanking == false`：严格按 `order`，只剔除对这段内容没意义的动作。
/// 隐藏的动作在小条和面板里都不出现。
public struct ActionConfig: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public static let barCountRange = 3...6
    public static let defaultBarCount = 4

    public var version: Int
    /// 全部动作（内置 + 自定义）的先后顺序，存 ActionID.rawValue
    public var order: [String]
    public var hidden: [String]
    public var smartRanking: Bool
    public var barCount: Int
    public var custom: [CustomAction]

    /// 新装默认收起的内置动作：Kagi 搜索移进扩展库，「搜索」动作跟随「搜索用」
    public static let defaultHidden = ["kagi"]

    public init(version: Int = ActionConfig.currentVersion, order: [String]? = nil, hidden: [String] = ActionConfig.defaultHidden,
                smartRanking: Bool = true, barCount: Int = ActionConfig.defaultBarCount, custom: [CustomAction] = []) {
        self.version = version
        self.order = order ?? Self.defaultOrder.map(\.rawValue)
        self.hidden = hidden
        self.smartRanking = smartRanking
        self.barCount = barCount
        self.custom = custom
    }

    /// 内置动作的默认先后：按基础分从高到低，同分按声明顺序（和 0.2.x 的默认排序完全一致）
    public static var defaultOrder: [ActionID] {
        ActionID.builtins.sorted {
            let a = RankingRules.base[$0] ?? 0, b = RankingRules.base[$1] ?? 0
            return a != b ? a > b : $0.defaultOrder < $1.defaultOrder
        }
    }

    public static let `default` = ActionConfig()

    /// 容错解码：缺哪个字段就用默认值（旧版没有这个文件，未来版本可能多字段）
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 0
        order = try c.decodeIfPresent([String].self, forKey: .order) ?? Self.defaultOrder.map(\.rawValue)
        hidden = try c.decodeIfPresent([String].self, forKey: .hidden) ?? Self.defaultHidden
        smartRanking = try c.decodeIfPresent(Bool.self, forKey: .smartRanking) ?? true
        barCount = try c.decodeIfPresent(Int.self, forKey: .barCount) ?? Self.defaultBarCount
        custom = try c.decodeIfPresent([CustomAction].self, forKey: .custom) ?? []
    }

    private enum Keys: String, CodingKey { case version, order, hidden, smartRanking, barCount, custom }

    /// 整理成「一定自洽」的形态：去重、丢掉不存在的动作、新增的内置动作补到末尾、条数夹在 3～6
    public func normalized() -> ActionConfig {
        var seenCustom = Set<String>()
        let customs = custom.filter { c in
            c.id.hasPrefix(ActionID.customPrefix) && seenCustom.insert(c.id).inserted
        }
        let known = Set(ActionID.builtins.map(\.rawValue)).union(customs.map(\.id))
        var seen = Set<String>()
        var ordered = order.filter { known.contains($0) && seen.insert($0).inserted }
        for b in Self.defaultOrder where !seen.contains(b.rawValue) { ordered.append(b.rawValue); seen.insert(b.rawValue) }
        for c in customs where !seen.contains(c.id) { ordered.append(c.id); seen.insert(c.id) }
        var out = self
        out.version = Self.currentVersion
        out.order = ordered
        out.hidden = hidden.filter { known.contains($0) }
        out.barCount = min(max(barCount, Self.barCountRange.lowerBound), Self.barCountRange.upperBound)
        out.custom = customs
        return out
    }

    public func isHidden(_ id: ActionID) -> Bool { hidden.contains(id.rawValue) }

    public func customAction(_ id: ActionID) -> CustomAction? { custom.first { $0.id == id.rawValue } }

    /// 当前顺序下的全部动作（含隐藏的）
    public var orderedActions: [ActionID] { normalized().order.map { ActionID(rawValue: $0) } }
}

extension ActionConfig {
    /// 0.41.0：小条和面板只出现已加载插件的变换类动作——没加载（或被卸载）的，临时当作隐藏。只改这一次排序用的副本，不写盘，设置里的配置不动
    public func gatingTransforms(loaded: Set<ToolPlugin>, registry: TextTransformRegistry = .shared) -> ActionConfig {
        var out = self
        for c in custom where c.isTransform {
            let ok = registry.spec(c.transform ?? "").map { loaded.contains($0.plugin) } ?? false
            if !ok, !out.hidden.contains(c.id) { out.hidden.append(c.id) }
        }
        return out
    }
}

public extension Notification.Name {
    /// 卡 19：actions.json 被写过（同步文件夹据此安排同步；动作页据此重读）
    static let zapthenActionConfigDidChange = Notification.Name("zapthenActionConfigDidChange")
}

// MARK: 持久化

/// 读写 actions.json。读：文件不存在 = 旧版升级上来或首次安装，返回默认配置，不写盘；文件损坏 = 备份坏文件再用默认。
public struct ActionConfigStore {
    public let url: URL

    public static var defaultURL: URL {
        AppIdentity.supportDirectory().appendingPathComponent("actions.json")
    }

    public init(url: URL = ActionConfigStore.defaultURL) { self.url = url }

    public func load() -> ActionConfig {
        guard let data = try? Data(contentsOf: url) else { return .default }
        guard let cfg = try? JSONDecoder().decode(ActionConfig.self, from: data) else {
            let stamp = Int(Date().timeIntervalSince1970)
            try? FileManager.default.moveItem(at: url, to: url.deletingLastPathComponent().appendingPathComponent("actions.json.corrupt-\(stamp)"))
            return .default
        }
        return cfg.normalized()
    }

    @discardableResult
    public func save(_ config: ActionConfig) -> Bool {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(config.normalized()) else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            NotificationCenter.default.post(name: .zapthenActionConfigDidChange, object: nil)
            return true
        } catch { return false }
    }
}

// MARK: 展示用的名字 / 图标 / 提示

/// 把 ActionID 翻译成界面上的名字和图标（内置的固定，自定义的查配置）
public struct ActionCatalog: Sendable {
    public var custom: [String: CustomAction]
    public init(config: ActionConfig = .default) {
        custom = Dictionary(config.custom.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }
    public static let builtin = ActionCatalog()

    public func title(_ id: ActionID) -> String { custom[id.rawValue]?.name ?? id.title }
    public func shortTitle(_ id: ActionID) -> String { custom[id.rawValue]?.name ?? id.shortTitle }
    public func symbol(_ id: ActionID) -> String { custom[id.rawValue]?.symbol ?? id.symbol }
    public func hint(_ id: ActionID) -> String? {
        guard let c = custom[id.rawValue] else { return nil }
        if c.isAI { return L("AI 指令 · 结果复制到剪贴板") }
        if c.isTransform { return L("内置 · 在本机转换") }
        let host = URLTemplate.expand(c.urlTemplate, text: "x", pageURL: "x", params: c.paramValues)?.host
        return host.map { L("自定义 · %@", $0) } ?? L("自定义")
    }
}
