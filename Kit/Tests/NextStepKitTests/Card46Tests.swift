import XCTest
import SwiftUI
@testable import NextStepKit

// 0.44.0 卡 46「网络小工具」单测。一律不联网：响应是 2026-10-31 对 example.com 和文档保留地址（192.0.2.0/24）匿名取回的真实样本（Fixtures/net/），
// 后端是假后端，数据层的传输是假传输。

enum NFix {
    static let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/net", isDirectory: true)
    static func data(_ name: String) -> Data { (try? Data(contentsOf: dir.appendingPathComponent(name))) ?? Data() }
    static func text(_ name: String) -> String { String(decoding: data(name), as: UTF8.self) }
}

/// 假后端：返回预设的答案，记每个调用的次数（「零请求」断言用）
final class FakeNet: NetBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [String] = []
    var calls: [String] { lock.lock(); defer { lock.unlock() }; return _calls }
    private func hit(_ s: String) { lock.lock(); _calls.append(s); lock.unlock() }

    var local: [LocalAddress] = [LocalAddress(interface: "en0", address: IPAddress("192.168.1.23")!)]
    var pub: PublicIPResult? = PublicIPResult(ip: IPAddress("203.0.113.7")!, country: "US")
    var asn: ASNInfo? = ASNInfo(asn: 64500, holder: "EXAMPLE-NET - Example Network, Inc.", prefix: "203.0.113.0/24")
    var network: RDAPNetwork? = RDAPNetwork(name: "TEST-NET-3", handle: "NET-203-0-113-0-1", country: "US", range: "203.0.113.0/24", org: "Example Org")
    var ptr: [String] = ["host.example.com"]
    var domainResult: DomainLookup = .failed
    var localDNS = DNSAnswer(records: ["192.0.2.10"])
    var publicDNS: [PublicDoH: DNSAnswer] = [:]
    var certResult: CertResult = .failed("failed")
    var pingResult = PingResult(sent: 4, received: 4, minMs: 10, avgMs: 12.3, maxMs: 15)
    var portResult = PortResult(open: true, ms: 8)
    var httpResult = HTTPResult(hops: [HTTPHop(url: "https://example.com", status: 200, ms: 40)])

    func localAddresses() -> [LocalAddress] { hit("local"); return local }
    func publicIP() async -> PublicIPResult? { hit("publicIP"); return pub }
    func asnInfo(_ ip: IPAddress) async -> ASNInfo? { hit("asn"); return asn }
    func rdapNetwork(_ ip: IPAddress) async -> RDAPNetwork? { hit("rdap-ip"); return network }
    func reverseDNS(_ ip: IPAddress) async -> [String] { hit("ptr"); return ptr }
    func domain(_ name: String) async -> DomainLookup { hit("domain:" + name); return domainResult }
    func resolveLocal(_ host: String, _ type: NetDNSType) async -> DNSAnswer { hit("dns-local"); return localDNS }
    func resolvePublic(_ host: String, _ type: NetDNSType, via: PublicDoH) async -> DNSAnswer { hit("dns-public:" + via.rawValue); return publicDNS[via] ?? DNSAnswer(records: ["192.0.2.10"]) }
    func certificate(host: String, port: Int) async -> CertResult { hit("cert:" + host); return certResult }
    func ping(_ host: String) async -> PingResult { hit("ping"); return pingResult }
    func tcp(host: String, port: Int) async -> PortResult { hit("tcp"); return portResult }
    func http(_ url: URL) async -> HTTPResult { hit("http"); return httpResult }
}

