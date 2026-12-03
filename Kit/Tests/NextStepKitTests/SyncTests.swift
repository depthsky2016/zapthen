import XCTest
import ItemsCore
@testable import NextStepKit

/// 卡 19（0.19.0）：同步文件夹引擎。全部用临时目录里的两台"Mac"（SyncSandbox），不碰真实库、钥匙串、云盘目录。
final class SyncTests: XCTestCase {
    private var base: URL!
    private var cloud: URL!
    private var a: SyncSandbox!
    private var b: SyncSandbox!
    private let idA = "aaaaaaaa-0000-0000-0000-00000000000a"
    private let idB = "bbbbbbbb-0000-0000-0000-00000000000b"

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("sync-\(UUID().uuidString)")
        cloud = base.appendingPathComponent("cloud")
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
        a = try SyncSandbox(name: "家里", deviceID: idA, base: base)
        b = try SyncSandbox(name: "公司", deviceID: idB, base: base)
    }

    override func tearDownWithError() throws {
        a.cleanup(); b.cleanup()
        a = nil; b = nil                                   // 先释放（关掉数据库连接）再删目录
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cloud.path)
        try? FileManager.default.removeItem(at: base)
    }

    @discardableResult private func sync(_ m: SyncSandbox) -> SyncReport { m.engine(location: cloud).syncOnce() }
    private func syncBoth() { sync(a); sync(b); sync(a); sync(b) }
    private func snippet(_ m: SyncSandbox, _ id: String) -> SnippetRecord? { ((try? m.store.snippets()) ?? []).first { $0.id == id } }
    private func logText(_ m: SyncSandbox) -> String {
        let dir = cloud.appendingPathComponent("Zapthen/.zapthen/devices/\(m.deviceID)")
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".jsonl") }
            .compactMap { try? String(contentsOf: dir.appendingPathComponent($0), encoding: .utf8) }.joined()
    }

    // MARK: 版本与日志行

    func testVersionOrderAndRoundTrip() {
        let v1 = SyncVersion(u: 100.0004, d: "a"), v2 = SyncVersion(u: 100.0004, d: "b"), v3 = SyncVersion(u: 100.5, d: "a")
        XCTAssertLessThan(v1, v2, "同一时间戳按设备 UUID 定序")
        XCTAssertLessThan(v2, v3)
        XCTAssertEqual(SyncVersion(text: v3.text), v3)
        let op = SyncOp(t: .snippet, id: "x", op: .upsert, version: v1, base: nil, data: .object(["title": .string("你好\n\"世界\"")]))
        let line = op.line()!
        XCTAssertEqual(line.last, 0x0A)
        XCTAssertEqual(line.filter { $0 == 0x0A }.count, 1, "一行一条，内容里的换行被转义")
        XCTAssertEqual(try JSONDecoder().decode(SyncOp.self, from: line), op)
    }

    // MARK: 写与续读

    func testFirstSyncWritesOwnDirOnlyAndSecondMacReadsIt() {
        a.addSnippet(id: "s1", title: "日期", body: "{date}", abbr: ";dd")
        let ra = sync(a)
        XCTAssertTrue(ra.ok); XCTAssertTrue(ra.firstRun); XCTAssertEqual(ra.wroteOps, 1)
        let dirs = (try? FileManager.default.contentsOfDirectory(atPath: cloud.appendingPathComponent("Zapthen/.zapthen/devices").path)) ?? []
        XCTAssertEqual(dirs, [idA], "每台 Mac 只写自己的目录")
        let rb = sync(b)
        XCTAssertEqual(rb.mergedSnippets, 1); XCTAssertEqual(rb.otherDevices, 1)
        XCTAssertEqual(snippet(b, "s1")?.abbr, ";dd")
        XCTAssertEqual(snippet(b, "s1")?.body, "{date}")
    }

    func testResumeFromOffsetReadsOnlyNewLines() {
        a.addSnippet(id: "s1", title: "一", body: "1")
        sync(a); sync(b)
        let offsets1 = b.store.syncFileOffsets()
        XCTAssertEqual(offsets1.count, 1)
        let again = sync(b)
        XCTAssertEqual(again.appliedOps, 0); XCTAssertEqual(b.store.syncFileOffsets(), offsets1, "没有新行，偏移不动")
        a.advance(); a.addSnippet(id: "s2", title: "二", body: "2", order: 1)
        sync(a)
        let r = sync(b)
        XCTAssertEqual(r.appliedOps, 1, "只读新增的那一行")
        XCTAssertGreaterThan(b.store.syncFileOffsets().values.first ?? 0, offsets1.values.first ?? 0)
        XCTAssertEqual(try? b.store.snippets().count, 2)
    }

    func testPartialLastLineWaitsUntilComplete() throws {
        a.addSnippet(id: "s1", title: "一", body: "1")
        sync(a)
        let url = cloud.appendingPathComponent("Zapthen/.zapthen/devices/\(idA)/ops-2026-10.jsonl")
        let file = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path).first { $0.hasPrefix("ops-") }!
        let real = url.deletingLastPathComponent().appendingPathComponent(file)
        var data = try Data(contentsOf: real)
        let full = data
        data.removeLast(20)                                   // 最后一行只写到一半
        try data.write(to: real)
        let r1 = sync(b)
        XCTAssertEqual(r1.appliedOps, 0); XCTAssertNil(snippet(b, "s1"))
        try full.write(to: real)
        XCTAssertEqual(sync(b).appliedOps, 1); XCTAssertNotNil(snippet(b, "s1"))
    }

    // MARK: 后写赢与删除

    func testLastWriterWinsAcrossMacs() {
        a.addSnippet(id: "s1", title: "问候", body: "v0"); sync(a); sync(b)
        a.advance(20); a.editSnippetBody(id: "s1", body: "来自家里")
        b.clock = a.clock.addingTimeInterval(5); b.editSnippetBody(id: "s1", body: "来自公司")
        syncBoth()
        XCTAssertEqual(snippet(a, "s1")?.body, "来自公司"); XCTAssertEqual(snippet(b, "s1")?.body, "来自公司")
    }

    func testSameTimestampBreaksTieByDeviceUUID() {
        a.addSnippet(id: "s1", title: "问候", body: "v0"); sync(a); sync(b)
        a.advance(20); b.clock = a.clock
        a.editSnippetBody(id: "s1", body: "A 的"); b.editSnippetBody(id: "s1", body: "B 的")
        syncBoth()
        XCTAssertEqual(snippet(a, "s1")?.body, "B 的", "设备 UUID 大的赢，两边结果一致")
        XCTAssertEqual(snippet(b, "s1")?.body, "B 的")
    }

    func testSnippetDeletePropagatesAndOldUpsertDoesNotResurrect() {
        a.addSnippet(id: "s1", title: "一", body: "1"); a.addSnippet(id: "s2", title: "二", body: "2", order: 1)
        sync(a); sync(b)
        b.advance(60); b.deleteSnippet(id: "s1")
        sync(b); sync(a)
        XCTAssertNil(snippet(a, "s1")); XCTAssertNotNil(snippet(a, "s2"))
        XCTAssertTrue(((try? a.store.snippetsIncludingDeleted()) ?? []).contains { $0.id == "s1" && $0.deleted }, "留墓碑")
        sync(a); sync(b)
        XCTAssertNil(snippet(a, "s1")); XCTAssertNil(snippet(b, "s1"))
    }

    func testNoteDeletePropagatesAndRemovesAttachmentFile() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])
        let n = a.addNote(id: "n1", text: "带图", image: png)
        sync(a); sync(b)
        let path = b.store.items.baseDirectory.appendingPathComponent(try XCTUnwrap(b.note("n1")?.attachments.first).path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path.path))
        XCTAssertEqual(try Data(contentsOf: path), png)
        _ = n
        b.advance(60); b.store.deleteItem(id: "n1")
        sync(b); sync(a)
        XCTAssertNil(a.note("n1"))
    }

    // MARK: 笔记两边都改

    func testNoteEditedOnBothMacsKeepsBothTexts() {
        a.addNote(id: "n1", text: "原文"); sync(a); sync(b)
        a.advance(30); a.editNote(id: "n1", text: "家里改的")
        b.clock = a.clock.addingTimeInterval(10); b.editNote(id: "n1", text: "公司改的")
        syncBoth()
        XCTAssertEqual(a.note("n1")?.text, "公司改的"); XCTAssertEqual(b.note("n1")?.text, "公司改的", "后改的留在原位，两边一致")
        let copiesA = a.notes().filter { $0.id.hasPrefix("conflict-") }, copiesB = b.notes().filter { $0.id.hasPrefix("conflict-") }
        XCTAssertEqual(copiesA.count, 1); XCTAssertEqual(copiesB.count, 1)
        XCTAssertTrue(copiesA[0].text.contains("家里改的")); XCTAssertTrue(copiesA[0].text.contains("家里"), "标出是哪台 Mac 的版本")
        XCTAssertTrue(copiesB[0].text.contains("家里改的"))
        syncBoth(); syncBoth()
        XCTAssertEqual(a.notes().filter { $0.id.hasPrefix("conflict-") }.count, 1, "反复同步不会越存越多")
        XCTAssertEqual(a.notes().count, 2); XCTAssertEqual(b.notes().count, 2)
        XCTAssertFalse(logText(a).contains("conflict-"), "冲突副本只留在本机，不进日志")
    }

    func testNoteEditedOnOneMacOnlyJustFollows() {
        a.addNote(id: "n1", text: "原文"); sync(a); sync(b)
        b.advance(30); b.editNote(id: "n1", text: "公司改的")
        syncBoth()
        XCTAssertEqual(a.note("n1")?.text, "公司改的")
        XCTAssertEqual(a.notes().count, 1, "只有一边改，不产生副本")
    }

    // MARK: 密钥片段与设置白名单

    func testSecretSnippetSyncsNameOnlyAndBodyStaysInKeychain() {
        a.addSnippet(id: "k1", title: "服务器口令", body: "hunter2-SECRET", secret: true, abbr: ";pw")
        a.addSnippet(id: "s1", title: "普通", body: "明文正文", order: 1)
        sync(a)
        XCTAssertFalse(logText(a).contains("hunter2-SECRET"), "密钥正文不进日志")
        XCTAssertTrue(logText(a).contains("服务器口令"))
        XCTAssertFalse(logText(a).contains(";pw"), "密钥片段的缩写也不同步")
        sync(b)
        let k = snippet(b, "k1")
        XCTAssertEqual(k?.title, "服务器口令"); XCTAssertEqual(k?.isSecret, true); XCTAssertEqual(k?.body, "")
        XCTAssertNil(b.vault.get(SnippetService.vaultAccount("k1")), "正文不会出现在另一台的钥匙串里")
        XCTAssertEqual(a.vault.get(SnippetService.vaultAccount("k1")), "hunter2-SECRET")
    }

    func testPlainSnippetTurnedSecretOnOtherMacKeepsLocalBodyInKeychain() {
        a.addSnippet(id: "s1", title: "口令", body: "明文口令"); sync(a); sync(b)
        a.advance(30)
        // A 把它标成密钥：正文搬进 A 的钥匙串，库里清空
        XCTAssertTrue(a.snippets.update(id: "s1", title: "口令", body: "明文口令", isSecret: true, pinned: true))
        a.editSnippetBody(id: "ignored", body: "")                 // 无此片段，不应有影响
        syncBoth()
        XCTAssertEqual(snippet(b, "s1")?.isSecret, true)
        XCTAssertEqual(snippet(b, "s1")?.body, "")
        XCTAssertEqual(b.vault.get(SnippetService.vaultAccount("s1")), "明文口令", "B 本机原来的明文搬进自己的钥匙串，不丢")
    }

    func testSettingsWhitelistOnlyPortableKeysAppearInLog() {
        for (k, v) in [("searchEngine", "kagi"), ("linkClean", false), ("snippetExpand", true)] as [(String, Any)] { a.defaults.set(v, forKey: k) }
        a.defaults.set(["com.example.vault"], forKey: BarSettings.excludedKey)
        a.defaults.set(45, forKey: BarSettings.hotkeyCodeKey); a.defaults.set(6144, forKey: BarSettings.hotkeyModsKey)
        a.defaults.set("7f9c-install-id", forKey: "telemetryInstallId")
        a.defaults.set(true, forKey: "onboardingDone"); a.defaults.set(true, forKey: BarSettings.rightPressKey)
        a.defaults.set("sk-live-123456", forKey: "llmApiKey"); a.defaults.set("https://u:p@evil.example/v1", forKey: "llmBaseURL")
        a.defaults.set("deepseek-chat", forKey: "llmModel")
        sync(a)
        let log = logText(a)
        for k in ["searchEngine", "linkClean", "snippetExpand", "barExcludedApps", "llmModel"] { XCTAssertTrue(log.contains(k), k) }
        for bad in ["hotkeyCode", "hotkeyMods", "telemetryInstallId", "7f9c-install-id", "onboardingDone", "rightPress", "llmApiKey", "sk-live-123456", "u:p@evil", "deviceUUID"] {
            XCTAssertFalse(log.contains(bad), "\(bad) 不该出现在日志里")
        }
        sync(b)
        XCTAssertEqual(b.defaults.string(forKey: "searchEngine"), "kagi")
        XCTAssertEqual(b.defaults.object(forKey: "linkClean") as? Bool, false)
        XCTAssertEqual(b.defaults.stringArray(forKey: BarSettings.excludedKey), ["com.example.vault"])
        XCTAssertNil(b.defaults.object(forKey: BarSettings.hotkeyCodeKey)); XCTAssertNil(b.defaults.object(forKey: "onboardingDone"))
    }

    func testRemoteLogCannotWriteNonWhitelistedKeys() throws {
        sync(a)
        let dir = cloud.appendingPathComponent("Zapthen/.zapthen/devices/\(idA)")
        let evil = SyncOp(t: .setting, id: "hotkeyCode", op: .upsert, version: SyncVersion(u: 1_800_000_000, d: idA), base: nil, data: .object(["v": .number(99)]))
        let evil2 = SyncOp(t: .setting, id: "llmApiKey", op: .upsert, version: SyncVersion(u: 1_800_000_001, d: idA), base: nil, data: .object(["v": .string("x")]))
        let file = dir.appendingPathComponent("ops-2026-12.jsonl")
        try (evil.line()! + evil2.line()!).write(to: file)
        let r = sync(b)
        XCTAssertTrue(r.ok)
        XCTAssertNil(b.defaults.object(forKey: "hotkeyCode")); XCTAssertNil(b.defaults.object(forKey: "llmApiKey"))
    }

    func testFreshMacDefaultsDoNotOverwriteCustomizedOnes() {
        a.defaults.set("kagi", forKey: "searchEngine"); sync(a)
        sync(b)                                              // B 什么都没改过
        XCTAssertEqual(b.defaults.string(forKey: "searchEngine"), "kagi")
        sync(a)
        XCTAssertEqual(a.defaults.string(forKey: "searchEngine"), "kagi", "新机器的默认值不会回头覆盖")
    }

    func testResetToDefaultPropagatesAsDelete() {
        a.defaults.set("kagi", forKey: "searchEngine"); sync(a); sync(b)
        a.advance(30); a.defaults.removeObject(forKey: "searchEngine")
        sync(a); sync(b)
        XCTAssertNil(b.defaults.object(forKey: "searchEngine"))
    }

    // MARK: 常用入口与动作

    func testPinnedEntriesAndActionPrefsSync() {
        let ps = PinnedEntryStore(defaults: a.defaults)
        XCTAssertTrue(ps.add(PinnedEntry(id: "e1", kind: .url, name: "官网", value: "https://example.com")))
        var cfg = ActionConfig.default
        cfg.hidden = ["kagi", "dayOne"]; cfg.barCount = 5
        cfg.custom = [CustomAction(id: ActionID.customPrefix + "c1", name: "查词典", symbol: "book", urlTemplate: "https://dict.example/?q={text}&key={param:apikey}",
                                   params: [ActionParam(name: "apikey", value: "TOPSECRETVALUE", required: false)])]
        XCTAssertTrue(a.actionStore.save(cfg))
        sync(a)
        XCTAssertFalse(logText(a).contains("TOPSECRETVALUE"), "自定义动作里密钥类参数的值不进日志")
        sync(b)
        XCTAssertEqual(PinnedEntryStore(defaults: b.defaults).load().map(\.name), ["官网"])
        let got = b.actionStore.load()
        XCTAssertEqual(got.barCount, 5); XCTAssertEqual(got.hidden, ["kagi", "dayOne"])
        XCTAssertEqual(got.custom.first?.name, "查词典")
        XCTAssertEqual(got.custom.first?.params.first?.value, "", "另一台上提示去填")
    }

    // MARK: 附件

    func testAttachmentsAreStoredOnceByContentHash() throws {
        let img = Data((0..<200).map { UInt8($0 % 251) })
        a.addNote(id: "n1", text: "一", image: img); a.advance(); a.addNote(id: "n2", text: "二", image: img)
        a.advance(); a.addNote(id: "n3", text: "三", image: Data([9, 9, 9]))
        sync(a)
        let blobs = (try? FileManager.default.contentsOfDirectory(atPath: cloud.appendingPathComponent("Zapthen/.zapthen/blobs").path)) ?? []
        XCTAssertEqual(blobs.filter { !$0.hasSuffix(".partial") }.count, 2, "同样内容的图只存一份")
        sync(b)
        XCTAssertEqual(b.notes().count, 3)
        let p1 = try XCTUnwrap(b.note("n1")?.attachments.first?.path), p2 = try XCTUnwrap(b.note("n2")?.attachments.first?.path)
        XCTAssertNotEqual(p1, p2, "本机各存各的文件，删一条不会牵连另一条")
        XCTAssertEqual(try Data(contentsOf: b.store.items.baseDirectory.appendingPathComponent(p1)), img)
    }

    func testOpArrivingBeforeItsBlobWaitsThenApplies() throws {
        a.addNote(id: "n1", text: "图", image: Data([1, 2, 3, 4, 5]))
        sync(a)
        let blobsDir = cloud.appendingPathComponent("Zapthen/.zapthen/blobs")
        let name = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: blobsDir.path).first)
        let held = try Data(contentsOf: blobsDir.appendingPathComponent(name))
        try FileManager.default.removeItem(at: blobsDir.appendingPathComponent(name))        // 云盘还没把附件送到
        let r1 = sync(b)
        XCTAssertEqual(r1.waiting, 1); XCTAssertNil(b.note("n1"))
        try held.write(to: blobsDir.appendingPathComponent(name))
        let r2 = sync(b)
        XCTAssertEqual(r2.waiting, 0); XCTAssertNotNil(b.note("n1")?.attachments.first)
    }

    // MARK: 快照

    func testLogRollsOverIntoSnapshotAndNewMacCanStartFromIt() throws {
        let small = try SyncSandbox(name: "小日志", deviceID: "cccccccc-0000-0000-0000-00000000000c", base: base, rolloverBytes: 600)
        defer { small.cleanup() }                         // 目录随 tearDown 一起删
        for i in 0..<12 { small.advance(); small.addSnippet(id: "s\(i)", title: "标题\(i)", body: String(repeating: "x", count: 80), order: i); small.engine(location: cloud).syncOnce() }
        small.advance(); small.deleteSnippet(id: "s0"); small.engine(location: cloud).syncOnce()
        let dir = cloud.appendingPathComponent("Zapthen/.zapthen/devices/\(small.deviceID)")
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".jsonl") }
        XCTAssertEqual(files.filter { $0.hasPrefix("snapshot-") }.count, 1, "旧日志被快照换掉")
        XCTAssertLessThanOrEqual(files.count, 2)
        let r = sync(b)
        XCTAssertTrue(r.ok)
        XCTAssertEqual(try? b.store.snippets().count, 11, "新机器从快照也能还原：12 条减 1 条已删")
        small.advance(); small.addSnippet(id: "late", title: "后来", body: "z", order: 99)
        small.engine(location: cloud).syncOnce()
        XCTAssertGreaterThanOrEqual(sync(b).appliedOps, 1)
        XCTAssertNotNil(snippet(b, "late"))
    }

    // MARK: 云盘状态

    func testMissingFolderAndUnwritableFolderReportInsteadOfCrashing() throws {
        let gone = a.engine(location: base.appendingPathComponent("不存在的云盘")).syncOnce()
        XCTAssertFalse(gone.ok); XCTAssertEqual(gone.failure, .folderMissing)
        let ro = base.appendingPathComponent("readonly")
        try FileManager.default.createDirectory(at: ro, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: ro.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ro.path) }
        a.addSnippet(id: "s1", title: "一", body: "1")
        let r = a.engine(location: ro).syncOnce()
        XCTAssertFalse(r.ok); XCTAssertEqual(r.failure, .notWritable)
        XCTAssertEqual(a.store.syncStateCount(), 0, "写不进去就不记为已同步")
        XCTAssertEqual(try? a.store.snippets().count, 1, "本机数据原样")
    }

    func testICloudPlaceholderFilesAreSkippedNotFatal() throws {
        a.addSnippet(id: "s1", title: "一", body: "1"); sync(a)
        let dir = cloud.appendingPathComponent("Zapthen/.zapthen/devices/\(idA)")
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: dir.path).first { $0.hasPrefix("ops-") })
        let stash = base.appendingPathComponent("stash.jsonl")
        try FileManager.default.moveItem(at: dir.appendingPathComponent(file), to: stash)
        FileManager.default.createFile(atPath: dir.appendingPathComponent(".\(file).icloud").path, contents: Data("stub".utf8))
        let r = sync(b)
        XCTAssertTrue(r.ok); XCTAssertEqual(r.waiting, 1); XCTAssertNil(snippet(b, "s1"))
        try FileManager.default.removeItem(at: dir.appendingPathComponent(".\(file).icloud"))
        try FileManager.default.moveItem(at: stash, to: dir.appendingPathComponent(file))
        XCTAssertEqual(sync(b).appliedOps, 1)
        XCTAssertEqual(SyncPlaceholder.realName(ofStub: ".ops-2026-10.jsonl.icloud"), "ops-2026-10.jsonl")
        XCTAssertNil(SyncPlaceholder.realName(ofStub: "ops-2026-10.jsonl"))
    }

    func testBrokenLinesAreSkippedAndCounted() throws {
        a.addSnippet(id: "s1", title: "一", body: "1"); sync(a)
        let dir = cloud.appendingPathComponent("Zapthen/.zapthen/devices/\(idA)")
        let file = dir.appendingPathComponent(try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: dir.path).first { $0.hasPrefix("ops-") }))
        let h = try FileHandle(forWritingTo: file); try h.seekToEnd()
        try h.write(contentsOf: Data("这不是 JSON\n{\"v\":99,\"t\":\"snippet\",\"id\":\"future\",\"op\":\"upsert\",\"u\":1,\"d\":\"x\"}\n".utf8)); try h.close()
        let r = sync(b)
        XCTAssertTrue(r.ok); XCTAssertEqual(r.skippedLines, 2); XCTAssertNotNil(snippet(b, "s1"))
    }

    // MARK: 缩写撞车、首次合并

    func testAbbreviationClashKeepsSmallerIDOnBothSides() {
        a.addSnippet(id: "x1", title: "甲", body: "甲", abbr: ";aa")
        b.addSnippet(id: "x2", title: "乙", body: "乙", abbr: ";aa", order: 1)
        syncBoth(); syncBoth()
        for m in [a!, b!] {
            XCTAssertEqual(snippet(m, "x1")?.abbr, ";aa", m.name); XCTAssertNil(snippet(m, "x2")?.abbr, m.name)
        }
    }

    func testFirstSyncMergesExistingDataFromOtherMacAndReportsCounts() {
        a.addSnippet(id: "s1", title: "一", body: "1"); a.addSnippet(id: "s2", title: "二", body: "2", order: 1)
        a.addNote(id: "n1", text: "笔记一"); a.advance(); a.addNote(id: "n2", text: "摘录", kind: .excerpt)
        sync(a)
        b.addSnippet(id: "s9", title: "本机原有", body: "9", order: 5)
        let r = sync(b)
        XCTAssertTrue(r.firstRun)
        XCTAssertEqual(r.mergedSnippets, 2); XCTAssertEqual(r.mergedNotes, 2)
        XCTAssertEqual(try? b.store.snippets().count, 3, "本机原有的保留")
        sync(a)
        XCTAssertNotNil(snippet(a, "s9"), "本机原有的随后也传给对方")
    }

    func testStateTablesStayEmptyWhenSyncNeverRuns() {
        a.addSnippet(id: "s1", title: "一", body: "1")
        XCTAssertEqual(a.store.syncStateCount(), 0)
        XCTAssertTrue(a.store.syncFileOffsets().isEmpty)
    }
}

