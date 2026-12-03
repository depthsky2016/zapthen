import Foundation
import Combine

// 0.20.0：「小工具」窗口的状态。左栏顺序 / 隐藏 / 上次用的工具和输入存本机（UserDefaults，独立 key）；
// 和日期时间有关的字段（今天、现在）不存，免得第二天打开还是昨天。

public struct ToolsPrefsStore {
    public static let orderKey = "toolsOrder", hiddenKey = "toolsHidden", selectedKey = "toolsSelected", valuesKey = "toolsValues"
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func order() -> [ToolID] {
        let saved = (defaults.stringArray(forKey: Self.orderKey) ?? []).compactMap(ToolID.init(rawValue:))
        var out: [ToolID] = []
        for t in saved where !out.contains(t) { out.append(t) }
        for t in ToolID.defaultOrder where !out.contains(t) { out.append(t) }       // 新增的工具补在末尾
        return out
    }
    public func hidden() -> Set<ToolID> { Set((defaults.stringArray(forKey: Self.hiddenKey) ?? []).compactMap(ToolID.init(rawValue:))) }
    public func selected() -> ToolID? { defaults.string(forKey: Self.selectedKey).flatMap(ToolID.init(rawValue:)) }
    public func values() -> [ToolID: [String: String]] {
        guard let d = defaults.data(forKey: Self.valuesKey), let raw = (try? JSONSerialization.jsonObject(with: d)) as? [String: [String: String]] else { return [:] }
        var out: [ToolID: [String: String]] = [:]
        for (k, v) in raw { if let t = ToolID(rawValue: k) { out[t] = v } }
        return out
    }
    public func save(order: [ToolID], hidden: Set<ToolID>, selected: ToolID, values: [ToolID: [String: String]]) {
        defaults.set(order.map(\.rawValue), forKey: Self.orderKey)
        defaults.set(hidden.map(\.rawValue).sorted(), forKey: Self.hiddenKey)
        defaults.set(selected.rawValue, forKey: Self.selectedKey)
        let raw = Dictionary(uniqueKeysWithValues: values.map { ($0.key.rawValue, $0.value) })
        if let d = try? JSONSerialization.data(withJSONObject: raw) { defaults.set(d, forKey: Self.valuesKey) }
    }
}

extension ToolEngine {
    /// 和「现在 / 今天」有关的字段：不存、每次打开重新取默认
    static let volatileFields: [ToolID: Set<String>] = [
        .date: ["from", "to", "on"], .timezone: ["date", "time"], .holiday: ["date", "year"], .timestamp: ["input"],
        // 0.23.0：随机的 seed 每次打开重新来；字数统计的文字不存（可能很长，也可能是私人内容）
        .random: ["seed"], .wordcount: ["text"], .dev: ["text", "seed"],
    ]
}

