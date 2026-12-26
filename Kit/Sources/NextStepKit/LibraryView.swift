import SwiftUI
import AppKit
import ImageIO
import ItemsCore

// 卡 15：「剪贴板与笔记」窗口的界面。左栏列表（搜索 + 筛选），右栏预览 / 编辑，顶部四个标签。
// 键盘：列表有焦点时 ↩ 贴到前台、⌘C 复制、⌫ 删除（要再点一次确认）；⌘F 搜索、⌘1–4 切标签。

enum LibraryMetrics {
    static let minSize = CGSize(width: 780, height: 500)
    static let defaultSize = CGSize(width: 900, height: 620)
    static let listWidth: CGFloat = 330
}

/// 缩略图（ImageIO 直接降采样，不把 20 MB 的原图整张解出来）
enum LibraryThumbs {
    nonisolated(unsafe) private static let cache = NSCache<NSString, NSImage>()

    static func image(path: String, maxPixel: Int = 96) -> NSImage? {
        let key = "\(path)#\(maxPixel)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxPixel]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        cache.setObject(img, forKey: key)
        return img
    }
}

public struct LibraryView: View {
    @ObservedObject var model: LibraryModel
    @ObservedObject private var lang = LanguageStore.shared
    @FocusState private var searchFocused: Bool
    @StateObject private var editor = NoteEditorHandle()
    public init(model: LibraryModel) { self.model = model }

