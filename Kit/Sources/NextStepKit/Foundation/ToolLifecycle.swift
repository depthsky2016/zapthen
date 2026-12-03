import Foundation

// 0.43.0（卡 44）底座第十样 B10：工具生命周期约定。
// 一个工具从出现到离开的三件事，每个工具在这里声明一次，三处界面按声明自动出，不再每个模块各写各的：
//   入口  有自己窗口的工具有且只有一个总入口（一条命令 + 默认图标）            → `ToolPlugin.entry`
//   设置  设置跟着工具走：指向 `SettingsBlockRegistry` 里已登记的块，nil = 没有设置   → `ToolPlugin.settingsBlock`
//   收起  浮层的临时 / 常驻                                                    → `OverlaySpec.dismissal`（Foundation/OutsideClick.swift）
// 同一个详情页从四个地方到达（设置 → 小工具的「设置…」、结果行展开末尾的「设置…」、工具自己小窗上的齿轮、面板口令「X 设置」/ 设置搜索），
// 没有设置的工具四处都不出「设置」。

/// 总入口：命令表里的一条命令 + 默认图标
public struct ToolEntry: Equatable, Sendable {
    public let commandID: String
    public let symbol: String
    public init(commandID: String, symbol: String) { self.commandID = commandID; self.symbol = symbol }
}

public enum ToolLifecycle {
    /// `settingsBlock` 的特殊取值：这个工具的设置只有快捷键（详情页里的「快捷键」一组就是全部）
    public static let shortcutsOnly = "shortcuts"
    /// 命令表里「打开某个工具的设置详情页」这条命令（结果行展开末尾的「设置…」、口令「X 设置」走它；payload = 插件 id）
    public static let settingsCommandID = "tool.settings"
    /// 设置详情页里，设置搜索定位用的行标识
    public static func anchorKey(_ plugin: ToolPlugin, _ name: String) -> String { "tool.\(plugin.rawValue).\(name)" }

    /// 每个有自己窗口的工具的总入口。没窗口、只在面板里出结果的工具不需要（口令就是入口）
    public static func entry(_ p: ToolPlugin) -> ToolEntry? {
        switch p {
        case .web: return ToolEntry(commandID: "web.open", symbol: "globe")
        case .timer: return ToolEntry(commandID: ShortcutID.timerStart, symbol: "timer")
        case .pinScreen: return ToolEntry(commandID: "pin.screen", symbol: "pin")
        case .menuBarTidy: return ToolEntry(commandID: MenuBarTidy.toggleCommandID, symbol: "menubar.rectangle")
        case .health: return ToolEntry(commandID: "health.stats", symbol: "chart.bar")
        default: return nil
        }
    }

    /// 有设置的工具指向的块（`SettingsBlock.id`）。判断规则：有用户自己的数据，或有会改变打扰、外观、默认输出的参数，才有；纯计算类没有
    public static func settingsBlock(_ p: ToolPlugin) -> String? {
        switch p {
        case .health: return "health.afterCategory"
        case .countdown: return "countdown.afterCategory"
        case .nextMeeting: return "nextMeeting.afterCategory"
        case .quotes: return "quotes.afterCategory"
        case .web: return "web.belowRow"
        case .systemSwitch: return "systemSwitch.afterCategory"
        case .systemReadout: return "systemReadout.afterCategory"
        case .timeProgress: return "timeProgress.afterCategory"
        case .spark: return "spark.belowRow"
        case .fx: return "fx.belowRow"
        case .webShortcut: return "webShortcut.belowRow"
        case .timer: return shortcutsOnly
        case .menuBarTidy: return "menuBarTidy.belowRow"
        case .colorPick: return "colorPick.belowRow"
        case .password: return "password.belowRow"
        case .pinyin: return "pinyin.belowRow"
        case .packs: return "packs.afterCategory"                 // 0.53.0：包列表、每包设置、取目录状态
        case .network: return "network.belowRow"                 // 0.44.0：关注的域名、公共 DNS 两家、是否显示内网 IP
        default: return nil
        }
    }

    /// 总入口命令的 id 集合（单测、守卫用）
    public static var entryPlugins: [ToolPlugin] { ToolPlugin.allCases.filter { entry($0) != nil } }
    public static var settingsPlugins: [ToolPlugin] { ToolPlugin.allCases.filter { settingsBlock($0) != nil } }

