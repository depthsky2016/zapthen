import Foundation

// 0.29.0（卡 29）：新功能认知的本机状态。全部存在 UserDefaults，不上传；纯逻辑，时钟与 defaults 都可注入，单测直接测。
// - 已看过的版本、升级前的版本（给「新」标记和场景提示划线）、面板打开次数
// - 场景提示：每个功能只提一次，全局每天最多一次；「提示我新功能」总开关
// - 新装第一周的「试试」轮换：每天最多一条，用过的能力不再提
// - 用过哪些能力（本机记录，用过就不再提示）、新装三步的完成情况

extension Notification.Name {
    /// 新功能状态变了（看过了、用过了、三步有进展）：设置页、开始卡据此刷新
    public static let zapthenFeatureProgress = Notification.Name("zapthenFeatureProgress")
}

public struct WhatsNewState {
    // 键
    static let launchedKey = "whatsNew.launched"
    static let seenKey = "whatsNew.seen"
    static let baseKey = "whatsNew.base"
    static let upgradedAtKey = "whatsNew.upgradedAt"
    static let freshKey = "whatsNew.fresh"
    static let installedAtKey = "whatsNew.installedAt"
    static let opensKey = "whatsNew.opens"
    public static let tipsEnabledKey = "whatsNew.tipsEnabled"
    static let tipShownKey = "whatsNew.tipShown"
    static let tipDayKey = "whatsNew.tipLastDay"
    static let triedKey = "whatsNew.tried"
    static let usedKey = "whatsNew.used"
    static let markSeenKey = "whatsNew.markSeen"
    static let tryDayKey = "whatsNew.tryDay"
    static let tryIDKey = "whatsNew.tryID"
    static let tryShownKey = "whatsNew.tryShown"
    static let screenshotAtKey = "whatsNew.screenshotAt"

    /// 新装后多久内显示「试试」
    public static let tryWindow: TimeInterval = 7 * 86_400
    /// 「新」标记最多挂多久
    public static let markWindow: TimeInterval = 14 * 86_400
    /// 打开面板几次后「这次更新」自动消失
    public static let autoDismissOpens = 3
    /// 系统截图界面出现后多久内，下一次打开面板可以提示
    public static let screenshotWindow: TimeInterval = 600
    /// 没有版本记录的老用户，按公开版本 0.16.0 之后算
    public static let legacyFloor = "0.16.0"

    public let defaults: UserDefaults
    public let current: String
    private let now: () -> Date

    public init(defaults: UserDefaults = .standard, current: String, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults; self.current = current; self.now = now
    }

    // MARK: 启动

    /// 每次启动调用一次（要在遥测刷新「上次版本」之前）。
    /// - 新装：已看过的版本记成当前版本，不显示「这次更新」，开始一周的「试试」
    /// - 升级：记下升级前的版本，「这次更新」等用户看过为止；跨了几个版本就合并
    public func bootstrap(lastVersion: String?, existingUser: Bool) {
        let cur = current
        if defaults.string(forKey: Self.launchedKey) == nil {
            if existingUser {
                let last = lastVersion ?? Self.legacyFloor
                defaults.set(last, forKey: Self.launchedKey)
                if defaults.string(forKey: Self.seenKey) == nil { defaults.set(last, forKey: Self.seenKey) }
                defaults.set(false, forKey: Self.freshKey)
            } else {
                defaults.set(cur, forKey: Self.launchedKey)
                defaults.set(cur, forKey: Self.seenKey)
                defaults.set(cur, forKey: Self.baseKey)
                defaults.set(true, forKey: Self.freshKey)
                defaults.set(now().timeIntervalSince1970, forKey: Self.installedAtKey)
                return
            }
        }
        let launched = defaults.string(forKey: Self.launchedKey) ?? cur
        if AppVersion.less(launched, cur) {
            defaults.set(launched, forKey: Self.baseKey)
            defaults.set(now().timeIntervalSince1970, forKey: Self.upgradedAtKey)
            defaults.set(0, forKey: Self.opensKey)
            if defaults.string(forKey: Self.seenKey) == nil { defaults.set(launched, forKey: Self.seenKey) }
            defaults.set(cur, forKey: Self.launchedKey)
        }
    }

