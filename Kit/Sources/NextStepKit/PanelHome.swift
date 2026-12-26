import SwiftUI
import os
import AppKit
import Combine

// 卡 12（0.13.0）：随手面板。长按右键出一个每次样子都一样的面板，四层固定：
// ① 搜索框（光标已在里面） ② 常用 App 一排 ③ 眼前的东西（刚复制 / 当前页面 / 刚才看的那页） ④ 常用入口。
// 一打字，②③④ 整块换成结果列表。键盘在面板自己的输入框里收，不是全局监听。

/// 常用 App 一排里的一个
public struct AppChip: Identifiable, Equatable, Sendable {
    public let id: String          // usageKey（bundle id）
    public let name: String
    public let path: String
    /// 一排里显示的名字：去掉开头厂商词，放不下按词截（0.25.0）
    public var shortName: String { AppChipName.short(name) }
    public init(id: String, name: String, path: String) { self.id = id; self.name = name; self.path = path }
}

/// 面板收到的一次按键（App 层从 NSEvent 里取，纯逻辑这边不依赖 AppKit 事件）
public struct HomeKey: Equatable {
    public var keyCode: UInt16
    public var characters: String?
    public var command = false, option = false, control = false, shift = false
    /// 输入框里有输入法组字（marked text）：这时回车 / 方向键 / 数字都是输入法的，不执行
    public var composing = false
    public init(keyCode: UInt16, characters: String? = nil, command: Bool = false, option: Bool = false, control: Bool = false,
                shift: Bool = false, composing: Bool = false) {
        self.keyCode = keyCode; self.characters = characters; self.command = command; self.option = option
        self.control = control; self.shift = shift; self.composing = composing
    }
    var digit: Int? {
        guard let c = characters, c.count == 1, let n = Int(c), (1...9).contains(n) else { return nil }
        return n
    }
}

@MainActor
public final class PanelHomeModel: ObservableObject {
    /// 不打字时的 ③④（0.12.0 的入口面板原样）
    public let entry: EntryModel
    public let chips: [AppChip]
    public let sources: PanelSearchSources
    /// 输入为空时按下数字，等多久看有没有下一个字符：有就是在打算式（12*3+4），没有才直选
    public static let digitHold: TimeInterval = 0.22

    /// 2026-12-22：这次呼出之后用户动过它没有（打过字、按过键）。读前台 App 慢的时候面板先上屏，读完要不要把内容换成补全后的那份，
    /// 就看这个：动过就不换，免得行在手底下挪位置。预填不算动过。
    public private(set) var touched = false
    private var prefilling = false

    @Published public var query: String = "" {
        didSet {
            guard query != oldValue else { return }
            if !prefilling { touched = true }
            confirming = nil
            gridCursor = nil
            expandedResult = nil
            shelfMenu = nil
            clearPreview()
            if newsPage != nil, !query.isEmpty { newsPage = nil }       // 开始打字：「这次更新」小页让位给搜索结果
            let wasScoped = sources.searchSources.scope(of: oldValue) != nil
            recompute()
            // 0.48.0（卡 50）：进入范围（按钮 / 前缀 / 汇总行三条路）统一在这里记一次；输入框里只留范围后面的字，「文件」变成胶囊
            if !wasScoped, let sc = scopeMatch {
                let via = pendingScopeVia ?? "prefix"
                pendingScopeVia = nil
                onScopeEnter?(sc.source.category.rawValue, via)
            }
            if fieldText?() != fieldDisplayText { applyToField?(fieldDisplayText) }
        }
    }
    @Published public private(set) var results: [SearchRow] = []
    @Published public var highlighted = 0
    /// 卡 17：正在行内二次确认的那条命令（结束进程）；再按一次回车才执行，换行 / 改字 / Esc 取消
    @Published public private(set) var confirming: SearchCommand?
    /// 卡 17：计算结果行上 ⌘回车：打开「小工具」窗口的自由计算，参数是输入的算式
    public var onOpenCalcPad: ((String) -> Void)?
    /// 0.20.0：小工具结果行上 ⌘回车（贴到前台）/ → 或 Tab（带着预填值展开到「小工具」窗口）。参数：那一行、名次（从 1 起）
    public var onPasteTool: ((SearchRow, Int) -> Void)?
    public var onExpandTool: ((SearchRow, Int) -> Void)?
    /// 0.22.0：结果行上 ⌥回车（带单位）/ ⇧回车（算式 = 结果）：参数：那一行、复制哪种
    public var onCopyVariant: ((SearchRow, ToolCopyVariant) -> Void)?
    /// 0.23.0 A3：结果行上 ⌘D：把这次结果存成「★ 常用」。参数：那一行、名次（从 1 起）
    public var onSaveFavorite: ((SearchRow, Int) -> Void)?
    /// 0.29.0：本机新功能状态（App 层注入）和「这次更新」小页
    public var news: WhatsNewState?
    @Published public private(set) var newsPage: WhatsNewPageModel?
    /// 跳到设置某一页并定位到某一行（App 层关面板、开设置窗口）
    public var onOpenSetting: ((SettingsRootView.Page, String?) -> Void)?
    /// 「查看全部更新内容」：打开设置通用页并展开「更新内容」
    public var onShowAllNotes: (() -> Void)?
    /// 卡 15：面板出现时预填了文字（输入框一拿到焦点就全选）
    public private(set) var prefilled = false

    /// 0.42.0：「每日一点」的内容槽：这次呼出时搜索框空输入要显示的一行（App 在 presentEntry 里设；插件没加载 / 没内容 = nil，占位符不变）
    public var dailyPlaceholder: String?
    /// 搜索框此刻的占位符：输入框空着且有内容槽 = 当前这一条；一打字（或没有内容槽）= 「搜索或算一下」
    public var searchPlaceholder: String {
        if scopeSource != nil { return L("接着打要找的字") }
        if query.isEmpty, let d = dailyPlaceholder, !d.isEmpty { return d }
        if query.isEmpty, let t = tryHint, !t.isEmpty { return L("搜索或算一下　试试：%@", t) }
        return L("搜索或算一下")
    }
    /// 0.45.0：这次呼出时从「已开启但还没用过」的小工具里挑的一个例句（App 在建模型时设，一次打开只换一次；全用过 = nil）
    public var tryHint: String?
    /// 0.45.0：搜了但没结果、而某个没开启的小工具本来接得住 → 本机记一次（只记小工具 id，不记输入）；单测可换
    public var onToolMiss: (ToolPlugin) -> Void = { ToolMissLedger().record($0) }
    /// 0.42.0：展开块里没有命令 id 的本地动作（每日一点的「我会了」「换一条」）交给所属模块；返回新的一行 = 这一行原地换成它（面板不关）
    public var onLocalProviderAction: ((String) -> ProviderRow?)?
    /// 0.43.0：这一行属于哪个有设置的、已加载的小工具（展开末尾出「设置…」）；单测可换
    public var settingsPluginFor: (SearchRow) -> ToolPlugin? = { ToolLifecycle.settingsPlugin(for: $0, loaded: ToolPluginStore().enabled) }

