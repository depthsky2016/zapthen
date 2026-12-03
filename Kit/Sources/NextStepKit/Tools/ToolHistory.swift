import Foundation

// 0.23.0 H3 / A3：本地使用记录。每个工具最近 50 条（用过的参数 + 当时的答案），驱动三处：
//   ① 面板空输入时的「最近算过」；② 窗口里每个工具的「历史」下拉；③「★ 存为常用」（如「我的房贷」「我的工资」），一键带参打开。
// 只存在本机 UserDefaults；设置里可关可清空；遥测只记「用了历史 / 存了常用」，不含任何内容与数值。

public struct ToolHistoryEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var tool: ToolID
    public var values: [String: String]
    public var at: Date
    /// 常用项的名字（历史项没有）
    public var name: String?
    public init(id: String = UUID().uuidString, tool: ToolID, values: [String: String], at: Date, name: String? = nil) {
        self.id = id; self.tool = tool; self.values = values; self.at = at; self.name = name
    }
    /// 同一个工具、同样的参数算同一条（时间和名字不算）
    func sameAs(_ o: ToolHistoryEntry) -> Bool { tool == o.tool && values == o.values }
}

/// 面板 / 窗口里显示用的一行：已经按当前规则重新算过答案
public struct ToolShortcut: Equatable, Identifiable, Sendable {
    public var id: String
    public var tool: ToolID
    public var values: [String: String]
    public var title: String
    public var answer: String
    /// 回车复制的纯数字
    public var plain: String
    public var isFavorite: Bool

    /// 去重键：工具 + 规范化后的输入（去空白、千分位逗号、大小写）。输入为空（旧数据）时退回标题。★ 常用和最近算过是同一条结果时首页只留一行。
    public var dedupeKey: String {
        func norm(_ s: String) -> String { s.lowercased().filter { !$0.isWhitespace && $0 != "," && $0 != "\u{FF0C}" } }
        let body = values.isEmpty ? norm(title) : values.keys.sorted().map { $0 + "=" + norm(values[$0] ?? "") }.joined(separator: "&")
        return tool.rawValue + "|" + body
    }
}

public struct ToolHistoryStore {
    public static let historyKey = "toolHistory", favoritesKey = "toolFavorites", enabledKey = "toolHistoryEnabled"
    public static let perToolLimit = 50
    public static let favoriteLimit = 20
    /// 面板空输入时最多列几条
    public static let panelFavoriteLimit = 4, panelRecentLimit = 3

    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    // MARK: 开关

    /// 默认开。关掉后不再记新的，已有的保留到手动清空
    public var isEnabled: Bool {
        get { defaults.object(forKey: Self.enabledKey) == nil ? true : defaults.bool(forKey: Self.enabledKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.enabledKey) }
    }

    // MARK: 读写

    private func load(_ key: String) -> [ToolHistoryEntry] {
        guard let d = defaults.data(forKey: key), let list = try? JSONDecoder().decode([ToolHistoryEntry].self, from: d) else { return [] }
        return list
    }

    private func save(_ list: [ToolHistoryEntry], _ key: String) {
        // view-guard-ok: 历史存取方法，由用户动作触发，不在视图 body 里
        defaults.set(try? JSONEncoder().encode(list), forKey: key)
    }

    public func history() -> [ToolHistoryEntry] { load(Self.historyKey) }
    public func favorites() -> [ToolHistoryEntry] { load(Self.favoritesKey) }

    /// 记一次用过的结果：同一个工具同样的参数只留一条（挪到最前面）；每个工具最多留 50 条
    public func record(_ tool: ToolID, values: [String: String], now: Date = Date()) {
        guard isEnabled, tool != .calc, tool != .random, tool != .wordcount, tool != .dev else { return }   // 随机每次不同、字数统计的文字可能很长也可能是私人内容：不记
        var list = history()
        let entry = ToolHistoryEntry(tool: tool, values: Self.clean(values), at: now)
        list.removeAll { $0.sameAs(entry) }
        list.insert(entry, at: 0)
        var count: [ToolID: Int] = [:]
        list = list.filter { count[$0.tool, default: 0] += 1; return count[$0.tool]! <= Self.perToolLimit }
        save(list, Self.historyKey)
    }