    /// App 启动时调用（在遥测刷新「上次版本」之前）：按本机已有的痕迹判断是新装还是升级
    @discardableResult
    public static func launch(current: String, defaults: UserDefaults = .standard) -> WhatsNewState {
        let state = WhatsNewState(defaults: defaults, current: current)
        let last = defaults.string(forKey: Telemetry.lastVersionKey)
        let existing = last != nil || defaults.object(forKey: OnboardingState.doneKey) != nil
        state.bootstrap(lastVersion: last, existingUser: existing)
        return state
    }

    public var isFresh: Bool { defaults.bool(forKey: Self.freshKey) }
    public var seenVersion: String { defaults.string(forKey: Self.seenKey) ?? current }
    /// 升级前的版本（新装 = 当前版本）
    public var baseVersion: String { defaults.string(forKey: Self.baseKey) ?? current }

    // MARK: 总开关

    public var tipsEnabled: Bool {
        get { defaults.object(forKey: Self.tipsEnabledKey) == nil ? true : defaults.bool(forKey: Self.tipsEnabledKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.tipsEnabledKey) }
    }

    // MARK: 这次更新

    /// 要在「这次更新」里展示的条目（合并上次看过的版本之后的全部新功能，按重要度取前 5 条）
    public var pendingEntries: [FeatureEntry] {
        isFresh && seenVersion == current ? [] : FeatureManifest.pending(after: seenVersion, upTo: current)
    }

    public var pendingTotal: Int { FeatureManifest.pendingCount(after: seenVersion, upTo: current) }

    /// 有没有「这次更新」可看：新装不显示；升级后到用户看过为止
    public var hasPending: Bool { AppVersion.less(seenVersion, current) && !pendingEntries.isEmpty }

    /// 看过了（点「知道了」、Esc、展开过、或打开面板满 3 次）
    public func markSeen() {
        defaults.set(current, forKey: Self.seenKey)
        NotificationCenter.default.post(name: .zapthenFeatureProgress, object: nil)
    }

    /// 首页「这次更新」行显示了一次面板：到 3 次自动消失。返回是否因此消失了
    @discardableResult
    public func noteBannerOpen() -> Bool {
        guard hasPending else { return false }
        let n = defaults.integer(forKey: Self.opensKey) + 1
        defaults.set(n, forKey: Self.opensKey)
        if n >= Self.autoDismissOpens { markSeen(); return true }
        return false
    }

    // MARK: 试过

    public func hasTried(_ id: String) -> Bool { (defaults.stringArray(forKey: Self.triedKey) ?? []).contains(id) }

    /// 记下试过某个功能；第一次返回 true
    @discardableResult
    public func markTried(_ id: String) -> Bool {
        var list = defaults.stringArray(forKey: Self.triedKey) ?? []
        guard !list.contains(id) else { return false }
        list.append(id)
        defaults.set(list, forKey: Self.triedKey)
        return true
    }

    // MARK: 用过的能力

    public func isUsed(_ k: UsageKey) -> Bool { (defaults.stringArray(forKey: Self.usedKey) ?? []).contains(k.rawValue) }

    @discardableResult
    public func markUsed(_ k: UsageKey) -> Bool {
        var list = defaults.stringArray(forKey: Self.usedKey) ?? []
        guard !list.contains(k.rawValue) else { return false }
        list.append(k.rawValue)
        defaults.set(list, forKey: Self.usedKey)
        return true
    }

    // MARK: 场景提示

