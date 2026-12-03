import SwiftUI
import AppKit

// 0.31.0（卡 31）：设置 → 小工具 →「健康」分类：加载「健康提醒」后，页内出现三组：通用 / 喝水 / 久坐。
// 一组里的开关、数值、快捷键放在一起；说明文字一行，长解释进悬停。0.31 只有通知这一种形式，柔光等后面的版本再露出来。

/// 一天里的第几分钟，30 分钟一档的菜单
struct HealthTimeMenu: View {
    let title: String
    @Binding var minute: Int
    var body: some View {
        Menu {
            ForEach(Array(stride(from: 0, through: 24 * 60, by: 30)), id: \.self) { m in
                Button { minute = m } label: { if m == minute { Label(Self.text(m), systemImage: "checkmark") } else { Text(Self.text(m)) } }
            }
        } label: { Text(Self.text(minute)).font(.system(size: ZSize.body).monospacedDigit()) }
        .menuStyle(.borderlessButton).fixedSize()
        .accessibilityLabel(title)
    }

    static func text(_ m: Int) -> String { String(format: "%02d:%02d", m / 60 % 25, m % 60) }
}

/// 0.54.0：「健康提醒」自己的一页，分三栏：提醒 / 时段与记录 / 自动暂停
struct HealthSettingsPage: View {
    @ObservedObject var plugins: ToolPluginsModel
    @ObservedObject private var center: ReminderCenter
    @ObservedObject private var navigator = SettingsNavigator.shared
    @ObservedObject private var lang = LanguageStore.shared
    @State private var tab: HealthSettingsGroups.Part

    init(plugins: ToolPluginsModel, center: ReminderCenter = .shared, tab: HealthSettingsGroups.Part = .reminders) {
        self.plugins = plugins; self.center = center; _tab = State(initialValue: tab)
    }

    var body: some View {
        SettingsScroll(title: L("健康提醒"), subtitle: L("喝水、起来走走、看看远处，到点时提醒你，不打断手上的事。")) {
            if plugins.isEnabled(.health) {
                SettingsTabs(selection: $tab, tabs: [(.reminders, L("提醒")), (.hours, L("时段与记录")), (.pause, L("自动暂停"))])
                HealthSettingsGroups(center: center, part: tab)
            } else {
                SettingsGroup {
                    SettingsRow(L("打开健康提醒"), symbol: "heart") {
                        Toggle("", isOn: Binding(get: { plugins.isEnabled(.health) }, set: { plugins.set(.health, $0) }))
                            .labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
                    }
                }
            }
        }
        .onAppear { follow(navigator.focusRow) }
        .onReceive(navigator.$focusRow) { follow($0) }
    }

    private func follow(_ key: String?) {
        guard let key else { return }
        if key == ToolLifecycle.anchorKey(.health, "autopause") { tab = .pause }
        else if key == ToolLifecycle.anchorKey(.health, "general") { tab = .hours }
        else if key.hasPrefix(ToolLifecycle.anchorKey(.health, "")) { tab = .reminders }
    }
}

struct HealthSettingsGroups: View {
    enum Part: Hashable { case all, reminders, hours, pause }
    @ObservedObject var center: ReminderCenter
    @ObservedObject private var lang = LanguageStore.shared
    @ObservedObject private var auth = OptionalPermissions.shared
    @State private var cleared = false
    /// 0.54.0：每条规则默认只露一行（开关 + 现在的设定），要改才展开
    @State private var open: Set<String> = []
    private let part: Part

    init(center: ReminderCenter = .shared, part: Part = .all) { self.center = center; self.part = part }

    var body: some View {
        let s = center.settings
        if part == .all || part == .reminders {
            style(s)
            ForEach(ReminderKind.allCases.filter { ReminderKindRegistry.shared.spec($0)?.hasSettingsGroup == true }, id: \.rawValue) { rule($0, s).settingsFocus(ToolLifecycle.anchorKey(.health, $0.rawValue)) }
            OffworkGroup(center: center).settingsFocus(ToolLifecycle.anchorKey(.health, "offwork"))
        }
        if part == .all || part == .hours { general(s).settingsFocus(ToolLifecycle.anchorKey(.health, "general")) }
        if part == .all || part == .pause { AutoPauseGroups(center: center).settingsFocus(ToolLifecycle.anchorKey(.health, "autopause")) }
    }

