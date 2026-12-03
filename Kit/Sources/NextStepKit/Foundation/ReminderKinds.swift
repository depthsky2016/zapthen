import Foundation

// 0.35.0（卡 35）底座 B5：通用提醒规则。
// 以前 `ReminderKind {water, sit}` 是封闭枚举，加第三条规则要改约 8 处（设置字段、引擎计时、记账字段、合并文案、通知类别、按钮、响应映射、遥测）。
// 现在一种规则 = 一份 `ReminderKindSpec`：计时方式、打扰类别、通知类别与按钮（含「按钮 → 打卡结果」）、默认值、单条文案、并入合并通知时的小句。
// 加一种新规则只做两件事：在自己的文件里写一份 spec（见 Health/WaterRule.swift），在下面 `ReminderKindRegistry.builtins` 里加一行。
// 引擎、设置、通知、响应、合并、遥测都只认注册表，不认具体的规则。

/// 打扰类别（系统设计第四节第 1 条）：环境类 = 没人要求、自己冒出来的（喝水、久坐、护眼、下班）；用户设定类 = 用户自己定的时间或条件（稍后提醒、到价、会前、倒数日）；
/// 用户刚动手的 = 计时器到点、下载完成这类。三类在开会、专注、夜间的待遇不同，见 `DisturbPolicy`。
public enum DisturbClass: String, Sendable, CaseIterable {
    case ambient, userSet, userAction
}

/// 计时方式（规则怎么知道「到点了」）
public enum RuleTiming: String, Codable, Sendable, CaseIterable {
    /// 使用电脑期间的固定间隔（喝水）
    case interval
    /// 连续使用，离开够久清零（久坐、护眼）
    case activeStreak
    /// 固定钟点，可只在工作日、跟随节假日与调休（下班、午休）
    case clock
    /// 事件前 N 分钟（会前提醒）
    case beforeEvent
    /// 数值穿越某个阈值，一次性触发后要重新打开（到价）
    case threshold
    /// 倒数日当天
    case countdownDay

    /// 靠「使用时间累计」推进（需要空闲秒数）；其余按钟点 / 事件 / 数值触发
    public var accumulates: Bool { self == .interval || self == .activeStreak }
}
public typealias ReminderTiming = RuleTiming

/// 一种规则的身份。开放的：新规则不需要改这个类型，注册一份 spec 即可
public struct ReminderKind: RawRepresentable, Hashable, Codable, Sendable, CaseIterable {
    public let rawValue: String
    /// 不检查是否已注册（单测用自己的注册表时用）
    public init(id: String) { rawValue = id }
    /// 只认共享注册表里有的（存储里读到不认识的规则就丢掉）
    public init?(rawValue: String) {
        guard ReminderKindRegistry.shared.spec(forID: rawValue) != nil else { return nil }
        self.rawValue = rawValue
    }

    public static let water = ReminderKind(id: "water")
    public static let sit = ReminderKind(id: "sit")
    public static var allCases: [ReminderKind] { ReminderKindRegistry.shared.kinds }

    public var id: String { rawValue }
    private var spec: ReminderKindSpec? { ReminderKindRegistry.shared.spec(self) }
    /// 同时到点时谁说了算：数字大的在前（久坐 > 喝水）
    public var priority: Int { spec?.priority ?? 0 }
    public var symbol: String { spec?.symbol ?? "bell" }
    public var title: String { spec?.title() ?? rawValue }
    public var timing: RuleTiming { spec?.timing ?? .interval }
    public var disturb: DisturbClass { spec?.disturb ?? .ambient }
}

/// 一条提醒通知里给某一种规则看的事实（文案和记账都从这里取，不写死「久坐分钟数」「杯数」）
public struct NudgeDetail: Equatable, Sendable {
    /// 生效的间隔（分钟）
    public var minutes: Int
    /// 这种规则今天已完成几次（喝水 = 杯数，久坐 = 站起来的次数）
    public var done: Int
    /// 每日目标（没有目标的规则为 0）
    public var goal: Int
    /// 0.37.0：这一次提醒带的一小段文字（会前提醒 = 日程标题，倒数日 = 今天到日子的名字）。只在本机显示，不进遥测和日志
    public var text: String
    /// 0.37.0：这一次提醒的一个是非事实（会前提醒 = 这场会有没有入会链接）
    public var flag: Bool
    public init(minutes: Int = 0, done: Int = 0, goal: Int = 0, text: String = "", flag: Bool = false) {
        self.minutes = minutes; self.done = done; self.goal = goal; self.text = text; self.flag = flag
    }
}

