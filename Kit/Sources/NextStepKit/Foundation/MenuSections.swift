import AppKit

// 0.34.0（卡 34）底座 B2：菜单栏下拉的分节注册。
// 以前每加一节要在 AppDelegate 改 4 处（字段、populateMenu、menuNeedsUpdate、@objc 动作）。现在一节 = 注册一个 `MenuSection`：
// 节 id、固定排序位、可见条件（插件已加载）、动态行（每次展开现取）、行数上限、可选子菜单。
// 统一顺序（设计第四节第 2 条）：读数节 → 健康节 → 系统开关节 → 原有菜单项。读数、系统开关两个位置本卡先空着。
// 统一预算：每节最多 3 行（读数节里的价格最多 5 行），所有节的新增行合计不超过 12 行；没加载的插件整节不出现。

/// 固定排序位。数字小的在上
public enum MenuSlot: Int, Comparable, CaseIterable, Sendable {
    /// 读数节：下一场会、自选价格、读数（0.37 起有内容）
    case readout = 0
    /// 健康节
    case health = 1
    /// 系统开关节：音频、静音、深色、藏桌面…（0.40 起有内容）
    case system = 2
    public static func < (a: MenuSlot, b: MenuSlot) -> Bool { a.rawValue < b.rawValue }
}

/// 一行。info = 只读文字（灰），action = 点了执行 run；有 submenu 就是展开的子菜单
public struct MenuLine {
    public enum Role: Sendable { case info, action }
    public var title: String
    public var role: Role
    public var symbol: String?
    public var run: (@MainActor () -> Void)?
    public var submenu: [MenuLine]
    /// 0.38.0：灰显（休市的价格行）：仍然能点，只是字用次要色
    public var dimmed: Bool
    /// 0.40.0：打勾（输出设备子菜单里当前在用的那一台）
    public var checked: Bool

    public init(title: String, role: Role = .action, symbol: String? = nil, submenu: [MenuLine] = [], dimmed: Bool = false, checked: Bool = false, run: (@MainActor () -> Void)? = nil) {
        self.title = title; self.role = role; self.symbol = symbol; self.submenu = submenu; self.dimmed = dimmed; self.checked = checked; self.run = run
    }
    public static func info(_ title: String) -> MenuLine { MenuLine(title: title, role: .info) }
}

public struct MenuSection {
    public let id: String
    public let slot: MenuSlot
    /// 同一个排序位里的先后（小的在上），默认 0
    public let order: Int
    /// 属于哪个小工具：没加载就整节不出现，连 `lines` 都不去取
    public let plugin: ToolPlugin?
    public let maxLines: Int
    public let isVisible: @MainActor () -> Bool
    /// 每次展开菜单前现取
    public let lines: @MainActor () -> [MenuLine]

    public init(id: String, slot: MenuSlot, order: Int = 0, plugin: ToolPlugin? = nil, maxLines: Int = MenuSectionRegistry.defaultMaxLines,
                isVisible: @escaping @MainActor () -> Bool = { true }, lines: @escaping @MainActor () -> [MenuLine]) {
        self.id = id; self.slot = slot; self.order = order; self.plugin = plugin
        self.maxLines = min(max(1, maxLines), MenuSectionRegistry.hardMaxLines)
        self.isVisible = isVisible; self.lines = lines
    }
}

public struct ResolvedMenuSection {
    public let id: String
    public let slot: MenuSlot
    public let lines: [MenuLine]
}

@MainActor
public final class MenuSectionRegistry {
    public static let shared = MenuSectionRegistry()
    /// 每节默认最多 3 行；价格这种可以到 5 行
    nonisolated public static let defaultMaxLines = 3
    nonisolated public static let hardMaxLines = 5
    /// 所有节的新增行合计上限
    nonisolated public static let totalLineBudget = 12

    private var sections: [(index: Int, section: MenuSection)] = []
    private var counter = 0
    private let plugins: () -> Set<ToolPlugin>

    public init(plugins: @escaping () -> Set<ToolPlugin> = { ToolPluginStore().enabled }) { self.plugins = plugins }

    /// 注册一节。同一个 id 再注册 = 替换
    public func register(_ section: MenuSection) {
        sections.removeAll { $0.section.id == section.id }
        counter += 1
        sections.append((counter, section))
    }

    public func unregister(_ id: String) { sections.removeAll { $0.section.id == id } }

    /// 按固定顺序排好的全部已注册节（不管能不能见）
    public var registeredIDs: [String] { ordered().map(\.section.id) }

    private func ordered() -> [(index: Int, section: MenuSection)] {
        sections.sorted { a, b in
            if a.section.slot != b.section.slot { return a.section.slot < b.section.slot }
            if a.section.order != b.section.order { return a.section.order < b.section.order }
            return a.index < b.index
        }
    }

    /// 这一节（插件已加载且可见时）自己的行数，只按它自己的上限截断，不做合计裁剪；总账测试用
    func rawLines(_ id: String) -> Int? {
        guard let s = sections.first(where: { $0.section.id == id })?.section else { return nil }
        if let p = s.plugin, !plugins().contains(p) { return nil }
        guard s.isVisible() else { return nil }
        return min(s.lines().count, s.maxLines)
    }

