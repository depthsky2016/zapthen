import XCTest
@testable import NextStepKit

final class BarSettingsTests: XCTestCase {
    private func fresh() -> UserDefaults {
        let name = "nextstep-test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    func testDefaultsWorkOutOfTheBox() {
        let s = BarSettings(defaults: fresh())
        XCTAssertTrue(s.enabled, "小条默认开")
        XCTAssertNil(s.pausedUntil)
        XCTAssertTrue(s.excluded.contains("com.1password.1password"), "密码管理器默认不弹")
        XCTAssertEqual(s.copyFallbackApps, ["com.tencent.xinWeChat"], "拷贝兜底默认只开微信（聊天气泡读不到选区）")
        XCTAssertEqual(s.hotkey, .default)
        XCTAssertEqual(s.hotkey.display, "⌃⌥N")
    }

    func testUserCanClearCopyFallbackList() {
        let d = fresh()
        let s = BarSettings(defaults: d)
        s.copyFallbackApps = []
        XCTAssertEqual(BarSettings(defaults: d).copyFallbackApps, [], "用户清空后以用户的为准，不再补回默认")
    }

    func testRoundTripAndDetectorConfig() {
        let d = fresh()
        let s = BarSettings(defaults: d)
        s.enabled = false
        s.excluded = ["a.b.c"]
        s.pausedUntil = Date(timeIntervalSince1970: 5000)
        s.hotkey = HotKeySpec(keyCode: 1, modifiers: HotKeySpec.cmd | HotKeySpec.shift)
        let s2 = BarSettings(defaults: d)
        XCTAssertFalse(s2.enabled)
        XCTAssertEqual(s2.detectorConfig(), .init(enabled: false, excluded: ["a.b.c"], pausedUntil: Date(timeIntervalSince1970: 5000)))
        XCTAssertEqual(s2.hotkey.display, "⇧⌘S")
        XCTAssertFalse(s2.rightPressEnabled, "长按右键默认关")
        s2.rightPressEnabled = true
        XCTAssertTrue(BarSettings(defaults: d).rightPressEnabled)
        XCTAssertFalse(BarSettings(defaults: d).clipHistoryEnabled, "剪贴板历史默认关")
        XCTAssertEqual(BarSettings(defaults: d).clipHotkey.display, "⌃⌥V")
    }

    func testHotkeyNeedsAModifier() {
        XCTAssertFalse(HotKeySpec(keyCode: 45, modifiers: 0).isValid)
        XCTAssertFalse(HotKeySpec(keyCode: 45, modifiers: HotKeySpec.shift).isValid)
        XCTAssertTrue(HotKeySpec(keyCode: 45, modifiers: HotKeySpec.control).isValid)
    }
}
