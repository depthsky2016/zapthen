import Foundation

// 0.38.0（卡 38）行情：在底座上注册的全部东西。
//   数据源    → QuoteService（DataSourceClient：腾讯 / 新浪 / 币安 / Gate，主备、熔断、退避）
//   调度      → TickScheduler 订阅 quotes.poll（面板或下拉可见 5 秒、不可见 30 秒、休市跳过、睡眠暂停）
//   面板口令  → PanelProvider「quotes」（打 btc / 茅台 / aapl）和「quotes.watchlist」（打 自选）
//   列表      → UserListStore（自选、到价规则；只存本机）
//   菜单      → MenuSection「prices」（读数节，最多 5 行，排在「下一场会」之后）
//   命令      → CommandTable：自选行情（可固定、可绑键）、加入 / 移出 / 置顶 / 设提醒
//   提醒      → ThresholdTrigger + NotificationGate（用户设定类，出安静通知）
// 这里没有 NSPanel / Timer / URLSession。

/// 面板里这句话是不是在查行情
public enum QuoteIntent: Equatable, Sendable {
    case coin(QuoteCoin)
    case code(QuoteRef)
    case name(String)
}

public enum QuoteGate {
    /// 显式前缀：打了就一定当行情查
    static let prefixes = ["行情", "股价", "stock", "price", "q"]
    static let watchlistWords = ["自选", "自选行情", "我的自选", "watchlist"]

    /// 这句话是行情口令吗。返回的 rest 以 "=" 开头 = 显式前缀（不过滤），否则是单独打的（只认币、代码、常用名和自选 / 查过的名字）
    public static func match(_ raw: String, catalog: QuoteCatalog, known: @autoclosure () -> Set<String>) -> String? {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, q.count <= 24 else { return nil }
        let lower = q.lowercased()
        for p in prefixes {
            guard lower.hasPrefix(p) else { continue }
            let rest = String(q.dropFirst(p.count))
            let cjk = p.unicodeScalars.contains { $0.value > 0x2E80 }
            if rest.first?.isWhitespace == true || (cjk && !rest.isEmpty) {
                let t = rest.trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { return "=" + t }
            }
        }
        if catalog.coin(matching: q, implicit: true) != nil { return q }
        if QuoteCatalog.looksLikeCode(q) { return q }
        if catalog.isKnownStockName(q) || known().contains(QuoteCatalog.norm(q)) { return q }
        return nil
    }

    public static func intent(_ rest: String, catalog: QuoteCatalog) -> QuoteIntent {
        let t = rest.hasPrefix("=") ? String(rest.dropFirst()) : rest
        if let c = catalog.coin(matching: t) { return .coin(c) }
        if let r = QuoteCatalog.directRef(t) { return .code(r) }
        return .name(t)
    }
}

// MARK: 结果行

public enum QuoteRows {
    public struct Context: Sendable {
        public var now: Date
        public var holidays: HolidayTable
        public var settings: QuoteSettings
        public var catalog: QuoteCatalog
        /// 美元兑人民币（汇率小工具已加载时才有）
        public var usdCNY: Double?
        public var zh: Bool
        public init(now: Date, holidays: HolidayTable, settings: QuoteSettings, catalog: QuoteCatalog, usdCNY: Double?, zh: Bool) {
            self.now = now; self.holidays = holidays; self.settings = settings; self.catalog = catalog; self.usdCNY = usdCNY; self.zh = zh
        }
    }

    /// 现价那一栏的字：币在人民币模式下乘汇率标「约」
    public static func priceText(_ q: Quote, _ c: Context) -> String {
        if q.ref.market == .crypto, c.settings.cryptoCurrency == .cny, let r = c.usdCNY { return QuoteFormat.cryptoCNY(q.price, rate: r) }
        return QuoteFormat.price(q.price, market: q.ref.market)
    }

    /// 币的显示名：中文界面用中文名，其余用代号
    public static func title(_ q: Quote, note: String?, _ c: Context) -> String {
        if let note, !note.isEmpty { return note }
        if q.ref.market == .crypto, c.zh, let zh = c.catalog.coins.first(where: { $0.symbol == q.ref.code })?.zh.first { return zh }
        return q.name
    }

    public static func badges(_ q: Quote, phase: MarketPhase) -> [String] {
        var b: [String] = []
        if MarketClock.isDelayed(q.ref.market) { b.append(L("延迟")) }
        if phase == .halted { b.append(L("停牌")) } else if phase == .closed { b.append(L("休市")) }
        return b
    }

