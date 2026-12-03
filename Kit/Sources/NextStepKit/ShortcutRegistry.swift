import Foundation
import Combine

// 0.28.0（卡 28）：快捷键注册表。每个「按一下就能做」的功能在这里登记一条命令（id、名字、所属设置页和组、默认键、做什么），
// 设置里的录制器、「全部快捷键」总览、冲突检查、设置搜索、App 层向系统登记组合键全部读这一份。
// 纯逻辑：不碰系统权限与界面，系统快捷键的读取由 `SystemHotkeys` 的闭包注入，单测直接测。
//
// 存储：旧的四个键（手动呼出 / 粘贴列表 / 随手面板 / 截图）原样读原来的 UserDefaults 键，不迁移；
// 新增的每条命令各存一对 `shortcut.<id>.code / .mods`。「清除」对有默认键的命令另记一个 `shortcut.<id>.cleared`，没有则读回默认。

// MARK: 命令

/// 按下组合键后做什么（App 层的 `perform` 逐个对应）
public enum ShortcutAction: Equatable, Sendable {
    case showPanel, pasteList, selectionActions, screenshot, recognizeClipboardImage
    case newNote, openNotes, openSettings
    /// 打开小工具窗口并定位到某个工具（nil = 停在上次用的）
    case openToolsWindow(ToolID?)
    /// 叫出随手面板并把关键词打进搜索框
    case panelQuery(String)
    case timerStart, timerStop, keepAwakeToggle
    case openPinned(String)
    /// 0.31.0：健康提醒——记一杯水、暂停提醒 1 小时
    case healthCup, healthPause
    /// 0.33.0：打开文件架（临时 + 常用）
    case openShelf
    /// 0.34.0：命令表补的几种动作。它们不是快捷键命令（没有对应的设置行），只是面板里的结果行、菜单项、固定的格子也要执行，
    /// 为了「执行只有一条路径」收进同一个枚举
    case healthResume
    case timerStartSpec(TimerSpec)
    case timerControl(TimerAction)
    case keepAwakeStart(KeepAwakeChoice)
    case keepAwakeStop
    /// 0.34.0：命令表里新登记的命令（`CommandSpec`），按 id 找执行闭包
    case command(String)
}

public enum ShortcutID {
    public static let panel = "panel", clip = "clip", call = "call", screenshot = "screenshot"
    public static let newNote = "newNote", openNotes = "openNotes", openTools = "openTools", openSettings = "openSettings"
    public static let healthCup = "health.cup", healthPause = "health.pause"
    public static let shelf = "shelf"
    public static let ocr = "ocr", timerStart = "timer.start", timerStop = "timer.stop", keepAwake = "keepAwake", menuBarTidy = "menuBarTidy"
    public static func tool(_ p: ToolPlugin) -> String { "tool." + p.rawValue }
    public static let pinnedPrefix = "pinned."
    public static func pinned(_ entryID: String) -> String { pinnedPrefix + entryID }

    /// 遥测里的命令名：核心功能照实记，小工具和常驻快捷方式只记类别（不带工具名与条目 id）
    public static func telemetryName(_ id: String) -> String {
        if id.hasPrefix(pinnedPrefix) { return "pinned" }
        let core: Set<String> = [panel, clip, call, screenshot, newNote, openNotes, openTools, openSettings, ocr, timerStart, timerStop, keepAwake, shelf]
        return core.contains(id) ? id.replacingOccurrences(of: ".", with: "_") : "tool"
    }

    /// 设置搜索 / 总览跳转用的行标识（`SettingsNavigator.focusRow`）
    public static func focus(_ id: String) -> String { "shortcut." + id }
}

public struct ShortcutCommand: Identifiable, Equatable, Sendable {
    public enum Kind: Sendable { case core, tool, pinned }
    public let id: String
    /// 总览和冲突提示里叫它的名字
    public let title: String
    /// 录制器那一行的标题
    public let recorderTitle: String
    public let page: SettingsRootView.Page
    /// 它在设置页里所在的那一组的名字
    public let group: String
    public let kind: Kind
    public let defaultSpec: HotKeySpec?
    public let action: ShortcutAction
    /// 录在哪个小工具的展开区里
    public let owner: ToolPlugin?
    public let symbol: String
    /// 0.34.0：命令表的几个开关。老命令默认「能固定、能绑键、不进菜单、没有面板口令」
    public var canPin = true
    public var canBind = true
    public var inMenu = false

