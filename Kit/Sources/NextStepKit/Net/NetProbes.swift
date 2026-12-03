import Foundation
import Network
import Security
import dnssd
import Darwin

// 0.44.0（卡 46）网络小工具：真后端的第二半——只在这一个文件里碰本机网络栈。
//   本机地址      getifaddrs
//   本机解析      系统解析器（DNSServiceQueryRecord，和别的 App 看到的是同一个答案，代理改写、假 IP 都看得见）
//   证书          NWConnection + TLS，验证回调里只读证书链、不做信任判断
//   端口          NWConnection TCP，超时 5 秒
//   HTTP          NWConnection 手写的 HEAD 请求，自己跟随跳转（最多 6 跳），记每一跳的耗时
//   ping          /sbin/ping（ping6），-c 4，总超时 10 秒
//   WHOIS         43 端口（IANA 问出该问谁，再问那一家）；只在 RDAP 没有的后缀 / RDAP 查不到时用
// 这些都不是「取数据」，是对用户指定的主机做一次探测，所以不走 DataSourceClient；也没有 URLSession、没有 Timer（超时用 DispatchQueue.asyncAfter 的一次性任务）。
// foundation_guard 规则 19 把 NWConnection / Process / dnssd 限定在这个文件里。

public enum WhoisOutcome: Equatable, Sendable { case found(DomainInfo), notFound, unsupported, failed }

public struct NetProbes: Sendable {
    public init() {}

    // MARK: 本机地址

    public func localAddresses() -> [LocalAddress] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        var out: [LocalAddress] = []
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = p {
            defer { p = cur.pointee.ifa_next }
            let flags = Int32(cur.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0, let sa = cur.pointee.ifa_addr else { continue }
            let name = String(cString: cur.pointee.ifa_name)
            var ip: IPAddress?
            if sa.pointee.sa_family == UInt8(AF_INET) {
                ip = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { sin in withUnsafeBytes(of: sin.pointee.sin_addr) { IPAddress(bytes: Array($0)) } }
            } else if sa.pointee.sa_family == UInt8(AF_INET6) {
                ip = sa.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { sin in withUnsafeBytes(of: sin.pointee.sin6_addr) { IPAddress(bytes: Array($0)) } }
            }
            guard let a = ip, IPClassifier.scope(of: a) != .linkLocal else { continue }
            out.append(LocalAddress(interface: name, address: a))
        }
        return out
    }

    // MARK: 本机解析（系统解析器）

    private final class DNSQuery: @unchecked Sendable {
        let queue = DispatchQueue(label: "dev.local.zapthen.net.dns")
        var ref: DNSServiceRef?
        var records: [[UInt8]] = []
        var rrtype: UInt16 = 0
        var finished = false
        var cont: CheckedContinuation<(records: [[UInt8]], status: DNSAnswer.Status), Never>?

        func finish(_ status: DNSAnswer.Status) {
            guard !finished else { return }
            finished = true
            if let r = ref { DNSServiceRefDeallocate(r); ref = nil }
            cont?.resume(returning: (records, status)); cont = nil
        }
    }

    private static let dnsCallback: DNSServiceQueryRecordReply = { _, flags, _, err, _, rrtype, _, rdlen, rdata, _, ctx in
        guard let ctx else { return }
        let q = Unmanaged<DNSQuery>.fromOpaque(ctx).takeUnretainedValue()
        if q.finished { return }
        if err == 0 {
            if flags & 0x2 != 0, rrtype == q.rrtype, let rdata {                       // Add
                q.records.append(Array(UnsafeBufferPointer(start: rdata.assumingMemoryBound(to: UInt8.self), count: Int(rdlen))))
            }
            if flags & 0x1 == 0 {                                                        // 没有 MoreComing：稍等一下收尾，免得漏掉紧跟着的记录
                q.queue.asyncAfter(deadline: .now() + 0.12) { q.finish(q.records.isEmpty ? .noRecords : .ok) }
            }
        } else if err == -65554 {                                                        // NoSuchRecord：这个名字没有这类记录
            q.queue.async { if q.records.isEmpty { q.finish(.noRecords) } }
        } else {
            q.queue.async { q.finish(.failed) }
        }
    }