    /// 选了一条搜索结果：行、名次（从 1 起）、是否用了 ⌘ 数字
    public var onChooseResult: ((SearchRow, Int, Bool) -> Void)?
    public var onChooseChip: ((AppChip, Int) -> Void)?
    public var onClose: (() -> Void)?
    /// 0.32.0：「试试」里要打开粘贴列表
    public var onOpenClipList: (() -> Void)?
    /// 卡 14：⌘回车 / ⌥回车 直接把输入的字记成笔记（不管高亮在哪）；参数：输入的字、方式
    public var onQuickNote: ((String, NoteVia) -> Void)?
    /// 0.47.0：⌘回车 在小浏览器里打开输入的网址 / `w 关键词`；参数：输入的字；返回 true = 已处理（网站面板没加载时返回 false，照旧记成笔记）
    public var onOpenMini: ((String) -> Bool)?
    /// 0.48.0：进入范围时记遥测：来源类别、方式（0.49.0 起 grid 首页网格 / command 口令 / prefix 前缀 / summary 汇总行）
    public var onScopeEnter: ((String, String) -> Void)?
    var pendingScopeVia: String?
    /// 进入范围之后把焦点放进输入框
    var focusField: (() -> Void)?
    /// 输入框对接：读 / 写输入框的文字（程序改 query 时同步回输入框）
    var applyToField: ((String) -> Void)?
    var fieldText: (() -> String?)?
    /// 输入框里光标在最末尾（→ 展开小工具时用：光标在中间的 → 还是移动光标）
    var caretAtEnd: (() -> Bool)?
    /// 数字等待用的定时器；单测里换成手动触发
    public var scheduler: (TimeInterval, @escaping @MainActor () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { work() } }
    }
    private var pendingDigit: Int?
    private var pendingToken = 0

    /// 0.26.0：首页上方「常驻快捷方式」网格里键盘停在第几格；nil = 在下面的列表里
    @Published public var gridCursor: Int?
    /// 仅供离屏出图：假装鼠标悬停在第几格（真机上悬停由视图自己的 onHover 管）
    @Published public var gridHoverPreview: Int?
    /// 固定的快捷方式（初始取自入口数据；固定 / 取消固定之后由 App 层 `setPinned` 刷新）
    @Published public private(set) var pinned: [PinnedEntry]
    /// 0.30.0：固定 / 取消固定的存取（测试里换成自己的 UserDefaults）
    public var pinService = PinService()
    /// 0.30.0：这条固定的东西此刻能不能显示（Zapthen 功能要求对应小工具已加载；App 层注入，默认全显示）
    public var isPinnedVisible: (PinnedEntry) -> Bool = { _ in true }
    /// 底部那行轻提示（已固定 · 撤销 / 满了）；3 秒后自己消失
    @Published public private(set) var pinToast: PinToast?
    /// 结果列表里展开了动作的那一行，和展开后光标在第几个动作（0 = 打开，1 = 固定 / 取消固定）
    @Published public private(set) var expandedResult: Int?
    @Published public private(set) var expandedCursor = 0
    /// 0.33.0：展开着的是文件架里的文件（动作 / 发送…）；行号还是 `expandedResult`
    @Published public private(set) var shelfMenu: ShelfMenu?
    /// 0.33.0：文件架里的文件被发送 / 做了动作；打开文件架视图
    public var onShelfSend: ((SendRoute, [ShelfFileRef]) -> Void)?
    public var onShelfAction: ((ShelfAction, [ShelfFileRef]) -> Void)?
    public var onShelfDragBegan: (([ShelfFileRef]) -> Void)?
    public var onOpenShelf: (() -> Void)?
    /// 0.37.0：「试试」放一次柔光预览（App 层接到柔光控制器）
    public var onGlowPreview: (() -> Void)?
    /// 0.44.0（卡 45）：搜索底座的几处出口。零结果只记来源类别，兜底只记哪一种
    public var onSearchZero: ((String) -> Void)?
    public var onSearchFallback: ((String) -> Void)?
    /// 空格预览：当前预览的文件和它的缩略图（缩略图异步生成；展开收起 / 换行 / 改字都清掉）
    @Published public private(set) var previewPath: String?
    @Published public private(set) var previewImage: NSImage?
    /// 生成缩略图的方式（测试里换成假的）
    public var thumbnailLoader: (String) async -> NSImage? = { await FilePreviewer.thumbnail(path: $0) }
    private var previewTask: Task<Void, Never>?
    /// 这一轮输入后，用户有没有自己动过高亮（动过就不再替他挪）
    private var userMovedHighlight = false
    /// 搜索来源的结果行此刻对应的文件（路径 → 虚拟的一份引用，统一文件动作用）
    private var toastOutcome: PinService.Outcome?
    private var toastToken = 0
    private var pinObserver: NSObjectProtocol?

    public struct PinToast: Equatable, Identifiable {
        public let id: Int
        public let message: String
        public let canUndo: Bool
    }

    public enum PinState: Equatable {
        case notPinnable
        case canPin(PinnedEntry)
        case pinned(PinnedEntry)
    }

    /// 0.25.0：bundle id → App 路径（App 层注入，Kit 不碰 NSWorkspace）；常用入口里的 App 用它取真图标
    public var appIconPath: (String) -> String? = { _ in nil }
    private var entrySub: AnyCancellable?

    /// 2026-12-22：此刻还活着几个首页模型。预演每分钟建一个、用完就该放掉；这个数要是一直涨，就是哪里把它留住了（预演日志里写出来）
    public static var liveCount: Int { liveCounter.withLock { $0 } }
    private static let liveCounter = OSAllocatedUnfairLock(initialState: 0)
    public init(entry: EntryModel, chips: [AppChip] = [], sources: PanelSearchSources = PanelSearchSources()) {
        Self.liveCounter.withLock { $0 += 1 }
        self.entry = entry; self.chips = chips; self.sources = sources
        self.pinned = entry.rows.compactMap { if case .pinned(let e) = $0.command { e } else { nil } }
        // 展开 / 收起会改面板高度：转发给面板控制器（它只订阅 home 的变化）
        entrySub = entry.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        entry.onBanner = { [weak self] b in self?.bannerChosen(b) }
        // 设置里增删排序、同步合并之后，网格跟着重读
        pinObserver = NotificationCenter.default.addObserver(forName: .zapthenPinnedDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPinned() }
        }
    }

    deinit {
        Self.liveCounter.withLock { $0 -= 1 }
        if let o = pinObserver { NotificationCenter.default.removeObserver(o) }
    }

    // MARK: 0.29.0 首页那一行提示：这次更新 / 场景提示 / 新装第一周的试试

    func bannerChosen(_ b: HomeBanner) {
        switch b.kind {
        case .news: openNews()
        case .tip:
            news?.markTried(b.featureID)
            Telemetry.shared.track(.tip(action: .acted, id: b.featureID))
            perform(b.tryAction)
        case .tryIt:
            Telemetry.shared.track(.tip(action: .acted, id: b.featureID))
            perform(b.tryAction)
        }
    }

    /// 展开「这次更新」小页（回车 / → 都走这里）
    public func openNews() {
        guard let news else { return }
        newsPage = WhatsNewPageModel.make(state: news)
        Telemetry.shared.track(.whatsNew(action: .opened, id: "list"))
    }

    /// 点「试试」：面板例句填进搜索框，或跳到设置那一行；不模拟任何键鼠
    func perform(_ t: FeatureTry) {
        switch t {
        case .panel(let q):
            newsPage = nil
            if !q.isEmpty { query = q }
        case .setting(let page, let focus): onOpenSetting?(page, focus)
        case .clipRow:
            newsPage = nil
            if !entry.focusClipLine() { showToast(L("先复制点什么，这一行才会出现")) }
        case .clipList: onOpenClipList?()
        case .shelf: onOpenShelf?()
        case .glowPreview: onGlowPreview?()
        case .pinClip:
            if let e = PinnedFeature.featureEntry(ShortcutID.clip) { finishPin(pinService.pin(e), via: .tip) }
        case .none: break
        }
    }

    /// 底部轻提示（没有撤销）
    func showToast(_ message: String) {
        toastToken += 1
        let token = toastToken
        toastOutcome = nil
        pinToast = PinToast(id: token, message: message, canUndo: false)
        scheduler(Self.toastSeconds) { [weak self] in
            guard let self, self.toastToken == token else { return }
            self.pinToast = nil
        }
    }

    func tryNewsItem(_ item: WhatsNewPageModel.Item) {
        if news?.markTried(item.id) == true || item.id == "reserved-fix" { Telemetry.shared.track(.whatsNew(action: .tried, id: item.id)) }
        perform(item.tryAction)
    }

    /// 「知道了」/ Esc：不再出现
    public func dismissNews() {
        news?.markSeen()
        newsPage = nil
        Telemetry.shared.track(.whatsNew(action: .dismissed, id: "list"))
    }

    private func newsKey(_ k: HomeKey) -> Bool? {
        guard let page = newsPage, !k.composing else { return nil }
        switch k.keyCode {
        case 53: dismissNews(); return true
        case 126, 125:
            guard !k.command, !k.option, !k.control else { return nil }
            page.move(k.keyCode == 126 ? -1 : 1)
            return true
        case 36, 76:
            guard !k.command, !k.option, !k.control else { return nil }
            switch page.current {
            case .item(let i): tryNewsItem(page.items[i])
            case .allNotes: onShowAllNotes?()
            case .ok: dismissNews()
            }
            return true
        default: return nil
        }
    }

    /// 卡 15：⌥空格唤起时预填刚复制的字；输入框拿到焦点后全选，打字即覆盖
    public func prefill(_ text: String) {
        prefilled = true
        prefilling = true
        query = text
        prefilling = false
    }

    // MARK: 0.48.0（卡 50）范围与胶囊（0.49.0 卡 51：入口挪到首页网格，搜索框里只在范围里才有一个带 × 的胶囊）

    /// 此刻是否在某个来源的范围里（由 `query` 推出：网格、口令、前缀、汇总行四种进入方式得到同一个状态，没有第二份状态要同步）
    public var scopeMatch: (source: SearchSource, query: SearchQuery)? { sources.searchSources.scope(of: String(query.drop { $0.isWhitespace })) }
    public var scopeSource: SearchSource? { scopeMatch?.source }
    /// 胶囊上的字：「文件」或「文件内容」
    public var scopeCapsuleTitle: String? {
        guard let m = scopeMatch else { return nil }
        return m.source.placeholderTitle(SearchQuery(raw: m.query.raw, text: "", scoped: true, prefix: m.query.prefix))
    }
    /// 输入框里实际显示的字：在范围里时去掉前缀和后面那一个空格（胶囊替它显示）
    public var fieldDisplayText: String {
        guard let m = scopeMatch else { return query }
        let lead = query.drop { $0.isWhitespace }
        return String(lead.dropFirst(m.query.prefix.count).dropFirst())
    }
    /// 输入框里的字变了：在范围里就把前缀接回去，得到完整的搜索输入
    public func composeQuery(fieldText: String) -> String {
        guard let m = scopeMatch else { return fieldText }
        return String(query.drop { $0.isWhitespace }.prefix(m.query.prefix.count)) + " " + fieldText
    }
    /// 胶囊上的图标（来源声明的首页入口图标）
    public var scopeCapsuleIcon: String? { scopeSource?.scopeEntry?.iconID }
    /// 首页网格那一格 / 口令「搜文件」：命令 id 是某个来源声明的入口就进入它的范围（面板不关，光标在输入框里），返回 true；否则 false
    @discardableResult
    public func enterScope(ofCommand commandID: String, via: String) -> Bool {
        guard let s = sources.searchSources.scopeEntries.first(where: { $0.entry.commandID == commandID })?.source else { return false }
        if !query.isEmpty { query = "" }
        enterScope(s.id, via: via)
        return true
    }
    public func enterScope(_ id: String, via: String) {
        guard let s = sources.searchSources.source(id), let p = s.prefixes.first else { return }
        if scopeSource != nil { exitScope() }
        pendingScopeVia = via
        query = p + " " + query.trimmingCharacters(in: .whitespacesAndNewlines)
        pendingScopeVia = nil
        focusField?()
    }
    /// 退出范围：胶囊消失，范围后面的字留在输入框里照旧搜
    public func exitScope() {
        guard scopeSource != nil else { return }
        let rest = fieldDisplayText
        query = rest
        applyToField?(rest)
        focusField?()
    }

    public var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    public var isSearching: Bool { !trimmedQuery.isEmpty }
    /// 0.26.0：常驻快捷方式网格（固定的在前，空位用最近常用的 App 补满）
    public var grid: [HomeGridItem] { HomeGrid.build(pinned: pinned, chips: chips) }
    public var showsAppRow: Bool { !grid.isEmpty }

    public func setPinned(_ list: [PinnedEntry]) {
        pinned = list
        if let g = gridCursor, g >= grid.count { gridCursor = grid.isEmpty ? nil : grid.count - 1 }
    }

    /// 从存储重读（固定 / 取消之后、设置里改了之后）。只在内容真的变了时才发布
    func refreshPinned() {
        let fresh = pinService.store.load().filter(isPinnedVisible)
        if fresh != pinned { setPinned(fresh) }
    }

    // MARK: 0.30.0 固定 / 取消固定

    /// 网格里第 index 格：⌘D 用（自动补的 = 固定，已固定的 = 移除）。鼠标只有「＋」和右键，不再有一个按钮两种含义
    public func togglePin(gridIndex index: Int) {
        let items = grid
        guard items.indices.contains(index) else { return }
        if items[index].isPinned { unpinGrid(index: index) } else { pinGrid(index: index) }
    }

    /// 0.50.0：自动补的格子点「＋」：固定，并插在与当前显示位置对应的地方（前面全是固定格时就是原位）
    public func pinGrid(index: Int) {
        let items = grid
        guard items.indices.contains(index), case .recentApp(let chip) = items[index].source else { return }
        let fixedCount = items.prefix { $0.isPinned }.count
        let k = min(index, fixedCount)
        var at = 0
        if k > 0, case .pinned(let prev) = items[k - 1].source, let i = pinService.store.loadAll().firstIndex(where: { $0.id == prev.id }) { at = i + 1 }
        let outcome = pinService.pin(PinnedEntry(kind: .app, name: chip.name, value: chip.id), at: at)
        finishPin(outcome, via: .grid)
    }

    /// 0.50.0：已固定的格子只有右键「从常驻移除」和 ⌘D 能取消；移除后出「已移除 X　撤销」
    public func unpinGrid(index: Int) {
        let items = grid
        guard items.indices.contains(index), case .pinned(let e) = items[index].source, let outcome = pinService.unpin(id: e.id) else { return }
        finishPin(outcome, via: .grid)
    }

    /// 移除提示在下一次操作（按键、点格子）后消失
    private func dismissRemovalToast() {
        guard case .unpinned? = toastOutcome else { return }
        toastOutcome = nil
        pinToast = nil
        toastToken += 1
    }

    /// 打字后的结果行能不能固定、固定了没有
    public func pinState(_ row: SearchRow) -> PinState {
        guard let c = PinnedFeature.candidate(for: row) else { return .notPinnable }
        if let have = pinService.existing(c) { return .pinned(have) }
        return .canPin(c)
    }

    public func togglePin(row: SearchRow) {
        let outcome: PinService.Outcome?
        switch pinState(row) {
        case .notPinnable: return
        case .canPin(let c): outcome = pinService.pin(c)
        case .pinned(let have): outcome = pinService.unpin(id: have.id)
        }
        expandedResult = nil
        if let outcome { finishPin(outcome, via: .result) }
    }

    private func finishPin(_ outcome: PinService.Outcome, via: TelemetryEvent.PinVia) {
        refreshPinned()
        toastToken += 1
        let token = toastToken
        switch outcome {
        case .pinned(let e):
            toastOutcome = outcome
            pinToast = PinToast(id: token, message: L("已固定到常驻快捷方式"), canUndo: true)
            Telemetry.shared.track(.pinChanged(action: .added, kind: e.kind, via: via))
        case .unpinned(let e, _):
            toastOutcome = outcome
            pinToast = PinToast(id: token, message: L("已移除 %@", e.name), canUndo: true)
            Telemetry.shared.track(.pinChanged(action: .removed, kind: e.kind, via: via))
        case .full:
            toastOutcome = nil
            pinToast = PinToast(id: token, message: L("常驻快捷方式满了，先取消一个"), canUndo: false)
        }
        let seconds: TimeInterval = { if case .unpinned = outcome { Self.removeToastSeconds } else { Self.toastSeconds } }()
        scheduler(seconds) { [weak self] in
            guard let self, self.toastToken == token else { return }
            self.pinToast = nil
            self.toastOutcome = nil
        }
    }

    /// 提示里的「撤销」（⌘Z 也行）
    public func undoPin() {
        guard let outcome = toastOutcome, pinToast?.canUndo == true else { return }
        pinService.undo(outcome)
        toastOutcome = nil
        pinToast = nil
        toastToken += 1
        refreshPinned()
    }

    public static let toastSeconds: TimeInterval = 3
    public static let removeToastSeconds: TimeInterval = 5

    // MARK: 0.33.0 文件架里的文件

    /// 搜索结果行对应的文件架文件
    /// 0.44.0：文件架里的文件，或搜索来源给的文件 / 文件夹（`filePath`，不在文件架里）——展开后是同一份「统一文件动作」
    public func shelfRef(of row: SearchRow) -> ShelfFileRef? {
        if case .shelfFile(let id) = row.command { return sources.shelf.first { $0.id == id } }
        if let path = row.filePath { return ShelfFileRef(searchPath: path, name: row.title) }
        return nil
    }

    public func isShelfRow(_ index: Int) -> Bool {
        results.indices.contains(index) && shelfRef(of: results[index]) != nil
    }

    /// 文件架里的文件（回车 = 展开「发送…」）；搜索来源的文件回车是打开
    func isOwnShelfRow(_ index: Int) -> Bool {
        results.indices.contains(index) && { if case .shelfFile = results[index].command { true } else { false } }()
    }

    /// 菜单里选了动作 / 发送路线后要作用的文件：文件架里的按 id 找，搜索来源的按路径现造
    private func menuRefs(_ ids: [String]) -> [ShelfFileRef] {
        ids.compactMap { id in
            sources.shelf.first { $0.id == id }
                ?? results.compactMap { shelfRef(of: $0) }.first { $0.id == id }
        }
    }

    // MARK: 0.44.0 空格预览

    /// 预览 / 收起预览：缩略图异步生成，新的预览取消旧的
    public func togglePreview(of ref: ShelfFileRef) {
        previewTask?.cancel()
        if previewPath == ref.path { previewPath = nil; previewImage = nil; return }
        previewPath = ref.path; previewImage = nil
        let load = thumbnailLoader
        let path = ref.path
        previewTask = Task { @MainActor [weak self] in
            let img = await load(path)
            guard !Task.isCancelled, let self, self.previewPath == path else { return }
            self.previewImage = img
        }
    }

    private func clearPreview() { previewTask?.cancel(); previewTask = nil; previewPath = nil; previewImage = nil }

    // MARK: 0.44.0 搜索统计

    /// 离开这一轮搜索（选了结果 / 面板关了）：这一轮零结果的来源类别各记一次。只记类别，不记输入
    public func flushSearchStats() {
        let zeros = sources.searchSources.takeZeroCategories()
        guard isSearching else { return }
        for c in zeros { onSearchZero?(c) }
        if results.allSatisfy({ $0.kind == .fallback }), let p = ToolMissLedger.plugin(matching: trimmedQuery, enabled: ToolPluginStore().enabled) { onToolMiss(p) }
    }

    /// 面板关了 / 离开搜索：取消还在跑的查询（系统查询随任务取消一并 stop），零结果记账。关面板之后不留任何后台查询
    public func closeSearch() {
        providerTasks.forEach { $0.cancel() }
        providerTasks = []
        clearPreview()
        flushSearchStats()
    }

    private func learnChoice(of row: SearchRow) {
        guard let l = row.learn, let bar = l.firstIndex(of: "|") else { return }
        sources.searchSources.learner.record(query: trimmedQuery, sourceID: String(l[..<bar]), hitKey: String(l[l.index(after: bar)...]))
    }

    /// 展开文件的菜单：`startWithSend` = 直接是发送选项（回车），否则是动作列表（→ / Tab）
    public func openShelfMenu(row index: Int, startWithSend: Bool) {
        guard results.indices.contains(index), let ref = shelfRef(of: results[index]) else { return }
        shelfMenu = ShelfMenu(refs: [ref], chats: sources.shelfChats, startWithSend: startWithSend, previewable: true, searchSettings: !ref.isOnShelf,
                              scopeOnly: !ref.isOnShelf && scopeSource == nil && fileRowHasScopeEntry(results[index]))
        expandedResult = index
        highlighted = index
        confirming = nil
    }

    private func shelfKey(_ k: HomeKey, row i: Int) -> Bool? {
        guard var m = shelfMenu, !k.composing else { return nil }
        if k.keyCode == 49, !k.command, !k.option, !k.control, !k.shift {                 // 空格 = 预览 / 收起预览（菜单展开时）
            if let ref = menuRefs(m.ids).first { togglePreview(of: ref) }
            return true
        }
        let ev = m.handle(k)
        switch ev {
        case .unhandled: return nil
        case .none: shelfMenu = m
        case .close: shelfMenu = nil; expandedResult = nil; clearPreview()
        case .perform(let action, let ids):
            runMenuAction(action, ids: ids, row: i)
        case .send(let route, let ids):
            let refs = menuRefs(ids)
            if results.indices.contains(i) { learnChoice(of: results[i]) }
            shelfMenu = nil; expandedResult = nil; clearPreview()
            onShelfSend?(route, refs)
        }
        return true
    }

    /// 鼠标点了展开菜单里的第 k 项
    public func chooseShelfMenu(option k: Int) {
        guard var m = shelfMenu, let i = expandedResult else { return }
        let ev = m.choose(k)
        shelfMenu = m
        switch ev {
        case .none, .unhandled, .close: break
        case .perform(let action, let ids):
            runMenuAction(action, ids: ids, row: i)
        case .send(let route, let ids):
            let refs = menuRefs(ids)
            if results.indices.contains(i) { learnChoice(of: results[i]) }
            shelfMenu = nil; expandedResult = nil; clearPreview()
            onShelfSend?(route, refs)
        }
    }

    /// 统一文件动作的执行入口（文件架里的文件、搜索来源的文件走同一处）。预览在面板里就地做，其余交给 App
    private func runMenuAction(_ action: ShelfAction, ids: [String], row i: Int) {
        let refs = menuRefs(ids)
        if action == .preview {
            if let r = refs.first { togglePreview(of: r) }
            return
        }
        if action == .searchSettings { openSearchSettings(row: i); return }
        if action == .scopeOnly {                                  // 0.48.0：同名文件行展开里的「只搜文件」：输入框里的字带进文件范围
            shelfMenu = nil; expandedResult = nil; clearPreview()
            if let id = results.indices.contains(i) ? results[i].learn?.split(separator: "|").first.map(String.init) : nil { enterScope(id, via: "summary") }
            return
        }
        if results.indices.contains(i) { learnChoice(of: results[i]) }
        shelfMenu = nil; expandedResult = nil; clearPreview()
        onShelfAction?(action, refs)
    }

    /// 0.48.0：这一行是有首页入口的来源给的（普通搜索里同名的那个文件）：展开里加「只搜文件」
    func fileRowHasScopeEntry(_ row: SearchRow) -> Bool {
        guard let id = row.learn?.split(separator: "|").first else { return false }
        return sources.searchSources.source(String(id))?.scopeEntry != nil
    }

    /// 0.44.0：这一行是搜索来源给的（文件、最近项目、邮件）：展开末尾有「设置…」，打开设置 → 随手面板 → 搜索范围
    func isSearchSourceRow(_ row: SearchRow) -> Bool { row.learn != nil || (row.filePath != nil && shelfRef(of: row)?.isOnShelf == false) }

    func openSearchSettings(row i: Int) {
        shelfMenu = nil; expandedResult = nil; clearPreview()
        let r = results.indices.contains(i) ? results[i] : nil
        let sr = SearchRow(id: r?.id ?? 0, kind: r?.kind ?? .action, command: .providerAction(id: SearchModule.settingsCommandID, payload: ""), title: r?.title ?? "", detail: r?.detail ?? "",
                           symbol: "gearshape", iconPath: nil, score: r?.score ?? 0, digit: nil)
        onChooseResult?(sr, i + 1, false)
    }

    /// 0.43.0：展开块里的一行（普通结果行：打开 / 固定 / 设置…）
    public enum PlainLine: Equatable { case open, pin, settings }

    /// 0.43.0：提供者行的展开动作；所属小工具有设置的，末尾统一加一条「设置…」
    public func expansionActions(_ row: SearchRow) -> [ProviderAction] {
        guard !row.actions.isEmpty else { return row.actions }
        if let p = settingsPluginFor(row) { return row.actions + [ProviderAction(title: L("设置…"), symbol: "gearshape", commandID: ToolLifecycle.settingsCommandID, payload: p.rawValue)] }
        if isSearchSourceRow(row) { return row.actions + [ProviderAction(title: L("设置…"), symbol: "gearshape", commandID: SearchModule.settingsCommandID, payload: "")] }       // 0.44.0：搜索来源的行
        return row.actions
    }

    /// 0.43.0：普通结果行的展开块有哪几行。只有「打开」一行就不展开
    public func plainLines(_ row: SearchRow) -> [PlainLine] {
        var out: [PlainLine] = [.open]
        if pinState(row) != .notPinnable { out.append(.pin) }
        if settingsPluginFor(row) != nil || isSearchSourceRow(row) || row.isFallbackListRow { out.append(.settings) }
        return out
    }

    /// 结果行展开 / 收起它的动作
    public func toggleExpand(row index: Int) {
        guard results.indices.contains(index) else { return }
        // 0.38.0：行情这类带展开动作的提供者行：展开后光标停在第一个动作，图默认画第一张
        if !expansionActions(results[index]).isEmpty {
            if expandedResult == index { expandedResult = nil } else { expandedResult = index; expandedCursor = 0; expandedChart = 0 }
            return
        }
        guard plainLines(results[index]).count > 1 else { return }
        if expandedResult == index { expandedResult = nil } else { expandedResult = index; expandedCursor = 1 }
    }

    /// 0.43.0：普通结果行展开块里执行第 k 行
    func runPlainLine(_ k: Int, row: Int) {
        guard results.indices.contains(row) else { return }
        let lines = plainLines(results[row])
        guard lines.indices.contains(k) else { return }
        switch lines[k] {
        case .open: expandedResult = nil; choose(index: row)
        case .pin: togglePin(row: results[row])
        case .settings:
            if settingsPluginFor(results[row]) == nil, isSearchSourceRow(results[row]) { openSearchSettings(row: row); return }
            // 0.71.0：备用搜索的行：去设置里改这张表
            let target: (String, String)? = settingsPluginFor(results[row]).map { (ToolLifecycle.settingsCommandID, $0.rawValue) }
                ?? (results[row].isFallbackListRow ? (FallbackSearch.settingsCommandID, "") : nil)
            guard let target else { return }
            expandedResult = nil
            let r = results[row]
            let sr = SearchRow(id: r.id, kind: r.kind, command: .providerAction(id: target.0, payload: target.1), title: r.title, detail: r.detail,
                               symbol: r.symbol, iconPath: nil, score: r.score, digit: nil)
            onChooseResult?(sr, row + 1, false)
        }
    }

    /// 0.38.0：展开块里画第几张图（分时 / 日线）
    @Published public private(set) var expandedChart = 0

    /// 0.38.0：执行展开块里的第 k 个动作（回车 / 点击）；本地动作（切图）不关展开
    public func runExpandedAction(_ k: Int) {
        guard let i = expandedResult, results.indices.contains(i), expansionActions(results[i]).indices.contains(k) else { return }
        let a = expansionActions(results[i])[k]
        guard let id = a.commandID else {
            if a.payload == ProviderAction.toggleChart { expandedChart = (expandedChart + 1) % max(1, results[i].charts.count) }
            else if a.payload == ProviderAction.togglePin { togglePin(row: results[i]) }       // 0.39.0：网站行展开里的「固定 / 取消固定」
            else if let new = onLocalProviderAction?(a.payload) { replaceRow(at: i, with: new) }             // 0.42.0：每日一点：原地换成新的卡
            return
        }
        expandedResult = nil
        if PanelInPlace.shared.handles(id) { applyInPlace(id, a.payload); return }              // 0.44.0：原地命令（网络小工具的「下一步」）：面板不关
        var row = results[i]
        row = SearchRow(id: row.id, kind: row.kind, command: .providerAction(id: id, payload: a.payload), title: row.title, detail: row.detail, symbol: row.symbol,
                        iconPath: nil, score: row.score, digit: nil)
        onChooseResult?(row, i + 1, false)
    }

    /// 0.44.0：执行一个原地命令；它返回新输入就换输入，否则按现有输入重出结果
    func applyInPlace(_ id: String, _ payload: String) {
        if let q = PanelInPlace.shared.run(id, payload: payload), q != query { query = q } else { expandedResult = nil; recompute() }
    }

    /// 0.42.0：第 i 行原地换成另一行提供者结果；展开着的保持展开（光标不动），新行没有动作就收起
    func replaceRow(at i: Int, with r: ProviderRow) {
        guard results.indices.contains(i) else { return }
        let row = SearchRow(provider: r, id: i, digit: results[i].digit)
        var list = results
        list[i] = row
        results = list
        if r.actions.isEmpty { expandedResult = nil } else { expandedCursor = min(expandedCursor, r.actions.count - 1) }
    }

    private func expandedKey(_ k: HomeKey) -> Bool? {
        guard isSearching, let i = expandedResult, results.indices.contains(i), !k.composing else { return nil }
        if shelfMenu != nil { return shelfKey(k, row: i) }
        guard !k.command, !k.option, !k.control, !k.shift else { return nil }
        // 0.38.0：提供者行的展开块：↑↓ 在动作里走，回车执行
        if !expansionActions(results[i]).isEmpty {
            let last = expansionActions(results[i]).count - 1
            switch k.keyCode {
            case 53, 123, 48: expandedResult = nil
            case 126: if expandedCursor > 0 { expandedCursor -= 1 } else { expandedResult = nil }
            case 125: if expandedCursor < last { expandedCursor += 1 } else { expandedResult = nil; moveHighlight(1) }
            case 36, 76: runExpandedAction(expandedCursor)
            default: return nil
            }
            return true
        }
        switch k.keyCode {
        case 53, 123, 48: expandedResult = nil
        case 126:
            if expandedCursor > 0 { expandedCursor -= 1 } else { expandedResult = nil }
        case 125:
            if expandedCursor < plainLines(results[i]).count - 1 { expandedCursor += 1 } else { expandedResult = nil; moveHighlight(1) }
        case 36, 76:
            runPlainLine(expandedCursor, row: i)
        default: return nil
        }
        return true
    }

    public func chooseGrid(index: Int) {
        let items = grid
        guard items.indices.contains(index) else { return }
        dismissRemovalToast()
        switch items[index].source {
        case .recentApp(let chip): onChooseChip?(chip, index + 1)
        case .pinned(let e):
            // 0.49.0：首页网格里的「搜文件」：面板保持打开，进入文件范围，光标在输入框里
            if e.kind == .feature, enterScope(ofCommand: e.value, via: "grid") { return }
            // 刚固定的入口不在入口数据里：现拼一行，执行方式和点常用入口一样
            let row = EntryRow(id: index, zone: .pinned, command: .pinned(e), title: e.name, detail: "", symbol: e.symbol, digit: nil)
            entry.onChoose?(row, index)
        }
    }

    /// 网格里的方向键。返回 nil = 没处理（不在网格里 / 不是网格用的键）
    private func gridKey(_ k: HomeKey) -> Bool? {
        // 0.30.0：键盘停在网格上时 ⌘D = 固定 / 取消固定这一格（结果列表里 ⌘D 仍是「★ 存为常用」，互不相干）
        if k.keyCode == 2, k.command, !k.option, !k.control, !k.shift, !isSearching, let g = gridCursor {
            togglePin(gridIndex: g)
            return true
        }
        guard !isSearching, !k.command, !k.option, !k.control, !k.shift else { return nil }
        let items = grid
        if let g = gridCursor {
            guard items.indices.contains(g) else { gridCursor = nil; return nil }
            switch k.keyCode {
            case 123: gridCursor = HomeGrid.move(from: g, .left, count: items.count)
            case 124: gridCursor = HomeGrid.move(from: g, .right, count: items.count)
            case 126: gridCursor = HomeGrid.move(from: g, .up, count: items.count) ?? g
            case 125: gridCursor = HomeGrid.move(from: g, .down, count: items.count)        // nil = 走出最后一排，回到列表
            case 36, 76: chooseGrid(index: g)
            case 53: gridCursor = nil
            default: return nil
            }
            return true
        }
        // 在第一行列表上按 ↑ 进网格；列表是空的，↑ ↓ 都进网格
        guard !items.isEmpty else { return nil }
        let onFirst = entry.lines.isEmpty || entry.visibleCursors.first == entry.cursor
        if (k.keyCode == 126 && onFirst) || (k.keyCode == 125 && entry.lines.isEmpty) {
            gridCursor = 0
            return true
        }
        return nil
    }

    private func recompute() {
        sources.searchSources.beginQuery()
        userMovedHighlight = false
        results = PanelSearch.run(query: query, sources: sources)
        highlighted = PanelSearch.topIndex(results)
        startProviders()
    }

    // MARK: 口令提供者的异步结果（0.36.0）

    /// 输入每变一次加一：回来的旧结果比对它，不一致就丢弃
    private var providerGeneration = 0
    private var providerTasks: [Task<Void, Never>] = []

    /// 结果里有占位行时，对每个异步答案起一个任务：回来（或超时）后原地回填
    private func startProviders() {
        providerTasks.forEach { $0.cancel() }
        providerTasks = []
        providerGeneration += 1
        guard results.contains(where: { $0.providerKey != nil }) else { return }
        let gen = providerGeneration
        let loaded = (sources.toolContext ?? ToolContext(now: sources.now, language: Localizer.effectiveLanguage)).enabled
        let providerQuery = scopeSource != nil ? String(query.drop { $0.isWhitespace }) : trimmedQuery
        for (i, hit) in sources.providers.hits(for: providerQuery, loaded: loaded).enumerated() {
            guard let part = hit.answer.asyncPart else { continue }
            let (timeout, load) = (part.timeout, part.load)
            let key = hit.key(i)
            providerTasks.append(Task { @MainActor [weak self] in
                let rows = await PanelProviderRegistry.resolve(load, timeout: timeout)
                guard let self, !Task.isCancelled, self.providerGeneration == gen else { return }
                self.fillProvider(key: key, rows: rows)
            })
        }
    }

    /// 把占位行换成真结果（nil = 失败，换成「取不到，过会再试」）。占位行的位置不变；多出来的行插在它后面；高亮停在原来那一行，不跳、不抢
    func fillProvider(key: String, rows: [ProviderRow]?) {
        guard let idx = results.firstIndex(where: { $0.providerKey == key }) else { return }
        let old = results[idx]
        // 0.38.0：回来的答案是「这句话不是我的」（noResult）：占位行直接消失，后面的行补上来，高亮跟着移
        if let rows, rows.count == 1, rows[0].isNoResult {
            var list = results
            list.remove(at: idx)
            results = list.enumerated().map { i, r in Self.renumbered(r, i) }
            if highlighted > idx { highlighted -= 1 } else if highlighted == idx { highlighted = results.isEmpty ? 0 : PanelSearch.topIndex(results) }
            if let e = expandedResult { expandedResult = e == idx ? nil : (e > idx ? e - 1 : e) }
            return
        }
        let source: [ProviderRow] = rows ?? [ProviderRow(title: old.title, detail: L("取不到，过会再试"), symbol: old.symbol, score: old.score)]
        let made = source.prefix(sources.providers.maxRows(forKey: key)).map { SearchRow(provider: $0, id: 0, digit: nil) }
        var list = results
        list.replaceSubrange(idx...idx, with: made)
        let extra = made.count - 1
        if list.count > PanelSearch.maxRows { list = Array(list.prefix(max(PanelSearch.maxRows, idx + 1))) }
        results = list.enumerated().map { i, r in Self.renumbered(r, i) }
        if highlighted > idx { highlighted += extra }
        if let e = expandedResult, e > idx { expandedResult = e + extra }
        // 0.44.0：搜索来源回填后，用户还没动过高亮、且回来的第一行比现在高亮的更好：高亮挪到它（「打两个字，要找的文件就在第一行」）
        if key.hasPrefix("src."), !userMovedHighlight, rows != nil, results.indices.contains(idx), results.indices.contains(highlighted),
           highlighted != idx, results[idx].score > results[highlighted].score { highlighted = idx }
    }

    private static func renumbered(_ r: SearchRow, _ i: Int) -> SearchRow {
        var n = SearchRow(id: i, kind: r.kind, command: r.command, title: r.title, detail: r.detail, symbol: r.symbol, iconPath: r.iconPath, score: r.score,
                          digit: i + 1 <= 9 ? i + 1 : nil, copyPlain: r.copyPlain, copyWithUnit: r.copyWithUnit, copyEquation: r.copyEquation, extraLines: r.extraLines, providerKey: r.providerKey)      // 0.44.0：别的异步来源还在途的占位行保留它的键（以前这里清成 nil，同时有两个异步来源时，一个先回来就把另一个的回填路断了）
        n.trailing = r.trailing; n.charts = r.charts; n.actions = r.actions
        n.learn = r.learn; n.filePath = r.filePath
        return n
    }

    // MARK: 选择

    public func choose(index: Int, viaCommandDigit: Bool = false) {
        guard results.indices.contains(index) else { return }
        let row = results[index]
        if row.command == .clipSendOpen {
            query = ""
            entry.openClipSend()
            return
        }
        if case .shelfFile = row.command {                 // 0.33.0：回车 = 展开这个文件的「发送…」
            openShelfMenu(row: index, startWithSend: true)
            return
        }
        // 0.49.0：口令「搜文件」：面板不关，原地进入文件范围
        if case .command(let id) = row.command, enterScope(ofCommand: id, via: "command") { return }
        // 0.44.0：「还有 N 个，→ 查看全部」：把输入换成「前缀 + 原来的字」，进入范围
        if case .providerAction(let id, let payload) = row.command, id == SearchScopeCommand.id {
            if sources.searchSources.scope(of: payload)?.source.scopeEntry != nil { pendingScopeVia = "summary" }
            query = payload
            pendingScopeVia = nil
            return
        }
        // 0.44.0：原地命令（网络小工具：回车确认才联网）：面板不关，模块改完自己的状态后按现有输入重出一遍结果
        if case .providerAction(let id, let payload) = row.command, PanelInPlace.shared.handles(id) {
            applyInPlace(id, payload)
            return
        }
        learnChoice(of: row)
        if row.kind == .fallback, let kind = Self.fallbackKind(row.command) { onSearchFallback?(kind) }
        flushSearchStats()
        if row.needsConfirm {
            if confirming != row.command { confirming = row.command; highlighted = index; return }
            confirming = nil
        }
        onChooseResult?(row, index + 1, viaCommandDigit)
    }

    static func fallbackKind(_ c: SearchCommand) -> String? {
        switch c {
        case .fallbackNote: "note"
        case .fallbackTodo: "todo"
        case .fallbackSearch: "search"
        case .fallbackAsk: "ask"
        case .fallbackTranslate: "translate"
        case .fallbackFlomo: "flomo"
        case .providerAction(let id, _) where id == FallbackSearch.openCommandID: "site"
        default: nil
        }
    }

    public func chooseChip(index: Int) {
        guard chips.indices.contains(index) else { return }
        onChooseChip?(chips[index], index + 1)
    }

    public func moveHighlight(_ delta: Int) {
        confirming = nil
        expandedResult = nil
        shelfMenu = nil
        clearPreview()
        userMovedHighlight = true
        if isSearching {
            guard !results.isEmpty else { return }
            highlighted = (highlighted + delta + results.count) % results.count
        } else {
            entry.homeMove(delta)
        }
    }

    // MARK: 按键

    /// 面板窗口先收到每个按键，返回 true = 这次按键已处理（不再交给输入框）。
    /// 规则：输入框为空时 1–9 直选 ③④ 的行；一旦输入了字，数字进输入框，直选改为 ⌘1–9；↑↓ 移动高亮，回车执行；
    /// Esc 先清空输入、再按一次关面板；输入法组字中（composing）所有按键都交给输入法。
    public func handle(_ k: HomeKey) -> Bool {
        touched = true
        if k.composing { return false }
        if pendingDigit != nil {
            if k.keyCode == 53 { cancelPendingDigit() } else { flushPendingDigit() }
        }
        if let handled = newsKey(k) { return handled }
        if k.keyCode == 6, k.command, !k.option, !k.control, !k.shift, pinToast?.canUndo == true { undoPin(); return true }
        dismissRemovalToast()
        if let handled = expandedKey(k) { return handled }
        if !isSearching, newsPage == nil, k.keyCode == 124, !k.command, !k.option, !k.control, !k.shift,
           case .banner(let b)? = entry.lines.first(where: { $0.id == entry.cursor.lineID })?.primary.command, b.kind == .news {
            openNews()          // → 在「这次更新」那一行上展开小页
            return true
        }
        if newsPage == nil, let handled = gridKey(k) { return handled }
        switch k.keyCode {
        case 51:
            // 0.48.0：在范围里、输入框已经空了，再按删除键 = 退出范围（胶囊消失）
            guard !k.command, !k.option, !k.control, !k.shift, scopeSource != nil, fieldDisplayText.isEmpty else { return false }
            exitScope()
            return true
        case 53:
            if confirming != nil { confirming = nil } else if !query.isEmpty { query = "" } else if entry.expanded != nil { entry.homeCollapse() } else { onClose?() }
            return true
        case 2:
            guard k.command, !k.option, !k.control, !k.shift, isSearching, results.indices.contains(highlighted), case .toolResult = results[highlighted].command else { return false }
            onSaveFavorite?(results[highlighted], highlighted + 1)
            return true
        case 126, 125:
            guard !k.command, !k.option, !k.control else { return false }
            moveHighlight(k.keyCode == 126 ? -1 : 1)
            return true
        case 123:
            guard !isSearching, !k.command, !k.option, !k.control, !k.shift, entry.expanded != nil else { return false }
            entry.homeCollapse()
            return true
        case 48, 124:
            // 0.44.0：打了来源名（「文件」「f」）再按 Tab：进入范围（补成「文件 」）；「还有 N 个」那一行上 → / Tab = 看全部
            if isSearching, k.keyCode == 48, !k.command, !k.option, !k.control, !k.shift, let done = sources.searchSources.tabCompletion(for: query) {
                query = done
                return true
            }
            if isSearching, !k.command, !k.option, !k.control, !k.shift, results.indices.contains(highlighted),
               case .providerAction(let id, _) = results[highlighted].command, id == SearchScopeCommand.id {
                if k.keyCode == 124, caretAtEnd?() != true { return false }
                choose(index: highlighted)
                return true
            }
            // 首页（没打字）：→ 展开这一行的全部动作，Tab 展开 / 收起（空输入框里 → 没有别的用途）
            if !isSearching {
                guard !k.command, !k.option, !k.control, !k.shift else { return false }
                if k.keyCode == 48 { entry.homeToggleExpand() } else { entry.homeExpand() }
                return true
            }
            // 0.33.0：文件架里的文件：Tab / → 展开动作（发送… / 拖出 / 在访达中显示 / 复制路径 / 挪到常用 / 改名）
            if !k.command, !k.option, !k.control, !k.shift, isShelfRow(highlighted) {
                if k.keyCode == 124, caretAtEnd?() != true { return false }
                openShelfMenu(row: highlighted, startWithSend: false)
                return true
            }
            // 0.30.0：App、Zapthen 功能、系统设置项、书签这几类结果行：Tab / → 展开动作（含「固定到常驻快捷方式」）
            if !k.command, !k.option, !k.control, !k.shift, results.indices.contains(highlighted), results[highlighted].kind != .tool,
               plainLines(results[highlighted]).count > 1 || !expansionActions(results[highlighted]).isEmpty {
                if k.keyCode == 124, caretAtEnd?() != true { return false }
                toggleExpand(row: highlighted)
                return true
            }
            // Tab / →：高亮的是小工具行时展开到「小工具」窗口（→ 只在光标已在末尾时算，不抢输入框里移动光标）
            guard !k.command, !k.option, !k.control, !k.shift, results.indices.contains(highlighted),
                  results[highlighted].kind == .tool || results[highlighted].kind == .toolOpen else { return false }
            if k.keyCode == 124, caretAtEnd?() != true { return false }
            if results[highlighted].kind == .tool { onExpandTool?(results[highlighted], highlighted + 1) } else { choose(index: highlighted) }
            return true
        case 36, 76:
            guard !k.control else { return false }
            if isSearching, !k.command, results.indices.contains(highlighted), results[highlighted].kind == .tool || results[highlighted].kind == .calc {
                if k.shift && !k.option { onCopyVariant?(results[highlighted], .equation); return true }
                if k.option && !k.shift && results[highlighted].kind == .tool { onCopyVariant?(results[highlighted], .withUnit); return true }
            }
            // 0.33.0：访达文件的「放进文件架 › 临时」上按 ⌥↩ = 复制进来（原文件留在原处）
            if !isSearching, k.option, !k.command, !k.shift, entry.cursorOnShelfTemp {
                entry.shelfCopyHeld = true
                entry.homeChooseHighlighted()
                entry.shelfCopyHeld = false
                return true
            }
            if k.command != k.option {                                  // ⌘↩ 或 ⌥↩（不同时按）：记一下
                guard isSearching else { return false }
                if k.command, results.indices.contains(highlighted) {
                    switch results[highlighted].command {
                    case .calc: onOpenCalcPad?(trimmedQuery); return true
                    case .toolResult: onPasteTool?(results[highlighted], highlighted + 1); return true
                    default: break
                    }
                    if MiniBrowserQuery.parse(trimmedQuery) != nil, onOpenMini?(trimmedQuery) == true { onClose?(); return true }
                }
                onQuickNote?(trimmedQuery, k.command ? .cmdEnter : .optEnter)
                return true
            }
            guard !k.command, !k.option else { return false }
            if isSearching { choose(index: highlighted) } else { entry.shelfCopyHeld = false; entry.homeChooseHighlighted() }
            return true
        default: break
        }
        guard let n = k.digit, !k.option, !k.control else { return false }
        if k.command {
            guard isSearching else { return false }
            if let i = results.firstIndex(where: { $0.digit == n }) { choose(index: i, viaCommandDigit: true) }
            return true
        }
        guard query.isEmpty, !k.shift else { return false }          // 已经有字：数字进输入框
        guard entry.lines.contains(where: { $0.digit == n }) else { return false }
        // 空输入框里的数字：先扣住一小会儿。紧接着又来了字符，说明在打算式（12*3+4），数字归输入框；没有，才是直选。
        pendingDigit = n
        pendingToken += 1
        let token = pendingToken
        scheduler(Self.digitHold) { [weak self] in
            guard let self, self.pendingToken == token, let d = self.pendingDigit else { return }
            self.pendingDigit = nil
            self.entry.homeChooseDigit(d)
        }
        return true
    }

    private func flushPendingDigit() {
        guard let d = pendingDigit else { return }
        pendingDigit = nil
        pendingToken += 1
        query = String(d)
    }

    private func cancelPendingDigit() {
        pendingDigit = nil
        pendingToken += 1
    }
}

