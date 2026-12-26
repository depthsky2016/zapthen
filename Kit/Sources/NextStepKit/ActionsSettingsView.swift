import SwiftUI
import AppKit
import Combine

/// 「动作」页的状态：改一下就写盘（actions.json），弹出层下一次选中时读到。
@MainActor
public final class ActionsSettingsModel: ObservableObject {
    @Published public var config: ActionConfig
    @Published public private(set) var excerptFormat: ExcerptFormat
    /// 卡 09：首页的常驻快捷方式（最多 16 个）
    @Published public private(set) var pinned: [PinnedEntry]
    /// 卡 18：没装 / 没配好的动作（动作页标「未就绪」）
    @Published public private(set) var unready: [ActionID: UnreadyReason] = [:]
    /// 读缓存的探针（构造时给的，或绑定到 PermissionsModel 之后用它的快照）；里面不许有系统查询
    public private(set) var availability: ActionAvailability
    public let defaults: UserDefaults
    private let store: ActionConfigStore
    private let bar: BarSettings
    private let pinnedStore: PinnedEntryStore

    public init(store: ActionConfigStore = ActionConfigStore(), defaults: UserDefaults = .standard, availability: ActionAvailability = .allReady) {
        self.availability = availability
        self.defaults = defaults
        self.store = store
        self.config = store.load()
        self.bar = BarSettings(defaults: defaults)
        self.excerptFormat = bar.excerptFormat
        self.pinnedStore = PinnedEntryStore(defaults: defaults)
        self.pinned = pinnedStore.load()
        refreshAvailability()
        // 卡 19：别的 Mac 的动作顺序 / 常用入口合并进来之后重读
        syncObserver = NotificationCenter.default.addObserver(forName: .zapthenSyncDidApply, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadFromDisk() }
        }
        // 0.30.0：在面板里固定 / 取消固定之后，这里的列表马上跟上
        pinObserver = NotificationCenter.default.addObserver(forName: .zapthenPinnedDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let fresh = self.pinnedStore.load()
                if fresh != self.pinned { self.pinned = fresh }
            }
        }
    }

    private var syncObserver: NSObjectProtocol?
    private var pinObserver: NSObjectProtocol?
    deinit {
        if let o = syncObserver { NotificationCenter.default.removeObserver(o) }
        if let o = pinObserver { NotificationCenter.default.removeObserver(o) }
    }

    private func reloadFromDisk() {
        let fresh = store.load()
        if fresh != config { config = fresh }
        pinned = pinnedStore.load()
        excerptFormat = bar.excerptFormat
        refreshAvailability()
    }

    /// 重算「未就绪」。只读缓存，不碰系统；结果没变不发布（@Published 一赋值就通知，会让整个设置窗口白白重算）。
    public func refreshAvailability() {
        var out: [ActionID: UnreadyReason] = [:]
        for id in ActionID.builtins { if let r = availability.reason(for: id) { out[id] = r } }
        if out != unready { unready = out }
    }

    /// 跟着设置窗口的状态对象走：它刷新出新的快照，这里就重算「未就绪」。
    public func bind(_ permissions: PermissionsModel) {
        availability = ActionAvailability(permissions.system)
        refreshAvailability()
        bound = permissions.$system.dropFirst().removeDuplicates().sink { [weak self] snap in
            MainActor.assumeIsolated {
                self?.availability = ActionAvailability(snap)
                self?.refreshAvailability()
            }
        }
    }
    private var bound: AnyCancellable?

    public var searchEngine: SearchEngine { SearchEngine.current(defaults) }
    public func setSearchEngine(_ e: SearchEngine) {
        SearchEngine.set(e, defaults)
        Telemetry.shared.track(.settingChange(field: .searchEngine, value: e.rawValue))
        objectWillChange.send()
    }

    public var canAddPinned: Bool { pinned.count < PinnedEntryStore.limit }

    // 卡 53：每次改动都从磁盘读最新的整份（含第 17 格以后、含别处刚固定的），按 id 改，saveAll 不截断。
    // 不用手里的 `pinned`：同步在后台线程写入后通知要等下一轮主线程才到，这段时间里它是旧的，拿它整份写回会抹掉别处刚加的格子

    @discardableResult
    public func addPinned(_ e: PinnedEntry) -> Bool {
        guard pinnedStore.add(e) else { return false }
        pinnedStore.clearUserRemoved(e)
        pinned = pinnedStore.load()
        Telemetry.shared.track(.pinChanged(action: .added, kind: e.kind, via: .settings))
        return true
    }

    public func removePinned(_ id: String) {
        let all = pinnedStore.loadAll()
        if let gone = all.first(where: { $0.id == id }) {
            Telemetry.shared.track(.pinChanged(action: .removed, kind: gone.kind, via: .settings))
            pinnedStore.saveAll(all.filter { $0.id != id })
            pinnedStore.markUserRemoved(gone)
        }
        pinned = pinnedStore.load()
        ShortcutStore(defaults: defaults).forget(id: ShortcutID.pinned(id))      // 0.28.0：它的快捷键一起清掉
    }

    /// 0.28.0：编辑一条常驻快捷方式（名字、地址、快捷键）。内容无效返回 false
    @discardableResult
    public func updatePinned(_ e: PinnedEntry) -> Bool {
        var list = pinnedStore.loadAll()
        guard e.isValid, let i = list.firstIndex(where: { $0.id == e.id }) else { return false }
        list[i] = e
        pinnedStore.saveAll(list)
        pinned = pinnedStore.load()
        return true
    }

    /// 拖动排序：界面上看到的是前 16 格，按 id 把它们在整份里重排，别处刚加的、第 17 格以后的原样保留在后面
    public func movePinned(from source: IndexSet, to destination: Int) {
        var shown = pinned
        shown.move(fromOffsets: source, toOffset: destination)
        let all = pinnedStore.loadAll()
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let ordered = shown.compactMap { byID[$0.id] }
        let ids = Set(ordered.map(\.id))
        pinnedStore.saveAll(ordered + all.filter { !ids.contains($0.id) })
        pinned = pinnedStore.load()
    }

    public func setExcerptFormat(_ f: ExcerptFormat) {
        bar.excerptFormat = f
        excerptFormat = f
        Telemetry.shared.track(.settingChange(field: .excerptFormat, value: f.rawValue))
    }

    private func commit() {
        config = config.normalized()
        store.save(config)
    }

    public var actions: [ActionID] { config.orderedActions }
    public var catalog: ActionCatalog { ActionCatalog(config: config) }

    public func move(from source: IndexSet, to destination: Int) {
        var ids = config.orderedActions.map(\.rawValue)
        ids.move(fromOffsets: source, toOffset: destination)
        config.order = ids
        commit()
    }

    public func setHidden(_ id: ActionID, _ hidden: Bool) {
        config.hidden.removeAll { $0 == id.rawValue }
        if hidden { config.hidden.append(id.rawValue) }
        commit()
    }

    public func setSmart(_ on: Bool) { config.smartRanking = on; commit() }
    public func setBarCount(_ n: Int) { config.barCount = n; commit() }

    /// 新增或覆盖一个自定义动作；新增的排在末尾
    public func upsert(_ action: CustomAction) {
        if let i = config.custom.firstIndex(where: { $0.id == action.id }) { config.custom[i] = action }
        else { config.custom.append(action) }
        commit()
    }

    /// 这个预设是否已经加过（按来源预设 id 或相同模板判断）
    public func isAdded(_ preset: ExtensionPreset) -> Bool {
        if let builtin = preset.builtinAction { return !config.isHidden(builtin) }      // 内置动作：没被隐藏 = 已在小条 / 列表上
        return config.custom.contains { preset.matches($0) }
    }

    /// 一键添加预设：已添加的不重复；返回是否真的新增了。values：带参数的预设在表单里填的值
    @discardableResult
    public func add(_ preset: ExtensionPreset, values: [String: String] = [:]) -> Bool {
        guard !isAdded(preset), preset.validationError == nil else { return false }
        if let builtin = preset.builtinAction { setHidden(builtin, false); Telemetry.shared.track(.extensionAdded(id: preset.id)); return true }   // 内置动作：取消隐藏，不生成自定义动作
        let action = preset.makeAction(values: values)
        guard action.validationError == nil else { return false }       // 必填参数没填
        upsert(action)
        Telemetry.shared.track(.extensionAdded(id: preset.id))
        return true
    }

    public func delete(_ id: ActionID) {
        config.custom.removeAll { $0.id == id.rawValue }
        config.order.removeAll { $0 == id.rawValue }
        config.hidden.removeAll { $0 == id.rawValue }
        commit()
    }

    public func resetToDefaults() {
        config = ActionConfig(custom: config.custom).normalized()      // 顺序、显隐、条数、智能排序回默认；自定义动作保留
        commit()
    }
}

