import Foundation

// 0.31.0（卡 31）：提醒引擎的数据。规则（喝水 / 久坐）、设置、每天的记账。纯数据，没有任何系统调用。
// 方案依据：docs/research/2026-10-30-一次装不值的刚需小工具扫描.md 第三节。

/// 一条提醒用什么形式出现（0.37.0）：通知 / 屏幕边缘柔光 / 整屏遮罩。可多选；柔光和遮罩只属于环境类，出门前过打扰策略
public enum NudgeForm: String, Codable, CaseIterable, Sendable {
    case notify, glow, scrim
    public var title: String {
        switch self {
        case .notify: L("通知")
        case .glow: L("柔光")
        case .scrim: L("遮罩")
        }
    }
}

public struct ReminderRule: Codable, Equatable, Sendable {
    public var kind: ReminderKind
    public var enabled: Bool
    /// 喝水：每隔多少分钟；久坐 / 护眼：连续用多少分钟提醒；会前提醒：提前多少分钟
    public var intervalMinutes: Int
    /// 久坐 / 护眼：离开多少分钟算休息（喝水没有）
    public var restMinutes: Int
    /// 喝水：每日目标杯数（久坐没有）
    public var goal: Int
    /// 每天最多提醒几次，防止堆叠
    public var dailyLimit: Int
    /// 0.37.0：形式（通知 / 柔光 / 遮罩，可多选）。空 = 通知
    public var forms: [NudgeForm]
    /// 0.37.0：护眼——看远处多少秒
    public var breakSeconds: Int
    /// 0.37.0：固定钟点类（下班、午休）——一天里的第几分钟
    public var clockMinute: Int
    /// 0.37.0：固定钟点类——只在工作日（跟随法定节假日与调休）
    public var workdaysOnly: Bool

    public init(kind: ReminderKind, enabled: Bool, intervalMinutes: Int, restMinutes: Int, goal: Int, dailyLimit: Int,
                forms: [NudgeForm] = [.notify], breakSeconds: Int = 0, clockMinute: Int = 0, workdaysOnly: Bool = false) {
        self.kind = kind; self.enabled = enabled; self.intervalMinutes = intervalMinutes; self.restMinutes = restMinutes; self.goal = goal; self.dailyLimit = dailyLimit
        self.forms = forms; self.breakSeconds = breakSeconds; self.clockMinute = clockMinute; self.workdaysOnly = workdaysOnly
    }

