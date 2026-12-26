import Foundation
import AppKit
import ItemsCore

// 卡 15（0.16.0）：「剪贴板与笔记」独立窗口的数据与动作。
// 四个标签：剪贴板 / 笔记 / 摘录 / 片段。数据只读写卡 14 的 items 表与现有 clips / snippets；
// 列表筛选、排序、类型判断是纯函数（LibraryList），真正写剪贴板、贴到前台、打开访达这些副作用都由 App 层注入的闭包完成，
// 所以单测、离屏渲染、自检都不碰 NSPasteboard.general。

public enum LibraryWindowTab: String, CaseIterable, Sendable, Identifiable {
    case clipboard, notes, excerpts, snippets
    public var id: String { rawValue }
    public var title: String {
        switch self { case .clipboard: L("剪贴板"); case .notes: L("笔记"); case .excerpts: L("摘录"); case .snippets: L("片段") }
    }
    public var symbol: String {
        switch self { case .clipboard: "doc.on.clipboard"; case .notes: "note.text"; case .excerpts: "quote.opening"; case .snippets: "text.quote" }
    }
    /// 前三个标签对应 items 表里的类别；片段是独立的表
    public var itemKind: ItemKind? {
        switch self { case .clipboard: .clip; case .notes: .note; case .excerpts: .excerpt; case .snippets: nil }
    }
}

public enum ClipShape: String, Sendable { case text, link, image }

public enum LibraryTypeFilter: String, CaseIterable, Sendable, Identifiable {
    case all, text, link, image
    public var id: String { rawValue }
    public var title: String {
        switch self { case .all: L("全部"); case .text: L("文字"); case .link: L("链接"); case .image: L("图片") }
    }
    var shape: ItemQuery.Shape? {
        switch self { case .all: nil; case .text: .text; case .link: .link; case .image: .image }
    }
}

/// 列表里的一行
public struct LibraryRow: Identifiable, Equatable {
    public let id: String
    public let item: ItemRecord
    public let shape: ClipShape
    public let pinned: Bool
    public let title: String
    /// 0.21.0：笔记的摘要（标题之后的第一段文字）；其他类别为空
    public let summary: String
    public let detail: String
    /// 缩略图文件的绝对路径（图片条目）
    public let thumbPath: String?
    public let tooLarge: Bool
}

/// 选中的内容要怎么贴 / 复制：文字，或一张图（原文件 + 类型）
public enum LibraryContent: Equatable {
    case text(String)
    /// 0.21.0：笔记正文（Markdown）。复制 / 贴到前台时同时带纯 Markdown 和 HTML
    case markdown(String)
    case image(URL, ClipImageType)
}

/// 右栏预览
public struct LibraryPreview: Equatable {
    public let item: ItemRecord
    public let shape: ClipShape
    public let imageURL: URL?
    public let imageSize: String?
    public let tooLarge: Bool
    public let sourceLine: String?
    public let timeLine: String
}

public enum LibraryList {
    public static func isPinned(_ item: ItemRecord) -> Bool { item.extra["pinned"] == "1" }

    /// 类型：带图片附件或「图片过大未保存」= 图片；整条只有一个网址 = 链接；其余 = 文字
    public static func shape(of item: ItemRecord) -> ClipShape {
        if !item.attachments.isEmpty || item.extra["image"] != nil {
            if item.attachments.contains(where: { $0.type.hasPrefix("image/") }) || item.extra["image"] != nil { return .image }
        }
        let t = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty, !t.contains(where: \.isWhitespace), let u = URL(string: t), let s = u.scheme?.lowercased(), s == "http" || s == "https", t.contains("://") { return .link }
        return .text
    }

