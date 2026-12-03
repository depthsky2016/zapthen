import SwiftUI
import AppKit

/// 0.25.0「选中文字」页：选中一段字后旁边出现的小条。
/// 小条的开关 / 快捷键、小条上的动作、记到哪里、摘录格式与搜索、读不到选中时改用拷贝，全部在这一页。
struct SelectionSettingsPage: View {
    @ObservedObject var model: ActionsSettingsModel
    @ObservedObject var permissions: PermissionsModel
    let bar: BarSettings
    var edit: (CustomAction) -> Void = { _ in }
    var library: () -> Void = {}
    var moreOpen = false
    @State private var barEnabled: Bool
    @State private var paused: Date?
    @State private var fallbackApps: [String]
    /// 0.54.0：页内两栏。「小条」管它出不出现、上面放什么；「记录与搜索」管点了之后记到哪
    enum Tab: Hashable { case bar, record }
    @State private var tab = Tab.bar
    @ObservedObject private var navigator = SettingsNavigator.shared
    @ObservedObject private var lang = LanguageStore.shared

    init(model: ActionsSettingsModel, permissions: PermissionsModel, bar: BarSettings, edit: @escaping (CustomAction) -> Void = { _ in },
         library: @escaping () -> Void = {}, moreOpen: Bool = false) {
        self.model = model; self.permissions = permissions; self.bar = bar; self.edit = edit; self.library = library; self.moreOpen = moreOpen
        _barEnabled = State(initialValue: bar.enabled)
        _paused = State(initialValue: bar.pausedUntil)
        _fallbackApps = State(initialValue: bar.copyFallbackApps)
    }

    private var pausedNow: Bool { (paused ?? .distantPast) > Date() }
    private var visibleOrder: [ActionID] { model.actions.filter { !model.config.isHidden($0) } }
    private func isOnBar(_ id: ActionID) -> Bool {
        guard let i = visibleOrder.firstIndex(of: id) else { return false }
        return i < model.config.barCount
    }

