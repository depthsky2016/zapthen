import SwiftUI
import AppKit

// 0.44.0（卡 45）搜索来源的装配：把三个来源（本机文件 / 最近项目 / 邮件）登记进底座，并登记它们回车要执行的命令。
// 这里没有 Timer / 常驻监听 / 后台扫描：来源只在用户打字时被问一次（foundation_guard 第 16 条机检）。
// 登记之后：面板口令（范围前缀、Tab 进入范围）、设置里的来源开关与设置块、遥测类别、统一文件动作都自动出现，不用再改别处。

/// 来源要知道的两个授权状态（线程安全的小盒子；App 在读到授权状态后更新）
public enum SearchAccess {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _files = false
    nonisolated(unsafe) private static var _fullDisk = false
    public static var filesGranted: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _files }
        set { lock.lock(); _files = newValue; lock.unlock() }
    }
    public static var fullDiskGranted: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _fullDisk }
        set { lock.lock(); _fullDisk = newValue; lock.unlock() }
    }
}

@MainActor
public final class SearchModule {
    public static let shared = SearchModule()

    /// App 层注入：打开文件 / 文件夹、在编辑器里打开项目、向系统要文件夹访问、请求完全磁盘访问、提示条
    public var openPath: (String) -> Void = { NSWorkspace.shared.open(URL(fileURLWithPath: $0)) }
    public var openProject: (String) -> Void = { NSWorkspace.shared.open(URL(fileURLWithPath: $0)) }
    public var authorizeFiles: (@escaping (Bool) -> Void) -> Void = { $0(false) }
    public var requestFullDisk: () -> Void = {}
    public var showMessage: (String) -> Void = { _ in }
    public var track: (TelemetryEvent) -> Void = { Telemetry.shared.track($0) }

    /// 展开末尾的「设置…」和口令「搜索 设置」执行的命令：打开 设置 → 随手面板 → 搜索范围
    nonisolated public static let settingsCommandID = "search.settings"
    /// 0.49.0（卡 51）「搜文件」命令：首页网格那一格、口令「搜文件」「找文件」「files」、可绑键、可固定，都执行它。面板开着时原地进入文件范围（不关面板）；面板没开就叫出面板并进入
    nonisolated public static let scopeCommandID = "search.files"
    nonisolated public static let scopeKeywords = ["搜文件", "找文件", "files"]
    /// 命令在面板没开时叫出面板（App 层注入，接 `tryPanel`）；传入的字就是要预填的输入（「f 」= 进入文件范围）
    public var openPanel: (String) -> Void = { _ in }
    /// 面板口令：「搜索 设置」「文件 设置」「search settings」
    nonisolated static let settingsNames = ["搜索", "搜索范围", "文件", "文件搜索", "本机文件", "search", "search scope", "file", "files", "file search"]

    public init() {}

    /// 登记三个来源、命令和设置块。`backend` 单测换成假的
    public func install(registry: SearchSourceRegistry = .shared, providers: PanelProviderRegistry = .shared, commands: CommandTable = .shared,
                        backend: FileIndexBackend = SpotlightBackend()) {
        let extra: @Sendable () -> [String] = { FileSearchRules.parseExtra(UserDefaults.standard.string(forKey: FileSearchRules.extraKey) ?? "") }
        registry.register(LocalFileSource(backend: backend, extraExcluded: extra, isAuthorized: { SearchAccess.filesGranted }))
        registry.register(RecentProjectSource(backend: backend, extraExcluded: extra, isAuthorized: { SearchAccess.filesGranted }))
        registry.register(MailSource(backend: backend, fullDiskGranted: { SearchAccess.fullDiskGranted }))
        registry.install(into: providers)
        registerCommands(commands)
        providers.register(PanelProvider(id: "search.settings", match: .custom { q in Self.settingsPhrase(q) }) { _, _ in
            .rows([ProviderRow(title: L("%@ 设置", L("搜索范围")), detail: L("搜索"), symbol: "gearshape", score: 972, commandID: Self.settingsCommandID, payload: "go")])
        })
        SettingsBlockRegistry.shared.registerSearchBlocks(module: self)
    }

