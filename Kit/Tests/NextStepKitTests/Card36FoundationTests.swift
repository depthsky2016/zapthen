import XCTest
import SwiftUI
@testable import NextStepKit

// 0.36.0 卡 36「底座三：数据、调度与面板」六样接口的单测：数据源、调度订阅、口令提供者、插件钩子与设置展开块、列表容器、数据文件清单。
// 不联网：联网一律是 URLProtocol 桩或假传输；时间一律是假时钟。

// MARK: - URLProtocol 桩

final class StubURLProtocol: URLProtocol {
    struct Reply { var status = 200; var body = Data(); var headers: [String: String] = [:]; var delay: TimeInterval = 0; var error: Error? }
    nonisolated(unsafe) static var routes: [String: (URLRequest) -> Reply] = [:]
    nonisolated(unsafe) static var seen: [String: [URLRequest]] = [:]
    static let lock = NSLock()

    static func reset() { lock.lock(); routes = [:]; seen = [:]; lock.unlock() }
    static func route(_ host: String, _ f: @escaping (URLRequest) -> Reply) { lock.lock(); routes[host] = f; lock.unlock() }
    static func requests(_ host: String) -> [URLRequest] { lock.lock(); defer { lock.unlock() }; return seen[host] ?? [] }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let host = request.url?.host ?? ""
        Self.lock.lock(); Self.seen[host, default: []].append(request); let f = Self.routes[host]; Self.lock.unlock()
        let reply = f?(request) ?? Reply(status: 404)
        let go = { [self] in
            if let e = reply.error { client?.urlProtocol(self, didFailWithError: e); return }
            let resp = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)!
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: reply.body)
            client?.urlProtocolDidFinishLoading(self)
        }
        if reply.delay > 0 { DispatchQueue.global().asyncAfter(deadline: .now() + reply.delay, execute: go) } else { go() }
    }
    override func stopLoading() {}

    static func session() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: c)
    }
}

/// 假时钟（线程安全）
final class FakeClock: @unchecked Sendable {
    private let lock = NSLock()
    private var t: Date
    init(_ start: Date = Date(timeIntervalSince1970: 1_800_000_000)) { t = start }
    var now: Date { get { lock.lock(); defer { lock.unlock() }; return t } set { lock.lock(); t = newValue; lock.unlock() } }
    func advance(_ s: TimeInterval) { now = now.addingTimeInterval(s) }
}

// MARK: - A. 数据源

final class Card36DataSourceTests: XCTestCase {
    override func setUp() { StubURLProtocol.reset() }

    private func client(_ clock: FakeClock) -> DataSourceClient {
        DataSourceClient(transport: URLSessionTransport(session: StubURLProtocol.session()), clock: { clock.now })
    }
    private func spec(_ hosts: [String], cache: DataSourceCache<String>? = nil, maxAge: TimeInterval = 0, encoding: DataEncoding = .utf8,
                      headers: [String: String] = [:]) -> DataSourceSpec<String> {
        DataSourceSpec<String>(id: "t.\(hosts.joined())", endpoints: hosts.map { DataSourceEndpoint(name: $0, url: URL(string: "https://\($0)/q")!, headers: headers, encoding: encoding) },
                               cache: cache, maxAge: maxAge) { data, text, _ in
            guard let t = text, t.hasPrefix("OK") else { return nil }
            return t
        }
    }
    private func ok(_ s: String = "OK") -> StubURLProtocol.Reply { .init(body: Data(s.utf8)) }

    func testPrimaryFailsThenBackupAnswers() async {
        let clock = FakeClock()
        StubURLProtocol.route("a.test") { _ in .init(status: 500) }
        StubURLProtocol.route("b.test") { _ in self.ok("OK-b") }
        let c = client(clock)
        let r = await c.fetch(spec(["a.test", "b.test"]))
        XCTAssertEqual(r.value, "OK-b")
        XCTAssertEqual(r.source, "b.test")
        XCTAssertNil(r.failure)
        XCTAssertEqual(c.requestCount, 2)
        XCTAssertEqual(c.status("t.a.testb.test").currentSource, "b.test")
        XCTAssertEqual(c.status("t.a.testb.test").phase, .ok)
    }

    func testBreakerOpensAfterThreeFailuresAndRecovers() async {
        let clock = FakeClock()
        let primaryUp = LockedFlag(false)
        StubURLProtocol.route("a.test") { _ in primaryUp.value ? self.ok("OK-a") : .init(error: URLError(.cannotConnectToHost)) }
        StubURLProtocol.route("b.test") { _ in self.ok("OK-b") }
        let c = client(clock)
        let s = spec(["a.test", "b.test"])
        for _ in 0..<3 { _ = await c.fetch(s) }
        XCTAssertEqual(StubURLProtocol.requests("a.test").count, 3, "前三次每次都先试主源")
        _ = await c.fetch(s)
        XCTAssertEqual(StubURLProtocol.requests("a.test").count, 3, "第 4 次：主源熔断中，直接用备源")
        XCTAssertEqual(StubURLProtocol.requests("b.test").count, 4)
        clock.advance(31)                 // 冷却 30 秒过了：放一次试探
        primaryUp.value = true
        let r = await c.fetch(s)
        XCTAssertEqual(r.source, "a.test", "试探成功：恢复用主源")
        XCTAssertEqual(StubURLProtocol.requests("a.test").count, 4)
        _ = await c.fetch(s)
        XCTAssertEqual(StubURLProtocol.requests("a.test").count, 5, "恢复后每次都正常先试主源")
    }

    func testTrialFailureReopensImmediately() async {
        let clock = FakeClock()
        StubURLProtocol.route("a.test") { _ in .init(error: URLError(.timedOut)) }
        StubURLProtocol.route("b.test") { _ in self.ok("OK-b") }
        let c = client(clock)
        let s = spec(["a.test", "b.test"])
        for _ in 0..<3 { _ = await c.fetch(s) }
        clock.advance(31)
        _ = await c.fetch(s)                       // 试探失败
        XCTAssertEqual(StubURLProtocol.requests("a.test").count, 4)
        _ = await c.fetch(s)
        XCTAssertEqual(StubURLProtocol.requests("a.test").count, 4, "试探失败后立刻再熔断，冷却翻倍到 60 秒")
        clock.advance(45)
        _ = await c.fetch(s)
        XCTAssertEqual(StubURLProtocol.requests("a.test").count, 4, "45 秒还在 60 秒冷却里")
        clock.advance(20)
        _ = await c.fetch(s)
        XCTAssertEqual(StubURLProtocol.requests("a.test").count, 5)
    }

