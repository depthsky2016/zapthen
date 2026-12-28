import Foundation
import CoreGraphics

// 0.55.0 菜单栏收纳：菜单栏多一条细线，用户按住 ⌘ 把不常用的图标拖到线左边，点一下把线撑开，左边的图标就进了系统自带的 «。
// macOS 27 的菜单栏是 MenuBarAgent 一个窗口，图标不再各有窗口，第三方没有公开接口重排或隐藏别家图标；这里只改自己这条线的宽度，
// 不要屏幕录制权限。平时只动这条线；设置页里拖图标换组时才合成一次 ⌘ 拖动（MenuBarIconMover）。实测见 docs/research/2026-11-07-菜单栏收纳-可行性.md。

public enum MenuBarTidy {
    public static let toggleCommandID = "menuBarTidy.toggle"
    public static let collapsedKey = "menuBarTidyCollapsed"
    /// 上次找到的刚好宽度，下次收起先试它
    public static let goodWidthKey = "menuBarTidyGoodWidth"
    public static let autoSecondsKey = "menuBarTidyAutoSeconds"
    public static let defaultAutoSeconds = 30
    public static let autoChoices = [0, 10, 30, 60]
    /// 面板口令（匹配数据，不是界面文案）
    public static let panelKeywords = ["收起菜单栏图标", "放出菜单栏图标", "收起菜单栏", "放出菜单栏", "收纳菜单栏", "隐藏菜单栏图标", "hide menu bar icons", "show menu bar icons"]

    public static let dividerName = "zapthen.tidy.divider"
    /// 0.64.0 名单制的 « / »。放在所有能收的图标右边（紧挨控制中心）：菜单栏靠右对齐，图标出现只会把它左边的往左推，
    /// 所以 « 右边永远只有不会变的时钟和控制中心，收放时它自己不动，图标全部从它左边展开。
    /// 0.63.0 沿用细线的位置（藏起组和显示组之间），藏起的图标只要有一个排在它右边，点开时右半边就跟着变宽（Air 截图）；
    /// 想靠挪别人的图标来保证顺序，模拟拖动已不可用。挪不了别人，就把自己放到最右
    public static let toggleName = "zapthen.tidy.toggle"
    public static let togglePosition = 1.0
    /// 填充段：细线右边紧挨着的一段空白，只在一条细线撑不够时才出现
    public static let fillerName = "zapthen.tidy.filler"
    /// 自己的 «：无刘海屏上紧挨填充段右边的小图标，点它放出
    public static let chevronName = "zapthen.tidy.chevron"
    /// 填充段、« 上次紧挨细线时的位置数（系统删项会清掉同名位置键，自己记）
    public static let fillerValueKey = "menuBarTidyFillerValue"
    public static let chevronValueKey = "menuBarTidyChevronValue"
    public static let mainName = "zapthen.main"
    public static let timerName = "zapthen.timer"
    public static let keepAwakeName = "zapthen.keepAwake"
    public static let readoutName = "zapthen.readout"

    /// 系统记录菜单栏项位置的键；数值越小越靠右。Zapthen 自己的项都比细线小，收起时不会被一起收走
    public static func positionKey(_ name: String) -> String { "NSStatusItem Preferred Position \(name)" }
    public static func defaultPosition(_ name: String) -> Double {
        switch name {
        case dividerName: return 200
        case mainName: return 120
        default: return 140
        }
    }

    /// 新建填充段、« 时先试的位置：比左边那项小一丝（同一刻建的项按数紧挨，2026-11-11 探针 200 / 199.5 / 199）
    public static let helperStep = 1.0 / 1024
    public static func helperPosition(divider: Double, chevron: Bool) -> Double { divider - helperStep * (chevron ? 2 : 1) }