    public var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if model.tab == .clipboard { TagBar(model: model); Divider() }
            if let nudge = model.nudge { CloudNudgeRow(nudge: nudge) }
            HStack(spacing: 0) {
                leftColumn.frame(width: LibraryMetrics.listWidth)
                Divider()
                rightColumn.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .bottom) { toast }
        .background(shortcuts)
        .frame(minWidth: LibraryMetrics.minSize.width, idealWidth: LibraryMetrics.defaultSize.width, maxWidth: .infinity,
               minHeight: LibraryMetrics.minSize.height, idealHeight: LibraryMetrics.defaultSize.height, maxHeight: .infinity)
    }

    // MARK: 顶部

    private var header: some View {
        HStack(spacing: ZSpace.s3) {
            Picker("", selection: $model.tab) {
                ForEach(LibraryWindowTab.allCases) { t in
                    Label(t.title, systemImage: t.symbol).tag(t)
                }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()   // 2026-11-27：原写死 340 宽，日 / 德 / 法 / 西的标签被裁
            Spacer(minLength: 8)
            if model.tab == .notes {
                Button { model.newNote(via: .button) } label: { Label(L("新建笔记"), systemImage: "square.and.pencil") }
                    .buttonStyle(.borderedProminent).tint(ZapthenStyle.accent)
                    .help(L("新建笔记（⌘N）"))
            }
            if model.tab == .clipboard { clearHistoryControl }
            if model.tab == .snippets {
                Button { model.newSnippet() } label: { Label(L("新建片段"), systemImage: "plus") }
                Button { model.importFromShotbox() } label: { Label(L("从 Shotbox 导入"), systemImage: "square.and.arrow.down") }
                    .help(model.importNote.isEmpty ? L("只读取，不改动 Shotbox 里的任何数据；像密钥的会自动标成密钥") : model.importNote)
            }
        }
        .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s3)
    }

    @ViewBuilder private var clearHistoryControl: some View {
        if model.confirming == .clearHistory {
            Text(model.clearHistoryPrompt).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
            Button(L("清空")) { model.requestClearHistory() }.foregroundStyle(.red)
            Button(L("取消")) { model.cancelConfirm() }
        } else {
            Button { model.requestClearHistory() } label: { Label(L("清空历史"), systemImage: "trash") }
                .disabled(model.clipCount == 0)
        }
    }

    // MARK: 左栏

    private var leftColumn: some View {
        VStack(spacing: 0) {
            HStack(spacing: ZSpace.s2) {
                Image(systemName: "magnifyingglass").font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                TextField(L("搜索"), text: $model.query).textFieldStyle(.plain).font(.system(size: ZSize.body)).focused($searchFocused)
                if !model.query.isEmpty {
                    Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(ZapthenStyle.text3) }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, ZSpace.s3).padding(.vertical, ZSpace.s2)
            .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(Color(nsColor: .quaternarySystemFill)))
            .padding(.horizontal, ZSpace.s3).padding(.top, ZSpace.s3).padding(.bottom, ZSpace.s2)
            if model.tab != .snippets { filters }
            Divider().opacity(0.6)
            if model.tab == .snippets { snippetList } else { itemList }
        }
    }

    /// 2026-11-27：日 / 德 / 法 / 西的类型分段加「来源」菜单放不下左栏，整行被裁；放不下时来源菜单只留图标
    private var filters: some View {
        ViewThatFits(in: .horizontal) {
            filterRow(sourceTitle: true)
            filterRow(sourceTitle: false)
            filterRow(sourceTitle: false, compactType: true)
        }
        .padding(.horizontal, ZSpace.s3).padding(.bottom, ZSpace.s2)
    }

    private func filterRow(sourceTitle: Bool, compactType: Bool = false) -> some View {
        HStack(spacing: ZSpace.s2) {
            if model.tab == .clipboard {
                if compactType {
                    Picker("", selection: $model.typeFilter) {
                        ForEach(LibraryTypeFilter.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.menu).labelsHidden().fixedSize()
                } else {
                    Picker("", selection: $model.typeFilter) {
                        ForEach(LibraryTypeFilter.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }
            Menu {
                Button(L("全部来源")) { model.appFilter = nil }
                Divider()
                ForEach(model.appChoices) { c in
                    Button("\(c.name) (\(c.count))") { model.appFilter = c.app }
                }
            } label: {
                let title = model.appChoices.first(where: { $0.app == model.appFilter })?.name ?? L("来源")
                if sourceTitle {
                    Label(title, systemImage: "app.badge").font(.system(size: ZSize.meta)).lineLimit(1)
                } else {
                    Image(systemName: "app.badge").font(.system(size: ZSize.meta)).help(title)
                }
            }
            .menuStyle(.borderlessButton).fixedSize()
            .disabled(model.appChoices.isEmpty)
            Spacer(minLength: 0)
        }
    }

    private var itemList: some View {
        Group {
            if model.rows.isEmpty {
                emptyState
            } else {
                List(model.rows, selection: $model.selection) { row in
                    Group { if model.tab == .notes { NoteRowView(row: row) } else { LibraryRowView(row: row, tags: model.tagColors(of: row)) } }
                        .tag(row.id)
                        .listRowInsets(EdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 6))
                }
                .listStyle(.plain)
                .contextMenu(forSelectionType: String.self) { ids in
                    rowMenu(ids)
                } primaryAction: { _ in model.paste() }
                .modifier(LibraryKeys(model: model))
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: ZSpace.s2) {
            Spacer()
            Image(systemName: model.tab.symbol).font(.system(size: ZSize.glyph)).foregroundStyle(ZapthenStyle.text2)
            Text(model.emptyText).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2).multilineTextAlignment(.center).padding(.horizontal, ZSpace.s6)
            if model.tab == .notes, model.trimmedQuery.isEmpty {
                Button { model.newNote(via: .button) } label: { Label(L("新建笔记"), systemImage: "square.and.pencil") }
                    .buttonStyle(.borderedProminent).tint(ZapthenStyle.accent).padding(.top, ZSpace.s1)
                Text(L("也可以在随手面板里打一句话，⌘回车记成笔记。")).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2)
                    .multilineTextAlignment(.center).padding(.horizontal, ZSpace.s6)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var snippetList: some View {
        Group {
            if model.snippets.isEmpty && !model.draftActive {
                emptyState
            } else {
                List(selection: $model.selection) {
                    ForEach(model.snippets) { s in
                        SnippetListRow(snippet: s).tag(s.id)
                            .listRowInsets(EdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 6))
                    }
                    .onMove { model.moveSnippets(from: $0, to: $1) }
                }
                .listStyle(.plain)
                .contextMenu(forSelectionType: String.self) { ids in rowMenu(ids) } primaryAction: { _ in model.paste() }
                .modifier(LibraryKeys(model: model))
            }
        }
    }

    @ViewBuilder private func rowMenu(_ ids: Set<String>) -> some View {
        if !ids.isEmpty {
            if ids.count == 1 {
                Button(L("贴到前台")) { model.paste() }
                Button(L("复制")) { model.copy() }
                Divider()
            }
            if model.tab != .snippets {
                if model.tab != .notes { Button(L("记成笔记")) { model.saveAsNotes() } }
                Button(L("存成片段")) { model.saveAsSnippet() }
            }
            if model.tab == .clipboard {
                Menu(L("标签")) {
                    ForEach(model.tags) { t in
                        Toggle(t.name, isOn: Binding(get: { model.mark(t) == .all }, set: { _ in model.toggleTag(t) }))
                    }
                    if !model.tags.isEmpty { Divider() }
                    Button(L("加新标签…")) { model.tagPickerShown = true }
                }
            }
            Button(model.selectionIsPinned ? L("取消固定") : L("固定")) { model.togglePin() }
            Divider()
            Button(L("删除"), role: .destructive) { model.requestDelete() }
        }
    }

    // MARK: 右栏

    @ViewBuilder private var rightColumn: some View {
        switch model.tab {
        case .snippets: snippetPane
        default:
            if model.selection.count > 1 {
                multiPane
            } else if model.tab == .notes, let p = model.preview {
                notePane(p)
            } else if model.tab == .notes {
                VStack(spacing: ZSpace.s3) {
                    Spacer()
                    Text(L("选一条笔记，或新建一条")).font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text2)
                    Button { model.newNote(via: .button) } label: { Label(L("新建笔记"), systemImage: "square.and.pencil") }
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else if let p = model.preview {
                VStack(spacing: 0) {
                    previewBody(p)
                    Divider()
                    actionBar
                }
            } else {
                VStack { Spacer(); Text(L("选一条看看")).font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text2); Spacer() }
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var multiPane: some View {
        VStack(spacing: 0) {
            VStack(spacing: ZSpace.s2) {
                Spacer()
                Image(systemName: "checklist").font(.system(size: ZSize.glyph)).foregroundStyle(ZapthenStyle.text2)
                Text(L("已选 %lld 条", model.selectedCount)).font(.system(size: ZSize.row, weight: .medium))
                Spacer()
            }
            .frame(maxWidth: .infinity)
            Divider()
            actionBar
        }
    }

    @ViewBuilder private func previewBody(_ p: LibraryPreview) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: ZSpace.s1) {
                HStack(spacing: ZSpace.s2) {
                    Text(p.timeLine).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3)
                    if let s = p.imageSize { Text(s).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3) }
                }
                if let title = p.item.title, !title.isEmpty {
                    if let u = p.item.url, URL(string: u) != nil {
                        Button { model.openLink() } label: {
                            Text(title).font(.system(size: ZSize.meta, weight: .medium)).lineLimit(2).multilineTextAlignment(.leading)
                        }
                        .buttonStyle(.plain).foregroundStyle(ZapthenStyle.accent).help(L("在浏览器里打开"))
                    } else {
                        Text(title).font(.system(size: ZSize.meta, weight: .medium)).lineLimit(2)
                    }
                }
                if let s = p.sourceLine { Text(s).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2).lineLimit(1) }
                let mine = model.selectedRows.first.map(model.tagColors) ?? []
                if model.tab == .clipboard, !mine.isEmpty {
                    HStack(spacing: ZSpace.s3) {
                        ForEach(mine) { t in HStack(spacing: ZSpace.s1) { TagDot(color: t.color, size: 8); Text(t.name).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2) } }
                    }
                    .lineLimit(1).padding(.top, 2)
                }
            }
            .padding(.horizontal, ZSpace.s4).padding(.top, ZSpace.s4).padding(.bottom, ZSpace.s3)
            Divider().opacity(0.5)
            Group {
                if p.shape == .image { imagePreview(p) }
                else { textPreview(p) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func textPreview(_ p: LibraryPreview) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ZSpace.s2) {
                if p.shape == .link {
                    Text(p.item.text).font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.accent).textSelection(.enabled)
                } else {
                    Text(p.item.text).font(.system(size: ZSize.body)).textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(ZSpace.s4)
        }
    }

    // MARK: 笔记（0.21.0）

    private func notePane(_ p: LibraryPreview) -> some View {
        VStack(spacing: 0) {
            noteMeta(p)
            Divider().opacity(0.5)
            formatBar
            NoteEditorView(text: $model.noteText, docID: model.editingNoteID, focusToken: model.noteFocusToken,
                           imageResolver: { model.noteImage(path: $0) },
                           onFormat: { model.trackNoteFormat($0) },
                           onPasteImage: { model.attachPastedImage($0) },
                           onOpenURL: { model.onOpenLink?($0) },
                           onBlur: { model.commitEdits() },
                           handle: editor)
                .padding(.horizontal, ZSpace.s3)
            strayAttachmentStrip
            Divider()
            actionBar
        }
    }

    private func noteMeta(_ p: LibraryPreview) -> some View {
        HStack(spacing: ZSpace.s2) {
            Text(L("更新于 %@", p.timeLine)).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3)
            if let s = p.sourceLine { Text(s).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2).lineLimit(1) }
            if let title = p.item.title, !title.isEmpty {
                if let u = p.item.url, URL(string: u) != nil {
                    Button { model.openLink() } label: { Text(title).font(.system(size: ZSize.label)).lineLimit(1) }
                        .buttonStyle(.plain).foregroundStyle(ZapthenStyle.accent).help(L("在浏览器里打开"))
                } else {
                    Text(title).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Text(L("%lld 字", NoteText.charCount(model.noteText))).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3)
        }
        .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s2)
    }

    private var formatBar: some View {
        HStack(spacing: 2) {
            Menu {
                Button(L("标题 1")) { editor.format(.heading, level: 1) }
                Button(L("标题 2")) { editor.format(.heading, level: 2) }
                Button(L("标题 3")) { editor.format(.heading, level: 3) }
            } label: { Image(systemName: "textformat.size").frame(width: 22, height: 20) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(L("标题"))
            formatButton("bold", L("粗体（⌘B）"), .bold)
            formatButton("italic", L("斜体（⌘I）"), .italic)
            formatButton("strikethrough", L("删除线（⌘⇧X）"), .strike)
            formatButton("chevron.left.forwardslash.chevron.right", L("行内代码（⌘E）"), .code)
            formatButton("link", L("链接（⌘K）"), .link)
            Divider().frame(height: 14).padding(.horizontal, ZSpace.s1)
            formatButton("list.bullet", L("无序列表（⌘⇧8）"), .bullet)
            formatButton("list.number", L("有序列表（⌘⇧7）"), .ordered)
            formatButton("checklist", L("待办（⌘⇧9）"), .todo)
            formatButton("text.quote", L("引用（⌘⇧B）"), .quote)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, ZSpace.s3).padding(.vertical, ZSpace.s1)
    }

    private func formatButton(_ symbol: String, _ help: String, _ f: NoteFormat) -> some View {
        Button { editor.format(f) } label: { Image(systemName: symbol).frame(width: 22, height: 20) }
            .buttonStyle(.borderless)
            .help(help)
            .accessibilityLabel(help)
    }

    /// 正文里没有用 `![](…)` 引用的附件（快捷笔记 ⌥回车带的图）：缩略图列在编辑区下面，点一下用系统默认 App 打开
    @ViewBuilder private var strayAttachmentStrip: some View {
        let list = model.strayAttachments
        if !list.isEmpty {
            HStack(spacing: ZSpace.s2) {
                ForEach(Array(list.enumerated()), id: \.offset) { _, item in
                    Group {
                        if let img = LibraryThumbs.image(path: item.url.path, maxPixel: 160) {
                            Image(nsImage: img).resizable().scaledToFill()
                        } else {
                            Image(systemName: "doc").font(.system(size: ZSize.query)).foregroundStyle(ZapthenStyle.text2)
                        }
                    }
                    .frame(width: 64, height: 64)
                    .background(Color(nsColor: .quaternarySystemFill))
                    .clipShape(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous))
                    .contentShape(Rectangle())
                    .onTapGesture { model.onOpenLink?(item.url) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s2)
        }
    }

    @ViewBuilder private func imagePreview(_ p: LibraryPreview) -> some View {
        if p.tooLarge {
            VStack(spacing: ZSpace.s2) {
                Image(systemName: "photo.badge.exclamationmark").font(.system(size: ZSize.glyph)).foregroundStyle(ZapthenStyle.text2)
                Text(L("这张图超过 20 MB，没有保存。")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
            }
        } else if let url = p.imageURL, let img = NSImage(contentsOf: url) {
            VStack(spacing: 0) {
                ZoomableImage(image: img)
                QRFoundBar(path: url.path) { action, text in model.onQR?(action, text) }
            }
        } else {
            VStack(spacing: ZSpace.s2) {
                Image(systemName: "photo").font(.system(size: ZSize.glyph)).foregroundStyle(ZapthenStyle.text2)
                Text(L("找不到这张图的文件")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
            }
        }
    }

    // MARK: 动作条

    private var actionBar: some View {
        HStack(spacing: ZSpace.s2) {
            if model.confirming == .delete {
                Text(model.selectedCount > 1 ? L("确定删除这 %lld 条？", model.selectedCount) : L("确定删除这条？")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                Button(L("删除")) { model.requestDelete() }.foregroundStyle(.red)
                Button(L("取消")) { model.cancelConfirm() }
            } else {
                Button { model.paste() } label: { Label(L("贴到前台"), systemImage: "arrow.down.doc") }
                    .buttonStyle(.borderedProminent).tint(ZapthenStyle.accent).disabled(!model.canPasteOrCopy)
                Button { model.copy() } label: { Label(L("复制"), systemImage: "doc.on.doc") }.disabled(!model.canPasteOrCopy)
                if model.tab != .notes { iconButton("note.text", L("记成笔记")) { model.saveAsNotes() } }
                iconButton("text.quote", L("存成片段"), disabled: model.selectedRows.allSatisfy { $0.shape == .image }) { model.saveAsSnippet() }
                if model.tab == .clipboard {
                    iconButton("tag", L("标签（⌘T）")) { model.tagPickerShown = true }
                        .popover(isPresented: $model.tagPickerShown, arrowEdge: .top) { TagPicker(model: model, done: { model.tagPickerShown = false }) }
                }
                iconButton(model.selectionIsPinned ? "pin.slash" : "pin", model.selectionIsPinned ? L("取消固定") : L("固定")) { model.togglePin() }
                if let p = model.preview, p.shape == .image, !p.tooLarge {
                    iconButton("folder", L("在访达中显示")) { model.revealImage() }
                    if model.shotboxAvailable() {
                        iconButton("arrow.up.forward.app", L("用 Shotbox 打开")) { model.openInShotbox() }
                    }
                }
                Spacer(minLength: 0)
                iconButton("trash", L("删除"), tint: .red) { model.requestDelete() }
            }
        }
        .controlSize(.small)
        .labelStyle(.titleAndIcon)
        .padding(.horizontal, ZSpace.s3).padding(.vertical, ZSpace.s2)
        .lineLimit(1)
    }

    /// 只有图标的小按钮（文字放在悬停提示和右键菜单里，右栏窄时也排得下）
    private func iconButton(_ symbol: String, _ help: String, tint: Color? = nil, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 16) }
            .foregroundStyle(tint ?? Color.primary)
            .help(help)
            .accessibilityLabel(help)
            .disabled(disabled)
    }

    // MARK: 片段

    private var snippetPane: some View {
        Group {
            if model.draftActive {
                VStack(spacing: 0) {
                    snippetEditor
                    Divider()
                    snippetBar
                }
            } else {
                VStack { Spacer(); Text(L("选一个片段来改，或新建一个")).font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text2); Spacer() }
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var snippetEditor: some View {
        VStack(alignment: .leading, spacing: ZSpace.s3) {
            labeled(L("名称")) {
                TextField("", text: $model.draft.title, prompt: Text(L("给这条片段起个名字"))).textFieldStyle(.roundedBorder)
            }
            VStack(alignment: .leading, spacing: ZSpace.s1) {
                labeled(L("缩写")) {
                    TextField("", text: $model.draft.abbr, prompt: Text(L("可选，如 ;dd"))).textFieldStyle(.roundedBorder)
                }
                if let p = model.abbrProblem {
                    Text(p.text).font(.system(size: ZSize.label)).foregroundStyle(Color.orange).padding(.leading, Self.labelWidth + ZSpace.s2)
                } else {
                    Text(L("打开「输入缩写自动展开」后，打出缩写就换成正文")).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2).padding(.leading, Self.labelWidth + ZSpace.s2)
                }
            }
            Toggle(L("这是密钥"), isOn: $model.draft.isSecret).toggleStyle(.switch).tint(ZapthenStyle.switchOn)
            if model.draft.isSecret {
                SecureField(L("正文"), text: $model.draft.body, prompt: Text(model.draft.hadSecretBody ? L("已保存在钥匙串，留空则不改") : ""))
                    .textFieldStyle(.roundedBorder)
                Text(L("密钥的正文只存进钥匙串，列表和预览里只显示标题。")).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2)
            } else {
                TextEditor(text: $model.draft.body)
                    .font(.system(size: ZSize.body)).scrollContentBackground(.hidden).padding(ZSpace.s2)
                    .background(RoundedRectangle(cornerRadius: ZRadius.control, style: .continuous).fill(Color(nsColor: .quaternarySystemFill)))
                    .frame(maxHeight: .infinity)
                placeholderRow
            }
            Toggle(L("置顶到粘贴列表"), isOn: $model.draft.pinned).toggleStyle(.switch).tint(ZapthenStyle.switchOn)
            Spacer(minLength: 0)
        }
        .padding(ZSpace.s4)
    }

    static let labelWidth: CGFloat = 40

    /// 可插入的占位符和各自的一句说明（悬停时显示）
    static var placeholders: [(token: String, help: String)] {
        [("{date}", L("今天的日期")), ("{time}", L("现在的时间")), ("{clipboard}", L("剪贴板里的文字")), ("{cursor}", L("展开后光标停在这里"))]
    }

    private func labeled<F: View>(_ label: String, @ViewBuilder _ field: () -> F) -> some View {
        HStack(spacing: ZSpace.s2) {
            Text(label).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2).frame(width: Self.labelWidth, alignment: .trailing)
            field()
        }
    }

    /// 正文下面的占位符说明：点一下把它接到正文末尾
    private var placeholderRow: some View {
        HStack(spacing: ZSpace.s2) {
            Text(L("占位符（点一下插入）")).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2)
            ForEach(Self.placeholders, id: \.token) { item in
                Button { model.draft.body += item.token } label: {
                    Text(item.token).font(.system(size: ZSize.label, design: .monospaced))
                        .padding(.horizontal, ZSpace.s2).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: ZRadius.key, style: .continuous).fill(ZapthenStyle.chipFill))
                }
                .buttonStyle(.plain)
                .help(item.help)
            }
            Spacer(minLength: 0)
        }
    }

    private var snippetBar: some View {
        HStack(spacing: ZSpace.s2) {
            if model.confirming == .delete {
                Text(L("确定删除这条？")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                Button(L("删除")) { model.requestDelete() }.foregroundStyle(.red)
                Button(L("取消")) { model.cancelConfirm() }
            } else {
                Button(L("保存")) { model.saveDraft() }
                    .buttonStyle(.borderedProminent).tint(ZapthenStyle.accent).disabled(!model.canSaveDraft || !model.draftDirty)
                if model.draft.id != nil {
                    Button { model.paste() } label: { Label(L("贴到前台"), systemImage: "arrow.down.doc") }
                    Button { model.copy() } label: { Label(L("复制"), systemImage: "doc.on.doc") }
                }
                Spacer(minLength: 0)
                if model.draft.id != nil {
                    Button { model.requestDelete() } label: { Label(L("删除"), systemImage: "trash") }.foregroundStyle(.red)
                }
            }
        }
        .controlSize(.small)
        .padding(.horizontal, ZSpace.s3).padding(.vertical, ZSpace.s2)
    }

    // MARK: 杂项

    @ViewBuilder private var toast: some View {
        if let t = model.toast {
            HStack(spacing: ZSpace.s3) {
                Text(t).font(.system(size: ZSize.meta, weight: .medium))
                if model.undoCount > 0 {
                    Button(L("撤销")) { model.undoDelete() }.buttonStyle(.plain).font(.system(size: ZSize.meta, weight: .semibold)).foregroundStyle(ZapthenStyle.accent)
                }
            }
            .padding(.horizontal, ZSpace.s3).padding(.vertical, ZSpace.s2)
                .background(Capsule().fill(.regularMaterial))
                .overlay(Capsule().strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
                .padding(.bottom, 50)
                .transition(.opacity)
        }
    }

    /// 隐藏按钮承载窗口级快捷键：⌘F 搜索，⌘1–4 切标签
    private var shortcuts: some View {
        ZStack {
            Button("") { searchFocused = true }.keyboardShortcut("f", modifiers: .command)
            Button("") { model.newNote(via: .cmdN) }.keyboardShortcut("n", modifiers: .command)
            Button("") { model.tab = .clipboard }.keyboardShortcut("1", modifiers: .command)
            Button("") { model.tab = .notes }.keyboardShortcut("2", modifiers: .command)
            Button("") { model.tab = .excerpts }.keyboardShortcut("3", modifiers: .command)
            Button("") { model.tab = .snippets }.keyboardShortcut("4", modifiers: .command)
            Button("") { if model.tab == .clipboard, model.selectedCount > 0 { model.tagPickerShown = true } }.keyboardShortcut("t", modifiers: .command)
            Button("") { model.stepTag(-1) }.keyboardShortcut("[", modifiers: .command)
            Button("") { model.stepTag(1) }.keyboardShortcut("]", modifiers: .command)
        }
        .opacity(0).allowsHitTesting(false)
    }
}

/// 列表有焦点时的键：↩ 贴到前台、⌘C 复制、⌫ 删除
private struct LibraryKeys: ViewModifier {
    let model: LibraryModel
    func body(content: Content) -> some View {
        content
            .onKeyPress(.return) { model.canPasteOrCopy ? { model.paste(); return .handled }() : .ignored }
            .onKeyPress(.delete) { model.selectedCount > 0 ? { model.requestDelete(); return .handled }() : .ignored }
            .onKeyPress(characters: CharacterSet(charactersIn: "c"), phases: .down) { press in
                guard press.modifiers == .command, model.canPasteOrCopy else { return .ignored }
                model.copy()
                return .handled
            }
    }
}

struct LibraryRowView: View {
    let row: LibraryRow
    var tags: [ClipTag] = []

    var body: some View {
        HStack(spacing: ZSpace.s3) {
            leading
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(.system(size: ZSize.body)).lineLimit(1).truncationMode(.tail)
                Text(row.detail).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3).lineLimit(1)
            }
            Spacer(minLength: 4)
            if !tags.isEmpty {
                HStack(spacing: 2) { ForEach(tags.prefix(4)) { TagDot(color: $0.color, size: 8) } }
                    .help(tags.map(\.name).formatted(.list(type: .and, width: .narrow))).accessibilityElement().accessibilityLabel(tags.map(\.name).formatted(.list(type: .and, width: .narrow)))
            }
            if row.pinned { Image(systemName: "pin.fill").font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.accent) }
        }
        .padding(.vertical, ZSpace.s1)
    }

    @ViewBuilder private var leading: some View {
        if row.shape == .image {
            if let p = row.thumbPath, let img = LibraryThumbs.image(path: p) {
                Image(nsImage: img).resizable().scaledToFill().frame(width: 34, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: ZRadius.control, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: ZRadius.control, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
            } else {
                Image(systemName: row.tooLarge ? "photo.badge.exclamationmark" : "photo").font(.system(size: ZSize.row)).foregroundStyle(ZapthenStyle.text2).frame(width: 34, height: 34)
            }
        } else {
            Image(systemName: row.shape == .link ? "link" : (row.item.kind == .excerpt ? "quote.opening" : (row.item.kind == .note ? "note.text" : "text.alignleft")))
                .font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text2).frame(width: 34, height: 34)
        }
    }
}

