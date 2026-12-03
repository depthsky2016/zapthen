import XCTest
@testable import NextStepKit

/// 设置里的官网 / 隐私链接按界面语言指向同语言页面；没有该语言版本的页指向英文版（2026-11-27）
final class SitePageLinkTests: XCTestCase {
    func testHomeAndSupportFollowLanguage() {
        XCTAssertEqual(SettingsView.sitePage("/", language: "zh-Hans").absoluteString, "https://zapthen.com/")
        XCTAssertEqual(SettingsView.sitePage("/", language: "en").absoluteString, "https://zapthen.com/en/")
        XCTAssertEqual(SettingsView.sitePage("/", language: "zh-Hant").absoluteString, "https://zapthen.com/zh-hant/")
        XCTAssertEqual(SettingsView.sitePage("/", language: "ja").absoluteString, "https://zapthen.com/ja/")
        XCTAssertEqual(SettingsView.sitePage("/support", language: "de").absoluteString, "https://zapthen.com/de/support")
    }
    func testPrivacyFallsBackToEnglish() {
        XCTAssertEqual(SettingsView.sitePage("/privacy", language: "zh-Hans").absoluteString, "https://zapthen.com/privacy")
        XCTAssertEqual(SettingsView.sitePage("/privacy", language: "fr").absoluteString, "https://zapthen.com/en/privacy")
        XCTAssertEqual(SettingsView.sitePage("/privacy", language: "zh-Hant").absoluteString, "https://zapthen.com/en/privacy")
    }
    func testEveryLinkedPageExistsOnSite() throws {
        // 官网 public 目录里必须真有这些页（防止链到 404）
        let pub = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("website/public")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: pub.path), "读 monorepo 的官网目录 website/public，公开仓库不带，跳过")
        for lang in Localizer.supported {
            for path in ["/", "/privacy"] {
                var p = String(SettingsView.sitePage(path, language: lang).absoluteString.dropFirst("https://zapthen.com".count))
                if p.isEmpty || p.hasSuffix("/") { p += "index" }
                XCTAssertTrue(FileManager.default.fileExists(atPath: pub.path + p + ".html"), "\(lang) \(path) -> \(p).html 不存在")
            }
        }
    }
}