    func today() -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: now())
    }

    public func tipShown(_ id: String) -> Bool { (defaults.stringArray(forKey: Self.tipShownKey) ?? []).contains(id) }

    /// 这个场景此刻该不该提示：总开关开着、今天还没提过、这个功能没提过、没用过、对应的小工具没加载（加载了面板里已经有那一行）。
    /// 新装用户任何功能都可以提示；升级用户只提升级后才有的功能。
    public func tipCandidate(_ trigger: TipTrigger, enabledPlugins: Set<ToolPlugin>, entries: [FeatureEntry]? = nil) -> FeatureEntry? {
        guard tipsEnabled, defaults.string(forKey: Self.tipDayKey) != today() else { return nil }
        let base = baseVersion
        return (entries ?? FeatureManifest.all).first { e in
            guard e.trigger == trigger, !tipShown(e.id) else { return false }
            if !isFresh, !AppVersion.less(base, e.version) { return false }
            if let u = e.usage, isUsed(u) { return false }
            if let p = e.triggerPlugin, enabledPlugins.contains(p) { return false }
            return true
        }
    }

    public func recordTipShown(_ id: String) {
        var list = defaults.stringArray(forKey: Self.tipShownKey) ?? []
        if !list.contains(id) { list.append(id) }
        defaults.set(list, forKey: Self.tipShownKey)
        defaults.set(today(), forKey: Self.tipDayKey)
        if FeatureManifest.entry(id)?.trigger == .screenshotKey { defaults.removeObject(forKey: Self.screenshotAtKey) }
    }

    /// 系统截图界面出现了（由 App 层的「应用启动」通知推断，不读任何按键）
    public func noteScreenshotUI() { defaults.set(now().timeIntervalSince1970, forKey: Self.screenshotAtKey) }

    public var screenshotRecentlyPressed: Bool {
        let t = defaults.double(forKey: Self.screenshotAtKey)
        return t > 0 && now().timeIntervalSince1970 - t <= Self.screenshotWindow
    }

    // MARK: 新装第一周「试试」

    /// 今天要显示的那一条：每天最多一条，按没用过的核心能力轮换；用过的能力不再提；过了一周不再出现
    public func tryTip(tips: [TryTip]? = nil) -> TryTip? {
        guard tipsEnabled, isFresh else { return nil }
        let at = defaults.double(forKey: Self.installedAtKey)
        guard at > 0, now().timeIntervalSince1970 - at <= Self.tryWindow else { return nil }
        let list = tips ?? TryTip.all
        let day = today()
        if defaults.string(forKey: Self.tryDayKey) == day, let id = defaults.string(forKey: Self.tryIDKey) {
            guard let t = list.first(where: { $0.id == id }), !isUsed(t.usage) else { return nil }
            return t
        }
        var shown = defaults.stringArray(forKey: Self.tryShownKey) ?? []
        var pool = list.filter { !isUsed($0.usage) }
        if pool.isEmpty { return nil }
        var fresh = pool.filter { !shown.contains($0.id) }
        if fresh.isEmpty { shown = []; fresh = pool }
        pool = fresh
        let pick = pool[0]
        shown.append(pick.id)
        defaults.set(shown, forKey: Self.tryShownKey)
        defaults.set(day, forKey: Self.tryDayKey)
        defaults.set(pick.id, forKey: Self.tryIDKey)
        return pick
    }

    // MARK: 设置里的「新」标记

    private var markEnabled: Bool {
        guard !isFresh else { return false }
        let at = defaults.double(forKey: Self.upgradedAtKey)
        return at > 0 && now().timeIntervalSince1970 - at <= Self.markWindow
    }

    private func marksNew(_ id: String) -> Bool {
        let base = baseVersion
        return FeatureManifest.all.contains { e in
            AppVersion.less(base, e.version) && !AppVersion.less(current, e.version) && e.marks.contains { $0.id == id }
        }
    }

    public func isMarkSeen(_ id: String) -> Bool { (defaults.stringArray(forKey: Self.markSeenKey) ?? []).contains(id) }

    /// 这一行此刻要不要显示「新」：升级后 14 天内、是升级后才有的行、用户还没看过
    public func showsNew(_ id: String) -> Bool { markEnabled && marksNew(id) && !isMarkSeen(id) }

    /// 看过了这一行（滚到可见并停留超过 1 秒）
    public func markViewed(_ id: String) {
        var list = defaults.stringArray(forKey: Self.markSeenKey) ?? []
        guard !list.contains(id) else { return }
        list.append(id)
        defaults.set(list, forKey: Self.markSeenKey)
        NotificationCenter.default.post(name: .zapthenFeatureProgress, object: nil)
    }

    /// 侧栏要打小圆点的页：这一页里还有没看过的「新」行
    public func pagesWithNew() -> Set<SettingsRootView.Page> {
        guard markEnabled else { return [] }
        var out = Set<SettingsRootView.Page>()
        for e in FeatureManifest.all where AppVersion.less(baseVersion, e.version) && !AppVersion.less(current, e.version) {
            for m in e.marks where !isMarkSeen(m.id) { out.insert(m.page) }
        }
        return out
    }
}

