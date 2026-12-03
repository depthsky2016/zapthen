import SwiftUI
import Combine
import ItemsCore

// 卡 09（0.12.0）：什么都没选时，长按右键出的「入口面板」。
// 三个区固定顺序：刚复制的东西 / 当前页面或文档（或刚才看的那页）/ 常用入口。纯逻辑在 EntryModel，读剪贴板、读窗口都在 App 层注入。

// MARK: - 常用入口

/// 设置里自己加的入口：网址、App、快捷指令，0.30.0 起还有 Zapthen 自己的功能（笔记、剪贴板、小工具…）
public struct PinnedEntry: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case url, app, shortcut, feature }
    public var id: String
    public var kind: Kind
    public var name: String
    /// url = 网址；app = bundle id；shortcut = 快捷指令名；feature = 快捷键注册表里的命令 id（`ShortcutID`）
    public var value: String

    public init(id: String = UUID().uuidString, kind: Kind, name: String, value: String) {
        self.id = id; self.kind = kind; self.name = name; self.value = value
    }

    public var isValid: Bool {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines), v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, !v.isEmpty else { return false }
        switch kind {
        case .url:
            guard let u = URL(string: v), let s = u.scheme?.lowercased(), !s.isEmpty else { return false }
            return u.host?.isEmpty == false || !["http", "https"].contains(s)
        case .app: return !v.contains(" ") && v.contains(".")
        case .shortcut: return true
        case .feature: return !v.contains(" ")
        }
    }

    /// 网址与快捷指令直接用 URL 打开；App 走 bundle id（App 层查路径）；Zapthen 功能走注册表里的命令
    public var openURL: URL? {
        switch kind {
        case .url: return URL(string: value.trimmingCharacters(in: .whitespacesAndNewlines))
        case .shortcut:
            var allowed = CharacterSet.alphanumerics; allowed.insert(charactersIn: "-._~")
            return URL(string: "shortcuts://run-shortcut?name=" + (value.trimmingCharacters(in: .whitespacesAndNewlines).addingPercentEncoding(withAllowedCharacters: allowed) ?? ""))
        case .app, .feature: return nil
        }
    }

    public var symbol: String {
        switch kind {
        case .url:
            // 从系统设置结果固定下来的面板：用那一页自己的图标
            value.hasPrefix("x-apple.systempreferences:") ? (SystemSettingsCatalog.items.first { $0.url.absoluteString == value }?.symbol ?? "gearshape") : "link"
        case .app: "macwindow"
        case .shortcut: "square.stack.3d.up"
        case .feature: PinnedFeature.symbol(for: value)
        }
    }

    /// 0.39.0：网站面板里的网站（feature 种类，命令 id = site.<网站 id>）。网站只存本机，所以这类条目不进「存到云盘」和同步
    public var siteID: String? { kind == .feature ? ShortcutID.siteID(of: value) : nil }
    /// 网站和网站面板的入口都只属于这台 Mac（网站名单只存本机、插件加载状态也是每台各自的），不进云盘同步
    public var isLocalOnly: Bool { siteID != nil || (kind == .feature && (value == "web.open" || value == "web.mini")) }

    /// 行 / 格子里的专属图标 id（没有 = 空串，走网站图标 → 首字图标）
    var iconID: String {
        switch kind {
        case .url: return value.hasPrefix("x-apple.systempreferences:") ? "searchrow.settings" : ""
        case .feature: return PinnedFeature.iconID(for: value)
        case .app, .shortcut: return ""
        }
    }
    /// 网址类条目取这个域名的网站图标
    var iconHost: String? { kind == .url ? SiteIconStore.host(of: value) : nil }

    /// 两条指向同一个东西（固定前判断「是不是已经固定了」）
    public func sameTarget(as other: PinnedEntry) -> Bool {
        guard kind == other.kind else { return false }
        func norm(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        return norm(value) == norm(other.value)
    }
}

/// 常用入口（0.26.0 起叫「常驻快捷方式」）的存取：最多 16 个，UserDefaults 里一份 JSON；旧数据（≤ 8 个）原样读。
/// 0.30.0 起逐条容错：读到不认识的种类（以后版本新增的）不让整张表失败，那一条原样留在 JSON 里不丢、只是不显示，改别的条目时一并写回。
public struct PinnedEntryStore {
    public static let key = "pinnedEntries"
    public static let limit = 16
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func load() -> [PinnedEntry] {
        Array(loadAll().prefix(Self.limit))
    }

    /// 卡 19：同步用——不截断到上限（两台 Mac 各自加的入口合在一起可能超过上限，多出来的不显示但也不丢）
    public func loadAll() -> [PinnedEntry] {
        parse().known.filter(\.isValid)
    }