/// 「选中文字」页用到的几个共用常量（页面本身在 SelectionSettingsPage）
enum ActionsSettingsContent {
    static let rowHeight: CGFloat = 46

    /// 摘录格式下面那行说明：自动 = 按要贴进的 App 换（卡 11），另外两个是「固定一种」
    static func excerptDetail(_ f: ExcerptFormat) -> String {
        switch f {
        case .auto: return L("按要贴进的 App 自动换：微信等聊天里是引号 + 链接，备忘录、飞书文档里标题可点，Obsidian、代码编辑器、终端里是 Markdown。")
        case .quote: return L("“正文” 加一行 🔗《标题》链接；贴到备忘录、飞书里，标题是可点的链接。")
        case .markdown: return L("> 正文 加一行 [标题](链接)，适合贴进 Markdown 笔记。")
        }
    }
}

struct PinnedRow: View {
    let entry: PinnedEntry
    var last = false
    let remove: () -> Void
    var edit: () -> Void = {}
    @ObservedObject private var center = ShortcutCenter.shared
    @ObservedObject private var navigator = SettingsNavigator.shared
    /// Zapthen 功能要对应的小工具已加载才算可用
    private var available: Bool { PinnedFeature.isAvailable(entry, ctx: center.context()) }

    var body: some View {
        HStack(spacing: ZSpace.s3) {
            Image(systemName: "line.3.horizontal").font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3).frame(width: 14)
            Group {
                if entry.kind == .app { AppIconView(bundleID: entry.value) } else if let sid = entry.siteID { WebSiteIcon(siteID: sid, size: 28) } else { RowIcon(id: entry.iconID, size: 28, host: entry.iconHost, name: entry.name) }
            }
            .opacity(available ? 1 : 0.45)
            Text(entry.name).font(.system(size: ZSize.body)).lineLimit(1).foregroundStyle(available ? ZapthenStyle.text1 : ZapthenStyle.text2)
            Text(Self.kindLabel(entry.kind)).font(.system(size: ZSize.label, weight: .medium)).foregroundStyle(ZapthenStyle.text2)
                .padding(.horizontal, ZSpace.s2).padding(.vertical, 2)
                .background(Capsule().fill(Color(nsColor: .quaternarySystemFill)))
            if !available {
                Text(L("未加载")).font(.system(size: ZSize.label)).foregroundStyle(Color.orange).lineLimit(1)
                    .help(L("对应的小工具没加载，面板里先不显示；重新加载后自动回来"))
            }
            Spacer(minLength: 8)
            if let c = center.command(ShortcutID.pinned(entry.id)), let spec = center.store.spec(c) { KeycapRow(display: spec.display) }
            Button(action: remove) { Image(systemName: "trash").font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2) }
                .buttonStyle(.borderless).help(L("删除"))
        }
        .padding(.horizontal, ZSpace.s4)
        .frame(maxHeight: .infinity)
        .background(navigator.focusRow == ShortcutID.focus(ShortcutID.pinned(entry.id)) ? ZapthenStyle.selFill : Color.clear)
        .overlay(alignment: .bottom) { if !last { Divider().padding(.leading, ZSpace.s4) } }
        .contentShape(Rectangle())
        .onTapGesture(perform: edit)
    }

    static func kindLabel(_ k: PinnedEntry.Kind) -> String {
        switch k { case .url: L("网址"); case .app: "App"; case .shortcut: L("快捷指令"); case .feature: L("Zapthen 功能") }
    }
}

