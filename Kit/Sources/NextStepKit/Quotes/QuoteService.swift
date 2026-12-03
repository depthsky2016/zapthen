import Foundation

// 0.38.0（卡 38）行情：取数与簿记。
// 联网只走 DataSourceClient（主备、熔断、429 / 418 / 403 退避、单飞都在底座里）；这里只决定「请求什么、怎么解析、怎么合并」。
// 股票：腾讯（主）→ 新浪（备，带 Referer，GBK）；币：币安 Vision（主）→ Gate（备）。没有中转服务器。

public struct QuoteBatch: Sendable {
    public var quotes: [String: Quote]            // 键 = 自选里的 `QuoteRef.id`
    /// 这一批里有请求失败（取到的是旧数据或没有）
    public var failed: Bool
    public var rateLimited: Bool
}

public final class QuoteService: @unchecked Sendable {
    public static let shared = QuoteService()

    public let client: DataSourceClient
    public let watch: UserListStore<WatchItem>
    public let alerts: UserListStore<AlertRule>
    public let names: UserListStore<KnownName>
    public let settings: QuoteSettings
    public let catalog: QuoteCatalog
    private let now: @Sendable () -> Date
    private let directory: URL?

    private let lock = NSLock()
    private var book: [String: (quote: Quote, at: Date)] = [:]
    private var series: [String: (points: [Double], at: Date)] = [:]
    private var triggers: [String: ThresholdTrigger] = [:]
    private var lastBusy = false
    private var listing: DataSourceCache<[String]>?

    /// 到价提醒响了：参数是规则、当时的报价（App 层把它变成通知，遥测也挂这里）
    public var onAlert: (@Sendable (AlertRule, Quote) -> Void)?

    public init(client: DataSourceClient = .shared, directory: URL? = nil, settings: QuoteSettings = .shared, catalog: QuoteCatalog = .shared,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.client = client; self.settings = settings; self.catalog = catalog; self.now = now; self.directory = directory
        watch = UserListStore<WatchItem>(name: "quotes-watchlist", directory: directory)
        alerts = UserListStore<AlertRule>(name: "quotes-alerts", directory: directory)
        names = UserListStore<KnownName>(name: "quotes-names", directory: directory)
    }

    // MARK: 簿记

    public var busy: Bool { lock.lock(); defer { lock.unlock() }; return lastBusy }
    public func cached(_ ref: QuoteRef) -> (quote: Quote, at: Date)? { lock.lock(); defer { lock.unlock() }; return book[ref.id] }

    /// 自选里的标的（认得的）
    public var watchRefs: [QuoteRef] { watch.load().compactMap(\.ref) }
    public var armedAlerts: [AlertRule] { alerts.load().filter(\.armed) }

    public func clearMemory() {
        lock.lock(); book = [:]; series = [:]; triggers = [:]; lastBusy = false; lock.unlock()
    }

    /// 显示名：备注名 > 本机记下的名字 > 币的代号 > 代码
    public func displayName(_ ref: QuoteRef) -> String {
        if let n = watch.load().first(where: { $0.id == ref.id })?.note, !n.isEmpty { return n }
        if let q = cached(ref)?.quote, !q.name.isEmpty { return q.name }
        if let n = names.load().first(where: { $0.id == ref.id })?.name { return n }
        return ref.shortCode
    }

    private func remember(_ q: Quote) {
        guard q.ref.market.isStock, !q.name.isEmpty else { return }
        names.update { list in
            if let i = list.firstIndex(where: { $0.id == q.ref.id }) { if list[i].name != q.name { list[i].name = q.name } }
            else { list.append(KnownName(ref: q.ref, name: q.name)); if list.count > 300 { list.removeFirst(list.count - 300) } }
        }
    }

    /// 面板「认得出」的名字：自选和查过的
    public func knownNames() -> Set<String> {
        var s = Set(names.load().map { QuoteCatalog.norm($0.name) })
        for w in watch.load() { if let n = w.note { s.insert(QuoteCatalog.norm(n)) } }
        return s
    }

    // MARK: 取报价