    /// 逐条解码。known = 认得的；unknown = 种类不认识的原始 JSON 对象（原样保留）。整份数据不是数组才当作空
    func parse() -> (known: [PinnedEntry], unknown: [[String: Any]]) {
        guard let data = defaults.data(forKey: Self.key), let array = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return ([], []) }
        var known: [PinnedEntry] = [], unknown: [[String: Any]] = []
        var byID: [String: ShortcutCommand]?        // 卡 60：命令表一次解析只建一遍，不是每条 Zapthen 功能各建一遍
        for item in array {
            guard let obj = item as? [String: Any], let d = try? JSONSerialization.data(withJSONObject: obj) else { continue }
            if var e = try? JSONDecoder().decode(PinnedEntry.self, from: d) {
                if e.kind == .feature {
                    if byID == nil { byID = PinnedFeature.commandsByID() }
                    if let c = byID?[e.value] { e.name = PinnedFeature.name(c) }      // 名字跟着界面语言走
                }
                known.append(e)
            } else if let k = obj["kind"] as? String, PinnedEntry.Kind(rawValue: k) == nil {
                unknown.append(obj)
            }
        }
        return (known, unknown)
    }

    private func write(_ list: [PinnedEntry]) {
        let unknown = parse().unknown
        var objects: [Any] = list.compactMap { e in (try? JSONEncoder().encode(e)).flatMap { try? JSONSerialization.jsonObject(with: $0) } }
        objects += unknown
        // view-guard-ok: EntryStore 的保存方法，用户操作触发，不在视图 body 里
        defaults.set(try? JSONSerialization.data(withJSONObject: objects, options: [.sortedKeys]), forKey: Self.key)
        NotificationCenter.default.post(name: .zapthenPinnedDidChange, object: nil)
    }

    public func saveAll(_ list: [PinnedEntry]) {
        write(list.filter(\.isValid))
    }

    public func save(_ list: [PinnedEntry]) {
        write(Array(list.filter(\.isValid).prefix(Self.limit)))
    }

    // MARK: 卡 53：用户亲手移走的记号（只存本机）

    /// 用户在面板 / 设置里亲手移走过的格子（种类:值）。「只放一次」的种子格据此区分「用户不要了」和「被 bug 弄丢了」
    public static let userRemovedKey = "pinned.userRemoved"

    static func targetKey(_ kind: PinnedEntry.Kind, _ value: String) -> String { kind.rawValue + ":" + value }

    public func wasUserRemoved(kind: PinnedEntry.Kind, value: String) -> Bool {
        (defaults.stringArray(forKey: Self.userRemovedKey) ?? []).contains(Self.targetKey(kind, value))
    }

    public func markUserRemoved(_ e: PinnedEntry) {
        var set = defaults.stringArray(forKey: Self.userRemovedKey) ?? []
        let k = Self.targetKey(e.kind, e.value)
        guard !set.contains(k) else { return }
        set.append(k)
        // view-guard-ok: 用户移走格子时调用，不在视图 body 里
        defaults.set(Array(set.suffix(200)), forKey: Self.userRemovedKey)
    }

    public func clearUserRemoved(_ e: PinnedEntry) {
        var set = defaults.stringArray(forKey: Self.userRemovedKey) ?? []
        let k = Self.targetKey(e.kind, e.value)
        guard set.contains(k) else { return }
        set.removeAll { $0 == k }
        // view-guard-ok: 用户固定格子时调用，不在视图 body 里
        defaults.set(set, forKey: Self.userRemovedKey)
    }

    /// 「只放一次」的种子格：放过（seededKey 已置）但现在不见了、用户又没亲手移走过 → 补回一次（repairedKey 记下，不反复冒出来）。返回这次有没有补
    @discardableResult
    public func restoreLostSeed(_ entry: PinnedEntry, seededKey: String, repairedKey: String) -> Bool {
        guard defaults.bool(forKey: seededKey), !defaults.bool(forKey: repairedKey) else { return false }
        let all = loadAll()
        if all.contains(where: { $0.kind == entry.kind && $0.value == entry.value }) { return false }
        guard !wasUserRemoved(kind: entry.kind, value: entry.value) else { return false }
        // view-guard-ok: 启动时调用的一次性补回，不在视图 body 里
        defaults.set(true, forKey: repairedKey)
        Log.info("pinned", "restore lost seed value=\(entry.value)")
        if add(entry) { return true }
        saveAll(all + [entry])
        return true
    }

    /// 满了或内容无效返回 false。满 = 已存的条数（含这台暂时看不到的 Zapthen 功能）到了上限
    @discardableResult
    public func add(_ entry: PinnedEntry) -> Bool {
        var list = load()
        guard list.count < Self.limit, entry.isValid else { return false }
        list.append(entry)
        save(list)
        return true
    }
}

extension Notification.Name {
    /// 0.30.0：常驻快捷方式的存储变了（面板里固定 / 取消、设置里增删排序、同步合并）：设置列表与面板网格据此重读
    public static let zapthenPinnedDidChange = Notification.Name("dev.local.zapthen.pinnedDidChange")
}

// MARK: - 当前页面 / 文档

/// 入口面板「当前页面」区要用的页面或文件
public struct EntryPage: Equatable, Sendable {
    public enum Target: Equatable, Sendable {
        case web(url: String, title: String?)
        case file(path: String)
    }
    public enum Source: Equatable, Sendable { case current, recent }
    public let target: Target
    public let source: Source
    /// 页面来自哪个 App（「用别的浏览器打开」要排除它）
    public let app: String?

    public init(target: Target, source: Source, app: String?) { self.target = target; self.source = source; self.app = app }
}

public enum EntryPageResolver {
    /// 前台窗口的文档地址 / 标题 + 刚才看的那页 → 面板里的页面。
    /// - 文档是 `file://` → 文件；文档是网址 → 当前页；
    /// - 文档读不到：前台是浏览器 → 没有（不拿别的标签页的凑数）；前台不是浏览器 → 用刚才看的那页（过期则没有）。
    public static func resolve(frontApp: String?, document: String?, windowTitle: String?, recent: RecentPage?, now: Date) -> EntryPage? {
        let doc = document?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let doc, doc.lowercased().hasPrefix("file://"), let url = URL(string: doc), url.isFileURL, !url.path.isEmpty {
            return EntryPage(target: .file(path: url.path), source: .current, app: frontApp)
        }
        if let clean = Provenance.cleanURL(doc, keepTextFragment: true) {
            return EntryPage(target: .web(url: clean, title: Provenance.cleanTitle(windowTitle, urls: [doc, clean])), source: .current, app: frontApp)
        }
        guard !BrowserCatalog.isBrowser(frontApp) else { return nil }
        guard let p = recent, now >= p.capturedAt, now.timeIntervalSince(p.capturedAt) <= RecentPageTracker.lifetime else { return nil }
        return EntryPage(target: .web(url: p.url, title: p.title), source: .recent, app: p.app)
    }
}

