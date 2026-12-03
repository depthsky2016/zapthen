import SwiftUI
import AppKit

// 0.42.0（卡 42）「每日一点」之三：在底座上注册的全部东西。这个目录里没有 `Timer`、`URLSession`、`NSPanel(`（foundation_guard 规则 13 机检）。
//   读数      ReadoutCenter：`daily`（当前这一条）；搜索框占位符取它的 `placeholderText`
//   口令      PanelProviderRegistry：「单词」「诗词」「每日一点」→ 一张整卡（结果行 + → 展开：我会了 / 换一条 / 复制 / 收藏进笔记）
//   命令      CommandTable：daily.known / daily.next / daily.copy / daily.save（可绑键；面板展开里的动作走同一份逻辑）
//   列表容器  UserListStore：`daily.json`（我会了、轮换袋、当前这一条），只存本机
//   插件钩子  PluginHooks：卸载时放掉内容槽
// 内容槽是「被动」的：只在用户自己呼出面板的那一刻换条，不弹窗、不加红点、不出声、不联网、不开定时器。
// 插件没加载时：占位符不变，内容包、轮换引擎、存储一个都不构造（`DailyInstances.count` 单测断言）。

@MainActor
public final class DailySettings: ObservableObject {
    public static let shared = DailySettings()
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private static let key = "daily.sources"

    /// 勾选的内容源；没动过 = 默认只勾「每日一词」
    public var enabledSources: Set<DailySourceID> {
        guard let raw = defaults.stringArray(forKey: Self.key) else { return DailySourceID.defaults }
        return Set(raw.compactMap(DailySourceID.init(rawValue:)))
    }
    public func isOn(_ s: DailySourceID) -> Bool { enabledSources.contains(s) }
    public func setOn(_ s: DailySourceID, _ on: Bool) {
        var cur = enabledSources
        if on { cur.insert(s) } else { cur.remove(s) }
        // view-guard-ok: 设置项写入由设置页的 Binding set 调用，不在视图 body 里
        defaults.set(cur.map(\.rawValue).sorted(), forKey: Self.key)
        objectWillChange.send()
    }
    func bump() { objectWillChange.send() }

    /// 按天去重的遥测：这个源今天是不是已经记过
    func shownToday(_ s: DailySourceID, day: String) -> Bool { defaults.string(forKey: "daily.shownDay." + s.rawValue) == day }
    func markShown(_ s: DailySourceID, day: String) { defaults.set(day, forKey: "daily.shownDay." + s.rawValue) }
}

/// 类 RNG 盒子：引擎和模块共用同一个随机源（生产用系统随机，单测换成固定种子）
final class DailyRNG: RandomNumberGenerator, @unchecked Sendable {
    private var base: any RandomNumberGenerator
    init(_ base: any RandomNumberGenerator = SystemRandomNumberGenerator()) { self.base = base }
    func next() -> UInt64 { base.next() }
}

/// 内容槽的引擎：持有内容包、状态和存储。只在插件加载后才构造
@MainActor
final class DailyEngine {
    let packs: [DailySourceID: DailyPack]
    let store: DailyStore
    var state: DailyState

    init(packs: [DailySourceID: DailyPack], store: DailyStore) {
        self.packs = packs; self.store = store; self.state = store.load()
        DailyInstances.bump()
    }

    func pools(sources: Set<DailySourceID>, language: String) -> [DailySourceID: [String]] {
        var out: [DailySourceID: [String]] = [:]
        for s in sources { if let p = packs[s], p.supports(language: language) { out[s] = p.entries.map(\.id) } }
        return out
    }

    func entry(_ id: String) -> DailyEntry? { for p in packs.values { if let e = p.entry(id) { return e } }; return nil }
    func save() { store.save(state) }
}

@MainActor
public final class DailyModule {
    public static let shared = DailyModule()

    public let settings: DailySettings
    let commands: CommandTable
    let registry: PanelProviderRegistry
    let readouts: ReadoutCenter
    let hooks: PluginHooks
    let plugins: () -> Set<ToolPlugin>
    let loadPack: (DailySourceID) -> DailyPack?
    let storeDirectory: URL?
    let rng: DailyRNG
    private(set) var engine: DailyEngine?

