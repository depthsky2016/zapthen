import XCTest
@testable import NextStepKit

final class LocalizationTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private func catalog() throws -> [String: [String: Any]] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/NextStepKit/Resources/Localizable.xcstrings")
        let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        XCTAssertEqual(obj["sourceLanguage"] as? String, "zh-Hans")
        return obj["strings"] as! [String: [String: Any]]
    }

    func testResourceBundleShipsAllEightLanguagesAndFallsBackToEnglish() {
        let b = Localizer.resourceBundle
        XCTAssertEqual(Set(b.localizations.filter { $0 != "Base" }), Set(Localizer.supported))
        XCTAssertEqual(b.developmentLocalization, "en", "系统语言不在 8 语里时落英文")
        // 意大利语、荷兰语这类不在列表里的系统语言 → 英文，不是中文
        for pref in [["it-IT"], ["nl-NL", "pt-BR"], ["ru"]] {
            XCTAssertEqual(Bundle.preferredLocalizations(from: b.localizations, forPreferences: pref).first, "en", "\(pref)")
        }
        XCTAssertEqual(Bundle.preferredLocalizations(from: b.localizations, forPreferences: ["zh-Hant-TW"]).first, "zh-Hant")
        XCTAssertEqual(Bundle.preferredLocalizations(from: b.localizations, forPreferences: ["zh-Hans-CN"]).first, "zh-Hans")
    }

    func testLookupInEveryLanguage() {
        let expected: [String: String] = ["zh-Hans": "复制", "zh-Hant": "拷貝", "en": "Copy", "ja": "コピー", "ko": "복사",
                                          "de": "Kopieren", "fr": "Copier", "es": "Copiar"]
        for (lang, want) in expected {
            Localizer.languageOverride = lang
            XCTAssertEqual(L("复制"), want, lang)
        }
    }

    func testFormatArgumentsAndLocale() {
        Localizer.languageOverride = "en"
        XCTAssertEqual(L("%@，已隐藏", "Google"), "Google, hidden")
        XCTAssertEqual(L("小条：累计弹出 %lld 次 · 漏弹 %lld 次", 12, 3), "Bar: shown 12 times · missed 3 times")
        Localizer.languageOverride = "zh-Hans"
        XCTAssertEqual(L("来自 %@", "Safari"), "来自 Safari")
        Localizer.languageOverride = "de"
        XCTAssertEqual(L("来自 %@", "Safari"), "Von Safari")
    }

    func testMissingKeyFallsBackToTheKeyItself() {
        Localizer.languageOverride = "en"
        XCTAssertEqual(L("这条一定不在表里"), "这条一定不在表里")
    }

    func testCatalogCompleteConsistentAndClean() throws {
        let strings = try catalog()
        XCTAssertGreaterThan(strings.count, 250)
        let placeholder = try NSRegularExpression(pattern: "%(?:\\d+\\$)?(?:lld|ld|d|@|f)")
        func ph(_ s: String) -> [String] { placeholder.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { String(s[Range($0.range, in: s)!]) } }
        let han = try NSRegularExpression(pattern: "[\\u3400-\\u9fff]")
        for (key, entry) in strings {
            let locs = entry["localizations"] as! [String: [String: Any]]
            for lang in Localizer.supported {
                let value = ((locs[lang]?["stringUnit"] as? [String: Any])?["value"] as? String) ?? ""
                XCTAssertFalse(value.isEmpty, "\(key) 缺 \(lang)")
                XCTAssertEqual(ph(value), ph(key), "\(key) 在 \(lang) 的占位符与键不一致")
                if ["en", "de", "fr", "es"].contains(lang) {
                    XCTAssertEqual(han.numberOfMatches(in: value, range: NSRange(value.startIndex..., in: value)), 0, "\(lang) 译文里有汉字：\(key)")
                }
            }
        }
    }

    func testEveryActionHasAnEnglishNameAndAnswerLanguageFollowsUI() {
        Localizer.languageOverride = "en"
        for id in ActionID.builtins {
            XCTAssertFalse(id.title.contains(where: { ("\u{3400}"..."\u{9fff}").contains($0) }), "\(id.rawValue) 英文名里有汉字")
        }
        XCTAssertTrue(Prompts.ask.contains("用英文回答"))
        Localizer.languageOverride = "zh-Hans"
        XCTAssertTrue(Prompts.ask.contains("用中文回答"))
        Localizer.languageOverride = "ja"
        XCTAssertTrue(Prompts.ask.contains("用日语回答"))
    }
}