// MARK: - 面板数据

public struct EntryRow: Identifiable, Equatable {
    public enum Zone: String, Sendable { case selection, clip, page, recentPage = "recent_page", file, note, pinned, image, toolFavorite = "tool_favorite", toolRecent = "tool_recent", banner, health }
    public enum Command: Equatable {
        case selectionAction(ActionID)       // 卡 13：键盘唤起时前台 App 里选中的文字
        case selectionMore
        case clipAction(ActionID)
        case clipMore
        case pageFlomo, pageNotes, pageMarkdownLink
        case pageOpenIn(bundleID: String)
        case fileCopyPath, fileReveal, fileFlomo, fileNotes
        case pinned(PinnedEntry)
        /// 卡 14：最近笔记，回车打开笔记小窗
        case openNote(id: String)
        /// 卡 15：刚复制的是一张图：把它贴到前台 App（图已经在剪贴板里）
        case pasteClipImage
        /// 卡 17：访达里选中的图片：压缩 / 转格式 / 改尺寸
        case imageTool(ImageOperation)
        /// 卡 17：改尺寸，长边由用户输入
        case imageResizeCustom
        /// 0.22.0：访达里选中的图片：识别图上的文字（「文字识别」小工具加载后才有）
        case imageText
        /// 0.24.0：访达里选中文件：PDF 合并 / 拆分 / 压缩、图片转 PDF、抠图、批量重命名
        case fileTool(FileOperation)
        /// 0.26.0：访达里选中了文件，但这类文件能用的小工具一个都没加载：回车去设置「小工具」页对应那一行
        case fileToolsHint(ToolPlugin)
        /// 0.23.0 A3：「★ 常用」里的一条：带着存好的参数打开「小工具」窗口
        case toolFavorite(ToolShortcut)
        /// 0.23.0 A3：「最近算过」里的一条：回车复制纯数字，→ 带参打开窗口
        case toolRecent(ToolShortcut)
        /// 0.29.0：首页多出来的一行（这次更新 / 场景提示 / 新装第一周的试试）。不在 `rows` 里，由 `onBanner` 处理
        case banner(HomeBanner)
        /// 0.31.0：首页「今天 3 / 8 杯 · 下一次 14:20」那一行：记一杯 / 暂停提醒 1 小时 / 恢复提醒
        case healthCup, healthPause, healthResume
        /// 0.37.0：「今天」一行里的其他动作（入会、打开倒数日 / 下一场会的设置）：执行命令表里的一条命令
        case runCommand(String)
        /// 0.32.0：剪贴板的「发送…」：展开成发到聊天 App / 系统共享 / 二维码（在 EntryModel 里处理，不转给 App）
        case clipSend(ClipPayload)
        /// 0.32.0：发送的某一条路（发到某个聊天 App / 系统共享 / 二维码）
        case clipSendTo(SendRoute, ClipPayload)
        /// 0.32.0：把剪贴板里的内容再复制一次（非输入框场景文字的次选）
        case clipCopy(ClipPayload)
        /// 0.32.0：拖出（非输入框场景图片的次选）。这一行本身可以按住拖走；回车 = 在访达中显示
        case clipDrag(ClipPayload)
        /// 0.32.0：展开后的「最近 9 条」之一。输入框里回车 = 贴进去；别处回车 = 展开它的「发送…」
        case clipRecent(id: Int64, isImage: Bool)
        /// 0.32.0：展开后最末一行「打开粘贴列表」
        case clipOpenList
        /// 0.33.0：访达里选中的文件：「放进文件架…」，回车展开二级「临时 / 常用」（在 EntryModel 里处理，不转给 App）
        case shelfPut
        /// 0.33.0：放进文件架的某一格（临时：移进来，按住 ⌥ 复制；常用：复制一份）
        case shelfPutTo(ShelfArea)
    }
    public let id: Int
    public let zone: Zone
    public let command: Command
    public let title: String
    public let detail: String
    public let symbol: String
    public let digit: Int?
    /// 0.32.0：聊天 App 的行用它的真图标（App 层按 bundle id 取）
    public var appBundleID: String? = nil
}

public struct EntrySection: Identifiable, Equatable {
    public let id: Int
    public let label: String
    /// 区标题下的一行说明：刚复制的预览 / 页面标题 / 文件名；剪贴板被隐藏时是「内容已隐藏」
    public let preview: String?
    public let rows: [EntryRow]
    /// 卡 15：刚复制的是图片时，区标题下显示它的缩略图（绝对路径）
    public var thumbPath: String? = nil
}

