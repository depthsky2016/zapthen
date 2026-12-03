import SwiftUI
import AppKit

// 0.53.0（卡 56）：「趣味与在线小工具」在底座上的全部注册。这个文件是唯一的接线处——不另造窗口、定时器、联网层：
//   身份   总插件 ToolPlugin.packs（默认加载），每个包自己的开关在 PackStore                      → ToolPluginStore / PackStore
//   口令   每个启用的包按 triggers 注册一个 PanelProvider（id pack.<id>）；停用 / 撤下时 unregister → PanelProviderRegistry
//   命令   pack.<id>.open / pack.<id>.share，能固定、能绑键、能进首页网格                          → CommandTable
//   浮层   实时卡                                                                              → OverlayHost（可交互小窗，按包 id 记位置）
//   周期   实时卡每 refresh 秒一次（卡不可见 / 锁屏 / 睡眠停）、取目录启动后 30 秒一次再每 6 小时   → TickScheduler
//   联网   取目录 / 下载包 / 包的 fetch 能力                                                     → DataSourceClient
//   读数   包有 readout 时登记读数提供者；菜单下拉读数节，可选菜单栏读数（默认不进）                  → ReadoutCenter / MenuSectionRegistry / BarCandidate
//   设置   设置 → 小工具 →「趣味与在线小工具」的设置块：包列表、每包设置、取目录状态                 → SettingsBlockRegistry

/// 菜单栏读数的候选里，加上有读数的包（PackModule 维护；BarCandidate.all 读它）
public enum PackBarCandidates {
    nonisolated(unsafe) private static var list: [(id: String, title: String)] = []
    private static let lock = NSLock()
    public static var all: [(id: String, title: String)] { lock.lock(); defer { lock.unlock() }; return list }
    static func set(_ l: [(id: String, title: String)]) { lock.lock(); list = l; lock.unlock() }
}

/// 命令标题要在任意线程取（命令表、网格、设置搜索）：包名放进一张带锁的表，PackModule 载入时更新
enum PackTitles {
    nonisolated(unsafe) private static var map: [String: PackText] = [:]
    private static let lock = NSLock()
    static func set(_ m: [String: PackText]) { lock.lock(); map = m; lock.unlock() }
    static func name(_ id: String) -> String { lock.lock(); defer { lock.unlock() }; return map[id]?.resolve(Localizer.effectiveLanguage) ?? id }
}

@MainActor
public final class PackModule: ObservableObject {
    public static let shared = PackModule()

    public struct Entry: Identifiable {
        public var id: String { loaded.manifest.id }
        public let loaded: LoadedPack
        public let runtime: PackRuntime
        /// 被熔断停用的原因（timeout / exception / load）；nil = 正常
        public var tripped: String?
        public var manifest: PackManifest { loaded.manifest }
    }

    // App 层接的
    public var message: (String) -> Void = { _ in }
    public var copyText: (String) -> Void = { _ in }
    public var copyImage: (Data) -> Void = { _ in }
    /// 存到桌面，返回文件地址
    public var saveImage: (Data, String) -> URL? = { _, _ in nil }
    /// 在「小工具」窗口里打开某个包
    public var openToolsWindow: (String) -> Void = { _ in }

    // 外部世界（单测注入）
    public var now: () -> Date = { Date() }
    public var language: () -> String = { Localizer.effectiveLanguage }
    public var holidays: () -> HolidayTable = { ToolsDataService.shared.holidays }
    public var rates: () -> RateTable = { ToolsDataService.shared.rates }
    public var workdayClock: () -> (offwork: Int?, lunch: (start: Int, end: Int)?) = {
        let s = ReminderCenter.shared.settings
        let off = s.rule(.offwork), lunch = s.rule(.lunch)
        return (off.enabled ? off.clockMinute : nil, lunch.enabled ? (lunch.clockMinute, lunch.clockMinute + 60) : nil)
    }
    /// 今天的会议（只开始 / 结束 / 人数）；日历权限没给过返回 nil，从不触发授权请求
    public var meetingsToday: (Calendar) -> [PackMeeting]? = { cal in
        CalendarAgendaService.shared.meetingsToday(calendar: cal)?.map { PackMeeting(start: $0.start, end: $0.end, attendees: max(1, $0.attendeeCount)) }
    }
    public var isLocked: () -> Bool = {
        let st = SystemSignalBus.shared.state
        return st.locked || st.asleep || st.screensaver
    }
    public var track: (TelemetryEvent) -> Void = { Telemetry.shared.track($0) }