    /// 此刻该出现的节：插件没加载的整节不出现、不可见的不出现、没有行的不出现；每节按上限截断；合计不超过 12 行。
    /// 0.42.0 裁剪规则（全开时才会用到）：行数超出 12 时，先保证每一节至少留第一行（按从上到下的顺序，行数不够就从最下面的节起不出），
    /// 剩下的名额再从上往下补。这样一个读数节再多也不会把健康节整节挤掉；没超出时和以前完全一样
    /// 0.71.0：excluding = 不在这里画的节（系统开关改由用户自己排的那份名单画）；reserved = 名单里已经占掉的系统开关行数，一起算进 12 行
    public func resolve(excluding: Set<String> = [], reserved: Int = 0) -> [ResolvedMenuSection] {
        let loaded = plugins()
        let lineBudget = max(1, Self.totalLineBudget - reserved)
        var cands: [(section: MenuSection, lines: [MenuLine])] = []
        for (_, s) in ordered() where !excluding.contains(s.id) {
            if let p = s.plugin, !loaded.contains(p) { continue }
            guard s.isVisible() else { continue }
            let lines = Array(s.lines().prefix(s.maxLines))
            guard !lines.isEmpty else { continue }
            cands.append((s, lines))
        }
        var take = cands.map(\.lines.count)
        if take.reduce(0, +) > lineBudget {
            var budget = lineBudget
            take = cands.map { _ in 0 }
            for i in cands.indices where budget > 0 { take[i] = 1; budget -= 1 }
            for i in cands.indices where budget > 0 {
                let more = min(cands[i].lines.count - take[i], budget)
                take[i] += more; budget -= more
            }
        }
        return zip(cands, take).compactMap { c, n in
            n > 0 ? ResolvedMenuSection(id: c.section.id, slot: c.section.slot, lines: Array(c.lines.prefix(n))) : nil
        }
    }
}

// MARK: 放进 NSMenu

/// 一行菜单项：自己持有要执行的闭包，不用往 AppDelegate 里加 @objc
@MainActor
final class MenuLineItem: NSMenuItem {
    private var handler: (@MainActor () -> Void)?

    init(_ line: MenuLine) {
        handler = line.run
        super.init(title: line.title, action: line.role == .action && line.run != nil ? #selector(fire) : nil, keyEquivalent: "")
        if line.role == .action && line.run != nil { target = self }
        isEnabled = line.role == .action && line.run != nil
        applyDim(line)
        state = line.checked ? .on : .off
        if !line.submenu.isEmpty {
            let sub = NSMenu()
            for l in line.submenu { sub.addItem(MenuLineItem(l)) }
            submenu = sub
            isEnabled = true
        }
    }
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }
    @objc private func fire() { handler?() }

    /// 菜单展开期间原地更新文字和点击（行数、种类不变时才调）
    func update(_ line: MenuLine) {
        if title != line.title { title = line.title }
        handler = line.run
        applyDim(line)
        state = line.checked ? .on : .off
    }

    private func applyDim(_ line: MenuLine) {
        attributedTitle = line.dimmed ? NSAttributedString(string: line.title, attributes: [.foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.menuFont(ofSize: 0)]) : nil
    }
}

/// 把注册表里此刻该出现的节插进主菜单：锚点项之后，每节「分隔线 + 若干行」。每次展开前整段重来，不留旧项
@MainActor
public final class MenuSectionHost {
    private let registry: MenuSectionRegistry
    private var inserted: [NSMenuItem] = []
    private var lineItems: [MenuLineItem] = []
    private var signature: [String] = []
    private let excluding: Set<String>
    private let reserved: () -> Int
    public init(registry: MenuSectionRegistry = .shared, excluding: Set<String> = [], reserved: @escaping () -> Int = { 0 }) {
        self.registry = registry; self.excluding = excluding; self.reserved = reserved
    }
    /// 这一次展开有没有插进任何节
    public var hasInserted: Bool { !inserted.isEmpty }

    /// `trailingSeparators`：0.37.0 起读数节排在原有菜单项上面，每节后面带一条分隔线（而不是前面），顶上不出现一条孤零零的线
    public func refresh(in menu: NSMenu, after anchor: NSMenuItem, trailingSeparators: Bool = false) {
        for item in inserted where item.menu === menu { menu.removeItem(item) }
        inserted = []
        lineItems = []
        signature = []
        var index = menu.index(of: anchor)
        guard index >= 0 else { return }
        for section in registry.resolve(excluding: excluding, reserved: reserved()) {
            let sep = NSMenuItem.separator()
            let items = section.lines.map { MenuLineItem($0) }
            let all: [NSMenuItem] = trailingSeparators ? items.map { $0 as NSMenuItem } + [sep] : [sep] + items.map { $0 as NSMenuItem }
            for item in all { index += 1; menu.insertItem(item, at: index); inserted.append(item) }
            lineItems += items
            signature += Self.signature(section)
        }
    }

