import SwiftUI
import ItemsCore

// 0.71.0 剪贴板窗口的标签：顶部一排切换，选中的记录加 / 去标签，标签改名、换色、排序、删除。

extension LibraryModel {
    public func reloadTags() {
        let t = (try? store.clipTags()) ?? []
        if t != tags { tags = t }
        if let f = tagFilter, !t.contains(where: { $0.id == f }) { tagFilter = nil }
    }

    public var activeTag: ClipTag? { tagFilter.flatMap { id in tags.first { $0.id == id } } }

    /// ⌘[ / ⌘]：在「全部」和各个标签之间前后切
    public func stepTag(_ delta: Int) {
        guard tab == .clipboard, !tags.isEmpty else { return }
        let i = tagFilter.flatMap { id in tags.firstIndex { $0.id == id } }.map { $0 + 1 } ?? 0
        let n = tags.count + 1, j = ((i + delta) % n + n) % n
        tagFilter = j == 0 ? nil : tags[j - 1].id
    }

    /// 这一行带的标签，按顶部那排的先后
    func tagColors(of row: LibraryRow) -> [ClipTag] { row.item.tags.isEmpty ? [] : tags.filter { row.item.tags.contains($0.name) } }

    public enum TagMark: Equatable { case none, some, all }
    /// 选中的这几条带没带这个标签
    public func mark(_ tag: ClipTag) -> TagMark {
        let rows = selectedRows
        let n = rows.filter { $0.item.tags.contains(tag.name) }.count
        return n == 0 ? .none : (n == rows.count ? .all : .some)
    }

    /// 选中的都有 → 去掉；否则都加上
    public func toggleTag(_ tag: ClipTag) {
        let ids = selectedRows.map(\.id)
        guard tab == .clipboard, !ids.isEmpty else { return }
        let on = mark(tag) != .all
        do { try store.setClipTag(tag.name, on: on, itemIDs: ids) } catch { flash(L("没存上，请再试一次")); return }
        track(.tag, batch: ids.count)
        reload()
        flash(on ? L("已加上「%@」", tag.name) : L("已去掉「%@」", tag.name))
    }

    static func text(_ p: ClipTagProblem) -> String {
        switch p {
        case .empty: L("请填名称")
        case .duplicate: L("已经有同名的标签")
        case .full: L("最多 %lld 个标签", ClipTag.limit)
        }
    }

    /// 新建一个；applying = 顺手加到选中的记录上。返回要显示的问题，nil = 成了
    @discardableResult
    public func createTag(name: String, color: ClipTagColor? = nil, applying: Bool) -> String? {
        do {
            let t = try store.addClipTag(name: name, color: color, at: now())
            Telemetry.shared.track(.settingChange(field: .clipTags, value: "added"))
            reloadTags()
            if applying { toggleTag(t) }
            return nil
        } catch let p as ClipTagProblem { return Self.text(p) } catch { return L("没存上，请再试一次") }
    }

    @discardableResult
    public func updateTag(_ id: String, name: String, color: ClipTagColor) -> String? {
        do {
            try store.updateClipTag(id: id, name: name, color: color)
            Telemetry.shared.track(.settingChange(field: .clipTags, value: "edited"))
            reload()
            return nil
        } catch let p as ClipTagProblem { return Self.text(p) } catch { return L("没存上，请再试一次") }
    }

    public func deleteTag(_ id: String) {
        guard (try? store.deleteClipTag(id: id)) != nil else { flash(L("没存上，请再试一次")); return }
        Telemetry.shared.track(.settingChange(field: .clipTags, value: "removed"))
        reload()
    }

    public func moveTag(_ id: String, by delta: Int) {
        var ids = tags.map(\.id)
        guard let i = ids.firstIndex(of: id) else { return }
        let j = min(max(i + delta, 0), ids.count - 1)
        guard i != j else { return }
        ids.insert(ids.remove(at: i), at: j)
        try? store.setClipTagOrder(ids)
        Telemetry.shared.track(.settingChange(field: .clipTags, value: "sorted"))
        reloadTags()
    }

