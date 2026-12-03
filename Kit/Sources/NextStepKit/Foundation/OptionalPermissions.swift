import Foundation
import SwiftUI
import AppKit

// 0.35.0（卡 35）底座 B7：可选授权。
// 通知、日历读取、蓝牙、自动化（控制系统事件）、专注状态，都是「用到才请求、不给也不影响别的功能」的可选授权。以前没有承载这条规则的类型：
// 通知在 ReminderController 和 TimerController 各请求一次，被拒只有健康设置页一行说明，日历 / 蓝牙 / 自动化 / 专注一个都没有。现在：
//   - 状态只有四种：未决定 / 已给 / 拒绝 / 不支持；
//   - 授权总表（系统设计第四节第 8 条）写成数据 `AuthTable`：什么时候请求、不给的话怎么降级、设置里那一行写什么、Info.plist 用途串的键；
//   - 入口只有一个：`OptionalPermissions.use(_:then:)`。每项只在第一次用到时请求一次；拒绝后不再弹，只给降级文案和设置里的状态行（去系统设置）；
//   - 真正问系统的是 `AuthBackend`（App 层 App/OptionalPermissionBackend.swift，全 App 唯一请求这几项授权的地方），单测用假的。
// 和 `PermissionGuideController.ensure()` 的关系：ensure 是「必须去系统设置里勾、要拖图标、要重启才生效」的重型引导（辅助功能、输入监控、屏幕录制等 8 种），
// 它们是功能本身的前提，不属于可选授权，原样保留；可选授权这五项走系统自己的一次性弹窗，不需要引导窗。新模块要用到这五项，只许走 `use`。

public enum OptionalAuthKind: String, CaseIterable, Sendable {
    case notifications, calendarRead = "calendar_read", bluetooth, automation, focus
    /// 0.44.0（卡 45）：文稿 / 下载 / 桌面三个文件夹的访问（本机文件搜索用）
    case files
}

public enum AuthState: String, Sendable { case notDetermined, granted, denied, unsupported }

/// 授权总表的一行
public struct AuthSpec {
    public let kind: OptionalAuthKind
    /// 什么时候请求（数据，写给人看的；不是界面文案）
    public let firstUse: String
    /// 用到它的功能（数据）
    public let usedBy: [String]
    /// Info.plist 里的用途串键（没有 = 不需要用途串）
    public let usageKey: String?
    /// 系统设置里对应的面板
    public let settingsURL: String
    /// 设置里状态行的标题 / 说明（不给的话的降级文案）
    public let statusTitle: () -> String
    public let degradedText: () -> String
}

public enum AuthTable {
    public static let all: [AuthSpec] = [
        AuthSpec(kind: .notifications, firstUse: "第一次打开任何提醒（健康提醒的任一条规则、第一条稍后提醒、第一次开始计时器）", usedBy: ["健康提醒", "稍后提醒", "计时器", "到价提醒", "会前提醒"],
                 usageKey: nil, settingsURL: "x-apple.systempreferences:com.apple.Notifications-Settings.extension",
                 statusTitle: { L("通知被关掉了") }, degradedText: { L("提醒是通过通知来的，先在系统设置里打开 Zapthen 的通知。") }),
        AuthSpec(kind: .calendarRead, firstUse: "打开「下一场会」或「日历有会时安静」", usedBy: ["下一场会", "日历有会时安静"],
                 usageKey: "NSCalendarsFullAccessUsageDescription", settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars",
                 statusTitle: { L("日历没有开") }, degradedText: { L("读取日历才能用「下一场会」，先在系统设置里允许。") }),
        AuthSpec(kind: .bluetooth, firstUse: "第一次连蓝牙设备", usedBy: ["蓝牙连接"],
                 usageKey: "NSBluetoothAlwaysUsageDescription", settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth",
                 statusTitle: { L("蓝牙没有开") }, degradedText: { L("连接蓝牙设备要用到蓝牙，先在系统设置里允许。") }),
        AuthSpec(kind: .automation, firstUse: "第一次切深色模式", usedBy: ["深色模式"],
                 usageKey: nil, settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation",
                 statusTitle: { L("自动化没有开") }, degradedText: { L("切换深色模式要控制系统事件，先在系统设置里允许。") }),
        AuthSpec(kind: .files, firstUse: "第一次在面板里搜文件时，回车「开启文件搜索」（系统会为文稿、下载、桌面各问一次）", usedBy: ["本机文件搜索", "最近项目"],
                 usageKey: nil, settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders",
                 statusTitle: { L("文件夹访问没有开") }, degradedText: { L("搜文件需要允许 Zapthen 访问文稿、下载和桌面文件夹，先在系统设置里允许。") }),
        AuthSpec(kind: .focus, firstUse: "打开「专注时安静」", usedBy: ["专注时安静"],
                 usageKey: "NSFocusStatusUsageDescription", settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Focus",
                 statusTitle: { L("专注状态没有开") }, degradedText: { L("读取专注状态才能用这一项；没允许时当作没开。") }),
    ]
    public static func spec(_ k: OptionalAuthKind) -> AuthSpec { all.first { $0.kind == k }! }
}

