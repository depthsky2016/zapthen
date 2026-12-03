import Foundation

// 0.31.0（卡 31）：提醒引擎。纯逻辑：时钟、空闲秒数、暂停信号全由调用方注入，没有任何系统调用，单测直接推时间。
// 一个 15 秒的 tick 统一推进所有规则（0.35.0 起规则种类来自注册表 `ReminderKindRegistry`，引擎不认具体的规则；喝水 / 久坐是其中两种）。规则：
// - 0.53.1（卡 58）计时模型：只看「人在不在」。离开时长 away = max(键鼠空闲秒数, 这一段锁屏 / 睡眠 / 屏保 / 显示器休眠已持续多久, 两次 tick 的间隔超过 gapLimit 时这段间隔)。
//   每条规则有自己的离开阈值：喝水 10 分钟，久坐取 restMinutes（默认 5），护眼取 restMinutes（默认 2）。away 小于阈值就按真实时间累计（看文档、等 AI 回话、锁屏 30 秒都算人在）；大于等于阈值才清零。
//   久坐清零时累计满 10 分钟记一次自然休息，不弹提示。每条规则的累计与最后一次 tick 的时间落盘，重启（升级）时停机时长当 gap 算，不再无条件清零。
// - 开会类信号（通话 / 投屏 / 全屏 / 视频 / 会议 App / 专注）和锁屏 / 睡眠 / 屏保只管「现在能不能出」：照常累计，到点被挡住就顺延，解除后过 settle（60 秒）发出。
// - 夜间静默 / 提醒时段外 / 非工作日 / 手动暂停是用户自己设的「不提醒」：环境类规则清零、不累计，解除后重新计时。
// - 0.54.0：离开分强弱。锁屏 / 睡眠 / 屏保 / 长时间没 tick 是强信号，按 restMinutes 判；只是键鼠空闲是弱信号（人可能在看东西、等 AI），要到 weakAwayFactor 倍才算离开。
//   喝水：离开时只冻结不累计，离开超过一个间隔才清零。提醒之后人走开够久（`awaiting`）记一次完成，事件 `.restedAfterNudge`，胶囊自己消失。
// - 同时到点合成一条（久坐 > 喝水）；不同规则之间至少隔 10 分钟（后到的顺延，不丢）。
// - 「10 分钟后」把该规则推迟 10 分钟；「今天不提醒」到本地午夜；连续 3 次稍后 / 跳过：间隔 ×1.5（取整到 5 分钟）并问一次要不要改成这个间隔。0.54.0 起「没响应」不再算：用户没看到不等于提醒太勤。
// - 每日上限（喝水 12、久坐 10）；喝水满目标当天停提。

public enum NudgeAction: String, Sendable {
    case done           // 喝了 / 我起来了
    case snooze         // 10 分钟后
    case skipToday      // 今天不提醒
    case skip           // 0.37.0：点了角落小卡的 ×、按了遮罩的 Esc / 点击：这一次不做，间隔重新计，今天还会再来
    case retuneYes      // 改成每 N 分钟
    case retuneNo       // 不用
}

public struct Nudge: Equatable, Sendable {
    public var id: String
    /// 按优先级从高到低（久坐在前）
    public var kinds: [ReminderKind]
    /// 每种规则的事实（间隔分钟、今天已完成次数、目标），文案和记账按规则种类取
    public var details: [String: NudgeDetail]
    public var at: Date
    public var isMerged: Bool { kinds.count > 1 }

    public init(id: String, kinds: [ReminderKind], details: [String: NudgeDetail], at: Date) {
        self.id = id; self.kinds = kinds; self.details = details; self.at = at
    }
    /// 0.31 的老写法：久坐分钟数 + 杯数 + 目标
    public init(id: String, kinds: [ReminderKind], sitMinutes: Int, cups: Int, goal: Int, at: Date) {
        self.init(id: id, kinds: kinds, details: ["sit": NudgeDetail(minutes: sitMinutes), "water": NudgeDetail(done: cups, goal: goal)], at: at)
    }
    public func detail(_ kind: ReminderKind) -> NudgeDetail { details[kind.rawValue] ?? NudgeDetail() }
    public var sitMinutes: Int { detail(.sit).minutes }
    public var cups: Int { detail(.water).done }
    public var goal: Int { detail(.water).goal }
}

