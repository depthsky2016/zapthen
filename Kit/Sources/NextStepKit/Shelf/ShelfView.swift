import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers

// 0.33.0（卡 33）：文件架视图。常用在上、临时在下；拖进、拖出、多选照 0.32 粘贴列表的做法。
// 数据和按键全在 ShelfViewModel（纯逻辑，单测直接测）；视图只管画。写文件、发送、访达这些真动作由 App 层通过回调接。

@MainActor
public final class ShelfViewModel: ObservableObject {
    public struct Row: Identifiable, Equatable {
        public let id: Int
        public let ref: ShelfFileRef
    }

    public struct RowMenu: Equatable {
        public let rowID: Int
        public var menu: ShelfMenu
    }

    public struct Renaming: Equatable {
        public let id: String
        public var text: String
    }

    /// 底部那条 3 秒提示：已放进临时 · ⌘Z 撤销
    public struct Toast: Equatable {
        public let message: String
        public let canUndo: Bool
    }

    @Published public private(set) var rows: [Row] = []
    @Published public var highlighted = 0
    @Published public private(set) var selected: Set<Int> = []
    @Published public private(set) var menu: RowMenu?
    @Published public var renaming: Renaming?
    @Published public private(set) var toast: Toast?
    /// 仅供离屏出图 / 视图用：哪一格正被拖着的文件悬停
    @Published public var dropTarget: ShelfArea?

    public let chats: [ChatTarget]
    private var anchor: Int?

    // 回调（App 层接）
    public var onSend: ((SendRoute, [ShelfFileRef]) -> Void)?
    public var onAction: ((ShelfAction, [ShelfFileRef]) -> Void)?
    public var onRename: ((String, String) -> Void)?
    public var onDrop: (([URL], ShelfArea, Bool) -> Void)?
    public var onDragBegan: (([ShelfFileRef]) -> Void)?
    public var onDragEnded: ((Bool) -> Void)?
    public var onCleanOld: (() -> Void)?
    public var onOpenFolder: (() -> Void)?
    public var onUndo: (() -> Void)?
    public var onClose: (() -> Void)?

    public init(refs: [ShelfFileRef], chats: [ChatTarget] = [], renamingID: String? = nil) {
        self.chats = chats
        reload(refs)
        if let id = renamingID, let r = rows.first(where: { $0.ref.id == id }) {
            highlighted = r.id
            renaming = Renaming(id: id, text: r.ref.displayName)
        }
    }

    // MARK: 数据

    public func reload(_ refs: [ShelfFileRef]) {
        let keepID = rows.indices.contains(highlighted) ? rows[highlighted].ref.id : nil
        rows = refs.enumerated().map { Row(id: $0.offset, ref: $0.element) }
        highlighted = keepID.flatMap { id in rows.first { $0.ref.id == id }?.id } ?? min(highlighted, max(0, rows.count - 1))
        selected = []; anchor = nil; menu = nil
    }

    public func rows(in area: ShelfArea) -> [Row] { rows.filter { $0.ref.area == area } }
    public var oldCount: Int { rows.filter { $0.ref.isOld }.count }
    public var isMultiSelecting: Bool { !selected.isEmpty }

    /// 此刻操作的目标：多选里的全部，否则高亮的这一行
    public var targets: [ShelfFileRef] {
        if isMultiSelecting { return rows.filter { selected.contains($0.id) }.map(\.ref) }
        return rows.indices.contains(highlighted) ? [rows[highlighted].ref] : []
    }

    // MARK: 提示

    public func showToast(_ message: String, canUndo: Bool) { toast = Toast(message: message, canUndo: canUndo) }
    public func clearToast() { toast = nil }

    // MARK: 选择与点击

    public func click(index: Int, command: Bool, shift: Bool) {
        guard rows.indices.contains(index) else { return }
        if command { toggleSelect(index: index) }
        else if shift { highlighted = index; extend(to: index) }
        else { highlighted = index; if isMultiSelecting { toggleSelect(index: index) } else { openMenu(startWithSend: true) } }
    }

    public func toggleSelect(index: Int) {
        guard rows.indices.contains(index) else { return }
        highlighted = index
        menu = nil
        if selected.contains(index) { selected.remove(index) } else { selected.insert(index) }
        anchor = index
    }

