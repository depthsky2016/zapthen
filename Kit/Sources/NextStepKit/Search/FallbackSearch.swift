import Foundation
import AppKit

// 0.71.0 备用搜索：面板里没有合适结果时，那几行「拿这句话去做什么」由用户自己排。
// 一张列表同时放五件自带的事（记笔记、记待办、默认搜索引擎、问一下、flomo）和任意多个网站搜索；增、删、改、开关、拖动排序都在这一张表上。
// 默认与以前逐行一致：五件自带的开着、顺序不变，网站搜索先放几个常用的、关着。
// 名单只存本机（UserListStore）。遥测只记「改了 / 点了」，不记网站名、网址和搜的词。

public struct FallbackItem: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case note, todo, search, ask, flomo, site }
    public var id: String
    public var kind: Kind
    /// 只有 site 用：显示的名字、含 {text} 的网址
    public var name: String
    public var template: String
    public var on: Bool

    public init(id: String = UUID().uuidString, kind: Kind, name: String = "", template: String = "", on: Bool = true) {
        self.id = id; self.kind = kind; self.name = name; self.template = template; self.on = on
    }

    static func builtin(_ k: Kind) -> FallbackItem { FallbackItem(id: k.rawValue, kind: k) }

    /// 列表里叫它的名字：自带的按界面语言取，内置站点的中文名也翻译
    public var displayName: String {
        switch kind {
        case .note: L("记成笔记")
        case .todo: L("记成待办")
        case .search: L("默认搜索引擎")
        case .ask: L("问一下")
        case .flomo: L("记到 flomo")
        case .site: FallbackPresets.isPresetName(name) ? L(name) : name
        }
    }

    /// 面板里那一行的字。「百度搜索」这类名字去掉末尾的「搜索」，不写成「在百度搜索搜索」
    func rowTitle(_ shortQuery: String) -> String {
        if FallbackPresets.isAsking(template) { return L("%1$@：%2$@", displayName, shortQuery) }
        var n = displayName
        for tail in [L("搜索")] where n.hasSuffix(tail) && n.count > tail.count { n = String(n.dropLast(tail.count)).trimmingCharacters(in: .whitespaces) }
        return L("在%1$@搜索「%2$@」", n, shortQuery)
    }

    public var iconID: String {
        switch kind {
        case .note: "searchrow.note"
        case .todo: "searchrow.todo"
        case .search: "searchrow.search"
        case .ask: "searchrow.ask"
        case .flomo: "searchrow.flomo"
        case .site: ""
        }
    }
    public var iconHost: String? { kind == .site ? IconCatalog.host(ofTemplate: template) : nil }

    /// nil = 可以保存；否则是给用户看的原因
    public var problem: String? {
        guard kind == .site else { return nil }
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return L("请填名称") }
        return Self.templateProblem(template)
    }

    public static func templateProblem(_ t: String) -> String? {
        let t = canonical(t)
        if t.isEmpty { return L("请填网址") }
        guard t.contains("{text}") else { return L("网址里要有 {text}，会换成你打的字") }
        if !URLTemplate.paramNames(in: t).isEmpty { return L("网址里只能放 {text}") }
        return URLTemplate.validate(t)
    }

    /// 从别处抄来的模板常写 {query}、{q} 或 %s，都认；没写协议的补 https://
    public static func canonical(_ raw: String) -> String {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for alias in ["{query}", "{q}", "%s"] { t = t.replacingOccurrences(of: alias, with: "{text}") }
        if !t.isEmpty, URLTemplate.scheme(of: t) == nil { t = "https://" + t }
        return t
    }

    public func url(_ text: String) -> URL? { kind == .site ? URLTemplate.expand(template, text: text, pageURL: nil) : nil }
}

/// 备用搜索出现在哪里
public enum FallbackPlacement: String, CaseIterable, Sendable {
    /// 结果少于 3 条时才出现（以前就是这样）
    case auto
    /// 总是出现，排在结果后面
    case after
    /// 总是出现，排在笔记、书签、剪贴板前面；算式、App、设置这些名字对上的结果仍在它上面
    case before

    public var title: String {
        switch self {
        case .auto: L("结果少的时候")
        case .after: L("总是，排在最后")
        case .before: L("总是，排在笔记和剪贴板前面")
        }
    }
}