    /// 从总览点进去时的定位：小工具走 `focusPlugin`，其余走 `focusRow`
    public var focus: String { owner?.rawValue ?? ShortcutID.focus(id) }
}

/// 注册表依赖的外部状态
public struct ShortcutContext: Sendable {
    public var plugins: Set<ToolPlugin>
    public var pinned: [PinnedEntry]
    public var panelEnabled: Bool
    public var screenshotEnabled: Bool
    public init(plugins: Set<ToolPlugin> = [], pinned: [PinnedEntry] = [], panelEnabled: Bool = true, screenshotEnabled: Bool = false) {
        self.plugins = plugins; self.pinned = pinned; self.panelEnabled = panelEnabled; self.screenshotEnabled = screenshotEnabled
    }
}

extension ToolPlugin {
    struct ShortcutSpec {
        let id: String
        let title: String
        let recorderTitle: String
        let action: ShortcutAction
    }

    /// 0.28.0：这个小工具的快捷键做什么。按工具性质选一种：
    /// - 有表单的日常工具（汇率、房贷、个税、日期…）：打开「小工具」窗口并定位到它——表单要填好几项，窗口比面板合适；
    /// - 面板里一句话 / 前缀命令的开发者类工具和网页快开：叫出随手面板并打好关键词，接着打内容就行；
    /// - 文字识别、计时器、防休眠：各自做一件事；
    /// - 访达里选中文件才用的（图片处理、PDF、抠图、重命名）：先要选文件，一键叫不出来，不提供快捷键。
    var shortcutSpecs: [ShortcutSpec] {
        let generic = L("这一项的快捷键")
        func one(_ action: ShortcutAction) -> [ShortcutSpec] { [.init(id: ShortcutID.tool(self), title: title, recorderTitle: generic, action: action)] }
        if let t = tool { return one(.openToolsWindow(t)) }
        switch self {
        case .json: return one(.panelQuery("json "))
        case .encoding: return one(.panelQuery("base64 "))
        case .hash: return one(.panelQuery("md5 "))
        case .uuid: return one(.panelQuery("uuid "))
        case .textCase: return one(.panelQuery("snake "))
        case .radix: return one(.panelQuery("hex "))
        case .qr: return one(.panelQuery("qr "))
        case .kill: return one(.panelQuery("kill "))
        case .webShortcut: return one(.panelQuery("bd "))
        case .ocr: return [.init(id: ShortcutID.ocr, title: L("识别剪贴板里的图的文字"), recorderTitle: L("识别文字快捷键"), action: .recognizeClipboardImage)]
        case .timer:
            return [.init(id: ShortcutID.timerStart, title: L("开始番茄钟"), recorderTitle: L("开始番茄钟快捷键"), action: .timerStart),
                    .init(id: ShortcutID.timerStop, title: L("停止计时"), recorderTitle: L("停止计时快捷键"), action: .timerStop)]
        case .keepAwake: return [.init(id: ShortcutID.keepAwake, title: L("防休眠开关"), recorderTitle: L("防休眠快捷键"), action: .keepAwakeToggle)]
        case .menuBarTidy: return [.init(id: ShortcutID.menuBarTidy, title: L("收起 / 放出菜单栏图标"), recorderTitle: L("收起 / 放出快捷键"), action: .command(MenuBarTidy.toggleCommandID))]
        case .health:
            return [.init(id: ShortcutID.healthCup, title: L("记一杯水"), recorderTitle: L("记一杯水快捷键"), action: .healthCup),
                    .init(id: ShortcutID.healthPause, title: L("暂停提醒 1 小时"), recorderTitle: L("暂停提醒快捷键"), action: .healthPause)]
        default: return []      // image / pdf / pdfImage / cutout / rename
        }
    }
}

