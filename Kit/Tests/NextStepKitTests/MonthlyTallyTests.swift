import XCTest
import SQLite3
@testable import NextStepKit

/// 按月累计表：补历史、重复执行不重复计数、老库升级数据一条不少、迁移失败不挡打开、只存数字
final class MonthlyTallyTests: XCTestCase {
    private var dir: URL!
    private var path: String!
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }()

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-tally-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        path = dir.appendingPathComponent("t.sqlite").path
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }

    private func open() throws -> Store {
        let s = try Store(path: path)
        s.clipRetention = { .forever }
        s.excludedApps = { [] }
        return s
    }

    private func step(_ s: Store, _ text: String, _ a: ActionID, _ at: Date) throws {
        let id = try s.insert(request: SelectRequest(text: text, app: "com.x", url: nil, dry: false), profile: ContentClassifier.classify(text), ranking: [a], at: at)
        try s.markChosen(id: id, action: a, rank: 1)
    }

    /// 直接用 sqlite3 在文件上跑一句（模拟老版本的库 / 坏表）
    private func raw(_ sql: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, sql)
    }

    private func rowCounts(_ s: Store) throws -> [String: Int] {
        var out: [String: Int] = [:]
        for t in ["selections", "bar_log", "clips", "app_usage", "items"] { out[t] = Int(try s.scalarInt("SELECT COUNT(*) FROM \(t)")) }
        return out
    }

    private func seed(_ s: Store) throws {
        try step(s, "a", .copy, date(2026, 10, 19))
        try step(s, "b", .copy, date(2026, 10, 20))
        try step(s, "c", .google, date(2026, 11, 2))
        try s.logBar(event: "shown", app: "x", at: date(2026, 10, 19))
        try s.logBar(event: "shown", app: "x", at: date(2026, 11, 2))
        try s.logBar(event: "miss", app: "x", at: date(2026, 11, 2))
        try s.recordClip(text: "c1", app: nil, at: date(2026, 10, 25))
        try s.recordClip(text: "c2", app: nil, at: date(2026, 11, 5))
        try s.recordClip(text: "c1", app: nil, at: date(2026, 11, 6))        // 去重：不算新的
        try s.logAppUsage(bundle: "com.x", kind: .panelOpen, at: date(2026, 11, 28))
        try s.logAppUsage(bundle: "com.x", kind: .panelOpen, at: date(2026, 12, 1))
        try s.logAppUsage(bundle: "com.x", kind: .front, at: date(2026, 12, 1))
    }

    private func health() -> HealthFile {
        var f = HealthFile()
        var a = HealthDay(day: "2026-11-30"); a.cups = 4; a.naturalRests = 1
        var b = HealthDay(day: "2026-12-01"); b.cups = 2
        var today = HealthDay(day: "2026-12-02"); today.cups = 1
        f.days = [a, b, today]
        return f
    }

    func testBackfillAndRepeatDoesNotDoubleCount() throws {
        let s = try open()
        try seed(s)
        let now = date(2026, 12, 2, 20)
        try s.syncMonthlyTally(health: health(), now: now, calendar: cal)
        let first = try s.monthlyTally()
        XCTAssertEqual(first["2026-10"]?["step"], 2)
        XCTAssertEqual(first["2026-10"]?["step:copy"], 2)
        XCTAssertEqual(first["2026-11"]?["step:google"], 1)
        XCTAssertEqual(first["2026-10"]?["bar_shown"], 1)
        XCTAssertEqual(first["2026-11"]?["bar_shown"], 1, "漏弹不算弹出")
        XCTAssertEqual((first["2026-10"]?["clip_saved"] ?? 0) + (first["2026-11"]?["clip_saved"] ?? 0), 2, "剪贴按自增序号：同一段复制两次只算一次")
        XCTAssertEqual(first["2026-11"]?["panel_open"], 1)
        XCTAssertEqual(first["2026-12"]?["panel_open"], 1)
        XCTAssertEqual(first["2026-11"]?["water"], 4)
        XCTAssertEqual(first["2026-11"]?["rest"], 1)
        XCTAssertEqual(first["2026-12"]?["water"], 2, "今天还没过完，今天的 1 杯不记")

        // 重复执行：一样
        for _ in 0..<3 { try s.syncMonthlyTally(health: health(), now: now, calendar: cal) }
        XCTAssertEqual(try s.monthlyTally(), first, "重复执行不重复计数")

        // 之后的新记录：只加新的
        try step(s, "d", .copy, date(2026, 12, 3))
        try s.recordClip(text: "c3", app: nil, at: date(2026, 12, 3))
        try s.logAppUsage(bundle: "com.x", kind: .panelOpen, at: date(2026, 12, 3))
        var hf = health(); var d3 = HealthDay(day: "2026-12-03"); d3.cups = 5; hf.days.append(d3)
        try s.syncMonthlyTally(health: hf, now: date(2026, 12, 4, 9), calendar: cal)
        let later = try s.monthlyTally()
        XCTAssertEqual(later["2026-12"]?["step"], 1)
        XCTAssertEqual(later["2026-12"]?["clip_saved"], 1)
        XCTAssertEqual(later["2026-12"]?["panel_open"], 2)
        XCTAssertEqual(later["2026-12"]?["water"], 2 + 1 + 5, "12-02 过完了补上，12-03 也记上")
        XCTAssertEqual(later["2026-11"], first["2026-11"], "老月份不动")
    }

    func testShortRetentionKeepsCountingAfterRowsAreGone() throws {
        let s = try open()
        try seed(s)
        try s.syncMonthlyTally(health: health(), now: date(2026, 12, 2, 20), calendar: cal)
        // 健康记账和面板记录过期被清掉、剪贴历史被清空：累计表里的数不退
        try s.clearClips()
        try raw("DELETE FROM app_usage")
        var empty = HealthFile(); empty.days = []
        try s.syncMonthlyTally(health: empty, now: date(2026, 12, 2, 21), calendar: cal)
        let t = try s.monthlyTally()
        XCTAssertEqual(t["2026-11"]?["water"], 4, "只增不减")
        XCTAssertEqual(t["2026-12"]?["panel_open"], 1)
        XCTAssertEqual((t["2026-10"]?["clip_saved"] ?? 0) + (t["2026-11"]?["clip_saved"] ?? 0), 2)
    }

    func testFirstBackfillPutsAlreadyPrunedClipsInFirstMonth() throws {
        let s = try open()
        s.clipRetention = { .oneDay }
        try step(s, "a", .copy, date(2026, 10, 19))
        try s.recordClip(text: "old1", app: nil, at: date(2026, 10, 19))
        try s.recordClip(text: "old2", app: nil, at: date(2026, 10, 25))
        try s.recordClip(text: "new", app: nil, at: date(2026, 12, 1))       // 前两条被淘汰
        try s.syncMonthlyTally(now: date(2026, 12, 1, 13), calendar: cal)
        let t = try s.monthlyTally()
        XCTAssertEqual(t["2026-12"]?["clip_saved"], 1)
        XCTAssertEqual(t["2026-10"]?["clip_saved"], 2, "看不到时间的那两条记在第一条记录所在的月")
        try s.syncMonthlyTally(now: date(2026, 12, 1, 14), calendar: cal)
        XCTAssertEqual(try s.monthlyTally(), t)
    }

    // MARK: 升级

    func testUpgradeFromOldStoreKeepsEveryRowAndBackfills() throws {
        do {
            let s = try open()
            try seed(s)
            _ = try s.saveNote(NoteDraft(text: "一条笔记"), app: nil, page: nil, now: date(2026, 11, 1))
        }
        // 模拟老版本的库：没有这两张表
        try raw("DROP TABLE monthly_tally; DROP TABLE tally_marks;")
        let before: [String: Int] = try { let s = try Store(path: path); return try rowCounts(s) }()
        // Store(path:) 本身会补建表，所以上面再删一次，保证下面这次打开就是「老库首次升级」
        try raw("DROP TABLE IF EXISTS monthly_tally; DROP TABLE IF EXISTS tally_marks;")

        let s = try open()
        XCTAssertEqual(try rowCounts(s), before, "升级后原有数据一条不少")
        XCTAssertEqual(before["selections"], 3)
        XCTAssertEqual(before["clips"], 2)
        try s.syncMonthlyTally(health: health(), now: date(2026, 12, 2, 20), calendar: cal)
        try s.syncMonthlyTally(health: health(), now: date(2026, 12, 2, 20), calendar: cal)
        let t = try s.monthlyTally()
        XCTAssertEqual(t["2026-10"]?["step"], 2)
        XCTAssertEqual(t["2026-11"]?["step"], 1)
        XCTAssertEqual(try rowCounts(s), before, "补历史只读老表")
    }

    func testBrokenTallyTableDoesNotBlockStore() throws {
        do { let s = try open(); try seed(s) }
        // 同名表结构不对（例如别的版本留下的）：打开照常，原有功能照常，折算失败但不抛到启动
        try raw("DROP TABLE monthly_tally; CREATE TABLE monthly_tally (x INTEGER);")
        let s = try open()
        XCTAssertEqual(try s.todayStats(now: date(2026, 11, 2), calendar: cal).chosen, 1)
        try s.recordClip(text: "still works", app: nil, at: date(2026, 12, 2))
        XCTAssertEqual(try s.recentClips(limit: 5).count, 3)
        XCTAssertThrowsError(try s.syncMonthlyTally(now: date(2026, 12, 2), calendar: cal))
        // 事务回滚：水位没有半截写进去
        var marks = 0
        try s.stepRows("SELECT COUNT(*) FROM tally_marks", []) { marks = Int(sqlite3_column_int64($0, 0)) }
        XCTAssertEqual(marks, 0)
        XCTAssertEqual(try Yearbook.build(sources: s.yearbookSources(calendar: cal), now: date(2026, 12, 2), calendar: cal).count(.steps), 3)
    }

    func testSchemaOnlyHoldsNumbers() throws {
        let s = try open()
        var cols: [String] = []
        try s.stepRows("PRAGMA table_info(monthly_tally)", []) { cols.append(String(cString: sqlite3_column_text($0, 1))) }
        XCTAssertEqual(cols, ["month", "metric", "count"])
    }
}

