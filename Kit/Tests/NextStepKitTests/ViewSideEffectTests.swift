import XCTest
import Combine
@testable import NextStepKit

/// 0.19.0 build 35：设置页一点「连接备忘录」就卡死的根因是「视图里同步问系统 + 每次都写 defaults + 观察者重算」的死循环。
/// 这里锁住两条：状态不变时不写 defaults；状态对象的值不变时不发布。
@MainActor
final class ViewSideEffectTests: XCTestCase {
    private func suite() -> UserDefaults {
        let d = UserDefaults(suiteName: "zapthen.vse.\(UUID().uuidString)")!
        return d
    }

    /// 数 UserDefaults 的变更广播（写同样的值也会广播，所以能抓住「反复写」）
    private func countDefaultsNotifications(_ d: UserDefaults, _ body: () -> Void) -> Int {
        var n = 0
        let token = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: d, queue: nil) { _ in n += 1 }
        defer { NotificationCenter.default.removeObserver(token) }
        body()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        return n
    }

    func testRecordWritesOnlyWhenChanged() {
        let d = suite()
        XCTAssertTrue(NotesAutomation.record(.connected, defaults: d), "第一次要写")
        let again = countDefaultsNotifications(d) {
            for _ in 0..<20 { XCTAssertFalse(NotesAutomation.record(.connected, defaults: d)) }
        }
        XCTAssertEqual(again, 0, "状态不变，20 次记录一次 defaults 变更广播都不许有")
        XCTAssertTrue(NotesAutomation.record(.denied, defaults: d), "变了才写")
        XCTAssertEqual(NotesAutomation.cachedState(defaults: d), .denied)
    }

    func testCurrentStateIsPureRead() {
        let d = suite()
        let n = countDefaultsNotifications(d) {
            for _ in 0..<5 { _ = NotesAutomation.currentState(defaults: d) }
        }
        XCTAssertEqual(n, 0, "currentState 是纯读取，不写 defaults")
        XCTAssertNil(d.string(forKey: NotesAutomation.defaultsKey))
    }

    func testRefreshAndRecordDoesNotRepeatWrites() {
        let d = suite()
        _ = NotesAutomation.refreshAndRecord(defaults: d)          // 第一次最多写一次
        let n = countDefaultsNotifications(d) {
            for _ in 0..<10 { _ = NotesAutomation.refreshAndRecord(defaults: d) }
        }
        XCTAssertEqual(n, 0, "状态不变，反复刷新不许再写")
    }

    func testPermissionsModelDoesNotPublishWhenUnchanged() {
        let m = PermissionsModel(initial: [.accessibility: .granted, .notes: .missing],
                                 system: SystemSnapshot(notes: .notConnected, dayOneInstalled: false, flomoConfigured: true), autoRefresh: false)
        var fired = 0
        let c = m.objectWillChange.sink { fired += 1 }
        defer { c.cancel() }
        for _ in 0..<10 {
            m.apply(states: [.accessibility: .granted, .notes: .missing],
                    system: SystemSnapshot(notes: .notConnected, dayOneInstalled: false, flomoConfigured: true))
            m.setNeeded(m.needed)
        }
        XCTAssertEqual(fired, 0, "值没变不许发布")
        m.apply(states: [.notes: .granted], system: SystemSnapshot(notes: .connected, dayOneInstalled: false, flomoConfigured: true))
        XCTAssertGreaterThan(fired, 0, "值变了要发布")
        XCTAssertEqual(m.status(.notes), .granted)
        XCTAssertEqual(m.system.notes, .connected)
    }

    func testActionsModelDoesNotPublishUnreadyWhenUnchanged() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-vse-\(UUID().uuidString).json")
        let m = ActionsSettingsModel(store: ActionConfigStore(url: dir), defaults: suite(),
                                     availability: ActionAvailability(dayOneInstalled: { false }, flomoConfigured: { false }, notesState: { .notConnected }))
        XCTAssertFalse(m.unready.isEmpty)
        var fired = 0
        let c = m.objectWillChange.sink { fired += 1 }
        defer { c.cancel() }
        for _ in 0..<10 { m.refreshAvailability() }
        XCTAssertEqual(fired, 0)
    }

    /// 模型绑定状态对象：快照变了，「未就绪」跟着变
    func testActionsModelFollowsPermissionsSnapshot() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-vse-\(UUID().uuidString).json")
        let m = ActionsSettingsModel(store: ActionConfigStore(url: dir), defaults: suite(), availability: .allReady)
        let p = PermissionsModel(system: SystemSnapshot(notes: .notConnected), autoRefresh: false)
        m.bind(p)
        XCTAssertEqual(m.unready[.notes], .notesNotConnected)
        p.apply(states: [:], system: SystemSnapshot(notes: .connected))
        XCTAssertNil(m.unready[.notes])
    }

    func testSystemProbeServesCacheWithoutRefreshing() {
        let probe = SystemProbe()
        let first = probe.refresh()
        XCTAssertEqual(probe.snapshot(), first)
        probe.invalidate()
        XCTAssertEqual(probe.snapshot(), first, "过期只触发后台刷新，当前仍返回缓存")
    }
}