@MainActor
public final class ToolsWindowModel: ObservableObject {
    @Published public private(set) var selected: ToolID
    /// 0.53.0：左栏「趣味」组里选中的在线工具包（nil = 选的是上面的工具）
    @Published public private(set) var selectedPack: String?
    @Published public private(set) var order: [ToolID]
    @Published public private(set) var values: [ToolID: [String: String]]
    @Published public private(set) var output: ToolOutput?
    @Published public var showTable = false
    @Published public private(set) var copied = false
    /// 0.22.0 H4：算不出结果时，每个出错字段的原因（窗口在字段下标红写这句话）
    @Published public private(set) var issues: [String: String] = [:]
    /// 0.22.0 H6：左栏过滤（⌘F）
    @Published public var filter = ""
    /// 0.28.0：分类页签（nil = 全部），和设置「小工具」页同一份分类
    @Published public var category: ToolCategory?
    /// ⌘F 一次就加一，视图据此把光标放进过滤框
    @Published public private(set) var focusFilterTick = 0
    public let calc: CalcPadModel
    /// 已加载的小工具（设置 →「小工具」页里挑）：窗口只列它们和「自由计算」
    public let plugins: ToolPluginsModel
    private var pluginsSub: AnyCancellable?
    private let store: ToolsPrefsStore
    /// 0.23.0 A3：历史与常用
    public let history: ToolHistoryStore
    /// 历史 / 常用变了：视图据此刷新菜单
    @Published public private(set) var historyTick = 0
    private let context: () -> ToolContext
    private var used = Set<ToolID>()
    private var copyToken = 0
    /// 把结果写进剪贴板（App 层）
    public var onCopy: ((String) -> Void)?
    /// 用了某个工具（每次打开窗口每个工具最多一次）：遥测
    public var onUse: ((ToolID, TelemetryEvent.ToolMode) -> Void)?
    /// 窗口里「添加小工具…」：打开设置 →「小工具」页（App 层接）
    public var onAddTools: (() -> Void)?
    /// 0.22.0 H6：⌘回车——把答案贴回打开窗口之前的前台 App 并关窗（App 层接）
    public var onPasteBack: ((String) -> Void)?
    public var onClose: (() -> Void)?
    /// 0.28.0：用了窗口里的分类页签（遥测，App 层接）
    public var onFilterUsed: ((TelemetryEvent.ToolFilterVia) -> Void)?
    /// 0.24.0：开发者工具里的「二维码」——打开二维码窗口（复制图片 / 存到下载）
    public var onQR: ((String) -> Void)?
    /// 0.23.0 A3：用了历史 / 常用里的一条；存了常用（遥测，App 层接）
    public var onHistoryUsed: (() -> Void)?
    public var onFavoriteSaved: ((ToolID) -> Void)?

