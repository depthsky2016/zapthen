import Foundation
import AppKit
import Combine

// 卡 18（0.18.0）：设置页重组用到的纯逻辑——三个快捷键互查、搜索引擎、首启卡状态、动作可用性、权限组、本机设备 ID。
// 都不碰系统权限与界面，单测直接测；真实探针由 App 层通过闭包注入。

// MARK: 快捷键互查

public enum HotkeyName: String, CaseIterable, Sendable { case call, panel, clip }

/// 三个全局快捷键（手动呼出 / 随手面板 / 粘贴列表）放在一起比：谁和谁撞了。随手面板关着时不参与。
public struct HotkeySet: Equatable, Sendable {
    public var call: HotKeySpec
    public var panel: HotKeySpec
    public var panelEnabled: Bool
    public var clip: HotKeySpec

    public init(call: HotKeySpec = .default, panel: HotKeySpec = .panelDefault, panelEnabled: Bool = true, clip: HotKeySpec = .clipDefault) {
        self.call = call; self.panel = panel; self.panelEnabled = panelEnabled; self.clip = clip
    }

    public func spec(_ n: HotkeyName) -> HotKeySpec {
        switch n { case .call: call; case .panel: panel; case .clip: clip }
    }

    public mutating func set(_ n: HotkeyName, _ s: HotKeySpec) {
        switch n { case .call: call = s; case .panel: panel = s; case .clip: clip = s }
    }

    /// 和 n 用了同一个组合键的其他快捷键
    public func conflicts(of n: HotkeyName) -> [HotkeyName] {
        HotkeyName.allCases.filter { other in
            other != n && spec(other) == spec(n) && (n != .panel || panelEnabled) && (other != .panel || panelEnabled)
        }
    }

    /// 提示里用的名字
    public static func title(_ n: HotkeyName) -> String {
        switch n { case .call: L("对选中文字直接出动作列表"); case .panel: L("随手面板"); case .clip: L("粘贴列表") }
    }

    /// 冲突行下面的红字；没冲突是 nil
    public func note(for n: HotkeyName) -> String? {
        let c = conflicts(of: n)
        guard !c.isEmpty else { return nil }
        return L("和「%@」用了同一个快捷键，请换一个", ListFormatter.localizedString(byJoining: c.map(Self.title)))
    }
}

extension BarSettings {
    public var hotkeySet: HotkeySet { HotkeySet(call: hotkey, panel: panelHotkey, panelEnabled: panelHotkeyEnabled, clip: clipHotkey) }

    public func setHotkey(_ n: HotkeyName, _ s: HotKeySpec) {
        switch n { case .call: hotkey = s; case .panel: panelHotkey = s; case .clip: clipHotkey = s }
    }
}

// MARK: 搜索引擎

/// 「选中之后 → 搜索用」：面板兜底搜索和内置「搜索」动作用哪一个。
public enum SearchEngine: String, CaseIterable, Sendable {
    case google, bing, baidu, duckduckgo, kagi

    public static let defaultsKey = "searchEngine"

    public var title: String {
        switch self {
        case .google: "Google"
        case .bing: L("必应")
        case .baidu: L("百度")
        case .duckduckgo: "DuckDuckGo"
        case .kagi: "Kagi"
        }
    }

    public func url(_ query: String) -> URL? {
        let base: String, key: String
        switch self {
        case .google: (base, key) = ("https://www.google.com/search", "q")
        case .bing: (base, key) = ("https://www.bing.com/search", "q")
        case .baidu: (base, key) = ("https://www.baidu.com/s", "wd")
        case .duckduckgo: (base, key) = ("https://duckduckgo.com/", "q")
        case .kagi: (base, key) = ("https://kagi.com/search", "q")
        }
        var c = URLComponents(string: base)
        c?.queryItems = [.init(name: key, value: query)]
        if let q = c?.percentEncodedQuery { c?.percentEncodedQuery = q.replacingOccurrences(of: "+", with: "%2B") }
        return c?.url
    }

    /// 界面语言为简体 / 繁体中文时默认必应（国内打不开 Google），其余默认 Google
    public static func defaultEngine(language: String) -> SearchEngine { language.hasPrefix("zh") ? .bing : .google }

    public static func current(_ defaults: UserDefaults = .standard, language: String = Localizer.effectiveLanguage) -> SearchEngine {
        defaults.string(forKey: defaultsKey).flatMap(SearchEngine.init(rawValue:)) ?? defaultEngine(language: language)
    }

    public static func set(_ e: SearchEngine, _ defaults: UserDefaults = .standard) { defaults.set(e.rawValue, forKey: defaultsKey) }
}

