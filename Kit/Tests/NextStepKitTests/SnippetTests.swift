import XCTest
import SQLite3
@testable import NextStepKit

final class SnippetTests: XCTestCase {
    private var dir: URL!
    private var store: Store!
    private var vault: MemoryVault!
    private var service: SnippetService!
    private let fakeKey = "sk-proj-FAKEFAKEFAKEFAKEFAKEFAKE0123"

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("snip-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        vault = MemoryVault()
        service = SnippetService(store: store, vault: vault)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    /// 数据库文件（含 -wal）里一个字节都不许出现这段字
    private func databaseBytesContain(_ needle: String) -> Bool {
        let n = Data(needle.utf8)
        for suffix in ["", "-wal", "-shm"] {
            if let d = try? Data(contentsOf: URL(fileURLWithPath: store.path + suffix)), d.range(of: n) != nil { return true }
        }
        return false
    }

    func testSecretBodyOnlyInVault() throws {
        let rec = try XCTUnwrap(service.add(title: "OpenAI 测试 key", body: fakeKey, isSecret: true))
        XCTAssertEqual(rec.body, "")
        XCTAssertEqual(vault.get(SnippetService.vaultAccount(rec.id)), fakeKey)
        XCTAssertEqual(service.body(of: try XCTUnwrap(service.list().first)), fakeKey)
        let row = try XCTUnwrap(store.snippets().first)
        XCTAssertEqual(row.title, "OpenAI 测试 key"); XCTAssertEqual(row.body, ""); XCTAssertTrue(row.isSecret)
        XCTAssertFalse(databaseBytesContain(fakeKey), "数据库里查不到密钥正文")
        _ = try store.recentClips()
        XCTAssertFalse(databaseBytesContain(fakeKey))
    }

    func testPlainSnippetStaysInDatabase() throws {
        let rec = try XCTUnwrap(service.add(title: "地址", body: "上海市徐汇区某某路 1 号", isSecret: false, pinned: true))
        XCTAssertNil(vault.get(SnippetService.vaultAccount(rec.id)))
        XCTAssertEqual(service.body(of: rec), "上海市徐汇区某某路 1 号")
    }

    func testToggleSecretMovesBodyBetweenStores() throws {
        let rec = try XCTUnwrap(service.add(title: "t", body: "plain-body-xyz", isSecret: false))
        XCTAssertTrue(service.update(id: rec.id, title: "t", body: nil, isSecret: true, pinned: true))
        XCTAssertEqual(vault.get(SnippetService.vaultAccount(rec.id)), "plain-body-xyz")
        XCTAssertEqual(try store.snippets().first?.body, "")
        // 密钥片段改标题、正文留空 = 不改正文
        XCTAssertTrue(service.update(id: rec.id, title: "t2", body: nil, isSecret: true, pinned: true))
        XCTAssertEqual(vault.get(SnippetService.vaultAccount(rec.id)), "plain-body-xyz")
        // 取消密钥标记：正文回数据库，钥匙串条目删掉
        XCTAssertTrue(service.update(id: rec.id, title: "t2", body: nil, isSecret: false, pinned: true))
        XCTAssertNil(vault.get(SnippetService.vaultAccount(rec.id)))
        XCTAssertEqual(try store.snippets().first?.body, "plain-body-xyz")
    }

    func testDeleteRemovesVaultEntry() throws {
        let rec = try XCTUnwrap(service.add(title: "k", body: fakeKey, isSecret: true))
        service.delete(id: rec.id)
        XCTAssertNil(vault.get(SnippetService.vaultAccount(rec.id)))
        XCTAssertTrue(service.list().isEmpty)
    }

    func testPinAndReorder() throws {
        let a = try XCTUnwrap(service.add(title: "a", body: "1", isSecret: false, pinned: false))
        let b = try XCTUnwrap(service.add(title: "b", body: "2", isSecret: false, pinned: true))
        let c = try XCTUnwrap(service.add(title: "c", body: "3", isSecret: false, pinned: true))
        XCTAssertEqual(service.list().map(\.title), ["b", "c", "a"], "置顶的在前")
        service.reorder([c.id, b.id, a.id])
        XCTAssertEqual(service.list().map(\.title), ["c", "b", "a"])
        service.setPinned(id: a.id, true)
        XCTAssertEqual(service.list().map(\.title), ["c", "b", "a"])
    }

    // MARK: Shotbox 导入

    /// 造一个与 Shotbox 同表结构的夹具库（WAL 模式）
    private func makeShotboxFixture() throws -> URL {
        let url = dir.appendingPathComponent("shotbox.db")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        func exec(_ sql: String) { XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, sql) }
        exec("PRAGMA journal_mode=WAL")
        exec("""
        CREATE TABLE snippets(id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT, body TEXT, folder TEXT DEFAULT '', keyword TEXT DEFAULT '',
          pinned INTEGER DEFAULT 0, slot INTEGER DEFAULT 0, hk_keycode INTEGER DEFAULT 0, hk_mask INTEGER DEFAULT 0, hk_label TEXT DEFAULT '',
          created_at TEXT, updated_at TEXT, used_count INTEGER DEFAULT 0, last_used TEXT)
        """)
        exec("INSERT INTO snippets(title, body, pinned) VALUES ('OpenAI key', '\(fakeKey)', 1)")
        exec("INSERT INTO snippets(title, body, pinned) VALUES ('GitHub token', 'ghp_FAKEfakeFAKEfakeFAKEfakeFAKE0123456', 0)")
        exec("INSERT INTO snippets(title, body, pinned) VALUES ('Webhook 配置', 'token: webhookfake123456', 0)")
        exec("INSERT INTO snippets(title, body, pinned) VALUES ('公司地址', '上海市徐汇区某某路 1 号', 1)")
        exec("INSERT INTO snippets(title, body, pinned) VALUES ('空的', '   ', 0)")
        return url
    }

