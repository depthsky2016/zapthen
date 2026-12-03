import Foundation
import Darwin

// 0.44.0（卡 46）网络小工具：纯逻辑一层——IP 地址解析与归类、子网计算、反查名、主机名整理。
// 这里没有任何联网和系统调用（除了 inet_pton / inet_ntop 这两个纯格式转换），所有函数单测直接测，不碰网络。

// MARK: IP 地址

public struct IPAddress: Hashable, Sendable {
    public enum Family: String, Sendable { case v4, v6 }

    /// 4 或 16 字节，网络序
    public let bytes: [UInt8]

    public var family: Family { bytes.count == 4 ? .v4 : .v6 }

    public init?(bytes: [UInt8]) {
        guard bytes.count == 4 || bytes.count == 16 else { return nil }
        self.bytes = bytes
    }

    /// 认 IPv4 点分十进制、IPv6（含压缩写法、方括号、`%en0` 这种区域后缀）。其它一律 nil
    public init?(_ raw: String) {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("["), s.hasSuffix("]") { s = String(s.dropFirst().dropLast()) }
        if let pct = s.firstIndex(of: "%") { s = String(s[..<pct]) }
        guard !s.isEmpty, s.count <= 45 else { return nil }
        var v4 = in_addr()
        if inet_pton(AF_INET, s, &v4) == 1 {
            self.bytes = withUnsafeBytes(of: &v4) { Array($0) }
            return
        }
        var v6 = in6_addr()
        if s.contains(":"), inet_pton(AF_INET6, s, &v6) == 1 {
            self.bytes = withUnsafeBytes(of: &v6) { Array($0) }
            return
        }
        return nil
    }

    /// 规范写法（IPv6 用压缩写法）
    public var text: String {
        var buf = [CChar](repeating: 0, count: 64)
        if family == .v4 {
            var a = in_addr(); withUnsafeMutableBytes(of: &a) { $0.copyBytes(from: bytes) }
            inet_ntop(AF_INET, &a, &buf, 64)
        } else {
            var a = in6_addr(); withUnsafeMutableBytes(of: &a) { $0.copyBytes(from: bytes) }
            inet_ntop(AF_INET6, &a, &buf, 64)
        }
        return String(cString: buf)
    }

    /// `::ffff:1.2.3.4` 这种映射地址里的 IPv4；不是映射地址 = nil
    public var mappedV4: IPAddress? {
        guard family == .v6, bytes[0..<10].allSatisfy({ $0 == 0 }), bytes[10] == 0xff, bytes[11] == 0xff else { return nil }
        return IPAddress(bytes: Array(bytes[12..<16]))
    }

    /// 反向解析用的名字：`4.3.2.1.in-addr.arpa` / 32 个半字节倒写 + `ip6.arpa`
    public var reverseName: String {
        if family == .v4 { return bytes.reversed().map(String.init).joined(separator: ".") + ".in-addr.arpa" }
        let nibbles = bytes.flatMap { [String($0 >> 4, radix: 16), String($0 & 0xf, radix: 16)] }
        return nibbles.reversed().joined(separator: ".") + ".ip6.arpa"
    }

    /// 前 n 位是否相同
    public func hasPrefix(of other: IPAddress, bits: Int) -> Bool {
        guard family == other.family, bits >= 0, bits <= bytes.count * 8 else { return false }
        let full = bits / 8, rest = bits % 8
        if full > 0, Array(bytes[0..<full]) != Array(other.bytes[0..<full]) { return false }
        if rest > 0 {
            let mask = UInt8(truncatingIfNeeded: 0xff << (8 - rest))
            return bytes[full] & mask == other.bytes[full] & mask
        }
        return true
    }
}

// MARK: 归类

/// 一个地址属于哪一类。判断「要不要联网查」就看它：只有 `.publicNet` 才值得发给外面的归属查询服务
public enum IPScope: String, Sendable, CaseIterable {
    case unspecified, loopback, linkLocal, privateNet, sharedCGNAT, benchmark, documentation, multicast, broadcast, reserved, publicNet

    public var isPublic: Bool { self == .publicNet }

    /// 一句人话（本机 / 保留地址不联网，直接说明）
    public var explanation: String {
        switch self {
        case .unspecified: L("未指定地址（0.0.0.0 / ::），不是一个具体的主机")
        case .loopback: L("本机回环地址，只在这台 Mac 自己里面用")
        case .linkLocal: L("链路本地地址，只在同一个局域网段里有效")
        case .privateNet: L("内网地址（私有地址），不在公网上出现")
        case .sharedCGNAT: L("运营商级 NAT 的共享地址（100.64.0.0/10），常见于宽带共用出口或虚拟专网")
        case .benchmark: L("基准测试保留段（198.18.0.0/15），代理软件常拿它当「假 IP」")
        case .documentation: L("文档示例地址，写文章用的，不会指向真实主机")
        case .multicast: L("多播地址，一对多发送用的")
        case .broadcast: L("广播地址")
        case .reserved: L("保留地址，没有分配给任何网络")
        case .publicNet: L("公网地址")
        }
    }
}

