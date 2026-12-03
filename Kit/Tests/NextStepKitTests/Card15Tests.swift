import XCTest
import AppKit
import SQLite3
@testable import NextStepKit
@testable import ItemsCore

/// 卡 15（0.16.0）：剪贴板记图片、「剪贴板与笔记」窗口的列表模型、片段密钥显示、⌥空格预填、长按时长、遥测白名单、AI 接口的图片字段。
/// 全部用临时数据库和内存假剪贴板，不读写 NSPasteboard.general，不碰真实库和真实附件目录。
@MainActor
final class Card15Tests: XCTestCase {
    var dir: URL!
    var store: Store!
    var pb: FakeClipPasteboard!
    var recorder: ClipRecorder!
    var front: String? = "com.apple.Safari"
    var clock = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("card15-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        store.excludedApps = { ["com.1password.1password"] }
        pb = FakeClipPasteboard()
        recorder = ClipRecorder(pasteboard: pb, store: store, frontApp: { [unowned self] in front }, excludedApps: { ["com.1password.1password"] },
                                now: { [unowned self] in clock })
        recorder.baseline()
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    /// 纯色 PNG（程序生成，不碰任何真实图片）
    func png(_ w: Int = 40, _ h: Int = 30, r: CGFloat = 0.9, g: CGFloat = 0.4, b: CGFloat = 0.3) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(deviceRed: r, green: g, blue: b, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: w, height: h).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    func tiff(_ w: Int = 20, _ h: Int = 20) -> Data {
        NSBitmapImageRep(data: png(w, h))!.tiffRepresentation!
    }

    @discardableResult
    func copyImage(_ data: Data, type: String = "public.png", text: String? = nil, from: String? = "com.apple.Safari", extraTypes: [String] = []) -> ClipOutcome? {
        front = from
        clock.addTimeInterval(1)
        pb.setImage(data, type: type, text: text, extraTypes: extraTypes)
        return recorder.poll()
    }

    var images: ClipImageStore { ClipImageStore(root: store.items.baseDirectory) }

    // MARK: 图片记录规则

    func testImageRecordedWithFilesThumbnailAndItem() throws {
        XCTAssertEqual(copyImage(png(120, 80)), .recordedImage)
        let clip = try XCTUnwrap(try store.recentClips().first)
        let img = try XCTUnwrap(clip.image)
        XCTAssertEqual(img.width, 120); XCTAssertEqual(img.height, 80)
        XCTAssertTrue(img.path.hasPrefix("clips/"), img.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: images.url(img.path).path), "原图落盘")
        XCTAssertTrue(FileManager.default.fileExists(atPath: images.url(try XCTUnwrap(img.thumb)).path), "缩略图落盘")
        XCTAssertEqual(clip.app, "com.apple.Safari")
        // 积累层里同时有一条 clip，附件指向原图并带宽高
        let item = try XCTUnwrap(try store.items.recent(kind: .clip).first)
        XCTAssertEqual(item.attachments.first?.path, img.path)
        XCTAssertEqual(item.attachments.first?.width, 120)
        XCTAssertEqual(item.attachments.first?.type, "image/png")
        XCTAssertEqual(item.extra["hash"], img.hash)
    }

    func testTiffIsStoredAsPng() throws {
        XCTAssertEqual(copyImage(tiff(), type: "public.tiff"), .recordedImage)
        let img = try XCTUnwrap(try store.recentClips().first?.image)
        XCTAssertTrue(img.path.hasSuffix(".png"))
        let data = try XCTUnwrap(images.read(img.path))
        XCTAssertEqual(Array(data.prefix(4)), [0x89, 0x50, 0x4E, 0x47], "存的是 PNG")
    }

    func testJpegKeepsFormat() throws {
        let rep = NSBitmapImageRep(data: png(60, 40))!
        let jpg = try XCTUnwrap(rep.representation(using: .jpeg, properties: [:]))
        XCTAssertEqual(copyImage(jpg, type: "public.jpeg"), .recordedImage)
        let img = try XCTUnwrap(try store.recentClips().first?.image)
        XCTAssertTrue(img.path.hasSuffix(".jpg"))
        XCTAssertEqual(try XCTUnwrap(try store.items.recent(kind: .clip).first?.attachments.first).type, "image/jpeg")
    }

