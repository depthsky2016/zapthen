import XCTest
@testable import NextStepKit

final class BuildLapTests: XCTestCase {
    final class FakeClock: @unchecked Sendable { var t = 0.0 }

    func testSlowListsOnlySegmentsOverThresholdSlowestFirst() {
        let c = FakeClock()
        var lap = BuildLap(clock: { c.t })
        c.t += 0.002; lap.mark("快")
        c.t += 0.030; lap.mark("笔记")
        c.t += 0.012; lap.mark("今天一行")
        XCTAssertEqual(lap.marks.count, 3)
        XCTAssertEqual(lap.slow(over: 0.005), "笔记=30ms,今天一行=12ms")
    }

    func testNothingSlowSaysNone() {
        let c = FakeClock()
        var lap = BuildLap(clock: { c.t })
        c.t += 0.001; lap.mark("a")
        XCTAssertEqual(lap.slow(over: 0.005), "无")
    }
}