    private func query(_ name: String, rrtype: UInt16, timeout: TimeInterval = 4) async -> (records: [[UInt8]], status: DNSAnswer.Status) {
        let q = DNSQuery()
        q.rrtype = rrtype
        return await withCheckedContinuation { cont in
            q.queue.async {
                q.cont = cont
                let ctx = Unmanaged.passUnretained(q).toOpaque()
                var ref: DNSServiceRef?
                let err = DNSServiceQueryRecord(&ref, 0x1000 /* ReturnIntermediates */, 0, name, rrtype, 1, Self.dnsCallback, ctx)
                guard err == 0, let ref else { q.finish(.failed); return }
                q.ref = ref
                DNSServiceSetDispatchQueue(ref, q.queue)
                q.queue.asyncAfter(deadline: .now() + timeout) { q.finish(q.records.isEmpty ? .failed : .ok) }
            }
        }
    }

    public func resolveLocal(_ host: String, _ type: NetDNSType) async -> DNSAnswer {
        let r = await query(host, rrtype: UInt16(type.code))
        let recs = DNSText.unique(r.records.compactMap { DNSText.decodeRData($0, type: type) }.map { DNSText.normalize($0, type: type) })
        if r.status == .ok, recs.isEmpty { return DNSAnswer(status: .noRecords) }
        return DNSAnswer(records: recs, status: recs.isEmpty ? r.status : .ok)
    }

    public func reverseDNS(_ ip: IPAddress) async -> [String] {
        let r = await query(ip.reverseName, rrtype: 12, timeout: 3)
        return DNSText.unique(r.records.compactMap { DNSText.readName($0, at: 0)?.0 })
    }

    // MARK: 一条 TCP / TLS 连接的最小封装

    private final class Conn: @unchecked Sendable {
        let c: NWConnection
        private let lock = NSLock()
        private var done = false
        private var cont: CheckedContinuation<NWError?, Never>?
        init(_ c: NWConnection) { self.c = c }

        /// 等到 ready（nil）或失败（错误）。超时由调用方的 `timeout` 管
        func connect(timeout: TimeInterval, queue: DispatchQueue) async -> NWError? {
            await withCheckedContinuation { (k: CheckedContinuation<NWError?, Never>) in
                lock.lock(); cont = k; lock.unlock()
                c.stateUpdateHandler = { [weak self] st in
                    switch st {
                    case .ready: self?.finish(nil)
                    case .failed(let e): self?.finish(e)
                    case .waiting(let e): self?.finish(e)          // 没路由 / 被拒绝：不等系统一直重试，直接算失败
                    case .cancelled: self?.finish(NWError.posix(.ECANCELED))
                    default: break
                    }
                }
                c.start(queue: queue)
                queue.asyncAfter(deadline: .now() + timeout) { [weak self] in self?.finish(NWError.posix(.ETIMEDOUT)) }
            }
        }

        private func finish(_ e: NWError?) {
            lock.lock()
            guard !done, let k = cont else { lock.unlock(); return }
            done = true; cont = nil
            lock.unlock()
            k.resume(returning: e)
        }

        func send(_ data: Data) async {
            await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in
                c.send(content: data, completion: .contentProcessed { _ in k.resume() })
            }
        }

