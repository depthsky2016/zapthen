import Foundation

// 0.44.0（卡 46）网络小工具：各种响应的解析。全部是纯函数（字节 / 文字进，模型出），单测用固定样本，不联网。

// MARK: RDAP（域名、IP）

public enum RDAPParser {
    private static func vcardFN(_ entity: [String: Any]) -> String? {
        guard let arr = entity["vcardArray"] as? [Any], arr.count == 2, let props = arr[1] as? [[Any]] else { return nil }
        for p in props where (p.first as? String) == "fn" { return p.last as? String }
        return nil
    }

    private static func entities(_ obj: [String: Any]) -> [[String: Any]] { (obj["entities"] as? [[String: Any]]) ?? [] }

    private static func hasRole(_ e: [String: Any], _ role: String) -> Bool { ((e["roles"] as? [String]) ?? []).contains(role) }

    private static func isRedacted(_ s: String?) -> Bool {
        guard let u = s?.uppercased() else { return false }
        return u.contains("REDACTED") || u.contains("PRIVACY") || u.contains("PROXY") || u.contains("WITHHELD") || u.contains("DATA PROTECTED")
    }

    public static func domain(_ data: Data) -> DomainInfo? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], (obj["objectClassName"] as? String) == "domain" else { return nil }
        let name = ((obj["ldhName"] as? String) ?? "").lowercased()
        guard !name.isEmpty else { return nil }
        var info = DomainInfo(name: name)
        for ev in (obj["events"] as? [[String: Any]]) ?? [] {
            guard let action = ev["eventAction"] as? String, let d = (ev["eventDate"] as? String).flatMap(NetDates.parseISO) else { continue }
            switch action {
            case "registration": info.registered = d
            case "expiration": info.expires = d
            case "last changed": info.updated = d
            default: break
            }
        }
        info.status = (obj["status"] as? [String]) ?? []
        info.nameservers = ((obj["nameservers"] as? [[String: Any]]) ?? []).compactMap { ($0["ldhName"] as? String)?.lowercased() }
        let ents = entities(obj)
        info.registrar = ents.first { hasRole($0, "registrar") }.flatMap(vcardFN)
        let registrants = ents.filter { hasRole($0, "registrant") }
        info.registrantHidden = registrants.isEmpty || registrants.contains { isRedacted(vcardFN($0)) }
        return info
    }

    public static func network(_ data: Data) -> RDAPNetwork? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], (obj["objectClassName"] as? String) == "ip network" else { return nil }
        var n = RDAPNetwork(name: obj["name"] as? String, handle: obj["handle"] as? String, country: obj["country"] as? String)
        if let cidrs = obj["cidr0_cidrs"] as? [[String: Any]], let c = cidrs.first {
            if let p = c["v4prefix"] as? String, let l = c["length"] as? Int { n.range = "\(p)/\(l)" }
            else if let p = c["v6prefix"] as? String, let l = c["length"] as? Int { n.range = "\(p)/\(l)" }
        }
        if n.range == nil, let s = obj["startAddress"] as? String, let e = obj["endAddress"] as? String { n.range = "\(s) - \(e)" }
        let ents = entities(obj)
        n.org = (ents.first { hasRole($0, "registrant") } ?? ents.first).flatMap(vcardFN)
        return n
    }
}

/// IANA 的 RDAP 引导表：后缀 / 网段 → 该问哪个注册局
public struct RDAPBootstrap: Equatable, Sendable, Codable {
    public struct Service: Equatable, Sendable, Codable { public var keys: [String]; public var urls: [String] }
    public var services: [Service]