    @Published public private(set) var entries: [Entry] = []
    @Published public private(set) var lastCheck: Date?
    @Published public private(set) var lastReport: PackRefreshReport?
    @Published public private(set) var checking = false
    /// 设置值、开关变了：视图据此刷新
    @Published public private(set) var revision = 0

    public let store: PackStore
    public private(set) var library: PackLibrary?
    private var catalog: PackCatalog?
    private let providers: PanelProviderRegistry
    private let commands: CommandTable
    private let readouts: ReadoutCenter
    private let menus: MenuSectionRegistry
    private let scheduler: TickScheduler
    private let overlay: OverlayHost
    private let hooks: PluginHooks
    private let pluginLoaded: () -> Bool
    private let defaults: UserDefaults

    private var registered: Set<String> = []
    private var liveModels: [String: PackLiveModel] = [:]
    private var formModels: [String: PackLiveModel] = [:]
    private var formVisible: Set<String> = []
    private var readoutCache: [String: PackReadoutValue] = [:]
    private var readoutAt: [String: Date] = [:]
    private var installed = false

    public init(store: PackStore = PackStore(), providers: PanelProviderRegistry = .shared, commands: CommandTable = .shared, readouts: ReadoutCenter = .shared,
                menus: MenuSectionRegistry = .shared, scheduler: TickScheduler = .shared, overlay: OverlayHost = .shared, hooks: PluginHooks = .shared,
                defaults: UserDefaults = .standard, pluginLoaded: @escaping () -> Bool = { ToolPluginStore().isEnabled(.packs) }) {
        self.store = store; self.providers = providers; self.commands = commands; self.readouts = readouts; self.menus = menus
        self.scheduler = scheduler; self.overlay = overlay; self.hooks = hooks; self.pluginLoaded = pluginLoaded; self.defaults = defaults
        self.lastCheck = defaults.object(forKey: "packs.lastCheck") as? Date
    }

    // MARK: 安装（要在 hooks.start() 之前）

    nonisolated public static func liveOverlayID(_ id: String) -> String { "pack.\(id).live" }
    nonisolated public static func commandID(_ id: String, _ cmd: String) -> String { "pack.\(id).\(cmd)" }

    public func install(library: PackLibrary, fetcher: PackFetching = DataSourcePackFetcher(), base: URL = PackCatalog.baseURL, keys: [String] = PackKeys.publicKeys) {
        guard !installed else { return }
        installed = true
        self.library = library
        self.catalog = PackCatalog(library: library, fetcher: fetcher, base: base, keys: keys)
        hooks.register(PluginHook(plugin: .packs, onStart: { [weak self] in self?.reload() }, onLoad: { [weak self] in self?.reload() },
                                  onUnload: { [weak self] in self?.closeAllLive() }))
        menus.register(MenuSection(id: "packs", slot: .readout, order: 20, plugin: .packs, maxLines: 2, lines: { [weak self] in self?.menuLines() ?? [] }))
        // 取目录：启动后 30 秒一次，之后每 6 小时；睡眠暂停，唤醒补一次
        scheduler.subscribe(TickSubscription(id: "packs.catalog.boot", plugins: [.packs], visibleInterval: 30, hiddenInterval: 30, run: { [weak self] _ in
            self?.scheduler.unsubscribe("packs.catalog.boot")
            self?.refreshCatalog()
        }))
        scheduler.subscribe(TickSubscription(id: "packs.catalog", plugins: [.packs], visibleInterval: 6 * 3600, hiddenInterval: 6 * 3600, catchUpOnWake: true,
                                             run: { [weak self] _ in self?.refreshCatalog() }))
    }

