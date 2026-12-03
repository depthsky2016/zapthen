import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 0.44.0 卡 46「网络小工具」离屏出图：设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/<名>-<light|dark>.png`（中英 × 深浅），否则只做非空断言。
/// 示例一律用 example.com 和文档保留地址（192.0.2.0/24、198.51.100.0/24、203.0.113.0/24、2001:db8::/32），没有任何真实 IP、域名或文件夹名。
@MainActor
final class Card46RenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private let now = NetDates.parseISO("2027-07-20T00:00:00Z")!

    private func panel(_ query: String, _ rows: [ProviderRow], expand: Bool = false) -> some View {
        let reg = PanelProviderRegistry()
        reg.register(PanelProvider(id: "net", plugin: .network, match: .custom { $0 }, maxRows: 12) { _, _ in .rows(rows) })
        var src = PanelSearchSources(now: Date(), toolContext: ToolContext(enabled: Set(ToolPlugin.allCases)))
        src.providers = reg
        let home = PanelHomeModel(entry: EntryModel(EntryInputs(), now: Date()), chips: [], sources: src)
        home.scheduler = { _, _ in }
        home.pinService = PinService(store: PinnedEntryStore(defaults: UserDefaults(suiteName: "c46r.\(UUID().uuidString)")!))
        home.query = Localizer.effectiveLanguage.hasPrefix("en") ? Self.english(query) : query
        if expand, let i = home.results.firstIndex(where: { !$0.actions.isEmpty }) { home.toggleExpand(row: i) }
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = home.entry; model.home = home; model.mode = .home
        return PanelRootView(model: model).padding(16)
    }

    /// 英文界面里口令也用英文说法（和真实使用一致）
    static func english(_ q: String) -> String {
        for (zh, en) in [("我的域名", "my domains"), ("域名 ", "domain "), ("证书 ", "cert "), ("端口 ", "port ")] where q.hasPrefix(zh) { return en + q.dropFirst(zh.count) }
        return q
    }

    private func shoot(_ name: String, _ query: String, _ rows: @autoclosure () throws -> [ProviderRow], expand: Bool = false) throws {
        try RenderHarness.eachVariant { lang, dark in
            try RenderHarness.onDesktop(panel(query, try rows(), expand: expand), dark: dark, lang: lang, name: name, pad: 12)
        }
    }

    // MARK: 我的 IP / 查 IP

    func testRenderMyIP() throws {
        let net = FakeNet()
        net.asn = ASNInfo(asn: 64500, holder: "EXAMPLE-NET - Example Hosting Cloud", prefix: "203.0.113.0/24")
        net.local = [LocalAddress(interface: "en0", address: IPAddress("192.168.1.23")!), LocalAddress(interface: "utun4", address: IPAddress("198.18.0.1")!)]
        let sem = expectation(description: "report")
        var report: MyIPReport!
        Task { report = await NetService(backend: net).myIP(); sem.fulfill() }
        wait(for: [sem], timeout: 5)
        try shoot("01-我的IP", "ip", NetRows.myIP(report))
        try shoot("01b-我的IP-展开", "ip", NetRows.myIP(report), expand: true)
        net.asn = ASNInfo(asn: 64501, holder: "EXAMPLE Telecom Broadband Co.", prefix: "203.0.113.0/24")
        let sem2 = expectation(description: "report2")
        Task { report = await NetService(backend: net).myIP(); sem2.fulfill() }
        wait(for: [sem2], timeout: 5)
        try shoot("01c-我的IP-家用宽带", "ip", NetRows.myIP(report))
    }

    func testRenderIPQuery() throws {
        let r = IPReport(ip: IPAddress("203.0.113.9")!, scope: .publicNet, asn: ASNInfo(asn: 64500, holder: "EXAMPLE-NET - Example Network, Inc.", prefix: "203.0.113.0/24"),
                         network: RDAPNetwork(name: "EXAMPLE-NET-1", handle: "NET-203-0-113-0-1", country: "US", range: "203.0.113.0/24", org: "Example Network, Inc."), ptr: ["host.example.com"], lookupFailed: false)
        try shoot("02-查IP", "ip 203.0.113.9", NetRows.ip(r))
        try shoot("02b-查IP-内网地址不联网", "ip 192.168.1.1", NetRows.ip(IPReport(ip: IPAddress("192.168.1.1")!, scope: .privateNet, asn: nil, network: nil, ptr: [], lookupFailed: false)))
        try shoot("10-回车确认行", "域名 example.com", NetRows.prompt(.domain("example.com"), raw: "域名 example.com"))
    }

    // MARK: 域名、DNS、证书

    func testRenderDomainDNSAndCert() throws {
        let info = try XCTUnwrap(RDAPParser.domain(NFix.data("rdap-domain-example.com.json")))
        try shoot("03-域名信息", "域名 example.com", NetRows.domain(.found(info), name: "example.com", now: now, watched: false))
        try shoot("03b-域名信息-展开", "域名 example.com", NetRows.domain(.found(info), name: "example.com", now: now, watched: false), expand: true)
        let far = NetDates.parseISO("2026-10-31T00:00:00Z")!
        try shoot("03c-域名信息-很久才到期", "域名 example.com", NetRows.domain(.found(info), name: "example.com", now: far, watched: true))

        let diff = DNSReport(host: "example.com", type: .a, local: DNSAnswer(records: ["203.0.113.5"]), domestic: DNSAnswer(records: ["192.0.2.10", "192.0.2.11"]), foreign: DNSAnswer(records: ["192.0.2.10"]),
                             domesticProvider: .alidns, foreignProvider: .cloudflare, verdict: .localDiffers)
        try shoot("04-DNS对照-不一致", "dns example.com", NetRows.dns(diff))
        try shoot("04b-DNS对照-不一致展开", "dns example.com", NetRows.dns(diff), expand: true)
        let same = DNSReport(host: "example.com", type: .a, local: DNSAnswer(records: ["192.0.2.10"]), domestic: DNSAnswer(records: ["192.0.2.10", "192.0.2.11"]), foreign: DNSAnswer(records: ["192.0.2.10"]),
                             domesticProvider: .alidns, foreignProvider: .cloudflare, verdict: .consistent)
        try shoot("04c-DNS对照-一致", "dns example.com", NetRows.dns(same))
        let fake = DNSReport(host: "example.com", type: .a, local: DNSAnswer(records: ["198.18.2.36"]), domestic: DNSAnswer(records: ["192.0.2.10"]), foreign: DNSAnswer(records: ["192.0.2.10"]),
                             domesticProvider: .alidns, foreignProvider: .cloudflare, verdict: .localFakeIP)
        try shoot("04d-DNS对照-本机解析到代理假IP", "dns example.com", NetRows.dns(fake))

        let c = try XCTUnwrap(CertParser.parse([UInt8](NFix.data("cert-selfsigned.der"))))
        func cert(_ host: String) -> CertInfo { CertInfo(host: host, subject: c.subject, issuer: "Example Test CA", notBefore: c.notBefore, notAfter: c.notAfter, names: ["example.test", "*.example.test"], chainCount: 3) }
        try shoot("05-证书", "证书 example.test", NetRows.cert(.ok(cert("example.test")), host: "example.test", now: c.notAfter.addingTimeInterval(-86400 * 40)))
        try shoot("05b-证书-快到期", "证书 example.test", NetRows.cert(.ok(cert("example.test")), host: "example.test", now: c.notAfter.addingTimeInterval(-86400 * 9)))
        try shoot("05c-证书-已过期", "证书 example.test", NetRows.cert(.ok(cert("example.test")), host: "example.test", now: c.notAfter.addingTimeInterval(86400 * 12)))
        try shoot("05d-证书-域名不符", "证书 example.org", NetRows.cert(.ok(cert("example.org")), host: "example.org", now: c.notAfter.addingTimeInterval(-86400 * 40)))
    }

    // MARK: 连通、子网

    func testRenderConnectivityAndSubnet() throws {
        try shoot("06a-ping", "ping 192.0.2.1", NetRows.ping(PingResult(sent: 4, received: 4, minMs: 10.2, avgMs: 12.34, maxMs: 15.1), host: "192.0.2.1"))
        try shoot("06a2-ping-有丢包", "ping 192.0.2.1", NetRows.ping(PingResult(sent: 4, received: 2, minMs: 10.2, avgMs: 22.4, maxMs: 41.0), host: "192.0.2.1"))
        try shoot("06b-端口-开着", "端口 example.com 443", NetRows.port(PortResult(open: true, ms: 18), host: "example.com", port: 443))
        try shoot("06b2-端口-连不上", "端口 192.0.2.1 22", NetRows.port(PortResult(open: false, error: "timeout"), host: "192.0.2.1", port: 22))
        let http = HTTPResult(hops: [HTTPHop(url: "http://example.com", status: 301, ms: 31, location: "https://example.com/"), HTTPHop(url: "https://example.com/", status: 200, ms: 64)],
                              headers: [(name: "server", value: "nginx"), (name: "content-type", value: "text/html; charset=utf-8"), (name: "strict-transport-security", value: "max-age=31536000")])
        try shoot("06c-http", "http example.com", NetRows.http(http, url: URL(string: "http://example.com")!))
        try shoot("06d-ping-经过代理", "ping example.com", NetRows.ping(PingResult(sent: 4, received: 4, minMs: 0.2, avgMs: 0.5, maxMs: 0.7), host: "example.com") + [NetRows.proxyNote(at: 3)])
        try shoot("07-子网", "192.168.1.0/24", NetRows.subnet(try XCTUnwrap(Subnet("192.168.1.0/24"))))
        try shoot("07b-子网-IPv6", "2001:db8::/32", NetRows.subnet(try XCTUnwrap(Subnet("2001:db8::/32"))))
    }

    // MARK: 关注的域名、设置

    func testRenderWatchedAndSettings() throws {
        let d = 86400.0
        let list = [WatchedDomain(name: "example.com", addedAt: now, expires: now.addingTimeInterval(24 * d), certExpires: now.addingTimeInterval(9 * d), checkedAt: now),
                    WatchedDomain(name: "example.org", addedAt: now, expires: now.addingTimeInterval(210 * d), certExpires: now.addingTimeInterval(55 * d), checkedAt: now),
                    WatchedDomain(name: "example.net", addedAt: now)]
        try shoot("08-我的域名", "我的域名", NetRows.watched(list, now: now))
        try shoot("08b-我的域名-展开", "我的域名", NetRows.watched(list, now: now), expand: true)
        try shoot("08c-我的域名-还没有", "我的域名", NetRows.watched([], now: now))

        try RenderHarness.eachVariant { lang, dark in
            let rig = Card46Tests.Rig()
            rig.module.watch.save(list)
            let page = SettingsScroll(title: L("小工具"), subtitle: L("在面板里打一句话就能算、能做。")) {
                SettingsGroup(L("网络")) {
                    SettingsRow(L("网络小工具"), detail: nil) {
                        HStack(spacing: ZSpace.s3) {
                            Text("ip").font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text3)
                            Button(L("试试")) {}
                            Toggle("", isOn: .constant(true)).labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
                        }
                    }
                    NetSettingsRows(module: rig.module, settings: rig.module.settings, clock: { [now] in now })
                }
            }
            .frame(width: 594, height: 560).background(ZapthenStyle.pageBackground).tint(ZapthenStyle.controlTint)
            try RenderHarness.capture(page, dark: dark, lang: lang, name: "09-设置-网络", subdir: nil)
        }
    }
}
