import Foundation

// 0.54.0：提醒舞台。提醒不再是「发一下就没了」的事件，而是到点后一直在、直到有结果的状态。纯逻辑：时钟、空闲秒数、挡不挡、鼠标在不在上面全由调用方传入，单测直接推时间。
// 一次只有一个舞台；到点的提醒合并进去。走法：
//   等停顿（键鼠停 breakIdle 秒，最多等 maxWait）→ 展开 expandFor 秒（鼠标放上去不收）→ 缩成菜单栏里的小标记 → 到 reExpand 的时间点、遇到下一个停顿再展开一次 → 到 expireAfter 仍没结果才离开。
// 被挡住（开会、投屏、全屏、锁屏、静默）时只隐藏；解除后回到原来的样子。
// 胶囊不出声：声音只属于「系统通知」样式。
// 依据：docs/research/2026-11-05-提醒体系-设置分页-启动分期.md 第一节。

public struct StageItem: Equatable, Sendable {
    public var id: String
    public var kinds: [ReminderKind]
    public var details: [String: NudgeDetail]
    public var notice: ReminderNotice
    public var buttons: [ReminderNotice.Button]
    /// 第一次展开时亮一圈柔光（规则选了柔光）
    public var glow: Bool
    /// 设置页「试一下」：不记账、不进遥测
    public var preview: Bool
    public init(id: String, kinds: [ReminderKind], details: [String: NudgeDetail], notice: ReminderNotice, buttons: [ReminderNotice.Button], glow: Bool = false, preview: Bool = false) {
        self.id = id; self.kinds = kinds; self.details = details; self.notice = notice; self.buttons = buttons; self.glow = glow; self.preview = preview
    }
}

public enum StageDisplay: Equatable, Sendable {
    case none
    /// 菜单栏下方的胶囊
    case pill
    /// 菜单栏那一条里的小标记
    case chip
    /// 点完之后的一句回执
    case ack(String)
}

public enum StageEvent: Equatable, Sendable {
    /// 第一次展开（亮柔光在这时）
    case arrived(StageItem)
    case expired(StageItem, rounds: Int, wait: TimeInterval)
}

@MainActor
public final class NudgeStage: ObservableObject {
    public struct Config: Sendable {
        public var breakIdle: TimeInterval = 2.5
        /// 0.54.1：键鼠停这么久算人没在看屏幕：不出、不倒计时，等人回来。回来那一刻本身就是停顿，马上出
        public var awayIdle: TimeInterval = 30
        public var maxWait: TimeInterval = 90
        public var expandFor: TimeInterval = 14
        /// 从到点算起，第几秒再展开一次
        public var reExpand: [TimeInterval] = [600, 1500]
        public var expireAfter: TimeInterval = 3600
        public var ackFor: TimeInterval = 1.6
        public init() {}
    }

    enum Phase: Equatable { case waiting, expanded, collapsed }

    public let config: Config
    @Published public private(set) var item: StageItem?
    @Published public private(set) var display: StageDisplay = .none
    private var phase = Phase.waiting
    private var phaseSince = Date.distantPast
    private var arrivedAt = Date.distantPast
    private var rounds = 0
    private var blocked = false
    private var ackUntil: Date?
    private var wasAway = false

    public init(config: Config = Config()) { self.config = config }

    public var isActive: Bool { item != nil || ackUntil != nil }
    public var showRounds: Int { rounds }

    /// 进舞台。已经有一条时由调用方先合并好再传进来：等待中的留在等待里，已经出来过的等下一个停顿重新展开
    public func enter(_ new: StageItem, now: Date) {
        ackUntil = nil
        let replacing = item != nil
        item = new
        if !replacing { arrivedAt = now; rounds = 0; phase = .waiting; phaseSince = now; wasAway = false }
        else if phase != .waiting { phase = .waiting; phaseSince = now }
        refresh()
    }

    /// 用户点了小标记，或点了「试一下」：不等停顿，马上展开
    public func expandNow(now: Date) {
        guard item != nil, phase != .expanded else { return }
        phase = .expanded; phaseSince = now
        rounds = max(rounds, 1)
        refresh()
    }