    /// 0.36.0：菜单展开期间由统一调度每隔几秒调一次（订阅 menu.sections，只在菜单打开时有活）。
    /// 节和行的数量、种类都没变才原地更新文字；变了就等下次展开重来，不在展开时增删行（免得菜单跳动）。返回有没有更新
    @discardableResult
    public func refreshOpen() -> Bool {
        let resolved = registry.resolve(excluding: excluding, reserved: reserved())
        guard resolved.flatMap({ Self.signature($0) }) == signature else { return false }
        var i = 0
        for section in resolved { for line in section.lines { lineItems[i].update(line); i += 1 } }
        return true
    }

    private static func signature(_ s: ResolvedMenuSection) -> [String] {
        ["§" + s.id] + s.lines.map { ($0.role == .action ? "a" : "i") + ":" + String($0.submenu.count) }
    }
}

// MARK: 健康那一节（0.31 起硬挂在 AppDelegate 里，0.34 迁成注册一节）

public enum HealthMenuSection {
    public static let id = "health"

    /// 一节要显示时需要的世界：快照、是否手动暂停、此刻、日历
    public struct State {
        public var snapshot: HealthSnapshot
        public var manuallyPaused: Bool
        public var now: Date
        public var calendar: Calendar
        public init(snapshot: HealthSnapshot, manuallyPaused: Bool, now: Date, calendar: Calendar) {
            self.snapshot = snapshot; self.manuallyPaused = manuallyPaused; self.now = now; self.calendar = calendar
        }
        /// 现取：先刷新再读（和 0.31 的 refreshHealthSection 一样，每次展开菜单都刷新一次）
        @MainActor public static func live(_ center: ReminderCenter = .shared) -> State {
            center.refresh()
            return State(snapshot: center.snapshot, manuallyPaused: center.isManuallyPaused, now: Date(), calendar: center.calendar)
        }
    }

    /// 健康提醒一节：下一次提醒时间、暂停 1 小时 / 恢复、打开设置。加载了「健康提醒」且至少开了一条才出现。
    /// 暂停 / 恢复走命令表（和面板、快捷键同一条命令），打开设置由 App 传入
    public static func make(state: @escaping @MainActor () -> State = { .live() }, commands: CommandTable = .shared,
                            openSettings: @escaping @MainActor () -> Void) -> MenuSection {
        MenuSection(id: id, slot: .health, plugin: .health, maxLines: 4,
                    isVisible: { state().snapshot.anyEnabled },
                    lines: { lines(state(), commands: commands, openSettings: openSettings) })
    }

    public static func lines(_ s: State, commands: CommandTable = .shared, ignoreHolder: @escaping @MainActor () -> Void = { ReminderCenter.shared.ignorePauseHolder() },
                             openSettings: @escaping @MainActor () -> Void) -> [MenuLine] {
        var out: [MenuLine] = [.info(statusTitle(s.snapshot, manuallyPaused: s.manuallyPaused, now: s.now, calendar: s.calendar)),
                               MenuLine(title: s.manuallyPaused ? L("恢复提醒") : L("暂停提醒 1 小时")) { commands.run(s.manuallyPaused ? .healthResume : .healthPause, via: .menu) }]
        // 0.52.0：提醒因为某个 App 一直阻止屏幕休眠而暂停时，菜单里直接给「忽略这个 App」
        if s.snapshot.pausedReason == .displayAssertion, s.snapshot.pauseHolderBundleID != nil {
            out.append(MenuLine(title: L("忽略这个 App")) { ignoreHolder() })
        }
        out.append(MenuLine(title: L("健康提醒设置…")) { SettingsNavigator.shared.open(.tools, focus: ToolPlugin.health.rawValue); openSettings() })
        return out
    }

    /// 第一行的文字：和 0.31～0.33 的 AppDelegate.refreshHealthSection 一字不差
    public static func statusTitle(_ snap: HealthSnapshot, manuallyPaused: Bool, now: Date, calendar: Calendar) -> String {
        ReadoutProviders.healthReadout(snap, paused: manuallyPaused, now: now, calendar: calendar).menuText
    }
}

extension CommandTable {
    /// 健康的几条命令（记一杯水、暂停 1 小时、恢复）的执行闭包。面板、快捷键、固定的格子、菜单项都走这一份。
    /// 从面板首页结果触发时多给一句「今天 N / M 杯」的提示（和 0.31 一样），别的入口不给
    @MainActor
    public func registerHealthCommands(center: @escaping @MainActor () -> ReminderCenter = { ReminderCenter.shared }, message: @escaping @MainActor (String) -> Void) {
        handle(["healthCup"]) { call in
            guard ToolPluginStore().isEnabled(.health) else { return }
            center().recordCup()
            if call.via == .home { message(HealthText.progress(center().snapshot)) }
        }
        handle(["healthPause"]) { _ in if ToolPluginStore().isEnabled(.health) { center().pauseOneHour() } }
        handle(["healthResume"]) { _ in if ToolPluginStore().isEnabled(.health) { center().resume() } }
    }
}
