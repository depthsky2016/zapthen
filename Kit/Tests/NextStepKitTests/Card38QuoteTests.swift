import XCTest
import SwiftUI
@testable import NextStepKit

// 0.38.0 卡 38「行情」单测。不联网：响应全部是 2026-10-30 在 scratchpad 里匿名 curl 各源一次录下的真实响应（Fixtures/quotes/），传输层是假传输。

enum QFix {
    static let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/quotes", isDirectory: true)
    static func data(_ name: String) -> Data { (try? Data(contentsOf: dir.appendingPathComponent(name))) ?? Data() }
    static func gbk(_ name: String) -> String { DataEncoding.gb18030.decode(data(name)) ?? "" }
    static func text(_ name: String) -> String { String(data: data(name), encoding: .utf8) ?? "" }
    static func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }
}

/// 假传输：按主机和路径返回录下来的响应；可以让某个主机返回指定状态码
final class FixtureTransport: DataTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _seen: [URLRequest] = []
    var failHosts: [String: Int] = [:]
    var slow = false
    var requests: [URLRequest] { lock.lock(); defer { lock.unlock() }; return _seen }
    func hosts() -> [String] { requests.compactMap { $0.url?.host } }

    func send(_ request: URLRequest) async throws -> DataResponse {
        lock.lock(); _seen.append(request); lock.unlock()
        let host = request.url?.host ?? "", path = request.url?.path ?? "", query = request.url?.query ?? ""
        if let st = failHosts[host] { return DataResponse(data: Data(), status: st) }
        func ok(_ name: String) -> DataResponse { DataResponse(data: QFix.data(name), status: 200) }
        switch host {
        case "qt.gtimg.cn":
            var d = Data()
            for f in ["tx_a.raw", "tx_hk.raw", "tx_us.raw", "tx_halt.raw"] { d.append(QFix.data(f)) }
            return DataResponse(data: d, status: 200)
        case "hq.sinajs.cn":
            guard request.value(forHTTPHeaderField: "Referer")?.contains("finance.sina.com.cn") == true else { return DataResponse(data: Data("Forbidden".utf8), status: 403) }
            return ok("sina.raw")
        case "smartbox.gtimg.cn":
            let q = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?.first { $0.name == "q" }?.value ?? ""
            switch q { case "maotai", "茅台": return ok("smartbox_maotai.raw"); case "腾讯": return ok("smartbox_tencent.raw"); case "aapl": return ok("smartbox_aapl.raw"); case "nvda": return ok("smartbox_nvda.raw")
            default: return DataResponse(data: Data("v_hint=\"N\";".utf8), status: 200) }
        case "web.ifzq.gtimg.cn":
            if path.contains("UsMinute") { return ok("minute_usAAPL.json") }
            if path.contains("minute") { return query.contains("hk00700") ? ok("minute_hk00700.json") : ok("minute_sh600519.json") }
            return query.contains("usAAPL") ? ok("kline_usAAPL.json") : ok("kline_sh600519.json")
        case "data-api.binance.vision":
            if path.contains("klines") { return ok("bn_klines_btc.json") }
            if path.contains("ticker/price") { return ok("bn_price_subset.json") }
            return query.contains("FDUSD") || query.contains("USDC") ? ok("bn_24hr_stable.json") : ok("bn_24hr.json")
        case "api.gateio.ws":
            if path.contains("candlesticks") { return ok("gate_candles.json") }
            return query.contains("USDC") ? ok("gate_stable.json") : ok("gate_tickers.json")
        default: return DataResponse(data: Data(), status: 404)
        }
    }
}

// MARK: - A. 解析（真实响应固件）

final class Card38ParseTests: XCTestCase {
    func testTencentAShares() {
        let q = QuoteParse.tencent(QFix.gbk("tx_a.raw"))
        XCTAssertEqual(q.count, 6)
        let m = q["sh600519"]!
        XCTAssertEqual(m.name, "贵州茅台"); XCTAssertEqual(m.price, 1392.05, accuracy: 1e-9); XCTAssertEqual(m.prevClose!, 1354.00, accuracy: 1e-9)
        XCTAssertEqual(m.pct!, 2.81, accuracy: 1e-9); XCTAssertEqual(m.change!, 38.05, accuracy: 1e-9)
        XCTAssertEqual(m.time, QFix.date("2026-10-30T16:14:55+08:00")); XCTAssertEqual(m.direction, .up); XCTAssertFalse(m.halted)
        XCTAssertEqual(q["sz000001"]?.name, "平安银行"); XCTAssertEqual(q["sz300750"]?.name, "宁德时代")
        XCTAssertEqual(q["sh601318"]?.direction, .down)
        let idx = q["sh000001"]!
        XCTAssertEqual(idx.name, "上证指数"); XCTAssertEqual(idx.pct!, -1.44, accuracy: 1e-9); XCTAssertEqual(idx.direction, .down)
    }

    func testGBKIsReallyDecoded() {
        // 同一份字节用 UTF-8 解不出中文名，说明走的是 GBK 路径
        XCTAssertNil(String(data: QFix.data("tx_a.raw"), encoding: .utf8))
        XCTAssertTrue(QFix.gbk("tx_a.raw").contains("贵州茅台"))
    }

    func testHaltedAndFlat() {
        let q = QuoteParse.tencent(QFix.gbk("tx_halt.raw"))
        XCTAssertEqual(q.count, 2)
        for code in ["sz000024", "sz000004"] {
            let h = q[code]!
            XCTAssertTrue(h.halted, "状态位非空 = 停牌 / 退市"); XCTAssertEqual(h.direction, .flat); XCTAssertEqual(h.change!, 0, accuracy: 1e-9)
            XCTAssertEqual(h.time, QFix.date("2026-10-30T09:00:00+08:00"))
        }
        XCTAssertEqual(MarketClock.phase(q["sz000024"]!, now: QFix.date("2026-10-30T10:00:00+08:00"), holidays: HolidayTable(days: [:], years: [])), .halted)
    }

