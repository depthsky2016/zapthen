import Foundation

// 0.36.0（卡 36）底座 B8 前半：数据源层。
// 以前联网各写各的 `URLSession.shared`：只有汇率 / 节假日（`ToolsDataService`）有主备和磁盘缓存，没有熔断、退避、自定义请求头，也没有统一的失败说法。
// 现在一个数据源 = 一份 `DataSourceSpec`（几个源按顺序、怎么解析、缓存放哪），`DataSourceClient.fetch` 统一做：
//   - 请求头、UA、Referer、响应编码（含 GBK）可配；
//   - 多个源按顺序试，失败切备源；连续失败熔断，冷却后放一次试探请求，成功即恢复；
//   - 429 / 418 / 403 立刻拉长（60 秒起、翻倍、封顶 30 分钟，认 Retry-After），期间不再打这个源；
//   - 内存 + 磁盘缓存带取得时间；解析不成功的数据不会覆盖好缓存；
//   - 同一个数据源在途时只发一次（单飞）；
//   - 对外报「当前用的是哪个源 / 最后一次成功 / 失败原因 / 什么时候再试」。
// 模块只许走这里联网（`foundation_guard`：模块代码不许直接 `URLSession.shared`）。

// MARK: 传输层（可注入，单测用假 URL 协议或假传输）

public struct DataResponse: Sendable {
    public var data: Data
    public var status: Int
    public var headers: [String: String]
    public init(data: Data, status: Int, headers: [String: String] = [:]) { self.data = data; self.status = status; self.headers = headers }
}

public protocol DataTransport: Sendable {
    func send(_ request: URLRequest) async throws -> DataResponse
}

/// 真传输：URLSession（默认 `.shared`，和 0.35 之前一样；单测传一个挂了 URLProtocol 桩的 session）
public struct URLSessionTransport: DataTransport {
    private let session: URLSession
    public init(session: URLSession = .shared) { self.session = session }
    public func send(_ request: URLRequest) async throws -> DataResponse {
        let (d, resp) = try await session.data(for: request)
        guard let http = resp as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        var headers: [String: String] = [:]
        for (k, v) in http.allHeaderFields { if let k = k as? String, let v = v as? String { headers[k.lowercased()] = v } }
        return DataResponse(data: d, status: http.statusCode, headers: headers)
    }
}

// MARK: 响应编码

public enum DataEncoding: String, Sendable {
    case utf8, gb18030, latin1
    public func decode(_ data: Data) -> String? {
        switch self {
        case .utf8: return String(data: data, encoding: .utf8)
        case .latin1: return String(data: data, encoding: .isoLatin1)
        case .gb18030:
            let enc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
            return String(data: data, encoding: String.Encoding(rawValue: enc))
        }
    }
}

// MARK: 一个源

public struct DataSourceEndpoint: Sendable {
    public var name: String
    public var url: URL
    /// 额外的请求头（UA、Referer…）；空 = 什么都不加，和老的汇率请求一样
    public var headers: [String: String]
    public var encoding: DataEncoding
    public var timeout: TimeInterval
    public init(name: String, url: URL, headers: [String: String] = [:], encoding: DataEncoding = .utf8, timeout: TimeInterval = 15) {
        self.name = name; self.url = url; self.headers = headers; self.encoding = encoding; self.timeout = timeout
    }
    var key: String { name + "@" + (url.host ?? "") }
}

// MARK: 缓存（内存 + 磁盘，带取得时间）

public final class DataSourceCache<Value: Sendable>: @unchecked Sendable {
    public struct Entry: Sendable { public var value: Value; public var fetchedAt: Date; public var source: String }

    public typealias Encode = @Sendable (Value, Date, String) -> Data?
    public typealias Decode = @Sendable (Data) -> Entry?

    private let lock = NSLock()
    private var file: URL?
    private let encode: Encode
    private let decode: Decode
    private var memory: Entry?

