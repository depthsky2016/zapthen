import SwiftUI

// 0.71.0 设置 →「随手面板」→「备用搜索」一组：开关、拖动排序、增删改、什么时候出现。

/// 可拖动的一列设置行：高度固定、不带系统列表的底色（备用搜索和菜单栏下拉共用）
struct ReorderList<Item: Identifiable, Row: View>: View {
    let items: [Item]
    let move: (IndexSet, Int) -> Void
    @ViewBuilder let row: (Item, Bool) -> Row

    var body: some View {
        List {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                row(item, index == items.count - 1)
                    .frame(height: ActionsSettingsContent.rowHeight)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            .onMove(perform: move)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDisabled(true)
        .environment(\.defaultMinListRowHeight, ActionsSettingsContent.rowHeight)
        .frame(height: CGFloat(items.count) * ActionsSettingsContent.rowHeight)
        .padding(.horizontal, -ZSpace.s2)
    }
}

/// 不用拖也能排：右键菜单和读屏软件都用这几条
struct ReorderMenu: View {
    let toTop: () -> Void
    let up: () -> Void
    let down: () -> Void
    var body: some View {
        Button(L("移到最前"), action: toTop)
        Button(L("上移"), action: up)
        Button(L("下移"), action: down)
    }
}

struct FallbackSearchGroup: View {
    @ObservedObject var model: ActionsSettingsModel
    @StateObject private var fallback: FallbackSettingsModel
    @State private var adding = false
    @State private var editing: FallbackItem?
    @ObservedObject private var lang = LanguageStore.shared

    init(model: ActionsSettingsModel, fallback: FallbackSettingsModel? = nil) {
        self.model = model
        _fallback = StateObject(wrappedValue: fallback ?? FallbackSettingsModel())
    }

    private var footer: String {
        fallback.shownCount > FallbackStore.maxShown
            ? L("面板里只出前 %lld 个，把常用的往上拖。", FallbackStore.maxShown)
            : L("打的字找不到东西时，从这里往下选；第一个回车就去。拖动调整顺序。")
    }

    var body: some View {
        SettingsGroup(L("备用搜索"), footer: footer, accessory: { NewBadge(id: SettingsFocus.fallbackGroup) }) {
            SettingsRow(L("什么时候出现"), help: L("App 名、算式、设置这些名字对上的结果总在最前面，不受这里影响。")) {
                Picker("", selection: $fallback.placement) {
                    ForEach(FallbackPlacement.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu).labelsHidden().fixedSize().id(lang.revision)
            }
            ReorderList(items: fallback.items, move: { fallback.move(from: $0, to: $1) }) { item, last in
                FallbackRow(item: item, last: last, engine: model.searchEngine, setEngine: { model.setSearchEngine($0) },
                            setOn: { fallback.setOn(item.id, $0) }, edit: { editing = item }, remove: { fallback.remove(item.id) })
                    .contextMenu {
                        ReorderMenu(toTop: { fallback.moveToTop(id: item.id) }, up: { fallback.move(id: item.id, by: -1) }, down: { fallback.move(id: item.id, by: 1) })
                        if item.kind == .site {
                            Divider()
                            Button(L("编辑")) { editing = item }
                            Button(L("删除"), role: .destructive) { fallback.remove(item.id) }
                        }
                    }
            }
            if fallback.canAdd {
                AddRow(symbol: "plus", title: L("添加网站搜索…"), subtitle: L("从常用网站里挑，或自己填网址")) { adding = true }
            }
            SettingsRow(L("恢复成刚装上时的样子")) { Button(L("恢复默认")) { fallback.reset() } }
        }
        .id(SettingsFocus.fallbackGroup)
        .sheet(isPresented: $adding) {
            FallbackAddSheet(model: fallback, done: { adding = false }).tint(ZapthenStyle.controlTint)
        }
        .sheet(item: $editing) { item in
            VStack(alignment: .leading, spacing: ZSpace.s4) {
                Text(L("编辑网站搜索")).font(.system(size: ZSize.row, weight: .semibold))
                FallbackEditor(draft: item, saveTitle: L("保存"), save: { if fallback.upsert($0) { editing = nil } }, cancel: { editing = nil })
            }
            .padding(ZSpace.s5).frame(width: 460).tint(ZapthenStyle.controlTint)
        }
    }
}

private struct FallbackRow: View {
    let item: FallbackItem
    let last: Bool
    let engine: SearchEngine
    let setEngine: (SearchEngine) -> Void
    let setOn: (Bool) -> Void
    let edit: () -> Void
    let remove: () -> Void
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        HStack(spacing: ZSpace.s3) {
            Image(systemName: "line.3.horizontal").font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3).frame(width: 14)
            RowIcon(id: item.iconID, size: 28, host: item.iconHost, name: item.displayName).opacity(item.on ? 1 : 0.45)
            Text(item.displayName).font(.system(size: ZSize.body)).lineLimit(1).foregroundStyle(item.on ? ZapthenStyle.text1 : ZapthenStyle.text2)
            if let h = item.iconHost { Text(h).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3).lineLimit(1).truncationMode(.middle) }
            Spacer(minLength: ZSpace.s2)
            if item.kind == .search {
                Picker("", selection: Binding(get: { engine }, set: setEngine)) {
                    ForEach(SearchEngine.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu).labelsHidden().fixedSize().id(lang.revision)
            }
            if item.kind == .site {
                Button(action: edit) { Image(systemName: "pencil").font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2) }
                    .buttonStyle(.borderless).help(L("编辑")).accessibilityLabel(L("编辑"))
                Button(action: remove) { Image(systemName: "trash").font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2) }
                    .buttonStyle(.borderless).help(L("删除")).accessibilityLabel(L("删除"))
            }
            Toggle("", isOn: Binding(get: { item.on }, set: setOn)).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(ZapthenStyle.switchOn)
                .accessibilityLabel(item.displayName)
        }
        .padding(.horizontal, ZSpace.s4)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .bottom) { if !last { Divider().padding(.leading, ZSpace.s4) } }
        .contentShape(Rectangle())
    }
}

