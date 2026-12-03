import SwiftUI

// 0.44.0（卡 46）设置 → 小工具 → 网络：关注的域名（加、删、上次检查的结果）、公共 DNS 两家、是否显示内网 IP。
// 查询来源的名字只写在隐私页和关于页，这里除了两个公共 DNS 的选项（要选就得有名字）不提。

struct NetSettingsRows: View {
    @ObservedObject private var settings: NetSettings
    @ObservedObject private var lang = LanguageStore.shared
    private let module: NetModule
    @State private var text = ""
    @State private var version = 0
    @State private var invalid = false

    private let clock: () -> Date
    init(module: NetModule = .shared, settings: NetSettings = .shared, clock: @escaping () -> Date = { Date() }) { self.module = module; self.settings = settings; self.clock = clock }

    private func toggle(_ on: Binding<Bool>) -> some View {
        Toggle("", isOn: on).labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
    }

    var body: some View {
        let _ = version
        let list = module.watch.load()
        VStack(spacing: 0) {
            ForEach(list) { w in
                SettingsRow(w.name, detail: Self.detail(w, now: clock())) {
                    Button(role: .destructive) { module.removeWatch(w.name); version += 1 } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless).help(L("取消关注"))
                }
            }
            SettingsRow(L("关注的域名"), detail: invalid ? L("这不像一个域名") : L("每天检查一次到期日和证书，剩 30、7、1 天各提醒一次")) {
                HStack(spacing: ZSpace.s2) {
                    TextField("example.com", text: $text).textFieldStyle(.roundedBorder).frame(width: 150)
                        .onSubmit { add() }
                    Button { add() } label: { Image(systemName: "plus") }.disabled(text.trimmingCharacters(in: .whitespaces).isEmpty).help(L("添加"))
                }
            }
            SettingsRow(L("国内公共 DNS"), detail: L("「dns」口令里对照本机用")) {
                Picker("", selection: Binding(get: { settings.domesticDoH }, set: { settings.domesticDoH = $0 })) {
                    ForEach(PublicDoH.allCases.filter(\.isDomestic), id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
            SettingsRow(L("国外公共 DNS")) {
                Picker("", selection: Binding(get: { settings.foreignDoH }, set: { settings.foreignDoH = $0 })) {
                    ForEach(PublicDoH.allCases.filter { !$0.isDomestic }, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
            SettingsRow(L("「我的 IP」里显示内网 IP")) {
                toggle(Binding(get: { settings.showLocalIPs }, set: { settings.showLocalIPs = $0 }))
            }
        }
        .padding(.leading, ZSpace.s4)
    }

    private func add() {
        let ok = module.addWatch(text)
        invalid = !ok && NetHost.domain(text) == nil
        if ok { text = "" }
        version += 1
    }

    static func detail(_ w: WatchedDomain, now: Date) -> String {
        var parts: [String] = []
        if let e = w.expires { parts.append(L("域名 %@", NetRows.daysText(NetDates.daysLeft(until: e, now: now)))) }
        if let c = w.certExpires { parts.append(L("证书 %@", NetRows.daysText(NetDates.daysLeft(until: c, now: now)))) }
        return parts.isEmpty ? L("还没检查") : parts.joined(separator: " · ")
    }
}

extension SettingsBlockRegistry {
    /// 0.44.0：网络小工具开着时就地展开的设置
    func registerNetPack() {
        register(SettingsBlock(plugin: .network) { NetSettingsRows() })
    }
}
