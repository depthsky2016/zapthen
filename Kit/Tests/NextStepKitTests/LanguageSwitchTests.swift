import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 设置里的「界面语言」：偏好存取、优先级、立即生效（通知 + 视图原地重画）
@MainActor
final class LanguageSwitchTests: XCTestCase {
    private var suite: UserDefaults!
    private var suiteName = ""

    override func setUp() {
        suiteName = "zapthen.lang.\(UUID().uuidString)"
        suite = UserDefaults(suiteName: suiteName)!
        Localizer.preferenceDefaults = suite
        Localizer.languageOverride = nil          // 要测真实优先级：不能被测试默认的 zh-Hans 盖住
    }

    override func tearDown() {
        Localizer.preferenceDefaults = .standard
        Localizer.languageOverride = "zh-Hans"
        suite.removePersistentDomain(forName: suiteName)
    }

    func testDefaultsToFollowSystemAndEveryLanguageHasANativeName() {
        XCTAssertEqual(Localizer.preference, Localizer.followSystem)
        XCTAssertEqual(Localizer.effectiveLanguage, Localizer.systemLanguage)
        XCTAssertEqual(Localizer.nativeNames.map(\.code), Localizer.supported, "选项顺序与支持的语言一致，一个不少")
        XCTAssertEqual(Set(Localizer.nativeNames.map(\.name)).count, 8, "名字各不相同")
        XCTAssertTrue(Localizer.nativeNames.contains { $0.code == "ja" && $0.name == "日本語" })
    }

    func testChoosingALanguageWinsOverSystemAndPersists() {
        for code in Localizer.supported {
            Localizer.setPreference(code)
            XCTAssertEqual(Localizer.preference, code)
            XCTAssertEqual(Localizer.effectiveLanguage, code)
            XCTAssertEqual(suite.string(forKey: Localizer.preferenceKey), code, "写进 defaults，重启后还在")
        }
        Localizer.setPreference(Localizer.followSystem)
        XCTAssertNil(suite.object(forKey: Localizer.preferenceKey), "跟随系统 = 不存值")
        XCTAssertEqual(Localizer.effectiveLanguage, Localizer.systemLanguage)
    }

    func testUnknownValuesFallBackToSystem() {
        suite.set("klingon", forKey: Localizer.preferenceKey)
        XCTAssertEqual(Localizer.preference, Localizer.followSystem)
        XCTAssertEqual(Localizer.effectiveLanguage, Localizer.systemLanguage)
        Localizer.setPreference("klingon")
        XCTAssertEqual(Localizer.preference, Localizer.followSystem)
    }

    func testOverrideStillBeatsPreference() {
        Localizer.setPreference("de")
        Localizer.languageOverride = "fr"         // 测试 / 离屏出图 / ZAPTHEN_FORCE_LANG
        XCTAssertEqual(Localizer.effectiveLanguage, "fr")
    }

    func testLookupFollowsThePreferenceImmediately() {
        let want = ["zh-Hans": "复制", "en": "Copy", "ja": "コピー", "de": "Kopieren"]
        for (code, text) in want {
            Localizer.setPreference(code)
            XCTAssertEqual(L("复制"), text, code)
        }
    }

    func testSwitchingBumpsRevisionAndPostsNotificationOnlyOnRealChange() {
        let before = LanguageStore.shared.revision
        var posted = 0
        let token = NotificationCenter.default.addObserver(forName: .zapthenLanguageDidChange, object: nil, queue: nil) { _ in posted += 1 }
        defer { NotificationCenter.default.removeObserver(token) }
        Localizer.setPreference("en")
        Localizer.setPreference("en")             // 没变，不重复通知
        Localizer.setPreference("ko")
        XCTAssertEqual(posted, 2)
        XCTAssertEqual(LanguageStore.shared.revision, before + 2)
    }

    // MARK: 原地重画

    private func snapshot(_ host: NSHostingView<some View>) throws -> Data {
        host.layoutSubtreeIfNeeded()
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width), pixelsHigh: Int(host.bounds.height),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        host.cacheDisplay(in: host.bounds, to: rep)
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    private func offlineLibrary() -> ExtensionLibraryModel {
        let store = ExtensionCatalogStore(cacheURL: FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-lang-ext-\(UUID().uuidString).json"),
                                          fetch: { _ in throw URLError(.notConnectedToInternet) })
        return ExtensionLibraryModel(store: store, catalog: .builtin)
    }

    private func settingsRoot(page: SettingsRootView.Page, suite: UserDefaults) -> some View {
        let cfg = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-lang-\(UUID().uuidString)/actions.json")
        return SettingsRootView(make: { SettingsView(section: $0, defaults: suite, hasCredential: { _ in true }, packReady: true, packStatus: { true }) },
                                model: ActionsSettingsModel(store: ActionConfigStore(url: cfg)), library: offlineLibrary(), page: page)
    }

    private func hosted(_ view: some View) -> NSHostingView<some View> {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, .light))
        host.appearance = NSAppearance(named: .aqua)
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)   // 不 orderFront
        window.appearance = host.appearance
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        return host
    }

    /// 窗口开着时切语言：页面不重建（没保存的输入还在），但每个文案都换成新语言——
    /// 判据：原地重画后的位图，和直接用新语言新建的位图逐字节相同。
    func testOpenSettingsPageRepaintsInPlaceToExactlyWhatAFreshWindowShows() throws {
        for page in [SettingsRootView.Page.general, .actions, .translate, .apps] {
            Localizer.setPreference("zh-Hans")
            let live = hosted(settingsRoot(page: page, suite: suite))
            let zh = try snapshot(live)
            Localizer.setPreference("en")
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))      // 让 SwiftUI 处理 @Published 变更
            let liveEN = try snapshot(live)
            XCTAssertNotEqual(zh, liveEN, "\(page) 切到英文后画面没变")
            let fresh = try snapshot(hosted(settingsRoot(page: page, suite: suite)))
            XCTAssertEqual(liveEN, fresh, "\(page) 原地重画的结果和新开窗口不一样：有文案没跟着换")
        }
    }
}
