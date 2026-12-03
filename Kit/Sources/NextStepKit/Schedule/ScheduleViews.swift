import SwiftUI

// 0.37.0（卡 37）：设置里「倒数日」「下一场会」两组，和健康提醒里「下班 / 午休」一组的界面。
// 一个功能的开关、选项放同一组；说明文字最多一行。

private func zToggle(_ on: Binding<Bool>) -> some View {
    Toggle("", isOn: on).labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
}

/// 形式选择：通知 / 柔光 / 遮罩，可多选，至少留一个
struct FormPicker: View {
    let choices: [NudgeForm]
    @Binding var forms: [NudgeForm]
    var body: some View {
        HStack(spacing: ZSpace.s2) {
            ForEach(choices, id: \.self) { f in
                Toggle(f.title, isOn: Binding(get: { forms.contains(f) }, set: { on in
                    var next = forms.filter { $0 != f }
                    if on { next.append(f) }
                    if !next.isEmpty { forms = NudgeForm.allCases.filter { next.contains($0) } }
                }))
                .toggleStyle(.button).controlSize(.small).tint(ZapthenStyle.switchOn)
            }
        }
    }
}

/// 设置 → 小工具 → 健康 →「下班 / 午休」
struct OffworkGroup: View {
    @ObservedObject var center: ReminderCenter
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        SettingsGroup(L("下班 / 午休"), footer: L("勾上「只在工作日」后，周五照常提醒，调休上班的周末也提醒，法定假日不提醒。")) {
            ForEach([ReminderKind.lunch, .offwork], id: \.rawValue) { row($0) }
        }
    }

    private func row(_ kind: ReminderKind) -> some View {
        let r = center.settings.rule(kind)
        let title = kind == .offwork ? L("下班提醒") : L("午休提醒")
        return VStack(spacing: 0) {
            SettingsRow(title, detail: L("到点提醒一次")) {
                HStack(spacing: ZSpace.s2) {
                    if r.enabled { HealthTimeMenu(title: title, minute: Binding(get: { r.clockMinute }, set: { v in center.modify { $0.setRule(HealthSettingsGroups.with($0.rule(kind)) { $0.clockMinute = min(v, 24 * 60 - 1) }) } })) }
                    zToggle(Binding(get: { r.enabled }, set: { v in center.setRuleEnabled(kind, v) }))
                }
            }
            if r.enabled {
                SettingsRow(L("只在工作日"), detail: L("跟随法定节假日与调休")) {
                    zToggle(Binding(get: { r.workdaysOnly }, set: { v in center.modify { $0.setRule(HealthSettingsGroups.with($0.rule(kind)) { $0.workdaysOnly = v }) } }))
                }
                .padding(.leading, ZSpace.s4)
            }
        }
    }
}

/// 设置 → 小工具 →「下一场会」
struct MeetingSettingsGroup: View {
    @ObservedObject var center: ReminderCenter
    @ObservedObject var agenda: CalendarAgendaService
    @ObservedObject private var auth = OptionalPermissions.shared
    @ObservedObject private var lang = LanguageStore.shared

    init(center: ReminderCenter = .shared, agenda: CalendarAgendaService = .shared) { self.center = center; self.agenda = agenda }

    var body: some View {
        let r = center.settings.rule(.meeting)
        SettingsGroup(L("下一场会"), footer: L("日程标题只在这台 Mac 上显示，不保存也不上传。")) {
            if let row = auth.statusRow(.calendarRead) { AuthStatusRowView(row: row) }
            SettingsRow(L("会前提醒"), detail: L("开会前来一条安静的通知")) {
                HStack(spacing: ZSpace.s2) {
                    if r.enabled {
                        Stepper(L("提前 %lld 分钟", r.intervalMinutes), value: Binding(get: { r.intervalMinutes }, set: { v in center.modify { $0.setRule(HealthSettingsGroups.with($0.rule(.meeting)) { $0.intervalMinutes = v }) } }), in: 1...30)
                            .font(.system(size: ZSize.body).monospacedDigit()).fixedSize()
                    }
                    zToggle(Binding(get: { r.enabled }, set: { v in center.setRuleEnabled(.meeting, v) }))
                }
            }
            SettingsRow(L("日历有会时安静"), detail: L("在「健康」里的「自动暂停」中打开")) {
                Button(L("去看看")) { SettingsNavigator.shared.open(.tools, focus: ToolPlugin.health.rawValue) }
            }
        }
    }
}

/// 设置 → 小工具 →「倒数日」：列表（预置项可删）+ 添加
struct CountdownSettingsGroup: View {
    @ObservedObject var center: ReminderCenter
    @ObservedObject var countdown: CountdownCenter
    @ObservedObject private var lang = LanguageStore.shared
    @State private var name = ""
    @State private var date = Date()
    @State private var yearly = false

    init(center: ReminderCenter = .shared, countdown: CountdownCenter = .shared, name: String = "", yearly: Bool = false) {
        self.center = center; self.countdown = countdown
        _name = State(initialValue: name); _yearly = State(initialValue: yearly)
    }

    var body: some View {
        let rule = center.settings.rule(.countdown)
        SettingsGroup(L("倒数日"), footer: L("倒数日只存在这台电脑上。")) {
            ForEach(countdown.results(), id: \.id) { r in
                SettingsRow(r.name, detail: Fmt.ymd(r.date, .current) + " · " + (r.days > 0 ? L("还有 %lld 天", r.days) : (r.days == 0 ? L("今天") : L("已过 %lld 天", -r.days)))) {
                    Button(role: .destructive) { countdown.remove(id: r.id) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless).accessibilityLabel(L("删除"))
                }
            }
            if countdown.results().isEmpty { SettingsRow(L("还没有倒数日"), detail: L("在下面添加一个")) { EmptyView() } }
            SettingsRow(L("添加"), detail: nil) {
                HStack(spacing: ZSpace.s2) {
                    TextField(L("名字"), text: $name).textFieldStyle(.roundedBorder).frame(width: 110)
                    DatePicker("", selection: $date, displayedComponents: .date).labelsHidden().fixedSize()
                    Toggle(L("每年"), isOn: $yearly).toggleStyle(.checkbox)
                    Button(L("添加")) { countdown.add(name: name, date: date, yearly: yearly); name = "" }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            if !countdown.missingPresets.isEmpty {
                SettingsRow(L("恢复内置项"), detail: nil) {
                    Menu(L("选择…")) {
                        ForEach(countdown.missingPresets, id: \.rawValue) { p in Button(Self.presetName(p)) { countdown.addPreset(p) } }
                    }.fixedSize()
                }
            }
            SettingsRow(L("到那天提醒我"), detail: L("当天上午来一条安静的通知")) {
                zToggle(Binding(get: { rule.enabled }, set: { v in center.setRuleEnabled(.countdown, v) }))
            }
        }
    }

    static func presetName(_ p: CountdownPreset) -> String {
        switch p {
        case .nextHoliday: L("下一个法定假日")
        case .springFestival: L("春节")
        case .yearEnd: L("年底")
        case .thisFriday: L("本周五")
        }
    }
}
