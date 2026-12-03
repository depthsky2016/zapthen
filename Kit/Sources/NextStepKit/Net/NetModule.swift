import Foundation

// 0.44.0（卡 46）网络小工具：在底座上注册的全部东西。
//   数据源    → LiveNetData（DataSourceClient：Cloudflare / ipify、RIPEstat、IANA + 各地区注册局的 RDAP、四家公共 DNS），本机探测在 NetProbes
//   面板口令  → PanelProvider「net」（ip / 域名 / dns / 证书 / ping / 端口 / http / 子网 / 我的域名；中英两套）
//   原地命令  → PanelInPlace：按回车确认才联网（带目标的查询）、展开里的「下一步」；面板不关
//   命令      → CommandTable：复制、关注 / 取消关注、我的 IP（可固定、可绑键）
//   调度      → TickScheduler 订阅 net.watch（每天一次；没关注的域名 = 没有活 = 零请求）
//   列表      → UserListStore（net-watch.json，只存本机）
//   提醒      → NotificationGate（用户设定类：开会时只进通知中心）
//   设置块    → SettingsBlock（NetSettingsRows，在 SettingsBlockBuiltins 里登记；ToolLifecycle.settingsBlock 声明 network.belowRow）
// 这里没有 NSPanel / Timer / URLSession。

/// 「按回车确认」的状态：同一句话回车过一次才联网；输入换成别的话、面板重新呼出就作废
final class NetArm: @unchecked Sendable {
    private let lock = NSLock()
    private var key: String?
    private var checking: Set<String> = []

    func arm(_ k: String) { lock.lock(); key = k; lock.unlock() }
    func disarm() { lock.lock(); key = nil; checking = []; lock.unlock() }
    /// 这句话确认过吗；拿一句不同的话来问，顺手作废之前的确认
    func isArmed(_ k: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if key != k { key = nil }
        return key == k
    }
    func requestCheck(_ name: String) { lock.lock(); checking.insert(name); lock.unlock() }
    /// 还在等「现在检查」的域名。回答可能被面板反复问到，所以这里只读，检查做完才清掉
    var pendingChecks: Set<String> { lock.lock(); defer { lock.unlock() }; return checking }
    func finishChecks(_ names: Set<String>) { lock.lock(); checking.subtract(names); lock.unlock() }
}

@MainActor
public final class NetModule {
    public static let shared = NetModule()

    nonisolated let backend: NetBackend
    nonisolated let settings: NetSettings
    nonisolated let watch: UserListStore<WatchedDomain>
    private let registry: PanelProviderRegistry
    private let commands: CommandTable
    private let scheduler: TickScheduler
    private let hooks: PluginHooks
    private let inPlace: PanelInPlace
    private let gate: NotificationGate
    private let plugins: () -> Set<ToolPlugin>
    let arm = NetArm()
    private var installed = false
    nonisolated(unsafe) public var now: @Sendable () -> Date = { Date() }
    /// App 层接：弹一句话、用面板打一句话、复制文字、记遥测
    public var message: (String) -> Void = { _ in }
    public var openPanel: (String) -> Void = { _ in }
    public var copyText: (String) -> Void = { _ in }
    public var track: (TelemetryEvent) -> Void = { Telemetry.shared.track($0) }
    /// 请求通知授权（加了第一个关注的域名时）
    public var requestNotifications: () -> Void = { OptionalPermissions.shared.use(.notifications) }

    public init(backend: NetBackend? = nil, settings: NetSettings = .shared, watch: UserListStore<WatchedDomain>? = nil, registry: PanelProviderRegistry = .shared,
                commands: CommandTable = .shared, scheduler: TickScheduler = .shared, hooks: PluginHooks = .shared, inPlace: PanelInPlace = .shared,
                gate: NotificationGate = .shared, plugins: @escaping () -> Set<ToolPlugin> = { ToolPluginStore().enabled }) {
        self.backend = backend ?? LiveNetBackend(data: LiveNetData(cacheDir: AppIdentity.supportDirectory().appendingPathComponent("ToolsData", isDirectory: true)))
        self.settings = settings
        self.watch = watch ?? UserListStore<WatchedDomain>(name: "net-watch", version: 1)
        self.registry = registry; self.commands = commands; self.scheduler = scheduler; self.hooks = hooks; self.inPlace = inPlace; self.gate = gate; self.plugins = plugins
    }

    /// 每次回答前取一份设置快照（UserDefaults 线程安全）
    nonisolated func makeService() -> NetService { NetService(backend: backend, domestic: settings.domesticDoH, foreign: settings.foreignDoH, showLocalIPs: settings.showLocalIPs) }
    var isLoaded: Bool { plugins().contains(.network) }

    /// 启动时调一次（在 `PluginHooks.start()` 之前）
    public func install(message: @escaping (String) -> Void, openPanel: @escaping (String) -> Void, copyText: @escaping (String) -> Void) {
        self.message = message; self.openPanel = openPanel; self.copyText = copyText
        guard !installed else { return }
        installed = true
        registerProvider()
        registerInPlace()
        registerCommands()
        registerTick()
        registerHook()
    }

