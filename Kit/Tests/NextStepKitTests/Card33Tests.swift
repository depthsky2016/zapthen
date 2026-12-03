import XCTest
@testable import NextStepKit
@testable import ItemsCore

/// 0.33.0（卡 33）：文件架（临时 + 常用）。全部在临时目录里做：不碰真实的 Application Support、云盘、下载目录，不碰 NSPasteboard.general，
/// 不移动任何真实文件，废纸篓用记录器代替。覆盖：存储（重名、目录被外部增删、撤销、挪回原处、云盘上限、云盘开关）、菜单按键、搜索命中、
/// 面板行内展开、访达动作、文件架视图、遥测白名单、新功能清单、快捷键注册表、发送路径没有按键事件。
@MainActor
final class Card33Tests: XCTestCase {
    private var root: URL!          // 本测试的根：下面放「用户的文件」「本机文件架」「假云盘」「假废纸篓」
    private var work: URL!          // 用户放文件的地方（假下载目录）
    private var cloud: URL!         // 假云盘
    private var bin: URL!           // 假废纸篓
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        Localizer.languageOverride = "zh-Hans"
        root = FileManager.default.temporaryDirectory.appendingPathComponent("c33-\(UUID().uuidString)", isDirectory: true)
        work = root.appendingPathComponent("下载", isDirectory: true)
        cloud = root.appendingPathComponent("云盘", isDirectory: true)
        bin = root.appendingPathComponent("废纸篓", isDirectory: true)
        for d in [work!, cloud!, bin!] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: 夹具