    /// 一行结果属于哪个有设置的、已加载的工具。nil = 没有（行里不出「设置…」）
    public static func settingsPlugin(for row: SearchRow, loaded: Set<ToolPlugin>, commands: CommandTable = .shared) -> ToolPlugin? {
        let plugin: ToolPlugin?
        switch row.command {
        case .toolResult(let tool, _, _), .openTool(let tool?, _), .openToolPrefilled(let tool, _): plugin = ToolPlugin(rawValue: tool.rawValue)
        case .healthCup, .healthPause, .healthResume: plugin = .health
        case .timerStart, .timerAction: plugin = .timer
        case .webOpen: plugin = .webShortcut
        case .command(let id), .providerAction(let id, _): plugin = commands.spec(id)?.plugin
        default: plugin = nil
        }
        guard let p = plugin, loaded.contains(p), p.hasSettings else { return nil }
        return p
    }
}

extension ToolPlugin {
    public var entry: ToolEntry? { ToolLifecycle.entry(self) }
    public var settingsBlock: String? { ToolLifecycle.settingsBlock(self) }
    /// 有设置详情页吗（四处入口是否出「设置」）
    public var hasSettings: Bool { settingsBlock != nil }
}

/// 打开某个工具的设置详情页：四处入口（设置列表、结果行、工具小窗、口令 / 设置搜索）都走这里
@MainActor
public enum ToolSettingsRoute {
    /// App 层接的：打开设置窗口并翻到「小工具」页，`focus` 是 `SettingsNavigator.setFocus` 认的字符串
    public static var openWindow: (_ focus: String) -> Void = { SettingsNavigator.shared.open(.tools, focus: $0) }

    /// 打开 `plugin` 的详情页（anchor：要定位到的那一项）。没设置的工具什么也不做并返回 false
    @discardableResult
    public static func open(_ plugin: ToolPlugin, via: TelemetryEvent.ToolSettingsVia, anchor: String? = nil) -> Bool {
        guard plugin.hasSettings else { return false }
        SettingsNavigator.shared.toolVia = via
        openWindow(plugin.rawValue + (anchor.map { "#" + $0 } ?? ""))
        return true
    }

    /// 注册命令「打开某个工具的设置」。启动时调一次（命令表里 plugin = nil，常驻；对应插件没加载时不做事）
    public static func install(commands: CommandTable = .shared, providers: PanelProviderRegistry = .shared, loaded: @escaping @Sendable () -> Set<ToolPlugin> = { ToolPluginStore().enabled }) {
        commands.register(CommandSpec(id: ToolLifecycle.settingsCommandID, title: { L("小工具设置") }, symbol: "gearshape", canPin: false, canBind: false) { call in
            guard let p = ToolPlugin(rawValue: call.payload), loaded().contains(p) else { return }
            let via: TelemetryEvent.ToolSettingsVia = call.via == .home ? .query : .result
            open(p, via: via)
        })
        providers.register(PanelProvider(id: "tool.settings", match: .custom { q in ToolSettingsPhrase.plugin(in: q, loaded: loaded()).map(\.rawValue) }) { rest, _ in
            guard let p = ToolPlugin(rawValue: rest) else { return nil }
            return .rows([ProviderRow(title: L("%@ 设置", p.title), detail: L("小工具设置"), symbol: "gearshape", score: 972, commandID: ToolLifecycle.settingsCommandID, payload: p.rawValue)])
        })
    }
}

/// 面板口令「行情 设置」「设置 行情」「quotes settings」的解析（匹配数据）
public enum ToolSettingsPhrase {
    static let suffixes = ["设置", "設定", "設置", "設定", "settings", "setting", "einstellungen", "réglages", "ajustes", "설정", "設定"]

    /// 这句话要打开哪个有设置、已加载的工具；不是「X 设置」的形状，或 X 不认识 / 没设置 / 没加载 → nil
    public static func plugin(in query: String, loaded: Set<ToolPlugin>) -> ToolPlugin? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return nil }
        for w in suffixes {
            for name in [stripSuffix(q, w), stripPrefix(q, w)] {
                if let n = name, let p = resolve(n, loaded: loaded) { return p }
            }
        }
        return nil
    }

    private static func stripSuffix(_ q: String, _ w: String) -> String? {
        guard q.hasSuffix(w), q.count > w.count else { return nil }
        let n = String(q.dropLast(w.count)).trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? nil : n
    }

    private static func stripPrefix(_ q: String, _ w: String) -> String? {
        guard q.hasPrefix(w), q.count > w.count else { return nil }
        let n = String(q.dropFirst(w.count)).trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? nil : n
    }

    static func resolve(_ name: String, loaded: Set<ToolPlugin>) -> ToolPlugin? {
        let candidates = ToolPlugin.allCases.filter { $0.hasSettings && loaded.contains($0) }
        if let exact = candidates.first(where: { names(of: $0).contains(name) }) { return exact }
        guard name.count >= 2 else { return nil }
        return candidates.first { p in names(of: p).contains { $0.hasPrefix(name) } }
    }

    private static func names(of p: ToolPlugin) -> [String] { ([p.title] + p.aliases).map { $0.lowercased() } }
}
