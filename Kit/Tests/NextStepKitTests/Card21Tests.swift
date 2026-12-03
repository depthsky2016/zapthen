import XCTest
import AppKit
@testable import NextStepKit
@testable import ItemsCore

/// 0.21.0 卡 21：笔记本——新建、自动保存、空笔记清理、删除可撤销、粘贴图片、列表标题 / 摘要 / 排序、
/// 剪贴板读写（私有命名剪贴板）、云盘镜像与同步里的内联图片、遥测白名单、面板「新建笔记」。
/// 全部用临时库与临时目录，不碰 NSPasteboard.general，不写真实云盘。
@MainActor
final class Card21Tests: XCTestCase {
    var dir: URL!
    var store: Store!
    var clock = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        Localizer.languageOverride = "zh-Hans"
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("card21-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    func makeModel(tab: LibraryWindowTab = .notes) -> LibraryModel {
        LibraryModel(store: store, vault: MemoryVault(), defaults: UserDefaults(suiteName: "card21.\(UUID().uuidString)")!, now: { [unowned self] in clock }, tab: tab)
    }

    func png(_ w: Int = 40, _ h: Int = 30) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(deviceRed: 0.9, green: 0.4, blue: 0.3, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: w, height: h).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    @discardableResult
    func seed(_ text: String, at offset: TimeInterval = 0) throws -> ItemRecord {
        try store.saveNote(NoteDraft(text: text), app: nil, page: nil, now: clock.addingTimeInterval(offset))
    }

    // MARK: 新建

    func testNewNoteCreatesSelectsAndFocuses() throws {
        let m = makeModel()
        XCTAssertTrue(m.rows.isEmpty)
        XCTAssertEqual(m.emptyText, "还没有笔记")
        let id = try XCTUnwrap(m.newNote(via: .button))
        XCTAssertEqual(m.selection, [id])
        XCTAssertEqual(m.editingNoteID, id)
        XCTAssertEqual(m.noteText, "")
        XCTAssertEqual(m.noteFocusToken, 1)
        XCTAssertEqual(m.rows.first?.title, "新笔记", "还没写字时列表显示「新笔记」")
        XCTAssertEqual(try store.items.item(id: id)?.kind, .note)
    }

    func testNewNoteSwitchesTabAndReusesEmptyOne() throws {
        try seed("已有一条")
        let m = makeModel(tab: .clipboard)
        let id = try XCTUnwrap(m.newNote(via: .cmdN))
        XCTAssertEqual(m.tab, .notes)
        let again = m.newNote(via: .cmdN)
        XCTAssertEqual(again, id, "当前这条还是空的就直接聚焦，不再多建")
        XCTAssertEqual(try store.items.recent(kind: .note, limit: 10).count, 2)
        XCTAssertEqual(m.noteFocusToken, 2)
    }

    func testNewNoteClearsActiveSearchSoItIsVisible() throws {
        try seed("苹果")
        let m = makeModel()
        m.query = "苹果"
        let id = try XCTUnwrap(m.newNote(via: .button))
        XCTAssertEqual(m.query, "")
        XCTAssertTrue(m.rows.contains { $0.id == id })
    }

    func testEmptyNewNoteIsRemovedWhenLeaving() throws {
        let keep = try seed("保留的")
        let m = makeModel()
        let blank = try XCTUnwrap(m.newNote(via: .button))
        m.selection = [keep.id]
        XCTAssertNil(try store.items.item(id: blank), "什么都没写就离开：不留空笔记")
        let second = try XCTUnwrap(m.newNote(via: .button))
        m.noteText = "写了字"
        m.selection = [keep.id]
        XCTAssertEqual(try store.items.item(id: second)?.text, "写了字", "写了字的会存下来")
    }

    func testFinishEditingDropsEmptyAndFlushesText() throws {
        let m = makeModel()
        let blank = try XCTUnwrap(m.newNote(via: .button))
        m.finishEditing()
        XCTAssertNil(try store.items.item(id: blank))
        let id = try XCTUnwrap(m.newNote(via: .button))
        m.noteText = "关窗前写的"
        m.finishEditing()
        XCTAssertEqual(try store.items.item(id: id)?.text, "关窗前写的")
        XCTAssertTrue(m.selection.isEmpty)
    }

