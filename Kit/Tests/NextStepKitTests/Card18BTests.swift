import XCTest
import SQLite3
@testable import NextStepKit

/// 卡 18（0.18.0）第二段：片段缩写展开——缩写校验、缓冲与匹配、占位符、替换计划、存储（缩写 / 软删 / 老库迁移）、编辑页校验
final class Card18BTests: XCTestCase {
    private var dir: URL!
    private var store: Store!
    private var service: SnippetService!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("c18b-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        service = SnippetService(store: store, vault: MemoryVault())
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    // MARK: 缩写校验

    func testAbbrValidation() {
        let others = [(title: "日期", abbr: ";dd"), (title: "地址", abbr: "addr")]
        XCTAssertNil(SnippetAbbr.validate("", others: others), "空 = 不用缩写")
        XCTAssertNil(SnippetAbbr.validate(";tt", others: others))
        XCTAssertEqual(SnippetAbbr.validate("x", others: others), .tooShort)
        XCTAssertEqual(SnippetAbbr.validate(String(repeating: "a", count: 17), others: others), .tooLong)
        XCTAssertEqual(SnippetAbbr.validate("a b", others: others), .hasSpace)
        XCTAssertEqual(SnippetAbbr.validate(";dd", others: others), .duplicate("日期"))
        XCTAssertEqual(SnippetAbbr.validate("x;dd", others: others), .suffixConflict("日期"), "一个是另一个的结尾")
        XCTAssertEqual(SnippetAbbr.validate("dd", others: others), .suffixConflict("日期"))
        XCTAssertEqual(SnippetAbbr.validate("my addr", others: others), .hasSpace)
        XCTAssertEqual(SnippetAbbr.validate(" ;tt ", others: others), nil, "首尾空白先去掉")
        XCTAssertFalse(SnippetAbbr.Problem.duplicate("日期").text.isEmpty)
    }

    // MARK: 缓冲与匹配

    func testEngineMatchesAtTheEndAndClearsAfterHit() {
        var e = ExpansionEngine(entries: [AbbrEntry(id: "1", abbr: ";dd"), AbbrEntry(id: "2", abbr: ";addr")])
        XCTAssertNil(e.feed(.chars(";")))
        XCTAssertNil(e.feed(.chars("d")))
        XCTAssertEqual(e.feed(.chars("d"))?.id, "1")
        XCTAssertTrue(e.buffer.isEmpty, "展开后缓冲清空，展开出的字符不会再触发")
        XCTAssertEqual(e.feed(.chars("你好;addr"))?.id, "2", "前面有别的字符也认")
    }

    func testEngineClearsOnSpaceReturnArrowsAndBackspaceUndoesOneChar() {
        var e = ExpansionEngine(entries: [AbbrEntry(id: "1", abbr: ";dd")])
        _ = e.feed(.chars(";d")); XCTAssertNil(e.feed(.chars(" "))); XCTAssertTrue(e.buffer.isEmpty)
        _ = e.feed(.chars(";d")); _ = e.feed(.reset); XCTAssertNil(e.feed(.chars("d")))
        _ = e.feed(.chars(";dx")); _ = e.feed(.backspace)
        XCTAssertEqual(e.feed(.chars("d"))?.id, "1", "退格删掉一个字符后接着打")
        XCTAssertNil(e.feed(.backspace), "空缓冲退格不出错")
        XCTAssertNil(e.feed(.chars("\r")), "回车 / 控制字符清空")
    }

    func testEngineBufferNeverExceeds16AndKeepsNoHistory() {
        var e = ExpansionEngine(entries: [])
        _ = e.feed(.chars(String(repeating: "abc", count: 50)))
        XCTAssertEqual(e.buffer.count, SnippetAbbr.maxLength)
        e.reset()
        XCTAssertTrue(e.buffer.isEmpty)
    }

    func testEngineWordBoundaryForLetterAbbreviations() {
        var e = ExpansionEngine(entries: [AbbrEntry(id: "1", abbr: "dd")])
        XCTAssertNil(e.feed(.chars("add")), "单词里的 dd 不触发")
        e.reset()
        XCTAssertEqual(e.feed(.chars("x.dd"))?.id, "1", "前一个字符不是字母 / 数字就触发")
        e.reset()
        XCTAssertEqual(e.feed(.chars("dd"))?.id, "1")
    }

    func testEngineLongestWins() {
        // 编辑页不允许互为结尾的缩写；引擎自己仍保证：同时命中时取最长
        var e = ExpansionEngine(entries: [AbbrEntry(id: "short", abbr: ";a"), AbbrEntry(id: "long", abbr: "x;a")])
        XCTAssertEqual(e.feed(.chars("x;a"))?.id, "long")
        e = ExpansionEngine(entries: [AbbrEntry(id: "short", abbr: ";a"), AbbrEntry(id: "long", abbr: "x;a")])
        XCTAssertEqual(e.feed(.chars("y;a"))?.id, "short")
    }

    // MARK: 占位符

    func testTemplatePlaceholders() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let loc = Locale(identifier: "en_US")
        let now = Date(timeIntervalSince1970: 1_793_000_000)       // 2026-10-26 07:33:20 UTC
        let r = SnippetTemplate.render("[{date}|{time}|{datetime}|{clipboard}]", now: now, locale: loc, calendar: cal, clipboard: { "剪贴板里的字" })
        XCTAssertEqual(r.text.replacingOccurrences(of: "\u{202F}", with: " "), "[Oct 26, 2026|7:33 AM|Oct 26, 2026 at 7:33 AM|剪贴板里的字]")
        XCTAssertNil(r.cursorOffset)
        XCTAssertEqual(SnippetTemplate.render("[{clipboard}]", clipboard: { nil }).text, "[]", "取不到剪贴板就是空")
    }