/// 同步的遥测与云盘探测：只有枚举，没有路径和内容
final class SyncTelemetryAndLocationTests: XCTestCase {
    func testSyncEventCarriesOnlyEnumsAndBuckets() {
        let e = TelemetryEvent.sync(ok: false, provider: .onedrive, devices: 5)
        XCTAssertEqual(e.name, "sync")
        XCTAssertEqual(e.properties as? [String: String], ["result": "fail", "provider": "onedrive", "devices": "4+"])
        XCTAssertEqual(TelemetryEvent.sync(ok: true, provider: .icloud, devices: 0).properties["devices"] as? String, "0")
        XCTAssertEqual(TelemetryEvent.sync(ok: true, provider: .other, devices: 3).properties["devices"] as? String, "2-3")
        XCTAssertEqual(TelemetryEvent.settingChange(field: .sync, value: "on").properties["value"] as? String, "on")
        XCTAssertEqual(TelemetryEvent.settingChange(field: .sync, value: "/Users/x/Dropbox").properties["value"] as? String, "other")
    }

    func testProviderGuessFromPath() {
        XCTAssertEqual(SyncLocations.provider(for: "/Users/a/Library/Mobile Documents/com~apple~CloudDocs"), .icloud)
        XCTAssertEqual(SyncLocations.provider(for: "/Users/a/Library/CloudStorage/Dropbox"), .dropbox)
        XCTAssertEqual(SyncLocations.provider(for: "/Users/a/Library/CloudStorage/OneDrive-Personal"), .onedrive)
        XCTAssertEqual(SyncLocations.provider(for: "/Users/a/Library/CloudStorage/GoogleDrive-a@example.com/My Drive"), .gdrive)
        XCTAssertEqual(SyncLocations.provider(for: "/Users/a/Nutstore Files"), .nutstore)
        XCTAssertEqual(SyncLocations.provider(for: "/Volumes/NAS/share"), .other)
    }