    private static func tag(_ codes: [String]) -> String { String(codes.sorted().joined(separator: ",").hashValue, radix: 36) }

    /// 取一批报价。股票一个请求（腾讯，失败换新浪），币一个请求（币安，缺的换 Gate）。没有标的 = 零请求
    @discardableResult
    public func fetch(_ refs: [QuoteRef]) async -> QuoteBatch {
        let unique = Array(Dictionary(grouping: refs, by: \.id).values.compactMap(\.first))
        var out: [String: Quote] = [:]
        var failed = false, limited = false
        let stocks = unique.filter { $0.market.isStock }, coins = unique.filter { $0.market == .crypto }
        async let s = fetchStocks(stocks)
        async let c = fetchCoins(coins)
        for part in await [s, c] {
            out.merge(part.quotes) { a, _ in a }
            failed = failed || part.failed; limited = limited || part.rateLimited
        }
        let t = now()
        lock.lock()
        for (id, q) in out { book[id] = (q, t) }
        lastBusy = failed || limited
        lock.unlock()
        for q in out.values { remember(q) }
        return QuoteBatch(quotes: out, failed: failed, rateLimited: limited)
    }

    private func fetchStocks(_ refs: [QuoteRef]) async -> QuoteBatch {
        guard !refs.isEmpty else { return QuoteBatch(quotes: [:], failed: false, rateLimited: false) }
        let codes = refs.map(\.tencentQuoteCode)
        let sinaMap = Dictionary(refs.map { ($0.sinaCode, $0.tencentQuoteCode) }, uniquingKeysWith: { a, _ in a })
        guard let tu = URL(string: "https://qt.gtimg.cn/q=" + codes.joined(separator: ",")),
              let su = URL(string: "https://hq.sinajs.cn/list=" + refs.map(\.sinaCode).joined(separator: ",")) else { return QuoteBatch(quotes: [:], failed: true, rateLimited: false) }
        let spec = DataSourceSpec<[String: Quote]>(id: "quotes.stock." + Self.tag(codes), endpoints: [
            DataSourceEndpoint(name: "tencent", url: tu, headers: ["Referer": "https://gu.qq.com/"], encoding: .gb18030, timeout: 5),
            DataSourceEndpoint(name: "sina", url: su, headers: ["Referer": "https://finance.sina.com.cn/"], encoding: .gb18030, timeout: 5),
        ]) { _, text, ep in
            guard let text else { return nil }
            let d = ep.name == "tencent" ? QuoteParse.tencent(text) : QuoteParse.sina(text, mapping: sinaMap)
            return d.isEmpty ? nil : d
        }
        let r = await client.fetch(spec, force: true)
        let byCode = r.ok ? (r.value ?? [:]) : [:]
        var out: [String: Quote] = [:]
        for ref in refs {
            guard var q = byCode[ref.tencentQuoteCode] else { continue }
            q.ref = ref
            out[ref.id] = q
        }
        let st = client.status(spec.id)
        return QuoteBatch(quotes: out, failed: !r.ok, rateLimited: st.phase == .busy)
    }