    public init(store: ToolsPrefsStore = ToolsPrefsStore(), calc: CalcPadModel, plugins: ToolPluginsModel = .shared, history: ToolHistoryStore = ToolHistoryStore(), context: @escaping () -> ToolContext) {
        self.store = store; self.calc = calc; self.context = context; self.plugins = plugins; self.history = history
        let order = store.order()
        var sel = store.selected() ?? .calc
        if sel != .calc, !plugins.enabledTools.contains(sel) { sel = .calc }
        self.order = order; self.selected = sel
        var vals: [ToolID: [String: String]] = [:]
        for (t, v) in store.values() { vals[t] = v.filter { !(ToolEngine.volatileFields[t]?.contains($0.key) ?? false) } }
        self.values = vals
        recompute()
        pluginsSub = plugins.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.pluginsChanged() } }
        }
    }

    /// 窗口里列出的工具：已加载的日常工具（按用户排的顺序）+ 自由计算（核心，常驻、永远最后）
    public var visibleOrder: [ToolID] { order.filter { $0 != .calc && plugins.enabledTools.contains($0) } + [.calc] }
    public var hasLoadedTools: Bool { visibleOrder.count > 1 }

    /// 搜索框 + 分类页签合成的筛选（和设置「小工具」页用同一个 `ToolFilter`：名字、别名、示例句、拼音首字母都认）
    public var toolFilter: ToolFilter { ToolFilter(query: filter, category: category) }

    /// 过滤后的左栏；没有任何筛选 = 全部
    public var filteredOrder: [ToolID] { toolFilter.apply(visibleOrder) }

    /// 窗口里真的有工具的分类（窗口只列已加载的工具，没有的分类不出页签）
    public var availableCategories: [ToolCategory] {
        let have = Set(visibleOrder.map(\.category))
        return ToolCategory.allCases.filter(have.contains)
    }
    /// 页签上的数字（套上搜索，不按分类过滤）
    public var categoryCounts: ToolCategoryCounts { toolFilter.counts(visibleOrder) }
    /// 窗口里只有一类工具时不出页签
    public var showsCategoryTabs: Bool { availableCategories.count > 1 }

    private func pluginsChanged() {
        if selected != .calc, !plugins.enabledTools.contains(selected) { select(.calc) }
        objectWillChange.send()
    }

    public var current: [String: String] {
        ToolEngine.normalized(selected, values: values[selected] ?? [:], ctx: context())
    }
    public var visibleFields: [ToolField] {
        let v = current
        return ToolEngine.fields(selected, values: v, ctx: context()).filter { ToolEngine.isVisible($0, values: v) }
    }
    public func value(_ id: String) -> String { current[id] ?? "" }

    public func set(_ id: String, _ v: String) {
        var cur = current
        cur[id] = v
        values[selected] = ToolEngine.normalized(selected, values: cur, ctx: context())
        markUsed(.form)
        recompute()
        persist()
    }

    /// 0.53.0：选中一个在线工具包（窗口右栏换成它的页面）
    public func selectPack(_ id: String) { selectedPack = id }

    public func select(_ t: ToolID) {
        if selectedPack != nil { selectedPack = nil; if t == selected { return } }
        guard t != selected, t == .calc || plugins.enabledTools.contains(t) else { return }
        selected = t
        showTable = false
        copied = false
        recompute()
        persist()
    }

    /// 面板里「展开」或「打开 X」进来：选中那个工具，用传来的值预填；自由计算可带一行算式
    public func open(_ t: ToolID, values v: [String: String]? = nil, seed: String? = nil) {
        selectedPack = nil
        used = []
        if let v { values[t] = ToolEngine.normalized(t, values: v, ctx: context()) }
        if t == .calc, let seed = seed?.trimmingCharacters(in: .whitespacesAndNewlines), !seed.isEmpty {
            calc.text = (calc.text.isEmpty || calc.text.hasSuffix("\n") ? calc.text : calc.text + "\n") + seed
        }
        if v != nil { used.insert(t); onUse?(t, .nl) }
        select(t)
        if v != nil { recompute(); persist() }
    }

    /// 从总入口打开：每次打开清零「本次用过」
    public func reopen() { used = []; recompute() }

    public func move(from: IndexSet, to: Int) {
        var vis = visibleOrder.filter { $0 != .calc }
        let idx = IndexSet(from.filter { $0 < vis.count })
        vis.move(fromOffsets: idx, toOffset: min(to, vis.count))
        order = vis + order.filter { !vis.contains($0) }
        persist()
    }

    /// 复制结果：默认纯数字（和面板回车一致），也可以带单位 / 带算式 / 整张表（TSV）
    public func copyAnswer(_ variant: ToolCopyVariant = .plain) {
        guard let o = output else { return }
        let a: String
        switch variant { case .plain: a = o.copyPlain; case .withUnit: a = o.copyWithUnit; case .equation: a = o.copyEquation }
        onCopy?(a)
        recordHistory()
        markUsed(.form)
        copied = true
        copyToken += 1
        let tk = copyToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.copyToken == tk else { return }
            self.copied = false
        }
    }

    /// 「再来一次」：换一个新的 seed（随机工具）
    public func reroll() {
        set("seed", String(UInt64.random(in: 1...999_999_999)))
    }

    public var hasTable: Bool { output?.table != nil }

    // MARK: 历史与常用（A3）

    /// 记下当前这次结果（复制 / 贴回时调用；算不出结果不记）
    public func recordHistory() {
        guard output != nil, selected != .calc else { return }
        history.record(selected, values: current)
        historyTick += 1
    }

    /// 这个工具最近算过的（最新在前，最多 10 条，按当前规则重算答案）
    public var recentShortcuts: [ToolShortcut] {
        _ = historyTick
        let ctx = context()
        return history.recent(selected, limit: 10).compactMap { ToolHistoryStore.shortcut($0, ctx: ctx, favorite: false) }
    }

    /// 全部常用（只列已加载的工具）
    public var favoriteShortcuts: [ToolShortcut] {
        _ = historyTick
        return history.favoriteShortcuts(ctx: context(), limit: ToolHistoryStore.favoriteLimit)
    }

    public var historyEnabled: Bool { history.isEnabled }

    public var isFavorite: Bool { selected != .calc && history.isFavorite(selected, values: current) }

    /// 默认名字：工具名 + 摘要开头
    public var defaultFavoriteName: String {
        guard let o = output else { return selected.title }
        return ToolHistoryStore.defaultName(selected, o)
    }

    /// 存成常用（已经是常用就取消）。返回 false = 存满了或现在算不出结果
    @discardableResult
    public func toggleFavorite(name: String? = nil) -> Bool {
        guard selected != .calc, output != nil else { return false }
        if isFavorite { history.removeFavorite(selected, values: current); historyTick += 1; return true }
        let ok = history.addFavorite(selected, values: current, name: name ?? defaultFavoriteName)
        if ok { onFavoriteSaved?(selected) }
        historyTick += 1
        return ok
    }

    /// 把某条历史 / 常用的参数填回去（常用可能是别的工具：先切过去）
    public func apply(_ sc: ToolShortcut) {
        used = []
        values[sc.tool] = ToolEngine.normalized(sc.tool, values: sc.values, ctx: context())
        if sc.tool != selected { select(sc.tool) }
        recompute(); persist()
        onHistoryUsed?()
    }

    public func removeFavorite(_ sc: ToolShortcut) {
        history.removeFavorite(sc.tool, values: sc.values)
        historyTick += 1
    }

    public func clearHistory() {
        history.clearHistory()
        historyTick += 1
    }

    /// 逐月明细整表复制成 TSV，直接贴进表格软件
    public func copyTable() {
        guard let t = output?.table else { return }
        onCopy?(t.tsv)
        recordHistory()
        markUsed(.form)
        copied = true
        copyToken += 1
        let tk = copyToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.copyToken == tk else { return }
            self.copied = false
        }
    }

    // MARK: H6 键盘

    /// 执行一个窗口键盘动作；返回 true = 已处理
    @discardableResult
    public func perform(_ key: ToolsWindowKey) -> Bool {
        switch key {
        case .copy: guard output != nil else { return false }; copyAnswer(); return true
        case .pasteBack:
            guard let o = output else { return false }
            recordHistory()
            markUsed(.form)
            onPasteBack?(o.copyPlain)
            return true
        case .close:
            if !filter.isEmpty { filter = ""; return true }
            onClose?(); return true
        case .select(let i):
            let list = filteredOrder
            guard list.indices.contains(i) else { return false }
            select(list[i]); return true
        case .focusFilter: focusFilterTick += 1; return true
        }
    }

    private func markUsed(_ mode: TelemetryEvent.ToolMode) {
        guard !used.contains(selected) else { return }
        used.insert(selected)
        onUse?(selected, mode)
    }

    private func recompute() {
        output = selected == .calc ? nil : ToolEngine.compute(selected, values: values[selected] ?? [:], ctx: context())
        issues = (selected == .calc || output != nil) ? [:] : ToolEngine.issues(selected, values: values[selected] ?? [:], ctx: context())
    }

    private func persist() {
        var persisted: [ToolID: [String: String]] = [:]
        for (t, v) in values { persisted[t] = v.filter { !(ToolEngine.volatileFields[t]?.contains($0.key) ?? false) } }
        store.save(order: order, hidden: [], selected: selected, values: persisted)
    }
}