    /// 固定的排最上，其余按时间新的在前（笔记按最后修改时间，其余按创建时间）
    public static func sorted(_ items: [ItemRecord]) -> [ItemRecord] {
        func stamp(_ i: ItemRecord) -> Date { i.kind == .note ? i.updated : i.created }
        return items.enumerated().sorted { a, b in
            let pa = isPinned(a.element), pb = isPinned(b.element)
            if pa != pb { return pa }
            if stamp(a.element) != stamp(b.element) { return stamp(a.element) > stamp(b.element) }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// 合并两批结果（最近的 + 固定的）去重
    public static func merged(_ lists: [ItemRecord]...) -> [ItemRecord] {
        var seen = Set<String>(), out: [ItemRecord] = []
        for l in lists { for i in l where seen.insert(i.id).inserted { out.append(i) } }
        return out
    }

    public static func title(of item: ItemRecord, shape: ClipShape) -> String {
        switch shape {
        case .image:
            if item.extra["image"] == "too_large" { return L("图片过大未保存") }
            if let a = item.attachments.first, let w = a.width, let h = a.height { return L("图片 %@", "\(w)×\(h)") }
            return L("图片")
        case .link, .text:
            let one = ClipListModel.oneLine(item.text, 80)
            return one.isEmpty ? (item.title ?? "") : one
        }
    }

    public static func detail(of item: ItemRecord, now: Date) -> String {
        if item.kind == .note { return timeAgo(item.updated, now: now) }
        let source = item.appName.flatMap { $0.isEmpty ? nil : $0 } ?? item.site
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: Localizer.effectiveLanguage)
        f.unitsStyle = .short
        let ago = now.timeIntervalSince(item.created) < 45 ? L("刚刚") : f.localizedString(for: item.created, relativeTo: now)
        return [source, ago].compactMap { $0 }.joined(separator: " · ")
    }

    static func timeAgo(_ date: Date, now: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: Localizer.effectiveLanguage)
        f.unitsStyle = .short
        return now.timeIntervalSince(date) < 45 ? L("刚刚") : f.localizedString(for: date, relativeTo: now)
    }

    /// 缩略图：剪贴板图片有专门的 200 px 缩略图，笔记附件直接用原图（界面再缩小）
    public static func thumbPath(of item: ItemRecord, root: URL?) -> String? {
        guard let root, let a = item.attachments.first(where: { $0.type.hasPrefix("image/") }) else { return nil }
        if item.kind == .clip {
            let t = root.appendingPathComponent(ClipImageStore.thumbPath(for: a.path)).path
            if FileManager.default.fileExists(atPath: t) { return t }
        }
        return root.appendingPathComponent(a.path).path
    }

    public static func row(_ item: ItemRecord, root: URL?, now: Date) -> LibraryRow {
        let s = shape(of: item)
        var rowTitle = title(of: item, shape: s)
        var summary = ""
        if item.kind == .note {
            let ts = NoteText.titleAndSummary(item.text)
            rowTitle = ts.title.isEmpty ? (s == .image ? rowTitle : L("新笔记")) : ts.title
            summary = ts.summary
        }
        return LibraryRow(id: item.id, item: item, shape: s, pinned: isPinned(item), title: rowTitle, summary: summary,
                          detail: detail(of: item, now: now), thumbPath: thumbPath(of: item, root: root), tooLarge: item.extra["image"] == "too_large")
    }
}

public struct LibraryAppChoice: Identifiable, Equatable, Sendable {
    public let app: String
    public let name: String
    public let count: Int
    public var id: String { app }
}

@MainActor
public final class LibraryModel: ObservableObject {
    public static let tabKey = "libraryTab"

    public let store: Store
    public let service: SnippetService
    /// 卡 19：窗口顶部「存一份到云盘」的提示（App 层注入；没有就不提）
    public var nudge: CloudNudgeModel?
    private let defaults: UserDefaults
    let now: () -> Date