public enum ShortcutRegistry {
    /// 卡 60：核心命令 + 已加载小工具自带的命令，只取决于（加载了哪些小工具、截图开没开、界面语言），启动时被重建约 12 次、每次叫出面板又 2 次。
    /// 按这三样当 key 存一份（`Derived`）；输入变了 key 就变，取到的是另一份，不会过期。
    /// 命令表里登记的命令（标题闭包可能读网站名、包名这类会变的东西）和常驻快捷方式每次现取，不进缓存。
    struct SkeletonKey: Hashable {
        let plugins: Set<ToolPlugin>
        let screenshot: Bool
        let language: String
    }
    static let skeletons = Derived<SkeletonKey, [ShortcutCommand]>(capacity: 8)

    /// 当前能用的全部命令，按「核心 → 已加载的小工具 → 常驻快捷方式」排。没加载的小工具、没打开的截图不出现
    public static func commands(_ ctx: ShortcutContext, table: CommandTable = .shared) -> [ShortcutCommand] {
        let key = SkeletonKey(plugins: ctx.plugins, screenshot: ctx.screenshotEnabled, language: Localizer.effectiveLanguage)
        return assemble(skeletons.value(for: key) { buildSkeleton(ctx) }, ctx, table)
    }

    /// 核心命令 + 已加载小工具自带的命令（缓存的那一段）；`ShortcutCenter.spec` 只问存在与否和默认键时用
    static func skeleton(_ ctx: ShortcutContext) -> [ShortcutCommand] {
        let key = SkeletonKey(plugins: ctx.plugins, screenshot: ctx.screenshotEnabled, language: Localizer.effectiveLanguage)
        return skeletons.value(for: key) { buildSkeleton(ctx) }
    }

    /// 不走缓存的版本（每次从零建）：只给单测对照「缓存前后逐项一致」用
    static func commandsUncached(_ ctx: ShortcutContext, table: CommandTable = .shared) -> [ShortcutCommand] {
        assemble(buildSkeleton(ctx), ctx, table)
    }

    private static func assemble(_ skeleton: [ShortcutCommand], _ ctx: ShortcutContext, _ table: CommandTable) -> [ShortcutCommand] {
        var out = skeleton
        // 0.34.0：命令表里新登记的命令（插件没加载的不出现）
        for spec in table.specs where spec.plugin.map(ctx.plugins.contains) ?? true {
            var c = ShortcutCommand(id: spec.id, title: spec.title(), recorderTitle: L("这一项的快捷键"), page: .tools,
                                    group: spec.group?() ?? spec.plugin?.category.title ?? AppIdentity.productName,
                                    kind: spec.plugin == nil ? .core : .tool, defaultSpec: nil, action: .command(spec.id), owner: spec.plugin, symbol: spec.symbol)
            c.canPin = spec.canPin; c.canBind = spec.canBind; c.inMenu = spec.inMenu
            out.append(c)
        }
        for e in ctx.pinned {
            out.append(ShortcutCommand(id: ShortcutID.pinned(e.id), title: e.name, recorderTitle: L("这一项的快捷键"), page: .panel, group: L("常驻快捷方式"), kind: .pinned,
                                       defaultSpec: nil, action: .openPinned(e.id), owner: nil, symbol: e.symbol))
        }
        return out
    }

