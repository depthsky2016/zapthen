import SwiftUI
import AppKit

// 0.28.0（卡 28）：快捷键的界面。
// - ShortcutRecorderRow：每个功能所在的那一组里放一行，点键帽录制，Esc 取消，⌫ 清除；撞了谁就写明和谁撞了。
// - ShortcutOverviewGroup：「通用」页的「全部快捷键」，只读总览，点一行跳到它所在的那一组。
// - ToolSearchField / ToolCategoryTabs：小工具页、小工具窗口共用的搜索框与分类页签。

extension ShortcutAction {
    /// 录制器下面那一行小字：按下之后做什么
    var explain: String? {
        switch self {
        case .openToolsWindow(let t?) where t != .calc: return L("打开小工具窗口，直接停在这个工具上。")
        case .panelQuery: return L("叫出随手面板，关键词已经打好，接着打内容就行。")
        case .recognizeClipboardImage: return L("把剪贴板里那张图上的字识别出来。")
        case .timerStart: return L("马上开始一个番茄钟，读数出现在菜单栏。")
        case .timerStop: return L("停掉正在跑的计时。")
        case .keepAwakeToggle: return L("开着就关掉，关着就打开，不限时长。")
        case .healthCup: return L("今天的水杯数加一，下一次喝水提醒重新计时。")
        case .healthPause: return L("1 小时内不再提醒，到点自动恢复；也可以在菜单栏里提前恢复。")
        default: return nil
        }
    }
}

/// 录制一个快捷键的一行。center 是读写的地方；常驻快捷方式的编辑窗口里先不落盘，用 draft 绑定。
struct ShortcutRecorderRow: View {
    let id: String
    let title: String
    var detail: String?
    var help: String?
    /// 有开关的（随手面板）传进来
    var enabled: Binding<Bool>?
    /// 编辑窗口里的草稿：有它就不写 UserDefaults，点「保存」时由调用方一并写入
    var draft: Binding<HotKeySpec?>?
    @ObservedObject private var center = ShortcutCenter.shared
    @ObservedObject private var lang = LanguageStore.shared
    @State private var recording = false
    @State private var monitor: Any?
    @State private var rejected: ShortcutConflict?

    init(id: String, title: String, detail: String? = nil, help: String? = nil, enabled: Binding<Bool>? = nil, draft: Binding<HotKeySpec?>? = nil,
         previewRejected: ShortcutConflict? = nil) {
        self.id = id; self.title = title; self.detail = detail; self.help = help; self.enabled = enabled; self.draft = draft
        _rejected = State(initialValue: previewRejected)         // 离屏出图用：直接摆出「刚被拒绝」的样子
    }