/// 添加或编辑一个常驻快捷方式：网址 / App / 快捷指令，并可给它绑一个直接打开的快捷键（0.28.0）
struct PinnedEntryEditor: View {
    @State private var kind: PinnedEntry.Kind
    @State private var name: String
    @State private var value: String
    @State private var entryID: String
    /// 快捷键草稿：点「保存」才落盘
    @State private var hotkey: HotKeySpec?
    private let editing: Bool
    let save: (PinnedEntry, HotKeySpec?) -> Void
    let cancel: () -> Void

    private let initialQuery: String
    /// 0.71.0：菜单栏下拉的「添加」也用这一页：换标题、不带快捷键、已经有的按那边的名单算
    private let title: String?
    private let allowsHotkey: Bool
    private let taken: Set<String>?
    private let takenLabel: String?

    init(initial: PinnedEntry? = nil, hotkey: HotKeySpec? = nil, startKind: PinnedEntry.Kind? = nil, featureQuery: String = "", title: String? = nil, allowsHotkey: Bool = true,
         taken: Set<String>? = nil, takenLabel: String? = nil, save: @escaping (PinnedEntry, HotKeySpec?) -> Void, cancel: @escaping () -> Void) {
        _kind = State(initialValue: initial?.kind ?? startKind ?? .url)
        initialQuery = featureQuery
        self.title = title; self.allowsHotkey = allowsHotkey; self.taken = taken; self.takenLabel = takenLabel
        _name = State(initialValue: initial?.name ?? "")
        _value = State(initialValue: initial?.value ?? "")
        _entryID = State(initialValue: initial?.id ?? UUID().uuidString)
        _hotkey = State(initialValue: hotkey)
        editing = initial != nil
        self.save = save; self.cancel = cancel
    }

    private var draft: PinnedEntry { PinnedEntry(id: entryID, kind: kind, name: name, value: value) }
    /// 已经固定了的 Zapthen 功能（正在编辑的这一条不算），添加页里标「已固定」
    private var takenFeatures: Set<String> {
        Set(PinnedEntryStore().loadAll().filter { $0.kind == .feature && $0.id != entryID }.map(\.value))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ZSpace.s4) {
            Text(title ?? (editing ? L("编辑常驻快捷方式") : L("添加常驻快捷方式"))).font(.system(size: ZSize.row, weight: .semibold))
            Picker("", selection: $kind) {
                ForEach(PinnedEntry.Kind.allCases, id: \.self) { Text(PinnedRow.kindLabel($0)).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            TextField(L("名称"), text: $name).textFieldStyle(.roundedBorder)
            switch kind {
            case .url:
                TextField("https://example.com", text: $value).textFieldStyle(.roundedBorder)
            case .app:
                HStack {
                    TextField("com.example.app", text: $value).textFieldStyle(.roundedBorder)
                    Button(L("选择 App…"), action: chooseApp)
                }
            case .shortcut:
                TextField(L("快捷指令名称"), text: $value).textFieldStyle(.roundedBorder)
            case .feature:
                PinnedFeaturePicker(selected: value, taken: taken ?? takenFeatures, takenLabel: takenLabel ?? L("已固定"), initialQuery: initialQuery) { c in
                    let auto = PinnedFeature.liveName(value)
                    value = c.id
                    if name.trimmingCharacters(in: .whitespaces).isEmpty || name == auto { name = PinnedFeature.name(c) }
                }
            }
            if allowsHotkey {
                SettingsCard { ShortcutRecorderRow(id: ShortcutID.pinned(entryID), title: L("这一项的快捷键"), draft: $hotkey) }
            }
            HStack {
                Spacer()
                Button(L("取消"), action: cancel).keyboardShortcut(.cancelAction)
                Button(editing ? L("保存") : L("添加")) { save(draft, hotkey) }.keyboardShortcut(.defaultAction).disabled(!draft.isValid)
            }
        }
        .padding(ZSpace.s5)
        .frame(width: 460)
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url, let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return }
        value = id
        if name.trimmingCharacters(in: .whitespaces).isEmpty {
            name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? url.deletingPathExtension().lastPathComponent
        }
    }
}

