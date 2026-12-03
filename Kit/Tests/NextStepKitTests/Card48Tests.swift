import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 卡 48：专属图标全套 + 网页行网站图标
@MainActor
final class Card48Tests: XCTestCase {
    // MARK: 图标

    private func csvIDs() throws -> [String] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("icons-src/icons.csv")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path), "读 monorepo 的 icons-src/icons.csv，公开仓库不带，跳过")
        let text = try String(contentsOf: url, encoding: .utf8)
        return text.components(separatedBy: .newlines).filter { !$0.isEmpty }.dropFirst().map { String($0.split(separator: ",", omittingEmptySubsequences: false)[0].trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}\r"))) }
    }

    private func pixels(_ id: String, dark: Bool) throws -> (white: Int, accent: Int, data: Data) {
        let data = try RenderHarness.png(ZIcon(id: id, size: 96).padding(4), dark: dark)
        let rep = try XCTUnwrap(NSBitmapImageRep(data: data))
        let acc = ZIconData.all[id]?.accent
        var white = 0, accent = 0
        for y in 0..<rep.pixelsHigh { for x in 0..<rep.pixelsWide {
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.99 else { continue }
            let r = Int(c.redComponent * 255), g = Int(c.greenComponent * 255), b = Int(c.blueComponent * 255)
            if r > 244 && g > 244 && b > 244 { white += 1 }
            if let acc, abs(r - Int((acc >> 16) & 0xFF)) < 45, abs(g - Int((acc >> 8) & 0xFF)) < 45, abs(b - Int(acc & 0xFF)) < 45 { accent += 1 }
        } }
        return (white, accent, data)
    }

    func testAllIconsRenderNonEmptyLightAndDark() throws {
        let ids = try csvIDs()
        XCTAssertEqual(ids.count, 110)
        XCTAssertEqual(Set(ids), Set(ZIconData.all.keys), "生成数据与 icons.csv 一致")
        for id in ids {
            let l = try pixels(id, dark: false), d = try pixels(id, dark: true)
            XCTAssertGreaterThan(l.white, 30, "\(id) 浅色符号为空")
            XCTAssertGreaterThan(d.white, 30, "\(id) 深色符号为空")
            if ZIconData.all[id]?.accent != nil { XCTAssertGreaterThan(l.accent, 8, "\(id) 强调色层没画出来") }
            XCTAssertNotEqual(l.data, d.data, "\(id) 深浅两套应不同")
        }
    }

    func testEveryToolPluginHasDedicatedIcon() {
        for p in ToolPlugin.allCases {
            XCTAssertTrue(ZIcon.has(IconCatalog.id(plugin: p)), "\(p) 没有专属图标")
            XCTAssertTrue(IconCatalog.id(plugin: p).hasPrefix("tool."))
        }
        for t in ToolID.allCases { XCTAssertTrue(ZIcon.has(IconCatalog.id(toolID: t)), "\(t)") }
        for c in ToolCategory.allCases { XCTAssertTrue(ZIcon.has(IconCatalog.id(category: c)), "\(c)") }
        let kinds: [RowKind] = [.web, .clipboard, .selection, .note, .health, .calc, .favorite, .file]
        for k in kinds { XCTAssertTrue(ZIcon.has(IconCatalog.id(kind: k)), "\(k)") }
        XCTAssertEqual(IconCatalog.id(kind: .health, symbol: "figure.walk"), "obj.sit")
        XCTAssertEqual(IconCatalog.id(kind: .health, symbol: "drop.fill"), "obj.water")
        XCTAssertEqual(IconCatalog.id(kind: .note, secret: true), "obj.secret")
    }

    // MARK: 网站图标

    private func tmp() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("c48-\(UUID().uuidString)", isDirectory: true) }

    private func png16() -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemBlue.setFill(); NSRect(x: 0, y: 0, width: 32, height: 32).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    private struct Stub: DataTransport {
        let handler: @Sendable (URLRequest) -> DataResponse
        func send(_ request: URLRequest) async throws -> DataResponse { handler(request) }
    }

    func testIconLinksParsing() {
        let html = #"<html><head><link rel="icon" href="/a.png"><LINK href='b.png' rel='apple-touch-icon'><link rel="mask-icon" href="/m.svg"><link rel="stylesheet" href="/x.css"><link rel="shortcut icon" href="https://cdn.example.com/c.ico"></head>"#
        let r = SiteIconStore.iconLinks(html: html, base: URL(string: "https://example.com/")!)
        XCTAssertEqual(r, ["https://example.com/b.png", "https://example.com/a.png", "https://cdn.example.com/c.ico"])
        XCTAssertNil(SiteIconStore.iconLinks(html: "<html></html>", base: URL(string: "https://example.com/")!))
    }

    func testHostRules() {
        XCTAssertEqual(SiteIconStore.host(of: "https://www.Example.com/a?b=1"), "www.example.com")
        XCTAssertNil(SiteIconStore.host(of: "http://192.168.1.1/"))
        XCTAssertNil(SiteIconStore.host(of: "http://localhost:3000/"))
        XCTAssertNil(SiteIconStore.host(of: "https://nas.local/x"))
        XCTAssertNil(SiteIconStore.host(of: "file:///tmp/a.html"))
    }

    func testFetchCacheAndNegativeCache() async throws {
        let dir = tmp(); defer { try? FileManager.default.removeItem(at: dir) }
        let png = png16()
        let now = LockedDate(Date())
        let ok = DataSourceClient(transport: Stub { req in
            if req.url?.path == "/" { return DataResponse(data: Data(#"<link rel="icon" href="/i.png">"#.utf8), status: 200) }
            if req.url?.path == "/i.png" { return DataResponse(data: png, status: 200) }
            return DataResponse(data: Data(), status: 404)
        })
        let s1 = SiteIconStore(dir: dir, client: ok, clock: { now.value })
        let none = await s1.icon(host: "example.com")
        XCTAssertNil(none, "关着不联网")
        XCTAssertEqual(ok.requestCount, 0)
        s1.isEnabled = true
        let img = await s1.icon(host: "example.com")
        XCTAssertNotNil(img)
        let n = ok.requestCount
        XCTAssertEqual(n, 2, "一次页面 + 一次图标")
        _ = await s1.icon(host: "example.com")
        XCTAssertEqual(ok.requestCount, n, "第二次读缓存")
        // 新进程（新实例）读磁盘，7 天内不联网
        now.value = now.value.addingTimeInterval(6 * 86_400)
        let s2 = SiteIconStore(dir: dir, client: ok, clock: { now.value }); s2.isEnabled = true
        let again = await s2.icon(host: "example.com")
        XCTAssertNotNil(again)
        XCTAssertEqual(ok.requestCount, n)
        // 8 天后过期，重新取
        now.value = now.value.addingTimeInterval(2 * 86_400)
        let s3 = SiteIconStore(dir: dir, client: ok, clock: { now.value }); s3.isEnabled = true
        _ = await s3.icon(host: "example.com")
        XCTAssertGreaterThan(ok.requestCount, n)
    }

    func testNegativeCacheOneDay() async throws {
        let dir = tmp(); defer { try? FileManager.default.removeItem(at: dir) }
        let now = LockedDate(Date())
        let bad = DataSourceClient(transport: Stub { _ in DataResponse(data: Data(), status: 404) })
        let s1 = SiteIconStore(dir: dir, client: bad, clock: { now.value }); s1.isEnabled = true
        let first = await s1.icon(host: "nothing.example")
        XCTAssertNil(first)
        XCTAssertTrue(s1.isNegative(host: "nothing.example"))
        let n = bad.requestCount
        XCTAssertGreaterThan(n, 0)
        _ = await s1.icon(host: "nothing.example")
        XCTAssertEqual(bad.requestCount, n, "同进程每站只取一次")
        now.value = now.value.addingTimeInterval(3_600)
        let freshClient = DataSourceClient(transport: Stub { _ in DataResponse(data: Data(), status: 404) })
        let s2 = SiteIconStore(dir: dir, client: freshClient, clock: { now.value }); s2.isEnabled = true
        _ = await s2.icon(host: "nothing.example")
        XCTAssertEqual(freshClient.requestCount, 0, "1 天内不重试")
        now.value = now.value.addingTimeInterval(25 * 3_600)
        let s3 = SiteIconStore(dir: dir, client: freshClient, clock: { now.value }); s3.isEnabled = true
        _ = await s3.icon(host: "nothing.example")
        XCTAssertGreaterThan(freshClient.requestCount, 0, "1 天后再试一次")
    }

    func testHomeLineCarriesSiteHost() {
        var inputs = EntryInputs(pinned: [])
        inputs.page = EntryPage(target: .web(url: "https://example.com/post", title: "t"), source: .current, app: "com.apple.Safari")
        let lines = EntryModel(inputs, now: Date()).lines
        XCTAssertEqual(lines.first { $0.kind == .web }?.siteHost, "example.com")
    }
}

final class LockedDate: @unchecked Sendable {
    private let lock = NSLock(); private var d: Date
    init(_ d: Date) { self.d = d }
    var value: Date { get { lock.lock(); defer { lock.unlock() }; return d } set { lock.lock(); d = newValue; lock.unlock() } }
}