// MARK: - 视图

struct AppIconCache {
    nonisolated(unsafe) private static let cache = NSCache<NSString, NSImage>()
    static func icon(_ path: String) -> NSImage {
        if let hit = cache.object(forKey: path as NSString) { return hit }
        let img = NSWorkspace.shared.icon(forFile: path)
        img.size = NSSize(width: 32, height: 32)
        cache.setObject(img, forKey: path as NSString)
        return img
    }
}

/// 面板里的输入框：面板一出现就是第一响应者。用 NSTextField 是为了拿到输入法组字状态（marked text）。
final class HomeTextField: NSTextField {
    /// 预填了文字：拿到焦点后全选
    var selectAllOnFocus = false
    /// 0.27.0：光标是珊瑚色（签名细节之一）
    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        (currentEditor() as? NSTextView)?.insertionPointColor = NSColor(srgbRed: 0.88, green: 0.38, blue: 0.29, alpha: 1)
        return ok
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let w = self.window else { return }
            w.makeFirstResponder(self)
            if self.selectAllOnFocus { self.currentEditor()?.selectAll(nil) }
        }
    }
}

struct SearchField: NSViewRepresentable {
    @ObservedObject var model: PanelHomeModel
    @ObservedObject private var lang = LanguageStore.shared

    func makeNSView(context: Context) -> HomeTextField {
        let f = HomeTextField()
        f.placeholderString = model.searchPlaceholder
        f.font = .systemFont(ofSize: PanelMetrics.searchFontSize)
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.lineBreakMode = .byTruncatingTail
        f.cell?.usesSingleLineMode = true
        f.cell?.isScrollable = true
        f.stringValue = model.fieldDisplayText
        f.selectAllOnFocus = model.prefilled
        f.delegate = context.coordinator
        model.applyToField = { [weak f] s in
            guard let f, f.stringValue != s else { return }
            f.stringValue = s
            (f.currentEditor() as? NSTextView)?.setSelectedRange(NSRange(location: (s as NSString).length, length: 0))
        }
        model.fieldText = { [weak f] in f?.stringValue }
        model.focusField = { [weak f] in guard let f, let w = f.window else { return }; w.makeFirstResponder(f) }
        model.caretAtEnd = { [weak f] in
            guard let f, let ed = f.currentEditor() else { return false }
            return ed.selectedRange.length == 0 && ed.selectedRange.location == (f.stringValue as NSString).length
        }
        return f
    }