public enum EngineEvent: Equatable, Sendable {
    case nudge(Nudge)
    /// 连续 3 次稍后 / 跳过后问一次「要不要改成每 N 分钟」
    case retunePrompt(kind: ReminderKind, minutes: Int)
    /// 上一条提醒没有任何响应，下一条到点时记一次
    case missed(ReminderKind)
    case naturalRest
    /// 0.54.0：提醒之后人走开够久：这条提醒自己结束了，记一次完成
    case restedAfterNudge(ReminderKind)
    case paused(PauseReason)
    /// 0.52.0：一段暂停结束了。reason = 这段暂停开始时的原因，seconds = 持续多久
    case resumed(PauseReason, seconds: TimeInterval)
    case responded(kind: ReminderKind, action: NudgeAction)
}

public struct HealthSnapshot: Equatable, Sendable {
    public var cups = 0
    public var goal = 8
    public var waterEnabled = false
    public var sitEnabled = false
    public var waterFull = false
    public var sitRests = 0
    public var nextDue: Date?
    public var nextKind: ReminderKind?
    public var pausedReason: PauseReason?
    /// 0.52.0：「在看视频或演示」是哪个 App 的防休眠造成的（只在本机界面显示，不进遥测）。由 ReminderCenter 从总线补上
    public var pauseHolderName: String?
    public var pauseHolderBundleID: String?
    public var resumeAt: Date?
    /// 每种规则的读数（按规则种类 id）；waterEnabled / cups 等老字段是喝水、久坐的同一份数据
    public var kinds: [String: KindSnapshot] = [:]
    /// 只数「健康提醒」自己的规则：倒数日、会前提醒的规则不算（它们属于别的小工具）
    public var anyEnabled: Bool { waterEnabled || sitEnabled || kinds.values.contains { $0.enabled && $0.isHealth } }
    public init() {}
}

public struct KindSnapshot: Equatable, Sendable {
    public var enabled = false
    /// 0.37.0：这条规则属于「健康提醒」（倒数日、会前提醒不是）
    public var isHealth = true
    public var done = 0
    public var nudges = 0
    public var nextDue: Date?
    public init() {}
}

/// 0.53.1：落盘的计时。counters 的 key 是规则种类 id，值是累计秒数；savedAt 是引擎最后一次 tick 的时间
public struct TimingState: Codable, Equatable, Sendable {
    public var counters: [String: Double]
    public var savedAt: Date?
    public init(counters: [String: Double] = [:], savedAt: Date? = nil) { self.counters = counters; self.savedAt = savedAt }
}

public final class ReminderEngine {
    public static let tickSeconds: TimeInterval = 15
    /// 两次 tick 隔了这么久，说明机器睡过（或 App 停过）：这段间隔当作离开时长
    public static let gapLimit: TimeInterval = 120
    /// 0.54.0：喝水：离开这么久开始冻结（不累计）；离开超过一个间隔才清零
    public static let waterFreeze: TimeInterval = 900
    /// 0.54.0：只是键鼠空闲（没锁屏、没睡眠）要到离开阈值的这么多倍才算离开
    public static let weakAwayFactor: TimeInterval = 3
    /// 暂停解除后再等多久才判断
    public static let settle: TimeInterval = 60
    /// 离开时长不到这么久算「明显在用」（只用于判断离开前连续用了多久，不影响累计）
    static let presentGrace: TimeInterval = 60
    /// 0.53.1（卡 58）：算「离开」的系统状态——它们不再是暂停原因，只是离开时长的来源（同时仍然挡住「现在出提醒」）
    static let systemAway: Set<PauseReason> = [.asleep, .locked, .screensaver]
    /// 用户自己设的「不提醒」：夜间静默、提醒时段外、非工作日、手动暂停。环境类规则清零、不累计
    static let userSet: Set<PauseReason> = [.quietHours, .outsideHours, .notWorkday, .manual]
    public static let minGap: TimeInterval = 600
    public static let snoozeSeconds: TimeInterval = 600
    /// 久坐：连续用满这么久，空闲才记一次自然休息（免得刚坐下就走开也算一次）
    public static let minStreakForRest: TimeInterval = 600
    public static let dodgeLimit = 3
    public static let retention = 90

