import Foundation

// 0.30.0（卡 30）：常驻快捷方式里的「Zapthen 功能」，以及在面板里直接固定 / 取消固定。
// 一份数据：能固定什么，就是快捷键注册表（`ShortcutRegistry`）里「按一下就能做」的命令；固定下来的条目只记命令 id，
// 点它就执行同一条命令。对应的小工具没加载，这个格子不出现（数据留着，重新加载后回来）。
// 纯逻辑：不碰界面和系统，单测直接测。

public enum PinnedFeature {
    /// 没有「全部能用」的上下文：用来按 id 反查名字和图标（不管小工具加没加载）
    static let everything = ShortcutContext(plugins: Set(ToolPlugin.allCases), pinned: [], panelEnabled: true, screenshotEnabled: true)

    /// 能固定的命令：注册表里的核心功能和已加载小工具的命令。
    /// 排除：常驻快捷方式自己（固定的东西不能再套一层）、随手面板（已经在面板里）、对选中文字直接出动作列表（没有选中文字时什么也做不了）
    public static func isPinnable(_ c: ShortcutCommand) -> Bool {
        c.kind != .pinned && c.id != ShortcutID.panel && c.id != ShortcutID.call && c.canPin
    }

    public static func commands(_ ctx: ShortcutContext) -> [ShortcutCommand] {
        var c = ctx
        c.pinned = []
        return ShortcutRegistry.commands(c).filter(isPinnable)
    }

    public static func command(id: String, ctx: ShortcutContext) -> ShortcutCommand? {
        commands(ctx).first { $0.id == id }
    }

    /// 这条常驻快捷方式对应的命令；不是 Zapthen 功能，或者对应的小工具没加载 / 截图没打开 → nil
    public static func command(for entry: PinnedEntry, ctx: ShortcutContext) -> ShortcutCommand? {
        entry.kind == .feature ? command(id: entry.value, ctx: ctx) : nil
    }

    /// 能不能在面板里显示（Zapthen 功能要求命令此刻可用；App、网址、快捷指令一律可以）
    public static func isAvailable(_ entry: PinnedEntry, ctx: ShortcutContext) -> Bool {
        entry.kind != .feature || command(for: entry, ctx: ctx) != nil
    }

    public static func visible(_ list: [PinnedEntry], ctx: ShortcutContext) -> [PinnedEntry] {
        guard list.contains(where: { $0.kind == .feature }) else { return list }
        let ids = Set(commands(ctx).map(\.id))
        return list.filter { $0.kind != .feature || ids.contains($0.value) }
    }

    // MARK: 名字与图标

    /// 格子 / 列表里叫它的名字：用户视角的短名（「笔记」「剪贴板」），小工具用它自己的名字
    public static func name(_ c: ShortcutCommand) -> String {
        switch c.id {
        case ShortcutID.newNote: return L("新建笔记")
        case ShortcutID.openNotes: return L("笔记")
        case ShortcutID.clip: return L("剪贴板")
        case ShortcutID.shelf: return L("文件架")
        case ShortcutID.screenshot: return L("截图")
        case ShortcutID.openTools: return L("小工具")
        case ShortcutID.openSettings: return L("Zapthen 设置")
        case ShortcutID.ocr: return L("识别文字")
        case ShortcutID.timerStart: return L("番茄钟")
        case ShortcutID.timerStop: return L("停止计时")
        case ShortcutID.keepAwake: return L("防休眠")
        case ShortcutID.menuBarTidy: return L("收纳菜单栏图标")
        case ShortcutID.healthCup: return L("记一杯水")
        case ShortcutID.healthPause: return L("暂停提醒")
        case WebPanelModule.openCommandID: return L("网站")
        case WebPanelModule.miniCommandID: return L("小浏览器")
        case SearchModule.scopeCommandID: return L("搜文件")
        default: return c.title
        }
    }

    /// 按 id 反查名字（不管小工具加没加载）；不认识的 id → nil（沿用存下来的名字）
    static func liveName(_ id: String) -> String? {
        command(id: id, ctx: everything).map(name)
    }

    /// 卡 60：id → 命令的一张表（不管小工具加没加载，同 id 取排在前面的，和 `liveName` 的 `first` 一致）。
    /// 解析常驻列表时每条 Zapthen 功能都要查名字，原来每条各建一遍全部命令；现在一次解析只建一次。
    static func commandsByID() -> [String: ShortcutCommand] {
        var out: [String: ShortcutCommand] = [:]
        for c in commands(everything) where out[c.id] == nil { out[c.id] = c }
        return out
    }

