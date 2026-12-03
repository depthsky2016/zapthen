import Foundation

/// 选中小条相关的用户设置。读写都走 UserDefaults，默认值就是「装好即用」。
public struct BarSettings {
    public static let enabledKey = "barEnabled"
    public static let excludedKey = "barExcludedApps"
    public static let pausedUntilKey = "barPausedUntil"
    public static let copyFallbackKey = "barCopyFallbackApps"
    public static let hotkeyCodeKey = "hotkeyCode"
    public static let hotkeyModsKey = "hotkeyMods"
    /// 0.10.0 build 22～23 的「左键按住不动」开关（build 24 撤掉，只用来迁移）
    public static let legacyLongPressKey = "barLongPress"
    public static let rightPressKey = "rightPress"
    /// 长按右键因系统反复判超时被自动关掉（菜单栏出一行提示，用户重新打开开关时清掉）
    public static let rightPressAutoPausedKey = "rightPressAutoPaused"
    /// 卡 15：长按右键要按住多久（秒）
    public static let rightPressHoldKey = "rightPressHold"
    public static let clipHistoryKey = "clipHistory"
    /// 0.59.0：剪贴板历史保留多久（1 天 / 7 天 / 30 天 / 永久），默认 30 天
    public static let clipRetentionKey = "clipRetention"
    public static let excerptFormatKey = "excerptFormat"
    /// 卡 11：复制到网址时去掉跟踪参数（默认开）
    public static let linkCleanKey = "linkClean"
    public static let clipHotkeyCodeKey = "clipHotkeyCode"
    public static let clipHotkeyModsKey = "clipHotkeyMods"
    /// 卡 13：用快捷键叫出随手面板（默认开，默认 ⌥空格）
    public static let screenshotEnabledKey = "screenshotEnabled"
    public static let screenshotHotkeyCodeKey = "screenshotHotkeyCode"
    public static let screenshotHotkeyModsKey = "screenshotHotkeyMods"
    public static let panelHotkeyEnabledKey = "panelHotkeyEnabled"
    public static let panelHotkeyCodeKey = "panelHotkeyCode"
    public static let panelHotkeyModsKey = "panelHotkeyMods"
    /// 卡 18：输入缩写自动展开片段（默认关；关着时进程里不装任何键盘监听）
    public static let snippetExpandKey = "snippetExpand"

    /// 默认不弹的 App：密码管理器、钥匙串。用户改过列表之后就以用户的为准。
    public static let defaultExcluded = [
        "com.1password.1password", "com.agilebits.onepassword7", "com.apple.keychainaccess", "com.apple.Passwords",
    ]

    /// 默认走「拷贝」取词的 App：微信聊天气泡里的选区，辅助功能读不到（焦点元素没有 AXSelectedText）。用户改过列表之后就以用户的为准。
    public static let defaultCopyFallback = ["com.tencent.xinWeChat"]

    let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public var enabled: Bool {
        get { defaults.object(forKey: Self.enabledKey) == nil ? true : defaults.bool(forKey: Self.enabledKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.enabledKey) }
    }
    public var excluded: [String] {
        get { defaults.stringArray(forKey: Self.excludedKey) ?? Self.defaultExcluded }
        nonmutating set { defaults.set(newValue, forKey: Self.excludedKey) }
    }
    public var copyFallbackApps: [String] {
        get { defaults.stringArray(forKey: Self.copyFallbackKey) ?? Self.defaultCopyFallback }
        nonmutating set { defaults.set(newValue, forKey: Self.copyFallbackKey) }
    }
    public var pausedUntil: Date? {
        get {
            let t = defaults.double(forKey: Self.pausedUntilKey)
            return t > 0 ? Date(timeIntervalSince1970: t) : nil
        }
        nonmutating set { defaults.set(newValue?.timeIntervalSince1970 ?? 0, forKey: Self.pausedUntilKey) }
    }
    public var hotkey: HotKeySpec {
        get {
            guard defaults.object(forKey: Self.hotkeyCodeKey) != nil else { return .default }
            return HotKeySpec(keyCode: UInt32(defaults.integer(forKey: Self.hotkeyCodeKey)),
                              modifiers: UInt32(defaults.integer(forKey: Self.hotkeyModsKey)))
        }
        nonmutating set {
            defaults.set(Int(newValue.keyCode), forKey: Self.hotkeyCodeKey)
            defaults.set(Int(newValue.modifiers), forKey: Self.hotkeyModsKey)
        }
    }

