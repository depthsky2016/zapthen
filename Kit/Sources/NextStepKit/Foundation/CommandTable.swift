import Foundation

// 0.34.0（卡 34）底座 B4：一份命令表。
// 以前一个动作要在 AppController.homeResultChosen、entryChosen、AppDelegate.runShortcut 三处各写一遍执行。现在：
//   - 命令的「长什么样」在 `ShortcutRegistry`（老命令）和这里登记的 `CommandSpec`（新命令）里，合起来就是唯一的命令表；
//   - 命令的「做什么」只有一处：`CommandTable.run`。面板首页结果、常驻快捷方式格子、快捷键、菜单项四处都调它，执行同一个闭包。
// 新命令以后只许走这里：`CommandTable.shared.register(CommandSpec(...))`，面板口令、固定、绑键、菜单、设置搜索自动出现。

/// 从哪里触发的（同一条命令从不同入口触发，个别入口有各自的收尾，比如面板里点的要先收起面板）
public enum CommandVia: String, Sendable {
    case hotkey, pinned, home, entry, menu
}

extension CommandVia {
    /// 遥测里的入口名：入口面板（长按右键 / 快捷键唤起）记 panel，其余同名
    var invokeEntry: TelemetryEvent.InvokeEntry {
        switch self {
        case .hotkey: .hotkey
        case .pinned: .pinned
        case .home: .home
        case .entry: .panel
        case .menu: .menu
        }
    }
}

public struct CommandCall {
    public let via: CommandVia
    public let action: ShortcutAction
    /// 0.36.0：口令提供者的结果行随行带来的文字（比如行情的代码）；别的入口是空串
    public let payload: String
    public init(via: CommandVia, action: ShortcutAction, payload: String = "") { self.via = via; self.action = action; self.payload = payload }
}

/// 一条新命令：id、名字、图标、所属插件、面板口令（可选）、能否固定、能否绑键、能否进菜单、执行闭包
public struct CommandSpec {
    public let id: String
    public let title: () -> String
    public let symbol: String
    public let plugin: ToolPlugin?
    /// 面板里打这几句整句就出这一条（匹配数据，不是界面文案；小写比较）
    public let panelKeywords: [String]
    public let canPin: Bool
    public let canBind: Bool
    public let inMenu: Bool
    /// 设置里它所在的那一组的名字；nil = 所属插件的分类，没有插件就是产品名
    public let group: (() -> String)?
    public let run: @MainActor (CommandCall) -> Void

    public init(id: String, title: @escaping () -> String, symbol: String, plugin: ToolPlugin? = nil, panelKeywords: [String] = [],
                canPin: Bool = true, canBind: Bool = true, inMenu: Bool = false, group: (() -> String)? = nil,
                run: @escaping @MainActor (CommandCall) -> Void) {
        self.id = id; self.title = title; self.symbol = symbol; self.plugin = plugin; self.panelKeywords = panelKeywords.map { $0.lowercased() }
        self.canPin = canPin; self.canBind = canBind; self.inMenu = inMenu; self.group = group; self.run = run
    }
}

/// 面板搜索拿到的口令入口（由命令表给出，PanelSearch 只管按整句匹配）
public struct PanelCommandEntry: Equatable, Sendable {
    public let id: String
    public let title: String
    public let symbol: String
    public let keywords: [String]
    public init(id: String, title: String, symbol: String, keywords: [String]) { self.id = id; self.title = title; self.symbol = symbol; self.keywords = keywords }
}

extension ShortcutAction {
    /// 按动作种类找执行闭包用的键（带参数的动作同一种类共用一个闭包，参数从 `CommandCall.action` 里取）
    public var kind: String {
        switch self {
        case .showPanel: "showPanel"
        case .pasteList: "pasteList"
        case .selectionActions: "selectionActions"
        case .screenshot: "screenshot"
        case .recognizeClipboardImage: "recognizeClipboardImage"
        case .newNote: "newNote"
        case .openNotes: "openNotes"
        case .openSettings: "openSettings"
        case .openToolsWindow: "openToolsWindow"
        case .panelQuery: "panelQuery"
        case .timerStart: "timerStart"
        case .timerStop: "timerStop"
        case .keepAwakeToggle: "keepAwakeToggle"
        case .openPinned: "openPinned"
        case .healthCup: "healthCup"
        case .healthPause: "healthPause"
        case .openShelf: "openShelf"
        case .healthResume: "healthResume"
        case .timerStartSpec: "timerStartSpec"
        case .timerControl: "timerControl"
        case .keepAwakeStart: "keepAwakeStart"
        case .keepAwakeStop: "keepAwakeStop"
        case .command: "command"
        }
    }
}

public final class CommandTable: @unchecked Sendable {
    public static let shared = CommandTable()
    public typealias Handler = @MainActor (CommandCall) -> Void

    /// 0.52.0：每次执行发一条 tool_invoke；单测换成收集器
    public var track: (TelemetryEvent) -> Void = { Telemetry.shared.track($0) }

    private let lock = NSLock()
    private var specList: [CommandSpec] = []
    private var handlers: [String: Handler] = [:]
    private var _revision = 0
    /// 卡 60：登记 / 撤销命令各加一。设置变化的路由据此判断「命令表变了、快捷键要重登」，不用每次设置写入都重登
    public var revision: Int { lock.lock(); defer { lock.unlock() }; return _revision }

