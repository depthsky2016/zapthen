import Foundation

// 0.35.0（卡 35）底座 B6：打扰策略。
// 「现在能不能打扰、用什么形式打扰」只有一个答案，不管提醒来自哪个模块。一个纯函数：输入 打扰类别 + 当前状态（开会类信号、夜间静默、时段、工作日），
// 输出 出 / 改成安静通知 / 不出，以及能不能用柔光、遮罩、声音。所有通知出门前都过 `NotificationGate`，门里调这个函数。系统设计第四节第 1 条：
//
//   类别            开会、投屏、全屏、专注时                 夜间静默时        时段外 / 非工作日
//   环境类          不出，过后不补发（记 missed）            不出              不出
//   用户设定类      照出，只出安静通知（无柔光 / 遮罩 / 声音）  照出安静通知      照出
//   用户刚动手的    照旧                                    照旧              照旧
//
// 产品默认不出声，声音只能逐条打开（`soundOptedIn`）；柔光和遮罩只属于环境类。

public struct DisturbState: Equatable, Sendable {
    /// 开会类信号成立（含消失后的 60 秒）
    public var meeting = false
    /// 夜间静默
    public var quiet = false
    /// 在「提醒时段」之外
    public var outsideHours = false
    /// 只在工作日，而今天不上班
    public var notWorkday = false
    public static let calm = DisturbState()
    public init(meeting: Bool = false, quiet: Bool = false, outsideHours: Bool = false, notWorkday: Bool = false) {
        self.meeting = meeting; self.quiet = quiet; self.outsideHours = outsideHours; self.notWorkday = notWorkday
    }
}

public enum DisturbVerdict: String, Sendable { case show, quiet, suppress }

public struct DisturbDecision: Equatable, Sendable {
    public var verdict: DisturbVerdict
    /// 屏幕边缘柔光 / 整屏遮罩：只有环境类、并且结论是「出」时才可以
    public var allowGlow: Bool
    public var allowScrim: Bool
    public var allowSound: Bool
}

public enum DisturbPolicy {
    public static func decide(_ cls: DisturbClass, _ s: DisturbState, soundOptedIn: Bool = false) -> DisturbDecision {
        switch cls {
        case .ambient:
            if s.meeting || s.quiet || s.outsideHours || s.notWorkday { return DisturbDecision(verdict: .suppress, allowGlow: false, allowScrim: false, allowSound: false) }
            return DisturbDecision(verdict: .show, allowGlow: true, allowScrim: true, allowSound: soundOptedIn)
        case .userSet:
            if s.meeting || s.quiet { return DisturbDecision(verdict: .quiet, allowGlow: false, allowScrim: false, allowSound: false) }
            return DisturbDecision(verdict: .show, allowGlow: false, allowScrim: false, allowSound: soundOptedIn)
        case .userAction:
            return DisturbDecision(verdict: .show, allowGlow: false, allowScrim: false, allowSound: soundOptedIn)
        }
    }
}

// MARK: 通知出口

/// 一条要出门的通知（与系统通知框架无关的描述）
public struct OutgoingNotification: Equatable, Sendable {
    public var id: String
    public var title: String
    public var body: String
    /// 通知类别 id（带按钮的才有）
    public var categoryID: String?
    public var userInfo: [String: String]
    /// 想响一下系统提示音（逐条打开；默认 false）
    public var sound: Bool
    public var disturb: DisturbClass
    /// 过了打扰策略之后：true = 改成安静通知（不出声、不亮屏）
    public var quiet = false

    public init(id: String, title: String, body: String, categoryID: String? = nil, userInfo: [String: String] = [:], sound: Bool = false, disturb: DisturbClass) {
        self.id = id; self.title = title; self.body = body; self.categoryID = categoryID; self.userInfo = userInfo; self.sound = sound; self.disturb = disturb
    }

    public init(_ n: ReminderNotice) {
        self.init(id: n.id, title: n.title, body: n.body, categoryID: n.category.rawValue, userInfo: n.info, sound: n.sound, disturb: n.disturb)
    }
}

/// 所有通知出门的唯一一道门：先过打扰策略，再交给发送者（App 层的 `NotificationOutlet`，全 App 唯一调用系统通知的地方）。
/// `foundation_guard.sh` 守着：模块代码不许绕过它直接 `UNUserNotificationCenter.add`
@MainActor
public final class NotificationGate {
    public static let shared = NotificationGate()
    /// 此刻的打扰状态（ReminderCenter 接进来）
    public var state: () -> DisturbState = { .calm }
    /// 真正发出去（App 层接系统通知）
    public var poster: (OutgoingNotification) -> Void = { _ in }
    /// 被策略拦下的（环境类，不补发；调用方记 missed）
    public var onSuppressed: (OutgoingNotification) -> Void = { _ in }
    public private(set) var log: [(id: String, verdict: DisturbVerdict)] = []

    nonisolated public init() {}

    @discardableResult
    public func send(_ n: OutgoingNotification) -> DisturbDecision {
        let d = DisturbPolicy.decide(n.disturb, state(), soundOptedIn: n.sound)
        log.append((n.id, d.verdict)); if log.count > 50 { log.removeFirst() }
        switch d.verdict {
        case .suppress: onSuppressed(n)
        case .show, .quiet:
            var out = n
            out.sound = n.sound && d.allowSound
            out.quiet = d.verdict == .quiet
            poster(out)
        }
        return d
    }
}
