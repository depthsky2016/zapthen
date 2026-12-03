import Foundation
import CoreGraphics
import AppKit

/// 「长按右键」状态机（0.10.0 build 24，卡 09 的右键部分提前落地）。
/// 纯逻辑：只吃「右键按下 / 拖动 / 抬起 / 定时器到点 / 监听被系统停掉」，吐出「放行还是吞掉、要不要补发那次按下、要不要出面板」。
/// App 层的可拦截事件监听只照做，回调里不读辅助功能、不做 I/O。
///
/// 为什么是右键：build 23 真机上左键按住 0.8～1.2 s 指针漂 17～27pt，和短拖选分不开（2026-10-28 作者 拍板改右键，左键按住整个撤掉）。
/// 右键短按 = 系统右键菜单；所以按下先吞住，按住时长（默认 0.3 s）内抬起就把吞掉的那次按下补发回去（打自有标记），菜单照常出。
public struct RightPressMachine {
    public struct Config: Equatable {
        /// 这些 App 在前台时右键按下当场放行、零延迟（不弹小条的 App + 常用右键拖动的 App）
        public var passThrough: Set<String>
        public var pausedUntil: Date?
        /// 按住多久算长按（卡 15：设置里 0.25 / 0.3 / 0.4 / 0.5 秒，默认 0.3）
        public var holdDelay: TimeInterval
        public init(passThrough: Set<String> = [], pausedUntil: Date? = nil, holdDelay: TimeInterval = RightPressMachine.defaultHoldDelay) {
            self.passThrough = passThrough; self.pausedUntil = pausedUntil; self.holdDelay = holdDelay
        }
    }

    public enum Kind: Equatable { case down, dragged, up }

    /// 这次右键按下的结局（写日志用，不含坐标和文字）
    public enum Outcome: String, Equatable {
        case shortPress = "短按补发"
        case longPress = "长按触发"
        case dragPass = "拖动放行"
        case excludedPass = "排除放行"
        case pausedPass = "暂停放行"
    }

    public struct Output: Equatable {
        /// true = 把这个事件放行给系统；false = 吞掉
        public var pass: Bool
        /// 先补发之前吞掉的那次右键按下（带自有标记），再处理当前事件
        public var repostDown = false
        /// 起一个 `after` 秒的定时器，到点调 `holdElapsed(token:)`
        public var arm: (token: Int, after: TimeInterval)?
        /// 出面板：按下点（事件坐标，左上角原点）
        public var fire: CGPoint?
        public var outcome: Outcome?
        /// 按下到结局的时长 / 最大漂移：只给日志
        public var heldMs: Int?
        public var driftPt: Int?

        public init(pass: Bool, repostDown: Bool = false, arm: (token: Int, after: TimeInterval)? = nil, fire: CGPoint? = nil,
                    outcome: Outcome? = nil, heldMs: Int? = nil, driftPt: Int? = nil) {
            self.pass = pass; self.repostDown = repostDown; self.arm = arm; self.fire = fire
            self.outcome = outcome; self.heldMs = heldMs; self.driftPt = driftPt
        }

        public static func == (a: Output, b: Output) -> Bool {
            a.pass == b.pass && a.repostDown == b.repostDown && a.arm?.token == b.arm?.token && a.arm?.after == b.arm?.after
                && a.fire == b.fire && a.outcome == b.outcome
        }
        static let passThrough = Output(pass: true)
    }

    /// 按住多久算长按：默认 0.3 s（0.16.0 前是 0.5 s）；设置里可选 0.25 / 0.3 / 0.4 / 0.5
    public static let defaultHoldDelay: TimeInterval = 0.3
    public static let holdChoices: [TimeInterval] = [0.25, 0.3, 0.4, 0.5]
    /// 按住期间指针移动超过这么多点 = 用户在右键拖动（绘图 / 3D / 浏览器手势），立刻补发按下并放行。
    /// 卡 09 原写 4pt；build 23 真机左键按住 0.5 s 内指针就会漂到 17～28pt（触控板物理按下），右键按住是同一只手、同一块触控板，
    /// 4pt 会让长按几乎全变成「拖动放行」。右键拖动的 App 大多已在放行名单里，所以这里取 32pt。
    public static let dragThreshold: CGFloat = 32
    /// 自有标记：写进补发事件的 `eventSourceUserData`，监听回调看到它就直接放行（"ZAPR"）
    public static let ownMarker: Int64 = 0x5A41_5052
    /// 系统因回调超时停掉监听：10 分钟内第 3 次就自动关掉开关
    public static let timeoutWindow: TimeInterval = 600
    public static let timeoutLimit = 3

    /// 默认放行名单（再并上「不弹小条的 App」）：这些 App 按着右键拖动是正常操作，或右键本身就是操作的一部分。
    public static let defaultPassThrough: [String] = [
        // 绘图 / 设计：右键拖动平移、调出工具
        "com.adobe.Photoshop", "com.adobe.illustrator", "com.figma.Desktop", "com.bohemiancoding.sketch3", "com.seriflabs.affinitydesigner2",
        "com.seriflabs.affinityphoto2", "com.pixelmatorteam.pixelmator.x", "com.pixelmatorteam.pixelmator.touch.x.photo",
        // 3D / 建模：右键拖动旋转视角
        "org.blenderfoundation.blender", "com.maxon.cinema4d", "com.autodesk.Maya", "com.trimble.sketchup", "com.autodesk.fusion360",
        // 游戏平台与引擎：右键按住是游戏操作
        "com.valvesoftware.steam", "com.unity3d.UnityEditor5.x", "com.epicgames.UnrealEditor",
        // 虚拟机 / 远程桌面：右键要原样交给对方系统
        "com.parallels.desktop.console", "com.vmware.fusion", "com.utmapp.UTM", "com.microsoft.rdc.macos", "com.teamviewer.TeamViewer",
        "com.realvnc.vncviewer", "com.citrix.receiver.icaviewer.mac",
    ]