    func testRateLimitBacksOffExponentiallyAndHonorsRetryAfter() async {
        let clock = FakeClock()
        StubURLProtocol.route("a.test") { _ in .init(status: 429) }
        StubURLProtocol.route("b.test") { _ in self.ok("OK-b") }
        let c = client(clock)
        let s = spec(["a.test", "b.test"])
        let r = await c.fetch(s)
        XCTAssertEqual(r.source, "b.test", "429 立刻切备源")
        XCTAssertEqual(c.status(s.id).retryAt?.timeIntervalSince(clock.now), 60, "第一次限流：60 秒")
        clock.advance(30)
        _ = await c.fetch(s)
        XCTAssertEqual(StubURLProtocol.requests("a.test").count, 1, "60 秒之内不再打这个源")
        clock.advance(31)
        _ = await c.fetch(s)
        XCTAssertEqual(StubURLProtocol.requests("a.test").count, 2)
        XCTAssertEqual(c.status(s.id).retryAt?.timeIntervalSince(clock.now), 120, "第二次限流：翻倍到 120 秒")
        // 403 / 418 同样当限流；Retry-After 比退避长就听它的
        StubURLProtocol.reset()
        StubURLProtocol.route("a.test") { _ in .init(status: 418, headers: ["Retry-After": "900"]) }
        StubURLProtocol.route("b.test") { _ in self.ok("OK-b") }
        let c2 = client(FakeClock(clock.now))
        _ = await c2.fetch(s)
        XCTAssertEqual(c2.status(s.id).retryAt?.timeIntervalSince(clock.now), 900)
        StubURLProtocol.route("a.test") { _ in .init(status: 403) }
        let c3 = client(FakeClock(clock.now))
        _ = await c3.fetch(s)
        XCTAssertEqual(c3.status(s.id).retryAt?.timeIntervalSince(clock.now), 60)
    }

    func testAllSourcesBusyReportsStatusAndKeepsOldCache() async {
        let clock = FakeClock()
        let cache = DataSourceCache<String>(file: nil, encode: { v, _, _ in Data(v.utf8) }, decode: { _ in nil })
        cache.store("OK-old", at: clock.now.addingTimeInterval(-7200), source: "a.test")
        StubURLProtocol.route("a.test") { _ in .init(status: 429) }
        let c = client(clock)
        let s = spec(["a.test"], cache: cache, maxAge: 60)
        let r = await c.fetch(s)
        XCTAssertEqual(r.value, "OK-old", "取不到时仍给旧缓存")
        XCTAssertTrue(r.fromCache)
        XCTAssertEqual(r.failure, .rateLimited)
        let st = c.status(s.id)
        XCTAssertEqual(st.phase, .busy)
        XCTAssertEqual(st.lastFailure, .rateLimited)
        XCTAssertNotNil(st.message)
    }