public enum IPClassifier {
    private static func v4(_ s: String) -> IPAddress { IPAddress(s)! }

    public static func scope(of ip: IPAddress) -> IPScope {
        if let m = ip.mappedV4 { return scope(of: m) }
        if ip.family == .v4 {
            let b = ip.bytes
            if b == [0, 0, 0, 0] { return .unspecified }
            if b == [255, 255, 255, 255] { return .broadcast }
            if b[0] == 127 { return .loopback }
            if b[0] == 10 { return .privateNet }
            if b[0] == 172, (16...31).contains(b[1]) { return .privateNet }
            if b[0] == 192, b[1] == 168 { return .privateNet }
            if b[0] == 169, b[1] == 254 { return .linkLocal }
            if b[0] == 100, (64...127).contains(b[1]) { return .sharedCGNAT }
            if b[0] == 198, (18...19).contains(b[1]) { return .benchmark }
            if (b[0] == 192 && b[1] == 0 && b[2] == 2) || (b[0] == 198 && b[1] == 51 && b[2] == 100) || (b[0] == 203 && b[1] == 0 && b[2] == 113) { return .documentation }
            if (224...239).contains(b[0]) { return .multicast }
            if b[0] == 0 { return .reserved }
            if b[0] >= 240 { return .reserved }
            if b[0] == 192, b[1] == 0, b[2] == 0 { return .reserved }          // 192.0.0.0/24 IETF 协议分配
            if b[0] == 192, b[1] == 88, b[2] == 99 { return .reserved }         // 6to4 中继（已弃用）
            return .publicNet
        }
        let b = ip.bytes
        if b.allSatisfy({ $0 == 0 }) { return .unspecified }
        if b[0..<15].allSatisfy({ $0 == 0 }), b[15] == 1 { return .loopback }
        if b[0] == 0xfe, b[1] & 0xc0 == 0x80 { return .linkLocal }               // fe80::/10
        if b[0] & 0xfe == 0xfc { return .privateNet }                              // fc00::/7 唯一本地地址
        if b[0] == 0xff { return .multicast }
        if b[0] == 0x20, b[1] == 0x01, b[2] == 0x0d, b[3] == 0xb8 { return .documentation }   // 2001:db8::/32
        if b[0] == 0x20, b[1] == 0x01, b[2] == 0x00, b[3] == 0x00 { return .reserved }          // Teredo
        if b[0..<8] == [0, 0, 0, 0, 0, 0, 0, 0] { return .reserved }              // ::/8 里其余的
        if b[0] & 0xe0 == 0x20 { return .publicNet }                               // 2000::/3 全球单播
        return .reserved
    }

    /// 判断一行是不是「本机解析到了代理的内部地址段（198.18.0.0/15）」
    public static func isProxyFake(_ ip: IPAddress) -> Bool { scope(of: ip) == .benchmark }
}

// MARK: 子网计算

public struct Subnet: Equatable, Sendable {
    public let address: IPAddress
    public let prefix: Int

    public var family: IPAddress.Family { address.family }
    public var totalBits: Int { address.bytes.count * 8 }

    /// 「192.168.1.0/24」「2001:db8::/32」。前缀越界、地址不合法 = nil
    public init?(_ raw: String) {
        let parts = raw.trimmingCharacters(in: .whitespaces).split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let ip = IPAddress(String(parts[0])), let p = Int(parts[1]), p >= 0, p <= ip.bytes.count * 8 else { return nil }
        self.address = ip; self.prefix = p
    }

    private func masked(_ keepNetwork: Bool) -> [UInt8] {
        var out = address.bytes
        for i in 0..<out.count {
            let bitsBefore = i * 8
            let keep = max(0, min(8, prefix - bitsBefore))
            let mask = keep == 8 ? UInt8(0xff) : (keep == 0 ? 0 : UInt8(truncatingIfNeeded: 0xff << (8 - keep)))
            out[i] = keepNetwork ? (out[i] & mask) : (out[i] | ~mask)
        }
        return out
    }

    public var network: IPAddress { IPAddress(bytes: masked(true))! }
    /// IPv4 的广播地址 / IPv6 的最后一个地址
    public var last: IPAddress { IPAddress(bytes: masked(false))! }

    /// 子网掩码（IPv4 点分；IPv6 没有这个写法）
    public var mask: String? {
        guard family == .v4 else { return nil }
        let m: UInt32 = prefix == 0 ? 0 : UInt32.max << UInt32(32 - prefix)
        return [24, 16, 8, 0].map { String((m >> UInt32($0)) & 0xff) }.joined(separator: ".")
    }

    public var wildcard: String? {
        guard family == .v4 else { return nil }
        let m: UInt32 = prefix == 0 ? 0 : UInt32.max << UInt32(32 - prefix)
        let w = ~m
        return [24, 16, 8, 0].map { String((w >> UInt32($0)) & 0xff) }.joined(separator: ".")
    }

    /// 全部地址数。IPv6 /64 以上用 2^k 表示
    public var totalAddresses: UInt128? {
        let hostBits = totalBits - prefix
        if hostBits >= 128 { return nil }
        return UInt128(1) << UInt128(hostBits)
    }

