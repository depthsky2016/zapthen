import XCTest
import SQLite3
@testable import NextStepKit

/// 「装上以来」数据层：空库、只有半年记录、跨年不截断、不泄露内容（原四组，口径从「这一年」改成「装上以来」）
/// 加：按月柱子只画有记录的月份、入口门槛
final class YearbookTests: XCTestCase {
    private var dir: URL!
    private var store: Store!
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }()

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-yearbook-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        store.clipRetention = { .forever }
        store.excludedApps = { [] }
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    @discardableResult
    private func step(_ text: String, _ action: ActionID, at: Date, app: String = "com.example.Secret") throws -> Int64 {
        let req = SelectRequest(text: text, app: app, url: "https://secret.example.com/private", dry: false)
        let id = try store.insert(request: req, profile: ContentClassifier.classify(text), ranking: [action], at: at)
        try store.markChosen(id: id, action: action, rank: 1)
        return id
    }

    private func build(now: Date, health: HealthFile? = nil) throws -> Yearbook {
        Yearbook.build(sources: try store.yearbookSources(health: health, calendar: cal), now: now, calendar: cal)
    }

    // MARK: 空库

    func testEmptyStore() throws {
        let y = try build(now: date(2026, 12, 2))
        XCTAssertTrue(y.isEmpty)
        XCTAssertEqual(y.headline, [])
        XCTAssertEqual(y.topActions, [])
        XCTAssertEqual(y.months, [], "没有记录就没有柱子")
        XCTAssertNil(y.busiestDay)
        XCTAssertNil(y.latestStep)
        XCTAssertNil(y.recentHealth)
        XCTAssertNil(y.recordsStart)
        XCTAssertEqual(y.activeDays, 0)
        XCTAssertFalse(Yearbook.entryVisible(steps: y.count(.steps)))
    }

    // MARK: 只有半年记录

    func testHalfYear() throws {
        // 7 月 15 日装上；7、9 月有用，8 月没用；11 月 20 日看
        try step("alpha", .copy, at: date(2026, 7, 15, 10))
        try step("beta", .copy, at: date(2026, 7, 15, 11))
        try step("gamma", .translate, at: date(2026, 7, 20, 9))
        try step("delta", .google, at: date(2026, 9, 3, 23, 40))
        try step("epsilon", .copy, at: date(2026, 9, 4, 1, 15))          // 凌晨 1:15 = 最晚
        try store.logBar(event: "shown", app: "x", at: date(2026, 7, 15, 10))
        try store.logBar(event: "shown", app: "x", at: date(2026, 9, 3, 23, 40))
        try store.recordClip(text: "clip-1", app: nil, at: date(2026, 7, 16))
        try store.recordClip(text: "clip-2", app: nil, at: date(2026, 9, 1))
        try store.recordClip(text: "clip-1", app: nil, at: date(2026, 9, 2))   // 去重：不算新存

        let y = try build(now: date(2026, 11, 20))
        XCTAssertEqual(y.headline.map(\.metric), [.steps, .clipsSaved, .barShown])
        XCTAssertEqual(y.headline.map(\.count), [5, 2, 2])
        XCTAssertEqual(y.headline.first?.since, date(2026, 7, 15, 10))
        XCTAssertEqual(y.headline[1].partial, false, "自增序号就是装上以来新存的条数")
        XCTAssertEqual(y.months.map(\.month), [7, 8, 9, 10, 11], "只画第一条记录所在的月到这个月，不画 12 根")
        XCTAssertEqual(y.months.map(\.count), [3, 0, 2, 0, 0], "8 月有记录但没用是 0")
        XCTAssertEqual(y.topActions.map(\.action), ["copy", "google", "translate"])
        XCTAssertEqual(y.topActions.map(\.count), [3, 1, 1])
        XCTAssertEqual(y.busiestDay, .init(day: date(2026, 7, 15, 0), count: 2))
        XCTAssertEqual(y.latestStep, date(2026, 9, 4, 1, 15))
        XCTAssertEqual(y.activeDays, 4)
        XCTAssertEqual(y.recordsStart, date(2026, 7, 15, 10))
    }

    func testClipsPrunedStillCountBySequence() throws {
        // 保留期只有 1 天：表里只剩最近的，自增序号仍是装上以来新存的条数
        store.clipRetention = { .oneDay }
        try step("old", .copy, at: date(2026, 3, 1))
        try store.recordClip(text: "old-clip", app: nil, at: date(2026, 3, 1))
        try store.recordClip(text: "mid-clip", app: nil, at: date(2026, 4, 1))
        try store.recordClip(text: "new-clip", app: nil, at: date(2026, 5, 1))
        let y = try build(now: date(2026, 5, 1, 13))
        let clip = try XCTUnwrap(y.tallies.first { $0.metric == .clipsSaved })
        XCTAssertEqual(clip.count, 3)
        XCTAssertFalse(clip.partial)
    }

    func testHealthOnlyRecent90DaysAndNotHeadline() throws {
        try step("a", .copy, at: date(2026, 11, 1))
        var hf = HealthFile()
        var old = HealthDay(day: "2026-06-01"); old.cups = 5
        var recent = HealthDay(day: "2026-11-30"); recent.cups = 3; recent.naturalRests = 2
        hf.days = [old, recent]
        let y = try build(now: date(2026, 12, 2), health: hf)
        XCTAssertEqual(y.recentHealth?.cups, 3)
        XCTAssertEqual(y.recentHealth?.rests, 2)
        XCTAssertFalse(y.headline.contains { $0.metric == .panelOpens })
    }

    // MARK: 跨年不截断

    func testNotTruncatedByYear() throws {
        try step("last-of-2025", .copy, at: date(2025, 12, 31, 23, 50))
        try step("first-of-2026", .translate, at: date(2026, 1, 1, 0, 10))
        try step("feb", .google, at: date(2026, 2, 3))
        try step("future", .google, at: date(2026, 9, 1))               // 还没到的不算

        let y = try build(now: date(2026, 3, 5))
        XCTAssertEqual(y.count(.steps), 3, "去年 12 月的也算：装上以来不按年截断")
        XCTAssertEqual(y.recordsStart, date(2025, 12, 31, 23, 50))
        XCTAssertEqual(y.months.map { "\($0.year)-\($0.month)" }, ["2025-12", "2026-1", "2026-2", "2026-3"])
        XCTAssertEqual(y.months.map(\.count), [1, 1, 1, 0])
        XCTAssertEqual(y.latestStep, date(2026, 1, 1, 0, 10), "0:10 按深夜算，比 23:50 晚")
        XCTAssertEqual(y.activeDays, 3)
    }

    func testOneMonthHasNoBarsAndLongUseKeepsLastTwelve() throws {
        try step("a", .copy, at: date(2026, 11, 3))
        try step("b", .copy, at: date(2026, 11, 20))
        XCTAssertEqual(try build(now: date(2026, 11, 28)).months, [], "不满两个月不画柱子")
        XCTAssertEqual(try build(now: date(2026, 12, 1)).months.count, 2, "跨进第二个月就画")

        try step("c", .copy, at: date(2025, 1, 10))
        let long = try build(now: date(2026, 12, 2))
        XCTAssertEqual(long.months.count, Yearbook.maxMonths, "用了两年：只画最近 12 个月")
        XCTAssertEqual(long.months.first.map { "\($0.year)-\($0.month)" }, "2026-1")
        XCTAssertEqual(long.months.last.map { "\($0.year)-\($0.month)" }, "2026-12")
        XCTAssertEqual(long.count(.steps), 3, "总数仍是装上以来")
    }

    // MARK: 入口门槛

    func testEntryHiddenBelowTwentySteps() throws {
        for i in 0..<19 { try step("t\(i)", .copy, at: date(2026, 11, 1, 10, i)) }
        try store.logBar(event: "shown", app: "x", at: date(2026, 11, 1))      // 只弹出、没点，不算
        let s = try store.insert(request: SelectRequest(text: "no-choice", app: nil, url: nil, dry: false),
                                 profile: ContentClassifier.classify("x"), ranking: [.copy], at: date(2026, 11, 2))
        _ = s
        XCTAssertEqual(store.completedStepCount(), 19)
        XCTAssertFalse(Yearbook.entryVisible(steps: store.completedStepCount()), "19 次看不到入口")
        try step("t19", .copy, at: date(2026, 11, 3))
        XCTAssertEqual(store.completedStepCount(), 20)
        XCTAssertTrue(Yearbook.entryVisible(steps: store.completedStepCount()), "20 次出现")
    }

    @MainActor
    func testSidebarEntryFollowsThreshold() {
        let c = SinceCenter()
        c.stepCount = { 19 }
        c.refreshEntry()
        XCTAssertFalse(c.entryVisible)
        c.stepCount = { 20 }
        c.refreshEntry()
        XCTAssertTrue(c.entryVisible)
    }

    // MARK: 不泄露内容

    func testNoContentLeaks() throws {
        let secrets = ["我的银行卡号 6222 0000 1111", "password=hunter2", "Q4 裁员名单.xlsx", "机密会议纪要"]
        for (i, s) in secrets.enumerated() {
            try step(s, i % 2 == 0 ? .copy : .ask, at: date(2026, 10, i + 1), app: "com.secret.\(s)")
            try store.recordClip(text: "剪贴：" + s, app: "com.secret.clipboard", at: date(2026, 10, i + 1))
        }
        try store.logBar(event: "shown", app: "com.secret.bar", at: date(2026, 10, 1))
        let sources = try store.yearbookSources(calendar: cal)
        let y = Yearbook.build(sources: sources, now: date(2026, 12, 2), calendar: cal)
        XCTAssertFalse(y.isEmpty)

        try store.syncMonthlyTally(now: date(2026, 12, 2), calendar: cal)
        let tally = try store.monthlyTally()

        let json = String(data: try JSONEncoder().encode(y), encoding: .utf8)!
        let dump = json + String(describing: sources) + String(describing: y) + String(describing: tally)
        for s in secrets {
            XCTAssertFalse(dump.contains(s), "数据里不许出现选中 / 剪贴内容")
            XCTAssertFalse(dump.contains("剪贴：" + s))
        }
        for frag in ["com.secret", "secret.example.com", "hunter2", "xlsx", "银行", "机密"] {
            XCTAssertFalse(dump.contains(frag), "不许出现来源 App、网址、文件名：\(frag)")
        }
        XCTAssertEqual(Set(sources.steps.map(\.action)), ["copy", "ask"], "输入里只有动作 ID")
        XCTAssertEqual(Set(tally.values.flatMap(\.keys)), ["step", "step:copy", "step:ask", "bar_shown", "clip_saved"], "按月累计表只有固定指标名和动作 ID")
    }
}