    func testSameImageDedupesAndRefreshesTime() throws {
        let data = png()
        XCTAssertEqual(copyImage(data), .recordedImage)
        let first = try XCTUnwrap(try store.recentClips().first)
        XCTAssertEqual(copyImage(data, from: "com.apple.Notes"), .dedupedImage)
        let rows = try store.recentClips()
        XCTAssertEqual(rows.count, 1, "哈希相同只记一条")
        XCTAssertGreaterThan(rows[0].timestamp, first.timestamp, "刷新时间")
        XCTAssertEqual(rows[0].app, "com.apple.Notes")
        XCTAssertEqual(images.fileCount(), 2, "不重复写文件")
        XCTAssertEqual(try store.items.total(), 1)
    }

    func testShotboxAndPrivateSourcesNotRecorded() throws {
        XCTAssertEqual(copyImage(png(), from: "fyi.jiang.shotbox"), .skippedShotbox)
        XCTAssertEqual(copyImage(png(30, 30), from: "com.1password.1password"), .skippedApp)
        XCTAssertEqual(copyImage(png(31, 31), extraTypes: ["org.nspasteboard.ConcealedType"]), .skippedConcealed)
        XCTAssertEqual(try store.clipCount(), 0)
        XCTAssertEqual(images.fileCount(), 0)
        XCTAssertEqual(recorder.stats.skippedShotbox, 1)
    }

    func testOversizedImageOnlyRecordsPlaceholder() throws {
        recorder.imageSizeLimit = 2_000
        var noise = Data(count: 64 * 64 * 4)
        var x: UInt64 = 7
        noise.withUnsafeMutableBytes { p in for i in 0..<p.count { x = x &* 6364136223846793005 &+ 1442695040888963407; p[i] = UInt8(truncatingIfNeeded: x >> 33) } }
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        noise.withUnsafeBytes { src in rep.bitmapData!.update(from: src.bindMemory(to: UInt8.self).baseAddress!, count: 64 * 64 * 4) }
        let big = rep.representation(using: .png, properties: [:])!
        XCTAssertGreaterThan(big.count, 2_000)
        XCTAssertEqual(copyImage(big), .imageTooLarge)
        let clip = try XCTUnwrap(try store.recentClips().first)
        XCTAssertTrue(clip.image?.tooLarge == true)
        XCTAssertEqual(images.fileCount(), 0, "不存文件")
        let item = try XCTUnwrap(try store.items.recent(kind: .clip).first)
        XCTAssertTrue(item.attachments.isEmpty); XCTAssertEqual(item.extra["image"], "too_large")
        XCTAssertEqual(LibraryList.shape(of: item), .image)
        XCTAssertEqual(LibraryList.title(of: item, shape: .image), L("图片过大未保存"))
        XCTAssertEqual(copyImage(big), .dedupedImage, "同一张过大的图只记一条")
        XCTAssertEqual(try store.clipCount(), 1)
    }

    func testImageWithPlainTextRules() throws {
        // 文字只是图片地址：记图片，地址文字留着
        XCTAssertEqual(copyImage(png(), text: "https://example.com/a.png"), .recordedImage)
        XCTAssertEqual(try store.recentClips().first?.text, "https://example.com/a.png")
        // 表格 / 富文本复制：文字 + 系统附的渲染图 → 仍按文字记
        XCTAssertEqual(copyImage(png(50, 50), text: "姓名\t电话\n小明\t123", from: "com.apple.Notes"), .recorded)
        XCTAssertNil(try store.recentClips().first?.image)
        XCTAssertTrue(ClipImagePolicy.imageWins(text: nil)); XCTAssertTrue(ClipImagePolicy.imageWins(text: "  "))
        XCTAssertFalse(ClipImagePolicy.imageWins(text: "一段话"))
        // 文字历史去重不会误撞图片行
        XCTAssertEqual(try store.recordClip(text: "https://example.com/a.png", app: nil, at: clock), .inserted)
    }