// MARK: 首启「开始」卡

/// 「开始」卡是否要显示。`onboardingDone` 为真就不再出现；设置 → 通用 → 关于 →「重新看一遍」或
/// `defaults write dev.local.zapthen onboardingDone -bool NO` 把它放回来。
public enum OnboardingState {
    public static let doneKey = "onboardingDone"

    public static func shouldShow(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: doneKey) == nil ? true : !defaults.bool(forKey: doneKey)
    }

    public static func finish(_ defaults: UserDefaults = .standard) { defaults.set(true, forKey: doneKey) }
    public static func reset(_ defaults: UserDefaults = .standard) { defaults.set(false, forKey: doneKey) }

    /// 升级上来的老用户（已有版本记录或动过设置）不再弹「开始」卡。只在 doneKey 从没写过时判断一次。
    /// 必须在 Telemetry 刷新「上次版本」之前调用。返回迁移结果（nil = 早已处理过）。
    @discardableResult
    public static func migrateIfNeeded(_ defaults: UserDefaults = .standard) -> Bool? {
        guard defaults.object(forKey: doneKey) == nil else { return nil }
        let signs = [Telemetry.lastVersionKey, BarSettings.enabledKey, BarSettings.rightPressKey, BarSettings.clipHistoryKey,
                     BarSettings.excludedKey, BarSettings.hotkeyCodeKey]
        let existing = signs.contains { defaults.object(forKey: $0) != nil }
        if existing { defaults.set(true, forKey: doneKey) }
        return existing
    }
}

// MARK: 动作可用性

/// 没装、没配好的动作不进小条与「…」，动作页标「未就绪」。纯函数 + 注入探针；`live` 带 20 秒缓存（排序在弹出路径上，不能每次都读钥匙串）。
public enum UnreadyReason: Equatable, Sendable {
    case appMissing(String)
    case noWebhook
    case notesNotConnected
    case notesDenied
    /// 2026-11-18：「问一下」只能用自己的模型（翻译选了「只用模型」也是）；外部 8 台只有 1 台填了密钥，没填的人点了只会被带去设置
    case noModel

    /// 动作页那行灰字
    public var text: String {
        switch self {
        case .appMissing(let name): L("未就绪 · 没有安装 %@", name)
        case .noWebhook: L("未就绪 · 去填 Webhook")
        case .notesNotConnected: L("未就绪 · 去连接备忘录")
        case .notesDenied: L("未就绪 · 备忘录授权被关掉了")
        case .noModel: L("未就绪 · 去填自己的模型")
        }
    }
}

/// 动作可用性的读法。**三个探针都必须是「读缓存」，不许在里面做系统查询**（它们会在弹出路径和视图刷新里被调用）；
/// 真正去问系统的是 `refresh`，只能在后台线程调用。
public struct ActionAvailability: Sendable {
    public var dayOneInstalled: @Sendable () -> Bool
    public var flomoConfigured: @Sendable () -> Bool
    public var notesState: @Sendable () -> NotesAutomation.State
    /// 填了自己的模型密钥没有（读缓存）
    public var modelConfigured: @Sendable () -> Bool
    /// 翻译引擎（读 UserDefaults，不碰系统）：只有「只用模型」时翻译才需要密钥
    public var translateEngine: @Sendable () -> TranslateEngine

    public init(dayOneInstalled: @escaping @Sendable () -> Bool, flomoConfigured: @escaping @Sendable () -> Bool,
                notesState: @escaping @Sendable () -> NotesAutomation.State,
                modelConfigured: @escaping @Sendable () -> Bool = { true },
                translateEngine: @escaping @Sendable () -> TranslateEngine = { .auto }) {
        self.dayOneInstalled = dayOneInstalled; self.flomoConfigured = flomoConfigured; self.notesState = notesState
        self.modelConfigured = modelConfigured; self.translateEngine = translateEngine
    }

    /// 全部就绪（单测与离屏渲染默认用它）
    public static let allReady = ActionAvailability(dayOneInstalled: { true }, flomoConfigured: { true }, notesState: { .connected })

    /// 用一份已经查好的快照造一个（视图模型拿快照算「未就绪」，不再自己去问系统）
    public init(_ snapshot: SystemSnapshot) {
        self.init(dayOneInstalled: { snapshot.dayOneInstalled }, flomoConfigured: { snapshot.flomoConfigured }, notesState: { snapshot.notes },
                  modelConfigured: { snapshot.modelConfigured }, translateEngine: { TranslateEngine.current() })
    }

