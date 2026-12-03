import XCTest
import ItemsCore
@testable import NextStepKit

// 0.51.0 卡 53「固定的格子过一会儿就不见了」单测。
// 真实根因（10-31 作者 本机同步目录）：iCloud 里还有一台旧 MacBook Air 在跑 0.27.0，它不认识「Zapthen 功能」这种格子（0.30.0 才有），
// 收到后存不进去，却照样把这条记成「已同步」；下一轮发现本机没有，就当成用户删了，写一条删除发回来，新 Mac 照单全收——5～9 秒后格子消失。
// 全部在临时目录和一次性 UserDefaults 套件里跑，不碰真实云盘、真实偏好。

final class Card53SyncTests: XCTestCase {
    private var base: URL!
    private var cloud: URL!
    private var a: SyncSandbox!
    private let idA = "aaaaaaaa-0000-0000-0000-00000000000a"
    private let legacyID = "f0f0f0f0-0000-0000-0000-0000000000f0"
    private let futureID = "c0c0c0c0-0000-0000-0000-0000000000c0"

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("c53-\(UUID().uuidString)")
        cloud = base.appendingPathComponent("cloud")
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
        a = try SyncSandbox(name: "新Mac", deviceID: idA, base: base)
    }

    override func tearDownWithError() throws {
        a.cleanup(); a = nil
        try? FileManager.default.removeItem(at: base)
    }

    @discardableResult private func sync(_ m: SyncSandbox) -> SyncReport { m.engine(location: cloud).syncOnce() }
    private func devDir(_ id: String) -> URL { cloud.appendingPathComponent("Zapthen/.zapthen/devices/\(id)", isDirectory: true) }
    private func ownLog(_ m: SyncSandbox) -> [SyncOp] {
        let dir = devDir(m.deviceID)
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".jsonl") }.sorted()
            .compactMap { try? String(contentsOf: dir.appendingPathComponent($0), encoding: .utf8) }.joined()
            .split(separator: "\n").compactMap { try? JSONDecoder().decode(SyncOp.self, from: Data($0.utf8)) }
    }

    /// 手写一台别的 Mac 的目录：名片 + 日志行（模拟旧版本 / 新版本的 Zapthen，不跑它的代码）
    private func writeDevice(_ id: String, app: String, ops: [SyncOp]) throws {
        let dir = devDir(id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let card = SyncDeviceCard(id: id, name: "旧Mac", app: app, format: 1, notes: 0, snippets: 0, excerpts: 0)
        try JSONEncoder().encode(card).write(to: dir.appendingPathComponent("device.json"))
        let url = dir.appendingPathComponent("ops-2026-10.jsonl")
        var data = (try? Data(contentsOf: url)) ?? Data()
        for op in ops { data.append(op.line()!) }
        try data.write(to: url)
    }

    private func entries(_ m: SyncSandbox) -> [PinnedEntry] { PinnedEntryStore(defaults: m.defaults).loadAll() }
    private func entryVersion(_ m: SyncSandbox, _ id: String) -> SyncVersion? {
        ownLog(m).last { $0.t == "entry" && $0.id == id }?.version
    }

    private let files = PinnedEntry(id: "FILES-1", kind: .feature, name: "搜文件", value: "search.files")
    private let feishu = PinnedEntry(id: "APP-1", kind: .app, name: "飞书", value: "com.electron.lark")

    // MARK: 一、本机新增后同步合并：旧设备「存不进去 → 当成删了」的回声删除不再生效

    func testLegacyEchoDeleteOfFeatureTileIsIgnored() throws {
        PinnedEntryStore(defaults: a.defaults).saveAll([feishu, files])
        sync(a)
        let v = try XCTUnwrap(entryVersion(a, files.id), "本机新固定的格子发出去了")
        // 0.27.0 的 Air 在 8 秒后写回一条删除，base 正是本机刚发的版本（10-31 实际日志里的形状）
        a.advance(8)
        try writeDevice(legacyID, app: "0.27.0", ops: [SyncOp(t: .entry, id: files.id, op: .delete, version: SyncVersion(u: v.u + 8, d: legacyID), base: v.text, data: nil)])
        sync(a)
        XCTAssertTrue(entries(a).contains { $0.id == files.id }, "0.27.0 根本没法显示「Zapthen 功能」格，它发来的删除只能是回声，不能删本机的格子")
        a.advance(10); sync(a); sync(a)
        XCTAssertTrue(entries(a).contains { $0.id == files.id }, "再同步几轮也还在")
        XCTAssertFalse(ownLog(a).contains { $0.id == files.id && $0.op == .delete }, "本机也没有把它记成删除发出去")
    }

    func testLegacyDeviceCanStillDeleteWhatItCanShow() throws {
        PinnedEntryStore(defaults: a.defaults).saveAll([feishu, files])
        sync(a)
        let v = try XCTUnwrap(entryVersion(a, feishu.id))
        a.advance(30)
        try writeDevice(legacyID, app: "0.27.0", ops: [SyncOp(t: .entry, id: feishu.id, op: .delete, version: SyncVersion(u: v.u + 30, d: legacyID), base: v.text, data: nil)])
        sync(a)
        XCTAssertFalse(entries(a).contains { $0.id == feishu.id }, "旧版本也认识 App 格：在那台上真删了，这里照删")
        XCTAssertTrue(entries(a).contains { $0.id == files.id })
    }

    func testNewerDeviceDeleteOfFeatureTileStillApplies() throws {
        PinnedEntryStore(defaults: a.defaults).saveAll([files])
        sync(a)
        let v = try XCTUnwrap(entryVersion(a, files.id))
        a.advance(30)
        try writeDevice(legacyID, app: "0.50.0", ops: [SyncOp(t: .entry, id: files.id, op: .delete, version: SyncVersion(u: v.u + 30, d: legacyID), base: v.text, data: nil)])
        sync(a)
        XCTAssertTrue(entries(a).isEmpty, "认识这种格子的 Mac 上真删了：照删（有墓碑才删）")
    }

    // MARK: 二、本机存不进去的记录，不能被记成「已同步」再当成删除发出去（本机自己不再制造回声）

    func testUnstorableUpsertIsNotEchoedAsDelete() throws {
        // 更新版本的 Mac 发来一种这台不认识的格子，外加一个只存本机的「小浏览器」格
        let t = a.clock.timeIntervalSince1970
        try writeDevice(futureID, app: "9.0.0", ops: [
            SyncOp(t: .entry, id: "FUTURE-1", op: .upsert, version: SyncVersion(u: t - 5, d: futureID), base: nil,
                   data: .object(["kind": .string("widget"), "name": .string("天气"), "value": .string("weather")])),
            SyncOp(t: .entry, id: "MINI-1", op: .upsert, version: SyncVersion(u: t - 4, d: futureID), base: nil,
                   data: .object(["kind": .string("feature"), "name": .string("小浏览器"), "value": .string("web.mini")])),
        ])
        sync(a); a.advance(10); sync(a)
        let deletes = ownLog(a).filter { $0.op == .delete }.map(\.id)
        XCTAssertFalse(deletes.contains("FUTURE-1"), "认不出的格子：不存，也不发删除")
        XCTAssertFalse(deletes.contains("MINI-1"), "只存本机的格子：存了但不同步，也不发删除")
    }

    // MARK: 四、关掉同步再打开 / 重新选文件夹：本机现有格子不被云盘里的旧日志再覆盖一次

    func testReenableAndRepickFolderKeepLocalTiles() throws {
        let claude = PinnedEntry(id: "APP-C", kind: .app, name: "Claude", value: "com.anthropic.claudefordesktop")
        let store = PinnedEntryStore(defaults: a.defaults)
        store.saveAll([claude, feishu, files])
        sync(a)
        let vf = try XCTUnwrap(entryVersion(a, files.id)), va = try XCTUnwrap(entryVersion(a, feishu.id))
        // 云盘里旧 Mac 留下的：对「搜文件」格的回声删除，和一条比本机早的旧快照
        try writeDevice(legacyID, app: "0.27.0", ops: [
            SyncOp(t: .entry, id: files.id, op: .delete, version: SyncVersion(u: vf.u + 8, d: legacyID), base: vf.text, data: nil),
            SyncOp(t: .entry, id: claude.id, op: .upsert, version: SyncVersion(u: va.u - 86_400, d: legacyID), base: nil,
                   data: .object(["kind": .string("app"), "name": .string("旧名字"), "value": .string(claude.value)])),
        ])
        sync(a)
        // 关同步期间：本机移走飞书、加一格
        a.advance(3600)
        let edge = PinnedEntry(id: "APP-E", kind: .app, name: "Edge", value: "com.microsoft.edgemac")
        store.saveAll(store.loadAll().filter { $0.id != feishu.id } + [edge])
        let before = store.loadAll()
        // 重新打开（状态和读到的位置都保留）
        sync(a); a.advance(10); sync(a)
        XCTAssertEqual(store.loadAll(), before, "打开同步后本机现有的格子原样不动")
        // 换个文件夹再选回来 = 清掉同步状态从头读整份日志（最坏情况）
        a.store.resetSyncState()
        sync(a); a.advance(10); sync(a)
        XCTAssertEqual(store.loadAll(), before, "从头重放云盘里的旧日志也不覆盖本机")
        XCTAssertTrue(ownLog(a).contains { $0.id == feishu.id && $0.op == .delete }, "关同步期间用户亲手移走的，照常作为删除发出去")
    }

    // MARK: 三、旧设备的过期快照不覆盖本机较新的状态

    func testStaleLegacySnapshotDoesNotOverrideNewerLocal() throws {
        var renamed = feishu; renamed.name = "飞书（工作）"
        PinnedEntryStore(defaults: a.defaults).saveAll([renamed, files])
        sync(a)
        let v = try XCTUnwrap(entryVersion(a, renamed.id))
        // 旧 Mac 的快照里是早一天的旧名字，还有一条早于本机固定时间的「搜文件」删除
        try writeDevice(legacyID, app: "0.27.0", ops: [
            SyncOp(t: .entry, id: feishu.id, op: .upsert, version: SyncVersion(u: v.u - 86_400, d: legacyID), base: nil,
                   data: .object(["kind": .string("app"), "name": .string("飞书"), "value": .string(feishu.value)])),
            SyncOp(t: .entry, id: files.id, op: .delete, version: SyncVersion(u: v.u - 86_400, d: legacyID), base: nil, data: nil),
        ])
        sync(a)
        XCTAssertEqual(entries(a).first { $0.id == feishu.id }?.name, "飞书（工作）", "按每条的版本合并：旧快照不覆盖")
        XCTAssertTrue(entries(a).contains { $0.id == files.id }, "比本机旧的删除不生效")
    }
}