    private func toggle(_ on: Binding<Bool>) -> some View {
        Toggle("", isOn: on).labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
    }

    // MARK: 到点时

    private func style(_ s: HealthSettings) -> some View {
        SettingsGroup(L("到点时")) {
            let snap = center.snapshot
            let line = HealthText.line(snap, paused: snap.pausedReason != nil, now: center.now(), calendar: center.calendar)
            if !line.isEmpty { SettingsRow(line, symbol: "heart") }
            SettingsRow(L("提醒样式"), detail: s.noticeStyle == .pill ? L("回应之前一直在，不抢焦点") : L("几秒后自动消失")) {
                HStack(spacing: ZSpace.s3) {
                    Picker("", selection: Binding(get: { s.noticeStyle }, set: { v in center.modify { $0.noticeStyle = v } })) {
                        Text(L("屏幕上方")).tag(NoticeStyle.pill)
                        Text(L("系统通知")).tag(NoticeStyle.system)
                    }
                    .labelsHidden().pickerStyle(.segmented).fixedSize()
                }
            }
            if s.noticeStyle == .system {
                if center.notificationsDenied, let row = auth.statusRow(.notifications, state: .denied) { AuthStatusRowView(row: row) }
                SettingsRow(L("声音"), detail: s.softSound ? L("提醒时响一下系统通知的提示音") : L("默认不出声")) {
                    Picker("", selection: Binding(get: { s.softSound }, set: { v in center.modify { $0.softSound = v } })) {
                        Text(L("无")).tag(false)
                        Text(L("轻提示音")).tag(true)
                    }
                    .labelsHidden().pickerStyle(.segmented).fixedSize()
                }
            }
        }
    }

    // MARK: 时段与记录

    private func general(_ s: HealthSettings) -> some View {
        SettingsGroup(L("时段与记录"), footer: L("记录只存在这台电脑上，保留 90 天，不进「存到云盘」。")) {
            SettingsRow(L("提醒时段"), detail: L("只在这段时间里提醒")) {
                HStack(spacing: ZSpace.s2) {
                    HealthTimeMenu(title: L("开始"), minute: Binding(get: { s.activeStartMinute }, set: { v in center.modify { $0.activeStartMinute = v } }))
                    Text("–").foregroundStyle(ZapthenStyle.text3)
                    HealthTimeMenu(title: L("结束"), minute: Binding(get: { s.activeEndMinute }, set: { v in center.modify { $0.activeEndMinute = v } }))
                }
            }
            SettingsRow(L("只在工作日"), detail: L("跟随法定节假日与调休")) {
                toggle(Binding(get: { s.workdaysOnly }, set: { v in center.modify { $0.workdaysOnly = v } }))
            }
            SettingsRow(L("夜间静默"), detail: s.quietEnabled ? L("这段时间不提醒") : nil) {
                HStack(spacing: ZSpace.s2) {
                    if s.quietEnabled {
                        HealthTimeMenu(title: L("开始"), minute: Binding(get: { s.quietStartMinute }, set: { v in center.modify { $0.quietStartMinute = v } }))
                        Text("–").foregroundStyle(ZapthenStyle.text3)
                        HealthTimeMenu(title: L("结束"), minute: Binding(get: { s.quietEndMinute }, set: { v in center.modify { $0.quietEndMinute = v } }))
                    }
                    toggle(Binding(get: { s.quietEnabled }, set: { v in center.modify { $0.quietEnabled = v } }))
                }
            }
            SettingsRow(L("面板首页显示「今天」"), detail: nil) {
                toggle(Binding(get: { s.showHomeLine }, set: { v in center.modify { $0.showHomeLine = v } }))
            }
            SettingsRow(L("清除健康记录"), detail: cleared ? L("已清除") : nil) {
                Button(L("清除")) { center.clearHistory(); cleared = true }
            }
        }
    }

