import Foundation
import CoreGraphics

/// 选中检测状态机：只吃抽象事件，吐出「何时读选区、何时显示、何时隐藏」。
/// 纯逻辑，没有 AppKit、没有定时器；定时、读辅助功能、画小条都由 App 层按它的命令去做。
public struct SelectionDetector {
    public struct Config: Equatable {
        public var enabled = true
        public var excluded: Set<String> = []
        public var pausedUntil: Date?
        public var ownBundleID = AppIdentity.bundleID
        public init(enabled: Bool = true, excluded: Set<String> = [], pausedUntil: Date? = nil, ownBundleID: String = AppIdentity.bundleID) {
            self.enabled = enabled; self.excluded = excluded; self.pausedUntil = pausedUntil; self.ownBundleID = ownBundleID
        }
    }

    public enum Event: Equatable {
        case mouseDown(clickCount: Int, point: CGPoint)
        /// 右键 / 其他键按下（含触控板双指轻点）：只收小条，不算一次选择的开始
        case secondaryMouseDown(point: CGPoint)
        case mouseDragged(point: CGPoint)
        case mouseUp(clickCount: Int, point: CGPoint, shift: Bool)
        case scroll
        case keyDown(keyCode: UInt16)
        case appActivated(bundleID: String?)
        /// 鼠标离小条有多远（点）
        case mouseMoved(distanceFromBar: Double)
    }

    public enum HideReason: String, Equatable { case mouseDown, scroll, key, esc, appSwitch, mouseAway }

    public enum Command: Equatable {
        /// `after` 秒后去读选区，读完调 `readFinished(token:…)`
        case read(token: Int, after: TimeInterval)
        case show(text: String, down: CGPoint, up: CGPoint, app: String?)
        case hide(HideReason)
    }

    /// 读选区的结果
    public enum ReadResult: Equatable {
        case text(String)
        /// 没读到字：可能是 App 的选区还没更新，重试一次
        case empty(reason: String)
        /// 不该弹（点在按钮、滚动条、标题栏上，密码框）：不重试，不算漏弹
        case ignored(reason: String)
        /// 读不了（没权限）：不重试，算漏弹
        case unavailable(reason: String)
    }

    /// 一次选择手势的下场，给漏弹度量用
    public enum Outcome: Equatable {
        case pending, shown
        case skipped(String)       // disabled / paused / excluded：小条没出现
        case failed(String)        // 读不到字
        case ignoredTarget         // 点在非文本控件上，不算
    }

    public struct Miss: Equatable {
        public var app: String?
        public var reason: String
        public var ageMs: Int
    }

    // 时间参数集中在这里，真机调
    public static let readDelay: TimeInterval = 0.08
    public static let retryDelay: TimeInterval = 0.25
    public static let dragThreshold: CGFloat = 4
    public static let awayDistance: Double = 180
    public static let missWindow: TimeInterval = 3

    public var config: Config
    public private(set) var visibleText: String?
    /// 一次选择手势被直接跳过（总开关关、暂停、排除名单）的次数与最近一次原因，给诊断日志用
    public private(set) var skipCount = 0
    public private(set) var lastSkipReason: String?
    private var token = 0
    private var attempt = 0
    private var pressed: (down: CGPoint, clicks: Int, dragged: Bool)?
    private var gesture: (at: Date, app: String?, down: CGPoint, up: CGPoint, outcome: Outcome)?

    public init(config: Config = Config()) { self.config = config }

    public var isBarVisible: Bool { visibleText != nil }

    public mutating func handle(_ event: Event, frontApp: String?, now: Date = Date()) -> [Command] {
        switch event {
        case .mouseDown(let clicks, let point):
            token += 1
            pressed = (point, clicks, false)
            return hideIfVisible(.mouseDown)

        case .secondaryMouseDown:
            token += 1
            pressed = nil
            return hideIfVisible(.mouseDown)

        case .mouseDragged(let point):
            guard var p = pressed else { return [] }
            if hypot(point.x - p.down.x, point.y - p.down.y) > Self.dragThreshold { p.dragged = true }
            pressed = p
            return []

        case .mouseUp(let clicks, let point, let shift):
            guard let p = pressed else { return [] }
            pressed = nil
            // 只有拖选、双击 / 三击、Shift 扩选才算「选中」；单击是在取消选中
            guard p.dragged || clicks >= 2 || shift else { return [] }
            token += 1
            attempt = 1
            gesture = (now, frontApp, p.down, point, .pending)
            if !config.enabled { return skip("disabled") }
            if let until = config.pausedUntil, until > now { return skip("paused") }
            if let app = frontApp, app == config.ownBundleID || config.excluded.contains(app) { return skip("excluded") }
            return [.read(token: token, after: Self.readDelay)]

        case .scroll:
            token += 1
            return hideIfVisible(.scroll)

        case .keyDown(let code):
            token += 1
            return hideIfVisible(code == 53 ? .esc : .key)

        case .appActivated:
            // 小条没出现时不动 token：点进后台 App 选字，激活通知可能晚于鼠标抬起，不能把待读的选区吞掉
            return hideIfVisible(.appSwitch)

        case .mouseMoved(let distance):
            return distance > Self.awayDistance ? hideIfVisible(.mouseAway) : []
        }
    }

    /// 读完选区。token 对不上说明期间又有新事件，丢弃。
    public mutating func readFinished(token t: Int, result: ReadResult, frontApp: String?, now: Date = Date()) -> [Command] {
        guard t == token, var g = gesture else { return [] }
        switch result {
        case .text(let text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return readFinished(token: t, result: .empty(reason: "blank"), frontApp: frontApp, now: now) }
            g.outcome = .shown
            gesture = g
            if visibleText == trimmed { return [] }        // 选区没变，不重复弹
            visibleText = trimmed
            return [.show(text: trimmed, down: g.down, up: g.up, app: frontApp ?? g.app)]
        case .empty(let reason):
            if attempt < 2 {
                attempt += 1
                return [.read(token: t, after: Self.retryDelay)]
            }
            g.outcome = .failed(reason)
            gesture = g
            return []
        case .ignored:
            g.outcome = .ignoredTarget
            gesture = g
            return []
        case .unavailable(let reason):
            g.outcome = .failed(reason)
            gesture = g
            return []
        }
    }

    /// 小条是 App 层自己弹的（「复制这段字」），状态机照样要在点别处 / 滚动 / 按键时收掉它
    public mutating func barShownExternally() { visibleText = "" }

    /// App 层告诉我小条已经没了（点了某个动作、展开成面板、被别的原因关掉）
    public mutating func barDismissed() { visibleText = nil }

    /// 用户按了快捷键。最近 3 秒内有一次没弹出来的选择手势，就是一次漏弹。
    public mutating func hotkeyPressed(now: Date = Date()) -> Miss? {
        guard let g = gesture, now.timeIntervalSince(g.at) <= Self.missWindow else { return nil }
        let reason: String
        switch g.outcome {
        case .shown, .ignoredTarget: return nil
        case .pending: reason = "pending"
        case .skipped(let r), .failed(let r): reason = r
        }
        gesture = nil
        return Miss(app: g.app, reason: reason, ageMs: Int(now.timeIntervalSince(g.at) * 1000))
    }

    // MARK: 内部

    private mutating func skip(_ reason: String) -> [Command] {
        gesture?.outcome = .skipped(reason)
        skipCount += 1
        lastSkipReason = reason
        return []
    }

    private mutating func hideIfVisible(_ reason: HideReason) -> [Command] {
        guard visibleText != nil else { return [] }
        visibleText = nil
        return [.hide(reason)]
    }
}