/// 0.30.0：添加 / 编辑常驻快捷方式时挑一个 Zapthen 功能：可搜索，按「Zapthen / 小工具的分类」分组，只列此刻能用的
struct PinnedFeaturePicker: View {
    let selected: String
    let taken: Set<String>
    var takenLabel = L("已固定")
    var initialQuery = ""
    let choose: (ShortcutCommand) -> Void
    @State private var query: String
    @ObservedObject private var lang = LanguageStore.shared

    init(selected: String, taken: Set<String>, takenLabel: String = L("已固定"), initialQuery: String = "", choose: @escaping (ShortcutCommand) -> Void) {
        self.selected = selected; self.taken = taken; self.takenLabel = takenLabel; self.initialQuery = initialQuery; self.choose = choose
        _query = State(initialValue: initialQuery)
    }

    var body: some View {
        let sections = PinnedFeature.filter(PinnedFeature.sections(ShortcutCenter.shared.context()), query: query)
        VStack(alignment: .leading, spacing: ZSpace.s2) {
            ToolSearchField(text: $query, prompt: L("搜索功能"))
            ScrollView {
                VStack(alignment: .leading, spacing: ZSpace.s2) {
                    ForEach(sections, id: \.title) { section in
                        Text(section.title).font(.system(size: ZSize.label, weight: .semibold)).tracking(0.3).foregroundStyle(ZapthenStyle.text2)
                            .padding(.horizontal, ZSpace.s2).padding(.top, ZSpace.s1)
                        ForEach(section.commands) { c in row(c) }
                    }
                    if sections.isEmpty {
                        Text(L("没有匹配的功能")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2).padding(ZSpace.s3)
                    }
                }
            }
            .frame(height: 220)
            .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(Color(nsColor: .quaternarySystemFill)))
        }
    }

    private func row(_ c: ShortcutCommand) -> some View {
        let isTaken = taken.contains(c.id), on = selected == c.id
        return HStack(spacing: ZSpace.s3) {
            RowIcon(id: PinnedFeature.iconID(for: c.id), size: 24, name: PinnedFeature.name(c))
            Text(PinnedFeature.name(c)).font(.system(size: ZSize.body)).foregroundStyle(isTaken ? ZapthenStyle.text2 : ZapthenStyle.text1).lineLimit(1)
            Spacer(minLength: 0)
            if isTaken { Text(takenLabel).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3) }
            else if on { Image(systemName: "checkmark").font(.system(size: ZSize.meta, weight: .semibold)).foregroundStyle(ZapthenStyle.text1) }
        }
        .padding(.horizontal, ZSpace.s2).padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(on ? ZapthenStyle.selFill : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture { if !isTaken { choose(c) } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct AddRow: View {
    let symbol: String
    let title: String
    var subtitle: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SettingsRow(title, symbol: symbol, detail: subtitle) {
                Image(systemName: "chevron.right").font(.system(size: ZSize.label, weight: .semibold)).foregroundStyle(ZapthenStyle.text3)
            }
        }
        .buttonStyle(.plain)
    }
}

struct ActionRow: View {
    let id: ActionID
    let catalog: ActionCatalog
    let hidden: Bool
    let onBar: Bool
    let custom: CustomAction?
    var unready: UnreadyReason?
    var last = false
    let toggleHidden: () -> Void
    let edit: () -> Void

    var body: some View {
        HStack(spacing: ZSpace.s3) {
            Image(systemName: "line.3.horizontal").font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3).frame(width: 14)
            RowIcon(action: id, catalog: catalog, size: 28).opacity(hidden || unready != nil ? 0.45 : 1)
            Text(catalog.title(id)).font(.system(size: ZSize.body)).strikethrough(hidden, color: .secondary)
            if let unready, !hidden {
                Text(unready.text).font(.system(size: ZSize.label)).foregroundStyle(Color.orange).lineLimit(1)
            }
            if custom != nil {
                Text(custom?.isAI == true ? L("AI 指令") : (custom?.isTransform == true ? L("内置") : L("自定义"))).font(.system(size: ZSize.label, weight: .medium)).foregroundStyle(ZapthenStyle.text2)
                    .padding(.horizontal, ZSpace.s2).padding(.vertical, 2)
                    .background(Capsule().fill(Color(nsColor: .quaternarySystemFill)))
            }
            Spacer(minLength: 8)
            if onBar {
                Text(L("小条")).font(.system(size: ZSize.label, weight: .medium)).foregroundStyle(ZapthenStyle.text2)
                    .padding(.horizontal, ZSpace.s2).padding(.vertical, 2)
                    .background(Capsule().fill(ZapthenStyle.chipFill))
            }
            if custom != nil {
                // 0.41.0：变换类动作没有可编辑的模板或提示词，这里的按钮是「删除」（从「添加更多动作」里还能再加回来）
                let isTransform = custom?.isTransform == true
                Button(action: edit) { Image(systemName: isTransform ? "trash" : "pencil").font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2) }.buttonStyle(.borderless).help(isTransform ? L("删除") : L("编辑"))
            }
            Button(action: toggleHidden) {
                Image(systemName: hidden ? "eye.slash" : "eye").font(.system(size: ZSize.body)).frame(width: 22)
                    .foregroundStyle(hidden ? Color.secondary.opacity(0.7) : Color.secondary)
            }
            .buttonStyle(.borderless)
            .help(hidden ? L("已隐藏，点此显示") : L("显示中，点此隐藏"))
        }
        .padding(.horizontal, ZSpace.s4)
        .foregroundStyle(hidden ? .secondary : .primary)
        .opacity(hidden ? 0.7 : 1)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .bottom) { if !last { Divider().padding(.leading, ZSpace.s4) } }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(hidden ? L("%@，已隐藏", catalog.title(id)) : catalog.title(id))
    }
}

