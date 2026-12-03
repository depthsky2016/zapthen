import SwiftUI

// 0.40.0（卡 40）设置 → 小工具 → 系统 / 日期时间：三个插件各一组（开着时紧跟在所在分类后面）。
//   系统开关：每项一个开关 + 快捷键（点键盘图标展开）+「试试」；需要授权的两项被拒绝时给降级说明
//   系统读数：网速 / 处理器 / 内存 / 世界时钟（进下拉开关）+「菜单栏读数」
//   时间进度：「今天」一行放哪种进度、今天的日子、出生年（人生进度）、进下拉
// 0.56.0：「菜单栏读数」搬到设置「菜单栏」页：可选项来自多个工具，放在系统读数下面找不到。

private struct TryPanelKey: EnvironmentKey { static let defaultValue: ((String) -> Void)? = nil }
extension EnvironmentValues {
    /// 设置页给各块的「试试」：叫出随手面板并填好例句
    var zapthenTryPanel: ((String) -> Void)? { get { self[TryPanelKey.self] } set { self[TryPanelKey.self] = newValue } }
}

private func switchToggle(_ on: Binding<Bool>) -> some View {
    Toggle("", isOn: on).labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
}

struct SystemSwitchGroups: View {
    @ObservedObject private var settings = SystemSettings.shared
    @ObservedObject private var auth = OptionalPermissions.shared
    @ObservedObject private var lang = LanguageStore.shared
    @ObservedObject private var center = ShortcutCenter.shared
    @Environment(\.zapthenTryPanel) private var tryPanel
    @State private var expanded: Set<SystemToggleKind> = []

    init(expanded: Set<SystemToggleKind> = []) {
        _expanded = State(initialValue: expanded)
    }

    var body: some View {
        SettingsGroup(L("系统开关"), footer: L("关掉的项不会出现在面板、菜单和快捷键里。")) {
            ForEach(SystemToggleKind.allCases, id: \.self) { kind in
                row(kind)
                if expanded.contains(kind), settings.isOn(kind) { ShortcutRecorderRow(id: kind.commandID, title: L("快捷键")).padding(.leading, ZSpace.s4) }
                if settings.isOn(kind), let k = kind.authKind, let row = auth.statusRow(k) { AuthStatusRowView(row: row) }
            }
        }
    }

    private func row(_ kind: SystemToggleKind) -> some View {
        let on = settings.isOn(kind)
        let tryQ = kind.tryQuery
        let spec = center.command(kind.commandID).flatMap { center.store.spec($0) }
        return SettingsRow(kind.title, detail: nil, dimmed: !on) {
            HStack(spacing: ZSpace.s3) {
                if on, let tryPanel {
                    Text(tryQ).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text3).lineLimit(1)
                    Button(L("试试")) { tryPanel(tryQ) }
                }
                if on {
                    Button { withAnimation(.easeOut(duration: 0.15)) { if expanded.contains(kind) { expanded.remove(kind) } else { expanded.insert(kind) } } } label: {
                        if let spec { KeycapRow(display: spec.display) } else { Image(systemName: "keyboard").font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text3) }
                    }
                    .buttonStyle(.plain).help(L("这一项的快捷键"))
                }
                switchToggle(Binding(get: { settings.isOn(kind) }, set: { settings.setOn(kind, $0) }))
            }
        }
    }
}

struct SystemReadoutGroups: View {
    @ObservedObject private var settings = SystemSettings.shared
    @ObservedObject private var lang = LanguageStore.shared
    @Environment(\.zapthenTryPanel) private var tryPanel

    private func menuRow(_ id: String, _ title: String, tryQuery: String?) -> some View {
        SettingsRow(title) {
            HStack(spacing: ZSpace.s3) {
                if let q = tryQuery, let tryPanel {
                    Text(q).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text3)
                    Button(L("试试")) { tryPanel(q) }
                }
                Text(L("进下拉")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                switchToggle(Binding(get: { settings.inMenu(id) }, set: { settings.setInMenu(id, $0) }))
            }
        }
    }

