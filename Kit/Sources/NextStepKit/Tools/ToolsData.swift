import Foundation

// 0.20.0：汇率与节假日数据。内置快照兜底，运行时每天后台拉一次覆盖。
// 联网只拉公共数据表（不带任何用户内容）；失败静默，继续用上一份。

// MARK: - 汇率

public struct RateTable: Equatable, Sendable {
    /// 数据日期 yyyy-MM-dd（各币种里最新的一天）
    public var date: String
    /// 每 1 美元合多少该币种
    public var rates: [String: Double]
    /// frankfurter / fawazahmed0 / bundled
    public var source: String
    public init(date: String, rates: [String: Double], source: String) { self.date = date; self.rates = rates; self.source = source }

    public static let bundled = RateTable(date: ToolsFallbackData.ratesDate, rates: ToolsFallbackData.rates, source: "bundled")

    public func rate(from: String, to: String) -> Double? {
        guard let a = rates[from.uppercased()], let b = rates[to.uppercased()], a > 0 else { return nil }
        return b / a
    }

    /// 数据日期距今几天（按本机时区的日历日）
    public func ageDays(now: Date, calendar: Calendar) -> Int? {
        guard let d = Fmt.parseYMD(date, calendar) else { return nil }
        return calendar.dateComponents([.day], from: d, to: calendar.startOfDay(for: now)).day
    }

    /// 超过 3 天没更新算「可能过时」
    public func isStale(now: Date, calendar: Calendar) -> Bool { (ageDays(now: now, calendar: calendar) ?? 0) > 3 }

    /// Frankfurter：v2（`[{"date","base","quote","rate"}]`）或 v1（`{"base","date","rates":{}}`）。基准统一换成 USD。
    public static func parseFrankfurter(_ data: Data) -> RateTable? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
        var base = "USD"
        var date = ""
        var per: [String: Double] = [:]
        if let arr = obj as? [[String: Any]] {
            for e in arr {
                guard let q = e["quote"] as? String, let r = (e["rate"] as? NSNumber)?.doubleValue, r > 0 else { continue }
                per[q.uppercased()] = r
                if let b = e["base"] as? String { base = b.uppercased() }
                if let d = e["date"] as? String, d > date { date = d }
            }
        } else if let dict = obj as? [String: Any], let rs = dict["rates"] as? [String: Any] {
            base = (dict["base"] as? String)?.uppercased() ?? "USD"
            date = dict["date"] as? String ?? ""
            for (k, v) in rs { if let r = (v as? NSNumber)?.doubleValue, r > 0 { per[k.uppercased()] = r } }
        }
        return finish(base: base, date: date, per: per, source: "frankfurter")
    }

    /// fawazahmed0/currency-api：`{"date":"…","usd":{"cny":6.66,…}}`（键是基准币种小写）
    public static func parseFawaz(_ data: Data) -> RateTable? {
        guard let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let date = dict["date"] as? String,
              let (k, v) = dict.first(where: { $0.value is [String: Any] }), let rs = v as? [String: Any] else { return nil }
        var per: [String: Double] = [:]
        for (c, x) in rs { if let r = (x as? NSNumber)?.doubleValue, r > 0, c.count == 3 { per[c.uppercased()] = r } }
        return finish(base: k.uppercased(), date: date, per: per, source: "fawazahmed0")
    }

    private static func finish(base: String, date: String, per: [String: Double], source: String) -> RateTable? {
        var rates = per
        rates[base] = 1
        // 至少要有人民币和美元，且日期像样，才算一份可用的表
        guard date.count == 10, let cny = rates["CNY"], cny > 0, rates["USD"] != nil, rates.count >= 10 else { return nil }
        if base != "USD" {
            guard let u = rates["USD"], u > 0 else { return nil }
            rates = rates.mapValues { $0 / u }
        }
        return RateTable(date: date, rates: rates, source: source)
    }
}

// MARK: - 节假日

public struct HolidayTable: Equatable, Sendable {
    public struct Day: Equatable, Sendable {
        public let name: String
        public let date: String     // yyyy-MM-dd
        public let isOff: Bool      // true 放假，false 调休上班
    }
    /// 一个节日连续放的几天
    public struct Period: Equatable, Sendable {
        public let name: String
        public let start: String
        public let end: String
        public let days: Int
        /// 为这个节日调休上班的日子
        public let workdays: [String]
    }