    // 0.37.0 加的字段缺了就用这一种规则自己的默认值（0.31～0.36 存下来的文件照样读）
    private enum Keys: String, CodingKey { case kind, enabled, intervalMinutes, restMinutes, goal, dailyLimit, forms, breakSeconds, clockMinute, workdaysOnly }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let kind = try c.decode(ReminderKind.self, forKey: .kind)
        let base = ReminderKindRegistry.shared.spec(kind)?.defaults
        self.init(kind: kind, enabled: try c.decode(Bool.self, forKey: .enabled), intervalMinutes: try c.decode(Int.self, forKey: .intervalMinutes),
                  restMinutes: try c.decode(Int.self, forKey: .restMinutes), goal: try c.decode(Int.self, forKey: .goal), dailyLimit: try c.decode(Int.self, forKey: .dailyLimit),
                  forms: base?.forms ?? [.notify], breakSeconds: base?.breakSeconds ?? 0, clockMinute: base?.clockMinute ?? 0, workdaysOnly: base?.workdaysOnly ?? false)
        if let raw = try? c.decodeIfPresent([String].self, forKey: .forms) { forms = raw.compactMap(NudgeForm.init(rawValue:)) }
        breakSeconds = try c.decodeIfPresent(Int.self, forKey: .breakSeconds) ?? breakSeconds
        clockMinute = try c.decodeIfPresent(Int.self, forKey: .clockMinute) ?? clockMinute
        workdaysOnly = try c.decodeIfPresent(Bool.self, forKey: .workdaysOnly) ?? workdaysOnly
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(kind, forKey: .kind); try c.encode(enabled, forKey: .enabled); try c.encode(intervalMinutes, forKey: .intervalMinutes)
        try c.encode(restMinutes, forKey: .restMinutes); try c.encode(goal, forKey: .goal); try c.encode(dailyLimit, forKey: .dailyLimit)
        try c.encode(forms.map(\.rawValue), forKey: .forms); try c.encode(breakSeconds, forKey: .breakSeconds)
        try c.encode(clockMinute, forKey: .clockMinute); try c.encode(workdaysOnly, forKey: .workdaysOnly)
    }

    /// 计时方式由规则种类声明（注册表），不写死在规则数据里
    public var timing: RuleTiming { ReminderKindRegistry.shared.spec(kind)?.timing ?? .interval }

    public static let intervalRange = 15...240
    public static let restRange = 2...30
    public static let goalRange = 1...20
    public static let breakSecondsRange = 10...60

    /// 一种规则的默认规则（默认关）
    public static func make(_ kind: ReminderKind, registry: ReminderKindRegistry = .shared) -> ReminderRule {
        registry.spec(kind)?.defaults ?? ReminderRule(kind: kind, enabled: false, intervalMinutes: 60, restMinutes: 0, goal: 0, dailyLimit: 12)
    }

    /// 这条规则实际用的形式：没选任何一种就当作通知（不能悄无声息）
    public var activeForms: [NudgeForm] { forms.isEmpty ? [.notify] : NudgeForm.allCases.filter { forms.contains($0) } }

    /// 把用户输入夹进合理范围
    public func clamped(registry: ReminderKindRegistry = .shared) -> ReminderRule {
        var r = self
        let spec = registry.spec(kind)
        let range = spec?.intervalRange ?? Self.intervalRange
        r.intervalMinutes = min(max(r.intervalMinutes, range.lowerBound), range.upperBound)
        if spec?.usesRest == true { r.restMinutes = min(max(r.restMinutes, Self.restRange.lowerBound), Self.restRange.upperBound) }
        if spec?.usesGoal == true { r.goal = min(max(r.goal, Self.goalRange.lowerBound), Self.goalRange.upperBound) }
        if spec?.usesBreakSeconds == true { r.breakSeconds = min(max(r.breakSeconds, Self.breakSecondsRange.lowerBound), Self.breakSecondsRange.upperBound) }
        r.clockMinute = min(max(r.clockMinute, 0), 24 * 60 - 1)
        return r
    }
}

/// 0.54.0：到点之后用什么出现。胶囊 = 屏幕上沿的提醒舞台，一直在到有结果；系统通知 = 右上角横幅，几秒就走
public enum NoticeStyle: String, Codable, CaseIterable, Sendable {
    case pill, system
}

/// 设置 → 小工具 → 健康：通用 + 各条规则 + 自动暂停。存本机，不进「存到云盘」
public struct HealthSettings: Codable, Equatable, Sendable {
    /// 各条规则（按规则种类 id）。内置规则 water / sit 照旧单独写在文件里的 water、sit 两个键下（不改键名），其余规则放在 more
    public var rules: [String: ReminderRule]
    /// 提醒时段（一天里的第几分钟）；默认全天
    public var activeStartMinute = 0
    public var activeEndMinute = 24 * 60
    /// 只在工作日提醒（跟随法定节假日与调休）
    public var workdaysOnly = false
    /// 夜间静默，默认 22:00～08:00
    public var quietEnabled = true
    public var quietStartMinute = 22 * 60
    public var quietEndMinute = 8 * 60
    /// 轻提示音（系统通知提示音）；默认不出声
    public var softSound = false
    /// 0.54.0：提醒样式
    public var noticeStyle = NoticeStyle.pill
    /// 面板首页那一行「今天 3 / 8 杯 · 下一次 14:20」
    public var showHomeLine = true
    /// 0.35.0：自动暂停（开会、投屏、全屏、专注…）逐项开关与两份名单
    public var autoPause = AutoPauseSettings()

