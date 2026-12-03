import Foundation

// 0.45.0（卡 47）：设置「小工具」页的「能力地图」——让人看见 Zapthen 能做多少件事、自己用过哪些、哪些没试过。
// 数据全在本机：用过几次由 `ToolUseLedger` 记（从已有的遥测事件认出来，不管遥测开没开，不新增上报字段）；
// 「你可能用得上」靠 `ToolMissLedger`（面板里搜了但没有结果、某个未开启小工具能接住的那一次；只记小工具 id 和次数，不存输入的原词）。

/// 每个小工具在本机用过几次
public struct ToolUseLedger {
    public static let key = "toolUseCounts"
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func counts() -> [ToolPlugin: Int] {
        let raw = defaults.dictionary(forKey: Self.key) as? [String: Int] ?? [:]
        var out: [ToolPlugin: Int] = [:]
        for (k, v) in raw { if let p = ToolPlugin(rawValue: k) { out[p] = v } }
        return out
    }

    public func record(_ p: ToolPlugin) {
        var raw = defaults.dictionary(forKey: Self.key) as? [String: Int] ?? [:]
        raw[p.rawValue, default: 0] += 1
        defaults.set(raw, forKey: Self.key)
    }

    /// 从已有的遥测事件认出「用的是哪个小工具」（认不出 = nil）。只读事件，不改事件
    static func plugin(for e: TelemetryEvent) -> ToolPlugin? {
        switch e {
        case .toolUse(let tool, _, _): return ToolPlugin(rawValue: tool.rawValue)
        case .ocrRun: return .ocr
        case .timerStarted: return .timer
        case .keepAwakeToggled(let on, _): return on ? .keepAwake : nil
        case .webShortcutUsed: return .webShortcut
        case .quoteQuery: return .quotes
        case .systemToggle: return .systemSwitch
        case .imageTool: return .image
        case .fileToolUsed: return .pdf
        case .devtoolUsed(let type, _): return ToolPlugin(rawValue: type == .textCase ? "textCase" : type.rawValue)
        default: return nil
        }
    }
}

/// 面板里搜了但没有结果、某个未开启的小工具本来接得住的那几次
public struct ToolMissLedger {
    public static let key = "toolMissCounts"
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func counts() -> [ToolPlugin: Int] {
        let raw = defaults.dictionary(forKey: Self.key) as? [String: Int] ?? [:]
        var out: [ToolPlugin: Int] = [:]
        for (k, v) in raw { if let p = ToolPlugin(rawValue: k) { out[p] = v } }
        return out
    }

    public func record(_ p: ToolPlugin) {
        var raw = defaults.dictionary(forKey: Self.key) as? [String: Int] ?? [:]
        raw[p.rawValue, default: 0] += 1
        defaults.set(raw, forKey: Self.key)
    }

    /// 这句搜索本来哪个没开启的小工具接得住：输入的第一个词等于该小工具例句的第一个词（「ip」「base64」「md5」…）
    public static func plugin(matching query: String, enabled: Set<ToolPlugin>) -> ToolPlugin? {
        func head(_ s: String) -> String { s.lowercased().split(whereSeparator: { $0 == " " || $0 == "\u{3000}" }).first.map(String.init) ?? "" }
        let q = head(query)
        guard !q.isEmpty else { return nil }
        return ToolPlugin.allCases.first { !enabled.contains($0) && $0.tryQuery.map { head($0) == q } == true }
    }
}

/// 「你可能用得上」的一行
public struct ToolSuggestion: Equatable, Sendable {
    public let plugin: ToolPlugin
    public let text: String
}

/// 小工具页顶部的能力地图
public struct ToolReach: Equatable, Sendable {
    public struct CategoryStat: Equatable, Sendable {
        public let category: ToolCategory
        public let used: Int
        public let total: Int
    }
    /// 能做几件事 = 设置里列出的小工具个数
    public let total: Int
    /// 用过几件
    public let used: Int
    public let categories: [CategoryStat]
    public let suggestions: [ToolSuggestion]

    public static let suggestionLimit = 3

    public static func build(plugins: [ToolPlugin] = ToolPlugin.allCases, enabled: Set<ToolPlugin>, uses: [ToolPlugin: Int], misses: [ToolPlugin: Int]) -> ToolReach {
        let used = plugins.filter { (uses[$0] ?? 0) > 0 }
        let cats = ToolCategory.allCases.compactMap { c -> CategoryStat? in
            let inCat = plugins.filter { $0.category == c }
            guard !inCat.isEmpty else { return nil }
            return CategoryStat(category: c, used: inCat.filter { (uses[$0] ?? 0) > 0 }.count, total: inCat.count)
        }
        // 只用本机真实信号：搜过没结果、且这个小工具没开。没有信号就不出，不硬推
        let sugg = plugins.filter { !enabled.contains($0) && (misses[$0] ?? 0) > 0 }
            .sorted { (misses[$0] ?? 0) > (misses[$1] ?? 0) }
            .prefix(suggestionLimit)
            .map { ToolSuggestion(plugin: $0, text: L("你搜过%@类的内容，打开「%@」就能直接用", $0.category.title, $0.title)) }
        return ToolReach(total: plugins.count, used: used.count, categories: cats, suggestions: Array(sugg))
    }

    /// 列表里同一类的排序：已开启但没用过的排最前，其余保持原顺序
    public static func ordered(_ list: [ToolPlugin], enabled: Set<ToolPlugin>, uses: [ToolPlugin: Int]) -> [ToolPlugin] {
        func rank(_ p: ToolPlugin) -> Int { enabled.contains(p) && (uses[p] ?? 0) == 0 ? 0 : 1 }
        return list.enumerated().sorted { a, b in
            let ra = rank(a.element), rb = rank(b.element)
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }

    /// 行尾状态字：「用过 12 次」/「还没用过」
    public static func statusText(uses: Int) -> String { uses > 0 ? L("用过 %lld 次", uses) : L("还没用过") }

    /// 面板搜索框占位符：从「已开启但还没用过」的小工具里挑一个例句；全部用过后返回 nil（回到固定文字）。
    /// pick 决定挑哪一个（App 每次打开面板传一个随机数，单测传固定值）
    public static func placeholderTry(enabled: Set<ToolPlugin>, uses: [ToolPlugin: Int], pick: Int) -> String? {
        let candidates = ToolPlugin.allCases.filter { enabled.contains($0) && (uses[$0] ?? 0) == 0 }.compactMap { $0.tryQuery }
        guard !candidates.isEmpty else { return nil }
        return candidates[((pick % candidates.count) + candidates.count) % candidates.count]
    }
}