    public var settings: HealthSettings
    public var memory: [ReminderKind: RuleMemory]
    public var days: [String: HealthDay]
    public var signals: PauseSignals
    public let calendar: Calendar
    public let registry: ReminderKindRegistry
    /// 不靠使用时间累计的规则（固定钟点、事件前、阈值、倒数日）各自的触发器，按规则种类 id
    public var triggers: [String: any RuleTrigger] = [:]
    /// 0.37.0：这种规则所属的小工具加载了没有；没加载的规则这一轮不跑（倒数日、会前提醒不依赖「健康提醒」）
    public var isLoaded: (ReminderKind) -> Bool = { _ in true }
    /// 0.37.0：一条提醒带的一小段文字和一个是非事实（会前提醒 = 日程标题 / 有没有入会链接；倒数日 = 今天到日子的名字）。只在本机用
    public var detailExtras: (ReminderKind, Date) -> (text: String, flag: Bool) = { _, _ in ("", false) }

    struct Runtime {
        var counter: TimeInterval = 0
        var snoozedUntil: Date?
        var pendingRefire = false
        var awaiting = false
        var restRecorded = false
        /// 0.53.1：最近一次「人明显在用」（离开时长不到 presentGrace）时的累计。算自然休息要不要记，看的是离开前连续用了多久，不含离开期间攒的那一小段
        var presentCounter: TimeInterval = 0
    }
    private var rt: [ReminderKind: Runtime] = [:]
    private var lastTick: Date?
    /// 0.53.1：当前这段锁屏 / 睡眠 / 屏保 / 显示器休眠从什么时候开始（第一次 tick 读到它的上一格）
    private var awayStart: Date?
    /// 上一格是不是处在用户自己设的不提醒里：是的话这一格不累计（那段时间不算用）
    private var wasUserBlocked = false
    private var settleUntil: Date?
    private var wasBlocked = false
    /// 0.52.0：当前这段暂停从什么时候开始、因为什么（给「暂停结束」事件算时长）
    private var pauseStart: (reason: PauseReason, at: Date)?
    private var lastFire: (kinds: [ReminderKind], at: Date)?
    private var nudgeSeq = 0

    public init(settings: HealthSettings = HealthSettings(), memory: [ReminderKind: RuleMemory] = [:], days: [String: HealthDay] = [:],
                signals: PauseSignals = PauseSignals(), calendar: Calendar = .current, registry: ReminderKindRegistry = .shared) {
        self.settings = settings; self.memory = memory; self.days = days; self.signals = signals; self.calendar = calendar; self.registry = registry
    }

    // MARK: 日期