/// 新增 / 编辑一个自定义动作
struct CustomActionEditor: View {
    @State var draft: CustomAction
    let isNew: Bool
    let save: (CustomAction) -> Void
    let delete: (CustomAction) -> Void
    let cancel: () -> Void

    private static let suggested = ["link", "magnifyingglass", "sparkle.magnifyingglass", "questionmark.bubble", "globe", "bookmark",
                                    "paperplane", "doc.text.magnifyingglass", "map", "cart", "play.rectangle", "network"]

    private var symbolExists: Bool { NSImage(systemSymbolName: draft.symbol, accessibilityDescription: nil) != nil }
    private var templateError: String? { draft.urlTemplate.isEmpty ? nil : URLTemplate.validate(draft.urlTemplate) }
    private var promptError: String? { draft.prompt.trimmingCharacters(in: .whitespaces).isEmpty ? nil : AIPrompt.validate(draft.prompt) }
    private var canSave: Bool { draft.validationError == nil && symbolExists }

    /// 切类型：AI 指令预填默认模板和图标，切回网址清掉；已经手填过的内容不覆盖
    private func setKind(_ k: CustomAction.Kind) {
        guard k != draft.kind else { return }
        draft.kind = k
        if k == .ai {
            if draft.prompt.isEmpty { draft.prompt = AIPrompt.defaultTemplate }
            if draft.symbol == "link" { draft.symbol = "sparkles" }
        } else if draft.symbol == "sparkles" {
            draft.symbol = "link"
        }
    }

    // 模板里的 {param:…}：改模板时参数区跟着出现 / 消失，已填的值按名称保留
    private var paramNames: [String] { URLTemplate.paramNames(in: draft.urlTemplate) }
    private func param(_ n: String) -> ActionParam? { draft.params.first { $0.name == n } }
    private func paramLabel(_ n: String) -> String { param(n)?.label.map { L($0) } ?? n }
    private func paramRequired(_ n: String) -> Bool { param(n)?.required ?? false }
    private func paramBinding(_ n: String) -> Binding<String> {
        Binding(get: { param(n)?.value ?? "" }, set: { v in
            if let i = draft.params.firstIndex(where: { $0.name == n }) { draft.params[i].value = v }
            else { draft.params.append(ActionParam(name: n, value: v, required: false)) }
        })
    }