    func testBadDataNeverOverwritesGoodCacheOnDisk() async throws {
        let clock = FakeClock()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("c36-cache-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("cache.json")
        let cache = DataSourceCache<String>.json(file: file)
        let body = LockedBox("OK-good")
        StubURLProtocol.route("a.test") { _ in .init(body: Data(body.value.utf8)) }
        let c = client(clock)
        let s = spec(["a.test"], cache: cache, maxAge: 0)
        let first = await c.fetch(s)
        XCTAssertEqual(first.value, "OK-good")
        let onDisk = try Data(contentsOf: file)
        body.value = "<html>garbage</html>"            // 200，但解析不出
        clock.advance(10)
        let second = await c.fetch(s)
        XCTAssertEqual(second.failure, .badData)
        XCTAssertEqual(second.value, "OK-good", "解析不出的数据：继续用好的")
        XCTAssertEqual(try Data(contentsOf: file), onDisk, "磁盘上的缓存一个字节都没变")
        // 重新启动：从磁盘读回
        let reread = DataSourceCache<String>.json(file: file)
        XCTAssertEqual(reread.load()?.value, "OK-good")
    }

    func testFreshCacheSkipsNetworkAndSingleFlightSendsOneRequest() async {
        let clock = FakeClock()
        StubURLProtocol.route("a.test") { _ in .init(body: Data("OK-slow".utf8), delay: 0.3) }
        let c = client(clock)
        let s = spec(["a.test"])
        async let r1 = c.fetch(s), r2 = c.fetch(s), r3 = c.fetch(s), r4 = c.fetch(s), r5 = c.fetch(s)
        let all = await [r1, r2, r3, r4, r5]
        XCTAssertEqual(all.map(\.value), Array(repeating: "OK-slow", count: 5))
        XCTAssertEqual(c.requestCount, 1, "同一个数据源在途时只发一次")
        // 缓存还新鲜：不发请求
        let cache = DataSourceCache<String>(file: nil, encode: { _, _, _ in nil }, decode: { _ in nil })
        let s2 = spec(["a.test"], cache: cache, maxAge: 3600)
        _ = await c.fetch(s2)
        let before = c.requestCount
        let again = await c.fetch(s2)
        XCTAssertTrue(again.fromCache)
        XCTAssertEqual(c.requestCount, before)
    }

    func testGBKResponseDecodesAndHeadersAreSent() async {
        let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        let gbk = "OK贵州茅台=1688.50".data(using: enc)!
        XCTAssertNil(String(data: gbk, encoding: .utf8), "GBK 字节按 UTF-8 解不出")
        StubURLProtocol.route("gbk.test") { _ in .init(body: gbk) }
        let c = client(FakeClock())
        let r = await c.fetch(spec(["gbk.test"], encoding: .gb18030, headers: ["Referer": "https://example.test/", "User-Agent": "ZapthenTest/1"]))
        XCTAssertEqual(r.value, "OK贵州茅台=1688.50")
        let req = StubURLProtocol.requests("gbk.test").first
        XCTAssertEqual(req?.value(forHTTPHeaderField: "Referer"), "https://example.test/")
        XCTAssertEqual(req?.value(forHTTPHeaderField: "User-Agent"), "ZapthenTest/1")
    }

    /// Python 独立复算（scripts 里 verify 用的同一份公式）：min(cap, base·2^(n−1))
    func testBackoffSequencesMatchPythonRecompute() {
        XCTAssertEqual((1...8).map { DataSourceClient.backoff(base: 60, cap: 1800, hits: $0) }, [60, 120, 240, 480, 960, 1800, 1800, 1800])
        XCTAssertEqual((1...7).map { DataSourceClient.backoff(base: 30, cap: 600, hits: $0) }, [30, 60, 120, 240, 480, 600, 600])
    }

    // MARK: 迁移：汇率与节假日走数据源，行为零差异

    func testToolsDataServiceKeepsOrderCacheFilesAndFormat() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("c36-tools-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let fz = #"{"date":"2026-10-30","usd":{"cny":6.66,"eur":0.86,"jpy":158,"hkd":7.8,"gbp":0.75,"krw":1400,"aud":1.5,"cad":1.4,"chf":0.8,"sgd":1.3}}"#
        StubURLProtocol.route("api.frankfurter.dev") { _ in .init(status: 500) }
        StubURLProtocol.route("cdn.jsdelivr.net") { r in
            r.url!.path.contains("holiday-cn") ? .init(body: Data(#"{"year":2026,"days":[{"name":"国庆节","date":"2026-10-01","isOffDay":true}]}"#.utf8)) : .init(body: Data(fz.utf8))
        }
        let client = DataSourceClient(transport: URLSessionTransport(session: StubURLProtocol.session()))
        let svc = ToolsDataService(directory: dir, client: client)
        await svc.refreshRates(now: Date(), onRates: nil)
        XCTAssertEqual(svc.rates.source, "fawazahmed0", "主源失败切备源，顺序和 0.35 一样")
        XCTAssertEqual(StubURLProtocol.requests("api.frankfurter.dev").count, 1)
        await svc.refreshHolidays(now: Date())
        let rates = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("tools-rates.json"))) as! [String: Any]
        XCTAssertEqual(Set(rates.keys), ["date", "source", "rates", "fetchedAt"], "缓存文件名与格式不变")
        let hol = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("tools-holidays.json"))) as! [String: Any]
        XCTAssertEqual(Set(hol.keys), ["lines", "fetchedAt"])
        // 重启：从磁盘读回，20 小时内不再拉
        let again = ToolsDataService(directory: dir, client: client)
        XCTAssertEqual(again.rates.source, "fawazahmed0")
        XCTAssertFalse(again.refreshIfDue(enabled: [.fx]), "距上次成功不到 20 小时：不拉")
    }

    func testToolsDataServiceRateLimitedPrimaryIsSkippedOnNextRun() async {
        let fz = #"{"date":"2026-10-30","usd":{"cny":6.66,"eur":0.86,"jpy":158,"hkd":7.8,"gbp":0.75,"krw":1400,"aud":1.5,"cad":1.4,"chf":0.8,"sgd":1.3}}"#
        StubURLProtocol.route("api.frankfurter.dev") { _ in .init(status: 429) }
        StubURLProtocol.route("cdn.jsdelivr.net") { _ in .init(body: Data(fz.utf8)) }
        let svc = ToolsDataService(directory: nil, client: DataSourceClient(transport: URLSessionTransport(session: StubURLProtocol.session())))
        await svc.refreshRates(now: Date(), onRates: nil)
        await svc.refreshRates(now: Date(), onRates: nil)
        XCTAssertEqual(StubURLProtocol.requests("api.frankfurter.dev").count, 1, "被限流后 60 秒内不再打主源")
        XCTAssertEqual(svc.ratesStatus.phase, .ok)
    }
}

final class LockedFlag: @unchecked Sendable {
    private let l = NSLock(); private var v: Bool
    init(_ v: Bool) { self.v = v }
    var value: Bool { get { l.lock(); defer { l.unlock() }; return v } set { l.lock(); v = newValue; l.unlock() } }
}
final class LockedBox: @unchecked Sendable {
    private let l = NSLock(); private var v: String
    init(_ v: String) { self.v = v }
    var value: String { get { l.lock(); defer { l.unlock() }; return v } set { l.lock(); v = newValue; l.unlock() } }
}

// MARK: - B. 统一调度

@MainActor
final class ManualDriver: TickDriver {
    private(set) var armed: Date?
    private var fireBlock: (@MainActor () -> Void)?
    private(set) var armCalls = 0
    func arm(at date: Date, fire: @escaping @MainActor () -> Void) { armed = date; fireBlock = fire; armCalls += 1 }
    func disarm() { armed = nil; fireBlock = nil }
    func fireNow() { fireBlock?() }
}

@MainActor
final class Card36SchedulerTests: XCTestCase {
    var clock = FakeClock()
    var driver = ManualDriver()
    var loaded: Set<ToolPlugin> = []
    var sched: TickScheduler!

    override func setUp() {
        clock = FakeClock(); driver = ManualDriver(); loaded = []
        sched = TickScheduler(driver: driver, plugins: { [unowned self] in loaded }, now: { [unowned self] in clock.now })
    }

    /// 把假时钟推到 target：每次底层定时器到点就醒一次
    func advance(by seconds: TimeInterval) {
        let target = clock.now.addingTimeInterval(seconds)
        while let at = driver.armed, at <= target {
            clock.now = max(clock.now, at)
            driver.fireNow()
        }
        clock.now = target
    }

    func testNoSubscriptionsMeansNoTimerAtAll() {
        advance(by: 600)
        XCTAssertEqual(sched.wakeCount, 0)
        XCTAssertNil(driver.armed)
        sched.setVisible(true, source: "panel"); sched.pluginsChanged(); sched.poke()
        XCTAssertNil(driver.armed, "没有订阅：怎么折腾都不排计划")
        XCTAssertEqual(driver.armCalls, 0)
    }