    /// 「长按右键出现粘贴与复制」，默认关；关着时进程里不装任何事件监听
    public var rightPressEnabled: Bool {
        get { defaults.bool(forKey: Self.rightPressKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.rightPressKey) }
    }
    public var rightPressAutoPaused: Bool {
        get { defaults.bool(forKey: Self.rightPressAutoPausedKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.rightPressAutoPausedKey) }
    }
    /// 长按右键按住多久算数：只认 0.25 / 0.3 / 0.4 / 0.5，其余（含没设过）回默认 0.3
    public var rightPressHold: TimeInterval {
        get {
            guard defaults.object(forKey: Self.rightPressHoldKey) != nil else { return RightPressMachine.defaultHoldDelay }
            let v = defaults.double(forKey: Self.rightPressHoldKey)
            return RightPressMachine.holdChoices.first { abs($0 - v) < 0.001 } ?? RightPressMachine.defaultHoldDelay
        }
        nonmutating set { defaults.set(newValue, forKey: Self.rightPressHoldKey) }
    }
    public var rightPressHoldMs: Int { Int((rightPressHold * 1000).rounded()) }
    /// 右键当场放行的 App：不弹小条的 App + 常用右键拖动的 App（绘图 / 3D / 游戏 / 虚拟机 / 远程桌面）
    public var rightPressPassThrough: Set<String> { Set(excluded).union(RightPressMachine.defaultPassThrough) }

    /// 左键按住（build 22～23）撤掉后，把它的开关值迁到「长按右键」。只跑一次：迁完写下 `rightPress`，以后不再看。
    /// - 旧开关有值 → 照抄；
    /// - 旧开关没动过，但上次运行的是 0.10.0 候选（左键按住默认开）→ 开；
    /// - 其余（新装、从 0.9.x 及更早升级）→ 关（新开关默认关）。
    /// 必须在 Telemetry 刷新「上次版本」之前调用。返回迁移结果（nil = 早已迁过），给启动日志用。
    @discardableResult
    public func migrateLegacyLongPress() -> Bool? {
        guard defaults.object(forKey: Self.rightPressKey) == nil else { return nil }
        let value: Bool
        if defaults.object(forKey: Self.legacyLongPressKey) != nil {
            value = defaults.bool(forKey: Self.legacyLongPressKey)
        } else {
            value = defaults.string(forKey: Telemetry.lastVersionKey)?.hasPrefix("0.10.") == true
        }
        defaults.set(value, forKey: Self.rightPressKey)
        defaults.removeObject(forKey: Self.legacyLongPressKey)
        return value
    }
    /// 摘录格式：引号 + 🔗《标题》链接（默认）/ Markdown
    public var excerptFormat: ExcerptFormat {
        get { defaults.string(forKey: Self.excerptFormatKey).flatMap(ExcerptFormat.init(rawValue:)) ?? .auto }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.excerptFormatKey) }
    }
    /// 复制到网址时去掉跟踪参数，默认开（卡 11）
    public var linkCleanEnabled: Bool {
        get { defaults.object(forKey: Self.linkCleanKey) == nil ? true : defaults.bool(forKey: Self.linkCleanKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.linkCleanKey) }
    }
    /// 剪贴板历史，默认关（打开后才会记下复制过的纯文本）
    public var clipHistoryEnabled: Bool {
        get { defaults.bool(forKey: Self.clipHistoryKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.clipHistoryKey) }
    }
    /// 0.59.0：历史保留多久，默认 30 天。读到不认识的值（旧版 / 手工改过 plist）回默认，不把历史误删成 1 天。
    public var clipRetention: ClipRetention {
        get {
            guard let raw = defaults.string(forKey: Self.clipRetentionKey),
                  let value = ClipRetention(rawValue: raw) else { return .default }
            return value
        }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.clipRetentionKey) }
    }
    /// 剪贴板列表的全局快捷键，默认 ⌃⌥V
    public var clipHotkey: HotKeySpec {
        get {
            guard defaults.object(forKey: Self.clipHotkeyCodeKey) != nil else { return .clipDefault }
            return HotKeySpec(keyCode: UInt32(defaults.integer(forKey: Self.clipHotkeyCodeKey)),
                              modifiers: UInt32(defaults.integer(forKey: Self.clipHotkeyModsKey)))
        }
        nonmutating set {
            defaults.set(Int(newValue.keyCode), forKey: Self.clipHotkeyCodeKey)
            defaults.set(Int(newValue.modifiers), forKey: Self.clipHotkeyModsKey)
        }
    }

    /// 0.22.0：「截图」——把屏幕上框选的一块放进剪贴板的入口（粘贴列表第一行 / 面板 / 菜单栏 / 快捷键）。默认关
    public var screenshotEnabled: Bool {
        get { defaults.bool(forKey: Self.screenshotEnabledKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.screenshotEnabledKey) }
    }
    /// 截图的全局快捷键：默认没有（不占用任何组合键），用户自己录
    public var screenshotHotkey: HotKeySpec? {
        get {
            guard defaults.object(forKey: Self.screenshotHotkeyCodeKey) != nil else { return nil }
            return HotKeySpec(keyCode: UInt32(defaults.integer(forKey: Self.screenshotHotkeyCodeKey)), modifiers: UInt32(defaults.integer(forKey: Self.screenshotHotkeyModsKey)))
        }
        nonmutating set {
            if let v = newValue {
                defaults.set(Int(v.keyCode), forKey: Self.screenshotHotkeyCodeKey)
                defaults.set(Int(v.modifiers), forKey: Self.screenshotHotkeyModsKey)
            } else {
                defaults.removeObject(forKey: Self.screenshotHotkeyCodeKey)
                defaults.removeObject(forKey: Self.screenshotHotkeyModsKey)
            }
        }
    }

    /// 卡 13：用快捷键打开随手面板，默认开
    public var panelHotkeyEnabled: Bool {
        get { defaults.object(forKey: Self.panelHotkeyEnabledKey) == nil ? true : defaults.bool(forKey: Self.panelHotkeyEnabledKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.panelHotkeyEnabledKey) }
    }
    /// 随手面板的全局快捷键，默认 ⌥空格
    public var panelHotkey: HotKeySpec {
        get {
            guard defaults.object(forKey: Self.panelHotkeyCodeKey) != nil else { return .panelDefault }
            return HotKeySpec(keyCode: UInt32(defaults.integer(forKey: Self.panelHotkeyCodeKey)),
                              modifiers: UInt32(defaults.integer(forKey: Self.panelHotkeyModsKey)))
        }
        nonmutating set {
            defaults.set(Int(newValue.keyCode), forKey: Self.panelHotkeyCodeKey)
            defaults.set(Int(newValue.modifiers), forKey: Self.panelHotkeyModsKey)
        }
    }

    /// 输入缩写自动展开片段，默认关
    public var snippetExpandEnabled: Bool {
        get { defaults.bool(forKey: Self.snippetExpandKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.snippetExpandKey) }
    }

    public func detectorConfig() -> SelectionDetector.Config {
        SelectionDetector.Config(enabled: enabled, excluded: Set(excluded), pausedUntil: pausedUntil)
    }
}

