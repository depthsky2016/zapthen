import Foundation

// MARK: 扩展预设

/// 预设里的一个用户参数：模板里写 `{param:名称}`，添加时弹小表单让用户填。
public struct PresetParam: Codable, Equatable, Sendable {
    public var name: String
    /// 表单里的说明（中文键，显示时经 L）
    public var label: String
    public var defaultValue: String
    /// 不填就不能添加；选填留空时，模板里含它的那一项查询参数整项去掉
    public var required: Bool

    public init(name: String, label: String? = nil, defaultValue: String = "", required: Bool = true) {
        self.name = name; self.label = label ?? name; self.defaultValue = defaultValue; self.required = required
    }

    private enum Keys: String, CodingKey { case name, label, defaultValue = "default", required }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        name = try c.decode(String.self, forKey: .name)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? name
        defaultValue = try c.decodeIfPresent(String.self, forKey: .defaultValue) ?? ""
        required = try c.decodeIfPresent(Bool.self, forKey: .required) ?? true
    }
}

/// 一个可一键添加的扩展：本质是预填好的 URL 模板，添加后成为一个 `CustomAction`。
public struct ExtensionPreset: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var symbol: String
    public var urlTemplate: String
    public var category: String
    public var summary: String
    /// 使用前要知道的事（需要登录、会立刻发起提问……）
    public var note: String?
    /// 搜索用的别名（英文名、俗称、缩写）；不显示
    public var keywords: [String]
    /// 进「热门」集合（打开扩展库先看到的那一屏）
    public var featured: Bool
    /// 要用户自己填的参数（库名、笔记标题、快捷指令名……）；没有就是一键添加。旧清单没有这一项。
    public var params: [PresetParam]
    /// 非 nil = 这是一张内置动作的展示卡（记到备忘录、加待办……）：只在 App 里由 `BuiltinActionCards` 合进来，
    /// 不进远程 / 内置 JSON（老版本客户端解不了），「添加」= 在动作配置里把该内置动作重新显示出来，不生成自定义动作。
    public var builtinAction: ActionID?
    /// 非 nil = 这是一张 AI 指令预设卡（同样只在 App 里合进来，不进远程 / 内置 JSON）；「添加」生成一个 AI 指令自定义动作
    public var aiPreset: Bool
    /// 非 nil = 这是一张文本变换卡（转繁体、转拼音…，0.41.0）：同样只在 App 里由文本变换注册表合进来，不进远程 / 内置 JSON；「添加」生成一个变换类自定义动作
    public var transformID: String?

    public init(id: String, name: String, symbol: String = "link", urlTemplate: String,
                category: String = "其他", summary: String = "", note: String? = nil,
                keywords: [String] = [], featured: Bool = false, params: [PresetParam] = [], builtinAction: ActionID? = nil, aiPreset: Bool = false, transformID: String? = nil) {
        self.id = id; self.name = name; self.symbol = symbol; self.urlTemplate = urlTemplate
        self.category = category; self.summary = summary; self.note = note
        self.keywords = keywords; self.featured = featured; self.params = params; self.builtinAction = builtinAction; self.aiPreset = aiPreset; self.transformID = transformID
    }

    private enum Keys: String, CodingKey { case id, name, symbol, urlTemplate, category, summary, note, keywords, featured, params }

    /// 容错解码：只有 id / name / urlTemplate 是必须的，其余缺了用默认值
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        urlTemplate = try c.decode(String.self, forKey: .urlTemplate)
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? "link"
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? "其他"
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        note = try c.decodeIfPresent(String.self, forKey: .note)
        keywords = try c.decodeIfPresent([String].self, forKey: .keywords) ?? []
        featured = try c.decodeIfPresent(Bool.self, forKey: .featured) ?? false
        params = try c.decodeIfPresent([PresetParam].self, forKey: .params) ?? []
        builtinAction = nil                 // 线上 JSON 里不会有内置动作卡，即使写了也不认
        aiPreset = false
        transformID = nil
    }

    /// 卡片上名称旁的小标签：从 note 里提炼最要紧的一件事（要先登录 / 点一下就发起）；其余 note 只在悬停提示里
    public var badge: String? {
        if builtinAction != nil || transformID != nil { return L("内置") }
        if aiPreset { return L("AI 指令") }
        guard let note else { return nil }
        if note.contains("登录") { return L("需登录") }
        if note.contains("立刻") || note.contains("立即") { return L("即刻发起") }
        return L("注意")
    }

    /// nil 表示可用；远程清单里不合格的项在解码阶段就被丢掉
    public var validationError: String? {
        if id.trimmingCharacters(in: .whitespaces).isEmpty { return L("缺少 id") }
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return L("缺少名称") }
        if builtinAction != nil || aiPreset || transformID != nil { return nil }        // 展示卡没有 URL 模板
        if params.contains(where: { !URLTemplate.isValidParamName($0.name) }) || Set(params.map(\.name)).count != params.count {
            return L("参数名称不合法")
        }
        return URLTemplate.validate(urlTemplate)
    }

    /// 添加前要不要弹表单：有参数就弹（即使全是选填，也让用户看到可以填）
    public var needsForm: Bool { !params.isEmpty }

    /// 生成要写进配置的自定义动作（记下来源预设 id，用来判断「已添加」）。
    /// values：表单里填的值（参数名 → 值），没给的用默认值。模板原样保留 `{param:…}`，点动作时才替换，所以编辑页改参数不用碰模板。
    public func makeAction(values: [String: String] = [:]) -> CustomAction {
        if aiPreset, let action = AIPresets.action(forPreset: id) { return action }
        if let transformID { return CustomAction.textTransform(id: transformID, name: L(name), symbol: symbol, presetID: id) }
        let declared = Set(params.map(\.name))
        let filled = params.map { ActionParam(name: $0.name, label: $0.label, value: values[$0.name] ?? $0.defaultValue, required: $0.required) }
        let extra = URLTemplate.paramNames(in: urlTemplate).filter { !declared.contains($0) }.map { ActionParam(name: $0, required: false) }
        return CustomAction(name: L(name), symbol: symbol, urlTemplate: urlTemplate, presetID: id, params: filled + extra)
    }

    /// 判断某个已有的自定义动作是不是由这个预设（或手填了同样模板）而来
    public func matches(_ action: CustomAction) -> Bool {
        guard builtinAction == nil else { return false }
        if aiPreset || transformID != nil { return action.presetID == id }
        return action.presetID == id || Self.normalized(action.urlTemplate) == Self.normalized(urlTemplate)
    }

    static func normalized(_ template: String) -> String {
        template.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

// MARK: 清单

/// 扩展清单 = 内置兜底 + 远程补充。远程取不到、坏了、版本不认识，都只用内置，不报错。
public struct ExtensionCatalog: Equatable, Sendable {
    /// 本版本认识的清单格式；远程清单 version 更大就忽略（等升级后再用）
    public static let supportedVersion = 1
    /// 分类的展示先后；清单里出现新分类时排在这些之后
    /// 按动作类型 / 站点类型命名（0.8.2，0.8.1 的动词式分类名太口语化）；共 11 类。
    public static let categoryOrder = ["笔记与收藏", "任务与日程", "邮件与通信", "AI 助手", "搜索引擎", "社区与媒体", "词典与翻译", "百科与学术", "企业与财经", "开发者", "购物与地图"]
    /// 0.8.1 及更早的分类名 → 现名。线上清单 / 本地缓存里还是旧名，合并时先换成现名（「查词与资料」要拆成两类，按内置同 id 项的分类走，没有同 id 就归词典与翻译）。
    /// 前十个是 0.8.1 的动词式分类名，后面是 0.8.0 及更早的名字（与现名相同的不用列）。
    static let legacyCategories: [String: String] = [
        "记下来": "笔记与收藏", "待办与日程": "任务与日程", "发出去": "邮件与通信", "问 AI": "AI 助手", "搜一下": "搜索引擎",
        "看看大家怎么说": "社区与媒体", "查词与资料": "词典与翻译", "查企业与行情": "企业与财经", "写代码": "开发者", "买与去": "购物与地图",
        "笔记收集": "笔记与收藏", "任务日程": "任务与日程", "企业财经": "企业与财经", "社区内容": "社区与媒体",
        "学习阅读": "百科与学术", "翻译词典": "词典与翻译", "购物出行": "购物与地图",
    ]
    /// 在线扩展清单地址：构建时写进 Info.plist 的 ZapthenExtensionCatalogURL；没配置时 scheme 不是 https，refresh() 直接不请求
    public static var remoteURL: URL { BuildConfig.httpsURL(BuildConfig.extensionCatalogKey) ?? BuildConfig.unconfigured }

    public var version: Int
    public var updated: String
    public var items: [ExtensionPreset]

    public init(version: Int = ExtensionCatalog.supportedVersion, updated: String = "", items: [ExtensionPreset]) {
        self.version = version; self.updated = updated; self.items = items
    }

    private struct Lossy<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }
    private struct Wire: Decodable {
        var version: Int?
        var updated: String?
        var items: [Lossy<ExtensionPreset>]?
    }

    /// 解码并清洗：版本缺失 / 过新 / JSON 坏掉返回 nil；单项缺字段、模板不合法、id 重复的项被丢弃，其余照收
    public static func decode(_ data: Data) -> ExtensionCatalog? {
        guard let wire = try? JSONDecoder().decode(Wire.self, from: data),
              let version = wire.version, version >= 1, version <= supportedVersion,
              let raw = wire.items else { return nil }
        var seen = Set<String>()
        let items = raw.compactMap(\.value).filter { $0.validationError == nil && seen.insert($0.id).inserted }
        return ExtensionCatalog(version: version, updated: wire.updated ?? "", items: items)
    }

    /// 内置清单。解码失败是编译期就该发现的错误，单测守着；这里兜成空清单，不崩。
    public static let builtin: ExtensionCatalog =
        decode(Data(BuiltinExtensions.json.utf8)) ?? ExtensionCatalog(items: [])

    /// 合并：同 id 以远程为准（原位替换），远程新增的排在后面；远程不能删内置项
    public static func merged(builtin: ExtensionCatalog, remote: ExtensionCatalog?) -> ExtensionCatalog {
        guard let remote else { return builtin }
        var items = builtin.items
        for r in remote.items {
            var r = r
            let legacy = legacyCategories[r.category]
            if let i = items.firstIndex(where: { $0.id == r.id }) {
                // 线上清单 / 本地缓存可能还是旧分类名（0.8.0 / 0.8.1）：不认识的分类沿用内置的，否则升级后卡片会跑回旧分类
                if legacy != nil || !categoryOrder.contains(r.category) { r.category = items[i].category }
                items[i] = r
            } else {
                if let legacy { r.category = legacy }
                items.append(r)
            }
        }
        return ExtensionCatalog(version: builtin.version, updated: max(builtin.updated, remote.updated), items: items)
    }

    /// 把内置动作的展示卡合进来（排在各自分类的最前）。已经合过的不重复。喂给扩展库页之前调用一次。
    public func withBuiltinActions(_ cards: [ExtensionPreset] = BuiltinActionCards.presets + AIPresets.cards + TextTransformRegistry.shared.barPresets(loaded: ToolPluginStore().enabled)) -> ExtensionCatalog {
        let have = Set(items.map(\.id))
        var out = self
        out.items = cards.filter { !have.contains($0.id) } + items
        return out
    }

    /// 分类顺序（categoryOrder 在前，清单里新出现的分类在后）
    public var categories: [String] {
        var order = Self.categoryOrder
        for c in items.map(\.category) where !order.contains(c) { order.append(c) }
        return order.filter { c in items.contains { $0.category == c } }
    }

    public var featuredItems: [ExtensionPreset] { items.filter(\.featured) }

    /// 搜索：名称（含当前界面语言的译名）、别名、说明、分类、拼音全拼与首字母；名称命中排前面。空查询返回空。
    public func search(_ query: String) -> [ExtensionPreset] {
        let q = Self.fold(query)
        guard !q.isEmpty else { return [] }
        let scored: [(Int, Int, ExtensionPreset)] = items.enumerated().compactMap { i, p in
            let name = Self.fold(p.name), shown = Self.fold(L(p.name))
            let py = Self.pinyin(p.name)
            var score = 0
            if name.hasPrefix(q) || shown.hasPrefix(q) { score = 100 }
            else if name.contains(q) || shown.contains(q) { score = 80 }
            else if p.keywords.contains(where: { Self.fold($0).contains(q) }) { score = 70 }
            else if py.full.hasPrefix(q) || py.initials.hasPrefix(q) { score = 65 }
            else if py.full.contains(q) || py.initials.contains(q) { score = 50 }
            else if Self.fold(L(p.summary)).contains(q) || Self.fold(p.summary).contains(q) { score = 40 }
            else if Self.fold(L(p.category)).contains(q) || Self.fold(p.category).contains(q) { score = 30 }
            return score > 0 ? (score, -i, p) : nil
        }
        return scored.sorted { ($0.0, $0.1) > ($1.0, $1.1) }.map(\.2)
    }

    /// 小写、去空格、去变音符
    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .filter { !$0.isWhitespace }
    }

    nonisolated(unsafe) private static var pinyinCache: [String: (full: String, initials: String)] = [:]
    /// 汉字转拼音（全拼无空格 + 首字母）；非汉字原样保留。结果缓存。
    static func pinyin(_ s: String) -> (full: String, initials: String) {
        if let hit = pinyinCache[s] { return hit }
        let latin = (s.applyingTransform(.mandarinToLatin, reverse: false) ?? s)
            .applyingTransform(.stripDiacritics, reverse: false) ?? s
        let words = latin.lowercased().split(separator: " ").map(String.init)
        let out = (words.joined(), String(words.compactMap(\.first)))
        pinyinCache[s] = out
        return out
    }

    /// 按分类分组（分类按 categoryOrder，未知分类在后；组内保持清单顺序）
    public var grouped: [(category: String, items: [ExtensionPreset])] {
        var order = Self.categoryOrder
        for c in items.map(\.category) where !order.contains(c) { order.append(c) }
        return order.compactMap { cat in
            let list = items.filter { $0.category == cat }
            return list.isEmpty ? nil : (cat, list)
        }
    }
}