    var body: some View {
        let on = enabled?.wrappedValue ?? true
        let board = center.board()
        let command = board.command(id)
        let def = command?.defaultSpec
        let spec: HotKeySpec? = draft != nil ? draft?.wrappedValue : (command.flatMap { center.store.spec($0) })
        // 此刻的提示：刚被拒绝的 > 已存键撞到谁
        let live: ShortcutConflict? = {
            if let rejected { return rejected }
            guard on, let spec else { return nil }
            return board.conflict(of: id, using: spec)
        }()
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow(title, detail: detail, help: help) {
                HStack(spacing: ZSpace.s3) {
                    if on {
                        if def != nil, !recording, spec != def { link(L("恢复默认")) { apply(reset: true) } }
                        if spec != nil, !recording { link(L("清除")) { apply(clear: true) } }
                        Button { toggleRecording() } label: {
                            if recording { Text(L("按下新的组合键…（Esc 取消）")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2) }
                            else if let spec { KeycapRow(display: spec.display) }
                            else { Text(L("未设置")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text3) }
                        }
                        .buttonStyle(.plain)
                    }
                    if let enabled { Toggle("", isOn: enabled).labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn) }
                }
            }
            if on, let live {
                Text(live.message).font(.system(size: ZSize.meta))
                    .foregroundStyle(live.isSystem ? Color.orange : Color.red)
                    .padding(.horizontal, ZSpace.s4).padding(.bottom, ZSpace.s2)
            } else if let fix = ReservedFixStore(defaults: center.defaults).fix(for: id), !recording {
                // 0.29.0：启动时清掉了一个会挡住「撤销」之类的老键，一次性提示，录了新键或点「知道了」就消失
                HStack(spacing: ZSpace.s3) {
                    Text(fix.notice).font(.system(size: ZSize.meta)).foregroundStyle(Color.orange).fixedSize(horizontal: false, vertical: true)
                    link(L("知道了")) { center.dismissReservedNotice(id) }
                }
                .padding(.horizontal, ZSpace.s4).padding(.bottom, ZSpace.s2)
            }
        }
        .settingsFocus(ShortcutID.focus(id))
        .onDisappear { stop() }
    }

    private func link(_ text: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(text).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2) }
            .buttonStyle(.plain)
    }

    private func apply(clear: Bool = false, reset: Bool = false) {
        rejected = nil
        if let draft {
            let def = center.board().command(id)?.defaultSpec
            draft.wrappedValue = reset ? def : nil
        } else if clear { center.clear(id); center.dismissReservedNotice(id) } else if reset { center.reset(id); center.dismissReservedNotice(id) }
        Telemetry.shared.track(.shortcutEdit(action: clear ? .clear : .reset, conflict: .none))
    }

    private func toggleRecording() {
        if recording { stop(); return }
        recording = true
        rejected = nil
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop(); return nil }
            var m: UInt32 = 0
            if event.modifierFlags.contains(.control) { m |= HotKeySpec.control }
            if event.modifierFlags.contains(.option) { m |= HotKeySpec.option }
            if event.modifierFlags.contains(.shift) { m |= HotKeySpec.shift }
            if event.modifierFlags.contains(.command) { m |= HotKeySpec.cmd }
            if event.keyCode == 51, m == 0 { stop(); apply(clear: true); return nil }      // ⌫ = 清除
            let spec = HotKeySpec(keyCode: UInt32(event.keyCode), modifiers: m)
            if spec.isValid { save(spec); stop() }
            return nil
        }
    }

    private func save(_ spec: HotKeySpec) {
        if let draft {
            if let c = center.board().conflict(of: id, using: spec), !c.isSystem {
                rejected = c
                Telemetry.shared.track(.shortcutEdit(action: .set, conflict: Self.kind(c)))
            } else {
                draft.wrappedValue = spec
                Telemetry.shared.track(.shortcutEdit(action: .set, conflict: center.board().conflict(of: id, using: spec) == nil ? .none : .system))
            }
            return
        }
        switch center.trySet(id, spec) {
        case .rejected(let c): rejected = c; Telemetry.shared.track(.shortcutEdit(action: .set, conflict: Self.kind(c)))
        case .saved(let sys): rejected = nil; Telemetry.shared.track(.shortcutEdit(action: .set, conflict: sys == nil ? .none : .system))
        }
    }

    private static func kind(_ c: ShortcutConflict) -> TelemetryEvent.ShortcutConflictKind {
        if case .reserved = c { return .reserved }
        return .command
    }

    private func stop() {
        recording = false
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
    }
}

// MARK: 全部快捷键（通用页）