    // MARK: 自动保存

    func testAutosaveAfterAPause() throws {
        let m = makeModel()
        let id = try XCTUnwrap(m.newNote(via: .button))
        m.noteText = "停顿后自动存"
        XCTAssertEqual(try store.items.item(id: id)?.text, "", "还没到 1 秒")
        let saved = expectation(description: "saved")
        DispatchQueue.main.asyncAfter(deadline: .now() + LibraryModel.noteSaveDelay + 0.5) { saved.fulfill() }
        wait(for: [saved], timeout: LibraryModel.noteSaveDelay + 3)
        XCTAssertEqual(try store.items.item(id: id)?.text, "停顿后自动存")
        XCTAssertEqual(m.rows.first?.title, "停顿后自动存")
    }

    func testSwitchingNotesSavesPreviousImmediately() throws {
        let a = try seed("甲", at: 0), b = try seed("乙", at: 1)
        let m = makeModel()
        m.selection = [a.id]
        m.noteText = "甲改过"
        m.selection = [b.id]
        XCTAssertEqual(try store.items.item(id: a.id)?.text, "甲改过")
        XCTAssertEqual(m.noteText, "乙")
        XCTAssertEqual(try store.items.item(id: b.id)?.text, "乙", "切过去没动的不改")
    }

    // MARK: 列表

    func testRowTitleSummaryAndOrderByLastEdit() throws {
        let old = try seed("# 周报\n本周做了三件事\n第二件", at: 0)
        let new = try seed("买菜", at: 10)
        var m = makeModel()
        XCTAssertEqual(m.rows.map(\.id), [new.id, old.id], "新建的在前")
        let r = try XCTUnwrap(m.rows.first { $0.id == old.id })
        XCTAssertEqual(r.title, "周报")
        XCTAssertEqual(r.summary, "本周做了三件事 第二件")
        clock = clock.addingTimeInterval(100)
        m.selection = [old.id]
        m.noteText = "# 周报\n又改了一下"
        m.commitEdits()
        m = makeModel()
        XCTAssertEqual(m.rows.first?.id, old.id, "改过的笔记排到最前（按最后修改时间）")
    }

    // MARK: 删除可撤销