    /// `tagWatch`：搜索结果里标「已在自选」，自选列表里每一行都在自选，不再逐行标（0.42.0）
    public static func detail(_ q: Quote, inWatch: Bool, tagWatch: Bool = true, _ c: Context) -> String {
        var parts = [q.ref.shortCode, QuoteFormat.marketName(q.ref.market)]
        if q.ref.market == .crypto { parts[1] = c.settings.cryptoCurrency == .cny ? L("约人民币") : "USDT" }
        if inWatch, tagWatch { parts.append(L("已在自选")) }
        return parts.joined(separator: " · ")
    }

    /// 目标价取到界面上看得到的位数
    static func roundedLevel(_ v: Double, market: QuoteMarket) -> Double {
        // 100 以上取 3 位有效数字（81,755.26 → 81,800），看着像人设的价；100 以下取界面上的小数位
        if abs(v) >= 100 { let m = pow(10, floor(log10(abs(v))) - 2); return (v / m).rounded() * m }
        return Double(QuoteFormat.price(v, market: market).replacingOccurrences(of: ",", with: "")) ?? v
    }

    public static func row(_ q: Quote, note: String? = nil, inWatch: Bool, intraday: [Double], daily: [Double], expandable: Bool = true, tagWatch: Bool = true, _ c: Context) -> ProviderRow {
        let phase = MarketClock.phase(q, now: c.now, holidays: c.holidays)
        let trailing = ProviderTrailing(value: priceText(q, c), sub: QuoteFormat.change(q), tone: QuoteFormat.tone(q), spark: intraday.count >= 2 ? intraday : daily, badges: badges(q, phase: phase))
        var charts: [ProviderChart] = []
        if intraday.count >= 2 { charts.append(ProviderChart(title: q.ref.market == .crypto ? L("近 24 小时") : L("分时"), points: intraday)) }
        if daily.count >= 2 { charts.append(ProviderChart(title: L("近 30 天"), points: daily)) }
        var actions: [ProviderAction] = []
        if expandable {
            actions.append(inWatch ? ProviderAction(title: L("移出自选"), symbol: "star.slash", commandID: "quotes.remove", payload: q.ref.payload)
                                   : ProviderAction(title: L("加入自选"), symbol: "star", commandID: "quotes.add", payload: q.ref.payload + "|" + q.name))
            if charts.count > 1 { actions.append(ProviderAction(title: L("切换分时 / 日线"), symbol: "chart.xyaxis.line", payload: ProviderAction.toggleChart)) }
            if inWatch { actions.append(ProviderAction(title: L("置顶"), symbol: "arrow.up.to.line", commandID: "quotes.top", payload: q.ref.payload)) }
            let up = roundedLevel(q.price * 1.05, market: q.ref.market), down = roundedLevel(q.price * 0.95, market: q.ref.market)
            actions.append(ProviderAction(title: L("涨到 %@ 时提醒我", QuoteFormat.level(up)), symbol: "bell", commandID: "quotes.alert", payload: q.ref.payload + "|up|\(up)|\(q.price)"))
            actions.append(ProviderAction(title: L("跌到 %@ 时提醒我", QuoteFormat.level(down)), symbol: "bell", commandID: "quotes.alert", payload: q.ref.payload + "|down|\(down)|\(q.price)"))
        }
        return ProviderRow(title: title(q, note: note, c), detail: detail(q, inWatch: inWatch, tagWatch: tagWatch, c), symbol: q.ref.market == .crypto ? "bitcoinsign.circle" : "chart.line.uptrend.xyaxis", score: 110,
                           commandID: inWatch ? nil : "quotes.add", payload: q.ref.payload + "|" + q.name, trailing: trailing, charts: charts, actions: actions)
    }

    /// 数据源繁忙 / 取不到：占位行原地换成这一行
    public static func busyRow(title: String) -> ProviderRow {
        ProviderRow(title: title, detail: L("行情源繁忙，稍后自动重试"), symbol: "exclamationmark.arrow.circlepath", score: 110)
    }

    public static func menuReadout(_ q: Quote, note: String?, phase: MarketPhase, _ c: Context, at now: Date) -> Readout {
        Readout(id: "quote." + q.ref.id, title: title(q, note: note, c), value: priceText(q, c) + " " + QuoteFormat.change(q), badge: title(q, note: note, c),
                tone: phase == .open ? QuoteFormat.tone(q) : .muted, trend: QuoteFormat.trend(q), updatedAt: now, staleAfter: 180, source: .quotes)
    }

