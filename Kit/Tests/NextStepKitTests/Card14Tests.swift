import XCTest
import SQLite3
@testable import NextStepKit
@testable import ItemsCore

/// 卡 14（0.15.0）：积累层（条目表）、快捷笔记、本机 AI 接口（MCP）、每日导出、遥测白名单。
/// 全部用临时数据库，不读写 NSPasteboard.general，不碰真实库。
final class Card14Tests: XCTestCase {
    var dir: URL!
    var store: Store!
    var clock = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("card14-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        store.excludedApps = { ["com.1password.1password"] }
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    // MARK: 写入与出处

    func testClipItemKeepsAppAndProvenance() throws {
        let id = try XCTUnwrap(store.recordClipItem(text: "示例文字 hello", app: "com.apple.Safari", at: clock))
        try store.items.setProvenance(id: id, url: "https://example.com/a", title: "示例页面")
        let r = try XCTUnwrap(try store.items.item(id: id))
        XCTAssertEqual(r.kind, .clip)
        XCTAssertEqual(r.text, "示例文字 hello")
        XCTAssertEqual(r.app, "com.apple.Safari")
        XCTAssertFalse((r.appName ?? "").isEmpty)
        XCTAssertEqual(r.url, "https://example.com/a")
        XCTAssertEqual(r.title, "示例页面")
        XCTAssertEqual(r.created.timeIntervalSince1970, clock.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertEqual(r.site, "example.com")
        // 同文再复制：只挪到最新，不新增，旧网页出处清掉
        let id2 = try XCTUnwrap(store.recordClipItem(text: "示例文字 hello", app: "com.apple.Notes", at: clock.addingTimeInterval(60)))
        XCTAssertEqual(id, id2)
        let r2 = try XCTUnwrap(try store.items.item(id: id))
        XCTAssertEqual(r2.app, "com.apple.Notes"); XCTAssertNil(r2.url); XCTAssertEqual(try store.items.total(), 1)
    }

    func testExcerptNoteAndSelectionItems() throws {
        let src = Provenance.Source(title: "示例文章", url: "https://www.example.com/post?utm_source=x", app: "Safari")
        let ex = try XCTUnwrap(store.recordExcerptItem(text: "一段摘录", source: src, app: "com.apple.Safari", at: clock))
        let e = try XCTUnwrap(try store.items.item(id: ex))
        XCTAssertEqual(e.kind, .excerpt); XCTAssertEqual(e.url, "https://www.example.com/post"); XCTAssertEqual(e.title, "示例文章")

        let note = try store.saveNote(NoteDraft(text: "周五前给 A 回报价"), app: "com.apple.Safari",
                                      page: PageRef(title: "示例报价单", url: "https://example.com/q"), now: clock)
        XCTAssertEqual(note.kind, .note); XCTAssertEqual(note.app, "com.apple.Safari"); XCTAssertEqual(note.url, "https://example.com/q"); XCTAssertEqual(note.title, "示例报价单")

        let req = SelectRequest(text: "选中的一句话", app: "com.apple.Safari", url: "https://example.com/s", dry: false)
        let sid = try store.insert(request: req, profile: ContentClassifier.classify(req.text), ranking: [.copy, .ask], at: clock)
        try store.markChosen(id: sid, action: .ask, rank: 2)
        let sel = try XCTUnwrap(try store.items.recent(kind: .selection).first)
        XCTAssertEqual(sel.text, "选中的一句话"); XCTAssertEqual(sel.url, "https://example.com/s")
        XCTAssertEqual(sel.extra["action"], "ask"); XCTAssertEqual(sel.extra["rank"], "2")
        XCTAssertEqual(try store.items.counts(), [.excerpt: 1, .note: 1, .selection: 1])
    }

    func testSensitiveHiddenExcludedAndDryNeverEnterItems() throws {
        XCTAssertNil(store.recordClipItem(text: "sk-abcdefghijklmnop1234", app: nil), "密钥形态")
        XCTAssertNil(store.recordClipItem(text: "482913", app: nil), "验证码形态")
        XCTAssertNil(store.recordClipItem(text: "密码是 hunter2", app: "com.1password.1password"), "不弹小条的 App")
        XCTAssertNil(store.recordClipItem(text: "   ", app: nil))
        XCTAssertNil(store.recordExcerptItem(text: "token: abcdef123456", source: Provenance.Source(title: nil, url: nil, app: nil), app: nil))
        // dry=1 的探针选区：即使 markChosen 也不进
        let dry = SelectRequest(text: "探针文字", app: "com.apple.Safari", url: nil, dry: true)
        let did = try store.insert(request: dry, profile: ContentClassifier.classify(dry.text), ranking: [.copy])
        try store.markChosen(id: did, action: .copy, rank: 1)
        // 敏感文字的选区、不弹小条 App 的选区
        let secret = SelectRequest(text: "sk-abcdefghijklmnop1234", app: nil, url: nil, dry: false)
        let sid = try store.insert(request: secret, profile: ContentClassifier.classify(secret.text), ranking: [.copy])
        try store.markChosen(id: sid, action: .copy, rank: 1)
        let pw = SelectRequest(text: "普通文字", app: "com.1password.1password", url: nil, dry: false)
        let pid = try store.insert(request: pw, profile: ContentClassifier.classify(pw.text), ranking: [.copy])
        try store.markChosen(id: pid, action: .copy, rank: 1)
        // 摘录动作另有 excerpt 条目，selection 不重复记
        let exr = SelectRequest(text: "摘录这句", app: "com.apple.Safari", url: nil, dry: false)
        let eid = try store.insert(request: exr, profile: ContentClassifier.classify(exr.text), ranking: [.excerpt])
        try store.markChosen(id: eid, action: .excerpt, rank: 1)
        XCTAssertEqual(try store.items.total(), 0)
    }

    func testClipRecorderWritesItemAndSkipsConcealed() throws {
        let pb = FakeClipPasteboard()
        let recorder = ClipRecorder(pasteboard: pb, store: store, frontApp: { "com.apple.Safari" }, excludedApps: { [] }, now: { self.clock })
        var asked: [String?] = []
        recorder.pageReader = { app, done in asked.append(app); done(PageRef(title: "示例页", url: "https://example.com/p")) }
        pb.set("复制的一段话", types: [ClipMarkers.plainText]); recorder.poll()
        let item = try XCTUnwrap(try store.items.recent(kind: .clip).first)
        XCTAssertEqual(item.text, "复制的一段话"); XCTAssertEqual(item.url, "https://example.com/p"); XCTAssertEqual(item.title, "示例页")
        XCTAssertEqual(asked.count, 1)
        // 密码管理器打的隐藏标记：历史和条目都不记
        pb.set("hunter2-secret", types: [ClipMarkers.plainText, "org.nspasteboard.ConcealedType"]); recorder.poll()
        XCTAssertEqual(try store.items.total(), 1)
        // 非浏览器来源不去读网页
        let plain = ClipRecorder(pasteboard: pb, store: store, frontApp: { "com.apple.Notes" }, excludedApps: { [] }, now: { self.clock })
        var called = false
        plain.pageReader = { _, done in called = true; done(nil) }
        pb.set("来自备忘录", types: [ClipMarkers.plainText]); plain.poll()
        XCTAssertFalse(called)
        XCTAssertEqual(try store.items.total(), 2)
    }

    // MARK: 保留期与回填

    func testClipRetentionSyncsButOtherKindsStay() throws {
        let old = clock.addingTimeInterval(-31 * 86_400)
        try store.recordClip(text: "老的复制", app: nil, at: old)
        store.recordClipItem(text: "老的复制", app: nil, at: old)
        try store.recordClip(text: "新的复制", app: nil, at: clock)
        store.recordClipItem(text: "新的复制", app: nil, at: clock)
        try store.saveNote(NoteDraft(text: "三十天前的笔记"), app: nil, page: nil, now: old)
        _ = store.recordExcerptItem(text: "三十天前的摘录", source: Provenance.Source(title: nil, url: nil, app: nil), app: nil, at: old)
        try store.pruneClips(now: clock)
        XCTAssertEqual(try store.items.recent(kind: .clip).map(\.text), ["新的复制"], "到期的 clip 条目同步删")
        XCTAssertEqual(try store.items.counts()[.note], 1); XCTAssertEqual(try store.items.counts()[.excerpt], 1)
        // 0.59.0：不再按条数淘汰，30 天内的 clip 条目一条不少（前面已有「新的复制」1 条）
        let extra = 305
        for i in 0..<extra {
            let t = "第 \(i) 条"
            try store.recordClip(text: t, app: nil, at: clock.addingTimeInterval(Double(i) + 1))
            store.recordClipItem(text: t, app: nil, at: clock.addingTimeInterval(Double(i) + 1))
        }
        XCTAssertEqual(try store.items.counts()[.clip], 1 + extra)
        try store.clearClips()
        XCTAssertNil(try store.items.counts()[.clip])
        XCTAssertEqual(try store.items.counts()[.note], 1)
    }

    func testBackfillIsIdempotentAndCountsMatch() throws {
        store.excludedApps = { ["com.excluded.app"] }
        for i in 0..<4 { try store.recordClip(text: "旧复制 \(i)", app: "com.apple.Safari", at: clock.addingTimeInterval(Double(i))) }
        // 旧选区：2 条有选择、1 条 dry、1 条没选。新写入点会同时写条目，先清掉再回填
        for (i, dry) in [(0, false), (1, false), (2, true), (3, false)] {
            let req = SelectRequest(text: "旧选区 \(i)", app: "com.apple.Notes", url: nil, dry: dry)
            let id = try store.insert(request: req, profile: ContentClassifier.classify(req.text), ranking: [.copy], at: clock.addingTimeInterval(Double(i)))
            if i != 3 { try store.markChosen(id: id, action: .copy, rank: i + 1) }
        }
        store.clearItems(kind: .selection)
        let first = try XCTUnwrap(store.backfillItemsIfNeeded())
        XCTAssertEqual(first.clip, 4); XCTAssertEqual(first.selection, 2, "dry=0 且有 chosen 的只有 i=0、1 两条；dry 的和没选的不算")
        XCTAssertEqual(first.skipped, 0)
        XCTAssertEqual(try store.items.counts()[.clip], 4)
        XCTAssertNil(store.backfillItemsIfNeeded(), "第二次启动不重复回填")
        XCTAssertEqual(try store.items.total(), first.clip + first.selection)
    }

    func testBackfillSkipsSensitiveAndExcluded() throws {
        try store.recordClip(text: "普通文字", app: nil, at: clock)
        try store.recordClip(text: "ghp_abcdefghijklmnopqrstuvwxyz0123", app: nil, at: clock)
        try store.recordClip(text: "别的 App 的字", app: "com.1password.1password", at: clock)
        let r = try XCTUnwrap(store.backfillItemsIfNeeded())
        XCTAssertEqual(r.clip, 1); XCTAssertEqual(r.skipped, 2)
    }

    // MARK: 全文检索

    func testSearchChineseShortAndLongAndEnglish() throws {
        func add(_ t: String, kind: ItemKind = .note, app: String? = nil, url: String? = nil, at: Double) throws {
            try store.items.insert(ItemRecord(kind: kind, text: t, app: app, appName: app, url: url, created: Date(timeIntervalSince1970: 1_800_000_000 + at)))
        }
        try add("周五前给 A 回报价", at: 1)
        try add("Hello World example", at: 2)
        try add("报价单已发出", kind: .excerpt, app: "Safari", url: "https://www.example.com/q", at: 3)
        try add("无关的内容", kind: .clip, app: "Notes", url: "https://sub.github.com/x", at: 4)
        XCTAssertEqual(try store.items.search(ItemQuery(query: "报价")).count, 2, "两个字走 LIKE")
        XCTAssertEqual(try store.items.search(ItemQuery(query: "回报价")).map(\.text), ["周五前给 A 回报价"], "三个字走 trigram")
        XCTAssertEqual(try store.items.search(ItemQuery(query: "报")).count, 2, "一个字")
        XCTAssertEqual(try store.items.search(ItemQuery(query: "world")).count, 1, "英文不分大小写")
        XCTAssertEqual(try store.items.search(ItemQuery(query: "hello zzz")).count, 0)
        XCTAssertEqual(try store.items.search(ItemQuery(query: "hello exam")).count, 1, "多个词 AND")
        XCTAssertEqual(try store.items.search(ItemQuery(query: "报价", kind: .excerpt)).count, 1)
        XCTAssertEqual(try store.items.search(ItemQuery(query: "报价", app: "safari")).count, 1)
        XCTAssertEqual(try store.items.search(ItemQuery(site: "example.com")).count, 1)
        XCTAssertEqual(try store.items.search(ItemQuery(site: "github.com")).count, 1, "子域名")
        XCTAssertEqual(try store.items.search(ItemQuery(since: Date(timeIntervalSince1970: 1_800_000_003))).count, 2)
        XCTAssertEqual(try store.items.search(ItemQuery(until: Date(timeIntervalSince1970: 1_800_000_001))).count, 1)
        XCTAssertEqual(try store.items.search(ItemQuery(limit: 2)).map(\.text), ["无关的内容", "报价单已发出"], "新的在前")
        XCTAssertEqual(try store.items.search(ItemQuery(query: "100% \" ' _")).count, 0, "特殊字符不报错")
        // 改字和删除后索引同步
        let id = try XCTUnwrap(try store.items.search(ItemQuery(query: "回报价")).first?.id)
        try store.items.updateText(id: id, text: "改过的内容")
        XCTAssertEqual(try store.items.search(ItemQuery(query: "回报价")).count, 0)
        XCTAssertEqual(try store.items.search(ItemQuery(query: "改过的")).count, 1)
        try store.items.delete(id: id)
        XCTAssertEqual(try store.items.search(ItemQuery(query: "改过的")).count, 0)
    }

    func testSourcesAggregation() throws {
        for (i, u) in ["https://a.com/1", "https://www.a.com/2", "https://b.com/1"].enumerated() {
            try store.items.insert(ItemRecord(kind: .excerpt, text: "x\(i)", app: "com.apple.Safari", appName: "Safari", url: u, created: clock))
        }
        try store.items.insert(ItemRecord(kind: .note, text: "n", app: "ai", appName: "AI", created: clock))
        let s = try store.items.sources()
        XCTAssertEqual(s.sites, [ItemSourceCount(name: "a.com", count: 2), ItemSourceCount(name: "b.com", count: 1)])
        XCTAssertEqual(s.apps.first, ItemSourceCount(name: "Safari", count: 3))
        XCTAssertEqual(s.byKind, ["excerpt": 3, "note": 1])
    }

    // MARK: 快捷笔记

    @MainActor
    private func home(notes: [ItemRecord] = [], clips: [ClipItem] = []) -> PanelHomeModel {
        PanelHomeModel(entry: EntryModel(EntryInputs()), chips: [], sources: PanelSearchSources(apps: [], clips: clips, notes: notes, now: clock))
    }

    @MainActor
    func testQuickNoteKeyDispatch() {
        let h = home()
        var got: [(String, NoteVia)] = []
        h.onQuickNote = { got.append(($0, $1)) }
        XCTAssertFalse(h.handle(HomeKey(keyCode: 36, command: true)), "输入框为空：⌘回车不处理")
        h.query = "  周五前给 A 回报价  "
        XCTAssertTrue(h.handle(HomeKey(keyCode: 36, command: true)))
        XCTAssertTrue(h.handle(HomeKey(keyCode: 76, option: true)))
        XCTAssertEqual(got.map(\.0), ["周五前给 A 回报价", "周五前给 A 回报价"])
        XCTAssertEqual(got.map(\.1), [.cmdEnter, .optEnter])
        XCTAssertFalse(h.handle(HomeKey(keyCode: 36, command: true, option: true)), "同时按 ⌘⌥ 不当成记一下")
        XCTAssertEqual(got.count, 2)
        // 输入法组字中不执行
        XCTAssertFalse(h.handle(HomeKey(keyCode: 36, command: true, composing: true)))
        XCTAssertEqual(got.count, 2)
        // 不管高亮在哪
        h.highlighted = 2
        XCTAssertTrue(h.handle(HomeKey(keyCode: 36, command: true)))
        XCTAssertEqual(got.count, 3)
    }

    @MainActor
    func testPlainEnterOnFallbackNoteRow() {
        let h = home()
        var chosen: [SearchCommand] = []
        h.onChooseResult = { row, _, _ in chosen.append(row.command) }
        h.query = "周五前给 A 回报价"
        XCTAssertEqual(h.results.first?.command, .fallbackNote(query: "周五前给 A 回报价"))
        XCTAssertEqual(h.highlighted, 0)
        XCTAssertTrue(h.handle(HomeKey(keyCode: 36)))
        XCTAssertEqual(chosen, [.fallbackNote(query: "周五前给 A 回报价")])
    }

    func testComposeWithRecentClipboard() throws {
        XCTAssertNil(QuickNote.compose(query: "   ", clip: .none, withClip: false))
        XCTAssertEqual(QuickNote.compose(query: "看这个", clip: .text("https://example.com/a?utm_source=x"), withClip: false), NoteDraft(text: "看这个"), "⌘回车不带")
        let link = try XCTUnwrap(QuickNote.compose(query: "看这个", clip: .text("https://example.com/a?utm_source=x"), withClip: true))
        XCTAssertEqual(link.text, "看这个\nhttps://example.com/a"); XCTAssertEqual(link.url, "https://example.com/a")
        let text = try XCTUnwrap(QuickNote.compose(query: "备忘", clip: .text("复制来的一段话"), withClip: true))
        XCTAssertEqual(text.text, "备忘\n复制来的一段话"); XCTAssertNil(text.url)
        let secret = try XCTUnwrap(QuickNote.compose(query: "备忘", clip: .text("sk-abcdefghijklmnop1234"), withClip: true))
        XCTAssertEqual(secret.text, "备忘", "敏感的刚复制内容不带")
        let png = Data(repeating: 7, count: 1024)
        XCTAssertEqual(QuickNote.compose(query: "截图", clip: .image(png), withClip: true)?.image, png)
        let big = QuickNote.compose(query: "截图", clip: .image(Data(count: AttachmentStore.sizeLimit + 1)), withClip: true)
        XCTAssertNil(big?.image); XCTAssertEqual(big?.imageTooLarge, true)
        XCTAssertEqual(QuickNote.compose(query: "x", clip: .none, withClip: true), NoteDraft(text: "x"))
        // 2 分钟新鲜度
        XCTAssertTrue(QuickNote.isFresh(changedAt: clock.addingTimeInterval(-119), now: clock))
        XCTAssertFalse(QuickNote.isFresh(changedAt: clock.addingTimeInterval(-121), now: clock))
        XCTAssertFalse(QuickNote.isFresh(changedAt: nil, now: clock))
    }

    func testAttachmentSizeLimitAndNoteWithImage() throws {
        let attachments = AttachmentStore(root: dir)
        XCTAssertNil(attachments.save(Data(count: AttachmentStore.sizeLimit + 1)))
        XCTAssertNil(attachments.save(Data()))
        let note = try store.saveNote(NoteDraft(text: "带图的笔记", image: Data(repeating: 1, count: 2048)), app: nil, page: nil, now: clock)
        let a = try XCTUnwrap(note.attachments.first)
        XCTAssertTrue(a.path.hasPrefix("attachments/20"), a.path); XCTAssertTrue(a.path.hasSuffix(".png"))
        XCTAssertEqual(a.size, 2048); XCTAssertEqual(a.type, "image/png")
        let file = attachments.url(for: a)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        let back = try XCTUnwrap(try store.items.item(id: note.id))
        XCTAssertEqual(back.attachments, [a])
        store.deleteItem(id: note.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "删笔记同时删附件文件")
        XCTAssertNil(try store.items.item(id: note.id))
    }

    func testNoteFromExcludedAppCarriesNoProvenance() throws {
        let n = try store.saveNote(NoteDraft(text: "在密码管理器里记的"), app: "com.1password.1password", page: PageRef(title: "t", url: "https://example.com"), now: clock)
        XCTAssertNil(n.app); XCTAssertNil(n.url); XCTAssertNil(n.title)
    }

    // MARK: 面板：搜索组、最近笔记、笔记小窗

    @MainActor
    func testSearchHasNotesGroupBeforeClips() {
        let note = ItemRecord(kind: .note, text: "周五给 A 的报价单", appName: "备忘录", url: "https://www.example.com/q", created: clock.addingTimeInterval(-3600))
        let ex = ItemRecord(kind: .excerpt, text: "报价区间", title: "示例页", created: clock.addingTimeInterval(-7200))
        let clip = ClipItem(id: 1, text: "另一个报价", app: "com.apple.Safari", timestamp: clock, useCount: 0)
        let rows = PanelSearch.run(query: "报价", sources: PanelSearchSources(clips: [clip], notes: [note, ex], now: clock))
        XCTAssertEqual(rows.map(\.kind), [.note, .note, .clip, .fallback, .fallback, .fallback, .fallback][0..<rows.count].map { $0 })
        XCTAssertEqual(rows[0].command, .note(id: note.id))
        XCTAssertTrue(rows[0].detail.contains("example.com"), rows[0].detail)
        XCTAssertEqual(PanelSearch.topIndex(rows), 0, "笔记命中排最前，回车打开它")
        // 没命中的笔记不出现
        XCTAssertTrue(PanelSearch.run(query: "不存在的词", sources: PanelSearchSources(notes: [note])).allSatisfy { $0.kind != .note })
    }

    @MainActor
    func testRecentNotesSectionMaxThreeAndHiddenWhenEmpty() {
        let notes = (0..<5).map { ItemRecord(kind: .note, text: "笔记 \($0)", created: clock.addingTimeInterval(Double(-$0))) }
        let m = EntryModel(EntryInputs(recentNotes: notes), now: clock)
        let sec = try! XCTUnwrap(m.sections.first { $0.rows.first?.zone == .note })
        XCTAssertEqual(sec.rows.count, 3)
        XCTAssertEqual(sec.rows.first?.command, .openNote(id: notes[0].id))
        XCTAssertNil(EntryModel(EntryInputs(), now: clock).sections.first { $0.rows.first?.zone == .note })
        XCTAssertNotNil(EntryModel(EntryInputs(), now: clock).emptyHint, "只有最近笔记以外都空时仍显示原提示")
        // 摘录不算「最近笔记」
        let ex = [ItemRecord(kind: .excerpt, text: "摘录", created: clock)]
        XCTAssertTrue(EntryModel(EntryInputs(recentNotes: ex), now: clock).sections.isEmpty)
        // 位置：在「眼前的东西」之后、常用入口之前
        let pinned = [PinnedEntry(kind: .url, name: "示例", value: "https://example.com")]
        let order = EntryModel(EntryInputs(page: EntryPage(target: .web(url: "https://example.com", title: "t"), source: .current, app: nil), pinned: pinned, recentNotes: notes), now: clock)
            .rows.map(\.zone)
        XCTAssertEqual(order.firstIndex(of: .note)! > order.firstIndex(of: .page)!, true)
        XCTAssertEqual(order.firstIndex(of: .note)! < order.firstIndex(of: .pinned)!, true)
    }

    @MainActor
    func testItemWindowModelSavesOnlyWhenDirtyAndConfirmsDelete() {
        let m = ItemWindowModel(item: ItemRecord(kind: .note, text: "原文", created: clock))
        var saved: [(String, String)] = [], deleted: [String] = []
        m.onSave = { saved.append(($0, $1)) }
        m.onDelete = { deleted.append($0) }
        m.commit()
        XCTAssertTrue(saved.isEmpty)
        m.text = "改了一个字"
        XCTAssertTrue(m.isDirty)
        m.commit(); m.commit()
        XCTAssertEqual(saved.count, 1); XCTAssertEqual(saved.first?.1, "改了一个字")
        m.requestDelete()
        XCTAssertTrue(m.confirmingDelete); XCTAssertTrue(deleted.isEmpty, "第一下只进确认态")
        m.cancelDelete(); m.requestDelete()
        XCTAssertTrue(deleted.isEmpty)
        m.requestDelete()
        XCTAssertEqual(deleted, [m.item.id])
    }

    // MARK: 每日导出

    func testExportMarkdownFormatAndIdempotence() throws {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let noon = cal.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 14, minute: 3))!
        let att = ItemAttachment(path: "attachments/2026-10/a.png", type: "image/png", size: 10)
        try store.items.insert(ItemRecord(kind: .note, text: "第一行\n第二行", attachments: [att], app: "com.apple.Safari", appName: "Safari",
                                          url: "https://example.com/q", title: "示例页 [1]", created: noon, tags: ["报价"]))
        try store.items.insert(ItemRecord(kind: .excerpt, text: "摘的一段", appName: "微信", created: noon.addingTimeInterval(60)))
        try store.items.insert(ItemRecord(kind: .clip, text: "复制的", created: noon.addingTimeInterval(120)))
        let exp = ItemExporter(db: store.items, calendar: cal)
        let now = cal.date(from: DateComponents(year: 2026, month: 10, day: 29, hour: 9))!
        let written = exp.runDaily(now: now)
        XCTAssertEqual(written.map(\.lastPathComponent), ["2026-10-28.md"])
        let md = try String(contentsOf: written[0], encoding: .utf8)
        XCTAssertTrue(md.hasPrefix("# Zapthen · 2026-10-28\n"), md)
        XCTAssertTrue(md.contains("## 笔记 (1)"), md)
        XCTAssertTrue(md.contains("- **14:03** · Safari · [示例页 (1)](https://example.com/q)\n  > 第一行\n  > 第二行\n  ![](../attachments/2026-10/a.png)\n  #报价"), md)
        XCTAssertTrue(md.contains("## 摘录 (1)") && md.contains("## 复制过的文字 (1)"), md)
        XCTAssertFalse(md.contains("选中后的动作"), "没有的类别不出现")
        // 幂等：当天再跑不重复，已有文件不覆盖
        XCTAssertTrue(exp.runDaily(now: now).isEmpty)
        try "手改过".write(to: written[0], atomically: true, encoding: .utf8)
        XCTAssertTrue(exp.runDaily(now: now.addingTimeInterval(3600)).isEmpty)
        XCTAssertEqual(try String(contentsOf: written[0], encoding: .utf8), "手改过")
        // 导出目录在数据库旁边，不是 ~/Documents
        XCTAssertEqual(exp.directory.deletingLastPathComponent().standardizedFileURL, dir.standardizedFileURL)
        // 没有条目的日子不写空文件；90 天前的文件清掉
        let old = exp.directory.appendingPathComponent("2026-06-01.md")
        try "旧".write(to: old, atomically: true, encoding: .utf8)
        let kept = exp.directory.appendingPathComponent("2026-09-20.md")
        try "新".write(to: kept, atomically: true, encoding: .utf8)
        _ = exp.runDaily(now: cal.date(byAdding: .day, value: 1, to: now)!)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path)); XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
    }

    // MARK: 遥测白名单

    func testNewTelemetryEventsCarryNoContent() {
        let events: [TelemetryEvent] = [
            .itemWritten(kind: .note, hasURL: false), .noteSaved(via: .cmdEnter, hasAttachment: false),
            .mcpCall(tool: "get_item", result: .disabled), .aiAccess(on: true),
        ]
        for e in events {
            let allowed = TelemetryEvent.allowedKeys[e.name] ?? []
            XCTAssertTrue(Set(e.properties.keys).isSubset(of: allowed), e.name)
            XCTAssertFalse(allowed.contains { ["text", "content", "title", "url", "query", "body", "name", "app", "id"].contains($0) }, "\(e.name) 的白名单里不能有正文 / 网址 / 标题 / 查询词字段")
        }
        XCTAssertEqual(TelemetryEvent.mcpCall(tool: "我的查询词", result: .ok).properties["tool"] as? String, "other", "工具名只放行五个已知名字")
        XCTAssertEqual(TelemetryEvent.noteSaved(via: .optEnter, hasAttachment: true).properties as? [String: AnyHashable], ["via": "opt_enter", "has_attachment": true])
        XCTAssertEqual(TelemetryEvent.aiAccess(on: false).properties["state"] as? String, "off")
    }
}
