import Foundation

// 0.23.0 计时器：倒计时 / 秒表 / 番茄钟。菜单栏常驻显示剩余时间，到点弹一条无声的系统通知。
// 这里是纯逻辑（状态、时间、一句话解析），没有任何系统调用；菜单栏图标和通知在 App 层（TimerController）。
// 一次只跑一个：开始新的会替换正在跑的。进行中的计时存在 UserDefaults 里，退出再打开还在（已经过了终点会补一条通知）。

public enum PomodoroPhase: String, Codable, Sendable { case focus, shortBreak, longBreak }

public struct TimerSpec: Codable, Equatable, Sendable {
    public var kind: TelemetryEvent.TimerKind
    /// 倒计时的总秒数；番茄钟的专注时长（秒）；秒表没有
    public var seconds: Int?
    public init(kind: TelemetryEvent.TimerKind, seconds: Int? = nil) { self.kind = kind; self.seconds = seconds }

    /// 面板里这一行的标题
    public var title: String {
        switch kind {
        case .stopwatch: L("秒表")
        case .pomodoro: L("番茄钟 %@", TimerFormat.spoken(seconds ?? TimerSession.defaultFocus))
        case .countdown: L("倒计时 %@", TimerFormat.spoken(seconds ?? 300))
        }
    }
}

public enum TimerFormat {
    /// 「5 分钟」「1 小时 30 分钟」「90 秒」
    public static func spoken(_ total: Int) -> String {
        let h = total / 3600, m = total % 3600 / 60, s = total % 60
        var parts: [String] = []
        if h > 0 { parts.append(L("%@ 小时", String(h))) }
        if m > 0 { parts.append(L("%@ 分钟", String(m))) }
        if s > 0 || parts.isEmpty { parts.append(L("%@ 秒", String(s))) }
        return parts.joined(separator: " ")
    }

    /// 菜单栏上的读数：不到 1 小时 `04:05`，否则 `1:04:05`
    public static func clock(_ seconds: Int) -> String {
        let t = max(0, seconds)
        let h = t / 3600, m = t % 3600 / 60, s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}

public struct TimerSession: Codable, Equatable, Sendable {
    public static let defaultFocus = 25 * 60, shortBreak = 5 * 60, longBreak = 15 * 60, roundsBeforeLong = 4
    public static let maxSeconds = 24 * 3600

    public var kind: TelemetryEvent.TimerKind
    /// 这一段开始的时间（暂停后继续会把它往后挪，所以 `now - startedAt` 永远是已经走过的时间）
    public var startedAt: Date
    /// 这一段的总秒数；秒表为 0
    public var duration: Int
    public var pausedAt: Date?
    public var phase: PomodoroPhase
    /// 番茄钟第几轮（从 1 起）
    public var round: Int
    /// 番茄钟的专注时长（秒）
    public var focus: Int
    /// 这一段的通知发过了吗（到点只通知一次）
    public var notified: Bool

    public init(spec: TimerSpec, now: Date) {
        kind = spec.kind; startedAt = now; pausedAt = nil; phase = .focus; round = 1; notified = false
        focus = max(60, min(spec.seconds ?? Self.defaultFocus, Self.maxSeconds))
        switch spec.kind {
        case .stopwatch: duration = 0
        case .countdown: duration = max(1, min(spec.seconds ?? 300, Self.maxSeconds))
        case .pomodoro: duration = focus
        }
    }

    public var isStopwatch: Bool { kind == .stopwatch }
    public var isPaused: Bool { pausedAt != nil }

    /// 已经走过的秒数（暂停时停在暂停那一刻）
    public func elapsed(at now: Date) -> TimeInterval { max(0, (pausedAt ?? now).timeIntervalSince(startedAt)) }

    /// 剩余秒数；秒表没有
    public func remaining(at now: Date) -> Int? {
        isStopwatch ? nil : max(0, Int((Double(duration) - elapsed(at: now)).rounded(.up)))
    }

    public func isDone(at now: Date) -> Bool { !isStopwatch && !isPaused && elapsed(at: now) >= Double(duration) }

    /// 菜单栏上显示的读数
    public func display(at now: Date) -> String {
        ReadoutProviders.timerText(self, now: now)
    }

    public mutating func pause(at now: Date) { if pausedAt == nil { pausedAt = now } }
    public mutating func resume(at now: Date) {
        guard let p = pausedAt else { return }
        startedAt = startedAt.addingTimeInterval(now.timeIntervalSince(p))
        pausedAt = nil
    }

    /// 番茄钟当前这段叫什么
    public var phaseTitle: String {
        guard kind == .pomodoro else { return "" }
        switch phase {
        case .focus: return L("专注 · 第 %@ 轮", String(round))
        case .shortBreak: return L("休息一下")
        case .longBreak: return L("长休息")
        }
    }