/// 笔记列表的一行：标题（第一行）、时间 + 摘要
struct NoteRowView: View {
    let row: LibraryRow

    var body: some View {
        HStack(spacing: ZSpace.s3) {
            if row.shape == .image, let p = row.thumbPath, let img = LibraryThumbs.image(path: p) {
                Image(nsImage: img).resizable().scaledToFill().frame(width: 34, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: ZRadius.control, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(.system(size: ZSize.body, weight: .medium)).lineLimit(1).truncationMode(.tail)
                HStack(spacing: ZSpace.s2) {
                    Text(row.detail).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3).lineLimit(1).layoutPriority(1)
                    if !row.summary.isEmpty { Text(row.summary).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2).lineLimit(1).truncationMode(.tail) }
                }
            }
            Spacer(minLength: 4)
            if row.pinned { Image(systemName: "pin.fill").font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.accent) }
        }
        .padding(.vertical, ZSpace.s1)
    }
}

struct SnippetListRow: View {
    let snippet: SnippetRecord

    var body: some View {
        HStack(spacing: ZSpace.s3) {
            Image(systemName: snippet.isSecret ? "key.fill" : "text.alignleft").font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text2).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(snippet.title).font(.system(size: ZSize.body)).lineLimit(1)
                Text(snippet.isSecret ? "••••" : ClipListModel.oneLine(snippet.body, 40)).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3).lineLimit(1)
            }
            Spacer(minLength: 4)
            if let abbr = snippet.abbr {
                Text(abbr).font(.system(size: ZSize.label, design: .monospaced)).foregroundStyle(ZapthenStyle.text2)
                    .padding(.horizontal, ZSpace.s1).padding(.vertical, 2).background(Capsule().fill(ZapthenStyle.chipFill))
            }
            if snippet.isSecret {
                Text(L("密钥")).font(.system(size: ZSize.label, weight: .medium)).foregroundStyle(ZapthenStyle.text2)
                    .padding(.horizontal, ZSpace.s2).padding(.vertical, 2).background(Capsule().fill(ZapthenStyle.chipFill))
            }
            if snippet.pinned { Image(systemName: "pin.fill").font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.accent) }
        }
        .padding(.vertical, ZSpace.s1)
    }
}

/// 大图预览：默认适应窗口，点一下放到原始大小（可滚动），再点回来
struct ZoomableImage: View {
    let image: NSImage
    @State private var actual = false

    var body: some View {
        Group {
            if actual {
                ScrollView([.horizontal, .vertical]) { Image(nsImage: image).onTapGesture { actual = false } }
            } else {
                Image(nsImage: image).resizable().scaledToFit().padding(ZSpace.s4).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onTapGesture { actual = true }
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { actual.toggle() } label: { Image(systemName: actual ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") }
                .buttonStyle(.borderless).padding(ZSpace.s3).help(actual ? L("适应窗口") : L("原始大小"))
        }
        .background(Color(nsColor: .underPageBackgroundColor).opacity(0.5))
    }
}