/// 全局快捷键：Carbon 键码 + Carbon 修饰键位（cmdKey 256 / shiftKey 512 / optionKey 2048 / controlKey 4096）
public struct HotKeySpec: Equatable, Hashable, Sendable {
    public var keyCode: UInt32
    public var modifiers: UInt32
    public init(keyCode: UInt32, modifiers: UInt32) { self.keyCode = keyCode; self.modifiers = modifiers }

    public static let cmd: UInt32 = 256, shift: UInt32 = 512, option: UInt32 = 2048, control: UInt32 = 4096
    public static let `default` = HotKeySpec(keyCode: 45, modifiers: control | option)    // ⌃⌥N
    public static let clipDefault = HotKeySpec(keyCode: 9, modifiers: control | option)   // ⌃⌥V
    public static let panelDefault = HotKeySpec(keyCode: 49, modifiers: option)           // ⌥空格

    /// 修饰键 + 键名，如「⌃⌥N」
    public var display: String {
        var s = ""
        if modifiers & Self.control != 0 { s += "⌃" }
        if modifiers & Self.option != 0 { s += "⌥" }
        if modifiers & Self.shift != 0 { s += "⇧" }
        if modifiers & Self.cmd != 0 { s += "⌘" }
        return s + (keyCode == 49 ? L("空格") : (Self.keyNames[keyCode] ?? L("键%lld", Int(keyCode))))   // 空格每次现取，切换界面语言立即生效
    }

    /// 全局快捷键至少要带一个 ⌃ / ⌥ / ⌘，否则会吃掉正常打字
    public var isValid: Bool { modifiers & (Self.control | Self.option | Self.cmd) != 0 }

    static let keyNames: [UInt32: String] = [
        0: "A", 11: "B", 8: "C", 2: "D", 14: "E", 3: "F", 5: "G", 4: "H", 34: "I", 38: "J", 40: "K", 37: "L", 46: "M",
        45: "N", 31: "O", 35: "P", 12: "Q", 15: "R", 1: "S", 17: "T", 32: "U", 9: "V", 13: "W", 7: "X", 16: "Y", 6: "Z",
        29: "0", 18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9",
        49: L("空格"), 36: "↩", 48: "⇥", 51: "⌫", 123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        27: "-", 24: "=", 33: "[", 30: "]", 41: ";", 39: "'", 43: ",", 47: ".", 44: "/", 42: "\\", 50: "`",
    ]
}