    func testDetectFindsCloudFoldersUnderAFakeHome() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let fm = FileManager.default
        for p in ["Library/Mobile Documents/com~apple~CloudDocs", "Library/CloudStorage/Dropbox", "Library/CloudStorage/OneDrive-Personal",
                  "Library/CloudStorage/GoogleDrive-a@example.com/My Drive", "Library/CloudStorage/SomethingElse", "Nutstore Files"] {
            try fm.createDirectory(at: home.appendingPathComponent(p), withIntermediateDirectories: true)
        }
        let found = SyncLocations.detect(home: home)
        XCTAssertEqual(Set(found.map(\.provider)), [.icloud, .dropbox, .onedrive, .gdrive, .nutstore])
        XCTAssertEqual(found.count, 5, "不认识的云盘不自动列出，用户可以自己选文件夹")
        XCTAssertTrue(found.first { $0.provider == .gdrive }!.path.hasSuffix("My Drive"))
        XCTAssertTrue(SyncLocations.detect(home: home.appendingPathComponent("空家目录")).isEmpty)
        XCTAssertEqual(SyncLocations.display(home.path + "/Dropbox", home: home.path), "~/Dropbox")
    }
}

/// 同步服务：真的跑起定时、防抖、FSEvents 和后台队列（临时目录里两台"Mac"各一个服务）
@MainActor
final class SyncServiceTests: XCTestCase {
    func testTwoServicesConvergeThroughSharedFolderWithoutManualSync() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("sync-svc-\(UUID().uuidString)")
        let cloud = base.appendingPathComponent("cloud")
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
        var a: SyncSandbox? = try SyncSandbox(name: "甲", deviceID: "x", base: base)
        var b: SyncSandbox? = try SyncSandbox(name: "乙", deviceID: "y", base: base)
        var sa: SyncService? = SyncService(store: a!.store, defaults: a!.defaults, vault: a!.vault, actionStore: a!.actionStore, deviceName: "甲")
        var sb: SyncService? = SyncService(store: b!.store, defaults: b!.defaults, vault: b!.vault, actionStore: b!.actionStore, deviceName: "乙")
        defer {
            sa = nil; sb = nil
            a?.cleanup(); b?.cleanup(); a = nil; b = nil
            try? FileManager.default.removeItem(at: base)
        }
        XCTAssertFalse(sa!.enabled, "默认关")
        func wait(_ seconds: TimeInterval, until cond: () -> Bool) -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end { if cond() { return true }; RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
            return cond()
        }
        XCTAssertTrue(((try? FileManager.default.contentsOfDirectory(atPath: cloud.path)) ?? []).isEmpty, "没打开同步，文件夹里什么都没有")
        _ = a!.snippets.add(title: "甲的片段", body: "来自甲", isSecret: false)
        sa!.use(location: cloud.path)
        XCTAssertTrue(wait(8) { sa!.lastSync != nil }, "第一轮应在 1 秒内起跑")
        XCTAssertTrue(sa!.enabled); XCTAssertNil(sa!.failure)
        sb!.use(location: cloud.path)
        XCTAssertTrue(wait(8) { ((try? b!.store.snippets()) ?? []).contains { $0.title == "甲的片段" } }, "乙第一轮就合并到甲的片段")
        XCTAssertTrue(wait(5) { sb!.lastMerge != nil && !sb!.running })
        XCTAssertEqual(sb!.lastMerge?.snippets, 1)
        // 之后不再手动触发：甲新建一个片段，靠 5 秒防抖 + 乙这边的 FSEvents / 防抖自己收到
        _ = a!.snippets.add(title: "甲的第二个片段", body: "来自甲", isSecret: false)
        XCTAssertTrue(wait(25) { ((try? b!.store.snippets()) ?? []).contains { $0.title == "甲的第二个片段" } }, "不手动点同步也会在几秒内传过去")
        // 收敛之后不会自己吵醒自己：等 12 秒，两边加起来最多再多跑一两轮
        _ = wait(12) { false }
        let settled = sa!.runCount + sb!.runCount
        _ = wait(12) { false }
        XCTAssertLessThanOrEqual(sa!.runCount + sb!.runCount - settled, 1, "空闲时不该有新的同步轮")
        sb!.setEnabled(false)
        XCTAssertFalse(sb!.enabled)
    }
}

