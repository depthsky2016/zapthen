import XCTest
@testable import NextStepKit

/// 2026-11-18：外部用户主路——小条在不用的 App 里停弹、没填模型时「问一下」不进小条
final class BarQuietTests: XCTestCase {
    private func fresh() -> UserDefaults {
        let d = UserDefaults(suiteName: "BarQuietTests-\(UUID().uuidString)")!
        return d
    }

    func testQuietsOnlyAfterThresholdUnpickedShowsInSameApp() {
        let q = BarQuiet(defaults: fresh())
        for _ in 1..<BarQuiet.threshold { XCTAssertFalse(q.noteShown(app: "com.a")) }
        XCTAssertFalse(q.isQuiet("com.a"))
        XCTAssertTrue(q.noteShown(app: "com.a"), "第 threshold 次到线")
        XCTAssertTrue(q.isQuiet("com.a"))
        XCTAssertFalse(q.noteShown(app: "com.a"), "已停弹的不再计数")
        XCTAssertFalse(q.isQuiet("com.b"))
    }

    func testPickResetsStreak() {
        let q = BarQuiet(defaults: fresh())
        for _ in 1..<BarQuiet.threshold { q.noteShown(app: "com.a") }
        q.notePicked(app: "com.a")
        XCTAssertEqual(q.streak("com.a"), 0)
        for _ in 1..<BarQuiet.threshold { XCTAssertFalse(q.noteShown(app: "com.a")) }
        XCTAssertFalse(q.isQuiet("com.a"))
    }

    func testRestoreStartsOver() {
        let q = BarQuiet(defaults: fresh())
        for _ in 0..<BarQuiet.threshold { q.noteShown(app: "com.a") }
        XCTAssertTrue(q.isQuiet("com.a"))
        q.restore("com.a")
        XCTAssertFalse(q.isQuiet("com.a"))
        XCTAssertEqual(q.streak("com.a"), 0)
    }

    func testNilOrEmptyAppNeverQuiets() {
        let q = BarQuiet(defaults: fresh())
        for _ in 0...BarQuiet.threshold { XCTAssertFalse(q.noteShown(app: nil)); XCTAssertFalse(q.noteShown(app: "")) }
        XCTAssertTrue(q.apps.isEmpty)
    }

    func testAskIsUnreadyWithoutModel() {
        // 0.70.0 起没 key 时默认走免费额度；这条测「免费额度关掉、本机模型也没有」时的老行为
        FreeQuota.enabled = false
        UserDefaults.standard.set("notEligible", forKey: "localModelForceStatus")
        defer { UserDefaults.standard.removeObject(forKey: FreeQuota.enabledKey); UserDefaults.standard.removeObject(forKey: "localModelForceStatus") }
        let noKey = ActionAvailability(dayOneInstalled: { true }, flomoConfigured: { true }, notesState: { .connected },
                                       modelConfigured: { false }, translateEngine: { .auto })
        XCTAssertEqual(noKey.reason(for: .ask), .noModel)
        XCTAssertNil(noKey.reason(for: .translate), "自动引擎没密钥走系统翻译，照样可用")
        XCTAssertEqual(noKey.filter([.translate, .copy, .ask]), [.translate, .copy])
        let modelOnly = ActionAvailability(dayOneInstalled: { true }, flomoConfigured: { true }, notesState: { .connected },
                                           modelConfigured: { false }, translateEngine: { .model })
        XCTAssertEqual(modelOnly.reason(for: .translate), .noModel)
        let withKey = ActionAvailability(dayOneInstalled: { true }, flomoConfigured: { true }, notesState: { .connected },
                                         modelConfigured: { true }, translateEngine: { .model })
        XCTAssertNil(withKey.reason(for: .ask))
        XCTAssertNil(withKey.reason(for: .translate))
        XCTAssertNil(ActionAvailability.allReady.reason(for: .ask), "单测与渲染默认全部就绪")
    }

    func testWrappedURLErrorCountsAsNetwork() {
        let inner = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)
        let sparkle = NSError(domain: "SUSparkleErrorDomain", code: 2001, userInfo: [NSLocalizedDescriptionKey: "An error occurred in retrieving update information.", NSUnderlyingErrorKey: inner])
        XCTAssertEqual(TelemetryEvent.UpdateFailReason(sparkle), .network)
        let parse = NSError(domain: "SUSparkleErrorDomain", code: 1000, userInfo: [NSLocalizedDescriptionKey: "An error occurred while parsing the update feed."])
        XCTAssertEqual(TelemetryEvent.UpdateFailReason(parse), .appcast)
    }
}