public struct EntryInputs {
    /// 剪贴板：text = 纯文本（nil = 没有文本）；hidden = 带隐藏标记或命中敏感规则；changedAt = 最近一次变化（nil = 未知）
    public struct Clipboard: Sendable {
        public var text: String?
        public var hidden: Bool
        public var changedAt: Date?
        /// 卡 15：剪贴板里是一张已经记下的图（缩略图绝对路径 + 「宽×高」）
        public struct Image: Sendable, Equatable {
            public var thumbPath: String?
            public var size: String
            /// 0.32.0：原图的绝对路径（拖出用）；历史里没有这张图时为 nil
            public var filePath: String?
            public init(thumbPath: String?, size: String, filePath: String? = nil) { self.thumbPath = thumbPath; self.size = size; self.filePath = filePath }
        }
        public var image: Image?
        public init(text: String?, hidden: Bool = false, changedAt: Date?, image: Image? = nil) {
            self.text = text; self.hidden = hidden; self.changedAt = changedAt; self.image = image
        }
    }
    public var clipboard: Clipboard?
    /// 按内容类型排好序的动作（排序器的结果，和选中文字同一套）
    public var clipActions: [ActionID]
    /// 卡 13：用快捷键叫出面板时，前台 App 里选中的文字（长按叫出时为 nil）及其排好序的动作
    public var selection: String?
    public var selectionActions: [ActionID]
    public var page: EntryPage?
    public var installedBrowsers: [BrowserCatalog.Browser]
    public var pinned: [PinnedEntry]
    public var catalog: ActionCatalog
    /// 卡 14：最近记的笔记（新的在前，取前 3 条显示）
    public var recentNotes: [ItemRecord]
    /// 卡 17：访达里选中的图片（绝对路径）；读不到或没选图片时为空
    public var imagePaths: [String]
    /// 0.22.0：加载了「文字识别」小工具（访达选中的图片多一行「识别文字」）
    public var ocrEnabled = false
    /// 0.22.0：加载了「访达图片处理」（压缩 / 转格式 / 改尺寸那几行）；默认 true，单测与旧调用不用管
    public var imageToolsEnabled = true
    /// 0.23.0 A3：已存的常用 / 最近算过（App 层按当前规则重算好答案再传进来；没加载的小工具不会在里面）
    /// 0.24.0：访达里选中的全部文件（含 imagePaths 那几张图）和加载了哪些文件类小工具
    public var filePaths: [String] = []
    public var fileTools: Set<ToolPlugin> = []
    public var toolFavorites: [ToolShortcut] = []
    public var toolRecents: [ToolShortcut] = []
    public var canWriteWebP: Bool
    /// 0.25.0：设置 →「随手面板」→「首页显示」
    public var home = HomeOptions()
    /// 0.29.0：首页多出来的一行；同一次最多一行，占 6 行预算
    public var banner: HomeBanner?
    /// 0.31.0：健康提醒的一行（加载并开了任一条才有）；占 6 行预算里的一行，排在「常用」最前
    public var healthLine: HealthHomeLine?
    /// 0.32.0：剪贴板「发送…」的材料；nil = 沿用旧行为（没有发送）
    public var clipSend: ClipSendConfig?

    public init(clipboard: Clipboard? = nil, clipActions: [ActionID] = [], selection: String? = nil, selectionActions: [ActionID] = [],
                page: EntryPage? = nil,
                installedBrowsers: [BrowserCatalog.Browser] = [], pinned: [PinnedEntry] = [], catalog: ActionCatalog = .builtin,
                recentNotes: [ItemRecord] = [], imagePaths: [String] = [], canWriteWebP: Bool = ImageTools.canWriteWebP) {
        self.imagePaths = imagePaths; self.canWriteWebP = canWriteWebP
        self.recentNotes = recentNotes
        self.clipboard = clipboard; self.clipActions = clipActions; self.selection = selection; self.selectionActions = selectionActions; self.page = page
        self.installedBrowsers = installedBrowsers; self.pinned = pinned; self.catalog = catalog
    }
}

@MainActor
public final class EntryModel: ObservableObject {
    /// 剪贴板多新算「刚复制」
    public static let freshness: TimeInterval = HomeLayout.clipFreshness
    /// 刚复制那一区最多直接列几个动作，其余收在「更多」里
    public static let clipActionLimit = 4
    /// 「用别的浏览器打开」最多列几个
    public static let browserLimit = 3
    /// 「最近笔记」一区最多几条
    public static let recentNoteLimit = 3

    public let sections: [EntrySection]
    /// 全部可选的行，按显示顺序
    public let rows: [EntryRow]
    @Published public var highlighted = 0
    /// 三区都空时的提示
    public let emptyHint: String?
    public var onChoose: ((EntryRow, Int) -> Void)?
    /// 0.29.0：选了首页那一行提示（回车 / 点击）
    public var onBanner: ((HomeBanner) -> Void)?
    /// 0.25.0：首页的行（一个对象一行，≤ 6 行）；`rows` / `sections` 仍是全部动作，搜索和执行用
    public let lines: [HomeLine]
    /// 正在展开的那一行（→ / Tab）
    @Published public private(set) var expanded: Int?
    @Published public var cursor: HomeCursor = .line(0)
    /// 0.32.0：剪贴板的材料（聊天 App 候选、是否在输入框里…）；没有就沿用旧行为
    public let clipSend: ClipSendConfig?
    /// 0.32.0：某一行正在展示「发送…」的选项（发到聊天 App / 系统共享 / 二维码）
    public struct SendState: Equatable {
        public let lineID: Int
        public let payload: ClipPayload
        public let options: [SendOption]
        /// 进入发送前，光标在这一行展开动作里的第几个（← 退回时回到那里）
        let returnIndex: Int
    }
    @Published public private(set) var sending: SendState?
    /// 0.33.0：某一行正在展示「放进文件架」的二级选项（临时 / 常用）；记下进入前光标在第几个动作
    public struct ShelfPickState: Equatable {
        public let lineID: Int
        let returnIndex: Int
    }
    @Published public private(set) var shelfPick: ShelfPickState?
    /// 0.33.0：这次选「临时」时按住了 ⌥（键盘回车；鼠标点击由 App 层读修饰键）
    public var shelfCopyHeld = false
    /// 拖出：按内容引用取要拖的东西（App 层实现）
    public var resolveDrag: ((ClipPayload) -> [ClipDragItem])?
    public var onDragBegan: ((ClipPayload) -> Void)?
    public var onDragEnded: ((Bool) -> Void)?