// MARK: - 窗口键盘流（0.22.0 H6）

public enum ToolsWindowKey: Equatable, Sendable {
    /// ⌘C（焦点不在带选区的文本里）：复制答案
    case copy
    /// ⌘回车：贴回打开窗口前的前台 App 并关窗
    case pasteBack
    /// Esc：先清过滤，再关窗
    case close
    /// ⌘1～9：切换左栏第 n 项（从 0 起）
    case select(Int)
    /// ⌘F：过滤左栏
    case focusFilter
}

public enum ToolsWindowKeys {
    /// 窗口收到的按键 → 动作。输入法组字中一律不处理；文本里有选区时 ⌘C 还给系统（复制选中的字）
    public static func action(keyCode: UInt16, characters: String?, command: Bool, option: Bool, control: Bool, shift: Bool,
                              textSelection: Bool, composing: Bool) -> ToolsWindowKey? {
        if composing { return nil }
        if keyCode == 53 { return command || option || control ? nil : .close }
        guard command, !option, !control else { return nil }
        switch keyCode {
        case 8: return shift || textSelection ? nil : .copy
        case 36, 76: return shift ? nil : .pasteBack
        case 3: return shift ? nil : .focusFilter
        default:
            if !shift, let c = characters, c.count == 1, let n = Int(c), (1...9).contains(n) { return .select(n - 1) }
            return nil
        }
    }
}