    func updateNSView(_ f: HomeTextField, context: Context) {
        f.placeholderString = model.searchPlaceholder
    }

    func makeCoordinator() -> Coordinator { Coordinator(model) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        let model: PanelHomeModel
        init(_ model: PanelHomeModel) { self.model = model }
        func controlTextDidChange(_ obj: Notification) {
            guard let f = obj.object as? NSTextField else { return }
            MainActor.assumeIsolated { model.query = model.composeQuery(fieldText: f.stringValue) }       // 组字中的拼音也算：可以边打边搜；在范围里就把前缀接回去
        }
    }
}

/// 输入框里的范围胶囊（图标 + 「文件」+ ×）：搜索框里唯一的范围元素；点 × 退出，空输入按删除键也退出
struct ScopeCapsule: View {
    let iconID: String?
    let title: String
    let exit: () -> Void
    var body: some View {
        HStack(spacing: ZSpace.s1) {
            if let iconID { RowIcon(id: iconID, size: 18) }
            Text(title).font(.system(size: ZSize.meta, weight: .medium)).foregroundStyle(ZapthenStyle.accent).lineLimit(1).fixedSize()
            Button(action: exit) {
                Image(systemName: "xmark").font(.system(size: ZSize.label, weight: .bold)).imageScale(.small).foregroundStyle(ZapthenStyle.text3)
            }
            .buttonStyle(.plain)
            .help(L("退出%@范围", title))
            .accessibilityLabel(L("退出%@范围", title))
        }
        .padding(.leading, ZSpace.s2).padding(.trailing, ZSpace.s2).padding(.vertical, ZSpace.s1)
        .background(Capsule().fill(ZapthenStyle.chipFill))
    }
}