    @Published public var tab: LibraryWindowTab {
        didSet {
            guard tab != oldValue else { return }
            commitEdits()
            defaults.set(tab.rawValue, forKey: Self.tabKey)
            selection = []
            appFilter = nil
            typeFilter = .all
            tagFilter = nil
            confirming = nil
            reload()
        }
    }
    @Published public var query = "" { didSet { if query != oldValue { reload() } } }
    @Published public var typeFilter: LibraryTypeFilter = .all { didSet { if typeFilter != oldValue { reload() } } }
    @Published public var appFilter: String? { didSet { if appFilter != oldValue { reload() } } }
    /// 0.71.0：剪贴板标签（全部）和此刻只看哪一个（标签 id；nil = 全部）
    @Published public internal(set) var tags: [ClipTag] = []
    @Published public var tagFilter: String? { didSet { if tagFilter != oldValue { reload() } } }
    @Published public private(set) var rows: [LibraryRow] = []
    @Published public private(set) var snippets: [SnippetRecord] = []
    @Published public private(set) var appChoices: [LibraryAppChoice] = []
    @Published public private(set) var clipCount = 0
    @Published public var selection: Set<String> = [] { didSet { if selection != oldValue { selectionChanged(from: oldValue) } } }
    /// 二次确认中的危险动作（删除 / 清空历史）：点第一次进入确认，点第二次才执行
    public enum Confirming: Equatable { case delete, clearHistory }
    @Published public var confirming: Confirming?
    /// 0.71.0：「加标签」小框开没开
    @Published public var tagPickerShown = false
    @Published public var toast: String?
    @Published public var importNote = ""

    // 笔记编辑（停顿约 1 秒、失焦、切换、关窗都会存）
    @Published public var noteText = "" { didSet { if noteID != nil, noteText != noteSavedText { scheduleNoteSave() } } }
    private var noteSavedText = ""
    private var noteID: String?
    private var noteSaveWork: DispatchWorkItem?
    public static let noteSaveDelay: TimeInterval = 1.0
    /// 每加 1，编辑区把光标放进来（新建笔记后）
    @Published public private(set) var noteFocusToken = 0
    /// 当前在编辑的笔记 id
    public var editingNoteID: String? { noteID }
    // 笔记删除可撤销：先从库里删，附件文件留到撤销窗口过去才真删
    @Published public private(set) var undoCount = 0
    private var pendingDeleted: [ItemRecord] = []
    private var purgeWork: DispatchWorkItem?
    public static let undoWindow: TimeInterval = 8
    // 片段编辑
    @Published public var draft = SnippetDraft()
    @Published public private(set) var draftActive = false
    private var draftBaseline = SnippetDraft()

    // App 层注入的副作用
    /// 贴到前台：App 层负责关窗、把内容写进剪贴板（带自有标记）、贴回打开窗口前的 App
    public var onPaste: ((LibraryContent) -> Void)?
    public var onCopy: ((LibraryContent) -> Void)?
    public var onReveal: ((URL) -> Void)?
    public var onOpenInShotbox: ((URL) -> Void)?
    public var onOpenLink: ((URL) -> Void)?
    /// 卡 17：图片里识别出二维码 / 点了复制 / 点了打开
    public var onQR: ((QRAction, String) -> Void)?
    public var shotboxAvailable: () -> Bool = { false }
    public var shotboxDatabase: URL = ShotboxImport.defaultDatabase

    public var imageRoot: URL { store.items.baseDirectory }

    public init(store: Store, vault: SecretVault = KeychainVault(), defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init,
                tab: LibraryWindowTab? = nil) {
        self.store = store
        self.service = SnippetService(store: store, vault: vault)
        self.defaults = defaults
        self.now = now
        self.tab = tab ?? defaults.string(forKey: Self.tabKey).flatMap(LibraryWindowTab.init(rawValue:)) ?? .clipboard
        reload()
    }

    // MARK: 数据