    private func fingerprint(_ url: URL) -> [Int] {
        var out: [Int] = []
        for suffix in ["", "-wal", "-shm"] {
            if let d = FileManager.default.contents(atPath: url.path + suffix) { out.append(d.count); out.append(d.hashValue) } else { out.append(-1) }
        }
        return out
    }

    func testShotboxImportMarksKeysAndLeavesSourceUntouched() throws {
        let fixture = try makeShotboxFixture()
        let before = fingerprint(fixture)
        let report = ShotboxImport.run(from: fixture, into: service)
        XCTAssertEqual(report.imported, 4)
        XCTAssertEqual(report.markedSecret, 3, "三条是密钥形态：前缀、前缀、名字: 值")
        XCTAssertFalse(report.failed)
        let byTitle = Dictionary(uniqueKeysWithValues: service.list().map { ($0.title, $0) })
        XCTAssertEqual(byTitle["OpenAI key"]?.isSecret, true)
        XCTAssertEqual(byTitle["GitHub token"]?.isSecret, true)
        XCTAssertEqual(byTitle["Webhook 配置"]?.isSecret, true)
        XCTAssertEqual(byTitle["公司地址"]?.isSecret, false)
        XCTAssertEqual(byTitle["OpenAI key"]?.pinned, true)
        XCTAssertEqual(byTitle["OpenAI key"].flatMap(service.body(of:)), fakeKey)
        XCTAssertFalse(databaseBytesContain(fakeKey), "导进来的密钥正文不在 Zapthen 的数据库里")
        XCTAssertEqual(fingerprint(fixture), before, "Shotbox 的库一个字节没动")
        let again = ShotboxImport.run(from: fixture, into: service)
        XCTAssertEqual(again.imported, 0); XCTAssertEqual(again.skippedDuplicate, 4)
    }