    func testDeleteIsUndoableAndKeepsAttachmentUntilPurged() throws {
        let n = try store.saveNote(NoteDraft(text: "带图的笔记", image: png()), app: nil, page: nil, now: clock)
        let file = store.items.baseDirectory.appendingPathComponent(try XCTUnwrap(n.attachments.first).path)
        let m = makeModel()
        m.selection = [n.id]
        m.requestDelete()                         // 笔记不再二次确认
        XCTAssertNil(try store.items.item(id: n.id))
        XCTAssertEqual(m.undoCount, 1)
        XCTAssertEqual(m.toast, "已删除")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "撤销窗口里附件文件还在")
        m.undoDelete()
        XCTAssertEqual(try store.items.item(id: n.id)?.text, "带图的笔记")
        XCTAssertEqual(try store.items.item(id: n.id)?.attachments.count, 1)
        XCTAssertEqual(m.selection, [n.id])
        XCTAssertEqual(m.undoCount, 0)
        // 再删一次，让窗口过去
        m.requestDelete()
        m.purgePendingDeletes()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "过了撤销窗口才真删附件")
        XCTAssertEqual(m.undoCount, 0)
        m.undoDelete()
        XCTAssertNil(try store.items.item(id: n.id), "过期后撤销无效")
    }

    func testDeletingTwiceFinalizesTheFirst() throws {
        let a = try store.saveNote(NoteDraft(text: "甲", image: png()), app: nil, page: nil, now: clock)
        let b = try seed("乙", at: 1)
        let fileA = store.items.baseDirectory.appendingPathComponent(try XCTUnwrap(a.attachments.first).path)
        let m = makeModel()
        m.selection = [a.id]; m.requestDelete()
        m.selection = [b.id]; m.requestDelete()
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileA.path))
        m.undoDelete()
        XCTAssertNil(try store.items.item(id: a.id), "只能撤销最近一次")
        XCTAssertNotNil(try store.items.item(id: b.id))
    }

    func testOtherTabsKeepTwoStepDelete() throws {
        try store.saveNote(NoteDraft(text: "摘录"), app: nil, page: nil, now: clock)
        let excerpt = ItemRecord(kind: .excerpt, text: "一段摘录", created: clock)
        try store.items.insert(excerpt)
        let m = makeModel(tab: .excerpts)
        m.selection = [excerpt.id]
        m.requestDelete()
        XCTAssertEqual(m.confirming, .delete)
        XCTAssertNotNil(try store.items.item(id: excerpt.id))
    }

    // MARK: 图片

    func testPastedImageBecomesAttachmentAndInlineReference() throws {
        let m = makeModel()
        let id = try XCTUnwrap(m.newNote(via: .button))
        m.noteText = "看图"
        let path = try XCTUnwrap(m.attachPastedImage(png(80, 60)))
        XCTAssertTrue(path.hasPrefix("attachments/"))
        let item = try XCTUnwrap(try store.items.item(id: id))
        XCTAssertEqual(item.text, "看图", "粘贴图片前先把正文存好，不被覆盖")
        XCTAssertEqual(item.attachments.map(\.path), [path])
        XCTAssertNotNil(m.noteImage(path: path))
        m.noteText = "看图\n![](\(path))\n"
        XCTAssertTrue(m.strayAttachments.isEmpty, "正文里引用了的图不再单列")
        m.noteText = "看图"
        XCTAssertEqual(m.strayAttachments.count, 1, "没引用的附件（快捷笔记带的图）单列在编辑区下面")
    }

    func testNoteImageOnlyReadsInsideAttachments() throws {
        let m = makeModel()
        XCTAssertNil(m.noteImage(path: "../t.sqlite"))
        XCTAssertNil(m.noteImage(path: "/etc/hosts"))
        XCTAssertNil(m.noteImage(path: "attachments/../../x.png"))
        XCTAssertNil(m.noteImage(path: "attachments/不存在.png"))
    }

    // MARK: 复制

    func testNoteContentCopiesAsMarkdown() throws {
        let n = try seed("# 标题\n**粗**")
        let m = makeModel()
        m.selection = [n.id]
        XCTAssertEqual(m.primaryContent(), .markdown("# 标题\n**粗**"))
        var copied: [LibraryContent] = []
        m.onCopy = { copied.append($0) }
        m.noteText = "# 标题\n**粗** 改过"
        m.copy()
        XCTAssertEqual(copied, [.markdown("# 标题\n**粗** 改过")], "复制前先把没存的改动存下来")
    }

    // MARK: 剪贴板（私有命名剪贴板）

    func privatePasteboard() -> NSPasteboard { NSPasteboard(name: NSPasteboard.Name("zapthen.card21.\(UUID().uuidString)")) }

    func testCopyWritesMarkdownAndHTMLWithOwnMarker() {
        let pb = privatePasteboard(); defer { pb.releaseGlobally() }
        NotePasteboard.write(markdown: "# 标题\n**粗** 和 *斜*", to: pb)
        let types = (pb.types ?? []).map(\.rawValue)
        XCTAssertTrue(types.contains(ClipMarkers.plainText)); XCTAssertTrue(types.contains(ClipMarkers.html)); XCTAssertTrue(types.contains(ClipMarkers.own))
        XCTAssertEqual(pb.string(forType: .string), "# 标题\n**粗** 和 *斜*")
        XCTAssertEqual(pb.string(forType: NSPasteboard.PasteboardType(ClipMarkers.html)), "<meta charset='utf-8'><h1>标题</h1><p><strong>粗</strong> 和 <em>斜</em></p>")
        // 自己写的再贴回来：原样纯文本，不二次转换
        XCTAssertEqual(NotePasteboard.read(from: pb), .plain("# 标题\n**粗** 和 *斜*"))
    }

    func testReadClassifiesIncomingClipboard() {
        let pb = privatePasteboard(); defer { pb.releaseGlobally() }
        pb.clearContents()
        pb.declareTypes([.string, NSPasteboard.PasteboardType(ClipMarkers.html)], owner: nil)
        pb.setString("粗体 普通", forType: .string)
        pb.setString("<p><b>粗体</b> 普通</p>", forType: NSPasteboard.PasteboardType(ClipMarkers.html))
        XCTAssertEqual(NotePasteboard.read(from: pb), .markdown("**粗体** 普通"))
        pb.clearContents(); pb.setString("只有 *纯文本*", forType: .string)
        XCTAssertEqual(NotePasteboard.read(from: pb), .plain("只有 *纯文本*"), "纯文本原样")
        pb.clearContents()
        pb.declareTypes([.string, NSPasteboard.PasteboardType(ClipMarkers.html)], owner: nil)
        pb.setString("let a = 1", forType: .string)
        pb.setString("<div style=\"color:#d4d4d4\"><span style=\"color:#569cd6\">let</span> a = 1</div>", forType: NSPasteboard.PasteboardType(ClipMarkers.html))
        XCTAssertEqual(NotePasteboard.read(from: pb), .plain("let a = 1"), "代码编辑器的带色 HTML 按纯文本贴")
        pb.clearContents(); pb.setData(png(), forType: .png)
        guard case .image(let d) = NotePasteboard.read(from: pb) else { return XCTFail("应识别为图片") }
        XCTAssertFalse(d.isEmpty)
        pb.clearContents()
        XCTAssertEqual(NotePasteboard.read(from: pb), .none)
    }

    // MARK: 遥测

    func testTelemetryNoteEventsAreWhitelistedAndCarryNoContent() {
        for via in [TelemetryEvent.NoteCreateVia.button, .cmdN, .panel] {
            let e = TelemetryEvent.noteCreate(via: via)
            XCTAssertEqual(e.name, "note_create")
            XCTAssertTrue(Set(e.properties.keys).isSubset(of: TelemetryEvent.allowedKeys["note_create"]!))
        }
        XCTAssertEqual(TelemetryEvent.noteCreate(via: .cmdN).properties as? [String: String], ["via": "cmd_n"])
        for f in NoteFormat.allCases {
            let e = TelemetryEvent.noteFormatUsed(kind: f)
            XCTAssertEqual(e.name, "note_format_used")
            XCTAssertEqual(Set(e.properties.keys), ["kind"])
            XCTAssertTrue(Set(e.properties.keys).isSubset(of: TelemetryEvent.allowedKeys["note_format_used"]!))
            XCTAssertEqual(e.properties["kind"] as? String, f.rawValue)
        }
    }

    // MARK: 面板

    func testPanelOffersNewNoteRow() {
        for q in ["新建笔记", "新笔记", "写笔记", "new note"] {
            let rows = PanelSearch.run(query: q, sources: PanelSearchSources())
            XCTAssertTrue(rows.contains { $0.command == .newNote }, q)
        }
        XCTAssertFalse(PanelSearch.run(query: "微信", sources: PanelSearchSources()).contains { $0.command == .newNote })
        let rows = PanelSearch.run(query: "新建笔记", sources: PanelSearchSources())
        XCTAssertEqual(rows[PanelSearch.topIndex(rows)].command, .newNote)
        XCTAssertTrue(ZapthenSettingsIndex.items.contains { $0.title == "新建笔记" && $0.page == .clipboard }, "设置里也搜得到")
    }
}