    public var days: [String: Day]
    public var years: Set<Int>
    public init(days: [String: Day], years: Set<Int>) { self.days = days; self.years = years }

    public static let bundled = HolidayTable.fromLines(ToolsFallbackData.holidayLines)

    static func fromLines(_ text: String) -> HolidayTable {
        var days: [String: Day] = [:]
        var years = Set<Int>()
        for line in text.split(separator: "\n") {
            let p = line.split(separator: "|").map(String.init)
            guard p.count == 3, p[1].count == 10, let y = Int(p[1].prefix(4)) else { continue }
            days[p[1]] = Day(name: p[0], date: p[1], isOff: p[2] == "1")
            years.insert(y)
        }
        return HolidayTable(days: days, years: years)
    }

    /// holiday-cn：`{"year":2026,"days":[{"name","date","isOffDay"}]}`
    public static func parseHolidayCN(_ data: Data) -> (year: Int, days: [Day])? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let year = obj["year"] as? Int,
              let arr = obj["days"] as? [[String: Any]], !arr.isEmpty else { return nil }
        let days = arr.compactMap { e -> Day? in
            guard let n = e["name"] as? String, let d = e["date"] as? String, d.count == 10, let off = e["isOffDay"] as? Bool else { return nil }
            return Day(name: n, date: d, isOff: off)
        }
        return days.isEmpty ? nil : (year, days)
    }

    public func merging(year: Int, days new: [Day]) -> HolidayTable {
        var out = self
        out.days = days.filter { !$0.key.hasPrefix(String(format: "%04d-", year)) }
        for d in new { out.days[d.date] = d }
        out.years.insert(year)
        return out
    }

    public func hasYear(_ y: Int) -> Bool { years.contains(y) }

    /// 这一天上不上班：有数据按数据（调休上班的周末算上班），没有数据只看周末
    public func isWorkday(_ date: Date, calendar: Calendar) -> Bool {
        let key = Fmt.ymd(date, calendar)
        let wd = calendar.component(.weekday, from: date)
        let weekend = wd == 1 || wd == 7
        if let d = days[key] { return !d.isOff }
        return !weekend
    }

    /// 某一年所有节日的连续放假段，按开始日期排序
    public func periods(year: Int, calendar: Calendar) -> [Period] {
        let prefix = String(format: "%04d-", year)
        let year = days.values.filter { $0.date.hasPrefix(prefix) }
        var out: [Period] = []
        for name in Set(year.map(\.name)) {
            let off = year.filter { $0.name == name && $0.isOff }.map(\.date).sorted()
            let work = year.filter { $0.name == name && !$0.isOff }.map(\.date).sorted()
            guard let first = off.first, let last = off.last else { continue }
            // 春节等跨 10 天以内连续；拆成连续段（极少出现一个名字两段，这里按间隔 > 1 天切）
            var seg: [String] = [first]
            var segs: [[String]] = []
            for d in off.dropFirst() {
                if let prev = seg.last, let a = Fmt.parseYMD(prev, calendar), let b = Fmt.parseYMD(d, calendar),
                   calendar.dateComponents([.day], from: a, to: b).day == 1 { seg.append(d) } else { segs.append(seg); seg = [d] }
            }
            segs.append(seg)
            _ = last
            for s in segs { out.append(Period(name: name, start: s.first!, end: s.last!, days: s.count, workdays: work)) }
        }
        return out.sorted { $0.start < $1.start }
    }
}

// MARK: - 后台更新

public protocol ToolsFetching: Sendable {
    func data(from url: URL) async throws -> Data
}

/// 老接口的真实现：转给底座的传输层（GET、15 s、`reloadIgnoringLocalCacheData`、必须 200）。没有人直接用 `URLSession`
public struct URLSessionToolsFetcher: ToolsFetching {
    public init() {}
    public func data(from url: URL) async throws -> Data {
        let req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        let r = try await URLSessionTransport().send(req)
        guard r.status == 200 else { throw URLError(.badServerResponse) }
        return r.data
    }
}

/// 把老的 `ToolsFetching`（单测里的假实现）接到底座的传输层
struct ToolsFetchingTransport: DataTransport {
    let fetcher: ToolsFetching
    func send(_ request: URLRequest) async throws -> DataResponse {
        guard let url = request.url else { throw URLError(.badURL) }
        return DataResponse(data: try await fetcher.data(from: url), status: 200)
    }
}