    public init() {
        rules = Dictionary(uniqueKeysWithValues: ReminderKindRegistry.shared.kinds.map { ($0.rawValue, ReminderRule.make($0)) })
    }

    public func rule(_ kind: ReminderKind) -> ReminderRule { rules[kind.rawValue] ?? ReminderRule.make(kind) }
    public mutating func setRule(_ r: ReminderRule) { rules[r.kind.rawValue] = r }
    public var water: ReminderRule { get { rule(.water) } set { setRule(newValue) } }
    public var sit: ReminderRule { get { rule(.sit) } set { setRule(newValue) } }
    /// 「健康提醒」自己的规则里有没有开着的（倒数日、会前提醒的规则属于别的小工具，不算）
    public var anyEnabled: Bool { rules.values.contains { $0.enabled && (ReminderKindRegistry.shared.spec($0.kind)?.plugin ?? .health) == .health } }
    /// 已开的规则（按注册顺序；单测用自己的注册表时传进来）
    public func enabledKinds(in registry: ReminderKindRegistry = .shared) -> [ReminderKind] {
        let known = registry.kinds.filter { rule($0).enabled }
        // 共享注册表里认得的规则（别的小工具的规则）不算「额外」：只有注册表里没有的（单测自己造的规则）才补进来
        let extra = rules.values.filter { $0.enabled && !known.contains($0.kind) && ReminderKindRegistry.shared.spec($0.kind) == nil }.map(\.kind).sorted { $0.rawValue < $1.rawValue }
        return known + extra
    }
    public var enabledKinds: [ReminderKind] { enabledKinds() }

    // 缺哪个字段就用默认值（以后加字段不让旧文件失败）
    private enum Keys: String, CodingKey { case water, sit, more, activeStartMinute, activeEndMinute, workdaysOnly, quietEnabled, quietStartMinute, quietEndMinute, softSound, noticeStyle, showHomeLine, autoPause }
    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: Keys.self)
        if let w = try? c.decodeIfPresent(ReminderRule.self, forKey: .water) { setRule(w) }
        if let s = try? c.decodeIfPresent(ReminderRule.self, forKey: .sit) { setRule(s) }
        if let more = try? c.decodeIfPresent([String: LossyRule].self, forKey: .more) {
            for (_, v) in more { if let r = v.rule { setRule(r) } }
        }
        activeStartMinute = try c.decodeIfPresent(Int.self, forKey: .activeStartMinute) ?? 0
        activeEndMinute = try c.decodeIfPresent(Int.self, forKey: .activeEndMinute) ?? 24 * 60
        workdaysOnly = try c.decodeIfPresent(Bool.self, forKey: .workdaysOnly) ?? false
        quietEnabled = try c.decodeIfPresent(Bool.self, forKey: .quietEnabled) ?? true
        quietStartMinute = try c.decodeIfPresent(Int.self, forKey: .quietStartMinute) ?? 22 * 60
        quietEndMinute = try c.decodeIfPresent(Int.self, forKey: .quietEndMinute) ?? 8 * 60
        softSound = try c.decodeIfPresent(Bool.self, forKey: .softSound) ?? false
        noticeStyle = (try? c.decodeIfPresent(NoticeStyle.self, forKey: .noticeStyle)) ?? .pill
        showHomeLine = try c.decodeIfPresent(Bool.self, forKey: .showHomeLine) ?? true
        autoPause = (try? c.decodeIfPresent(AutoPauseSettings.self, forKey: .autoPause)) ?? AutoPauseSettings()
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(water, forKey: .water)
        try c.encode(sit, forKey: .sit)
        let more = rules.filter { $0.key != "water" && $0.key != "sit" }
        if !more.isEmpty { try c.encode(more, forKey: .more) }
        try c.encode(activeStartMinute, forKey: .activeStartMinute)
        try c.encode(activeEndMinute, forKey: .activeEndMinute)
        try c.encode(workdaysOnly, forKey: .workdaysOnly)
        try c.encode(quietEnabled, forKey: .quietEnabled)
        try c.encode(quietStartMinute, forKey: .quietStartMinute)
        try c.encode(quietEndMinute, forKey: .quietEndMinute)
        try c.encode(softSound, forKey: .softSound)
        try c.encode(noticeStyle, forKey: .noticeStyle)
        try c.encode(showHomeLine, forKey: .showHomeLine)
        try c.encode(autoPause, forKey: .autoPause)
    }

    /// 读到不认识的规则种类时丢掉那一条，不让整份设置失败
    private struct LossyRule: Decodable {
        var rule: ReminderRule?
        init(from decoder: Decoder) throws { rule = try? ReminderRule(from: decoder) }
    }
}