    public static func parse(_ data: Data) -> RDAPBootstrap? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let list = obj["services"] as? [[Any]] else { return nil }
        let services: [Service] = list.compactMap { e in
            guard e.count == 2, let k = e[0] as? [String], let u = e[1] as? [String] else { return nil }
            return Service(keys: k, urls: u)
        }
        return services.isEmpty ? nil : RDAPBootstrap(services: services)
    }

    /// 优先 https；表里偶尔有 http 的，升成 https（系统不允许明文连接）
    static func base(_ s: Service) -> String? {
        let https = s.urls.first { $0.hasPrefix("https://") } ?? s.urls.first.map { $0.hasPrefix("http://") ? "https://" + $0.dropFirst(7) : $0 }
        guard var b = https else { return nil }
        if !b.hasSuffix("/") { b += "/" }
        return b
    }

    public func domainBase(for domain: String) -> String? {
        guard let tld = domain.split(separator: ".").last.map(String.init)?.lowercased() else { return nil }
        return services.first { $0.keys.contains(tld) }.flatMap(Self.base)
    }

    public func ipBase(for ip: IPAddress) -> String? {
        var best: (bits: Int, base: String)?
        for s in services {
            for k in s.keys {
                guard let sub = Subnet(k), sub.family == ip.family, sub.contains(ip) else { continue }
                if sub.prefix > (best?.bits ?? -1), let b = Self.base(s) { best = (sub.prefix, b) }
            }
        }
        return best?.base
    }
}

// MARK: ASN（RIPEstat prefix-overview）

public enum ASNParser {
    public static func prefixOverview(_ data: Data) -> ASNInfo? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let d = obj["data"] as? [String: Any],
              let asns = d["asns"] as? [[String: Any]], let first = asns.first, let asn = first["asn"] as? Int else { return nil }
        return ASNInfo(asn: asn, holder: (first["holder"] as? String) ?? "", prefix: d["resource"] as? String)
    }
}

/// 出口像不像代理 / 机房：只按 ASN 持有者的名字推测，不一定准，界面上要写明
public enum ASNKind: String, Sendable {
    case datacenter, residential, unknown

    static let hosting = ["cloud", "hosting", "datacenter", "data center", "vps", "server", "amazon", "aws", "google", "microsoft", "azure", "digitalocean", "linode", "vultr", "ovh", "hetzner",
                          "alibaba", "aliyun", "tencent", "huawei cloud", "oracle", "cloudflare", "m247", "leaseweb", "choopa", "colo", "quadranet", "psychz", "datacamp", "akamai",
                          "fastly", "contabo", "scaleway", "ucloud", "kingsoft", "baidu", "bandwagon", "dmit", "cogent", "zenlayer", "gcore", "packet", "equinix", "internap", "tzulo", "sharktech"]
    static let isp = ["telecom", "unicom", "mobile", "broadband", "cable", "comcast", "verizon", "at&t", "spectrum", "charter", "cox ", "rogers", "bell ", "telus", "bt ", "virgin",
                      "vodafone", "orange", "telefonica", "deutsche telekom", "ntt", "kddi", "softbank", "kt corp", "sk broadband", "lg uplus", "chinanet", "china telecom",
                      "china unicom", "china mobile", "cmnet", "cernet", "singtel", "starhub", "pccw", "hkbn", "hgc", "hinet", "chunghwa", "fiber", "isp", "dsl", "communications"]

    public static func classify(holder: String) -> ASNKind {
        let h = holder.lowercased()
        // 先看机房类关键词：「Tencent Cloud」「Alibaba Cloud」同时可能含 telecom 之类的字，以机房为准
        if hosting.contains(where: { h.contains($0) }) { return .datacenter }
        if isp.contains(where: { h.contains($0) }) { return .residential }
        return .unknown
    }
}

// MARK: DNS over HTTPS（JSON 形式）