// MARK: 首页的一行提示

/// 随手面板首页多出来的一行：这次更新 / 场景提示 / 新装第一周的「试试」。占首页 6 行的预算，同一次最多一行
public struct HomeBanner: Equatable, Sendable {
    public enum Kind: String, Sendable { case news, tip, tryIt }
    public let kind: Kind
    /// 功能 id（试试行是 TryTip 的 id）
    public let featureID: String
    public let text: String
    public let tryAction: FeatureTry

    public var title: String {
        switch kind {
        case .news: L("新：%@", text)
        case .tip: L("提示：%@", text)
        case .tryIt: L("试试：%@", text)
        }
    }

    public var actionName: String {
        switch kind {
        case .news: L("查看")
        case .tip: tryAction.buttonLabel ?? L("知道了")
        case .tryIt: tryAction.buttonLabel ?? L("看看")
        }
    }

    public var symbol: String { kind == .tryIt ? "lightbulb" : "sparkles" }
}

/// 打开面板这一刻能触发场景提示的情形（由 App 层按本次面板的输入填）
public struct BannerContext: Sendable {
    public var finderPDF = false
    public var finderImage = false
    public var clipboardImage = false
    public var enabledPlugins: Set<ToolPlugin> = []
    /// 0.32.0：不在输入框里按住右键叫出面板，且剪贴板里有刚复制的东西
    public var clipNoInput = false
    /// 0.32.0：「剪贴板」已经固定在常驻快捷方式里（已固定的不再建议）
    public var clipPinned = false
    public init(finderPDF: Bool = false, finderImage: Bool = false, clipboardImage: Bool = false, enabledPlugins: Set<ToolPlugin> = [],
                clipNoInput: Bool = false, clipPinned: Bool = false) {
        self.finderPDF = finderPDF; self.finderImage = finderImage; self.clipboardImage = clipboardImage; self.enabledPlugins = enabledPlugins
        self.clipNoInput = clipNoInput; self.clipPinned = clipPinned
    }
}

extension WhatsNewState {
    /// 这次打开面板要不要多一行，是哪一行。优先级：场景提示 > 这次更新 > 新装第一周的试试。选中即记账（提示记「已提过」，试试记「今天的那一条」）
    public func pickBanner(_ ctx: BannerContext) -> HomeBanner? {
        guard tipsEnabled else { return nil }
        var triggers: [TipTrigger] = []
        if ctx.finderPDF { triggers.append(.finderPDF) }
        if ctx.finderImage { triggers.append(.finderImage) }
        if ctx.clipboardImage { triggers.append(.clipboardImage) }
        if ctx.clipNoInput { triggers.append(.clipNoInput) }
        if screenshotRecentlyPressed { triggers.append(.screenshotKey) }
        for t in triggers {
            // 已经固定了「剪贴板」就不再建议固定
            let entries = FeatureManifest.all.filter { !(ctx.clipPinned && $0.id == FeatureManifest.pinClipTipID) }
            if let e = tipCandidate(t, enabledPlugins: ctx.enabledPlugins, entries: entries) {
                recordTipShown(e.id)
                return HomeBanner(kind: .tip, featureID: e.id, text: e.text, tryAction: e.tryAction)
            }
        }
        if hasPending {
            let top = leadText()
            return HomeBanner(kind: .news, featureID: top.id, text: top.text, tryAction: .none)
        }
        if let t = tryTip() {
            return HomeBanner(kind: .tryIt, featureID: t.id, text: t.text, tryAction: t.tryAction)
        }
        return nil
    }

    /// 首页行上写的那一条：有启动时清掉的保留键就放它（用户可见的修正），否则取最重要的一条
    func leadText() -> (id: String, text: String) {
        if let fix = ReservedFixStore(defaults: defaults).all().first {
            return ("reserved-fix", L("已停用会挡住「%@」的快捷键 %@", fix.name, fix.display))
        }
        let top = pendingEntries.first
        return (top?.id ?? "list", top?.text ?? "")
    }
}

// MARK: 用到了：本机记账 + 自然试用

