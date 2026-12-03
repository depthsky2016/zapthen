import Foundation

// 0.35.0（卡 35）底座 B6：系统信号总线。
// 以前 `PauseReason` 是封闭的七种、只有健康在用，NSWorkspace 通知散在 AppDelegate / ReminderController / SelectionWatcher 三处各订各的。现在：
//   - 信号类别开放（`PauseReason` 是一个字符串包装，`SignalCatalog` 登记每种信号的文字和是否「开会类」）；
//   - 每个信号都是一个可注入的读取器（`SignalReaders`），单测用假读取器，真读取在 App 层（App/SystemSignalReaders.swift），Kit 里没有任何系统调用；
//   - 事件类信号（睡眠 / 锁屏 / 屏保 / 前台 App / 音频设备变化 / 深色模式变化）由 App 层唯一的观察者写进总线；
//   - 开会类信号（麦克风在用、投屏、前台全屏、显示器休眠断言、会议 App 在前台、专注、日历忙）消失 60 秒后才算结束；
//   - 昂贵的读取只在 `poll` 里做一次并缓存（每 15 秒的提醒 tick 调一次），`reason` / `isActive` 只读缓存。
// 全程只读「状态」：不监听按键内容，不读任何窗口内容。

public struct SignalDefinition {
    public let kind: PauseReason
    /// 菜单里的原因文字（只写类别）
    public let label: () -> String
    /// 开会类：消失后保持 60 秒；打扰策略里的「开会、投屏、全屏、专注」
    public let meetingLike: Bool
    public init(_ kind: PauseReason, meetingLike: Bool = false, label: @escaping () -> String) { self.kind = kind; self.meetingLike = meetingLike; self.label = label }
}

public enum SignalCatalog {
    /// 顺序 = 同时成立时显示哪一个的优先级
    public static var all: [SignalDefinition] {
        [
            .init(.asleep) { L("睡眠中") },
            .init(.locked) { L("屏幕已锁定") },
            .init(.screensaver) { L("屏保中") },
            .init(.manual) { L("已手动暂停") },
            .init(.call, meetingLike: true) { L("已暂停：正在通话") },
            .init(.mirror, meetingLike: true) { L("已暂停：正在投屏") },
            .init(.fullscreen, meetingLike: true) { L("已暂停：全屏中") },
            .init(.displayAssertion, meetingLike: true) { L("已暂停：在看视频或演示") },
            .init(.meetingApp, meetingLike: true) { L("已暂停：会议 App 在前台") },
            .init(.focus, meetingLike: true) { L("已暂停：专注中") },
            .init(.calendarBusy, meetingLike: true) { L("已暂停：日历有会") },
            .init(.quietHours) { L("夜间静默") },
            .init(.outsideHours) { L("不在提醒时段") },
            .init(.notWorkday) { L("今天不上班") },
        ]
    }
    public static func definition(_ k: PauseReason) -> SignalDefinition? { all.first { $0.kind == k } }
    public static func label(_ k: PauseReason) -> String { definition(k)?.label() ?? k.rawValue }
    public static var meetingKinds: [PauseReason] { all.filter(\.meetingLike).map(\.kind) }
    /// 遥测 health_pause{reason} 的取值域
    public static var telemetryNames: Set<String> { Set(all.map(\.kind.rawValue)) }
}

// MARK: 设置

/// 设置 → 小工具 → 健康 →「自动暂停」：逐项开关与两份名单。存在 health.json 里（本机，不进云盘）
public struct AutoPauseSettings: Codable, Equatable, Sendable {
    public var call = true
    public var mirror = true
    public var fullscreen = true
    public var displayAssertion = true
    public var meetingApp = true
    /// 专注需要用户授权，默认关；打开时才请求（授权总表）
    public var focus = false
    /// 日历有会：0.37 才有真读取，这里只是接口
    public var calendarBusy = false
    /// 判断「在看视频或演示」时忽略这些 App 的防休眠（默认含 Zapthen 自己和常见远程控制软件）
    public var ignoredAssertionApps: [String] = RemoteControlApps.defaultIgnored
    /// 0.52.0：默认忽略名单已经并入过的版本。比当前版本小就把新增的默认项补进来（只加不删），之后用户删掉的不会再加回
    public var ignoredDefaultsVersion = RemoteControlApps.version
    /// 前台是这些 App 就当作在开会 / 演示
    public var meetingApps: [String] = MeetingApps.defaultIDs

    public init() {}

