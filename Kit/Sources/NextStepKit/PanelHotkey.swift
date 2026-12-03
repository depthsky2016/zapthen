import Foundation
import Combine

/// 卡 13（0.14.0）：⌥空格（可改）用键盘叫出随手面板的纯逻辑。
/// 组合键向系统登记用 Carbon `RegisterEventHotKey`（App 层 `HotKey`）：只登记一个组合键，不读任何按键，也不要权限。
/// 2026-10-29 作者：目标是用 Zapthen 替掉 uTools，所以不处理、不提示和别的 App 的快捷键冲突；登记失败只给一句中性提示。
public enum PanelHotkey {
    /// 登记结果：registered 已登记；failed 系统没接受（或和本 App 另外两个快捷键撞了）；off 用户关掉了
    public enum Registration: String, Sendable { case registered, failed, off }

    public enum PressAction: Equatable { case show, dismiss }

    /// 按下组合键：随手面板已经显示着，就收起；否则（没面板，或者开着的是别的面板）出随手面板
    public static func pressAction(panelVisible: Bool, homePanel: Bool) -> PressAction {
        panelVisible && homePanel ? .dismiss : .show
    }

    /// 要不要去向系统登记：开着、组合键合法、没和本 App 另外两个快捷键撞（撞了两个处理器会抢同一个键）
    public static func shouldRegister(enabled: Bool, spec: HotKeySpec, others: [HotKeySpec]) -> Bool {
        enabled && spec.isValid && !others.contains(spec)
    }

    /// 登记之后的结果。`attempted` 是 shouldRegister 的值；`succeeded` 是系统有没有接受
    public static func result(enabled: Bool, attempted: Bool, succeeded: Bool) -> Registration {
        guard enabled else { return .off }
        return attempted && succeeded ? .registered : .failed
    }

    /// 设置页「快捷键」那一行下面的说明；nil = 不用说
    public static func note(result: Registration) -> String? {
        result == .failed ? L("快捷键未生效，换一个试试") : nil
    }

    /// 遥测里的组合键档位：只分「默认」和「自定义」，不记具体组合
    public static func comboBucket(_ spec: HotKeySpec) -> String { spec == .panelDefault ? "default" : "custom" }
}

/// 面板快捷键此刻的登记结果：App 层登记后写入，设置页读来显示提示
@MainActor
public final class PanelHotkeyStatus: ObservableObject {
    public static let shared = PanelHotkeyStatus()
    @Published public var result: PanelHotkey.Registration = .off
    public init() {}
}