    func testTencentHongKongAndUS() {
        let hk = QuoteParse.tencent(QFix.gbk("tx_hk.raw"))
        XCTAssertEqual(hk.count, 4)
        let t = hk["hk00700"]!
        XCTAssertEqual(t.name, "腾讯控股"); XCTAssertEqual(t.price, 383.6, accuracy: 1e-9); XCTAssertEqual(t.pct!, 1.59, accuracy: 1e-9)
        XCTAssertEqual(t.time, QFix.date("2026-10-30T16:08:14+08:00")); XCTAssertEqual(t.ref.market, .hk)
        XCTAssertEqual(hk["hkHSI"]?.name, "恒生指数"); XCTAssertEqual(hk["hk09988"]?.name, "阿里巴巴-W")
        let us = QuoteParse.tencent(QFix.gbk("tx_us.raw"))
        XCTAssertEqual(us.count, 5)
        let a = us["usAAPL"]!
        XCTAssertEqual(a.name, "苹果"); XCTAssertEqual(a.price, 348.19, accuracy: 1e-9); XCTAssertEqual(a.pct!, -0.21, accuracy: 1e-9)
        XCTAssertEqual(a.time, QFix.date("2026-10-30T11:21:19-04:00")); XCTAssertEqual(a.direction, .down)
        XCTAssertEqual(us["usBRK.B"]?.name, "伯克希尔B"); XCTAssertEqual(us["usNVDA"]!.pct!, -3.44, accuracy: 1e-9); XCTAssertNotNil(us["us.DJI"])
    }

    func testSina() {
        let map = ["sh600519": "sh600519", "sz000024": "sz000024", "hk00700": "hk00700", "gb_aapl": "usAAPL", "sh000001": "sh000001"]
        let q = QuoteParse.sina(QFix.gbk("sina.raw"), mapping: map)
        let m = q["sh600519"]!
        XCTAssertEqual(m.name, "贵州茅台"); XCTAssertEqual(m.price, 1392.05, accuracy: 1e-9); XCTAssertEqual(m.pct!, 2.81, accuracy: 0.01)
        XCTAssertNotNil(m.time)
        XCTAssertNil(q["sz000024"], "全 0 = 停牌，没有价格，不当成 0 元")
        XCTAssertEqual(q["hk00700"]?.name, "腾讯控股"); XCTAssertEqual(q["hk00700"]!.price, 383.8, accuracy: 0.5)
        let a = q["usAAPL"]!
        XCTAssertEqual(a.price, 348.18, accuracy: 1e-9); XCTAssertEqual(a.direction, .down)
        XCTAssertEqual(q["sh000001"]?.name, "上证指数")
    }

    func testBinanceAndGate() {
        let b = QuoteParse.binance24h(QFix.data("bn_24hr.json"))
        XCTAssertEqual(Set(b.keys), ["BTCUSDT", "ETHUSDT", "DOGEUSDT", "SOLUSDT"])
        XCTAssertEqual(b["BTCUSDT"]!.price, 77862.15, accuracy: 1e-9); XCTAssertEqual(b["BTCUSDT"]!.pct!, -4.486, accuracy: 1e-9); XCTAssertEqual(b["BTCUSDT"]!.direction, .down)
        XCTAssertEqual(b["DOGEUSDT"]!.price, 0.07638, accuracy: 1e-12)
        XCTAssertEqual(b["BTCUSDT"]!.time, Date(timeIntervalSince1970: 1793373742.002))
        let s = QuoteParse.binance24h(QFix.data("bn_24hr_stable.json"))
        XCTAssertEqual(s["FDUSDUSDT"]!.direction, .flat, "涨跌为零"); XCTAssertEqual(s["USDCUSDT"]!.direction, .up)
        let now = Date()
        let g = QuoteParse.gate(QFix.data("gate_tickers.json"), now: now)
        XCTAssertEqual(g["BTCUSDT"]!.price, 77828.9, accuracy: 1e-9); XCTAssertEqual(g["BTCUSDT"]!.pct!, -4.51, accuracy: 1e-9); XCTAssertEqual(g["BTCUSDT"]!.time, now)
        XCTAssertTrue(QuoteParse.binance24h(QFix.data("bn_bad.json")).isEmpty, "错误响应 → 空，不崩")
        XCTAssertTrue(QuoteParse.gate(QFix.data("gate_bad.json"), now: now).isEmpty)
        XCTAssertEqual(QuoteParse.binanceListing(QFix.data("bn_price_subset.json"))?.sorted(), ["BNBUSDT", "BTCUSDT", "DOGEUSDT", "ETHUSDT", "SOLUSDT", "USDCUSDT", "XRPUSDT"])
    }

    func testSmartboxAndRank() {
        let m = QuoteParse.smartbox(QFix.text("smartbox_maotai.raw"))
        XCTAssertEqual(m, [QuoteHit(ref: QuoteRef(market: .cn, code: "sh600519"), name: "贵州茅台", pinyin: "gzmt", kind: "GP-A")])
        let a = QuoteParse.smartbox(QFix.text("smartbox_aapl.raw"))
        XCTAssertEqual(a.first?.ref, QuoteRef(market: .us, code: "usAAPL.OQ")); XCTAssertEqual(a.first?.name, "苹果")
        let t = QuoteParse.smartbox(QFix.text("smartbox_tencent.raw"))
        XCTAssertGreaterThanOrEqual(t.count, 4)
        let ranked = QuoteParse.rank(t, query: "腾讯")
        XCTAssertEqual(ranked.first?.ref, QuoteRef(market: .hk, code: "hk00700"), "同样以「腾讯」开头，个股排在指数前面")
        XCTAssertTrue(ranked.allSatisfy { QuoteParse.plausible($0, query: "腾讯") })
        XCTAssertTrue(QuoteParse.smartbox("v_hint=\"N\";").isEmpty)
        XCTAssertFalse(QuoteParse.plausible(m[0], query: "微信"))
    }