    public var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    public func reload() {
        let count = (try? store.clipCount()) ?? 0
        if count != clipCount { clipCount = count }
        guard let kind = tab.itemKind else {
            let all = service.list()
            let q = trimmedQuery.lowercased()
            let shown = q.isEmpty ? all : all.filter { $0.title.lowercased().contains(q) || (!$0.isSecret && $0.body.lowercased().contains(q)) }
            if shown != snippets { snippets = shown }
            if !rows.isEmpty { rows = [] }
            if !appChoices.isEmpty { appChoices = [] }
            let ids = Set(snippets.map(\.id))
            if !selection.isSubset(of: ids) { selection = selection.intersection(ids) }
            return
        }
        if tab == .clipboard { reloadTags() }
        let shape = tab == .clipboard ? typeFilter.shape : nil
        let tag = tab == .clipboard ? activeTag?.name : nil
        let text = trimmedQuery.isEmpty ? nil : trimmedQuery
        var ask = ItemQuery(query: text, kind: kind, app: appFilter, limit: ItemQuery.maxLimit, shape: shape)
        ask.tag = tag
        let recent = (try? store.items.search(ask)) ?? []
        ask.pinnedOnly = true
        let pinned = (try? store.items.search(ask)) ?? []
        let t = now()
        let newRows = LibraryList.sorted(LibraryList.merged(recent, pinned)).map { LibraryList.row($0, root: imageRoot, now: t) }
        // 内容没变就不赋值：窗口开着时定时刷新，不让列表跟着闪
        if newRows.map(\.id) != rows.map(\.id) || newRows.map(\.item) != rows.map(\.item) { rows = newRows }
        let choices = ((try? store.items.appChoices(kind: kind)) ?? []).map { LibraryAppChoice(app: $0.app, name: $0.name, count: $0.count) }
        if choices != appChoices { appChoices = choices }
        if !snippets.isEmpty { snippets = [] }
        if let f = appFilter, !appChoices.contains(where: { $0.app == f }) { appFilter = nil }
        let ids = Set(rows.map(\.id))
        if !selection.isSubset(of: ids) { selection = selection.intersection(ids) }
    }

    public var selectedRows: [LibraryRow] { rows.filter { selection.contains($0.id) } }
    public var selectedSnippets: [SnippetRecord] { snippets.filter { selection.contains($0.id) } }
    public var selectedCount: Int { tab == .snippets ? selectedSnippets.count : selectedRows.count }

    public var preview: LibraryPreview? {
        guard tab != .snippets, selection.count == 1, let row = selectedRows.first else { return nil }
        let item = row.item
        let a = item.attachments.first(where: { $0.type.hasPrefix("image/") })
        var size: String?
        if let w = a?.width, let h = a?.height { size = "\(w)×\(h)" }
        let source = [item.appName.flatMap { $0.isEmpty ? nil : $0 }, item.site].compactMap { $0 }
        let f = DateFormatter()
        f.locale = Locale(identifier: Localizer.effectiveLanguage)
        f.dateStyle = .medium
        f.timeStyle = .short
        return LibraryPreview(item: item, shape: row.shape, imageURL: a.map { imageRoot.appendingPathComponent($0.path) }, imageSize: size,
                              tooLarge: row.tooLarge, sourceLine: source.isEmpty ? nil : source.joined(separator: " · "), timeLine: f.string(from: item.created))
    }

    // MARK: 选择变化 / 编辑

    private func selectionChanged(from old: Set<String>) {
        commitEdits(for: old)
        let leaving = noteID
        confirming = nil
        noteSaveWork?.cancel()
        if tab == .notes, selection.count == 1, let row = selectedRows.first {
            noteID = row.id; noteSavedText = row.item.text; noteText = row.item.text
        } else {
            noteID = nil; noteSavedText = ""; noteText = ""
        }
        if let leaving, leaving != noteID { removeNoteIfEmpty(leaving) }
        if tab == .snippets, selection.count == 1, let s = selectedSnippets.first {
            draft = SnippetDraft(s); draftBaseline = draft; draftActive = true
        } else if tab == .snippets, selection.isEmpty, draftActive, draft.id == nil {
            // 新建中：保留编辑框
        } else {
            draftActive = false
        }
    }

    /// 失焦 / 切换 / 关窗：笔记正文和片段草稿有改动就存
    public func commitEdits() { commitEdits(for: selection) }

