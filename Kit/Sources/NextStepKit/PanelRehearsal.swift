import Foundation

/// 2026-12-22（卡顿第二轮）：随手面板「预演」的节奏与门槛。纯逻辑，App 层把现状喂进来。
///
/// 为什么要预演：Zapthen 是菜单栏 App，两次呼出之间往往隔几分钟到几小时。内存紧的机器上，这段时间里系统会把它的代码页和数据页收走，
/// 下一次呼出要一页一页读回来。12-22 本机实测（同一个进程、同一份数据）：刚走过一遍再开面板 14～23ms；隔 20 秒以上再走要读回 300～550 页，
/// 变成 70～100ms；放 5 分钟 200ms 以上；装了一天的真实进程 95MB 里 85MB 已换出，呼出要 440～950ms。
/// 预演就是平时隔一阵把面板照真实路径完整做一遍然后丢掉（组装 → 新建界面 → 用面板自己的窗口在屏幕之外全透明地上一下屏），
/// 页面留得住，真正呼出时不用等磁盘。实测隔 10 秒预演一次，放 40 秒后真实开面板是 18～22ms。
/// 预演不读剪贴板内容、不读前台 App、不记遥测、不改任何状态、没有人看得见。
/// 间隔不写死：每次预演看自己读回了多少页，读回得多说明隔太久、页面已经被收走，就缩短；一直是热的就慢慢放长。
/// 内存宽裕的机器会停在最长间隔上，几乎不花电；内存紧的机器才会勤一点。
/// 试过没用的两种做法：只把界面画进位图（放 45 秒后仍要读回 97 页）；不让系统对进程降速（App Nap，实测进程并没有被降速）。
public enum PanelRehearsal {
    /// 最近一次真实呼出的时间（`UserDefaults`，自 1970 的秒数）
    public static let lastSummonKey = "panelLastSummonAt"
    /// 间隔的下限、上限和起点（秒）
    public static let minInterval: TimeInterval = 10
    public static let maxInterval: TimeInterval = 120
    public static let startInterval: TimeInterval = 30
    /// 一次预演从磁盘读回超过这么多页，算「已经凉了」
    public static let coldPageins: UInt64 = 24

    /// 预演的步调：根据每次预演凉没凉，定下一次隔多久
    public struct Pace: Equatable, Sendable {
        public private(set) var interval: TimeInterval
        /// 上一次凉掉时用的间隔：之后不超过它的七成
        public private(set) var ceiling: TimeInterval
        /// 连着几次是热的。每满 30 次把上限往上放一点，试试能不能隔得更久
        public private(set) var hotStreak = 0

        public init(interval: TimeInterval = PanelRehearsal.startInterval) {
            self.interval = interval
            self.ceiling = PanelRehearsal.maxInterval / 0.7
        }

        /// 记一次预演读回的页数（读不到计数就不调整）
        public mutating func record(pageins: UInt64?) {
            guard let pageins else { return }
            if pageins > PanelRehearsal.coldPageins {
                ceiling = interval
                interval = max(PanelRehearsal.minInterval, (interval / 2).rounded())
                hotStreak = 0
            } else {
                hotStreak += 1
                if hotStreak % 30 == 0 { ceiling = min(PanelRehearsal.maxInterval / 0.7, ceiling * 1.3) }
                let grown = min((interval * 1.25).rounded(), (ceiling * 0.7).rounded())
                interval = min(PanelRehearsal.maxInterval, max(PanelRehearsal.minInterval, max(interval, grown)))
            }
        }

        /// 这次预演的读数该不该算进步调：离上一次走这条路（预演或真实呼出）隔得和计划差不多才算。
        /// 人离开了十分钟、睡眠刚醒，这时凉是应该的，不能据此把间隔缩短
        public func counts(gap: TimeInterval) -> Bool { gap <= interval * 1.5 + 2 }
    }

    /// 只给近几天用过随手面板的人预演：从来不用面板（只用小条）的人不花这份电
    public static let recentWindow: TimeInterval = 3 * 24 * 3600
    /// 人离开电脑超过这么久就停，回来后下一轮再热
    public static let idleLimit: TimeInterval = 600

    public struct Conditions: Equatable, Sendable {
        /// 面板或小条正开着（人在用，本来就是热的；也别在这时占主线程）
        public var overlayVisible = false
        /// Zapthen 自己的窗口在前台（设置、笔记库…）
        public var appActive = false
        public var asleep = false
        public var locked = false
        public var lowPower = false
        /// 距上次键盘鼠标输入多少秒
        public var idleSeconds: TimeInterval = 0
        public init(overlayVisible: Bool = false, appActive: Bool = false, asleep: Bool = false, locked: Bool = false, lowPower: Bool = false, idleSeconds: TimeInterval = 0) {
            self.overlayVisible = overlayVisible; self.appActive = appActive; self.asleep = asleep; self.locked = locked
            self.lowPower = lowPower; self.idleSeconds = idleSeconds
        }
    }

    /// 近几天呼出过面板没有（周期预演的总开关）
    public static func hasRecentSummon(last: Date?, now: Date) -> Bool {
        guard let last else { return false }
        let gap = now.timeIntervalSince(last)
        return gap >= 0 && gap <= recentWindow
    }

    /// 这一轮该不该真做
    public static func shouldRun(_ c: Conditions) -> Bool {
        !c.overlayVisible && !c.appActive && !c.asleep && !c.locked && !c.lowPower && c.idleSeconds < idleLimit
    }
}