    public init(_ inputs: EntryInputs, now: Date = Date()) {
        self.clipSend = inputs.clipSend
        var sections: [EntrySection] = []
        var all: [EntryRow] = []
        func makeRow(_ zone: EntryRow.Zone, _ cmd: EntryRow.Command, _ title: String, _ detail: String, _ symbol: String) -> EntryRow {
            let n = all.count + 1
            let r = EntryRow(id: all.count, zone: zone, command: cmd, title: title, detail: detail, symbol: symbol, digit: n <= 9 ? n : nil)
            all.append(r)
            return r
        }
        func add(label: String, preview: String?, thumb: String? = nil, _ build: () -> [EntryRow]) {
            let rs = build()
            sections.append(EntrySection(id: sections.count, label: label, preview: preview, rows: rs, thumbPath: thumb))
        }

        // ⓪ 选中的文字（只有用快捷键叫出面板、且前台 App 里正选着字时才有）
        if let text = inputs.selection, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            add(label: L("选中的文字"), preview: ClipListModel.oneLine(text, 44)) {
                var rs = inputs.selectionActions.prefix(Self.clipActionLimit).map {
                    makeRow(.selection, .selectionAction($0), inputs.catalog.title($0), "", inputs.catalog.symbol($0))
                }
                if inputs.selectionActions.count > Self.clipActionLimit { rs.append(makeRow(.selection, .selectionMore, L("更多动作"), "", "ellipsis")) }
                return rs
            }
        }

        // ⓪½ 访达里选中的图片 / 文件
        let selectedFiles = inputs.filePaths.isEmpty ? inputs.imagePaths : inputs.filePaths
        if !selectedFiles.isEmpty {
            let n = selectedFiles.count
            let imageCount = selectedFiles.filter { ImageTools.isImage(URL(fileURLWithPath: $0)) }.count
            let allImages = imageCount == n
            let preview = n == 1 ? (selectedFiles[0] as NSString).lastPathComponent : (allImages ? L("%lld 张图片", n) : L("%lld 个文件", n))
            struct Spec { let zone: EntryRow.Zone; let cmd: EntryRow.Command; let title: String; let detail: String; let symbol: String }
            var specs: [Spec] = []
            if !inputs.imagePaths.isEmpty {
                if inputs.imageToolsEnabled {
                    specs.append(Spec(zone: .image, cmd: .imageTool(.compress), title: L("压缩"), detail: L("质量 80%"), symbol: "arrow.down.right.and.arrow.up.left"))
                    let formats = ImageFormat.allCases.filter { $0 != .webp || inputs.canWriteWebP }
                    for f in formats where !inputs.imagePaths.allSatisfy({ ImageFormat.of(URL(fileURLWithPath: $0)) == f }) {
                        specs.append(Spec(zone: .image, cmd: .imageTool(.convert(f)), title: L("转成 %@", f.label), detail: "", symbol: "photo"))
                    }
                    for edge in [2048, 1080] { specs.append(Spec(zone: .image, cmd: .imageTool(.resize(longEdge: edge)), title: L("改尺寸：长边 %@", String(edge)), detail: "", symbol: "arrow.up.left.and.arrow.down.right")) }
                    specs.append(Spec(zone: .image, cmd: .imageResizeCustom, title: L("改尺寸：自定义…"), detail: "", symbol: "slider.horizontal.3"))
                }
                if inputs.ocrEnabled { specs.append(Spec(zone: .image, cmd: .imageText, title: L("识别文字"), detail: "", symbol: "text.viewfinder")) }
            }
            for r in FileOps.rows(paths: selectedFiles, enabled: inputs.fileTools) {
                specs.append(Spec(zone: .image, cmd: .fileTool(r.op), title: r.title, detail: r.detail, symbol: r.symbol))
            }
            // 0.33.0：选中的文件一律多一行「放进文件架…」（二级选临时 / 常用），排在这类文件的小工具之后
            let shelfSpec = Spec(zone: .image, cmd: .shelfPut, title: L("放进文件架…"), detail: "", symbol: "tray.and.arrow.down")
            if !specs.isEmpty {
                add(label: allImages ? L("选中的图片") : L("选中的文件"), preview: preview) { (specs + [shelfSpec]).map { makeRow($0.zone, $0.cmd, $0.title, $0.detail, $0.symbol) } }
            } else if let plugin = FileOps.suggestedPlugins(paths: selectedFiles).first {
                // 一个能用的小工具都没加载：告诉用户这类文件有什么可以用、去哪儿加载
                add(label: allImages ? L("选中的图片") : L("选中的文件"), preview: preview) {
                    [makeRow(.image, .fileToolsHint(plugin), L("这类文件可以用的小工具"), L("去加载"), "puzzlepiece.extension"),
                     makeRow(shelfSpec.zone, shelfSpec.cmd, shelfSpec.title, shelfSpec.detail, shelfSpec.symbol)]
                }
            } else {
                add(label: allImages ? L("选中的图片") : L("选中的文件"), preview: preview) { [makeRow(shelfSpec.zone, shelfSpec.cmd, shelfSpec.title, shelfSpec.detail, shelfSpec.symbol)] }
            }
        }

