import Foundation

/// 剪贴板历史保留多久（0.59.0）。用户在「设置 → 剪贴板 → 历史保留多久」里选，
/// 不再由 App 定死一个天数，也不再按条数截断。
///
/// `forever` 只表示「不按时间淘汰」：图片仍有单张 20 MB / 总量 1 GB 的磁盘护栏，
/// 由 `Store.enforceImageBudgetLocked` 负责，固定（pinned）的条目不受影响。
public enum ClipRetention: String, CaseIterable, Identifiable, Sendable {
    case oneDay = "1d"
    case oneWeek = "7d"
    case oneMonth = "30d"
    case forever = "forever"

    /// 新装和从旧版升级都落 30 天：与 0.58.x 的行为一致，不悄悄把历史变成永久。
    public static let `default`: ClipRetention = .oneMonth

    public var id: String { rawValue }

    /// nil = 不按时间淘汰（永久）。写入 `UserDefaults` 与遥测都只使用 `rawValue`。
    public var maxAge: TimeInterval? {
        switch self {
        case .oneDay: return 86_400
        case .oneWeek: return 7 * 86_400
        case .oneMonth: return 30 * 86_400
        case .forever: return nil
        }
    }

    /// 设置页下拉菜单里显示的名字，跟随界面语言
    public var title: String {
        switch self {
        case .oneDay: return L("1 天")
        case .oneWeek: return L("7 天")
        case .oneMonth: return L("30 天")
        case .forever: return L("永久")
        }
    }
}
