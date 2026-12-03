import SwiftUI

// 0.25.0「小工具」页：每个工具一行（开关 +「试试」按钮），开着的工具自己的设置就地展开在下面。
// 原来的「扩展」上半部分 +「面板里能做的事」静态清单并成这一页。

extension ToolPlugin {
    /// 「试试」按钮拉起面板时填进搜索框的例句；nil = 没有一句话入口（要在访达里选文件、或在小条上用）
    public var tryQuery: String? {
        if let t = tool { return t.examples.first }
        switch self {
        case .timer: return L("倒计时 5分钟")
        case .keepAwake: return L("防休眠")
        case .menuBarTidy: return L("收起菜单栏图标")
        case .health: return L("今天喝水")
        case .countdown: return L("倒数日")
        case .nextMeeting: return L("下一场会")
        case .quotes: return "btc"
        case .web: return WebSiteSnapshot.shared.sites.first?.name
        case .systemSwitch: return L("耳机")
        case .systemReadout: return L("网速")
        case .timeProgress: return L("今年")
        case .spark: return L("单词")
        case .network: return "ip"
        case .packs: return L("赚了多少")
        case .webShortcut: return L("bd 北京天气")
        case .ocr: return L("识别文字")
        case .chineseConvert, .pinyin, .password: return TextToolsModule.tryQuery(self)
        case .colorPick: return L("取色")
        case .json: return "json {\"a\":1}"
        case .encoding: return "base64 hello"
        case .hash: return "md5 hello"
        case .uuid: return "uuid"
        case .textCase: return "snake hello world"
        case .radix: return "hex 255"
        default: return nil
        }
    }
}

struct ToolsSettingsPage: View {
    @ObservedObject var plugins: ToolPluginsModel
    var tryPanel: ((String) -> Void)?
    @ObservedObject private var navigator = SettingsNavigator.shared
    @ObservedObject private var lang = LanguageStore.shared
    @ObservedObject private var center = ShortcutCenter.shared
    private let blocks = SettingsBlockRegistry.shared
    @State private var filter: ToolFilter
    /// 展开了快捷键录制器的工具（没有设置详情页的工具，快捷键在行内展开；有详情页的放进详情页）
    @State private var expanded: Set<ToolPlugin>
    /// 0.43.0：正在看哪个工具的设置详情页；nil = 列表
    @State private var detail: ToolPlugin?
    @State private var showMap = false
    /// 0.45.0：本机用过几次 / 搜过没结果（能力地图和行尾状态读它）；离屏出图时可注入
    @State private var uses: [ToolPlugin: Int]
    @State private var misses: [ToolPlugin: Int]
    private let injectedReach: Bool

    init(plugins: ToolPluginsModel, tryPanel: ((String) -> Void)? = nil, filter: ToolFilter = .none, expanded: Set<ToolPlugin> = [], detail: ToolPlugin? = nil,
         uses: [ToolPlugin: Int]? = nil, misses: [ToolPlugin: Int]? = nil) {
        self.plugins = plugins; self.tryPanel = tryPanel
        injectedReach = uses != nil
        _uses = State(initialValue: uses ?? ToolUseLedger().counts())
        _misses = State(initialValue: misses ?? ToolMissLedger().counts())
        _filter = State(initialValue: filter)
        _expanded = State(initialValue: expanded)
        _detail = State(initialValue: detail)
    }

    var body: some View {
        Group {
            if let d = detail { detailPage(d) } else { listPage }
        }
        .environment(\.zapthenTryPanel, tryPanel)
        .onChange(of: navigator.focusPlugin) { _, p in focusTool(p) }
        .onAppear { focusTool(navigator.focusPlugin); if !injectedReach { uses = ToolUseLedger().counts(); misses = ToolMissLedger().counts() } }          // 窗口刚建出来时，定位已经在跳转前设好了
    }