        // ① 刚复制的东西
        if let clip = inputs.clipboard, let at = clip.changedAt, now >= at, now.timeIntervalSince(at) <= Self.freshness {
            if clip.hidden {
                add(label: L("刚复制的"), preview: L("内容已隐藏")) { [] }
            } else if let text = clip.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                add(label: L("刚复制的"), preview: ClipListModel.oneLine(text, 44)) {
                    var rs: [EntryRow] = []
                    let sendFirst = inputs.clipSend?.defaultsToSend == true
                    let rankedList = sendFirst ? inputs.clipActions.filter { $0 != .copy } : inputs.clipActions
                    if let cs = inputs.clipSend {
                        let payload = ClipPayload.current(ClipPayloadKind.of(text: text))
                        if cs.defaultsToSend {
                            // 0.32.0：非输入框里没地方可贴——默认动作是「发送…」，次选「复制」，其余照旧
                            rs.append(makeRow(.clip, .clipSend(payload), L("发送…"), "", "paperplane"))
                            rs.append(makeRow(.clip, .clipCopy(payload), L("复制"), "", "doc.on.doc"))
                        }
                    }
                    rs += rankedList.prefix(Self.clipActionLimit).map { makeRow(.clip, .clipAction($0), inputs.catalog.title($0), "", inputs.catalog.symbol($0)) }
                    if let cs = inputs.clipSend, !cs.defaultsToSend {
                        rs.append(makeRow(.clip, .clipSend(.current(ClipPayloadKind.of(text: text))), L("发送…"), "", "paperplane"))
                    }
                    if rankedList.count > Self.clipActionLimit { rs.append(makeRow(.clip, .clipMore, L("更多动作"), "", "ellipsis")) }
                    return rs
                }
            } else if let img = clip.image {
                add(label: L("刚复制的"), preview: L("图片 %@", img.size), thumb: img.thumbPath) {
                    guard let cs = inputs.clipSend else { return [makeRow(.clip, .pasteClipImage, L("粘贴这张图"), "", "photo")] }
                    let payload = ClipPayload.current(.image)
                    var rs: [EntryRow] = []
                    // 0.32.0：输入框里仍是「粘贴这张图」；别处默认「发送…」，次选「拖出」（原图文件还在时才有）
                    if !cs.defaultsToSend { rs.append(makeRow(.clip, .pasteClipImage, L("粘贴这张图"), "", "photo")) }
                    rs.append(makeRow(.clip, .clipSend(payload), L("发送…"), "", "paperplane"))
                    if img.filePath != nil { rs.append(makeRow(.clip, .clipDrag(payload), L("拖出"), L("按住拖到对话里"), "hand.draw")) }
                    return rs
                }
            }
        }

        // ② 当前页面或文档 / 刚才看的那页
        if let page = inputs.page {
            switch page.target {
            case .web(let url, let title):
                let recent = page.source == .recent
                let zone: EntryRow.Zone = recent ? .recentPage : .page
                let host = URL(string: url)?.host
                add(label: recent ? L("刚才看的那页") : L("当前页面"), preview: title ?? host ?? url) {
                    var rs = [
                        makeRow(zone, .pageFlomo, L("记到 flomo"), L("标题 + 链接"), "square.and.pencil"),
                        makeRow(zone, .pageNotes, L("记到备忘录"), L("标题 + 链接"), "note.text"),
                        makeRow(zone, .pageMarkdownLink, L("复制成 Markdown 链接"), "", "link"),
                    ]
                    for b in inputs.installedBrowsers.filter({ $0.bundleID != page.app }).prefix(Self.browserLimit) {
                        rs.append(makeRow(zone, .pageOpenIn(bundleID: b.bundleID), L("用 %@ 打开", b.name), "", "arrow.up.forward.app"))
                    }
                    return rs
                }
            case .file(let path):
                add(label: L("当前文档"), preview: (path as NSString).lastPathComponent) {
                    [
                        makeRow(.file, .fileCopyPath, L("复制路径"), "", "doc.on.doc"),
                        makeRow(.file, .fileReveal, L("在访达中显示"), "", "folder"),
                        makeRow(.file, .fileFlomo, L("记到 flomo"), L("文件名 + 路径"), "square.and.pencil"),
                        makeRow(.file, .fileNotes, L("记到备忘录"), L("文件名 + 路径"), "note.text"),
                    ]
                }
            }
        }

        // ②½ 最近笔记（最多 3 条，没有就不显示）
        let notes = inputs.recentNotes.filter { $0.kind == .note }.prefix(Self.recentNoteLimit)
        if !notes.isEmpty {
            add(label: L("最近笔记"), preview: nil) {
                notes.map { makeRow(.note, .openNote(id: $0.id), ClipListModel.oneLine($0.text.isEmpty ? ($0.title ?? "") : $0.text, 40), PanelSearch.noteDetail($0, now: now, withKind: false), "note.text") }
            }
        }

        // ②¾ 0.23.0 A3：★ 常用（一键带参打开）和最近算过（回车复制）
        if !inputs.toolFavorites.isEmpty {
            add(label: L("我的常用"), preview: nil) {
                inputs.toolFavorites.map { makeRow(.toolFavorite, .toolFavorite($0), ClipListModel.oneLine($0.title, 30), $0.answer, $0.tool.symbol) }
            }
        }
        if !inputs.toolRecents.isEmpty {
            add(label: L("最近算过"), preview: nil) {
                inputs.toolRecents.map { makeRow(.toolRecent, .toolRecent($0), ClipListModel.oneLine($0.title, 30), $0.answer, $0.tool.symbol) }
            }
        }

        // ③ 常用入口
        let pinned = inputs.pinned.filter(\.isValid).prefix(PinnedEntryStore.limit)
        if !pinned.isEmpty {
            add(label: L("常用入口"), preview: nil) {
                pinned.map { makeRow(.pinned, .pinned($0), $0.name, "", $0.symbol) }
            }
        }

        self.sections = sections
        self.rows = all
        self.lines = HomeLayout.build(sections: sections, inputs: inputs, options: inputs.home, now: now)
        self.emptyHint = lines.isEmpty ? L("复制点什么、在网页或文档上，或者在设置里加几个常驻快捷方式") : nil
    }

    public func choose(index: Int) {
        guard rows.indices.contains(index) else { return }
        onChoose?(rows[index], index)
    }

    public func chooseDigit(_ n: Int) {
        guard let i = rows.firstIndex(where: { $0.digit == n }) else { return }
        choose(index: i)
    }

    public func moveHighlight(_ delta: Int) {
        guard !rows.isEmpty else { return }
        highlighted = (highlighted + delta + rows.count) % rows.count
    }

    public func chooseHighlighted() { choose(index: highlighted) }

    // MARK: 0.25.0 首页：一行一个对象，→ / Tab 展开全部动作

    /// 当前能走到的位置：每一行，加上展开那一行下面的动作
    public var visibleCursors: [HomeCursor] {
        var out: [HomeCursor] = []
        for l in lines {
            out.append(.line(l.id))
            if expanded == l.id { out += actions(of: l).indices.map { .action(line: l.id, index: $0) } }
        }
        return out
    }

    public func homeMove(_ delta: Int) {
        let all = visibleCursors
        guard !all.isEmpty else { return }
        let i = all.firstIndex(of: cursor) ?? 0
        cursor = all[(i + delta + all.count) % all.count]
    }

    /// 这一行此刻展开显示的动作：平时是它自己的动作；正在「发送…」时换成发送的选项
    public func actions(of line: HomeLine) -> [EntryRow] {
        if let p = shelfPick, p.lineID == line.id {
            return [
                EntryRow(id: -400, zone: .image, command: .shelfPutTo(.temp), title: L("临时"), detail: L("移进来，按住 ⌥ 复制"), symbol: ShelfArea.temp.symbol, digit: nil),
                EntryRow(id: -401, zone: .image, command: .shelfPutTo(.favorite), title: L("常用"), detail: L("复制一份，原文件不动"), symbol: ShelfArea.favorite.symbol, digit: nil),
            ]
        }
        guard let st = sending, st.lineID == line.id else { return line.actions }
        return st.options.map {
            EntryRow(id: -300, zone: .clip, command: .clipSendTo($0.route, st.payload), title: $0.title, detail: "", symbol: $0.symbol, digit: nil, appBundleID: $0.appBundleID)
        }
    }

    /// 展开光标所在的那一行；光标移到它的第一个动作上。没有更多动作的行不动
    public func homeExpand() {
        let id = cursor.lineID
        guard lines.indices.contains(id), lines[id].expandable, expanded != id else { return }
        expanded = id
        cursor = .action(line: id, index: 0)
    }

    /// 收起；光标回到那一行。正在「发送…」时先退回到动作列表。返回有没有真的收起 / 退回
    @discardableResult
    public func homeCollapse() -> Bool {
        if let p = shelfPick {
            shelfPick = nil
            cursor = .action(line: p.lineID, index: p.returnIndex)
            return true
        }
        if let st = sending {
            sending = nil
            cursor = .action(line: st.lineID, index: st.returnIndex)
            return true
        }
        guard let id = expanded else { return false }
        expanded = nil
        cursor = .line(id)
        return true
    }

    public func homeToggleExpand() { if sending != nil || shelfPick != nil || expanded == cursor.lineID { homeCollapse() } else { homeExpand() } }

    /// 0.32.0：展开某一行的「发送…」：光标落在第一个选项上
    func enterSend(line id: Int, payload: ClipPayload) {
        guard lines.indices.contains(id), let cs = clipSend else { return }
        let options = SendOptions.build(payload: payload, chats: cs.chats, qrEnabled: cs.qrEnabled, extras: cs.extras)
        var back = 0
        if case .action(_, let k) = cursor { back = k }
        sending = SendState(lineID: id, payload: payload, options: options, returnIndex: back)
        expanded = id
        cursor = .action(line: id, index: 0)
    }

    /// 0.33.0：展开「放进文件架」的二级选项：光标落在「临时」上
    func enterShelfPick(line id: Int) {
        guard lines.indices.contains(id) else { return }
        var back = 0
        if case .action(_, let k) = cursor { back = k }
        shelfPick = ShelfPickState(lineID: id, returnIndex: back)
        expanded = id
        cursor = .action(line: id, index: 0)
    }

    /// 光标此刻停在「放进文件架」二级选项的「临时」上（⌥ 回车 = 复制进来）
    public var cursorOnShelfTemp: Bool {
        guard shelfPick != nil, case .action(let i, let k) = cursor, lines.indices.contains(i) else { return false }
        let acts = actions(of: lines[i])
        return acts.indices.contains(k) && acts[k].command == .shelfPutTo(.temp)
    }

    /// 把光标挪到剪贴板那一行；没有这一行返回 false
    @discardableResult
    public func focusClipLine() -> Bool {
        guard let l = lines.first(where: { $0.actions.first?.zone == .clip }) else { return false }
        cursor = .line(l.id)
        return true
    }

    /// 在面板命令「发送剪贴板里的内容…」里用：跳到剪贴板那一行并展开它的发送选项。没有剪贴板那一行返回 false
    @discardableResult
    public func openClipSend() -> Bool {
        for l in lines {
            for a in l.actions { if case .clipSend(let p) = a.command { enterSend(line: l.id, payload: p); return true } }
        }
        return false
    }

    /// 行 / 动作上回车或点击：发送相关的在这里处理，其余交给 App
    private func dispatch(_ row: EntryRow, line: Int) {
        switch row.command {
        case .clipSend(let p): enterSend(line: line, payload: p)
        case .shelfPut: enterShelfPick(line: line)
        case .clipRecent(let id, let isImage):
            if clipSend?.inField == false { enterSend(line: line, payload: .history(ids: [id], kind: isImage ? .image : .text)) } else { onChoose?(row, line) }
        default: onChoose?(row, line)
        }
    }

    public func homeChoose(_ c: HomeCursor) {
        switch c {
        case .line(let i):
            guard lines.indices.contains(i) else { return }
            if case .banner(let b) = lines[i].primary.command { onBanner?(b); return }
            dispatch(lines[i].primary, line: i)
        case .action(let i, let k):
            guard lines.indices.contains(i) else { return }
            let acts = actions(of: lines[i])
            guard acts.indices.contains(k) else { return }
            dispatch(acts[k], line: i)
        }
    }

    public func homeChooseHighlighted() { homeChoose(cursor) }

    /// 首页是否多了一行提示
    public var banner: HomeBanner? {
        for l in lines { if case .banner(let b) = l.primary.command { return b } }
        return nil
    }

    public func homeChooseDigit(_ n: Int) {
        guard let l = lines.first(where: { $0.digit == n }) else { return }
        homeChoose(.line(l.id))
    }

    // MARK: 遥测摘要（不含文字、网址、路径）

    public var hasSelection: Bool { rows.contains { $0.zone == .selection } }
    public var hasClip: Bool { sections.contains { $0.rows.contains { $0.zone == .clip } } }
    public var pageKind: TelemetryEvent.EntryPageKind {
        if rows.contains(where: { $0.zone == .recentPage }) { return .recentPage }
        if rows.contains(where: { $0.zone == .page }) { return .web }
        if rows.contains(where: { $0.zone == .file }) { return .file }
        return .none
    }
    public var pinnedCount: Int { rows.filter { $0.zone == .pinned }.count }
}