    /// file = nil 只在内存里（单测）
    public init(file: URL?, encode: @escaping Encode, decode: @escaping Decode) { self.file = file; self.encode = encode; self.decode = decode }

    public var entry: Entry? { lock.lock(); defer { lock.unlock() }; return memory }
    public var fileURL: URL? { lock.lock(); defer { lock.unlock() }; return file }

    /// 换缓存文件（App 启动时指定目录）并读回；读不出来（不存在、坏了）就保持原样，**不动磁盘上的文件**
    public func attach(file newFile: URL?) {
        lock.lock(); file = newFile; lock.unlock()
        load()
    }

    @discardableResult
    public func load() -> Entry? {
        lock.lock(); defer { lock.unlock() }
        guard let f = file, let d = try? Data(contentsOf: f), let e = decode(d) else { return nil }
        memory = e
        return e
    }

    /// 存一份新的（调用方保证它是解析成功的好数据）
    public func store(_ value: Value, at date: Date, source: String) {
        lock.lock(); defer { lock.unlock() }
        memory = Entry(value: value, fetchedAt: date, source: source)
        guard let f = file, let d = encode(value, date, source) else { return }
        try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: f, options: .atomic)
    }

    /// Codable 的值：`{"fetchedAt":…, "source":…, "value":…}`
    public static func json(file: URL?) -> DataSourceCache<Value> where Value: Codable {
        DataSourceCache(file: file,
            encode: { v, t, s in try? JSONEncoder().encode(CacheEnvelope(fetchedAt: t.timeIntervalSince1970, source: s, value: v)) },
            decode: { d in (try? JSONDecoder().decode(CacheEnvelope<Value>.self, from: d)).map { Entry(value: $0.value, fetchedAt: Date(timeIntervalSince1970: $0.fetchedAt), source: $0.source) } })
    }
}

private struct CacheEnvelope<Value: Codable & Sendable>: Codable, Sendable { var fetchedAt: Double; var source: String; var value: Value }

// MARK: 一份数据源声明

public struct DataSourceSpec<Value: Sendable>: Sendable {
    public var id: String
    public var endpoints: [DataSourceEndpoint]
    /// 把响应变成值；返回 nil = 这份数据不能用（当作失败，切下一个源，不覆盖缓存）。参数：原始字节、按该源编码解出的文字、是哪个源
    public var parse: @Sendable (Data, String?, DataSourceEndpoint) -> Value?
    public var cache: DataSourceCache<Value>?
    /// 缓存多新算「还新鲜」：新鲜就不发请求（`force` 除外）
    public var maxAge: TimeInterval
    /// 存缓存之前合并：新值缺的东西用旧值补（汇率：新表币种比兜底表少时）
    public var merge: (@Sendable (Value, Value?) -> Value)?

    public init(id: String, endpoints: [DataSourceEndpoint], cache: DataSourceCache<Value>? = nil, maxAge: TimeInterval = 0,
                merge: (@Sendable (Value, Value?) -> Value)? = nil, parse: @escaping @Sendable (Data, String?, DataSourceEndpoint) -> Value?) {
        self.id = id; self.endpoints = endpoints; self.cache = cache; self.maxAge = maxAge; self.merge = merge; self.parse = parse
    }
}

// MARK: 结果与状态

public enum DataSourceFailure: String, Sendable {
    /// 连不上 / 超时
    case network
    /// 非 200
    case status
    /// 429 / 418 / 403：被限流
    case rateLimited
    /// 200 但解析不出
    case badData
    /// 所有源都在熔断冷却里，没发请求
    case circuitOpen
}

public struct DataFetchResult<Value: Sendable>: Sendable {
    public var value: Value?
    /// 这份值来自哪个源（缓存里的是当时取到的源）
    public var source: String?
    public var fetchedAt: Date?
    public var fromCache: Bool
    /// 这一次取数失败的原因（取到了新数据 = nil；失败但有旧缓存时 value 仍是旧缓存）
    public var failure: DataSourceFailure?
    public var ok: Bool { failure == nil && value != nil }
}

