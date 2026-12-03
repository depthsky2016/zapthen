import SwiftUI

// 0.56.0 有自己一页的工具（行情、网站面板）共用的页面外壳：关着时只有一行开关，开着时是工具自己的内容和快捷键。

/// 一个工具的全部快捷键录制行
struct ToolShortcutRows: View {
    let plugin: ToolPlugin
    @ObservedObject private var lang = LanguageStore.shared
    var body: some View {
        VStack(spacing: 0) {
            ForEach(plugin.shortcutSpecs, id: \.id) { s in
                ShortcutRecorderRow(id: s.id, title: s.recorderTitle, detail: s.action.explain)
            }
        }
    }
}

struct ToolOwnPage<Content: View>: View {
    let plugin: ToolPlugin
    let subtitle: String
    @ObservedObject var plugins: ToolPluginsModel
    @ViewBuilder var content: Content
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        SettingsScroll(title: plugin.title, subtitle: subtitle) {
            if plugins.isEnabled(plugin) {
                content
                if !plugin.shortcutSpecs.isEmpty {
                    SettingsGroup(L("快捷键")) { ToolShortcutRows(plugin: plugin) }
                        .settingsFocus(ToolLifecycle.anchorKey(plugin, "shortcuts"))
                }
            } else {
                SettingsGroup {
                    SettingsRow(plugin.title, symbol: plugin.symbol, detail: plugin.summary) {
                        Toggle("", isOn: Binding(get: { plugins.isEnabled(plugin) }, set: { plugins.set(plugin, $0) }))
                            .labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
                    }
                }
            }
        }
    }
}

/// 「行情」页：自选、显示、到价提醒分栏
struct QuotesSettingsPage: View {
    @ObservedObject var plugins: ToolPluginsModel
    @ObservedObject private var navigator = SettingsNavigator.shared
    @ObservedObject private var lang = LanguageStore.shared
    @State private var tab: QuoteSettingsGroups.Part

    init(plugins: ToolPluginsModel, tab: QuoteSettingsGroups.Part = .watch) {
        self.plugins = plugins; _tab = State(initialValue: tab)
    }

    var body: some View {
        ToolOwnPage(plugin: .quotes, subtitle: L("关注的股票和币，放在面板和菜单里瞄一眼，到价来通知。"), plugins: plugins) {
            SettingsTabs(selection: $tab, tabs: [(.watch, L("自选")), (.display, L("显示")), (.alert, L("到价提醒"))])
            QuoteSettingsGroups(part: tab)
        }
        .onAppear { follow(navigator.focusRow) }
        .onReceive(navigator.$focusRow) { follow($0) }
    }

    private func follow(_ key: String?) {
        if key == ToolLifecycle.anchorKey(.quotes, "alert") { tab = .alert }
        else if key == ToolLifecycle.anchorKey(.quotes, "display") { tab = .display }
        else if key == ToolLifecycle.anchorKey(.quotes, "watch") { tab = .watch }
    }
}

/// 「网站面板」页
struct WebSettingsPage: View {
    @ObservedObject var plugins: ToolPluginsModel
    @ObservedObject private var lang = LanguageStore.shared
    var body: some View {
        ToolOwnPage(plugin: .web, subtitle: L("常用网站做成手机宽的小窗，点开就刷，登录一直在。"), plugins: plugins) {
            SettingsGroup { WebPanelSettingsRows().padding(.leading, -ZSpace.s4) }
        }
    }
}