    // MARK: 取目录

    public func refreshCatalog() {
        guard !checking, catalog != nil else { return }
        Task { await self.performRefresh() }
    }

    static let retryBudget = 3
    private var retryLeft = PackModule.retryBudget

    private func scheduleCatalogRetry() {
        guard retryLeft > 0 else { return }
        retryLeft -= 1
        scheduler.subscribe(TickSubscription(id: "packs.catalog.retry", plugins: [.packs], visibleInterval: 60, hiddenInterval: 60, run: { [weak self] _ in
            self?.scheduler.unsubscribe("packs.catalog.retry")
            self?.refreshCatalog()
        }))
    }

    /// 取一次目录并重新登记（单测直接 await 它）
    public func performRefresh() async {
        guard !checking, let catalog else { return }
        checking = true
        let report = await catalog.refresh()
        finishCatalog(report)
    }

    func finishCatalog(_ report: PackRefreshReport) {
        checking = false
        lastReport = report
        if report.outcome != .offline {
            lastCheck = now()
            defaults.set(lastCheck, forKey: "packs.lastCheck")
        }
        Log.info("packs", "取目录 结果=\(report.outcome) 包数=\(report.count) 新装=\(report.changed.joined(separator: ",")) 撤下=\(report.revoked.joined(separator: ","))")
        // 断网 / 超时是常态（代理抖动、刚唤醒）：别干等 6 小时，1 分钟后再试，最多连试 3 次；通过校验或确实不通（验签失败）就恢复额度
        if report.outcome == .offline { scheduleCatalogRetry() } else { retryLeft = Self.retryBudget }
        track(.packCatalog(ok: report.ok, count: report.count))
        if let kind = report.errorKind {
            var id = "catalog"
            if case .badPackage(let p) = report.outcome { id = p }
            track(.packError(id: id, version: "0", kind: kind))
        }
        reload()
    }

    // MARK: 载入与登记

    /// 重新扫描包库，按结果登记 / 注销。幂等：版本没变的包沿用原来的运行时
    public func reload() {
        guard let library else { return }
        library.cleanStaging()
        let scan = library.scan()
        let wanted = Set(scan.packs.map(\.manifest.id))
        for id in registered.subtracting(wanted) { unregisterPack(id) }
        for id in Set(entries.map(\.id)).subtracting(wanted) { closeLive(id) }
        var next: [Entry] = []
        for p in scan.packs {
            if let old = entries.first(where: { $0.id == p.manifest.id && $0.loaded.manifest.version == p.manifest.version }) { next.append(old); continue }
            let rt = PackRuntime(manifest: p.manifest, source: p.source, kv: store.kv(p.manifest.id), fetch: PackFetchBridge.shared)
            rt.onTrip = { [weak self] r, kind in Task { @MainActor in self?.handleTrip(r.manifest.id, r.manifest.version, kind) } }
            if registered.contains(p.manifest.id) { unregisterPack(p.manifest.id) }
            next.append(Entry(loaded: p, runtime: rt, tripped: nil))
        }
        entries = next
        PackTitles.set(Dictionary(next.map { ($0.id, $0.manifest.title) }, uniquingKeysWith: { a, _ in a }))
        for e in entries { syncRegistration(e) }
        // 日志只记包 id、版本、来源与开关状态（不含任何设置值）：线上闭环的核对靠它
        let desc = entries.map { "\($0.id)@\($0.manifest.version)(\($0.loaded.origin == .seed ? "seed" : "online"),\(isOn($0.id) ? "on" : "off")\($0.tripped.map { ",tripped:" + $0 } ?? ""))" }.joined(separator: " ")
        Log.info("packs", "载入 \(entries.count) 个包：\(desc) 撤下：\(scan.revoked.sorted().joined(separator: ","))")
        PackBarCandidates.set(entries.filter { $0.manifest.hasReadout }.map { (id: "pack." + $0.id, title: $0.manifest.name(language())) })
        revision += 1
    }