public enum DoHParser {
    /// `Answer[].data` 里按记录类型挑出要的，整理成和本机解析同一种写法
    public static func parse(_ data: Data, type: NetDNSType) -> DNSAnswer? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let status = obj["Status"] as? Int else { return nil }
        if status == 3 { return DNSAnswer(status: .nxdomain) }
        guard status == 0 else { return DNSAnswer(status: .failed) }
        let answers = (obj["Answer"] as? [[String: Any]]) ?? []
        let records = answers.filter { ($0["type"] as? Int) == type.code }.compactMap { $0["data"] as? String }.map { DNSText.normalize($0, type: type) }
        return DNSAnswer(records: DNSText.unique(records), status: records.isEmpty ? .noRecords : .ok)
    }
}

public enum DNSText {
    /// 名字小写去尾点、TXT 去引号、MX 写成「10 mail.example.com」
    public static func normalize(_ s: String, type: NetDNSType) -> String {
        switch type {
        case .a, .aaaa: return IPAddress(s)?.text ?? s
        case .cname, .ns: return name(s)
        case .mx:
            let parts = s.split(separator: " ", maxSplits: 1).map(String.init)
            return parts.count == 2 ? "\(parts[0]) \(name(parts[1]))" : s
        case .txt:
            var t = s.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("\""), t.hasSuffix("\""), t.count >= 2 { t = String(t.dropFirst().dropLast()) }
            return t.replacingOccurrences(of: "\" \"", with: "")
        }
    }

    static func name(_ s: String) -> String {
        var n = s.trimmingCharacters(in: .whitespaces).lowercased()
        while n.hasSuffix(".") { n.removeLast() }
        return n
    }

    static func unique(_ a: [String]) -> [String] {
        var seen = Set<String>(); return a.filter { seen.insert($0).inserted }
    }

    /// 本机解析器给的原始记录数据（dnssd 的 rdata）整理成文字。名字没有压缩（系统解析器给的是展开的）
    public static func decodeRData(_ d: [UInt8], type: NetDNSType) -> String? {
        switch type {
        case .a: return d.count == 4 ? IPAddress(bytes: d)?.text : nil
        case .aaaa: return d.count == 16 ? IPAddress(bytes: d)?.text : nil
        case .cname, .ns: return readName(d, at: 0)?.0
        case .mx:
            guard d.count > 3, let n = readName(d, at: 2) else { return nil }
            return "\(Int(d[0]) << 8 | Int(d[1])) \(n.0)"
        case .txt:
            var out = "", i = 0
            while i < d.count {
                let l = Int(d[i]); i += 1
                guard i + l <= d.count else { return nil }
                out += String(decoding: d[i..<(i + l)], as: UTF8.self); i += l
            }
            return out
        }
    }

    static func readName(_ d: [UInt8], at start: Int) -> (String, Int)? {
        var labels: [String] = [], i = start
        while i < d.count {
            let l = Int(d[i]); i += 1
            if l == 0 { return (labels.joined(separator: ".").lowercased(), i) }
            if l & 0xC0 != 0 || i + l > d.count { return nil }
            labels.append(String(decoding: d[i..<(i + l)], as: UTF8.self)); i += l
        }
        return nil
    }
}

// MARK: WHOIS（43 端口，RDAP 没有的后缀退到这里）

