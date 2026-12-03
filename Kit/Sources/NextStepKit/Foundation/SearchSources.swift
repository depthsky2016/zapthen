import Foundation
import CryptoKit

// 0.44.0（卡 45）底座 B11：搜索来源。
// 以前：面板里每多一类要搜的东西（文件、历史、联系人……），就在 `PanelSearch.run` 里再加一段同步代码；慢的来源（要问系统索引的）没有地方放，
// 排序、范围、动作、开关、遥测也各写各的。现在一个来源只登记一次 `SearchSource`，下面六条由底座统一管，来源里不再自己写：
//   1. 快慢分层：`fast` 是同步的（只读内存，50 ms 内），第一帧就出；`slow` 是异步的，先出一行占位，300 ms 内原地回填，不跳行；
//      输入又变了，上一轮的查询立刻取消（取消沿着任务一路传到系统查询，见 `PanelProviderRegistry.resolve`）。
//   2. 排序学习：跨来源按「选过的次数 × 最近程度」加权（`SearchLearner`，只存本机，键是哈希，不存文件名）。组顺序固定，组内顺序和「最佳一条」由学习决定。
//   3. 范围前缀：来源在自己的清单里声明前缀（`f ` / `文件 `）；打来源名再按 Tab 进入范围；`conflicts` 拦前缀冲突。
//   4. 统一文件动作：凡是「一个文件」的结果（`ProviderRow.filePath`），展开的动作和文件架里的文件是同一份（`ShelfAction.menu`）。
//   5. 零后台开销：只在打字时查询，面板关了就停（任务取消 → 系统查询 stop）；来源里不许自开定时器、不许常驻扫描（`foundation_guard` 第 16 条）。
//   6. 来源开关与隐私：每个来源一行开关（`isEnabled`）和一块设置（`SettingsBlockRegistry` 的来源块）；遥测只记来源类别（`SearchSourceCategory`）。
// 新来源以后：写一个 `SearchSource`，在模块的 `install()` 里 `SearchSourceRegistry.shared.register(...)`，其余不用改。

/// 来源类别：遥测只记它。新来源先在这里加一个类别
public enum SearchSourceCategory: String, CaseIterable, Sendable {
    case file, project, mail
}

/// 0.49.0（卡 51）首页网格入口：来源在清单里声明它，随手面板首页的常驻快捷方式里就默认多一格，点一下进入这个来源的范围（搜索框本身不放任何按钮）。
/// 声明了入口的来源，在普通搜索里不再列一串结果，只出一行汇总（回车 / Tab 进入范围）；同名的那一个直接显示。
/// 进入范围后搜索框里只出现一个带 × 的胶囊（图标 + 名字）
public struct SearchScopeEntry: Equatable, Sendable {
    /// 专属图标 id（走 `RowIcon`，如 cat.file）
    public let iconID: String
    public let name: String
    /// 网格格子 / 口令 / 绑键执行的命令 id
    public let commandID: String
    public init(iconID: String, name: String, commandID: String) { self.iconID = iconID; self.name = name; self.commandID = commandID }
}

/// 一次搜索：用户输入、去掉范围前缀后的部分、是否在范围里
public struct SearchQuery: Equatable, Sendable {
    public let raw: String
    public let text: String
    public let scoped: Bool
    /// 用的是哪个前缀（小写；没有范围时为空）。文件来源靠它区分「文件」和「内容」
    public let prefix: String
    public init(raw: String, text: String, scoped: Bool = false, prefix: String = "") {
        self.raw = raw; self.text = text; self.scoped = scoped; self.prefix = prefix
    }
    /// 归一后的查询（小写、拼音规整），和面板其它来源同一套
    public var normalized: String { Pinyin.normalizeQuery(text) }
}

