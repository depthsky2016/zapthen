import XCTest
import AppKit
@testable import NextStepKit

/// 0.71.1：菜单栏下拉里防休眠的一排时长
@MainActor
final class Card63Tests: XCTestCase {
    func testPickTogglesTheLitOne() {
        XCTAssertEqual(KeepAwakePick(.hours4, current: nil), .start(.hours4))
        XCTAssertEqual(KeepAwakePick(.hours4, current: .hour1), .start(.hours4))
        XCTAssertEqual(KeepAwakePick(.hours4, current: .hours4), .stop)
        XCTAssertEqual(KeepAwakePick(.indefinite, current: .indefinite), .stop)
    }
    /// 八种语言一排都放得下：短字不超过一颗胶囊的宽度
    func testShortTitlesFit() {
        defer { Localizer.languageOverride = "zh-Hans" }
        for lang in Localizer.supported {
            Localizer.languageOverride = lang
            for c in KeepAwakeChoice.allCases {
                let w = (c.shortTitle as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold)]).width
                XCTAssertLessThanOrEqual(w, 42, "\(lang) \(c.shortTitle)")
            }
        }
        Localizer.languageOverride = "zh-Hans"
        XCTAssertEqual(KeepAwakeChoice.allCases.map(\.shortTitle), ["30 分", "1 小时", "2 小时", "4 小时", "8 小时", "∞"])
    }
    func testMenuItemHasARealSizeAndFollowsState() {
        let item = KeepAwakeMenuItem { _ in }
        item.update(nil)
        XCTAssertEqual(item.title, L("防休眠"))
        XCTAssertGreaterThanOrEqual(item.view?.frame.width ?? 0, 330)
        XCTAssertGreaterThan(item.view?.frame.height ?? 0, 40)
    }
}