/// 从已有的遥测事件里认出「用过某类能力」。只在本机记账（不管遥测开没开）；自然用到了本次更新的功能，也算试过
public struct FeatureUse {
    let defaults: UserDefaults

    public init(defaults: UserDefaults) { self.defaults = defaults }

    static func key(for e: TelemetryEvent) -> UsageKey? {
        switch e {
        case .panelSearch(_, let kind, _, _, _): return kind == .calc ? .calc : nil
        case .toolUse(let tool, let via, _):
            if tool == .fx { return .fx }
            return via == .window ? .toolsWindow : (tool == .calc ? .calc : nil)
        case .noteCreate: return .note
        case .screenshotTaken: return .screenshot
        case .ocrRun: return .ocr
        case .fileToolUsed: return .pdf
        case .imageTool: return .imageTool
        case .timerStarted: return .timer
        case .keepAwakeToggled(let on, _): return on ? .keepAwake : nil
        case .webShortcutUsed: return .webShortcut
        case .healthRuleEnabled: return .health
        case .quoteQuery: return .quotes
        case .systemToggle: return .systemSwitch
        case .laterReminder(let action): return action == .created ? .laterReminder : nil
        case .devtoolUsed, .devtoolAction: return .devtool
        case .shortcutEdit(let action, _): return action == .set ? .shortcutEdit : nil
        case .cloudSave(let ok, _, _): return ok ? .cloud : nil
        case .snippetExpand(_, let result): return result == .ok ? .snippet : nil
        case .clipPanelShown: return .clipList
        case .clipSend(let method, _): return method == .merge || method == .drag ? .clipMulti : .clipSend
        case .shelfAdd(let area, _): return area == .temp ? .shelfTemp : .shelfFavorite
        case .shelfOut(let area, _): return area == .favorite ? .shelfFavorite : .shelfTemp
        default: return nil
        }
    }

    /// 返回要补发的遥测事件（自然试用了本次更新的功能）
    func observe(_ e: TelemetryEvent, current: String) -> [TelemetryEvent] {
        if let p = ToolUseLedger.plugin(for: e) { ToolUseLedger(defaults: defaults).record(p) }      // 0.45.0：本机记「每个小工具用过几次」，设置小工具页的能力地图读它
        guard let k = Self.key(for: e) else { return [] }
        let state = WhatsNewState(defaults: defaults, current: current)
        let firstTime = state.markUsed(k)
        // 访达里的文件类用法也算「访达文件」
        if k == .pdf || k == .imageTool { state.markUsed(.finderFile) }
        guard firstTime, !state.isFresh else { return [] }
        let base = state.baseVersion
        var out: [TelemetryEvent] = []
        for f in FeatureManifest.all where f.usage == k && AppVersion.less(base, f.version) && !AppVersion.less(current, f.version) {
            if state.markTried(f.id) { out.append(.whatsNew(action: .tried, id: f.id)) }
        }
        if !out.isEmpty || firstTime { NotificationCenter.default.post(name: .zapthenFeatureProgress, object: nil) }
        return out
    }
}

// MARK: 新装三步

public enum OnboardingStep: String, CaseIterable, Sendable {
    /// 选中一段字，小条出现过
    case bar
    /// 叫出过随手面板
    case panel
    /// 叫出过粘贴列表
    case clip
}

/// 新装三步的完成情况：每一步要真的做成一次才打勾（「帮我演示」不算）
public struct OnboardingProgress {
    static let key = "onboarding.steps"
    let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public var done: Set<OnboardingStep> { Set((defaults.stringArray(forKey: Self.key) ?? []).compactMap(OnboardingStep.init(rawValue:))) }
    public var allDone: Bool { done.count == OnboardingStep.allCases.count }

    /// 记下做成了一步；第一次返回 true（同时发 `onboarding_step` 遥测）
    @discardableResult
    public func mark(_ step: OnboardingStep) -> Bool {
        var list = defaults.stringArray(forKey: Self.key) ?? []
        guard !list.contains(step.rawValue) else { return false }
        list.append(step.rawValue)
        defaults.set(list, forKey: Self.key)
        Telemetry.shared.track(.onboardingStep(step: step))
        NotificationCenter.default.post(name: .zapthenFeatureProgress, object: nil)
        return true
    }

    public func reset() { defaults.removeObject(forKey: Self.key) }
}