/// 一条规则的运行状态里要跟着重启保留的部分（计时累计、稍后、未响应都不留：重启等于重新开始）
public struct RuleMemory: Codable, Equatable, Sendable {
    /// 「今天不提醒」生效的那一天（本地日期 yyyy-MM-dd）
    public var skippedDay: String?
    /// 连续几次稍后 / 跳过（0.54.0 起没响应不算）
    public var dodges = 0
    /// 已经自动放宽过间隔（×1.5）
    public var relaxed = false
    /// 「要不要改成每 N 分钟」问过了（只问一次）
    public var asked = false
    public init() {}
}

extension ReminderKind {
    /// 0.37.0：手动「现在休息」的记账键（不是提醒规则，没有注册）
    public static let manualBreak = ReminderKind(id: "break")
}

/// 一种规则一天的记账：提醒了几次、完成了几次
public struct KindTally: Codable, Equatable, Sendable {
    public var nudges = 0
    public var done = 0
    public init(nudges: Int = 0, done: Int = 0) { self.nudges = nudges; self.done = done }
}

/// 一天的记账。保留 90 天，设置里可清除。按规则种类记（`tallies`）；喝水 / 久坐在文件里仍写成原来的 cups / waterNudges / sitNudges / sitDone 四个键
public struct HealthDay: Codable, Equatable, Sendable {
    public var day: String
    public var tallies: [String: KindTally] = [:]
    /// 自然休息（空闲够久，被判定已经休息，没弹任何提示）
    public var naturalRests = 0
    public var snoozes = 0
    public var skips = 0
    /// 0.37.0：遮罩被跳过的次数（同一天 ≥ 3 次提示一次「改用柔光？」）和这一天提示过没有
    public var scrimSkips = 0
    public var glowHinted = false
    /// 0.52.0：这一天规则开着的总秒数，和其中被信号挡着（暂停）的秒数。只用来算遥测 health_day 的 paused_share
    public var watchedSeconds: Double = 0
    public var pausedSeconds: Double = 0
    /// 0.52.1：这一天被信号挡住了几次（连续的一段算一次，用户自己设的静默 / 时段不算），和各原因累计挡了多少秒。只用来算遥测 health_day 的 pauses / top_reason
    public var pauseCount = 0
    public var pauseSecondsByReason: [String: Double] = [:]
    /// 0.53.1（卡 58）：这一天久坐计时到过的最大值（秒）。只用来算遥测 health_day 的 max_streak
    public var maxSitStreak: Double = 0
    public init(day: String) { self.day = day }

    public func nudges(_ kind: ReminderKind) -> Int { tallies[kind.rawValue]?.nudges ?? 0 }
    public func done(_ kind: ReminderKind) -> Int { tallies[kind.rawValue]?.done ?? 0 }
    public mutating func bump(_ kind: ReminderKind, nudge: Int = 0, done: Int = 0) {
        var t = tallies[kind.rawValue] ?? KindTally()
        t.nudges += nudge; t.done += done
        tallies[kind.rawValue] = t
    }

