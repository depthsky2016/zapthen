import Foundation

// 0.44.0（卡 46）网络小工具：真后端的第一半——所有 HTTP 取数都走 DataSourceClient（主备、熔断、退避、单飞、缓存），不自己开 URLSession。
//   我的 IP     Cloudflare 的 /cdn-cgi/trace（主）→ ipify（备）
//   ASN         RIPEstat 的 prefix-overview（带 sourceapp）
//   归属网络    RDAP：先问 IANA 引导表（缓存 7 天），再问对应的地区注册局
//   域名        RDAP：同上；没有 RDAP 的后缀 / RDAP 查不到时退到 WHOIS（NetProbes）
//   公共解析    四家公共 DNS 的 JSON 接口（阿里、腾讯 DNSPod、Cloudflare、Google），设置里国内国外各选一家

public struct LiveNetData: Sendable {
    let client: DataSourceClient
    /// 引导表缓存放哪；nil = 只放内存（单测）
    let cacheDir: URL?
    /// 三张引导表的缓存（内存 + 磁盘，7 天内不再取）。同一个 LiveNetData 的所有查询共用
    private let bootstraps: [String: DataSourceCache<RDAPBootstrap>]

    public init(client: DataSourceClient = .shared, cacheDir: URL? = nil) {
        self.client = client; self.cacheDir = cacheDir
        var caches: [String: DataSourceCache<RDAPBootstrap>] = [:]
        for name in ["dns", "ipv4", "ipv6"] {
            let c = DataSourceCache<RDAPBootstrap>.json(file: cacheDir?.appendingPathComponent("rdap-\(name).json"))
            if cacheDir != nil { c.load() }
            caches[name] = c
        }
        self.bootstraps = caches
    }

    static let userAgent = "Zapthen"

    // MARK: 我的 IP

    public func publicIP() async -> PublicIPResult? {
        let spec = DataSourceSpec<PublicIPResult>(id: "net.myip", endpoints: [
            DataSourceEndpoint(name: "cf-trace", url: URL(string: "https://www.cloudflare.com/cdn-cgi/trace")!, headers: ["User-Agent": Self.userAgent], timeout: 8),
            DataSourceEndpoint(name: "ipify", url: URL(string: "https://api64.ipify.org")!, headers: ["User-Agent": Self.userAgent], timeout: 8)],
            cache: nil, maxAge: 0) { _, text, ep in
            guard let text else { return nil }
            if ep.name == "cf-trace" { return Self.parseTrace(text) }
            return IPAddress(text.trimmingCharacters(in: .whitespacesAndNewlines)).map { PublicIPResult(ip: $0) }
        }
        return await client.fetch(spec).value
    }

