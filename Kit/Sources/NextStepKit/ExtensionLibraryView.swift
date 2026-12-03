import SwiftUI

/// 扩展库的状态：先显示内置 + 本地缓存的清单，打开时后台联网刷新一次，刷到就换上新的。
@MainActor
public final class ExtensionLibraryModel: ObservableObject {
    @Published public var catalog: ExtensionCatalog
    @Published public var refreshing = false
    @Published public var refreshed = false
    private let store: ExtensionCatalogStore

    public init(store: ExtensionCatalogStore = ExtensionCatalogStore(), catalog: ExtensionCatalog? = nil) {
        self.store = store
        self.catalog = (catalog ?? store.current()).withBuiltinActions()
    }

    public func refresh() async {
        refreshing = true
        defer { refreshing = false }
        if let fresh = await store.refresh() {
            catalog = fresh.withBuiltinActions()
            refreshed = true
        }
    }
}

/// 「选中文字」页「添加更多动作…」弹出的页：搜索框 + 分类 + 卡片网格。点「添加」就加成一个自定义动作，已添加的不再重复。
/// 0.25.0：原来「扩展」页的下半部分，上半部分的小工具搬到了「小工具」页。
struct ExtensionLibrarySheet: View {
    @ObservedObject var model: ActionsSettingsModel
    @StateObject var library: ExtensionLibraryModel
    var permissions: PermissionsModel?
    var custom: () -> Void
    var done: () -> Void
    @ObservedObject private var lang = LanguageStore.shared

    init(model: ActionsSettingsModel, library: ExtensionLibraryModel, permissions: PermissionsModel? = nil, custom: @escaping () -> Void = {}, done: @escaping () -> Void = {}) {
        self.model = model
        _library = StateObject(wrappedValue: library)
        self.permissions = permissions
        self.custom = custom
        self.done = done
    }

    var body: some View {
        VStack(spacing: 0) {
            ExtensionLibraryContent(model: model, catalog: library.catalog, refreshing: library.refreshing, permissions: permissions, custom: custom)
                .task { await library.refresh() }
            Divider()
            HStack {
                Spacer()
                Button(L("完成"), action: done).keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, ZSpace.s5).padding(.vertical, ZSpace.s3)
        }
        .frame(width: 660, height: 580)
    }
}

/// 分类选择：热门 / 全部 / 某一类
enum LibraryTab: Hashable {
    case featured, all, category(String)
}

/// 页面主体（离屏渲染也用它，可直接指定初始分类与搜索词）
struct ExtensionLibraryContent: View {
    @ObservedObject var model: ActionsSettingsModel
    let catalog: ExtensionCatalog
    var refreshing = false
    /// 「记到备忘录」卡片的连接状态从这里读；不给就不显示连接按钮（单测 / 离屏渲染）
    @ObservedObject var permissions: PermissionsModel
    private let showsConnection: Bool
    var custom: () -> Void = {}
    @State var tab: LibraryTab = .featured
    @State var query = ""
    /// 正在填参数的预设（带参数的预设点「添加」先弹表单）
    @State private var configuring: ExtensionPreset?
    @ObservedObject private var lang = LanguageStore.shared

    init(model: ActionsSettingsModel, catalog: ExtensionCatalog, refreshing: Bool = false, tab: LibraryTab = .featured, query: String = "",
         permissions: PermissionsModel? = nil, custom: @escaping () -> Void = {}) {
        self.model = model; self.catalog = catalog; self.refreshing = refreshing; self.custom = custom
        self.permissions = permissions ?? PermissionsModel(autoRefresh: false)
        self.showsConnection = permissions != nil
        _tab = State(initialValue: tab); _query = State(initialValue: query)
    }

    private func connection(for p: ExtensionPreset) -> CardConnection? {
        guard p.builtinAction == .notes, showsConnection, model.isAdded(p) else { return nil }
        switch permissions.system.notes {
        case .connected: return nil
        case .notConnected:
            let busy = permissions.notesConnecting
            return CardConnection(title: busy ? L("正在连接…") : L("连接"),
                                  help: L("点一下，系统会问你是否允许 Zapthen 控制备忘录。允许后，「记到备忘录」才能直接写入。"), busy: busy) {
                permissions.connectNotes()
            }
        case .denied:
            return CardConnection(title: L("去设置"),
                                  help: L("到 系统设置 → 隐私与安全性 → 自动化，打开 Zapthen 下的「备忘录」，再回到这里。"), busy: false) { permissions.openNotesSettings() }
        }
    }

