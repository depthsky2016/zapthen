import Foundation

// 0.44.0（卡 46）网络小工具：把后端的几个调用串成「一次查询」，以及 DNS 对照的判定。后端可注入，单测用假后端。

// MARK: 设置

/// 设置 →「小工具 → 网络」：公共 DNS 两家（国内一家、国外一家）、是否显示内网 IP。关注的域名在 `NetWatchStore` 里
public final class NetSettings: ObservableObject, @unchecked Sendable {
    public static let shared = NetSettings()
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public var domesticDoH: PublicDoH {
        get { defaults.string(forKey: "net.doh.domestic").flatMap(PublicDoH.init(rawValue:)).flatMap { $0.isDomestic ? $0 : nil } ?? .alidns }
        set { defaults.set(newValue.rawValue, forKey: "net.doh.domestic"); objectWillChange.send() }
    }
    public var foreignDoH: PublicDoH {
        get { defaults.string(forKey: "net.doh.foreign").flatMap(PublicDoH.init(rawValue:)).flatMap { !$0.isDomestic ? $0 : nil } ?? .cloudflare }
        set { defaults.set(newValue.rawValue, forKey: "net.doh.foreign"); objectWillChange.send() }
    }
    /// 「我的 IP」里显示各网卡的内网 IP；默认显示
    public var showLocalIPs: Bool {
        get { defaults.object(forKey: "net.showLocalIPs") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "net.showLocalIPs"); objectWillChange.send() }
    }
}

// MARK: 报告

public struct MyIPReport: Equatable, Sendable {
    public var local: [LocalAddress]
    public var publicIP: PublicIPResult?
    public var asn: ASNInfo?
    public var kind: ASNKind
}

public struct IPReport: Equatable, Sendable {
    public var ip: IPAddress
    public var scope: IPScope
    public var asn: ASNInfo?
    public var network: RDAPNetwork?
    public var ptr: [String]
    /// 公网地址但两个归属来源都没答上来
    public var lookupFailed: Bool
}

public enum DNSVerdict: Equatable, Sendable {
    /// 本机和公共解析有交集
    case consistent
    /// 本机和其中一家公共解析一致，但国内外两家不同（按地区解析的域名常见）
    case publicsDiffer
    /// 本机和两家公共解析都没有交集：可能被代理改写或被污染
    case localDiffers
    /// 本机全部解析到代理的假 IP 段（198.18.0.0/15）：这个域名走了代理分流
    case localFakeIP
    case localFailed
    case publicFailed
    /// 都没有这类记录
    case nothing
}

public struct DNSReport: Equatable, Sendable {
    public var host: String
    public var type: NetDNSType
    public var local: DNSAnswer
    public var domestic: DNSAnswer
    public var foreign: DNSAnswer
    public var domesticProvider: PublicDoH
    public var foreignProvider: PublicDoH
    public var verdict: DNSVerdict
}

// MARK: DNS 对照的判定（纯函数）

public enum DNSJudge {
    /// 两个记录集「算同一个答案」：精确相同；A / AAAA 再放宽到同一个 /24（IPv4）或 /48（IPv6）——CDN 在同一段里轮换地址很常见，不算被改写
    public static func overlaps(_ a: [String], _ b: [String], type: NetDNSType) -> Bool {
        if !Set(a).isDisjoint(with: b) { return true }
        guard type == .a || type == .aaaa else { return false }
        for x in a.compactMap(IPAddress.init) {
            for y in b.compactMap(IPAddress.init) where x.family == y.family {
                if x.hasPrefix(of: y, bits: x.family == .v4 ? 24 : 48) { return true }
            }
        }
        return false
    }