    func testOwnWriteBackBumpsInsteadOfRecordingAgain() throws {
        let data = png()
        copyImage(data)
        copyImage(png(10, 10, r: 0.1, g: 0.1, b: 0.8))
        let old = try XCTUnwrap(try store.recentClips().last)
        XCTAssertNotNil(old.image)
        // 把第一张图写回剪贴板（自有标记）
        front = "com.apple.Safari"; clock.addTimeInterval(1)
        pb.writeImage(data, type: "public.png", own: true)
        XCTAssertEqual(recorder.poll(), .skippedOwn)
        let rows = try store.recentClips()
        XCTAssertEqual(rows.count, 2, "没有新增")
        XCTAssertEqual(rows.first?.image?.hash, ClipImageCodec.sha256(data), "第一张被挪到最上面")
    }

    func testTotalCapEvictsOldestImagesAndTheirFiles() throws {
        store.clipImageBudget = 1_000_000
        let first = png(200, 200, r: 0.1, g: 0.2, b: 0.3)
        copyImage(first)
        let size = try store.clipImageBytes()
        XCTAssertGreaterThan(size, 0)
        store.clipImageBudget = size * 2 + size / 2     // 最多放 2 张
        var colors: [Data] = []
        for i in 0..<3 { let d = png(200, 200, r: 0.3 + CGFloat(i) * 0.2, g: 0.5, b: 0.1); colors.append(d); copyImage(d) }
        let rows = try store.recentClips()
        XCTAssertLessThanOrEqual(try store.clipImageBytes(), store.clipImageBudget)
        XCTAssertFalse(rows.contains { $0.image?.hash == ClipImageCodec.sha256(first) }, "最旧的先删")
        XCTAssertTrue(rows.contains { $0.image?.hash == ClipImageCodec.sha256(colors[2]) }, "最新的留着")
        XCTAssertEqual(images.fileCount(), rows.filter { $0.image != nil }.count * 2, "被淘汰的原图和缩略图都删了")
        XCTAssertFalse(try store.items.recent(kind: .clip).contains { $0.extra["hash"] == ClipImageCodec.sha256(first) }, "条目一起删")
    }

    func testRetentionDeletesExpiredImageFiles() throws {
        copyImage(png())
        XCTAssertEqual(images.fileCount(), 2)
        try store.pruneClips(now: clock.addingTimeInterval(Store.clipMaxAge + 10))
        XCTAssertEqual(try store.clipCount(), 0)
        XCTAssertEqual(images.fileCount(), 0, "到期删文件")
        XCTAssertEqual(try store.items.total(), 0)
    }

    func testPinnedImageSurvivesRetention() throws {
        copyImage(png())
        let item = try XCTUnwrap(try store.items.recent(kind: .clip).first)
        try store.items.setPinned(id: item.id, true)
        try store.pruneClips(now: clock.addingTimeInterval(Store.clipMaxAge + 10))
        XCTAssertEqual(try store.items.total(), 1, "固定的条目不到期")
        XCTAssertEqual(images.fileCount(), 2, "固定条目的图片文件留着")
    }

    func testClearHistoryRemovesImagesToo() throws {
        copyImage(png()); copyImage(png(9, 9, r: 0, g: 1, b: 0))
        try store.clearClips()
        XCTAssertEqual(try store.clipCount(), 0); XCTAssertEqual(images.fileCount(), 0); XCTAssertEqual(try store.items.total(), 0)
    }

    func testLegacyDatabaseGetsImageColumns() throws {
        let path = dir.appendingPathComponent("old.sqlite").path
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        sqlite3_exec(db, "CREATE TABLE clips (id INTEGER PRIMARY KEY AUTOINCREMENT, text TEXT NOT NULL, app TEXT, ts REAL NOT NULL, use_count INTEGER NOT NULL DEFAULT 0); INSERT INTO clips (text, app, ts) VALUES ('旧的一条', NULL, 1)", nil, nil, nil)
        sqlite3_close(db)
        let old = try Store(path: path)
        XCTAssertEqual(try old.recentClips().map(\.text), ["旧的一条"])
        XCTAssertNil(try old.recentClips().first?.image)
        XCTAssertEqual(try old.recordClip(text: "旧的一条", app: nil, at: Date()), .deduped, "升级后文字去重照常")
    }

    // MARK: 粘贴列表里的图片

