import XCTest
@testable import NextStepKit

final class StoreTests: XCTestCase {
    private var dir: URL!
    private var store: Store!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("nextstep-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    private func insert(_ text: String, app: String? = "com.apple.Safari", dry: Bool = false, at: Date = Date()) throws -> Int64 {
        let req = SelectRequest(text: text, app: app, url: "https://example.com", dry: dry)
        let profile = ContentClassifier.classify(text)
        let ranking = Ranker.rank(profile: profile, app: app).map(\.action)
        return try store.insert(request: req, profile: profile, ranking: ranking, at: at)
    }

    func testRoundTrip() throws {
        let id = try insert("serendipity")
        let r = try XCTUnwrap(store.record(id: id))
        XCTAssertEqual(r.text, "serendipity")
        XCTAssertEqual(r.app, "com.apple.Safari")
        XCTAssertEqual(r.url, "https://example.com")
        XCTAssertEqual(r.source, "popclip")
        XCTAssertEqual(Set(r.kinds), [.english, .shortPhrase])
        XCTAssertEqual(r.ranking.first, .translate)
        XCTAssertNil(r.chosen)
        XCTAssertNil(r.chosenRank)
        XCTAssertFalse(r.dry)
    }

    func testMarkChosen() throws {
        let id = try insert("serendipity")
        try store.markChosen(id: id, action: .flomo, rank: 4)
        let r = try XCTUnwrap(store.record(id: id))
        XCTAssertEqual(r.chosen, .flomo)
        XCTAssertEqual(r.chosenRank, 4)
    }

    func testReopenKeepsData() throws {
        let id = try insert("persist me")
        let again = try Store(path: store.path)
        XCTAssertEqual(try again.record(id: id)?.text, "persist me")
    }

    func testTodayStatsHitRateAndDryExcluded() throws {
        let now = Date()
        let a = try insert("one", at: now); try store.markChosen(id: a, action: .translate, rank: 1)   // 命中
        let b = try insert("two", at: now); try store.markChosen(id: b, action: .copy, rank: 5)        // 未命中
        _ = try insert("three", at: now)                                                                // 没选
        let d = try insert("probe", dry: true, at: now); try store.markChosen(id: d, action: .ask, rank: 1)  // 探针不算
        let s = try store.todayStats(now: now)
        XCTAssertEqual(s.count, 3)
        XCTAssertEqual(s.chosen, 2)
        XCTAssertEqual(s.hits, 1)
        XCTAssertEqual(try XCTUnwrap(s.hitRate), 0.5, accuracy: 0.0001)
    }

    func testTodayStatsIgnoreOtherDays() throws {
        let now = Date()
        let yesterday = now.addingTimeInterval(-86_400 * 1.5)
        let old = try insert("old", at: yesterday); try store.markChosen(id: old, action: .ask, rank: 1)
        let s = try store.todayStats(now: now)
        XCTAssertEqual(s.count, 0)
        XCTAssertNil(s.hitRate)
    }

    func testHistoryByContextAndPrimaryKind() throws {
        for _ in 0..<3 { let id = try insert("serendipity"); try store.markChosen(id: id, action: .flomo, rank: 2) }
        let other = try insert("serendipity", app: "com.apple.mail"); try store.markChosen(id: other, action: .ask, rank: 3)
        let url = try insert("https://a.com"); try store.markChosen(id: url, action: .openURL, rank: 1)
        let probe = try insert("serendipity", dry: true); try store.markChosen(id: probe, action: .copy, rank: 9)

        let h = try store.history(app: "com.apple.Safari", primary: .shortPhrase)
        XCTAssertEqual(h.contextual, [.flomo: 3])
        XCTAssertEqual(h.global, [.flomo: 3, .ask: 1])
        let hURL = try store.history(app: "com.apple.Safari", primary: .url)
        XCTAssertEqual(hURL.contextual, [.openURL: 1])
    }

    func testHistoryWithNilApp() throws {
        let id = try insert("serendipity", app: nil); try store.markChosen(id: id, action: .google, rank: 2)
        XCTAssertEqual(try store.history(app: nil, primary: .shortPhrase).contextual, [.google: 1])
        XCTAssertEqual(try store.history(app: "x", primary: .shortPhrase).contextual, [:])
    }

    func testArchive() throws {
        let id = try insert("hello")
        XCTAssertEqual(try store.archiveCount(), 0)
        try store.archive(selectionID: id, kind: "ask", transcript: "问：x\n\n答：y")
        XCTAssertEqual(try store.archiveCount(), 1)
    }

    func testTextWithQuotesAndEmoji() throws {
        let t = "It's \"quoted\"; DROP TABLE selections; -- 🙂\n换行"
        let id = try insert(t)
        XCTAssertEqual(try store.record(id: id)?.text, t)
        XCTAssertEqual(try store.todayStats().count, 1)
    }
}

final class BarLogTests: XCTestCase {
    func testBarSummaryGroupsByAppAndIgnoresDry() throws {
        let path = NSTemporaryDirectory() + "nextstep-barlog-\(UUID().uuidString).sqlite"
        defer { try? FileManager.default.removeItem(atPath: path) }
        let store = try Store(path: path)
        try store.logBar(event: "shown", app: "com.apple.Safari", latencyMs: 120)
        try store.logBar(event: "shown", app: "com.apple.Safari", latencyMs: 180)
        try store.logBar(event: "miss", app: "com.apple.Terminal", reason: "no-selection")
        try store.logBar(event: "miss", app: "com.apple.Terminal", reason: "no-selection")
        try store.logBar(event: "miss", app: "com.apple.Safari", reason: "no-selection")
        try store.logBar(event: "miss", app: "com.dry.probe", reason: "no-selection", dry: true)
        let s = try store.barSummary()
        XCTAssertEqual(s.map(\.app), ["com.apple.Terminal", "com.apple.Safari"], "漏得多的排前面，dry 探针不算")
        XCTAssertEqual(s[0].misses, 2); XCTAssertEqual(s[0].shown, 0)
        XCTAssertEqual(s[1].shown, 2); XCTAssertEqual(s[1].misses, 1)
        XCTAssertEqual(s[1].avgLatencyMs ?? 0, 150, accuracy: 0.01)
        XCTAssertEqual(s[1].popRate ?? 0, 2.0 / 3.0, accuracy: 0.001)
    }
}