// MARK: - 视图

public struct EntryPanelView: View {
    @ObservedObject var model: EntryModel
    @ObservedObject private var lang = LanguageStore.shared
    public init(model: EntryModel) { self.model = model }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let hint = model.emptyHint {
                HStack(spacing: ZSpace.s3) {
                    Image(systemName: "sparkles").foregroundStyle(ZapthenStyle.text2)
                    Text(hint).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(ZSpace.s4)
            } else {
                EntrySectionsView(model: model)
            }
            Divider().opacity(0.6)
            HStack {
                Text(model.rows.isEmpty ? L("Esc 关闭") : L("1–9 直选 · ↩ 选中高亮项 · Esc 关闭"))
                Spacer()
            }
            .font(.system(size: ZSize.label))
            .foregroundStyle(ZapthenStyle.text2)
            .padding(.horizontal, ZSpace.s4)
            .padding(.vertical, ZSpace.s2)
        }
    }
}

/// ③④ 各区：区标题 + 行。入口面板和随手面板共用
struct EntrySectionsView: View {
    @ObservedObject var model: EntryModel

    var body: some View {
        VStack(spacing: 2) {
            ForEach(model.sections) { section in
                sectionHeader(section)
                ForEach(section.rows) { row in
                    EntryRowView(row: row, highlighted: row.id == model.highlighted)
                        .contentShape(Rectangle())
                        .onTapGesture { model.choose(index: row.id) }
                }
            }
        }
        .padding(ZSpace.s2)
    }