    /// 缓存前的完整实现里「核心 → 小工具」那一段，原样搬出来（顺序与内容不变）
    private static func buildSkeleton(_ ctx: ShortcutContext) -> [ShortcutCommand] {
        func core(_ id: String, _ title: String, _ rec: String, _ page: SettingsRootView.Page, _ group: String,
                  _ def: HotKeySpec?, _ action: ShortcutAction, _ symbol: String) -> ShortcutCommand {
            ShortcutCommand(id: id, title: title, recorderTitle: rec, page: page, group: group, kind: .core, defaultSpec: def, action: action, owner: nil, symbol: symbol)
        }
        var out: [ShortcutCommand] = [
            core(ShortcutID.panel, L("随手面板"), L("面板快捷键"), .panel, L("怎么叫出来"), .panelDefault, .showPanel, "command"),
            core(ShortcutID.call, L("对选中文字直接出动作列表"), L("对选中文字直接出动作列表"), .selection, L("小条"), .default, .selectionActions, "keyboard"),
            core(ShortcutID.clip, L("粘贴列表"), L("粘贴列表快捷键"), .clipboard, L("剪贴板历史"), .clipDefault, .pasteList, "list.clipboard"),
        ]
        if ctx.screenshotEnabled {
            out.append(core(ShortcutID.screenshot, L("截图"), L("截图快捷键"), .clipboard, L("截图"), nil, .screenshot, "camera.viewfinder"))
        }
        out += [
            core(ShortcutID.newNote, L("新建笔记"), L("新建笔记快捷键"), .notes, L("笔记"), nil, .newNote, "square.and.pencil"),
            core(ShortcutID.openNotes, L("打开笔记窗口"), L("打开笔记窗口快捷键"), .notes, L("笔记"), nil, .openNotes, "note.text"),
            core(ShortcutID.shelf, L("打开文件架"), L("打开文件架快捷键"), .shelf, L("文件架"), nil, .openShelf, "tray.full"),
            core(ShortcutID.openTools, L("打开小工具窗口"), L("打开小工具窗口快捷键"), .tools, L("小工具窗口"), nil, .openToolsWindow(nil), "wrench.and.screwdriver"),
            core(ShortcutID.openSettings, L("打开设置"), L("打开设置快捷键"), .general, L("启动与更新"), nil, .openSettings, "gearshape"),
        ]
        for p in ToolPlugin.allCases where ctx.plugins.contains(p) {
            for s in p.shortcutSpecs {
                out.append(ShortcutCommand(id: s.id, title: s.title, recorderTitle: s.recorderTitle, page: p.ownSettingsPage ?? .tools, group: p.category.title, kind: .tool,
                                           defaultSpec: nil, action: s.action, owner: p, symbol: p.symbol))
            }
        }
        return out
    }
}

// MARK: 存储

public struct ShortcutStore {
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// 旧的四个键沿用原来的 UserDefaults 键；其余各自一对新键
    static func keys(_ id: String) -> (code: String, mods: String) {
        switch id {
        case ShortcutID.call: return (BarSettings.hotkeyCodeKey, BarSettings.hotkeyModsKey)
        case ShortcutID.clip: return (BarSettings.clipHotkeyCodeKey, BarSettings.clipHotkeyModsKey)
        case ShortcutID.panel: return (BarSettings.panelHotkeyCodeKey, BarSettings.panelHotkeyModsKey)
        case ShortcutID.screenshot: return (BarSettings.screenshotHotkeyCodeKey, BarSettings.screenshotHotkeyModsKey)
        default: return ("shortcut.\(id).code", "shortcut.\(id).mods")
        }
    }
    static func clearedKey(_ id: String) -> String { "shortcut.\(id).cleared" }

    /// 卡 60：哪些设置键变了，快捷键才需要重新登记。命令的键（旧的四个沿用原键，其余 `shortcut.<id>.*`）、面板 / 截图的开关、
    /// 加载了哪些小工具（决定有哪些命令）、常驻快捷方式列表（每个固定条目也能绑键）。别的写入（遥测、索引、窗口位置…）都不相关。
    public static let registrationKeys: Set<String> = [
        BarSettings.hotkeyCodeKey, BarSettings.hotkeyModsKey, BarSettings.clipHotkeyCodeKey, BarSettings.clipHotkeyModsKey,
        BarSettings.screenshotEnabledKey, BarSettings.screenshotHotkeyCodeKey, BarSettings.screenshotHotkeyModsKey,
        BarSettings.panelHotkeyEnabledKey, BarSettings.panelHotkeyCodeKey, BarSettings.panelHotkeyModsKey,
        ToolPluginStore.key, ToolPluginStore.packsOffKey, PinnedEntryStore.key,
    ]
    public static let registrationKeyPrefixes = ["shortcut."]

    /// 此刻生效的组合键：清除过 → nil；存过 → 存的；否则默认（可能是 nil）
    public func spec(_ c: ShortcutCommand) -> HotKeySpec? { spec(id: c.id, default: c.defaultSpec) }

    public func spec(id: String, default def: HotKeySpec?) -> HotKeySpec? {
        if defaults.bool(forKey: Self.clearedKey(id)) { return nil }
        let k = Self.keys(id)
        guard defaults.object(forKey: k.code) != nil else { return def }
        return HotKeySpec(keyCode: UInt32(defaults.integer(forKey: k.code)), modifiers: UInt32(defaults.integer(forKey: k.mods)))
    }