public struct PanelHomeView: View {
    @ObservedObject var model: PanelHomeModel
    @ObservedObject private var lang = LanguageStore.shared
    public init(model: PanelHomeModel) { self.model = model }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            searchBar
            PanelDivider()
            if model.isSearching {
                resultsList
            } else {
                let grid = model.grid
                if !grid.isEmpty {
                    gridView(grid)
                    if !model.entry.lines.isEmpty { PanelDivider() }
                }
                if let page = model.newsPage {
                    WhatsNewPageView(model: page, tryItem: { model.tryNewsItem($0) }, allNotes: { model.onShowAllNotes?() }, ok: { model.dismissNews() })
                } else if let hint = model.entry.emptyHint, grid.isEmpty {
                    HStack(spacing: ZSpace.s3) {
                        Image(systemName: "sparkles").foregroundStyle(ZapthenStyle.text2)
                        Text(hint).font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text2).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(ZSpace.s4)
                } else if !model.entry.lines.isEmpty {
                    HomeLinesView(model: model.entry, iconPath: model.appIconPath, suppressHighlight: model.gridCursor != nil)
                }
            }
            if let toast = model.pinToast {
                PanelDivider()
                PinToastBar(toast: toast, undo: { model.undoPin() })
            } else if model.isSearching {
                PanelDivider()
                KeyHintBar(text: footer)
            }
        }
    }

    private var footer: String {
        if model.isSearching {
            if model.confirming != nil { return L("再按一次回车才执行 · Esc 取消") }
            if model.results.indices.contains(model.highlighted), model.results[model.highlighted].kind == .tool { return L("↩ 复制数字 · ⌥↩ 带单位 · ⇧↩ 带算式 · ⌘↩ 贴到前台 · ⌘D 存为常用 · → 展开") }
            if model.results.indices.contains(model.highlighted), model.results[model.highlighted].kind == .calc { return L("↩ 复制 · ⇧↩ 带算式 · ⌘↩ 开自由计算 · Esc 清空") }
            if model.isShelfRow(model.highlighted) {
                if let m = model.shelfMenu {
                    if m.mode == .send { return L("↩ 确定 · ↑↓ 选择 · Esc 返回") }
                    return model.previewPath == nil ? L("↩ 确定 · ↑↓ 选择 · 空格 预览 · Esc 返回") : L("↩ 确定 · ↑↓ 选择 · 空格 收起预览 · Esc 返回")
                }
                return model.isOwnShelfRow(model.highlighted) ? L("↩ 发送… · → 更多动作 · 按住可拖出 · Esc 清空") : L("↩ 打开 · → 更多动作 · 按住可拖出 · Esc 清空")
            }
            if model.results.indices.contains(model.highlighted), model.pinState(model.results[model.highlighted]) != .notPinnable {
                return model.expandedResult == nil ? L("↩ 执行 · → 固定到常驻快捷方式 · ⌘↩ 记成笔记 · Esc 清空") : L("↩ 确定 · ↑↓ 选择 · Esc 收起")
            }
            // 0.42.0：口令提供者的结果行（行情）按自己的类型给提示，不出现与它们无关的「记成笔记」「连同刚复制的」
            if model.results.indices.contains(model.highlighted), model.results[model.highlighted].fromProvider {
                if model.expansionActions(model.results[model.highlighted]).isEmpty, model.results[model.highlighted].isFallbackListRow {
                    return model.expandedResult == nil ? L("↩ 执行 · → 展开 · Esc 清空") : L("↩ 确定 · ↑↓ 选择 · Esc 收起")
                }
                if model.expansionActions(model.results[model.highlighted]).isEmpty { return L("↩ 执行 · Esc 清空") }
                return model.expandedResult == nil ? L("↩ 执行 · → 展开 · Esc 清空") : L("↩ 确定 · ↑↓ 选择 · Esc 收起")
            }
            return L("↩ 执行 · ⌘↩ 记成笔记 · ⌥↩ 连同刚复制的 · Esc 清空")
        }
        return ""
    }

    private var searchBar: some View {
        HStack(spacing: ZSpace.s3) {
            Image(systemName: "magnifyingglass").font(.system(size: ZSize.query)).foregroundStyle(ZapthenStyle.text2)
            // 0.49.0（卡 51）：搜索框平时干干净净；只有在范围里才有唯一一个胶囊（图标 + 名字 + ×），点 × 或空输入按删除键退出
            if let title = model.scopeCapsuleTitle { ScopeCapsule(iconID: model.scopeCapsuleIcon, title: title) { model.exitScope() } }
            SearchField(model: model).frame(height: 30)
            if !model.query.isEmpty {
                Button { model.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: ZSize.row)).foregroundStyle(ZapthenStyle.text3)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, ZSpace.s5)
        .frame(height: ZRow.search)
    }

    /// 0.26.0：常驻快捷方式。大图标 + 名字，一排 8 个，最多 2 排
    private func gridView(_ items: [HomeGridItem]) -> some View {
        VStack(spacing: 2) {
            ForEach(Array(HomeGrid.rows(items).enumerated()), id: \.offset) { r, rowItems in
                HStack(spacing: 0) {
                    ForEach(Array(rowItems.enumerated()), id: \.element.id) { c, item in
                        let index = r * HomeGrid.columns + c
                        HomeGridCell(item: item, keyboardSelected: model.gridCursor == index, forceHover: model.gridHoverPreview == index, iconPath: model.appIconPath,
                                     choose: { model.chooseGrid(index: index) }, pin: { model.pinGrid(index: index) }, unpin: { model.unpinGrid(index: index) })
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, PanelMetrics.gridInset)
        .padding(.vertical, ZSpace.s2)
    }

    private var resultsList: some View {
        VStack(spacing: 2) {
            ForEach(model.results) { row in
                SearchRowView(row: row, highlighted: row.id == model.highlighted, confirming: model.confirming == row.command)
                    .background(shelfDragLayer(row))
                    .contentShape(Rectangle())
                    .onTapGesture { model.choose(index: row.id) }
                    .contextMenu {
                        switch model.pinState(row) {
                        case .notPinnable: EmptyView()
                        case .canPin: Button(L("固定到常驻快捷方式")) { model.togglePin(row: row) }
                        case .pinned: Button(L("取消固定")) { model.togglePin(row: row) }
                        }
                    }
                if model.expandedResult == row.id, let sm = model.shelfMenu {
                    shelfMenuRows(sm, rowID: row.id)
                } else if model.expandedResult == row.id, !model.expansionActions(row).isEmpty {
                    ProviderExpandView(row: { var r = row; r.actions = model.expansionActions(row); return r }(), cursor: model.expandedCursor, chart: model.expandedChart, run: { model.runExpandedAction($0) })
                } else if model.expandedResult == row.id {
                    let lines = model.plainLines(row)
                    ResultActionsView(lines: lines, pinned: { if case .pinned = model.pinState(row) { true } else { false } }(), cursor: model.expandedCursor,
                                      run: { model.runPlainLine($0, row: row.id) })
                }
            }
        }
        .padding(ZSpace.inset)
    }
}

extension PanelHomeView {
    /// 0.33.0：文件架里的文件可以直接从结果行上按住拖出
    @ViewBuilder fileprivate func shelfDragLayer(_ row: SearchRow) -> some View {
        if let ref = model.shelfRef(of: row) {
            RowInteractionLayer(onClick: { _ in model.choose(index: row.id) }, dragItems: { [.file(ref.url)] },
                                onDragBegan: { model.onShelfDragBegan?([ref]) }, onDragEnded: { _ in })
        } else {
            Color.clear
        }
    }

    @ViewBuilder fileprivate func shelfMenuRows(_ sm: ShelfMenu, rowID: Int) -> some View {
        VStack(spacing: 1) {
            switch sm.mode {
            case .actions:
                ForEach(Array(sm.actions.enumerated()), id: \.offset) { k, a in
                    ShelfActionRow(action: a, highlighted: k == sm.cursor)
                        .background(RowInteractionLayer(onClick: { _ in model.chooseShelfMenu(option: k) },
                                                        dragItems: a == .drag ? { model.results.indices.contains(rowID) ? (model.shelfRef(of: model.results[rowID]).map { [.file($0.url)] } ?? []) : [] } : nil,
                                                        onDragBegan: { if model.results.indices.contains(rowID), let r = model.shelfRef(of: model.results[rowID]) { model.onShelfDragBegan?([r]) } },
                                                        onDragEnded: { _ in }))
                        .contentShape(Rectangle())
                        .onTapGesture { model.chooseShelfMenu(option: k) }
                }
            case .send:
                ForEach(Array(sm.sendOptions.enumerated()), id: \.element.id) { k, opt in
                    SendOptionRow(option: opt, highlighted: k == sm.cursor, iconPath: model.appIconPath)
                        .contentShape(Rectangle())
                        .onTapGesture { model.chooseShelfMenu(option: k) }
                }
            }
            if sm.mode == .actions, let img = model.previewImage, model.previewPath != nil {
                Image(nsImage: img).resizable().scaledToFit()
                    .frame(maxWidth: FilePreviewer.side, maxHeight: FilePreviewer.side)
                    .clipShape(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).strokeBorder(ZapthenStyle.hairline))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 36).padding(.vertical, ZSpace.s2)
            }
        }
    }
}