    public func isOn(_ k: PauseReason) -> Bool {
        switch k {
        case .call: call
        case .mirror: mirror
        case .fullscreen: fullscreen
        case .displayAssertion: displayAssertion
        case .meetingApp: meetingApp
        case .focus: focus
        case .calendarBusy: calendarBusy
        default: false
        }
    }
    public mutating func set(_ k: PauseReason, _ on: Bool) {
        switch k {
        case .call: call = on
        case .mirror: mirror = on
        case .fullscreen: fullscreen = on
        case .displayAssertion: displayAssertion = on
        case .meetingApp: meetingApp = on
        case .focus: focus = on
        case .calendarBusy: calendarBusy = on
        default: break
        }
    }

    private enum Keys: String, CodingKey { case call, mirror, fullscreen, displayAssertion, meetingApp, focus, calendarBusy, ignoredAssertionApps, ignoredDefaultsVersion, meetingApps }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        call = try c.decodeIfPresent(Bool.self, forKey: .call) ?? true
        mirror = try c.decodeIfPresent(Bool.self, forKey: .mirror) ?? true
        fullscreen = try c.decodeIfPresent(Bool.self, forKey: .fullscreen) ?? true
        displayAssertion = try c.decodeIfPresent(Bool.self, forKey: .displayAssertion) ?? true
        meetingApp = try c.decodeIfPresent(Bool.self, forKey: .meetingApp) ?? true
        focus = try c.decodeIfPresent(Bool.self, forKey: .focus) ?? false
        calendarBusy = try c.decodeIfPresent(Bool.self, forKey: .calendarBusy) ?? false
        ignoredAssertionApps = try c.decodeIfPresent([String].self, forKey: .ignoredAssertionApps) ?? [AppIdentity.bundleID]
        ignoredDefaultsVersion = try c.decodeIfPresent(Int.self, forKey: .ignoredDefaultsVersion) ?? 0
        if ignoredDefaultsVersion < RemoteControlApps.version {
            for id in RemoteControlApps.defaultIgnored where !ignoredAssertionApps.contains(id) { ignoredAssertionApps.append(id) }
            ignoredDefaultsVersion = RemoteControlApps.version
        }
        meetingApps = try c.decodeIfPresent([String].self, forKey: .meetingApps) ?? MeetingApps.defaultIDs
    }
}

// MARK: 会议 App 名单（数据文件）

/// 默认会议 / 演示 App 名单：数据文件 `MeetingApps.json`，只存 bundle id，名字运行时从 App 包里读（做法同 ChatApps.json）
public enum MeetingApps {
    public static let defaultIDs: [String] = {
        guard let url = Bundle.module.url(forResource: "MeetingApps", withExtension: "json"), let d = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let ids = obj["bundleIDs"] as? [String] else { return [] }
        return ids
    }()
    /// 0.52.1（卡 55）：聊天兼会议的 App（飞书、钉钉、企业微信、Teams、Webex）：日常聊天也会切过去，只有麦克风同时在用才算开会。
    /// 类别在数据文件的 `requiresMic` 字段里；不在里面的（纯会议 / 演示 App，用户自己加的）在前台即算
    public static let requiresMicIDs: Set<String> = {
        guard let url = Bundle.module.url(forResource: "MeetingApps", withExtension: "json"), let d = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let ids = obj["requiresMic"] as? [String] else { return [] }
        return Set(ids)
    }()
}

/// 0.52.0：远程控制软件名单（数据文件 `RemoteControlApps.json`，只存 bundle id）。被控端常驻「禁止显示器休眠」，不是在看视频：默认忽略
public enum RemoteControlApps {
    /// 默认忽略名单的版本；往 json 里加了新项就加 1，老用户升级时补进他们的名单一次
    public static let version = 1
    public static let ids: [String] = {
        guard let url = Bundle.module.url(forResource: "RemoteControlApps", withExtension: "json"), let d = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let ids = obj["bundleIDs"] as? [String] else { return [] }
        return ids
    }()
    /// 新装用户和迁移的并集：Zapthen 自己 + 远程控制软件
    public static var defaultIgnored: [String] { [AppIdentity.bundleID] + ids }
    public static func isRemote(_ bundleID: String?) -> Bool { bundleID.map(ids.contains) ?? false }
}

// MARK: 电源断言

public struct PowerHold: Equatable, Sendable {
    public var pid: Int32
    public var bundleID: String?
    public var type: String
    public var name: String
    /// 持有者所在 App 的名字，只在本机界面显示，不进遥测
    public var appName: String?
    /// 系统记的断言创建时间（`AssertStartWhen`）；读不到就由总线记第一次看到的时间
    public var startedAt: Date?
    public init(pid: Int32, bundleID: String? = nil, type: String, name: String = "", appName: String? = nil, startedAt: Date? = nil) {
        self.pid = pid; self.bundleID = bundleID; self.type = type; self.name = name; self.appName = appName; self.startedAt = startedAt
    }
    /// 同一个持有者的键：进程号 + 断言名（总线用它记第一次看到的时间）
    public var key: String { "\(pid)|\(type)|\(name)" }
}