    func testSeries() {
        let intraday = QuoteParse.tencentMinute(QFix.data("minute_sh600519.json"), code: "sh600519")
        XCTAssertGreaterThan(intraday.count, 10); XCTAssertLessThanOrEqual(intraday.count, 48); XCTAssertEqual(intraday.first!, 1363.00, accuracy: 1e-9)
        XCTAssertEqual(QuoteParse.tencentMinute(QFix.data("minute_hk00700.json"), code: "hk00700").first!, 376.4, accuracy: 1e-9)
        XCTAssertFalse(QuoteParse.tencentMinute(QFix.data("minute_usAAPL.json"), code: "usAAPL.OQ").isEmpty)
        let daily = QuoteParse.tencentKline(QFix.data("kline_sh600519.json"), code: "sh600519")
        XCTAssertEqual(daily.count, 30); XCTAssertGreaterThan(daily.last!, 1000)
        XCTAssertEqual(QuoteParse.tencentKline(QFix.data("kline_usAAPL.json"), code: "usAAPL.OQ").count, 30 - 0, "美股 K 线键是 day")
        XCTAssertEqual(QuoteParse.binanceKlines(QFix.data("bn_klines_btc.json")).count, 24); XCTAssertEqual(QuoteParse.binanceKlines(QFix.data("bn_klines_btc.json")).first!, 81269.56, accuracy: 1e-9)
        XCTAssertEqual(QuoteParse.gateCandles(QFix.data("gate_candles.json")).first!, 81264.9, accuracy: 1e-9)
        XCTAssertEqual(QuoteParse.downsample(Array(stride(from: 0.0, to: 100, by: 1)), 5), [0, 25, 50, 74, 99])
    }

    func testCodesAndFormat() {
        let aapl = QuoteRef(market: .us, code: "usAAPL.OQ"), brk = QuoteRef(market: .us, code: "usBRK.B.N"), dji = QuoteRef(market: .us, code: "us.DJI")
        XCTAssertEqual(aapl.tencentQuoteCode, "usAAPL"); XCTAssertEqual(brk.tencentQuoteCode, "usBRK.B"); XCTAssertEqual(dji.tencentQuoteCode, "us.DJI")
        XCTAssertEqual(aapl.sinaCode, "gb_aapl"); XCTAssertEqual(aapl.shortCode, "AAPL")
        let btc = QuoteRef(market: .crypto, code: "BTCUSDT")
        XCTAssertEqual(btc.gatePair, "BTC_USDT"); XCTAssertEqual(btc.shortCode, "BTC"); XCTAssertEqual(QuoteRef(payload: btc.payload), btc)
        XCTAssertEqual(QuoteFormat.price(77862.15, market: .crypto), "77,862.15"); XCTAssertEqual(QuoteFormat.price(0.07638, market: .crypto), "0.07638"); XCTAssertEqual(QuoteFormat.price(1.0017, market: .crypto), "1.0017")
        XCTAssertEqual(QuoteFormat.price(1392.05, market: .cn), "1,392.05"); XCTAssertEqual(QuoteFormat.level(80000), "80,000"); XCTAssertEqual(QuoteFormat.level(0.5), "0.5")
        let up = Quote(ref: btc, name: "BTC", price: 100, pct: 2.814, source: "x"), dn = Quote(ref: btc, name: "BTC", price: 100, pct: -1.436, source: "x"), z = Quote(ref: btc, name: "BTC", price: 100, pct: 0.004, source: "x")
        XCTAssertEqual(QuoteFormat.change(up), "▲ +2.81%"); XCTAssertEqual(QuoteFormat.change(dn), "▼ -1.44%"); XCTAssertEqual(QuoteFormat.change(z), "— 0.00%")
    }
}

// MARK: - B. 休市判定（数值与 scripts/verify_quote_market.py 独立复算一致）

final class Card38MarketClockTests: XCTestCase {
    private let holidays = HolidayTable(days: ["2026-10-01": HolidayTable.Day(name: "国庆节", date: "2026-10-01", isOff: true)], years: [2026])

    func testSessionBoundaries() {
        let cases: [(String, QuoteMarket, String, Bool)] = [
            ("cn 09:29", .cn, "2026-10-30T09:29:00+08:00", false), ("cn 09:30", .cn, "2026-10-30T09:30:00+08:00", true),
            ("cn 11:29", .cn, "2026-10-30T11:29:00+08:00", true), ("cn 11:30", .cn, "2026-10-30T11:30:00+08:00", false),
            ("cn 12:59", .cn, "2026-10-30T12:59:00+08:00", false), ("cn 13:00", .cn, "2026-10-30T13:00:00+08:00", true),
            ("cn 14:59", .cn, "2026-10-30T14:59:00+08:00", true), ("cn 15:00", .cn, "2026-10-30T15:00:00+08:00", false),
            ("cn 周六", .cn, "2026-10-31T10:00:00+08:00", false), ("cn 国庆", .cn, "2026-10-01T10:00:00+08:00", false),
            ("hk 11:59", .hk, "2026-10-30T11:59:00+08:00", true), ("hk 12:00", .hk, "2026-10-30T12:00:00+08:00", false),
            ("hk 15:59", .hk, "2026-10-30T15:59:00+08:00", true), ("hk 16:00", .hk, "2026-10-30T16:00:00+08:00", false),
            ("us 09:29 夏令时", .us, "2026-10-30T09:29:00-04:00", false), ("us 09:30 夏令时", .us, "2026-10-30T09:30:00-04:00", true),
            ("us 15:59 夏令时", .us, "2026-10-30T15:59:00-04:00", true), ("us 冬令时 09:30", .us, "2026-11-02T09:30:00-05:00", true),
            ("us 冬令时 16:00", .us, "2026-11-02T16:00:00-05:00", false),
        ]
        for (name, m, iso, want) in cases { XCTAssertEqual(MarketClock.inSession(m, at: QFix.date(iso), holidays: holidays), want, name) }
        XCTAssertTrue(MarketClock.inSession(.crypto, at: QFix.date("2026-10-31T03:00:00+08:00"), holidays: holidays), "币永不休市")
        // 轮询窗口前后各 5 分钟
        XCTAssertTrue(MarketClock.inSession(.cn, at: QFix.date("2026-10-30T09:25:00+08:00"), holidays: holidays, slackMinutes: 5))
        XCTAssertFalse(MarketClock.inSession(.cn, at: QFix.date("2026-10-30T09:24:00+08:00"), holidays: holidays, slackMinutes: 5))
        XCTAssertTrue(MarketClock.inSession(.cn, at: QFix.date("2026-10-30T15:04:00+08:00"), holidays: holidays, slackMinutes: 5))
        XCTAssertFalse(MarketClock.inSession(.cn, at: QFix.date("2026-10-30T15:05:00+08:00"), holidays: holidays, slackMinutes: 5))
    }