    public func set(id: String, _ spec: HotKeySpec) {
        let k = Self.keys(id)
        defaults.set(Int(spec.keyCode), forKey: k.code)
        defaults.set(Int(spec.modifiers), forKey: k.mods)
        defaults.removeObject(forKey: Self.clearedKey(id))
    }

    /// 清除：不再有快捷键。有默认键的另记一个标记，免得读回默认
    public func clear(id: String, default def: HotKeySpec?) {
        let k = Self.keys(id)
        defaults.removeObject(forKey: k.code)
        defaults.removeObject(forKey: k.mods)
        if def != nil { defaults.set(true, forKey: Self.clearedKey(id)) } else { defaults.removeObject(forKey: Self.clearedKey(id)) }
    }

    /// 恢复默认
    public func reset(id: String) {
        let k = Self.keys(id)
        defaults.removeObject(forKey: k.code)
        defaults.removeObject(forKey: k.mods)
        defaults.removeObject(forKey: Self.clearedKey(id))
    }

    /// 常驻快捷方式被删掉时，顺手清掉它的键
    public func forget(id: String) { reset(id: id) }

    /// 和默认不一样（要不要显示「恢复默认」）
    public func isCustom(_ c: ShortcutCommand) -> Bool { spec(c) != c.defaultSpec }
}

// MARK: 系统快捷键

public struct SystemHotkey: Equatable, Sendable {
    public let id: Int
    public let name: String
    public let spec: HotKeySpec
}

/// 读 `com.apple.symbolichotkeys` 里启用的系统快捷键（截屏、系统搜索、切换输入法…），用来提示「和系统的撞了」
public enum SystemHotkeys {
    /// 系统快捷键编号 → 叫法。认得的只列常见的；其余统一叫「系统快捷键」
    static func name(_ id: Int) -> String {
        switch id {
        case 28, 29, 30, 31: return L("截屏")
        case 184: return L("截屏和录屏选项")
        case 32, 34: return L("调度中心")
        case 33, 35: return L("App 窗口")
        case 36, 37: return L("显示桌面")
        case 60: return L("上一个输入法")
        case 61: return L("下一个输入法")
        case 64: return L("系统搜索")
        case 65: return L("访达搜索窗口")
        case 79, 80, 81, 82, 118, 119, 120, 121, 122, 123, 124, 125, 126, 127: return L("切换桌面")
        case 27: return L("切换同一 App 的窗口")
        case 98: return L("显示帮助菜单")
        case 52: return L("自动隐藏 Dock")
        case 160: return L("启动台")
        case 163: return L("通知中心")
        case 175: return L("勿扰模式")
        case 190: return L("快速备忘录")
        case 7, 8, 9, 10, 11, 12, 13: return L("键盘导航")
        default: return L("系统快捷键")
        }
    }

    /// 系统存的修饰键（NSEvent.ModifierFlags 的位）→ Carbon 位；fn 等其余位丢掉
    static func carbonModifiers(cocoa: Int) -> UInt32 {
        var m: UInt32 = 0
        if cocoa & 0x100000 != 0 { m |= HotKeySpec.cmd }
        if cocoa & 0x20000 != 0 { m |= HotKeySpec.shift }
        if cocoa & 0x80000 != 0 { m |= HotKeySpec.option }
        if cocoa & 0x40000 != 0 { m |= HotKeySpec.control }
        return m
    }

    /// 把 `AppleSymbolicHotKeys` 字典解析成列表：只留启用的、带真实键码的
    public static func parse(_ dict: [String: Any]) -> [SystemHotkey] {
        var out: [SystemHotkey] = []
        for (key, raw) in dict {
            guard let id = Int(key), let entry = raw as? [String: Any] else { continue }
            let enabled = (entry["enabled"] as? Bool) ?? ((entry["enabled"] as? Int).map { $0 != 0 } ?? false)
            guard enabled, let value = entry["value"] as? [String: Any], let params = value["parameters"] as? [Any], params.count >= 3,
                  let code = (params[1] as? Int) ?? (params[1] as? NSNumber)?.intValue,
                  let mods = (params[2] as? Int) ?? (params[2] as? NSNumber)?.intValue,
                  code >= 0, code < 65535 else { continue }
            out.append(SystemHotkey(id: id, name: name(id), spec: HotKeySpec(keyCode: UInt32(code), modifiers: carbonModifiers(cocoa: mods))))
        }
        return out.sorted { $0.id < $1.id }
    }

