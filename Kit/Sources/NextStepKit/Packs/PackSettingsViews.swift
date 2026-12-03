import SwiftUI

// 0.53.0（卡 56）设置里的「趣味与在线小工具」：包列表（图标、名字、一句话、开关、版本、出错状态）、每包设置表单、取目录状态；
// 以及「小工具」窗口里一个包的页面（inputs 表单 + 结果块）。

/// 一组字段的表单。值读 / 写由调用方给（设置页写 PackStore，窗口写输入）
struct PackFieldsForm: View {
    let fields: [PackField]
    let language: String
    let value: (PackField) -> String
    let set: (PackField, String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: ZSpace.s3) {
            ForEach(fields, id: \.id) { f in
                let tf = f.toolField(language: language)
                HStack(alignment: .center, spacing: ZSpace.s3) {
                    Text(tf.label).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                        .frame(width: 128, alignment: .trailing).fixedSize(horizontal: false, vertical: true)
                    control(f, tf)
                    if let s = tf.suffix { Text(s).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2) }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func binding(_ f: PackField) -> Binding<String> { Binding(get: { value(f) }, set: { set(f, $0) }) }

    @ViewBuilder private func control(_ f: PackField, _ tf: ToolField) -> some View {
        switch tf.kind {
        case .number, .text, .roll:
            TextField(tf.placeholder ?? "", text: binding(f)).textFieldStyle(.roundedBorder).frame(width: 190)
                .font(.system(size: ZSize.body, design: .monospaced))
        case .multiline:
            TextField(tf.placeholder ?? "", text: binding(f), axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(3...6).frame(width: 260)
        case .date:
            DatePicker("", selection: Binding(get: { Self.df.date(from: value(f)) ?? Date() }, set: { set(f, Self.df.string(from: $0)) }), displayedComponents: .date)
                .labelsHidden().datePickerStyle(.field).frame(width: 150)
        case .choice(let cs):
            Picker("", selection: binding(f)) { ForEach(cs, id: \.value) { Text($0.label).tag($0.value) } }.labelsHidden().frame(width: 230, alignment: .leading)
        }
    }

    nonisolated(unsafe) private static let df: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f
    }()
}

// MARK: 设置块

struct PackSettingsGroups: View {
    @ObservedObject var module: PackModule
    @ObservedObject private var lang = LanguageStore.shared
    @ObservedObject private var navigator = SettingsNavigator.shared
    @State private var expanded: Set<String> = []

    var body: some View {
        let _ = module.revision
        VStack(alignment: .leading, spacing: ZSpace.s5) {
            SettingsGroup(L("工作档案"), footer: L("只填一次，趣味小工具共用；只留在这台 Mac 上，不上传。下班和午休不填时，用「健康提醒」里设的钟点。")) {
                PackFieldsForm(fields: PackWorkProfileFields.all(), language: Localizer.effectiveLanguage,
                               value: { f in module.store.workProfileInput()[f.id].isEmpty ? f.defaultValue : module.store.workProfileInput()[f.id] },
                               set: { f, v in module.setWorkProfile(key: f.id, value: v == f.defaultValue ? "" : v) })
                    .padding(ZSpace.s4)
            }
            SettingsGroup(L("趣味与在线小工具"), footer: L("新的小工具会自动出现在这里，不用更新 App。你填的设置只留在这台 Mac 上。")) {
                if module.entries.isEmpty {
                    Text(L("还没有可用的小工具。联网后会自动取到。")).font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text2).padding(ZSpace.s4)
                }
                ForEach(module.entries) { e in packRow(e) }
                statusRow
            }
        }
        .onAppear { if let k = navigator.focusRow, let e = module.entries.first(where: { ToolLifecycle.anchorKey(.packs, $0.id) == k }) { expanded.insert(e.id) } }
    }

    private func packRow(_ e: PackModule.Entry) -> some View {
        let m = e.manifest, l = Localizer.effectiveLanguage
        let on = module.isOn(e.id)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: ZSpace.s3) {
                PackIconView(icon: m.icon, size: 28).opacity(on ? 1 : 0.5)
                VStack(alignment: .leading, spacing: 2) {
                    Text(m.name(l)).font(.system(size: ZSize.body)).foregroundStyle(on ? ZapthenStyle.text1 : ZapthenStyle.text2)
                    let sub = m.subtitle.resolve(l)
                    if !sub.isEmpty { Text(sub).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2).lineLimit(1) }
                    if e.tripped != nil {
                        HStack(spacing: ZSpace.s2) {
                            Text(L("这个工具出了点问题，已暂停")).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.marketRed)
                            Button(L("再试一次")) { module.retry(e.id) }.buttonStyle(.plain).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.accent)
                        }
                    }
                }
                Spacer(minLength: ZSpace.s2)
                Text("v\(m.version)").font(.system(size: ZSize.label).monospacedDigit()).foregroundStyle(ZapthenStyle.text3)
                if on, !(m.settings.isEmpty && !m.hasReadout) {
                    Button(expanded.contains(e.id) ? L("收起") : L("设置…")) {
                        withAnimation(.easeOut(duration: 0.15)) { if expanded.contains(e.id) { expanded.remove(e.id) } else { expanded.insert(e.id) } }
                    }
                    .buttonStyle(.plain).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.accent)
                }
                Toggle("", isOn: Binding(get: { module.isOn(e.id) }, set: { module.setOn(e.id, $0) })).labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
            }
            .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s3)
            if on, expanded.contains(e.id) {
                VStack(alignment: .leading, spacing: ZSpace.s3) {
                    if !m.settings.isEmpty {
                        PackFieldsForm(fields: m.settings, language: l, value: { f in module.store.settings(e.id)[f.id] ?? f.defaultValue },
                                       set: { f, v in module.setSetting(e.id, key: f.id, value: v) })
                    }
                    if m.hasReadout {
                        Toggle(L("在菜单下拉里显示读数"), isOn: Binding(get: { module.store.readoutInMenu(e.id) }, set: { module.store.setReadoutInMenu(e.id, $0); module.reload() }))
                            .toggleStyle(.switch).tint(ZapthenStyle.switchOn).font(.system(size: ZSize.meta))
                    }
                }
                .padding(.horizontal, ZSpace.s4).padding(.bottom, ZSpace.s4)
            }
        }
        .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(navigator.focusRow == ToolLifecycle.anchorKey(.packs, e.id) ? ZapthenStyle.selFill : Color.clear))
    }

    private var statusRow: some View {
        HStack(spacing: ZSpace.s3) {
            Text(statusText).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
            Spacer(minLength: ZSpace.s2)
            Button(module.checking ? L("正在检查…") : L("立即检查")) { module.refreshCatalog() }
                .buttonStyle(.plain).font(.system(size: ZSize.meta)).foregroundStyle(module.checking ? ZapthenStyle.text3 : ZapthenStyle.accent).disabled(module.checking)
        }
        .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s3)
    }

    private var statusText: String {
        guard let t = module.lastCheck else { return L("还没有取过目录") }
        let rel = RelativeDateTimeFormatter()
        rel.locale = Locale(identifier: Localizer.effectiveLanguage); rel.unitsStyle = .short
        var s = L("最后一次取目录：%@", rel.localizedString(for: t, relativeTo: module.now()))
        if let r = module.lastReport, !r.ok, r.outcome != .offline { s += " · " + L("这次没通过校验，沿用上一份") }
        return s
    }
}