    private func scheduleNoteSave() {
        noteSaveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.commitEdits() } }
        noteSaveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.noteSaveDelay, execute: work)
    }

    /// 关窗 / 隐藏：存好、清掉没写过字的新笔记、结束撤销窗口（删除的附件此刻才真删）
    public func finishEditing() {
        commitEdits()
        if let id = noteID { selection = []; removeNoteIfEmpty(id) }
        purgePendingDeletes()
    }

    /// 新建后又没写任何东西就离开的笔记不留下
    private func removeNoteIfEmpty(_ id: String) {
        guard let item = try? store.items.item(id: id), item.kind == .note,
              item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, item.attachments.isEmpty else { return }
        store.deleteItem(id: id)
        reload()
    }

    private func commitEdits(for _: Set<String>) {
        noteSaveWork?.cancel()
        if let id = noteID, noteText != noteSavedText {
            let stamp = now()
            _ = try? store.items.updateText(id: id, text: noteText, at: stamp)
            Log.info("items", "笔记已修改 字数=\(noteText.count)")
            noteSavedText = noteText
            if let i = rows.firstIndex(where: { $0.id == id }) {
                var item = rows[i].item
                item.text = noteText
                item.updated = stamp
                rows[i] = LibraryList.row(item, root: imageRoot, now: stamp)
            }
        }
        if draftActive, draft != draftBaseline, canSaveDraft { _ = saveDraft(reselect: false) }
    }

    // MARK: 动作：条目

    func track(_ action: TelemetryEvent.LibraryAction, batch: Int = 1) {
        Telemetry.shared.markActive(via: .use)
        Telemetry.shared.track(.libraryAction(tab: tab, action: action, batch: batch))
    }

    func flash(_ text: String) {
        toast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in if self?.toast == text { self?.toast = nil } }
    }

    /// 单选的那一条能贴 / 复制的内容；密钥片段此刻才读钥匙串
    public func primaryContent() -> LibraryContent? {
        if tab == .snippets {
            guard selection.count == 1, let s = selectedSnippets.first, let body = service.body(of: s) else { return nil }
            return .text(body)
        }
        guard selection.count == 1, let row = selectedRows.first else { return nil }
        return Self.content(of: row.item, root: imageRoot)
    }

    public static func content(of item: ItemRecord, root: URL) -> LibraryContent? {
        if item.kind == .note, !item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .markdown(item.text) }
        if let a = item.attachments.first(where: { $0.type.hasPrefix("image/") }) {
            let url = root.appendingPathComponent(a.path)
            guard FileManager.default.fileExists(atPath: url.path), let type = ClipImageType.fromExtension(url.pathExtension) else { return nil }
            return .image(url, type)
        }
        return item.text.isEmpty ? nil : .text(item.text)
    }

    public var canPasteOrCopy: Bool {
        selection.count == 1 && (tab == .snippets ? !selectedSnippets.isEmpty : (selectedRows.first.map { !$0.tooLarge } ?? false))
    }

    public func paste() {
        commitEdits()
        guard let c = primaryContent() else { flash(missingText()); return }
        track(.paste)
        onPaste?(c)
    }

    public func copy() {
        commitEdits()
        guard let c = primaryContent() else { flash(missingText()); return }
        track(.copy)
        onCopy?(c)
        flash(L("已复制"))
    }

    private func missingText() -> String {
        if tab == .snippets { return L("钥匙串里没有这条密钥的正文") }
        return selectedRows.first?.tooLarge == true ? L("这张图太大，没有保存") : L("找不到这条的内容")
    }

    /// 记成笔记：文字原样；图片复制一份成附件（统一存成 PNG）；出处（App、网页）带过去。批量
    public func saveAsNotes() {
        let rows = selectedRows
        guard !rows.isEmpty else { return }
        var done = 0
        for r in rows {
            var png: Data?
            if r.shape == .image, case .image(let url, _)? = Self.content(of: r.item, root: imageRoot), let d = try? Data(contentsOf: url) { png = ClipImageCodec.pngData(d) }
            if r.shape == .image, png == nil { continue }
            let draft = NoteDraft(text: r.item.text, url: r.item.url, image: png)
            let page = (r.item.url != nil || r.item.title != nil) ? PageRef(title: r.item.title, url: r.item.url) : nil
            if (try? store.saveNote(draft, app: r.item.app, page: page)) != nil { done += 1 }
        }
        track(.toNote, batch: rows.count)
        flash(done > 0 ? L("已记成笔记") : L("没记上，请再试一次"))
        reload()
    }

    /// 存成片段：只有文字能存；像密钥的自动标成密钥
    public func saveAsSnippet() {
        let texts = selectedRows.filter { $0.shape != .image && !$0.item.text.isEmpty }
        guard !texts.isEmpty else { flash(L("图片不能存成片段")); return }
        var done = 0
        for r in texts {
            let body = r.item.text
            let first = body.split(whereSeparator: { $0.isNewline }).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? body
            let title = String(first.prefix(24))
            if service.add(title: title.isEmpty ? L("片段") : title, body: body, isSecret: ClipPrivacy.hasSecretShape(body), pinned: false) != nil { done += 1 }
        }
        track(.toSnippet, batch: texts.count)
        flash(done > 0 ? L("已存成片段") : L("没存上，请再试一次"))
        reload()
    }

    /// 全部已固定 → 取消固定，否则全部固定
    public func togglePin() {
        if tab == .snippets {
            for s in selectedSnippets { service.setPinned(id: s.id, !s.pinned) }
            track(.pin, batch: selectedSnippets.count)
            reload()
            return
        }
        let rows = selectedRows
        guard !rows.isEmpty else { return }
        let makePinned = !rows.allSatisfy(\.pinned)
        for r in rows { try? store.items.setPinned(id: r.id, makePinned) }
        track(.pin, batch: rows.count)
        reload()
    }

    public var selectionIsPinned: Bool {
        tab == .snippets ? (!selectedSnippets.isEmpty && selectedSnippets.allSatisfy(\.pinned)) : (!selectedRows.isEmpty && selectedRows.allSatisfy(\.pinned))
    }

    /// 第一次进入确认，第二次才删
    public func requestDelete() {
        guard selectedCount > 0 else { return }
        if tab == .notes { performDelete(); return }          // 笔记删除可撤销，不再二次确认
        if confirming == .delete { performDelete() } else { confirming = .delete }
    }

    public func requestClearHistory() {
        if confirming == .clearHistory { performClearHistory() } else { confirming = .clearHistory }
    }

    public func cancelConfirm() { confirming = nil }

    private func performDelete() {
        confirming = nil
        if tab == .snippets {
            let ids = selectedSnippets.map(\.id)
            for id in ids { service.delete(id: id) }
            track(.delete, batch: ids.count)
            draftActive = false
            selection = []
        } else if tab == .notes {
            softDeleteSelectedNotes()
            return
        } else {
            let ids = selectedRows.map(\.id)
            noteID = nil
            for id in ids { store.deleteItem(id: id) }
            track(.delete, batch: ids.count)
            selection = []
            Log.info("items", "窗口里删除 \(ids.count) 条")
        }
        reload()
    }

    private func performClearHistory() {
        confirming = nil
        try? store.clearClips()
        selection = []
        reload()
        flash(L("已清空"))
    }

    /// 清空前的那句确认：有带标签的就说清会留下几条
    public var clearHistoryPrompt: String {
        let n = (try? store.taggedClipCount()) ?? 0
        return n > 0 ? L("清空历史？带标签的 %lld 条会留下。", n) : L("清空全部历史？")
    }

    // MARK: 笔记（0.21.0）

    /// 新建一条空笔记并放进编辑区。当前正选着一条还没写字的新笔记就直接聚焦它，不再多建
    @discardableResult
    public func newNote(via: TelemetryEvent.NoteCreateVia) -> String? {
        if tab == .notes, let id = noteID, noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           (try? store.items.item(id: id))?.attachments.isEmpty ?? false {
            noteFocusToken += 1
            return id
        }
        commitEdits()
        if tab != .notes { tab = .notes }
        if !query.isEmpty { query = "" }
        let record = ItemRecord(kind: .note, text: "", created: now())
        do { try store.items.insert(record) } catch {
            Log.error("items", "新建笔记没写进库 \(error)")
            flash(L("没记上，请再试一次"))
            return nil
        }
        reload()
        selection = [record.id]
        noteFocusToken += 1
        Telemetry.shared.markActive(via: .use)
        Telemetry.shared.track(.noteCreate(via: via))
        Log.info("items", "新建笔记 来源=\(via.rawValue)")
        return record.id
    }

    public func trackNoteFormat(_ f: NoteFormat) {
        Telemetry.shared.track(.noteFormatUsed(kind: f))
    }

    private func softDeleteSelectedNotes() {
        commitEdits()
        let items = selectedRows.map(\.item)
        guard !items.isEmpty else { return }
        purgePendingDeletes()
        noteSaveWork?.cancel()
        noteID = nil
        var removed: [ItemRecord] = []
        for it in items where (try? store.items.delete(id: it.id)) != nil { removed.append(it) }
        pendingDeleted = removed
        undoCount = removed.count
        selection = []
        track(.delete, batch: removed.count)
        Log.info("items", "窗口里删除 \(removed.count) 条笔记（可撤销）")
        reload()
        toast = L("已删除")
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.purgePendingDeletes() } }
        purgeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.undoWindow, execute: work)
    }

    /// 撤销刚才的笔记删除：原样写回（id、时间、附件都在）并选中
    public func undoDelete() {
        guard !pendingDeleted.isEmpty else { return }
        purgeWork?.cancel()
        let restored = pendingDeleted
        pendingDeleted = []
        undoCount = 0
        for r in restored { try? store.items.insert(r) }
        if toast != nil { toast = nil }
        reload()
        selection = Set(restored.map(\.id))
    }

    /// 撤销窗口过去（或开始下一次删除 / 关窗）：附件文件此刻才真删
    public func purgePendingDeletes() {
        purgeWork?.cancel()
        purgeWork = nil
        if !pendingDeleted.isEmpty {
            AttachmentStore(root: store.items.baseDirectory).remove(pendingDeleted.flatMap(\.attachments))
            pendingDeleted = []
        }
        if undoCount != 0 { undoCount = 0; toast = nil }
    }

    /// 编辑区粘贴了一张图：存成附件、挂到这条笔记上，返回要写进正文的相对路径
    public func attachPastedImage(_ data: Data) -> String? {
        guard let id = noteID else { return nil }
        commitEdits()
        guard var item = try? store.items.item(id: id) else { return nil }
        guard let a = AttachmentStore(root: store.items.baseDirectory).save(data, now: now()) else {
            flash(L("这张图超过 20 MB，没有保存。"))
            return nil
        }
        item.attachments.append(a)
        item.updated = now()
        do { try store.items.put(item) } catch { AttachmentStore(root: store.items.baseDirectory).remove([a]); return nil }
        reload()
        return a.path
    }

    /// 编辑区里 `![](attachments/…)` 对应的图；只认附件目录里的文件
    public func noteImage(path: String) -> NSImage? {
        guard path.hasPrefix("attachments/"), !path.contains("..") else { return nil }
        let url = imageRoot.appendingPathComponent(path)
        let key = url.path as NSString
        if let hit = Self.imageCache.object(forKey: key) { return hit }
        guard let img = NSImage(contentsOf: url) else { return nil }
        Self.imageCache.setObject(img, forKey: key)
        return img
    }
    nonisolated(unsafe) private static let imageCache = NSCache<NSString, NSImage>()

    /// 这条笔记带着、但正文里没有用 `![](…)` 引用的附件（快捷笔记 ⌥回车带的图）：编辑区下面单独列出
    public var strayAttachments: [(attachment: ItemAttachment, url: URL)] {
        guard let item = preview?.item else { return [] }
        return item.attachments.filter { !noteText.contains($0.path) }.map { ($0, imageRoot.appendingPathComponent($0.path)) }
    }

    // MARK: 图片动作

    public func revealImage() {
        guard let url = preview?.imageURL else { return }
        onReveal?(url)
    }

    public func openInShotbox() {
        guard let url = preview?.imageURL else { return }
        onOpenInShotbox?(url)
    }

    public func openLink() {
        guard let s = preview?.item.url, let url = URL(string: s) else { return }
        onOpenLink?(url)
    }

    // MARK: 片段

    public func newSnippet() {
        commitEdits()
        selection = []
        draft = SnippetDraft()
        draftBaseline = draft
        draftActive = true
    }

    /// 缩写栏下面的提示：太短 / 太长 / 有空格 / 和别的片段重复或互为结尾；没问题是 nil
    public var abbrProblem: SnippetAbbr.Problem? { service.abbrProblem(draft.abbr, selfID: draft.id) }

    public var canSaveDraft: Bool {
        let t = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return false }
        if abbrProblem != nil { return false }
        if draft.id != nil && draft.hadSecretBody && draft.isSecret { return true }
        return !draft.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var draftDirty: Bool { draftActive && draft != draftBaseline }

    @discardableResult
    public func saveDraft(reselect: Bool = true) -> Bool {
        guard draftActive, canSaveDraft else { return false }
        var d = draft
        d.title = d.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let ok: Bool
        var savedID = d.id
        if let id = d.id {
            ok = service.update(id: id, title: d.title, body: d.body.isEmpty && d.isSecret ? nil : d.body, isSecret: d.isSecret, pinned: d.pinned,
                                abbr: .some(SnippetAbbr.normalize(d.abbr).isEmpty ? nil : SnippetAbbr.normalize(d.abbr)))
        } else {
            let rec = service.add(title: d.title, body: d.body, isSecret: d.isSecret, pinned: d.pinned, abbr: d.abbr)
            ok = rec != nil
            savedID = rec?.id
        }
        guard ok else { flash(L("没存上，请再试一次")); return false }
        reload()
        if reselect, let id = savedID, let rec = snippets.first(where: { $0.id == id }) {
            draft = SnippetDraft(rec); draftBaseline = draft
            if selection != [id] { selection = [id] }
        }
        flash(L("已保存"))
        return true
    }

    public func moveSnippets(from: IndexSet, to: Int) {
        guard query.isEmpty else { return }
        var ids = snippets.map(\.id)
        ids.move(fromOffsets: from, toOffset: to)
        service.reorder(ids)
        reload()
    }

    public func importFromShotbox() {
        let r = ShotboxImport.run(from: shotboxDatabase, into: service)
        reload()
        if r.failed && r.imported == 0 && r.skippedDuplicate == 0 {
            importNote = r.failure == "no-database" ? L("没有找到 Shotbox 的片段") : L("读取 Shotbox 的片段失败，请稍后再试")
            return
        }
        importNote = L("导入了 %lld 条，其中 %lld 条标成了密钥；跳过 %lld 条重复的", r.imported, r.markedSecret, r.skippedDuplicate)
    }

    /// 列表空态的说明
    public var emptyText: String {
        if !trimmedQuery.isEmpty || appFilter != nil || typeFilter != .all { return L("没有符合条件的内容") }
        if tab == .clipboard, tagFilter != nil { return L("这个标签下还没有记录。回到「全部」，选中几条，按 ⌘T 加上。") }
        switch tab {
        case .clipboard: return BarSettings(defaults: defaults).clipHistoryEnabled ? L("还没有复制过的内容") : L("剪贴板历史没有打开：在设置 → 剪贴板与笔记里打开后，复制过的文字、链接和图片会出现在这里。")
        case .notes: return L("还没有笔记")
        case .excerpts: return L("还没有摘录：选中文字后点「摘录」。")
        case .snippets: return L("还没有片段")
        }
    }
}
