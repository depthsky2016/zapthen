import Foundation

/// 卡 12：系统设置面板表。写死，不扫系统。
/// 链接格式 `x-apple.systempreferences:<面板扩展 ID>`，扩展 ID 逐个对过 macOS 26 的
/// `/System/Library/ExtensionKit/Extensions/*.appex`（`EXExtensionPointIdentifier = com.apple.Settings.extension.ui`）里登记的 `CFBundleIdentifier`，
/// 对不上的不进表（核对记录见 docs/dev-log.md 0.13.0）。
public struct SystemSettingsItem: Equatable, Sendable, Identifiable {
    public let id: String
    /// 中文名；同时是本地化键（纯 ASCII 的品牌名不翻译）
    public let zh: String
    public let en: String
    /// 额外的搜索词（俗称、英文别名）
    public let aliases: [String]
    /// `x-apple.systempreferences:` 后面的面板扩展 ID
    public let paneID: String
    public let symbol: String

    public var url: URL { URL(string: "x-apple.systempreferences:" + paneID)! }
    /// 界面上显示的名字（跟着界面语言）
    public var displayName: String { zh.unicodeScalars.contains { $0.value > 0x2E7F } ? L(zh) : zh }
    /// 参与匹配的全部名字：当前语言显示名 + 中文 + 英文 + 别名
    public var searchNames: [String] { [displayName, zh, en] + aliases }
}

public enum SystemSettingsCatalog {
    private static func item(_ id: String, _ zh: String, _ en: String, _ pane: String, _ symbol: String, _ aliases: [String] = []) -> SystemSettingsItem {
        SystemSettingsItem(id: id, zh: zh, en: en, aliases: aliases, paneID: pane, symbol: symbol)
    }