/// 一条命中。来源只给「材料」，分数由底座算（名字档 + 最近程度 + 学习）
public struct SearchHit: Equatable, Sendable {
    /// 稳定键（文件 = 路径）：排序学习、去重用
    public var key: String
    public var title: String
    public var detail: String
    public var symbol: String
    public var iconPath: String?
    /// 名字命中档（0～100，`NameMatch` 的档）
    public var tier: Double
    /// 最近用过 / 改过的时间
    public var recency: Date?
    /// 回车执行的命令（命令表里的 id）和随行文字
    public var commandID: String
    public var payload: String
    /// 是文件 / 文件夹时填路径：展开的是统一文件动作
    public var filePath: String?
    public init(key: String, title: String, detail: String = "", symbol: String = "doc", iconPath: String? = nil, tier: Double = 50, recency: Date? = nil,
                commandID: String, payload: String, filePath: String? = nil) {
        self.key = key; self.title = title; self.detail = detail; self.symbol = symbol; self.iconPath = iconPath; self.tier = tier
        self.recency = recency; self.commandID = commandID; self.payload = payload; self.filePath = filePath
    }
}

/// 来源还没准备好时，在搜索结果里出的那一行说明（比如文件来源要先问一次文件夹访问）
public struct SearchSetupPrompt: Equatable, Sendable {
    public var title: String
    public var detail: String
    public var symbol: String
    public var commandID: String
    public init(title: String, detail: String, symbol: String, commandID: String) {
        self.title = title; self.detail = detail; self.symbol = symbol; self.commandID = commandID
    }
}

public enum SearchAvailability: Equatable, Sendable {
    case ready
    case needsSetup(SearchSetupPrompt)
}

public protocol SearchSource: Sendable {
    /// 稳定 id（设置、学习、遥测外的一切键；遥测只记类别）
    var id: String { get }
    var category: SearchSourceCategory { get }
    /// 设置里这一行的名字、一句说明、图标
    var title: String { get }
    var detailText: String { get }
    var symbol: String { get }
    /// 范围前缀（小写，后面必须跟空格才算）：「f 合同」只搜这个来源
    var prefixes: [String] { get }
    /// 打来源名再按 Tab 进入范围：名字（小写比较）
    var scopeNames: [String] { get }
    var defaultEnabled: Bool { get }
    /// 0.49.0：首页网格入口（nil = 没有）。有入口的来源：入口和前缀始终可用，`defaultEnabled` / 开关只管「普通搜索里出不出汇总行」
    var scopeEntry: SearchScopeEntry? { get }
    /// 不加前缀时，输入至少几个字才查
    var minChars: Int { get }
    /// 不加前缀时每组最多几条；在范围里最多几条
    var groupRows: Int { get }
    var scopedRows: Int { get }
    /// 没写要找的字也列出东西（最近项目：打「最近」就出）
    var listsWhenEmpty: Bool { get }
    /// 不加前缀时，这句话归不归我（nil = 不归；返回要查的文字）。默认：够长就归
    func unscopedText(_ raw: String) -> String?
    func availability() -> SearchAvailability
    /// 同步部分：只读内存，50 ms 内返回
    func fast(_ q: SearchQuery) -> [SearchHit]
    var hasSlow: Bool { get }
    /// 异步部分：`budget` 秒内必须交出已有的结果；被取消时尽快停掉系统查询
    func slow(_ q: SearchQuery, budget: TimeInterval) async -> [SearchHit]
    /// 占位行的标题（认出来的对象）
    func placeholderTitle(_ q: SearchQuery) -> String
    /// 范围里一条都没有时的说明
    func emptyNotice(_ q: SearchQuery) -> String
}

extension SearchSource {
    public var defaultEnabled: Bool { true }
    public var scopeEntry: SearchScopeEntry? { nil }
    public var minChars: Int { 2 }
    public var groupRows: Int { 5 }
    public var scopedRows: Int { PanelSearch.maxRows }
    public var hasSlow: Bool { true }
    public var listsWhenEmpty: Bool { false }
    public func unscopedText(_ raw: String) -> String? {
        let cjk = raw.unicodeScalars.contains { $0.value > 0x2E80 }
        return (cjk ? raw.count >= 1 : Pinyin.normalizeQuery(raw).count >= minChars) ? raw : nil
    }
    public func availability() -> SearchAvailability { .ready }
    public func fast(_ q: SearchQuery) -> [SearchHit] { [] }
    public func slow(_ q: SearchQuery, budget: TimeInterval) async -> [SearchHit] { [] }
    public func placeholderTitle(_ q: SearchQuery) -> String { title }
    public func emptyNotice(_ q: SearchQuery) -> String { L("没有找到「%@」", q.text) }
}