/// 真正问系统的人（App 层实现；单测用假的）
public protocol AuthBackend {
    /// 读当前状态，只读，不弹任何东西
    func fetchStatus(_ kind: OptionalAuthKind, _ done: @escaping (AuthState) -> Void)
    /// 向系统请求（系统弹一次窗），回调给最终状态
    func request(_ kind: OptionalAuthKind, _ done: @escaping (AuthState) -> Void)
}

/// 设置里一行授权状态要显示的东西
public struct AuthStatusRow: Equatable, Sendable {
    public var kind: OptionalAuthKind
    public var title: String
    public var detail: String
    public var settingsURL: String
}

@MainActor
public final class OptionalPermissions: ObservableObject {
    public static let shared = OptionalPermissions()

    @Published public private(set) var states: [OptionalAuthKind: AuthState] = [:]
    public var backend: AuthBackend?
    private let defaults: UserDefaults
    private static let askedKey = "optionalAuth.askedKinds"
    public var track: (TelemetryEvent) -> Void = { Telemetry.shared.track($0) }

    public init(defaults: UserDefaults = .standard, backend: AuthBackend? = nil) { self.defaults = defaults; self.backend = backend }

    /// 这一项以前请求过没有（每项只请求一次）
    public func hasAsked(_ k: OptionalAuthKind) -> Bool { (defaults.stringArray(forKey: Self.askedKey) ?? []).contains(k.rawValue) }
    private func markAsked(_ k: OptionalAuthKind) {
        var a = defaults.stringArray(forKey: Self.askedKey) ?? []
        if !a.contains(k.rawValue) { a.append(k.rawValue) }
        // view-guard-ok: 记下「这项授权已经请求过」，由 use() 调用，不在视图 body 里
        defaults.set(a, forKey: Self.askedKey)
    }

    public func state(_ k: OptionalAuthKind) -> AuthState { states[k] ?? .notDetermined }

    /// 重新读一遍状态（设置页打开、App 回到前台时）
    public func refresh(_ kinds: [OptionalAuthKind] = OptionalAuthKind.allCases, then: (@MainActor (OptionalAuthKind, AuthState) -> Void)? = nil) {
        guard let backend else { return }
        for k in kinds { backend.fetchStatus(k) { [weak self] s in Task { @MainActor in self?.states[k] = s; then?(k, s) } } }
    }

    /// **唯一入口**。功能第一次用到这项授权时调它：已给 → 直接 `then(true)`；拒绝 / 不支持 → `then(false)`，调用方走降级；
    /// 未决定 → 只在这一项从没请求过时向系统请求一次，之后（不管结果）不再请求
    public func use(_ k: OptionalAuthKind, then: @escaping (Bool) -> Void = { _ in }) {
        guard let backend else { then(false); return }
        backend.fetchStatus(k) { [weak self] s in
            Task { @MainActor in
                guard let self else { return }
                self.states[k] = s
                switch s {
                case .granted: then(true)
                case .denied, .unsupported: then(false)
                case .notDetermined:
                    guard !self.hasAsked(k) else { then(false); return }
                    self.markAsked(k)
                    backend.request(k) { r in
                        Task { @MainActor in
                            self.states[k] = r
                            self.track(.permission(kind: k.rawValue, granted: r == .granted))
                            then(r == .granted)
                        }
                    }
                }
            }
        }
    }

    /// 设置里的状态行：拒绝 / 不支持时才有（给了或没问过都不画）
    public func statusRow(_ k: OptionalAuthKind, state: AuthState? = nil) -> AuthStatusRow? {
        let s = state ?? self.state(k)
        guard s == .denied || s == .unsupported else { return nil }
        let spec = AuthTable.spec(k)
        return AuthStatusRow(kind: k, title: spec.statusTitle(), detail: s == .unsupported ? L("这台 Mac 不支持这一项。") : spec.degradedText(), settingsURL: spec.settingsURL)
    }
}

/// 设置里的授权状态行：被拒绝时一句降级说明 +「去系统设置」，各处共用这一份
struct AuthStatusRowView: View {
    let row: AuthStatusRow
    var body: some View {
        SettingsRow(row.title, detail: row.detail) {
            Button(L("去系统设置")) { if let u = URL(string: row.settingsURL) { NSWorkspace.shared.open(u) } }
        }
    }
}