/// 底栏：把「↩ 复制数字 · ⌥↩ 带单位 …」这串（已本地化）拆开，快捷键画成键帽、动作名用文字，最多 3 + 1 条
struct KeyHintBar: View {
    let text: String

    /// 开头那一小段是不是按键（⌘⌥⇧⌃↩→ 加至多一个字母，或 Esc）
    static func isKey(_ s: Substring) -> Bool {
        if s == "Esc" { return true }
        guard !s.isEmpty, s.count <= 4 else { return false }
        return s.allSatisfy { "⌘⌥⇧⌃↩→←↑↓⌫".contains($0) || ($0.isASCII && $0.isLetter && $0.isUppercase) } && s.contains { "⌘⌥⇧⌃↩→←↑↓⌫".contains($0) }
    }

    static func segments(_ text: String) -> [(key: String?, label: String)] {
        let parts = text.components(separatedBy: " · ")
        var out: [(String?, String)] = parts.map { part in
            if let sp = part.firstIndex(of: " "), isKey(part[part.startIndex..<sp]) {
                return (String(part[part.startIndex..<sp]), String(part[part.index(after: sp)...]))
            }
            return (nil, part)
        }
        if out.count > 4 { out = Array(out.prefix(3)) + [out[out.count - 1]] }
        return out
    }