    var body: some View {
        Form {
            Section(isNew ? L("新的自定义动作") : L("编辑自定义动作")) {
                // 新建时可以切类型；编辑已有的不让改类型（模板和提示词互不相干，切了会丢）
                if isNew {
                    Picker(L("类型"), selection: Binding(get: { draft.kind }, set: { setKind($0) })) {
                        Text(L("网址")).tag(CustomAction.Kind.url)
                        Text(L("AI 指令")).tag(CustomAction.Kind.ai)
                    }
                    .pickerStyle(.segmented)
                }
                TextField(L("名称"), text: $draft.name, prompt: Text(draft.isAI ? L("如 微信备注") : L("如 Perplexity")))
                HStack {
                    TextField(L("图标（SF Symbol 名）"), text: $draft.symbol, prompt: Text(L("如 magnifyingglass")))
                    Image(systemName: symbolExists ? draft.symbol : "questionmark.square.dashed")
                        .frame(width: 24).foregroundStyle(symbolExists ? ZapthenStyle.text1 : Color.orange)
                }
                if !symbolExists { Text(L("找不到这个图标名，可以从下面选一个")).font(.footnote).foregroundStyle(.orange) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 36, maximum: 40), spacing: ZSpace.s1)], spacing: ZSpace.s1) {
                    ForEach(Self.suggested, id: \.self) { name in
                        Button { draft.symbol = name } label: {
                            Image(systemName: name).frame(width: 26, height: 22)
                                .background(RoundedRectangle(cornerRadius: ZRadius.key).fill(draft.symbol == name ? ZapthenStyle.selFill : .clear))
                        }
                        .buttonStyle(.borderless)
                    }
                }
                if draft.isAI {
                    Text(L("提示词")).font(.system(size: ZSize.meta, weight: .medium)).foregroundStyle(ZapthenStyle.text2)
                    TextEditor(text: $draft.prompt)
                        .font(.system(size: ZSize.meta)).frame(height: 150)
                        .scrollContentBackground(.hidden)
                        .padding(ZSpace.s2)
                        .background(RoundedRectangle(cornerRadius: ZRadius.control, style: .continuous).fill(Color(nsColor: .quaternarySystemFill)))
                    if let e = promptError { Text(e).font(.footnote).foregroundStyle(.orange) }
                    else {
                        Text(L("{text} 换成选中的文字，{app} 换成来源 App 名。点这个动作后，用「设置 → AI 与翻译」里你自己的模型跑一次，结果自动复制到剪贴板。"))
                            .font(.footnote).foregroundStyle(ZapthenStyle.text2).fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    TextField(L("URL 模板"), text: $draft.urlTemplate, prompt: Text("https://www.perplexity.ai/search?q={text}"))
                        .textContentType(.URL)
                    if let e = templateError { Text(e).font(.footnote).foregroundStyle(.orange) }
                    else {
                        Text(L("{text} 换成选中的文字；{url} 换成来源页面地址（没有就是空）。会做严格的百分号编码，不执行脚本。"))
                            .font(.footnote).foregroundStyle(ZapthenStyle.text2).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if !draft.isAI && !paramNames.isEmpty {
                Section(L("参数")) {
                    ForEach(paramNames, id: \.self) { n in
                        TextField(paramLabel(n), text: paramBinding(n), prompt: Text(paramRequired(n) ? L("必填") : L("选填")))
                    }
                    Text(L("填的值会换进模板里对应的 {param:…}；选填的留空时，模板里含它的那一项（如 &vault=…）整项去掉。"))
                        .font(.footnote).foregroundStyle(ZapthenStyle.text2).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                if !isNew { Button(L("删除"), role: .destructive) { delete(draft) } }
                Spacer()
                Button(L("取消"), action: cancel).keyboardShortcut(.cancelAction)
                Button(L("保存")) {
                    var d = draft
                    d.name = d.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    d.urlTemplate = d.urlTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
                    d.prompt = d.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
                    d.params = d.isAI ? [] : d.syncedParams()
                    save(d)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// 从设置窗口外跳到某一页（如「没配模型」点「去设置」→ AI 与翻译页）
@MainActor
public final class SettingsNavigator: ObservableObject {
    public static let shared = SettingsNavigator()
    @Published public var page: SettingsRootView.Page?
    /// 从设置搜索 / 小工具窗口跳到「小工具」页里某个小工具那一行
    @Published public var focusPlugin: ToolPlugin?
    /// 0.26.0：跳到页面里某一行（收在「更多」里的项）：页面自动展开「更多」、滚到那一行、短暂高亮。取值见 `SettingsFocus`
    @Published public var focusRow: String?
    /// 0.43.0：打开的是哪条路进的详情页（遥测 `tool_settings_open.via`）；详情页用完一次就复位成「设置搜索」
    public var toolVia: TelemetryEvent.ToolSettingsVia = .search
    public func go(_ p: SettingsRootView.Page, focus: ToolPlugin? = nil) {
        // 有自己一页的工具（健康、菜单栏收纳、行情、网站面板），所有去它设置的路都到那一页
        if let own = focus?.ownSettingsPage { page = own; focusPlugin = nil; focusRow = nil; return }
        page = p; focusPlugin = focus; focusRow = nil
    }
    /// 0.30.0：跳转的唯一入口——翻到某一页并（可选）定位到某一行，两步在同一个调用里做完。
    /// 以前面板里搜到设置项回车走「先 setFocus、再 go」，而 go 会清掉定位（落到页面却没展开「更多」、没高亮）；
    /// 另一条路径靠晚 0.35 秒再定位绕开。现在统一走这里，不靠延时：窗口刚建出来时视图后订阅，@Published 会把当前值补发给它们。
    public func open(_ p: SettingsRootView.Page, focus: String?) {
        page = p
        setFocus(focus)
    }
    /// 设置搜索的 `focus` 字符串：小工具 id 走 `focusPlugin`，其余走 `focusRow`
    /// 0.43.0：`<插件 id>#<定位键>` = 先到这个工具的详情页，再定位到里面那一项
    public func setFocus(_ id: String?) {
        if let id, let own = ToolPlugin(rawValue: id)?.ownSettingsPage { page = own; focusPlugin = nil; focusRow = nil; return }
        if let id, let hash = id.firstIndex(of: "#"), let p = ToolPlugin(rawValue: String(id[..<hash])) {
            if let own = p.ownSettingsPage { page = own; focusPlugin = nil } else { focusPlugin = p }
            focusRow = ToolLifecycle.anchorKey(p, String(id[id.index(after: hash)...]))
            return
        }
        focusPlugin = id.flatMap(ToolPlugin.init(rawValue:))
        focusRow = focusPlugin == nil ? id : nil
    }
}

/// 设置窗口根视图：左侧栏 + 通用 / 选中文字 / 随手面板 / 剪贴板与笔记 / 小工具 / AI 与翻译 六页
public struct SettingsRootView: View {
    /// rawValue 同时是遥测 `settings_page` 的取值（0.25.0 改了口径，见 docs/analytics.md）
    public enum Page: String, Hashable, CaseIterable { case general, permissions, shortcuts, since, selection, panel, clipboard, notes, shelf, tools, health, ai, menubar, quotes, web }
    @State private var page: Page
    @State private var editing: CustomAction?
    @State private var isNew = false
    @State private var addingPinned = false
    @State private var editingPinned: PinnedEntry?
    @State private var addingAction = false
    @ObservedObject private var lang = LanguageStore.shared
    @ObservedObject private var newMarks = NewMarkCenter.shared
    @ObservedObject private var since = SinceCenter.shared
    @StateObject private var model: ActionsSettingsModel
    @ObservedObject private var permissions: PermissionsModel
    private let library: ExtensionLibraryModel
    private let general: SettingsView
    private let ai: SettingsView
    private let clipboard: SettingsView
    private let notes: SettingsView
    private let shelf: SettingsView
    /// 0.54.0：只有去过的页才建，打开设置窗口不用一次建 14 页；建过的常驻，切页不丢未保存的输入
    @State private var visited: Set<Page>
    private let bar: BarSettings
    private let tryPanel: ((String) -> Void)?
    private let plugins: ToolPluginsModel?
    private let rightTapConflicts: () -> [String]
    private let moreOpen: Bool

    public static let size = CGSize(width: 820, height: 680)
    static let sidebarWidth: CGFloat = 226      // 「剪贴板与笔记」「Clipboard & Notes」「Zwischenablage & Notizen」要放得下

    private let height: CGFloat

    /// make：按页造 SettingsView（AppDelegate 注入登录项与更新器钩子；默认全用真实 defaults）。
    /// height：只给离屏出「长图」用（看整页），窗口里始终是默认高度
    @MainActor public init(make: ((SettingsSection) -> SettingsView)? = nil, model: ActionsSettingsModel? = nil,
                           library: ExtensionLibraryModel? = nil, ai aiModel: AIAccessModel? = nil,
                           page: Page = .general, height: CGFloat = SettingsRootView.size.height,
                           permissions: PermissionsModel? = nil, diagnostics: SettingsView.DiagnosticsHook? = nil,
                           sync: SyncService? = nil, tryPanel: ((String) -> Void)? = nil, plugins: ToolPluginsModel? = nil) {
        self.height = height
        self.plugins = plugins
        let perms = permissions ?? PermissionsModel(autoRefresh: false)
        self.permissions = perms
        let extras = SettingsView.Extras(permissions: perms, ai: aiModel, diagnostics: diagnostics, sync: sync, plugins: self.plugins)
        let make = make ?? { SettingsView(section: $0) }
        let general = make(.general).with(extras)
        self.general = general
        self.bar = general.barSettings
        self.rightTapConflicts = general.rightTapConflicts
        self.moreOpen = general.moreOpenFlag
        self.ai = make(.ai).with(extras)
        self.clipboard = make(.clipboard).with(extras)
        self.notes = make(.notes).with(extras)
        self.shelf = make(.shelf).with(extras)
        self.library = library ?? ExtensionLibraryModel()
        self.tryPanel = tryPanel
        // StateObject 的参数是 autoclosure，只在第一次真正造对象时跑一次：让「未就绪」跟着状态对象的快照走
        _model = StateObject(wrappedValue: {
            let m = model ?? ActionsSettingsModel()
            m.bind(perms)
            return m
        }())
        _page = State(initialValue: page)
        _visited = State(initialValue: [page])
    }

    private func newCustom() {
        editing = CustomAction(name: "", symbol: "link", urlTemplate: "")
        isNew = true
    }

    private func updateNeeded() {
        permissions.setNeeded(PermissionsModel.needed(config: model.config, expandOn: BarSettings().snippetExpandEnabled, screenshotOn: BarSettings().screenshotEnabled))
    }

    public var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            ZStack {
                pageView(.general) { general }
                pageView(.permissions) { PermissionsSettingsPage(model: permissions) }
                pageView(.shortcuts) { ShortcutsSettingsPage() }
                pageView(.since) { SinceSettingsPage(model: model) }
                pageView(.selection) {
                    SelectionSettingsPage(model: model, permissions: permissions, bar: bar, edit: { editing = $0; isNew = false },
                                          library: { addingAction = true }, moreOpen: moreOpen)
                }
                pageView(.panel) {
                    PanelSettingsPage(model: model, permissions: permissions, bar: bar, addPinned: { addingPinned = true }, editPinned: { editingPinned = $0 },
                                      tryPanel: tryPanel, rightTapConflicts: rightTapConflicts)
                }
                pageView(.clipboard) { clipboard }
                pageView(.notes) { notes }
                pageView(.shelf) { shelf }
                pageView(.tools) { ToolsSettingsPage(plugins: plugins ?? ToolPluginsModel.shared, tryPanel: tryPanel) }
                pageView(.health) { HealthSettingsPage(plugins: plugins ?? ToolPluginsModel.shared) }
                pageView(.menubar) { MenuBarSettingsPage(plugins: plugins ?? ToolPluginsModel.shared) }
                pageView(.quotes) { QuotesSettingsPage(plugins: plugins ?? ToolPluginsModel.shared) }
                pageView(.web) { WebSettingsPage(plugins: plugins ?? ToolPluginsModel.shared) }
                pageView(.ai) { ai }
            }
        }
        .frame(width: Self.size.width, height: height)
        .onReceive(SettingsNavigator.shared.$page.compactMap { $0 }) { p in visited.insert(p); page = p; SettingsNavigator.shared.page = nil }
        .onChange(of: page) { _, p in visited.insert(p); Telemetry.shared.track(.settingsPage(page: p.rawValue)) }
        .onAppear { since.refreshEntry(); updateNeeded(); if permissions.autoRefresh { permissions.refresh(items: permissions.needed) } }
        .onReceive(model.$config) { _ in updateNeeded() }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in updateNeeded() }
        .background(ZapthenStyle.pageBackground)
        .tint(ZapthenStyle.controlTint)
        .sheet(isPresented: $addingPinned) {
            PinnedEntryEditor(save: { entry, key in
                if model.addPinned(entry), let key { ShortcutCenter.shared.store.set(id: ShortcutID.pinned(entry.id), key) }
                addingPinned = false
            }, cancel: { addingPinned = false })
                .tint(ZapthenStyle.controlTint)
        }
        .sheet(item: $editingPinned) { entry in
            PinnedEntryEditor(initial: entry, hotkey: ShortcutCenter.shared.spec(ShortcutID.pinned(entry.id)), save: { updated, key in
                if model.updatePinned(updated) {
                    let id = ShortcutID.pinned(updated.id)
                    if let key { ShortcutCenter.shared.store.set(id: id, key) } else { ShortcutCenter.shared.store.clear(id: id, default: nil) }
                    ShortcutCenter.shared.bump()
                }
                editingPinned = nil
            }, cancel: { editingPinned = nil })
                .tint(ZapthenStyle.controlTint)
        }
        .sheet(isPresented: $addingAction) {
            ExtensionLibrarySheet(model: model, library: library, permissions: permissions,
                                  custom: { addingAction = false; newCustom() }, done: { addingAction = false })
                .tint(ZapthenStyle.controlTint)
        }
        .sheet(item: $editing) { draft in
            CustomActionEditor(draft: draft, isNew: isNew,
                               save: { model.upsert($0); editing = nil },
                               delete: { model.delete($0.actionID); editing = nil },
                               cancel: { editing = nil })
                .tint(ZapthenStyle.controlTint)
        }
    }

    private var newPages: Set<Page> { _ = newMarks.revision; return newMarks.pagesWithNew() }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: ZSpace.s3) {
                Image(nsImage: NSImage(named: "AppIcon") ?? NSApplication.shared.applicationIconImage)
                    .resizable().frame(width: 30, height: 30)
                Text(AppIdentity.productName).font(.system(size: ZSize.row, weight: .semibold))
            }
            .padding(.horizontal, ZSpace.s3).padding(.top, ZSpace.s2).padding(.bottom, ZSpace.s4)
            sidebarRow(.general)
            sidebarRow(.permissions, dot: permissions.hasMissing())
            sidebarRow(.shortcuts)
            // 2026-12-02 装上以来：选中后一步做完不到 20 次的人看不到这一行（直接用链接跳过来仍然打得开）
            if since.entryVisible || page == .since { sidebarRow(.since) }
            sidebarHeader(L("功能"))
            sidebarRow(.selection)
            sidebarRow(.panel)
            sidebarRow(.clipboard)
            sidebarRow(.notes)
            sidebarRow(.shelf)
            sidebarHeader(L("常驻"))
            sidebarRow(.menubar)
            sidebarRow(.health)
            sidebarRow(.quotes)
            sidebarRow(.web)
            sidebarHeader(L("工具"))
            sidebarRow(.tools)
            sidebarRow(.ai)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, ZSpace.s3).padding(.top, ZSpace.s6).padding(.bottom, ZSpace.s4)
        .frame(width: Self.sidebarWidth)
        .frame(maxHeight: .infinity)
        .background(Color.primary.opacity(0.035))
    }

    private func sidebarRow(_ p: Page, dot: Bool = false) -> some View {
        SidebarItem(iconID: "sidebar." + p.rawValue, title: p.title, selected: page == p, dot: dot, newDot: newPages.contains(p)) { page = p }
    }

    private func sidebarHeader(_ title: String) -> some View {
        Text(title).font(.system(size: ZSize.label, weight: .semibold)).foregroundStyle(ZapthenStyle.text3)
            .padding(.horizontal, ZSpace.s2 + 2).padding(.top, ZSpace.s3).padding(.bottom, 2)
    }

    @ViewBuilder private func pageView<V: View>(_ p: Page, @ViewBuilder _ view: () -> V) -> some View {
        if visited.contains(p) {
            view()
                .environment(\.settingsPageVisible, page == p)
                .opacity(page == p ? 1 : 0)
                .allowsHitTesting(page == p)
                .accessibilityHidden(page != p)
        }
    }
}

/// 0.54.0：「权限」页
struct PermissionsSettingsPage: View {
    @ObservedObject var model: PermissionsModel
    @ObservedObject private var lang = LanguageStore.shared
    var body: some View {
        SettingsScroll(title: L("权限"), subtitle: L("Zapthen 用到的系统权限，点「打开」去开。")) { PermissionsGroup(model: model) }
    }
}

/// 0.54.0：「快捷键」页
struct ShortcutsSettingsPage: View {
    @ObservedObject private var lang = LanguageStore.shared
    var body: some View {
        SettingsScroll(title: L("快捷键"), subtitle: L("每个功能此刻的快捷键，点一行去改。")) { ShortcutOverviewGroup() }
    }
}