    func entry(_ id: String) -> Entry? { entries.first { $0.id == id } }

    public func isOn(_ id: String) -> Bool {
        guard let e = entry(id) else { return false }
        return store.isOn(id, defaultOn: e.loaded.effectiveDefaultOn)
    }

    /// 此刻在面板 / 窗口 / 网格里算「出现」的包
    public var activeEntries: [Entry] { pluginLoaded() ? entries.filter { isOn($0.id) && $0.runtime.isEnabled } : [] }
    /// 小工具窗口左栏「趣味」组
    public var windowEntries: [Entry] { activeEntries.filter { $0.manifest.hasForm || $0.manifest.hasLive } }

    public func setOn(_ id: String, _ on: Bool) {
        store.setOn(id, on)
        if let e = entry(id) { syncRegistration(e) }
        if !on { closeLive(id) }
        revision += 1
    }

    public func setSetting(_ id: String, key: String, value: String) {
        store.setSetting(id, key: key, value: value)
        revision += 1
        refreshLive(id); refreshForm(id); refreshReadout(id)
    }

    /// 设置页「再试一次」：丢掉旧上下文重建
    public func retry(_ id: String) {
        guard let e = entry(id) else { return }
        e.runtime.reset()
        library?.clearBad(id: id)
        reload()
        if let i = entries.firstIndex(where: { $0.id == id }) { entries[i].tripped = nil }
        syncRegistration(entry(id)!)
        revision += 1
    }

    func handleTrip(_ id: String, _ version: String, _ kind: String) {
        guard let i = entries.firstIndex(where: { $0.id == id && $0.manifest.version == version }) else { return }
        entries[i].tripped = kind
        track(.packError(id: id, version: version, kind: kind))
        closeLive(id)
        if let e = entry(id) { syncRegistration(e) }
        // 新装的这一版不行：退回上一版（上一版 / 种子包还在磁盘上）
        if entries[i].loaded.origin == .installed, let lib = library {
            lib.markBad(id: id, version: version)
            if lib.scan().packs.contains(where: { $0.manifest.id == id }) { reload() } else { lib.clearBad(id: id) }
        }
        revision += 1
    }

    private func syncRegistration(_ e: Entry) {
        let active = isOn(e.id) && e.runtime.isEnabled
        if active { registerPack(e) } else { unregisterPack(e.id) }
    }

    private func unregisterPack(_ id: String) {
        providers.unregister("pack.\(id)")
        commands.unregister(Self.commandID(id, "open"))
        commands.unregister(Self.commandID(id, "share"))
        readouts.unregister("pack.\(id)")
        scheduler.unsubscribe("pack.\(id).readout")
        scheduler.unsubscribe("pack.\(id).live")
        scheduler.unsubscribe("pack.\(id).form")
        readoutCache[id] = nil
        registered.remove(id)
    }

