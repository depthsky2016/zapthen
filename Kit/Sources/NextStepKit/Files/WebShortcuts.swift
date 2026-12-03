import Foundation

// 0.24.0 网页快开：在面板里打「关键词 + 空格 + 查询词」，直接在默认浏览器里打开那个网站的搜索结果。
// 内置几个常用站点，自己也能加。网址只用 http / https，模板里的 {q} 换成编码后的查询词。
// **不带任何推荐、联盟、来源参数**：打开的就是站点自己的搜索页，模板里除了 {q} 没有别的。

public struct WebShortcut: Codable, Equatable, Sendable, Identifiable {
    public var id: String { keyword }
    public var keyword: String
    public var name: String
    /// 含 {q} 的网址
    public var template: String
    public var builtin: Bool
    /// 界面里显示的名字：内置站点的中文名按界面语言翻译，自己加的原样
    public var displayName: String { builtin ? L(name) : name }
    public init(keyword: String, name: String, template: String, builtin: Bool = false) {
        self.keyword = keyword; self.name = name; self.template = template; self.builtin = builtin
    }
}

public enum WebShortcutCatalog {
    public static let placeholder = "{q}"

    /// 内置站点：中文用户常用的搜索入口。不含电商（没有推荐收益的口径，也不碰）
    public static let builtins: [WebShortcut] = [
        WebShortcut(keyword: "bd", name: LKey("百度"), template: "https://www.baidu.com/s?wd={q}", builtin: true),
        WebShortcut(keyword: "g", name: "Google", template: "https://www.google.com/search?q={q}", builtin: true),
        WebShortcut(keyword: "bing", name: "Bing", template: "https://www.bing.com/search?q={q}", builtin: true),
        WebShortcut(keyword: "gh", name: "GitHub", template: "https://github.com/search?q={q}", builtin: true),
        WebShortcut(keyword: "zh", name: LKey("知乎"), template: "https://www.zhihu.com/search?q={q}", builtin: true),
        WebShortcut(keyword: "bili", name: LKey("哔哩哔哩"), template: "https://search.bilibili.com/all?keyword={q}", builtin: true),
        WebShortcut(keyword: "yt", name: "YouTube", template: "https://www.youtube.com/results?search_query={q}", builtin: true),
        WebShortcut(keyword: "wiki", name: LKey("维基百科"), template: "https://zh.wikipedia.org/w/index.php?search={q}", builtin: true),
        WebShortcut(keyword: "so", name: "Stack Overflow", template: "https://stackoverflow.com/search?q={q}", builtin: true),
    ]

    public enum Problem: Equatable, Sendable { case keyword, name, url, noPlaceholder, duplicate }

    /// 校验一条自己加的快开。nil = 可以
    public static func validate(_ s: WebShortcut, existing: [WebShortcut]) -> Problem? {
        let k = s.keyword.trimmingCharacters(in: .whitespaces)
        if k.isEmpty || k.count > 12 || k.contains(where: { $0.isWhitespace }) { return .keyword }
        if s.name.trimmingCharacters(in: .whitespaces).isEmpty { return .name }
        guard s.template.contains(placeholder) else { return .noPlaceholder }
        guard let u = URL(string: s.template.replacingOccurrences(of: placeholder, with: "x")), let scheme = u.scheme?.lowercased(),
              scheme == "http" || scheme == "https", u.host?.isEmpty == false else { return .url }
        if existing.contains(where: { $0.keyword.lowercased() == k.lowercased() && $0.id != s.id }) { return .duplicate }
        return nil
    }

    /// 查询词编码：只留字母数字和 -._~，其余（含空格、&、#、中文）一律百分号编码，不会拆出多余参数
    public static func encode(_ q: String) -> String {
        q.addingPercentEncoding(withAllowedCharacters: EncodingTool.unreserved) ?? q
    }

    public static func url(_ s: WebShortcut, query: String) -> URL? {
        URL(string: s.template.replacingOccurrences(of: placeholder, with: encode(query)))
    }

    /// 「bd 北京天气」→ (百度, "北京天气")。关键词后面必须有空格和非空的查询词；关键词不区分大小写
    public static func match(_ text: String, in list: [WebShortcut]) -> (shortcut: WebShortcut, query: String)? {
        let t = Norm.halfWidth(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let sp = t.firstIndex(where: { $0 == " " }) else { return nil }
        let key = t[..<sp].lowercased()
        let q = t[sp...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, let s = list.first(where: { $0.keyword.lowercased() == key }) else { return nil }
        return (s, q)
    }
}

/// 用户的快开表：内置的可以单个关掉，自己加的可以删。存在 UserDefaults（只有关键词、名字、网址模板）。
public struct WebShortcutStore {
    public static let customKey = "webShortcutsCustom", disabledKey = "webShortcutsDisabled"
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public var custom: [WebShortcut] {
        guard let d = defaults.data(forKey: Self.customKey), let list = try? JSONDecoder().decode([WebShortcut].self, from: d) else { return [] }
        return list.map { var s = $0; s.builtin = false; return s }
    }
    public var disabledBuiltins: Set<String> { Set(defaults.stringArray(forKey: Self.disabledKey) ?? []) }

    /// 生效的全部（自己加的排在前面，同关键词以自己的为准）
    public var active: [WebShortcut] {
        let mine = custom
        let keys = Set(mine.map { $0.keyword.lowercased() })
        return mine + WebShortcutCatalog.builtins.filter { !disabledBuiltins.contains($0.keyword) && !keys.contains($0.keyword.lowercased()) }
    }

    /// 设置页列出的全部（含已关掉的内置）
    public var all: [WebShortcut] { custom + WebShortcutCatalog.builtins }

    @discardableResult
    public func add(_ s: WebShortcut) -> WebShortcutCatalog.Problem? {
        var s = s
        s.keyword = s.keyword.trimmingCharacters(in: .whitespaces); s.name = s.name.trimmingCharacters(in: .whitespaces); s.template = s.template.trimmingCharacters(in: .whitespaces)
        s.builtin = false
        if let p = WebShortcutCatalog.validate(s, existing: custom) { return p }
        if let d = try? JSONEncoder().encode(custom + [s]) { defaults.set(d, forKey: Self.customKey) }
        return nil
    }

    public func remove(keyword: String) {
        let rest = custom.filter { $0.keyword != keyword }
        if let d = try? JSONEncoder().encode(rest) { defaults.set(d, forKey: Self.customKey) }
    }

    public func setBuiltin(_ keyword: String, enabled: Bool) {
        var s = disabledBuiltins
        if enabled { s.remove(keyword) } else { s.insert(keyword) }
        defaults.set(s.sorted(), forKey: Self.disabledKey)
    }
}