    private var addedCount: Int { catalog.items.filter { model.isAdded($0) }.count }
    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    private var shown: [ExtensionPreset] {
        if searching { return catalog.search(query) }
        switch tab {
        case .featured: return catalog.featuredItems.isEmpty ? catalog.items : catalog.featuredItems
        case .all: return catalog.items
        case .category(let c): return catalog.items.filter { $0.category == c }
        }
    }


    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ZSpace.s4) {
                HStack(alignment: .bottom) {
                    PageTitle(title: L("挑选更多动作"),
                              subtitle: L("共 %lld 个动作可选，已添加 %lld 个。点「添加」就会出现在小条上的动作列表末尾。", catalog.items.count, addedCount))
                    Spacer(minLength: 8)
                    if refreshing { ProgressView().controlSize(.small).padding(.bottom, ZSpace.s2) }
                }
                LibrarySearchField(text: $query, prompt: L("搜索 %lld 个动作：名称、拼音、用途", catalog.items.count))
                if !searching {
                    FlowLayout(spacing: ZSpace.s2, lineSpacing: ZSpace.s2) {
                        if !catalog.featuredItems.isEmpty {
                            LibraryChip(title: L("热门"), count: catalog.featuredItems.count, symbol: "flame.fill", selected: tab == .featured) { tab = .featured }
                        }
                        LibraryChip(title: L("全部"), count: catalog.items.count, symbol: "square.grid.2x2.fill", selected: tab == .all) { tab = .all }
                        ForEach(catalog.categories, id: \.self) { c in
                            LibraryChip(title: L(c), count: catalog.items.filter { $0.category == c }.count, symbol: nil, selected: tab == .category(c)) { tab = .category(c) }
                        }
                    }
                } else {
                    Text(L("%lld 个结果", shown.count)).font(.system(size: ZSize.meta, weight: .semibold)).foregroundStyle(ZapthenStyle.text2)
                }

                if shown.isEmpty {
                    LibraryEmpty(query: query, custom: custom)
                } else if tab == .all && !searching {
                    ForEach(catalog.grouped, id: \.category) { group in
                        VStack(alignment: .leading, spacing: ZSpace.s2) {
                            Text(L(group.category)).font(.system(size: ZSize.meta, weight: .semibold)).foregroundStyle(ZapthenStyle.text2).padding(.horizontal, 2)
                            grid(group.items)
                        }
                    }
                } else {
                    grid(shown)
                }

                Button(action: custom) {
                    Label(L("没找到想要的？自己填一个网址模板或 AI 指令"), systemImage: "plus")
                        .font(.system(size: ZSize.meta, weight: .medium)).foregroundStyle(ZapthenStyle.text2)
                }
                .buttonStyle(.plain).padding(.top, ZSpace.s1).padding(.horizontal, 2)
            }
            .padding(.horizontal, ZSpace.s6).padding(.top, ZSpace.s6).padding(.bottom, ZSpace.s8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.automatic)
        .sheet(item: $configuring) { preset in
            ExtensionParamForm(preset: preset,
                               confirm: { values in model.add(preset, values: values); configuring = nil },
                               cancel: { configuring = nil })
                .tint(ZapthenStyle.controlTint)
        }
    }

    private func grid(_ items: [ExtensionPreset]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: ZSpace.s3), GridItem(.flexible(), spacing: ZSpace.s3)], spacing: ZSpace.s3) {
            ForEach(items) { p in
                ExtensionCard(preset: p, added: model.isAdded(p), connection: connection(for: p)) {
                    if p.needsForm { configuring = p } else { model.add(p) }
                }
            }
        }
    }
}

// MARK: 零件