// MARK: - 种子格、面板、设置页交错

@MainActor
final class Card53PinnedWriteTests: XCTestCase {
    private func suite() -> UserDefaults { UserDefaults(suiteName: "c53.\(UUID().uuidString)")! }
    private let files = { PinnedEntry(kind: .feature, name: "搜文件", value: SearchModule.scopeCommandID) }
    private func app(_ n: Int) -> PinnedEntry { PinnedEntry(id: "APP-\(n)", kind: .app, name: "App\(n)", value: "com.example.app\(n)") }

    func testSeedComesBackOnceWhenLostWithoutUserRemoval() {
        let d = suite(), store = PinnedEntryStore(defaults: d)
        XCTAssertTrue(SearchModule.seedFilesTile(pinned: store, defaults: d), "第一次启动放一格")
        _ = PinService(store: store).pin(app(1))                                           // 面板里固定一个 App
        // 因 bug（例如旧 Mac 的回声删除）丢了，用户没有动过它
        store.saveAll(store.loadAll().filter { $0.value != SearchModule.scopeCommandID })
        XCTAssertTrue(SearchModule.seedFilesTile(pinned: store, defaults: d), "下次启动补回一次")
        XCTAssertEqual(store.loadAll().filter { $0.value == SearchModule.scopeCommandID }.count, 1)
        XCTAssertTrue(store.loadAll().contains { $0.id == "APP-1" }, "面板里固定的格子不受影响")
        store.saveAll(store.loadAll().filter { $0.value != SearchModule.scopeCommandID })
        XCTAssertFalse(SearchModule.seedFilesTile(pinned: store, defaults: d), "只补一次，不反复冒出来")
    }

