import XCTest
@testable import NextStepKit

/// 卡 59（0.53.2）：Chromium 内核浏览器的网页辅助功能会被浏览器自己关掉，「开着」以真实状态为准，读不到网页区就当场重开再等。
/// 全部用假 AX 读写器 + 假时钟，不碰真实浏览器。
final class Card59Tests: XCTestCase {
    final class FakeAccess: WebAXAccess {
        var opens: [(pid: Int32, style: WebAXOpenStyle)] = []
        /// 该进程每次 open 的返回码；默认成功
        var result = WebAXOpenResult(ok: true, how: "enhanced", code: -25208)
        func open(pid: Int32, style: WebAXOpenStyle) -> WebAXOpenResult { opens.append((pid, style)); return result }
    }

    final class Clock {
        var t = Date(timeIntervalSince1970: 10_000)
        func advance(_ s: TimeInterval) { t = t.addingTimeInterval(s) }
    }

    private func make() -> (WebAXKeeper, FakeAccess, Clock, sleeps: () -> [TimeInterval]) {
        let access = FakeAccess(), clock = Clock()
        var slept: [TimeInterval] = []
        let keeper = WebAXKeeper(access: access, now: { clock.t }, sleep: { slept.append($0); clock.advance($0) })
        return (keeper, access, clock, { slept })
    }

    private let pid: Int32 = 4242

    // MARK: 「开着」以真实状态为准

    func testIsOnOnlyWithinTrustWindowAfterConfirm() {
        let (k, _, clock, _) = make()
        XCTAssertFalse(k.isOn(pid: pid), "没确认过就是没开（设过属性不算）")
        k.confirm(pid: pid)
        XCTAssertTrue(k.isOn(pid: pid))
        clock.advance(WebAXKeeper.trustWindow - 1)
        XCTAssertTrue(k.isOn(pid: pid))
        clock.advance(2)
        XCTAssertFalse(k.isOn(pid: pid), "确认时间过期后不再当作开着，不像旧的 PID 永久缓存")
    }

    func testOpenAloneDoesNotMarkOn() {
        let (k, _, _, _) = make()
        k.reopen(pid: pid, style: .browser)
        XCTAssertFalse(k.isOn(pid: pid), "写成功≠网页区真的建出来了；只有读到网页区才算")
    }

    func testExpiredConfirmationReopensOnNextReadWithoutWebArea() {
        let (k, access, clock, _) = make()
        // 刚才读到过网页区
        var r = k.read(pid: pid, style: .browser) { WebAXProbe<String>(value: nil, webArea: true) }
        XCTAssertEqual(r.report.reopens, 0)
        XCTAssertTrue(k.isOn(pid: pid))
        XCTAssertTrue(access.opens.isEmpty)
        // 过了 10 分钟，浏览器自己关了：网页区没了
        clock.advance(600)
        XCTAssertFalse(k.isOn(pid: pid))
        r = k.read(pid: pid, style: .browser) { WebAXProbe<String>(value: nil, webArea: false) }
        XCTAssertEqual(access.opens.count, 1, "缓存过期后重开")
        XCTAssertEqual(r.report.reopens, 1)
    }

    // MARK: 读不到网页区：重开 + 等待 + 重读

    func testReopenWaitsAndRereadsUntilWebAreaAppearsThenTextShown() {
        let (k, access, _, sleeps) = make()
        var calls = 0
        let r = k.read(pid: pid, style: .browser) { () -> WebAXProbe<String> in
            calls += 1
            switch calls {
            case 1, 2: return WebAXProbe(value: nil, webArea: false)      // 第一次 + 重开后头一次重读：树还没建好
            default: return WebAXProbe(value: "选中的字", webArea: true)
            }
        }
        XCTAssertEqual(r.probe.value, "选中的字", "读到就弹")
        XCTAssertEqual(access.opens.count, 1)
        XCTAssertEqual(r.report.reopens, 1)
        XCTAssertEqual(r.report.waitedMs, 500, "两次 250 ms 间隔后读到")
        XCTAssertFalse(r.report.timedOut)
        XCTAssertEqual(sleeps(), [0.25, 0.25])
        XCTAssertTrue(k.isOn(pid: pid), "读到网页区就确认")
    }