    /// 真实读取。读不到（没有这个偏好域）返回空
    public static func live() -> [SystemHotkey] {
        guard let dict = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, "com.apple.symbolichotkeys" as CFString) as? [String: Any] else { return [] }
        return parse(dict)
    }
}

// MARK: 冲突

public enum ShortcutConflict: Equatable, Sendable {
    case command(id: String, title: String)
    case system(String)
    /// 0.29.0：各个 App 都在用的编辑 / 窗口键（⌘Z 撤销、⌘C 复制…），全局登记会吞掉所有 App 的这个动作，不许保存
    case reserved(String)
    public var isSystem: Bool { if case .system = self { return true }; return false }
    public var message: String {
        switch self {
        case .command(_, let title): L("和「%@」撞了", title)
        case .system(let name): L("和系统的「%@」撞了", name)
        case .reserved(let name): L("这是各个 App 都在用的「%@」，不能用作快捷键", name)
        }
    }
}

// MARK: 保留键（0.29.0）

/// 只有 ⌘（或 ⌘⇧）加一个键的系统编辑 / 窗口快捷键。全局登记它们会让所有 App 里的「撤销」「复制」…失灵，录制器拒绝保存，
/// 启动时读到老数据里的这类键也不登记、直接清掉。⌘空格属于系统冲突（有人故意要覆盖），不在这张表里。
public enum ReservedShortcuts {
    /// 键码 → 动作名（动作名每次现取，切换界面语言立即生效）
    private static func baseName(_ keyCode: UInt32) -> String? {
        switch keyCode {
        case 6: L("撤销")
        case 7: L("剪切")
        case 8: L("复制")
        case 9: L("粘贴")
        case 0: L("全选")
        case 1: L("保存")
        case 12: L("退出")
        case 13: L("关闭窗口")
        case 3: L("查找")
        case 45: L("新建")
        case 17: L("新建标签页")
        case 35: L("打印")
        case 31: L("打开")
        case 4: L("隐藏")
        case 46: L("最小化")
        case 43: L("打开设置")
        case 48: L("切换 App")
        default: nil
        }
    }

    /// 命中保留表时返回对应的中文动作名；只认修饰键恰好是 ⌘ 或 ⌘⇧
    public static func name(_ spec: HotKeySpec) -> String? {
        let m = spec.modifiers
        guard m == HotKeySpec.cmd || m == HotKeySpec.cmd | HotKeySpec.shift else { return nil }
        if spec.keyCode == 6, m & HotKeySpec.shift != 0 { return L("重做") }
        return baseName(spec.keyCode)
    }

    public static func isReserved(_ spec: HotKeySpec) -> Bool { name(spec) != nil }
}

/// 启动时清掉的保留键：记在 UserDefaults 里，设置里该录制器旁出一次性提示、「这次更新」首页行放第一条
public struct ReservedFix: Equatable, Sendable {
    public let commandID: String
    public let display: String
    public let name: String
    public var notice: String { L("之前设的 %@ 会挡住「%@」，已经停用，请重新录一个", display, name) }
}

public struct ReservedFixStore {
    public static let key = "shortcut.reservedFixes"
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func all() -> [ReservedFix] {
        guard let dict = defaults.dictionary(forKey: Self.key) as? [String: [String]] else { return [] }
        return dict.compactMap { id, v in v.count == 2 ? ReservedFix(commandID: id, display: v[0], name: v[1]) : nil }.sorted { $0.commandID < $1.commandID }
    }
    public func fix(for id: String) -> ReservedFix? { all().first { $0.commandID == id } }
    public func record(_ f: ReservedFix) {
        var dict = (defaults.dictionary(forKey: Self.key) as? [String: [String]]) ?? [:]
        dict[f.commandID] = [f.display, f.name]
        defaults.set(dict, forKey: Self.key)
    }
    public func dismiss(_ id: String) {
        var dict = (defaults.dictionary(forKey: Self.key) as? [String: [String]]) ?? [:]
        dict[id] = nil
        if dict.isEmpty { defaults.removeObject(forKey: Self.key) } else { defaults.set(dict, forKey: Self.key) }
    }
}