    /// App 层接：弹一句话、复制、收进笔记（返回成败）、设置里打开
    public var message: (String) -> Void = { _ in }
    public var copyText: (String) -> Void = { _ in }
    public var saveNote: (String) -> Bool = { _ in false }
    public var track: (TelemetryEvent) -> Void = { Telemetry.shared.track($0) }
    public var now: () -> Date = { Date() }
    public var language: () -> String = { Localizer.effectiveLanguage }
    public var calendar: Calendar = .current

    public init(settings: DailySettings = .shared, commands: CommandTable = .shared, registry: PanelProviderRegistry = .shared, readouts: ReadoutCenter = .shared,
                hooks: PluginHooks = .shared, plugins: @escaping () -> Set<ToolPlugin> = { ToolPluginStore().enabled },
                loadPack: @escaping (DailySourceID) -> DailyPack? = { DailyPack.bundled($0) }, storeDirectory: URL? = nil, rng: any RandomNumberGenerator = SystemRandomNumberGenerator()) {
        self.settings = settings; self.commands = commands; self.registry = registry; self.readouts = readouts; self.hooks = hooks
        self.plugins = plugins; self.loadPack = loadPack; self.storeDirectory = storeDirectory; self.rng = DailyRNG(rng)
    }

    public var isLoaded: Bool { plugins().contains(.spark) }

    // MARK: 装配（启动时调一次；这里不构造内容槽的任何对象）

    public func install() {
        registerCommands()
        registerProviders()
        readouts.register(ReadoutProvider(id: "daily", plugin: .spark) { [weak self] t in
            MainActor.assumeIsolated { self?.currentReadout(now: t).map { [$0] } ?? [] }
        })
        hooks.register(PluginHook(plugin: .spark, onUnload: { [weak self] in self?.engine = nil }))
    }

    /// 加载了才造引擎（读内容包、读存储）
    func ensureEngine() -> DailyEngine? {
        guard isLoaded else { return nil }
        if let e = engine { return e }
        var packs: [DailySourceID: DailyPack] = [:]
        for s in DailySourceID.allCases { if let p = loadPack(s) { packs[s] = p } }
        guard !packs.isEmpty else { return nil }
        let e = DailyEngine(packs: packs, store: DailyStore(directory: storeDirectory))
        engine = e
        return e
    }

    /// 此刻界面语言下有没有任何内容可出（设置页用它给一句说明）
    public var hasContentForLanguage: Bool {
        guard let e = ensureEngine() else { return false }
        return !e.pools(sources: Set(DailySourceID.allCases), language: language()).isEmpty
    }

    // MARK: 内容槽：面板呼出

    /// 面板呼出一次（App 在 presentEntry 里调）：按轮换规则换条或保持，返回搜索框占位符；插件没加载 / 没有内容 → nil（占位符不变）
    public func placeholder(now t: Date) -> String? {
        guard let e = ensureEngine() else { return nil }
        let pools = e.pools(sources: settings.enabledSources, language: language())
        var r = rng
        guard let cur = DailyRotation.advance(&e.state, pools: pools, now: t, using: &r) else { e.save(); return nil }
        e.save()
        guard let entry = e.entry(cur.id) else { return nil }
        noteShown(entry.source, at: t)
        return DailyFit.placeholder(readout(for: entry, now: t).placeholderText)
    }

    func readout(for entry: DailyEntry, now t: Date) -> Readout {
        Readout(id: "daily", title: entry.source.title, value: entry.cardDetail.isEmpty ? entry.primary : entry.primary + " · " + entry.cardDetail, updatedAt: t,
                source: .spark, placeholder: entry.placeholderLine)
    }

    /// 当前这一条的读数（不换条）
    func currentReadout(now t: Date) -> Readout? {
        guard let e = ensureEngine(), let c = e.state.current, let entry = e.entry(c.id) else { return nil }
        return readout(for: entry, now: t)
    }