    private func extend(by delta: Int) {
        menu = nil
        if anchor == nil || !isMultiSelecting { anchor = highlighted }
        let next = highlighted + delta
        guard rows.indices.contains(next) else { extend(to: highlighted); return }
        highlighted = next
        extend(to: next)
    }

    private func extend(to index: Int) {
        let a = anchor ?? highlighted
        anchor = a
        selected = Set(min(a, index)...max(a, index))
    }

    public func clearSelection() { selected = []; anchor = nil; menu = nil }

    // MARK: 行内菜单

    @discardableResult
    public func openMenu(startWithSend: Bool) -> Bool {
        let t = targets
        guard !t.isEmpty else { return false }
        let rowID = isMultiSelecting ? (selected.min() ?? highlighted) : highlighted
        menu = RowMenu(rowID: rowID, menu: ShelfMenu(refs: t, chats: chats, startWithSend: startWithSend))
        return true
    }

    public func closeMenu() { menu = nil }

    public func chooseMenu(option index: Int) {
        guard var m = menu else { return }
        let ev = m.menu.choose(index)
        menu = RowMenu(rowID: m.rowID, menu: m.menu)
        apply(ev)
    }

    private func apply(_ ev: ShelfMenu.Event) {
        switch ev {
        case .none, .unhandled: break
        case .close: menu = nil
        case .perform(let action, let ids):
            let refs = rows.map(\.ref).filter { ids.contains($0.id) }
            menu = nil
            if action == .rename, let r = refs.first { renaming = Renaming(id: r.id, text: r.displayName); return }
            onAction?(action, refs)
        case .send(let route, let ids):
            let refs = rows.map(\.ref).filter { ids.contains($0.id) }
            menu = nil
            onSend?(route, refs)
        }
    }

    // MARK: 改名

    public func commitRename() {
        guard let r = renaming else { return }
        renaming = nil
        onRename?(r.id, r.text)
    }

    public func cancelRename() { renaming = nil }

    // MARK: 拖出

    /// 拖这一行时带走什么：这一行在多选里就带走全部选中的，否则只带这一行
    public func dragRefs(forRow index: Int) -> [ShelfFileRef] {
        guard rows.indices.contains(index) else { return [] }
        return selected.contains(index) ? rows.filter { selected.contains($0.id) }.map(\.ref) : [rows[index].ref]
    }

    public func dragItems(forRow index: Int) -> [ClipDragItem] { dragRefs(forRow: index).map { .file($0.url) } }

    // MARK: 按键

    /// 文件架视图收到的按键，返回 true = 已处理。Esc 逐层退：改名 → 菜单（发送 → 动作）→ 多选 → 关窗（返回 false 由控制器关）
    public func handle(_ k: HomeKey) -> Bool {
        if k.composing { return false }
        if renaming != nil {
            if k.keyCode == 53 { cancelRename(); return true }
            if k.keyCode == 36 || k.keyCode == 76 { commitRename(); return true }
            return false                                     // 其余按键交给输入框
        }
        if k.keyCode == 6, k.command, !k.option, !k.control, !k.shift, toast?.canUndo == true { onUndo?(); return true }
        if var m = menu {
            let ev = m.menu.handle(k)
            if ev == .unhandled { return false }
            menu = ev == .close ? nil : RowMenu(rowID: m.rowID, menu: m.menu)
            apply(ev)
            return true
        }
        if k.keyCode == 53 {
            if isMultiSelecting { clearSelection(); return true }
            return false
        }
        guard !k.command, !k.option, !k.control else { return false }
        switch k.keyCode {
        case 126, 125:
            let d = k.keyCode == 126 ? -1 : 1
            if k.shift { extend(by: d) } else if !rows.isEmpty { highlighted = (highlighted + d + rows.count) % rows.count }
            return true
        case 36, 76: return openMenu(startWithSend: true)
        case 124: return openMenu(startWithSend: false)
        default: return false
        }
    }
}

// MARK: - 视图