    private func cityPicker(_ index: Int) -> some View {
        let cur = settings.worldClocks
        let zh = Localizer.effectiveLanguage.hasPrefix("zh")
        return Picker("", selection: Binding(get: { index < cur.count ? cur[index] : "" }, set: { v in
            var l = settings.worldClocks
            if v.isEmpty { if index < l.count { l.remove(at: index) } }
            else if index < l.count { l[index] = v } else { l.append(v) }
            settings.worldClocks = l
        })) {
            Text(L("不用")).tag("")
            ForEach(WorldClock.choices, id: \.id) { c in Text(zh ? c.zh : c.en).tag(c.id) }
        }
        .labelsHidden().pickerStyle(.menu).fixedSize()
    }

    var body: some View {
        SettingsGroup(L("读数"), footer: L("只在面板或菜单打开着、或菜单栏读数选中它们时才采样，其余时间不占资源。")) {
            menuRow("net", L("网速"), tryQuery: L("网速"))
            menuRow("cpu", L("处理器"), tryQuery: "cpu")
            menuRow("memory", L("内存"), tryQuery: L("内存"))
            menuRow("worldclock", L("世界时钟"), tryQuery: L("世界时钟"))
            SettingsRow(L("选 1～2 个城市")) {
                HStack(spacing: ZSpace.s2) {
                    cityPicker(0)
                    if !settings.worldClocks.isEmpty { cityPicker(1) }
                }
            }
        }
        SettingsGroup {
            SettingsRow(L("放一个读数到菜单栏上"), detail: L("在设置的「菜单栏」页选。")) {
                Button(L("去设置")) { SettingsNavigator.shared.open(.menubar, focus: ToolPlugin.menuBarTidy.rawValue + "#readout") }
            }
        }
    }
}

struct TimeProgressGroups: View {
    @ObservedObject private var settings = SystemSettings.shared
    @ObservedObject private var lang = LanguageStore.shared
    @Environment(\.zapthenTryPanel) private var tryPanel
    @State private var birth = ""

    var body: some View {
        SettingsGroup(L("时间进度"), footer: L("出生年只存在这台 Mac 上，只用来算人生进度，按 80 年算。")) {
            SettingsRow(L("「今天」一行里显示")) {
                Picker("", selection: Binding(get: { settings.todayProgress }, set: { settings.todayProgress = $0 })) {
                    Text(L("今年进度")).tag(TodayProgressChoice.year)
                    Text(L("本月进度")).tag(TodayProgressChoice.month)
                    Text(L("本周进度")).tag(TodayProgressChoice.week)
                    Text(L("不显示")).tag(TodayProgressChoice.none)
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
            SettingsRow(L("节日和节气当天也写上")) {
                HStack(spacing: ZSpace.s3) {
                    if let tryPanel { Button(L("试试")) { tryPanel(L("节气")) } }
                    switchToggle(Binding(get: { settings.showDayName }, set: { settings.showDayName = $0 }))
                }
            }
            SettingsRow(L("进下拉")) {
                switchToggle(Binding(get: { settings.inMenu("progress") }, set: { settings.setInMenu("progress", $0) }))
            }
            SettingsRow(L("人生进度"), detail: L("填出生年才有")) {
                HStack(spacing: ZSpace.s2) {
                    TextField(L("出生年"), text: Binding(get: { birth.isEmpty ? (settings.birthYear.map(String.init) ?? "") : birth }, set: { birth = $0 }))
                        .textFieldStyle(.roundedBorder).frame(width: 72).multilineTextAlignment(.trailing)
                        .onSubmit { settings.birthYear = Int(birth); birth = "" }
                    Button(L("保存")) { settings.birthYear = Int(birth); birth = "" }.disabled(Int(birth) == nil)
                    if settings.birthYear != nil { Button(L("清除")) { settings.birthYear = nil; birth = "" } }
                    if let tryPanel { Button(L("试试")) { tryPanel(L("人生进度")) } }
                }
            }
        }
    }
}

extension SettingsBlockRegistry {
    /// 0.40.0：系统包与时间进度的三组设置
    func registerSystemPack() {
        register(SettingsBlock(plugin: .systemSwitch, placement: .afterCategory) { SystemSwitchGroups() })
        register(SettingsBlock(plugin: .systemReadout, placement: .afterCategory) { SystemReadoutGroups() })
        register(SettingsBlock(plugin: .timeProgress, placement: .afterCategory) { TimeProgressGroups() })
    }
}