    /// 在「加标签」那个小框里打字时列哪些
    public func tagMatches(_ q: String) -> [ClipTag] {
        let q = ClipTag.clean(q)
        return q.isEmpty ? tags : tags.filter { NameMatch.best(query: Pinyin.normalizeQuery(q), names: [$0.name]) != nil }
    }
    /// 回车：名字对得上（或只剩一个）就切换那个，否则新建并加上。返回要显示的问题
    public func submitTag(_ q: String) -> String? {
        let name = ClipTag.clean(q)
        if name.isEmpty { return Self.text(.empty) }
        if let hit = tags.first(where: { $0.name.lowercased() == name.lowercased() }) { toggleTag(hit); return nil }
        let m = tagMatches(name)
        if m.count == 1 { toggleTag(m[0]); return nil }
        return createTag(name: name, applying: true)
    }
}

extension ClipTagColor {
    var color: Color {
        switch self {
        case .red: .red; case .orange: .orange; case .yellow: .yellow; case .green: .green; case .blue: .blue; case .purple: .purple; case .gray: .gray
        }
    }
}

struct TagDot: View {
    let color: ClipTagColor
    var size: CGFloat = 9
    var body: some View {
        Circle().fill(color.color.gradient).frame(width: size, height: size)
            .overlay(Circle().strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5))
            .accessibilityHidden(true)
    }
}

/// 窗口顶部那一排：全部 + 各个标签 + 新建
struct TagBar: View {
    @ObservedObject var model: LibraryModel
    @State private var editing: String?
    @State private var creating = false
    @State private var deleting: ClipTag?