public struct ShelfView: View {
    @ObservedObject var model: ShelfViewModel
    @ObservedObject private var lang = LanguageStore.shared
    public var iconPath: (String) -> String? = { _ in nil }
    public init(model: ShelfViewModel, iconPath: @escaping (String) -> String? = { _ in nil }) { self.model = model; self.iconPath = iconPath }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 2) {
                        section(.favorite)
                        section(.temp)
                    }
                    .padding(ZSpace.s2)
                }
                .onChange(of: model.highlighted) { _, new in withAnimation(nil) { proxy.scrollTo(new) } }
                .onChange(of: model.menu) { _, m in if let m { withAnimation(nil) { proxy.scrollTo(m.rowID) } } }
            }
            .frame(height: min(estimatedHeight, 460))
            if let t = model.toast {
                PanelDivider()
                HStack(spacing: ZSpace.s3) {
                    Image(systemName: "checkmark.circle").font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                    Text(t.message).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text1).lineLimit(1)
                    Spacer(minLength: 0)
                    if t.canUndo {
                        Button(action: { model.onUndo?() }) {
                            Text(L("撤销")).font(.system(size: ZSize.meta, weight: .medium)).foregroundStyle(ZapthenStyle.accent)
                        }
                        .buttonStyle(.plain)
                        Keycap(text: "⌘Z")
                    }
                }
                .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s2)
            }
            PanelDivider()
            HStack(spacing: ZSpace.s3) {
                Text(footerText).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if model.oldCount > 0 {
                    Button(action: { model.onCleanOld?() }) {
                        Text(L("清掉旧的")).font(.system(size: ZSize.label, weight: .medium)).foregroundStyle(ZapthenStyle.accent)
                    }
                    .buttonStyle(.plain)
                }
                Button(action: { model.onOpenFolder?() }) {
                    Image(systemName: "folder").font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2)
                }
                .buttonStyle(.plain)
                .help(L("在访达中打开文件架"))
            }
            .font(.system(size: ZSize.label))
            .foregroundStyle(ZapthenStyle.text2)
            .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s2)
        }
    }

    private var footerText: String {
        if model.isMultiSelecting { return L("已选 %lld 个 · ↩ 发送… · 拖动会一起带走 · Esc 退出多选", model.selected.count) }
        return L("↩ 发送… · → 更多 · ⌘ 点选多选 · 文件拖进来就放好")
    }

    /// 滚动区高度的估算：每行固定高度，区标题 + 空位提示 + 展开的菜单行
    private var estimatedHeight: CGFloat {
        var h: CGFloat = ZSpace.s2 * 2
        for area in ShelfArea.allCases {
            let n = model.rows(in: area).count
            h += 28 + (n == 0 ? 44 : CGFloat(n) * (ZRow.panel + 2))
        }
        if let m = model.menu { h += CGFloat(m.menu.count) * (ZRow.panel - 2) }
        return h
    }

    @ViewBuilder private func section(_ area: ShelfArea) -> some View {
        let items = model.rows(in: area)
        VStack(spacing: 2) {
            HStack(spacing: ZSpace.s2) {
                Image(systemName: area.symbol).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3)
                Text(area.title).font(.system(size: ZSize.label, weight: .semibold)).tracking(0.3).foregroundStyle(ZapthenStyle.text2)
                Text(area == .favorite ? L("复制一份进来，原文件不动") : L("移进来，按住 ⌥ 改成复制")).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3).lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(height: 28)
            .padding(.horizontal, ZSpace.s2)
            if items.isEmpty {
                Text(area == .favorite ? L("把名片、公司介绍拖到这里") : L("不知道放哪的文件，先拖到这里"))
                    .font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text3)
                    .frame(maxWidth: .infinity).frame(height: 40)
                    .overlay(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).strokeBorder(ZapthenStyle.hairline, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                    .padding(.horizontal, ZSpace.s2)
            }
            ForEach(items) { row in VStack(spacing: 2) { rowBlock(row) }.id(row.id) }
        }
        .padding(.bottom, ZSpace.s1)
        .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(model.dropTarget == area ? ZapthenStyle.selFill : Color.clear))
        .onDrop(of: [UTType.fileURL], isTargeted: Binding(get: { model.dropTarget == area }, set: { model.dropTarget = $0 ? area : (model.dropTarget == area ? nil : model.dropTarget) })) { providers in
            ShelfDropLoader.load(providers) { urls in model.onDrop?(urls, area, NSEvent.modifierFlags.contains(.option)) }
            return true
        }
    }

    @ViewBuilder private func rowBlock(_ row: ShelfViewModel.Row) -> some View {
        let index = row.id
        Group {
            if let r = model.renaming, r.id == row.ref.id {
                ShelfRenameRow(ref: row.ref, text: Binding(get: { model.renaming?.text ?? "" }, set: { model.renaming?.text = $0 }),
                               commit: { model.commitRename() }, cancel: { model.cancelRename() })
            } else {
                ShelfRowView(ref: row.ref, highlighted: index == model.highlighted, selected: model.selected.contains(index), multi: model.isMultiSelecting)
                    .background(RowInteractionLayer(onClick: { mods in model.click(index: index, command: mods.contains(.command), shift: mods.contains(.shift)) },
                                                    dragItems: { model.dragItems(forRow: index) },
                                                    onDragBegan: { model.onDragBegan?(model.dragRefs(forRow: index)) },
                                                    onDragEnded: { model.onDragEnded?($0) }))
                    .contentShape(Rectangle())
                    .onTapGesture { model.click(index: index, command: NSEvent.modifierFlags.contains(.command), shift: NSEvent.modifierFlags.contains(.shift)) }
            }
        }
        if let rm = model.menu, rm.rowID == index {
            switch rm.menu.mode {
            case .actions:
                ForEach(Array(rm.menu.actions.enumerated()), id: \.offset) { k, a in
                    ShelfActionRow(action: a, highlighted: k == rm.menu.cursor)
                        .background(RowInteractionLayer(onClick: { _ in model.chooseMenu(option: k) },
                                                        dragItems: a == .drag ? { model.dragItems(forRow: index) } : nil,
                                                        onDragBegan: { model.onDragBegan?(model.dragRefs(forRow: index)) },
                                                        onDragEnded: { model.onDragEnded?($0) }))
                        .contentShape(Rectangle())
                        .onTapGesture { model.chooseMenu(option: k) }
                }
            case .send:
                ForEach(Array(rm.menu.sendOptions.enumerated()), id: \.element.id) { k, opt in
                    SendOptionRow(option: opt, highlighted: k == rm.menu.cursor, iconPath: iconPath)
                        .contentShape(Rectangle())
                        .onTapGesture { model.chooseMenu(option: k) }
                }
            }
        }
    }
}

