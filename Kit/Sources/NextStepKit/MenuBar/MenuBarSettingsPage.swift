import SwiftUI
import AppKit

// 0.56.0 设置「菜单栏」页：收纳、图标列表、菜单栏读数。为什么单独一页见 docs/research/2026-11-07-设置分页重排-哪些功能值得一页.md

struct MenuBarSettingsPage: View {
    @ObservedObject var plugins: ToolPluginsModel
    @ObservedObject var state: MenuBarTidyState
    @Environment(\.settingsPageVisible) private var visible
    @ObservedObject private var lang = LanguageStore.shared
    @State private var copied = false

    init(plugins: ToolPluginsModel, state: MenuBarTidyState = .shared) {
        self.plugins = plugins; self.state = state
    }

    private var on: Bool { plugins.isEnabled(.menuBarTidy) }

    var body: some View {
        SettingsScroll(title: L("菜单栏"), subtitle: L("收起不常用的图标，再选一个读数放到菜单栏上。")) {
            SettingsGroup(L("收纳")) {
                mainRow
                if on {
                    if state.needsListAccess {
                        SettingsRow(L("收起图标还差一步"), symbol: "lock", detail: L("这个版本的 macOS 要你允许一次：点「去允许」，选中弹窗里的文件。")) {
                            Button(L("去允许")) { state.onGrant() }
                        }
                    }
                    if state.needsArrange {
                        SettingsRow(L("» 和细线中间夹了别的图标"), symbol: "exclamationmark.triangle", detail: L("放出后按住 ⌘，把菜单栏上的 » 拖到细线旁边，之后就一直收得好。")) { EmptyView() }
                    }
                    MenuBarTidySettingsRows()
                    ToolShortcutRows(plugin: .menuBarTidy)
                    SettingsRow(L("收放不对劲时"), detail: copied ? L("已复制，直接粘贴发给我们。") : L("复制最近的收纳记录，只有时间和宽度，没有图标和 App 的名字。")) {
                        Button(L("复制记录")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(MenuBarTidyState.diagnostics(), forType: .string)
                            copied = true
                        }
                    }
                }
            }
            if on { iconsGroup }
            MenuListGroup()
            spacingGroup.settingsFocus(ToolLifecycle.anchorKey(.menuBarTidy, "spacing"))
            BarReadoutGroup(plugins: plugins).settingsFocus(ToolLifecycle.anchorKey(.menuBarTidy, "readout"))
        }
        .onAppear { if visible, on { state.refresh() } }
        .onChange(of: visible) { _, v in
            if v, on { state.refresh() }
            if !v, state.isArranging { state.arrange(false) }     // 离开这一页就算调完了
        }
        .onChange(of: state.isCollapsed) { _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { state.refresh() }     // 等图标挪完
        }
    }

    private var mainRow: some View {
        let status = !on ? ToolPlugin.menuBarTidy.summary : (state.gaveUp ? (state.listMode ? L("刚才没收起来，图标先全部放出了。点「收起」再试一次。") : L("这块屏幕上刚才没收好，图标先全部放出了。点「收起」再试一次。")) : (state.isCollapsed ? L("已收起") : L("已放出")))
        return SettingsRow(ToolPlugin.menuBarTidy.title, symbol: ToolPlugin.menuBarTidy.symbol, detail: status,
                           newID: FeatureManifest.markedIDs.contains(ToolPlugin.menuBarTidy.rawValue) ? ToolPlugin.menuBarTidy.rawValue : nil) {
            HStack(spacing: ZSpace.s3) {
                if on { Button(state.isCollapsed ? L("放出") : L("收起")) { state.toggle() }.disabled(state.isArranging) }
                Toggle("", isOn: Binding(get: { plugins.isEnabled(.menuBarTidy) }, set: { plugins.set(.menuBarTidy, $0) }))
                    .labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
            }
        }
    }