/// 「视频或演示在播」的判断。**只认「禁止显示器休眠」类型**：本机有长期持有的系统休眠类断言（Electron 应用 46 小时、远程控制软件 88 小时、powerd），
/// 不按类型过滤就会永远判定「在开会」（调研附录本机探针）。排除 Zapthen 自己的防休眠和用户的忽略名单。
/// 0.52.0：同一持有者连续持有超过 2 小时不再算（看视频或演示不会几个小时不动，远程软件和常驻工具会）。
public enum PowerAssertionFilter {
    public static let displayTypes: Set<String> = ["PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion", "NoDisplaySleep"]
    /// 连续持有超过这么久就不再算「在看视频或演示」
    public static let longHold: TimeInterval = 2 * 3600
    public static let audioContextPrefix = "com.apple.audio."

    /// 此刻算数的持有者（第一个）：显示器类型、不是自己、不在忽略名单、没有持有超过 `longHold`
    public static func holder(_ list: [PowerHold], ignoring: [String], ownPID: Int32, now: Date = Date(), firstSeen: [String: Date] = [:]) -> PowerHold? {
        list.first { a in
            guard displayTypes.contains(a.type), a.pid != ownPID else { return false }
            // 0.54.1：系统音频服务替任何放声的程序持有（com.apple.audio.context…），听歌、提示音都会有，不代表在看视频；真放视频的 App 自己持有
            if a.name.hasPrefix(audioContextPrefix) { return false }
            if let b = a.bundleID, ignoring.contains(b) { return false }
            if let since = a.startedAt ?? firstSeen[a.key], now.timeIntervalSince(since) > longHold { return false }
            return true
        }
    }

    public static func holdsDisplay(_ list: [PowerHold], ignoring: [String], ownPID: Int32, now: Date = Date(), firstSeen: [String: Date] = [:]) -> Bool {
        holder(list, ignoring: ignoring, ownPID: ownPID, now: now, firstSeen: firstSeen) != nil
    }

    /// 遥测 health_pause 的 holder：只记类别，不记是哪个 App
    public static func category(_ h: PowerHold, ignoring: [String]) -> String {
        if let b = h.bundleID {
            if RemoteControlApps.isRemote(b) { return "known_remote" }
            if ignoring.contains(b) { return "ignored" }
        }
        return "other"
    }
}

/// 从进程的可执行文件路径找它所属的 App：取最外层的 `.app`（Helper、`Contents/Library/LoginItems`、`Contents/Helpers/*.app` 都归到外层）
public enum AppOwnerPath {
    public static func outerApp(ofExecutable path: String) -> String? {
        var parts: [Substring] = []
        for comp in path.split(separator: "/", omittingEmptySubsequences: true) {
            parts.append(comp)
            if comp.hasSuffix(".app") { return "/" + parts.joined(separator: "/") }
        }
        return nil
    }
}

// MARK: 读取器

/// 每个信号一个读取器。默认全是「没有」；App 层注入真的，单测注入假的
public struct SignalReaders {
    /// 麦克风在用（默认输入设备 kAudioDevicePropertyDeviceIsRunningSomewhere）
    public var micInUse: () -> Bool = { false }
    /// 投屏 / 镜像（CGDisplayIsInMirrorSet）
    public var mirrored: () -> Bool = { false }
    /// 前台窗口全屏（AXFullScreen；没有辅助功能授权就是 false）
    public var frontFullscreen: () -> Bool = { false }
    /// 当前全部电源断言
    public var assertions: () -> [PowerHold] = { [] }
    /// 前台 App 的 bundle id
    public var frontBundleID: () -> String? = { nil }
    /// 专注（INFocusStatusCenter；没授权就是 false）
    public var focusOn: () -> Bool = { false }
    /// 日历有会（0.37 才有真读取）
    public var calendarBusy: () -> Bool = { false }
    /// 本进程号（排除自家防休眠）
    public var ownPID: Int32 = 0
    public init() {}
}

/// 事件类信号（只建事件，0.40 起有人用）
public enum SignalEvent: String, Sendable { case audioDevicesChanged, appearanceChanged }

// MARK: 总线

public final class SystemSignalBus: @unchecked Sendable {
    public static let shared = SystemSignalBus()
    /// 开会类信号消失后保持多久才算结束
    public static let hold: TimeInterval = 60
    /// 0.54.1：麦克风连续用够这么久才算通话：语音输入说一句几秒就完，不是开会。App 层设 90 秒；默认 0（单测里立即生效）
    public var micGrace: TimeInterval = 0