/// 把拖进来的 NSItemProvider 读成文件地址
enum ShelfDropLoader {
    @MainActor
    static func load(_ providers: [NSItemProvider], done: @escaping @MainActor ([URL]) -> Void) {
        let group = DispatchGroup()
        let lock = NSLock()
        nonisolated(unsafe) var urls: [URL] = []
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                var url: URL?
                if let d = item as? Data { url = URL(dataRepresentation: d, relativeTo: nil) }
                else if let u = item as? URL { url = u }
                if let url { lock.lock(); urls.append(url); lock.unlock() }
                group.leave()
            }
        }
        group.notify(queue: .main) { MainActor.assumeIsolated { done(urls) } }
    }
}

struct ShelfRowView: View {
    let ref: ShelfFileRef
    let highlighted: Bool
    var selected = false
    var multi = false

    var body: some View {
        HStack(spacing: ZSpace.s3) {
            if selected {
                Image(systemName: "checkmark.circle.fill").font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.switchOn).frame(width: 24, height: 24)
            } else {
                Image(nsImage: AppIconCache.icon(ref.path)).resizable().frame(width: 24, height: 24)
            }
            Text(ref.displayName).font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text1).lineLimit(1).truncationMode(.middle).layoutPriority(2)
            Spacer(minLength: 8)
            if !ref.detail.isEmpty {
                Text(ref.detail).font(.system(size: ZSize.label)).foregroundStyle(ref.isOld ? ZapthenStyle.text1 : ZapthenStyle.text2)
                    .padding(.horizontal, ref.isOld ? ZSpace.s2 : 0).padding(.vertical, ref.isOld ? 2 : 0)
                    .background(ref.isOld ? AnyView(Capsule().fill(ZapthenStyle.chipFill)) : AnyView(EmptyView()))
                    .lineLimit(1).fixedSize().layoutPriority(3)
            }
            if highlighted, !multi { Keycap(text: "↩") }
        }
        .padding(.horizontal, ZSpace.s3)
        .frame(height: ZRow.panel)
        .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(highlighted || selected ? ZapthenStyle.selFill : Color.clear))
    }
}