/// 只读总览：按设置页分组，显示每个功能此刻的键帽；点一行跳到它所在的那一组并高亮。录制器只在各自的组里，这里不重复放。
struct ShortcutOverviewGroup: View {
    @ObservedObject private var center = ShortcutCenter.shared
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        let board = center.board()
        let store = center.store
        let pages: [SettingsRootView.Page] = [.general, .selection, .panel, .clipboard, .notes, .shelf, .tools, .health]
        // 核心功能不管有没有设键都列出来；小工具和常驻快捷方式只列设过键的（它们各自的那一行里录）
        let rows: [(SettingsRootView.Page, [(ShortcutCommand, HotKeySpec?)])] = pages.compactMap { p in
            let list = board.commands.filter { $0.page == p }.compactMap { c -> (ShortcutCommand, HotKeySpec?)? in
                let s = store.spec(c)
                return c.kind == .core || s != nil ? (c, s) : nil
            }
            return list.isEmpty ? nil : (p, list)
        }
        SettingsGroup(L("全部快捷键"), footer: L("点一行跳到对应的设置。没设键的小工具和常驻快捷方式，在各自那一行里录制。"), accessory: { NewBadge(id: SettingsFocus.shortcutsOverview) }) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, entry in
                VStack(alignment: .leading, spacing: 0) {
                    Text(entry.0.title).font(.system(size: ZSize.label, weight: .semibold)).tracking(0.3).foregroundStyle(ZapthenStyle.text3)
                        .padding(.horizontal, ZSpace.s4).padding(.top, ZSpace.s3).padding(.bottom, ZSpace.s1)
                    ForEach(Array(entry.1.enumerated()), id: \.element.0.id) { i, pair in
                        let (c, spec) = pair
                        if i > 0 { Rectangle().fill(ZapthenStyle.hairline).frame(height: 0.5).padding(.leading, ZSpace.s4) }
                        Button { jump(c) } label: {
                            SettingsRow(c.title, help: nil) {
                                HStack(spacing: ZSpace.s2) {
                                    if let spec { KeycapRow(display: spec.display) }
                                    else { Text(L("未设置")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text3) }
                                    Image(systemName: "chevron.right").font(.system(size: ZSize.label, weight: .semibold)).foregroundStyle(ZapthenStyle.text3)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .settingsFocus(SettingsFocus.shortcutsOverview)
        .onAppear { center.refreshSystem() }
    }

    private func jump(_ c: ShortcutCommand) {
        SettingsNavigator.shared.go(c.page, focus: c.owner)
        if c.owner == nil { SettingsNavigator.shared.focusRow = ShortcutID.focus(c.id) }
    }
}

// MARK: 小工具的搜索与分类（设置页、窗口共用）

struct ToolSearchField: View {
    @Binding var text: String
    var prompt: String
    var focus: FocusState<Bool>.Binding?
    var body: some View {
        HStack(spacing: ZSpace.s2) {
            Image(systemName: "magnifyingglass").font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3)
            Group {
                if let focus {
                    TextField("", text: $text, prompt: Text(prompt).font(.system(size: ZSize.meta))).focused(focus)
                } else {
                    TextField("", text: $text, prompt: Text(prompt).font(.system(size: ZSize.meta)))
                }
            }
            .textFieldStyle(.plain).font(.system(size: ZSize.meta))
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text3) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, ZSpace.s2).frame(height: 28)
        .background(RoundedRectangle(cornerRadius: ZRadius.control, style: .continuous).fill(ZapthenStyle.controlFill))
        .overlay(RoundedRectangle(cornerRadius: ZRadius.control, style: .continuous).strokeBorder(ZapthenStyle.stroke, lineWidth: 0.5))
    }
}

/// 分类页签：全部 + 各分类，每个带数量。选中的用墨蓝（状态色），其余是中性胶囊。
struct ToolCategoryTabs: View {
    let categories: [ToolCategory]
    let counts: ToolCategoryCounts
    @Binding var selection: ToolCategory?
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        FlowLayout(spacing: ZSpace.s2, lineSpacing: ZSpace.s2) {
            tab(L("全部"), nil)
            ForEach(categories, id: \.self) { tab($0.title, $0) }
        }
    }

    private func tab(_ title: String, _ category: ToolCategory?) -> some View {
        let on = selection == category
        let n = counts.count(category)
        return Button { selection = category } label: {
            HStack(spacing: ZSpace.s1) {
                Text(title).font(.system(size: ZSize.meta, weight: on ? .semibold : .regular))
                Text("\(n)").font(.system(size: ZSize.label).monospacedDigit()).opacity(on ? 0.75 : 0.9)
                    .foregroundStyle(on ? ZapthenStyle.onAccent : ZapthenStyle.text3)
            }
            .padding(.horizontal, ZSpace.s2 + 2).padding(.vertical, ZSpace.s1)
            .foregroundStyle(on ? ZapthenStyle.onAccent : (n == 0 ? ZapthenStyle.text3 : ZapthenStyle.text1))
            .background(Capsule().fill(on ? ZapthenStyle.switchOn : ZapthenStyle.chipFill))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