    public static let items: [SystemSettingsItem] = [
        item("wifi", "Wi‑Fi", "Wi-Fi", "com.apple.wifi-settings-extension", "wifi", ["无线网", "无线局域网", "wlan", "wifi"]),
        item("bluetooth", LKey("蓝牙"), "Bluetooth", "com.apple.BluetoothSettings", "dot.radiowaves.right"),
        item("network", LKey("网络"), "Network", "com.apple.Network-Settings.extension", "network", ["以太网", "ethernet"]),
        item("vpn", "VPN", "VPN", "com.apple.NetworkExtensionSettingsUI.NESettingsUIExtension", "lock.shield"),
        item("displays", LKey("显示器"), "Displays", "com.apple.Displays-Settings.extension", "display", ["屏幕", "分辨率", "亮度", "夜览"]),
        item("sound", LKey("声音"), "Sound", "com.apple.Sound-Settings.extension", "speaker.wave.2", ["音量", "扬声器", "麦克风", "volume"]),
        item("notifications", LKey("通知"), "Notifications", "com.apple.Notifications-Settings.extension", "bell.badge"),
        item("focus", LKey("专注模式"), "Focus", "com.apple.Focus-Settings.extension", "moon", ["勿扰", "勿扰模式", "do not disturb"]),
        item("screentime", LKey("屏幕使用时间"), "Screen Time", "com.apple.Screen-Time-Settings.extension", "hourglass"),
        item("privacy", LKey("隐私与安全性"), "Privacy & Security", "com.apple.settings.PrivacySecurity.extension", "hand.raised", ["权限", "辅助功能权限", "filevault", "防火墙", "privacy", "security"]),
        item("accessibility", LKey("辅助功能"), "Accessibility", "com.apple.Accessibility-Settings.extension", "accessibility", ["旁白", "缩放", "voiceover"]),
        item("keyboard", LKey("键盘"), "Keyboard", "com.apple.Keyboard-Settings.extension", "keyboard", ["快捷键", "输入法", "听写", "shortcuts"]),
        item("trackpad", LKey("触控板"), "Trackpad", "com.apple.Trackpad-Settings.extension", "rectangle.and.hand.point.up.left", ["轻点来点按", "触摸板", "touchpad"]),
        item("mouse", LKey("鼠标"), "Mouse", "com.apple.Mouse-Settings.extension", "computermouse", ["滚动方向"]),
        item("battery", LKey("电池"), "Battery", "com.apple.Battery-Settings.extension", "battery.100", ["电源", "低电量模式", "power"]),
        item("general", LKey("通用"), "General", "com.apple.systempreferences.GeneralSettings", "gearshape", ["关于本机", "about"]),
        item("softwareupdate", LKey("软件更新"), "Software Update", "com.apple.Software-Update-Settings.extension", "arrow.triangle.2.circlepath", ["系统更新", "update"]),
        item("storage", LKey("储存空间"), "Storage", "com.apple.settings.Storage", "internaldrive", ["磁盘", "存储空间", "存储", "disk"]),
        item("desktopdock", LKey("桌面与程序坞"), "Desktop & Dock", "com.apple.Desktop-Settings.extension", "dock.rectangle", ["程序坞", "调度中心", "台前调度", "热角", "dock", "stage manager"]),
        item("appearance", LKey("外观"), "Appearance", "com.apple.Appearance-Settings.extension", "circle.lefthalf.filled", ["深色模式", "浅色模式", "dark mode"]),
        item("wallpaper", LKey("墙纸"), "Wallpaper", "com.apple.Wallpaper-Settings.extension", "photo", ["壁纸", "屏幕保护程序"]),
        item("controlcenter", LKey("控制中心"), "Control Center", "com.apple.ControlCenter-Settings.extension", "switch.2", ["菜单栏"]),
        item("lockscreen", LKey("锁定屏幕"), "Lock Screen", "com.apple.Lock-Screen-Settings.extension", "lock"),
        item("loginitems", LKey("登录项"), "Login Items", "com.apple.LoginItems-Settings.extension", "person.crop.circle.badge.checkmark", ["开机启动", "开机自启", "后台项目", "startup"]),
        item("siri", "Siri", "Siri", "com.apple.Siri-Settings.extension", "waveform"),
        item("spotlight", LKey("聚焦"), "Spotlight", "com.apple.Spotlight-Settings.extension", "magnifyingglass", ["聚焦搜索"]),
        item("printers", LKey("打印机与扫描仪"), "Printers & Scanners", "com.apple.Print-Scan-Settings.extension", "printer", ["打印机", "扫描仪", "printer"]),
        item("datetime", LKey("日期与时间"), "Date & Time", "com.apple.Date-Time-Settings.extension", "clock", ["时区", "时间", "timezone"]),
        item("language", LKey("语言与地区"), "Language & Region", "com.apple.Localization-Settings.extension", "globe", ["语言", "地区", "language"]),
        item("sharing", LKey("共享"), "Sharing", "com.apple.Sharing-Settings.extension", "person.2.wave.2", ["隔空投送", "文件共享", "远程登录", "airdrop"]),
        item("timemachine", LKey("时间机器"), "Time Machine", "com.apple.Time-Machine-Settings.extension", "clock.arrow.circlepath", ["备份", "backup"]),
        item("touchid", LKey("触控 ID 与密码"), "Touch ID & Password", "com.apple.Touch-ID-Settings.extension", "touchid", ["指纹", "登录密码"]),
        item("users", LKey("用户与群组"), "Users & Groups", "com.apple.Users-Groups-Settings.extension", "person.2", ["用户", "账户"]),
        item("appleid", "Apple ID", "Apple ID", "com.apple.systempreferences.AppleIDSettings", "person.crop.circle", ["iCloud", "apple账户"]),
        item("internetaccounts", LKey("互联网账户"), "Internet Accounts", "com.apple.Internet-Accounts-Settings.extension", "at", ["邮箱账户"]),
    ]

    public static func byID(_ id: String) -> SystemSettingsItem? { items.first { $0.id == id } }
}