    static func parseTrace(_ text: String) -> PublicIPResult? {
        var kv: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let p = line.split(separator: "=", maxSplits: 1).map(String.init)
            if p.count == 2 { kv[p[0]] = p[1] }
        }
        guard let ip = kv["ip"].flatMap({ IPAddress($0) }) else { return nil }
        let loc = kv["loc"].flatMap { $0.count == 2 && $0 != "XX" ? $0.uppercased() : nil }
        return PublicIPResult(ip: ip, country: loc)
    }

    // MARK: ASN

    public func asnInfo(_ ip: IPAddress) async -> ASNInfo? {
        let url = URL(string: "https://stat.ripe.net/data/prefix-overview/data.json?resource=\(ip.text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ip.text)&sourceapp=zapthen")!
        let spec = DataSourceSpec<ASNInfo>(id: "net.asn.\(ip.text)", endpoints: [DataSourceEndpoint(name: "ripestat", url: url, headers: ["User-Agent": Self.userAgent], timeout: 10)],
                                          cache: nil, maxAge: 0) { data, _, _ in ASNParser.prefixOverview(data) }
        return await client.fetch(spec).value
    }

    // MARK: RDAP

    private func bootstrap(_ name: String) async -> RDAPBootstrap? {
        guard let cache = bootstraps[name] else { return nil }
        let spec = DataSourceSpec<RDAPBootstrap>(id: "net.rdap.bootstrap.\(name)", endpoints: [
            DataSourceEndpoint(name: "iana", url: URL(string: "https://data.iana.org/rdap/\(name).json")!, headers: ["User-Agent": Self.userAgent], timeout: 10)],
            cache: cache, maxAge: 7 * 86400) { data, _, _ in RDAPBootstrap.parse(data) }
        return await client.fetch(spec).value
    }

    public func rdapNetwork(_ ip: IPAddress) async -> RDAPNetwork? {
        guard let table = await bootstrap(ip.family == .v4 ? "ipv4" : "ipv6"), let base = table.ipBase(for: ip), let url = URL(string: base + "ip/" + ip.text) else { return nil }
        let spec = DataSourceSpec<RDAPNetwork>(id: "net.rdap.ip.\(ip.text)", endpoints: [
            DataSourceEndpoint(name: "rdap", url: url, headers: ["Accept": "application/rdap+json", "User-Agent": Self.userAgent], timeout: 10)],
            cache: nil, maxAge: 0) { data, _, _ in RDAPParser.network(data) }
        return await client.fetch(spec).value
    }

    /// RDAP 查域名：成功 = 信息；注册局没有 RDAP = nil + `unsupported`；其余失败原因交给调用方决定要不要退到 WHOIS
    public func rdapDomain(_ name: String) async -> (info: DomainInfo?, unsupported: Bool, failure: DataSourceFailure?) {
        guard let table = await bootstrap("dns") else { return (nil, false, .network) }
        guard let base = table.domainBase(for: name), let url = URL(string: base + "domain/" + name) else { return (nil, true, nil) }
        let spec = DataSourceSpec<DomainInfo>(id: "net.rdap.domain.\(name)", endpoints: [
            DataSourceEndpoint(name: "rdap", url: url, headers: ["Accept": "application/rdap+json", "User-Agent": Self.userAgent], timeout: 12)],
            cache: nil, maxAge: 0) { data, _, _ in RDAPParser.domain(data) }
        let r = await client.fetch(spec)
        return (r.value, false, r.value == nil ? r.failure : nil)
    }

    // MARK: 公共 DNS

    public func resolvePublic(_ host: String, _ type: NetDNSType, via p: PublicDoH) async -> DNSAnswer {
        var c = URLComponents(string: p.url)!
        c.queryItems = [URLQueryItem(name: "name", value: host), URLQueryItem(name: "type", value: type.rawValue)]
        let spec = DataSourceSpec<DNSAnswer>(id: "net.doh.\(p.rawValue).\(host).\(type.rawValue)", endpoints: [
            DataSourceEndpoint(name: "doh-" + p.rawValue, url: c.url!, headers: ["Accept": "application/dns-json", "User-Agent": Self.userAgent], timeout: 6)],
            cache: nil, maxAge: 0) { data, _, _ in DoHParser.parse(data, type: type) }
        let r = await client.fetch(spec)
        return r.value ?? DNSAnswer(status: .failed)
    }
}

/// 真后端：HTTP 取数走 LiveNetData，本机探测走 NetProbes
public struct LiveNetBackend: NetBackend {
    let data: LiveNetData
    let probes: NetProbes

    public init(data: LiveNetData = LiveNetData(), probes: NetProbes = NetProbes()) { self.data = data; self.probes = probes }

    public func localAddresses() -> [LocalAddress] { probes.localAddresses() }
    public func publicIP() async -> PublicIPResult? { await data.publicIP() }
    public func asnInfo(_ ip: IPAddress) async -> ASNInfo? { await data.asnInfo(ip) }
    public func rdapNetwork(_ ip: IPAddress) async -> RDAPNetwork? { await data.rdapNetwork(ip) }
    public func reverseDNS(_ ip: IPAddress) async -> [String] { await probes.reverseDNS(ip) }
    public func resolveLocal(_ host: String, _ type: NetDNSType) async -> DNSAnswer { await probes.resolveLocal(host, type) }
    public func resolvePublic(_ host: String, _ type: NetDNSType, via: PublicDoH) async -> DNSAnswer { await data.resolvePublic(host, type, via: via) }
    public func certificate(host: String, port: Int) async -> CertResult { await probes.certificate(host: host, port: port) }
    public func ping(_ host: String) async -> PingResult { await probes.ping(host) }
    public func tcp(host: String, port: Int) async -> PortResult { await probes.tcp(host: host, port: port) }
    public func http(_ url: URL) async -> HTTPResult { await probes.http(url) }

    public func domain(_ name: String) async -> DomainLookup {
        let r = await data.rdapDomain(name)
        if let info = r.info { return .found(info) }
        // 这个后缀没有 RDAP，或 RDAP 回了非 200（常见的「查无此域名」就是 404）：用 WHOIS 再问一次，结论以 WHOIS 为准
        if r.unsupported || r.failure == .status || r.failure == .badData {
            switch await probes.whois(name) {
            case .found(let i): return .found(i)
            case .notFound: return .notFound
            case .unsupported: return r.unsupported ? .unsupported : .failed
            case .failed: return .failed
            }
        }
        return .failed
    }
}