    func testUnloadedPluginNeverRunsAndUnloadStopsIt() {
        var runs = 0
        sched.subscribe(TickSubscription(id: "fx", plugins: [.fx], visibleInterval: 5, hiddenInterval: 30) { _ in runs += 1 })
        advance(by: 300)
        XCTAssertEqual(runs, 0, "插件没加载：不跑")
        XCTAssertNil(driver.armed)
        loaded = [.fx]; sched.pluginsChanged()
        XCTAssertEqual(driver.armed, clock.now.addingTimeInterval(30), "刚加载：一个间隔之后第一次")
        advance(by: 90)
        XCTAssertEqual(runs, 3)
        loaded = []; sched.pluginsChanged()
        XCTAssertNil(driver.armed, "插件卸载：订阅自动停，定时器关掉")
        advance(by: 300)
        XCTAssertEqual(runs, 3)
    }

    func testUnloadStopsEvenIfNobodyToldTheScheduler() {
        var runs = 0
        loaded = [.fx]
        sched.subscribe(TickSubscription(id: "fx", plugins: [.fx], visibleInterval: 5, hiddenInterval: 30) { _ in runs += 1 })
        advance(by: 30)
        XCTAssertEqual(runs, 1)
        loaded = []                 // 没通知调度器
        advance(by: 60)
        XCTAssertEqual(runs, 1, "到点时再看一眼插件：卸载了就不跑")
        XCTAssertNil(driver.armed)
    }

    func testVisibleFiveSecondsHiddenThirtySeconds() {
        var times: [TimeInterval] = []
        let t0 = clock.now
        sched.subscribe(TickSubscription(id: "q", visibleInterval: 5, hiddenInterval: 30) { now in times.append(now.timeIntervalSince(t0)) })
        advance(by: 60)
        XCTAssertEqual(times, [30, 60], "不可见：30 秒一次")
        sched.setVisible(true, source: "panel")
        advance(by: 30)
        XCTAssertEqual(times, [30, 60, 65, 70, 75, 80, 85, 90], "可见：5 秒一次")
        sched.setVisible(true, source: "menu")
        sched.setVisible(false, source: "panel")
        XCTAssertTrue(sched.isVisible, "面板和下拉任何一个开着都算可见")
        sched.setVisible(false, source: "menu")
        advance(by: 59)
        XCTAssertEqual(times.last, 120, "关上之后回到 30 秒一次")
        XCTAssertEqual(times.count, 9)
    }

    func testSleepPausesAndWakeCatchesUpOnce() {
        var times: [TimeInterval] = []
        let t0 = clock.now
        sched.subscribe(TickSubscription(id: "tick", visibleInterval: 10, hiddenInterval: 10, catchUpOnWake: true) { now in times.append(now.timeIntervalSince(t0)) })
        advance(by: 25)
        XCTAssertEqual(times, [10, 20])
        sched.setSleeping(true)
        XCTAssertNil(driver.armed, "睡眠：定时器关掉")
        clock.advance(3600)
        sched.setSleeping(false)
        XCTAssertEqual(times, [10, 20, 3625], "唤醒：立刻补一次，只补一次")
        advance(by: 10)
        XCTAssertEqual(times.last, 3635)
        XCTAssertEqual(times.count, 4)
        // 不补的订阅：唤醒后从现在起重新计时
        var other = 0
        sched.subscribe(TickSubscription(id: "other", visibleInterval: 10, hiddenInterval: 10, catchUpOnWake: false) { _ in other += 1 })
        sched.setSleeping(true); clock.advance(100); sched.setSleeping(false)
        XCTAssertEqual(other, 0)
        advance(by: 10)
        XCTAssertEqual(other, 1)
    }

    func testSubscriptionsDueAtTheSameInstantShareOneWake() {
        var log: [String] = []
        sched.subscribe(TickSubscription(id: "a.1s", visibleInterval: 1, hiddenInterval: 1) { _ in log.append("1s") })
        sched.subscribe(TickSubscription(id: "b.15s", visibleInterval: 15, hiddenInterval: 15) { _ in log.append("15s") })
        advance(by: 15)
        XCTAssertEqual(sched.wakeCount, 15, "15 秒里底层定时器只醒 15 次，到 15 秒那一刻两个订阅合并在同一次唤醒里")
        XCTAssertEqual(log.filter { $0 == "1s" }.count, 15)
        XCTAssertEqual(log.suffix(2), ["1s", "15s"])
        XCTAssertEqual(sched.runCounts["b.15s"], 1)
        XCTAssertEqual(driver.armCalls, 2 + 15, "只有一个底层定时器：登记两个订阅排 2 次，之后每次醒来改一次期")
    }

    func testShouldRunSkipsARoundButKeepsTheCadence() {
        var open = false
        var runs = 0
        sched.subscribe(TickSubscription(id: "mkt", visibleInterval: 5, hiddenInterval: 5, shouldRun: { _ in open }) { _ in runs += 1 })
        advance(by: 20)
        XCTAssertEqual(runs, 0, "休市：到点也不跑")
        open = true
        advance(by: 10)
        XCTAssertEqual(runs, 2)
    }

    func testIdleSubscriptionDoesNotWakeUntilPoked() {
        var active = false
        var runs = 0
        sched.subscribe(TickSubscription(id: "timer", visibleInterval: 1, hiddenInterval: 1, isActive: { active }) { _ in runs += 1 })
        advance(by: 100)
        XCTAssertEqual(sched.wakeCount, 0)
        active = true; sched.poke()
        advance(by: 3)
        XCTAssertEqual(runs, 3)
        active = false
        advance(by: 5)
        XCTAssertEqual(runs, 3, "没活了：最多多醒一次，然后关掉")
        XCTAssertNil(driver.armed)
    }

    func testRunNowRespectsPluginAndActivity() {
        var runs = 0
        sched.subscribe(TickSubscription(id: "fx", plugins: [.fx], visibleInterval: 60, hiddenInterval: 60) { _ in runs += 1 })
        XCTAssertFalse(sched.runNow("fx"))
        loaded = [.fx]
        XCTAssertTrue(sched.runNow("fx"))
        XCTAssertEqual(runs, 1)
    }