    func testLastTradeTimeWins() {
        let now = QFix.date("2026-10-30T10:00:00+08:00")
        func q(_ m: QuoteMarket, ago: TimeInterval) -> Quote { Quote(ref: QuoteRef(market: m, code: m == .hk ? "hk00700" : "sh600519"), name: "x", price: 1, time: now.addingTimeInterval(-ago), source: "t") }
        XCTAssertEqual(MarketClock.phase(q(.cn, ago: 120), now: now, holidays: holidays), .open)
        XCTAssertEqual(MarketClock.phase(q(.cn, ago: 600), now: now, holidays: holidays), .open)
        XCTAssertEqual(MarketClock.phase(q(.cn, ago: 601), now: now, holidays: holidays), .closed, "时间表说开市，但成交太久没动 = 今天没开市")
        XCTAssertEqual(MarketClock.phase(q(.hk, ago: 15 * 60), now: now, holidays: holidays), .open, "港股免费行情本来就延迟 15 分钟")
        XCTAssertEqual(MarketClock.phase(q(.hk, ago: 25 * 60 + 1), now: now, holidays: holidays), .closed)
        XCTAssertEqual(MarketClock.phase(q(.cn, ago: 0), now: QFix.date("2026-10-30T16:00:00+08:00"), holidays: holidays), .closed, "收盘后")
        XCTAssertTrue(MarketClock.isDelayed(.hk)); XCTAssertFalse(MarketClock.isDelayed(.cn))
    }

    func testPollingWindow() {
        let sat = QFix.date("2026-10-31T10:00:00+08:00")
        XCTAssertFalse(MarketClock.anyOpen(markets: [.cn, .hk, .us], at: sat, holidays: holidays), "周末全部休市：不轮询")
        XCTAssertTrue(MarketClock.anyOpen(markets: [.crypto], at: sat, holidays: holidays))
        XCTAssertTrue(MarketClock.anyOpen(markets: [.cn], at: QFix.date("2026-10-30T10:00:00+08:00"), holidays: holidays))
    }

    func testBackoffSequences() {
        XCTAssertEqual((1...8).map { DataSourceClient.backoff(base: 60, cap: 1800, hits: $0) }, [60, 120, 240, 480, 960, 1800, 1800, 1800])
        XCTAssertEqual((1...7).map { DataSourceClient.backoff(base: 30, cap: 600, hits: $0) }, [30, 60, 120, 240, 480, 600, 600])
    }
}

// MARK: - C. 取数：主备、退避、零请求

final class Card38ServiceTests: XCTestCase {
    private func make(_ t: FixtureTransport, clock: FakeClock = FakeClock(), dir: URL? = nil) -> (QuoteService, URL) {
        let d = dir ?? FileManager.default.temporaryDirectory.appendingPathComponent("q38-\(UUID().uuidString)", isDirectory: true)
        let client = DataSourceClient(transport: t, clock: { clock.now })
        let defaults = UserDefaults(suiteName: "q38.\(UUID().uuidString)")!
        return (QuoteService(client: client, directory: d, settings: QuoteSettings(defaults: defaults, region: { "CN" }), catalog: QuoteCatalog.bundled(), now: { clock.now }), d)
    }

    private let sh = QuoteRef(market: .cn, code: "sh600519"), aapl = QuoteRef(market: .us, code: "usAAPL.OQ"), btc = QuoteRef(market: .crypto, code: "BTCUSDT")

    func testNoWatchlistNoRequests() async {
        let t = FixtureTransport(); let (s, _) = make(t)
        XCTAssertTrue(s.pollRefs(visible: true).isEmpty); XCTAssertFalse(s.needsPolling(visible: true))
        let r = await s.poll(visible: true)
        XCTAssertNil(r); XCTAssertEqual(t.requests.count, 0, "空自选 / 没加载：零请求")
        let b = await s.fetch([]); XCTAssertTrue(b.quotes.isEmpty); XCTAssertEqual(t.requests.count, 0)
    }

    func testStocksAndCoinsOneRequestEach() async {
        let t = FixtureTransport(); let (s, _) = make(t)
        let b = await s.fetch([sh, aapl, btc])
        XCTAssertEqual(b.quotes.count, 3); XCTAssertFalse(b.failed)
        XCTAssertEqual(b.quotes[aapl.id]?.ref, aapl); XCTAssertEqual(b.quotes[aapl.id]?.price ?? 0, 348.19, accuracy: 1e-9)
        XCTAssertEqual(Set(t.hosts()), ["qt.gtimg.cn", "data-api.binance.vision"], "三个标的 = 两个请求，每个市场一批")
        XCTAssertEqual(t.requests.count, 2)
        XCTAssertNotNil(s.cached(sh)); XCTAssertEqual(s.names.load().first { $0.id == sh.id }?.name, "贵州茅台", "名字记在本机")
    }

    func testTencentDownFallsBackToSina() async {
        let t = FixtureTransport(); t.failHosts["qt.gtimg.cn"] = 500
        let (s, _) = make(t)
        let b = await s.fetch([sh])
        XCTAssertEqual(b.quotes[sh.id]?.source, "sina"); XCTAssertEqual(t.hosts(), ["qt.gtimg.cn", "hq.sinajs.cn"])
        let ref = t.requests.last!.value(forHTTPHeaderField: "Referer")
        XCTAssertEqual(ref, "https://finance.sina.com.cn/", "新浪必须带 Referer")
    }