    func testTemplateCursorUsesFirstAndStripsTheRest() {
        let r = SnippetTemplate.render("你好{cursor}世界{cursor}!")
        XCTAssertEqual(r.text, "你好世界!")
        XCTAssertEqual(r.cursorOffset, 2)
        XCTAssertEqual(SnippetTemplate.render("a😀{cursor}b").cursorOffset, 3, "按 UTF-16 单位算")
        XCTAssertNil(SnippetTemplate.render("没有光标").cursorOffset)
    }

    // MARK: 替换计划

    private final class FakeField: ExpansionTarget {
        var text: String?; var sel: NSRange?; var writable = true; var corruptWrite = false; var denySelection = false
        init(_ t: String?, _ s: NSRange?) { text = t; sel = s }
        var fieldText: String? { text }
        var selection: NSRange? { sel }
        func setSelection(_ r: NSRange) -> Bool { if denySelection { return false }; sel = r; return true }
        func replaceSelection(with s: String) -> Bool {
            guard writable, let sel, let t = text else { return false }
            text = (t as NSString).replacingCharacters(in: sel, with: corruptWrite ? s + "?" : s)
            self.sel = NSRange(location: sel.location + (s as NSString).length, length: 0)
            return true
        }
    }

    func testPlannerReplacesAbbreviationBeforeCaretAndPlacesCursor() {
        let f = FakeField("你好 ;dd", NSRange(location: 6, length: 0))
        let out = ExpansionPlanner.apply(abbr: ";dd", rendered: SnippetTemplate.render("日期：{cursor}。"), to: f)
        XCTAssertEqual(out, .replaced)
        XCTAssertEqual(f.text, "你好 日期：。")
        XCTAssertEqual(f.sel, NSRange(location: 3 + 3, length: 0))
    }

    func testPlannerMidTextAndEndPositions() {
        let f = FakeField("前 ;dd 后", NSRange(location: 5, length: 0))
        XCTAssertEqual(ExpansionPlanner.apply(abbr: ";dd", rendered: RenderedSnippet(text: "XYZ", cursorOffset: nil), to: f), .replaced)
        XCTAssertEqual(f.text, "前 XYZ 后"); XCTAssertEqual(f.sel, NSRange(location: 5, length: 0))
    }

    func testPlannerRefusesWhenAbbreviationIsNotThereOrTextIsSelected() {
        var f = FakeField("hello ;d", NSRange(location: 8, length: 0))
        XCTAssertEqual(ExpansionPlanner.apply(abbr: ";dd", rendered: RenderedSnippet(text: "X", cursorOffset: nil), to: f), .mismatch)
        XCTAssertEqual(f.text, "hello ;d")
        f = FakeField("abc ;dd", NSRange(location: 4, length: 3))
        XCTAssertEqual(ExpansionPlanner.apply(abbr: ";dd", rendered: RenderedSnippet(text: "X", cursorOffset: nil), to: f), .mismatch, "有选中文字不展开")
        f = FakeField(";dd", NSRange(location: 1, length: 0))
        XCTAssertEqual(ExpansionPlanner.apply(abbr: ";dd", rendered: RenderedSnippet(text: "X", cursorOffset: nil), to: f), .mismatch, "光标不在缩写后面")
    }