    func testWebAreaAppearsButNoSelectionIsNotATimeout() {
        let (k, access, _, _) = make()
        var calls = 0
        let r = k.read(pid: pid, style: .browser) { () -> WebAXProbe<String> in
            calls += 1
            return WebAXProbe(value: nil, webArea: calls >= 3)
        }
        XCTAssertNil(r.probe.value)
        XCTAssertTrue(r.probe.webArea)
        XCTAssertFalse(r.report.timedOut, "网页区出现了、只是没选中文字：如实判无选中，不当超时")
        XCTAssertEqual(access.opens.count, 1)
    }

    func testWebAreaPresentFromStartDoesNotReopenOrWait() {
        let (k, access, _, sleeps) = make()
        let r = k.read(pid: pid, style: .browser) { WebAXProbe<String>(value: nil, webArea: true) }
        XCTAssertTrue(access.opens.isEmpty)
        XCTAssertTrue(sleeps().isEmpty)
        XCTAssertEqual(r.report.reopens, 0)
        XCTAssertEqual(r.report.waitedMs, 0)
    }

    func testValueFromNonWebFocusDoesNotReopen() {
        let (k, access, _, _) = make()
        // 选中的是地址栏里的字：值读到了，网页区不在也不用重开
        let r = k.read(pid: pid, style: .browser) { WebAXProbe<String>(value: "example.com", webArea: false) }
        XCTAssertEqual(r.probe.value, "example.com")
        XCTAssertTrue(access.opens.isEmpty)
    }

    func testTimeoutJudgesNoTextAndReportsReopenAndWait() {
        let (k, access, _, sleeps) = make()
        let r = k.read(pid: pid, style: .browser) { WebAXProbe<String>(value: nil, webArea: false) }
        XCTAssertNil(r.probe.value)
        XCTAssertFalse(r.probe.webArea)
        XCTAssertTrue(r.report.timedOut, "2.5 s 内网页区始终没出现才判无文字")
        XCTAssertEqual(r.report.reopens, 1)
        XCTAssertEqual(r.report.waitedMs, 2500)
        XCTAssertEqual(sleeps().count, 10)
        XCTAssertEqual(access.opens.count, 1, "超时也只重开一次，不在等待里反复写")
        XCTAssertFalse(k.isOn(pid: pid))
        // 判定日志带上重开次数和等待
        let v = SelectionVerdict.from(read: .empty(reason: "no-web-area"), app: "com.microsoft.edgemac", engine: .chromium, axOn: false,
                                      reopens: r.report.reopens, waitedMs: r.report.waitedMs)
        XCTAssertEqual(v.line, "选中判定 app=com.microsoft.edgemac 内核=chromium 已开AX=false 结果=无文字 原因=no-web-area 重开=1 等了=2500ms")
    }

    func testVerdictLineUnchangedWhenNoReopen() {
        let v = SelectionVerdict.from(read: .text("x"), app: "com.microsoft.edgemac", engine: .chromium, axOn: true)
        XCTAssertEqual(v.line, "选中判定 app=com.microsoft.edgemac 内核=chromium 已开AX=true 结果=弹出 原因=text")
    }

    // MARK: 前台与定时拍

    func testForegroundAlwaysReopens() {
        let (k, access, _, _) = make()
        k.foregrounded(pid: pid, style: .browser)
        k.foregrounded(pid: pid, style: .browser)
        XCTAssertEqual(access.opens.count, 2, "每次切到前台都重开，不管上次什么时候开的")
    }

    func testTickReopensOnlyWhenFiveMinutesElapsed() {
        let (k, access, clock, _) = make()
        XCTAssertNotNil(k.tick(pid: pid, style: .browser), "从没开过：立刻开")
        clock.advance(WebAXKeeper.refreshInterval - 1)
        XCTAssertNil(k.tick(pid: pid, style: .browser), "没到 5 分钟不写")
        clock.advance(2)
        XCTAssertNotNil(k.tick(pid: pid, style: .browser), "到点重开")
        XCTAssertEqual(access.opens.count, 2)
        clock.advance(10)
        XCTAssertNil(k.tick(pid: pid, style: .browser))
    }