    var body: some View {
        HStack(spacing: ZSpace.s4) {
            ForEach(Array(Self.segments(text).enumerated()), id: \.offset) { _, seg in
                HStack(spacing: ZSpace.s2) {
                    if let k = seg.key { Keycap(text: k) }
                    Text(seg.label).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, ZSpace.s3 + ZSpace.s1)
        .frame(height: 36)
    }
}

struct SearchRowView: View {
    let row: SearchRow
    let highlighted: Bool
    var confirming = false

    var body: some View {
        if row.trailing != nil { quoteBody } else if row.kind == .tool || row.isPrefilledOpen { toolBody } else { listBody }
    }

    /// 0.38.0：带右侧读数的提供者行（行情）：左边名字 + 说明，右边迷你线、现价、涨跌幅
    private var quoteBody: some View {
        HStack(spacing: ZSpace.s3) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(.system(size: ZSize.row, weight: .medium)).foregroundStyle(ZapthenStyle.text1).lineLimit(1).truncationMode(.tail)
                if !row.detail.isEmpty {
                    Text(row.detail).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text3).lineLimit(1).truncationMode(.tail)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: ZSpace.s2)
            if let t = row.trailing { ProviderTrailingView(t: t) }
        }
        .padding(.horizontal, ZSpace.s3)
        .frame(height: 56)
        .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(highlighted ? ZapthenStyle.selFill : Color.clear))
    }

    /// 选中时右边那个「动作字」：珊瑚，说明按回车会发生什么（只给两三类，别的行只画 ↩ 键帽）
    private var actionLabel: String? {
        switch row.kind {
        case .tool: L("复制数字")
        case .calc: L("复制")
        case .app, .settings, .zapthenSettings, .bookmark, .note: L("打开")
        case .shelf: L("发送…")
        default: nil
        }
    }

    static func isKeyHint(_ t: String) -> Bool { t.first.map { "⌘⌥⇧⌃↩".contains($0) } ?? false }

    /// 右侧：选中 = 珊瑚动作字 + ↩ 键帽；没选中 = 一个很淡的 ⌘ 编号
    @ViewBuilder private var trailing: some View {
        if highlighted {
            HStack(spacing: ZSpace.s2) {
                if let a = actionLabel { Text(a).font(.system(size: ZSize.meta, weight: .medium)).foregroundStyle(ZapthenStyle.accent).lineLimit(1) }
                Keycap(text: "↩")
            }
            .fixedSize().layoutPriority(3)
        } else if let n = row.digit {
            Text("⌘\(n)").font(.system(size: ZSize.meta).monospacedDigit()).foregroundStyle(ZapthenStyle.text3).fixedSize()
        }
    }

    /// 小工具结果行：上面是答案，下面一行算式说明
    private var toolBody: some View {
        HStack(spacing: ZSpace.s3) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(.system(size: ZSize.result, weight: .semibold).monospacedDigit()).foregroundStyle(ZapthenStyle.text1).lineLimit(1).truncationMode(.tail)
                Text(row.detail).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if !row.extraLines.isEmpty {
                    // 0.24.0：附加行带标签，放不下折成下一行，不用省略号截掉数字
                    FlowLayout(spacing: ZSpace.s2, lineSpacing: 1) {
                        ForEach(Array(row.extraLines.enumerated()), id: \.offset) { i, t in
                            Text(i < row.extraLines.count - 1 ? t + " ·" : t).font(.system(size: ZSize.meta).monospacedDigit()).foregroundStyle(ZapthenStyle.text3).lineLimit(1).fixedSize()
                        }
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, ZSpace.s3)
        .frame(minHeight: row.extraLines.isEmpty ? 56 : 72)
        .padding(.vertical, row.extraLines.isEmpty ? 0 : ZSpace.s1)
        .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(highlighted ? ZapthenStyle.selFill : Color.clear))
    }

    private var listBody: some View {
        HStack(spacing: ZSpace.s3) {
            icon
            Text(confirming ? L("再按一次回车确认：%@", row.title) : row.title)
                .font(.system(size: ZSize.row, weight: row.kind == .calc || confirming ? .semibold : .regular))
                .foregroundStyle(confirming ? Color.red.opacity(0.85) : ZapthenStyle.text1)
                .lineLimit(1).truncationMode(.tail)
                .layoutPriority(2)
            if confirming {
                Spacer(minLength: ZSpace.s2)
                Text(L("Esc 取消")).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3).lineLimit(1).layoutPriority(1)
            } else {
                // 「⌥↩ 连同刚复制的」这类按键提示只在选中时出现；没选中的行右边只留编号
                if !row.detail.isEmpty, highlighted || !Self.isKeyHint(row.detail) {
                    Text(row.detail).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text3).lineLimit(1).truncationMode(.tail).layoutPriority(1)
                }
                Spacer(minLength: ZSpace.s2)
                trailing
            }
        }
        .padding(.horizontal, ZSpace.s3)
        .frame(height: ZRow.panel)
        .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(highlighted ? ZapthenStyle.selFill : Color.clear))
    }

    @ViewBuilder private var icon: some View {
        if let p = row.iconPath {
            Image(nsImage: AppIconCache.icon(p)).resizable().frame(width: 28, height: 28)
        } else if let sid = WebSiteMatch.siteID(inSymbol: row.symbol) {
            WebSiteIcon(siteID: sid, size: 28)                  // 0.39.0：网站行用站点图标（取不到画首字母方块）
        } else if let hex = ColorSwatch.hex(inSymbol: row.symbol) {
            ColorSwatchIcon(hex: hex)                           // 0.41.0：取色的最近颜色用色块
        } else if row.kind == .tool || row.isPrefilledOpen {
            RowIcon(id: row.iconID ?? IconCatalog.id(kind: RowIdentity.toolKind(symbol: row.symbol)), kind: RowIdentity.toolKind(symbol: row.symbol), symbol: row.symbol, size: 40)
        } else if let k = RowIdentity.kind(forSearch: row.kind) {
            RowIcon(kind: k, symbol: row.symbol, secret: row.secretMasked, size: 28)     // 0.45.0：搜索行的图标经 RowIdentity 取类型色
        } else {
            RowIcon(id: row.iconID ?? "", size: 28, host: row.iconHost, name: row.iconName ?? row.title)       // 0.47.0：固定行专属图标，其余首字图标
        }
    }
}