    /// 0.58.7～0.58.10 摆位留下的状态：按种子试出来的名字、序号、记下的位置（有的比细线还大，重建会落到细线左边）、无刘海屏的宽度基准
    public static func dropStaleState(_ d: UserDefaults = .standard, keep: String? = nil) {
        let stalePrefixes = ["menuBarTidySavedPosition ", positionKey(fillerName) + ".", positionKey(chevronName) + "."]
        let staleKeys: Set<String> = ["menuBarTidyFillerName", "menuBarTidyFillerSerial", "menuBarTidyChevronName", "menuBarTidyChevronSerial", "menuBarTidyGoodBase"]
        let kept = keep.map(positionKey)     // 0.62.0：常驻填充段的位置键要留着，系统靠它记用户摆在哪
        for key in d.dictionaryRepresentation().keys where key != kept && (staleKeys.contains(key) || stalePrefixes.contains(where: { key.hasPrefix($0) })) {
            d.removeObject(forKey: key)
        }
    }

    /// 只在没有记录时写默认位置：用户拖过之后以用户的为准
    public static func seedPosition(_ name: String, defaults: UserDefaults = .standard) {
        let key = positionKey(name)
        if defaults.object(forKey: key) == nil { defaults.set(defaultPosition(name), forKey: key) }
    }

    /// 主图标收着时退出，系统会清掉它的位置记录；收起时另存的那份在下次启动时补回去，用户自己摆的位置不丢
    public static let mainPositionKey = "menuBarTidyMainPosition"
    public static func restoreMainPosition(_ d: UserDefaults = .standard) {
        let key = positionKey(mainName)
        if d.object(forKey: key) == nil, let saved = d.object(forKey: mainPositionKey) { d.set(saved, forKey: key) }
    }

    public static func autoSeconds(defaults: UserDefaults = .standard) -> Int {
        guard defaults.object(forKey: autoSecondsKey) != nil else { return defaultAutoSeconds }
        return max(0, defaults.integer(forKey: autoSecondsKey))
    }
}

/// 细线撑开的宽度。一步设成超大值在 macOS 27.2 上什么都挤不走（实测 2400），要控制在菜单栏放得下的范围内，并分两步撑开
public enum MenuBarTidyLayout {
    public static let dividerWidth: CGFloat = 12
    public static let firstStepWidth: CGFloat = 60
    private static let minCollapsedWidth: CGFloat = 120
    /// 比可用宽度再多一点：细线自己也要进 «，« 才会紧贴右边的图标。留在菜单栏上会隔出一大段空白（2026-11-07 作者 否掉）
    private static let evictMargin: CGFloat = 40
    /// macOS 26 及更早没有系统 «，靠把图标推出屏幕，宽度要超过屏幕
    private static let legacyCollapsedWidth: CGFloat = 4000

    /// 有刘海：只算刘海右边，前台 App 菜单长短不影响（2026-11-07 实测 Edge / Claude / 访达在前台结果一样）。
    /// 无刘海：从前台 App 菜单尽头算起，读不到按屏宽 35% 估。
    /// 宽度窗口很窄：可用宽度 +1 ～ +55 之间才对；不够宽左边会留图标，再宽 « 会消失（实测 +54 好、+74 消失）。
    /// 这里只给第一次的估算，收起后按系统结果二分找刚好的宽度，见 `classify` / `bisect`
    public static func collapsedWidth(itemMaxX: CGFloat, screenMinX: CGFloat, screenWidth: CGFloat, notch: ClosedRange<CGFloat>?, menuEndX: CGFloat?, osMajor: Int) -> CGFloat {
        guard osMajor >= 27 else { return legacyCollapsedWidth }
        let screenMaxX = screenMinX + screenWidth
        let left = notch?.upperBound ?? min(max(menuEndX ?? (screenMinX + screenWidth * 0.35), screenMinX), screenMaxX)
        let total = max(0, screenMaxX - left)
        // 细线已经进了 « 时读到的位置不可信，退回整段可用宽度
        let inScreen = itemMaxX > left && itemMaxX <= screenMaxX
        let need = inScreen ? itemMaxX - left : total
        return min(max(need + evictMargin, minCollapsedWidth), max(total, minCollapsedWidth))
    }