    /// 番茄钟到点后的下一段：专注 → 休息（每 4 轮长休息）→ 下一轮专注。从上一段的终点接着走，不丢时间
    public func nextPhase() -> TimerSession? {
        guard kind == .pomodoro else { return nil }
        var n = self
        n.startedAt = startedAt.addingTimeInterval(Double(duration))
        n.pausedAt = nil; n.notified = false
        switch phase {
        case .focus:
            n.phase = round % Self.roundsBeforeLong == 0 ? .longBreak : .shortBreak
            n.duration = n.phase == .longBreak ? Self.longBreak : Self.shortBreak
        case .shortBreak, .longBreak:
            n.phase = .focus; n.round = round + 1; n.duration = focus
        }
        return n
    }

    /// 到点时通知的标题和正文（无声）
    public func finishText() -> (title: String, body: String) {
        switch kind {
        case .countdown: return (L("时间到"), L("倒计时 %@ 结束了", TimerFormat.spoken(duration)))
        case .pomodoro:
            switch phase {
            case .focus: return (L("该休息了"), L("第 %@ 轮专注结束，站起来走走", String(round)))
            case .shortBreak: return (L("休息结束"), L("回来继续专注"))
            case .longBreak: return (L("长休息结束"), L("准备开始新的一轮"))
            }
        case .stopwatch: return (L("秒表"), "")
        }
    }
}

/// 进行中的计时存本机，退出再打开还在
public struct TimerStore {
    public static let key = "timerSession"
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    public func load() -> TimerSession? {
        guard let d = defaults.data(forKey: Self.key) else { return nil }
        return try? JSONDecoder().decode(TimerSession.self, from: d)
    }
    public func save(_ s: TimerSession?) {
        if let s, let d = try? JSONEncoder().encode(s) { defaults.set(d, forKey: Self.key) } else { defaults.removeObject(forKey: Self.key) }
    }
}

/// 面板里对正在跑的计时的操作
public enum TimerAction: String, Sendable { case pause, resume, stop }

public enum TimerParser {
    static let keywordRx = #"倒计时|计时器|计时|秒表|番茄钟|番茄工作法|番茄|定时|提醒我|叫我|timer|countdown|stopwatch|pomodoro|remind me"#

    /// 「倒计时 5分钟」「25分钟计时」「5分钟后提醒我」「1小时30分倒计时」「秒表」「番茄钟」「番茄钟 30分钟」；认不出返回 nil
    public static func parse(_ raw: String) -> TimerSpec? {
        let s = QueryNormalizer.chineseNumbers(Norm.text(raw))
        guard s.count <= 40, Rx.first(keywordRx, s) != nil else { return nil }
        let seconds = duration(in: s)
        if Rx.first(#"秒表|stopwatch|正计时"#, s) != nil { return TimerSpec(kind: .stopwatch) }
        if Rx.first(#"番茄|pomodoro"#, s) != nil { return TimerSpec(kind: .pomodoro, seconds: seconds) }
        guard let seconds, (1...TimerSession.maxSeconds).contains(seconds) else { return nil }
        return TimerSpec(kind: .countdown, seconds: seconds)
    }

    /// 句子里写的时长（秒）：`1小时30分`、`90秒`、`半小时`、`1个半小时`、`25分钟`
    static func duration(in s: String) -> Int? {
        var total = 0.0, found = false
        var text = s
        if let g = Rx.first(#"(\d+)\s*个半\s*小时"#, text), let n = Num.parse(g[1]), let whole = g[0], let r = text.range(of: whole) { total += (n + 0.5) * 3600; found = true; text.replaceSubrange(r, with: " ") }
        else if let g = Rx.first(#"半\s*(?:个)?\s*小时"#, text), let whole = g[0], let r = text.range(of: whole) { total += 1800; found = true; text.replaceSubrange(r, with: " ") }
        if let re = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)\s*(小时|时|hours?|hrs?|h|分钟|分|minutes?|mins?|m|秒钟|秒|seconds?|secs?|s)(?![a-z])"#, options: [.caseInsensitive]) {
            let ns = text as NSString
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                guard let n = Num.parse(ns.substring(with: m.range(at: 1))) else { continue }
                let u = ns.substring(with: m.range(at: 2)).lowercased()
                total += n * (["小时", "时", "h", "hr", "hrs", "hour", "hours"].contains(u) ? 3600 : (["分钟", "分", "m", "min", "mins", "minute", "minutes"].contains(u) ? 60 : 1))
                found = true
            }
        }
        return found && total.isFinite ? Int(total.rounded()) : nil
    }
}
