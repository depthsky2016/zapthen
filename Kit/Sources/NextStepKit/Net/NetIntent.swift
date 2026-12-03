import Foundation

// 0.44.0（卡 46）网络小工具：面板里这句话是不是在查网络、查什么。纯函数，单测直接测。
// 口令中英两套；带目标的查询（IP、域名、DNS、证书、ping、端口、http）都要用户按回车才发出，所以这里只管「认出来」。

public enum NetDNSType: String, Sendable, CaseIterable {
    case a = "A", aaaa = "AAAA", mx = "MX", txt = "TXT", cname = "CNAME", ns = "NS"
    /// DNS 记录类型号
    public var code: Int { switch self { case .a: 1; case .ns: 2; case .cname: 5; case .mx: 15; case .txt: 16; case .aaaa: 28 } }
    static func parse(_ s: String) -> NetDNSType? { allCases.first { $0.rawValue.lowercased() == s.lowercased() } }
}

public enum NetIntent: Equatable, Sendable {
    /// 我的 IP：不带用户输入，说「ip」就查
    case myIP
    case ip(IPAddress)
    case domain(String)
    case dns(host: String, type: NetDNSType)
    case cert(host: String)
    case ping(host: String)
    case port(host: String, port: Int)
    case http(URL)
    case subnet(Subnet)
    case watchedDomains

    /// 这一类要不要用户按回车才联网。我的 IP 不带任何用户输入，子网计算和「我的域名」不联网
    public var needsEnter: Bool {
        switch self {
        case .myIP, .subnet, .watchedDomains: false
        default: true
        }
    }

    /// 遥测用的类别（不含任何 IP、域名、网址）
    public var kind: String {
        switch self {
        case .myIP: "myip"
        case .ip: "ip"
        case .domain: "domain"
        case .dns: "dns"
        case .cert: "cert"
        case .ping: "ping"
        case .port: "port"
        case .http: "http"
        case .subnet: "subnet"
        case .watchedDomains: "watch"
        }
    }

    /// 同一句话的稳定键（「回车」后记在已确认集合里；不是同一句就不算确认过）
    public var key: String {
        switch self {
        case .myIP: "myip"
        case .ip(let a): "ip|" + a.text
        case .domain(let d): "domain|" + d
        case .dns(let h, let t): "dns|\(h)|\(t.rawValue)"
        case .cert(let h): "cert|" + h
        case .ping(let h): "ping|" + h
        case .port(let h, let p): "port|\(h)|\(p)"
        case .http(let u): "http|" + u.absoluteString
        case .subnet(let s): "subnet|\(s.address.text)/\(s.prefix)"
        case .watchedDomains: "watch"
        }
    }
}

public enum NetGate {
    static let myIPWords = ["ip", "myip", "my ip", "我的ip", "我的 ip", "出口ip", "出口 ip", "公网ip", "公网 ip", "本机ip", "本机 ip"]
    static let watchedWords = ["我的域名", "关注的域名", "域名到期", "watched domains", "my domains"]
    static let ipWords = ["ip", "查ip", "查 ip", "ip查询"]
    static let domainWords = ["域名", "域名信息", "whois", "domain", "注册信息"]
    static let dnsWords = ["dns", "解析", "域名解析"]
    static let certWords = ["证书", "cert", "ssl", "https证书"]
    static let pingWords = ["ping"]
    static let portWords = ["端口", "port", "tcp"]
    static let httpWords = ["http", "https", "head"]
    static let subnetWords = ["子网", "cidr", "subnet", "网段"]

    /// 把整句拆成「口令词 + 参数」。口令词后面必须是空白（或中文口令词直接接参数），免得 `ipad` 被当成 `ip ad`
    static func split(_ q: String, words: [String]) -> [String]? {
        let lower = q.lowercased()
        for w in words.sorted(by: { $0.count > $1.count }) where lower.hasPrefix(w) {
            let rest = String(q.dropFirst(w.count))
            let cjk = w.unicodeScalars.contains { $0.value > 0x2E80 }
            if rest.isEmpty { return [] }
            guard rest.first!.isWhitespace || cjk else { continue }
            return rest.split(whereSeparator: \.isWhitespace).map(String.init)
        }
        return nil
    }

    public static func parse(_ raw: String) -> NetIntent? {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, q.count <= 300 else { return nil }
        let lower = q.lowercased()

        if myIPWords.contains(lower) { return .myIP }
        if watchedWords.contains(lower) { return .watchedDomains }
        // 裸写的 CIDR：离线计算，不联网，不需要口令词
        if q.contains("/"), !q.contains(" "), let s = Subnet(q) { return .subnet(s) }

        if let args = split(q, words: subnetWords), args.count == 1, let s = Subnet(args[0]) { return .subnet(s) }
        if let args = split(q, words: pingWords), args.count == 1, let h = NetHost.hostOrIP(args[0]) { return .ping(host: h) }
        if let args = split(q, words: portWords), args.count == 2 {
            // 「端口 3000」是关掉占着端口的程序（另一个小工具），这里要「主机 + 端口」两个参数
            if let h = NetHost.hostOrIP(args[0]), let p = NetHost.port(args[1]) { return .port(host: h, port: p) }
        }
        if let args = split(q, words: httpWords), args.count == 1, let u = NetHost.url(args[0]) { return .http(u) }
        if let args = split(q, words: certWords), args.count == 1, let h = NetHost.hostOrIP(args[0]), h.contains(".") || IPAddress(h) != nil { return .cert(host: h) }
        if let args = split(q, words: dnsWords), (1...2).contains(args.count) {
            var host: String?, type: NetDNSType = .a
            for a in args {
                if let t = NetDNSType.parse(a), args.count == 2 { type = t } else if host == nil, let d = NetHost.domain(a) { host = d } else { host = nil; break }
            }
            if let h = host { return .dns(host: h, type: type) }
        }
        if let args = split(q, words: domainWords), args.count == 1, let d = NetHost.domain(args[0]) { return .domain(d) }
        if let args = split(q, words: ipWords), args.count == 1, let ip = IPAddress(args[0]) { return .ip(ip) }
        return nil
    }
}