    /// 按命令 id 取图标，不建注册表（格子每次重绘都要用）；`symbolMatchesRegistry` 单测保证与注册表一致
    static func symbol(for id: String) -> String {
        switch id {
        case ShortcutID.newNote: return "square.and.pencil"
        case ShortcutID.openNotes: return "note.text"
        case ShortcutID.clip: return "list.clipboard"
        case ShortcutID.shelf: return "tray.full"
        case ShortcutID.screenshot: return "camera.viewfinder"
        case ShortcutID.openTools: return "wrench.and.screwdriver"
        case ShortcutID.openSettings: return "gearshape"
        case ShortcutID.ocr: return ToolPlugin.ocr.symbol
        case ShortcutID.timerStart, ShortcutID.timerStop: return ToolPlugin.timer.symbol
        case ShortcutID.keepAwake: return ToolPlugin.keepAwake.symbol
        case ShortcutID.menuBarTidy: return ToolPlugin.menuBarTidy.symbol
        case ShortcutID.healthCup: return ToolPlugin.health.symbol
        case ShortcutID.healthPause: return ToolPlugin.health.symbol
        default:
            if let sym = CommandTable.shared.spec(id)?.symbol { return sym }
            if id.hasPrefix("tool."), let p = ToolPlugin(rawValue: String(id.dropFirst("tool.".count))) { return p.symbol }
            return "square.grid.2x2"
        }
    }

    /// 按命令 id 取专属图标 id；没有对应的（用户自己的命令等）返回 ""，调用方走首字图标
    static func iconID(for id: String) -> String {
        switch id {
        case ShortcutID.newNote, ShortcutID.openNotes: return "obj.note"
        case ShortcutID.clip: return "obj.clipboard"
        case ShortcutID.shelf: return "obj.folder"
        case ShortcutID.screenshot: return "tool.image"
        case ShortcutID.openTools: return "sidebar.tools"
        case ShortcutID.openSettings: return "searchrow.settings"
        case ShortcutID.ocr: return "tool.ocr"
        case ShortcutID.timerStart, ShortcutID.timerStop: return "tool.timer"
        case ShortcutID.keepAwake: return "tool.keepAwake"
        case ShortcutID.menuBarTidy: return "tool.menuBarTidy"
        case ShortcutID.healthCup, ShortcutID.healthPause: return "tool.health"
        case WebPanelModule.openCommandID: return "tool.web"
        case WebPanelModule.miniCommandID: return "new.browser"
        case SearchModule.scopeCommandID: return "cat.file"
        default:
            if id.hasPrefix("tool."), ZIcon.has(id) { return id }
            if let p = CommandTable.shared.spec(id)?.plugin, ZIcon.has("tool." + p.rawValue) { return "tool." + p.rawValue }
            return ""
        }
    }

    public static func entry(for c: ShortcutCommand) -> PinnedEntry {
        PinnedEntry(kind: .feature, name: name(c), value: c.id)
    }

    // MARK: 添加页的分组

    public struct Section: Equatable, Sendable {
        public let title: String
        public let commands: [ShortcutCommand]
    }

    /// 添加弹出页的分组：先是 Zapthen 自己的功能，再按小工具的分类（0.28.0 的七类）分，只列此刻能用的
    public static func sections(_ ctx: ShortcutContext) -> [Section] {
        let all = commands(ctx)
        var out: [Section] = []
        let core = all.filter { $0.owner == nil }
        if !core.isEmpty { out.append(Section(title: AppIdentity.productName, commands: core)) }
        for cat in ToolCategory.allCases {
            let list = all.filter { $0.owner?.category == cat }
            if !list.isEmpty { out.append(Section(title: cat.title, commands: list)) }
        }
        return out
    }