    /// 到价通知的文案：只陈述价格事实，不出现买卖和建议（单测和 foundation_guard 锁住）
    public static func alertNotice(name: String, priceText: String) -> (title: String, body: String) {
        (L("到价提醒"), L("%@ 现价 %@，已达到你设的价格", name, priceText))
    }

    public static func watchlistBucket(_ n: Int) -> String { n <= 0 ? "0" : (n <= 5 ? "1-5" : (n <= 10 ? "6-10" : (n <= 20 ? "11-20" : "20+"))) }
}

// MARK: 注册

@MainActor
public final class QuoteModule {
    public static let shared = QuoteModule()

    private let service: QuoteService
    private let registry: PanelProviderRegistry
    private let commands: CommandTable
    private let menus: MenuSectionRegistry
    private let scheduler: TickScheduler
    private let hooks: PluginHooks
    private let readouts: ReadoutCenter
    private var installed = false
    /// App 层接：弹一句话（「已加入自选」）、用面板打一句话（打开自选）、记遥测
    public var message: (String) -> Void = { _ in }
    public var openPanel: (String) -> Void = { _ in }
    public var track: (TelemetryEvent) -> Void = { Telemetry.shared.track($0) }

    public init(service: QuoteService = .shared, registry: PanelProviderRegistry = .shared, commands: CommandTable = .shared, menus: MenuSectionRegistry = .shared,
                scheduler: TickScheduler = .shared, hooks: PluginHooks = .shared, readouts: ReadoutCenter = .shared) {
        self.service = service; self.registry = registry; self.commands = commands; self.menus = menus; self.scheduler = scheduler; self.hooks = hooks; self.readouts = readouts
    }

    private nonisolated static func context(now: Date, service: QuoteService) -> QuoteRows.Context {
        let fx = ToolPluginStore().isEnabled(.fx) ? ToolsDataService.shared.rates.rate(from: "USD", to: "CNY") : nil
        return QuoteRows.Context(now: now, holidays: ToolsDataService.shared.holidays, settings: service.settings, catalog: service.catalog, usdCNY: fx,
                                 zh: Localizer.effectiveLanguage.hasPrefix("zh"))
    }

    /// 启动时调一次（在 `PluginHooks.start()` 之前）
    public func install(message: @escaping (String) -> Void, openPanel: @escaping (String) -> Void) {
        self.message = message; self.openPanel = openPanel
        guard !installed else { return }
        installed = true
        registerProviders()
        registerCommands()
        registerMenu()
        registerTick()
        registerHook()
        service.onAlert = { [weak self] rule, q in Task { @MainActor in self?.fireAlert(rule, q) } }
    }

    // MARK: 面板口令

    private func registerProviders() {
        let service = self.service
        let catalog = service.catalog
        registry.register(PanelProvider(id: "quotes", plugin: .quotes, match: .custom { QuoteGate.match($0, catalog: catalog, known: service.knownNames()) }) { [weak self] rest, _ in
            let intent = QuoteGate.intent(rest, catalog: catalog)
            let title: String, symbol: String
            switch intent {
            case .coin(let c): title = c.code; symbol = "bitcoinsign.circle"
            case .code(let r): title = r.shortCode; symbol = "chart.line.uptrend.xyaxis"
            case .name(let n): title = n; symbol = "chart.line.uptrend.xyaxis"
            }
            return .pending(placeholder: ProviderRow.placeholder(title: title, symbol: symbol, score: 110), timeout: 9) { [weak self] in
                await self?.lookup(intent, placeholderTitle: title)
            }
        })
        registry.register(PanelProvider(id: "quotes.watchlist", plugin: .quotes, match: .keyword(QuoteGate.watchlistWords), maxRows: PanelSearch.maxRows) { [weak self] _, _ in
            guard !service.watch.load().isEmpty else {
                return .rows([ProviderRow(title: L("还没有自选"), detail: L("打「btc」「茅台」，回车加入自选"), symbol: "star")])
            }
            return .pending(placeholder: ProviderRow.placeholder(title: L("自选"), symbol: "star", score: 110), timeout: 9) { [weak self] in
                await self?.watchlistRows()
            }
        })
    }