/// 设置页里一种规则那一组的文字
public struct SettingsText {
    public var enableTitle: () -> String = { "" }
    public var enableDetail: () -> String = { "" }
    public var intervalLabel: () -> String = { "" }
    /// 这一组里的快捷键行：快捷键 id、标题、动作
    public var shortcut: (id: String, title: () -> String, action: ShortcutAction)?
    public init(enableTitle: @escaping () -> String = { "" }, enableDetail: @escaping () -> String = { "" }, intervalLabel: @escaping () -> String = { "" },
                shortcut: (id: String, title: () -> String, action: ShortcutAction)? = nil) {
        self.enableTitle = enableTitle; self.enableDetail = enableDetail; self.intervalLabel = intervalLabel; self.shortcut = shortcut
    }
}

/// 一种规则的全部声明
public struct ReminderKindSpec {
    /// 通知上的一个按钮，以及点它之后「打卡」记什么
    public struct Button {
        public let id: String
        public let title: () -> String
        public let result: Result
        public enum Result: Equatable, Sendable { case done, snooze, skipToday }
        /// 0.37.0：点这个按钮除了记账，还要执行命令表里的一条命令（会前提醒的「入会」）
        public let commandID: String?
        public init(id: String, title: @escaping () -> String, result: Result, commandID: String? = nil) { self.id = id; self.title = title; self.result = result; self.commandID = commandID }
    }

    public var kind: ReminderKind
    public var priority: Int
    public var symbol: String
    public var title: () -> String
    public var timing: RuleTiming
    public var disturb: DisturbClass
    /// 这种规则单独一条通知的类别与按钮
    public var category: ReminderNotice.Category
    public var buttons: [Button]
    /// 并入合并通知时，这种规则的「完成」按钮（id 在合并通知里要和别的规则不同）；nil = 合并通知里没有它的完成按钮
    public var mergedDoneButton: Button?
    /// 并入合并通知时的一小句（没有登记专门的合并文案时，把各规则的小句拼起来）
    public var mergedLine: () -> String
    /// 新建时的默认规则（默认关）
    public var defaults: ReminderRule
    public var usesRest: Bool
    public var usesGoal: Bool
    /// 设置页里有没有这一种规则自己的一组（内置的喝水、久坐有；没有界面的规则没有）
    public var hasSettingsGroup: Bool
    /// 设置页这一组里的文字：开关的标题 / 说明、间隔那一行的标题；以及（可选）这一组里的快捷键行
    public var settingsText: SettingsText
    /// 今天做完了就不再提（喝水满目标）。参数：规则、今天已完成次数
    public var isComplete: (ReminderRule, Int) -> Bool
    /// 单条通知的标题与正文
    public var notice: (NudgeDetail) -> (title: String, body: String)
    /// 0.37.0：规则属于哪个小工具。没加载那个小工具，这条规则就不跑（倒数日、会前提醒的规则不依赖「健康提醒」）
    public var plugin: ToolPlugin
    /// 0.37.0：空闲够久清零时要不要记一次「自然休息」（久坐记；护眼只清零不记，免得同一次离开记两回）
    public var countsNaturalRest: Bool
    /// 0.37.0：设置里这条规则能选的形式（空 = 不给选，只有通知）
    public var formChoices: [NudgeForm]
    /// 0.37.0：间隔那一栏的取值范围（nil = 默认 15～240 分钟；会前提醒是 1～30）
    public var intervalRange: ClosedRange<Int>?
    /// 0.37.0：有「看远处多少秒」这一栏（护眼）
    public var usesBreakSeconds: Bool
    /// 0.37.0：通知类别随这一次提醒的事实而变（会前提醒：有入会链接用带「入会」按钮的类别）
    public var noticeCategory: ((NudgeDetail) -> ReminderNotice.Category)?
    /// 0.37.0：除了 `category` 以外，这种规则还会用到的通知类别和它们的按钮（`noticeCategory` 选出来的那些）
    public var extraCategories: [(category: ReminderNotice.Category, buttons: [Button])]

