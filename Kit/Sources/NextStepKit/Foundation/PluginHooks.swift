import SwiftUI

// 0.36.0（卡 36）底座 B9 之二：插件加载 / 卸载钩子，和小工具设置页「开着时就地展开的设置块」。
// 以前：AppController.startToolsData() 里对 `.zapthenToolPluginsDidChange` 手写 if（停计时器、停防休眠、刷新提醒…），
// 设置页 `ToolsSettingsPage` 里是 `if p == .fx { … } if p == .webShortcut { … } if kind == .health { … }` 的 if 链。
// 现在：每个插件在自己的文件里注册一次 —— `PluginHooks.shared.register(PluginHook(plugin: .xxx, onLoad:, onUnload:))`、
// `SettingsBlockRegistry.shared.register(SettingsBlock(plugin: .xxx) { MyView() })`；别处不用改。

/// 一个插件的生命周期钩子。只在加载状态「变化」时调：onLoad = 刚加载，onUnload = 刚卸载；onStart = App 启动时它已经是加载状态
public struct PluginHook {
    public let plugin: ToolPlugin
    public var onStart: (@MainActor () -> Void)?
    public var onLoad: (@MainActor () -> Void)?
    public var onUnload: (@MainActor () -> Void)?
    public init(plugin: ToolPlugin, onStart: (@MainActor () -> Void)? = nil, onLoad: (@MainActor () -> Void)? = nil, onUnload: (@MainActor () -> Void)? = nil) {
        self.plugin = plugin; self.onStart = onStart; self.onLoad = onLoad; self.onUnload = onUnload
    }
}

@MainActor
public final class PluginHooks {
    public static let shared = PluginHooks()

    private var hooks: [PluginHook] = []
    private var loaded: Set<ToolPlugin> = []
    private var started = false
    private var observer: NSObjectProtocol?
    private let plugins: () -> Set<ToolPlugin>
    private let center: NotificationCenter
    private let schedulerProvider: @MainActor () -> TickScheduler

    public init(plugins: @escaping () -> Set<ToolPlugin> = { ToolPluginStore().enabled }, center: NotificationCenter = .default,
                scheduler: @escaping @MainActor () -> TickScheduler = { .shared }) {
        self.plugins = plugins; self.center = center; self.schedulerProvider = scheduler
    }

    /// 登记一个插件的钩子（同一个插件可以登记多份，按登记顺序调）
    public func register(_ hook: PluginHook) { hooks.append(hook) }

    /// App 启动时调一次：记下此刻已加载的插件（调 onStart），然后监听加载状态变化
    public func start() {
        guard !started else { return }
        started = true
        loaded = plugins()
        for h in hooks where loaded.contains(h.plugin) { h.onStart?() }
        observer = center.addObserver(forName: .zapthenToolPluginsDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.pluginsDidChange() }
        }
    }

    /// 加载状态变了：对比前后，刚加载的调 onLoad、刚卸载的调 onUnload；最后让调度器重新排计划（卸载的订阅自动停）。公开是为了单测直接触发
    public func pluginsDidChange() {
        let now = plugins()
        let added = now.subtracting(loaded), removed = loaded.subtracting(now)
        loaded = now
        for h in hooks {
            if added.contains(h.plugin) { h.onLoad?() }
            if removed.contains(h.plugin) { h.onUnload?() }
        }
        schedulerProvider().pluginsChanged()
    }
}

// MARK: 设置页展开块

/// 小工具设置页里，某个插件开着时就地展开的一块界面
public struct SettingsBlock {
    public enum Placement: Sendable {
        /// 紧跟在这个插件那一行的下面（汇率的「常用币种」、网页快开的网站表）
        case belowRow
        /// 放在这个插件所在分类那一组的后面，整组独立（健康的「通用 / 喝水 / 久坐」三组）
        case afterCategory
    }
    public let id: String
    public let plugin: ToolPlugin
    public var placement: Placement
    public var make: @MainActor () -> AnyView
    public init<V: View>(id: String? = nil, plugin: ToolPlugin, placement: Placement = .belowRow, @ViewBuilder _ content: @escaping @MainActor () -> V) {
        self.id = id ?? "\(plugin.rawValue).\(placement)"; self.plugin = plugin; self.placement = placement; self.make = { AnyView(content()) }
    }
}

@MainActor
public final class SettingsBlockRegistry {
    public static let shared: SettingsBlockRegistry = {
        let r = SettingsBlockRegistry()
        r.registerBuiltins()
        return r
    }()

    private var blocks: [SettingsBlock] = []
    public init() {}

    /// 登记（同一个 id 再登记 = 替换）
    public func register(_ block: SettingsBlock) {
        blocks.removeAll { $0.id == block.id }
        blocks.append(block)
    }

    /// 这个插件此刻该显示的块：插件没加载就一个都没有
    public func blocks(for plugin: ToolPlugin, placement: SettingsBlock.Placement, loaded: Bool) -> [SettingsBlock] {
        guard loaded else { return [] }
        return blocks.filter { $0.plugin == plugin && $0.placement == placement }
    }

    public var registeredIDs: [String] { blocks.map(\.id) }
}