    func testBinanceDownFallsBackToGateAndBusyMessage() async {
        let t = FixtureTransport(); t.failHosts["data-api.binance.vision"] = 429
        let (s, _) = make(t)
        let b = await s.fetch([btc])
        XCTAssertEqual(b.quotes[btc.id]?.source, "gate"); XCTAssertTrue(s.client.status("quotes.coin." + String(["BTCUSDT"].sorted().joined(separator: ",").hashValue, radix: 36)).phase == .busy)
        // 两个源都被限流：界面显示「行情源繁忙」，不静默
        let t2 = FixtureTransport(); t2.failHosts = ["data-api.binance.vision": 429, "api.gateio.ws": 429]
        let (s2, _) = make(t2)
        let b2 = await s2.fetch([btc])
        XCTAssertTrue(b2.quotes.isEmpty); XCTAssertTrue(b2.failed || b2.rateLimited); XCTAssertTrue(s2.busy)
        XCTAssertEqual(QuoteRows.busyRow(title: "BTC").detail, L("行情源繁忙，稍后自动重试"))
    }

    func testRateLimitStopsHammering() async {
        let clock = FakeClock(); let t = FixtureTransport(); t.failHosts["data-api.binance.vision"] = 418
        let (s, _) = make(t, clock: clock)
        _ = await s.fetch([btc])
        let n1 = t.requests.filter { $0.url?.host == "data-api.binance.vision" }.count
        _ = await s.fetch([btc])
        XCTAssertEqual(t.requests.filter { $0.url?.host == "data-api.binance.vision" }.count, n1, "被限流后冷却期里不再打这个源")
        clock.advance(61)
        _ = await s.fetch([btc])
        XCTAssertEqual(t.requests.filter { $0.url?.host == "data-api.binance.vision" }.count, n1 + 1, "冷却过了才放一次")
    }

    func testSearchAndSeries() async {
        let t = FixtureTransport(); let (s, _) = make(t)
        let hits = await s.search("腾讯")
        XCTAssertEqual(hits.first?.ref.code, "hk00700"); XCTAssertLessThanOrEqual(hits.count, 3)
        let none = await s.search("微信")
        XCTAssertTrue(none.isEmpty)
        let day = await s.points(sh, .daily); XCTAssertGreaterThan(day.count, 10)
        let usIntra = await s.points(aapl, .intraday); XCTAssertFalse(usIntra.isEmpty)
        let n = t.requests.count
        _ = await s.points(sh, .daily)
        XCTAssertEqual(t.requests.count, n, "日线缓存 1 小时")
        let coin = await s.points(btc, .intraday); XCTAssertEqual(coin.count, 24)
    }

    func testWatchlistOps() {
        let t = FixtureTransport(); let (s, _) = make(t)
        XCTAssertTrue(s.add(sh, name: "贵州茅台")); XCTAssertFalse(s.add(sh), "不重复")
        for i in 0..<6 { s.add(QuoteRef(market: .cn, code: "sz00000\(i)")) }
        XCTAssertEqual(s.watch.load().filter { $0.inMenu == true }.count, 5, "进下拉最多 5 个")
        s.moveToTop(QuoteRef(market: .cn, code: "sz000005")); XCTAssertEqual(s.watch.load().first?.code, "sz000005")
        s.remove(sh); XCTAssertFalse(s.contains(sh))
        XCTAssertEqual(QuoteRows.watchlistBucket(0), "0"); XCTAssertEqual(QuoteRows.watchlistBucket(5), "1-5"); XCTAssertEqual(QuoteRows.watchlistBucket(11), "11-20"); XCTAssertEqual(QuoteRows.watchlistBucket(21), "20+")
        // 条目只存市场 + 代码 + 备注名（+ 要不要进下拉），不存价格和名字
        let json = String(data: (try? Data(contentsOf: s.watch.fileURL)) ?? Data(), encoding: .utf8) ?? ""
        XCTAssertFalse(json.contains("贵州茅台") || json.contains("price"))
    }

    func testPollGatesOnVisibility() {
        let t = FixtureTransport(); let (s, _) = make(t)
        s.add(sh)
        XCTAssertTrue(s.needsPolling(visible: true)); XCTAssertFalse(s.needsPolling(visible: false), "不可见又没有到价提醒：不用后台轮询")
        s.addAlert(sh, level: 1500, currentPrice: 1392)
        XCTAssertTrue(s.needsPolling(visible: false), "有打开的到价提醒：后台 30 秒一次")
        XCTAssertEqual(s.pollRefs(visible: false).map(\.id), [sh.id])
    }
}

// MARK: - D. 到价提醒

final class Card38AlertTests: XCTestCase {
    private let btc = QuoteRef(market: .crypto, code: "BTCUSDT")
    private func quote(_ p: Double) -> [String: Quote] { [btc.id: Quote(ref: btc, name: "BTC", price: p, pct: 1, source: "t")] }
    private func service(_ clock: FakeClock) -> QuoteService {
        QuoteService(client: DataSourceClient(transport: FixtureTransport(), clock: { clock.now }), directory: FileManager.default.temporaryDirectory.appendingPathComponent("q38a-\(UUID().uuidString)"),
                     settings: QuoteSettings(defaults: UserDefaults(suiteName: "q38a.\(UUID().uuidString)")!, region: { "US" }), now: { clock.now })
    }

    func testCrossesOnceAndNeedsRearm() {
        let clock = FakeClock(); let s = service(clock)
        var fired: [AlertRule] = []
        s.onAlert = { r, _ in fired.append(r) }
        let rule = s.addAlert(btc, level: 80000, currentPrice: 77000)!
        XCTAssertEqual(rule.direction, "up")
        for p in [77000.0, 77500, 80100] { s.evaluateAlerts(with: quote(p), at: clock.now); clock.advance(30) }
        XCTAssertEqual(fired.count, 0, "刚越过，还在去抖里")
        s.evaluateAlerts(with: quote(80200), at: clock.now)
        XCTAssertEqual(fired.count, 1, "30 秒后仍在上方 = 穿越，响一次")
        XCTAssertFalse(s.alerts.load()[0].armed, "一次性：响完变成未打开")
        for p in [79000.0, 81000, 82000] { clock.advance(30); s.evaluateAlerts(with: quote(p), at: clock.now) }
        XCTAssertEqual(fired.count, 1, "没重新打开不会再响")
        s.rearm(rule.id)
        XCTAssertTrue(s.alerts.load()[0].armed)
    }

