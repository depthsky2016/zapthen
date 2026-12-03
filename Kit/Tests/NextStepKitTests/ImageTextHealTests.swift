import XCTest
@testable import NextStepKit

/// 12-02：系统清缓存后识别引擎在同一进程里一直秒回空，读不出字时要能自己清缓存重编
final class ImageTextHealTests: XCTestCase {
    func testCacheURLIsUnderOwnBundleCaches() throws {
        let url = try XCTUnwrap(ImageText.compiledModelCacheURL(bundleID: "dev.local.zapthen"))
        XCTAssertTrue(url.path.hasSuffix("/Library/Caches/dev.local.zapthen/com.apple.e5rt.e5bundlecache"), url.path)
    }

    func testClearRemovesFolderOnceWithin30s() throws {
        let fm = FileManager.default
        let dir = try XCTUnwrap(ImageText.compiledModelCacheURL())
        try fm.createDirectory(at: dir.appendingPathComponent("26B131/x/main_ane"), withIntermediateDirectories: true)
        let t = Date().addingTimeInterval(3600)                   // 和别的测试 / 真实调用错开
        XCTAssertEqual(ImageText.clearCompiledModelCache(now: t), "com.apple.e5rt.e5bundlecache")
        XCTAssertFalse(fm.fileExists(atPath: dir.path))
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        XCTAssertNil(ImageText.clearCompiledModelCache(now: t.addingTimeInterval(10)), "30 秒内不重复删")
        XCTAssertEqual(ImageText.clearCompiledModelCache(now: t.addingTimeInterval(31)), "com.apple.e5rt.e5bundlecache")
        XCTAssertNil(ImageText.clearCompiledModelCache(now: t.addingTimeInterval(100)), "没有文件夹时不算清过")
    }

    func testCanaryReadsWhenEngineHealthy() async {
        let r = await ImageText.read(ImageText.canary)
        XCTAssertGreaterThanOrEqual(r.text.count, ImageText.canaryMinChars, r.text)
    }

    func testBlankImageStaysEmptyWithoutBreakingEngine() async throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 300, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 100))
        let blank = try XCTUnwrap(ctx.makeImage())
        let r = await ImageText.read(blank)
        XCTAssertEqual(r.text, "")
        let again = await ImageText.read(ImageText.canary)
        XCTAssertGreaterThanOrEqual(again.text.count, ImageText.canaryMinChars)
    }
}