    // MARK: 总账：所有插件都没加载，启动后 60 秒零网络请求、零唤醒

    private struct CountingFetcher: ToolsFetching {
        let counter: LockedCounter
        func data(from url: URL) async throws -> Data { counter.bump(); throw URLError(.notConnectedToInternet) }
    }

    func testAllPluginsUnloadedSixtySecondsZeroRequestsZeroWakeups() async {
        let counter = LockedCounter()
        let svc = ToolsDataService(directory: nil, fetcher: CountingFetcher(counter: counter))
        let store = HealthStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("c36-health-\(UUID().uuidString)"))
        let reminders = ReminderCenter(store: store, now: { self.clock.now }, calendar: Calendar(identifier: .gregorian), bus: SystemSignalBus(), gate: NotificationGate())
        var ticks = 0
        let hooks = StandardTicks.Hooks(timerActive: { false }, timerTick: { ticks += 1 }, keepAwakeActive: { false }, keepAwakeTick: { ticks += 1 },
                                        reminderTick: { ticks += 1 }, refreshData: { svc.refreshIfDue(enabled: self.loaded) })
        StandardTicks.install(on: sched, reminders: reminders, plugins: { [unowned self] in loaded }, hooks: hooks)
        XCTAssertEqual(Set(sched.subscriptionIDs), [StandardTicks.timerID, StandardTicks.keepAwakeID, StandardTicks.reminderID, StandardTicks.dataID])
        advance(by: 60)
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(counter.value, 0, "零网络请求")
        XCTAssertEqual(svc.requestCount, 0)
        XCTAssertEqual(sched.wakeCount, 0, "调度器零唤醒")
        XCTAssertEqual(sched.armCount, 0, "底层定时器一次都没排")
        XCTAssertNil(driver.armed)
        XCTAssertEqual(ticks, 0)
        // 对照：加载了汇率换算，一小时后才有第一次检查
        loaded = [.fx]; sched.pluginsChanged()
        advance(by: 3600)
        XCTAssertEqual(sched.runCounts[StandardTicks.dataID], 1)
    }
}

final class LockedCounter: @unchecked Sendable {
    private let l = NSLock(); private var v = 0
    func bump() { l.lock(); v += 1; l.unlock() }
    var value: Int { l.lock(); defer { l.unlock() }; return v }
}

// MARK: - C. 口令提供者与异步结果行

@MainActor
final class Card36ProviderTests: XCTestCase {
    /// 一个示例提供者（只在测试里注册）：「ex 代码」→ 异步取一个价
    private func example(delay: TimeInterval = 0, timeout: TimeInterval = 3, result: [ProviderRow]? = nil, plugin: ToolPlugin? = nil) -> PanelProvider {
        PanelProvider(id: "example", plugin: plugin, match: .prefix(["ex"])) { rest, _ in
            guard !rest.isEmpty else { return nil }
            return .pending(placeholder: .placeholder(title: rest.uppercased(), symbol: "chart.line.uptrend.xyaxis"), timeout: timeout) {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                return result ?? [ProviderRow(title: "\(rest.uppercased()) 100.00", detail: "示例 · 刚刚", symbol: "chart.line.uptrend.xyaxis", commandID: "example.open", payload: rest)]
            }
        }
    }

    private func home(_ registry: PanelProviderRegistry, enabled: Set<ToolPlugin> = Set(ToolPlugin.allCases)) -> PanelHomeModel {
        var src = PanelSearchSources(now: Date(), toolContext: ToolContext(enabled: enabled))
        src.providers = registry
        let h = PanelHomeModel(entry: EntryModel(EntryInputs(), now: Date()), chips: [], sources: src)
        h.scheduler = { _, _ in }
        return h
    }

    private func waitUntil(_ timeout: TimeInterval = 5, _ cond: @MainActor () -> Bool) async {
        let end = Date().addingTimeInterval(timeout)
        while !cond(), Date() < end { try? await Task.sleep(nanoseconds: 20_000_000) }
    }

    func testPlaceholderThenFilledInPlaceWithoutMovingHighlight() async {
        let registry = PanelProviderRegistry()
        registry.register(example(delay: 0.3))
        let h = home(registry)
        h.query = "ex btc"
        guard let idx = h.results.firstIndex(where: { $0.providerKey != nil }) else { return XCTFail("没有占位行") }
        XCTAssertEqual(h.results[idx].detail, L("正在取…"))
        XCTAssertEqual(h.results[idx].title, "BTC")
        h.highlighted = h.results.count - 1                    // 用户已经把光标移到最后一行
        let before = h.results.count, ids = h.results.map(\.id)
        await waitUntil { h.results.contains { $0.title == "BTC 100.00" } }
        XCTAssertEqual(h.results[idx].title, "BTC 100.00", "原地回填：同一个位置")
        XCTAssertEqual(h.results[idx].command, .providerAction(id: "example.open", payload: "btc"))
        XCTAssertEqual(h.results.count, before, "不多行不少行")
        XCTAssertEqual(h.results.map(\.id), ids)
        XCTAssertEqual(h.highlighted, before - 1, "不抢光标：高亮还在原来那一行")
        XCTAssertNil(h.results[idx].providerKey)
    }

    func testTimeoutBecomesFailedRow() async {
        let registry = PanelProviderRegistry()
        registry.register(example(delay: 5, timeout: 0.2))
        let h = home(registry)
        h.query = "ex btc"
        let idx = h.results.firstIndex { $0.providerKey != nil }
        XCTAssertNotNil(idx)
        await waitUntil { h.results.contains { $0.detail == L("取不到，过会再试") } }
        XCTAssertEqual(h.results[idx!].detail, L("取不到，过会再试"))
        XCTAssertEqual(h.results[idx!].title, "BTC")
        if case .notice = h.results[idx!].command {} else { XCTFail("失败行回车不做任何事") }
    }

    func testEmptyResultIsAlsoFailure() async {
        let registry = PanelProviderRegistry()
        registry.register(example(result: []))
        let h = home(registry)
        h.query = "ex btc"
        await waitUntil { h.results.contains { $0.detail == L("取不到，过会再试") } }
        XCTAssertTrue(h.results.contains { $0.detail == L("取不到，过会再试") })
    }