    public func reason(for id: ActionID) -> UnreadyReason? {
        switch id {
        case .dayOne: return dayOneInstalled() ? nil : .appMissing("Day One")
        case .flomo: return flomoConfigured() ? nil : .noWebhook
        case .ask, .translate, .rewrite:
            return ModelSetup.needed(for: id, hasKey: modelConfigured(), engine: id == .translate ? translateEngine() : .auto) ? .noModel : nil
        case .notes:
            switch notesState() { case .connected: return nil; case .notConnected: return .notesNotConnected; case .denied: return .notesDenied }
        default: return nil     // 加日程没装 Fantastical 时写系统日历，所以随时可用
        }
    }

    public func isReady(_ id: ActionID) -> Bool { reason(for: id) == nil }
    public func filter(_ ids: [ActionID]) -> [ActionID] { ids.filter(isReady) }

    /// 真实探针：读 `SystemProbe` 的缓存，不阻塞；缓存超过 20 秒会在后台悄悄刷新一次。
    public static let live = ActionAvailability(
        dayOneInstalled: { SystemProbe.shared.snapshot().dayOneInstalled },
        flomoConfigured: { SystemProbe.shared.snapshot().flomoConfigured },
        notesState: { SystemProbe.shared.snapshot().notes },
        modelConfigured: { SystemProbe.shared.snapshot().modelConfigured },
        translateEngine: { TranslateEngine.current() })

    /// 设置页改完（填了 Webhook、连了备忘录）调一下：让缓存立刻算作过期，下次读取时后台重查。
    public static func invalidate() { SystemProbe.shared.invalidate() }
}

/// 一次系统状态查询的结果（备忘录授权、Day One 装没装、flomo Webhook 填没填）。值类型，可比较：值没变就不发布。
public struct SystemSnapshot: Equatable, Sendable {
    public var notes: NotesAutomation.State
    public var dayOneInstalled: Bool
    public var flomoConfigured: Bool
    public var modelConfigured: Bool
    public init(notes: NotesAutomation.State = .connected, dayOneInstalled: Bool = true, flomoConfigured: Bool = true, modelConfigured: Bool = true) {
        self.notes = notes; self.dayOneInstalled = dayOneInstalled; self.flomoConfigured = flomoConfigured; self.modelConfigured = modelConfigured
    }
    /// 从一组探针取一次值（探针必须是读缓存的）
    public init(_ a: ActionAvailability) {
        self.init(notes: a.notesState(), dayOneInstalled: a.dayOneInstalled(), flomoConfigured: a.flomoConfigured(), modelConfigured: a.modelConfigured())
    }
}

/// 系统状态的**唯一缓存**。`refresh()` 去问系统（阻塞、跨进程，只在后台线程调）；`snapshot()` 只读缓存，随便哪个线程都行。
/// 设置页的状态对象和弹出路径共用它：谁都不在视图 body / 主线程里直接问系统。
public final class SystemProbe: @unchecked Sendable {
    public static let shared = SystemProbe()
    static let staleAfter: TimeInterval = 20

    private let lock = NSLock()
    private var value: SystemSnapshot?
    private var checkedAt: Date?
    private var refreshing = false

    public init() {}

    /// 读缓存。从没查过就同步查一次（进程里只此一次；App 启动时已经在后台预热过，实际碰不到）；
    /// 超过 20 秒没查就在后台再查，当前仍返回旧值。
    public func snapshot() -> SystemSnapshot {
        lock.lock()
        let cached = value, at = checkedAt
        lock.unlock()
        guard let cached, let at else { return refresh() }
        if Date().timeIntervalSince(at) > Self.staleAfter { refreshInBackground() }
        return cached
    }

    /// 去问系统。阻塞，只能在后台线程调用。
    @discardableResult
    public func refresh() -> SystemSnapshot {
        let fresh = SystemSnapshot(notes: NotesAutomation.refreshAndRecord(),
                                   dayOneInstalled: NSWorkspace.shared.urlForApplication(toOpen: URL(string: "dayone://")!) != nil,
                                   flomoConfigured: Credentials.exists(Credentials.flomoAccount),
                                   modelConfigured: Credentials.exists(Credentials.llmAccount))
        lock.lock(); value = fresh; checkedAt = Date(); lock.unlock()
        return fresh
    }

    public func refreshInBackground() {
        lock.lock()
        if refreshing { lock.unlock(); return }
        refreshing = true
        lock.unlock()
        DispatchQueue.global(qos: .utility).async { [self] in
            refresh()
            lock.lock(); refreshing = false; lock.unlock()
        }
    }