/// 云盘镜像与同步：笔记正文里的 `![](attachments/…)` 在云盘里变成相对路径、在另一台 Mac 上换成它自己的附件路径
final class Card21SyncTests: XCTestCase {
    private var base: URL!
    private var cloud: URL!
    private var a: SyncSandbox!
    private var b: SyncSandbox!
    private let idA = "aaaaaaaa-0000-0000-0000-00000000000a"
    private let idB = "bbbbbbbb-0000-0000-0000-00000000000b"
    private var zap: URL { cloud.appendingPathComponent("Zapthen") }

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("card21sync-\(UUID().uuidString)")
        cloud = base.appendingPathComponent("cloud")
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
        a = try SyncSandbox(name: "家里", deviceID: idA, base: base)
        b = try SyncSandbox(name: "公司", deviceID: idB, base: base)
    }
    override func tearDownWithError() throws {
        a.cleanup(); b.cleanup(); a = nil; b = nil
        try? FileManager.default.removeItem(at: base)
    }

    @discardableResult private func sync(_ m: SyncSandbox) -> SyncReport { m.engine(location: cloud).syncOnce() }

    private func noteWithInlineImage() throws -> (ItemRecord, String) {
        let img = Data((0..<64).map { UInt8($0 + 3) })
        var n = a.addNote(id: "n1", text: "x", image: img)
        let path = try XCTUnwrap(n.attachments.first).path
        n.text = "# 周报\n\n**本周**重点\n\n![截图](\(path))\n\n- [ ] 下周计划\n"
        try a.store.items.put(n)
        return (n, path)
    }

    func testMirrorKeepsMarkdownBodyAndRewritesInlineImageOnce() throws {
        let (_, path) = try noteWithInlineImage()
        XCTAssertTrue(sync(a).ok)
        let file = try XCTUnwrap(((try? FileManager.default.contentsOfDirectory(atPath: zap.appendingPathComponent("笔记").path)) ?? []).first { $0.hasSuffix(".md") })
        XCTAssertTrue(file.contains("周报"), file)
        let md = try String(contentsOf: zap.appendingPathComponent("笔记/" + file), encoding: .utf8)
        XCTAssertTrue(md.contains("# 周报\n\n**本周**重点\n\n![截图](附件/"), md)
        XCTAssertTrue(md.contains("- [ ] 下周计划"), md)
        XCTAssertFalse(md.contains(path), "云盘文件里不出现本机路径")
        XCTAssertEqual(md.components(separatedBy: "](附件/").count - 1, 1, "图只列一次：正文里引用了就不在末尾重复")
        let attachDir = (try? FileManager.default.contentsOfDirectory(atPath: zap.appendingPathComponent("笔记/附件").path)) ?? []
        XCTAssertEqual(attachDir.count, 1)
    }

    func testMirrorStillAppendsStrayAttachment() throws {
        a.addNote(id: "n2", text: "快捷笔记带的图", image: Data([1, 2, 3, 4, 5, 6, 7, 8]))
        sync(a)
        let file = try XCTUnwrap(((try? FileManager.default.contentsOfDirectory(atPath: zap.appendingPathComponent("笔记").path)) ?? []).first { $0.hasSuffix(".md") })
        let md = try String(contentsOf: zap.appendingPathComponent("笔记/" + file), encoding: .utf8)
        XCTAssertTrue(md.contains("快捷笔记带的图\n\n![](附件/"), md)
    }

    func testInlineImageReferenceSurvivesSyncToAnotherMac() throws {
        let (_, pathA) = try noteWithInlineImage()
        sync(a); sync(b)
        let nb = try XCTUnwrap(b.note("n1"))
        let pathB = try XCTUnwrap(nb.attachments.first).path
        XCTAssertNotEqual(pathA, pathB, "两台 Mac 各存各的附件文件")
        XCTAssertTrue(nb.text.contains("![截图](\(pathB))"), "正文里的图片引用换成这台 Mac 自己的路径：\(nb.text)")
        XCTAssertFalse(nb.text.contains("blob:"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: b.store.items.baseDirectory.appendingPathComponent(pathB).path))
        // 这台再改一个字，回到第一台，引用仍然对得上
        b.advance(30); b.editNote(id: "n1", text: nb.text + "加一行\n")
        sync(b); sync(a); sync(b)
        let na = try XCTUnwrap(a.note("n1"))
        XCTAssertTrue(na.text.contains("![截图](\(pathA))"), na.text)
        XCTAssertTrue(na.text.hasSuffix("加一行\n"))
    }
}