    private func registerPack(_ e: Entry) {
        let id = e.id, m = e.manifest
        registered.insert(id)
        if m.hasLive || m.hasForm {
            commands.register(CommandSpec(id: Self.commandID(id, "open"), title: { PackTitles.name(id) },
                                          symbol: "sparkles", plugin: .packs, canPin: true, canBind: true, inMenu: false, group: { L("趣味与在线小工具") }) { [weak self] call in
                self?.open(id, via: Self.via(call.via))
            })
        }
        if m.hasLive && m.surfaces.contains("share") {
            commands.register(CommandSpec(id: Self.commandID(id, "share"), title: { L("%@ 分享图", PackTitles.name(id)) },
                                          symbol: "square.and.arrow.up", plugin: .packs, canPin: false, canBind: true, group: { L("趣味与在线小工具") }) { [weak self] _ in
                self?.share(id, save: false)
            })
        }
        if m.hasRow {
            let matcher = PackMatcher(m.triggers)
            providers.register(PanelProvider(id: "pack.\(id)", plugin: .packs, match: .custom({ matcher.rest($0) })) { [weak self] rest, query in
                MainActor.assumeIsolated { self?.answer(id, rest: rest, query: query) }
            })
        }
        if m.hasReadout {
            readouts.register(ReadoutProvider(id: "pack.\(id)", plugin: .packs) { [weak self] now in
                guard let self, let v = self.readoutCache[id], let e = self.entry(id) else { return [] }
                return [Readout(id: "pack.\(id)", title: v.title.isEmpty ? e.manifest.name(self.language()) : v.title, value: v.value, tone: Self.tone(v.tone),
                                updatedAt: self.readoutAt[id] ?? now, staleAfter: 600, source: .packs)]
            })
            scheduler.subscribe(TickSubscription(id: "pack.\(id).readout", plugins: [.packs], visibleInterval: 5, hiddenInterval: 60, catchUpOnWake: true,
                                                 isActive: { [weak self] in self?.isOn(id) ?? false }, run: { [weak self] _ in self?.refreshReadout(id) }))
            refreshReadout(id)
        }
    }

    static func tone(_ t: PackTone) -> Readout.Tone {
        switch t { case .neutral: .neutral; case .positive: .positive; case .negative: .negative; case .accent: .neutral; case .muted: .muted }
    }

    static func via(_ v: CommandVia) -> TelemetryEvent.PackOpenVia {
        switch v { case .home, .entry: .query; case .pinned: .grid; case .hotkey: .hotkey; case .menu: .menu }
    }

    // MARK: 调用上下文

    func makeContext(_ e: Entry) -> PackCallContext {
        var ctx = PackCallContext(now: now(), timeZone: .current, language: language(), settings: store.effectiveSettings(e.manifest), holidays: holidays(), rates: rates())
        if e.manifest.capabilities.contains("workProfile") { ctx.workProfile = resolvedProfile() }
        if e.manifest.capabilities.contains("meetings") { ctx.meetings = meetingsToday(ctx.calendar) }
        return ctx
    }

    /// 共用工作档案 + 「健康提醒」里设的下班 / 午休钟点
    public func resolvedProfile() -> PackWorkProfile? {
        let w = workdayClock()
        return PackWorkProfile.resolve(store.workProfileInput(), offwork: w.offwork, lunchRule: w.lunch)
    }

    public func setWorkProfile(key: String, value: String) {
        store.setWorkProfile(key: key, value: value)
        revision += 1
        for e in entries { refreshLive(e.id); refreshForm(e.id); refreshReadout(e.id) }
    }

    // MARK: 面板口令

    private func answer(_ id: String, rest: String, query: String) -> ProviderAnswer? {
        guard let e = entry(id), isOn(id), e.runtime.isEnabled else { return nil }
        let ctx = makeContext(e)
        let rt = e.runtime
        let title = e.manifest.name(ctx.language)
        let convert: @Sendable ([PackAnswerRow]) -> [ProviderRow] = { rows in
            rows.map { ProviderRow(title: $0.title, detail: $0.detail, symbol: "sparkles", score: 965, commandID: $0.opens ? PackModule.commandID(id, "open") : nil,
                                   payload: query, copyPlain: $0.copy.isEmpty ? nil : $0.copy) }
        }
        let args: [Any] = [rest]
        if let r = rt.callFast(.answer, args: args, context: ctx) {
            guard case .success(let v) = r else { return nil }
            let rows = PackAnswerRow.decode(v.raw)
            return rows.isEmpty ? nil : .rows(convert(rows))
        }
        // 没在 50 毫秒内回来：先占位，回来再原地填
        return .pending(placeholder: ProviderRow.placeholder(title: title, symbol: "sparkles"), timeout: 2.5) {
            guard case .success(let v) = await rt.call(.answer, args: args, context: ctx) else { return nil }
            let rows = PackAnswerRow.decode(v.raw)
            return rows.isEmpty ? [ProviderRow.noResult] : convert(rows)
        }
    }