    // MARK: 喝水 / 久坐

    func rule(_ kind: ReminderKind, _ s: HealthSettings) -> some View {
        let r = s.rule(kind)
        let spec = ReminderKindRegistry.shared.spec(kind)
        let text = spec?.settingsText ?? SettingsText()
        return SettingsGroup {
            SettingsRow(text.enableTitle(), detail: r.enabled ? Self.summary(r, spec) : text.enableDetail()) {
                HStack(spacing: ZSpace.s3) {
                    if r.enabled {
                        if s.noticeStyle == .pill { Button(L("试一下")) { center.previewStage(kind) } }
                        Button(open.contains(kind.rawValue) ? L("收起") : L("调整")) {
                            withAnimation(.easeOut(duration: 0.15)) { if open.contains(kind.rawValue) { open.remove(kind.rawValue) } else { open.insert(kind.rawValue) } }
                        }
                    }
                    toggle(Binding(get: { r.enabled }, set: { v in center.setRuleEnabled(kind, v) }))
                }
            }
            if r.enabled, part == .all || open.contains(kind.rawValue) {
                SettingsRow(text.intervalLabel()) {
                    Stepper(L("%lld 分钟", r.intervalMinutes), value: Binding(get: { r.intervalMinutes }, set: { v in center.modify { $0.setRule(Self.with($0.rule(kind)) { $0.intervalMinutes = v }) } }),
                            in: ReminderRule.intervalRange, step: 5)
                        .font(.system(size: ZSize.body).monospacedDigit()).fixedSize()
                }
                if spec?.usesGoal == true {
                    SettingsRow(L("每天目标")) {
                        Stepper(L("%lld 杯", r.goal), value: Binding(get: { r.goal }, set: { v in center.modify { $0.setRule(Self.with($0.rule(kind)) { $0.goal = v }) } }),
                                in: ReminderRule.goalRange)
                            .font(.system(size: ZSize.body).monospacedDigit()).fixedSize()
                    }
                }
                if spec?.usesRest == true {
                    SettingsRow(L("离开多久算休息"), detail: L("离开这么久，计时清零，不弹提示")) {
                        Stepper(L("%lld 分钟", r.restMinutes), value: Binding(get: { r.restMinutes }, set: { v in center.modify { $0.setRule(Self.with($0.rule(kind)) { $0.restMinutes = v }) } }),
                                in: ReminderRule.restRange)
                            .font(.system(size: ZSize.body).monospacedDigit()).fixedSize()
                    }
                }
                if spec?.usesBreakSeconds == true {
                    SettingsRow(L("看远处多久")) {
                        Stepper(L("%lld 秒", r.breakSeconds), value: Binding(get: { r.breakSeconds }, set: { v in center.modify { $0.setRule(Self.with($0.rule(kind)) { $0.breakSeconds = v }) } }),
                                in: ReminderRule.breakSecondsRange, step: 5)
                            .font(.system(size: ZSize.body).monospacedDigit()).fixedSize()
                    }
                }
                if let choices = spec?.formChoices, !choices.isEmpty {
                    SettingsRow(L("形式"), detail: r.activeForms.contains(.scrim) ? L("遮罩会盖住屏幕，按 Esc 或点一下就能跳过") : L("柔光只在屏幕边上亮一圈")) {
                        FormPicker(choices: choices, forms: Binding(get: { r.activeForms }, set: { v in center.modify { $0.setRule(Self.with($0.rule(kind)) { $0.forms = v }) } }))
                    }
                }
                if let sc = text.shortcut { ShortcutRecorderRow(id: sc.id, title: sc.title(), detail: sc.action.explain) }
            }
        }
    }

    static func with(_ r: ReminderRule, _ change: (inout ReminderRule) -> Void) -> ReminderRule { var x = r; change(&x); return x }