    func testChangedInputDiscardsOldResult() async {
        let registry = PanelProviderRegistry()
        registry.register(example(delay: 0.4))
        let h = home(registry)
        h.query = "ex btc"
        try? await Task.sleep(nanoseconds: 100_000_000)
        h.query = "ex eth"                                      // 旧结果还没回来，输入变了
        XCTAssertTrue(h.results.contains { $0.title == "ETH" && $0.providerKey != nil })
        await waitUntil { h.results.contains { $0.title == "ETH 100.00" } }
        XCTAssertTrue(h.results.contains { $0.title == "ETH 100.00" })
        XCTAssertFalse(h.results.contains { $0.title.hasPrefix("BTC") }, "旧输入的结果被丢弃，不会出现在新结果里")
        h.query = "zzz"                                        // 彻底换成别的
        try? await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertFalse(h.results.contains { $0.title.contains("100.00") })
    }

    func testProviderOfUnloadedPluginDoesNotAppear() {
        let registry = PanelProviderRegistry()
        registry.register(example(plugin: .json))
        XCTAssertTrue(home(registry, enabled: [.fx]).sources.providers.hits(for: "ex btc", loaded: [.fx]).isEmpty)
        let off = home(registry, enabled: [.fx]); off.query = "ex btc"
        XCTAssertFalse(off.results.contains { $0.title == "BTC" }, "没加载的插件：占位行都不出")
        let on = home(registry, enabled: [.json]); on.query = "ex btc"
        XCTAssertTrue(on.results.contains { $0.title == "BTC" })
    }

    func testMatchKindsAndSyncRowsAndBudget() {
        let registry = PanelProviderRegistry()
        registry.register(PanelProvider(id: "kw", match: .keyword(["静音", "mute"])) { _, _ in .rows([ProviderRow(title: "切换静音", commandID: "sys.mute")]) })
        registry.register(PanelProvider(id: "py", match: .pinyin(["深色模式"])) { _, _ in .rows([ProviderRow(title: "切换深色", commandID: "sys.dark")]) })
        registry.register(PanelProvider(id: "many", match: .prefix(["lst"])) { _, _ in .rows((0..<9).map { ProviderRow(title: "行 \($0)", commandID: "x.\($0)") }) })
        registry.register(PanelProvider(id: "custom", match: .custom { $0.hasSuffix("?") ? String($0.dropLast()) : nil }) { rest, _ in .rows([ProviderRow(title: "问 \(rest)")]) })
        func titles(_ q: String) -> [String] {
            var src = PanelSearchSources(now: Date(), toolContext: ToolContext(enabled: []))
            src.providers = registry
            return PanelSearch.run(query: q, sources: src).map(\.title)
        }
        XCTAssertTrue(titles("MUTE").contains("切换静音"), "关键词整句匹配，不分大小写")
        XCTAssertFalse(titles("mute x").contains("切换静音"))
        XCTAssertTrue(titles("ssms").contains("切换深色"), "拼音首字母")
        XCTAssertTrue(titles("天气?").contains("问 天气"))
        XCTAssertLessThanOrEqual(titles("lst a").filter { $0.hasPrefix("行 ") }.count, PanelSearch.perGroup, "每组最多 5 行")
        var src = PanelSearchSources(now: Date(), toolContext: ToolContext(enabled: []))
        src.providers = registry
        XCTAssertLessThanOrEqual(PanelSearch.run(query: "lst a", sources: src).count, PanelSearch.maxRows)
        // 现有的口令不受影响：算式仍是第一行
        XCTAssertEqual(PanelSearch.run(query: "12*3", sources: src).first?.kind, .calc)
    }

    func testProviderRowRunsThroughCommandTableWithPayload() {
        let table = CommandTable()
        var got: (String, CommandVia)?
        table.register(CommandSpec(id: "example.open", title: { "打开" }, symbol: "sparkle", canPin: false, canBind: false) { call in got = (call.payload, call.via) })
        XCTAssertTrue(table.run(commandID: "example.open", via: .home, payload: "sh600519"))
        XCTAssertEqual(got?.0, "sh600519")
        XCTAssertEqual(got?.1, .home)
        XCTAssertTrue(table.run(commandID: "example.open", via: .menu))
        XCTAssertEqual(got?.0, "", "别的入口没有随行文字")
    }

    func testResolveHelperRacesLoadAgainstTimeout() async {
        let slow = await PanelProviderRegistry.resolve({ try? await Task.sleep(nanoseconds: 3_000_000_000); return [ProviderRow(title: "late")] }, timeout: 0.1)
        XCTAssertNil(slow)
        let quick = await PanelProviderRegistry.resolve({ [ProviderRow(title: "ok")] }, timeout: 2)
        XCTAssertEqual(quick?.first?.title, "ok")
        let failed = await PanelProviderRegistry.resolve({ nil }, timeout: 2)
        XCTAssertNil(failed)
    }
}

// MARK: - D. 插件钩子、设置展开块、新分类

@MainActor
final class Card36PluginTests: XCTestCase {
    func testHooksFireOnLoadAndUnloadOnly() {
        var loaded: Set<ToolPlugin> = [.fx]
        let driver = ManualDriver()
        let sched = TickScheduler(driver: driver, plugins: { loaded }, now: { Date() })
        let hooks = PluginHooks(plugins: { loaded }, center: NotificationCenter(), scheduler: { sched })
        var log: [String] = []
        // 加一个示例插件只需注册一处：
        hooks.register(PluginHook(plugin: .json, onStart: { log.append("start") }, onLoad: { log.append("load") }, onUnload: { log.append("unload") }))
        hooks.start()
        XCTAssertEqual(log, [], "启动时 .json 没加载：什么都不调")
        loaded.insert(.json); hooks.pluginsDidChange()
        XCTAssertEqual(log, ["load"])
        hooks.pluginsDidChange()
        XCTAssertEqual(log, ["load"], "状态没变：不重复调")
        loaded.insert(.hash); hooks.pluginsDidChange()
        XCTAssertEqual(log, ["load"], "别的插件变了：不调它的钩子")
        loaded.remove(.json); hooks.pluginsDidChange()
        XCTAssertEqual(log, ["load", "unload"])
    }