    func testSeedStaysGoneAfterUserRemovedIt() {
        let d = suite(), store = PinnedEntryStore(defaults: d)
        SearchModule.seedFilesTile(pinned: store, defaults: d)
        let tile = store.loadAll().first { $0.value == SearchModule.scopeCommandID }!
        PinService(store: store).unpin(id: tile.id)                                      // 用户在面板里移走
        XCTAssertFalse(SearchModule.seedFilesTile(pinned: store, defaults: d), "用户主动移走的种子格不放回")
        XCTAssertFalse(store.loadAll().contains { $0.value == SearchModule.scopeCommandID })
    }

    func testSettingsRemovedSeedStaysGone() {
        let d = suite(), store = PinnedEntryStore(defaults: d)
        SearchModule.seedFilesTile(pinned: store, defaults: d)
        let model = ActionsSettingsModel(store: ActionConfigStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("c53-\(UUID().uuidString).json")), defaults: d)
        model.removePinned(store.loadAll().first { $0.value == SearchModule.scopeCommandID }!.id)
        XCTAssertFalse(SearchModule.seedFilesTile(pinned: store, defaults: d), "在设置里移走的也算用户移走")
    }

    func testUndoOfUnpinClearsRemovalMark() {
        let d = suite(), store = PinnedEntryStore(defaults: d)
        SearchModule.seedFilesTile(pinned: store, defaults: d)
        let service = PinService(store: store)
        let tile = store.loadAll().first { $0.value == SearchModule.scopeCommandID }!
        let out = service.unpin(id: tile.id)!
        service.undo(out)                                                                 // 立刻撤销
        store.saveAll(store.loadAll().filter { $0.value != SearchModule.scopeCommandID }) // 之后因 bug 丢了
        XCTAssertTrue(SearchModule.seedFilesTile(pinned: store, defaults: d), "撤销过的移除不算用户移走")
    }

    private func settings(_ d: UserDefaults) -> ActionsSettingsModel {
        ActionsSettingsModel(store: ActionConfigStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("c53-\(UUID().uuidString).json")), defaults: d)
    }

    func testSettingsEditsDoNotDropTilesPinnedElsewhereMeanwhile() {
        let d = suite(), store = PinnedEntryStore(defaults: d)
        store.saveAll([app(1), app(2), app(3)])
        let model = settings(d)                                                           // 设置窗口开着，手里是三格
        _ = PinService(store: store).pin(app(4))                                          // 这时在面板里固定第四格（通知要到下一轮主线程才送达）
        model.movePinned(from: IndexSet(integer: 0), to: 3)
        XCTAssertTrue(store.loadAll().contains { $0.id == "APP-4" }, "设置页拖动排序不丢面板刚固定的格子")
        _ = PinService(store: store).pin(app(5))
        model.removePinned("APP-2")
        XCTAssertEqual(Set(store.loadAll().map(\.id)), ["APP-1", "APP-3", "APP-4", "APP-5"], "设置页移除只移那一格")
        _ = PinService(store: store).pin(app(6))
        var e = app(3); e.name = "改名"
        XCTAssertTrue(model.updatePinned(e))
        XCTAssertEqual(store.loadAll().first { $0.id == "APP-3" }?.name, "改名")
        XCTAssertTrue(store.loadAll().contains { $0.id == "APP-6" }, "设置页改名不丢面板刚固定的格子")
    }

    func testSettingsEditsKeepTilesBeyondLimit() {
        let d = suite(), store = PinnedEntryStore(defaults: d)
        store.saveAll((1...17).map(app))                                                  // 两台 Mac 合起来超过 16 格（多出来的不显示但不丢）
        let model = settings(d)
        model.removePinned("APP-1")
        XCTAssertTrue(store.loadAll().contains { $0.id == "APP-17" }, "设置页改动不截断第 17 格")
        model.movePinned(from: IndexSet(integer: 0), to: 2)
        XCTAssertEqual(store.loadAll().count, 16)
    }

    func testSeedAndSyncInterleaveKeepsUserPins() {
        let d = suite(), store = PinnedEntryStore(defaults: d)
        _ = PinService(store: store).pin(app(1))
        SearchModule.seedFilesTile(pinned: store, defaults: d)
        _ = PinService(store: store).pin(app(2))
        SearchModule.seedFilesTile(pinned: store, defaults: d)                            // 第二次启动：已经在，不重复
        XCTAssertEqual(store.loadAll().map(\.value), ["com.example.app1", SearchModule.scopeCommandID, "com.example.app2"])
    }
}