    /// 睡眠 / 锁屏 / 屏保（App 层的唯一观察者写进来）
    public let state = SystemStateSignal()
    public var readers: SignalReaders
    private var live: Set<PauseReason> = []
    private var lastTrue: [PauseReason: Date] = [:]
    private var enabled: Set<PauseReason> = []
    private var listeners: [Int: (SignalEvent) -> Void] = [:]
    private var nextToken = 0
    private var micSince: Date?
    private var micHeld = false
    /// 显示器类断言第一次被看到的时间（系统没给创建时间时用）
    private var firstSeen: [String: Date] = [:]
    /// 此刻让「在看视频或演示」成立的那个持有者（读到才有；只在本机界面显示用）
    public private(set) var displayHolder: PowerHold?

    public init(readers: SignalReaders = SignalReaders()) { self.readers = readers }

    /// 设置变了：关掉的信号立刻清掉，不用等下一次读取
    public func apply(_ s: AutoPauseSettings) {
        enabled = Set(SignalCatalog.meetingKinds.filter { s.isOn($0) })
        live = live.intersection(enabled)
        lastTrue = lastTrue.filter { enabled.contains($0.key) }
    }

    /// 读一遍（每 15 秒的提醒 tick 调一次）。只读已打开的信号
    public func poll(now: Date, settings: AutoPauseSettings) {
        apply(settings)
        if enabled.contains(.call) || enabled.contains(.meetingApp) {
            if readers.micInUse() {
                let since = micSince ?? now
                micSince = since
                micHeld = now.timeIntervalSince(since) >= micGrace
            } else { micSince = nil; micHeld = false }
        }
        var next: Set<PauseReason> = []
        for k in enabled where read(k, settings, now: now) { next.insert(k); lastTrue[k] = now }
        live = next
    }

    /// 用户点了「忽略这个 App」：这个信号的恢复期也一起清掉，立刻按新名单重新读
    public func forget(_ k: PauseReason) { live.remove(k); lastTrue[k] = nil; if k == .displayAssertion { displayHolder = nil } }

    private func read(_ k: PauseReason, _ s: AutoPauseSettings, now: Date) -> Bool {
        switch k {
        case .call: micHeld
        case .mirror: readers.mirrored()
        case .fullscreen: readers.frontFullscreen()
        case .displayAssertion: readDisplay(s, now: now)
        case .meetingApp: readers.frontBundleID().map { s.meetingApps.contains($0) && (!MeetingApps.requiresMicIDs.contains($0) || micHeld) } ?? false
        case .focus: readers.focusOn()
        case .calendarBusy: readers.calendarBusy()
        default: false
        }
    }

    private func readDisplay(_ s: AutoPauseSettings, now: Date) -> Bool {
        let list = readers.assertions()
        var seen: [String: Date] = [:]
        for a in list where PowerAssertionFilter.displayTypes.contains(a.type) { seen[a.key] = firstSeen[a.key] ?? now }
        firstSeen = seen
        displayHolder = PowerAssertionFilter.holder(list, ignoring: s.ignoredAssertionApps, ownPID: readers.ownPID, now: now, firstSeen: seen)
        return displayHolder != nil
    }

    /// 这个信号此刻算不算成立：读到了，或者 60 秒内读到过
    public func isActive(_ k: PauseReason, at now: Date) -> Bool {
        guard enabled.contains(k) else { return false }
        if live.contains(k) { return true }
        return lastTrue[k].map { now.timeIntervalSince($0) < Self.hold } ?? false
    }

    /// 开会类信号里成立的第一个（按目录顺序）
    public func meetingReason(at now: Date) -> PauseReason? { SignalCatalog.meetingKinds.first { isActive($0, at: now) } }
    public func meetingActive(at now: Date) -> Bool { meetingReason(at: now) != nil }

    /// 预计什么时候解除：现在还读得到就不知道（nil）；只剩恢复期就是最后一次读到 + 60 秒
    public func meetingResumeTime(at now: Date) -> Date? {
        let held = SignalCatalog.meetingKinds.filter { isActive($0, at: now) }
        guard !held.isEmpty, held.allSatisfy({ !live.contains($0) }) else { return nil }
        return held.compactMap { lastTrue[$0] }.max().map { $0.addingTimeInterval(Self.hold) }
    }

    // MARK: 事件类

    @discardableResult
    public func subscribe(_ f: @escaping (SignalEvent) -> Void) -> Int { nextToken += 1; listeners[nextToken] = f; return nextToken }
    public func unsubscribe(_ token: Int) { listeners[token] = nil }
    public func post(_ e: SignalEvent) { for f in listeners.values { f(e) } }
}