/// 可以一键添加的网站：复用动作库那份清单里「打字就能搜」的站点，另补几个动作库里没有的
public enum FallbackPresets {
    static let extra: [ExtensionPreset] = [
        ExtensionPreset(id: "fb-google", name: "Google", urlTemplate: "https://www.google.com/search?q={text}", category: "搜索引擎", keywords: ["谷歌"]),
        ExtensionPreset(id: "fb-x", name: "X", urlTemplate: "https://x.com/search?q={text}", category: "社区与媒体", keywords: ["twitter", "推特"]),
        ExtensionPreset(id: "fb-chatgpt", name: "ChatGPT", urlTemplate: "https://chatgpt.com/?q={text}", category: "AI 助手", keywords: ["gpt", "openai"]),
        ExtensionPreset(id: "fb-claude", name: "Claude", urlTemplate: "https://claude.ai/new?q={text}", category: "AI 助手", keywords: ["anthropic"]),
        ExtensionPreset(id: "fb-kagi", name: "Kagi", urlTemplate: "https://kagi.com/search?q={text}", category: "搜索引擎"),
    ]
    /// 打字就能搜的几类；记笔记、发邮件、待办那几类不是搜索
    static let categories = ["搜索引擎", "购物与地图", "社区与媒体", "词典与翻译", "百科与学术", "AI 助手", "开发者", "企业与财经"]
    /// 这几类不是「在那里搜」，是「查 / 问」：面板那行写「名字：词」
    private static let asking = Set(all.filter { ["词典与翻译", "AI 助手"].contains($0.category) }.map { $0.urlTemplate.lowercased() })
    static func isAsking(_ template: String) -> Bool { asking.contains(template.lowercased()) }

    public static let all: [ExtensionPreset] = (extra + ExtensionCatalog.builtin.items).filter {
        categories.contains($0.category) && $0.params.isEmpty && $0.urlTemplate.contains("{text}") && ($0.urlTemplate.lowercased().hasPrefix("https://") || $0.urlTemplate.hasPrefix("maps://")) && $0.id != "claude"
    }
    private static let names = Set(all.map(\.name))
    static func isPresetName(_ n: String) -> Bool { names.contains(n) }
    static func preset(_ id: String) -> ExtensionPreset? { all.first { $0.id == id } }

    /// 按分类排好（顺序同动作库）；query 按名字、别名、拼音找
    public static func sections(query: String = "") -> [(category: String, items: [ExtensionPreset])] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let hits = q.isEmpty ? all : all.filter { p in
            NameMatch.best(query: Pinyin.normalizeQuery(q), names: [p.name, L(p.name)] + p.keywords) != nil || p.urlTemplate.lowercased().contains(q)
        }
        return categories.compactMap { c in
            let items = hits.filter { $0.category == c }
            return items.isEmpty ? nil : (c, items)
        }
    }

    /// 第一次打开设置就看得到、点一下开关就能用的几个
    static func seedIDs(language: String) -> [String] {
        language.hasPrefix("zh") ? ["baidu", "bilibili", "taobao", "jd"] : ["youtube", "wikipedia-en", "google-maps", "amazon"]
    }

    static func item(_ p: ExtensionPreset, on: Bool = true) -> FallbackItem {
        FallbackItem(id: "preset." + p.id, kind: .site, name: p.name, template: p.urlTemplate, on: on)
    }
}

public final class FallbackStore: @unchecked Sendable {
    public static let shared = FallbackStore()
    public static let placementKey = "fallbackPlacement"
    /// 面板里最多出这么多行（再多就顶满整张列表了）
    public static let maxShown = 9
    public static let limit = 40

    private let list: UserListStore<FallbackItem>
    private let defaults: UserDefaults
    private let language: () -> String
    private let lock = NSLock()
    /// 呼出面板时不读盘：第一次读完就留在内存里，改动时一起换
    private var cached: [FallbackItem]?

    public init(directory: URL? = nil, defaults: UserDefaults = .standard, language: @escaping () -> String = { Localizer.effectiveLanguage }) {
        list = UserListStore(name: "fallback-searches", directory: directory)
        self.defaults = defaults; self.language = language
    }

    static let builtinOrder: [FallbackItem.Kind] = [.note, .todo, .search, .ask, .flomo]
    /// 自带五件、都开着：没改过设置的人和单测看到的就是这个
    public static let builtins: [FallbackItem] = builtinOrder.map(FallbackItem.builtin)

    static func initial(language: String) -> [FallbackItem] {
        builtins + FallbackPresets.seedIDs(language: language).compactMap(FallbackPresets.preset).map { FallbackPresets.item($0, on: false) }
    }

    /// 自带的五件恰好各一条（缺了补在末尾），坏掉的网址和重复 id 去掉
    static func normalized(_ items: [FallbackItem]) -> [FallbackItem] {
        var seen = Set<String>(), out: [FallbackItem] = []
        for i in items where i.problem == nil {
            var i = i
            if i.kind != .site { i.id = i.kind.rawValue }
            if seen.insert(i.id).inserted { out.append(i) }
        }
        for k in builtinOrder where !seen.contains(k.rawValue) { out.append(.builtin(k)) }
        return out
    }