    private var spacingGroup: some View {
        SettingsGroup(L("图标间距"), footer: L("所有 App 的菜单栏图标都会变，这个设置留在系统里，想还原就选回「系统默认」。")) {
            SettingsRow(L("图标之间的距离"), detail: state.spacingChanged ? L("重新打开各 App 或重新登录后生效。") : nil) {
                Picker("", selection: Binding(get: { state.spacing }, set: { state.setSpacing($0) })) {
                    Text(L("系统默认")).tag(MenuBarSpacing.system)
                    Text(L("紧凑")).tag(MenuBarSpacing.compact)
                    Text(L("更紧凑")).tag(MenuBarSpacing.tight)
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
        }
    }

    private var iconsGroup: some View {
        SettingsGroup(L("菜单栏上的图标"), footer: state.switchMode ? L("时钟和控制中心一直显示。万一 Zapthen 不在了、有图标没回来，到「系统设置 → 菜单栏」里打开它。") : state.listMode ? L("时钟和控制中心一直显示。") : L("系统自己的图标不在这里。图标进了 « 就读不到，藏起的名单是上次放出时记下的。")) {
            if state.needsAccessibility {
                SettingsRow(L("打开辅助功能权限后才能列出图标"), symbol: "lock") {
                    Button(L("去打开")) { SettingsNavigator.shared.go(.permissions) }
                }
            } else if state.listMode {
                SettingsRow(L("把图标拖到另一组，菜单栏跟着变"), detail: L("收起时只藏「收起时藏起」这一组，别的照常显示。")) { EmptyView() }
                iconRow(L("收起时藏起"), state.icons.hidden, hidden: true, empty: L("把图标拖到这里，收起时就藏起来。"))
                iconRow(L("一直显示"), state.icons.shown, hidden: false, empty: L("没有读到图标"))
            } else {
                SettingsRow(L("把图标拖到另一组，菜单栏跟着变"),
                            detail: state.isArranging ? L("也可以按住 ⌘ 在菜单栏上拖过细线。") : L("松手时光标会闪一下，这是在替你挪图标。")) {
                    if state.isArranging {
                        Button(L("完成")) { state.arrange(false) }.keyboardShortcut(.defaultAction)
                    } else {
                        Button(L("在菜单栏上调整")) { state.arrange(true) }
                    }
                }
                if let failure = state.lastMoveFailure {
                    SettingsRow(failure == .notInBar ? L("这个图标在 « 里，拖不动。先点 « 打开，再按住 ⌘ 在菜单栏上拖。") : L("没挪成。可以点「在菜单栏上调整」手动拖。"), symbol: "exclamationmark.triangle") { EmptyView() }
                }
                iconRow(L("收起时藏起"), state.icons.hidden, hidden: true, empty: state.isCollapsed ? L("放出一次后这里会列出来。") : L("把图标拖到这里，收起时就藏起来。"))
                iconRow(L("一直显示"), state.icons.shown, hidden: false, empty: L("没有读到图标"))
            }
        }
    }

    private func iconRow(_ title: String, _ list: [MenuBarIcon], hidden: Bool, empty: String) -> some View {
        MenuBarIconDropRow(title: title, list: list, hidden: hidden, empty: empty, state: state)
    }
}

/// 一组图标：组内每个图标可以拖，整组接得住从另一组拖来的
private struct MenuBarIconDropRow: View {
    let title: String
    let list: [MenuBarIcon]
    let hidden: Bool
    let empty: String
    @ObservedObject var state: MenuBarTidyState
    @State private var targeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: ZSpace.s2) {
            Text(title).font(.system(size: ZSize.label, weight: .semibold)).foregroundStyle(ZapthenStyle.text2)
            if list.isEmpty {
                Text(empty).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text3)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), alignment: .leading)], alignment: .leading, spacing: ZSpace.s2) {
                    ForEach(list) { icon in chip(icon) }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s3)
        .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(targeted ? ZapthenStyle.selFill : Color.clear))
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first else { return false }
            state.move(id: id, toHidden: hidden)
            return true
        } isTargeted: { targeted = $0 }
    }

    @ViewBuilder private func chip(_ icon: MenuBarIcon) -> some View {
        let content = HStack(spacing: ZSpace.s2) {
            if let system = MenuBarSystemItem(id: icon.id) {
                Image(systemName: system.symbol).frame(width: 20, height: 20)
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: icon.id)).resizable().frame(width: 20, height: 20)
            }
            Text(icon.name).font(.system(size: ZSize.body)).lineLimit(1)
            if state.movingID == icon.id { ProgressView().controlSize(.small) }
        }
        .opacity(state.movingID == icon.id ? 0.5 : 1)
        if state.canMove(icon) { content.draggable(icon.id) } else { content.help(L("Zapthen 自己的图标固定在细线右边。")) }
    }
}

/// 把一个读数放到菜单栏上。可选项来自系统读数、行情、倒数日等多个工具，所以放在「菜单栏」页，不放某一个工具下面
struct BarReadoutGroup: View {
    @ObservedObject var plugins: ToolPluginsModel
    @ObservedObject private var settings = SystemSettings.shared
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        let candidates = BarCandidate.all(loaded: plugins.enabled)
        SettingsGroup(L("菜单栏读数"), footer: L("计时器和防休眠开着时，也并进这一项，不再各占一个图标。")) {
            if candidates.isEmpty {
                SettingsRow(L("在菜单栏上显示一个读数"), detail: L("先打开「系统读数」「行情」「倒数日」这类小工具。")) {
                    Button(L("去小工具")) { SettingsNavigator.shared.go(.tools) }
                }
            } else {
                SettingsRow(L("在菜单栏上显示一个读数")) {
                    Toggle("", isOn: Binding(get: { settings.barEnabled }, set: { settings.barEnabled = $0 }))
                        .labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
                }
                if settings.barEnabled {
                    SettingsRow(L("显示什么")) {
                        Picker("", selection: Binding(get: { settings.barSelection }, set: { settings.barSelection = $0 })) {
                            ForEach(candidates) { c in Text(c.title()).tag(c.id) }
                        }
                        .labelsHidden().pickerStyle(.menu).fixedSize()
                    }
                }
            }
        }
    }
}