/// 埋点：两个新事件在白名单里，不带数字明细；「装上以来」出现同一天只记一次
final class SinceTelemetryTests: XCTestCase {
    func testEventsAreWhitelistedAndCarryNoNumbers() {
        for e in [TelemetryEvent.tallyShownSince, .yearbookShareSince(via: .save), .yearbookShareSince(via: .copy)] {
            let allowed = TelemetryEvent.allowedKeys[e.name]
            XCTAssertNotNil(allowed, e.name)
            XCTAssertTrue(Set(e.properties.keys).isSubset(of: allowed ?? []), e.name)
            XCTAssertFalse(e.properties.values.contains { $0 is Int || $0 is Double }, "不上报数字：\(e.name)")
        }
        XCTAssertEqual(TelemetryEvent.tallyShownSince.name, "tally_shown_since")
        XCTAssertEqual(TelemetryEvent.yearbookShareSince(via: .copy).name, "yearbook_share_since")
        XCTAssertTrue(SettingsPageName.allowed.contains("since"))
    }

    @MainActor
    func testShownOncePerDay() {
        let d = UserDefaults(suiteName: "zapthen.since.\(UUID().uuidString)")!
        let c = SinceCenter()
        c.defaults = d
        c.markShown(today: "2026-12-02")
        XCTAssertEqual(d.string(forKey: SinceCenter.shownDayKey), "2026-12-02")
        let sink = CountingSink()
        Telemetry.shared.sink = sink
        defer { Telemetry.shared.sink = nil }
        c.markShown(today: "2026-12-02")
        XCTAssertEqual(sink.names.filter { $0 == "tally_shown_since" }.count, 0, "同一天第二次不发")
        c.markShown(today: "2026-12-03")
        XCTAssertEqual(sink.names.filter { $0 == "tally_shown_since" }.count, Telemetry.shared.enabled ? 1 : 0)
    }

    final class CountingSink: TelemetrySink, @unchecked Sendable {
        var names: [String] = []
        func send(event: String, properties: [String: Any]) { names.append(event) }
        func flush() {}
    }
}