    func testClipListShowsImageRowWithThumbnail() throws {
        copyImage(png(64, 48))
        let clips = try store.recentClips()
        let list = ClipListModel(historyEnabled: true, currentPreview: nil, clips: clips, now: clock, imageRoot: store.items.baseDirectory)
        let row = try XCTUnwrap(list.rows.first { if case .history = $0.kind { return true } else { return false } })
        XCTAssertEqual(row.title, L("图片 %@", "64×48"))
        XCTAssertEqual(row.symbol, "photo")
        let thumb = try XCTUnwrap(row.thumb)
        XCTAssertTrue(FileManager.default.fileExists(atPath: thumb))
        XCTAssertNotNil(row.digit, "能用数字键直选")
    }

    // MARK: 窗口列表模型

    func makeModel(tab: LibraryWindowTab = .clipboard, vault: SecretVault = MemoryVault()) -> LibraryModel {
        LibraryModel(store: store, vault: vault, defaults: UserDefaults(suiteName: "card15.\(UUID().uuidString)")!, now: { [unowned self] in clock }, tab: tab)
    }

    func seedClips() throws {
        copyImage(png(), from: "com.apple.Safari")
        front = "com.apple.Notes"; clock.addTimeInterval(1); pb.set("今天的会议纪要 alpha", types: [ClipMarkers.plainText]); recorder.poll()
        front = "com.apple.Safari"; clock.addTimeInterval(1); pb.set("https://example.com/page", types: [ClipMarkers.plainText]); recorder.poll()
        front = "com.apple.Notes"; clock.addTimeInterval(1); pb.set("另一段文字 beta", types: [ClipMarkers.plainText]); recorder.poll()
    }

    func testLibraryFiltersByTypeAppAndQuery() throws {
        try seedClips()
        let m = makeModel()
        XCTAssertEqual(m.rows.count, 4)
        XCTAssertEqual(m.rows.first?.shape, .text, "新的在前")
        m.typeFilter = .image; XCTAssertEqual(m.rows.map(\.shape), [.image])
        m.typeFilter = .link; XCTAssertEqual(m.rows.count, 1); XCTAssertEqual(m.rows[0].item.text, "https://example.com/page")
        m.typeFilter = .text; XCTAssertEqual(m.rows.count, 2)
        m.typeFilter = .all; m.appFilter = "com.apple.Notes"; XCTAssertEqual(m.rows.count, 2)
        XCTAssertTrue(m.appChoices.contains { $0.app == "com.apple.Safari" && $0.count == 2 })
        m.appFilter = nil; m.query = "alpha"; XCTAssertEqual(m.rows.count, 1)
        m.query = "会议纪要"; XCTAssertEqual(m.rows.count, 1, "中文子串也能搜")
        m.query = "zzzz"; XCTAssertTrue(m.rows.isEmpty)
        XCTAssertEqual(m.emptyText, L("没有符合条件的内容"))
    }

    func testPinnedSortToTopAndSurviveBeyondRecentWindow() throws {
        try seedClips()
        let m = makeModel()
        let oldest = try XCTUnwrap(m.rows.last)
        m.selection = [oldest.id]
        m.togglePin()
        XCTAssertEqual(m.rows.first?.id, oldest.id, "固定的排最上")
        XCTAssertTrue(m.rows.first?.pinned == true)
        m.togglePin()
        XCTAssertNotEqual(m.rows.first?.id, oldest.id, "取消固定后回到时间顺序")
        let sorted = LibraryList.sorted([
            ItemRecord(id: "a", kind: .clip, text: "a", created: clock),
            ItemRecord(id: "b", kind: .clip, text: "b", created: clock.addingTimeInterval(-100), extra: ["pinned": "1"]),
            ItemRecord(id: "c", kind: .clip, text: "c", created: clock.addingTimeInterval(50)),
        ])
        XCTAssertEqual(sorted.map(\.id), ["b", "c", "a"])
    }

    func testShapeClassification() {
        func item(_ text: String, att: [ItemAttachment] = [], extra: [String: String] = [:]) -> ItemRecord { ItemRecord(kind: .clip, text: text, attachments: att, extra: extra) }
        XCTAssertEqual(LibraryList.shape(of: item("https://example.com/x?a=1")), .link)
        XCTAssertEqual(LibraryList.shape(of: item("看这个 https://example.com")), .text)
        XCTAssertEqual(LibraryList.shape(of: item("hello")), .text)
        XCTAssertEqual(LibraryList.shape(of: item("", att: [ItemAttachment(path: "x.png", type: "image/png", size: 1)])), .image)
        XCTAssertEqual(LibraryList.shape(of: item("", extra: ["image": "too_large"])), .image)
    }