    @ViewBuilder private var listPage: some View {
        let all = ToolPlugin.allCases
        let isOn: (ToolPlugin) -> Bool = { plugins.isEnabled($0) }
        let visible = filter.apply(all, isEnabled: isOn)
        let counts = filter.counts(all, isEnabled: isOn)
        ScrollViewReader { proxy in
            SettingsScroll(title: L("小工具"), subtitle: L("在面板里打一句话就能算、能做。")) {
                // 0.54.0：先看到工具本身。能力地图收成一行，窗口与历史放到列表后面
                filterBar(counts: counts)
                if visible.isEmpty {
                    emptyState
                } else {
                    ForEach(ToolCategory.allCases, id: \.self) { kind in
                        let list = ToolReach.ordered(visible.filter { $0.category == kind }, enabled: Set(all.filter(isOn)), uses: uses)
                        if !list.isEmpty {
                            SettingsGroup(kind.title) {
                                ForEach(list, id: \.self) { p in
                                    row(p)
                                    if expanded.contains(p) && plugins.isEnabled(p) && !p.hasSettings { shortcutRows(p) }
                                }
                            }
                        }
                    }
                }
                if !filter.isActive {
                    SettingsGroup(L("小工具窗口")) {
                        ShortcutRecorderRow(id: ShortcutID.openTools, title: L("打开小工具窗口快捷键"), detail: L("需要填好几项的工具，在窗口里更好用。"))
                    }
                    ToolHistoryGroup()
                    let reach = ToolReach.build(enabled: Set(all.filter(isOn)), uses: uses, misses: misses)
                    Button { withAnimation(.easeOut(duration: 0.15)) { showMap.toggle() } } label: {
                        Label(L("看看 Zapthen 能做什么"), systemImage: showMap ? "chevron.down" : "chevron.right").font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                    }
                    .buttonStyle(.plain)
                    if showMap {
                        ToolReachCard(reach: reach,
                                      category: Binding(get: { filter.category }, set: { v in
                                          filter.category = v
                                          if v != nil { Telemetry.shared.track(.toolFilter(via: .category, surface: .settings)) }
                                      }),
                                      open: { p in plugins.set(p, true); if let q = p.tryQuery { tryPanel?(q) } })
                    }
                }
            }
            .onChange(of: navigator.focusPlugin) { _, p in scrollToRow(p, proxy: proxy) }
            .onAppear { scrollToRow(navigator.focusPlugin, proxy: proxy) }
            .onChange(of: navigator.focusRow) { _, key in
                if key != nil, filter.isActive { filter = .none }
            }
        }
    }

    /// 被定位到某个工具：有设置又开着的，直接进它的详情页（设置搜索、结果行、小窗齿轮、口令都从这儿进）；其余在列表里滚到那一行
    private func focusTool(_ p: ToolPlugin?) {
        guard let p else { return }
        if p.hasSettings, plugins.isEnabled(p) {
            let via = navigator.toolVia
            navigator.toolVia = .search
            openDetail(p, via: via)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { if navigator.focusPlugin == p { navigator.focusPlugin = nil } }
            return
        }
        detail = nil
    }

    private func openDetail(_ p: ToolPlugin, via: TelemetryEvent.ToolSettingsVia) {
        if let own = p.ownSettingsPage { SettingsNavigator.shared.go(own); return }       // 0.54.0：有自己一页的工具
        Telemetry.shared.track(.toolSettingsOpen(via: via))
        withAnimation(.easeOut(duration: 0.15)) { detail = p }
    }