    public func invalidate() { lock.lock(); checkedAt = .distantPast; lock.unlock() }
}

// MARK: 权限组

public enum PermissionItem: String, CaseIterable, Sendable {
    case accessibility, reminders, notes, fullDisk, inputMonitoring, screenRecording
    /// 不开也不影响主要功能，只少一个附带能力
    public var isOptional: Bool { self == .fullDisk }

    public var title: String {
        switch self {
        case .accessibility: L("辅助功能")
        case .reminders: L("提醒事项")
        case .notes: L("备忘录")
        case .fullDisk: L("完全磁盘访问")
        case .inputMonitoring: L("输入监控")
        case .screenRecording: L("屏幕录制")
        }
    }
    public var purpose: String {
        switch self {
        case .accessibility: L("选中小条、按住右键、访达图片都靠它")
        case .reminders: L("记成待办")
        case .notes: L("记到备忘录")
        case .fullDisk: L("搜 Safari 书签（可不开）")
        case .inputMonitoring: L("输入缩写自动展开")
        case .screenRecording: L("截图：把屏幕上框选的一块放进剪贴板")
        }
    }
    public var symbol: String {
        switch self {
        case .accessibility: "accessibility"
        case .reminders: "checklist"
        case .notes: "note.text"
        case .fullDisk: "externaldrive"
        case .inputMonitoring: "keyboard"
        case .screenRecording: "rectangle.dashed.and.paperclip"
        }
    }
    /// 没授权时右边按钮的字
    public var actionTitle: String { self == .notes ? L("连接") : L("打开") }
}

public enum PermissionStatus: Equatable, Sendable { case granted, missing, unknown }

/// 设置页怎么查权限、怎么去开（App 层注入：活探针在 App 里，Kit 不依赖它）。status / system 会在后台线程调用，可以阻塞。
public struct PermissionsHook: @unchecked Sendable {
    public var status: @Sendable (PermissionItem) -> PermissionStatus
    public var open: @MainActor (PermissionItem) -> Void
    /// 备忘录 / Day One / flomo 的状态（设置页「选中之后」「扩展库」「权限」共用这一份）
    public var system: @Sendable () -> SystemSnapshot
    /// 点「连接备忘录」：后台拉起备忘录、等用户在系统授权框里回答；返回最终状态。async，不占主线程
    public var connectNotes: @Sendable () async -> NotesAutomation.State
    /// 备忘录授权被拒时「去系统设置」
    public var openNotesSettings: @MainActor () -> Void

    public init(status: @escaping @Sendable (PermissionItem) -> PermissionStatus,
                open: @escaping @MainActor (PermissionItem) -> Void,
                system: @escaping @Sendable () -> SystemSnapshot = { SystemSnapshot() },
                connectNotes: @escaping @Sendable () async -> NotesAutomation.State = { .connected },
                openNotesSettings: @escaping @MainActor () -> Void = {}) {
        self.status = status; self.open = open
        self.system = system; self.connectNotes = connectNotes; self.openNotesSettings = openNotesSettings
    }
    public static let none = PermissionsHook(status: { _ in .unknown }, open: { _ in })
}

/// 设置窗口里所有「系统状态」的**唯一缓存**：权限五项 + 备忘录 / Day One / flomo。
/// 规矩（0.19.0 的卡死就是违反了它）：
/// - 视图只读这个对象的属性，body / init 里不碰系统；
/// - 查询只在后台队列做，主线程只收结果；
/// - 值没变就不发布（`@Published` 一赋值就会通知，哪怕值一样），也不写 defaults；
/// - 什么时候刷新：窗口出现、App 回到前台、点了「连接 / 打开」之后、窗口可见时每 3 秒（`SettingsStatusPoller`）。
@MainActor
public final class PermissionsModel: ObservableObject {
    @Published public private(set) var states: [PermissionItem: PermissionStatus]
    @Published public private(set) var system: SystemSnapshot
    /// 正在连接备忘录（拉起 + 等授权框回答）：按钮显示「正在连接…」
    @Published public private(set) var notesConnecting = false
    /// 当前功能用得到的权限（根视图按动作配置与缩写开关算好写进来；用 `setNeeded` 写，值没变不发布）
    @Published public private(set) var needed: [PermissionItem] = [.accessibility, .reminders, .notes, .fullDisk]
    public let hook: PermissionsHook
    /// 离屏渲染 / 单测关掉：不起定时查询
    public let autoRefresh: Bool
    private var inFlight = false
    private var again: Set<PermissionItem>?