    // MARK: 打开

    public func open(_ id: String, via: TelemetryEvent.PackOpenVia) {
        guard let e = entry(id), isOn(id), e.runtime.isEnabled else { return }
        track(.packOpen(id: id, version: e.manifest.version, via: via))
        if e.manifest.hasLive { showLive(id) } else if e.manifest.hasForm { openToolsWindow(id) }
    }

    // MARK: 实时卡

    func liveModel(_ id: String) -> PackLiveModel {
        if let m = liveModels[id] { return m }
        let m = PackLiveModel(packID: id, module: self)
        liveModels[id] = m
        return m
    }

    public func showLive(_ id: String) {
        guard let e = entry(id) else { return }
        let model = liveModel(id)
        let oid = Self.liveOverlayID(id)
        let title = e.manifest.name(language()), icon = e.manifest.icon
        var spec = OverlaySpec(id: oid, kind: .interactive, dismissal: model.pinned ? .persistent : .transient) {
            PackLiveCardView(model: model, title: title, icon: icon,
                             onPin: { [weak self] in self?.togglePin(id) }, onShare: { [weak self] in self?.share(id, save: NSEvent.modifierFlags.contains(.option)) },
                             onClose: { [weak self] in self?.overlay.hide(oid, reason: .close) }, onAction: { [weak self] b in self?.handleAction(id, b) })
        }
        spec.defaultSize = CGSize(width: 320, height: 420)
        spec.minSize = CGSize(width: 280, height: 260)
        spec.maxSize = CGSize(width: 440, height: 640)
        spec.initialFrame = nil
        overlay.show(spec)
        let refresh = max(1, e.manifest.refresh)
        scheduler.subscribe(TickSubscription(id: "pack.\(id).live", plugins: [.packs], visibleInterval: refresh, hiddenInterval: refresh, catchUpOnWake: true,
                                             isActive: { [weak self] in (self?.overlay.isShown(oid) ?? false) && !(self?.isLocked() ?? false) },
                                             run: { [weak self] _ in self?.refreshLive(id) }))
        refreshLive(id)
    }

    func togglePin(_ id: String) {
        let m = liveModel(id)
        m.pinned.toggle()
        overlay.setDismissal(Self.liveOverlayID(id), m.pinned ? .persistent : .transient)
    }

    func closeLive(_ id: String) {
        overlay.hide(Self.liveOverlayID(id))
        scheduler.unsubscribe("pack.\(id).live")
    }

    func closeAllLive() { for e in entries { closeLive(e.id) } }

    func handleAction(_ id: String, _ b: PackBlock) {
        switch b.action {
        case .copy:
            copyText(b.payload.isEmpty ? b.text : b.payload)
            liveModel(id).showFlash(L("已复制"))
        case .tap: break
        case .reroll: refreshLive(id, event: "reroll")
        case .call: runAction(id, b.name, model: liveModel(id))
        case .openSettings: ToolSettingsRoute.open(.packs, via: .window, anchor: id)
        }
    }