/// 搜索框：圆角、放大镜、清除键。
struct LibrarySearchField: View {
    @Binding var text: String
    let prompt: String
    var body: some View {
        HStack(spacing: ZSpace.s2) {
            Image(systemName: "magnifyingglass").font(.system(size: ZSize.body, weight: .medium)).foregroundStyle(ZapthenStyle.text2)
            TextField("", text: $text, prompt: Text(prompt))
                .textFieldStyle(.plain).font(.system(size: ZSize.row))
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(ZapthenStyle.text3) }
                    .buttonStyle(.plain).help(L("清除"))
            }
        }
        .padding(.horizontal, ZSpace.s3).frame(height: 38)
        .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(ZapthenStyle.cardFill))
        .overlay(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).strokeBorder(ZapthenStyle.cardStroke, lineWidth: 0.5))
    }
}

/// 分类胶囊：选中时珊瑚底白字，其余中性。
struct LibraryChip: View {
    let title: String
    let count: Int
    let symbol: String?
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: ZSpace.s1) {
                if let symbol { Image(systemName: symbol).font(.system(size: ZSize.label, weight: .semibold)) }
                Text(title).font(.system(size: ZSize.meta, weight: .medium))
                Text("\(count)").font(.system(size: ZSize.label, weight: .medium).monospacedDigit()).opacity(selected ? 0.85 : 0.55)
            }
            .padding(.horizontal, ZSpace.s2).frame(height: 28)
            .foregroundStyle(selected ? Color.white : Color.primary.opacity(0.85))
            .background(Capsule().fill(selected ? ZapthenStyle.switchOn : (hovering ? ZapthenStyle.selFill : ZapthenStyle.chipFill)))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 一张扩展卡片：着色图标块 + 名称 + 一句话 + 添加。
/// 已添加但还要用户做一步才能用的卡片（目前只有「记到备忘录」要连接）：用这个胶囊替换「已添加」对勾
struct CardConnection {
    let title: String
    let help: String
    let busy: Bool
    let action: () -> Void
}

struct ExtensionCard: View {
    let preset: ExtensionPreset
    let added: Bool
    var connection: CardConnection? = nil
    let add: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: ZSpace.s3) {
            // 0.27.0：自制入口一律是天空蓝方块（原先按分类给 10 种颜色，珊瑚色铺底也在里面）
            RowIcon(preset: preset, size: 44)
            VStack(alignment: .leading, spacing: ZSpace.s1) {
                HStack(spacing: ZSpace.s2) {
                    Text(L(preset.name)).font(.system(size: ZSize.body, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.82).layoutPriority(1)
                    if let badge = preset.badge, preset.builtinAction == nil { badgeView(badge, color: .orange) }
                }
                Text(L(preset.summary)).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            // 「内置」标记放在右列（添加按钮下面）：英文 / 德文名称本来就长，再挤一个标记在名称旁边会被截断
            VStack(alignment: .trailing, spacing: ZSpace.s1) {
                if added, let c = connection {
                    Button(action: c.action) {
                        Text(c.title).font(.system(size: ZSize.meta, weight: .semibold)).foregroundStyle(ZapthenStyle.onAccent)
                            .padding(.horizontal, ZSpace.s3).frame(height: 26)
                            .background(Capsule().fill(ZapthenStyle.accent))
                    }
                    .buttonStyle(.plain).disabled(c.busy).help(c.help)
                } else {
                    AddButton(added: added, action: add)
                }
                if let badge = preset.badge, preset.builtinAction != nil { badgeView(badge, color: ExtensionStyle.builtinBadge) }
            }
        }
        .padding(ZSpace.s3)
        .frame(maxWidth: .infinity, minHeight: 80, maxHeight: 80, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: ZapthenStyle.cardRadius, style: .continuous).fill(ZapthenStyle.cardFill))
        .overlay(RoundedRectangle(cornerRadius: ZapthenStyle.cardRadius, style: .continuous)
            .strokeBorder(hovering ? Color.primary.opacity(0.18) : ZapthenStyle.cardStroke, lineWidth: 0.5))
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(added ? L("%@，已添加", L(preset.name)) : L(preset.name))
    }

    private func badgeView(_ text: String, color: Color) -> some View {
        Text(text).font(.system(size: ZSize.label, weight: .semibold)).foregroundStyle(color)
            .padding(.horizontal, ZSpace.s1).padding(.vertical, 2).fixedSize()
            .background(Capsule().fill(color.opacity(0.14)))
            .help(preset.note.map { L($0) } ?? "")
    }
}