// MARK: 「小工具」窗口里的一个包

struct PackToolView: View {
    @ObservedObject var module: PackModule
    let id: String
    @ObservedObject private var lang = LanguageStore.shared
    @ObservedObject private var model: PackLiveModel

    init(module: PackModule, id: String) {
        self.module = module; self.id = id
        self.model = module.formModel(id)
    }

    var body: some View {
        let _ = module.revision
        if let e = module.entry(id) {
            let l = Localizer.effectiveLanguage
            ScrollView {
                VStack(alignment: .leading, spacing: ZSpace.s4) {
                    HStack(spacing: ZSpace.s2) {
                        PackIconView(icon: e.manifest.icon, size: 26)
                        Text(e.manifest.name(l)).font(.system(size: ZSize.row, weight: .semibold))
                        Spacer(minLength: 0)
                        if e.manifest.surfaces.contains("share") {
                            Button { module.share(id, save: NSEvent.modifierFlags.contains(.option)) } label: { Label(L("分享"), systemImage: "square.and.arrow.up").font(.system(size: ZSize.meta)) }
                                .buttonStyle(.plain).foregroundStyle(ZapthenStyle.accent)
                        }
                    }
                    if !e.manifest.settings.isEmpty {
                        PackFieldsForm(fields: e.manifest.settings, language: l, value: { f in module.store.settings(id)[f.id] ?? f.defaultValue },
                                       set: { f, v in module.setSetting(id, key: f.id, value: v) })
                    }
                    if !e.manifest.inputs.isEmpty {
                        PackFieldsForm(fields: e.manifest.inputs, language: l, value: { f in model.inputs[f.id] ?? f.defaultValue }, set: { f, v in module.setInput(id, key: f.id, value: v) })
                    }
                    if let r = model.render {
                        PackBlocksView(blocks: r.blocks, onAction: { module.handleActionForm(id, $0) })
                            .padding(ZSpace.s4)
                            .background(RoundedRectangle(cornerRadius: ZRadius.group, style: .continuous).fill(ZapthenStyle.selFill))
                    }
                    if let f = model.flash { Text(f).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2) }
                }
                .padding(ZSpace.s5)
            }
            .onAppear { module.formAppeared(id) }
            .onDisappear { module.formGone(id) }
        }
    }
}