    public init(kind: ReminderKind, priority: Int, symbol: String, title: @escaping () -> String, timing: RuleTiming, disturb: DisturbClass = .ambient,
                category: ReminderNotice.Category, buttons: [Button], mergedDoneButton: Button? = nil, mergedLine: @escaping () -> String = { "" },
                defaults: ReminderRule, usesRest: Bool = false, usesGoal: Bool = false, hasSettingsGroup: Bool = false, settingsText: SettingsText = SettingsText(),
                isComplete: @escaping (ReminderRule, Int) -> Bool = { _, _ in false },
                notice: @escaping (NudgeDetail) -> (title: String, body: String),
                plugin: ToolPlugin = .health, countsNaturalRest: Bool = true, formChoices: [NudgeForm] = [], intervalRange: ClosedRange<Int>? = nil,
                usesBreakSeconds: Bool = false, noticeCategory: ((NudgeDetail) -> ReminderNotice.Category)? = nil,
                extraCategories: [(category: ReminderNotice.Category, buttons: [Button])] = []) {
        self.kind = kind; self.priority = priority; self.symbol = symbol; self.title = title; self.timing = timing; self.disturb = disturb
        self.category = category; self.buttons = buttons; self.mergedDoneButton = mergedDoneButton; self.mergedLine = mergedLine
        self.defaults = defaults; self.usesRest = usesRest; self.usesGoal = usesGoal; self.hasSettingsGroup = hasSettingsGroup; self.settingsText = settingsText; self.isComplete = isComplete; self.notice = notice
        self.plugin = plugin; self.countsNaturalRest = countsNaturalRest; self.formChoices = formChoices; self.intervalRange = intervalRange
        self.usesBreakSeconds = usesBreakSeconds; self.noticeCategory = noticeCategory; self.extraCategories = extraCategories
    }

    /// 标准三按钮：完成 / 10 分钟后 / 今天不提醒
    public static func standardButtons(done: @escaping () -> String) -> [Button] {
        [Button(id: "done", title: done, result: .done), Button(id: "snooze", title: { L("10 分钟后") }, result: .snooze), Button(id: "skip", title: { L("今天不提醒") }, result: .skipToday)]
    }
}

/// 几种规则同时到点时合成一条通知：用哪个类别、正文写什么。没登记的组合按各规则的小句拼，类别自动生成
public struct ReminderMergeSpec {
    public var kinds: Set<String>
    public var category: ReminderNotice.Category
    public var body: () -> String
    public init(kinds: Set<String>, category: ReminderNotice.Category, body: @escaping () -> String) { self.kinds = kinds; self.category = category; self.body = body }
}

/// 一类通知的描述：有哪些按钮、点了之后落到哪里
public struct ReminderCategorySpec {
    /// 点按钮之后的去向
    public enum Action: Equatable, Sendable {
        /// 记账：对「这条通知涉及的全部规则」/「某一种规则」
        case checkIn(ReminderKindSpec.Button.Result, kind: String?)
        case retune(Bool)
        case laterAcknowledge, laterSnooze
        /// 0.37.0：记账（对这条通知涉及的规则记「完成」）并执行命令表里的一条命令
        case checkInAndRun(commandID: String)
    }
    public struct Item {
        public let button: ReminderNotice.Button
        public let action: Action
    }
    public var category: ReminderNotice.Category
    public var disturb: DisturbClass
    public var items: (_ retuneMinutes: Int) -> [Item]
}

/// 规则注册表。共享的一份装着内置规则；单测用自己的实例
public final class ReminderKindRegistry: @unchecked Sendable {
    /// 内置规则。新规则：写好自己的 spec，在这里加一行
    public static let shared = ReminderKindRegistry(specs: [WaterRule.spec, SitRule.spec, EyeRule.spec, OffworkRule.offwork, OffworkRule.lunch, MeetingNudgeRule.spec, CountdownDayRule.spec], merges: [SitRule.mergeWithWater])

    private let lock = NSLock()
    private var specList: [ReminderKindSpec]
    private var mergeList: [ReminderMergeSpec]
    private var dynamicMerges: [String: ReminderMergeSpec] = [:]

    public init(specs: [ReminderKindSpec] = [], merges: [ReminderMergeSpec] = []) {
        specList = specs; mergeList = merges
    }

    public func register(_ spec: ReminderKindSpec) {
        lock.lock(); defer { lock.unlock() }
        specList.removeAll { $0.kind == spec.kind }
        specList.append(spec)
    }
    public func register(merge: ReminderMergeSpec) {
        lock.lock(); defer { lock.unlock() }
        mergeList.removeAll { $0.kinds == merge.kinds }
        mergeList.append(merge)
    }