    /// 遥测：每个源每天只记一次
    func noteShown(_ s: DailySourceID, at t: Date) {
        let c = calendar
        let day = String(format: "%04d-%02d-%02d", c.component(.year, from: t), c.component(.month, from: t), c.component(.day, from: t))
        guard !settings.shownToday(s, day: day) else { return }
        settings.markShown(s, day: day)
        track(.dailyShown(source: s.rawValue))
    }

    // MARK: 整张卡

    func cardRow(_ entry: DailyEntry, scope: String) -> ProviderRow {
        var row = ProviderRow(title: entry.cardTitle, detail: entry.cardDetail, symbol: entry.source.symbol, score: 970, commandID: "daily.copy", payload: entry.id,
                              copyPlain: entry.copyText, extraLines: entry.bodyLines)
        row.trailing = ProviderTrailing(value: "", badges: [entry.source.title])
        row.actions = [
            ProviderAction(title: L("我会了"), symbol: "checkmark.circle", payload: "known|\(scope)|\(entry.id)"),
            ProviderAction(title: L("换一条"), symbol: "arrow.triangle.2.circlepath", payload: "next|\(scope)|\(entry.id)"),
            ProviderAction(title: L("复制"), symbol: "doc.on.doc", commandID: "daily.copy", payload: entry.id),
            ProviderAction(title: L("收藏进笔记"), symbol: "note.text", commandID: "daily.save", payload: entry.id),
        ]
        return row
    }

    /// 口令给出的卡：scope = words / poems / any。单词、诗词口令显示该类最近的一条（当前是它就是当前，否则取这一类上次出的，再没有就抽一条）
    func cardEntry(scope: String) -> DailyEntry? {
        guard let e = ensureEngine() else { return nil }
        let t = now()
        let pools = e.pools(sources: Set(DailySourceID.allCases), language: language())
        var r = rng
        if let s = DailySourceID(rawValue: scope) {
            guard pools[s] != nil else { return nil }
            if let c = e.state.current, c.source == s, let en = e.entry(c.id), !e.state.known.contains(c.id) { return en }
            if let l = e.state.lastBySource[s], !e.state.known.contains(l), let en = e.entry(l) { return en }
            let id = DailyRotation.draw(source: s, replacing: nil, &e.state, ids: pools[s]!, now: t, using: &r)
            e.save()
            return id.flatMap { e.entry($0) }
        }
        let active = e.pools(sources: settings.enabledSources, language: language())
        if let c = e.state.current, let en = e.entry(c.id), !e.state.known.contains(c.id) { return en }
        guard let cur = DailyRotation.advance(&e.state, pools: active, now: t, using: &r) else { e.save(); return nil }
        e.save()
        return e.entry(cur.id)
    }

    func registerProviders() {
        func provider(_ id: String, _ scope: String, _ words: [String]) {
            registry.register(PanelProvider(id: id, plugin: .spark, match: .keyword(words)) { [weak self] _, _ in
                MainActor.assumeIsolated {
                    guard let self, let entry = self.cardEntry(scope: scope) else { return nil }
                    return .rows([self.cardRow(entry, scope: scope)])
                }
            })
        }
        provider("daily.words", "words", ["单词", "單詞", "單字", "每日一词", "每日一詞", "今日单词", "每日单词", "word", "word of the day", "vocab"])
        provider("daily.poems", "poems", ["诗词", "詩詞", "古诗", "古詩", "每日诗词", "诗", "詩", "poem", "poetry"])
        provider("daily.any", "any", ["每日一点", "每日一點", "每日一句", "daily"])
    }

    // MARK: 动作