    @discardableResult
    public func tick(now: Date, idle: TimeInterval, blocked isBlocked: Bool, hovering: Bool) -> [StageEvent] {
        var out: [StageEvent] = []
        blocked = isBlocked
        if let until = ackUntil, now >= until { ackUntil = nil }
        guard let it = item else { refresh(); return out }
        if now.timeIntervalSince(arrivedAt) >= config.expireAfter {
            out.append(.expired(it, rounds: rounds, wait: now.timeIntervalSince(arrivedAt)))
            item = nil
            refresh()
            return out
        }
        guard !isBlocked else { refresh(); return out }
        switch phase {
        case .waiting:
            if idle >= config.awayIdle {
                wasAway = true
                phaseSince = now
            } else if wasAway || idle >= config.breakIdle || now.timeIntervalSince(phaseSince) >= config.maxWait {
                wasAway = false
                let first = rounds == 0
                phase = .expanded; phaseSince = now; rounds += 1
                if first { out.append(.arrived(it)) }
            }
        case .expanded:
            if hovering || idle >= config.awayIdle { phaseSince = now }      // 人不在就不倒计时，回来还看得到
            else if now.timeIntervalSince(phaseSince) >= config.expandFor { phase = .collapsed; phaseSince = now }
        case .collapsed:
            if hovering { phase = .expanded; phaseSince = now }
            else if rounds >= 1, rounds <= config.reExpand.count, now.timeIntervalSince(arrivedAt) >= config.reExpand[rounds - 1], idle >= config.breakIdle, idle < config.awayIdle {
                phase = .expanded; phaseSince = now; rounds += 1
            }
        }
        refresh()
        return out
    }

    public struct Resolved: Equatable, Sendable {
        public var rounds: Int
        public var wait: TimeInterval
    }

    /// 某几种规则有结果了。全部有结果就离开舞台；还剩的由调用方重新合并后 `enter`。没在舞台上返回 nil
    @discardableResult
    public func resolve(_ kinds: [ReminderKind], now: Date, ack: String? = nil) -> Resolved? {
        guard var it = item, it.kinds.contains(where: kinds.contains) else { return nil }
        let r = Resolved(rounds: rounds, wait: now.timeIntervalSince(arrivedAt))
        it.kinds.removeAll(where: kinds.contains)
        if it.kinds.isEmpty {
            item = nil
            if let ack { showAck(ack, now: now) }
        } else {
            item = it
        }
        refresh()
        return r
    }

    /// 回执：一句话，1.6 秒后收起
    public func showAck(_ text: String, now: Date) {
        ackUntil = now.addingTimeInterval(config.ackFor)
        display = .ack(text)
    }

    public func clear() {
        item = nil; ackUntil = nil
        refresh()
    }

    private func refresh() {
        let next: StageDisplay
        if blocked { next = .none }
        else if ackUntil != nil, case .ack(let t) = display, item == nil { next = .ack(t) }
        else if item == nil { next = .none }
        else {
            switch phase {
            case .waiting: next = rounds == 0 ? .none : .chip
            case .expanded: next = .pill
            case .collapsed: next = .chip
            }
        }
        if next != display { display = next }
    }
}

/// 胶囊和小标记放哪儿（纯函数）
public enum NudgeGeometry {
    /// 胶囊：屏幕正中上沿，紧贴菜单栏下方
    public static func pill(size: CGSize, screen: OverlayScreen) -> CGRect {
        CGRect(x: screen.frame.midX - size.width / 2, y: screen.visibleFrame.maxY - size.height, width: size.width, height: size.height)
    }

    /// 小标记：放在菜单栏那一条里，不遮窗口内容。有刘海时放在刘海右边；菜单栏自动隐藏时贴屏幕上沿
    public static func chip(size: CGSize, screen: OverlayScreen, notchRight: CGFloat?) -> CGRect {
        let bar = screen.frame.maxY - screen.visibleFrame.maxY
        let y = bar >= size.height ? screen.frame.maxY - bar + (bar - size.height) / 2 : screen.frame.maxY - size.height
        let x = notchRight.map { $0 + 8 } ?? screen.frame.midX - size.width / 2
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }
}
