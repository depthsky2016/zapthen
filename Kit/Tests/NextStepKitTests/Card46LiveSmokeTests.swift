import XCTest
@testable import NextStepKit

/// 真探针烟测：默认跳过（单测不联网）。只在设置 NET_LIVE=1 时手动跑，只查 example.com 和文档保留地址（192.0.2.0/24）。
final class Card46LiveSmokeTests: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["NET_LIVE"] == "1", "真探针烟测只在 NET_LIVE=1 时手动跑")
    }

    func testLiveProbesAgainstExampleCom() async throws {
        let p = NetProbes()
        XCTAssertFalse(p.localAddresses().isEmpty)
        let local = await p.resolveLocal("example.com", .a); print("LOCAL A", local)
        XCTAssertTrue(local.answered)
        let txt = await p.resolveLocal("example.com", .txt); print("LOCAL TXT", txt)
        let mx = await p.resolveLocal("example.com", .mx); print("LOCAL MX", mx)
        let ns = await p.resolveLocal("example.com", .ns); print("LOCAL NS", ns)
        let nx = await p.resolveLocal("nonexistent-zapthen-probe.example.com", .a); print("LOCAL NX", nx)
        let ptr = await p.reverseDNS(IPAddress("192.0.2.1")!); print("PTR", ptr)
        let c = await p.certificate(host: "example.com", port: 443); print("CERT", c)
        if case .ok(let info) = c { XCTAssertTrue(info.hostMatches) } else { XCTFail("no cert") }
        let t = await p.tcp(host: "example.com", port: 443); print("TCP", t); XCTAssertTrue(t.open)
        let closed = await p.tcp(host: "example.com", port: 81); print("TCP closed", closed)
        let h = await p.http(URL(string: "http://example.com")!); print("HTTP", h); XCTAssertNotNil(h.finalStatus)
        let pg = await p.ping("example.com"); print("PING", pg); XCTAssertEqual(pg.sent, 4)
        let w = await p.whois("example.com"); print("WHOIS", w)
        let bad = await p.ping("nonexistent-zapthen-probe.invalid"); print("PING BAD", bad)
        let data = LiveNetData()
        let dom = await data.rdapDomain("example.com"); print("RDAP", dom)
        let my = await data.publicIP(); XCTAssertNotNil(my)
        let doh = await data.resolvePublic("example.com", .a, via: .alidns); print("DOH", doh)
    }
}