    /// 规则那一行的说明：现在的设定
    static func summary(_ r: ReminderRule, _ spec: ReminderKindSpec?) -> String {
        var parts = [L("每 %lld 分钟", r.intervalMinutes)]
        if spec?.usesGoal == true { parts.append(L("目标 %lld 杯", r.goal)) }
        if spec?.usesBreakSeconds == true { parts.append(L("看远处 %lld 秒", r.breakSeconds)) }
        return parts.joined(separator: " · ")
    }
}


/// 设置 → 小工具 → 健康 →「自动暂停」：开会、投屏、全屏、专注时所有健康提醒一起安静。逐项开关 + 两份名单
struct AutoPauseGroups: View {
    @ObservedObject var center: ReminderCenter
    @ObservedObject private var auth = OptionalPermissions.shared
    @ObservedObject private var lang = LanguageStore.shared

    /// 每一项：对应的信号、标题、说明
    static let items: [(PauseReason, String, String)] = [
        (.call, LKey("通话中"), LKey("麦克风正在被使用")),
        (.mirror, LKey("正在投屏"), LKey("屏幕在镜像到另一块屏")),
        (.fullscreen, LKey("前台全屏"), LKey("最前面的窗口铺满了屏幕")),
        (.displayAssertion, LKey("在看视频或演示"), LKey("有 App 在阻止屏幕休眠")),
        (.meetingApp, LKey("会议 App 在前台"), LKey("最前面的 App 在下面的名单里")),
        (.focus, LKey("专注时安静"), LKey("系统开着专注模式")),
        (.calendarBusy, LKey("日历有会时"), LKey("日历里此刻有别人参加或带会议链接的日程")),
    ]

    private func toggle(_ on: Binding<Bool>) -> some View {
        Toggle("", isOn: on).labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
    }

    var body: some View {
        let a = center.settings.autoPause
        SettingsGroup(L("自动暂停"), footer: L("判断是否在开会只看这台 Mac 当时的状态，不记录。")) {
            // 0.52.0：提醒正因为某个 App 一直阻止屏幕休眠而暂停时，直接写明是谁，并给一键忽略
            let snap = center.snapshot
            if snap.pausedReason == .displayAssertion, let text = HealthText.reason(snap) {
                SettingsRow(text, detail: nil) {
                    if snap.pauseHolderBundleID != nil { Button(L("忽略这个 App")) { center.ignorePauseHolder() } }
                }
            }
            ForEach(Self.items, id: \.0.rawValue) { kind, title, detail in
                SettingsRow(L(title), detail: L(detail)) {
                    toggle(Binding(get: { a.isOn(kind) }, set: { v in
                        center.modify { $0.autoPause.set(kind, v) }
                        if kind == .focus, v { auth.use(.focus) }
                        if kind == .calendarBusy, v { auth.use(.calendarRead) { _ in CalendarAgendaService.shared.refresh(); TickScheduler.shared.poke() } }
                    }))
                }
            }
            if a.focus, let row = auth.statusRow(.focus) { AuthStatusRowView(row: row) }
            if a.calendarBusy, let row = auth.statusRow(.calendarRead) { AuthStatusRowView(row: row) }
        }
        AppListGroup(title: L("会议 App 名单"), footer: L("这些 App 在最前面时，健康提醒保持安静。聊天兼会议类的 App（平时也用来聊天）要同时开着麦克风才算开会；你自己加的 App 在最前面就算。"), apps: Binding(get: { a.meetingApps }, set: { _ in }),
                     emptyText: L("还没有 App"), onChange: { v in center.modify { $0.autoPause.meetingApps = v } })
        AppListGroup(title: L("忽略这些 App 的防休眠"), footer: L("名单里的 App 阻止屏幕休眠时，不算在看视频或演示。"), apps: Binding(get: { a.ignoredAssertionApps }, set: { _ in }),
                     emptyText: L("还没有 App"), onChange: { v in center.modify { $0.autoPause.ignoredAssertionApps = v } })
    }
}