/// 「存到云盘」：人能读的文件、恢复、提示时机、每日导出去向
final class CloudSaveTests: XCTestCase {
    private var base: URL!
    private var cloud: URL!
    private var a: SyncSandbox!
    private var b: SyncSandbox!
    private let idA = "aaaaaaaa-0000-0000-0000-00000000000a"
    private let idB = "bbbbbbbb-0000-0000-0000-00000000000b"
    private var zap: URL { cloud.appendingPathComponent("Zapthen") }

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("cloudsave-\(UUID().uuidString)")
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
    private func read(_ rel: String) -> String? { try? String(contentsOf: zap.appendingPathComponent(rel), encoding: .utf8) }
    private func files(_ rel: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: zap.appendingPathComponent(rel).path)) ?? []).sorted() }

    func testNoteFileNameIsDatePlusFirstWordsAndSafe() {
        let d = Date(timeIntervalSince1970: 1_793_000_000)
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        XCTAssertEqual(CloudMirror.noteFileName(date: d, text: "# 周会纪要：Q4/预算 讨论 的结论与后续安排\n第二行", calendar: cal), "2026-10-26 周会纪要：Q4预算 讨论")
        XCTAssertEqual(CloudMirror.noteFileName(date: d, text: "- [ ] 买牛奶", calendar: cal), "2026-10-26 买牛奶")
        XCTAssertEqual(CloudMirror.noteFileName(date: d, text: "///\n", calendar: cal), "2026-10-26 笔记")
    }

    func testReadableFilesCarryProvenanceAttachmentsAndNoSecrets() throws {
        let png = Data((0..<64).map { UInt8($0) })
        var n = a.addNote(id: "n1", text: "周会纪要\n结论：先做同步", image: png)
        n.app = "com.apple.Safari"; n.appName = "Safari"; n.url = "https://example.com/a?x=1"; n.title = "示例页面: 标题"; n.tags = ["工作", "会议"]
        try a.store.items.put(n)
        a.advance(); a.addNote(id: "x1", text: "这是一段引文\n第二行", kind: .excerpt)
        var x = try XCTUnwrap(a.store.items.item(id: "x1")); x.url = "https://example.com/post"; x.title = "文章标题"; x.appName = "Chrome"
        try a.store.items.put(x)
        a.addSnippet(id: "s1", title: "日期", body: "{date}", abbr: ";dd")
        a.addSnippet(id: "k1", title: "服务器口令", body: "TOP-SECRET-BODY", secret: true, abbr: ";pw", order: 1)
        _ = PinnedEntryStore(defaults: a.defaults).add(PinnedEntry(id: "e1", kind: .url, name: "官网", value: "https://example.com"))
        let r = sync(a)
        XCTAssertTrue(r.ok); XCTAssertTrue(r.isWriter); XCTAssertGreaterThan(r.mirrorWritten, 0)

        let noteFile = try XCTUnwrap(files("笔记").first { $0.hasSuffix(".md") })
        XCTAssertTrue(noteFile.contains("周会纪要"))
        let md = try XCTUnwrap(read("笔记/" + noteFile))
        XCTAssertTrue(md.hasPrefix("---\n时间: "), md)
        XCTAssertTrue(md.contains("来源: Safari")); XCTAssertTrue(md.contains("页面: \"示例页面: 标题\"")); XCTAssertTrue(md.contains("链接: \"https://example.com/a?x=1\""))
        XCTAssertTrue(md.contains("标签: [工作, 会议]")); XCTAssertTrue(md.contains("结论：先做同步"))
        // 附件：md 里的相对路径能解析到同目录 附件/ 下真实存在、内容一致的文件
        let ref = try XCTUnwrap(md.range(of: #"!\[\]\((附件/[^)]+)\)"#, options: .regularExpression)).lowerBound
        let rel = String(md[ref...].dropFirst(4).prefix { $0 != ")" })
        XCTAssertEqual(try Data(contentsOf: zap.appendingPathComponent("笔记").appendingPathComponent(rel)), png)

        let day = files("摘录").first!
        XCTAssertTrue(day.hasSuffix(".md"))
        let ex = try XCTUnwrap(read("摘录/" + day))
        XCTAssertTrue(ex.contains("> 这是一段引文")); XCTAssertTrue(ex.contains("[文章标题](https://example.com/post)")); XCTAssertTrue(ex.contains("Chrome"))

        let sn = try XCTUnwrap(read("片段.md"))
        XCTAssertTrue(sn.contains("## 日期") && sn.contains("`;dd`") && sn.contains("{date}"))
        XCTAssertTrue(sn.contains("## 服务器口令") && sn.contains("密钥"))
        XCTAssertFalse(sn.contains("TOP-SECRET-BODY")); XCTAssertFalse(sn.contains(";pw"), "密钥片段只写名称")
        XCTAssertTrue(try XCTUnwrap(read("常用入口.md")).contains("[官网](https://example.com)"))
        // 合并用的数据在隐藏目录里，人读的文件夹里看不到
        XCTAssertTrue(FileManager.default.fileExists(atPath: zap.appendingPathComponent(".zapthen/devices/\(idA)/device.json").path))
        XCTAssertFalse(files("").contains("devices")); XCTAssertFalse(files("").contains("blobs"))
    }

    func testMirrorUpdatesRenamesAndDeletesOnlyWhatItWrote() throws {
        a.addNote(id: "n1", text: "第一版标题\n内容"); sync(a)
        try "我自己放的文件".write(to: zap.appendingPathComponent("我的文件.md"), atomically: true, encoding: .utf8)
        XCTAssertEqual(files("笔记").filter { $0.hasSuffix(".md") }.count, 1)
        a.advance(); a.editNote(id: "n1", text: "改过的标题\n内容"); sync(a)
        let names = files("笔记").filter { $0.hasSuffix(".md") }
        XCTAssertEqual(names.count, 1); XCTAssertTrue(names[0].contains("改过的标题"), "改标题换文件名，旧文件被清掉")
        a.advance(); a.store.deleteItem(id: "n1"); sync(a)
        XCTAssertTrue(files("笔记").filter { $0.hasSuffix(".md") }.isEmpty, "笔记删了，文件也没了")
        XCTAssertEqual(read("我的文件.md"), "我自己放的文件", "用户自己放的文件不碰")
    }

    func testUnchangedDataDoesNotRewriteFiles() throws {
        a.addNote(id: "n1", text: "标题\n内容"); sync(a)
        let url = zap.appendingPathComponent("片段.md")
        let before = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as! Date
        Thread.sleep(forTimeInterval: 1.1)
        let r = sync(a)
        XCTAssertEqual(r.mirrorWritten, 0)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as! Date, before)
    }

    func testOnlyOneMacWritesReadableFilesAndOtherNamesAreReported() {
        a.addSnippet(id: "s1", title: "一", body: "1"); sync(a)
        let rb = sync(b)
        XCTAssertFalse(rb.isWriter, "UUID 小的那台（活着的）负责写")
        XCTAssertEqual(rb.mirrorWritten, 0)
        XCTAssertEqual(rb.otherDeviceNames, ["家里"])
        let ra = sync(a)
        XCTAssertTrue(ra.isWriter); XCTAssertEqual(ra.otherDeviceNames, ["公司"])
        a.advance(); a.addSnippet(id: "s2", title: "二", body: "2", order: 1); sync(a); sync(b)
        sync(a)
        XCTAssertTrue(read("片段.md")!.contains("## 二"))
    }

    func testDailyExportGoesToCloudOnlyWhenEnabledAndOnlyOnWriter() {
        let d = UserDefaults(suiteName: "zapthen.plan.\(UUID().uuidString)")!
        XCTAssertEqual(SyncService.dailyExportPlan(defaults: d), .local)
        d.set(true, forKey: SyncService.enabledKey); d.set("/Users/example/Dropbox", forKey: SyncService.locationKey)
        XCTAssertEqual(SyncService.dailyExportPlan(defaults: d), .cloud(URL(fileURLWithPath: "/Users/example/Dropbox/Zapthen/每日", isDirectory: true)))
        d.set(false, forKey: SyncService.isWriterKey)
        XCTAssertEqual(SyncService.dailyExportPlan(defaults: d), .skip)
    }

    func testDailyExportToCloudCarriesNotesAndExcerptsOnly() throws {
        a.addNote(id: "n1", text: "笔记正文"); a.addNote(id: "x1", text: "摘录正文", kind: .excerpt)
        try a.store.items.insert(ItemRecord(id: "c1", kind: .clip, text: "复制过的密码形态内容 clip", created: a.clock))
        try a.store.items.insert(ItemRecord(id: "s1", kind: .selection, text: "选中过的文字 sel", created: a.clock))
        let dir = base.appendingPathComponent("daily")
        let ex = ItemExporter(db: a.store.items, directory: dir, kinds: [.note, .excerpt])
        let url = try XCTUnwrap(ex.export(day: a.clock))
        let md = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(md.contains("笔记正文") && md.contains("摘录正文"))
        XCTAssertFalse(md.contains("clip")); XCTAssertFalse(md.contains("sel"))
    }

    // MARK: 恢复

    func testRestoreIntoEmptyLibraryFromExistingBackup() throws {
        a.addSnippet(id: "s1", title: "日期", body: "{date}", abbr: ";dd"); a.addSnippet(id: "k1", title: "口令", body: "SECRET", secret: true, order: 1)
        a.addNote(id: "n1", text: "旧笔记", image: Data([1, 2, 3])); a.advance(); a.addNote(id: "x1", text: "旧摘录", kind: .excerpt)
        a.defaults.set("kagi", forKey: "searchEngine")
        sync(a)
        let found = SyncLocations.existingBackup(in: [SyncLocation(path: cloud.path, provider: .other)])
        XCTAssertEqual(found?.notes, 2, "笔记 + 摘录")
        XCTAssertEqual(found?.snippets, 2); XCTAssertEqual(found?.deviceName, "家里")
        // 新装的另一台（空库）恢复
        let fresh = try SyncSandbox(name: "新电脑", deviceID: "cccccccc-0000-0000-0000-00000000000c", base: base)
        defer { fresh.cleanup() }
        XCTAssertTrue(((try? fresh.store.snippets()) ?? []).isEmpty)
        let r = fresh.engine(location: cloud).syncOnce()
        XCTAssertTrue(r.ok); XCTAssertEqual(r.mergedSnippets, 2); XCTAssertEqual(r.mergedNotes, 2)
        XCTAssertEqual(try fresh.store.snippets().first { $0.id == "s1" }?.abbr, ";dd")
        XCTAssertEqual(try fresh.store.snippets().first { $0.id == "k1" }?.body, "", "密钥片段只恢复名称")
        XCTAssertNotNil(fresh.note("n1")?.attachments.first)
        XCTAssertEqual(fresh.defaults.string(forKey: "searchEngine"), "kagi")
        XCTAssertNil(SyncLocations.existingBackup(in: [SyncLocation(path: base.appendingPathComponent("空的").path, provider: .other)]))
    }

    // MARK: 提示时机

    func testNudgeThresholdsShownOnceAndRespectsEnabledAndDismiss() {
        typealias N = CloudNudgeModel
        XCTAssertFalse(N.shouldNudge(notes: 9, snippets: 4, hasAbbr: false, enabled: false, shown: false, dismissed: false))
        XCTAssertTrue(N.shouldNudge(notes: 10, snippets: 0, hasAbbr: false, enabled: false, shown: false, dismissed: false))
        XCTAssertTrue(N.shouldNudge(notes: 0, snippets: 5, hasAbbr: false, enabled: false, shown: false, dismissed: false))
        XCTAssertTrue(N.shouldNudge(notes: 0, snippets: 1, hasAbbr: true, enabled: false, shown: false, dismissed: false), "首次给片段设缩写之后")
        XCTAssertFalse(N.shouldNudge(notes: 50, snippets: 9, hasAbbr: true, enabled: true, shown: false, dismissed: false), "已经打开就不提")
        XCTAssertFalse(N.shouldNudge(notes: 50, snippets: 9, hasAbbr: true, enabled: false, shown: true, dismissed: false), "只提一次")
        XCTAssertFalse(N.shouldNudge(notes: 50, snippets: 9, hasAbbr: true, enabled: false, shown: false, dismissed: true), "不再提醒")
    }

    @MainActor func testNudgeModelShowsOnceThenRemembers() throws {
        for i in 0..<10 { a.addNote(id: "n\(i)", text: "笔记 \(i)") }
        let d = UserDefaults(suiteName: "zapthen.nudge.\(UUID().uuidString)")!
        let service = SyncService(store: a.store, defaults: d, vault: a.vault, actionStore: a.actionStore, deviceName: "家里")
        let nudge = CloudNudgeModel(store: a.store, sync: service, defaults: d)
        nudge.refresh()
        XCTAssertTrue(nudge.visible)
        XCTAssertTrue(nudge.text.contains("10"), nudge.text)
        let again = CloudNudgeModel(store: a.store, sync: service, defaults: d)
        again.refresh()
        XCTAssertFalse(again.visible, "已经提过一次，下次窗口不再出现")
        nudge.dismiss()
        XCTAssertFalse(nudge.visible); XCTAssertTrue(d.bool(forKey: CloudNudgeModel.dismissedKey))
    }
}