    /// 面板每次呼出时调：上一次的「回车确认」作废
    public func panelWillShow() { arm.disarm() }

    // MARK: 面板口令

    private func registerProvider() {
        let registry = self.registry
        let arm = self.arm
        registry.register(PanelProvider(id: "net", plugin: .network, match: .custom { NetGate.parse($0) != nil ? $0 : nil }, maxRows: 10) { [weak self] _, query in
            guard let self, let intent = NetGate.parse(query) else { return nil }
            return self.answer(intent, query: query, arm: arm)
        })
    }

    nonisolated func answer(_ intent: NetIntent, query: String, arm: NetArm) -> ProviderAnswer? {
        switch intent {
        case .subnet(let s):
            return .rows(NetRows.subnet(s))
        case .watchedDomains:
            let names = arm.pendingChecks
            let list = watch.load()
            let rows = NetRows.watched(list, now: now())
            guard !names.isEmpty else { return .rows(rows) }
            return .pending(placeholder: ProviderRow.placeholder(title: L("我的域名"), symbol: "bell", score: 120), timeout: 40) { [weak self] in
                guard let self else { return nil }
                let list = await self.checkNow(names: names)
                arm.finishChecks(names)
                return NetRows.watched(list, now: self.now())
            }
        case .myIP:
            _ = arm.isArmed("myip")                        // 拿「我的 IP」来问，顺手作废别的确认
            let service = makeService()
            return .pending(placeholder: ProviderRow.placeholder(title: L("我的 IP"), symbol: "network", score: 120), timeout: 20) { [weak self] in
                try? await Task.sleep(nanoseconds: 350_000_000)                // 输入还在变（正打到「ip 1.2…」）就不发请求，任务被取消会抛
                if Task.isCancelled { return nil }
                let r = await service.myIP()
                await MainActor.run { self?.track(.netQuery(kind: "myip")) }
                return NetRows.myIP(r)
            }
        default:
            guard arm.isArmed(intent.key) else { return .rows(NetRows.prompt(intent, raw: query)) }
            return run(intent, service: makeService(), query: query)
        }
    }

    private nonisolated func run(_ intent: NetIntent, service: NetService, query: String) -> ProviderAnswer? {
        let now = self.now()
        let kind = intent.kind
        func pending(_ title: String, _ symbol: String, _ timeout: TimeInterval, _ load: @escaping @Sendable () async -> [ProviderRow]) -> ProviderAnswer {
            .pending(placeholder: ProviderRow.placeholder(title: title, symbol: symbol, score: 120), timeout: timeout) { [weak self] in
                let rows = await load()
                await MainActor.run { self?.track(.netQuery(kind: kind)) }
                return rows
            }
        }
        switch intent {
        case .ip(let a): return pending(a.text, "network", 25) { NetRows.ip(await service.ip(a)) }
        case .domain(let d):
            let watched = Set(watch.load().map(\.name))
            return pending(d, "globe", 30) { NetRows.domain(await service.domain(d), name: d, now: now, watched: watched.contains(d)) }
        case .dns(let h, let t): return pending(h, "point.3.connected.trianglepath.dotted", 15) { NetRows.dns(await service.dns(h, t)) }
        case .cert(let h): return pending(h, "lock.shield", 15) { await Self.noting(service, h, NetRows.cert(await service.cert(h), host: h, now: now)) }
        case .ping(let h): return pending(h, "waveform.path.ecg", 18) { await Self.noting(service, h, NetRows.ping(await service.ping(h), host: h)) }
        case .port(let h, let p): return pending(h, "square.grid.3x3", 8) { await Self.noting(service, h, NetRows.port(await service.port(h, p), host: h, port: p)) }
        case .http(let u): return pending(u.absoluteString, "arrow.left.arrow.right", 40) { await Self.noting(service, u.host ?? "", NetRows.http(await service.http(u), url: u)) }
        default: return nil
        }
    }

    /// 名字被解析到代理假 IP 时，在连通类结果后面补一行说明
    private nonisolated static func noting(_ service: NetService, _ host: String, _ rows: [ProviderRow]) async -> [ProviderRow] {
        guard await service.resolvesToProxyFake(host) else { return rows }
        return rows + [NetRows.proxyNote(at: rows.count)]
    }

    // MARK: 原地命令

    private func registerInPlace() {
        let arm = self.arm
        inPlace.register(NetCommand.run) { payload in
            guard let intent = NetGate.parse(payload) else { return nil }
            arm.arm(intent.key)
            return nil
        }
        inPlace.register(NetCommand.goTo) { payload in
            guard let intent = NetGate.parse(payload) else { return nil }
            arm.arm(intent.key)                                // 点「下一步」本身就是用户的确认
            return payload
        }
        inPlace.register(NetCommand.checkNow) { name in
            arm.requestCheck(name)
            return "我的域名"
        }
    }

