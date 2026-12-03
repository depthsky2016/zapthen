import XCTest
@testable import NextStepKit

/// 0.59.0：剪贴板历史保留多久由用户选（1 天 / 7 天 / 30 天 / 永久），不再写死 30 天。
final class ClipRetentionTests: XCTestCase {
    private var dir: URL!
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("retention-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    private func makeStore() throws -> Store {
        try Store(path: dir.appendingPathComponent("\(UUID().uuidString).sqlite").path)
    }

    /// 先以「永久」塞进四条不同时间的记录（避免 record 自带的淘汰干扰），再切到指定档位整理一次
    private func seeded(_ retention: ClipRetention) throws -> Store {
        let s = try makeStore()
        s.clipRetention = { .forever }
        let rows: [(String, TimeInterval)] = [("两小时前", -2 * 3_600), ("两天前", -2 * 86_400), ("八天前", -8 * 86_400), ("四十天前", -40 * 86_400)]
        for (text, age) in rows {
            try s.recordClip(text: text, app: nil, at: clock.addingTimeInterval(age))
        }
        s.clipRetention = { retention }
        try s.pruneClips(now: clock)
        return s
    }

    func testChoiceValuesAndDefaultAge() {
        XCTAssertEqual(ClipRetention.allCases.map(\.rawValue), ["1d", "7d", "30d", "forever"])
        XCTAssertEqual(ClipRetention.oneDay.maxAge, 86_400)
        XCTAssertEqual(ClipRetention.oneWeek.maxAge, 7 * 86_400)
        XCTAssertEqual(ClipRetention.oneMonth.maxAge, 30 * 86_400)
        XCTAssertNil(ClipRetention.forever.maxAge)
        XCTAssertEqual(ClipRetention.default, .oneMonth)
        XCTAssertEqual(Store.clipMaxAge, ClipRetention.oneMonth.maxAge, "旧常量只表示默认档位，实际以用户设置为准")
    }

    func testBarSettingsRoundTripAndUnknownValueFallsBack() {
        let name = "clip-retention-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        XCTAssertEqual(BarSettings(defaults: d).clipRetention, .oneMonth, "新装默认 30 天，与 0.58.x 一致")
        for c in ClipRetention.allCases {
            BarSettings(defaults: d).clipRetention = c
            XCTAssertEqual(BarSettings(defaults: d).clipRetention, c)
            XCTAssertEqual(d.string(forKey: BarSettings.clipRetentionKey), c.rawValue)
        }
        d.set("garbage", forKey: BarSettings.clipRetentionKey)
        XCTAssertEqual(BarSettings(defaults: d).clipRetention, .oneMonth, "不认识的值不能把历史误删成 1 天")
    }

    func testEachChoiceKeepsExactlyItsWindow() throws {
        XCTAssertEqual(try seeded(.oneDay).recentClips(limit: 10).map(\.text), ["两小时前"])
        XCTAssertEqual(try seeded(.oneWeek).recentClips(limit: 10).map(\.text), ["两小时前", "两天前"])
        XCTAssertEqual(try seeded(.oneMonth).recentClips(limit: 10).map(\.text), ["两小时前", "两天前", "八天前"])
        XCTAssertEqual(try seeded(.forever).recentClips(limit: 10).map(\.text),
                       ["两小时前", "两天前", "八天前", "四十天前"], "永久不按时间删")
    }

    func testForeverDoesNotPruneAccumulatedClipItems() throws {
        let s = try makeStore()
        s.clipRetention = { .forever }
        let old = clock.addingTimeInterval(-400 * 86_400)
        try s.recordClip(text: "很久以前", app: nil, at: old)
        s.recordClipItem(text: "很久以前", app: nil, at: old)
        try s.pruneClips(now: clock)
        XCTAssertEqual(try s.clipCount(), 1)
        XCTAssertEqual(try s.items.recent(kind: .clip).map(\.text), ["很久以前"])
    }

    func testShorteningPrunesImmediatelyWithoutWaitingForNextCopy() throws {
        let s = try makeStore()
        s.clipRetention = { .forever }
        try s.recordClip(text: "两天前", app: nil, at: clock.addingTimeInterval(-2 * 86_400))
        try s.recordClip(text: "刚才", app: nil, at: clock)
        XCTAssertEqual(try s.clipCount(), 2)
        s.clipRetention = { .oneDay }
        try s.pruneClips(now: clock)
        XCTAssertEqual(try s.recentClips(limit: 10).map(\.text), ["刚才"])
        // 调长不把已删的找回来
        s.clipRetention = { .forever }
        try s.pruneClips(now: clock)
        XCTAssertEqual(try s.recentClips(limit: 10).map(\.text), ["刚才"])
    }

    @MainActor
    func testSettingsModelWritesChoiceAndAppliesIt() throws {
        let name = "clip-retention-model-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        let s = try makeStore()
        s.clipRetention = { BarSettings(defaults: d).clipRetention }
        let now = Date()
        try s.recordClip(text: "两天前", app: nil, at: now.addingTimeInterval(-2 * 86_400))
        try s.recordClip(text: "刚才", app: nil, at: now)
        let model = ClipboardSettingsModel(store: s, defaults: d)
        XCTAssertEqual(model.retention, .oneMonth)
        model.setRetention(.oneDay)
        XCTAssertEqual(model.retention, .oneDay)
        XCTAssertEqual(BarSettings(defaults: d).clipRetention, .oneDay)
        XCTAssertEqual(try s.recentClips(limit: 10).map(\.text), ["刚才"], "改短立即清理，不用等下一次复制")
        model.setRetention(.forever)
        XCTAssertEqual(BarSettings(defaults: d).clipRetention, .forever)
        XCTAssertEqual(try s.clipCount(), 1)
    }
}