    private func sectionHeader(_ s: EntrySection) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(s.label).font(.system(size: ZSize.label, weight: .medium)).foregroundStyle(ZapthenStyle.text3)
            HStack(spacing: ZSpace.s2) {
                if let t = s.thumbPath, let img = NSImage(contentsOfFile: t) {
                    Image(nsImage: img).resizable().scaledToFill().frame(width: 36, height: 36)
                        .clipShape(RoundedRectangle(cornerRadius: ZRadius.key, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: ZRadius.key, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
                }
                if let p = s.preview {
                    Text(p).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2).lineLimit(1).truncationMode(.tail)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, ZSpace.s2).padding(.top, s.id == 0 ? ZSpace.s1 : ZSpace.s2).padding(.bottom, ZSpace.s1)
    }
}

struct EntryRowView: View {
    let row: EntryRow
    let highlighted: Bool

    var body: some View {
        HStack(spacing: ZSpace.s3) {
            badge
            Text(row.title)
                .font(.system(size: ZSize.body))
                .lineLimit(1).truncationMode(.tail)
                .layoutPriority(2)
            Spacer(minLength: 8)
            if !row.detail.isEmpty {
                Text(row.detail).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3).lineLimit(1).fixedSize().layoutPriority(3)
            }
            if highlighted { Keycap(text: "↩") }
            else if let n = row.digit { Text("\(n)").font(.system(size: ZSize.meta).monospacedDigit()).foregroundStyle(ZapthenStyle.text3).frame(minWidth: 18, alignment: .trailing) }
        }
        .padding(.horizontal, ZSpace.s3)
        .frame(height: ZRow.panel)
        .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(highlighted ? ZapthenStyle.selFill : Color.clear))
    }

    @ViewBuilder private var badge: some View {
        Image(systemName: row.symbol).font(.system(size: ZSize.meta))
            .foregroundStyle(highlighted ? ZapthenStyle.text1 : ZapthenStyle.text2).frame(width: 20, height: 18)
    }
}