    private func fetchCoins(_ refs: [QuoteRef]) async -> QuoteBatch {
        guard !refs.isEmpty else { return QuoteBatch(quotes: [:], failed: false, rateLimited: false) }
        let symbols = refs.map(\.binanceSymbol)
        var c = URLComponents(); c.scheme = "https"; c.host = "data-api.binance.vision"; c.path = "/api/v3/ticker/24hr"
        c.queryItems = [URLQueryItem(name: "symbols", value: "[" + symbols.map { "\"\($0)\"" }.joined(separator: ",") + "]")]
        guard let url = c.url else { return QuoteBatch(quotes: [:], failed: true, rateLimited: false) }
        let spec = DataSourceSpec<[String: Quote]>(id: "quotes.coin." + Self.tag(symbols), endpoints: [DataSourceEndpoint(name: "binance", url: url, timeout: 5)]) { data, _, _ in
            let d = QuoteParse.binance24h(data); return d.isEmpty ? nil : d
        }
        let r = await client.fetch(spec, force: true)
        var byCode = r.ok ? (r.value ?? [:]) : [:]
        var failed = !r.ok
        var limited = client.status(spec.id).phase == .busy
        // 主源没给全的，用备源一个一个补（最多 8 个，Gate 没有批量接口）
        let missing = refs.filter { byCode[$0.binanceSymbol] == nil }.prefix(8)
        for ref in missing {
            var g = URLComponents(); g.scheme = "https"; g.host = "api.gateio.ws"; g.path = "/api/v4/spot/tickers"
            g.queryItems = [URLQueryItem(name: "currency_pair", value: ref.gatePair)]
            guard let gu = g.url else { continue }
            let t = now()
            let gs = DataSourceSpec<[String: Quote]>(id: "quotes.gate." + ref.code, endpoints: [DataSourceEndpoint(name: "gate", url: gu, timeout: 5)]) { data, _, _ in
                let d = QuoteParse.gate(data, now: t); return d.isEmpty ? nil : d
            }
            let gr = await client.fetch(gs, force: true)
            if gr.ok, let q = gr.value?[ref.binanceSymbol] { byCode[ref.binanceSymbol] = q; failed = false } else if client.status(gs.id).phase == .busy { limited = true }
        }
        var out: [String: Quote] = [:]
        for ref in refs { if var q = byCode[ref.binanceSymbol] { q.ref = ref; out[ref.id] = q } }
        return QuoteBatch(quotes: out, failed: failed && out.count < refs.count, rateLimited: limited)
    }

    // MARK: 搜代码

    /// 腾讯 smartbox：中文名、拼音首字母、代码、英文名。返回排好序、够像的前几个
    public func search(_ term: String, limit: Int = 3) async -> [QuoteHit] {
        let q = term.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        var c = URLComponents(); c.scheme = "https"; c.host = "smartbox.gtimg.cn"; c.path = "/s3/"
        c.queryItems = [URLQueryItem(name: "v", value: "2"), URLQueryItem(name: "t", value: "all"), URLQueryItem(name: "q", value: q)]
        guard let url = c.url else { return [] }
        let spec = DataSourceSpec<[QuoteHit]>(id: "quotes.search." + Self.tag([q.lowercased()]), endpoints: [DataSourceEndpoint(name: "tencent", url: url, timeout: 4)]) { _, text, _ in
            text.map(QuoteParse.smartbox)
        }
        let r = await client.fetch(spec, force: true)
        guard r.ok, let hits = r.value else { return [] }
        return Array(QuoteParse.rank(hits, query: q).filter { QuoteParse.plausible($0, query: q) }.prefix(limit))
    }

    // MARK: 走势线

    public enum SeriesKind: Sendable { case intraday, daily }

    public func points(_ ref: QuoteRef, _ kind: SeriesKind) async -> [Double] {
        let key = ref.id + (kind == .intraday ? "#i" : "#d")
        let ttl: TimeInterval = kind == .intraday ? 60 : 3600
        lock.lock(); let hit = series[key]; lock.unlock()
        if let hit, now().timeIntervalSince(hit.at) < ttl { return hit.points }
        let pts = await loadSeries(ref, kind)
        if !pts.isEmpty { lock.lock(); series[key] = (pts, now()); lock.unlock() }
        return pts.isEmpty ? (hit?.points ?? []) : pts
    }

