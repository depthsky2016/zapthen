import XCTest
@testable import NextStepKit

/// 0.70.9 逐 App 开关：名单改写、先记账再写、崩溃后还原
final class MenuBarSwitchesTests: XCTestCase {
    private func key(_ id: String) -> [String: Any] { ["bundle": ["_0": id]] }
    private func entry(_ id: String, _ on: Bool = true, from: [String]? = nil) -> [Any] {
        [key(id), ["location": key(id), "menuItemLocations": (from ?? [id]).map(key), "isAllowed": on, "extra": 7] as [String: Any]]
    }
    private func on(_ list: [Any], _ id: String) -> Bool? {
        stride(from: 0, to: list.count - 1, by: 2).first { MenuBarSwitchList.bundleID(list[$0]) == id }.flatMap { (list[$0 + 1] as? [String: Any])?["isAllowed"] as? Bool }
    }

    private final class Fake {
        var list: [Any]?
        var prefs: [String: Int] = [:]
        var writes = 0, failWrites = false
        var onWrite: () -> Void = {}
        var io: MenuBarSwitchIO {
            .init(readList: { self.list },
                  writeList: { self.onWrite(); if self.failWrites { return false }; self.list = $0; self.writes += 1; return true },
                  readSwitch: { self.prefs[$0.key] }, writeSwitch: { self.prefs[$0.key] = $1 })
        }
    }
    private func freshDefaults() -> UserDefaults {
        let name = "switches-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        addTeardownBlock { d.removePersistentDomain(forName: name) }
        return d
    }
    private func hide(_ e: MenuBarSwitchEngine, _ apps: Set<String>, _ system: Set<MenuBarSystemItem> = []) -> MenuBarSwitchEngine.Outcome {
        let done = expectation(description: "hide")
        var out = MenuBarSwitchEngine.Outcome.failed
        e.hide(apps: apps, system: system) { out = $0; done.fulfill() }
        wait(for: [done], timeout: 2)
        return out
    }

    func testPlanTurnsOffOnlyTargetsAndKeepsOtherFields() {
        let list = entry("a") + entry("b") + entry("lark", from: ["lark.helper"])
        let p = MenuBarSwitchList.plan(list, hide: ["a", "lark.helper", "none"], owned: [], own: "me")
        XCTAssertEqual([on(p.list, "a"), on(p.list, "b"), on(p.list, "lark")], [false, true, false])
        XCTAssertEqual(p.owned.count, 2)
        XCTAssertEqual(p.missing, ["none"])
        XCTAssertEqual((p.list[1] as? [String: Any])?["extra"] as? Int, 7)
    }

    func testPlanNeverHidesOwnOrEntriesContainingOwn() {
        let p = MenuBarSwitchList.plan(entry("me") + entry("terminal", from: ["terminal", "me"]), hide: ["me", "terminal"], owned: [], own: "me")
        XCTAssertFalse(p.changed)
        XCTAssertTrue(p.owned.isEmpty)
    }

    func testPlanAddsMissingSource() {
        let stale: [Any] = [key("a"), ["location": key("a"), "isAllowed": true, "menuItemLocations": [["adhocBinary": ["_0": ["relative": "file:///old/a"]]]]] as [String: Any]]
        let p = MenuBarSwitchList.plan(stale, hide: ["a"], owned: [], own: "me")
        let sources = (p.list[1] as? [String: Any])?["menuItemLocations"] as? [Any]
        XCTAssertEqual(sources?.count, 2)
        XCTAssertEqual(sources?.compactMap(MenuBarSwitchList.bundleID), ["a"])
    }

    func testUserDisabledStaysOffAfterRestore() {
        let f = Fake(); f.list = entry("a") + entry("off", false)
        let e = MenuBarSwitchEngine(io: f.io, defaults: freshDefaults(), own: "me")
        XCTAssertEqual(hide(e, ["a", "off"]), .ok(missing: 0))
        XCTAssertEqual(on(f.list!, "a"), false)
        e.restore()
        XCTAssertEqual([on(f.list!, "a"), on(f.list!, "off")], [true, false])
        e.settle()
        XCTAssertFalse(e.needsRecovery)
    }

    /// 写到一半被杀：账必须在写之前就落下，换一个新引擎（= 重启后）能还原
    func testJournalIsSavedBeforeWriteAndRecoversAfterCrash() {
        let f = Fake(); f.list = entry("a"); f.prefs = ["WiFi": 18]
        let d = freshDefaults()
        var savedBeforeWrite = false
        f.onWrite = { savedBeforeWrite = d.data(forKey: MenuBarSwitchEngine.journalKey) != nil }
        XCTAssertEqual(hide(MenuBarSwitchEngine(io: f.io, defaults: d, own: "me"), ["a"], [.wifi, .bluetooth]), .ok(missing: 0))
        XCTAssertTrue(savedBeforeWrite)
        XCTAssertEqual(f.prefs, ["WiFi": 8, "Bluetooth": 8])

        let after = MenuBarSwitchEngine(io: f.io, defaults: d, own: "me")
        XCTAssertTrue(after.needsRecovery)
        after.restore(); after.settle()
        XCTAssertEqual(on(f.list!, "a"), true)
        XCTAssertEqual(f.prefs, ["WiFi": 18], "原来没有的键要删掉，不能留下 8")
        XCTAssertFalse(after.needsRecovery)
    }