    public init() {}

    // MARK: 登记

    /// 登记一条新命令（同一个 id 再登记 = 替换）
    public func register(_ spec: CommandSpec) {
        lock.lock(); defer { lock.unlock() }
        specList.removeAll { $0.id == spec.id }
        specList.append(spec)
        _revision += 1
    }

    public func unregister(_ id: String) {
        lock.lock(); defer { lock.unlock() }
        specList.removeAll { $0.id == id }
        _revision += 1
    }

    /// 登记老命令（`ShortcutAction` 的某一种）的执行闭包。App 启动时登记一次；同一种类只有一个闭包
    public func handle(_ kinds: [String], _ handler: @escaping Handler) {
        lock.lock(); defer { lock.unlock() }
        for k in kinds { handlers[k] = handler }
    }

    public var specs: [CommandSpec] { lock.lock(); defer { lock.unlock() }; return specList }
    public func spec(_ id: String) -> CommandSpec? { specs.first { $0.id == id } }
    public var handledKinds: Set<String> { lock.lock(); defer { lock.unlock() }; return Set(handlers.keys) }
    private func handler(for kind: String) -> Handler? { lock.lock(); defer { lock.unlock() }; return handlers[kind] }

    // MARK: 执行（唯一的执行路径）

    /// 执行一个动作。找不到执行闭包返回 false。0.52.0：每次执行（含找不到）恰好发一条 `tool_invoke`——所有入口都从这里过，所以这一处就是「哪个工具 × 哪个入口 × 用成没有」的唯一记账点
    @MainActor @discardableResult
    public func run(_ action: ShortcutAction, via: CommandVia, payload: String = "") -> Bool {
        let call = CommandCall(via: via, action: action, payload: payload)
        let tool = toolName(for: action)
        let entry = via.invokeEntry
        if case .command(let id) = action {
            guard let spec = spec(id) else { track(.toolInvoke(tool: tool, entry: entry, result: .unready, reason: .noHandler)); return false }
            spec.run(call)
            track(.toolInvoke(tool: tool, entry: entry, result: .ok))
            return true
        }
        guard let h = handler(for: action.kind) else { track(.toolInvoke(tool: tool, entry: entry, result: .unready, reason: .noHandler)); return false }
        h(call)
        track(.toolInvoke(tool: tool, entry: entry, result: .ok))
        return true
    }

    /// 这个动作属于哪个小工具：插件 id；核心功能（面板、笔记、设置、截图…）记 `core`
    func toolName(for action: ShortcutAction) -> String {
        switch action {
        case .command(let id): return spec(id)?.plugin?.rawValue ?? "core"
        case .healthCup, .healthPause, .healthResume: return ToolPlugin.health.rawValue
        case .timerStart, .timerStop, .timerStartSpec, .timerControl: return ToolPlugin.timer.rawValue
        case .keepAwakeToggle, .keepAwakeStart, .keepAwakeStop: return ToolPlugin.keepAwake.rawValue
        case .openToolsWindow(let tool): return tool.flatMap { ToolPlugin(rawValue: $0.rawValue) }?.rawValue ?? "core"
        default: return "core"
        }
    }

    /// 按命令 id 执行：新命令走自己的闭包，老命令按注册表里它的动作走
    @MainActor @discardableResult
    public func run(commandID id: String, via: CommandVia, payload: String = "") -> Bool {
        if spec(id) != nil { return run(.command(id), via: via, payload: payload) }
        guard let c = PinnedFeature.command(id: id, ctx: PinnedFeature.everything) else { return false }
        return run(c.action, via: via)
    }

    // MARK: 四处取用

    /// 面板首页结果：此刻（插件已加载的）有面板口令的新命令
    public func panelEntries(plugins: Set<ToolPlugin>) -> [PanelCommandEntry] {
        specs.filter { !$0.panelKeywords.isEmpty && ($0.plugin.map(plugins.contains) ?? true) }
            .map { PanelCommandEntry(id: $0.id, title: $0.title(), symbol: $0.symbol, keywords: $0.panelKeywords) }
    }

    /// 菜单项：标了「能进菜单」的命令，点了执行同一个闭包
    @MainActor
    public func menuLines(plugins: Set<ToolPlugin>) -> [MenuLine] {
        specs.filter { $0.inMenu && ($0.plugin.map(plugins.contains) ?? true) }
            .map { s in MenuLine(title: s.title(), symbol: s.symbol) { [weak self] in self?.run(commandID: s.id, via: .menu) } }
    }

    /// 系统开关节：命令表里标了「能进菜单」的命令自动出现在这一节（本卡没有命令标它，所以这一节是空的）
    @MainActor
    public func menuSection(plugins: @escaping () -> Set<ToolPlugin> = { ToolPluginStore().enabled }) -> MenuSection {
        MenuSection(id: "commands", slot: .system, maxLines: MenuSectionRegistry.hardMaxLines, lines: { [weak self] in self?.menuLines(plugins: plugins()) ?? [] })
    }
}

extension MenuLine {
    /// 菜单里的一行直接执行命令表里的一条命令
    @MainActor
    public static func command(_ id: String, title: String, via: CommandVia = .menu, in table: CommandTable = .shared) -> MenuLine {
        MenuLine(title: title) { table.run(commandID: id, via: via) }
    }
}