    var body: some View {
        HStack(spacing: ZSpace.s1) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: ZSpace.s1) {
                        if !model.tags.isEmpty { chip(id: nil, title: L("全部"), color: nil, count: nil) }
                        ForEach(model.tags) { t in
                            chip(id: t.id, title: t.name, color: t.color, count: t.count)
                                .contextMenu { menu(t) }
                                .popover(isPresented: Binding(get: { editing == t.id }, set: { if !$0 { editing = nil } }), arrowEdge: .bottom) {
                                    TagEditor(name: t.name, color: t.color, saveTitle: L("保存"), save: { n, c in
                                        let p = model.updateTag(t.id, name: n, color: c ?? t.color)
                                        if p == nil { editing = nil }
                                        return p
                                    })
                                }
                                .id(t.id)
                        }
                        addButton
                    }
                }
                .onChange(of: model.tagFilter) { _, f in if let f { proxy.scrollTo(f) } }
            }
        }
        .padding(.horizontal, ZSpace.s3).frame(height: 40)
        .confirmationDialog(deleting.map { L("删除标签「%@」？", $0.name) } ?? "", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button(L("删除"), role: .destructive) { if let t = deleting { model.deleteTag(t.id) }; deleting = nil }
            Button(L("取消"), role: .cancel) { deleting = nil }
        } message: { Text(L("记录还在，只是不再带这个标签，之后会按「历史保留多久」到期清理。")) }
    }

    private var addButton: some View {
            Button { creating = true } label: {
                if model.tags.isEmpty { Label(L("新建标签"), systemImage: "plus").font(.system(size: ZSize.meta)) }
                else { Image(systemName: "plus").font(.system(size: ZSize.meta)).frame(width: 24, height: 24) }
            }
            .buttonStyle(.borderless).help(L("新建标签")).accessibilityLabel(L("新建标签"))
            .popover(isPresented: $creating, arrowEdge: .bottom) {
                TagEditor(name: "", color: nil, saveTitle: L("添加"), save: { n, c in
                    let p = model.createTag(name: n, color: c, applying: false)
                    if p == nil { creating = false }
                    return p
                })
            }
    }

    @ViewBuilder private func menu(_ t: ClipTag) -> some View {
        Button(L("改名和颜色…")) { editing = t.id }
        Divider()
        Button(L("左移")) { model.moveTag(t.id, by: -1) }
        Button(L("右移")) { model.moveTag(t.id, by: 1) }
        Divider()
        Button(L("删除标签…"), role: .destructive) { deleting = t }
    }

    private func chip(id: String?, title: String, color: ClipTagColor?, count: Int?) -> some View {
        let on = model.tagFilter == id
        return Button { model.tagFilter = id } label: {
            HStack(spacing: ZSpace.s2) {
                if let color { TagDot(color: color) }
                Text(title).font(.system(size: ZSize.meta, weight: on ? .medium : .regular)).foregroundStyle(ZapthenStyle.text1)
                if let count, count > 0 { Text("\(count)").font(.system(size: ZSize.label).monospacedDigit()).foregroundStyle(ZapthenStyle.text3) }
            }
            .lineLimit(1).fixedSize()
            .padding(.horizontal, ZSpace.s3).frame(height: 26)
            .background(Capsule().fill(on ? ZapthenStyle.selFill : Color.clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 名称 + 颜色：新建和改名共用
struct TagEditor: View {
    @State var name: String
    @State var color: ClipTagColor?
    let saveTitle: String
    /// 返回要显示的问题；nil = 成了。颜色不选就自动取一种没用过的
    let save: (String, ClipTagColor?) -> String?
    @State private var problem: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: ZSpace.s3) {
            TextField(L("标签名称"), text: $name).textFieldStyle(.roundedBorder).focused($focused).onSubmit(submit)
            HStack(spacing: ZSpace.s2) {
                ForEach(ClipTagColor.allCases, id: \.self) { c in
                    Button { color = c } label: {
                        TagDot(color: c, size: 18).padding(2)
                            .overlay(Circle().strokeBorder(color == c ? ZapthenStyle.text1 : Color.clear, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain).help(c.title).accessibilityLabel(c.title).accessibilityAddTraits(color == c ? .isSelected : [])
                }
            }
            HStack {
                if let problem { Text(problem).font(.system(size: ZSize.meta)).foregroundStyle(Color.orange) }
                Spacer()
                Button(saveTitle, action: submit).keyboardShortcut(.defaultAction).disabled(ClipTag.clean(name).isEmpty)
            }
        }
        .padding(ZSpace.s4).frame(width: 260)
        .onAppear { focused = true }
        .onChange(of: name) { _, _ in problem = nil }
    }

    private func submit() { problem = save(name, color) }
}

/// ⌘T：给选中的记录加 / 去标签。打字筛选，回车选中或新建
struct TagPicker: View {
    @ObservedObject var model: LibraryModel
    let done: () -> Void
    @State private var query = ""
    @State private var problem: String?
    @FocusState private var focused: Bool

    var body: some View {
        let list = model.tagMatches(query), name = ClipTag.clean(query)
        let exists = model.tags.contains { $0.name.lowercased() == name.lowercased() }
        return VStack(alignment: .leading, spacing: ZSpace.s2) {
            TextField(L("找标签，或打个新名字"), text: $query).textFieldStyle(.roundedBorder).focused($focused)
                .onSubmit { problem = model.submitTag(query); if problem == nil { done() } }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(list) { t in
                        row(mark: model.mark(t), dot: t.color, title: t.name) { model.toggleTag(t) }
                    }
                    if !name.isEmpty, !exists {
                        row(mark: .none, dot: nil, title: L("新建「%@」", name)) { problem = model.createTag(name: name, applying: true); if problem == nil { done() } }
                    }
                    if name.isEmpty, model.tags.isEmpty {
                        Text(L("还没有标签，打个名字回车就建好。")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2).padding(ZSpace.s2)
                    }
                }
            }
            .frame(height: min(220, CGFloat(max(1, list.count + (name.isEmpty || exists ? 0 : 1))) * 30))
            if let problem { Text(problem).font(.system(size: ZSize.meta)).foregroundStyle(Color.orange) }
        }
        .padding(ZSpace.s3).frame(width: 240)
        .onAppear { focused = true }
        .onChange(of: query) { _, _ in problem = nil }
    }

    private func row(mark: LibraryModel.TagMark, dot: ClipTagColor?, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: ZSpace.s2) {
                if let dot { TagDot(color: dot) } else { Image(systemName: "plus").font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2) }
                Text(title).font(.system(size: ZSize.body)).lineLimit(1)
                Spacer(minLength: 0)
                if mark != .none { Image(systemName: mark == .all ? "checkmark" : "minus").font(.system(size: ZSize.meta, weight: .semibold)).foregroundStyle(ZapthenStyle.text1) }
            }
            .padding(.horizontal, ZSpace.s2).frame(height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(mark == .all ? .isSelected : [])
    }
}