    nonisolated func lookup(_ intent: QuoteIntent, placeholderTitle: String) async -> [ProviderRow]? {
        var refs: [QuoteRef] = []
        switch intent {
        case .coin(let c):
            service.refreshListingIfDue()
            guard service.listed(c.symbol) else { return [.noResult] }
            refs = [c.ref]
        case .code(let r): refs = [r]
        case .name(let n):
            try? await Task.sleep(nanoseconds: 250_000_000)          // 输入还在变就不发请求（任务被取消会抛）
            if Task.isCancelled { return nil }
            refs = (await service.search(n)).map(\.ref)
        }
        guard !refs.isEmpty else { return [.noResult] }
        let batch = await service.fetch(refs)
        guard !batch.quotes.isEmpty else {
            if case .code = intent, !batch.failed { return [.noResult] }
            return [QuoteRows.busyRow(title: placeholderTitle)]
        }
        let c = Self.context(now: Date(), service: service)
        let watching = Set(service.watch.load().map(\.id))
        let picked = refs.compactMap { batch.quotes[$0.id] }
        var rows: [ProviderRow] = []
        for q in picked {
            async let intra = service.points(q.ref, .intraday)
            async let day = service.points(q.ref, .daily)
            let (i, d) = await (intra, day)
            rows.append(QuoteRows.row(q, inWatch: watching.contains(q.ref.id), intraday: i, daily: d, c))
        }
        await MainActor.run { track(.quoteQuery) }
        return rows
    }

    nonisolated func watchlistRows() async -> [ProviderRow]? {
        let items = Array(service.watch.load().prefix(PanelSearch.maxRows))
        let refs = items.compactMap(\.ref)
        guard !refs.isEmpty else { return nil }
        let batch = await service.fetch(refs)
        guard !batch.quotes.isEmpty else { return [QuoteRows.busyRow(title: L("自选"))] }
        let c = Self.context(now: Date(), service: service)
        var series: [String: [Double]] = [:]
        await withTaskGroup(of: (String, [Double]).self) { g in
            for r in refs { g.addTask { (r.id, await self.service.points(r, .intraday)) } }
            for await (id, p) in g { series[id] = p }
        }
        var rows: [ProviderRow] = []
        for it in items {
            guard let ref = it.ref else { continue }
            if let q = batch.quotes[ref.id] {
                let daily = series[ref.id]?.count ?? 0 >= 2 ? [] : await service.points(ref, .daily)
                var row = QuoteRows.row(q, note: it.note, inWatch: true, intraday: series[ref.id] ?? [], daily: daily, tagWatch: false, c)
                row.score = 110 - Double(rows.count) * 0.01
                rows.append(row)
            } else {
                rows.append(ProviderRow(title: it.note ?? service.displayName(ref), detail: L("取不到，过会再试"), symbol: "chart.line.uptrend.xyaxis", score: 109))
            }
        }
        return rows
    }

    // MARK: 命令

    private func registerCommands() {
        commands.register(CommandSpec(id: "quotes.watchlist", title: { L("自选行情") }, symbol: "chart.line.uptrend.xyaxis", plugin: .quotes, canPin: true, canBind: true) { [weak self] _ in
            self?.openPanel(L("自选"))
        })
        let hidden = { (id: String, run: @escaping @MainActor (QuoteRef, [String]) -> Void) in
            self.commands.register(CommandSpec(id: id, title: { id }, symbol: "star", plugin: .quotes, canPin: false, canBind: false) { call in
                let p = call.payload.components(separatedBy: "|")
                guard p.count >= 2, let m = QuoteMarket(rawValue: p[0]) else { return }
                run(QuoteRef(market: m, code: p[1]), Array(p.dropFirst(2)))
            })
        }
        hidden("quotes.add") { [weak self] ref, rest in
            guard let self else { return }
            if self.service.add(ref, name: rest.first) { self.message(L("已加入自选")) } else { self.message(L("已经在自选里了")) }
            self.track(.quoteWatchlistSize(bucket: QuoteRows.watchlistBucket(self.service.watch.load().count)))
            self.scheduler.poke()
        }
        hidden("quotes.remove") { [weak self] ref, _ in
            guard let self else { return }
            self.service.remove(ref); self.message(L("已移出自选"))
            self.track(.quoteWatchlistSize(bucket: QuoteRows.watchlistBucket(self.service.watch.load().count)))
            self.scheduler.poke()
        }
        hidden("quotes.top") { [weak self] ref, _ in self?.service.moveToTop(ref); self?.message(L("已置顶")) }
        hidden("quotes.alert") { [weak self] ref, rest in
            guard let self, rest.count >= 2, let level = Double(rest[1]) else { return }
            let current = rest.count > 2 ? Double(rest[2]) : nil
            if !self.service.contains(ref) { self.service.add(ref) }
            guard self.service.addAlert(ref, level: level, currentPrice: current) != nil else { return }
            OptionalPermissions.shared.use(.notifications)
            self.message(L("已设好到价提醒"))
            self.scheduler.poke()
        }
    }