    // 喝水 / 久坐的老名字（读写同一份记账）
    public var cups: Int { get { done(.water) } set { tallies["water", default: KindTally()].done = newValue } }
    public var waterNudges: Int { get { nudges(.water) } set { tallies["water", default: KindTally()].nudges = newValue } }
    public var sitNudges: Int { get { nudges(.sit) } set { tallies["sit", default: KindTally()].nudges = newValue } }
    /// 点了「我起来了」
    public var sitDone: Int { get { done(.sit) } set { tallies["sit", default: KindTally()].done = newValue } }
    /// 休息次数：点了「我起来了」+ 自然休息 + 护眼看了远处 + 手动「现在休息」
    public var rests: Int { sitDone + naturalRests + done(.eye) + done(.manualBreak) }

    private enum Keys: String, CodingKey { case day, tallies, cups, waterNudges, sitNudges, sitDone, naturalRests, snoozes, skips, scrimSkips, glowHinted, watchedSeconds, pausedSeconds, pauseCount, pauseSecondsByReason, maxSitStreak }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        day = try c.decode(String.self, forKey: .day)
        tallies = (try? c.decodeIfPresent([String: KindTally].self, forKey: .tallies)) ?? [:]
        // 0.31～0.34 的文件：四个老键
        cups = try c.decodeIfPresent(Int.self, forKey: .cups) ?? cups
        waterNudges = try c.decodeIfPresent(Int.self, forKey: .waterNudges) ?? waterNudges
        sitNudges = try c.decodeIfPresent(Int.self, forKey: .sitNudges) ?? sitNudges
        sitDone = try c.decodeIfPresent(Int.self, forKey: .sitDone) ?? sitDone
        naturalRests = try c.decodeIfPresent(Int.self, forKey: .naturalRests) ?? 0
        snoozes = try c.decodeIfPresent(Int.self, forKey: .snoozes) ?? 0
        skips = try c.decodeIfPresent(Int.self, forKey: .skips) ?? 0
        scrimSkips = try c.decodeIfPresent(Int.self, forKey: .scrimSkips) ?? 0
        glowHinted = try c.decodeIfPresent(Bool.self, forKey: .glowHinted) ?? false
        watchedSeconds = try c.decodeIfPresent(Double.self, forKey: .watchedSeconds) ?? 0
        pausedSeconds = try c.decodeIfPresent(Double.self, forKey: .pausedSeconds) ?? 0
        pauseCount = try c.decodeIfPresent(Int.self, forKey: .pauseCount) ?? 0
        pauseSecondsByReason = try c.decodeIfPresent([String: Double].self, forKey: .pauseSecondsByReason) ?? [:]
        maxSitStreak = try c.decodeIfPresent(Double.self, forKey: .maxSitStreak) ?? 0
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(day, forKey: .day)
        try c.encode(cups, forKey: .cups)
        try c.encode(waterNudges, forKey: .waterNudges)
        try c.encode(sitNudges, forKey: .sitNudges)
        try c.encode(sitDone, forKey: .sitDone)
        let more = tallies.filter { $0.key != "water" && $0.key != "sit" }
        if !more.isEmpty { try c.encode(more, forKey: .tallies) }
        try c.encode(naturalRests, forKey: .naturalRests)
        try c.encode(snoozes, forKey: .snoozes)
        try c.encode(skips, forKey: .skips)
        if scrimSkips > 0 { try c.encode(scrimSkips, forKey: .scrimSkips) }
        if glowHinted { try c.encode(glowHinted, forKey: .glowHinted) }
        if watchedSeconds > 0 { try c.encode(watchedSeconds.rounded(), forKey: .watchedSeconds) }
        if pausedSeconds > 0 { try c.encode(pausedSeconds.rounded(), forKey: .pausedSeconds) }
        if pauseCount > 0 { try c.encode(pauseCount, forKey: .pauseCount) }
        if !pauseSecondsByReason.isEmpty { try c.encode(pauseSecondsByReason.mapValues { $0.rounded() }, forKey: .pauseSecondsByReason) }
        if maxSitStreak > 0 { try c.encode(maxSitStreak.rounded(), forKey: .maxSitStreak) }
    }
}