/// 拿一份库的副本跑一遍（只在设了 ZAPTHEN_YEARBOOK_DB 时跑）：只把数字和动作 ID 写到 ZAPTHEN_YEARBOOK_OUT
final class YearbookProbe: XCTestCase {
    func testProbeCopy() throws {
        let env = ProcessInfo.processInfo.environment
        guard let db = env["ZAPTHEN_YEARBOOK_DB"], let out = env["ZAPTHEN_YEARBOOK_OUT"] else { throw XCTSkip("未设 ZAPTHEN_YEARBOOK_DB") }
        let store = try Store(path: db)
        let health = env["ZAPTHEN_YEARBOOK_HEALTH"].flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }
            .flatMap { try? JSONDecoder.health.decode(HealthFile.self, from: $0) }
        let y = Yearbook.build(sources: try store.yearbookSources(health: health), now: Date(), calendar: .current)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]; enc.dateEncodingStrategy = .iso8601
        try enc.encode(y).write(to: URL(fileURLWithPath: out))
        // 副本上顺手试一遍按月累计的补历史：两次结果一样
        try store.syncMonthlyTally(health: health)
        let first = try store.monthlyTally()
        try store.syncMonthlyTally(health: health)
        XCTAssertEqual(first, try store.monthlyTally())
        let totals = first.mapValues { $0.filter { !$0.key.hasPrefix("step:") } }
        try enc.encode(totals).write(to: URL(fileURLWithPath: out + ".tally.json"))
    }
}
