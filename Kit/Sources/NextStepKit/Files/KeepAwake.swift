import Foundation
import IOKit.pwr_mgt

// 0.24.0 防休眠：菜单栏上开一个开关，Mac 不会因为没人动而睡着或熄屏，到点自动放开。
// 用系统的电源断言（IOPMAssertion，和 caffeinate 同一套）：开 = 申请一个「不因空闲而休眠」的断言，关 / 到点 / 退出 App = 释放。
// 进程退出或崩溃时系统会自己收回断言，不会把 Mac 永远留在不休眠。状态与时间计算在这里（可注入断言实现，单测不碰系统电源）。

public protocol PowerAssertion: AnyObject {
    /// 申请；成功返回 true
    func acquire(reason: String) -> Bool
    func release()
    var isHeld: Bool { get }
}

public final class SystemPowerAssertion: PowerAssertion {
    private var id = IOPMAssertionID(0)
    public private(set) var isHeld = false
    public init() {}
    public func acquire(reason: String) -> Bool {
        guard !isHeld else { return true }
        // 不让屏幕因空闲熄灭（同时也不会因空闲让系统睡着）
        let r = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), reason as CFString, &id)
        isHeld = r == kIOReturnSuccess
        return isHeld
    }
    public func release() {
        guard isHeld else { return }
        IOPMAssertionRelease(id)
        isHeld = false
    }
    deinit { release() }
}

public enum KeepAwakeChoice: Equatable, Sendable, CaseIterable {
    case minutes30, hour1, hours2, hours4, hours8, indefinite

    public var seconds: TimeInterval? {
        switch self {
        case .minutes30: 1800
        case .hour1: 3600
        case .hours2: 7200
        case .hours4: 14_400
        case .hours8: 28_800
        case .indefinite: nil
        }
    }
    public var title: String {
        switch self {
        case .minutes30: L("30 分钟")
        case .hour1: L("1 小时")
        case .hours2: L("2 小时")
        case .hours4: L("4 小时")
        case .hours8: L("8 小时")
        case .indefinite: L("一直开着，直到我关")
        }
    }
    public var telemetry: TelemetryEvent.KeepAwakeDuration {
        switch self {
        case .minutes30: .m30
        case .hour1: .h1
        case .hours2: .h2
        case .hours4: .h4
        case .hours8: .h8
        case .indefinite: .indefinite
        }
    }
    /// 面板里「防休眠 2 小时」「防休眠 30 分钟」这样的说法
    public static func parse(_ text: String) -> KeepAwakeChoice? {
        let t = QueryNormalizer.chineseNumbers(Norm.text(text)).replacingOccurrences(of: " ", with: "")
        if t.isEmpty { return .hour1 }
        if let g = Rx.full(#"(\d+(?:\.\d+)?)(?:个)?(小时|h|hr|hours?|分钟|分|min|minutes?)"#, t), let n = Num.parse(g[1]), let u = g[2] {
            let mins = ["小时", "h", "hr", "hour", "hours"].contains(u.lowercased()) ? n * 60 : n
            return allCases.first { ($0.seconds ?? -1) / 60 == mins }
        }
        if ["一直", "永久", "不限", "forever", "always", "indefinitely"].contains(t) { return .indefinite }
        return nil
    }
}

/// 防休眠的状态机。`now` 全部从外面传入，单测可以拨时间
public final class KeepAwakeEngine {
    public struct State: Equatable, Sendable {
        public var choice: KeepAwakeChoice
        public var since: Date
        public var until: Date?
    }
    public private(set) var state: State?
    private let assertion: PowerAssertion

    public init(assertion: PowerAssertion = SystemPowerAssertion()) { self.assertion = assertion }

    public var isOn: Bool { state != nil && assertion.isHeld }

    /// 开（已经开着就按新的时长重算）。申请不到系统断言返回 false，状态不变
    @discardableResult
    public func start(_ choice: KeepAwakeChoice, now: Date = Date()) -> Bool {
        guard assertion.acquire(reason: "Zapthen keep awake") else { return false }
        state = State(choice: choice, since: now, until: choice.seconds.map { now.addingTimeInterval($0) })
        return true
    }

    public func stop() {
        assertion.release()
        state = nil
    }

    /// 每秒（或每分钟）调一次：到点了就放开。返回这次是不是刚好到点释放
    @discardableResult
    public func tick(now: Date = Date()) -> Bool {
        guard let s = state, let until = s.until, now >= until else { return false }
        stop()
        return true
    }

    /// 菜单栏上的读数：「1:59:30」/「∞」
    public func display(now: Date = Date()) -> String? {
        ReadoutProviders.keepAwakeText(state, now: now)
    }
}
