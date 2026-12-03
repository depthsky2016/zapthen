import XCTest
@testable import NextStepKit

final class AIPresetsTests: XCTestCase {
    func testEveryPresetHasCardAndValidPrompt() {
        for s in AIPresets.specs {
            XCTAssertNil(AIPrompt.validate(s.prompt), s.id)
            XCTAssertNotNil(AIPresets.cards.first { $0.id == s.id }, "缺展示卡 \(s.id)")
            XCTAssertNotNil(AIPresets.action(forPreset: s.id), s.id)
        }
        XCTAssertEqual(AIPresets.specs.count, AIPresets.cards.count)
    }
}