    func testFakeSpikeAndWrongSideDoNotFire() {
        let clock = FakeClock(); let s = service(clock)
        var n = 0; s.onAlert = { _, _ in n += 1 }
        _ = s.addAlert(btc, level: 80000, currentPrice: 77000)
        for p in [77000.0, 80100, 79000] { s.evaluateAlerts(with: quote(p), at: clock.now); clock.advance(30) }
        XCTAssertEqual(n, 0, "一闪而过的假突破不响")
        let down = s.addAlert(btc, level: 70000, currentPrice: 77000)!
        XCTAssertEqual(down.direction, "down")
        XCTAssertNil(s.addAlert(btc, level: -1, currentPrice: 1)); XCTAssertNil(s.addAlert(btc, level: .nan, currentPrice: 1))
    }

    /// 通知文案只陈述价格事实：八种语言里都没有买卖、建议、推荐
    func testNoticeHasNoAdviceInAnyLanguage() {
        defer { Localizer.languageOverride = "zh-Hans" }
        let forbidden = ["买入", "卖出", "建议", "推荐", "抄底", "追涨", "加仓", "减仓", "买进", "賣出", "買入", "建議", "推薦", "buy", "sell", "advice", "recommend", "should", "invest",
                         "買う", "売る", "おすすめ", "추천", "매수", "매도", "kaufen", "verkaufen", "empfehl", "acheter", "vendre", "conseil", "comprar", "vender", "recomend"]
        for lang in ["zh-Hans", "zh-Hant", "en", "ja", "ko", "de", "fr", "es"] {
            Localizer.languageOverride = lang
            let n = QuoteRows.alertNotice(name: "BTC", priceText: "80,000 USDT")
            let text = (n.title + " " + n.body).lowercased()
            XCTAssertTrue(n.body.contains("BTC") && n.body.contains("80,000 USDT"), lang)
            for w in forbidden { XCTAssertFalse(text.contains(w.lowercased()), "\(lang) 文案里出现了「\(w)」：\(text)") }
        }
        Localizer.languageOverride = "zh-Hans"
        XCTAssertEqual(QuoteRows.alertNotice(name: "BTC", priceText: "80,000 USDT").body, "BTC 现价 80,000 USDT，已达到你设的价格")
    }

    /// 源码里面向用户的字符串不出现买卖建议用词（免责一句「不构成投资建议」是唯一例外）
    func testSourceStringsHaveNoAdviceWords() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/NextStepKit/Quotes", isDirectory: true)
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        XCTAssertFalse(files.isEmpty)
        for f in files {
            for (i, line) in (try String(contentsOf: f, encoding: .utf8)).components(separatedBy: "\n").enumerated() where line.contains("L(\"") {
                if line.contains("不构成投资建议") { continue }
                for w in ["买入", "卖出", "建议", "推荐", "抄底", "追涨", "加仓", "减仓"] { XCTAssertFalse(line.contains(w), "\(f.lastPathComponent):\(i + 1) 含「\(w)」") }
            }
        }
    }

    @MainActor
    func testNotificationGoesThroughGateAsQuietUserSet() {
        let gate = NotificationGate()
        var out: [OutgoingNotification] = []
        gate.poster = { out.append($0) }
        gate.state = { DisturbState(meeting: true) }
        _ = gate.send(OutgoingNotification(id: "quote.alert.x", title: "t", body: "b", sound: false, disturb: .userSet))
        XCTAssertEqual(out.count, 1); XCTAssertTrue(out[0].quiet, "开会时到价提醒照出，但只出安静通知"); XCTAssertFalse(out[0].sound)
    }
}

// MARK: - E. 面板口令

@MainActor
final class Card38PanelTests: XCTestCase {
    private var lastMenus = MenuSectionRegistry(plugins: { [.quotes] })
    private var keep: QuoteModule?
    private func rig(_ t: FixtureTransport = FixtureTransport()) -> (QuoteModule, QuoteService, PanelProviderRegistry, CommandTable, TickScheduler) {
        let clock = FakeClock(QFix.date("2026-10-30T10:00:00+08:00"))
        _ = clock
        let service = QuoteService(client: DataSourceClient(transport: t), directory: FileManager.default.temporaryDirectory.appendingPathComponent("q38p-\(UUID().uuidString)"),
                                   settings: QuoteSettings(defaults: UserDefaults(suiteName: "q38p.\(UUID().uuidString)")!, region: { "CN" }))
        let registry = PanelProviderRegistry(), commands = CommandTable(), driver = ManualDriver()
        let sched = TickScheduler(driver: driver, plugins: { [.quotes] }, now: { Date() })
        lastMenus = MenuSectionRegistry(plugins: { [.quotes] })
        let module = QuoteModule(service: service, registry: registry, commands: commands, menus: lastMenus, scheduler: sched,
                                 hooks: PluginHooks(plugins: { [.quotes] }, center: NotificationCenter(), scheduler: { sched }), readouts: ReadoutCenter())
        module.track = { _ in }
        keep = module
        module.install(message: { _ in }, openPanel: { _ in })
        return (module, service, registry, commands, sched)
    }

    private func home(_ registry: PanelProviderRegistry) -> PanelHomeModel {
        var src = PanelSearchSources(now: Date(), toolContext: ToolContext(enabled: Set(ToolPlugin.allCases)))
        src.providers = registry
        let h = PanelHomeModel(entry: EntryModel(EntryInputs(), now: Date()), chips: [], sources: src)
        h.scheduler = { _, _ in }
        return h
    }

    private func waitUntil(_ timeout: TimeInterval = 8, _ cond: @MainActor () -> Bool) async {
        let end = Date().addingTimeInterval(timeout)
        while !cond(), Date() < end { try? await Task.sleep(nanoseconds: 20_000_000) }
    }