    public var items: [FallbackItem] {
        lock.lock(); defer { lock.unlock() }
        if let cached { return cached }
        let raw = list.load()
        let v = raw.isEmpty ? Self.initial(language: language()) : Self.normalized(raw)
        cached = v
        return v
    }

    public func save(_ items: [FallbackItem]) {
        let v = Array(Self.normalized(items).prefix(Self.limit + Self.builtins.count))
        lock.lock(); list.save(v); cached = v; lock.unlock()
    }

    public func reset() { save(Self.initial(language: language())) }

    /// 面板里要出的那几行
    public var shown: [FallbackItem] { Array(items.filter(\.on).prefix(Self.maxShown)) }

    public var placement: FallbackPlacement {
        get { defaults.string(forKey: Self.placementKey).flatMap(FallbackPlacement.init(rawValue:)) ?? .auto }
        set { defaults.set(newValue.rawValue, forKey: Self.placementKey) }
    }
}

/// 设置页那一组的状态
@MainActor
public final class FallbackSettingsModel: ObservableObject {
    @Published public private(set) var items: [FallbackItem]
    @Published public var placement: FallbackPlacement {
        didSet {
            guard placement != oldValue else { return }
            store.placement = placement
            track(.fallbackPlacement, placement.rawValue)
        }
    }
    private let store: FallbackStore
    private let track: (TelemetryEvent.SettingField, String) -> Void

    public init(store: FallbackStore = .shared,
                track: @escaping (TelemetryEvent.SettingField, String) -> Void = { Telemetry.shared.track(.settingChange(field: $0, value: $1)) }) {
        self.store = store; self.track = track
        items = store.items; placement = store.placement
    }

    private func commit(_ list: [FallbackItem], _ what: String) {
        store.save(list)
        items = store.items
        track(.fallbackList, what)
    }

    public var shownCount: Int { items.filter(\.on).count }
    public var canAdd: Bool { items.filter { $0.kind == .site }.count < FallbackStore.limit }
    public func contains(_ p: ExtensionPreset) -> Bool { items.contains { $0.on && $0.kind == .site && $0.template.lowercased() == p.urlTemplate.lowercased() } }

    public func move(from: IndexSet, to: Int) {
        var l = items; l.move(fromOffsets: from, toOffset: to)
        guard l != items else { return }
        commit(l, "sorted")
    }
    public func move(id: String, by delta: Int) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        let j = min(max(i + delta, 0), items.count - 1)
        guard i != j else { return }
        var l = items; l.insert(l.remove(at: i), at: j)
        commit(l, "sorted")
    }
    public func moveToTop(id: String) { move(id: id, by: -items.count) }

    public func setOn(_ id: String, _ on: Bool) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].on != on else { return }
        var l = items; l[i].on = on
        commit(l, on ? "on" : "off")
    }

    /// 清单里已经有、只是关着的：打开它，不再加一条
    public func add(_ p: ExtensionPreset) {
        if let i = items.firstIndex(where: { $0.kind == .site && $0.template.lowercased() == p.urlTemplate.lowercased() }) { setOn(items[i].id, true); return }
        upsert(FallbackPresets.item(p))
    }

    @discardableResult
    public func upsert(_ item: FallbackItem) -> Bool {
        var item = item
        item.name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        item.template = FallbackItem.canonical(item.template)
        guard item.problem == nil else { return false }
        var l = items
        if let i = l.firstIndex(where: { $0.id == item.id }) { l[i] = item; commit(l, "edited"); return true }
        guard canAdd else { return false }
        // 新加的放在最后一个开着的后面，不落到关着的那几行下面
        l.insert(item, at: (l.lastIndex(where: \.on) ?? l.count - 1) + 1)
        commit(l, "added")
        return true
    }

    public func remove(_ id: String) {
        guard items.contains(where: { $0.id == id && $0.kind == .site }) else { return }
        commit(items.filter { $0.id != id }, "removed")
    }

    public func reset() { store.reset(); items = store.items; placement = .auto; track(.fallbackList, "reset") }
}

public enum FallbackSearch {
    public static let openCommandID = "fallback.open", settingsCommandID = "fallback.settings"

    /// 登记两条命令：打开搜索页、去设置里改这张表
    @MainActor
    public static func install(commands: CommandTable = .shared, open: @escaping @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) },
                               openSettings: @escaping @MainActor () -> Void) {
        commands.register(CommandSpec(id: openCommandID, title: { L("备用搜索") }, symbol: "magnifyingglass", canPin: false, canBind: false) { call in
            if let u = URL(string: call.payload) { open(u) }
        })
        commands.register(CommandSpec(id: settingsCommandID, title: { L("备用搜索") }, symbol: "gearshape", canPin: false, canBind: false) { _ in openSettings() })
    }
}
