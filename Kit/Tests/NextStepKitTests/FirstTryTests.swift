import XCTest
@testable import NextStepKit

/// 2026-12-09：新装授权后的「试一下」小窗只给新装、还没做成过小条、没关掉过它的人
final class FirstTryTests: XCTestCase {
    private func fresh() -> UserDefaults {
        let name = "FirstTryTests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    func testNewInstallShows() {
        XCTAssertTrue(FirstTryState.shouldShow(fresh()))
    }

    func testFinishedOrSkippedNeverShowsAgain() {
        let d = fresh()
        FirstTryState.finish(d)
        XCTAssertFalse(FirstTryState.shouldShow(d))
    }

    func testOldUserOrDoneOnboardingSkips() {
        let d = fresh()
        OnboardingState.finish(d)
        XCTAssertFalse(FirstTryState.shouldShow(d), "升级上来的老用户 / 走完开始卡的人不出")
    }

    func testAlreadySawBarSkips() {
        let d = fresh()
        d.set([OnboardingStep.bar.rawValue], forKey: "onboarding.steps")
        XCTAssertFalse(FirstTryState.shouldShow(d), "自己已经在别的 App 里选中过、见过小条的不出")
    }

    func testTelemetryShape() {
        let e = TelemetryEvent.firstTry(stage: .selected)
        XCTAssertEqual(e.name, "first_try")
        XCTAssertEqual(e.properties["stage"] as? String, "selected")
    }
}