    /// 宽度对不对只看系统给的两个结果，不靠读细线的位置（进了 « 位置就读不准，0.58.1 / 0.58.2 两次栽在这）。
    /// 2026-11-07 实测：太窄 = 细线还在菜单栏上看得见；刚好 = 细线进了 «、« 在；太宽 = « 不见了。只随宽度变，没有滞回
    public enum Fit: Equatable { case good, tooNarrow, tooWide }

    /// 2026-11-10 补第三个结果：无刘海屏（实测 1800 宽）上太宽时细线不会消失，而是左端顶住、右端压到右边图标上，
    /// 看起来和「太窄」一样（细线可见、没有 «），以前被当成太窄一路加宽到上界卡死。右端越过原位就是太宽
    public static func classify(overflowShown: Bool, dividerVisible: Bool, pushedRight: Bool = false) -> Fit {
        if !dividerVisible { return overflowShown ? .good : .tooWide }
        return pushedRight && !overflowShown ? .tooWide : .tooNarrow
    }

    /// 细线右端是否越过了它缩成细线时的原位（`anchor`）。没量到原位时不判
    public static func pushedRight(maxX: CGFloat, anchor: CGFloat?) -> Bool {
        guard let anchor else { return false }
        return maxX > anchor + 3
    }

    /// 二分找刚好的宽度。返回下一个宽度和新的上下界；区间小于 4 时返回 nil（找不到，停下）
    public static func bisect(width: CGFloat, fit: Fit, lo: CGFloat, hi: CGFloat) -> (next: CGFloat, lo: CGFloat, hi: CGFloat)? {
        var lo = lo, hi = hi
        switch fit {
        case .good: return nil
        case .tooNarrow: lo = max(lo, width)
        case .tooWide: hi = min(hi, width)
        }
        if fit == .tooNarrow, width >= hi { hi = width * 1.5 }     // 上界给小了，往外放
        guard hi - lo >= 4 else { return nil }
        return ((lo + hi) / 2, lo, hi)
    }

    /// 单个菜单栏项的宽度上限。2026-11-10 实测（1800 宽）：项的窗口超过屏宽一半（长度 890）系统就不给它排位，图标全部回来。留 16 余量
    public static func itemCap(screenWidth: CGFloat) -> CGFloat {
        max(minCollapsedWidth, (screenWidth / 2).rounded(.down) - 16)
    }

    /// 辅助项落在哪：要紧挨左边那项的右边。读到的左边缘 ≤ 0 是进了隐藏区（2026-11-11 探针），说明数太大、排得太靠左
    public enum Landing: Equatable { case adjacent, tooFarLeft, tooFarRight }
    public static func landing(leftMaxX: CGFloat, itemMinX: CGFloat) -> Landing {
        if itemMinX <= 0 || itemMinX < leftMaxX - 2 { return .tooFarLeft }
        return itemMinX - leftMaxX <= 6 ? .adjacent : .tooFarRight
    }

    /// 按落点二分位置数（数越大越靠左）。系统把数映到当前排布上，映法读不到，只能看落点（2026-11-11：别家图标的数事后会变，
    /// 199～201 全落在紧挨细线的微信右边）。区间小于 1/64 还没对上就停
    public static func nextPosition(value: Double, landing: Landing, lo: Double, hi: Double) -> (next: Double, lo: Double, hi: Double)? {
        var lo = lo, hi = hi
        switch landing {
        case .adjacent: return nil
        case .tooFarLeft: hi = min(hi, value)
        case .tooFarRight: lo = max(lo, value)
        }
        guard hi - lo >= 1.0 / 64 else { return nil }
        return ((lo + hi) / 2, lo, hi)
    }
    /// 二分的初始区间：左边那项记的数上下各这么多
    public static let positionSearchSpan = 400.0