    func testForegroundResetsTickClock() {
        let (k, access, clock, _) = make()
        k.foregrounded(pid: pid, style: .browser)
        clock.advance(200)
        k.foregrounded(pid: pid, style: .browser)
        clock.advance(200)
        XCTAssertNil(k.tick(pid: pid, style: .browser), "上次重开是 200 s 前")
        XCTAssertEqual(access.opens.count, 2)
    }

    func testPidsAreIndependent() {
        let (k, access, _, _) = make()
        k.confirm(pid: 1)
        XCTAssertTrue(k.isOn(pid: 1)); XCTAssertFalse(k.isOn(pid: 2))
        k.reopen(pid: 1, style: .browser); k.reopen(pid: 2, style: .browser)
        XCTAssertEqual(access.opens.map(\.pid), [1, 2])
    }

    // MARK: 失败退避

    func testRepeatedWriteFailuresBackOffToRefreshInterval() {
        let (k, access, clock, _) = make()
        access.result = WebAXOpenResult(ok: false, how: "manual", code: -25205)
        XCTAssertNotNil(k.reopen(pid: pid, style: .browser))
        XCTAssertNotNil(k.reopen(pid: pid, style: .browser))
        XCTAssertNil(k.reopen(pid: pid, style: .browser), "连续失败两次后退避")
        let r = k.read(pid: pid, style: .browser) { WebAXProbe<String>(value: nil, webArea: false) }
        XCTAssertEqual(r.report.reopens, 0, "退避期间读取不再写、也不傻等")
        XCTAssertEqual(r.report.waitedMs, 0)
        clock.advance(WebAXKeeper.refreshInterval + 1)
        access.result = WebAXOpenResult(ok: true, how: "enhanced", code: -25208)
        XCTAssertNotNil(k.reopen(pid: pid, style: .browser), "到间隔再试一次")
        XCTAssertEqual(access.opens.count, 3)
    }

    // MARK: 微信网页进程走同一个机制

    func testEmbeddedHostStyleIsPassedThrough() {
        let (k, access, clock, _) = make()
        k.reopen(pid: 77, style: .embeddedHost)
        XCTAssertEqual(access.opens.last?.style, .embeddedHost, "微信网页进程用 embeddedHost 方式（两个属性都设），状态逻辑与浏览器同一份")
        clock.advance(WebAXKeeper.refreshInterval + 1)
        k.tick(pid: 77, style: .embeddedHost)
        XCTAssertEqual(access.opens.count, 2, "进程缓存不再是永久的：满 5 分钟照样重开")
        let r = k.read(pid: 77, style: .embeddedHost) { WebAXProbe<String>(value: nil, webArea: true) }
        XCTAssertTrue(k.isOn(pid: 77)); XCTAssertEqual(r.report.reopens, 0)
    }

    // MARK: Chromium 读回 true 不被还原

    func testKeeperNeverIssuesAnythingButOpen() {
        // WebAXAccess 协议里只有 open（只写 true）：没有任何「写 false / 还原」的入口，
        // 无论读取、超时、前台、定时拍，keeper 能做的写操作只有 open 调用
        let (k, access, clock, _) = make()
        k.foregrounded(pid: pid, style: .browser)
        _ = k.read(pid: pid, style: .browser) { WebAXProbe<String>(value: nil, webArea: false) }
        clock.advance(400)
        k.tick(pid: pid, style: .browser)
        XCTAssertEqual(access.opens.count, 3)
        XCTAssertTrue(access.opens.allSatisfy { $0.style == .browser })
    }

    func testAppLayerNeverWritesFalseOrRestores() throws {
        // App 层的真实写入只能出现 kCFBooleanTrue；源码里不许再有「读回 true 就还原」
        let thisFile = URL(fileURLWithPath: #filePath)
        let root = thisFile.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let src = try String(contentsOf: root.appendingPathComponent("App/BrowserSupport.swift"), encoding: .utf8)
        XCTAssertFalse(src.contains("kCFBooleanFalse"), "BrowserSupport 不许写 false")
        XCTAssertTrue(src.contains("kCFBooleanTrue"))
        let reader = try String(contentsOf: root.appendingPathComponent("App/SelectionReader.swift"), encoding: .utf8)
        XCTAssertFalse(reader.contains("kCFBooleanFalse"), "SelectionReader 里的微信网页进程也并入 keeper，不再自己写属性")
        XCTAssertFalse(reader.contains("primedPIDs"))
    }
}