@MainActor
final class Card46Tests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    // MARK: A. 地址解析与归类（离线）

    func testIPParsingAndCanonicalText() {
        XCTAssertEqual(IPAddress("203.0.113.9")?.text, "203.0.113.9")
        XCTAssertEqual(IPAddress("2001:0db8:0000:0000:0000:0000:0000:0001")?.text, "2001:db8::1")
        XCTAssertEqual(IPAddress("[2001:db8::1]")?.text, "2001:db8::1")
        XCTAssertEqual(IPAddress("fe80::1%en0")?.family, .v6)
        for bad in ["", "256.1.1.1", "1.2.3", "1.2.3.4.5", "abc", "2001:db8::g", "1.2.3.4/24", "example.com"] { XCTAssertNil(IPAddress(bad), bad) }
        XCTAssertEqual(IPAddress("1.2.3.4")?.reverseName, "4.3.2.1.in-addr.arpa")
        XCTAssertEqual(IPAddress("2001:db8::1")?.reverseName, "1.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.8.b.d.0.1.0.0.2.ip6.arpa")
        XCTAssertEqual(IPAddress("::ffff:192.0.2.1")?.mappedV4?.text, "192.0.2.1")
    }

    func testReservedAndPrivateAddressesAreClassifiedWithoutNetwork() {
        let table: [(String, IPScope)] = [
            ("0.0.0.0", .unspecified), ("127.0.0.1", .loopback), ("10.1.2.3", .privateNet), ("172.16.0.1", .privateNet), ("172.31.255.255", .privateNet), ("172.32.0.1", .publicNet),
            ("192.168.0.1", .privateNet), ("169.254.10.10", .linkLocal), ("100.64.0.1", .sharedCGNAT), ("100.127.255.255", .sharedCGNAT), ("100.128.0.1", .publicNet),
            ("198.18.0.5", .benchmark), ("198.19.255.1", .benchmark), ("198.20.0.1", .publicNet),
            ("192.0.2.1", .documentation), ("198.51.100.7", .documentation), ("203.0.113.9", .documentation),
            ("224.0.0.1", .multicast), ("255.255.255.255", .broadcast), ("240.0.0.1", .reserved), ("192.0.0.8", .reserved),
            ("::", .unspecified), ("::1", .loopback), ("fe80::1", .linkLocal), ("fc00::1", .privateNet), ("fd12:3456::1", .privateNet), ("ff02::1", .multicast),
            ("2001:db8::1", .documentation), ("2606:4700::1111", .publicNet), ("::ffff:10.0.0.1", .privateNet), ("8.8.8.8", .publicNet)]
        for (ip, scope) in table { XCTAssertEqual(IPClassifier.scope(of: IPAddress(ip)!), scope, ip) }
        XCTAssertTrue(IPClassifier.isProxyFake(IPAddress("198.18.0.9")!))
        XCTAssertFalse(IPScope.documentation.isPublic); XCTAssertTrue(IPScope.publicNet.isPublic)
    }

    func testNonPublicIPQueryNeverTouchesTheNetwork() async {
        let net = FakeNet()
        let svc = NetService(backend: net)
        for ip in ["192.168.1.1", "10.0.0.2", "127.0.0.1", "192.0.2.1", "2001:db8::1", "198.18.0.1", "100.64.1.1"] {
            let r = await svc.ip(IPAddress(ip)!)
            XCTAssertFalse(r.scope.isPublic, ip)
            XCTAssertNil(r.asn); XCTAssertNil(r.network); XCTAssertTrue(r.ptr.isEmpty)
            let rows = NetRows.ip(r)
            XCTAssertEqual(rows.count, 1); XCTAssertEqual(rows[0].detail, r.scope.explanation)
        }
        XCTAssertEqual(net.calls, [], "内网 / 保留地址一个请求都不发")
        _ = await svc.ip(IPAddress("203.0.113.7")!)             // 对照：这个在假后端里被当公网地址查，会发 3 个调用……
        XCTAssertEqual(net.calls, [], "……但 203.0.113.0/24 是文档保留段，也不联网")
        let pubNet = FakeNet()
        _ = await NetService(backend: pubNet).ip(IPAddress("8.8.8.8")!)
        XCTAssertEqual(Set(pubNet.calls), ["asn", "rdap-ip", "ptr"])
    }

    // MARK: B. 子网计算（离线）

    func testSubnetMath() throws {
        let s24 = try XCTUnwrap(Subnet("192.168.1.0/24"))
        XCTAssertEqual(s24.network.text, "192.168.1.0"); XCTAssertEqual(s24.last.text, "192.168.1.255"); XCTAssertEqual(s24.mask, "255.255.255.0"); XCTAssertEqual(s24.wildcard, "0.0.0.255")
        XCTAssertEqual(s24.usableHosts, 254); XCTAssertEqual(s24.totalAddresses, 256); XCTAssertEqual(s24.firstUsable.text, "192.168.1.1"); XCTAssertEqual(s24.lastUsable.text, "192.168.1.254")
        let s22 = try XCTUnwrap(Subnet("10.1.5.77/22"))                       // 主机位不是 0 也能算：网络地址取掩码后的
        XCTAssertEqual(s22.network.text, "10.1.4.0"); XCTAssertEqual(s22.last.text, "10.1.7.255"); XCTAssertEqual(s22.usableHosts, 1022); XCTAssertEqual(s22.mask, "255.255.252.0")
        let s8 = try XCTUnwrap(Subnet("10.0.0.0/8")); XCTAssertEqual(s8.usableHosts, 16_777_214); XCTAssertEqual(s8.mask, "255.0.0.0")
        let s31 = try XCTUnwrap(Subnet("192.0.2.4/31")); XCTAssertEqual(s31.usableHosts, 2); XCTAssertEqual(s31.network.text, "192.0.2.4"); XCTAssertEqual(s31.last.text, "192.0.2.5")
        let s32 = try XCTUnwrap(Subnet("192.0.2.9/32")); XCTAssertEqual(s32.usableHosts, 1); XCTAssertEqual(s32.network.text, "192.0.2.9")
        let s0 = try XCTUnwrap(Subnet("0.0.0.0/0")); XCTAssertEqual(s0.mask, "0.0.0.0"); XCTAssertEqual(s0.totalAddresses, UInt128(1) << 32); XCTAssertEqual(s0.last.text, "255.255.255.255")
        let v6 = try XCTUnwrap(Subnet("2001:db8:abcd:12::5/64"))
        XCTAssertEqual(v6.network.text, "2001:db8:abcd:12::"); XCTAssertEqual(v6.last.text, "2001:db8:abcd:12:ffff:ffff:ffff:ffff"); XCTAssertEqual(v6.totalAddresses, UInt128(1) << 64)
        XCTAssertEqual(Subnet.countText(v6.totalAddresses, hostBits: 64), "2^64"); XCTAssertEqual(Subnet.countText(s8.usableHosts, hostBits: 24), "16,777,214")
        XCTAssertEqual(Subnet("::/0")?.totalAddresses, nil, "2^128 放不进 UInt128")
        XCTAssertTrue(s24.contains(IPAddress("192.168.1.200")!)); XCTAssertFalse(s24.contains(IPAddress("192.168.2.1")!))
        for bad in ["192.168.1.0", "192.168.1.0/33", "192.168.1.0/-1", "a.b.c.d/24", "2001:db8::/129", "/24", "192.168.1.0/"] { XCTAssertNil(Subnet(bad), bad) }
    }

    func testSubnetRowsAreOfflineAndComplete() throws {
        let rows = NetRows.subnet(try XCTUnwrap(Subnet("192.168.1.0/24")))
        let text = NetRows.plainText(rows)
        for needle in ["192.168.1.0/24", "255.255.255.0", "254", "192.168.1.1 – 192.168.1.254", "192.168.1.255", "0.0.0.255"] { XCTAssertTrue(text.contains(needle), needle) }
        XCTAssertTrue(text.contains(IPScope.privateNet.explanation))
        XCTAssertEqual(NetGate.parse("192.168.1.0/24"), .subnet(Subnet("192.168.1.0/24")!), "裸写的 CIDR 直接算，不需要口令词")
        XCTAssertFalse(NetIntent.subnet(Subnet("10.0.0.0/8")!).needsEnter)
    }

    // MARK: C. 主机名整理

    func testHostNormalization() {
        XCTAssertEqual(NetHost.domain("Example.COM"), "example.com")
        XCTAssertEqual(NetHost.domain("https://www.example.com:8443/a/b?c=d#e"), "www.example.com")
        XCTAssertEqual(NetHost.domain("user@example.com"), "example.com")
        XCTAssertEqual(NetHost.domain("example.com."), "example.com")
        XCTAssertEqual(NetHost.domain("例子.中国"), "xn--fsqu00a.xn--fiqs8s", "中文域名转 punycode")
        for bad in ["example", "localhost", "-a.com", "a..com", "a b.com", "1.2.3.4", "exa mple.com", "a.c", "http://", ""] { XCTAssertNil(NetHost.domain(bad), bad) }
        XCTAssertEqual(NetHost.hostOrIP("router"), "router"); XCTAssertEqual(NetHost.hostOrIP("192.168.1.1"), "192.168.1.1"); XCTAssertEqual(NetHost.hostOrIP("[2001:db8::1]"), "2001:db8::1")
        XCTAssertNil(NetHost.hostOrIP("-c")); XCTAssertNil(NetHost.hostOrIP("a;b")); XCTAssertNil(NetHost.hostOrIP("a/b b"))
        XCTAssertEqual(NetHost.port("443"), 443); XCTAssertNil(NetHost.port("0")); XCTAssertNil(NetHost.port("65536")); XCTAssertNil(NetHost.port("abc"))
        XCTAssertEqual(NetHost.url("example.com/a")?.absoluteString, "https://example.com/a"); XCTAssertEqual(NetHost.url("http://example.com")?.scheme, "http")
        XCTAssertNil(NetHost.url("ftp://example.com")); XCTAssertNil(NetHost.url("not a url"))
    }

    // MARK: D. 口令认出来

    func testGateRecognition() {
        XCTAssertEqual(NetGate.parse("ip"), .myIP); XCTAssertEqual(NetGate.parse("我的ip"), .myIP); XCTAssertEqual(NetGate.parse("  My IP "), .myIP)
        XCTAssertEqual(NetGate.parse("ip 192.0.2.1"), .ip(IPAddress("192.0.2.1")!)); XCTAssertEqual(NetGate.parse("ip 2001:db8::1"), .ip(IPAddress("2001:db8::1")!))
        XCTAssertEqual(NetGate.parse("查ip 192.0.2.1"), .ip(IPAddress("192.0.2.1")!))
        XCTAssertEqual(NetGate.parse("域名 example.com"), .domain("example.com")); XCTAssertEqual(NetGate.parse("whois Example.com"), .domain("example.com"))
        XCTAssertEqual(NetGate.parse("域名example.com"), .domain("example.com"), "中文口令词后可以不加空格")
        XCTAssertEqual(NetGate.parse("dns example.com"), .dns(host: "example.com", type: .a))
        XCTAssertEqual(NetGate.parse("dns example.com mx"), .dns(host: "example.com", type: .mx)); XCTAssertEqual(NetGate.parse("dns txt example.com"), .dns(host: "example.com", type: .txt))
        XCTAssertEqual(NetGate.parse("解析 example.com aaaa"), .dns(host: "example.com", type: .aaaa))
        XCTAssertEqual(NetGate.parse("证书 example.com"), .cert(host: "example.com")); XCTAssertEqual(NetGate.parse("cert example.com"), .cert(host: "example.com"))
        XCTAssertEqual(NetGate.parse("ping 192.0.2.1"), .ping(host: "192.0.2.1")); XCTAssertEqual(NetGate.parse("ping router"), .ping(host: "router"))
        XCTAssertEqual(NetGate.parse("端口 example.com 443"), .port(host: "example.com", port: 443)); XCTAssertEqual(NetGate.parse("port example.com 22"), .port(host: "example.com", port: 22))
        XCTAssertEqual(NetGate.parse("http example.com"), .http(URL(string: "https://example.com")!)); XCTAssertEqual(NetGate.parse("http http://example.com/x"), .http(URL(string: "http://example.com/x")!))
        XCTAssertEqual(NetGate.parse("我的域名"), .watchedDomains)
        // 不是我的：别的口令和半截输入
        for q in ["ipad", "ip 999.1.1.1", "ip example.com", "域名 example", "dns", "dns example.com mx txt", "端口 3000", "port 443", "ping", "ping a b", "http", "https://example.com", "example.com", "证书", "1.2.3.4",
                  "192.168.1.0", "192.168.1.0/99", "cert -x", "ping -c 5"] {
            XCTAssertNil(NetGate.parse(q), q)
        }
        XCTAssertEqual(["myip", "ip", "domain", "dns", "cert", "ping", "port", "http", "subnet", "watch"], [NetIntent.myIP, .ip(IPAddress("8.8.8.8")!), .domain("a.com"), .dns(host: "a.com", type: .a), .cert(host: "a.com"), .ping(host: "a"),
                                                                                                          .port(host: "a", port: 1), .http(URL(string: "https://a.com")!), .subnet(Subnet("10.0.0.0/8")!), .watchedDomains].map(\.kind))
        for i in [NetIntent.ip(IPAddress("8.8.8.8")!), .domain("a.com"), .dns(host: "a.com", type: .a), .cert(host: "a.com"), .ping(host: "a"), .port(host: "a", port: 1), .http(URL(string: "https://a.com")!)] { XCTAssertTrue(i.needsEnter, i.kind) }
        XCTAssertFalse(NetIntent.myIP.needsEnter)
    }

    // MARK: E. 解析真实样本

    func testRDAPDomainFixture() throws {
        let i = try XCTUnwrap(RDAPParser.domain(NFix.data("rdap-domain-example.com.json")))
        XCTAssertEqual(i.name, "example.com"); XCTAssertEqual(i.registrar, "RESERVED-Internet Assigned Numbers Authority")
        XCTAssertEqual(i.nameservers, ["elliott.ns.cloudflare.com", "hera.ns.cloudflare.com"])
        XCTAssertEqual(i.status.count, 3); XCTAssertTrue(i.registrantHidden, "注册局这一层没有注册人信息，照实显示已隐藏")
        XCTAssertEqual(NetDates.parseISO("2027-08-13T04:00:00Z"), i.expires); XCTAssertEqual(NetDates.parseISO("1995-08-14T04:00:00Z"), i.registered)
        XCTAssertNil(RDAPParser.domain(Data("{}".utf8))); XCTAssertNil(RDAPParser.domain(Data("not json".utf8)))
    }

    func testRDAPIPFixtureAndBootstrap() throws {
        let n = try XCTUnwrap(RDAPParser.network(NFix.data("rdap-ip-192.0.2.1.json")))
        XCTAssertEqual(n.name, "TEST-NET-1"); XCTAssertEqual(n.range, "192.0.2.0/24"); XCTAssertNotNil(n.org)
        let dns = try XCTUnwrap(RDAPBootstrap.parse(NFix.data("bootstrap-dns.json")))
        XCTAssertEqual(dns.domainBase(for: "example.com"), "https://rdap.verisign.com/com/v1/"); XCTAssertNil(dns.domainBase(for: "example.notatld"))
        let v4 = try XCTUnwrap(RDAPBootstrap.parse(NFix.data("bootstrap-ipv4.json")))
        XCTAssertNotNil(v4.ipBase(for: IPAddress("192.0.2.1")!)); XCTAssertNotNil(v4.ipBase(for: IPAddress("8.8.8.8")!))
        XCTAssertEqual(v4.ipBase(for: IPAddress("1.1.1.1")!)?.contains("apnic"), true, "1.0.0.0/8 在亚太注册局")
        let v6 = try XCTUnwrap(RDAPBootstrap.parse(NFix.data("bootstrap-ipv6.json")))
        XCTAssertNotNil(v6.ipBase(for: IPAddress("2606:4700::1111")!)); XCTAssertNil(v6.ipBase(for: IPAddress("8.8.8.8")!), "跨协议族不匹配")
        // 表里偶尔有 http 的：升成 https
        let t = RDAPBootstrap(services: [.init(keys: ["kg"], urls: ["http://rdap.cctld.kg/"])])
        XCTAssertEqual(t.domainBase(for: "a.kg"), "https://rdap.cctld.kg/")
    }

    func testASNAndDoHAndWhoisAndPingParsers() throws {
        let a = try XCTUnwrap(ASNParser.prefixOverview(NFix.data("ripestat-prefix-overview.json")))
        XCTAssertEqual(a.asn, 13335); XCTAssertTrue(a.holder.contains("Cloudflare")); XCTAssertEqual(a.prefix, "172.66.144.0/20")
        XCTAssertEqual(ASNKind.classify(holder: a.holder), .datacenter)
        XCTAssertEqual(ASNKind.classify(holder: "CHINANET-BACKBONE No.31,Jin-rong Street"), .residential)
        XCTAssertEqual(ASNKind.classify(holder: "Comcast Cable Communications, LLC"), .residential)
        XCTAssertEqual(ASNKind.classify(holder: "Alibaba (US) Technology Co., Ltd."), .datacenter)
        XCTAssertEqual(ASNKind.classify(holder: "Some Random Org"), .unknown)

        let ali = try XCTUnwrap(DoHParser.parse(NFix.data("doh-alidns-a.json"), type: .a)), cf = try XCTUnwrap(DoHParser.parse(NFix.data("doh-cloudflare-a.json"), type: .a))
        XCTAssertEqual(ali.status, .ok); XCTAssertFalse(ali.records.isEmpty); XCTAssertTrue(ali.records.allSatisfy { IPAddress($0) != nil }); XCTAssertEqual(cf.status, .ok)
        let mx = try XCTUnwrap(DoHParser.parse(NFix.data("doh-google-mx.json"), type: .mx)); XCTAssertEqual(mx.records, ["0 ."].map { DNSText.normalize($0, type: .mx) })
        let txt = try XCTUnwrap(DoHParser.parse(NFix.data("doh-google-txt.json"), type: .txt)); XCTAssertTrue(txt.records.contains("v=spf1 -all"))
        XCTAssertEqual(DoHParser.parse(NFix.data("doh-google-txt.json"), type: .a)?.status, .noRecords, "只挑要的类型")
        XCTAssertEqual(DoHParser.parse(Data("{\"Status\":3}".utf8), type: .a)?.status, .nxdomain); XCTAssertEqual(DoHParser.parse(Data("{\"Status\":2}".utf8), type: .a)?.status, .failed); XCTAssertNil(DoHParser.parse(Data("x".utf8), type: .a))

        XCTAssertEqual(WhoisParser.referral(NFix.text("whois-iana-com.txt")), "whois.verisign-grs.com")
        let w = try XCTUnwrap(WhoisParser.parse(NFix.text("whois-verisign-example.com.txt"), name: "example.com"))
        XCTAssertEqual(w.registrar, "RESERVED-Internet Assigned Numbers Authority"); XCTAssertEqual(w.expires, NetDates.parseISO("2027-08-13T04:00:00Z")); XCTAssertEqual(w.registered, NetDates.parseISO("1995-08-14T04:00:00Z"))
        XCTAssertEqual(w.nameservers, ["elliott.ns.cloudflare.com", "hera.ns.cloudflare.com"]); XCTAssertEqual(w.source, .whois); XCTAssertEqual(w.status.count, 3)
        XCTAssertTrue(WhoisParser.isNotFound("No match for domain \"NOPE.COM\".")); XCTAssertNil(WhoisParser.parse("garbage", name: "a.com"))

        let p = PingParser.parse(NFix.text("ping-example.com.txt"))
        XCTAssertEqual(p.sent, 4); XCTAssertEqual(p.received, 4); XCTAssertEqual(p.lossPercent, 0); XCTAssertEqual(p.avgMs ?? 0, 0.373, accuracy: 0.0001); XCTAssertNil(p.error)
        let lost = PingParser.parse("--- 192.0.2.1 ping statistics ---\n4 packets transmitted, 0 packets received, 100.0% packet loss\n")
        XCTAssertEqual(lost.lossPercent, 100); XCTAssertNil(lost.avgMs); XCTAssertNil(lost.error)
        XCTAssertEqual(PingParser.parse("ping: cannot resolve nope.invalid: Unknown host\n").error, "resolve")
    }

    func testCloudflareTraceFixture() {
        let r = LiveNetData.parseTrace(NFix.text("cf-trace.txt"))
        XCTAssertEqual(r?.ip.text, "203.0.113.7"); XCTAssertEqual(r?.country, "US")
        XCTAssertNil(LiveNetData.parseTrace("ip=not-an-ip\nloc=US")); XCTAssertNil(LiveNetData.parseTrace("loc=US")); XCTAssertNil(LiveNetData.parseTrace("ip=203.0.113.7\nloc=XX")?.country)
    }

    func testCertificateDERParsingAndNameMatching() throws {
        let der = [UInt8](NFix.data("cert-selfsigned.der"))
        let c = try XCTUnwrap(CertParser.parse(der))
        XCTAssertEqual(c.subject, "example.test"); XCTAssertEqual(c.issuer, "example.test"); XCTAssertEqual(c.sans, ["example.test", "*.example.test", "192.0.2.1"])
        XCTAssertEqual(c.notAfter.timeIntervalSince(c.notBefore), 365 * 86400, accuracy: 86400)
        XCTAssertNil(CertParser.parse([0x30, 0x03, 0x01, 0x02, 0x03])); XCTAssertNil(CertParser.parse([]))
        let info = CertInfo(host: "a.example.test", subject: c.subject, issuer: c.issuer, notBefore: c.notBefore, notAfter: c.notAfter, names: c.sans, chainCount: 1)
        XCTAssertTrue(info.hostMatches)
        XCTAssertTrue(CertNames.matches(host: "example.test", patterns: c.sans)); XCTAssertFalse(CertNames.matches(host: "a.b.example.test", patterns: c.sans), "通配符只管一层")
        XCTAssertFalse(CertNames.matches(host: "example.org", patterns: c.sans)); XCTAssertTrue(CertNames.matches(host: "192.0.2.1", patterns: c.sans)); XCTAssertFalse(CertNames.matches(host: "192.0.2.2", patterns: c.sans))
    }

    // MARK: F. DNS 对照的判定（假解析器）

    func testDNSJudgeMatrix() {
        func a(_ r: [String], _ s: DNSAnswer.Status = .ok) -> DNSAnswer { DNSAnswer(records: r, status: r.isEmpty && s == .ok ? .noRecords : s) }
        let failed = DNSAnswer(status: .failed)
        let J = { (l: DNSAnswer, d: DNSAnswer, f: DNSAnswer, t: NetDNSType) in DNSJudge.judge(local: l, domestic: d, foreign: f, type: t) }
        // 一致：三方相同、有交集、同一 /24 内轮换
        XCTAssertEqual(J(a(["192.0.2.10"]), a(["192.0.2.10"]), a(["192.0.2.10"]), .a), .consistent)
        XCTAssertEqual(J(a(["192.0.2.10", "192.0.2.11"]), a(["192.0.2.11"]), a(["192.0.2.12"]), .a), .consistent, "同 /24 的 CDN 轮换不算被改写")
        XCTAssertEqual(J(a(["2001:db8:1::5"]), a(["2001:db8:1::9"]), a(["2001:db8:1::7"]), .aaaa), .consistent, "同 /48")
        // 被改写 / 被污染：本机和两家都没有交集
        XCTAssertEqual(J(a(["203.0.113.5"]), a(["192.0.2.10"]), a(["192.0.2.10"]), .a), .localDiffers)
        XCTAssertEqual(J(a(["203.0.113.5"]), a(["192.0.2.10"]), a(["198.51.100.4"]), .a), .localDiffers)
        XCTAssertEqual(J(a(["2001:db8:2::1"]), a(["2001:db8:1::1"]), a(["2001:db8:1::2"]), .aaaa), .localDiffers)
        XCTAssertEqual(J(a([], .nxdomain), a(["192.0.2.10"]), a(["192.0.2.10"]), .a), .localDiffers, "本机说没有、公共说有")
        XCTAssertEqual(J(a(["192.0.2.10"]), a([]), a([]), .a), .localDiffers, "本机有、公共都说没有")
        // 国内外公共解析不同，本机和其中一家一致
        XCTAssertEqual(J(a(["192.0.2.10"]), a(["192.0.2.10"]), a(["203.0.113.40"]), .a), .publicsDiffer)
        // 假 IP 段
        XCTAssertEqual(J(a(["198.18.0.7"]), a(["192.0.2.10"]), a(["192.0.2.10"]), .a), .localFakeIP)
        XCTAssertEqual(J(a(["198.18.0.7", "198.18.0.8"]), failed, failed, .a), .localFakeIP, "假 IP 判定在公共解析之前")
        XCTAssertEqual(J(a(["198.18.0.7", "192.0.2.10"]), a(["192.0.2.10"]), a(["192.0.2.10"]), .a), .consistent, "只有一部分是假 IP 不算")
        // 失败
        XCTAssertEqual(J(failed, a(["192.0.2.10"]), a(["192.0.2.10"]), .a), .localFailed)
        XCTAssertEqual(J(a(["192.0.2.10"]), failed, failed, .a), .publicFailed)
        XCTAssertEqual(J(a(["192.0.2.10"]), failed, a(["192.0.2.10"]), .a), .consistent, "一家失败，用另一家")
        XCTAssertEqual(J(a([]), a([]), a([]), .mx), .nothing)
        // 其它类型精确比较
        XCTAssertEqual(J(a(["10 mail.example.com"]), a(["10 mail.example.com"]), a(["10 mail.example.com"]), .mx), .consistent)
        XCTAssertEqual(J(a(["10 mail.evil.test"]), a(["10 mail.example.com"]), a(["10 mail.example.com"]), .mx), .localDiffers)
        XCTAssertTrue(DNSJudge.overlaps(["192.0.2.10"], ["192.0.2.200"], type: .a)); XCTAssertFalse(DNSJudge.overlaps(["192.0.2.10"], ["192.0.3.10"], type: .a))
        XCTAssertFalse(DNSJudge.overlaps(["a.example.com"], ["b.example.com"], type: .cname))
    }

    func testDNSServiceWiresThreeAnswersAndSettings() async {
        let net = FakeNet()
        net.localDNS = DNSAnswer(records: ["203.0.113.5"])
        net.publicDNS = [.alidns: DNSAnswer(records: ["192.0.2.10"]), .google: DNSAnswer(records: ["192.0.2.10"])]
        let r = await NetService(backend: net, domestic: .alidns, foreign: .google).dns("example.com", .a)
        XCTAssertEqual(r.verdict, .localDiffers); XCTAssertEqual(r.domesticProvider, .alidns); XCTAssertEqual(r.foreignProvider, .google)
        XCTAssertEqual(Set(net.calls), ["dns-local", "dns-public:alidns", "dns-public:google"])
        let rows = NetRows.dns(r)
        XCTAssertEqual(rows[0].title, L("本机解析和公共解析不一样")); XCTAssertTrue(rows[0].detail.contains(L("可能被代理改写或被污染"))); XCTAssertEqual(rows[0].trailing?.tone, .warning)
        XCTAssertEqual(rows.count, 4); XCTAssertTrue(rows[0].actions.contains { $0.payload == "ip 203.0.113.5" }, "每个 IP 都能「查这个 IP」")
        let d = UserDefaults(suiteName: "c46.\(UUID().uuidString)")!
        let s = NetSettings(defaults: d)
        XCTAssertEqual(s.domesticDoH, .alidns); XCTAssertEqual(s.foreignDoH, .cloudflare); XCTAssertTrue(s.showLocalIPs)
        s.domesticDoH = .dnspod; s.foreignDoH = .google; s.showLocalIPs = false
        XCTAssertEqual(s.domesticDoH, .dnspod); XCTAssertEqual(s.foreignDoH, .google); XCTAssertFalse(s.showLocalIPs)
        d.set("google", forKey: "net.doh.domestic"); XCTAssertEqual(s.domesticDoH, .alidns, "国内那一栏存了国外的，回默认")
    }

    // MARK: G. 我的 IP：出口判断、内网地址

    func testMyIPReportRowsAndVerdict() async {
        let net = FakeNet()
        net.asn = ASNInfo(asn: 64500, holder: "Example Hosting Cloud Ltd")
        var rows = NetRows.myIP(await NetService(backend: net).myIP())
        XCTAssertEqual(rows[0].title, "203.0.113.7"); XCTAssertTrue(rows[0].detail.contains("US"))
        XCTAssertTrue(rows.contains { $0.title == L("出口像是代理或机房") && $0.detail == L("只按 ASN 类型推测，不一定准") })
        XCTAssertTrue(rows.contains { $0.title == "192.168.1.23" && $0.detail.contains("en0") })
        XCTAssertTrue(rows[0].actions.contains { $0.payload == "ip 203.0.113.7" })
        net.asn = ASNInfo(asn: 64501, holder: "Example Telecom Broadband")
        rows = NetRows.myIP(await NetService(backend: net).myIP())
        XCTAssertTrue(rows.contains { $0.title == L("出口像是家用宽带") })
        net.asn = ASNInfo(asn: 64502, holder: "Zzz Ltd")
        rows = NetRows.myIP(await NetService(backend: net).myIP())
        XCTAssertTrue(rows.contains { $0.title == L("看不出出口类型") })
        net.pub = nil
        rows = NetRows.myIP(await NetService(backend: net).myIP())
        XCTAssertEqual(rows[0].title, L("取不到公网 IP"))
        let off = await NetService(backend: net, showLocalIPs: false).myIP()
        XCTAssertTrue(off.local.isEmpty, "设置里关掉就不显示内网 IP")
    }

    func testDomainRowsShowDaysLeftAndHiddenRegistrant() throws {
        let info = try XCTUnwrap(RDAPParser.domain(NFix.data("rdap-domain-example.com.json")))
        let now = NetDates.parseISO("2027-08-01T00:00:00Z")!
        let rows = NetRows.domain(.found(info), name: "example.com", now: now, watched: false)
        XCTAssertEqual(rows[0].title, "example.com"); XCTAssertEqual(rows[0].trailing?.value, L("还剩 %lld 天", 12)); XCTAssertEqual(rows[0].trailing?.tone, .warning, "30 天内标红")
        XCTAssertTrue(rows.contains { $0.detail == L("注册人信息") && $0.title == L("已隐藏") })
        XCTAssertTrue(rows[0].actions.map(\.payload).contains("dns example.com")); XCTAssertTrue(rows[0].actions.map(\.payload).contains("证书 example.com"))
        XCTAssertTrue(rows[0].actions.contains { $0.commandID == NetCommand.watchAdd })
        XCTAssertTrue(NetRows.domain(.found(info), name: "example.com", now: now, watched: true)[0].actions.contains { $0.commandID == NetCommand.watchRemove })
        XCTAssertEqual(NetRows.domain(.notFound, name: "x.com", now: now, watched: false)[0].title, L("没有注册这个域名"))
        XCTAssertEqual(NetRows.domain(.unsupported, name: "x.zz", now: now, watched: false)[0].title, L("这个后缀没有公开的注册信息服务"))
        let far = NetRows.domain(.found(info), name: "example.com", now: NetDates.parseISO("2026-10-31T00:00:00Z")!, watched: false)
        XCTAssertEqual(far[0].trailing?.tone, .neutral)
        XCTAssertEqual(NetRows.daysText(-3), L("已过期 %lld 天", 3)); XCTAssertEqual(NetRows.daysText(0), L("今天到期"))
    }

    func testCertRowsFlagExpiredAndMismatch() throws {
        let c = try XCTUnwrap(CertParser.parse([UInt8](NFix.data("cert-selfsigned.der"))))
        func info(_ host: String, names: [String]? = nil) -> CertInfo { CertInfo(host: host, subject: c.subject, issuer: c.issuer, notBefore: c.notBefore, notAfter: c.notAfter, names: names ?? c.sans, chainCount: 1) }
        let ok = NetRows.cert(.ok(info("example.test")), host: "example.test", now: c.notBefore.addingTimeInterval(86400))
        XCTAssertEqual(ok[0].trailing?.tone, .neutral); XCTAssertEqual(ok[0].trailing?.sub, L("到期 %@", NetDates.dayText(c.notAfter)))
        let expired = NetRows.cert(.ok(info("example.test")), host: "example.test", now: c.notAfter.addingTimeInterval(10 * 86400))
        XCTAssertTrue(expired[0].trailing?.value.contains(L("已过期 %lld 天", 10)) ?? false); XCTAssertEqual(expired[0].trailing?.tone, .warning)
        let mismatch = NetRows.cert(.ok(info("other.org")), host: "other.org", now: c.notBefore.addingTimeInterval(86400))
        XCTAssertEqual(mismatch[0].trailing?.sub, L("证书不覆盖这个域名")); XCTAssertEqual(mismatch[0].trailing?.tone, .warning)
        XCTAssertEqual(NetRows.cert(.failed("refused"), host: "a.com", now: Date())[0].title, L("对方拒绝连接 443 端口"))
    }

    func testConnectivityRows() {
        let ping = NetRows.ping(PingResult(sent: 4, received: 3, minMs: 10, avgMs: 12.34, maxMs: 20), host: "example.com")
        XCTAssertTrue(ping[0].title.contains("12.3")); XCTAssertTrue(ping[0].title.contains("25%")); XCTAssertEqual(ping[0].trailing?.tone, .warning)
        XCTAssertEqual(NetRows.ping(PingResult(sent: 4, received: 0), host: "x")[0].title, L("全部丢失（丢包 %@）", "100%"))
        XCTAssertEqual(NetRows.ping(PingResult(sent: 0, received: 0, error: "resolve"), host: "x")[0].title, L("解析不了这个主机名"))
        XCTAssertEqual(NetRows.port(PortResult(open: true, ms: 8), host: "h", port: 443)[0].title, L("%lld 端口开着", 443))
        XCTAssertTrue(NetRows.port(PortResult(open: false, error: "timeout"), host: "h", port: 22)[0].detail.contains(L("5 秒内没有回应：可能被防火墙丢弃")))
        let h = HTTPResult(hops: [HTTPHop(url: "http://example.com", status: 301, ms: 20, location: "https://example.com/"), HTTPHop(url: "https://example.com/", status: 200, ms: 50)],
                           headers: [(name: "server", value: "x"), (name: "content-type", value: "text/html")])
        let rows = NetRows.http(h, url: URL(string: "http://example.com")!)
        XCTAssertTrue(rows[0].title.hasPrefix("200")); XCTAssertEqual(rows[0].trailing?.value, L("%lld 次跳转", 1)); XCTAssertTrue(rows.contains { $0.title.hasPrefix("301") }); XCTAssertTrue(rows.contains { $0.detail == "server" })
        XCTAssertEqual(h.totalMs, 70)
        XCTAssertEqual(PingParser.parse("garbage").error, "failed")
    }

    // MARK: H. 关注的域名：阈值、零请求

    func testWatchThresholdsFireOncePerStep() {
        var fired: [Int] = []
        var r = WatchRules.due(daysLeft: 45, fired: fired); XCTAssertNil(r.notify); XCTAssertEqual(r.fired, [])
        r = WatchRules.due(daysLeft: 30, fired: fired); XCTAssertEqual(r.notify, 30); fired = r.fired
        r = WatchRules.due(daysLeft: 29, fired: fired); XCTAssertNil(r.notify, "同一档只发一次"); fired = r.fired
        r = WatchRules.due(daysLeft: 7, fired: fired); XCTAssertEqual(r.notify, 7); fired = r.fired
        r = WatchRules.due(daysLeft: 3, fired: fired); XCTAssertNil(r.notify)
        r = WatchRules.due(daysLeft: 1, fired: fired); XCTAssertEqual(r.notify, 1); fired = r.fired
        r = WatchRules.due(daysLeft: 0, fired: fired); XCTAssertNil(r.notify); r = WatchRules.due(daysLeft: -5, fired: fired); XCTAssertNil(r.notify)
        // 一次跨过多档（Mac 睡了很久）：只发最紧的一档，并把跨过的都记上
        r = WatchRules.due(daysLeft: 5, fired: []); XCTAssertEqual(r.notify, 7); XCTAssertEqual(Set(r.fired), [30, 7])
        r = WatchRules.due(daysLeft: -2, fired: []); XCTAssertEqual(r.notify, 1)
        // 续期（又远大于 30 天）清空重来
        r = WatchRules.due(daysLeft: 365, fired: [30, 7, 1]); XCTAssertNil(r.notify); XCTAssertEqual(r.fired, []); XCTAssertEqual(WatchRules.due(daysLeft: 20, fired: r.fired).notify, 30)
    }

    func testWatcherNoticesAndRenewalReset() async {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let net = FakeNet()
        net.domainResult = .found(DomainInfo(name: "example.com", expires: now.addingTimeInterval(6 * 86400)))
        net.certResult = .ok(CertInfo(host: "example.com", subject: "example.com", issuer: "CA", notBefore: now.addingTimeInterval(-80 * 86400), notAfter: now.addingTimeInterval(40 * 86400), names: ["example.com"], chainCount: 1))
        let watcher = NetWatcher(backend: net)
        var w = await watcher.refresh(WatchedDomain(name: "example.com", addedAt: now), now: now)
        XCTAssertEqual(w.checkedAt, now); XCTAssertNotNil(w.expires); XCTAssertNotNil(w.certExpires)
        var n = watcher.notices(for: &w, now: now)
        XCTAssertEqual(n, [WatchNotice(domain: "example.com", kind: .domain, threshold: 7, daysLeft: 6)], "域名剩 6 天发 7 天档，证书剩 40 天不发")
        XCTAssertTrue(watcher.notices(for: &w, now: now).isEmpty, "已发过不重复")
        // 检查失败时保留上次的值
        net.domainResult = .failed; net.certResult = .failed("timeout")
        let kept = await watcher.refresh(w, now: now.addingTimeInterval(86400))
        XCTAssertEqual(kept.expires, w.expires); XCTAssertEqual(kept.certExpires, w.certExpires)
        // 续期
        net.domainResult = .found(DomainInfo(name: "example.com", expires: now.addingTimeInterval(400 * 86400)))
        var renewed = await watcher.refresh(w, now: now.addingTimeInterval(2 * 86400))
        XCTAssertTrue(watcher.notices(for: &renewed, now: now.addingTimeInterval(2 * 86400)).isEmpty); XCTAssertEqual(renewed.domainFired, [])
        n = watcher.notices(for: &renewed, now: now.addingTimeInterval(380 * 86400))
        XCTAssertEqual(n.first?.threshold, 30)
    }

    @MainActor final class Rig {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("card46-\(UUID().uuidString)")
        let net = FakeNet()
        let registry = PanelProviderRegistry()
        let commands = CommandTable()
        let inPlace = PanelInPlace()
        let gate = NotificationGate()
        let driver = ManualDriver()
        var loaded: Set<ToolPlugin> = [.network]
        var scheduler: TickScheduler!
        var hooks: PluginHooks!
        var module: NetModule!
        var messages: [String] = [], copied: [String] = [], opened: [String] = [], events: [TelemetryEvent] = [], posted: [OutgoingNotification] = []
        nonisolated(unsafe) var now = Date(timeIntervalSince1970: 1_800_000_000)
        init(loaded: Set<ToolPlugin> = [.network]) {
            self.loaded = loaded
            scheduler = TickScheduler(driver: driver, plugins: { [weak self] in self?.loaded ?? [] }, now: { [weak self] in self?.now ?? Date() })
            hooks = PluginHooks(plugins: { [weak self] in self?.loaded ?? [] }, scheduler: { [weak self] in self?.scheduler ?? TickScheduler() })
            let d = UserDefaults(suiteName: "c46.\(UUID().uuidString)")!
            module = NetModule(backend: net, settings: NetSettings(defaults: d), watch: UserListStore<WatchedDomain>(name: "net-watch", directory: dir), registry: registry, commands: commands,
                               scheduler: scheduler, hooks: hooks, inPlace: inPlace, gate: gate, plugins: { [weak self] in self?.loaded ?? [] })
            module.now = { [weak self] in self?.now ?? Date() }
            module.track = { [weak self] in self?.events.append($0) }
            module.requestNotifications = {}
            gate.poster = { [weak self] in self?.posted.append($0) }
            module.install(message: { [weak self] in self?.messages.append($0) }, openPanel: { [weak self] in self?.opened.append($0) }, copyText: { [weak self] in self?.copied.append($0) })
        }
        /// 面板对这句话的答案（同步行，或把异步部分等出来）
        func rows(_ q: String) async -> [ProviderRow] {
            for h in registry.hits(for: q, loaded: loaded) {
                switch h.answer {
                case .rows(let r): return r
                case .pending(_, let t, let load): return await PanelProviderRegistry.resolve(load, timeout: t) ?? []
                case .mixed: return []
                }
            }
            return []
        }
        func isPending(_ q: String) -> Bool { registry.hits(for: q, loaded: loaded).contains { $0.answer.asyncPart != nil } }
    }

    func testZeroRequestsWithoutWatchedDomainsOrPlugin() async {
        // 没有关注的域名：插件加载了，订阅没有活，推进一周调度器一次都不醒，后端零调用
        let r = Rig()
        r.hooks.start()
        XCTAssertNil(r.scheduler.nextWake, "没有关注的域名 = 没有活")
        await r.module.runDaily()
        XCTAssertEqual(r.net.calls, [])
        XCTAssertFalse(WatchRules.hasWork(loaded: true, watched: [])); XCTAssertFalse(WatchRules.hasWork(loaded: false, watched: [WatchedDomain(name: "a.com", addedAt: Date())])); XCTAssertTrue(WatchRules.hasWork(loaded: true, watched: [WatchedDomain(name: "a.com", addedAt: Date())]))
        // 有关注的域名，但插件没加载：订阅也没有活
        let r2 = Rig(loaded: [])
        r2.module.watch.update { $0.append(WatchedDomain(name: "example.com", addedAt: r2.now)) }
        r2.scheduler.poke()
        XCTAssertNil(r2.scheduler.nextWake, "插件没加载，订阅自动停")
        XCTAssertFalse(r2.module.isLoaded)
        // 加载 + 有关注的域名：排上了计划
        let r3 = Rig()
        r3.module.watch.update { $0.append(WatchedDomain(name: "example.com", addedAt: r3.now)) }
        r3.scheduler.poke()
        XCTAssertNotNil(r3.scheduler.nextWake)
        XCTAssertEqual(r3.net.calls, [], "排计划本身不发请求")
    }

    func testDailyCheckRunsOncePerDayAndSendsQuietUserSetNotice() async {
        let r = Rig()
        r.net.domainResult = .found(DomainInfo(name: "example.com", expires: r.now.addingTimeInterval(20 * 86400)))
        r.net.certResult = .failed("timeout")
        r.module.watch.update { $0.append(WatchedDomain(name: "example.com", addedAt: r.now)) }
        await r.module.runDaily()
        XCTAssertEqual(r.net.calls.filter { $0.hasPrefix("domain:") }.count, 1)
        XCTAssertEqual(r.posted.count, 1); XCTAssertEqual(r.posted[0].disturb, .userSet); XCTAssertEqual(r.posted[0].title, L("域名快到期了")); XCTAssertTrue(r.posted[0].body.contains("example.com"))
        XCTAssertFalse(r.posted[0].sound)
        XCTAssertFalse(r.posted[0].body.isEmpty)
        // 同一天再来：不到 20 小时不再检查
        r.now = r.now.addingTimeInterval(3600)
        await r.module.runDaily()
        XCTAssertEqual(r.net.calls.filter { $0.hasPrefix("domain:") }.count, 1)
        // 开会：用户设定类只出安静通知
        r.gate.state = { DisturbState(meeting: true) }
        r.now = r.now.addingTimeInterval(25 * 3600)
        r.net.domainResult = .found(DomainInfo(name: "example.com", expires: r.now.addingTimeInterval(6 * 86400)))
        await r.module.runDaily()
        XCTAssertEqual(r.posted.count, 2); XCTAssertTrue(r.posted[1].quiet, "开会时只进通知中心")
        XCTAssertEqual(r.module.watch.load()[0].domainFired?.sorted(), [7, 30])
    }

    // MARK: I. 面板口令的完整流程（回车确认才联网）

    func testTargetedQueriesWaitForEnterBeforeAnyRequest() async {
        let r = Rig()
        r.net.domainResult = .found(DomainInfo(name: "example.com", registrar: "R", expires: r.now.addingTimeInterval(100 * 86400)))
        for q in ["ip 8.8.8.8", "域名 example.com", "dns example.com", "证书 example.com", "ping 192.0.2.1", "端口 example.com 443", "http example.com"] {
            let rows = await r.rows(q)
            XCTAssertEqual(rows.count, 1, q); XCTAssertEqual(rows[0].commandID, NetCommand.run, q); XCTAssertEqual(rows[0].payload, q)
            XCTAssertFalse(r.isPending(q), q)
        }
        XCTAssertEqual(r.net.calls, [], "没按回车之前，带目标的查询一个请求都不发")
        // 回车：原地命令登记了，面板不关
        XCTAssertTrue(r.inPlace.handles(NetCommand.run)); XCTAssertNil(r.inPlace.run(NetCommand.run, payload: "域名 example.com"))
        XCTAssertTrue(r.isPending("域名 example.com"))
        let rows = await r.rows("域名 example.com")
        XCTAssertEqual(rows[0].title, "example.com"); XCTAssertEqual(r.net.calls.filter { $0.hasPrefix("domain:") }, ["domain:example.com"])
        XCTAssertTrue(r.events.contains(.netQuery(kind: "domain")))
        // 换一句话：确认作废，重新要回车
        XCTAssertFalse(r.isPending("域名 example.org")); let other = await r.rows("域名 example.org"); XCTAssertEqual(other[0].commandID, NetCommand.run)
        XCTAssertFalse(r.isPending("域名 example.com"), "确认只管那一句话")
        // 面板重新呼出：作废
        _ = r.inPlace.run(NetCommand.run, payload: "ping 192.0.2.1"); XCTAssertTrue(r.isPending("ping 192.0.2.1"))
        r.module.panelWillShow(); XCTAssertFalse(r.isPending("ping 192.0.2.1"))
    }

    func testConnectivityRowsWarnWhenNameResolvesToProxyFakeIP() async {
        let r = Rig()
        r.net.localDNS = DNSAnswer(records: ["198.18.2.36"])
        for q in ["ping example.com", "端口 example.com 443", "http example.com", "证书 example.com"] {
            _ = r.inPlace.run(NetCommand.run, payload: q)
            let rows = await r.rows(q)
            XCTAssertEqual(rows.last?.title, L("这个名字在本机被解析到了代理的内部地址段"), q); XCTAssertEqual(rows.last?.trailing?.tone, .warning)
        }
        r.net.localDNS = DNSAnswer(records: ["192.0.2.10"])
        _ = r.inPlace.run(NetCommand.run, payload: "ping example.com")
        let normal = await r.rows("ping example.com"); XCTAssertNotEqual(normal.last?.title, L("这个名字在本机被解析到了代理的内部地址段"))
        let before = r.net.calls.count
        _ = r.inPlace.run(NetCommand.run, payload: "ping 192.0.2.1"); _ = await r.rows("ping 192.0.2.1")
        XCTAssertFalse(r.net.calls[before...].contains("dns-local"), "IP 不经过解析，不用问")
    }

    func testPingPortHttpOnlyRunAfterEnter() async {
        let r = Rig()
        for (q, call) in [("ping 192.0.2.1", "ping"), ("端口 example.com 443", "tcp"), ("http example.com", "http")] {
            _ = await r.rows(q); XCTAssertFalse(r.net.calls.contains(call), q)
            _ = r.inPlace.run(NetCommand.run, payload: q)
            let rows = await r.rows(q)
            XCTAssertTrue(r.net.calls.contains(call), q); XCTAssertFalse(rows.isEmpty, q)
        }
        XCTAssertTrue(r.events.contains(.netQuery(kind: "ping"))); XCTAssertTrue(r.events.contains(.netQuery(kind: "port"))); XCTAssertTrue(r.events.contains(.netQuery(kind: "http")))
    }

    func testMyIPSubnetAndWatchedListNeedNoEnter() async {
        let r = Rig()
        XCTAssertTrue(r.isPending("ip"))
        let my = await r.rows("ip")
        XCTAssertEqual(my[0].title, "203.0.113.7"); XCTAssertTrue(r.net.calls.contains("publicIP")); XCTAssertTrue(r.events.contains(.netQuery(kind: "myip")))
        let before = r.net.calls.count
        let sub = await r.rows("10.0.0.0/8"); XCTAssertEqual(sub[0].title, "10.0.0.0/8"); XCTAssertEqual(r.net.calls.count, before, "子网计算不联网")
        let empty = await r.rows("我的域名"); XCTAssertEqual(empty[0].title, L("还没有关注的域名")); XCTAssertEqual(r.net.calls.count, before, "我的域名只读本机记录")
    }

    func testWatchedListSortedByNearestExpiryAndCheckNow() async {
        let r = Rig()
        let d = 86400.0
        r.module.watch.save([WatchedDomain(name: "far.example", addedAt: r.now, expires: r.now.addingTimeInterval(300 * d), checkedAt: r.now),
                             WatchedDomain(name: "near.example", addedAt: r.now, expires: r.now.addingTimeInterval(200 * d), certExpires: r.now.addingTimeInterval(9 * d), checkedAt: r.now),
                             WatchedDomain(name: "never.example", addedAt: r.now),
                             WatchedDomain(name: "mid.example", addedAt: r.now, expires: r.now.addingTimeInterval(40 * d), checkedAt: r.now)])
        let rows = await r.rows("我的域名")
        XCTAssertEqual(rows.map(\.title), ["near.example", "mid.example", "far.example", "never.example"], "按剩余天数排序，没检查过的排最后")
        XCTAssertEqual(rows[0].trailing?.tone, .warning); XCTAssertEqual(rows[2].trailing?.tone, .neutral); XCTAssertEqual(rows[3].detail, L("还没检查，每天检查一次"))
        XCTAssertEqual(r.net.calls, [], "列表只读上次的结果")
        XCTAssertTrue(rows[0].actions.contains { $0.commandID == NetCommand.checkNow && $0.payload == "near.example" })
        // 现在检查：原地命令 → 回到「我的域名」，下一次回答是异步并真的去检查
        r.net.domainResult = .found(DomainInfo(name: "never.example", expires: r.now.addingTimeInterval(500 * d)))
        XCTAssertEqual(r.inPlace.run(NetCommand.checkNow, payload: "never.example"), "我的域名")
        XCTAssertTrue(r.isPending("我的域名"))
        let after = await r.rows("我的域名")
        XCTAssertEqual(r.net.calls.filter { $0.hasPrefix("domain:") }, ["domain:never.example"])
        XCTAssertNotNil(after.first { $0.title == "never.example" }?.trailing)
    }

    func testNextStepActionsChainQueriesAndCountAsConfirmation() async {
        let r = Rig()
        let q = r.inPlace.run(NetCommand.goTo, payload: "ip 8.8.8.8")
        XCTAssertEqual(q, "ip 8.8.8.8", "点「下一步」换输入")
        XCTAssertTrue(r.isPending("ip 8.8.8.8"), "点它本身就是用户的确认，不再要第二次回车")
        let rows = await r.rows("ip 8.8.8.8")
        XCTAssertEqual(rows[0].title, "8.8.8.8"); XCTAssertEqual(Set(r.net.calls.filter { ["asn", "rdap-ip", "ptr"].contains($0) }), ["asn", "rdap-ip", "ptr"])
        XCTAssertTrue(rows[0].actions.contains { $0.payload == "域名 example.com" }, "有反向解析就给「反查域名」")
    }

    func testCommandsCopyWatchAndRegistrations() async {
        let r = Rig()
        r.commands.run(commandID: NetCommand.copy, via: .home, payload: "203.0.113.7")
        XCTAssertEqual(r.copied, ["203.0.113.7"]); XCTAssertEqual(r.messages.last, L("已复制"))
        r.commands.run(commandID: NetCommand.watchAdd, via: .home, payload: "Example.com")
        XCTAssertEqual(r.module.watch.load().map(\.name), ["example.com"]); XCTAssertTrue(r.events.contains(.netWatch(bucket: "1-3")))
        r.commands.run(commandID: NetCommand.watchAdd, via: .home, payload: "example.com")
        XCTAssertEqual(r.module.watch.load().count, 1); XCTAssertEqual(r.messages.last, L("已经在关注了"))
        r.commands.run(commandID: NetCommand.watchAdd, via: .home, payload: "not a domain")
        XCTAssertEqual(r.module.watch.load().count, 1)
        r.commands.run(commandID: NetCommand.watchRemove, via: .home, payload: "example.com")
        XCTAssertTrue(r.module.watch.load().isEmpty); XCTAssertTrue(r.events.contains(.netWatch(bucket: "0")))
        r.commands.run(commandID: "net.myip", via: .pinned); XCTAssertEqual(r.opened, ["ip"])
        XCTAssertTrue(SettingsBlockRegistry.shared.registeredIDs.contains("network.belowRow"), "设置块在内置登记表里登记了")
        XCTAssertEqual(ToolPlugin.network.settingsBlock, "network.belowRow"); XCTAssertTrue(ToolPlugin.network.hasSettings); XCTAssertNil(ToolPlugin.network.entry, "没有自己的窗口，口令就是入口")
        XCTAssertEqual(r.commands.spec("net.copy")?.plugin, .network)
        XCTAssertEqual(Set(r.registry.ids), ["net"])
        // 插件没加载：口令不出现
        let off = Rig(loaded: [])
        XCTAssertTrue(off.registry.hits(for: "ip", loaded: []).isEmpty); XCTAssertTrue(off.registry.hits(for: "10.0.0.0/8", loaded: []).isEmpty)
    }

    // MARK: J. 数据层：假传输 + 录下的真实响应

    final class NetTransport: DataTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var _seen: [URLRequest] = []
        var failHosts: [String: Int] = [:]
        var requests: [URLRequest] { lock.lock(); defer { lock.unlock() }; return _seen }
        var hosts: [String] { requests.compactMap { $0.url?.host } }
        func send(_ request: URLRequest) async throws -> DataResponse {
            lock.lock(); _seen.append(request); lock.unlock()
            let host = request.url?.host ?? "", path = request.url?.path ?? ""
            if let st = failHosts[host] { return DataResponse(data: Data(), status: st) }
            func ok(_ n: String) -> DataResponse { DataResponse(data: NFix.data(n), status: 200) }
            switch host {
            case "www.cloudflare.com": return ok("cf-trace.txt")
            case "api64.ipify.org": return DataResponse(data: Data("203.0.113.99\n".utf8), status: 200)
            case "stat.ripe.net": return ok("ripestat-prefix-overview.json")
            case "data.iana.org": return ok(path.hasSuffix("dns.json") ? "bootstrap-dns.json" : (path.hasSuffix("ipv4.json") ? "bootstrap-ipv4.json" : "bootstrap-ipv6.json"))
            case "rdap.verisign.com": return ok("rdap-domain-example.com.json")
            case "rdap.arin.net": return ok("rdap-ip-192.0.2.1.json")
            case "dns.alidns.com": return ok("doh-alidns-a.json")
            case "cloudflare-dns.com": return ok("doh-cloudflare-a.json")
            default: return DataResponse(data: Data(), status: 404)
            }
        }
    }

    func testLiveDataLayerOverRecordedResponses() async throws {
        let t = NetTransport()
        let data = LiveNetData(client: DataSourceClient(transport: t))
        let me = await data.publicIP()
        XCTAssertEqual(me?.ip.text, "203.0.113.7"); XCTAssertEqual(me?.country, "US"); XCTAssertEqual(t.hosts, ["www.cloudflare.com"])
        let asn = await data.asnInfo(IPAddress("172.66.147.243")!)
        XCTAssertEqual(asn?.asn, 13335)
        XCTAssertTrue(t.requests.last!.url!.absoluteString.contains("sourceapp=zapthen"))
        let dom = await data.rdapDomain("example.com")
        XCTAssertEqual(dom.info?.expires, NetDates.parseISO("2027-08-13T04:00:00Z")); XCTAssertEqual(t.requests.last!.value(forHTTPHeaderField: "Accept"), "application/rdap+json")
        XCTAssertEqual(t.requests.last!.url!.absoluteString, "https://rdap.verisign.com/com/v1/domain/example.com")
        let net = await data.rdapNetwork(IPAddress("192.0.2.1")!)
        XCTAssertEqual(net?.name, "TEST-NET-1")
        let ali = await data.resolvePublic("example.com", .a, via: .alidns), cf = await data.resolvePublic("example.com", .a, via: .cloudflare)
        XCTAssertEqual(ali.status, .ok); XCTAssertEqual(cf.status, .ok)
        XCTAssertTrue(t.requests.last!.url!.absoluteString.contains("name=example.com")); XCTAssertEqual(t.requests.last!.value(forHTTPHeaderField: "Accept"), "application/dns-json")
        for h in t.hosts { XCTAssertTrue(["www.cloudflare.com", "api64.ipify.org", "stat.ripe.net", "data.iana.org", "rdap.verisign.com", "rdap.arin.net", "dns.alidns.com", "cloudflare-dns.com"].contains(h), h) }
        // 后缀没有 RDAP：unsupported，不发 RDAP 请求
        let before = t.requests.count
        let none = await data.rdapDomain("example.notatld")
        XCTAssertTrue(none.unsupported); XCTAssertEqual(t.requests.count, before)
    }

    func testPublicIPFallsBackToSecondSource() async {
        let t = NetTransport()
        t.failHosts["www.cloudflare.com"] = 503
        let me = await LiveNetData(client: DataSourceClient(transport: t)).publicIP()
        XCTAssertEqual(me?.ip.text, "203.0.113.99"); XCTAssertNil(me?.country); XCTAssertEqual(t.hosts, ["www.cloudflare.com", "api64.ipify.org"])
        let t2 = NetTransport(); t2.failHosts = ["www.cloudflare.com": 503, "api64.ipify.org": 503]
        let none = await LiveNetData(client: DataSourceClient(transport: t2)).publicIP()
        XCTAssertNil(none)
    }

    func testRDAPRateLimitBacksOffInsteadOfRetrying() async {
        let t = NetTransport(); t.failHosts["rdap.verisign.com"] = 429
        let data = LiveNetData(client: DataSourceClient(transport: t))
        _ = await data.rdapDomain("example.com"); let n = t.requests.filter { $0.url?.host == "rdap.verisign.com" }.count
        let r = await data.rdapDomain("example.com")
        XCTAssertNil(r.info); XCTAssertEqual(r.failure, .circuitOpen, "被限流后冷却期内不再打")
        XCTAssertEqual(t.requests.filter { $0.url?.host == "rdap.verisign.com" }.count, n)
    }

    // MARK: L. 卡 45 遗留两处：iCloud 云盘进搜索范围、搜索来源的「设置…」入口

    func testICloudDriveIsSearchableButTheRestOfLibraryIsNot() throws {
        let home = "/Users/example"
        let cloud = FileSearchRules.cloudDrive(home: home)
        XCTAssertEqual(cloud, "/Users/example/Library/Mobile Documents/com~apple~CloudDocs")
        XCTAssertFalse(FileSearchRules.isExcluded(cloud, home: home)); XCTAssertFalse(FileSearchRules.isExcluded(cloud + "/报告/预算.pdf", home: home))
        XCTAssertTrue(FileSearchRules.isExcluded(cloud + "/.Trash/a.pdf", home: home), "云盘里的隐藏文件夹照旧不搜")
        XCTAssertTrue(FileSearchRules.isExcluded(cloud + "/项目/node_modules/x.js", home: home)); XCTAssertTrue(FileSearchRules.isExcluded(cloud + "/项目/app.app/Contents/x", home: home))
        XCTAssertTrue(FileSearchRules.isExcluded(cloud + "/项目/备份/a.pdf", home: home, extra: ["备份"]), "用户自己加的排除对云盘一样生效")
        for p in ["/Users/example/Library", "/Users/example/Library/Caches/a", "/Users/example/Library/Mobile Documents/com~apple~CloudDocs2/a", "/Users/example/Library/Mobile Documents/iCloud~com~apple~Pages/Documents/a.pages", "/Users/example/Library/Messages/chat.db"] {
            XCTAssertTrue(FileSearchRules.isExcluded(p, home: home), p)
        }
        XCTAssertFalse(FileSearchRules.isExcluded("/Users/example/Documents/报告.pdf", home: home))
        // 范围：云盘目录存在才加进去，放在用户目录下可见文件夹的后面；Library 本身仍不在里面
        let fm = FileManager.default
        let h = fm.temporaryDirectory.appendingPathComponent("c46-home-\(UUID().uuidString)").path
        try fm.createDirectory(atPath: h + "/Documents", withIntermediateDirectories: true); try fm.createDirectory(atPath: h + "/Library/Caches", withIntermediateDirectories: true)
        XCTAssertEqual(FileSearchRules.scopes(home: h), [h + "/Documents"], "没有 iCloud 云盘就不加")
        try fm.createDirectory(atPath: FileSearchRules.cloudDrive(home: h), withIntermediateDirectories: true)
        XCTAssertEqual(FileSearchRules.scopes(home: h), [h + "/Documents", FileSearchRules.cloudDrive(home: h)])
        XCTAssertFalse(FileSearchRules.scopes(home: h).contains { $0.hasSuffix("/Library") })
        try? fm.removeItem(atPath: h)
    }

    func testSearchSourceFilesGetASettingsEntryAtTheEndOfTheirMenu() {
        let search = ShelfFileRef(searchPath: "/tmp/c46/示例.pdf", name: "示例.pdf")
        XCTAssertEqual(ShelfAction.actions(for: [search], previewable: true, searchSettings: true), [.open, .send, .reveal, .putOnShelf, .copyPath, .preview, .searchSettings])
        XCTAssertEqual(ShelfAction.actions(for: [search], previewable: true), [.open, .send, .reveal, .putOnShelf, .copyPath, .preview], "默认没有，旧调用方不受影响")
        let onShelf = ShelfFileRef(id: "s", area: .temp, displayName: "示例.pdf", fileName: "示例.pdf", path: "/tmp/c46/示例.pdf", hasOriginal: false)
        XCTAssertFalse(ShelfAction.actions(for: [onShelf], previewable: true, searchSettings: true).contains(.searchSettings), "文件架里的文件不是搜索来源的，没有")
        XCTAssertEqual(ShelfAction.searchSettings.title, L("设置…")); XCTAssertNil(ShelfAction.searchSettings.outMethod)
    }

    func testSearchSettingsEntryOpensSearchScopeFromPanelRowsAndPhrase() {
        // 面板里：搜索来源的文件行 → 展开 → 末尾「设置…」→ 走命令 search.settings（App 层关面板并执行）
        let reg = PanelProviderRegistry()
        var row = ProviderRow(title: "示例.pdf", detail: "~/Documents", symbol: "doc", score: 90, commandID: "search.open", payload: "/tmp/c46/示例.pdf", learn: "file|/tmp/c46/示例.pdf", filePath: "/tmp/c46/示例.pdf")
        row.actions = []
        reg.register(PanelProvider(id: "src.file", match: .custom { $0 == "示例" ? $0 : nil }) { _, _ in .rows([row]) })
        var src = PanelSearchSources(now: Date(), toolContext: ToolContext(enabled: []))
        src.providers = reg
        let h = PanelHomeModel(entry: EntryModel(EntryInputs(), now: Date()), chips: [], sources: src)
        h.scheduler = { _, _ in }
        h.pinService = PinService(store: PinnedEntryStore(defaults: UserDefaults(suiteName: "c46s.\(UUID().uuidString)")!))
        var chosen: [SearchRow] = []
        h.onChooseResult = { r, _, _ in chosen.append(r) }
        h.query = "示例"
        guard let i = h.results.firstIndex(where: { $0.filePath != nil }) else { return XCTFail("没有文件行") }
        h.openShelfMenu(row: i, startWithSend: false)
        XCTAssertEqual(h.shelfMenu?.actions.last, .searchSettings)
        h.chooseShelfMenu(option: h.shelfMenu!.actions.count - 1)
        XCTAssertEqual(chosen.count, 1); XCTAssertEqual(chosen[0].command, .providerAction(id: SearchModule.settingsCommandID, payload: ""))
        XCTAssertNil(h.shelfMenu, "点完收起展开块")
        // 口令：「搜索 设置」「设置 文件」「file search settings」
        for q in ["搜索 设置", "搜索设置", "设置 搜索范围", "文件 设置", "search settings", "file search settings", "files settings"] { XCTAssertNotNil(SearchModule.settingsPhrase(q), q) }
        for q in ["搜索", "设置", "设置 行情", "报告 设置", "搜索 报告"] { XCTAssertNil(SearchModule.settingsPhrase(q), q) }
        // 命令登记了（普通命令表里）
        let table = CommandTable()
        SearchModule().registerCommands(table)
        XCTAssertNotNil(table.spec(SearchModule.settingsCommandID))
    }

    // MARK: K. 遥测、源码约束

    private func P(_ e: TelemetryEvent) -> [String: String] { e.properties.mapValues { "\($0)" } }

    func testTelemetryHasOnlyCategoriesNeverTargets() {
        XCTAssertEqual(TelemetryEvent.netQuery(kind: "dns").name, "net_query"); XCTAssertEqual(P(TelemetryEvent.netQuery(kind: "dns")), ["kind": "dns"])
        XCTAssertEqual(P(TelemetryEvent.netQuery(kind: "198.51.100.7")), ["kind": "other"], "混进来的东西一律归 other")
        XCTAssertEqual(P(TelemetryEvent.netQuery(kind: "example.com")), ["kind": "other"])
        XCTAssertEqual(P(TelemetryEvent.netWatch(bucket: "4-10")), ["count_bucket": "4-10"]); XCTAssertEqual(P(TelemetryEvent.netWatch(bucket: "example.com")), ["count_bucket": "other"])
        XCTAssertEqual(TelemetryEvent.allowedKeys["net_query"], ["kind"]); XCTAssertEqual(TelemetryEvent.allowedKeys["net_watch"], ["count_bucket"])
        for k in ["myip", "ip", "domain", "dns", "cert", "ping", "port", "http", "subnet", "watch"] { XCTAssertEqual(P(TelemetryEvent.netQuery(kind: k))["kind"], k) }
        XCTAssertEqual(NetRows.watchBucket(0), "0"); XCTAssertEqual(NetRows.watchBucket(3), "1-3"); XCTAssertEqual(NetRows.watchBucket(10), "4-10"); XCTAssertEqual(NetRows.watchBucket(11), "10+")
    }

    func testNetFolderHasNoTimerURLSessionOrWindow() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/NextStepKit/Net")
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".swift") }
        XCTAssertGreaterThanOrEqual(files.count, 8)
        for f in files {
            let src = try String(contentsOf: dir.appendingPathComponent(f), encoding: .utf8)
            let code = src.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
            for bad in ["Timer.", "Timer(", "URLSession", "NSPanel(", "NSWindow(", "NSApp.activate", "NSPasteboard.general", "DispatchSource"] { XCTAssertFalse(code.contains(bad), "\(f) 里不许有 \(bad)") }
            if f != "NetProbes.swift" { for bad in ["NWConnection", "Process()", "import dnssd", "getifaddrs"] { XCTAssertFalse(code.contains(bad), "\(f) 里不许有 \(bad)，本机网络栈只在 NetProbes.swift") } }
        }
    }

    func testPluginMetadata() {
        XCTAssertEqual(ToolPlugin.network.category, .network); XCTAssertEqual(ToolCategory.network.title, L("网络"))
        XCTAssertTrue(ToolCategory.populated.contains(.network)); XCTAssertFalse(ToolPlugin.developer.contains(.network))
        XCTAssertEqual(ToolPlugin.network.tryQuery, "ip")
        let hay = (ToolPlugin.network.aliases + [ToolPlugin.network.title]).map { $0.lowercased() }
        for w in ["ip", "域名", "dns", "证书", "ping", "端口", "whois"] { XCTAssertTrue(hay.contains(w), w) }
        XCTAssertTrue(ZapthenSettingsIndex.items.contains { $0.focus == ToolPlugin.network.rawValue && $0.title == L("关注的域名") })
        XCTAssertTrue(FeatureManifest.all.contains { $0.id == "net-tools" && $0.version == "0.44.0" }); XCTAssertTrue(FeatureManifest.all.contains { $0.id == "net-watch" && $0.version == "0.44.0" })
    }
}