    /// 有状态的动作：调包里的 `action(name, values, ctx)`，返回新的块直接换上；返回 null 就重新算一次 render。
    /// 包在 action 里用 `ctx.store.set` 记状态（比如带薪如厕的开始时间），之后每次 render 都读得到
    func runAction(_ id: String, _ name: String, model m: PackLiveModel) {
        guard let e = entry(id), e.runtime.isEnabled, !name.isEmpty else { return }
        var values: [String: Any] = m.inputs
        m.nonce += 1
        values["nonce"] = m.nonce
        let ctx = makeContext(e)
        Task {
            let r = await e.runtime.call(.action, args: [name, values], context: ctx)
            switch r {
            case .success(let v):
                if let pr = PackRender(json: v.raw) { m.apply(pr) } else { self.refreshLive(id); self.refreshForm(id) }
                self.refreshReadout(id)
            case .failure(.missingFunction): self.refreshLive(id); self.refreshForm(id)
            case .failure: m.apply(nil)
            }
        }
    }

    /// 算一次 render 并交给对应的模型。上一次还没回来就跳过这一轮
    func refreshLive(_ id: String, event: String? = nil) {
        guard let m = liveModels[id] else { return }
        render(id, model: m, event: event)
    }

    func refreshForm(_ id: String, event: String? = nil) {
        guard let m = formModels[id], formVisible.contains(id) else { return }
        render(id, model: m, event: event)
    }

    private func render(_ id: String, model m: PackLiveModel, event: String?) {
        guard let e = entry(id), e.runtime.isEnabled, !m.inFlight else { return }
        m.inFlight = true
        var values: [String: Any] = m.inputs
        if let event { m.nonce += 1; values["event"] = event }
        values["nonce"] = m.nonce
        let ctx = makeContext(e)
        Task {
            let r = await e.runtime.call(.render, args: [values], context: ctx)
            m.inFlight = false
            if case .success(let v) = r { m.apply(PackRender(json: v.raw)) } else { m.apply(nil) }
        }
    }

    // MARK: 小工具窗口

    func formModel(_ id: String) -> PackLiveModel {
        if let m = formModels[id] { return m }
        let m = PackLiveModel(packID: id, module: self)
        formModels[id] = m
        return m
    }

    func formAppeared(_ id: String) {
        formVisible.insert(id)
        guard let e = entry(id), e.manifest.refresh >= 1 else { refreshForm(id); return }
        scheduler.subscribe(TickSubscription(id: "pack.\(id).form", plugins: [.packs], visibleInterval: e.manifest.refresh, hiddenInterval: e.manifest.refresh, catchUpOnWake: true,
                                             isActive: { [weak self] in (self?.formVisible.contains(id) ?? false) && !(self?.isLocked() ?? false) },
                                             run: { [weak self] _ in self?.refreshForm(id) }))
        refreshForm(id)
    }

    func formGone(_ id: String) {
        formVisible.remove(id)
        scheduler.unsubscribe("pack.\(id).form")
    }

    func setInput(_ id: String, key: String, value: String) {
        formModel(id).inputs[key] = value
        refreshForm(id)
    }

    // MARK: 读数

    func refreshReadout(_ id: String) {
        guard let e = entry(id), e.manifest.hasReadout, e.runtime.isEnabled else { return }
        let ctx = makeContext(e)
        Task {
            let r = await e.runtime.call(.readout, args: [[String: String]()], context: ctx)
            if case .success(let v) = r, let rv = PackReadoutValue(json: v.raw) { readoutCache[id] = rv; readoutAt[id] = now() } else { readoutCache[id] = nil }
        }
    }

    func menuLines() -> [MenuLine] {
        activeEntries.compactMap { e in
            guard e.manifest.hasReadout, store.readoutInMenu(e.id) else { return nil }
            refreshReadout(e.id)
            return readoutCache[e.id].map { MenuLine.info($0.value) }
        }
    }

    // MARK: 分享图