/// 自己填一个：名称 + 网址（{text} 换成打的字）
struct FallbackEditor: View {
    @State var draft: FallbackItem
    let saveTitle: String
    let save: (FallbackItem) -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: ZSpace.s3) {
            TextField(L("名称"), text: $draft.name).textFieldStyle(.roundedBorder)
            TextField("https://example.com/search?q={text}", text: $draft.template).textFieldStyle(.roundedBorder).autocorrectionDisabled()
            Group {
                if !draft.template.isEmpty, let p = FallbackItem.templateProblem(draft.template) { Text(p).foregroundStyle(Color.orange) }
                else { Text(L("在那个网站上随便搜一次，把地址栏的网址贴进来，再把搜的词换成 {text}。")).foregroundStyle(ZapthenStyle.text2) }
            }
            .font(.system(size: ZSize.meta)).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(L("取消"), action: cancel).keyboardShortcut(.cancelAction)
                Button(saveTitle) { save(draft) }.keyboardShortcut(.defaultAction).disabled(draft.problem != nil)
            }
        }
    }
}

struct FallbackAddSheet: View {
    @ObservedObject var model: FallbackSettingsModel
    let done: () -> Void
    @State private var custom: Bool
    @State private var query: String

    init(model: FallbackSettingsModel, custom: Bool = false, query: String = "", done: @escaping () -> Void) {
        self.model = model; self.done = done
        _custom = State(initialValue: custom); _query = State(initialValue: query)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ZSpace.s4) {
            Text(L("加一个网站搜索")).font(.system(size: ZSize.row, weight: .semibold))
            Picker("", selection: $custom) {
                Text(L("常用网站")).tag(false)
                Text(L("自己填网址")).tag(true)
            }
            .pickerStyle(.segmented).labelsHidden()
            if custom {
                FallbackEditor(draft: FallbackItem(kind: .site), saveTitle: L("添加"), save: { if model.upsert($0) { done() } }, cancel: done)
            } else {
                gallery
                HStack { Spacer(); Button(L("完成"), action: done).keyboardShortcut(.defaultAction) }
            }
        }
        .padding(ZSpace.s5)
        .frame(width: 460)
    }

    private var gallery: some View {
        let sections = FallbackPresets.sections(query: query)
        return VStack(alignment: .leading, spacing: ZSpace.s2) {
            ToolSearchField(text: $query, prompt: L("搜索网站"))
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(sections, id: \.category) { s in
                        Text(L(s.category)).font(.system(size: ZSize.label, weight: .semibold)).tracking(0.3).foregroundStyle(ZapthenStyle.text2)
                            .padding(.horizontal, ZSpace.s2).padding(.top, ZSpace.s2)
                        ForEach(s.items) { row($0) }
                    }
                    if sections.isEmpty {
                        Text(L("没有这个网站，可以切到「自己填网址」加上。")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2).padding(ZSpace.s3)
                    }
                }
                .padding(ZSpace.s1)
            }
            .frame(height: 300)
            .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(Color(nsColor: .quaternarySystemFill)))
        }
    }

    private func row(_ p: ExtensionPreset) -> some View {
        let added = model.contains(p)
        return Button { if !added { model.add(p) } } label: {
            HStack(spacing: ZSpace.s3) {
                RowIcon(preset: p, size: 24)
                Text(L(p.name)).font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text1).lineLimit(1)
                Spacer(minLength: 0)
                if added { Label(L("已添加"), systemImage: "checkmark").font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3) }
                else { Image(systemName: "plus").font(.system(size: ZSize.meta, weight: .semibold)).foregroundStyle(ZapthenStyle.accent) }
            }
            .padding(.horizontal, ZSpace.s2).padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(added || !model.canAdd)
    }
}