    func testPlannerReportsUnsupportedAndReadbackFailure() {
        XCTAssertEqual(ExpansionPlanner.apply(abbr: ";dd", rendered: RenderedSnippet(text: "X", cursorOffset: nil), to: FakeField(nil, nil)), .unsupported)
        let ro = FakeField("a ;dd", NSRange(location: 5, length: 0)); ro.writable = false
        XCTAssertEqual(ExpansionPlanner.apply(abbr: ";dd", rendered: RenderedSnippet(text: "X", cursorOffset: nil), to: ro), .unsupported)
        XCTAssertEqual(ro.sel, NSRange(location: 5, length: 0), "写不成就把选区放回去")
        let bad = FakeField("a ;dd", NSRange(location: 5, length: 0)); bad.corruptWrite = true
        XCTAssertEqual(ExpansionPlanner.apply(abbr: ";dd", rendered: RenderedSnippet(text: "XY", cursorOffset: nil), to: bad), .replaced, "多出来的字符不影响前缀回读")
        class Liar: ExpansionTarget {
            var fieldText: String? { "wrong" }; var selection: NSRange? { NSRange(location: 5, length: 0) }
            func setSelection(_ r: NSRange) -> Bool { true }; func replaceSelection(with s: String) -> Bool { true }
        }
        let liar = Liar()
        XCTAssertEqual(ExpansionPlanner.apply(abbr: "ng", rendered: RenderedSnippet(text: "ZZ", cursorOffset: nil), to: liar), .failed, "回读对不上就报失败，不重试")
    }

    // MARK: 存储

    func testSnippetAbbreviationPersistsAndIsUnique() throws {
        let a = try XCTUnwrap(service.add(title: "日期", body: "{date}", isSecret: false, abbr: ";dd"))
        XCTAssertEqual(a.abbr, ";dd")
        XCTAssertNil(service.add(title: "重复", body: "x", isSecret: false, abbr: ";dd"), "缩写重复存不进去")
        XCTAssertNil(service.add(title: "互为结尾", body: "x", isSecret: false, abbr: "x;dd"))
        let b = try XCTUnwrap(service.add(title: "无缩写", body: "b", isSecret: false))
        XCTAssertNil(b.abbr)
        XCTAssertEqual(service.abbreviations(), [AbbrEntry(id: a.id, abbr: ";dd")])
        XCTAssertTrue(service.update(id: b.id, title: "无缩写", body: nil, isSecret: false, pinned: false, abbr: .some(";bb")))
        XCTAssertFalse(service.update(id: b.id, title: "无缩写", body: nil, isSecret: false, pinned: false, abbr: .some(";dd")))
        XCTAssertTrue(service.update(id: b.id, title: "无缩写", body: nil, isSecret: false, pinned: false), "不传缩写 = 不改")
        XCTAssertEqual(service.list().first { $0.id == b.id }?.abbr, ";bb")
        XCTAssertTrue(service.update(id: b.id, title: "无缩写", body: nil, isSecret: false, pinned: false, abbr: .some(nil)))
        XCTAssertNil(service.list().first { $0.id == b.id }?.abbr, "传 nil 清掉缩写")
    }

    func testSecretSnippetCanHaveAbbreviationAndBodyStaysInVault() throws {
        let vault = MemoryVault()
        let svc = SnippetService(store: store, vault: vault)
        let s = try XCTUnwrap(svc.add(title: "令牌", body: "tok-123", isSecret: true, abbr: ";tk"))
        XCTAssertEqual(svc.body(of: try XCTUnwrap(svc.list().first { $0.id == s.id })), "tok-123")
        XCTAssertEqual(try store.snippets().first { $0.id == s.id }?.body, "")
    }