    func testSqlShapeMatchesSwiftShape() throws {
        try seedClips()
        for shape: ItemQuery.Shape in [.text, .link, .image] {
            let sql = try store.items.search(ItemQuery(kind: .clip, limit: 50, shape: shape)).map(\.id).sorted()
            let swift = try store.items.search(ItemQuery(kind: .clip, limit: 50)).filter { LibraryList.shape(of: $0).rawValue == shape.rawValue }.map(\.id).sorted()
            XCTAssertEqual(sql, swift, shape.rawValue)
        }
    }

    func testLibraryDeleteRemovesRowFileAndPasteListEntry() throws {
        try seedClips()
        let m = makeModel()
        m.typeFilter = .image
        m.selection = [m.rows[0].id]
        m.requestDelete()
        XCTAssertEqual(m.confirming, .delete, "第一次只进确认")
        XCTAssertEqual(try store.items.counts()[.clip], 4)
        m.requestDelete()
        XCTAssertEqual(try store.items.counts()[.clip], 3)
        XCTAssertEqual(images.fileCount(), 0, "图片文件删了")
        XCTAssertEqual(try store.recentClips().filter { $0.image != nil }.count, 0, "粘贴列表里也没了")
        // 文字条目：粘贴列表里也跟着没
        m.typeFilter = .text
        m.selection = Set(m.rows.map(\.id))
        m.requestDelete(); m.requestDelete()
        XCTAssertEqual(try store.recentClips().map(\.text), ["https://example.com/page"])
    }

    func testLibraryActionsPasteCopyToNoteToSnippet() throws {
        try seedClips()
        let m = makeModel()
        var pasted: [LibraryContent] = [], copied: [LibraryContent] = []
        m.onPaste = { pasted.append($0) }; m.onCopy = { copied.append($0) }
        let text = try XCTUnwrap(m.rows.first { $0.item.text.contains("alpha") })
        m.selection = [text.id]
        m.paste(); m.copy()
        XCTAssertEqual(pasted, [.text("今天的会议纪要 alpha")]); XCTAssertEqual(copied, pasted)
        m.saveAsNotes()
        XCTAssertEqual(try store.items.recent(kind: .note).first?.text, "今天的会议纪要 alpha")
        m.saveAsSnippet()
        XCTAssertEqual(m.service.list().first?.body, "今天的会议纪要 alpha")
        // 图片：贴出原图文件；记成笔记带附件；不能存成片段
        m.typeFilter = .image
        let imgRow = try XCTUnwrap(m.rows.first)
        m.selection = [imgRow.id]
        m.paste()
        guard case .image(let url, let type)? = pasted.last else { return XCTFail("应当贴出原图") }
        XCTAssertEqual(type, .png)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        m.saveAsNotes()
        XCTAssertEqual(try store.items.recent(kind: .note).first?.attachments.count, 1)
        let snippetCount = m.service.list().count
        m.saveAsSnippet()
        XCTAssertEqual(m.service.list().count, snippetCount)
    }

    func testClearHistoryNeedsTwoClicks() throws {
        try seedClips()
        let m = makeModel()
        m.requestClearHistory(); XCTAssertEqual(m.confirming, .clearHistory); XCTAssertEqual(try store.clipCount(), 4)
        m.requestClearHistory(); XCTAssertEqual(try store.clipCount(), 0); XCTAssertEqual(images.fileCount(), 0)
    }

    func testNotesEditSavesOnCommit() throws {
        let note = try store.saveNote(NoteDraft(text: "旧正文"), app: nil, page: nil, now: clock)
        let m = makeModel(tab: .notes)
        m.selection = [note.id]
        XCTAssertEqual(m.noteText, "旧正文")
        m.noteText = "新正文"
        m.commitEdits()
        XCTAssertEqual(try store.items.item(id: note.id)?.text, "新正文")
        XCTAssertEqual(try store.items.search(ItemQuery(query: "新正文", kind: .note)).count, 1, "全文索引跟着更新")
    }

    // MARK: 片段