    public var specs: [ReminderKindSpec] { lock.lock(); defer { lock.unlock() }; return specList }
    public var kinds: [ReminderKind] { specs.map(\.kind) }
    public func spec(_ kind: ReminderKind) -> ReminderKindSpec? { spec(forID: kind.rawValue) }
    public func spec(forID id: String) -> ReminderKindSpec? { specs.first { $0.kind.rawValue == id } }

    // MARK: 合并

    /// 这几种规则同时到点时的合并描述（kinds 按优先级从高到低）
    public func mergeSpec(for kinds: [ReminderKind]) -> ReminderMergeSpec {
        let ids = Set(kinds.map(\.rawValue))
        lock.lock(); defer { lock.unlock() }
        if let m = mergeList.first(where: { $0.kinds == ids }) { return m }
        let key = kinds.map(\.rawValue).joined(separator: "+")
        if let m = dynamicMerges[key] { return m }
        let parts = kinds.compactMap { k in specList.first { $0.kind == k } }
        let m = ReminderMergeSpec(kinds: ids, category: .init(rawValue: "zapthen.merged." + key), body: { parts.map { $0.mergedLine() }.filter { !$0.isEmpty }.joined(separator: " · ") })
        dynamicMerges[key] = m
        return m
    }

    // MARK: 通知类别

    /// 全部通知类别（含自动生成的合并类别）
    public func categorySpecs() -> [ReminderCategorySpec] {
        var out: [ReminderCategorySpec] = []
        for s in specs {
            out.append(ReminderCategorySpec(category: s.category, disturb: s.disturb, items: { _ in
                s.buttons.map { b in .init(button: .init(id: b.id, title: b.title()), action: b.commandID.map { .checkInAndRun(commandID: $0) } ?? .checkIn(b.result, kind: nil)) }
            }))
        }
        for s in specs {
            for extra in s.extraCategories {
                out.append(ReminderCategorySpec(category: extra.category, disturb: s.disturb, items: { _ in
                    extra.buttons.map { b in .init(button: .init(id: b.id, title: b.title()), action: b.commandID.map { .checkInAndRun(commandID: $0) } ?? .checkIn(b.result, kind: nil)) }
                }))
            }
        }
        lock.lock(); let merges = mergeList + Array(dynamicMerges.values); lock.unlock()
        for m in merges { out.append(mergedCategory(m)) }
        out.append(ReminderCategorySpec(category: .later, disturb: .userSet, items: { _ in [
            .init(button: .init(id: "ok", title: L("知道了")), action: .laterAcknowledge),
            .init(button: .init(id: "snooze", title: L("10 分钟后")), action: .laterSnooze)] }))
        out.append(ReminderCategorySpec(category: .retune, disturb: .ambient, items: { m in [
            .init(button: .init(id: "yes", title: L("改成每 %lld 分钟", m)), action: .retune(true)),
            .init(button: .init(id: "no", title: L("不用")), action: .retune(false))] }))
        return out
    }

    private func mergedCategory(_ m: ReminderMergeSpec) -> ReminderCategorySpec {
        let parts = specs.filter { m.kinds.contains($0.kind.rawValue) }.sorted { $0.priority > $1.priority }
        let disturb: DisturbClass = parts.contains { $0.disturb == .ambient } ? .ambient : (parts.first?.disturb ?? .ambient)
        return ReminderCategorySpec(category: m.category, disturb: disturb, items: { _ in
            var items: [ReminderCategorySpec.Item] = parts.compactMap { p in
                p.mergedDoneButton.map { .init(button: .init(id: $0.id, title: $0.title()), action: .checkIn(.done, kind: p.kind.rawValue)) }
            }
            items.append(.init(button: .init(id: "snooze", title: L("10 分钟后")), action: .checkIn(.snooze, kind: nil)))
            items.append(.init(button: .init(id: "skip", title: L("今天不提醒")), action: .checkIn(.skipToday, kind: nil)))
            return items
        })
    }

    public func categorySpec(_ c: ReminderNotice.Category) -> ReminderCategorySpec? { categorySpecs().first { $0.category == c } }
    public var categories: [ReminderNotice.Category] { categorySpecs().map(\.category) }
}
