import Foundation

// 0.44.0（卡 46）网络小工具：查询结果的数据模型 + 后端接口。
// 后端是一个协议：真实现在 NetLive.swift（联网走 DataSourceClient）和 NetProbes.swift（本机探测）；单测用假后端，永远不联网。

public struct LocalAddress: Equatable, Sendable {
    public var interface: String
    public var address: IPAddress
    public init(interface: String, address: IPAddress) { self.interface = interface; self.address = address }
}

public struct PublicIPResult: Equatable, Sendable {
    public var ip: IPAddress
    /// 两位国家码（Cloudflare 的 loc）；备用源给不出就是 nil
    public var country: String?
    public init(ip: IPAddress, country: String? = nil) { self.ip = ip; self.country = country }
}

public struct ASNInfo: Equatable, Sendable {
    public var asn: Int
    public var holder: String
    /// 这个地址所在的已公告网段
    public var prefix: String?
    public init(asn: Int, holder: String, prefix: String? = nil) { self.asn = asn; self.holder = holder; self.prefix = prefix }
}

public struct RDAPNetwork: Equatable, Sendable {
    public var name: String?
    public var handle: String?
    public var country: String?
    /// 「1.0.0.0 - 1.0.0.255」或 CIDR
    public var range: String?
    public var org: String?
    public init(name: String? = nil, handle: String? = nil, country: String? = nil, range: String? = nil, org: String? = nil) {
        self.name = name; self.handle = handle; self.country = country; self.range = range; self.org = org
    }
}

public struct DomainInfo: Equatable, Sendable {
    public enum Source: String, Sendable { case rdap, whois }
    public var name: String
    public var registrar: String?
    public var registered: Date?
    public var expires: Date?
    public var updated: Date?
    public var status: [String]
    public var nameservers: [String]
    /// 注册人信息被隐私保护隐藏了（照实显示「已隐藏」）
    public var registrantHidden: Bool
    public var source: Source
    public init(name: String, registrar: String? = nil, registered: Date? = nil, expires: Date? = nil, updated: Date? = nil, status: [String] = [], nameservers: [String] = [], registrantHidden: Bool = false, source: Source = .rdap) {
        self.name = name; self.registrar = registrar; self.registered = registered; self.expires = expires; self.updated = updated
        self.status = status; self.nameservers = nameservers; self.registrantHidden = registrantHidden; self.source = source
    }
}

public enum DomainLookup: Equatable, Sendable {
    case found(DomainInfo)
    /// 注册局明确说没有这个域名
    case notFound
    /// 这个后缀没有官方注册信息服务（RDAP 和 WHOIS 都没有）
    case unsupported
    case failed
}

public enum PublicDoH: String, Sendable, CaseIterable, Codable {
    case alidns, dnspod, cloudflare, google
    public var isDomestic: Bool { self == .alidns || self == .dnspod }
    public var title: String {
        switch self {
        case .alidns: L("阿里")
        case .dnspod: L("腾讯 DNSPod")
        case .cloudflare: "Cloudflare"
        case .google: "Google"
        }
    }
    public var url: String {
        switch self {
        case .alidns: "https://dns.alidns.com/resolve"
        case .dnspod: "https://doh.pub/dns-query"
        case .cloudflare: "https://cloudflare-dns.com/dns-query"
        case .google: "https://dns.google/resolve"
        }
    }
}

public struct DNSAnswer: Equatable, Sendable {
    public enum Status: Equatable, Sendable { case ok, noRecords, nxdomain, failed }
    public var records: [String]
    public var status: Status
    public init(records: [String] = [], status: Status = .ok) { self.records = records; self.status = status }
    /// 问到了答案（含「这个域名没有这类记录」）；失败 / 超时 = false
    public var answered: Bool { status != .failed }
}

public struct CertInfo: Equatable, Sendable {
    public var host: String
    public var subject: String
    public var issuer: String
    public var notBefore: Date
    public var notAfter: Date
    /// 覆盖的域名（SAN 里的 DNS 名；没有 SAN 时退回 subject 的 CN）
    public var names: [String]
    public var chainCount: Int
    public init(host: String, subject: String, issuer: String, notBefore: Date, notAfter: Date, names: [String], chainCount: Int) {
        self.host = host; self.subject = subject; self.issuer = issuer; self.notBefore = notBefore; self.notAfter = notAfter; self.names = names; self.chainCount = chainCount
    }
    /// 证书是不是覆盖了要连的这个主机名（通配符只认最左一段）
    public var hostMatches: Bool { CertNames.matches(host: host, patterns: names) }
}