    @discardableResult
    private func make(_ name: String, in dir: URL? = nil, bytes: Int = 4) throws -> URL {
        let u = (dir ?? work).appendingPathComponent(name)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: bytes).write(to: u)
        return u
    }

    private func locations(cloud useCloud: Bool = false) -> ShelfLocations {
        ShelfLocations(root: root.appendingPathComponent("本机/文件架", isDirectory: true), cloudRoot: useCloud ? cloud.appendingPathComponent("Zapthen", isDirectory: true) : nil)
    }

    private func store(cloud useCloud: Bool = false, maxSync: Int64 = ShelfConfig.maxSyncBytes) -> ShelfStore {
        let bin = self.bin!
        return ShelfStore(locations: locations(cloud: useCloud), maxSyncBytes: maxSync, trash: { url in
            try FileManager.default.moveItem(at: url, to: bin.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent))
        })
    }

    private func exists(_ u: URL) -> Bool { FileManager.default.fileExists(atPath: u.path) }
    private func binCount() -> Int { ((try? FileManager.default.contentsOfDirectory(atPath: bin.path)) ?? []).count }

    // MARK: A. 存储：临时

    func testTempMovesInAndFreesTheOriginal() throws {
        let s = store()
        let f = try make("示例报价.pdf")
        let r = s.add([f], area: .temp, now: t0)
        XCTAssertEqual(r.count, 1)
        XCTAssertEqual(r[0].status, .added)
        XCTAssertTrue(r[0].moved)
        XCTAssertFalse(exists(f), "临时默认移进来：原位置让出")
        let e = try XCTUnwrap(r[0].entry)
        XCTAssertTrue(exists(s.url(of: e)))
        XCTAssertEqual(e.originalPath, f.path)
        XCTAssertEqual(e.area, .temp)
        XCTAssertEqual(e.displayName, "示例报价.pdf")
        XCTAssertEqual(e.size, 4)
        XCTAssertTrue(s.url(of: e).path.hasPrefix(locations().tempDir.path), "临时只在本机文件架目录里")
        XCTAssertFalse(s.url(of: e).path.contains("Documents"), "不放文稿")
    }

    func testTempOptionCopyKeepsTheOriginal() throws {
        let s = store()
        let f = try make("示例照片.png")
        let r = s.add([f], area: .temp, copy: true, now: t0)
        XCTAssertFalse(r[0].moved)
        XCTAssertTrue(exists(f), "按住 ⌥ 改成复制：原文件不动")
        XCTAssertTrue(exists(s.url(of: r[0].entry!)))
    }

    func testFavoriteAlwaysCopies() throws {
        let s = store()
        let f = try make("名片-示例.png")
        let r = s.add([f], area: .favorite, copy: false, now: t0)
        XCTAssertFalse(r[0].moved)
        XCTAssertTrue(exists(f), "常用一律复制，原文件不动")
        XCTAssertEqual(r[0].entry?.area, .favorite)
        XCTAssertTrue(s.url(of: r[0].entry!).path.hasPrefix(locations().localFavoriteDir.path))
    }

    func testDuplicateNamesGetFinderStyleSuffix() throws {
        let s = store()
        let first = try make("名片.png", in: work.appendingPathComponent("甲"))
        let second = try make("名片.png", in: work.appendingPathComponent("乙"))
        let third = try make("名片.png", in: work.appendingPathComponent("丙"))
        let r = s.add([first, second, third], area: .temp, now: t0)
        XCTAssertEqual(r.compactMap { $0.entry?.fileName }, ["名片.png", "名片 2.png", "名片 3.png"], "重名：名片 2、名片 3")
        XCTAssertEqual(s.list(.temp).count, 3)
        // 常用里也一样，且两格各自的重名互不影响
        let fav = s.add([try make("名片.png", in: work.appendingPathComponent("丁"))], area: .favorite, now: t0)
        XCTAssertEqual(fav[0].entry?.fileName, "名片.png")
    }

    func testUniqueNameTable() throws {
        let dir = root.appendingPathComponent("u", isDirectory: true)
        for n in ["名片.png", "名片 2.png", "名片 3.png", "README", "a.tar.gz"] { try make(n, in: dir) }
        XCTAssertEqual(ShelfStore.uniqueName("名片.png", in: dir, taken: []), "名片 4.png")
        XCTAssertEqual(ShelfStore.uniqueName("README", in: dir, taken: []), "README 2")
        XCTAssertEqual(ShelfStore.uniqueName("a.tar.gz", in: dir, taken: []), "a.tar 2.gz")
        XCTAssertEqual(ShelfStore.uniqueName("新.txt", in: dir, taken: []), "新.txt")
        XCTAssertEqual(ShelfStore.uniqueName("新.txt", in: dir, taken: ["新.txt"]), "新 2.txt", "索引里占着但还没落盘的名字也算")
    }

    func testFilesInsideTheShelfAreNotAddedAgain() throws {
        let s = store()
        let r = s.add([try make("a.txt")], area: .temp, now: t0)
        let inside = s.url(of: r[0].entry!)
        let again = s.add([inside], area: .favorite, now: t0)
        XCTAssertEqual(again[0].status, .skippedInsideShelf)
        XCTAssertEqual(s.entries.count, 1)
        XCTAssertEqual(ShelfDrop.accept([inside, work.appendingPathComponent("x.txt"), URL(string: "https://example.com/a")!], store: s).map(\.lastPathComponent), ["x.txt"])
    }

    func testMissingSourceFails() {
        let s = store()
        let r = s.add([work.appendingPathComponent("不存在.pdf")], area: .temp, now: t0)
        XCTAssertEqual(r[0].status, .failed)
        XCTAssertTrue(s.entries.isEmpty)
    }

    func testFolderCanBeAddedAndSizeIsRecursive() throws {
        let s = store()
        try make("资料/a.txt", bytes: 10)
        try make("资料/子/b.txt", bytes: 5)
        let r = s.add([work.appendingPathComponent("资料")], area: .temp, now: t0)
        XCTAssertEqual(r[0].entry?.size, 15)
        XCTAssertTrue(exists(s.url(of: r[0].entry!).appendingPathComponent("子/b.txt")))
    }

    // MARK: A. 撤销、挪回原处、挪到常用

    func testUndoMoveRestoresOriginalAndUndoCopyTrashesTheCopy() throws {
        let s = store()
        let f = try make("甲.txt")
        let g = try make("乙.txt")
        let moved = s.add([f], area: .temp, now: t0)
        XCTAssertEqual(s.undo(moved), 1)
        XCTAssertTrue(exists(f), "撤销移进来：搬回原处")
        XCTAssertTrue(s.entries.isEmpty)
        let copied = s.add([g], area: .temp, copy: true, now: t0)
        let copy = s.url(of: copied[0].entry!)
        XCTAssertEqual(s.undo(copied), 1)
        XCTAssertTrue(exists(g), "复制的原文件还在")
        XCTAssertFalse(exists(copy))
        XCTAssertEqual(binCount(), 1, "撤销复制 = 副本移到废纸篓（不硬删）")
    }

    func testMoveBackToOriginalPlaceAndConflicts() throws {
        let s = store()
        let f = try make("丙.txt")
        let id = try XCTUnwrap(s.add([f], area: .temp, now: t0)[0].entry?.id)
        // 原处已经被别的同名文件占了：换一个不冲突的名字
        try make("丙.txt")
        guard case .restored(let url) = s.moveBack(id: id) else { return XCTFail("应当挪回") }
        XCTAssertEqual(url.lastPathComponent, "丙 2.txt")
        XCTAssertTrue(exists(url))
        XCTAssertNil(s.entry(id: id), "挪回后不再在文件架里")
    }

    func testMoveBackWhenOriginalFolderIsGone() throws {
        let s = store()
        let f = try make("子/丁.txt")
        let id = try XCTUnwrap(s.add([f], area: .temp, now: t0)[0].entry?.id)
        try FileManager.default.removeItem(at: work.appendingPathComponent("子"))
        XCTAssertEqual(s.moveBack(id: id), .originalMissing)
        XCTAssertNotNil(s.entry(id: id), "挪不回去就留在文件架里")
        // 常用不能「挪回」
        let fav = try XCTUnwrap(s.add([try make("戊.txt")], area: .favorite, now: t0)[0].entry?.id)
        XCTAssertEqual(s.moveBack(id: fav), .notTemp)
    }

    func testMoveToFavoriteKeepsTheFileAndChangesArea() throws {
        let s = store()
        let id = try XCTUnwrap(s.add([try make("公司介绍.pdf")], area: .temp, now: t0)[0].entry?.id)
        XCTAssertTrue(s.moveToFavorite(id: id))
        let e = try XCTUnwrap(s.entry(id: id))
        XCTAssertEqual(e.area, .favorite)
        XCTAssertTrue(exists(s.url(of: e)))
        XCTAssertTrue(s.url(of: e).path.hasPrefix(locations().localFavoriteDir.path))
        XCTAssertTrue(s.list(.temp).isEmpty)
        XCTAssertFalse(s.moveToFavorite(id: id), "已经是常用")
    }

    // MARK: A. 改显示名

    func testRenameOnlyChangesTheDisplayName() throws {
        let s = store()
        let r = s.add([try make("scan0001.pdf")], area: .favorite, now: t0)
        let e = try XCTUnwrap(r[0].entry)
        XCTAssertTrue(s.rename(id: e.id, to: "  公司介绍（中）  "))
        XCTAssertEqual(s.entry(id: e.id)?.displayName, "公司介绍（中）")
        XCTAssertEqual(s.entry(id: e.id)?.fileName, "scan0001.pdf")
        XCTAssertTrue(exists(s.url(of: e)), "文件本身不动")
        s.rename(id: e.id, to: "   ")
        XCTAssertEqual(s.entry(id: e.id)?.displayName, "scan0001.pdf", "空的恢复成文件名")
        s.rename(id: e.id, to: String(repeating: "长", count: 100))
        XCTAssertEqual(s.entry(id: e.id)?.displayName.count, ShelfConfig.displayNameLimit)
        XCTAssertFalse(s.rename(id: "没有这个", to: "x"))
    }

    // MARK: A. 对账：以目录为准

    func testReconcileDropsEntriesWhoseFileWasDeletedInFinder() throws {
        let s = store()
        let a = try XCTUnwrap(s.add([try make("甲.txt")], area: .temp, now: t0)[0].entry)
        let b = try XCTUnwrap(s.add([try make("乙.txt")], area: .favorite, now: t0)[0].entry)
        try FileManager.default.removeItem(at: s.url(of: a))
        XCTAssertTrue(s.reconcile(now: t0))
        XCTAssertNil(s.entry(id: a.id), "目录里被删了，条目跟着没")
        XCTAssertNotNil(s.entry(id: b.id))
        XCTAssertFalse(s.reconcile(now: t0), "没变化就不报变化")
    }

    func testReconcileAddsFilesDroppedIntoTheFolders() throws {
        let s = store()
        let loc = locations()
        try make("外部放的.txt", in: loc.tempDir, bytes: 7)
        try make("外部名片.png", in: loc.localFavoriteDir, bytes: 9)
        try make(".DS_Store", in: loc.tempDir)
        XCTAssertTrue(s.reconcile(now: t0.addingTimeInterval(86_400)))
        let t = s.list(.temp), f = s.list(.favorite)
        XCTAssertEqual(t.map(\.displayName), ["外部放的.txt"], "隐藏文件不算")
        XCTAssertEqual(f.map(\.displayName), ["外部名片.png"])
        XCTAssertNil(t[0].originalPath, "访达里直接放进去的没有原位置")
        XCTAssertEqual(t[0].size, 7)
        XCTAssertEqual(f[0].size, 9)
    }

    func testIndexPersistsAndNewStoreReconcilesAtLaunch() throws {
        let s = store()
        let e = try XCTUnwrap(s.add([try make("持久.txt")], area: .favorite, now: t0)[0].entry)
        s.rename(id: e.id, to: "我的名片")
        try make("启动前新放的.txt", in: locations().tempDir)
        let again = store()
        XCTAssertEqual(again.entry(id: e.id)?.displayName, "我的名片", "索引在本机 JSON 里")
        XCTAssertEqual(again.list(.temp).map(\.displayName), ["启动前新放的.txt"], "启动时按目录对账")
        XCTAssertTrue(exists(locations().indexURL))
        XCTAssertFalse(locations().indexURL.path.hasPrefix(locations().tempDir.path), "索引不在临时目录里，不会被当成文件")
    }

    func testReconcileDedupesSameFileName() throws {
        let s = store()
        let e = try XCTUnwrap(s.add([try make("重.txt")], area: .temp, now: t0)[0].entry)
        let json = try String(contentsOf: locations().indexURL, encoding: .utf8)
        // 手工造一条同名重复的索引
        var dup = e; dup.id = "dup"
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        let dupJSON = String(data: try enc.encode(dup), encoding: .utf8)!
        let patched = json.replacingOccurrences(of: "\"entries\" : [", with: "\"entries\" : [\(dupJSON),")
        try patched.write(to: locations().indexURL, atomically: true, encoding: .utf8)
        let again = store()
        XCTAssertEqual(again.entries.count, 1)
    }

    // MARK: A. 清理：不自动删，放满才标，清掉走废纸篓

    func testOldMarkingBoundaryAndClean() throws {
        let s = store()
        let day: TimeInterval = 86_400
        let fresh = try XCTUnwrap(s.add([try make("新.txt")], area: .temp, now: t0.addingTimeInterval(-6 * day - 23 * 3600))[0].entry)
        let exact = try XCTUnwrap(s.add([try make("满.txt")], area: .temp, now: t0.addingTimeInterval(-7 * day))[0].entry)
        let older = try XCTUnwrap(s.add([try make("旧.txt")], area: .temp, now: t0.addingTimeInterval(-30 * day))[0].entry)
        let fav = try XCTUnwrap(s.add([try make("常.txt")], area: .favorite, now: t0.addingTimeInterval(-90 * day))[0].entry)
        XCTAssertEqual(Set(s.oldEntries(now: t0, days: 7).map(\.id)), [exact.id, older.id], "6 天 23 小时不算，整 7 天算；常用永远不算")
        XCTAssertEqual(s.oldEntries(now: t0, days: 30).map(\.id), [older.id])
        XCTAssertEqual(ShelfText.ageText(exact, now: t0, oldDays: 7), "放了 7 天")
        XCTAssertEqual(ShelfText.ageText(older, now: t0, oldDays: 7), "放了 30 天")
        XCTAssertNotEqual(ShelfText.ageText(fresh, now: t0, oldDays: 7), "放了 6 天", "没放满不写「放了 N 天」")
        XCTAssertEqual(ShelfStore.ageDays(exact, now: t0), 7)
        XCTAssertEqual(ShelfStore.ageDays(older, now: t0), 30)
        XCTAssertEqual(ShelfStore.ageDays(exact, now: t0.addingTimeInterval(-10 * 86_400)), 0, "时间倒退不出负数")
        XCTAssertEqual(s.entries.count, 4, "不自动删除")
        XCTAssertEqual(s.cleanOld(now: t0, days: 7), 2)
        XCTAssertEqual(binCount(), 2, "清掉 = 系统的移到废纸篓，不硬删")
        XCTAssertEqual(Set(s.entries.map(\.id)), [fresh.id, fav.id])
        XCTAssertEqual(s.cleanOld(now: t0, days: 7), 0)
    }

    func testRefsMarkOldAndCarryRealPaths() throws {
        let s = store()
        let day: TimeInterval = 86_400
        let e = try XCTUnwrap(s.add([try make("旧文件.txt")], area: .temp, now: t0.addingTimeInterval(-8 * day))[0].entry)
        let refs = s.refs(now: t0, oldDays: 7)
        let r = try XCTUnwrap(refs.first { $0.id == e.id })
        XCTAssertTrue(r.isOld)
        XCTAssertEqual(r.path, s.url(of: e).path)
        XCTAssertTrue(r.hasOriginal)
        XCTAssertEqual(r.searchDetail, "临时 · 放了 8 天")
    }

    // MARK: A. 常用跟随「存到云盘」

    func testFavoriteFollowsCloudAndTempStaysLocal() throws {
        let s = store(cloud: true)
        let fav = try XCTUnwrap(s.add([try make("名片.png")], area: .favorite, now: t0)[0].entry)
        let tmp = try XCTUnwrap(s.add([try make("临时.txt")], area: .temp, now: t0)[0].entry)
        let cloudFav = cloud.appendingPathComponent("Zapthen/文件架/常用", isDirectory: true)
        XCTAssertTrue(s.url(of: fav).path.hasPrefix(cloudFav.path), "云盘开着：常用放进云盘里的 Zapthen/文件架/常用")
        XCTAssertTrue(exists(cloudFav.appendingPathComponent("名片.png")))
        XCTAssertTrue(s.url(of: tmp).path.hasPrefix(locations().tempDir.path), "临时永远只在本机")
        XCTAssertFalse(s.url(of: tmp).path.hasPrefix(cloud.path))
    }

    func testOversizeFavoriteStaysLocalAtTheLimit() throws {
        // 上限边界：恰好等于上限的进云盘，多 1 字节的只存本机（用 10 字节的小上限代替 100 MB，逻辑相同）
        let s = store(cloud: true, maxSync: 10)
        let exact = try XCTUnwrap(s.add([try make("十字节.bin", bytes: 10)], area: .favorite, now: t0)[0].entry)
        let over = try XCTUnwrap(s.add([try make("十一字节.bin", bytes: 11)], area: .favorite, now: t0)[0].entry)
        XCTAssertFalse(exact.localOnly)
        XCTAssertTrue(over.localOnly)
        XCTAssertTrue(s.url(of: over).path.hasPrefix(locations().localFavoriteDir.path))
        XCTAssertTrue(s.url(of: exact).path.hasPrefix(cloud.path))
        XCTAssertEqual(ShelfFileRef(entry: over, url: s.url(of: over), now: t0, oldDays: 7).detail.hasSuffix("只存本机"), true, "超过上限的标注「只存本机」")
        XCTAssertEqual(ShelfConfig.maxSyncBytes, 100 * 1024 * 1024)
    }

    func testTurningCloudOffMovesFavoritesBackToThisMac() throws {
        let on = store(cloud: true)
        let fav = try XCTUnwrap(on.add([try make("名片.png")], area: .favorite, now: t0)[0].entry)
        XCTAssertTrue(on.url(of: fav).path.hasPrefix(cloud.path))
        on.update(locations: locations(cloud: false))
        let moved = try XCTUnwrap(on.entry(id: fav.id))
        XCTAssertTrue(on.url(of: moved).path.hasPrefix(locations().localFavoriteDir.path), "关了云盘：常用搬回本机")
        XCTAssertTrue(exists(on.url(of: moved)))
        XCTAssertFalse(exists(cloud.appendingPathComponent("Zapthen/文件架/常用/名片.png")))
        on.update(locations: locations(cloud: true))
        XCTAssertTrue(on.url(of: try XCTUnwrap(on.entry(id: fav.id))).path.hasPrefix(cloud.path), "再打开：搬回云盘")
    }

    func testTurningCloudOffAcrossRelaunchMovesFavoritesToo() throws {
        let on = store(cloud: true)
        let fav = try XCTUnwrap(on.add([try make("名片.png")], area: .favorite, now: t0)[0].entry)
        let relaunched = store(cloud: false)          // 用户在上次退出后关了云盘，下次启动
        let e = try XCTUnwrap(relaunched.entry(id: fav.id))
        XCTAssertTrue(exists(relaunched.url(of: e)))
        XCTAssertTrue(relaunched.url(of: e).path.hasPrefix(locations().localFavoriteDir.path))
    }

    func testStandardLocationsReadSyncSettings() throws {
        let suite = UserDefaults(suiteName: "c33.\(UUID().uuidString)")!
        let support = root.appendingPathComponent("support", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        XCTAssertNil(ShelfLocations.standard(supportBase: support, defaults: suite).cloudRoot, "没开云盘")
        suite.set(true, forKey: SyncService.enabledKey)
        suite.set(cloud.path, forKey: SyncService.locationKey)
        let on = ShelfLocations.standard(supportBase: support, defaults: suite)
        XCTAssertEqual(on.cloudRoot?.path, cloud.appendingPathComponent(SyncEngine.folderName).path)
        XCTAssertTrue(on.root.path.hasSuffix("Zapthen/文件架"))
        XCTAssertTrue(on.favoriteDir.path.hasSuffix("Zapthen/文件架/常用"))
        suite.set(root.appendingPathComponent("不在了").path, forKey: SyncService.locationKey)
        XCTAssertNil(ShelfLocations.standard(supportBase: support, defaults: suite).cloudRoot, "云盘文件夹不在了：回到本机")
        XCTAssertTrue(ShelfLocations.standard(supportBase: support, defaults: suite).root.path.hasPrefix(support.path), "测试用的 Application Support 是注入的临时目录")
    }

    func testOldDaysSettingClampsAndDefaults() {
        let suite = UserDefaults(suiteName: "c33.\(UUID().uuidString)")!
        XCTAssertEqual(ShelfConfig.oldDays(suite), 7)
        suite.set(14, forKey: ShelfConfig.oldDaysKey)
        XCTAssertEqual(ShelfConfig.oldDays(suite), 14)
        suite.set(0, forKey: ShelfConfig.oldDaysKey)
        XCTAssertEqual(ShelfConfig.oldDays(suite), 7)
        suite.set(500, forKey: ShelfConfig.oldDaysKey)
        XCTAssertEqual(ShelfConfig.oldDays(suite), 7)
        let m = ShelfSettingsModel(defaults: suite)
        m.setOldDays(500)
        XCTAssertEqual(m.oldDays, 90)
        m.setOldDays(-3)
        XCTAssertEqual(m.oldDays, 1)
        XCTAssertEqual(ShelfConfig.oldDays(suite), 1)
    }

    // MARK: 菜单：动作列表、发送选项、按键

    private func ref(_ id: String, _ area: ShelfArea, name: String = "示例.pdf", original: Bool = true, old: Bool = false) -> ShelfFileRef {
        ShelfFileRef(id: id, area: area, displayName: name, fileName: name, path: "/tmp/c33-\(id)/\(name)", hasOriginal: original, sizeText: "1 KB", ageText: old ? "放了 8 天" : "刚刚", isOld: old)
    }

    private let chatA = ChatTarget(bundleID: "test.chat.a", name: "示例聊天 A")
    private let chatB = ChatTarget(bundleID: "test.chat.b", name: "示例聊天 B")
    private let chatC = ChatTarget(bundleID: "test.chat.c", name: "示例聊天 C")
    private let chatD = ChatTarget(bundleID: "test.chat.d", name: "示例聊天 D")

    private func key(_ code: UInt16, shift: Bool = false, command: Bool = false, option: Bool = false) -> HomeKey { HomeKey(keyCode: code, characters: nil, command: command, option: option, shift: shift) }

    func testActionsPerArea() {
        XCTAssertEqual(ShelfAction.actions(for: [ref("t", .temp)]), [.open, .send, .drag, .reveal, .copyPath, .moveToFavorite, .moveBack])
        XCTAssertEqual(ShelfAction.actions(for: [ref("t", .temp, original: false)]), [.open, .send, .drag, .reveal, .copyPath, .moveToFavorite], "没记原位置就没有「挪回原处」")
        XCTAssertEqual(ShelfAction.actions(for: [ref("f", .favorite)]), [.open, .send, .drag, .reveal, .copyPath, .rename])
        XCTAssertEqual(ShelfAction.actions(for: [ref("a", .temp), ref("b", .temp)]), [.open, .send, .reveal, .copyPath, .moveToFavorite], "多选只留对一批文件有意义的")
        XCTAssertEqual(ShelfAction.actions(for: [ref("a", .temp), ref("b", .favorite)]), [.open, .send, .reveal, .copyPath])
        XCTAssertEqual(ShelfAction.actions(for: []), [])
        XCTAssertEqual(ShelfAction.moveBack.outMethod, .moveBack)
        XCTAssertEqual(ShelfAction.drag.outMethod, .drag)
        XCTAssertNil(ShelfAction.send.outMethod)
        XCTAssertNil(ShelfAction.rename.outMethod)
    }

    func testSendOptionsForFilesHaveChatsThenShareAndNoQR() {
        let o = SendOptions.buildForFiles(chats: [chatA, chatB, chatC, chatD])
        XCTAssertEqual(o.map(\.route), [.chat(bundleID: "test.chat.a"), .chat(bundleID: "test.chat.b"), .chat(bundleID: "test.chat.c"), .share], "最多 3 个聊天 App，然后系统共享")
        XCTAssertFalse(o.contains { $0.route == .qr }, "文件不出二维码")
        XCTAssertEqual(SendOptions.buildForFiles(chats: []).map(\.route), [.share])
        XCTAssertEqual(SendOptions.shelfMethod(.chat(bundleID: "x")), .sendChat)
        XCTAssertEqual(SendOptions.shelfMethod(.share), .share)
    }

    func testMenuKeysWalkActionsThenSend() {
        var m = ShelfMenu(refs: [ref("f", .favorite)], chats: [chatA, chatB], startWithSend: false)
        XCTAssertEqual(m.mode, .actions)
        XCTAssertEqual(m.handle(key(125)), .none)
        XCTAssertEqual(m.cursor, 1)
        XCTAssertEqual(m.handle(key(126)), .none)
        XCTAssertEqual(m.handle(key(126)), .close, "在第一项再按 ↑ = 收起")
        // 回车选「发送…」→ 换成发送选项
        m = ShelfMenu(refs: [ref("f", .favorite)], chats: [chatA, chatB], startWithSend: false)
        XCTAssertEqual(m.handle(key(125)), .none)             // 0.44.0：第一项现在是「打开」，「发送…」是第二项
        XCTAssertEqual(m.handle(key(36)), .none)
        XCTAssertEqual(m.mode, .send)
        XCTAssertEqual(m.sendOptions.count, 3)
        XCTAssertEqual(m.handle(key(125)), .none)
        XCTAssertEqual(m.handle(key(36)), .send(.chat(bundleID: "test.chat.b"), ids: ["f"]))
        // ← / Esc：发送先退回动作，再收起
        m = ShelfMenu(refs: [ref("f", .favorite)], chats: [chatA], startWithSend: true)
        XCTAssertEqual(m.mode, .send)
        XCTAssertEqual(m.handle(key(53)), .none)
        XCTAssertEqual(m.mode, .actions)
        XCTAssertEqual(m.handle(key(123)), .close)
        // 其他动作回车 = 执行
        m = ShelfMenu(refs: [ref("f", .favorite)], chats: [], startWithSend: false)
        _ = m.handle(key(125)); _ = m.handle(key(125)); _ = m.handle(key(125))
        XCTAssertEqual(m.handle(key(36)), .perform(.reveal, ids: ["f"]))
        // 带修饰键的键菜单不管
        XCTAssertEqual(m.handle(key(36, command: true)), .unhandled)
        XCTAssertEqual(m.handle(key(0)), .unhandled)
    }

    // MARK: 搜索

    private func sources(_ refs: [ShelfFileRef]) -> PanelSearchSources {
        var s = PanelSearchSources(now: t0)
        s.shelf = refs
        s.shelfChats = [chatA, chatB]
        return s
    }

    private func shelfRefs() -> [ShelfFileRef] {
        [ref("c1", .favorite, name: "名片-示例.png"), ref("c2", .favorite, name: "示例公司介绍.pdf"), ref("t1", .temp, name: "下周会议材料.pptx", old: true), ref("t2", .temp, name: "IMG_2041.jpg")]
    }

    func testSearchByNameAndFileName() {
        let rows = PanelSearch.run(query: "名片", sources: sources(shelfRefs()))
        let hit = rows.first { if case .shelfFile(let id) = $0.command { id == "c1" } else { false } }
        XCTAssertNotNil(hit)
        XCTAssertEqual(hit?.kind, .shelf)
        XCTAssertEqual(hit?.title, "名片-示例.png")
        XCTAssertEqual(hit?.iconPath, "/tmp/c33-c1/名片-示例.png", "行上用文件自己的图标")
        XCTAssertEqual(hit?.detail, "常用 · 1 KB")
        let intro = PanelSearch.run(query: "公司介绍", sources: sources(shelfRefs()))
        XCTAssertTrue(intro.contains { $0.command == .shelfFile(id: "c2") }, "文件名里包含的词也能搜到")
        let oldRow = PanelSearch.run(query: "会议", sources: sources(shelfRefs())).first { $0.command == .shelfFile(id: "t1") }
        XCTAssertEqual(oldRow?.detail, "临时 · 放了 8 天", "临时放满的搜索行也写「放了 N 天」")
    }

    func testSearchMatchesPinyinAndExtensionLessStem() {
        XCTAssertTrue(PanelSearch.run(query: "mingpian", sources: sources(shelfRefs())).contains { $0.command == .shelfFile(id: "c1") })
        XCTAssertTrue(PanelSearch.run(query: "IMG_2041", sources: sources(shelfRefs())).contains { $0.command == .shelfFile(id: "t2") })
    }

    func testSearchRespectsMinimumLengthAndEmptyShelf() {
        XCTAssertFalse(PanelSearch.run(query: "i", sources: sources(shelfRefs())).contains { if case .shelfFile = $0.command { true } else { false } }, "一个字母不去匹配文件")
        XCTAssertTrue(PanelSearch.run(query: "片", sources: sources(shelfRefs())).contains { $0.command == .shelfFile(id: "c1") }, "一个汉字就够")
        XCTAssertFalse(PanelSearch.run(query: "名片", sources: sources([])).contains { if case .shelfFile = $0.command { true } else { false } })
    }

    func testShelfCommandRow() {
        for q in ["文件架", "shelf", "暂存", "临时文件"] {
            XCTAssertTrue(PanelSearch.run(query: q, sources: sources([])).contains { $0.command == .openShelf }, q)
        }
        XCTAssertFalse(PanelSearch.run(query: "天气", sources: sources([])).contains { $0.command == .openShelf })
        let row = PanelSearch.run(query: "文件架", sources: sources([])).first { $0.command == .openShelf }
        XCTAssertEqual(row?.title, "文件架")
        // 可以固定到常驻快捷方式
        XCTAssertEqual(row.flatMap(PinnedFeature.candidate(for:))?.value, ShortcutID.shelf)
    }

    // MARK: 面板：回车展开发送，→ 展开动作

    private func home(_ refs: [ShelfFileRef]) -> PanelHomeModel {
        let h = PanelHomeModel(entry: EntryModel(EntryInputs(), now: t0), chips: [], sources: sources(refs))
        h.scheduler = { _, _ in }
        h.pinService = PinService(store: PinnedEntryStore(defaults: UserDefaults(suiteName: "c33h.\(UUID().uuidString)")!))
        return h
    }

    func testEnterOnFileRowOpensSendOptions() {
        let h = home(shelfRefs())
        h.query = "名片"
        let i = h.results.firstIndex { $0.command == .shelfFile(id: "c1") }!
        h.highlighted = i
        var chosen = 0
        h.onChooseResult = { _, _, _ in chosen += 1 }
        XCTAssertTrue(h.handle(key(36)))
        XCTAssertEqual(chosen, 0, "回车不走 App 层，在模型里展开")
        XCTAssertEqual(h.expandedResult, i)
        XCTAssertEqual(h.shelfMenu?.mode, .send)
        XCTAssertEqual(h.shelfMenu?.sendOptions.map(\.route), [.chat(bundleID: "test.chat.a"), .chat(bundleID: "test.chat.b"), .share])
        var sent: [(SendRoute, [String])] = []
        h.onShelfSend = { route, refs in sent.append((route, refs.map(\.id))) }
        XCTAssertTrue(h.handle(key(36)))
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent[0].0, .chat(bundleID: "test.chat.a"))
        XCTAssertEqual(sent[0].1, ["c1"])
        XCTAssertNil(h.shelfMenu)
        XCTAssertNil(h.expandedResult)
    }

    func testArrowRightOpensActionsAndPerforms() {
        let h = home(shelfRefs())
        h.query = "会议"
        let i = h.results.firstIndex { $0.command == .shelfFile(id: "t1") }!
        h.highlighted = i
        h.caretAtEnd = { true }
        XCTAssertTrue(h.handle(key(124)))
        XCTAssertEqual(h.shelfMenu?.mode, .actions)
        XCTAssertEqual(h.shelfMenu?.actions, [.open, .send, .drag, .reveal, .copyPath, .preview, .moveToFavorite, .moveBack])
        var done: [(ShelfAction, [String])] = []
        h.onShelfAction = { a, refs in done.append((a, refs.map(\.id))) }
        for _ in 0..<6 { _ = h.handle(key(125)) }                 // → 挪到常用
        XCTAssertTrue(h.handle(key(36)))
        XCTAssertEqual(done.count, 1)
        XCTAssertEqual(done[0].0, .moveToFavorite)
        XCTAssertEqual(done[0].1, ["t1"])
        XCTAssertNil(h.shelfMenu)
    }

    func testEscBacksOutLayerByLayerAndTypingResets() {
        let h = home(shelfRefs())
        h.query = "名片"
        h.highlighted = h.results.firstIndex { $0.command == .shelfFile(id: "c1") }!
        _ = h.handle(key(36))
        XCTAssertEqual(h.shelfMenu?.mode, .send)
        XCTAssertTrue(h.handle(key(53)))
        XCTAssertEqual(h.shelfMenu?.mode, .actions, "Esc：发送退回动作")
        XCTAssertTrue(h.handle(key(53)))
        XCTAssertNil(h.shelfMenu)
        XCTAssertEqual(h.query, "名片", "收起展开不清空输入")
        h.highlighted = h.results.firstIndex { $0.command == .shelfFile(id: "c1") }!
        _ = h.handle(key(36))
        h.query = "名片 "
        XCTAssertNil(h.shelfMenu, "改字就收起")
        XCTAssertNil(h.expandedResult)
    }

    func testRenameFromPanelIsHandedToTheApp() {
        let h = home(shelfRefs())
        h.query = "名片"
        h.highlighted = h.results.firstIndex { $0.command == .shelfFile(id: "c1") }!
        h.caretAtEnd = { true }
        _ = h.handle(key(124))
        XCTAssertEqual(h.shelfMenu?.actions.last, .rename)
        var got: ShelfAction?
        h.onShelfAction = { a, _ in got = a }
        for _ in 0..<6 { _ = h.handle(key(125)) }
        _ = h.handle(key(36))
        XCTAssertEqual(got, .rename)
    }

    func testPanelFooterHintsForFileRow() {
        let h = home(shelfRefs())
        h.query = "名片"
        h.highlighted = h.results.firstIndex { $0.command == .shelfFile(id: "c1") }!
        XCTAssertTrue(h.isShelfRow(h.highlighted))
        XCTAssertFalse(h.isShelfRow(-1))
        XCTAssertEqual(h.shelfRef(of: h.results[h.highlighted])?.id, "c1")
    }

    // MARK: 访达：放进文件架

    private func finderEntry(plugins: Set<ToolPlugin> = []) -> EntryModel {
        var inputs = EntryInputs(pinned: [])
        inputs.filePaths = ["/tmp/c33-a/示例.docx", "/tmp/c33-a/示例2.docx"]
        inputs.fileTools = plugins
        return EntryModel(inputs, now: t0)
    }

    func testFinderFilesGainPutIntoShelfRow() {
        let m = finderEntry()
        let section = m.sections.first { $0.rows.contains { $0.command == .shelfPut } }
        XCTAssertNotNil(section, "访达里选中文件：多一行「放进文件架…」")
        XCTAssertEqual(section?.rows.last?.command, .shelfPut)
        XCTAssertEqual(section?.rows.last?.title, "放进文件架…")
        // 没加载任何小工具时，「这类文件可以用的小工具」提示仍在最前
        let withHint = finderEntry()
        _ = withHint
        let withTools = finderEntry(plugins: [.rename])
        let rows = withTools.sections.flatMap(\.rows)
        XCTAssertEqual(rows.last?.command, .shelfPut, "小工具在前，放进文件架在后")
        XCTAssertTrue(rows.contains { if case .fileTool = $0.command { true } else { false } })
    }

    func testPutIntoShelfSecondLevelChoosesTempOrFavorite() {
        let m = finderEntry()
        var chosen: [EntryRow.Command] = []
        m.onChoose = { row, _ in chosen.append(row.command) }
        let line = m.lines.first { $0.actions.contains { $0.command == .shelfPut } }!
        // 展开 → 光标落在「放进文件架…」上，回车 → 二级选项
        m.homeExpand()
        let k = line.actions.firstIndex { $0.command == .shelfPut }!
        m.cursor = .action(line: line.id, index: k)
        m.homeChoose(m.cursor)
        XCTAssertNotNil(m.shelfPick)
        let acts = m.actions(of: line)
        XCTAssertEqual(acts.map(\.command), [.shelfPutTo(.temp), .shelfPutTo(.favorite)])
        XCTAssertEqual(acts.map(\.title), ["临时", "常用"])
        XCTAssertEqual(m.cursor, .action(line: line.id, index: 0))
        XCTAssertTrue(m.cursorOnShelfTemp)
        // ← 退回到动作列表，光标回到「放进文件架…」
        XCTAssertTrue(m.homeCollapse())
        XCTAssertNil(m.shelfPick)
        XCTAssertEqual(m.cursor, .action(line: line.id, index: k))
        // 再进，选「常用」
        m.homeChoose(m.cursor)
        m.cursor = .action(line: line.id, index: 1)
        XCTAssertFalse(m.cursorOnShelfTemp)
        m.homeChoose(m.cursor)
        XCTAssertEqual(chosen, [.shelfPutTo(.favorite)])
    }

    func testOptionReturnOnTempMeansCopy() {
        let home = PanelHomeModel(entry: finderEntry(), chips: [], sources: PanelSearchSources(now: t0))
        home.scheduler = { _, _ in }
        let m = home.entry
        var copyFlags: [Bool] = []
        m.onChoose = { row, _ in if row.command == .shelfPutTo(.temp) { copyFlags.append(m.shelfCopyHeld) } }
        let line = m.lines.first { $0.actions.contains { $0.command == .shelfPut } }!
        m.homeExpand()
        m.cursor = .action(line: line.id, index: line.actions.firstIndex { $0.command == .shelfPut }!)
        m.homeChoose(m.cursor)
        XCTAssertTrue(home.handle(key(36, option: true)), "⌥↩ 在「临时」上有效")
        XCTAssertEqual(copyFlags.first, true, "按住 ⌥ = 复制进来")
        XCTAssertFalse(m.shelfCopyHeld, "用完复位")
    }

    // MARK: 文件架视图

    private func viewModel(_ refs: [ShelfFileRef]? = nil, renaming: String? = nil) -> ShelfViewModel {
        ShelfViewModel(refs: refs ?? [ref("f1", .favorite, name: "名片.png"), ref("f2", .favorite, name: "公司介绍.pdf"), ref("f3", .favorite, name: "报价.xlsx"),
                                       ref("t1", .temp, name: "A.txt"), ref("t2", .temp, name: "B.txt", old: true), ref("t3", .temp, name: "C.txt"), ref("t4", .temp, name: "D.txt")],
                       chats: [chatA, chatB], renamingID: renaming)
    }

    func testViewShowsFavoritesThenTempWithOldCount() {
        let v = viewModel()
        XCTAssertEqual(v.rows(in: .favorite).count, 3)
        XCTAssertEqual(v.rows(in: .temp).count, 4)
        XCTAssertEqual(v.oldCount, 1)
        XCTAssertEqual(v.rows.map(\.ref.id), ["f1", "f2", "f3", "t1", "t2", "t3", "t4"], "常用在上、临时在下")
    }

    func testViewEnterOpensSendAndRoutesTheChoice() {
        let v = viewModel()
        var sent: [(SendRoute, [String])] = []
        v.onSend = { r, refs in sent.append((r, refs.map(\.id))) }
        v.highlighted = 1
        XCTAssertTrue(v.handle(key(36)))
        XCTAssertEqual(v.menu?.menu.mode, .send)
        XCTAssertEqual(v.menu?.rowID, 1)
        XCTAssertTrue(v.handle(key(125)))
        XCTAssertTrue(v.handle(key(125)))
        XCTAssertTrue(v.handle(key(36)))
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent[0].0, .share)
        XCTAssertEqual(sent[0].1, ["f2"])
        XCTAssertNil(v.menu)
    }

    func testViewMultiSelectSendsAndDragsAllTogether() {
        let v = viewModel()
        v.click(index: 3, command: true, shift: false)
        v.click(index: 5, command: true, shift: false)
        XCTAssertEqual(v.selected, [3, 5])
        XCTAssertEqual(v.targets.map(\.id), ["t1", "t3"])
        XCTAssertEqual(v.dragRefs(forRow: 3).map(\.id), ["t1", "t3"], "拖选中的一行，带走全部选中的")
        XCTAssertEqual(v.dragRefs(forRow: 0).map(\.id), ["f1"], "拖没选中的行，只带它自己")
        XCTAssertEqual(v.dragItems(forRow: 5), [.file(URL(fileURLWithPath: "/tmp/c33-t1/A.txt")), .file(URL(fileURLWithPath: "/tmp/c33-t3/C.txt"))])
        var sent: [[String]] = []
        v.onSend = { _, refs in sent.append(refs.map(\.id)) }
        XCTAssertTrue(v.handle(key(36)))
        XCTAssertEqual(v.menu?.menu.ids, ["t1", "t3"])
        XCTAssertEqual(v.menu?.menu.sendOptions.map(\.route).last, .share)
        _ = v.handle(key(125)); _ = v.handle(key(125))
        XCTAssertTrue(v.handle(key(36)))
        XCTAssertEqual(sent, [["t1", "t3"]])
    }

    func testViewShiftArrowExtendsAndEscLayers() {
        let v = viewModel()
        v.highlighted = 3
        XCTAssertTrue(v.handle(key(125, shift: true)))
        XCTAssertTrue(v.handle(key(125, shift: true)))
        XCTAssertEqual(v.selected, [3, 4, 5])
        XCTAssertTrue(v.handle(key(53)), "Esc 先退出多选")
        XCTAssertTrue(v.selected.isEmpty)
        XCTAssertFalse(v.handle(key(53)), "什么都没有了才交给控制器关窗")
    }

    func testViewActionsMoveBackAndMoveToFavoriteAreForwarded() {
        let v = viewModel()
        var got: [(ShelfAction, [String])] = []
        v.onAction = { a, refs in got.append((a, refs.map(\.id))) }
        v.highlighted = 3
        XCTAssertTrue(v.handle(key(124)))
        XCTAssertEqual(v.menu?.menu.mode, .actions)
        for _ in 0..<6 { _ = v.handle(key(125)) }
        XCTAssertTrue(v.handle(key(36)))
        XCTAssertEqual(got.count, 1)
        XCTAssertEqual(got[0].0, .moveBack)
        XCTAssertEqual(got[0].1, ["t1"])
    }

    func testViewRenameFlow() {
        let v = viewModel()
        var renamed: [(String, String)] = []
        v.onRename = { renamed.append(($0, $1)) }
        v.highlighted = 1
        _ = v.handle(key(124))
        for _ in 0..<5 { _ = v.handle(key(125)) }
        XCTAssertTrue(v.handle(key(36)))
        XCTAssertEqual(v.renaming, ShelfViewModel.Renaming(id: "f2", text: "公司介绍.pdf"))
        v.renaming?.text = "公司介绍（中）"
        XCTAssertFalse(v.handle(key(0)), "改名时其余按键交给输入框")
        XCTAssertTrue(v.handle(key(36)))
        XCTAssertEqual(renamed.count, 1)
        XCTAssertEqual(renamed[0].0, "f2")
        XCTAssertEqual(renamed[0].1, "公司介绍（中）")
        XCTAssertNil(v.renaming)
        // Esc 取消
        let w = viewModel(renaming: "f1")
        XCTAssertEqual(w.renaming?.id, "f1")
        XCTAssertEqual(w.highlighted, 0)
        XCTAssertTrue(w.handle(key(53)))
        XCTAssertNil(w.renaming)
    }

    func testViewUndoToastAndCommandZ() {
        let v = viewModel()
        var undone = 0
        v.onUndo = { undone += 1 }
        XCTAssertFalse(v.handle(HomeKey(keyCode: 6, command: true)), "没有可撤销的提示时不处理 ⌘Z")
        v.showToast("已放进临时", canUndo: true)
        XCTAssertTrue(v.handle(HomeKey(keyCode: 6, command: true)))
        XCTAssertEqual(undone, 1)
        v.showToast("已复制路径", canUndo: false)
        XCTAssertFalse(v.handle(HomeKey(keyCode: 6, command: true)))
        v.clearToast()
        XCTAssertNil(v.toast)
    }

    func testViewReloadKeepsHighlightedFileAndClearsSelection() {
        let v = viewModel()
        v.click(index: 2, command: true, shift: false)
        v.highlighted = 4
        v.reload([ref("t2", .temp, name: "B.txt"), ref("f1", .favorite, name: "名片.png")])
        XCTAssertEqual(v.rows[v.highlighted].ref.id, "t2")
        XCTAssertTrue(v.selected.isEmpty)
        XCTAssertNil(v.menu)
        v.reload([])
        XCTAssertEqual(v.highlighted, 0)
        XCTAssertFalse(v.handle(key(36)), "空的时候回车什么也不做")
    }

    // MARK: 遥测

    func testShelfTelemetryEventsAndWhitelist() {
        let add = TelemetryEvent.shelfAdd(area: .temp, via: .dragMenubar)
        XCTAssertEqual(add.name, "shelf_add")
        XCTAssertEqual(add.properties as? [String: String], ["area": "temp", "via": "drag_menubar"])
        XCTAssertEqual(TelemetryEvent.shelfAdd(area: .favorite, via: .finder).properties as? [String: String], ["area": "favorite", "via": "finder"])
        XCTAssertEqual(TelemetryEvent.shelfAdd(area: .favorite, via: .dragPanel).properties["via"] as? String, "drag_panel")
        XCTAssertEqual(TelemetryEvent.shelfAdd(area: .favorite, via: .panel).properties["via"] as? String, "panel")
        let out = TelemetryEvent.shelfOut(area: .mixed, method: .sendChat)
        XCTAssertEqual(out.name, "shelf_out")
        XCTAssertEqual(out.properties as? [String: String], ["area": "mixed", "method": "send_chat"])
        XCTAssertEqual(Set(TelemetryEvent.ShelfOutMethod.allCases.map(\.rawValue)), ["send_chat", "share", "drag", "reveal", "copy_path", "move_back"])
        XCTAssertEqual(Set(TelemetryEvent.ShelfVia.allCases.map(\.rawValue)), ["drag_panel", "drag_menubar", "finder", "panel"])
        let clean = TelemetryEvent.shelfClean
        XCTAssertEqual(clean.name, "shelf_clean")
        XCTAssertTrue(clean.properties.isEmpty, "shelf_clean 不带任何值")
        XCTAssertEqual(TelemetryEvent.allowedKeys["shelf_add"], ["area", "via"])
        XCTAssertEqual(TelemetryEvent.allowedKeys["shelf_out"], ["area", "method"])
        XCTAssertEqual(TelemetryEvent.allowedKeys["shelf_clean"], [])
        // 值里没有文件名、路径、大小
        for e in [add, out] { for v in e.properties.values { XCTAssertFalse(String(describing: v).contains("/")); XCTAssertNil(Int(String(describing: v))) } }
    }

    func testShelfAreaTelemetryOfMixedSelections() {
        XCTAssertEqual(TelemetryEvent.ShelfAreaValue.of([ref("a", .temp), ref("b", .temp)]), .temp)
        XCTAssertEqual(TelemetryEvent.ShelfAreaValue.of([ref("a", .favorite)]), .favorite)
        XCTAssertEqual(TelemetryEvent.ShelfAreaValue.of([ref("a", .temp), ref("b", .favorite)]), .mixed)
    }

    func testFeatureUseMapsShelfEventsToUsageKeys() {
        XCTAssertEqual(FeatureUse.key(for: .shelfAdd(area: .temp, via: .finder)), .shelfTemp)
        XCTAssertEqual(FeatureUse.key(for: .shelfAdd(area: .favorite, via: .dragPanel)), .shelfFavorite)
        XCTAssertEqual(FeatureUse.key(for: .shelfOut(area: .favorite, method: .share)), .shelfFavorite)
        XCTAssertEqual(FeatureUse.key(for: .shelfOut(area: .temp, method: .drag)), .shelfTemp)
        XCTAssertNil(FeatureUse.key(for: .shelfClean))
    }

    // MARK: 新功能清单、快捷键注册表、设置搜索

    func testFeatureManifestHasTheTwoShelfEntries() throws {
        let temp = try XCTUnwrap(FeatureManifest.all.first { $0.id == "shelf-temp" })
        let fav = try XCTUnwrap(FeatureManifest.all.first { $0.id == "shelf-favorite" })
        XCTAssertEqual(temp.version, "0.33.0")
        XCTAssertEqual(fav.version, "0.33.0")
        XCTAssertEqual(temp.text, "不知道放哪的文件先扔进文件架")
        XCTAssertEqual(fav.text, "名片、公司介绍放进常用，打名字就能发")
        XCTAssertEqual(temp.tryAction, .shelf, "试试 = 打开文件架视图")
        XCTAssertEqual(fav.tryAction, .panel("文件架"), "试试 = 打开面板并打好「文件架」")
        XCTAssertEqual(temp.tryAction.buttonLabel, "试试")
        XCTAssertTrue(FeatureManifest.markedIDs.contains(SettingsFocus.shelfGroup), "设置里文件架那一组挂「新」标记")
    }

    func testShelfIsARegistryCommandThatCanBePinned() throws {
        let ctx = ShortcutContext(plugins: [], pinned: [], panelEnabled: true, screenshotEnabled: false)
        let cmd = try XCTUnwrap(ShortcutRegistry.commands(ctx).first { $0.id == ShortcutID.shelf })
        XCTAssertEqual(cmd.action, .openShelf)
        XCTAssertEqual(cmd.page, .shelf)
        XCTAssertNil(cmd.defaultSpec, "不占用任何默认组合键")
        XCTAssertTrue(PinnedFeature.isPinnable(cmd))
        XCTAssertEqual(PinnedFeature.name(cmd), "文件架")
        XCTAssertEqual(PinnedFeature.symbol(for: ShortcutID.shelf), cmd.symbol)
        XCTAssertEqual(ShortcutID.telemetryName(ShortcutID.shelf), "shelf")
        XCTAssertNotNil(PinnedFeature.command(id: ShortcutID.shelf, ctx: ctx))
    }

    func testSettingsSearchFindsTheShelfGroup() {
        let hits = ZapthenSettingsIndex.items.filter { $0.focus == SettingsFocus.shelfGroup }
        XCTAssertFalse(hits.isEmpty)
        XCTAssertTrue(hits.allSatisfy { $0.page == .shelf }, "0.54.0：文件架有自己的一页")
        for q in ["文件架", "清掉旧的", "临时文件", "shelf"] {
            XCTAssertTrue(PanelSearch.run(query: q, sources: PanelSearchSources(now: t0)).contains { $0.command == .zapthenSettings(page: "shelf", focus: SettingsFocus.shelfGroup) },
                          "搜 \(q) 应能找到文件架设置")
        }
        let shortcut = ZapthenSettingsIndex.items.first { $0.focus == ShortcutID.focus(ShortcutID.shelf) }
        XCTAssertEqual(shortcut?.page, .shelf)
    }

    // MARK: 发送路径没有按键事件

    func testShelfSendSourcesContainNoKeyEvents() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()      // …/Kit
        let files = [root.appendingPathComponent("Sources/NextStepKit/Shelf/ShelfModels.swift"),
                     root.appendingPathComponent("Sources/NextStepKit/Shelf/FileShelf.swift"),
                     root.deletingLastPathComponent().appendingPathComponent("App/ShelfSupport.swift")]
        let forbidden = ["CGEvent", "keyboardEvent", "NSEvent.keyEvent", "postEvent", "kVK_Return", "kVK_ANSI_KeypadEnter", "keyCode: 36", "keyCode: 76", "performKeyEquivalent", "sendEvent"]
        for f in files {
            let text = try String(contentsOf: f, encoding: .utf8)
            let code = text.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
            for token in forbidden { XCTAssertFalse(code.contains(token), "\(f.lastPathComponent) 里不该出现 \(token)") }
        }
        // 聊天 App 的发送仍是 0.32 的三步执行器
        let support = try String(contentsOf: root.deletingLastPathComponent().appendingPathComponent("App/ShelfSupport.swift"), encoding: .utf8)
        XCTAssertTrue(support.contains("ChatSender.send(to: bundleID, env: env)"))
        XCTAssertFalse(support.contains("NSPasteboard.general"), "文件架代码不直接碰通用剪贴板")
    }

    func testFilesSendWritesFilesThenActivatesThenMenuOnly() async {
        // 与 0.32 同一个执行器：写剪贴板 → 带前台 → 按粘贴菜单；三步，没有别的
        final class Env: ChatSendEnvironment {
            var steps: [String] = []
            func writeClipboard() -> Bool { steps.append("write"); return true }
            func activate(bundleID: String) async -> Bool { steps.append("activate"); return true }
            func pasteViaMenu(bundleID: String) async -> PasteMenuResult { steps.append("menu"); return .done }
        }
        let env = Env()
        let outcome = await ChatSender.send(to: "test.chat.a", env: env)
        XCTAssertEqual(outcome, .pasted)
        XCTAssertEqual(env.steps, ["write", "activate", "menu"])
    }

    // MARK: 剪贴板写文件（私有命名剪贴板）

    func testPasteboardAdapterWritesMultipleFileURLsWithOwnMarker() throws {
        let pb = NSPasteboard(name: NSPasteboard.Name("c33.\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        let a = try make("一.txt"), b = try make("二.txt")
        let adapter = NSPasteboardAdapter(pb)
        adapter.writeFiles([a, b], own: true)
        let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        XCTAssertEqual(urls?.map(\.lastPathComponent), ["一.txt", "二.txt"], "多个文件一起放进剪贴板")
        XCTAssertTrue(adapter.typeNames().contains(ClipMarkers.own), "带自有标记，不进剪贴板历史")
        adapter.writeFiles([], own: true)
        XCTAssertEqual((pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL])?.count, 2, "空列表什么也不改")
    }

    // MARK: 文字与行

    func testRefDetailAndSearchDetail() {
        let local = ShelfFileRef(id: "x", area: .favorite, displayName: "大文件", fileName: "大.bin", path: "/tmp/x", sizeText: "150 MB", localOnly: true)
        XCTAssertEqual(local.detail, "150 MB · 只存本机")
        XCTAssertEqual(ref("t", .temp).searchDetail, "临时 · 刚刚")
        XCTAssertEqual(ref("f", .favorite).searchDetail, "常用 · 1 KB")
    }

    func testDropHintAndCopyModifier() {
        XCTAssertTrue(ShelfDrop.copies(optionHeld: true))
        XCTAssertFalse(ShelfDrop.copies(optionHeld: false))
    }
}
