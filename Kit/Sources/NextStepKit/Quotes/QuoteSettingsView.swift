import SwiftUI

// 0.38.0（卡 38）设置 → 小工具 → 行情：自选（拖序、删、勾「进下拉」）、显示（涨跌色、计价货币）、到价规则。
// 页底一行灰字是唯一的免责声明（不在面板结果行里重复）。

struct QuoteSettingsGroups: View {
    @ObservedObject private var settings = QuoteSettings.shared
    @ObservedObject private var lang = LanguageStore.shared
    @ObservedObject private var auth = OptionalPermissions.shared
    /// 0.56.0：「行情」页分栏；`.all` = 不分栏
    enum Part: Hashable { case all, watch, display, alert }
    let service: QuoteService
    private let part: Part
    @State private var version = 0
    @State private var alertCode = ""
    @State private var alertPrice = ""

    init(service: QuoteService = .shared, part: Part = .all) { self.service = service; self.part = part }

    private func toggle(_ on: Binding<Bool>) -> some View {
        Toggle("", isOn: on).labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
    }

    var body: some View {
        let _ = version
        let items = service.watch.load()
        if part == .all || part == .watch { watchGroup(items).settingsFocus(ToolLifecycle.anchorKey(.quotes, "watch")) }
        if part == .all || part == .display { displayGroup.settingsFocus(ToolLifecycle.anchorKey(.quotes, "display")) }
        if part == .all || part == .alert { alertGroup(items).settingsFocus(ToolLifecycle.anchorKey(.quotes, "alert")) }
    }

    // MARK: 自选

    private func watchGroup(_ items: [WatchItem]) -> some View {
        let menuCount = items.filter { $0.inMenu == true }.count
        return SettingsGroup(L("自选"), footer: items.isEmpty ? nil : L("拖动调整顺序；勾上的最多 5 个，会出现在菜单栏下拉里。")) {
            if items.isEmpty {
                SettingsRow(L("还没有自选"), detail: L("在面板里打「btc」「茅台」，回车加入")) { EmptyView() }
            }
            ForEach(items) { item in
                let ref = item.ref
                SettingsRow(ref.map { item.note ?? service.displayName($0) } ?? item.code, detail: ref.map { $0.shortCode + " · " + QuoteFormat.marketName($0.market) }) {
                    HStack(spacing: ZSpace.s3) {
                        Text(L("进下拉")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                        toggle(Binding(get: { item.inMenu == true }, set: { v in
                            service.watch.update { l in if let i = l.firstIndex(where: { $0.id == item.id }) { l[i].inMenu = v } }; version += 1
                        })).disabled(item.inMenu != true && menuCount >= 5)
                        Button(role: .destructive) { if let r = ref { service.remove(r) }; version += 1 } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).help(L("移出自选"))
                    }
                }
                .draggable(item.id)
                .dropDestination(for: String.self) { ids, _ in
                    guard let from = ids.first else { return false }
                    service.watch.update { l in
                        guard let a = l.firstIndex(where: { $0.id == from }), let b = l.firstIndex(where: { $0.id == item.id }), a != b else { return }
                        l.insert(l.remove(at: a), at: b)
                    }
                    version += 1
                    return true
                }
            }
        }
    }

    // MARK: 显示

    private var displayGroup: some View {
        SettingsGroup(L("显示")) {
            SettingsRow(L("涨跌颜色")) {
                Picker("", selection: Binding(get: { settings.colorScheme }, set: { settings.colorScheme = $0 })) {
                    Text(L("跟随系统地区")).tag(QuoteColorScheme.auto)
                    Text(L("红涨绿跌")).tag(QuoteColorScheme.redUp)
                    Text(L("绿涨红跌")).tag(QuoteColorScheme.greenUp)
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
            SettingsRow(L("币的计价"), detail: ToolPluginStore().isEnabled(.fx) ? nil : L("显示人民币需要先加载「汇率换算」")) {
                Picker("", selection: Binding(get: { settings.cryptoCurrency }, set: { settings.cryptoCurrency = $0 })) {
                    Text("USDT").tag(QuoteCryptoCurrency.usdt)
                    Text(L("人民币（约）")).tag(QuoteCryptoCurrency.cny)
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
            }
        }
    }

    // MARK: 到价提醒

    private func ruleTitle(_ r: AlertRule) -> String {
        guard let ref = r.ref else { return r.code }
        let name = service.displayName(ref), lv = QuoteFormat.level(r.level)
        switch r.direction {
        case "up": return L("%@ 涨到 %@", name, lv)
        case "down": return L("%@ 跌到 %@", name, lv)
        default: return L("%@ 到 %@", name, lv)
        }
    }

    private func alertGroup(_ items: [WatchItem]) -> some View {
        let rules = service.alerts.load()
        let refs = items.compactMap(\.ref)
        return SettingsGroup(L("到价提醒"), footer: L("行情来自公开数据源，可能有延迟，仅供参考，不构成投资建议")) {
            if auth.state(.notifications) == .denied, let row = auth.statusRow(.notifications, state: .denied) { AuthStatusRowView(row: row) }
            ForEach(rules) { r in
                SettingsRow(ruleTitle(r), detail: r.armed ? L("到价时来一条通知") : L("已响过，打开后重新生效")) {
                    HStack(spacing: ZSpace.s3) {
                        toggle(Binding(get: { r.armed }, set: { v in
                            if v { service.rearm(r.id) } else { service.alerts.update { l in if let i = l.firstIndex(where: { $0.id == r.id }) { l[i].armed = false } } }
                            version += 1
                        }))
                        Button(role: .destructive) { service.alerts.update { $0.removeAll { $0.id == r.id } }; version += 1 } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                    }
                }
            }
            if !refs.isEmpty {
                SettingsRow(L("添加提醒")) {
                    HStack(spacing: ZSpace.s2) {
                        Picker("", selection: Binding(get: { alertCode.isEmpty ? refs[0].id : alertCode }, set: { alertCode = $0 })) {
                            ForEach(refs, id: \.id) { Text(service.displayName($0)).tag($0.id) }
                        }
                        .labelsHidden().pickerStyle(.menu).fixedSize()
                        TextField(L("目标价"), text: $alertPrice).textFieldStyle(.roundedBorder).frame(width: 84).multilineTextAlignment(.trailing)
                        Button { addAlert(refs) } label: { Image(systemName: "plus") }
                            .disabled(Double(alertPrice.replacingOccurrences(of: ",", with: "")) == nil).help(L("添加提醒"))
                    }
                }
            }
        }
    }

    private func addAlert(_ refs: [QuoteRef]) {
        let id = alertCode.isEmpty ? refs[0].id : alertCode
        guard let ref = refs.first(where: { $0.id == id }), let level = Double(alertPrice.replacingOccurrences(of: ",", with: "")) else { return }
        service.addAlert(ref, level: level, currentPrice: service.cached(ref)?.quote.price)
        OptionalPermissions.shared.use(.notifications)
        alertPrice = ""
        version += 1
        TickScheduler.shared.poke()
    }
}