    /// 无刘海屏的收法（2026-11-10 18:3x 开发机 1800 宽探针）：细线和填充段都取单项上限，不再按前台菜单长短算宽度。系统只会给两种结果，各自在很宽的范围里稳定：
    /// 空处放得下填充段 → 细线和左边图标进隐藏区、系统 « 不出现，自己的 « 紧贴图标；放不下 → 填充段也进隐藏区，系统 « 紧贴图标，这时把自己的 « 收成 0。
    /// 以前按菜单尽头算填充宽度、放不下就退回二分找「刚好」，那个窗口只有几点宽、每换一次 App 都变（Air 18:19 日志 928～934 找不到），收纳时好时坏
    public enum StealthStep: Equatable { case keep, hideChevron, showChevron }
    public static func stealthStep(overflowShown: Bool, fillerVisible: Bool, chevronShown: Bool) -> StealthStep {
        if chevronShown { return overflowShown && !fillerVisible ? .hideChevron : .keep }      // « 在空白左边（超宽屏）绕不开，两个 « 都能点
        return overflowShown ? .keep : .showChevron       // 收掉自己的 « 后空出的位置刚好让填充段放下了：换回自己的 «，填充段缩一点免得来回翻
    }
    /// 换回自己的 « 时填充段缩的量（比 « 的槽位大）
    public static let stealthShrink: CGFloat = 40

    public static func steps(target: CGFloat) -> [CGFloat] {
        target > firstStepWidth ? [firstStepWidth, target] : [target]
    }
}

/// 0.60.0 收着的时候出了岔子怎么办。此前各处只写日志、原地重试，一次误判会一直错下去（2026-11-16：屏幕唤醒瞬间把刘海屏当成无刘海屏，
/// 之后三小时报了 195 次「撑满后细线还看得见」，« 来回翻）。规则：同一回合连续两次不对就从头重收一次；重收两次还不对就把图标全放出、停在那，
/// 等用户再点或屏幕真的变了。任何岔子都落到一个用户看着正常的状态，不留在半截。
public struct MenuBarTidyWatchdog: Equatable, Sendable {
    /// rawValue 是遥测 `menubar_tidy.reason` 的取值
    public enum Trouble: String, Sendable, CaseIterable {
        /// 收法和屏幕对不上（刘海屏用了撑满，或反过来）
        case mode
        /// 撑满后细线还露在菜单栏上
        case lineVisible = "line_visible"
        /// 找不到刚好的宽度
        case width
        /// 收着，但菜单栏上没有任何一个 « 可点（自己的 « 落进了隐藏区，系统的 « 也没出现）
        case noChevron = "no_chevron"
        /// 0.63.0：系统开关没生效（接口变了或系统拒绝）
        case native
    }
    public enum Verdict: Equatable, Sendable { case ignore, heal, giveUp }
    public static let maxHeals = 2
    /// 稳定这么久之后，以前重收过的次数不再算
    public static let forgetAfter: TimeInterval = 600

    public private(set) var strikes = 0
    public private(set) var heals = 0
    private var lastHeal: Date?

    public init() {}

    public mutating func note(_ trouble: Trouble, at now: Date) -> Verdict {
        strikes += 1
        // 收法对不上不用等第二次：再等只是在错的收法里多待一会儿
        guard trouble == .mode || strikes >= 2 else { return .ignore }
        strikes = 0
        guard heals < Self.maxHeals else { return .giveUp }
        heals += 1
        lastHeal = now
        return .heal
    }

    /// 复查时一切正常
    public mutating func healthy(at now: Date) {
        strikes = 0
        if let lastHeal, now.timeIntervalSince(lastHeal) > Self.forgetAfter { heals = 0; self.lastHeal = nil }
    }

    /// 用户自己点了收起 / 放出，或屏幕真的换了：从头算
    public mutating func reset() { self = MenuBarTidyWatchdog() }
}