    // MARK: 命令

    private func registerCommands() {
        commands.register(CommandSpec(id: NetCommand.copy, title: { L("复制") }, symbol: "doc.on.doc", plugin: .network, canPin: false, canBind: false) { [weak self] call in
            self?.copyText(call.payload); self?.message(L("已复制"))
        })
        commands.register(CommandSpec(id: "net.myip", title: { L("我的 IP") }, symbol: "network", plugin: .network, canPin: true, canBind: true) { [weak self] _ in self?.openPanel("ip") })
        commands.register(CommandSpec(id: "net.domains", title: { L("我的域名") }, symbol: "bell", plugin: .network, canPin: true, canBind: true) { [weak self] _ in self?.openPanel("我的域名") })
        commands.register(CommandSpec(id: NetCommand.watchAdd, title: { L("关注域名到期提醒") }, symbol: "bell", plugin: .network, canPin: false, canBind: false) { [weak self] call in
            self?.addWatch(call.payload)
        })
        commands.register(CommandSpec(id: NetCommand.watchRemove, title: { L("取消关注域名") }, symbol: "bell.slash", plugin: .network, canPin: false, canBind: false) { [weak self] call in
            self?.removeWatch(call.payload)
        })
    }

    @discardableResult
    func addWatch(_ raw: String) -> Bool {
        guard let name = NetHost.domain(raw) else { return false }
        var added = false
        watch.update { l in if !l.contains(where: { $0.name == name }) { l.append(WatchedDomain(name: name, addedAt: now())); added = true } }
        if added {
            message(L("已关注，每天检查一次，快到期时提醒你"))
            requestNotifications()
            track(.netWatch(bucket: NetRows.watchBucket(watch.load().count)))
            Task { _ = await self.checkNow(names: [name]) }          // 用户刚加的：马上查一次，「我的域名」里立刻有数
            scheduler.poke()
        } else { message(L("已经在关注了")) }
        return added
    }

    func removeWatch(_ name: String) {
        watch.update { $0.removeAll { $0.name == name } }
        message(L("已取消关注"))
        track(.netWatch(bucket: NetRows.watchBucket(watch.load().count)))
        scheduler.poke()
    }

    // MARK: 检查与提醒

    /// 现在检查这几个（用户点了「现在检查」/ 刚加的）；返回检查完的全部列表
    @discardableResult
    nonisolated func checkNow(names: Set<String>) async -> [WatchedDomain] {
        let watcher = NetWatcher(backend: backend)
        let current = watch.load().filter { names.contains($0.name) }
        let at = now()
        var refreshed: [WatchedDomain] = []
        for w in current { refreshed.append(await watcher.refresh(w, now: at)) }
        return await finish(refreshed, watcher: watcher, at: at)
    }

    /// 每天一次：到点（距上次检查 20 小时以上）的逐个检查。没有关注的域名 = 一个请求都不发
    nonisolated func runDaily() async {
        let at = now()
        let due = watch.load().filter { WatchRules.isDue($0, now: at) }
        guard !due.isEmpty else { return }
        let watcher = NetWatcher(backend: backend)
        var refreshed: [WatchedDomain] = []
        for w in due { refreshed.append(await watcher.refresh(w, now: at)) }
        _ = await finish(refreshed, watcher: watcher, at: at)
    }

    /// 存回检查结果、算出该发的提醒并发出去
    private nonisolated func finish(_ refreshed: [WatchedDomain], watcher: NetWatcher, at: Date) async -> [WatchedDomain] {
        var notices: [WatchNotice] = []
        var done = refreshed
        for i in done.indices { notices += watcher.notices(for: &done[i], now: at) }
        let updated = watch.update { list in
            for w in done { if let i = list.firstIndex(where: { $0.name == w.name }) { list[i] = w } }
        }
        await MainActor.run {
            for n in notices {
                let text = NetRows.notice(n)
                self.gate.send(OutgoingNotification(id: "net.watch.\(n.kind.rawValue).\(n.domain).\(n.threshold)", title: text.title, body: text.body, categoryID: nil, sound: false, disturb: .userSet))
            }
        }
        return updated
    }

    // MARK: 调度、钩子

    private func registerTick() {
        let watch = self.watch
        scheduler.subscribe(TickSubscription(id: "net.watch", plugins: [.network], visibleInterval: 3600, hiddenInterval: 3600, pauseOnSleep: true, catchUpOnWake: true,
                                             isActive: { !watch.load().isEmpty }, run: { [weak self] _ in
            guard let self else { return }
            Task { await self.runDaily() }
        }))
    }

    private func registerHook() {
        let go: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            self.track(.netWatch(bucket: NetRows.watchBucket(self.watch.load().count)))
            self.scheduler.poke()
        }
        hooks.register(PluginHook(plugin: .network, onStart: go, onLoad: go, onUnload: { [weak self] in self?.arm.disarm(); self?.scheduler.poke() }))
    }
}