    /// initial / system：离屏渲染 / 单测直接给定状态（不调用 hook）
    public init(hook: PermissionsHook = .none, initial: [PermissionItem: PermissionStatus] = [:], system: SystemSnapshot = SystemSnapshot(),
                autoRefresh: Bool = true) {
        self.hook = hook
        self.autoRefresh = autoRefresh
        self.states = initial
        self.system = system
    }

    public func status(_ i: PermissionItem) -> PermissionStatus { states[i] ?? .unknown }

    /// 值没变不发布
    public func setNeeded(_ list: [PermissionItem]) { if list != needed { needed = list } }

    /// 后台查一遍，主线程只合并结果。已经有一轮在查就记下来，这一轮完了补一次（不丢「点完连接立刻刷新」这类请求）。
    public func refresh(items: [PermissionItem] = PermissionItem.allCases) {
        guard !inFlight else { again = (again ?? []).union(items); return }
        inFlight = true
        let hook = self.hook
        Task.detached(priority: .utility) {
            let sys = hook.system()
            var out: [PermissionItem: PermissionStatus] = [:]
            for i in items { out[i] = i == .notes ? (sys.notes == .connected ? .granted : .missing) : hook.status(i) }
            await MainActor.run { [out, sys] in
                self.apply(states: out, system: sys)
                self.inFlight = false
                if let next = self.again { self.again = nil; self.refresh(items: Array(next)) }
            }
        }
    }

    /// 合并一轮结果：和现有的一样就什么都不发布
    func apply(states new: [PermissionItem: PermissionStatus], system sys: SystemSnapshot) {
        var merged = states
        merged.merge(new) { _, n in n }
        if merged != states { states = merged }
        if sys != system { system = sys }
    }

    /// 点「连接」（权限组 / 选中之后 / 扩展库三处共用）：不占主线程，期间按钮显示「正在连接…」，授权框回答后刷新。
    public func connectNotes() {
        guard !notesConnecting else { return }
        notesConnecting = true
        let hook = self.hook
        Task {
            _ = await hook.connectNotes()
            ActionAvailability.invalidate()
            notesConnecting = false
            refresh()
        }
    }

    public func openNotesSettings() { hook.openNotesSettings() }

    public func open(_ i: PermissionItem) {
        if i == .notes { connectNotes() } else { hook.open(i) }
    }

    /// 需要提示的几项里有没有缺的（侧栏小圆点用）
    /// 可开可不开的（完全磁盘访问只为搜 Safari 书签）不算缺：以前它没开，侧栏「权限」的红点就永远亮着
    public func hasMissing(in list: [PermissionItem]? = nil) -> Bool { (list ?? needed).contains { !$0.isOptional && status($0) == .missing } }

    /// 当前功能用得到哪些权限：辅助功能一直列；其余只列对应功能开着的
    public static func needed(config: ActionConfig, expandOn: Bool, screenshotOn: Bool = false) -> [PermissionItem] {
        var out: [PermissionItem] = [.accessibility]
        if !config.isHidden(.todo) { out.append(.reminders) }
        if !config.isHidden(.notes) { out.append(.notes) }
        out.append(.fullDisk)
        if expandOn { out.append(.inputMonitoring) }
        if screenshotOn { out.append(.screenRecording) }
        return out
    }
}

/// 设置窗口可见时每 3 秒让状态对象刷新一次；窗口关了（或收起）就停，不在后台白查。
/// App 没在前台时也不查（查权限要起探针子进程）；回到前台由 didBecomeActive 补一次。
@MainActor
public final class SettingsStatusPoller {
    public static let interval: TimeInterval = 3
    private var timer: Timer?
    private let isVisible: () -> Bool
    private let tick: () -> Void

    public init(isVisible: @escaping () -> Bool, tick: @escaping () -> Void) { self.isVisible = isVisible; self.tick = tick }

    public var running: Bool { timer != nil }

    public func start() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.fire() }
        }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    public func stop() { timer?.invalidate(); timer = nil }

    private func fire() {
        guard isVisible() else { stop(); return }       // 窗口关了：自己停掉，下次打开设置再 start
        if NSApp.isActive { tick() }
    }
}

// MARK: 本机设备 ID（0.19.0 同步文件夹要用，本卡只生成）

public enum DeviceIdentity {
    public static let key = "deviceUUID"
    public static func current(_ defaults: UserDefaults = .standard) -> String {
        if let v = defaults.string(forKey: key), !v.isEmpty { return v }
        let v = UUID().uuidString.lowercased()
        defaults.set(v, forKey: key)
        return v
    }
}