    private static func hhmm(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: Localizer.effectiveLanguage); f.setLocalizedDateFormatFromTemplate("HHmm")
        return f.string(from: d)
    }

    var body: some View {
        SettingsScroll(title: L("选中小条"), subtitle: L("选中一段字后，旁边出现的小条。")) {
            SettingsTabs(selection: $tab, tabs: [(.bar, L("小条")), (.record, L("记录与搜索"))])
            if tab == .bar { barGroups } else { recordGroups }
        }
        .onAppear { model.refreshAvailability(); followFocus(navigator.focusRow) }     // 只读缓存；系统状态由 PermissionsModel 在后台刷新
        .onDisappear { paused = bar.pausedUntil }
        .onReceive(navigator.$focusRow) { followFocus($0) }
        .onReceive(NotificationCenter.default.publisher(for: .zapthenSyncDidApply)) { _ in
            fallbackApps = bar.copyFallbackApps
            barEnabled = bar.enabled
        }
    }

    /// 设置搜索定位到第二栏里的项：先翻到那一栏
    private func followFocus(_ key: String?) {
        guard let key else { return }
        if key == SettingsFocus.copyFallback || key == SettingsFocus.recordTab { tab = .record }
    }

    @ViewBuilder private var barGroups: some View {
            SettingsGroup(L("小条")) {
                SettingsRow(L("选中后在旁边出现小条"), symbol: "text.cursor",
                            help: L("在任何 App 里选中文字，旁边会出现排好序的下一步，点一下就完成。")) {
                    Toggle("", isOn: $barEnabled).labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
                        .onChange(of: barEnabled) { _, v in bar.enabled = v; Telemetry.shared.track(.settingChange(field: .bar, value: v ? "on" : "off")) }
                }
                SettingsRow(pausedNow ? L("已暂停到 %@", Self.hhmm(paused ?? Date())) : L("暂停 1 小时"), symbol: "pause.circle") {
                    Button(pausedNow ? L("恢复") : L("暂停")) {
                        bar.pausedUntil = pausedNow ? nil : Date().addingTimeInterval(3600)
                        paused = bar.pausedUntil
                    }
                }
                ShortcutRecorderRow(id: ShortcutID.call, title: L("对选中文字直接出动作列表"), detail: L("小条没弹出来时，按这个快捷键。"))
            }

            SettingsGroup(L("小条上的动作"), footer: L("拖动调整顺序，点眼睛隐藏。"), accessory: {
                Button(L("恢复默认"), action: model.resetToDefaults).buttonStyle(.plain).font(.system(size: ZSize.meta, weight: .medium)).foregroundStyle(ZapthenStyle.accent)
            }) {
                SettingsRow(L("按内容和习惯调整顺序"), symbol: "wand.and.stars",
                            help: model.config.smartRanking
                                ? L("下面的顺序是基础顺序；再按选中的内容、来源 App 和你的使用习惯，把最可能的下一步提到前面。")
                                : L("已关闭：小条和面板严格按下面的顺序，不再自动调整（只会省掉对这段内容没意义的，比如没有链接时的「打开链接」）。")) {
                    Toggle("", isOn: Binding(get: { model.config.smartRanking }, set: { model.setSmart($0) }))
                        .labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
                }
                SettingsRow(L("小条上显示几个图标"), symbol: "rectangle.split.3x1", detail: L("其余动作收在小条最右边的「…」里。")) {
                    Picker("", selection: Binding(get: { model.config.barCount }, set: { model.setBarCount($0) })) {
                        ForEach(Array(ActionConfig.barCountRange), id: \.self) { Text("\($0)").tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 132)
                }
                // 拖动排序必须是 List；嵌在卡片里、不自己滚动，高度按行数给定
                List {
                    ForEach(Array(model.actions.enumerated()), id: \.element) { index, id in
                        ActionRow(id: id, catalog: model.catalog,
                                  hidden: model.config.isHidden(id),
                                  onBar: !model.config.smartRanking && isOnBar(id),
                                  custom: model.config.customAction(id),
                                  unready: model.unready[id],
                                  last: index == model.actions.count - 1,
                                  toggleHidden: { model.setHidden(id, !model.config.isHidden(id)) },
                                  edit: { if let c = model.config.customAction(id) { if c.isTransform { model.delete(id) } else { edit(c) } } })
                        .frame(height: ActionsSettingsContent.rowHeight)
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }
                    .onMove { model.move(from: $0, to: $1) }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .scrollDisabled(true)
                .environment(\.defaultMinListRowHeight, ActionsSettingsContent.rowHeight)
                .frame(height: CGFloat(model.actions.count) * ActionsSettingsContent.rowHeight)
                .padding(.horizontal, -ZSpace.s2)
                AddRow(symbol: "plus", title: L("添加更多动作…"), action: library)
            }

    }

    @ViewBuilder private var recordGroups: some View {
            RecordTargetsGroup(permissions: permissions, onChanged: { model.refreshAvailability() })

            SettingsGroup(L("摘录与搜索")) {
                SettingsRow(L("摘录格式"), symbol: "quote.opening", help: ActionsSettingsContent.excerptDetail(model.excerptFormat)) {
                    Picker("", selection: Binding(get: { model.excerptFormat }, set: { model.setExcerptFormat($0) })) {
                        Text(L("自动")).tag(ExcerptFormat.auto)
                        Text(L("引号 + 链接")).tag(ExcerptFormat.quote)
                        Text("Markdown").tag(ExcerptFormat.markdown)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 250)
                }
                SettingsRow(L("搜索用"), symbol: "magnifyingglass", detail: L("「搜索」动作和面板里的「用搜索引擎搜」用它。")) {
                    Picker("", selection: Binding(get: { model.searchEngine }, set: { model.setSearchEngine($0) })) {
                        ForEach(SearchEngine.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.menu).labelsHidden().fixedSize().id(lang.revision)
                }
            }

            MoreSection(open: moreOpen, focusKeys: SettingsFocus.moreKeys(.selection)) {
                AppListGroup(title: L("读不到选中文字时改用拷贝"),
                             footer: L("读不到时改用「编辑 → 拷贝」菜单取词，取完还原剪贴板。"),
                             apps: $fallbackApps, emptyText: L("还没有 App：选中文字读不到时不会改用拷贝")) { bar.copyFallbackApps = $0 }
                    .settingsFocus(SettingsFocus.copyFallback)
            }
    }
}