    /// 「搜索 设置」「设置 文件」「file search settings」：设置口令词 + 来源名
    nonisolated static func settingsPhrase(_ query: String) -> String? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return nil }
        for w in ToolSettingsPhrase.suffixes {
            for name in [Self.strip(q, suffix: w), Self.strip(q, prefix: w)] {
                if let n = name, settingsNames.contains(n) { return q }
            }
        }
        return nil
    }
    private nonisolated static func strip(_ q: String, suffix w: String) -> String? {
        guard q.hasSuffix(w), q.count > w.count else { return nil }
        let n = String(q.dropLast(w.count)).trimmingCharacters(in: .whitespaces); return n.isEmpty ? nil : n
    }
    private nonisolated static func strip(_ q: String, prefix w: String) -> String? {
        guard q.hasPrefix(w), q.count > w.count else { return nil }
        let n = String(q.dropFirst(w.count)).trimmingCharacters(in: .whitespaces); return n.isEmpty ? nil : n
    }

    func registerCommands(_ commands: CommandTable) {
        func reg(_ id: String, _ title: @escaping () -> String, _ symbol: String, run: @escaping @MainActor (CommandCall) -> Void) {
            commands.register(CommandSpec(id: id, title: title, symbol: symbol, canPin: false, canBind: false, group: { L("搜索") }, run: run))
        }
        commands.register(CommandSpec(id: Self.scopeCommandID, title: { L("搜文件") }, symbol: "doc.text.magnifyingglass", panelKeywords: Self.scopeKeywords,
                                      canPin: true, canBind: true, group: { L("搜索") }) { [weak self] _ in self?.openPanel("f ") })
        reg(Self.settingsCommandID, { L("搜索设置") }, "gearshape") { _ in SettingsNavigator.shared.open(.panel, focus: SettingsFocus.searchSources) }
        reg("search.open", { L("打开") }, "arrow.up.right.square") { [weak self] c in self?.openPath(c.payload) }
        reg("search.openProject", { L("打开项目") }, "folder") { [weak self] c in self?.openProject(c.payload) }
        reg(LocalFileSource.authorizeCommand, { L("开启文件搜索") }, "doc.text.magnifyingglass") { [weak self] _ in
            self?.authorizeFiles { ok in
                self?.showMessage(ok ? L("文件搜索已开启") : L("没有允许访问文件夹，可以在系统设置 → 隐私与安全性 → 文件和文件夹里改"))
            }
        }
        reg(MailSource.fullDiskCommand, { L("打开完全磁盘访问") }, "envelope") { [weak self] _ in self?.requestFullDisk() }
    }

    // MARK: 首页网格里的「搜文件」格

    nonisolated public static let tileSeededKey = "search.filesTileSeeded"
    /// 卡 53：丢了之后补回过一次
    nonisolated public static let tileRepairedKey = "search.filesTileRepaired"

    /// 第一次启动时在常驻快捷方式末尾放一格「搜文件」；只放一次（用户移走后不再放回）。网格已满 16 格时照样排在末尾（多出来的不显示但也不丢，用户腾出位置就看到），不挤掉用户自己的格。返回这次有没有放
    @discardableResult
    public static func seedFilesTile(pinned: PinnedEntryStore = PinnedEntryStore(), defaults: UserDefaults = .standard) -> Bool {
        guard !defaults.bool(forKey: tileSeededKey) else {
            // 卡 53：放过但被 bug 弄丢（如旧 Mac 的同步回声删除），用户又没亲手移走 → 补回一次
            return pinned.restoreLostSeed(PinnedEntry(kind: .feature, name: L("搜文件"), value: scopeCommandID),
                                          seededKey: tileSeededKey, repairedKey: tileRepairedKey)
        }
        // view-guard-ok: 启动时调用的一次性种子，不在视图 body 里
        defaults.set(true, forKey: tileSeededKey)
        let all = pinned.loadAll()
        guard !all.contains(where: { $0.kind == .feature && $0.value == scopeCommandID }) else { return false }
        let entry = PinnedEntry(kind: .feature, name: L("搜文件"), value: scopeCommandID)
        if pinned.add(entry) { return true }
        pinned.saveAll(all + [entry])
        return true
    }

    /// 改来源开关：写偏好并记遥测（只记类别和开 / 关）
    public func setEnabled(_ source: SearchSource, _ on: Bool, registry: SearchSourceRegistry = .shared) {
        registry.setEnabled(source.id, on)
        track(.searchSource(source: source.category.rawValue, state: on ? "on" : "off"))
    }
}

// MARK: - 设置

extension SettingsFocus {
    /// 「随手面板」页的「搜索范围」一组
    public static let searchSources = "search.sources"
}

