import XCTest
@testable import NextStepKit

// 公开仓库自行构建：没有任何指向官方服务的配置。swift test 下 Bundle.main 是 xctest 自己，没有这些键，
// 所以这里等价于「自行构建」的状态：统计、在线目录都不发请求，AI 只走用户自己填的模型。
final class PublicBuildTests: XCTestCase {

    func testNothingIsConfiguredWithoutBuildTimeKeys() {
        XCTAssertNil(BuildConfig.string("NoSuchKeyInInfoPlist"))
        XCTAssertNil(BuildConfig.httpsURL(BuildConfig.telemetryHostKey))
        XCTAssertFalse(BuildConfig.telemetryConfigured)
        XCTAssertNotEqual(PackCatalog.baseURL.scheme, "https", "没配置在线工具包目录时不联网")
        XCTAssertNotEqual(ExtensionCatalog.remoteURL.scheme, "https", "没配置在线扩展清单时不联网")
    }

    func testPlaceholdersAndEmptyValuesCountAsMissing() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zp-bundle-\(UUID().uuidString)")
        let contents = dir.appendingPathComponent("T.bundle/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let plist: [String: Any] = ["CFBundleIdentifier": "dev.local.zapthen.test", "A": "$(ZAPTHEN_X)", "B": "  ", "C": "http://insecure.example", "D": "https://ok.example/"]
        try (plist as NSDictionary).write(to: contents.appendingPathComponent("Info.plist"))
        let b = try XCTUnwrap(Bundle(url: dir.appendingPathComponent("T.bundle")))
        XCTAssertNil(BuildConfig.string("A", bundle: b))
        XCTAssertNil(BuildConfig.string("B", bundle: b))
        XCTAssertNil(BuildConfig.httpsURL("C", bundle: b))
        XCTAssertEqual(BuildConfig.httpsURL("D", bundle: b)?.absoluteString, "https://ok.example/")
    }

    func testAskAndRewriteNeedOwnModelWhenNoLocalModel() {
        XCTAssertFalse(FreeQuota.enabled, "公开版没有内置的免费额度服务")
        XCTAssertEqual(ModelRoute.resolve(hasKey: false, local: .notEligible), .unavailable(.notEligible))
        XCTAssertEqual(ModelRoute.resolve(hasKey: true, local: .notEligible), .own)
        XCTAssertTrue(ModelSetup.needed(for: .ask, hasKey: false, engine: .auto, local: .notEligible), "没填模型：提示去设置里填")
        XCTAssertFalse(ModelSetup.needed(for: .ask, hasKey: true, engine: .auto, local: .notEligible))
        XCTAssertTrue(LocalModelText.unavailable(.notEligible).contains("设置"))
    }
}