    private func scrollToRow(_ p: ToolPlugin?, proxy: ScrollViewProxy) {
        guard let p, !(p.hasSettings && plugins.isEnabled(p)) else { return }
        // 被跳到的工具被筛掉了：先清掉筛选，再展开它的快捷键、滚过去
        if filter.apply([p], isEnabled: { plugins.isEnabled($0) }).isEmpty { filter = .none }
        if !p.shortcutSpecs.isEmpty { expanded.insert(p) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { withAnimation { proxy.scrollTo(p, anchor: .center) } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { if navigator.focusPlugin == p { navigator.focusPlugin = nil } }
    }

    // MARK: 详情页

    /// 一个工具的详情页：顶上是开关、用法、试试，下面是快捷键和登记过的设置块
    private func detailPage(_ p: ToolPlugin) -> some View {
        let on = plugins.isEnabled(p)
        return SettingsScroll {
            Button { withAnimation(.easeOut(duration: 0.15)) { detail = nil } } label: {
                HStack(spacing: ZSpace.s1) {
                    Image(systemName: "chevron.left").font(.system(size: ZSize.meta, weight: .semibold))
                    Text(L("小工具")).font(.system(size: ZSize.row))
                }
                .foregroundStyle(ZapthenStyle.accent).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel(L("返回小工具列表"))
            PageTitle(title: p.title, subtitle: p.summary)
            SettingsGroup { row(p, inDetail: true) }
            if on {
                if !p.shortcutSpecs.isEmpty { SettingsGroup(L("快捷键")) { shortcutRows(p) }.settingsFocus(ToolLifecycle.anchorKey(p, "shortcuts")) }
                ForEach(blocks.blocks(for: p, placement: .belowRow, loaded: true), id: \.id) { b in
                    SettingsGroup(L("这个小工具的设置")) { b.make().padding(.leading, -ZSpace.s4) }.settingsFocus(ToolLifecycle.anchorKey(p, "settings"))
                }
                ForEach(blocks.blocks(for: p, placement: .afterCategory, loaded: true), id: \.id) { $0.make() }
            } else {
                Text(L("打开这个小工具后，才能在这里设置。")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
            }
        }
    }

    // MARK: 搜索、分类、只看已开启

    private func filterBar(counts: ToolCategoryCounts) -> some View {
        VStack(alignment: .leading, spacing: ZSpace.s3) {
            HStack(spacing: ZSpace.s3) {
                ToolSearchField(text: Binding(get: { filter.query }, set: { v in
                    if filter.query.isEmpty, !v.isEmpty { Telemetry.shared.track(.toolFilter(via: .search, surface: .settings)) }
                    filter.query = v
                }), prompt: L("搜索小工具"))
                HStack(spacing: ZSpace.s2) {
                    Text(L("只看已开启")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                    Toggle("", isOn: Binding(get: { filter.onlyEnabled }, set: { v in
                        filter.onlyEnabled = v
                        if v { Telemetry.shared.track(.toolFilter(via: .enabledOnly, surface: .settings)) }
                    })).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(ZapthenStyle.switchOn)
                }
                .fixedSize()
            }
            ToolCategoryTabs(categories: ToolCategory.populated, counts: counts, selection: Binding(get: { filter.category }, set: { v in
                filter.category = v
                if v != nil { Telemetry.shared.track(.toolFilter(via: .category, surface: .settings)) }
            }))
        }
    }

    private var emptyState: some View {
        VStack(spacing: ZSpace.s3) {
            Text(filter.normalizedQuery.isEmpty
                 ? (filter.onlyEnabled ? L("这里还没有开启的小工具。") : L("这一类里没有小工具。"))
                 : L("没有找到和「%@」相关的小工具。", filter.query.trimmingCharacters(in: .whitespacesAndNewlines)))
                .font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text2)
            Button(L("清除筛选")) { filter = .none }
        }
        .frame(maxWidth: .infinity).padding(.vertical, ZSpace.s8)
    }

    // MARK: 一行

    private func row(_ p: ToolPlugin, inDetail: Bool = false) -> some View {
        let specs = p.shortcutSpecs
        let on = plugins.isEnabled(p)
        let store = center.store
        let bound: [HotKeySpec] = specs.compactMap { s in center.command(s.id).flatMap { store.spec($0) } }
        let n = uses[p] ?? 0
        return HStack(spacing: 0) {
            RowIcon(plugin: p, size: 28).opacity(on ? 1 : 0.5).padding(.leading, ZSpace.s3)       // 0.45.0：类型色图标，和首页同一套
            toolRow(p, specs: specs, on: on, bound: bound, uses: n, inDetail: inDetail).padding(.leading, -ZSpace.s2)
        }
        .id(p)
    }

    private func toolRow(_ p: ToolPlugin, specs: [ToolPlugin.ShortcutSpec], on: Bool, bound: [HotKeySpec], uses n: Int, inDetail: Bool) -> some View {
        SettingsRow(p.title, symbol: p.symbol, detail: p.usageLine, help: p.summary, dimmed: !on, newID: FeatureManifest.markedIDs.contains(p.rawValue) ? p.rawValue : nil) {
            HStack(spacing: ZSpace.s3) {
                Text(ToolReach.statusText(uses: n)).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3).lineLimit(1).fixedSize()
                if let q = p.tryQuery, let tryPanel, on {
                    Button { tryPanel(q) } label: {
                        Text(L("试试：%@", q)).font(.system(size: ZSize.meta)).lineLimit(1)
                            .padding(.horizontal, ZSpace.s2).padding(.vertical, 2)
                            .background(Capsule().fill(ZapthenStyle.chipFill))
                    }
                    .buttonStyle(.plain)
                }
                if on, p.hasSettings, !inDetail {
                    Button(L("设置…")) { openDetail(p, via: .list) }
                }
                if on, !specs.isEmpty, !p.hasSettings {
                    Button { withAnimation(.easeOut(duration: 0.15)) { if expanded.contains(p) { expanded.remove(p) } else { expanded.insert(p) } } } label: {
                        if let first = bound.first { KeycapRow(display: first.display) }
                        else { Image(systemName: "keyboard").font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text3) }
                    }
                    .buttonStyle(.plain).help(L("这一项的快捷键"))
                }
                Toggle("", isOn: Binding(get: { plugins.isEnabled(p) }, set: { plugins.set(p, $0) }))
                    .labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
            }
        }
        .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(navigator.focusPlugin == p ? ZapthenStyle.selFill : Color.clear))
    }

    /// 小工具行展开区：这个工具的快捷键录制器（计时器有开始、停止两个）
    @ViewBuilder private func shortcutRows(_ p: ToolPlugin) -> some View {
        VStack(spacing: 0) {
            ForEach(p.shortcutSpecs, id: \.id) { s in
                ShortcutRecorderRow(id: s.id, title: s.recorderTitle, detail: s.action.explain)
                    .padding(.leading, ZSpace.s4)
            }
        }
    }
}