    func testOnStartForPluginsAlreadyLoadedAndNotificationPath() async {
        var loaded: Set<ToolPlugin> = [.json]
        let center = NotificationCenter()
        let hooks = PluginHooks(plugins: { loaded }, center: center, scheduler: { TickScheduler(driver: ManualDriver(), plugins: { loaded }, now: { Date() }) })
        var log: [String] = []
        hooks.register(PluginHook(plugin: .json, onStart: { log.append("start") }, onLoad: { log.append("load") }, onUnload: { log.append("unload") }))
        hooks.start()
        XCTAssertEqual(log, ["start"])
        loaded = []
        center.post(name: .zapthenToolPluginsDidChange, object: nil)
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(log, ["start", "unload"], "走通知也会调到")
    }

    func testPluginChangeRearmsScheduler() {
        var loaded: Set<ToolPlugin> = []
        let driver = ManualDriver()
        let sched = TickScheduler(driver: driver, plugins: { loaded }, now: { Date() })
        sched.subscribe(TickSubscription(id: "x", plugins: [.fx], visibleInterval: 5, hiddenInterval: 30) { _ in })
        let hooks = PluginHooks(plugins: { loaded }, center: NotificationCenter(), scheduler: { sched })
        hooks.start()
        XCTAssertNil(driver.armed)
        loaded = [.fx]; hooks.pluginsDidChange()
        XCTAssertNotNil(driver.armed, "插件加载后调度器自动排上计划")
        loaded = []; hooks.pluginsDidChange()
        XCTAssertNil(driver.armed, "卸载后自动停")
    }

    func testSettingsBlockRegistryOnlyShowsLoadedPluginsBlocks() {
        let reg = SettingsBlockRegistry()
        reg.register(SettingsBlock(plugin: .json) { Text("示例块") })                      // 加一个示例插件的设置块：只注册一处
        reg.register(SettingsBlock(plugin: .json, placement: .afterCategory) { Text("示例组") })
        XCTAssertTrue(reg.blocks(for: .json, placement: .belowRow, loaded: false).isEmpty, "没加载：不出现")
        XCTAssertEqual(reg.blocks(for: .json, placement: .belowRow, loaded: true).count, 1)
        XCTAssertEqual(reg.blocks(for: .json, placement: .afterCategory, loaded: true).count, 1)
        XCTAssertTrue(reg.blocks(for: .hash, placement: .belowRow, loaded: true).isEmpty)
        reg.register(SettingsBlock(plugin: .json) { Text("替换") })
        XCTAssertEqual(reg.blocks(for: .json, placement: .belowRow, loaded: true).count, 1, "同一个 id 再注册 = 替换")
    }

    func testBuiltinBlocksAreTheThreeFormerIfs() {
        let shared = SettingsBlockRegistry.shared
        XCTAssertEqual(shared.blocks(for: .fx, placement: .belowRow, loaded: true).count, 1)
        XCTAssertEqual(shared.blocks(for: .webShortcut, placement: .belowRow, loaded: true).count, 1)
        XCTAssertEqual(shared.blocks(for: .health, placement: .afterCategory, loaded: true).count, 1)
        XCTAssertTrue(shared.blocks(for: .health, placement: .afterCategory, loaded: false).isEmpty)
    }

    func testNewCategoriesExistButEmptyOnesAreHiddenFromTabs() {
        XCTAssertEqual(ToolCategory.allCases.map(\.title), ["计算", "日期时间", "计时", "图片", "文件", "文本", "常驻", "健康", "系统", "行情", "网络", "趣味", "开发者"], "排序：新三类按设计第四节第 10 条的落位插进去")
        XCTAssertEqual(ToolCategory.populated.map(\.title), ["计算", "日期时间", "计时", "图片", "文件", "文本", "常驻", "健康", "系统", "行情", "网络", "趣味", "开发者"], "空类不在分类页签里出现（0.38.0 行情、0.40.0 系统、0.41.0 文本各有了第一批插件，十一类都有插件，页签里全在）")
        XCTAssertEqual(ToolCategory.populated, ToolCategory.allCases)
        XCTAssertEqual(ToolPlugin.plugins(in: .text), [.chineseConvert, .pinyin, .password])
        // 设置页的分类页签：用的是 populated
        let counts = ToolFilter.none.counts(ToolPlugin.allCases)
        XCTAssertEqual(ToolCategory.populated.reduce(0) { $0 + counts.count($1) }, counts.all)
        XCTAssertEqual(counts.count(.quotes), 1)
    }

    func testNewCategoryTitlesAreLocalizedInAllLanguages() {
        defer { Localizer.languageOverride = "zh-Hans" }
        for lang in ["zh-Hans", "zh-Hant", "en", "ja", "ko", "de", "fr", "es"] {
            Localizer.languageOverride = lang
            for c in [ToolCategory.text, .system, .quotes] { XCTAssertFalse(c.title.isEmpty, lang) }
        }
        Localizer.languageOverride = "en"
        XCTAssertEqual([ToolCategory.text, .system, .quotes].map(\.title), ["Text", "System", "Markets"])
    }
}

// MARK: - E. 列表容器