    private func loadSeries(_ ref: QuoteRef, _ kind: SeriesKind) async -> [Double] {
        if ref.market.isStock {
            var c = URLComponents(); c.scheme = "https"; c.host = "web.ifzq.gtimg.cn"
            if kind == .intraday {
                c.path = ref.market == .us ? "/appstock/app/UsMinute/query" : "/appstock/app/minute/query"
                c.queryItems = [URLQueryItem(name: "code", value: ref.code)]
            } else {
                c.path = "/appstock/app/fqkline/get"
                c.percentEncodedQuery = "param=\(ref.code),day,,,30,qfq"
            }
            guard let url = c.url else { return [] }
            let spec = DataSourceSpec<[Double]>(id: "quotes.series." + ref.id + (kind == .intraday ? "#i" : "#d"), endpoints: [DataSourceEndpoint(name: "tencent", url: url, timeout: 3)]) { data, _, _ in
                let p = kind == .intraday ? QuoteParse.tencentMinute(data, code: ref.code) : QuoteParse.tencentKline(data, code: ref.code)
                return p.count >= 2 ? p : nil
            }
            let r = await client.fetch(spec, force: true)
            return r.ok ? (r.value ?? []) : []
        }
        let interval = kind == .intraday ? "1h" : "1d", limit = kind == .intraday ? "24" : "30"
        var b = URLComponents(); b.scheme = "https"; b.host = "data-api.binance.vision"; b.path = "/api/v3/klines"
        b.queryItems = [URLQueryItem(name: "symbol", value: ref.binanceSymbol), URLQueryItem(name: "interval", value: interval), URLQueryItem(name: "limit", value: limit)]
        var g = URLComponents(); g.scheme = "https"; g.host = "api.gateio.ws"; g.path = "/api/v4/spot/candlesticks"
        g.queryItems = [URLQueryItem(name: "currency_pair", value: ref.gatePair), URLQueryItem(name: "interval", value: interval), URLQueryItem(name: "limit", value: limit)]
        guard let bu = b.url, let gu = g.url else { return [] }
        let spec = DataSourceSpec<[Double]>(id: "quotes.series." + ref.id + (kind == .intraday ? "#i" : "#d"), endpoints: [
            DataSourceEndpoint(name: "binance", url: bu, timeout: 3), DataSourceEndpoint(name: "gate", url: gu, timeout: 3)]) { data, _, ep in
            let p = ep.name == "binance" ? QuoteParse.binanceKlines(data) : QuoteParse.gateCandles(data)
            return p.count >= 2 ? p : nil
        }
        let r = await client.fetch(spec, force: true)
        return r.ok ? (r.value ?? []) : []
    }

    // MARK: 币的交易对核对（每天最多一次，后台）

    public func listingSymbols() -> Set<String>? {
        lock.lock(); let l = listing; lock.unlock()
        return l?.entry.map { Set($0.value) }
    }

    /// 缓存超过一天就在后台拉一次币安 `ticker/price`（约 160 KB）；调用方不等它
    public func refreshListingIfDue() {
        let dir = directory ?? AppIdentity.supportDirectory()
        lock.lock()
        if listing == nil { let c = DataSourceCache<[String]>.json(file: dir.appendingPathComponent("quotes-listing.json")); c.load(); listing = c }
        let cache = listing!
        lock.unlock()
        if let e = cache.entry, now().timeIntervalSince(e.fetchedAt) < 24 * 3600 { return }
        guard let url = URL(string: "https://data-api.binance.vision/api/v3/ticker/price") else { return }
        let spec = DataSourceSpec<[String]>(id: "quotes.listing", endpoints: [DataSourceEndpoint(name: "binance", url: url, timeout: 8)], cache: cache, maxAge: 24 * 3600) { data, _, _ in
            QuoteParse.binanceListing(data)
        }
        Task.detached(priority: .utility) { [client] in _ = await client.fetch(spec) }
    }

    /// 币安上有这个交易对吗（还没核对过 = 当作有）
    public func listed(_ symbol: String) -> Bool { listingSymbols().map { $0.contains(symbol) } ?? true }

    // MARK: 自选与到价（本机列表）

    @discardableResult
    public func add(_ ref: QuoteRef, name: String? = nil) -> Bool {
        var added = false
        watch.update { list in
            guard !list.contains(where: { $0.id == ref.id }) else { return }
            let inMenu = list.filter { $0.inMenu == true }.count < 5
            list.append(WatchItem(ref: ref, note: nil, inMenu: inMenu))
            added = true
        }
        if let name, ref.market.isStock { names.update { if !$0.contains(where: { $0.id == ref.id }) { $0.append(KnownName(ref: ref, name: name)) } } }
        return added
    }