    func testGateWhatLooksLikeAQuote() {
        let c = QuoteCatalog.bundled()
        func m(_ s: String) -> String? { QuoteGate.match(s, catalog: c, known: Set<String>()) }
        for s in ["btc", "BTC", "比特币", "eth", "doge", "茅台", "aapl", "腾讯", "600519", "00700", "sh600519", "usAAPL", "bitcoin", "btcusdt"] { XCTAssertNotNil(m(s), s) }
        XCTAssertEqual(m("行情 微信"), "=微信"); XCTAssertEqual(m("股价 小米"), "=小米"); XCTAssertEqual(m("q nio"), "=nio")
        for s in ["微信", "note", "mail", "chrome", "123456", "dash", "flow", "op", "计算器", "100 美元", "今天喝水", ""] { XCTAssertNil(m(s), "不该当成行情：\(s)") }
        XCTAssertNotNil(QuoteGate.match("微信读书", catalog: c, known: ["微信读书"]), "自选里 / 查过的名字认得")
        XCTAssertEqual(QuoteGate.intent("btc", catalog: c), .coin(c.coin(matching: "btc")!)); XCTAssertEqual(QuoteGate.intent("600519", catalog: c), .code(QuoteRef(market: .cn, code: "sh600519")))
        XCTAssertEqual(QuoteGate.intent("00700", catalog: c), .code(QuoteRef(market: .hk, code: "hk00700"))); XCTAssertEqual(QuoteGate.intent("=茅台", catalog: c), .name("茅台"))
        XCTAssertGreaterThanOrEqual(c.coins.count, 100)
    }

    func testBtcPlaceholderThenPrice() async {
        let (_, _, registry, _, _) = rig()
        let h = home(registry)
        h.query = "btc"
        guard let idx = h.results.firstIndex(where: { $0.providerKey != nil }) else { return XCTFail("没有占位行") }
        XCTAssertEqual(h.results[idx].detail, L("正在取…")); XCTAssertEqual(h.results[idx].title, "BTC")
        await waitUntil { h.results.contains { $0.trailing != nil } }
        let row = h.results.first { $0.trailing != nil }!
        XCTAssertEqual(row.trailing?.value, "77,862.15"); XCTAssertEqual(row.trailing?.sub, "▼ -4.49%"); XCTAssertEqual(row.trailing?.tone, .negative)
        XCTAssertEqual(row.trailing?.spark.count, 24); XCTAssertEqual(row.command, .providerAction(id: "quotes.add", payload: "crypto|BTCUSDT|BTC"))
        XCTAssertFalse(row.actions.isEmpty); XCTAssertEqual(row.charts.count, 2)
        // → 展开：动作里有加入自选、提醒（只陈述价格）
        let titles = row.actions.map(\.title)
        XCTAssertTrue(titles.contains(L("加入自选"))); XCTAssertTrue(titles.contains { $0.contains("81,800") }, "提醒价位取 3 位有效数字")
    }

    func testMaotaiAndTencentByName() async {
        let (_, _, registry, _, _) = rig()
        let h = home(registry)
        h.query = "茅台"
        await waitUntil { h.results.contains { $0.trailing != nil } }
        let row = h.results.first { $0.trailing != nil }
        XCTAssertEqual(row?.title, "贵州茅台"); XCTAssertEqual(row?.trailing?.value, "1,392.05"); XCTAssertEqual(row?.trailing?.sub, "▲ +2.81%")
        XCTAssertEqual(row?.trailing?.tone, .positive); XCTAssertEqual(row?.detail.contains("600519"), true)
        XCTAssertEqual(row?.trailing?.badges.contains(L("延迟")), false)
        h.query = "腾讯"
        await waitUntil { h.results.contains { $0.trailing != nil } }
        let hk = h.results.first { $0.trailing != nil }
        XCTAssertEqual(hk?.trailing?.badges.contains(L("延迟")), true, "港股标延迟")
    }

    func testUnrelatedQueryNeverShowsAQuoteRow() async {
        let t = FixtureTransport(); let (_, _, registry, _, _) = rig(t)
        let h = home(registry)
        for q in ["微信", "note", "chrome", "100 美元"] {
            h.query = q
            XCTAssertNil(h.results.first { $0.providerKey != nil }, "不像行情的话不出占位行：\(q)")
        }
        try? await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(t.requests.count, 0, "不像行情的话零请求")
    }

    func testExplicitPrefixWithNoHitRemovesPlaceholder() async {
        let (_, _, registry, _, _) = rig()
        let h = home(registry)
        h.query = "行情 微信"
        XCTAssertNotNil(h.results.first { $0.providerKey != nil }, "显式前缀先出占位行")
        await waitUntil { h.results.first { $0.providerKey != nil } == nil }
        XCTAssertNil(h.results.first { $0.trailing != nil }); XCTAssertFalse(h.results.contains { $0.title == "微信" && $0.detail == L("取不到，过会再试") }, "没有命中：占位行直接消失，不留「取不到」")
        XCTAssertTrue(h.results.indices.contains(h.highlighted) || h.results.isEmpty)
    }

    func testWatchlistViaPanelAndCommands() async {
        let (module, service, registry, commands, _) = rig()
        _ = module
        let h = home(registry)
        h.query = "自选"
        XCTAssertEqual(h.results.first { $0.title == L("还没有自选") }?.detail, L("打「btc」「茅台」，回车加入自选"), "空自选")
        // 命令表：加入、置顶、提醒、移出
        _ = commands.run(commandID: "quotes.add", via: .home, payload: "cn|sh600519|贵州茅台")
        _ = commands.run(commandID: "quotes.add", via: .home, payload: "crypto|BTCUSDT|BTC")
        XCTAssertEqual(service.watch.load().count, 2)
        _ = commands.run(commandID: "quotes.top", via: .home, payload: "crypto|BTCUSDT")
        XCTAssertEqual(service.watch.load().first?.code, "BTCUSDT")
        _ = commands.run(commandID: "quotes.alert", via: .home, payload: "crypto|BTCUSDT|up|80000|77862.15")
        XCTAssertEqual(service.alerts.load().first?.level, 80000)
        h.query = ""; h.query = "自选"
        await waitUntil { h.results.filter { $0.trailing != nil }.count == 2 }
        XCTAssertEqual(h.results.filter { $0.trailing != nil }.map(\.title), ["BTC", "贵州茅台"].map { $0 == "BTC" ? (h.results.first { $0.trailing != nil }?.title ?? "") : $0 }, "自选按用户顺序")
        XCTAssertEqual(h.results.filter { $0.trailing != nil }.count, 2)
        _ = commands.run(commandID: "quotes.remove", via: .home, payload: "cn|sh600519")
        XCTAssertEqual(service.watch.load().count, 1)
        XCTAssertNotNil(commands.spec("quotes.watchlist")); XCTAssertTrue(commands.spec("quotes.watchlist")!.canPin && commands.spec("quotes.watchlist")!.canBind)
    }