    public func dayKey(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public func today(_ now: Date) -> HealthDay { days[dayKey(now)] ?? HealthDay(day: dayKey(now)) }

    private func mutateDay(_ now: Date, _ body: (inout HealthDay) -> Void) {
        let k = dayKey(now)
        var d = days[k] ?? HealthDay(day: k)
        body(&d)
        days[k] = d
    }

    public func mem(_ kind: ReminderKind) -> RuleMemory { memory[kind] ?? RuleMemory() }
    private var allKinds: [ReminderKind] {
        let extra = settings.rules.values.map(\.kind).filter { !registry.kinds.contains($0) }
        return registry.kinds + extra
    }
    private var enabledKinds: [ReminderKind] { settings.enabledKinds(in: registry).filter(isLoaded) }
    private func timing(_ kind: ReminderKind) -> RuleTiming { registry.spec(kind)?.timing ?? .interval }
    private func disturbClass(_ kind: ReminderKind) -> DisturbClass { registry.spec(kind)?.disturb ?? .ambient }
    private func priority(_ kind: ReminderKind) -> Int { registry.spec(kind)?.priority ?? 0 }

    // MARK: 间隔

    /// 放宽后的分钟数：×1.5，取整到 5 分钟（60 → 90，45 → 70）
    public static func relaxedMinutes(_ m: Int) -> Int { Int((Double(m) * 1.5 / 5 + 0.5).rounded(.down)) * 5 }

    public func effectiveSeconds(_ kind: ReminderKind) -> TimeInterval {
        let r = settings.rule(kind)
        let minutes = mem(kind).relaxed ? Self.relaxedMinutes(r.intervalMinutes) : r.intervalMinutes
        return TimeInterval(minutes * 60)
    }

    // MARK: 开关与设置

    public func setEnabled(_ kind: ReminderKind, _ on: Bool) {
        var r = settings.rule(kind)
        guard r.enabled != on else { return }
        r.enabled = on
        settings.setRule(r)
        rt[kind] = Runtime()
        if on { settleUntil = nil }
    }

    /// 设置里改了间隔：放宽状态作废
    public func update(_ s: HealthSettings) {
        for k in allKinds where s.rule(k).intervalMinutes != settings.rule(k).intervalMinutes {
            var m = mem(k); m.relaxed = false; memory[k] = m
        }
        for k in allKinds where s.rule(k).enabled != settings.rule(k).enabled { rt[k] = Runtime() }
        settings = s
    }

    /// 清零累计。`ambientOnly`：被信号暂停时只清环境类（用户设定类的提醒照常判断，出不出、怎么出由打扰策略在出口处决定）
    private func resetRuntime(ambientOnly: Bool = false) {
        for k in allKinds where !ambientOnly || disturbClass(k) == .ambient { rt[k] = Runtime() }
    }

    // MARK: tick

    @discardableResult
    public func tick(now: Date, idle: TimeInterval) -> [EngineEvent] {
        var out: [EngineEvent] = []
        let prev = lastTick
        var dt = prev.map { now.timeIntervalSince($0) } ?? 0
        lastTick = now
        if dt < 0 { resetRuntime(); awayStart = nil; return out }
        let rawDt = dt
        if wasUserBlocked { dt = 0 }
        // 离开时长 = max(键鼠空闲, 这段锁屏 / 睡眠 / 屏保已持续多久, 隔了很久才 tick 时的这段间隔)
        var away = idle
        /// 强信号的离开时长：锁屏 / 睡眠 / 屏保 / 没 tick。键鼠空闲不算
        var strongAway: TimeInterval = 0
        let gap = dt > Self.gapLimit
        if gap { strongAway = dt; settleUntil = now.addingTimeInterval(Self.settle) }
        let reasons = signals.all(at: now, calendar: calendar)
        let blocking = reasons.first
        let sysActive = reasons.contains(where: Self.systemAway.contains)
        if sysActive, awayStart == nil { awayStart = prev ?? now }
        if let a = awayStart { strongAway = max(strongAway, now.timeIntervalSince(a)) }
        away = max(away, strongAway)
        if !sysActive { awayStart = nil }       // 这一格仍按整段算，下一格起恢复
        var active = enabledKinds
        // 0.52.0 记账：规则开着的这段时间里，有多少被信号挡着（遥测 health_day 的 paused_share）。睡眠期间不 tick，不计入；
        // 夜间静默 / 提醒时段外 / 非工作日是用户自己设的「本来就不提醒」，不算「被挡住」，整段不计
        let scheduled: Set<PauseReason> = [.quietHours, .outsideHours, .notWorkday]
        let watched = gap ? 0 : rawDt
        if watched > 0, !active.isEmpty, !(blocking.map(scheduled.contains) ?? false) { mutateDay(now) { $0.watchedSeconds += watched; if let r = blocking { $0.pausedSeconds += watched; $0.pauseSecondsByReason[r.rawValue, default: 0] += watched } } }
        if let reason = blocking {
            if !wasBlocked {
                out.append(.paused(reason)); pauseStart = (reason, now)
                if !scheduled.contains(reason) { mutateDay(now) { $0.pauseCount += 1 } }
            }
            wasBlocked = true
        } else if wasBlocked {
            wasBlocked = false; settleUntil = now.addingTimeInterval(Self.settle)
            if let p = pauseStart { out.append(.resumed(p.reason, seconds: max(0, now.timeIntervalSince(p.at)))) }
            pauseStart = nil
        }
        // 用户自己设的不提醒：环境类清零、不累计；其余信号（开会类、锁屏 / 睡眠 / 屏保）只管下面「现在能不能出」
        wasUserBlocked = reasons.contains(where: Self.userSet.contains)
        if wasUserBlocked {
            resetRuntime(ambientOnly: true)
            active = active.filter { disturbClass($0) != .ambient }
        }
        for kind in active { out += advance(kind, dt: dt, away: away, strongAway: strongAway, now: now) }
        // 被挡住（开会类、锁屏 / 睡眠 / 屏保、用户设的）：环境类这一格不出，累计保留；用户设定类（会前提醒、倒数日）照常判断，出不出、怎么出由打扰策略在出口处决定
        if blocking != nil { active = active.filter { disturbClass($0) != .ambient } }
        if active.isEmpty { return out }
        if let s = settleUntil, now < s { return out }

        var due: [ReminderKind] = []
        for kind in active where eligible(kind, now: now) {
            let st = rt[kind] ?? Runtime()
            let snoozing = st.snoozedUntil.map { now < $0 } ?? false
            let counterDue = timing(kind).accumulates && st.counter >= effectiveSeconds(kind) && !snoozing
            let refireDue = st.pendingRefire && !snoozing
            guard counterDue || refireDue else { continue }
            // 不同规则之间至少隔 10 分钟，只约束环境类：用户设定类（会前提醒、倒数日）到点就是到点，推迟了就过时了
            if disturbClass(kind) == .ambient, let lf = lastFire, !lf.kinds.contains(kind), now < lf.at.addingTimeInterval(Self.minGap) { continue }
            due.append(kind)
        }
        guard !due.isEmpty else { return out }
        due.sort { priority($0) > priority($1) }

        // 环境类和用户设定类各合成各的，不混在一条通知里（打扰策略对它们的待遇不同）
        for group in [due.filter { disturbClass($0) == .ambient }, due.filter { disturbClass($0) != .ambient }] where !group.isEmpty {
            for kind in group {
                var st = rt[kind] ?? Runtime()
                // 0.54.0：上一条没回应只记一次 missed，不算躲避：用户没看到不等于嫌提醒太勤
                if st.awaiting { out.append(.missed(kind)) }
                st.awaiting = true; st.counter = 0; st.pendingRefire = false; st.snoozedUntil = nil
                rt[kind] = st
                mutateDay(now) { $0.bump(kind, nudge: 1) }
            }
            if disturbClass(group[0]) == .ambient { lastFire = (group, now) }
            nudgeSeq += 1
            let d = today(now)
            var details: [String: NudgeDetail] = [:]
            for k in group {
                let x = detailExtras(k, now)
                // 护眼的正文是「看远处 N 秒」：这里的数是秒
                let shown = registry.spec(k)?.usesBreakSeconds == true ? settings.rule(k).breakSeconds : (timing(k).accumulates ? Int(effectiveSeconds(k) / 60) : settings.rule(k).intervalMinutes)
                details[k.rawValue] = NudgeDetail(minutes: shown, done: d.done(k),
                                                  goal: settings.rule(k).goal, text: x.text, flag: x.flag)
            }
            out.append(.nudge(Nudge(id: "nudge-\(nudgeSeq)", kinds: group, details: details, at: now)))
        }
        return out
    }

    private func advance(_ kind: ReminderKind, dt: TimeInterval, away: TimeInterval, strongAway: TimeInterval, now: Date) -> [EngineEvent] {
        let rule = settings.rule(kind)
        var st = rt[kind] ?? Runtime()
        var out: [EngineEvent] = []
        switch timing(kind) {
        case .interval:
            if away >= effectiveSeconds(kind) { st.counter = 0; st.pendingRefire = false }
            else if away < Self.waterFreeze { st.counter += dt }
        case .activeStreak:
            let rest = TimeInterval(rule.restMinutes * 60)
            if strongAway >= rest || away >= rest * Self.weakAwayFactor {
                if st.awaiting {
                    // 提醒之后人走开够久：这条提醒有了结果，记一次完成，不用回来再点
                    var m = mem(kind); m.dodges = 0; memory[kind] = m
                    mutateDay(now) { $0.bump(kind, done: 1) }
                    st.awaiting = false
                    out.append(.restedAfterNudge(kind))
                } else if st.presentCounter >= Self.minStreakForRest, !st.restRecorded {
                    var m = mem(kind); m.dodges = 0; memory[kind] = m
                    // 久坐记一次自然休息；护眼只清零（同一次离开不记两回）
                    if registry.spec(kind)?.countsNaturalRest != false {
                        mutateDay(now) { $0.naturalRests += 1 }
                        out.append(.naturalRest)
                    }
                }
                st.counter = 0; st.presentCounter = 0; st.pendingRefire = false; st.restRecorded = true
            } else {
                st.restRecorded = false
                st.counter += dt
                if away < Self.presentGrace { st.presentCounter = st.counter }
                if kind == .sit, st.counter > today(now).maxSitStreak { mutateDay(now) { $0.maxSitStreak = st.counter } }
            }
        case .clock, .beforeEvent, .threshold, .countdownDay:
            // 到点由自己的触发器说了算；到点后走和「稍后」同一条路（pendingRefire），合并、间隔、上限、响应全部共用
            if var t = triggers[kind.rawValue] {
                if t.fire(now: now, calendar: calendar) { st.pendingRefire = true }
                triggers[kind.rawValue] = t
            }
        }
        rt[kind] = st
        return out
    }

    private func eligible(_ kind: ReminderKind, now: Date) -> Bool {
        let r = settings.rule(kind)
        guard r.enabled else { return false }
        let key = dayKey(now)
        if mem(kind).skippedDay == key { return false }
        let d = today(now)
        if d.nudges(kind) >= r.dailyLimit { return false }
        if registry.spec(kind)?.isComplete(r, d.done(kind)) == true { return false }
        return true
    }

    // MARK: 落盘与读回（卡 58）

    /// 每条会累计的规则的计时 + 最后一次 tick 的时间。随 health.json 落盘，重启（升级）后读回
    public func exportTiming() -> TimingState {
        var counters: [String: Double] = [:]
        for (kind, st) in rt where st.counter > 0 && timing(kind).accumulates { counters[kind.rawValue] = st.counter }
        return TimingState(counters: counters, savedAt: lastTick)
    }

    /// 读回。停机的这段时间不在这里算：把最后一次 tick 的时间当 lastTick，第一次 tick 自然按「隔了很久」当离开时长处理（短于阈值的继续累计，长于阈值的清零）
    public func restoreTiming(_ t: TimingState) {
        for (id, v) in t.counters where v > 0 {
            guard let kind = ReminderKind(rawValue: id), timing(kind).accumulates else { continue }
            var st = rt[kind] ?? Runtime()
            st.counter = v; st.presentCounter = v
            rt[kind] = st
        }
        lastTick = t.savedAt
    }

    // MARK: 响应

    /// 用户对一条提醒的响应（通知上的按钮）。kinds 是那条提醒涉及的规则
    @discardableResult
    public func respond(_ action: NudgeAction, kinds: [ReminderKind], now: Date) -> [EngineEvent] {
        var out: [EngineEvent] = []
        for kind in kinds {
            var st = rt[kind] ?? Runtime()
            var m = mem(kind)
            switch action {
            case .done:
                st = Runtime(); st.restRecorded = timing(kind) == .activeStreak
                m.dodges = 0
                mutateDay(now) { $0.bump(kind, done: 1) }
                memory[kind] = m; rt[kind] = st
            case .snooze:
                st.awaiting = false; st.counter = 0; st.pendingRefire = true
                st.snoozedUntil = now.addingTimeInterval(Self.snoozeSeconds)
                m.dodges += 1
                mutateDay(now) { $0.snoozes += 1 }
                memory[kind] = m; rt[kind] = st
                if let p = relaxCheck(kind) { out.append(p) }
            case .skipToday:
                st.awaiting = false; st.pendingRefire = false; st.snoozedUntil = nil
                m.dodges += 1; m.skippedDay = dayKey(now)
                mutateDay(now) { $0.skips += 1 }
                memory[kind] = m; rt[kind] = st
                if let p = relaxCheck(kind) { out.append(p) }
            case .skip:
                // 这一次不做：重新计时，今天还会再来；算一次「连续没做」，连续 3 次放宽并问一次
                st = Runtime(); st.restRecorded = timing(kind) == .activeStreak
                m.dodges += 1
                mutateDay(now) { $0.skips += 1 }
                memory[kind] = m; rt[kind] = st
                if let p = relaxCheck(kind) { out.append(p) }
            case .retuneYes:
                var r = settings.rule(kind)
                if m.relaxed { r.intervalMinutes = Self.relaxedMinutes(r.intervalMinutes) }
                settings.setRule(r.clamped())
                m.relaxed = false; memory[kind] = m
            case .retuneNo:
                m.relaxed = false; memory[kind] = m
            }
            out.append(.responded(kind: kind, action: action))
        }
        return out
    }

    /// 连续 3 次稍后 / 跳过：放宽一次并问一次
    private func relaxCheck(_ kind: ReminderKind) -> EngineEvent? {
        var m = mem(kind)
        guard m.dodges >= Self.dodgeLimit, !m.asked else { return nil }
        m.relaxed = true; m.asked = true; m.dodges = 0
        memory[kind] = m
        return .retunePrompt(kind: kind, minutes: Self.relaxedMinutes(settings.rule(kind).intervalMinutes))
    }

    /// 0.37.0：手动「现在休息一下」——记一次休息；久坐、护眼这类「连续使用」的计时一起清零（不记自然休息，免得同一次休息记两回）
    public func recordRest(now: Date) {
        mutateDay(now) { $0.bump(.manualBreak, done: 1) }
        for kind in allKinds where timing(kind) == .activeStreak {
            var st = rt[kind] ?? Runtime()
            st.counter = 0; st.pendingRefire = false; st.awaiting = false; st.snoozedUntil = nil; st.restRecorded = true
            rt[kind] = st
            var m = mem(kind); m.dodges = 0; memory[kind] = m
        }
    }

    /// 面板里「喝水」记一杯（不依赖有没有提醒）
    public func recordCup(now: Date) { recordDone(.water, now: now) }

    /// 手动记一次某种规则的完成（不依赖有没有提醒）
    public func recordDone(_ kind: ReminderKind, now: Date) {
        mutateDay(now) { $0.bump(kind, done: 1) }
        var st = rt[kind] ?? Runtime()
        st.counter = 0; st.pendingRefire = false; st.awaiting = false; st.snoozedUntil = nil
        rt[kind] = st
        var m = mem(kind); m.dodges = 0; memory[kind] = m
    }

    // MARK: 给界面看的

    public func nextDue(_ kind: ReminderKind, now: Date) -> Date? {
        guard eligible(kind, now: now) else { return nil }
        let st = rt[kind] ?? Runtime()
        let eff = effectiveSeconds(kind)
        var base: Date
        if !timing(kind).accumulates {
            guard let t = triggers[kind.rawValue]?.nextDue(after: now, calendar: calendar) else { return nil }
            base = st.pendingRefire ? (st.snoozedUntil ?? now) : t
        } else if st.pendingRefire, let s = st.snoozedUntil { base = s } else { base = now.addingTimeInterval(max(0, eff - st.counter)) }
        if !timing(kind).accumulates {
            // 触发时刻本身就是钟点，不需要「解除后再等一个间隔」
        } else if signals.current(at: now, calendar: calendar) != nil {
            // 用户自己设的不提醒（夜间静默、时段外、非工作日、手动暂停）：解除后重新计时；开会类和锁屏 / 睡眠 / 屏保：累计照走，解除后过 settle 就到点
            let resume = signals.resumeTime(at: now, calendar: calendar) ?? now
            let userSet = signals.all(at: now, calendar: calendar).contains(where: Self.userSet.contains)
            base = userSet ? resume.addingTimeInterval(eff) : max(base, resume.addingTimeInterval(Self.settle))
        } else if signals.current(at: base, calendar: calendar) != nil {
            base = (signals.resumeTime(at: base, calendar: calendar) ?? base).addingTimeInterval(eff)
        }
        if let lf = lastFire, !lf.kinds.contains(kind) { base = max(base, lf.at.addingTimeInterval(Self.minGap)) }
        return base
    }

    public func snapshot(now: Date) -> HealthSnapshot {
        var s = HealthSnapshot()
        let d = today(now)
        s.cups = d.cups; s.goal = settings.water.goal
        s.waterEnabled = settings.water.enabled; s.sitEnabled = settings.sit.enabled
        s.waterFull = registry.spec(.water)?.isComplete(settings.water, d.cups) ?? false
        s.sitRests = d.rests
        s.pausedReason = signals.current(at: now, calendar: calendar)
        s.resumeAt = s.pausedReason == nil ? nil : signals.resumeTime(at: now, calendar: calendar)
        for k in allKinds {
            var ks = KindSnapshot()
            ks.enabled = settings.rule(k).enabled; ks.done = d.done(k); ks.nudges = d.nudges(k)
            ks.isHealth = (registry.spec(k)?.plugin ?? .health) == .health
            s.kinds[k.rawValue] = ks
        }
        for k in enabledKinds where s.kinds[k.rawValue]?.isHealth != false {
            if let t = nextDue(k, now: now) {
                s.kinds[k.rawValue]?.nextDue = t
                if s.nextDue == nil || t < s.nextDue! { s.nextDue = t; s.nextKind = k }
            }
        }
        return s
    }

    /// 本地午夜起算的 90 天之前的记账丢掉
    public func prune(now: Date) {
        guard let cut = calendar.date(byAdding: .day, value: -Self.retention, to: now) else { return }
        let key = dayKey(cut)
        days = days.filter { $0.key >= key }
    }
}
