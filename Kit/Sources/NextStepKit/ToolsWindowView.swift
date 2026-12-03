import SwiftUI
import AppKit

// 0.20.0：「小工具」窗口。左栏工具列表（拖动排序、右键隐藏），右栏带标签的表单：改一个数，结果立刻变。
// 自由计算（原来的稿纸）放在列表最后。视图里不查系统、不写 defaults，一切经 ToolsWindowModel。

public struct ToolsWindowView: View {
    @ObservedObject var model: ToolsWindowModel
    @ObservedObject private var lang = LanguageStore.shared
    @FocusState private var filterFocused: Bool
    @State private var showFavoritePopover = false
    @State private var favoriteName = ""
    @ObservedObject private var packs = PackModule.shared
    public init(model: ToolsWindowModel) { self.model = model }

    public var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 232)
            Divider()
            detail.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: 左栏

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: ZSpace.s2) {
                Image(systemName: "magnifyingglass").font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3)
                TextField("", text: $model.filter, prompt: Text(L("搜索（⌘F）")).font(.system(size: ZSize.meta)))
                    .textFieldStyle(.plain).font(.system(size: ZSize.meta)).focused($filterFocused)
                    .onChange(of: model.filter) { old, new in if old.isEmpty, !new.isEmpty { model.onFilterUsed?(.search) } }
                    .onSubmit { if let first = model.filteredOrder.first { model.select(first); filterFocused = false } }
            }
            .padding(.horizontal, ZSpace.s2).frame(height: 26)
            .background(RoundedRectangle(cornerRadius: ZRadius.control, style: .continuous).fill(Color(nsColor: .quaternarySystemFill)))
            .padding(.horizontal, ZSpace.s2).padding(.top, ZSpace.s2)
            .onChange(of: model.focusFilterTick) { _, _ in filterFocused = true }
            if model.showsCategoryTabs {
                ToolCategoryTabs(categories: model.availableCategories, counts: model.categoryCounts,
                                 selection: Binding(get: { model.category }, set: { v in
                                     model.category = v
                                     if v != nil { model.onFilterUsed?(.category) }
                                 }))
                    .padding(.horizontal, ZSpace.s2).padding(.top, ZSpace.s2)
            }
            if model.filteredOrder.isEmpty {
                VStack(spacing: ZSpace.s2) {
                    Text(L("没有符合的小工具。")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                    Button(L("清除筛选")) { model.filter = ""; model.category = nil }.controlSize(.small)
                }
                .frame(maxWidth: .infinity).padding(.top, ZSpace.s6)
            }
            List {
                ForEach(model.filteredOrder, id: \.self) { tool in
                    HStack(spacing: ZSpace.s2) {
                        RowIcon(toolID: tool, size: 22).frame(width: 20)
                        Text(tool.title).font(.system(size: ZSize.body, weight: tool == model.selected && model.selectedPack == nil ? .semibold : .regular)).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, ZSpace.s2).padding(.vertical, ZSpace.s1)
                    .background(RoundedRectangle(cornerRadius: ZRadius.control, style: .continuous).fill(tool == model.selected && model.selectedPack == nil ? ZapthenStyle.selFill : Color.clear))
                    .contentShape(Rectangle())
                    .onTapGesture { model.select(tool) }
                    .listRowInsets(EdgeInsets(top: 1, leading: 6, bottom: 1, trailing: 6))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }
                .onMove { model.move(from: $0, to: $1) }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .padding(.top, ZSpace.s1)
            packGroup
            Divider().opacity(0.6)
            VStack(alignment: .leading, spacing: ZSpace.s2) {
                if !model.hasLoadedTools {
                    Text(L("还没有加载小工具。需要汇率、房贷、个税这类工具，可以在设置的「小工具」页里挑着加。")).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button { model.onAddTools?() } label: { Label(L("添加小工具…"), systemImage: "plus.circle").font(.system(size: ZSize.meta)) }
                    .buttonStyle(.plain).foregroundStyle(ZapthenStyle.accent)
            }
            .padding(.horizontal, ZSpace.s3).padding(.vertical, ZSpace.s3)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
    }

    // MARK: 右栏

    /// 0.53.0：左栏「趣味」组——在线工具包（没加载「趣味与在线小工具」或没有可用的包时整组不出现）
    @ViewBuilder private var packGroup: some View {
        let _ = packs.revision
        let q = model.toolFilter.normalizedQuery
        let list = packs.windowEntries.filter { e in
            (model.category == nil || model.category == .fun)
                && (q.isEmpty || NameMatch.best(query: q, names: [e.manifest.name(Localizer.effectiveLanguage)] + e.manifest.aliases.map { $0.resolve(Localizer.effectiveLanguage) }) != nil)
        }
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Divider().opacity(0.6)
                Text(ToolCategory.fun.title).font(.system(size: ZSize.label, weight: .semibold)).foregroundStyle(ZapthenStyle.text2)
                    .padding(.horizontal, ZSpace.s3).padding(.top, ZSpace.s2).padding(.bottom, ZSpace.s1)
                ForEach(list) { e in
                    HStack(spacing: ZSpace.s2) {
                        PackIconView(icon: e.manifest.icon, size: 22).frame(width: 20)
                        Text(e.manifest.name(Localizer.effectiveLanguage)).font(.system(size: ZSize.body, weight: model.selectedPack == e.id ? .semibold : .regular)).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, ZSpace.s2).padding(.vertical, ZSpace.s1)
                    .background(RoundedRectangle(cornerRadius: ZRadius.control, style: .continuous).fill(model.selectedPack == e.id ? ZapthenStyle.selFill : Color.clear))
                    .contentShape(Rectangle())
                    .onTapGesture { model.selectPack(e.id) }
                    .padding(.horizontal, ZSpace.s2)
                }
            }
            .padding(.bottom, ZSpace.s1)
        }
    }

    @ViewBuilder private var detail: some View {
        if let pid = model.selectedPack {
            PackToolView(module: packs, id: pid).id(pid)
        } else if model.selected == .calc {
            VStack(alignment: .leading, spacing: 0) {
                header
                Divider().opacity(0.6)
                CalcPadView(model: model.calc)
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: ZSpace.s4) {
                    header
                    form
                    resultCard
                    if let o = model.output {
                        if !o.lines.isEmpty { linesView(o.lines) }
                        if let t = o.table { tableView(t) }
                        ForEach(o.notes, id: \.self) { n in
                            Text(n).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Text(L("在随手面板里直接打这样的话也能出结果：%@", model.selected.examples.map { "“\($0)”" }.joined(separator: "  ")))
                        .font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2).fixedSize(horizontal: false, vertical: true)
                }
                .padding(ZSpace.s5)
            }
        }
    }

    private var header: some View {
        HStack(spacing: ZSpace.s2) {
            RowIcon(toolID: model.selected, size: 26)
            Text(model.selected.title).font(.system(size: ZSize.row, weight: .semibold))
            Spacer(minLength: 0)
            // 0.43.0：这个工具有设置（汇率的常用币种）就在自己的小窗顶上放一个齿轮，进同一个设置详情页
            if let p = ToolPlugin(rawValue: model.selected.rawValue), p.hasSettings, ToolPluginStore().isEnabled(p) {
                Button { ToolSettingsRoute.open(p, via: .window) } label: {
                    Image(systemName: "gearshape").font(.system(size: ZSize.meta, weight: .medium)).foregroundStyle(ZapthenStyle.text2).frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(L("这个小工具的设置")).accessibilityLabel(L("这个小工具的设置"))
            }
            if model.selected != .calc && model.selected != .wordcount && model.selected != .dev { historyControls }
        }
        .padding(.horizontal, model.selected == .calc ? ZSpace.s4 : 0).padding(.top, model.selected == .calc ? ZSpace.s3 : 0).padding(.bottom, model.selected == .calc ? ZSpace.s2 : 0)
    }

    // MARK: 历史与常用（0.23.0 A3）

    @ViewBuilder private var historyControls: some View {
        let recents = model.recentShortcuts, favs = model.favoriteShortcuts
        HStack(spacing: ZSpace.s2) {
            Menu {
                if recents.isEmpty { Text(model.historyEnabled ? L("还没有算过的") : L("历史已关闭，可在设置里打开")) }
                ForEach(recents) { sc in Button("\(sc.answer)   \(ClipListModel.oneLine(sc.title, 26))") { model.apply(sc) } }
                if !recents.isEmpty { Divider(); Button(L("清空历史")) { model.clearHistory() } }
            } label: { Label(L("历史"), systemImage: "clock.arrow.circlepath").font(.system(size: ZSize.meta)) }
            .menuStyle(.borderlessButton).fixedSize()
            Menu {
                if favs.isEmpty { Text(L("还没有常用，算好之后点右边的星")) }
                ForEach(favs) { sc in Button("\(sc.title)   \(sc.answer)") { model.apply(sc) } }
                if !favs.isEmpty {
                    Divider()
                    Menu(L("删除常用")) { ForEach(favs) { sc in Button(ClipListModel.oneLine(sc.title, 30)) { model.removeFavorite(sc) } } }
                }
            } label: { Label(L("常用"), systemImage: "star").font(.system(size: ZSize.meta)) }
            .menuStyle(.borderlessButton).fixedSize()
            Button { if model.isFavorite { model.toggleFavorite() } else { favoriteName = model.defaultFavoriteName; showFavoritePopover = true } } label: {
                Image(systemName: model.isFavorite ? "star.fill" : "star").foregroundStyle(model.isFavorite ? ZapthenStyle.switchOn : ZapthenStyle.text2)
            }
            .buttonStyle(.plain).disabled(model.output == nil)
            .help(model.isFavorite ? L("取消常用") : L("存为常用"))
            .popover(isPresented: $showFavoritePopover, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: ZSpace.s2) {
                    Text(L("给这个常用起个名字")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                    TextField("", text: $favoriteName).textFieldStyle(.roundedBorder).frame(width: 240)
                        .onSubmit { saveFavorite() }
                    HStack { Spacer(); Button(L("存为常用")) { saveFavorite() }.keyboardShortcut(.defaultAction) }
                }
                .padding(ZSpace.s3)
            }
        }
    }

    private func saveFavorite() {
        model.toggleFavorite(name: favoriteName)
        showFavoritePopover = false
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: ZSpace.s3) {
            ForEach(model.visibleFields) { f in
                VStack(alignment: .leading, spacing: ZSpace.s1) {
                    HStack(alignment: .center, spacing: ZSpace.s3) {
                        Text(f.label).font(.system(size: ZSize.meta)).foregroundStyle(model.issues[f.id] == nil ? Color.secondary : Color.red.opacity(0.85))
                            .frame(width: 128, alignment: .trailing).fixedSize(horizontal: false, vertical: true)
                        control(f)
                            .overlay(RoundedRectangle(cornerRadius: ZRadius.key).stroke(Color.red.opacity(model.issues[f.id] == nil ? 0 : 0.7), lineWidth: 1))
                        if let s = f.suffix { Text(s).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2) }
                        Spacer(minLength: 0)
                    }
                    // 0.22.0 H4：出错的字段下面写原因
                    if let why = model.issues[f.id] {
                        Text(why).font(.system(size: ZSize.label)).foregroundStyle(Color.red.opacity(0.85)).padding(.leading, 138)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    @ViewBuilder private func control(_ f: ToolField) -> some View {
        switch f.kind {
        case .number, .text:
            TextField(f.placeholder ?? "", text: binding(f.id)).textFieldStyle(.roundedBorder).frame(width: 190)
                .font(.system(size: ZSize.body, design: .monospaced))
        case .date:
            DatePicker("", selection: dateBinding(f.id), displayedComponents: .date).labelsHidden().datePickerStyle(.field).frame(width: 150)
        case .choice(let cs):
            Picker("", selection: binding(f.id)) { ForEach(cs, id: \.value) { Text($0.label).tag($0.value) } }
                .labelsHidden().frame(width: 230, alignment: .leading)
        case .multiline:
            TextEditor(text: binding(f.id)).font(.system(size: ZSize.body)).scrollContentBackground(.hidden)
                .padding(ZSpace.s1).frame(width: 420, height: 170)
                .background(RoundedRectangle(cornerRadius: ZRadius.control, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: ZRadius.control, style: .continuous).stroke(Color(nsColor: .separatorColor), lineWidth: 0.5))
        case .roll:
            Button { model.reroll() } label: { Label(L("再来一次"), systemImage: "arrow.clockwise") }
        }
    }

    private func binding(_ id: String) -> Binding<String> {
        Binding(get: { model.value(id) }, set: { model.set(id, $0) })
    }

    private func dateBinding(_ id: String) -> Binding<Date> {
        Binding(get: { Self.dateFormatter.date(from: model.value(id)) ?? Date() },
                set: { model.set(id, Self.dateFormatter.string(from: $0)) })
    }

    nonisolated(unsafe) private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    @ViewBuilder private var resultCard: some View {
        if let o = model.output {
            HStack(alignment: .center, spacing: ZSpace.s3) {
                VStack(alignment: .leading, spacing: ZSpace.s1) {
                    if let qr = o.qrText {
                        // 0.24.0：二维码直接画在结果里；要复制图片或存图点右边的按钮
                        if let png = QRCodeTool.generate(qr), let img = NSImage(data: png) {
                            Image(nsImage: img).interpolation(.none).resizable().frame(width: 150, height: 150).clipShape(RoundedRectangle(cornerRadius: ZRadius.control, style: .continuous))
                        }
                    } else if o.isLongText {
                        // 0.24.0：JSON、UUID 列表、哈希这类长结果：等宽小字、可滚动、可选中
                        ScrollView { Text(o.answer).font(.system(size: ZSize.meta, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                            .frame(maxHeight: 220).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(o.answer).font(.system(size: ZSize.result, weight: .semibold).monospacedDigit()).textSelection(.enabled)
                            .lineLimit(2).minimumScaleFactor(0.6)
                    }
                    Text(o.summary).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                Spacer(minLength: 8)
                if let qr = o.qrText {
                    Button { model.onQR?(qr) } label: { Label(L("复制或存图…"), systemImage: "qrcode").font(.system(size: ZSize.meta)) }
                } else if o.isLongText || model.selected == .dev {
                    Button { model.copyAnswer(.plain) } label: { Label(model.copied ? L("已复制") : L("复制结果"), systemImage: model.copied ? "checkmark" : "doc.on.doc").font(.system(size: ZSize.meta)) }
                } else {
                Menu {
                    Button(L("复制数字")) { model.copyAnswer(.plain) }
                    Button(L("复制带单位")) { model.copyAnswer(.withUnit) }
                    Button(L("复制「算式 = 结果」")) { model.copyAnswer(.equation) }
                    if model.hasTable { Divider(); Button(L("复制为表格")) { model.copyTable() } }
                } label: {
                    Label(model.copied ? L("已复制") : L("复制"), systemImage: model.copied ? "checkmark" : "doc.on.doc").font(.system(size: ZSize.meta))
                } primaryAction: { model.copyAnswer(.plain) }
                .fixedSize()
                .help(L("复制数字（⌘C）· ⌘↩ 贴回刚才的 App"))
                }
            }
            .padding(ZSpace.s4)
            .background(RoundedRectangle(cornerRadius: ZRadius.group, style: .continuous).fill(ZapthenStyle.selFill))
            if let o = model.output, !o.alternatives.isEmpty {
                Text(o.alternatives.map(\.display).joined(separator: " · ")).font(.system(size: ZSize.meta, design: .monospaced)).foregroundStyle(ZapthenStyle.text2).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, ZSpace.s4)
            }
        } else {
            Text(model.issues.isEmpty ? L("填好上面的内容，结果就出现在这里。") : L("上面标红的地方改一下，结果就出来了。")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                .padding(ZSpace.s4).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: ZRadius.group, style: .continuous).fill(Color(nsColor: .quaternarySystemFill)))
        }
    }

    private func linesView(_ lines: [ToolOutput.Line]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                HStack(alignment: .firstTextBaseline) {
                    Text(l.label).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                    Spacer(minLength: 12)
                    Text(l.value).font(.system(size: ZSize.meta, design: .monospaced)).textSelection(.enabled).multilineTextAlignment(.trailing)
                }
                .padding(.horizontal, ZSpace.s3).padding(.vertical, ZSpace.s2)
                if i < lines.count - 1 { Divider().opacity(0.4) }
            }
        }
        .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(Color(nsColor: .quaternarySystemFill).opacity(0.7)))
    }

    private func tableView(_ t: ToolOutput.Table) -> some View {
        DisclosureGroup(isExpanded: $model.showTable) {
            ScrollView {
                LazyVStack(spacing: 0) {
                    row(t.header, header: true)
                    ForEach(Array(t.rows.enumerated()), id: \.offset) { _, r in row(r, header: false) }
                }
            }
            .frame(height: 240)
        } label: {
            HStack {
                Text(L("逐月明细")).font(.system(size: ZSize.meta, weight: .medium))
                Spacer(minLength: 8)
                Button(L("复制为表格")) { model.copyTable() }.buttonStyle(.plain).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.accent)
            }
        }
    }

    private func row(_ cells: [String], header: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(cells.enumerated()), id: \.offset) { i, c in
                Text(c).font(.system(size: ZSize.label, weight: header ? .semibold : .regular, design: .monospaced))
                    .foregroundStyle(header ? Color.secondary : Color.primary)
                    .frame(maxWidth: .infinity, alignment: i == 0 ? .leading : .trailing)
            }
        }
        .padding(.horizontal, ZSpace.s3).padding(.vertical, ZSpace.s1)
    }
}