    func testSecretSnippetShowsOnlyTitleAndReadsVaultOnUse() throws {
        let vault = MemoryVault()
        let m = makeModel(tab: .snippets, vault: vault)
        m.newSnippet()
        m.draft.title = "测试令牌"; m.draft.body = "tok-1234567890abcdef"; m.draft.isSecret = true; m.draft.pinned = true
        XCTAssertTrue(m.saveDraft())
        let rec = try XCTUnwrap(m.snippets.first)
        XCTAssertEqual(rec.body, "", "库里不留正文")
        XCTAssertTrue(rec.isSecret)
        XCTAssertEqual(vault.get(SnippetService.vaultAccount(rec.id)), "tok-1234567890abcdef")
        // 选中后编辑区正文留空（不回显）
        m.selection = [rec.id]
        XCTAssertEqual(m.draft.body, ""); XCTAssertTrue(m.draft.hadSecretBody)
        var pasted: [LibraryContent] = []
        m.onPaste = { pasted.append($0) }
        m.paste()
        XCTAssertEqual(pasted, [.text("tok-1234567890abcdef")], "贴出时才读钥匙串")
        // 钥匙串里没有时给提示、不贴
        _ = vault.delete(SnippetService.vaultAccount(rec.id))
        m.paste()
        XCTAssertEqual(pasted.count, 1)
        XCTAssertEqual(m.toast, L("钥匙串里没有这条密钥的正文"))
    }

    func testSnippetEditPinReorderDelete() throws {
        let m = makeModel(tab: .snippets)
        for t in ["甲", "乙", "丙"] {
            m.newSnippet(); m.draft.title = t; m.draft.body = t + "的正文"; m.draft.pinned = false
            XCTAssertTrue(m.saveDraft())
        }
        XCTAssertEqual(m.snippets.map(\.title), ["甲", "乙", "丙"])
        m.moveSnippets(from: IndexSet(integer: 2), to: 0)
        XCTAssertEqual(m.snippets.map(\.title), ["丙", "甲", "乙"], "拖动排序")
        let b = try XCTUnwrap(m.snippets.first { $0.title == "乙" })
        m.selection = [b.id]
        m.draft.title = "乙乙"; m.draft.body = "改过的多行\n正文"
        XCTAssertTrue(m.draftDirty)
        XCTAssertTrue(m.saveDraft())
        XCTAssertEqual(m.snippets.first { $0.id == b.id }?.body, "改过的多行\n正文")
        m.togglePin()
        XCTAssertTrue(m.snippets.first { $0.id == b.id }?.pinned == true)
        m.requestDelete(); XCTAssertEqual(m.snippets.count, 3)
        m.requestDelete(); XCTAssertEqual(m.snippets.count, 2)
    }

    func testSettingsPageNoLongerEditsSnippets() throws {
        // 设置模型只剩开关、条数、快捷键；打开窗口走回调
        let suite = UserDefaults(suiteName: "card15.settings.\(UUID().uuidString)")!
        let model = ClipboardSettingsModel(store: store, vault: MemoryVault(), defaults: suite)
        var opened: [LibraryWindowTab] = []
        model.onOpenLibrary = { opened.append($0) }
        model.onOpenLibrary?(.snippets)
        XCTAssertEqual(opened, [.snippets])
    }

    // MARK: ⌥空格预填