    /// 可用主机数。/31（点到点）两个都能用，/32 只有它自己；其余扣掉网络地址和广播地址（IPv6 没有广播，只扣子网路由器任播地址，这里按全部算）
    public var usableHosts: UInt128? {
        guard let total = totalAddresses else { return nil }
        if family == .v6 { return total }
        if prefix >= 32 { return 1 }
        if prefix == 31 { return 2 }
        return total - 2
    }

    public var firstUsable: IPAddress {
        guard family == .v4, prefix < 31 else { return network }
        return Self.plusOne(network)
    }

    public var lastUsable: IPAddress {
        guard family == .v4, prefix < 31 else { return last }
        return Self.minusOne(last)
    }

    private static func plusOne(_ ip: IPAddress) -> IPAddress {
        var b = ip.bytes
        var i = b.count - 1
        while i >= 0 { if b[i] == 255 { b[i] = 0; i -= 1 } else { b[i] += 1; break } }
        return IPAddress(bytes: b)!
    }

    private static func minusOne(_ ip: IPAddress) -> IPAddress {
        var b = ip.bytes
        var i = b.count - 1
        while i >= 0 { if b[i] == 0 { b[i] = 255; i -= 1 } else { b[i] -= 1; break } }
        return IPAddress(bytes: b)!
    }

    public func contains(_ ip: IPAddress) -> Bool { ip.hasPrefix(of: address, bits: prefix) }

    /// 「254」「16,777,214」「2^64」。数太大的 IPv6 用幂写法
    public static func countText(_ n: UInt128?, hostBits: Int) -> String {
        guard let n else { return "2^\(hostBits)" }
        if hostBits >= 64 { return "2^\(hostBits)" }
        let f = NumberFormatter(); f.numberStyle = .decimal; f.groupingSeparator = ","; f.usesGroupingSeparator = true
        return f.string(from: NSNumber(value: UInt64(clamping: n))) ?? String(n)
    }
}

// MARK: 主机名整理

public enum NetHost {
    /// 域名（至少两段，最后一段有字母）。接受网址、带端口、带路径、中文域名（转成 punycode）。不是域名 = nil
    public static func domain(_ raw: String) -> String? {
        guard let h = extractHost(raw), IPAddress(h) == nil else { return nil }
        let labels = h.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ validLabel($0) }), let tld = labels.last, tld.contains(where: { $0.isLetter }), tld.count >= 2 else { return nil }
        return h
    }

    /// ping / 端口用的主机：域名、IP、局域网里的单段名字（router、localhost）。不认带空格、带斜杠的
    public static func hostOrIP(_ raw: String) -> String? {
        guard let h = extractHost(raw) else { return nil }
        if let ip = IPAddress(h) { return ip.text }
        let labels = h.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.allSatisfy({ validLabel($0) }) else { return nil }
        return h
    }

    /// 端口：1…65535
    public static func port(_ raw: String) -> Int? {
        guard let p = Int(raw.trimmingCharacters(in: .whitespaces)), (1...65535).contains(p) else { return nil }
        return p
    }

    /// 从「example.com」「https://example.com:8443/a?b」「user@host」「[::1]:80」里取出主机部分（小写，IDN 转 punycode，去尾点）
    static func extractHost(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, s.count <= 300, !s.contains(" ") else { return nil }
        if let r = s.range(of: "://") { s = String(s[r.upperBound...]) }
        if let i = s.firstIndex(where: { "/?#".contains($0) }) { s = String(s[..<i]) }
        if let at = s.lastIndex(of: "@") { s = String(s[s.index(after: at)...]) }
        if s.hasPrefix("[") {
            guard let close = s.firstIndex(of: "]") else { return nil }
            return String(s[s.index(after: s.startIndex)..<close])
        }
        if s.filter({ $0 == ":" }).count == 1, let c = s.firstIndex(of: ":") { s = String(s[..<c]) }          // 去端口（IPv6 多个冒号不动）
        while s.hasSuffix(".") { s.removeLast() }
        guard !s.isEmpty, !s.hasPrefix("-"), !s.hasPrefix(".") else { return nil }
        s = s.lowercased()
        if s.unicodeScalars.contains(where: { $0.value > 127 }) {
            guard let ascii = URLComponents(string: "http://" + s)?.encodedHost?.lowercased(), !ascii.isEmpty else { return nil }
            return ascii
        }
        return s
    }

    private static func validLabel(_ l: Substring) -> Bool {
        guard !l.isEmpty, l.count <= 63, !l.hasPrefix("-"), !l.hasSuffix("-") else { return false }
        return l.unicodeScalars.allSatisfy { ($0.value >= 0x61 && $0.value <= 0x7a) || ($0.value >= 0x30 && $0.value <= 0x39) || $0 == "-" || $0 == "_" }
    }

    /// 网址（http 查询用）：没写协议补 https；只认 http / https；取不出主机 = nil
    public static func url(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.contains(" ") else { return nil }
        if !s.contains("://") { s = "https://" + s }
        guard let u = URL(string: s) ?? URL(string: s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""),
              let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https", let host = u.host, hostOrIP(host) != nil else { return nil }
        return u
    }
}