    public func share(_ id: String, save: Bool) {
        guard let e = entry(id), e.runtime.isEnabled else { return }
        let ctx = makeContext(e)
        let values: [String: Any] = formModels[id]?.inputs ?? [:]
        let title = e.manifest.name(ctx.language), icon = e.manifest.icon
        let reveal = showsAmountsInShare(e)
        Task {
            guard case .success(let v) = await e.runtime.call(.render, args: [values.merging(["nonce": 0]) { a, _ in a }], context: ctx),
                  let r = PackRender(json: v.raw), let png = PackShareCard.png(title: r.title.isEmpty ? title : r.title, icon: icon, blocks: r.blocks, revealAmounts: reveal) else {
                message(L("没生成分享图，请再试一次")); return
            }
            track(.packShare(id: id))
            if save {
                let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmm"; f.locale = Locale(identifier: "en_US_POSIX")
                if saveImage(png, "Zapthen-\(id)-\(f.string(from: now())).png") != nil { message(L("分享图已存到桌面")) } else { message(L("没存上，请再试一次")) }
            } else {
                copyImage(png)
                message(L("分享图已复制，可以直接粘贴"))
            }
        }
    }

    /// 分享图要不要露出金额：包在 `settings` 里声明 `showAmountsInShare`（choice yes / no，默认 no），用户选 yes 才露；没声明的包默认打码
    public static let showAmountsKey = "showAmountsInShare"
    func showsAmountsInShare(_ e: Entry) -> Bool { store.effectiveSettings(e.manifest)[Self.showAmountsKey] == "yes" }

    /// 单测与离屏出图：不走窗口，直接拿分享图 PNG
    public func shareImageData(_ id: String) async -> Data? {
        guard let e = entry(id), e.runtime.isEnabled else { return nil }
        let ctx = makeContext(e)
        guard case .success(let v) = await e.runtime.call(.render, args: [["nonce": 0]], context: ctx), let r = PackRender(json: v.raw) else { return nil }
        return PackShareCard.png(title: r.title.isEmpty ? e.manifest.name(ctx.language) : r.title, icon: e.manifest.icon, blocks: r.blocks, revealAmounts: showsAmountsInShare(e))
    }
}

/// 口令匹配：前缀 / 关键词 / 拼音三种合在一起（任何一种认出来就算）
struct PackMatcher: @unchecked Sendable {
    let matches: [PanelMatch]
    init(_ t: PackTriggers) {
        var m: [PanelMatch] = []
        if !t.keyword.isEmpty { m.append(.keyword(t.keyword)) }
        if !t.prefix.isEmpty { m.append(.prefix(t.prefix)) }
        if !t.pinyin.isEmpty { m.append(.pinyin(t.pinyin)) }
        matches = m
    }
    func rest(_ q: String) -> String? { for m in matches { if let r = m.rest(q) { return r } }; return nil }
}

/// `fetch` 能力的后端：经 DataSourceClient 取，内存缓存 10 分钟
final class PackFetchBridge: PackFetchPort, @unchecked Sendable {
    static let shared = PackFetchBridge()
    private let lock = NSLock()
    private var cache: [String: (text: String, at: Date)] = [:]
    private var inflight: Set<String> = []

    func cached(_ url: String) -> String? { lock.lock(); defer { lock.unlock() }; return cache[url]?.text }

    func request(_ url: String) {
        lock.lock()
        if let c = cache[url], Date().timeIntervalSince(c.at) < 600 { lock.unlock(); return }
        guard !inflight.contains(url), let u = URL(string: url) else { lock.unlock(); return }
        inflight.insert(url)
        lock.unlock()
        Task {
            let ep = DataSourceEndpoint(name: "pack", url: u, timeout: 8)
            let spec = DataSourceSpec<String>(id: "pack.fetch.\(url.hashValue)", endpoints: [ep]) { data, text, _ in
                data.count <= 256 * 1024 ? text : nil
            }
            let r = await DataSourceClient.shared.fetch(spec, force: true)
            lock.lock()
            if r.ok, let t = r.value { cache[url] = (t, Date()) }
            inflight.remove(url)
            lock.unlock()
        }
    }
}
