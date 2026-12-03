import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 0.38.0 卡 38「行情」离屏出图：设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/<名>-<light|dark>.png`（中英 × 深浅），否则只做非空断言。
/// 数据全是固件（真实响应），示例标的都是常见的；界面里没有任何投资建议字样。
@MainActor
final class Card38RenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans"; QuoteSettings.shared.colorScheme = .auto }

    private let openNow = QFix.date("2026-10-30T10:00:00+08:00")
    private let closedNow = QFix.date("2026-10-31T10:00:00+08:00")
    private let holidays = HolidayTable(days: [:], years: [2026])

    private func ctx(_ now: Date, zh: Bool) -> QuoteRows.Context {
        QuoteRows.Context(now: now, holidays: holidays, settings: QuoteSettings.shared, catalog: .shared, usdCNY: nil, zh: zh)
    }

    private struct Data {
        var a: Quote, hk: Quote, us: Quote, btc: Quote, halted: Quote, idx: Quote
        var aSpark: [Double], hkSpark: [Double], usSpark: [Double], btcSpark: [Double], aDaily: [Double], btcDaily: [Double]
    }

    private func data() -> Data {
        let tx = QuoteParse.tencent(QFix.gbk("tx_a.raw")).merging(QuoteParse.tencent(QFix.gbk("tx_hk.raw"))) { a, _ in a }
            .merging(QuoteParse.tencent(QFix.gbk("tx_us.raw"))) { a, _ in a }.merging(QuoteParse.tencent(QFix.gbk("tx_halt.raw"))) { a, _ in a }
        func q(_ k: String, _ ref: QuoteRef) -> Quote { var x = tx[k]!; x.ref = ref; return x }
        var btc = QuoteParse.binance24h(QFix.data("bn_24hr.json"))["BTCUSDT"]!
        btc.name = "BTC"
        return Data(a: q("sh600519", QuoteRef(market: .cn, code: "sh600519")), hk: q("hk00700", QuoteRef(market: .hk, code: "hk00700")),
                    us: q("usAAPL", QuoteRef(market: .us, code: "usAAPL.OQ")), btc: btc, halted: q("sz000024", QuoteRef(market: .cn, code: "sz000024")),
                    idx: q("sh000001", QuoteRef(market: .cn, code: "sh000001")),
                    aSpark: QuoteParse.tencentMinute(QFix.data("minute_sh600519.json"), code: "sh600519"), hkSpark: QuoteParse.tencentMinute(QFix.data("minute_hk00700.json"), code: "hk00700"),
                    usSpark: QuoteParse.tencentMinute(QFix.data("minute_usAAPL.json"), code: "usAAPL.OQ"), btcSpark: QuoteParse.binanceKlines(QFix.data("bn_klines_btc.json")),
                    aDaily: QuoteParse.tencentKline(QFix.data("kline_sh600519.json"), code: "sh600519"), btcDaily: QuoteParse.binanceKlines(QFix.data("bn_klines_btc.json")))
    }

    private func panel(_ query: String, providers: PanelProviderRegistry) -> some View {
        var src = PanelSearchSources(now: Date(), toolContext: ToolContext(enabled: Set(ToolPlugin.allCases)))
        src.providers = providers
        let home = PanelHomeModel(entry: EntryModel(EntryInputs(), now: Date()), chips: [], sources: src)
        home.scheduler = { _, _ in }
        home.pinService = PinService(store: PinnedEntryStore(defaults: UserDefaults(suiteName: "c38.\(UUID().uuidString)")!))
        home.query = query
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = home.entry; model.home = home; model.mode = .home
        return PanelRootView(model: model).padding(16)
    }

    private func registry(_ rows: [ProviderRow]) -> PanelProviderRegistry {
        let r = PanelProviderRegistry()
        r.register(PanelProvider(id: "q", plugin: nil, match: .custom { $0 }, maxRows: 12) { _, _ in .rows(rows) })
        return r
    }

    private func pendingRegistry() -> PanelProviderRegistry {
        let r = PanelProviderRegistry()
        r.register(PanelProvider(id: "q", plugin: nil, match: .custom { $0 }) { rest, _ in
            .pending(placeholder: ProviderRow.placeholder(title: "BTC", symbol: "bitcoinsign.circle", score: 110), timeout: 30) { try? await Task.sleep(nanoseconds: 60_000_000_000); return nil }
        })
        return r
    }

    private func nowMenu(_ lines: [(String, Bool)]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L("近似图：真实菜单是系统绘制")).font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 12).padding(.bottom, 4)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                Text(l.0).font(.system(size: 13).monospacedDigit()).foregroundStyle(l.1 ? Color.primary : Color.secondary).padding(.horizontal, 12).frame(height: 22, alignment: .leading)
            }
            Rectangle().fill(Color.primary.opacity(0.15)).frame(height: 1).padding(.vertical, 4)
            Text(L("设置…")).font(.system(size: 13)).padding(.horizontal, 12).frame(height: 22, alignment: .leading)
        }
        .frame(width: 330, alignment: .leading).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .windowBackgroundColor)))
    }

    private struct NoticeMock: View {
        let title: String, text: String
        var body: some View {
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 9).fill(ZapthenStyle.skyTop).frame(width: 36, height: 36).overlay(Image(systemName: "chart.line.uptrend.xyaxis").foregroundStyle(ZapthenStyle.skyInk))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Text(text).font(.system(size: 13)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(12).frame(width: 340).background(RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .windowBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.1)))
        }
    }

    private func settingsPage(_ service: QuoteService) -> some View {
        SettingsScroll(title: L("小工具"), subtitle: L("在面板里打一句话就能算、能做。")) { QuoteSettingsGroups(service: service) }
            .frame(width: 594, height: 760).background(ZapthenStyle.pageBackground).tint(ZapthenStyle.controlTint)
    }

    func testRenderQuoteSet() throws {
        let d = data()
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("c38r-\(UUID().uuidString)")
        let service = QuoteService(client: DataSourceClient(transport: FixtureTransport()), directory: tmp, settings: QuoteSettings.shared)
        for q in [d.a, d.hk, d.us, d.btc] { _ = service.add(q.ref) }
        service.watch.update { l in for i in l.indices { l[i].inMenu = i < 4 } }
        service.names.update { $0 = [KnownName(ref: d.a.ref, name: "贵州茅台"), KnownName(ref: d.hk.ref, name: "腾讯控股"), KnownName(ref: d.us.ref, name: "苹果")] }
        service.addAlert(d.btc.ref, level: 80000, currentPrice: d.btc.price)
        service.addAlert(d.a.ref, level: 1500, currentPrice: d.a.price)

        var shots: [(String, String, Bool, Foundation.Data)] = []
        defer { QuoteSettings.shared.colorScheme = .auto }
        for (lang, dark) in [("zh-Hans", false), ("zh-Hans", true), ("en", false), ("en", true)] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            func add(_ name: String, _ v: some View) throws { shots.append((name, lang, dark, try RenderHarness.png(v, dark: dark))) }
            QuoteSettings.shared.colorScheme = .redUp
            let c = ctx(openNow, zh: zh)
            let rowA = QuoteRows.row(d.a, inWatch: false, intraday: d.aSpark, daily: d.aDaily, c)
            let rowHK = QuoteRows.row(d.hk, inWatch: false, intraday: d.hkSpark, daily: [], c)
            let rowUS = QuoteRows.row(d.us, inWatch: false, intraday: d.usSpark, daily: [], c)
            let rowBTC = QuoteRows.row(d.btc, inWatch: false, intraday: d.btcSpark, daily: d.btcDaily, c)
            try add("面板-A股", panel("600519", providers: registry([rowA])))
            try add("面板-港股-延迟", panel("00700", providers: registry([rowHK])))
            try add("面板-美股", panel("aapl", providers: registry([rowUS])))
            try add("面板-币", panel("btc", providers: registry([rowBTC])))
            try add("面板-占位", panel("btc", providers: pendingRegistry()))
            // 回填后的同一位置
            try add("面板-回填", panel("btc", providers: registry([rowBTC])))
            // 自选：红涨绿跌 / 绿涨红跌
            let watch = [d.a, d.hk, d.us, d.btc].map { q -> ProviderRow in
                var r = QuoteRows.row(q, inWatch: true, intraday: q.ref.id == d.a.ref.id ? d.aSpark : (q.ref.market == .hk ? d.hkSpark : (q.ref.market == .us ? d.usSpark : d.btcSpark)), daily: [], c)
                r.commandID = nil; return r
            }
            try add("自选-红涨绿跌", panel("自选", providers: registry(watch)))
            QuoteSettings.shared.colorScheme = .greenUp
            let watchG = [d.a, d.hk, d.us, d.btc].map { q -> ProviderRow in
                var r = QuoteRows.row(q, inWatch: true, intraday: q.ref.id == d.a.ref.id ? d.aSpark : (q.ref.market == .hk ? d.hkSpark : (q.ref.market == .us ? d.usSpark : d.btcSpark)), daily: [], c)
                r.commandID = nil; return r
            }
            try add("自选-绿涨红跌", panel("自选", providers: registry(watchG)))
            QuoteSettings.shared.colorScheme = .redUp
            // 休市 / 停牌
            let cc = ctx(closedNow, zh: zh)
            let closed = [QuoteRows.row(d.a, inWatch: true, intraday: d.aSpark, daily: [], cc), QuoteRows.row(d.hk, inWatch: true, intraday: d.hkSpark, daily: [], cc),
                          QuoteRows.row(d.halted, note: nil, inWatch: true, intraday: [], daily: [], cc), QuoteRows.row(d.btc, inWatch: true, intraday: d.btcSpark, daily: [], cc)]
            try add("休市", panel("自选", providers: registry(closed)))
            try add("数据源繁忙", panel("btc", providers: registry([QuoteRows.busyRow(title: "BTC")])))
            try add("空自选", panel("自选", providers: registry([ProviderRow(title: L("还没有自选"), detail: L("打「btc」「茅台」，回车加入自选"), symbol: "star")])))
            // 下拉价格节（近似图）：开市 / 休市灰显
            let mr = [d.a, d.hk, d.us, d.btc].map { q -> (String, Bool) in
                let ph = MarketClock.phase(q, now: openNow, holidays: holidays)
                return (QuoteRows.menuReadout(q, note: nil, phase: ph, c, at: openNow).menuText, ph == .open)
            }
            try add("下拉-价格节", nowMenu(mr))
            // 设置
            try add("设置-行情", settingsPage(service))
            // 到价通知样张
            let n = QuoteRows.alertNotice(name: "BTC", priceText: "80,000 USDT")
            try add("到价通知", NoticeMock(title: n.title, text: n.body).padding(16))
            // 展开块
            var exp = QuoteRows.row(d.btc, inWatch: false, intraday: d.btcSpark, daily: d.btcDaily, c)
            exp.commandID = "quotes.add"
            let expandedView = VStack(spacing: 4) { SearchRowView(row: SearchRow(id: 0, kind: .action, command: .notice(text: "x"), title: exp.title, detail: exp.detail, symbol: exp.symbol, iconPath: nil, score: 1, digit: 1, trailing: exp.trailing, charts: exp.charts, actions: exp.actions), highlighted: true)
                ProviderExpandView(row: SearchRow(id: 0, kind: .action, command: .notice(text: "x"), title: exp.title, detail: exp.detail, symbol: exp.symbol, iconPath: nil, score: 1, digit: 1, trailing: exp.trailing, charts: exp.charts, actions: exp.actions), cursor: 0, chart: 0, run: { _ in }) }
                .frame(width: 560).padding(16).background(ZapthenStyle.pageBackground)
            try add("展开-分时与提醒", expandedView)
        }
        XCTAssertGreaterThanOrEqual(shots.count, 4 * 15)
        for s in shots { XCTAssertGreaterThan(s.3.count, 800, "\(s.1)/\(s.0) 过小，疑似空白") }
        guard ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] != nil else { return }
        for s in shots {
            let dir = RenderHarness.outDir.appendingPathComponent(s.1, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try s.3.write(to: dir.appendingPathComponent("\(s.0)-\(s.2 ? "dark" : "light").png"))
        }
    }
}