    func testSoftDeleteLeavesATombstoneForSync() throws {
        let a = try XCTUnwrap(service.add(title: "日期", body: "{date}", isSecret: false, abbr: ";dd"))
        let before = try XCTUnwrap(try store.snippetsIncludingDeleted().first { $0.id == a.id }).updated
        XCTAssertGreaterThan(before, 0)
        Thread.sleep(forTimeInterval: 0.01)
        service.delete(id: a.id)
        XCTAssertTrue(service.list().isEmpty)
        XCTAssertTrue(service.abbreviations().isEmpty, "删了的片段不再展开")
        let tomb = try XCTUnwrap(try store.snippetsIncludingDeleted().first { $0.id == a.id })
        XCTAssertTrue(tomb.deleted); XCTAssertEqual(tomb.body, ""); XCTAssertNil(tomb.abbr); XCTAssertGreaterThan(tomb.updated, before)
        XCTAssertNotNil(service.add(title: "换回来", body: "x", isSecret: false, abbr: ";dd"), "墓碑不占用缩写")
    }

    func testUpdatedStampMovesOnEdit() throws {
        let a = try XCTUnwrap(service.add(title: "a", body: "1", isSecret: false))
        let t0 = try XCTUnwrap(try store.snippets().first).updated
        Thread.sleep(forTimeInterval: 0.01)
        XCTAssertTrue(service.update(id: a.id, title: "a2", body: "2", isSecret: false, pinned: false))
        XCTAssertGreaterThan(try XCTUnwrap(try store.snippets().first).updated, t0)
    }

    func testOldSnippetsTableIsMigrated() throws {
        let path = dir.appendingPathComponent("old.sqlite").path
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        sqlite3_exec(db, """
        CREATE TABLE snippets (id TEXT PRIMARY KEY, title TEXT NOT NULL, body TEXT NOT NULL DEFAULT '', secret INTEGER NOT NULL DEFAULT 0, pinned INTEGER NOT NULL DEFAULT 0, sort_order INTEGER NOT NULL DEFAULT 0, created REAL NOT NULL);
        INSERT INTO snippets (id, title, body, secret, pinned, sort_order, created) VALUES ('s1', '旧片段', '旧正文', 0, 1, 0, 1700000000);
        """, nil, nil, nil)
        sqlite3_close(db)
        let migrated = try Store(path: path)
        let row = try XCTUnwrap(try migrated.snippets().first)
        XCTAssertEqual(row.title, "旧片段"); XCTAssertEqual(row.body, "旧正文"); XCTAssertTrue(row.pinned)
        XCTAssertNil(row.abbr); XCTAssertFalse(row.deleted)
        XCTAssertEqual(row.updated, 1_700_000_000, "老行的 updated 用创建时间补上")
    }

    func testChangeNotificationCarriesNoContent() {
        let exp = expectation(description: "didChange")
        var info: [AnyHashable: Any]?
        let token = NotificationCenter.default.addObserver(forName: SnippetService.didChange, object: nil, queue: nil) { n in info = n.userInfo; exp.fulfill() }
        defer { NotificationCenter.default.removeObserver(token) }
        _ = service.add(title: "t", body: "b", isSecret: false, abbr: ";zz")
        wait(for: [exp], timeout: 1)
        XCTAssertNil(info)
    }

    // MARK: 编辑页

    @MainActor func testLibraryEditorValidatesAbbreviation() throws {
        let suite = UserDefaults(suiteName: "c18b.lib.\(UUID().uuidString)")!
        _ = service.add(title: "日期", body: "{date}", isSecret: false, abbr: ";dd")
        let model = LibraryModel(store: store, vault: MemoryVault(), defaults: suite, tab: .snippets)
        model.newSnippet()
        model.draft.title = "新的"; model.draft.body = "正文"
        XCTAssertNil(model.abbrProblem); XCTAssertTrue(model.canSaveDraft)
        model.draft.abbr = ";dd"
        XCTAssertEqual(model.abbrProblem, .duplicate("日期")); XCTAssertFalse(model.canSaveDraft)
        model.draft.abbr = "a b"
        XCTAssertEqual(model.abbrProblem, .hasSpace)
        model.draft.abbr = ";nn"
        XCTAssertTrue(model.saveDraft())
        XCTAssertEqual(SnippetService(store: store, vault: MemoryVault()).list().first { $0.title == "新的" }?.abbr, ";nn")
        // 改已有片段时不和自己比
        model.draft.abbr = ";nn"
        XCTAssertNil(model.abbrProblem)
    }

    func testDeviceIdentityIsStable() {
        let d = UserDefaults(suiteName: "c18b.dev.\(UUID().uuidString)")!
        let a = DeviceIdentity.current(d)
        XCTAssertEqual(a, DeviceIdentity.current(d)); XCTAssertEqual(UUID(uuidString: a)?.uuidString.lowercased(), a)
    }
}