    func testRegroupingRestoresOnlyTheOneMovedOut() {
        let f = Fake(); f.list = entry("a") + entry("b")
        let e = MenuBarSwitchEngine(io: f.io, defaults: freshDefaults(), own: "me")
        _ = hide(e, ["a", "b"], [.wifi])
        _ = hide(e, ["b"], [])
        XCTAssertEqual([on(f.list!, "a"), on(f.list!, "b")], [true, false])
        XCTAssertNil(f.prefs["WiFi"])
        e.restore()
        XCTAssertEqual(on(f.list!, "b"), true)
    }

    /// 菜单栏进程把旧值写回来：复查时再打开
    func testSettleReopensStaleWriteBack() {
        let f = Fake(); f.list = entry("a")
        let e = MenuBarSwitchEngine(io: f.io, defaults: freshDefaults(), own: "me")
        _ = hide(e, ["a"])
        let stale = f.list
        e.restore()
        f.list = stale
        e.settle()
        XCTAssertFalse(e.needsRecovery)      // 顺便等复查做完（同一条串行队列）
        XCTAssertEqual(on(f.list!, "a"), true)
    }

    func testAlreadyHiddenSystemItemIsLeftAlone() {
        let f = Fake(); f.list = []; f.prefs = ["Battery": 9, "visible": 1]
        let e = MenuBarSwitchEngine(io: f.io, defaults: freshDefaults(), own: "me")
        _ = hide(e, [], [.battery, .inputMenu, .spotlight, .legacyExtras])
        XCTAssertEqual(f.prefs, ["Battery": 9, "visible": 0, "MenuItemHidden": 1])
        e.restore()
        XCTAssertEqual(f.prefs, ["Battery": 9, "visible": 1])
    }

    func testNoAccessTouchesNothing() {
        let f = Fake(); f.prefs = ["WiFi": 18]
        let e = MenuBarSwitchEngine(io: f.io, defaults: freshDefaults(), own: "me")
        XCTAssertFalse(e.hasAccess)
        XCTAssertEqual(hide(e, ["a"], [.wifi]), .noAccess)
        XCTAssertEqual(f.prefs, ["WiFi": 18])
        XCTAssertFalse(e.needsRecovery)
    }

    func testFailedWriteKeepsJournal() {
        let f = Fake(); f.list = entry("a"); f.failWrites = true
        let e = MenuBarSwitchEngine(io: f.io, defaults: freshDefaults(), own: "me")
        XCTAssertEqual(hide(e, ["a"], [.wifi]), .failed)
        XCTAssertNil(f.prefs["WiFi"])
        XCTAssertTrue(e.needsRecovery)
    }

    /// 走真系统：`ZAPTHEN_LIVE_SWITCHES=包名,包名 swift test --filter testLive`。会让菜单栏上这些图标消失几秒再回来
    func testLiveHideAndRestore() throws {
        guard let ids = ProcessInfo.processInfo.environment["ZAPTHEN_LIVE_SWITCHES"]?.split(separator: ",").map(String.init) else { throw XCTSkip("只在本机联调时跑") }
        let e = MenuBarSwitchEngine(defaults: freshDefaults(), own: "dev.local.zapthen")
        print("LIVE 之前", MenuBarAgentProbe.drawnApps()?.sorted() ?? [])
        print("LIVE 收起", hide(e, Set(ids), [.wifi, .inputMenu]))
        Thread.sleep(forTimeInterval: 1.5)
        print("LIVE 收起后", MenuBarAgentProbe.drawnApps()?.sorted() ?? [])
        if let dir = ProcessInfo.processInfo.environment["SHOT"] { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/" + "screen" + "capture"); p.arguments = ["-x", "-R900,0,900,34", dir + "/live-hidden.png"]; try p.run(); p.waitUntilExit() }
        print("LIVE 放出", e.restore())
        Thread.sleep(forTimeInterval: 2)
        e.settle()
        print("LIVE 放出后", MenuBarAgentProbe.drawnApps()?.sorted() ?? [], "还欠账", e.needsRecovery)
        if let dir = ProcessInfo.processInfo.environment["SHOT"] { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/" + "screen" + "capture"); p.arguments = ["-x", "-R900,0,900,34", dir + "/live-restored.png"]; try p.run(); p.waitUntilExit() }
        XCTAssertFalse(e.needsRecovery)
    }
}