/// 某一刻全部命令的组合键快照：互查、系统冲突、哪些真的会向系统登记
public struct ShortcutBoard: Sendable {
    public let commands: [ShortcutCommand]
    /// 有键的命令（随手面板关着时它的键不算）
    public let specs: [String: HotKeySpec]
    public let system: [SystemHotkey]

    public init(commands: [ShortcutCommand], store: ShortcutStore, panelEnabled: Bool, system: [SystemHotkey]) {
        self.commands = commands
        var s: [String: HotKeySpec] = [:]
        for c in commands {
            if c.id == ShortcutID.panel && !panelEnabled { continue }
            if !c.canBind { continue }
            if let spec = store.spec(c) { s[c.id] = spec }
        }
        self.specs = s
        self.system = system
    }

    public func command(_ id: String) -> ShortcutCommand? { commands.first { $0.id == id } }
    public func spec(_ id: String) -> HotKeySpec? { specs[id] }

    /// 如果 id 这条命令改用 spec，会撞到谁：先看注册表里别的命令，再看系统快捷键
    public func conflict(of id: String, using spec: HotKeySpec) -> ShortcutConflict? {
        if let name = ReservedShortcuts.name(spec) { return .reserved(name) }
        if let other = commands.first(where: { $0.id != id && specs[$0.id] == spec }) { return .command(id: other.id, title: other.title) }
        if let sys = system.first(where: { $0.spec == spec }) { return .system(sys.name) }
        return nil
    }

    /// 已存下的键此刻撞到谁（老数据里可能已经撞了）
    public func currentConflict(of id: String) -> ShortcutConflict? {
        guard let s = specs[id] else { return nil }
        return conflict(of: id, using: s)
    }

    /// 要向系统登记的：合法的、同一个键只让排在前面的一条登记
    public func registrable() -> [String: HotKeySpec] {
        var seen: [HotKeySpec: String] = [:]
        var out: [String: HotKeySpec] = [:]
        for c in commands {
            guard let s = specs[c.id], s.isValid, !ReservedShortcuts.isReserved(s), seen[s] == nil else { continue }
            seen[s] = c.id
            out[c.id] = s
        }
        return out
    }
}

// MARK: 中心（设置界面与 App 层共用）

@MainActor
public final class ShortcutCenter: ObservableObject {
    /// 测试 / 离屏渲染里可以换成用自己的 UserDefaults 与系统快捷键的实例
    public static var shared = ShortcutCenter()

    public enum SaveResult: Equatable, Sendable {
        /// 已保存；systemConflict 非 nil = 和系统快捷键撞了（允许保存，有人故意要覆盖）
        case saved(systemConflict: String?)
        /// 和注册表里别的命令撞了，没有保存
        case rejected(ShortcutConflict)
    }

    /// 每次变动加一，视图据此刷新
    @Published public private(set) var revision = 0
    public let defaults: UserDefaults
    private let plugins: () -> Set<ToolPlugin>
    private let pinned: () -> [PinnedEntry]
    private let systemLoader: () -> [SystemHotkey]
    private var systemCache: [SystemHotkey]?
    public var store: ShortcutStore { ShortcutStore(defaults: defaults) }

    public init(defaults: UserDefaults = .standard,
                plugins: @escaping () -> Set<ToolPlugin> = { ToolPluginStore().enabled },
                pinned: @escaping () -> [PinnedEntry] = { PinnedEntryStore().load() },
                system: @escaping () -> [SystemHotkey] = SystemHotkeys.live) {
        self.defaults = defaults; self.plugins = plugins; self.pinned = pinned; self.systemLoader = system
    }

    public func context() -> ShortcutContext {
        let bar = BarSettings(defaults: defaults)
        let base = ShortcutContext(plugins: plugins(), pinned: [], panelEnabled: bar.panelHotkeyEnabled, screenshotEnabled: bar.screenshotEnabled)
        // 0.30.0：对应小工具没加载的 Zapthen 功能，本机暂时看不到，也不占快捷键位
        return ShortcutContext(plugins: base.plugins, pinned: PinnedFeature.visible(pinned(), ctx: base), panelEnabled: base.panelEnabled, screenshotEnabled: base.screenshotEnabled)
    }