    /// 搜索：名字、命令标题、所属分类里包含输入（不分大小写）；空输入返回全部
    public static func filter(_ sections: [Section], query: String) -> [Section] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return sections }
        return sections.compactMap { s in
            let hits = s.commands.filter { c in
                [name(c), c.title, s.title, c.owner?.rawValue ?? ""].contains { $0.lowercased().contains(q) }
                    || (c.owner?.aliases ?? []).contains { $0.lowercased().contains(q) }
            }
            return hits.isEmpty ? nil : Section(title: s.title, commands: hits)
        }
    }

    // MARK: 搜索结果行 → 能固定成什么

    static func featureEntry(_ id: String) -> PinnedEntry? {
        command(id: id, ctx: everything).map(entry(for:))
    }

    /// 打字后的结果行里，App、Zapthen 功能 / 小工具、系统设置项、书签 / 网址这几类能固定；其余返回 nil
    public static func candidate(for row: SearchRow) -> PinnedEntry? {
        switch row.command {
        case .app(_, let key):
            return PinnedEntry(kind: .app, name: row.title, value: key)
        case .settings(let id):
            guard let item = SystemSettingsCatalog.byID(id) else { return nil }
            return PinnedEntry(kind: .url, name: row.title, value: item.url.absoluteString)
        case .bookmark(let url, _, _):
            return PinnedEntry(kind: .url, name: row.title, value: url)
        case .openTool(let tool, _):
            guard let tool else { return featureEntry(ShortcutID.openTools) }
            return ToolPlugin.allCases.first { $0.tool == tool }.flatMap { featureEntry(ShortcutID.tool($0)) }
        case .openToolPrefilled(let tool, _):
            return ToolPlugin.allCases.first { $0.tool == tool }.flatMap { featureEntry(ShortcutID.tool($0)) }
        case .command(let id): return featureEntry(id)
        case .newNote: return featureEntry(ShortcutID.newNote)
        case .openShelf: return featureEntry(ShortcutID.shelf)
        case .openLibrary: return featureEntry(ShortcutID.openNotes)
        case .screenshot: return featureEntry(ShortcutID.screenshot)
        case .recognizeClipboardText: return featureEntry(ShortcutID.ocr)
        case .keepAwakeStart, .keepAwakeStop: return featureEntry(ShortcutID.keepAwake)
        case .entry(let r):
            // 已经固定的常驻快捷方式（搜索里列出的那几行）：用来显示「取消固定」
            if r.zone == .pinned, case .pinned(let e) = r.command { return e }
            return nil
        default: return nil
        }
    }
}

// MARK: 固定 / 取消固定

/// 固定和取消固定的存取逻辑：面板网格、结果行、设置共用一份。满了不静默失败，返回 `.full`
public struct PinService {
    public enum Outcome: Equatable, Sendable {
        case pinned(PinnedEntry)
        case unpinned(PinnedEntry, index: Int)
        /// 常驻快捷方式满了（16 个，含这台暂时看不到的 Zapthen 功能）
        case full
    }

    public let store: PinnedEntryStore
    public init(store: PinnedEntryStore = PinnedEntryStore()) { self.store = store }

    /// 已经固定了同一个东西吗（App 看 bundle id，网址看地址，Zapthen 功能看命令 id）
    public func existing(_ e: PinnedEntry) -> PinnedEntry? {
        store.loadAll().first { $0.sameTarget(as: e) }
    }

    public func isPinned(_ e: PinnedEntry) -> Bool { existing(e) != nil }

    public func pin(_ e: PinnedEntry) -> Outcome {
        if let have = existing(e) { return .pinned(have) }
        guard store.add(e) else { return .full }
        store.clearUserRemoved(e)
        return .pinned(e)
    }

    /// 固定在指定位置（0.50.0：网格里自动补的格子点「＋」，固定后留在原位，不跳到最后）
    public func pin(_ e: PinnedEntry, at index: Int) -> Outcome {
        if let have = existing(e) { return .pinned(have) }
        var list = store.loadAll()
        guard list.count < PinnedEntryStore.limit, e.isValid else { return .full }
        list.insert(e, at: min(max(index, 0), list.count))
        store.saveAll(list)
        store.clearUserRemoved(e)
        return .pinned(e)
    }

    /// byUser = 用户亲手移走（记下来，「只放一次」的种子格不再放回）；撤销一次固定不算
    @discardableResult
    public func unpin(id: String, byUser: Bool = true) -> Outcome? {
        let list = store.loadAll()
        guard let i = list.firstIndex(where: { $0.id == id }) else { return nil }
        let removed = list[i]
        store.saveAll(list.filter { $0.id != id })
        if byUser { store.markUserRemoved(removed) }
        return .unpinned(removed, index: i)
    }

    /// 有就取消、没有就固定
    public func toggle(_ e: PinnedEntry) -> Outcome {
        if let have = existing(e), let out = unpin(id: have.id) { return out }
        return pin(e)
    }

    /// 撤销刚才那一步
    public func undo(_ outcome: Outcome) {
        switch outcome {
        case .pinned(let e): unpin(id: e.id, byUser: false)
        case .unpinned(let e, let index):
            var list = store.loadAll()
            guard !list.contains(where: { $0.id == e.id }) else { return }
            list.insert(e, at: min(index, list.count))
            store.saveAll(list)
            store.clearUserRemoved(e)
        case .full: break
        }
    }
}