public enum WhoisParser {
    /// IANA 的回复里 `refer:` / `whois:` 那一行
    public static func referral(_ text: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) {
            let l = line.trimmingCharacters(in: .whitespaces)
            for key in ["refer:", "whois:"] where l.lowercased().hasPrefix(key) {
                let v = l.dropFirst(key.count).trimmingCharacters(in: .whitespaces)
                if !v.isEmpty { return v }
            }
        }
        return nil
    }

    private static func date(_ s: String) -> Date? {
        let t = s.trimmingCharacters(in: .whitespaces)
        if let d = NetDates.parseISO(t) { return d }
        let fmts = ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd", "dd-MMM-yyyy", "yyyy.MM.dd", "yyyy/MM/dd", "dd.MM.yyyy", "yyyy-MM-dd'T'HH:mm:ss"]
        for f in fmts {
            let df = DateFormatter(); df.locale = Locale(identifier: "en_US_POSIX"); df.timeZone = TimeZone(identifier: "UTC"); df.dateFormat = f
            if let d = df.date(from: t) { return d }
            if t.count > f.count, let d = df.date(from: String(t.prefix(f.count))) { return d }
        }
        return nil
    }

    public static func parse(_ text: String, name: String) -> DomainInfo? {
        var info = DomainInfo(name: name, source: .whois)
        var found = false
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].lowercased().trimmingCharacters(in: .whitespaces)
            let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !val.isEmpty else { continue }
            switch key {
            case "registrar", "sponsoring registrar": if info.registrar == nil { info.registrar = val; found = true }
            case "creation date", "created", "registration time", "registered on", "created date", "domain registration date": if info.registered == nil { info.registered = date(val); found = info.registered != nil || found }
            case "registry expiry date", "registrar registration expiration date", "expiration date", "expiration time", "expires", "expires on", "expiry date", "paid-till", "renewal date":
                if info.expires == nil { info.expires = date(val); found = info.expires != nil || found }
            case "updated date", "last updated", "last modified", "changed": if info.updated == nil { info.updated = date(val) }
            case "name server", "nameserver", "nserver", "name servers":
                let ns = String(val.split(separator: " ").first ?? "").lowercased()
                if !ns.isEmpty, !info.nameservers.contains(ns) { info.nameservers.append(ns); found = true }
            case "domain status", "status", "state": info.status.append(String(val.split(separator: " ").first ?? ""))
            case "registrant", "registrant name", "registrant organization": if val.uppercased().contains("REDACTED") || val.uppercased().contains("PRIVACY") { info.registrantHidden = true }
            default: break
            }
        }
        return found ? info : nil
    }

    /// 注册局说「没有这个域名」
    public static func isNotFound(_ text: String) -> Bool {
        let t = text.lowercased()
        return ["no match for", "not found", "no data found", "no entries found", "domain not found", "status: free", "is free", "available"].contains { t.contains($0) }
    }
}

// MARK: ping

public enum PingParser {
    public static func parse(_ output: String, error: String? = nil) -> PingResult {
        var sent = 0, received = 0
        var mn: Double?, avg: Double?, mx: Double?
        for raw in output.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            if line.contains("packets transmitted") {
                let nums = line.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
                if nums.count >= 2 { sent = nums[0]; received = nums[1] }
            } else if line.contains("min/avg/max") , let eq = line.firstIndex(of: "=") {
                let vals = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces).split(separator: " ").first.map { $0.split(separator: "/").compactMap { Double($0) } } ?? []
                if vals.count >= 3 { mn = vals[0]; avg = vals[1]; mx = vals[2] }
            }
        }
        var err = error
        if sent == 0, err == nil {
            let lower = output.lowercased()
            if lower.contains("cannot resolve") || lower.contains("unknown host") { err = "resolve" } else if lower.contains("sendto") || lower.contains("no route") { err = "route" } else { err = "failed" }
        }
        return PingResult(sent: sent, received: received, minMs: mn, avgMs: avg, maxMs: mx, error: err)
    }
}

// MARK: 证书（X.509 DER）

public enum CertParser {
    private struct TLV { var tag: UInt8; var start: Int; var end: Int; var next: Int }

    private static func read(_ d: [UInt8], _ i: Int) -> TLV? {
        guard i + 2 <= d.count else { return nil }
        let tag = d[i]
        var p = i + 1
        var len = Int(d[p]); p += 1
        if len & 0x80 != 0 {
            let n = len & 0x7f
            guard n > 0, n <= 4, p + n <= d.count else { return nil }
            len = 0
            for _ in 0..<n { len = len << 8 | Int(d[p]); p += 1 }
        }
        guard p + len <= d.count else { return nil }
        return TLV(tag: tag, start: p, end: p + len, next: p + len)
    }