/// 「添加」胶囊 / 「已添加」对勾。
struct AddButton: View {
    let added: Bool
    let action: () -> Void
    var body: some View {
        if added {
            Image(systemName: "checkmark.circle.fill").font(.system(size: ZSize.query)).foregroundStyle(Color.green.opacity(0.85))
                .frame(height: 28).help(L("已添加"))
        } else {
            Button(action: action) {
                Text(L("添加")).font(.system(size: ZSize.meta, weight: .medium))
                    .padding(.horizontal, ZSpace.s3).frame(height: 26)
                    .background(Capsule().fill(ZapthenStyle.chipFill))
            }
            .buttonStyle(.plain)
        }
    }
}

/// 带参数的预设点「添加」时弹的小表单：每个参数一行，必填的没填不能添加。
struct ExtensionParamForm: View {
    let preset: ExtensionPreset
    let confirm: ([String: String]) -> Void
    let cancel: () -> Void
    @State private var values: [String: String]
    @ObservedObject private var lang = LanguageStore.shared

    init(preset: ExtensionPreset, confirm: @escaping ([String: String]) -> Void, cancel: @escaping () -> Void) {
        self.preset = preset; self.confirm = confirm; self.cancel = cancel
        _values = State(initialValue: Dictionary(preset.params.map { ($0.name, $0.defaultValue) }, uniquingKeysWith: { a, _ in a }))
    }

    private var canAdd: Bool {
        preset.params.allSatisfy { !$0.required || !(values[$0.name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        Form {
            Section(L("添加「%@」", L(preset.name))) {
                ForEach(preset.params, id: \.name) { p in
                    TextField(L(p.label), text: Binding(get: { values[p.name] ?? "" }, set: { values[p.name] = $0 }),
                              prompt: Text(p.required ? L("必填") : L("选填")))
                }
                if let note = preset.note {
                    Text(L(note)).font(.footnote).foregroundStyle(ZapthenStyle.text2).fixedSize(horizontal: false, vertical: true)
                }
                Text(L("添加后也可以在「选中文字」页点铅笔修改。")).font(.footnote).foregroundStyle(ZapthenStyle.text2)
            }
            HStack {
                Spacer()
                Button(L("取消"), action: cancel).keyboardShortcut(.cancelAction)
                Button(L("添加")) { confirm(values) }.keyboardShortcut(.defaultAction).disabled(!canAdd)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct LibraryEmpty: View {
    let query: String
    let custom: () -> Void
    var body: some View {
        VStack(spacing: ZSpace.s2) {
            Image(systemName: "magnifyingglass").font(.system(size: ZSize.glyph)).foregroundStyle(ZapthenStyle.text3)
            Text(L("没有找到「%@」", query)).font(.system(size: ZSize.row, weight: .medium))
            Text(L("换个词试试，或者自己填一个网址模板或 AI 指令。")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
            Button(L("自定义动作"), action: custom).controlSize(.regular).padding(.top, ZSpace.s1)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 40)
    }
}

/// 分类色板：柔和的几种色相，按分类顺序依次取，新分类自动有色。
enum ExtensionStyle {
    /// 「内置」小标记的颜色（蓝），区别于橙色的「需登录」「注意」
    static let builtinBadge = ZapthenStyle.dynamic(0x3E7FD3, 0x71A6EE)
}

/// 自动换行的横向排布（分类胶囊用）。
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxX: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0, x + sz.width > w { x = 0; y += rowH + lineSpacing; rowH = 0 }
            x += sz.width + spacing; rowH = max(rowH, sz.height); maxX = max(maxX, x - spacing)
        }
        return CGSize(width: proposal.width ?? maxX, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX, x + sz.width > bounds.maxX { x = bounds.minX; y += rowH + lineSpacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
    }
}