// MARK: - 排序学习

/// 选过什么就记什么：「同一个词、选过的东西」排得更前。只存本机；键是哈希（不存文件名和输入的字）；超过 600 条丢最旧的
public final class SearchLearner: @unchecked Sendable {
    public static let shared = SearchLearner()
    public static let defaultsKey = "searchLearning.v1"
    public static let capacity = 600
    /// 半衰期（天）：两周前的选择只剩一半分量
    public static let halfLifeDays = 14.0
    /// 同一个词选过的权重、任何词下选过同一个东西的权重、总封顶
    static let queryWeight = 24.0, globalWeight = 6.0, cap = 40.0

    private let defaults: UserDefaults
    private let now: @Sendable () -> Date
    private let lock = NSLock()

    public init(defaults: UserDefaults = .standard, now: @escaping @Sendable () -> Date = { Date() }) { self.defaults = defaults; self.now = now }

    static func hash(_ parts: String...) -> String {
        let d = SHA256.hash(data: Data(parts.joined(separator: "\u{1}").utf8))
        return d.prefix(10).map { String(format: "%02x", $0) }.joined()
    }
    private func store() -> [String: [Double]] { (defaults.dictionary(forKey: Self.defaultsKey) as? [String: [Double]]) ?? [:] }

    private func weight(_ e: [Double]?) -> Double {
        guard let e, e.count == 2, e[0] > 0 else { return 0 }
        let days = max(0, now().timeIntervalSince1970 - e[1]) / 86_400
        return log(1 + e[0]) * pow(0.5, days / Self.halfLifeDays)
    }

    private static func q(_ query: String) -> String { Pinyin.normalizeQuery(query.trimmingCharacters(in: .whitespacesAndNewlines)) }

    /// 选了一条：同一个词下的这条、任何词下的这条、同一个词下的这个来源各加一次
    public func record(query: String, sourceID: String, hitKey: String) {
        lock.lock(); defer { lock.unlock() }
        var s = store()
        let t = now().timeIntervalSince1970
        for k in ["q" + Self.hash(Self.q(query), sourceID, hitKey), "g" + Self.hash(sourceID, hitKey), "a" + Self.hash(Self.q(query), sourceID)] {
            // 半衰后的旧次数 + 1：久远的选择慢慢不算数
            let old = s[k]
            let days = old.map { max(0, t - $0[1]) / 86_400 } ?? 0
            let decayed = (old?[0] ?? 0) * pow(0.5, days / Self.halfLifeDays)
            s[k] = [decayed + 1, t]
        }
        if s.count > Self.capacity {
            for (k, _) in s.sorted(by: { $0.value[1] < $1.value[1] }).prefix(s.count - Self.capacity) { s.removeValue(forKey: k) }
        }
        defaults.set(s, forKey: Self.defaultsKey)
    }

    /// 这条加多少分（0～40）
    public func boost(query: String, sourceID: String, hitKey: String) -> Double {
        lock.lock(); defer { lock.unlock() }
        let s = store()
        let wq = weight(s["q" + Self.hash(Self.q(query), sourceID, hitKey)])
        let wg = weight(s["g" + Self.hash(sourceID, hitKey)])
        return min(Self.cap, Self.queryWeight * wq + Self.globalWeight * wg)
    }

    /// 同一个词下，这个来源被选过的程度（0～40）：占位行据此决定要不要先抢高亮
    public func affinity(query: String, sourceID: String) -> Double {
        lock.lock(); defer { lock.unlock() }
        return min(Self.cap, Self.queryWeight * weight(store()["a" + Self.hash(Self.q(query), sourceID)]))
    }

    public func clear() { lock.lock(); defer { lock.unlock() }; defaults.removeObject(forKey: Self.defaultsKey) }
    public var entryCount: Int { lock.lock(); defer { lock.unlock() }; return store().count }
}

// MARK: - 登记表