/// 大格子：48pt 图标 + 名字。键盘选中或鼠标悬停时整格淡底高亮；右键可以固定 / 取消固定
struct HomeGridCell: View {
    let item: HomeGridItem
    let keyboardSelected: Bool
    var forceHover = false
    let iconPath: (String) -> String?
    let choose: () -> Void
    let pin: () -> Void
    let unpin: () -> Void
    @State private var hovering = false
    private var showsPlus: Bool { Self.plusVisible(isPinned: item.isPinned, hovering: hovering || forceHover, keyboardSelected: keyboardSelected) }
    /// 「＋」只给自动补的格子；已固定的格子无论悬停还是键盘停留都没有任何按钮
    static func plusVisible(isPinned: Bool, hovering: Bool, keyboardSelected: Bool) -> Bool { !isPinned && (hovering || keyboardSelected) }
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        VStack(spacing: ZSpace.s1) {
            icon
            Text(item.shortName).font(.system(size: ZSize.label)).foregroundStyle(keyboardSelected || item.isPinned ? ZapthenStyle.text1 : ZapthenStyle.text2)      // 0.50.0：固定的用主色，自动补的用次级灰
                .lineLimit(1).minimumScaleFactor(0.72).multilineTextAlignment(.center)
                .frame(width: PanelMetrics.gridCell - 8)
        }
        .frame(width: PanelMetrics.gridCell, height: 82)
        .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(keyboardSelected ? ZapthenStyle.selFill : ((hovering || forceHover) ? ZapthenStyle.hoverFill : Color.clear)))
        .overlay(alignment: .topTrailing) { plusControl }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: choose)
        .contextMenu {
            if item.isPinned { Button(L("从常驻移除"), action: unpin) } else { Button(L("固定到常驻快捷方式"), action: pin) }
        }
        .help(item.name)
        .accessibilityLabel(item.name)
    }

    /// 0.50.0：只有自动补的格子悬停 / 键盘停留时右上角出「＋」（固定到这里）；已固定的格子不放任何图钉，取消只走右键和 ⌘D
    @ViewBuilder private var plusControl: some View {
        if showsPlus {
            Button(action: pin) {
                Image(systemName: "plus").font(.system(size: ZSize.label, weight: .semibold)).imageScale(.small).foregroundStyle(ZapthenStyle.text1)
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(ZapthenStyle.chipFill))
                    .overlay(Circle().strokeBorder(ZapthenStyle.hairline, lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .help(L("固定到常驻快捷方式"))
            .accessibilityLabel(L("固定到常驻快捷方式"))
            .padding(.top, ZSpace.s1).padding(.trailing, ZSpace.s1)
        }
    }

    @ViewBuilder private var icon: some View {
        if let path = item.appPath ?? item.appBundleID.flatMap(iconPath) {
            Image(nsImage: AppIconCache.icon(path)).resizable().frame(width: PanelMetrics.gridIcon, height: PanelMetrics.gridIcon)
        } else if let sid = item.siteID {
            WebSiteIcon(siteID: sid, size: PanelMetrics.gridIcon)       // 0.39.0：固定的网站用站点图标
        } else {
            RowIcon(id: item.iconID, size: PanelMetrics.gridIcon, host: item.iconHost, name: item.name)
        }
    }
}

/// 0.30.0：底部那行轻提示（已固定到常驻快捷方式 · 撤销）
struct PinToastBar: View {
    let toast: PanelHomeModel.PinToast
    let undo: () -> Void
    var body: some View {
        HStack(spacing: ZSpace.s3) {
            Image(systemName: toast.canUndo ? "pin.fill" : "exclamationmark.circle").font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
            Text(toast.message).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text1).lineLimit(1)
            if toast.canUndo {
                Text("·").foregroundStyle(ZapthenStyle.text3)
                Button(action: undo) {
                    Text(L("撤销")).font(.system(size: ZSize.meta, weight: .medium)).foregroundStyle(ZapthenStyle.accent)
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, ZSpace.s3 + ZSpace.s1)
        .frame(height: 36)
        .accessibilityElement(children: .combine)
    }
}

/// 0.30.0：结果行展开后的动作：打开 / 固定到常驻快捷方式（已固定的写「取消固定」）
struct ResultActionsView: View {
    let lines: [PanelHomeModel.PlainLine]
    let pinned: Bool
    let cursor: Int
    let run: (Int) -> Void

    var body: some View {
        VStack(spacing: 1) {
            ForEach(Array(lines.enumerated()), id: \.offset) { k, l in
                switch l {
                case .open: line(L("打开"), "arrow.up.right", on: cursor == k) { run(k) }
                case .pin: line(pinned ? L("取消固定") : L("固定到常驻快捷方式"), pinned ? "pin.slash" : "pin", on: cursor == k) { run(k) }
                case .settings: line(L("设置…"), "gearshape", on: cursor == k) { run(k) }
                }
            }
        }
        .padding(.leading, ZSpace.s6 + ZSpace.s3)
    }

    private func line(_ title: String, _ symbol: String, on: Bool, action: @escaping () -> Void) -> some View {
        HStack(spacing: ZSpace.s3) {
            Image(systemName: symbol).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2).frame(width: 18)
            Text(title).font(.system(size: ZSize.row)).foregroundStyle(ZapthenStyle.text1)
            Spacer(minLength: 0)
            if on { Keycap(text: "↩") }
        }
        .padding(.horizontal, ZSpace.s3)
        .frame(height: ZRow.panel - 8)
        .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(on ? ZapthenStyle.selFill : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
    }
}

extension SearchRow {
    /// 0.71.0：备用搜索那张表里出来的行（不含上面单独出的「问 AI」「翻译」）
    var isFallbackListRow: Bool { kind == .fallback && score <= NameMatch.contains }
    /// 0.71.0：网站搜索的行用那个网站自己的图标
    var iconHost: String? {
        if case .providerAction(let id, let payload) = command, id == FallbackSearch.openCommandID { return SiteIconStore.host(of: payload) }
        return nil
    }
    /// 0.46.0：小工具行的专属图标——按命令里的工具定，不按符号猜（dice 等符号被好几个工具共用）。
    /// 0.47.0：非工具的固定行（兜底的记笔记 / 待办 / 搜索 / 问 / flomo、Zapthen 设置项、打开窗口、去网页）也各有专属图标；没有的返回 nil（走首字图标）
    var iconID: String? {
        switch command {
        case .toolResult(let t, _, _): return IconCatalog.id(toolID: t)
        case .openToolPrefilled(let t, _): return IconCatalog.id(toolID: t)
        case .openTool(let t, _): return t.map(IconCatalog.id(toolID:))
        case .devQR: return "tool.qr"
        case .fallbackNote: return "searchrow.note"
        case .fallbackTodo: return "searchrow.todo"
        case .fallbackSearch: return "searchrow.search"
        case .fallbackAsk: return "searchrow.ask"
        case .fallbackTranslate: return "action.translate"
        case .fallbackFlomo: return "searchrow.flomo"
        case .zapthenSettings, .settings: return "searchrow.settings"
        case .openLibrary, .newNote, .openShelf: return "searchrow.window"
        case .webOpen: return "searchrow.web"
        case .quitApp, .killPort: return "tool.kill"
        case .keepAwakeStart, .keepAwakeStop: return "tool.keepAwake"
        case .timerStart, .timerAction: return "tool.timer"
        case .healthCup, .healthPause, .healthResume: return "tool.health"
        case .screenshot: return "tool.image"
        case .recognizeClipboardText: return "tool.ocr"
        case .clipSendOpen: return "obj.clipboard"
        case .shelfFile: return "obj.folder"
        case .providerAction(let id, _) where id == SearchScopeCommand.id: return "cat.file"        // 0.48.0：「文件里有 N 个」汇总行
        case .providerAction(let id, _) where id == WebPanelModule.miniOpenCommandID: return "new.browser"
        default: return nil
        }
    }
}