public enum ToolsFetchResult: String, Sendable { case ok, fail, skipped }

/// 汇率与节假日的缓存和每日更新。读（rates / holidays）随时可调；更新全在后台，失败静默。
/// 0.36.0：联网改走底座的数据源层（`DataSourceClient`）：主备顺序、缓存文件、内置兜底、每天一次都不变，多了熔断与限流退避。
public final class ToolsDataService: @unchecked Sendable {
    public static let shared = ToolsDataService()
    public static let ratesURLs: [(String, URL)] = [
        ("frankfurter", URL(string: "https://api.frankfurter.dev/v2/rates?base=USD")!),
        ("fawazahmed0", URL(string: "https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@latest/v1/currencies/usd.json")!),
    ]
    public static func holidayURL(year: Int) -> URL { URL(string: "https://cdn.jsdelivr.net/gh/NateScarlet/holiday-cn@master/\(year).json")! }
    /// 距上次成功更新多久之内不再拉
    public static let interval: TimeInterval = 20 * 3600

    private let lock = NSLock()
    private var _rates: RateTable = .bundled
    private var _holidays: HolidayTable = .bundled
    private var lastRates: Date?
    private var lastHolidays: Date?
    private var running = false
    private var directory: URL?
    private let client: DataSourceClient

    /// 汇率：`tools-rates.json`（老格式 `{date, source, rates, fetchedAt}`）。节假日：`tools-holidays.json`（`{lines, fetchedAt}`）
    private let ratesCache = DataSourceCache<RateTable>(file: nil, encode: { t, at, _ in
        try? JSONSerialization.data(withJSONObject: ["date": t.date, "source": t.source, "rates": t.rates, "fetchedAt": at.timeIntervalSince1970] as [String: Any])
    }, decode: { d in
        guard let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], let date = obj["date"] as? String, let src = obj["source"] as? String,
              let rs = obj["rates"] as? [String: Double], let t = obj["fetchedAt"] as? Double, rs["CNY"] != nil else { return nil }
        return .init(value: RateTable(date: date, rates: rs, source: src), fetchedAt: Date(timeIntervalSince1970: t), source: src)
    })
    private let holidaysCache = DataSourceCache<HolidayTable>(file: nil, encode: { t, at, _ in
        let lines = t.days.values.sorted { $0.date < $1.date }.map { "\($0.name)|\($0.date)|\($0.isOff ? 1 : 0)" }.joined(separator: "\n")
        return try? JSONSerialization.data(withJSONObject: ["lines": lines, "fetchedAt": at.timeIntervalSince1970] as [String: Any])
    }, decode: { d in
        guard let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], let lines = obj["lines"] as? String, let t = obj["fetchedAt"] as? Double else { return nil }
        let table = HolidayTable.fromLines(lines)
        guard !table.days.isEmpty else { return nil }
        return .init(value: table, fetchedAt: Date(timeIntervalSince1970: t), source: "")
    })

    /// directory = nil 时只在内存里（单测）。fetcher = nil 用真实网络（底座的传输层）
    public init(directory: URL? = nil, fetcher: ToolsFetching? = nil, client: DataSourceClient? = nil) {
        self.directory = directory
        self.client = client ?? DataSourceClient(transport: fetcher.map(ToolsFetchingTransport.init) ?? URLSessionTransport())
        load()
    }

    /// App 启动时调一次：指定缓存目录并读回上次存的数据
    public func attach(directory dir: URL) {
        lock.lock(); directory = dir; lock.unlock()
        load()
    }

    public var rates: RateTable { lock.lock(); defer { lock.unlock() }; return _rates }
    public var holidays: HolidayTable { lock.lock(); defer { lock.unlock() }; return _holidays }
    /// 最近一次取数的状态（给界面报「数据源繁忙」之类）
    public var ratesStatus: DataSourceStatus { client.status("tools.rates") }
    public var holidaysStatus: DataSourceStatus { client.status("tools.holidays") }
    /// 到目前为止真正发出去的请求数
    public var requestCount: Int { client.requestCount }

    // MARK: 持久化

    private func load() {
        lock.lock(); defer { lock.unlock() }
        ratesCache.attach(file: directory?.appendingPathComponent("tools-rates.json"))
        holidaysCache.attach(file: directory?.appendingPathComponent("tools-holidays.json"))
        if let e = ratesCache.entry { _rates = e.value; lastRates = e.fetchedAt }
        if let e = holidaysCache.entry {
            // 内置的年份也保留：缓存里没有的年份用内置
            var merged = HolidayTable.bundled
            for y in e.value.years { merged = merged.merging(year: y, days: e.value.days.values.filter { $0.date.hasPrefix(String(format: "%04d-", y)) }) }
            _holidays = merged
            lastHolidays = e.fetchedAt
        }
    }

    // MARK: 更新

    /// 距上次成功不到 20 小时就什么都不做。**只有对应的小工具加载了才联网**：汇率要 `.fx`，节假日要 `.holiday` 或 `.date`（算工作日要用）；
    /// 一个都没加载就一个请求都不发。全在后台任务里跑；`onRates` 回调拉汇率的结果与数据源（遥测用，不含数字）。
    /// 返回有没有真的排了一次更新。
    @discardableResult
    public func refreshIfDue(now: Date = Date(), force: Bool = false, enabled: Set<ToolPlugin>, onRates: (@Sendable (ToolsFetchResult, String) -> Void)? = nil, done: (@Sendable () -> Void)? = nil) -> Bool {
        let wantRates = enabled.contains(.fx), wantHolidays = enabled.contains(.holiday) || enabled.contains(.date) || enabled.contains(.quotes)
        guard wantRates || wantHolidays else { return false }
        lock.lock()
        if running { lock.unlock(); return false }
        let needRates = wantRates && (force || lastRates.map { now.timeIntervalSince($0) > Self.interval } ?? true)
        let needHolidays = wantHolidays && (force || lastHolidays.map { now.timeIntervalSince($0) > Self.interval } ?? true)
        guard needRates || needHolidays else { lock.unlock(); return false }
        running = true
        lock.unlock()
        Task.detached(priority: .utility) { [self] in
            if needRates { await refreshRates(now: now, onRates: onRates) }
            if needHolidays { await refreshHolidays(now: now) }
            lock.lock(); running = false; lock.unlock()
            done?()
        }
        return true
    }

    func refreshRates(now: Date, onRates: (@Sendable (ToolsFetchResult, String) -> Void)?) async {
        let spec = DataSourceSpec<RateTable>(id: "tools.rates", endpoints: Self.ratesURLs.map { DataSourceEndpoint(name: $0.0, url: $0.1) }) { data, _, ep in
            ep.name == "frankfurter" ? RateTable.parseFrankfurter(data) : RateTable.parseFawaz(data)
        }
        let r = await client.fetch(spec, force: true)
        guard let table = r.value, r.ok, let source = r.source else { onRates?(.fail, "none"); return }
        lock.lock()
        // 新表缺的币种用旧表补（Frankfurter 的币种比兜底表多，反过来 fawaz 可能少）
        var merged = table
        for (k, v) in _rates.rates where merged.rates[k] == nil { merged.rates[k] = v }
        _rates = merged
        lastRates = now
        lock.unlock()
        ratesCache.store(merged, at: now, source: source)
        onRates?(.ok, source)
    }

    func refreshHolidays(now: Date) async {
        let cal = Calendar(identifier: .gregorian)
        let year = cal.component(.year, from: now)
        var any = false
        for y in [year, year + 1] {
            let spec = DataSourceSpec<HolidayYear>(id: "tools.holidays.\(y)", endpoints: [DataSourceEndpoint(name: "holiday-cn", url: Self.holidayURL(year: y))]) { data, _, _ in
                HolidayTable.parseHolidayCN(data).map { HolidayYear(year: $0.year, days: $0.days) }
            }
            let r = await client.fetch(spec, force: true)
            guard r.ok, let parsed = r.value else { continue }
            lock.lock(); _holidays = _holidays.merging(year: parsed.year, days: parsed.days); lock.unlock()
            any = true
        }
        if any {
            lock.lock(); lastHolidays = now; let snapshot = _holidays; lock.unlock()
            holidaysCache.store(snapshot, at: now, source: "holiday-cn")
        }
    }
}

struct HolidayYear: Sendable { var year: Int; var days: [HolidayTable.Day] }