    private static func children(_ d: [UInt8], _ t: TLV) -> [TLV] {
        var out: [TLV] = [], i = t.start
        while i < t.end, let c = read(d, i) { out.append(c); i = c.next }
        return out
    }

    private static func string(_ d: [UInt8], _ t: TLV) -> String {
        let bytes = Array(d[t.start..<t.end])
        if t.tag == 0x1e { // BMPString
            return String(decoding: stride(from: 0, to: bytes.count - 1, by: 2).map { UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1]) }, as: UTF16.self)
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func time(_ d: [UInt8], _ t: TLV) -> Date? {
        let s = String(decoding: d[t.start..<t.end], as: UTF8.self)
        var digits = s.filter(\.isNumber)
        if t.tag == 0x17 { // UTCTime YYMMDDHHMMSS
            guard digits.count >= 12 else { return nil }
            let yy = Int(digits.prefix(2)) ?? 0
            digits = (yy < 50 ? "20" : "19") + digits
        }
        guard digits.count >= 14 else { return nil }
        var c = DateComponents(); c.timeZone = TimeZone(identifier: "UTC")
        let n = Array(digits.prefix(14)).map { Int(String($0)) ?? 0 }
        c.year = n[0] * 1000 + n[1] * 100 + n[2] * 10 + n[3]; c.month = n[4] * 10 + n[5]; c.day = n[6] * 10 + n[7]
        c.hour = n[8] * 10 + n[9]; c.minute = n[10] * 10 + n[11]; c.second = n[12] * 10 + n[13]
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        return cal.date(from: c)
    }

    /// Name（一串 RDN）里取 CN；没有 CN 取 O
    private static func nameText(_ d: [UInt8], _ name: TLV) -> String {
        var cn: String?, org: String?
        for rdn in children(d, name) {
            for atv in children(d, rdn) {
                let parts = children(d, atv)
                guard parts.count == 2, parts[0].tag == 0x06 else { continue }
                let oid = Array(d[parts[0].start..<parts[0].end])
                if oid == [0x55, 0x04, 0x03] { cn = string(d, parts[1]) } else if oid == [0x55, 0x04, 0x0a] { org = string(d, parts[1]) }
            }
        }
        return cn ?? org ?? ""
    }

    public struct Parsed: Equatable, Sendable {
        public var subject: String, issuer: String, notBefore: Date, notAfter: Date, sans: [String]
    }

    public static func parse(_ der: [UInt8]) -> Parsed? {
        guard let cert = read(der, 0), cert.tag == 0x30, let tbs = children(der, cert).first, tbs.tag == 0x30 else { return nil }
        var f = children(der, tbs)
        if let first = f.first, first.tag == 0xa0 { f.removeFirst() }          // 版本号
        guard f.count >= 6 else { return nil }                                   // 序号、签名算法、颁发者、有效期、主体、公钥
        let validity = children(der, f[3])
        guard validity.count == 2, let nb = time(der, validity[0]), let na = time(der, validity[1]) else { return nil }
        var sans: [String] = []
        if let ext = f.first(where: { $0.tag == 0xa3 }), let seq = children(der, ext).first {
            for e in children(der, seq) {
                let parts = children(der, e)
                guard let oid = parts.first, Array(der[oid.start..<oid.end]) == [0x55, 0x1d, 0x11], let value = parts.last, value.tag == 0x04, let names = read(der, value.start) else { continue }
                for g in children(der, names) {
                    if g.tag == 0x82 { sans.append(String(decoding: der[g.start..<g.end], as: UTF8.self).lowercased()) }
                    else if g.tag == 0x87, let ip = IPAddress(bytes: Array(der[g.start..<g.end])) { sans.append(ip.text) }
                }
            }
        }
        return Parsed(subject: nameText(der, f[4]), issuer: nameText(der, f[2]), notBefore: nb, notAfter: na, sans: sans)
    }
}