    public func recent(_ tool: ToolID, limit: Int = perToolLimit) -> [ToolHistoryEntry] { Array(history().filter { $0.tool == tool }.prefix(limit)) }

    public func clearHistory() { defaults.removeObject(forKey: Self.historyKey) }

    // MARK: 常用

    public func isFavorite(_ tool: ToolID, values: [String: String]) -> Bool {
        let e = ToolHistoryEntry(tool: tool, values: Self.clean(values), at: Date())
        return favorites().contains { $0.sameAs(e) }
    }

    @discardableResult
    public func addFavorite(_ tool: ToolID, values: [String: String], name: String?, now: Date = Date()) -> Bool {
        guard tool != .calc, tool != .wordcount, tool != .dev else { return false }
        var list = favorites()
        let entry = ToolHistoryEntry(tool: tool, values: Self.clean(values), at: now, name: name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty)
        if let i = list.firstIndex(where: { $0.sameAs(entry) }) { list[i].name = entry.name ?? list[i].name; save(list, Self.favoritesKey); return true }
        guard list.count < Self.favoriteLimit else { return false }
        list.insert(entry, at: 0)
        save(list, Self.favoritesKey)
        return true
    }

    public func removeFavorite(_ tool: ToolID, values: [String: String]) {
        let e = ToolHistoryEntry(tool: tool, values: Self.clean(values), at: Date())
        save(favorites().filter { !$0.sameAs(e) }, Self.favoritesKey)
    }

    public func rename(id: String, to name: String) {
        var list = favorites()
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        list[i].name = name.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        save(list, Self.favoritesKey)
    }

    public func clearFavorites() { defaults.removeObject(forKey: Self.favoritesKey) }

    /// 值里去掉不属于表单的临时键（`assumed` 只在一句话里用）
    static func clean(_ v: [String: String]) -> [String: String] { v.filter { $0.key != "assumed" } }

    // MARK: 面板用的行

    /// 重新按当前规则、当前日期算一遍；没加载的工具、现在算不出来的都不列
    public static func shortcut(_ e: ToolHistoryEntry, ctx: ToolContext, favorite: Bool) -> ToolShortcut? {
        guard ctx.isLoaded(e.tool), let out = ToolEngine.compute(e.tool, values: e.values, ctx: ctx) else { return nil }
        let base = e.name ?? defaultName(e.tool, out)
        return ToolShortcut(id: e.id, tool: e.tool, values: e.values, title: base, answer: out.answer, plain: out.copyPlain, isFavorite: favorite)
    }

    /// 默认的名字：工具名 + 摘要开头那一小段（「房贷计算器 · 贷款 300 万」）
    public static func defaultName(_ tool: ToolID, _ out: ToolOutput) -> String {
        let head = out.summary.components(separatedBy: " · ").first ?? ""
        let short = head.count > 22 ? String(head.prefix(22)) : head
        return short.isEmpty ? tool.title : tool.title + " · " + short
    }

    public func favoriteShortcuts(ctx: ToolContext, limit: Int = panelFavoriteLimit) -> [ToolShortcut] {
        Array(favorites().compactMap { Self.shortcut($0, ctx: ctx, favorite: true) }.prefix(limit))
    }

    /// 最近算过（排掉已经在「常用」里的）
    public func recentShortcuts(ctx: ToolContext, limit: Int = panelRecentLimit) -> [ToolShortcut] {
        let favs = favorites()
        return Array(history().filter { h in !favs.contains { $0.sameAs(h) } }.compactMap { Self.shortcut($0, ctx: ctx, favorite: false) }.prefix(limit))
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