/// 给界面显示「数据源繁忙」之类用
public struct DataSourceStatus: Equatable, Sendable {
    public enum Phase: String, Sendable { case idle, ok, busy, failing }
    public var id: String
    public var phase: Phase = .idle
    /// 最近一次成功用的是哪个源
    public var currentSource: String?
    public var lastSuccess: Date?
    public var lastFailure: DataSourceFailure?
    /// 被限流 / 熔断时，最早什么时候会再试
    public var retryAt: Date?

    /// 一句给用户看的话；正常时 nil
    public var message: String? {
        switch phase {
        case .busy: L("数据源繁忙，稍后自动重试")
        case .failing: L("暂时取不到数据")
        default: nil
        }
    }
}

// MARK: 客户端

public final class DataSourceClient: @unchecked Sendable {
    /// 给各模块共用的那一个（总账只有一本）
    public static let shared = DataSourceClient()

    public struct Policy: Sendable {
        /// 连续失败几次就熔断
        public var failureThreshold = 3
        /// 熔断冷却：30 秒起、翻倍、封顶 10 分钟
        public var breakerBase: TimeInterval = 30
        public var breakerCap: TimeInterval = 600
        /// 被限流（429 / 418 / 403）：60 秒起、翻倍、封顶 30 分钟
        public var rateLimitBase: TimeInterval = 60
        public var rateLimitCap: TimeInterval = 1800
        public init() {}
    }

    private struct Breaker {
        var failures = 0
        var opens = 0
        var openUntil: Date?
        var rateHits = 0
    }

    private let lock = NSLock()
    private let transport: DataTransport
    private let clock: @Sendable () -> Date
    public let policy: Policy
    private var breakers: [String: Breaker] = [:]
    private var inflight: [String: Task<Any, Never>] = [:]
    private var statuses: [String: DataSourceStatus] = [:]
    private var requests = 0

    public init(transport: DataTransport = URLSessionTransport(), policy: Policy = Policy(), clock: @escaping @Sendable () -> Date = { Date() }) {
        self.transport = transport; self.policy = policy; self.clock = clock
    }

    /// 到目前为止真正发出去的请求数（「没人用就零请求」的断言用）
    public var requestCount: Int { lock.lock(); defer { lock.unlock() }; return requests }
    public func status(_ id: String) -> DataSourceStatus { lock.lock(); defer { lock.unlock() }; return statuses[id] ?? DataSourceStatus(id: id) }

    /// 冷却时长序列（单测与 Python 复算对照）
    public static func backoff(base: TimeInterval, cap: TimeInterval, hits: Int) -> TimeInterval { min(cap, base * pow(2, Double(max(1, hits) - 1))) }

    public func fetch<V: Sendable>(_ spec: DataSourceSpec<V>, force: Bool = false) async -> DataFetchResult<V> {
        if !force, let c = spec.cache?.entry, clock().timeIntervalSince(c.fetchedAt) < spec.maxAge {
            return DataFetchResult(value: c.value, source: c.source, fetchedAt: c.fetchedAt, fromCache: true, failure: nil)
        }
        return (await joinOrStart(spec).value) as! DataFetchResult<V>
    }

    /// 同一个数据源在途时只发一次：已有在途任务就接着等它，没有才新开
    private func joinOrStart<V: Sendable>(_ spec: DataSourceSpec<V>) -> Task<Any, Never> {
        lock.lock(); defer { lock.unlock() }
        if let t = inflight[spec.id] { return t }
        let task = Task<Any, Never> { [self] in
            let r = await run(spec)
            finishInflight(spec.id)
            return r
        }
        inflight[spec.id] = task
        return task
    }

    private func finishInflight(_ id: String) { lock.lock(); inflight[id] = nil; lock.unlock() }
    private func countRequest() { lock.lock(); requests += 1; lock.unlock() }