    /// 展开块里没有命令 id 的本地动作（我会了 / 换一条）：原地把这一行换成新的卡。返回 nil = 不是我的动作
    public func localAction(_ payload: String) -> ProviderRow? {
        let p = payload.components(separatedBy: "|")
        guard p.count == 3, p[0] == "known" || p[0] == "next", let e = ensureEngine() else { return nil }
        let (action, scope, id) = (p[0], p[1], p[2])
        if action == "known" { DailyRotation.markKnown(id, &e.state) }
        track(.dailyAction(action: action))
        let new = replacement(e, scope: scope, replacing: id)
        e.save()
        guard let new else { return ProviderRow(title: L("这一类的内容都标了「我会了」"), detail: L("设置里可以清空"), symbol: "checkmark.circle", score: 970) }
        noteShown(new.source, at: now())
        return cardRow(new, scope: scope)
    }

    private func replacement(_ e: DailyEngine, scope: String, replacing id: String) -> DailyEntry? {
        let t = now()
        var r = rng
        if let s = DailySourceID(rawValue: scope) {
            let pools = e.pools(sources: [s], language: language())
            guard let ids = pools[s] else { return nil }
            return DailyRotation.draw(source: s, replacing: id, &e.state, ids: ids, now: t, using: &r).flatMap { e.entry($0) }
        }
        let pools = e.pools(sources: settings.enabledSources, language: language())
        return DailyRotation.advance(&e.state, pools: pools, now: t, force: true, using: &r).flatMap { e.entry($0.id) }
    }

    func registerCommands() {
        // 0.42.0 收口：「我会了」「换一条」不带参数、可以固定到常驻快捷方式；「复制」「收藏进笔记」必须带着那一条的编号，只在展开的结果行里用
        func reg(_ id: String, _ title: @escaping () -> String, _ symbol: String, canBind: Bool, run: @escaping @MainActor (CommandCall) -> Void) {
            commands.register(CommandSpec(id: id, title: title, symbol: symbol, plugin: .spark, canPin: canBind, canBind: canBind, group: { L("每日一点") }, run: run))
        }
        reg("daily.known", { L("我会了") }, "checkmark.circle", canBind: true) { [weak self] c in self?.runKnownOrNext("known", payload: c.payload) }
        reg("daily.next", { L("换一条") }, "arrow.triangle.2.circlepath", canBind: true) { [weak self] c in self?.runKnownOrNext("next", payload: c.payload) }
        reg("daily.copy", { L("复制") }, "doc.on.doc", canBind: false) { [weak self] c in
            guard let self, let en = self.entry(c.payload) else { return }
            self.copyText(en.copyText)
            self.track(.dailyAction(action: "copy"))
            self.message(L("已复制"))
        }
        reg("daily.save", { L("收藏进笔记") }, "note.text", canBind: false) { [weak self] c in
            guard let self, let en = self.entry(c.payload) else { return }
            let ok = self.saveNote(en.copyText)
            if ok { self.track(.dailyAction(action: "save")) }
            self.message(ok ? L("已记成笔记") : L("没记上，请再试一次"))
        }
    }

    private func entry(_ payload: String) -> DailyEntry? {
        guard let e = ensureEngine() else { return nil }
        if !payload.isEmpty { return e.entry(payload) }
        return e.state.current.flatMap { e.entry($0.id) }
    }

    /// 快捷键 / 命令表入口：对「当前这一条」（payload 为条目 id 时对那一条）标记或换条，结果用一句话告诉用户
    private func runKnownOrNext(_ action: String, payload: String) {
        guard let e = ensureEngine() else { return }
        let id = payload.isEmpty ? (e.state.current?.id ?? "") : payload
        if action == "known" { guard !id.isEmpty else { return }; DailyRotation.markKnown(id, &e.state) }
        track(.dailyAction(action: action))
        let new = replacement(e, scope: "any", replacing: id)
        e.save()
        if let new { noteShown(new.source, at: now()); message(DailyFit.placeholder(new.placeholderLine)) }
        else { message(L("这一类的内容都标了「我会了」")) }
    }

    // MARK: 设置页用

    public var knownCount: Int { ensureEngine()?.state.known.count ?? 0 }
    public func clearKnown() {
        guard let e = ensureEngine() else { return }
        e.state.known = []
        e.save()
        settings.bump()
    }
    public func entryCount(_ s: DailySourceID) -> Int { ensureEngine()?.packs[s]?.entries.count ?? 0 }
}