// MARK: 取远程清单 + 本地缓存

/// 远程清单的取用与缓存。缓存只存「通过校验的原始 JSON」；坏数据永远不会覆盖好缓存。
public struct ExtensionCatalogStore: Sendable {
    public let cacheURL: URL
    public let fetch: @Sendable (URL) async throws -> Data

    public static var defaultCacheURL: URL {
        AppIdentity.supportDirectory().appendingPathComponent("extensions-cache.json")
    }

    public static let networkFetch: @Sendable (URL) async throws -> Data = { url in
        guard url.scheme == "https" else { throw URLError(.unsupportedURL) }      // 没配置在线清单地址：不联网
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        req.setValue(AppIdentity.productName, forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    public init(cacheURL: URL = ExtensionCatalogStore.defaultCacheURL,
                fetch: @escaping @Sendable (URL) async throws -> Data = ExtensionCatalogStore.networkFetch) {
        self.cacheURL = cacheURL
        self.fetch = fetch
    }

    /// 当前可用的清单：内置 + 缓存里的远程部分（不联网）
    public func current() -> ExtensionCatalog {
        let cached = (try? Data(contentsOf: cacheURL)).flatMap(ExtensionCatalog.decode)
        return ExtensionCatalog.merged(builtin: .builtin, remote: cached)
    }

    /// 联网刷新一次。成功（且通过校验）才写缓存；任何失败都返回 nil，调用方继续用 `current()`。
    @discardableResult
    public func refresh() async -> ExtensionCatalog? {
        guard let data = try? await fetch(ExtensionCatalog.remoteURL),
              let remote = ExtensionCatalog.decode(data) else { return nil }
        try? data.write(to: cacheURL, options: .atomic)
        return ExtensionCatalog.merged(builtin: .builtin, remote: remote)
    }
}