        func receive(max: Int = 65536) async -> (Data?, Bool) {
            await withCheckedContinuation { (k: CheckedContinuation<(Data?, Bool), Never>) in
                c.receive(minimumIncompleteLength: 1, maximumLength: max) { data, _, isComplete, error in
                    k.resume(returning: (data, isComplete || error != nil))
                }
            }
        }
    }

    private static func describe(_ e: NWError) -> String {
        switch e {
        case .posix(let c):
            switch c {
            case .ECONNREFUSED: return "refused"
            case .ETIMEDOUT: return "timeout"
            case .ENETUNREACH, .EHOSTUNREACH, .ENETDOWN: return "unreachable"
            default: return "failed"
            }
        case .dns: return "resolve"
        case .tls: return "tls"
        default: return "failed"
        }
    }

    private static let netQueue = DispatchQueue(label: "dev.local.zapthen.net.conn")

    // MARK: 端口

    public func tcp(host: String, port: Int) async -> PortResult {
        guard let p = NWEndpoint.Port(rawValue: UInt16(port)) else { return PortResult(open: false, error: "failed") }
        let conn = Conn(NWConnection(host: NWEndpoint.Host(host), port: p, using: .tcp))
        let t0 = Date()
        let err = await conn.connect(timeout: 5, queue: Self.netQueue)
        conn.c.cancel()
        if let err { return PortResult(open: false, error: Self.describe(err)) }
        return PortResult(open: true, ms: Date().timeIntervalSince(t0) * 1000)
    }

    // MARK: 证书

    private final class ChainBox: @unchecked Sendable {
        private let lock = NSLock()
        private var chain: [[UInt8]] = []
        func set(_ c: [[UInt8]]) { lock.lock(); chain = c; lock.unlock() }
        var value: [[UInt8]] { lock.lock(); defer { lock.unlock() }; return chain }
    }

    public func certificate(host: String, port: Int) async -> CertResult {
        guard let p = NWEndpoint.Port(rawValue: UInt16(port)) else { return .failed("failed") }
        let box = ChainBox()
        let tls = NWProtocolTLS.Options()
        if IPAddress(host) == nil { sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, host) }
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { metadata, _, complete in
            var certs: [[UInt8]] = []
            _ = sec_protocol_metadata_access_peer_certificate_chain(metadata) { sc in
                let ref = sec_certificate_copy_ref(sc).takeRetainedValue()
                certs.append(Array(SecCertificateCopyData(ref) as Data))
            }
            box.set(certs)
            complete(true)                          // 只读证书链，信任与否不在这里判断（过期、域名不符由界面照实标红）
        }, Self.netQueue)
        let conn = Conn(NWConnection(host: NWEndpoint.Host(host), port: p, using: NWParameters(tls: tls, tcp: NWProtocolTCP.Options())))
        let err = await conn.connect(timeout: 8, queue: Self.netQueue)
        conn.c.cancel()
        let chain = box.value
        if let leaf = chain.first, let parsed = CertParser.parse(leaf) {
            let names = parsed.sans.isEmpty ? (parsed.subject.isEmpty ? [] : [parsed.subject.lowercased()]) : parsed.sans
            return .ok(CertInfo(host: host, subject: parsed.subject, issuer: parsed.issuer, notBefore: parsed.notBefore, notAfter: parsed.notAfter, names: names, chainCount: chain.count))
        }
        return .failed(err.map(Self.describe) ?? "failed")
    }

    // MARK: HTTP HEAD

    static let keyHeaders = ["server", "content-type", "content-length", "content-encoding", "cache-control", "strict-transport-security", "via", "x-powered-by"]

    public func http(_ url: URL) async -> HTTPResult {
        var current = url
        var hops: [HTTPHop] = []
        var lastHeaders: [String: String] = [:]
        for _ in 0..<6 {
            guard let host = current.host, let scheme = current.scheme?.lowercased() else { return HTTPResult(hops: hops, error: "failed") }
            let tls = scheme == "https"
            guard let p = NWEndpoint.Port(rawValue: UInt16(current.port ?? (tls ? 443 : 80))) else { return HTTPResult(hops: hops, error: "failed") }
            let conn = Conn(NWConnection(host: NWEndpoint.Host(host), port: p, using: tls ? .tls : .tcp))
            let t0 = Date()
            if let err = await conn.connect(timeout: 8, queue: Self.netQueue) {
                conn.c.cancel()
                return HTTPResult(hops: hops, error: Self.describe(err))
            }
            var path = current.path.isEmpty ? "/" : current.path
            if let q = current.query { path += "?" + q }
            let hostHeader = current.port.map { "\(host):\($0)" } ?? host
            // 明文 http 时 Network.framework 会让系统 HTTP 代理接手（用了代理软件的 Mac 上很常见），代理只认绝对形式的请求行；直连的服务器也都接受它
            let target = tls ? path : (URL(string: current.absoluteString.components(separatedBy: "#")[0])?.absoluteString ?? path)
            let req = "HEAD \(target) HTTP/1.1\r\nHost: \(hostHeader)\r\nUser-Agent: Zapthen\r\nAccept: */*\r\nConnection: close\r\n\r\n"
            await conn.send(Data(req.utf8))
            var buf = Data()
            let deadline = Date().addingTimeInterval(8)
            while buf.range(of: Data("\r\n\r\n".utf8)) == nil, buf.count < 65536, Date() < deadline {
                let (d, end) = await conn.receive()
                if let d { buf.append(d) }
                if end { break }
            }
            conn.c.cancel()
            guard let parsed = Self.parseHead(buf) else { return HTTPResult(hops: hops, error: "badresponse") }
            let ms = Date().timeIntervalSince(t0) * 1000
            hops.append(HTTPHop(url: current.absoluteString, status: parsed.status, ms: ms, location: parsed.headers["location"]))
            lastHeaders = parsed.headers
            if (301...308).contains(parsed.status), parsed.status != 304, let loc = parsed.headers["location"], let next = URL(string: loc, relativeTo: current)?.absoluteURL, next.scheme?.hasPrefix("http") == true {
                current = next
                continue
            }
            break
        }
        let shown = Self.keyHeaders.compactMap { k in lastHeaders[k].map { (name: k, value: String($0.prefix(200))) } }
        return HTTPResult(hops: hops, headers: shown)
    }

    static func parseHead(_ data: Data) -> (status: Int, headers: [String: String])? {
        guard let r = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[..<r.lowerBound], as: UTF8.self)
        let lines = head.components(separatedBy: "\r\n")
        guard let first = lines.first, first.hasPrefix("HTTP/"), let status = first.split(separator: " ").dropFirst().first.flatMap({ Int($0) }) else { return nil }
        var headers: [String: String] = [:]
        for l in lines.dropFirst() {
            guard let c = l.firstIndex(of: ":") else { continue }
            let k = l[..<c].lowercased(), v = l[l.index(after: c)...].trimmingCharacters(in: .whitespaces)
            headers[k] = headers[k].map { $0 + ", " + v } ?? v
        }
        return (status, headers)
    }

    // MARK: ping

    public func ping(_ host: String) async -> PingResult {
        guard NetHost.hostOrIP(host) != nil, !host.hasPrefix("-") else { return PingResult(sent: 0, received: 0, error: "failed") }
        let v6 = IPAddress(host)?.family == .v6
        return await withCheckedContinuation { (k: CheckedContinuation<PingResult, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: v6 ? "/sbin/ping6" : "/sbin/ping")
                proc.arguments = v6 ? ["-c", "4", "-n", host] : ["-c", "4", "-n", "-t", "10", host]
                let pipe = Pipe()
                proc.standardOutput = pipe; proc.standardError = pipe
                do { try proc.run() } catch { k.resume(returning: PingResult(sent: 0, received: 0, error: "failed")); return }
                let killer = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 12, execute: killer)
                let out = pipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit(); killer.cancel()
                k.resume(returning: PingParser.parse(String(decoding: out, as: UTF8.self)))
            }
        }
    }

    // MARK: WHOIS

    private func whoisQuery(server: String, query: String) async -> String? {
        guard let p = NWEndpoint.Port(rawValue: 43) else { return nil }
        let conn = Conn(NWConnection(host: NWEndpoint.Host(server), port: p, using: .tcp))
        if await conn.connect(timeout: 6, queue: Self.netQueue) != nil { conn.c.cancel(); return nil }
        await conn.send(Data((query + "\r\n").utf8))
        var buf = Data()
        let deadline = Date().addingTimeInterval(8)
        while buf.count < 65536, Date() < deadline {
            let (d, end) = await conn.receive()
            if let d { buf.append(d) }
            if end { break }
        }
        conn.c.cancel()
        return buf.isEmpty ? nil : String(decoding: buf, as: UTF8.self)
    }

    public func whois(_ name: String) async -> WhoisOutcome {
        guard let tld = name.split(separator: ".").last.map(String.init), let iana = await whoisQuery(server: "whois.iana.org", query: tld) else { return .failed }
        guard let server = WhoisParser.referral(iana) else { return .unsupported }
        guard let text = await whoisQuery(server: server, query: name) else { return .failed }
        if let info = WhoisParser.parse(text, name: name) { return .found(info) }
        return WhoisParser.isNotFound(text) ? .notFound : .failed
    }
}