    public var config: Config
    private enum State {
        case idle
        /// 按下被吞着，等按住时长 / 抬起 / 拖开
        case pending(token: Int, down: CGPoint, at: TimeInterval, drift: CGFloat)
        /// 已经出了面板：随后的拖动和抬起都吞掉（不弹系统右键菜单）
        case fired
        /// 已经放行（补发过按下，或名单 App）：随后的拖动和抬起原样放行
        case passing
    }
    private var state: State = .idle
    private var token = 0
    private var timeouts: [Date] = []

    public init(config: Config = Config()) { self.config = config }

    /// 一个右键事件。`own` = 事件带自有标记（我们补发的），直接放行、不进状态机。`now` 是单调时间（秒）。
    public mutating func handle(_ kind: Kind, point: CGPoint, frontApp: String?, own: Bool, now: TimeInterval, date: Date = Date()) -> Output {
        if own { return .passThrough }
        switch kind {
        case .down:
            if let app = frontApp, config.passThrough.contains(app) {
                state = .passing
                return Output(pass: true, outcome: .excludedPass)
            }
            if let until = config.pausedUntil, until > date {
                state = .passing
                return Output(pass: true, outcome: .pausedPass)
            }
            token += 1
            state = .pending(token: token, down: point, at: now, drift: 0)
            return Output(pass: false, arm: (token, config.holdDelay))

        case .dragged:
            switch state {
            case .pending(let t, let down, let at, let drift):
                let moved = hypot(point.x - down.x, point.y - down.y)
                let maxDrift = max(drift, moved)
                if moved > Self.dragThreshold {
                    state = .passing
                    return Output(pass: true, repostDown: true, outcome: .dragPass, heldMs: ms(now - at), driftPt: Int(maxDrift.rounded()))
                }
                state = .pending(token: t, down: down, at: at, drift: maxDrift)
                return Output(pass: false)            // 按下还没交给系统，这之前的小幅拖动也不能交
            case .fired: return Output(pass: false)
            case .passing, .idle: return .passThrough
            }

        case .up:
            let s = state
            state = .idle
            switch s {
            case .pending(_, _, let at, let drift):
                return Output(pass: true, repostDown: true, outcome: .shortPress, heldMs: ms(now - at), driftPt: Int(drift.rounded()))
            case .fired: return Output(pass: false)
            case .passing, .idle: return .passThrough
            }
        }
    }

    /// 定时器到点：还是同一次按下、还按着、没拖开 → 出面板，随后的抬起吞掉
    public mutating func holdElapsed(token t: Int, now: TimeInterval) -> Output? {
        guard case .pending(let pt, let down, let at, let drift) = state, pt == t else { return nil }
        state = .fired
        return Output(pass: false, fire: down, outcome: .longPress, heldMs: ms(now - at), driftPt: Int(drift.rounded()))
    }

    /// 系统因回调超时停掉了监听（监听层会重新打开）。返回 true = 10 分钟内第 3 次，应自动关掉开关。
    /// 停掉期间的事件我们看不到，所以作废正在等的按下。
    public mutating func tapTimedOut(at date: Date) -> Bool {
        state = .idle
        timeouts = timeouts.filter { date.timeIntervalSince($0) < Self.timeoutWindow } + [date]
        return timeouts.count >= Self.timeoutLimit
    }

    /// 监听被用户输入停掉（如安全输入）后重开：作废正在等的按下，不计数
    public mutating func reset() { state = .idle }

    private func ms(_ s: TimeInterval) -> Int { Int((s * 1000).rounded()) }
}

/// 别的进程装的、可拦截右键按下的事件监听（如 uTools 超级面板）。两边会抢同一次右键。
public enum RightTapConflict {
    public struct Tap: Equatable {
        public var pid: pid_t
        public var listenOnly: Bool
        public var enabled: Bool
        public var mask: UInt64
        public init(pid: pid_t, listenOnly: Bool, enabled: Bool, mask: UInt64) {
            self.pid = pid; self.listenOnly = listenOnly; self.enabled = enabled; self.mask = mask
        }
    }

    /// 纯逻辑：哪些进程（去重、排除自己）有启用中的、可拦截的右键按下监听
    public static func conflictingPIDs(_ taps: [Tap], ownPID: pid_t) -> [pid_t] {
        let bit = UInt64(1) << UInt64(CGEventType.rightMouseDown.rawValue)
        var seen: [pid_t] = []
        for t in taps where t.pid != ownPID && t.enabled && !t.listenOnly && t.mask & bit != 0 && !seen.contains(t.pid) {
            seen.append(t.pid)
        }
        return seen
    }

    /// 本机现在有哪些别的 App 在拦右键（`CGGetEventTapList`，只读，不需要权限）
    public static func liveNames() -> [String] {
        var count: UInt32 = 0
        guard CGGetEventTapList(0, nil, &count) == .success, count > 0 else { return [] }
        var list = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(count))
        guard CGGetEventTapList(count, &list, &count) == .success else { return [] }
        let taps = list.prefix(Int(count)).map {
            Tap(pid: $0.tappingProcess, listenOnly: $0.options == .listenOnly, enabled: $0.enabled, mask: $0.eventsOfInterest)
        }
        return conflictingPIDs(taps, ownPID: getpid()).map { pid in
            NSRunningApplication(processIdentifier: pid)?.localizedName ?? "pid \(pid)"
        }
    }
}