/// 展开后的动作行（缩进显示在被选中的文件下面）
struct ShelfActionRow: View {
    let action: ShelfAction
    let highlighted: Bool

    var body: some View {
        HStack(spacing: ZSpace.s3) {
            Image(systemName: action.symbol).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2).frame(width: 18)
            Text(action.title).font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text1).lineLimit(1)
            if !action.detail.isEmpty { Text(action.detail).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3).lineLimit(1) }
            Spacer(minLength: 8)
            if highlighted { Keycap(text: "↩") }
        }
        .padding(.leading, 36).padding(.trailing, ZSpace.s3)
        .frame(height: ZRow.panel - 4)
        .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(highlighted ? ZapthenStyle.selFill : Color.clear))
    }
}

/// 改名：只改显示名，文件本身不动
struct ShelfRenameRow: View {
    let ref: ShelfFileRef
    @Binding var text: String
    let commit: () -> Void
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: ZSpace.s3) {
            Image(nsImage: AppIconCache.icon(ref.path)).resizable().frame(width: 24, height: 24)
            RenameField(text: $text, commit: commit, cancel: cancel).frame(height: 22)
            Text(L("回车保存")).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, ZSpace.s3)
        .frame(height: ZRow.panel)
        .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(ZapthenStyle.selFill))
        .overlay(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).strokeBorder(ZapthenStyle.hairline, lineWidth: 1))
    }
}

struct RenameField: NSViewRepresentable {
    @Binding var text: String
    let commit: () -> Void
    let cancel: () -> Void

    func makeNSView(context: Context) -> HomeTextField {
        let f = HomeTextField()
        f.font = .systemFont(ofSize: ZSize.body)
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.lineBreakMode = .byTruncatingTail
        f.cell?.usesSingleLineMode = true
        f.cell?.isScrollable = true
        f.stringValue = text
        f.selectAllOnFocus = true
        f.delegate = context.coordinator
        return f
    }

    func updateNSView(_ f: HomeTextField, context: Context) {
        context.coordinator.parent = self
        if f.stringValue != text, f.currentEditor() == nil { f.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: RenameField
        init(_ p: RenameField) { parent = p }
        func controlTextDidChange(_ obj: Notification) {
            guard let f = obj.object as? NSTextField else { return }
            parent.text = f.stringValue
        }
    }
}

// MARK: - 拖到菜单栏主图标时的落点提示

/// 把文件拖到菜单栏主图标上时，图标下面浮出的小提示：松手就放进临时
public struct ShelfDropHintView: View {
    public init() {}
    public var body: some View {
        HStack(spacing: ZSpace.s3) {
            Image(systemName: "tray.and.arrow.down").font(.system(size: ZSize.row)).foregroundStyle(ZapthenStyle.text1)
            VStack(alignment: .leading, spacing: 1) {
                Text(L("松手放进文件架")).font(.system(size: ZSize.row, weight: .medium)).foregroundStyle(ZapthenStyle.text1).lineLimit(1)
                Text(L("临时 · 按住 ⌥ 复制一份")).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2).lineLimit(1)
            }
        }
        .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s3)
        .panelSurface()
        .padding(PanelMetrics.shadowInset)
    }
}

/// 0.34.0：拖放提示在浮层层里的登记（形态、层级、位置算式与 0.33 里的 ShelfDropHint 一致，不做淡入淡出）
public enum ShelfDropHintOverlay {
    public static let id = "shelf.dropHint"
    @MainActor
    public static func spec(below anchor: CGRect) -> OverlaySpec {
        var spec = OverlaySpec(id: id, kind: .passthrough, dismissal: .persistent) { ShelfDropHintView() }
        spec.fade = 0
        spec.placement = { _, size in OverlayGeometry.belowWindow(anchor, size: size) }
        return spec
    }
}