extension SettingsBlockRegistry {
    @MainActor private static var sourceBlocks: [String: () -> AnyView] = [:]

    /// 登记一个搜索来源自己的设置块（开着时就地展开在它那一行下面）
    @MainActor public func registerSourceBlock<V: View>(_ sourceID: String, @ViewBuilder _ content: @escaping @MainActor () -> V) {
        Self.sourceBlocks[sourceID] = { AnyView(content()) }
    }
    @MainActor public func sourceBlock(_ sourceID: String) -> AnyView? { Self.sourceBlocks[sourceID]?() }
    @MainActor public var registeredSourceBlockIDs: [String] { Self.sourceBlocks.keys.sorted() }

    @MainActor func registerSearchBlocks(module: SearchModule) {
        registerSourceBlock("file") { FileSourceSettingsRows(module: module) }
        registerSourceBlock("project") { EmptyView() }
        registerSourceBlock("mail") { MailSourceSettingsRows(module: module) }
    }
}

struct FileSourceSettingsRows: View {
    let module: SearchModule
    @ObservedObject private var lang = LanguageStore.shared
    @AppStorage(FileSearchRules.extraKey) private var extra = ""
    @State private var granted = SearchAccess.filesGranted

    var body: some View {
        VStack(spacing: 0) {
            SettingsRow(L("文件夹访问"), detail: granted ? L("已允许搜文稿、下载和桌面。") : L("第一次搜文件时系统会问一次，也可以现在开。")) {
                if granted {
                    Label(L("可用"), systemImage: "checkmark.circle.fill").font(.system(size: ZSize.meta)).foregroundStyle(Color.green)
                } else {
                    Button(L("开启")) { module.authorizeFiles { ok in granted = ok || SearchAccess.filesGranted } }
                }
            }
            SettingsRow(L("不搜这些位置"), detail: L("资源库（iCloud 云盘除外）、隐藏文件、node_modules、.git、DerivedData、build 一直不搜。"),
                        help: L("系统隐私设置里排除的位置也不会出现。下面可以再加几个文件夹名，用逗号分隔。")) { EmptyView() }
            SettingsRow(L("再排除这些文件夹"), detail: nil) {
                TextField(L("例如 备份, 归档"), text: $extra).textFieldStyle(.roundedBorder).frame(width: 200)
            }
            .modifier(SettingsFocusable(key: "search.exclude"))
        }
        .padding(.leading, ZSpace.s4)
        .onAppear { granted = SearchAccess.filesGranted }
    }
}

struct MailSourceSettingsRows: View {
    let module: SearchModule
    @ObservedObject private var lang = LanguageStore.shared
    var body: some View {
        VStack(spacing: 0) {
            SettingsRow(L("完全磁盘访问"), detail: SearchAccess.fullDiskGranted ? nil : L("读系统邮件的索引需要这一项；不开不影响别的功能。")) {
                if SearchAccess.fullDiskGranted {
                    Label(L("可用"), systemImage: "checkmark.circle.fill").font(.system(size: ZSize.meta)).foregroundStyle(Color.green)
                } else {
                    Button(L("打开")) { module.requestFullDisk() }
                }
            }
        }
        .padding(.leading, ZSpace.s4)
    }
}

/// 设置 → 随手面板 → 搜索范围：每个来源一行开关，开着的展开它自己的设置块
struct SearchSourcesGroup: View {
    @ObservedObject private var lang = LanguageStore.shared
    @State private var tick = 0
    private let registry: SearchSourceRegistry
    init(registry: SearchSourceRegistry = .shared) { self.registry = registry }

    var body: some View {
        let _ = tick
        SettingsGroup(L("搜索范围"), footer: L("首页的「搜文件」点一下只搜文件，打「f 合同」也行。所有结果都来自系统自带的搜索索引，Zapthen 不自己建索引。"), accessory: { NewBadge(id: SettingsFocus.searchSources) }) {
            ForEach(registry.sources, id: \.id) { s in
                SettingsRow(s.title, symbol: s.symbol, detail: s.detailText, dimmed: !registry.isEnabled(s.id)) {
                    Toggle("", isOn: Binding(get: { registry.isEnabled(s.id) }, set: { v in SearchModule.shared.setEnabled(s, v); tick += 1 }))
                        .labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
                }
                if registry.isEnabled(s.id), let block = SettingsBlockRegistry.shared.sourceBlock(s.id) { block }
            }
        }
        .id(SettingsFocus.searchSources)
    }
}