    private func run<V: Sendable>(_ spec: DataSourceSpec<V>) async -> DataFetchResult<V> {
        var failure: DataSourceFailure?
        for ep in spec.endpoints {
            if isOpen(ep) { failure = failure ?? .circuitOpen; continue }
            var req = URLRequest(url: ep.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: ep.timeout)
            req.httpMethod = "GET"
            for (k, v) in ep.headers { req.setValue(v, forHTTPHeaderField: k) }
            countRequest()
            let resp: DataResponse
            do { resp = try await transport.send(req) } catch { record(ep, .network); failure = .network; continue }
            switch resp.status {
            case 200:
                guard let v = spec.parse(resp.data, ep.encoding.decode(resp.data), ep) else { record(ep, .badData); failure = .badData; continue }
                let merged = spec.merge?(v, spec.cache?.entry?.value) ?? v
                let now = clock()
                spec.cache?.store(merged, at: now, source: ep.name)
                recordSuccess(ep)
                // 成功了也报一下「哪个源还在冷却」（主源被限流、备源在用时，界面能说「主源繁忙」）
                let benched = spec.endpoints.compactMap { openUntil($0) }.min()
                setStatus(spec.id) { s in s.phase = .ok; s.currentSource = ep.name; s.lastSuccess = now; s.lastFailure = nil; s.retryAt = benched }
                return DataFetchResult(value: merged, source: ep.name, fetchedAt: now, fromCache: false, failure: nil)
            case 429, 418, 403:
                recordRateLimit(ep, retryAfter: resp.headers["retry-after"].flatMap(TimeInterval.init))
                failure = .rateLimited
            default:
                record(ep, .status); failure = .status
            }
        }
        let f = failure ?? .network
        let retry = spec.endpoints.compactMap { openUntil($0) }.min()
        let stale = spec.cache?.entry
        setStatus(spec.id) { s in
            s.lastFailure = f
            s.retryAt = retry
            s.phase = (f == .rateLimited || f == .circuitOpen || retry != nil) ? .busy : .failing
        }
        return DataFetchResult(value: stale?.value, source: stale?.source, fetchedAt: stale?.fetchedAt, fromCache: stale != nil, failure: f)
    }

    // MARK: 熔断 / 退避

    private func isOpen(_ ep: DataSourceEndpoint) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let until = breakers[ep.key]?.openUntil else { return false }
        return clock() < until          // 冷却过了：放一次试探请求（failures 还留着，试探失败立刻再熔断）
    }

    private func openUntil(_ ep: DataSourceEndpoint) -> Date? {
        lock.lock(); defer { lock.unlock() }
        guard let until = breakers[ep.key]?.openUntil, until > clock() else { return nil }
        return until
    }

    private func record(_ ep: DataSourceEndpoint, _ f: DataSourceFailure) {
        lock.lock(); defer { lock.unlock() }
        var b = breakers[ep.key] ?? Breaker()
        b.failures += 1
        if b.failures >= policy.failureThreshold {
            b.opens += 1
            b.openUntil = clock().addingTimeInterval(Self.backoff(base: policy.breakerBase, cap: policy.breakerCap, hits: b.opens))
        }
        breakers[ep.key] = b
    }

    private func recordRateLimit(_ ep: DataSourceEndpoint, retryAfter: TimeInterval?) {
        lock.lock(); defer { lock.unlock() }
        var b = breakers[ep.key] ?? Breaker()
        b.rateHits += 1
        let wait = max(retryAfter ?? 0, Self.backoff(base: policy.rateLimitBase, cap: policy.rateLimitCap, hits: b.rateHits))
        b.openUntil = clock().addingTimeInterval(wait)
        breakers[ep.key] = b
    }

    private func recordSuccess(_ ep: DataSourceEndpoint) {
        lock.lock(); defer { lock.unlock() }
        breakers[ep.key] = nil
    }

    private func setStatus(_ id: String, _ change: (inout DataSourceStatus) -> Void) {
        lock.lock(); defer { lock.unlock() }
        var s = statuses[id] ?? DataSourceStatus(id: id)
        change(&s)
        statuses[id] = s
    }
}
