import XCTest
@testable import NextStepKit

@MainActor
final class PackStatusMonitorTests: XCTestCase {
    /// 设置页打开时语言包没装，之后用户装好了：状态要自己翻成 true，不用重开设置窗口（作者 10-20 反馈的「已下载却提示没装」）
    func testStatusFlipsWhenPackGetsInstalledLater() async throws {
        final class Box: @unchecked Sendable { var installed = false }
        let box = Box()
        let m = PackStatusMonitor(initial: nil, interval: .milliseconds(20), isActive: { true }, check: { box.installed })
        m.start()
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(m.ready, false)
        box.installed = true
        for _ in 0..<50 where m.ready != true { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(m.ready, true)
        m.stop()
    }

    func testRefreshOnDemandAndInactiveAppDoesNotPoll() async throws {
        final class Counter: @unchecked Sendable { var n = 0 }
        let c = Counter()
        let m = PackStatusMonitor(initial: true, interval: .milliseconds(10), isActive: { false }, check: { c.n += 1; return true })
        m.start(); m.start()                                           // 重复 start 只保留一个任务
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(c.n, 0, "App 不在前台、已有初值时不去问系统")
        await m.refresh()
        XCTAssertEqual(c.n, 1)
        m.stop()
    }
}
