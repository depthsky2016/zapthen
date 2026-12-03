import XCTest
@testable import NextStepKit

/// 卡 58 回放：本机 11-02、11-03 的真实锁屏 / 显示器休眠时刻（来自系统日志 loginwindow 的 screenIsLocked / screenIsUnlocked 与 `pmset -g log` 的 Display is turned off / on，
/// 只有时刻，没有任何内容），人在的时候按「每 2 分钟有一次键鼠输入」模拟，开着喝水 60 / 久坐 45 / 护眼 45。
/// 这个文件只用引擎的老接口（tick / signals / settings），所以在改模型前的代码上同样能跑，用来出「旧模型 / 新模型各发几次」那张表。
/// 没有计入：通话 / 看视频的挡住（health.json 只留了总秒数，没有分段），所以这张表对新旧两个模型都偏保守。
final class Card58ReplayTests: XCTestCase {
    private let cal = Card31EngineTests.cal
    private func t(_ day: Int, _ h: Int, _ m: Int, _ s: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 11, day: day, hour: h, minute: m, second: s))! }

    /// 屏幕熄灭（asleep）与锁屏（locked）的区间
    private var asleep: [(Date, Date)] { [
        (t(2, 1, 25, 54), t(2, 10, 3, 29)), (t(2, 11, 30, 25), t(2, 11, 31, 45)), (t(2, 17, 0, 24), t(2, 17, 36, 3)),
        (t(2, 18, 15, 18), t(2, 18, 16, 16)), (t(2, 19, 27, 30), t(2, 20, 37, 25)), (t(3, 0, 31, 44), t(3, 9, 36, 28)), (t(3, 10, 24, 6), t(3, 10, 47, 8)),
    ] }
    private var locked: [(Date, Date)] { [
        (t(2, 11, 30, 25), t(2, 11, 31, 47)), (t(2, 12, 39, 59), t(2, 12, 49, 8)), (t(2, 14, 19, 38), t(2, 14, 30, 5)), (t(2, 17, 0, 18), t(2, 17, 36, 16)),
        (t(2, 18, 15, 13), t(2, 18, 16, 33)), (t(2, 19, 27, 25), t(2, 20, 37, 27)), (t(2, 23, 7, 45), t(2, 23, 10, 48)), (t(3, 0, 21, 34), t(3, 9, 36, 31)),
        (t(3, 10, 13, 57), t(3, 10, 47, 20)), (t(3, 12, 15, 47), t(3, 12, 24, 28)),
    ] }

    private func inside(_ x: Date, _ list: [(Date, Date)]) -> Bool { list.contains { x >= $0.0 && x < $0.1 } }

    /// 一天的回放，每天一个新引擎（不让前一天没人理的提醒触发「连续 3 次没响应就放宽间隔」影响后一天）。返回 规则种类 → 提醒次数
    private func replay(from start: Date, to end: Date) -> [String: Int] {
        var s = HealthSettings()
        s.water.enabled = true; s.water.intervalMinutes = 60
        s.sit.enabled = true; s.sit.intervalMinutes = 45
        var eye = s.rule(.eye); eye.enabled = true; eye.intervalMinutes = 45; s.setRule(eye)
        let eng = ReminderEngine(settings: s, calendar: cal)
        let sys = SystemStateSignal()
        eng.signals = PauseSignals([sys, ScheduleSignal(settings: s)])
        // 人在电脑前的区间 = 屏幕亮着且没锁；每个区间从起点起每 2 分钟一次输入
        var on: [(Date, Date)] = []
        var cursor = start
        let edges = (asleep + locked).flatMap { [$0.0, $0.1] }.sorted()
        for e in edges + [end] where e > cursor {
            let mid = cursor.addingTimeInterval(1)
            if !inside(mid, asleep) && !inside(mid, locked) { on.append((cursor, e)) }
            cursor = e
        }
        var out: [String: Int] = [:]
        var now = start
        while now <= end {
            sys.asleep = inside(now, asleep); sys.locked = inside(now, locked)
            var idle: TimeInterval = 3600
            if let seg = on.last(where: { $0.0 <= now }) {
                let segEnd = seg.1
                let lastInput = now < segEnd ? now.timeIntervalSince(seg.0).truncatingRemainder(dividingBy: 120) : segEnd.timeIntervalSince(seg.0).truncatingRemainder(dividingBy: 120)
                idle = now < segEnd ? lastInput : now.timeIntervalSince(segEnd) + lastInput
            }
            for e in eng.tick(now: now, idle: idle) {
                if case .nudge(let n) = e {
                    for k in n.kinds { out[k.rawValue, default: 0] += 1 }
                }
            }
            now = now.addingTimeInterval(15)
        }
        return out
    }

    func testReplayElevenTwoAndThree() {
        let d2 = replay(from: t(2, 10, 3, 32), to: t(2, 23, 59, 59))
        let d3 = replay(from: t(3, 0, 0), to: t(3, 13, 0))
        for (name, d) in [("11-02", d2), ("11-03", d3)] { print("REPLAY \(name) 喝水=\(d["water"] ?? 0) 久坐=\(d["sit"] ?? 0) 护眼=\(d["eye"] ?? 0)") }
        // 新模型：11-03 久坐与喝水各至少 1 次（旧模型是 0，本机实际也是 0）。独立复算（scratchpad/replay_check.py 的同一套规则）：久坐 11:32、喝水 11:47 与 12:47
        XCTAssertGreaterThanOrEqual(d3["sit"] ?? 0, 1, "11-03 久坐至少提醒 1 次")
        XCTAssertGreaterThanOrEqual(d3["water"] ?? 0, 1, "11-03 喝水至少提醒 1 次")
    }
}