    // MARK: 菜单与读数

    private var menuItems: [WatchItem] { service.watch.load().filter { $0.inMenu == true && $0.ref != nil }.prefix(5).map { $0 } }

    private func menuReadouts(at now: Date) -> [(Readout, MarketPhase)] {
        let c = Self.context(now: now, service: service)
        return menuItems.compactMap { it in
            guard let ref = it.ref else { return nil }
            guard let cached = service.cached(ref) else {
                return (Readout(id: "quote." + ref.id, title: it.note ?? service.displayName(ref), value: "…", badge: it.note ?? service.displayName(ref), tone: .muted, updatedAt: now, staleAfter: 180, source: .quotes), .closed)
            }
            let phase = MarketClock.phase(cached.quote, now: now, holidays: c.holidays)
            return (QuoteRows.menuReadout(cached.quote, note: it.note, phase: phase, c, at: cached.at), phase)
        }
    }

    private func registerMenu() {
        menus.register(MenuSection(id: "prices", slot: .readout, order: 10, plugin: .quotes, maxLines: 5, isVisible: { [weak self] in !(self?.menuItems.isEmpty ?? true) }, lines: { [weak self] in
            guard let self else { return [] }
            let refs = self.menuItems.compactMap(\.ref)
            let holidays = ToolsDataService.shared.holidays
            Task { await self.service.ensureFresh(refs, holidays: holidays) }          // 先给旧的，新的随后补上（展开期间每 2 秒原地刷新文字）
            return self.menuReadouts(at: Date()).map { r, phase in
                MenuLine(title: r.menuText, symbol: nil, dimmed: phase != .open) { [weak self] in self?.openPanel(L("自选")) }
            }
        }))
        readouts.register(ReadoutProvider(id: "quotes", plugin: .quotes) { [weak self] now in self?.menuReadouts(at: now).map(\.0) ?? [] })
    }

    // MARK: 调度

    private func registerTick() {
        let service = self.service, scheduler = self.scheduler
        scheduler.subscribe(TickSubscription(id: "quotes.poll", plugins: [.quotes], visibleInterval: 5, hiddenInterval: 30, pauseOnSleep: true, catchUpOnWake: true,
                                             isActive: { service.needsPolling(visible: scheduler.isVisible) },
                                             shouldRun: { now in
            let markets = Set(service.pollRefs(visible: scheduler.isVisible).map(\.market))
            return MarketClock.anyOpen(markets: markets, at: now, holidays: ToolsDataService.shared.holidays)
        }, run: { _ in
            let visible = scheduler.isVisible
            Task { await service.poll(visible: visible) }
        }))
    }

    private func registerHook() {
        let start: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            // 0.42.0：加载时不再顺手拉一次币安全量价（约 160 KB）：没有自选时零请求；第一次查币时（lookup）才拉
            self.track(.quoteWatchlistSize(bucket: QuoteRows.watchlistBucket(self.service.watch.load().count)))
            self.scheduler.poke()
        }
        hooks.register(PluginHook(plugin: .quotes, onStart: start, onLoad: start, onUnload: { [weak self] in self?.service.clearMemory(); self?.scheduler.poke() }))
    }

    // MARK: 到价通知

    func fireAlert(_ rule: AlertRule, _ q: Quote) {
        guard let ref = rule.ref else { return }
        let c = Self.context(now: Date(), service: service)
        let name = QuoteRows.title(q, note: service.watch.load().first { $0.id == ref.id }?.note, c)
        let unit = q.ref.market.currency
        let notice = QuoteRows.alertNotice(name: name, priceText: QuoteFormat.price(q.price, market: q.ref.market) + " " + unit)
        NotificationGate.shared.send(OutgoingNotification(id: "quote.alert." + rule.id, title: notice.title, body: notice.body, categoryID: nil, sound: false, disturb: .userSet))
        track(.quoteAlertFired)
    }
}
