import XCTest
@testable import NextStepKit

final class AppIndexWatcherTests: XCTestCase {
    func testRelevance() {
        XCTAssertTrue(AppIndexWatcher.isRelevant(eventPath: "/Applications/"))
        XCTAssertTrue(AppIndexWatcher.isRelevant(eventPath: "/Applications/Setapp"))
        XCTAssertTrue(AppIndexWatcher.isRelevant(eventPath: "/Applications/Foo.app/"))
        XCTAssertTrue(AppIndexWatcher.isRelevant(eventPath: "/Applications/Foo.app/Contents/"))
        XCTAssertFalse(AppIndexWatcher.isRelevant(eventPath: "/Applications/Foo.app/Contents/Resources/"))
        XCTAssertFalse(AppIndexWatcher.isRelevant(eventPath: "/Applications/Foo.app/Contents/Frameworks/Bar.app/Contents/"))
    }

    /// 往目录里放一个新 App：几秒内收到通知，重建后搜得到
    func testNewAppIsIndexedAfterInstall() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("appindex-watch-\(UUID().uuidString)").path
        try fm.createDirectory(atPath: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: root) }

        let index = AppIndex()
        index.set([])
        let indexed = expectation(description: "新 App 进索引")
        indexed.assertForOverFulfill = false
        let watcher = AppIndexWatcher(roots: [root], latency: 0.3) {
            index.rebuild(roots: [root]) { _, _ in
                if index.entries.contains(where: { $0.bundleID == "com.example.fresh" }) { indexed.fulfill() }
            }
        }
        watcher.start()
        defer { watcher.stop() }
        Thread.sleep(forTimeInterval: 0.5)

        // 模拟拷贝：先有空壳，隔一会儿 Info.plist 才落地
        let contents = root + "/Fresh.app/Contents"
        try fm.createDirectory(atPath: contents, withIntermediateDirectories: true)
        Thread.sleep(forTimeInterval: 1.0)
        let plist: NSDictionary = ["CFBundleIdentifier": "com.example.fresh", "CFBundleName": "Fresh"]
        XCTAssertTrue(plist.write(toFile: contents + "/Info.plist", atomically: true))

        wait(for: [indexed], timeout: 8)
    }

    /// 建到一半再来请求不丢：第二次请求的结果最终生效
    func testRebuildWhileBuildingIsQueued() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("appindex-queue-\(UUID().uuidString)").path
        try fm.createDirectory(atPath: root + "/A.app/Contents", withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: root) }
        XCTAssertTrue((["CFBundleIdentifier": "com.example.a"] as NSDictionary).write(toFile: root + "/A.app/Contents/Info.plist", atomically: true))

        let index = AppIndex()
        let done = expectation(description: "排队的那一轮跑完")
        index.rebuild(roots: [])
        index.rebuild(roots: [root]) { count, _ in XCTAssertEqual(count, 1); done.fulfill() }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(index.entries.map(\.bundleID), ["com.example.a"])
    }
}

extension AppIndexWatcherTests {
    /// 2026-12-22：连着来的几次变化合并成一次通知；目录一直在变也不会永远不通知
    func testBurstIsCoalesced() {
        let fired = expectation(description: "合并后通知一次")
        let watcher = AppIndexWatcher(roots: [], settle: 0.3, maxWait: 5) { fired.fulfill() }
        let q = DispatchQueue(label: "burst")
        for i in 0..<5 { q.asyncAfter(deadline: .now() + Double(i) * 0.05) { watcher.noteChange() } }
        wait(for: [fired], timeout: 3)
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(watcher.fireCount, 1)
    }

    func testMaxWaitBoundsContinuousChurn() {
        let fired = expectation(description: "一直在变也会通知")
        fired.assertForOverFulfill = false
        let watcher = AppIndexWatcher(roots: [], settle: 0.4, maxWait: 0.8) { fired.fulfill() }
        let q = DispatchQueue(label: "churn")
        for i in 0..<20 { q.asyncAfter(deadline: .now() + Double(i) * 0.1) { watcher.noteChange() } }
        wait(for: [fired], timeout: 1.6)
    }
}
