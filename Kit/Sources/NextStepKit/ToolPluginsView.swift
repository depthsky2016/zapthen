import SwiftUI

// 0.20.0 追加：小工具默认全部不加载；0.25.0 起设置里有独立的「小工具」页（ToolsSettingsPage），这里留页里用到的零件。
// 开始卡里的一步「挑几个常用的小工具」也用同一个模型，默认全不勾，可以直接跳过。

/// 0.24.0 网页快开：内置站点可以单个关掉，自己加的可以删；加一条要填关键词、名字、含 {q} 的网址。
/// 0.25.0：网页快开开着时，这些行就地展开在它自己那一行下面
struct WebShortcutRows: View {
    @State private var all = WebShortcutStore().all
    @State private var disabled = WebShortcutStore().disabledBuiltins
    @State private var keyword = ""
    @State private var name = ""
    @State private var template = ""
    @State private var problem: String?
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        VStack(spacing: 0) {
            ForEach(all) { s in
                SettingsRow(s.displayName, symbol: "safari") {
                    Keycap(text: s.keyword)
                    Text(URL(string: s.template.replacingOccurrences(of: "{q}", with: "x"))?.host ?? "").font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text3).lineLimit(1)
                    if s.builtin {
                        Toggle("", isOn: Binding(get: { !disabled.contains(s.keyword) }, set: { on in
                            WebShortcutStore().setBuiltin(s.keyword, enabled: on); disabled = WebShortcutStore().disabledBuiltins
                        })).labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
                    } else {
                        Button(L("删除")) { WebShortcutStore().remove(keyword: s.keyword); all = WebShortcutStore().all }
                    }
                }
                .padding(.leading, ZSpace.s4)
                Rectangle().fill(ZapthenStyle.hairline).frame(height: 0.5).padding(.leading, ZSpace.s8)
            }
            VStack(alignment: .leading, spacing: ZSpace.s2) {
                HStack(spacing: ZSpace.s2) {
                    TextField("", text: $keyword, prompt: Text(L("关键词"))).textFieldStyle(.roundedBorder).frame(width: 90)
                    TextField("", text: $name, prompt: Text(L("名字"))).textFieldStyle(.roundedBorder).frame(width: 120)
                    TextField("", text: $template, prompt: Text(verbatim: "https://example.com/search?q={q}")).textFieldStyle(.roundedBorder)
                    Button(L("添加")) { add() }
                }
                if let problem { Text(problem).font(.system(size: ZSize.label)).foregroundStyle(Color.red.opacity(0.85)) }
            }
            .padding(.horizontal, ZSpace.s3).padding(.vertical, ZSpace.s2).padding(.leading, ZSpace.s4)
        }
    }

    private func add() {
        let p = WebShortcutStore().add(WebShortcut(keyword: keyword, name: name, template: template))
        switch p {
        case nil: problem = nil; keyword = ""; name = ""; template = ""; all = WebShortcutStore().all
        case .keyword?: problem = L("关键词要 1～12 个字符，不能有空格")
        case .name?: problem = L("给它起个名字")
        case .url?: problem = L("网址要以 http:// 或 https:// 开头")
        case .noPlaceholder?: problem = L("网址里要有 {q}，代表查询词的位置")
        case .duplicate?: problem = L("这个关键词已经用过了")
        }
    }
}

/// 开始卡里的「挑几个常用的小工具」：十个日常工具做成可点的胶囊，默认全不选，随点随生效
struct OnboardingToolsPicker: View {
    @ObservedObject var plugins: ToolPluginsModel
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: ZSpace.s2) {
            Text(L("挑几个常用的小工具（可以跳过，之后在设置的「小工具」页里也能加）")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
            // 0.28.0：按分类分开摆（计算 / 日期时间），和设置「小工具」页、小工具窗口同一份分类
            ForEach(ToolCategory.allCases.filter { c in ToolPlugin.daily.contains { $0.category == c } }, id: \.self) { c in
                VStack(alignment: .leading, spacing: ZSpace.s1) {
                    Text(c.title).font(.system(size: ZSize.label, weight: .semibold)).foregroundStyle(ZapthenStyle.text3)
                    FlowLayout(spacing: ZSpace.s2, lineSpacing: ZSpace.s2) {
                        ForEach(ToolPlugin.daily.filter { $0.category == c }, id: \.self) { p in
                            let on = plugins.isEnabled(p)
                            Button { plugins.set(p, !on) } label: {
                                Label(p.title, systemImage: on ? "checkmark" : p.symbol).font(.system(size: ZSize.meta))
                                    .padding(.horizontal, ZSpace.s2).padding(.vertical, ZSpace.s1)
                                    .foregroundStyle(on ? Color.white : Color.primary)
                                    .background(Capsule().fill(on ? ZapthenStyle.switchOn : ZapthenStyle.chipFill))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}

/// 0.23.0 A10：汇率结果下面附几个常用币种，这里挑（最多 6 个，前 3 个会出现在面板结果下面）。0.25.0：汇率开着时就地展开在它下面
struct FXCommonCurrenciesRow: View {
    @State private var codes = FXCommonStore().codes
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        SettingsRow(L("常用币种"), symbol: "dollarsign.circle", detail: codes.joined(separator: " · "),
                    help: L("打「100 美元」时，结果下面会多列几个常用币种（最多 3 个出现在面板里，窗口里看得到全部）。")) {
            Menu {
                ForEach(FXCommonStore.allCodes, id: \.self) { c in
                    Button {
                        FXCommonStore().toggle(c)
                        codes = FXCommonStore().codes
                    } label: {
                        if codes.contains(c) { Label(FXCommonStore.label(c, chinese: Localizer.effectiveLanguage.hasPrefix("zh")), systemImage: "checkmark") }
                        else { Text(FXCommonStore.label(c, chinese: Localizer.effectiveLanguage.hasPrefix("zh"))) }
                    }
                }
                Divider()
                Button(L("恢复默认")) { FXCommonStore().reset(); codes = FXCommonStore().codes }
            } label: { Text(L("选择…")) }
            .menuStyle(.borderlessButton).fixedSize()
        }
        .padding(.leading, ZSpace.s4)
    }
}

/// 0.23.0 A3：算过的结果记在本机，面板空输入时列「最近算过」；可关可清空
struct ToolHistoryGroup: View {
    @State private var on = ToolHistoryStore().isEnabled
    @State private var cleared: String?
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        SettingsGroup(footer: L("默认都不加载，用到再开；关掉的工具不会联网。")) {
            SettingsRow(L("记下算过的结果"), symbol: "clock.arrow.circlepath", detail: L("面板里什么都不打时，列出最近算过的几条，回车就能复制。"),
                        help: L("只存在这台电脑上，不上传。关掉之后不再记新的，已有的保留到你清空。")) {
                Toggle("", isOn: Binding(get: { on }, set: { v in
                    on = v
                    ToolHistoryStore().isEnabled = v
                    Telemetry.shared.track(.settingChange(field: .toolHistory, value: v ? "on" : "off"))
                })).labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
            }
            SettingsRow(L("清空"), symbol: "trash", detail: cleared) {
                HStack(spacing: ZSpace.s2) {
                    Button(L("清空历史")) { ToolHistoryStore().clearHistory(); cleared = L("历史已清空") }
                    Button(L("清空常用")) { ToolHistoryStore().clearFavorites(); cleared = L("常用已清空") }
                }
            }
        }
    }
}