    func testMenuSectionMaxFiveAndDimmedWhenClosed() async {
        let (_, service, _, _, _) = rig()
        XCTAssertTrue(lastMenus.resolve().isEmpty, "没有勾进下拉的自选：整节不出现")
        for i in 1...7 { service.add(QuoteRef(market: .cn, code: "sz00000\(i)")) }
        XCTAssertEqual(service.watch.load().filter { $0.inMenu == true }.count, 5)
        let sections = lastMenus.resolve()
        XCTAssertEqual(sections.map(\.id), ["prices"]); XCTAssertEqual(sections[0].slot, .readout); XCTAssertEqual(sections[0].lines.count, 5, "价格行最多 5 行")
        XCTAssertTrue(sections[0].lines.allSatisfy { $0.dimmed }, "还没有数据 / 休市：灰显")
        // 有数据后：文字是「名称 · 现价 涨跌幅」
        await service.ensureFresh(service.watchRefs, holidays: HolidayTable(days: [:], years: []))
        let line = lastMenus.resolve()[0].lines.first { $0.title.contains("平安银行") }
        XCTAssertNotNil(line); XCTAssertTrue(line!.title.contains("▲") || line!.title.contains("▼") || line!.title.contains("—"))
    }

    func testPluginOffMeansInvisibleAndSilent() {
        let t = FixtureTransport()
        let service = QuoteService(client: DataSourceClient(transport: t), directory: FileManager.default.temporaryDirectory.appendingPathComponent("q38o-\(UUID().uuidString)"))
        let registry = PanelProviderRegistry()
        let menus = MenuSectionRegistry(plugins: { [] })
        let sched = TickScheduler(driver: ManualDriver(), plugins: { [] }, now: { Date() })
        let module = QuoteModule(service: service, registry: registry, commands: CommandTable(), menus: menus, scheduler: sched,
                                 hooks: PluginHooks(plugins: { [] }, center: NotificationCenter(), scheduler: { sched }), readouts: ReadoutCenter())
        module.install(message: { _ in }, openPanel: { _ in })
        service.add(QuoteRef(market: .cn, code: "sh600519"))
        XCTAssertTrue(registry.hits(for: "btc", loaded: []).isEmpty); XCTAssertTrue(registry.hits(for: "自选", loaded: []).isEmpty, "没加载：面板里不以任何形式出现")
        XCTAssertTrue(menus.resolve().isEmpty, "没加载：菜单里整节不出现")
        XCTAssertNil(sched.nextWake, "没加载：不排任何计划")
        XCTAssertEqual(t.requests.count, 0)
    }

    func testPollSubscriptionOnlyWhenNeeded() {
        let (_, service, _, _, sched) = rig()
        XCTAssertTrue(sched.subscriptionIDs.contains("quotes.poll"))
        XCTAssertNil(sched.nextWake, "没自选：定时器都不开")
        service.add(QuoteRef(market: .crypto, code: "BTCUSDT"))
        sched.setVisible(true, source: "panel")
        XCTAssertNotNil(sched.nextWake, "面板可见 + 有自选：排上 5 秒")
    }

    func testTelemetryWhitelistAndNoContent() {
        for e in [TelemetryEvent.quoteQuery, .quoteWatchlistSize(bucket: "6-10"), .quoteAlertFired] {
            let allowed = TelemetryEvent.allowedKeys[e.name] ?? []
            XCTAssertTrue(Set(e.properties.keys).isSubset(of: allowed), e.name)
            for v in e.properties.values { XCTAssertTrue(["6-10"].contains("\(v)")) }
        }
        XCTAssertEqual(TelemetryEvent.quoteQuery.name, "quote_query"); XCTAssertEqual(TelemetryEvent.quoteWatchlistSize(bucket: "x").properties["bucket"] as? String, "other")
        XCTAssertEqual(TelemetryEvent.quoteAlertFired.name, "quote_alert_fired")
    }

    func testColorSchemeFollowsRegion() {
        let d = UserDefaults(suiteName: "q38c.\(UUID().uuidString)")!
        XCTAssertTrue(QuoteSettings(defaults: d, region: { "CN" }).redUp); XCTAssertTrue(QuoteSettings(defaults: d, region: { "HK" }).redUp)
        XCTAssertTrue(QuoteSettings(defaults: d, region: { "TW" }).redUp); XCTAssertFalse(QuoteSettings(defaults: d, region: { "US" }).redUp)
        let s = QuoteSettings(defaults: d, region: { "US" })
        s.colorScheme = .redUp; XCTAssertTrue(s.redUp); s.colorScheme = .greenUp; XCTAssertFalse(QuoteSettings(defaults: d, region: { "CN" }).redUp)
    }

    func testCryptoCNYUsesRateAndMarksApprox() {
        let d = UserDefaults(suiteName: "q38f.\(UUID().uuidString)")!
        let s = QuoteSettings(defaults: d, region: { "CN" }); s.cryptoCurrency = .cny
        let c = QuoteRows.Context(now: Date(), holidays: HolidayTable(days: [:], years: []), settings: s, catalog: .shared, usdCNY: 7.2, zh: true)
        let q = Quote(ref: QuoteRef(market: .crypto, code: "BTCUSDT"), name: "BTC", price: 100, pct: 1, source: "t")
        XCTAssertEqual(QuoteRows.priceText(q, c), "约 ¥720.00")
        var noFX = c; noFX.usdCNY = nil
        XCTAssertEqual(QuoteRows.priceText(q, noFX), "100.00", "汇率没加载：退回 USDT 价")
        XCTAssertEqual(QuoteRows.title(q, note: nil, c), "比特币"); XCTAssertEqual(QuoteRows.title(q, note: "我的币", c), "我的币")
    }
}