    public var system: [SystemHotkey] {
        if let c = systemCache { return c }
        let s = systemLoader(); systemCache = s; return s
    }

    /// 打开设置窗口、从系统设置回来时重读一遍系统快捷键
    public func refreshSystem() { systemCache = nil; revision += 1 }
    public func bump() { revision += 1 }

    public func board() -> ShortcutBoard {
        let ctx = context()
        return ShortcutBoard(commands: ShortcutRegistry.commands(ctx), store: store, panelEnabled: ctx.panelEnabled, system: system)
    }

    public func commands() -> [ShortcutCommand] { ShortcutRegistry.commands(context()) }
    public func command(_ id: String) -> ShortcutCommand? { commands().first { $0.id == id } }

    /// 保存。注册表内撞了不保存；撞系统的允许保存
    @discardableResult
    public func trySet(_ id: String, _ spec: HotKeySpec) -> SaveResult {
        let b = board()
        switch b.conflict(of: id, using: spec) {
        case .reserved(let name)?: return .rejected(.reserved(name))
        case .command(let cid, let title)?: return .rejected(.command(id: cid, title: title))
        case .system(let name)?: store.set(id: id, spec); ReservedFixStore(defaults: defaults).dismiss(id); revision += 1; return .saved(systemConflict: name)
        case nil: store.set(id: id, spec); ReservedFixStore(defaults: defaults).dismiss(id); revision += 1; return .saved(systemConflict: nil)
        }
    }

    /// 0.29.0：启动时调用。已存的键命中保留表（⌘Z 等）就清掉并记下提示；返回清掉了哪些（日志只记这一条，不记别的键位）
    @discardableResult
    public func purgeReserved() -> [ReservedFix] {
        let all = ShortcutRegistry.commands(ShortcutContext(plugins: Set(ToolPlugin.allCases), pinned: pinned(), panelEnabled: true, screenshotEnabled: true))
        var out: [ReservedFix] = []
        for c in all {
            guard let spec = store.spec(c), let name = ReservedShortcuts.name(spec) else { continue }
            store.clear(id: c.id, default: c.defaultSpec)
            let fix = ReservedFix(commandID: c.id, display: spec.display, name: name)
            ReservedFixStore(defaults: defaults).record(fix)
            out.append(fix)
        }
        if !out.isEmpty { revision += 1 }
        return out
    }

    /// 用户重新录了 / 清除 / 恢复默认，或点了「知道了」：这条命令的一次性提示不再出现
    public func dismissReservedNotice(_ id: String) {
        ReservedFixStore(defaults: defaults).dismiss(id)
        revision += 1
    }

    public func clear(_ id: String) {
        store.clear(id: id, default: ShortcutRegistry.commands(ShortcutContext(plugins: Set(ToolPlugin.allCases), pinned: [], panelEnabled: true, screenshotEnabled: true)).first { $0.id == id }?.defaultSpec)
        revision += 1
    }

    public func reset(_ id: String) { store.reset(id: id); revision += 1 }

    /// 此刻某条命令的组合键（面板关着的随手面板、没打开的截图也照实返回存的键）
    public func spec(_ id: String) -> HotKeySpec? {
        // 卡 60：只要「这条命令存在吗、默认键是什么」，不必把全部命令（含标题）建出来；常驻快捷方式自己的键才读常驻列表（解析一遍 JSON）。
        // 结果与改前（建全表再 first）完全一致，见 Card60Tests
        let everything = ShortcutContext(plugins: Set(ToolPlugin.allCases), pinned: [], panelEnabled: true, screenshotEnabled: true)
        if let core = ShortcutRegistry.skeleton(everything).first(where: { $0.id == id }) { return store.spec(core) }
        if CommandTable.shared.spec(id) != nil { return store.spec(id: id, default: nil) }
        guard id.hasPrefix(ShortcutID.pinnedPrefix), pinned().contains(where: { ShortcutID.pinned($0.id) == id }) else { return nil }
        return store.spec(id: id, default: nil)
    }
}