public enum CertResult: Equatable, Sendable {
    case ok(CertInfo)
    case failed(String)
}

public struct PingResult: Equatable, Sendable {
    public var sent: Int
    public var received: Int
    public var minMs: Double?
    public var avgMs: Double?
    public var maxMs: Double?
    /// 失败原因（解析不了主机名、系统不让发…）；有就代表没跑成
    public var error: String?
    public var lossPercent: Double { sent == 0 ? 100 : Double(sent - received) / Double(sent) * 100 }
    public init(sent: Int, received: Int, minMs: Double? = nil, avgMs: Double? = nil, maxMs: Double? = nil, error: String? = nil) {
        self.sent = sent; self.received = received; self.minMs = minMs; self.avgMs = avgMs; self.maxMs = maxMs; self.error = error
    }
}

public struct PortResult: Equatable, Sendable {
    public var open: Bool
    public var ms: Double?
    public var error: String?
    public init(open: Bool, ms: Double? = nil, error: String? = nil) { self.open = open; self.ms = ms; self.error = error }
}

public struct HTTPHop: Equatable, Sendable {
    public var url: String
    public var status: Int
    public var ms: Double
    public var location: String?
    public init(url: String, status: Int, ms: Double, location: String? = nil) { self.url = url; self.status = status; self.ms = ms; self.location = location }
}

public struct HTTPResult: Equatable, Sendable {
    public var hops: [HTTPHop]
    /// 最后一跳的关键响应头（小写名，已按固定顺序）
    public var headers: [(name: String, value: String)]
    public var error: String?
    public var totalMs: Double { hops.reduce(0) { $0 + $1.ms } }
    public var finalStatus: Int? { hops.last?.status }
    public init(hops: [HTTPHop], headers: [(name: String, value: String)] = [], error: String? = nil) { self.hops = hops; self.headers = headers; self.error = error }
    public static func == (a: HTTPResult, b: HTTPResult) -> Bool {
        a.hops == b.hops && a.error == b.error && a.headers.count == b.headers.count && zip(a.headers, b.headers).allSatisfy { $0.name == $1.name && $0.value == $1.value }
    }
}

/// 网络后端：所有会碰网络和本机网络栈的东西都在这个接口后面
public protocol NetBackend: Sendable {
    func localAddresses() -> [LocalAddress]
    func publicIP() async -> PublicIPResult?
    func asnInfo(_ ip: IPAddress) async -> ASNInfo?
    func rdapNetwork(_ ip: IPAddress) async -> RDAPNetwork?
    func reverseDNS(_ ip: IPAddress) async -> [String]
    func domain(_ name: String) async -> DomainLookup
    func resolveLocal(_ host: String, _ type: NetDNSType) async -> DNSAnswer
    func resolvePublic(_ host: String, _ type: NetDNSType, via: PublicDoH) async -> DNSAnswer
    func certificate(host: String, port: Int) async -> CertResult
    func ping(_ host: String) async -> PingResult
    func tcp(host: String, port: Int) async -> PortResult
    func http(_ url: URL) async -> HTTPResult
}

// MARK: 证书名字匹配

public enum CertNames {
    /// `*.example.com` 只匹配 `a.example.com`，不匹配 `example.com` 和 `a.b.example.com`
    public static func matches(host: String, patterns: [String]) -> Bool {
        let h = host.lowercased()
        if IPAddress(h) != nil { return patterns.contains { $0.lowercased() == h } }
        for p in patterns.map({ $0.lowercased() }) {
            if p == h { return true }
            if p.hasPrefix("*."), let dot = h.firstIndex(of: ".") {
                let suffix = String(h[dot...])
                if suffix == String(p.dropFirst(1)) && !String(h[..<dot]).isEmpty { return true }
            }
        }
        return false
    }
}

// MARK: 日期工具

public enum NetDates {
    public static func parseISO(_ s: String) -> Date? {
        let f1 = ISO8601DateFormatter(); f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f1.date(from: s) { return d }
        let f2 = ISO8601DateFormatter(); f2.formatOptions = [.withInternetDateTime]
        if let d = f2.date(from: s) { return d }
        let f3 = ISO8601DateFormatter(); f3.formatOptions = [.withFullDate]
        return f3.date(from: s)
    }

    /// 还剩几天（按日历天算，今天到期 = 0，已过期 < 0）
    public static func daysLeft(until date: Date, now: Date, calendar: Calendar = .current) -> Int {
        let a = calendar.startOfDay(for: now), b = calendar.startOfDay(for: date)
        return calendar.dateComponents([.day], from: a, to: b).day ?? 0
    }

    public static func dayText(_ d: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