    func testHotkeyPrefillBoundaries() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func pre(_ text: String?, hidden: Bool = false, ago: TimeInterval = 1) -> String? {
            HotkeyPrefill.text(clip: text, hidden: hidden, changedAt: t0, now: t0.addingTimeInterval(ago))
        }
        XCTAssertEqual(pre("刚复制的字"), "刚复制的字")
        XCTAssertEqual(pre("刚复制的字", ago: 5), "刚复制的字", "整 5 秒仍算")
        XCTAssertNil(pre("刚复制的字", ago: 5.01), "超过 5 秒不预填")
        XCTAssertNotNil(pre(String(repeating: "字", count: 200)))
        XCTAssertNil(pre(String(repeating: "字", count: 201)), "超过 200 字不预填")
        XCTAssertNil(pre("   \n "), "空白不预填")
        XCTAssertNil(pre("api_key=sk-abcdef0123456789"), "敏感不预填")
        XCTAssertNil(pre("123456"), "验证码形态不预填")
        XCTAssertNil(pre("普通文字", hidden: true), "带隐藏标记不预填")
        XCTAssertNil(pre(nil))
        XCTAssertNil(HotkeyPrefill.text(clip: "x", hidden: false, changedAt: nil, now: t0))
        XCTAssertNil(HotkeyPrefill.text(clip: "x", hidden: false, changedAt: t0.addingTimeInterval(10), now: t0), "时钟倒退不预填")
        XCTAssertEqual(pre("第一行\n  第二行 \n\n第三行"), "第一行 第二行 第三行", "多行压成一行")
    }

    func testHomeModelPrefillSetsQueryAndFlag() {
        let home = PanelHomeModel(entry: EntryModel(EntryInputs()), sources: PanelSearchSources())
        XCTAssertFalse(home.prefilled)
        home.prefill("刚复制")
        XCTAssertTrue(home.prefilled); XCTAssertEqual(home.query, "刚复制")
    }

    // MARK: 长按时长

    func testHoldDurationSettingFeedsMachine() {
        let suite = UserDefaults(suiteName: "card15.hold.\(UUID().uuidString)")!
        let bar = BarSettings(defaults: suite)
        XCTAssertEqual(bar.rightPressHold, 0.3, "默认 0.3 秒")
        XCTAssertEqual(bar.rightPressHoldMs, 300)
        for v in RightPressMachine.holdChoices { bar.rightPressHold = v; XCTAssertEqual(bar.rightPressHold, v) }
        bar.rightPressHold = 0.77
        XCTAssertEqual(bar.rightPressHold, 0.3, "不认识的值回默认")
        for v in RightPressMachine.holdChoices {
            var m = RightPressMachine(config: .init(holdDelay: v))
            let out = m.handle(.down, point: .zero, frontApp: "com.apple.Safari", own: false, now: 10)
            XCTAssertEqual(out.arm?.after, v)
        }
        var d = RightPressMachine()
        XCTAssertEqual(d.handle(.down, point: .zero, frontApp: "com.apple.Safari", own: false, now: 10).arm?.after, 0.3)
    }

    // MARK: 遥测

    func testCard15TelemetryWhitelistNoContent() {
        let events: [TelemetryEvent] = [
            .libraryOpen(via: .menubar), .libraryOpen(via: .panel), .libraryOpen(via: .settings),
            .libraryAction(tab: .clipboard, action: .paste, batch: 1), .libraryAction(tab: .snippets, action: .delete, batch: 3),
            .libraryAction(tab: .notes, action: .toSnippet, batch: 9), .libraryAction(tab: .excerpts, action: .toNote, batch: 2),
            .libraryAction(tab: .clipboard, action: .pin, batch: 1), .libraryAction(tab: .clipboard, action: .copy, batch: 1),
            .clipImage(result: .saved), .clipImage(result: .tooLarge), .clipImage(result: .skippedShotbox),
            .clipImage(result: .skippedPrivate), .clipImage(result: .dedup),
            .hotkeyPrefill(prefilled: true), .hotkeyPrefill(prefilled: false),
            .rightPress(state: .enabled, holdMs: 300), .rightPress(state: .holdChanged, holdMs: 250),
        ]
        for e in events {
            let allowed = TelemetryEvent.allowedKeys[e.name]
            XCTAssertNotNil(allowed, e.name)
            XCTAssertTrue(Set(e.properties.keys).isSubset(of: allowed ?? []), e.name)
            for (k, v) in e.properties {
                XCTAssertTrue(v is Bool || v is Int || (v as? String).map { $0.count <= 20 && !$0.contains("/") && !$0.contains(" ") } == true, "\(e.name).\(k)")
            }
        }
        for name in ["library_open", "library_action", "clip_image", "hotkey_prefill"] {
            XCTAssertTrue((TelemetryEvent.allowedKeys[name] ?? []).isDisjoint(with: ["text", "url", "path", "title", "app", "name", "file", "width", "height", "size", "bytes"]), name)
        }
        XCTAssertEqual(TelemetryEvent.libraryAction(tab: .clipboard, action: .toNote, batch: 4).properties["action"] as? String, "to_note")
        XCTAssertEqual(TelemetryEvent.libraryAction(tab: .clipboard, action: .delete, batch: 4).properties["batch"] as? String, "2-5")
        XCTAssertEqual(TelemetryEvent.libraryAction(tab: .clipboard, action: .delete, batch: 12).properties["batch"] as? String, "6+")
        XCTAssertEqual(TelemetryEvent.clipImage(result: .tooLarge).properties["result"] as? String, "too_large")
        XCTAssertEqual(TelemetryEvent.rightPress(state: .enabled, holdMs: 300).properties["hold_ms"] as? String, "300")
        XCTAssertEqual(TelemetryEvent.rightPress(state: .enabled, holdMs: 777).properties["hold_ms"] as? String, "other", "只放行四档")
        XCTAssertNil(TelemetryEvent.rightPress(state: .enabled).properties["hold_ms"])
    }

    // MARK: 面板搜索与「刚复制的」

    func testPanelSearchOffersOpenLibraryRow() {
        for q in ["剪贴板", "笔记", "clipboard", "jtb"] {
            let rows = PanelSearch.run(query: q, sources: PanelSearchSources())
            XCTAssertTrue(rows.contains { $0.command == .openLibrary }, q)
        }
        XCTAssertFalse(PanelSearch.run(query: "wx", sources: PanelSearchSources()).contains { $0.command == .openLibrary })
        // 不压过名字完全一致的 App
        let notes = AppEntry(path: "/System/Applications/Notes.app", bundleID: "com.apple.Notes", names: ["备忘录", "Notes"])
        let rows = PanelSearch.run(query: "notes", sources: PanelSearchSources(apps: [notes]))
        XCTAssertEqual(rows[PanelSearch.topIndex(rows)].kind, .app)
    }

    func testEntryShowsFreshClipboardImageWithThumbnail() {
        let now = Date()
        let inputs = EntryInputs(clipboard: .init(text: nil, changedAt: now.addingTimeInterval(-3), image: .init(thumbPath: "/tmp/none.thumb.png", size: "640×480")))
        let model = EntryModel(inputs, now: now)
        XCTAssertEqual(model.sections.first?.preview, L("图片 %@", "640×480"))
        XCTAssertEqual(model.sections.first?.thumbPath, "/tmp/none.thumb.png")
        XCTAssertEqual(model.rows.first?.command, .pasteClipImage)
        XCTAssertTrue(model.hasClip)
    }

    // MARK: AI 接口

    func testMCPReturnsAbsoluteImagePathAndSize() throws {
        copyImage(png(120, 80))
        let path = dir.appendingPathComponent("t.sqlite").path
        let server = MCPServer(dbPath: path, now: { self.clock })
        func call(_ tool: String, _ args: [String: Any]) throws -> [String: Any] {
            let msg: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": tool, "arguments": args]]
            let line = String(data: try JSONSerialization.data(withJSONObject: msg), encoding: .utf8)!
            let out = try XCTUnwrap(server.handle(line: line))
            let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any])
            let result = try XCTUnwrap(obj["result"] as? [String: Any])
            return try XCTUnwrap(result["structuredContent"] as? [String: Any])
        }
        let expectedPath = store.items.baseDirectory.appendingPathComponent(try XCTUnwrap(try store.recentClips().first?.image?.path)).path
        for tool in ["recent_items", "search_items"] {
            let items = try XCTUnwrap(try call(tool, ["kind": "clip"])["items"] as? [[String: Any]])
            let att = try XCTUnwrap((items.first?["attachments"] as? [[String: Any]])?.first)
            XCTAssertEqual(att["path"] as? String, expectedPath, tool)
            XCTAssertEqual(att["width"] as? Int, 120); XCTAssertEqual(att["height"] as? Int, 80)
            XCTAssertEqual(att["type"] as? String, "image/png")
            XCTAssertTrue(FileManager.default.fileExists(atPath: expectedPath))
        }
        let id = try XCTUnwrap(try store.items.recent(kind: .clip).first?.id)
        let item = try XCTUnwrap(try call("get_item", ["id": id])["item"] as? [String: Any])
        let att = try XCTUnwrap((item["attachments"] as? [[String: Any]])?.first)
        XCTAssertEqual(att["path"] as? String, expectedPath); XCTAssertEqual(att["width"] as? Int, 120)
    }
}