    public func remove(_ ref: QuoteRef) {
        watch.update { $0.removeAll { $0.id == ref.id } }
        alerts.update { $0.removeAll { $0.market == ref.market.rawValue && $0.code == ref.code } }
        lock.lock(); triggers = triggers.filter { id, _ in alerts.load().contains { $0.id == id } }; lock.unlock()
    }

    public func moveToTop(_ ref: QuoteRef) {
        watch.update { list in
            guard let i = list.firstIndex(where: { $0.id == ref.id }), i > 0 else { return }
            list.insert(list.remove(at: i), at: 0)
        }
    }

    public func contains(_ ref: QuoteRef) -> Bool { watch.load().contains { $0.id == ref.id } }

    /// 加一条到价提醒；方向按「目标价在现价哪一侧」定，不知道现价时两个方向都算
    @discardableResult
    public func addAlert(_ ref: QuoteRef, level: Double, currentPrice: Double?) -> AlertRule? {
        guard level > 0, level.isFinite else { return nil }
        let dir = currentPrice.map { level >= $0 ? "up" : "down" } ?? "either"
        let rule = AlertRule(ref: ref, level: level, direction: dir)
        alerts.update { list in
            list.removeAll { $0.market == rule.market && $0.code == rule.code && $0.level == level }
            list.append(rule)
        }
        return rule
    }

    /// 重新打开一条已经响过的提醒
    public func rearm(_ id: String) {
        alerts.update { list in if let i = list.firstIndex(where: { $0.id == id }) { list[i].armed = true } }
        lock.lock(); triggers[id] = nil; lock.unlock()
    }

    /// 用最新报价喂到价判定；穿越一次就响一次，响完这条变成未打开（要用户重新打开）
    public func evaluateAlerts(with quotes: [String: Quote], at time: Date? = nil) {
        let t = time ?? now()
        var fired: [(AlertRule, Quote)] = []
        for rule in alerts.load() where rule.armed {
            guard let ref = rule.ref, let q = quotes[ref.id] else { continue }
            lock.lock()
            var trig = triggers[rule.id] ?? ThresholdTrigger(level: rule.level, direction: rule.triggerDirection, debounce: 20)
            trig.feed(q.price, at: t)
            let fire = trig.fire(now: t, calendar: .current)
            triggers[rule.id] = fire ? nil : trig
            lock.unlock()
            if fire { fired.append((rule, q)) }
        }
        for (rule, q) in fired {
            alerts.update { list in if let i = list.firstIndex(where: { $0.id == rule.id }) { list[i].armed = false } }
            onAlert?(rule, q)
        }
    }

    // MARK: 轮询

    /// 此刻要轮询哪些标的：面板 / 下拉可见 = 整张自选 + 提醒；不可见 = 只有提醒要用的
    public func pollRefs(visible: Bool) -> [QuoteRef] {
        var refs = visible ? watchRefs : []
        refs += armedAlerts.compactMap(\.ref)
        return Array(Dictionary(grouping: refs, by: \.id).values.compactMap(\.first))
    }

    public func needsPolling(visible: Bool) -> Bool { !pollRefs(visible: visible).isEmpty }

    /// 一轮轮询：取、记簿、判到价。没有要取的 = 零请求
    @discardableResult
    public func poll(visible: Bool) async -> QuoteBatch? {
        let refs = pollRefs(visible: visible)
        guard !refs.isEmpty else { return nil }
        let batch = await fetch(refs)
        evaluateAlerts(with: batch.quotes)
        return batch
    }

    /// 簿里没有或太旧的先补一次（面板 / 下拉刚打开时用；休市的标的旧一点没关系）
    public func ensureFresh(_ refs: [QuoteRef], holidays: HolidayTable) async {
        let t = now()
        let stale = refs.filter { ref in
            guard let c = cached(ref) else { return true }
            let open = MarketClock.phase(c.quote, now: t, holidays: holidays) == .open
            return t.timeIntervalSince(c.at) > (open ? 4 : 600)
        }
        guard !stale.isEmpty else { return }
        let b = await fetch(stale)
        evaluateAlerts(with: b.quotes)
    }
}