    public static func judge(local: DNSAnswer, domestic: DNSAnswer, foreign: DNSAnswer, type: NetDNSType) -> DNSVerdict {
        let publics = [domestic, foreign].filter(\.answered)
        if !local.records.isEmpty, type == .a, local.records.compactMap(IPAddress.init).count == local.records.count, local.records.allSatisfy({ IPAddress($0).map(IPClassifier.isProxyFake) ?? false }) { return .localFakeIP }
        if publics.isEmpty { return .publicFailed }
        if !local.answered { return .localFailed }
        let publicRecords = publics.flatMap(\.records)
        if local.records.isEmpty, publicRecords.isEmpty { return .nothing }
        if local.records.isEmpty || publicRecords.isEmpty { return .localDiffers }
        let matching = publics.filter { overlaps(local.records, $0.records, type: type) }
        if matching.isEmpty { return .localDiffers }
        if publics.count == 2, !overlaps(publics[0].records, publics[1].records, type: type) { return .publicsDiffer }
        return .consistent
    }
}

// MARK: 服务

public struct NetService: Sendable {
    public let backend: NetBackend
    public let domestic: PublicDoH
    public let foreign: PublicDoH
    public let showLocalIPs: Bool

    public init(backend: NetBackend, domestic: PublicDoH = .alidns, foreign: PublicDoH = .cloudflare, showLocalIPs: Bool = true) {
        self.backend = backend; self.domestic = domestic; self.foreign = foreign; self.showLocalIPs = showLocalIPs
    }

    public func myIP() async -> MyIPReport {
        let local = showLocalIPs ? backend.localAddresses() : []
        let pub = await backend.publicIP()
        var asn: ASNInfo?
        if let ip = pub?.ip { asn = await backend.asnInfo(ip) }
        return MyIPReport(local: local, publicIP: pub, asn: asn, kind: asn.map { ASNKind.classify(holder: $0.holder) } ?? .unknown)
    }

    /// 内网 / 保留地址不联网，直接说明
    public func ip(_ ip: IPAddress) async -> IPReport {
        let scope = IPClassifier.scope(of: ip)
        guard scope.isPublic else { return IPReport(ip: ip, scope: scope, asn: nil, network: nil, ptr: [], lookupFailed: false) }
        async let asn = backend.asnInfo(ip)
        async let net = backend.rdapNetwork(ip)
        async let ptr = backend.reverseDNS(ip)
        let (a, n, p) = await (asn, net, ptr)
        return IPReport(ip: ip, scope: scope, asn: a, network: n, ptr: p, lookupFailed: a == nil && n == nil)
    }

    public func domain(_ name: String) async -> DomainLookup { await backend.domain(name) }

    public func dns(_ host: String, _ type: NetDNSType) async -> DNSReport {
        async let l = backend.resolveLocal(host, type)
        async let d = backend.resolvePublic(host, type, via: domestic)
        async let f = backend.resolvePublic(host, type, via: foreign)
        let (local, dom, forn) = await (l, d, f)
        return DNSReport(host: host, type: type, local: local, domestic: dom, foreign: forn, domesticProvider: domestic, foreignProvider: foreign,
                         verdict: DNSJudge.judge(local: local, domestic: dom, foreign: forn, type: type))
    }

    /// 这个名字在本机被解析到了代理的内部地址段（198.18.0.0/15）：ping / 端口 / http / 证书测到的是到代理的那一段，不是到目标。
    /// 名字是 IP 时不问（IP 不经过解析）
    public func resolvesToProxyFake(_ host: String) async -> Bool {
        guard IPAddress(host) == nil else { return false }
        let r = await backend.resolveLocal(host, .a)
        let ips = r.records.compactMap(IPAddress.init)
        return !ips.isEmpty && ips.count == r.records.count && ips.allSatisfy(IPClassifier.isProxyFake)
    }

    public func cert(_ host: String, port: Int = 443) async -> CertResult { await backend.certificate(host: host, port: port) }
    public func ping(_ host: String) async -> PingResult { await backend.ping(host) }
    public func port(_ host: String, _ port: Int) async -> PortResult { await backend.tcp(host: host, port: port) }
    public func http(_ url: URL) async -> HTTPResult { await backend.http(url) }
}