extension PackModule {
    /// 窗口里的块动作（复制 / 再来一次 / 去设置）
    func handleActionForm(_ id: String, _ b: PackBlock) {
        switch b.action {
        case .copy:
            copyText(b.payload.isEmpty ? b.text : b.payload)
            formModel(id).showFlash(L("已复制"))
        case .tap: break
        case .call: runAction(id, b.name, model: formModel(id))
        case .reroll: refreshForm(id, event: "reroll")
        case .openSettings: ToolSettingsRoute.open(.packs, via: .window, anchor: id)
        }
    }
}

/// 工作档案的表单字段（宿主定义，所有包共用）
enum PackWorkProfileFields {
    static func all() -> [PackField] {
        func f(_ id: String, _ kind: String, _ label: String, def: String = "", ph: String? = nil, choices: [[String: Any]]? = nil) -> PackField {
            var d: [String: Any] = ["id": id, "kind": kind, "label": label, "default": def]
            if let ph { d["placeholder"] = ph }
            if let choices { d["choices"] = choices }
            return PackField(json: d)!
        }
        return [
            f("monthlySalary", "number", L("月薪"), ph: L("税前或税后都行，和你的习惯一致")),
            f("hourlyWage", "number", L("或时薪"), ph: L("没填月薪时才用")),
            f("workdaysPerMonth", "number", L("每月计薪天数"), def: "21.75"),
            f("startTime", "time", L("上班时间"), def: "09:00"),
            f("endTime", "time", L("下班时间"), ph: L("留空：用「健康提醒」里设的下班时间，没设就是 18:00")),
            f("lunch", "choice", L("午休"), def: "yes", choices: [["value": "yes", "label": L("扣除（按「健康提醒」里的午休，没设就是 12:00–13:00）")], ["value": "no", "label": L("不扣除")]]),
            f("currency", "text", L("币种符号"), def: "\u{00A5}"),
        ]
    }
}