final class Card36ListStoreTests: XCTestCase {
    struct Site: Codable, Equatable, Sendable { var id: String; var name: String; var order: Int? = nil }
    private func dir() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("c36-list-\(UUID().uuidString)", isDirectory: true) }

    func testRoundTripAndFileLocation() throws {
        let d = dir(); defer { try? FileManager.default.removeItem(at: d) }
        let s = UserListStore<Site>(name: "sites", directory: d)
        XCTAssertEqual(s.load(), [])
        s.save([Site(id: "a", name: "示例"), Site(id: "b", name: "Example")])
        XCTAssertEqual(UserListStore<Site>(name: "sites", directory: d).load().map(\.id), ["a", "b"])
        XCTAssertEqual(s.fileURL.lastPathComponent, "sites.json")
        let doc = try JSONSerialization.jsonObject(with: Data(contentsOf: s.fileURL)) as! [String: Any]
        XCTAssertEqual(doc["version"] as? Int, 1)
        XCTAssertEqual(doc["storage"] as? String, "local")
    }

    func testVersionUpgradeRunsMigration() throws {
        let d = dir(); defer { try? FileManager.default.removeItem(at: d) }
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        // v1 文件里的字段叫 title；v2 改叫 name
        let v1 = #"{"version":1,"items":[{"id":"a","title":"旧名字"},{"id":"b","title":"另一个"}]}"#
        try Data(v1.utf8).write(to: d.appendingPathComponent("sites.json"))
        let s = UserListStore<Site>(name: "sites", version: 2, directory: d) { from, items in
            from < 2 ? items.map { var o = $0; o["name"] = o.removeValue(forKey: "title"); return o } : items
        }
        XCTAssertEqual(s.load().map(\.name), ["旧名字", "另一个"])
        s.save(s.load())
        let doc = try JSONSerialization.jsonObject(with: Data(contentsOf: s.fileURL)) as! [String: Any]
        XCTAssertEqual(doc["version"] as? Int, 2, "保存后文件升到当前版本")
    }

    func testUnrecognizedItemsAreKeptAndWrittenBack() throws {
        let d = dir(); defer { try? FileManager.default.removeItem(at: d) }
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        // 第二条缺必需字段（像是新版本才有的形状），版本号也比当前高：降级回旧版也不能丢
        let file = #"{"version":3,"items":[{"id":"a","name":"好的"},{"kind":"future","blob":[1,2,3]},{"id":"c","name":"也好"}]}"#
        try Data(file.utf8).write(to: d.appendingPathComponent("sites.json"))
        let s = UserListStore<Site>(name: "sites", version: 1, directory: d)
        XCTAssertEqual(s.load().map(\.id), ["a", "c"])
        XCTAssertEqual(s.unknownCount, 1)
        s.update { $0.append(Site(id: "d", name: "新加")) }
        let doc = try JSONSerialization.jsonObject(with: Data(contentsOf: s.fileURL)) as! [String: Any]
        let items = doc["items"] as! [[String: Any]]
        XCTAssertEqual(items.count, 4)
        XCTAssertTrue(items.contains { ($0["kind"] as? String) == "future" && ($0["blob"] as? [Int]) == [1, 2, 3] }, "认不出的条目原样还在")
        XCTAssertEqual(doc["version"] as? Int, 3, "不把高版本文件降成低版本号")
    }

    func testCorruptFileIsRenamedNotDeleted() throws {
        let d = dir(); defer { try? FileManager.default.removeItem(at: d) }
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let bad = Data("{ not json".utf8)
        try bad.write(to: d.appendingPathComponent("sites.json"))
        let s = UserListStore<Site>(name: "sites", directory: d)
        XCTAssertEqual(s.load(), [], "损坏：从空列表重新开始")
        let kept = try FileManager.default.contentsOfDirectory(atPath: d.path).filter { $0.hasPrefix("sites.json.corrupt-") }
        XCTAssertEqual(kept.count, 1)
        XCTAssertEqual(try Data(contentsOf: d.appendingPathComponent(kept[0])), bad, "原文件内容原样保留")
        s.save([Site(id: "x", name: "重新开始")])
        XCTAssertEqual(s.load().count, 1)
        // 形状不对（合法 JSON 但不是 {items:[]}）同样当损坏
        try Data("[1,2,3]".utf8).write(to: s.fileURL)
        XCTAssertEqual(s.load(), [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: d.path).filter { $0.hasPrefix("sites.json.corrupt-") }.count, 2)
    }

    func testConcurrentUpdatesDoNotLoseWrites() {
        let d = dir(); defer { try? FileManager.default.removeItem(at: d) }
        let s = UserListStore<Site>(name: "sites", directory: d)
        DispatchQueue.concurrentPerform(iterations: 100) { i in s.update { $0.append(Site(id: "id\(i)", name: "n\(i)")) } }
        XCTAssertEqual(Set(s.load().map(\.id)).count, 100, "100 个并发写一条都没丢")
        let other = UserListStore<Site>(name: "sites", directory: d)
        XCTAssertEqual(other.load().count, 100)
    }

    func testCloudMarkerIsAnInterfaceOnly() {
        let d = dir(); defer { try? FileManager.default.removeItem(at: d) }
        let s = UserListStore<Site>(name: "sites", storage: .cloud, directory: d)
        XCTAssertFalse(s.isAvailable)
        s.save([Site(id: "a", name: "x")])
        XCTAssertEqual(s.load(), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: s.fileURL.path), "云盘实现还没有：什么都不写")
    }

    func testDefaultDirectoryIsApplicationSupportZapthen() {
        let s = UserListStore<Site>(name: "never-written-\(UUID().uuidString)")
        XCTAssertTrue(s.fileURL.path.hasSuffix("/Application Support/Zapthen/\(s.name).json"))
    }
}

// MARK: - F. 数据文件清单

final class Card36DataFileManifestTests: XCTestCase {
    private var root: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() }

    func testEveryJSONResourceIsInTheManifest() throws {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: root.appendingPathComponent("scripts/data-files.json").path), "读 monorepo 的 scripts/data-files.json，公开仓库不带，跳过")
        let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("scripts/data-files.json"))) as! [String: Any]
        let files = (manifest["files"] as! [[String: Any]]).compactMap { $0["path"] as? String }
        let res = root.appendingPathComponent("Kit/Sources/NextStepKit/Resources")
        let found = try FileManager.default.contentsOfDirectory(atPath: res.path).filter { $0.hasSuffix(".json") }.map { "Kit/Sources/NextStepKit/Resources/\($0)" }
        XCTAssertFalse(found.isEmpty)
        for f in found where !((manifest["exempt"] as? [String]) ?? []).contains(f) {
            XCTAssertTrue(files.contains(f), "\(f) 是数据文件，要登记进 scripts/data-files.json（带检查类型）")
        }
        for f in files { XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(f).path), "清单里的 \(f) 不存在") }
    }
}