public final class SearchSourceRegistry: @unchecked Sendable {
    public static let shared = SearchSourceRegistry()
    /// 时序约定：同步部分 50 ms、异步回填 300 ms（查询预算 250 ms + 收尾）；异步到 500 ms 还没回来算失败，占位行消失
    public static let fastBudget: TimeInterval = 0.05
    public static let slowBudget: TimeInterval = 0.25      // 系统查询只给 250 ms，加上收尾 300 ms 内回填
    public static let hardLimit: TimeInterval = 0.5
    /// 占位行的底分：低于任何名字命中，除非学习说「这个词你上次选的就是它」
    static let placeholderBase = 40.0

    private let lock = NSLock()
    private var list: [SearchSource] = []
    private let defaults: UserDefaults
    public let learner: SearchLearner
    private let clock: @Sendable () -> Date
    private let sleeper: @Sendable (TimeInterval) async -> Void
    private var generation = 0
    private var zeroSet: Set<String> = []
    private var over: [String] = []
    /// 总开关的存取键前缀
    static func enabledKey(_ id: String) -> String { "searchSource.\(id).enabled" }

    public init(defaults: UserDefaults = .standard, learner: SearchLearner? = nil, now: @escaping @Sendable () -> Date = { Date() },
                sleep: @escaping @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64(max(0, $0) * 1_000_000_000)) }) {
        self.defaults = defaults
        self.learner = learner ?? SearchLearner(defaults: defaults, now: now)
        self.clock = now; self.sleeper = sleep
    }

    // MARK: 登记与开关

    public func register(_ s: SearchSource) {
        lock.lock(); defer { lock.unlock() }
        list.removeAll { $0.id == s.id }
        list.append(s)
    }
    public func unregister(_ id: String) { lock.lock(); list.removeAll { $0.id == id }; lock.unlock() }
    public var sources: [SearchSource] { lock.lock(); defer { lock.unlock() }; return list }
    public func source(_ id: String) -> SearchSource? { sources.first { $0.id == id } }

    public func isEnabled(_ id: String) -> Bool {
        if defaults.object(forKey: Self.enabledKey(id)) != nil { return defaults.bool(forKey: Self.enabledKey(id)) }
        return source(id)?.defaultEnabled ?? false
    }
    public func setEnabled(_ id: String, _ on: Bool) { defaults.set(on, forKey: Self.enabledKey(id)) }
    /// 用户有没有明确动过这个开关（设置页的「新」标记、单测用）
    public func isExplicit(_ id: String) -> Bool { defaults.object(forKey: Self.enabledKey(id)) != nil }

    /// 首页网格入口：已声明 `scopeEntry` 的来源，按登记顺序
    public var scopeEntries: [(source: SearchSource, entry: SearchScopeEntry)] { sources.compactMap { s in s.scopeEntry.map { (s, $0) } } }

    // MARK: 范围前缀

    private static func prefixMatch(_ lower: String, _ p: String) -> String? {
        guard lower.hasPrefix(p), lower.count > p.count else { return nil }
        let rest = lower.dropFirst(p.count)
        guard rest.first?.isWhitespace == true else { return nil }
        return String(rest)
    }

    /// 这句输入是不是「前缀 + 空格 + 内容」：是就返回来源和去掉前缀后的部分（保留原大小写）。内容为空（只打了前缀和空格）也算进入范围
    public func scope(of raw: String) -> (source: SearchSource, query: SearchQuery)? {
        let trimmedLeading = raw.drop { $0.isWhitespace }
        let lower = trimmedLeading.lowercased()
        for s in sources where isEnabled(s.id) || s.scopeEntry != nil {
            for p in s.prefixes.map({ $0.lowercased() }) {
                guard lower.hasPrefix(p) else { continue }
                let after = lower.dropFirst(p.count)
                guard after.first?.isWhitespace == true else { continue }
                let rest = String(trimmedLeading.dropFirst(p.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                return (s, SearchQuery(raw: raw.trimmingCharacters(in: .whitespacesAndNewlines), text: rest, scoped: true, prefix: p))
            }
        }
        return nil
    }

    /// 打来源名再按 Tab：整句正好是某个来源的名字，返回补全后的输入（`文件 `）；否则 nil
    public func tabCompletion(for raw: String) -> String? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return nil }
        for s in sources where isEnabled(s.id) || s.scopeEntry != nil {
            if s.scopeNames.map({ $0.lowercased() }).contains(key) || s.prefixes.map({ $0.lowercased() }).contains(key), let first = s.prefixes.first { return first + " " }
        }
        return nil
    }

    /// 前缀冲突：来源之间重复，或和面板里已有的口令前缀（`reserved`）重复。返回描述（空 = 没冲突）。`foundation_guard` 的单测版
    public func conflicts(reserved: [String] = []) -> [String] {
        var seen: [String: String] = [:]
        for r in reserved { seen[r.lowercased()] = "面板口令" }
        var out: [String] = []
        for s in sources {
            for p in s.prefixes.map({ $0.lowercased() }) {
                if let other = seen[p] { out.append("前缀「\(p)」：\(s.id) 与 \(other) 冲突") } else { seen[p] = s.id }
            }
        }
        return out
    }

    // MARK: 一轮查询的记账（零结果、超时）

    /// 新一轮输入：清零结果记账，世代加一
    public func beginQuery() {
        lock.lock(); generation += 1; zeroSet = []; lock.unlock()
    }
    /// 这一轮有哪些来源类别零结果（取走并清空）；遥测只记类别
    public func takeZeroCategories() -> [String] {
        lock.lock(); defer { lock.unlock() }
        let out = zeroSet.sorted(); zeroSet = []
        return out
    }
    private func markZero(_ s: SearchSource, gen: Int) {
        lock.lock(); if gen == generation { zeroSet.insert(s.category.rawValue) }; lock.unlock()
    }
    /// 同步部分超过 50 ms 的来源（日志 / 单测用）
    public var fastOverBudget: [String] { lock.lock(); defer { lock.unlock() }; return over }
    private func markOver(_ id: String) { lock.lock(); over.append(id); lock.unlock() }

    // MARK: 变成面板口令提供者

    /// 登记到口令提供者表：每个来源一个提供者（id = `src.<来源 id>`），匹配、范围、快慢分层、排序学习都在这里统一做
    public func install(into providers: PanelProviderRegistry = .shared) {
        for s in sources { providers.register(provider(for: s)) }
    }

    public func provider(for s: SearchSource) -> PanelProvider {
        PanelProvider(id: "src." + s.id, plugin: nil, match: .custom { [weak self] raw in self?.rest(for: s, raw) }, maxRows: s.scopedRows) { [weak self] rest, query in
            self?.answer(s, rest: rest, query: query)
        }
    }

    /// 这句输入归不归这个来源（范围优先；没前缀时看来源自己的 `unscopedText`）
    func rest(for s: SearchSource, _ raw: String) -> String? {
        if let sc = scope(of: raw) { return sc.source.id == s.id ? sc.query.text : nil }
        guard isEnabled(s.id) else { return nil }
        return s.unscopedText(raw.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func score(_ h: SearchHit, source s: SearchSource, query: String) -> Double {
        var v = h.tier * 0.85           // 名字档缩一点：完全相同 85、前缀 76.5……不越过名字一样的 App（100）；档与档差 8 以上，最近程度（最多 3）改不了档
        if let t = h.recency {
            let days = max(0, clock().timeIntervalSince(t)) / 86_400
            v += 3 * pow(0.5, days / 14)
        }
        v += learner.boost(query: query, sourceID: s.id, hitKey: h.key)
        return v
    }

    func row(_ h: SearchHit, source s: SearchSource, query: String, score: Double) -> ProviderRow {
        ProviderRow(title: h.title, detail: h.detail, symbol: h.symbol, score: score, commandID: h.commandID, payload: h.payload,
                    iconPath: h.iconPath, learn: s.id + "|" + h.key, filePath: h.filePath)
    }

    /// 排好序：分数从高到低，同分按来源给的顺序
    func ranked(_ hits: [SearchHit], source s: SearchSource, query: String) -> [(hit: SearchHit, score: Double)] {
        var seen = Set<String>()
        let scored = hits.filter { seen.insert($0.key).inserted }.map { ($0, score($0, source: s, query: query)) }
        return scored.enumerated().sorted { $0.element.1 != $1.element.1 ? $0.element.1 > $1.element.1 : $0.offset < $1.offset }.map { (hit: $0.element.0, score: $0.element.1) }
    }

    func answer(_ s: SearchSource, rest: String, query: String) -> ProviderAnswer? {
        let sc = scope(of: query)
        let q = (sc?.source.id == s.id ? sc?.query : nil) ?? SearchQuery(raw: query.trimmingCharacters(in: .whitespacesAndNewlines), text: rest)
        let summary = !q.scoped && s.scopeEntry != nil && s.hasSlow            // 0.48.0：有首页入口的来源，普通搜索里只出一行汇总
        let limit = q.scoped ? s.scopedRows : s.groupRows
        if q.text.isEmpty, !s.listsWhenEmpty {
            return q.scoped ? .rows([ProviderRow(title: s.title, detail: L("接着打要找的字"), symbol: s.symbol, score: 90)]) : nil
        }
        if case .needsSetup(let p) = s.availability() {
            return .rows([ProviderRow(title: p.title, detail: p.detail, symbol: p.symbol, score: q.scoped ? 90 : 36, commandID: p.commandID)])
        }
        if summary, let b = s.scopeEntry {
            let placeholder = ProviderRow(title: L("在%1$@里找「%2$@」", b.name, q.text), detail: L("正在找…"), symbol: s.symbol, score: Self.summaryScore)
            let gen = lock.withLock { generation }
            return .mixed(fast: [], placeholder: placeholder, timeout: Self.hardLimit + 1) { [weak self] in
                await self?.runSummary(s, q, button: b, gen: gen)
            }
        }
        // 同步部分
        let t0 = clock()
        let fastHits = s.fast(q)
        if clock().timeIntervalSince(t0) > Self.fastBudget { markOver(s.id) }
        let fastRanked = ranked(fastHits, source: s, query: q.text)
        let fastRows = fastRanked.prefix(limit).map { row($0.hit, source: s, query: q.text, score: $0.score) }
        let gen = lock.withLock { generation }
        guard s.hasSlow else {
            if fastRows.isEmpty { markZero(s, gen: gen); return nil }
            return .rows(Array(fastRows))
        }
        // 异步部分：先占一行位置（分数低，除非学习说这个词你上次选的就是这个来源）
        let affinity = learner.affinity(query: q.text, sourceID: s.id)
        let score = affinity > 0 ? 80 + affinity : Self.placeholderBase
        let placeholder = ProviderRow(title: s.placeholderTitle(q), detail: L("正在找…"), symbol: s.symbol, score: score)
        let fastKeys = Set(fastHits.map(\.key))
        return .mixed(fast: Array(fastRows), placeholder: placeholder, timeout: Self.hardLimit + 1) { [weak self] in
            await self?.runSlow(s, q, limit: limit, skipping: fastKeys, hadFast: !fastRows.isEmpty, gen: gen)
        }
    }

    /// 汇总行的分数：低于所有本地来源和前三条兜底（0.9 < 1），所以不抢第一行；它只在列表里排在本地来源之后、兜底之前
    static let summaryScore = 0.9
    /// 汇总行里的数最多写到这么多（来源只交出前一批命中，超过就写「100+」）
    static let summaryCap = 100

    /// 这条命中的名字和输入完全相同（忽略扩展名与大小写）
    static func isSameName(_ h: SearchHit, _ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !t.isEmpty else { return false }
        return h.title.lowercased() == t || (h.title as NSString).deletingPathExtension.lowercased() == t
    }

    /// 普通搜索里有范围按钮的来源：同名的那一个直接显示；其余只出一行「文件里有 N 个「xx」　⇥ 只搜文件」，回车 / Tab 进入范围
    func runSummary(_ s: SearchSource, _ q: SearchQuery, button b: SearchScopeEntry, gen: Int) async -> [ProviderRow]? {
        let got: [SearchHit]? = await SearchRace.run({ await s.slow(q, budget: Self.slowBudget) }, timeout: { [sleeper] in await sleeper(Self.hardLimit) })
        if Task.isCancelled { return nil }
        guard let got else { return [.noResult] }
        let all = ranked(got, source: s, query: q.text)
        if all.isEmpty { markZero(s, gen: gen); return [.noResult] }
        if let same = all.first(where: { Self.isSameName($0.hit, q.text) }) {
            return [row(same.hit, source: s, query: q.text, score: same.score)]
        }
        let count = all.count > Self.summaryCap ? "\(Self.summaryCap)+" : "\(all.count)"
        let p = s.prefixes.first ?? ""
        return [ProviderRow(title: L("%1$@里有 %2$@ 个「%3$@」", b.name, count, q.text), detail: L("⇥ 只搜%@", b.name), symbol: s.symbol, score: Self.summaryScore,
                            commandID: SearchScopeCommand.id, payload: p + " " + q.text)]
    }

    /// 异步部分：和 500 ms 的硬限赛跑；没取消、没超时才算结果
    func runSlow(_ s: SearchSource, _ q: SearchQuery, limit: Int, skipping fastKeys: Set<String>, hadFast: Bool, gen: Int) async -> [ProviderRow]? {
        let got: [SearchHit]? = await SearchRace.run({ await s.slow(q, budget: Self.slowBudget) }, timeout: { [sleeper] in await sleeper(Self.hardLimit) })
        if Task.isCancelled { return nil }
        guard let got else { return [.noResult] }                  // 超时：占位行消失，不算「零结果」
        let all = ranked(got.filter { !fastKeys.contains($0.key) }, source: s, query: q.text)
        if all.isEmpty {
            if hadFast { return [.noResult] }
            markZero(s, gen: gen)
            return q.scoped ? [ProviderRow(title: s.emptyNotice(q), detail: "", symbol: "magnifyingglass", score: 90)] : [.noResult]
        }
        var rows = all.prefix(limit).map { row($0.hit, source: s, query: q.text, score: $0.score) }
        if !q.scoped, all.count > limit, let p = s.prefixes.first {
            rows.append(ProviderRow(title: L("还有 %lld 个，→ 查看全部", all.count - limit), detail: "", symbol: "ellipsis", score: 1,
                                    commandID: SearchScopeCommand.id, payload: p + " " + q.text))
        }
        return rows
    }
}

/// 「还有 N 个，→ 查看全部」那一行：回车 / → 把输入换成「前缀 + 空格 + 原来的字」，进入范围看全部。由面板自己处理，不走命令表
public enum SearchScopeCommand {
    public static let id = "search.scope"
}

/// 干活和限时赛跑：谁先到算谁（限时先到返回 nil，并取消干活的）；外层被取消时两边一起取消。干活的不配合取消也不会拖住调用方
enum SearchRace {
    static func run<T: Sendable>(_ work: @escaping @Sendable () async -> T, timeout: @escaping @Sendable () async -> Void) async -> T? {
        let box = Box<T>()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<T?, Never>) in
                box.set(c)
                let w = Task { box.finish(await work()) }
                let t = Task { await timeout(); box.finish(nil) }
                box.setTasks(w, t)
            }
        } onCancel: { box.finish(nil) }
    }

    private final class Box<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var cont: CheckedContinuation<T?, Never>?
        private var done = false
        private var work: Task<Void, Never>?, timer: Task<Void, Never>?
        func set(_ c: CheckedContinuation<T?, Never>) {
            lock.lock()
            if done { lock.unlock(); c.resume(returning: nil); return }
            cont = c; lock.unlock()
        }
        func setTasks(_ w: Task<Void, Never>, _ t: Task<Void, Never>) {
            lock.lock(); work = w; timer = t; let d = done; lock.unlock()
            if d { w.cancel(); t.cancel() }
        }
        func finish(_ v: T?) {
            lock.lock()
            if done { lock.unlock(); return }
            done = true
            let c = cont; cont = nil; let w = work, t = timer
            lock.unlock()
            w?.cancel(); t?.cancel()
            c?.resume(returning: v)
        }
    }
}