    /// 真机根因（0.10.0 build 22）：Shotbox 用的是 Python 自带的 SQLite，关库后删掉 -wal / -shm；
    /// 只读打开一个没有 -shm 的 WAL 库，第一条查询就报 SQLITE_CANTOPEN。旧夹具没删这两个文件（系统 SQLite 默认留着），所以没测出来。
    func testShotboxImportWhenShotboxHasNoShmFile() throws {
        let fixture = try makeShotboxFixture()
        for suffix in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: fixture.path + suffix) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.path + "-shm"))
        let before = fingerprint(fixture)
        let report = ShotboxImport.run(from: fixture, into: service)
        XCTAssertNil(report.failure)
        XCTAssertEqual(report.imported, 4)
        XCTAssertEqual(fingerprint(fixture), before, "Shotbox 的库一个字节没动，也没替它生成 -wal / -shm")
    }

    @MainActor func testImportResultShownOnImportRow() throws {
        let fixture = try makeShotboxFixture()
        let model = LibraryModel(store: store, vault: MemoryVault(), defaults: UserDefaults(suiteName: "zapthen.import.\(UUID().uuidString)")!, tab: .snippets)
        model.shotboxDatabase = fixture
        model.importFromShotbox()
        XCTAssertTrue(model.importNote.contains("4"), model.importNote)
        XCTAssertEqual(model.snippets.count, 4)
        model.shotboxDatabase = dir.appendingPathComponent("nope.db")
        model.importFromShotbox()
        XCTAssertEqual(model.importNote, L("没有找到 Shotbox 的片段"))
    }

    func testShotboxImportMissingDatabase() {
        let r = ShotboxImport.run(from: dir.appendingPathComponent("nope.db"), into: service)
        XCTAssertTrue(r.failed); XCTAssertEqual(r.imported, 0); XCTAssertEqual(r.failure, "no-database")
    }

    // MARK: 列表模型

    @MainActor func testClipListModelOrderAndDigits() {
        let now = Date()
        let clips = (1...12).map { ClipItem(id: Int64($0), text: "第 \($0) 条\n第二行", app: "com.apple.Safari", timestamp: now.addingTimeInterval(-Double($0) * 60), useCount: 0) }
        let snippets = [SnippetRecord(id: "s1", title: "地址", body: "上海", isSecret: false, pinned: true, order: 0),
                        SnippetRecord(id: "s2", title: "OpenAI key", body: "", isSecret: true, pinned: true, order: 1),
                        SnippetRecord(id: "s3", title: "没置顶", body: "x", isSecret: false, pinned: false, order: 2)]
        let m = ClipListModel(historyEnabled: true, currentPreview: "当前", clips: clips, snippets: snippets, now: now)
        XCTAssertEqual(m.rows.count, 1 + 9 + 3, "粘贴 + 最近 9 条 + 全部片段（置顶在前）")
        XCTAssertEqual(m.rows.first?.kind, .current)
        XCTAssertEqual(m.rows[1].digit, 1); XCTAssertEqual(m.rows[9].digit, 9)
        XCTAssertEqual(m.rows[1].title, "第 1 条 第二行", "多行折成一行")
        XCTAssertEqual(m.rows[11].kind, .snippet(id: "s2", secret: true))
        XCTAssertEqual(m.rows[11].title, "OpenAI key"); XCTAssertEqual(m.rows[11].detail, "", "密钥片段不显示正文")
        XCTAssertEqual(m.rows.last?.kind, .snippet(id: "s3", secret: false), "没置顶的排在置顶之后")
        var chosen: ClipRow?
        m.onChoose = { r, _ in chosen = r }
        m.chooseDigit(3)
        XCTAssertEqual(chosen?.kind, .history(id: 3))
        m.moveHighlight(-1)
        XCTAssertEqual(m.highlighted, m.rows.count - 1, "上移从顶回绕到底")
    }

    @MainActor func testClipListModelHistoryOffStillListsSnippets() {
        let clips = [ClipItem(id: 1, text: "x", app: nil, timestamp: Date(), useCount: 0)]
        let snippets = [SnippetRecord(id: "s2", title: "签名", body: "作者", isSecret: false, pinned: false, order: 0),
                        SnippetRecord(id: "s1", title: "地址", body: "上海", isSecret: false, pinned: true, order: 1)]
        let m = ClipListModel(historyEnabled: false, currentPreview: nil, clips: clips, snippets: snippets)
        XCTAssertEqual(m.rows.map(\.kind), [.current, .enableHistory, .snippet(id: "s1", secret: false), .snippet(id: "s2", secret: false)],
                       "历史关着不列历史，片段照列；没置顶的（如从 Shotbox 导入的）也列，排在置顶之后")
        XCTAssertEqual(m.rows[0].detail, "剪贴板是空的")
        let hidden = ClipListModel(historyEnabled: true, currentPreview: nil, currentHidden: true)
        XCTAssertEqual(hidden.rows[0].detail, "内容已隐藏")
    }
}
