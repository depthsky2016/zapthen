import CoreFoundation

// 0.58.0 菜单栏图标间距：系统的全局隐藏设置 NSStatusItemSpacing / NSStatusItemSelectionPadding，对所有 App 的菜单栏图标都生效，
// 各 App 重新打开或重新登录后才用上新值。这两项写在系统里，关掉收纳、退出或卸载 Zapthen 都不会自动还原，要选回「系统默认」。

public enum MenuBarSpacing: String, CaseIterable, Sendable {
    case system, compact, tight

    static let spacingKey = "NSStatusItemSpacing"
    static let paddingKey = "NSStatusItemSelectionPadding"

    var values: (spacing: Int, padding: Int)? {
        switch self {
        case .system: return nil
        case .compact: return (10, 8)
        case .tight: return (6, 4)
        }
    }

    static func from(spacing: Int?, padding: Int?) -> MenuBarSpacing {
        allCases.first { c in c.values.map { $0.spacing == spacing && $0.padding == padding } ?? (spacing == nil && padding == nil) } ?? .system
    }
}

public struct MenuBarSpacingStore: Sendable {
    public var read: @Sendable (String) -> Int?
    public var write: @Sendable (String, Int?) -> Void

    public init(read: @escaping @Sendable (String) -> Int?, write: @escaping @Sendable (String, Int?) -> Void) {
        self.read = read; self.write = write
    }

    /// 全局域、当前用户、当前主机，等于 `defaults -currentHost write -globalDomain`
    public static let live = MenuBarSpacingStore(
        read: { CFPreferencesCopyValue($0 as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost) as? Int },
        write: { key, value in
            CFPreferencesSetValue(key as CFString, value.map { $0 as CFNumber }, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
            CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        })

    public var current: MenuBarSpacing { .from(spacing: read(MenuBarSpacing.spacingKey), padding: read(MenuBarSpacing.paddingKey)) }

    public func apply(_ choice: MenuBarSpacing) {
        write(MenuBarSpacing.spacingKey, choice.values?.spacing)
        write(MenuBarSpacing.paddingKey, choice.values?.padding)
    }
}
