import SwiftUI
import Combine

/// 剪贴板列表里的一行
public struct ClipRow: Identifiable, Equatable {
    public enum Kind: Equatable {
        /// 当前剪贴板：直接走「编辑 → 粘贴」，不改剪贴板
        case current
        case history(id: Int64)
        case snippet(id: String, secret: Bool)
        /// 历史没开时的开关行
        case enableHistory
        /// 0.22.0：「截一张贴进来」——框选屏幕一块，截完直接贴回原来的输入框（设置里打开截图才有）
        case screenshot
        /// 卡 09：刚才看的那页（10 分钟内从浏览器 / 微信文章切走的页面），选中后按目标格式贴标题 + 链接
        case recentPage
    }
    public let id: Int
    public let kind: Kind
    public let title: String
    public let detail: String
    public let symbol: String
    /// 1～9 直选的数字；片段和「粘贴」没有数字
    public let digit: Int?
    public let secret: Bool
    /// 卡 15：图片条目的缩略图（绝对路径）；其余为 nil
    public var thumb: String? = nil
    /// 卡 17：图片原图的绝对路径（用来识别里面的二维码）；其余为 nil
    public var imagePath: String? = nil
}

/// 剪贴板列表的数据：「粘贴」→ 最近 9 条历史 → 置顶片段。历史关着时只有「粘贴」和一行开关。纯数据，没有任何剪贴板读写。
@MainActor
public final class ClipListModel: ObservableObject {
    public static let maxHistory = 9
    public static let maxSnippets = 9
    @Published public private(set) var rows: [ClipRow]
    @Published public var highlighted = 0
    public let historyEnabled: Bool
    /// 选了一行：行 + 在列表里的位置（遥测的名次分档用）
    public var onChoose: ((ClipRow, Int) -> Void)?
    public var onClose: (() -> Void)?
    /// 卡 17：图片里识别出二维码 / 点了复制 / 点了打开
    public var onQR: ((QRAction, String) -> Void)?

    // MARK: 0.32.0 发送、拖出、多选

    /// 列表顶部那一行「贴到：<App 名> 的输入框」用的 App 显示名（前台 App 的名字，是用户自己的 App，不算提别家产品）
    public let pasteTargetName: String?
    public let chats: [ChatTarget]
    public let qrEnabled: Bool
    /// 0.41.0：「→ 展开」里的附加动作（换格式、钉在屏幕上），App 层按插件加载状态筛好传进来
    public let sendExtras: [SendOption]
    /// 选了一条发送路线（行内展开的「发送…」里）
    public var onSend: ((SendRoute, ClipPayload) -> Void)?
    /// 多条文字「合并贴出」：参数是按复制先后用换行连好的文字
    public var onMerge: ((String) -> Void)?
    public var onDragBegan: ((ClipPayload) -> Void)?
    public var onDragEnded: ((Bool) -> Void)?
    /// 按 id 取一条历史里的图片原图（拖出用；找不到 nil）。文字的完整正文模型里有，不用注入
    public var texts: [Int: String] = [:]

    /// 多选：被选中的行 id（⌘ 点选、⇧ 方向键）。只有历史里的文字或图片能选，一次只选同一种
    @Published public private(set) var selected: Set<Int> = []
    private var anchor: Int?
    public struct SendState: Equatable {
        public let rowID: Int
        public let payload: ClipPayload
        public let options: [SendOption]
        public var cursor = 0
    }
    /// 正在展开「发送…」的行
    @Published public private(set) var sending: SendState?

    /// - currentPreview：当前剪贴板的文字（nil = 空 / 不是文字）；currentHidden：命中敏感规则或带隐藏标记，只显示「内容已隐藏」
    public init(historyEnabled: Bool, currentPreview: String?, currentHidden: Bool = false,
                clips: [ClipItem] = [], snippets: [SnippetRecord] = [], recentPage: RecentPage? = nil, now: Date = Date(),
                imageRoot: URL? = nil, screenshotEnabled: Bool = false,
                pasteTargetName: String? = nil, chats: [ChatTarget] = [], qrEnabled: Bool = false, sendExtras: [SendOption] = []) {
        self.pasteTargetName = pasteTargetName; self.chats = chats; self.qrEnabled = qrEnabled; self.sendExtras = sendExtras
        self.historyEnabled = historyEnabled
        var rows: [ClipRow] = []
        func add(_ kind: ClipRow.Kind, _ title: String, _ detail: String, _ symbol: String, digit: Int? = nil, secret: Bool = false, thumb: String? = nil, imagePath: String? = nil) {
            rows.append(ClipRow(id: rows.count, kind: kind, title: title, detail: detail, symbol: symbol, digit: digit, secret: secret, thumb: thumb, imagePath: imagePath))
        }
        // 0.22.0：「截一张贴进来」在第一行；默认高亮仍是「粘贴」
        if screenshotEnabled { add(.screenshot, L("截一张贴进来"), L("框选屏幕，截完直接贴到这里"), "camera.viewfinder") }
        // 刚才看的那页排在最顶上，但默认高亮仍是「粘贴」：直接回车的人还是贴剪贴板
        if let page = recentPage, now >= page.capturedAt, now.timeIntervalSince(page.capturedAt) <= RecentPageTracker.lifetime {
            let name = page.title ?? URL(string: page.url)?.host ?? page.url
            add(.recentPage, L("刚才看的那页：%@", Self.oneLine(name, 30)), Self.detail(app: page.app, at: page.capturedAt, now: now), "globe")
        }
        let currentDetail: String
        if currentHidden { currentDetail = L("内容已隐藏") }
        else if let p = currentPreview, !p.isEmpty { currentDetail = SecretMask.looksSecret(p) ? SecretMask.masked(p) : Self.oneLine(p, 28) }
        else { currentDetail = L("剪贴板是空的") }
        highlighted = rows.count
        add(.current, L("粘贴"), currentDetail, "doc.on.clipboard")
        if historyEnabled {
            for (i, c) in clips.prefix(Self.maxHistory).enumerated() {
                if let img = c.image {
                    let title = img.tooLarge ? L("图片过大未保存") : L("图片 %@", img.sizeText)
                    let thumb = img.thumb.flatMap { t in imageRoot.map { $0.appendingPathComponent(t).path } }
                    let full = img.tooLarge ? nil : imageRoot.map { $0.appendingPathComponent(img.path).path }
                    add(.history(id: c.id), title, Self.detail(app: c.app, at: c.timestamp, now: now), "photo", digit: i + 1, thumb: thumb, imagePath: full)
                } else {
                    // 0.45.0：像密钥的历史条目标题遮住（粘贴仍拿原文，原文在 full 里）；首页 / 搜索 / 这里三处同一个出口 SecretMask
                    let masked = SecretMask.looksSecret(c.text)
                    add(.history(id: c.id), masked ? SecretMask.masked(c.text) : Self.oneLine(c.text, 60), Self.detail(app: c.app, at: c.timestamp, now: now), masked ? "lock.fill" : "clock", digit: i + 1)
                }
            }
        } else {
            add(.enableHistory, L("记下复制过的文字，以后在这里直接选"), "", "clock.arrow.circlepath")
        }
        // 片段是特意存的，和记不记历史无关，总是列出：置顶的在前，其余按设置里的顺序
        let ordered = snippets.filter(\.pinned).sorted { $0.order < $1.order } + snippets.filter { !$0.pinned }.sorted { $0.order < $1.order }
        for s in ordered.prefix(Self.maxSnippets) {
            add(.snippet(id: s.id, secret: s.isSecret), s.title, s.isSecret ? "" : Self.oneLine(s.body, 28),
                s.isSecret ? "key.fill" : (s.pinned ? "pin.fill" : "text.quote"), secret: s.isSecret)
        }
        self.rows = rows
        // 完整正文只在这里留着（拖出、合并贴出、发送用）；密钥片段不放，历史里也不会有命中隐私规则的内容
        var full: [Int: String] = [:]
        for row in rows {
            switch row.kind {
            case .history(let id): if let c = clips.first(where: { $0.id == id }), c.image == nil { full[row.id] = c.text }
            case .snippet(let id, let secret): if !secret, let sn = snippets.first(where: { $0.id == id }) { full[row.id] = sn.body }
            case .current: if !currentHidden, let p = currentPreview, !p.isEmpty { full[row.id] = p }
            default: break
            }
        }
        self.texts = full
    }

    public func choose(index: Int) {
        guard rows.indices.contains(index) else { return }
        if isMultiSelecting { toggleSelect(index: index); return }
        onChoose?(rows[index], index)
    }

    /// 鼠标点击：⌘ 点选 / ⇧ 连选 / 普通点击（多选中点普通行 = 加进或移出选择）
    public func click(index: Int, command: Bool, shift: Bool) {
        guard rows.indices.contains(index) else { return }
        if command { toggleSelect(index: index) }
        else if shift { highlighted = index; extend(to: index) }
        else { choose(index: index) }
    }

    // MARK: 发送（行内展开）

    /// 这一行发送 / 拖出的内容引用；不能发的行（开关行、截图、刚才看的那页、密钥片段、隐藏的内容、空的）返回 nil
    public func payload(forRow index: Int) -> ClipPayload? {
        guard rows.indices.contains(index) else { return nil }
        let row = rows[index]
        switch row.kind {
        case .current:
            guard let t = texts[row.id] else { return nil }
            return .current(ClipPayloadKind.of(text: t))
        case .history(let id):
            if row.imagePath != nil { return .history(ids: [id], kind: .image) }
            guard let t = texts[row.id] else { return nil }
            return .history(ids: [id], kind: ClipPayloadKind.of(text: t))
        case .snippet(let id, let secret): return secret ? nil : .snippet(id: id)
        default: return nil
        }
    }

    /// → ：展开高亮行的「发送…」
    @discardableResult
    public func openSend() -> Bool {
        let payload: ClipPayload
        if isMultiSelecting { guard let p = selectedPayload else { return false }; payload = p }
        else { guard let p = self.payload(forRow: highlighted) else { return false }; payload = p }
        let rowID = isMultiSelecting ? (selected.min() ?? highlighted) : highlighted
        sending = SendState(rowID: rowID, payload: payload, options: SendOptions.build(payload: payload, chats: chats, qrEnabled: qrEnabled, extras: sendExtras))
        return true
    }

    public func closeSend() { sending = nil }

    public func chooseSend(option index: Int) {
        guard let st = sending, st.options.indices.contains(index) else { return }
        onSend?(st.options[index].route, st.payload)
    }

    // MARK: 多选

    public var isMultiSelecting: Bool { !selected.isEmpty }

    private func isSelectable(_ row: ClipRow) -> Bool { if case .history = row.kind { return true } else { return false } }
    private func isImageRow(_ row: ClipRow) -> Bool { row.imagePath != nil }
    /// 选中的是图片（否则是文字）
    public var selectionIsImages: Bool { selected.first.flatMap { id in rows.first { $0.id == id } }.map(isImageRow) ?? false }

    /// 选中的条目 id（历史库里的 id），按复制先后（旧的在前）排
    public var selectedClipIDs: [Int64] {
        rows.reversed().filter { selected.contains($0.id) }.compactMap { if case .history(let id) = $0.kind { id } else { nil } }
    }

    public var selectedPayload: ClipPayload? {
        let ids = selectedClipIDs
        guard !ids.isEmpty else { return nil }
        return .history(ids: ids, kind: selectionIsImages ? .image : .text)
    }

    /// 选中的文字按复制先后用换行连起来（合并贴出的内容）
    public var mergedText: String {
        ClipMerge.join(rows.reversed().filter { selected.contains($0.id) }.compactMap { texts[$0.id] })
    }

    public func toggleSelect(index: Int) {
        guard rows.indices.contains(index), isSelectable(rows[index]) else { return }
        let row = rows[index]
        highlighted = index
        sending = nil
        if let first = selected.first, let ref = rows.first(where: { $0.id == first }), isImageRow(ref) != isImageRow(row) {
            selected = [row.id]               // 文字和图片不混选：点了另一种就重新开始
        } else if selected.contains(row.id) {
            selected.remove(row.id)
        } else {
            selected.insert(row.id)
        }
        anchor = index
    }

    /// ⇧ ↑ / ⇧ ↓：从起点到高亮行之间（同一种的历史行）全部选中
    public func extend(by delta: Int) {
        sending = nil
        if anchor == nil || !isMultiSelecting {
            guard rows.indices.contains(highlighted), isSelectable(rows[highlighted]) else { return }
            anchor = highlighted
        }
        let next = highlighted + delta
        guard rows.indices.contains(next) else { extend(to: highlighted); return }
        highlighted = next
        extend(to: next)
    }

    private func extend(to index: Int) {
        guard let a = anchor ?? (rows.indices.contains(highlighted) ? highlighted : nil), rows.indices.contains(a), isSelectable(rows[a]) else { return }
        anchor = a
        let image = isImageRow(rows[a])
        let lo = min(a, index), hi = max(a, index)
        selected = Set(rows[lo...hi].filter { isSelectable($0) && isImageRow($0) == image }.map(\.id))
    }

    public func clearSelection() { selected = []; anchor = nil; sending = nil }

    /// 多选时回车：文字 = 合并贴出；图片 = 展开「发送…」（也可以直接拖任意一张，选中的会一起带走）
    private func chooseMulti() {
        if selectionIsImages { openSend() } else { onMerge?(mergedText) }
    }

    // MARK: 拖出

    /// 拖这一行时带走什么：这一行在多选里就带走全部选中的，否则只带这一行
    public func dragItems(forRow index: Int) -> [ClipDragItem] {
        guard rows.indices.contains(index) else { return [] }
        let targets: [ClipRow] = selected.contains(rows[index].id) ? rows.reversed().filter { selected.contains($0.id) } : [rows[index]]
        return targets.compactMap { r in
            if let p = r.imagePath { return .file(URL(fileURLWithPath: p)) }
            return texts[r.id].map { .text($0) }
        }
    }

    public func dragPayload(forRow index: Int) -> ClipPayload? {
        guard rows.indices.contains(index) else { return nil }
        return selected.contains(rows[index].id) ? selectedPayload : payload(forRow: index)
    }

    // MARK: 按键

    /// 粘贴列表收到的按键，返回 true = 已处理。多选：⇧↑↓ 连选，Esc 先退出多选；→ 展开「发送…」，← / Esc 收起
    public func handle(_ k: HomeKey) -> Bool {
        if k.keyCode == 53 {
            if sending != nil { sending = nil; return true }
            if isMultiSelecting { clearSelection(); return true }
            return false
        }
        if var st = sending {
            guard !k.command, !k.option, !k.control else { return false }
            switch k.keyCode {
            case 126: st.cursor = (st.cursor - 1 + st.options.count) % st.options.count; sending = st
            case 125: st.cursor = (st.cursor + 1) % st.options.count; sending = st
            case 36, 76: chooseSend(option: st.cursor)
            case 123: sending = nil
            default: return false
            }
            return true
        }
        guard !k.command, !k.option, !k.control else { return false }
        switch k.keyCode {
        case 126, 125:
            if k.shift { extend(by: k.keyCode == 126 ? -1 : 1) } else { moveHighlight(k.keyCode == 126 ? -1 : 1) }
            return true
        case 36, 76:
            if isMultiSelecting { chooseMulti() } else { chooseHighlighted() }
            return true
        case 124: _ = openSend(); return true
        default:
            guard !isMultiSelecting, let n = k.digit else { return false }
            chooseDigit(n)
            return true
        }
    }

    /// 数字键 1～9 直选历史里的第 n 条
    public func chooseDigit(_ n: Int) {
        guard let i = rows.firstIndex(where: { $0.digit == n }) else { return }
        choose(index: i)
    }

    public func moveHighlight(_ delta: Int) {
        guard !rows.isEmpty else { return }
        highlighted = (highlighted + delta + rows.count) % rows.count
    }

    public func chooseHighlighted() { choose(index: highlighted) }

    nonisolated static func oneLine(_ s: String, _ limit: Int) -> String {
        let flat = s.split(whereSeparator: { $0.isNewline }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        return flat.count > limit ? String(flat.prefix(limit)) + "…" : flat
    }

    nonisolated static func detail(app: String?, at date: Date, now: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: Localizer.effectiveLanguage)
        f.unitsStyle = .short
        let ago = now.timeIntervalSince(date) < 45 ? L("刚刚") : f.localizedString(for: date, relativeTo: now)
        if let name = AppNames.display(app), !name.isEmpty { return name + " · " + ago }
        return ago
    }
}

public struct ClipListView: View {
    @ObservedObject var model: ClipListModel
    @ObservedObject private var lang = LanguageStore.shared
    /// 聊天 App 的真图标（App 层注入 bundle id → 路径）
    public var iconPath: (String) -> String? = { _ in nil }
    public init(model: ClipListModel, iconPath: @escaping (String) -> String? = { _ in nil }) { self.model = model; self.iconPath = iconPath }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let name = model.pasteTargetName, !name.isEmpty {
                // 0.32.0：让用户看得见「贴到哪里」——光标在输入框里时才会走到这个列表
                HStack(spacing: ZSpace.s2) {
                    Image(systemName: "text.cursor").font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3)
                    Text(L("贴到：%@ 的输入框", name)).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, ZSpace.s4).padding(.top, ZSpace.s3).padding(.bottom, ZSpace.s1)
            }
            VStack(spacing: 2) {
                ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
                    if index == firstHistory { sectionLabel(L("最近复制")) }
                    if index == firstSnippet { sectionLabel(L("常用片段")) }
                    ClipRowView(row: row, highlighted: index == model.highlighted, selected: model.selected.contains(row.id), multi: model.isMultiSelecting,
                                canSend: model.payload(forRow: index) != nil, qr: { model.onQR?($0, $1) })
                        .background(RowInteractionLayer(onClick: { mods in model.click(index: index, command: mods.contains(.command), shift: mods.contains(.shift)) },
                                                        dragItems: model.payload(forRow: index) == nil ? nil : { model.dragItems(forRow: index) },
                                                        onDragBegan: { if let p = model.dragPayload(forRow: index) { model.onDragBegan?(p) } },
                                                        onDragEnded: { model.onDragEnded?($0) }))
                        .contentShape(Rectangle())
                        .onTapGesture { model.click(index: index, command: NSEvent.modifierFlags.contains(.command), shift: NSEvent.modifierFlags.contains(.shift)) }
                    if let st = model.sending, st.rowID == row.id {
                        ForEach(Array(st.options.enumerated()), id: \.element.id) { k, opt in
                            SendOptionRow(option: opt, highlighted: k == st.cursor, iconPath: iconPath)
                                .contentShape(Rectangle())
                                .onTapGesture { model.chooseSend(option: k) }
                        }
                    }
                }
            }
            .padding(ZSpace.s2)
            Divider().opacity(0.6)
            HStack {
                Text(footerText).lineLimit(1).minimumScaleFactor(0.8)
                Spacer()
            }
            .font(.system(size: ZSize.label))
            .foregroundStyle(ZapthenStyle.text2)
            .padding(.horizontal, ZSpace.s4)
            .padding(.vertical, ZSpace.s2)
        }
    }

    /// 底栏：多选时写选了几条和回车做什么；平时写直选、回车、发送和多选的用法
    private var footerText: String {
        guard model.isMultiSelecting else { return L("1–9 直选 · ↩ 粘贴 · → 发送… · ⌘ 点选多选 · Esc 关闭") }
        let n = model.selected.count
        return model.selectionIsImages ? L("已选 %lld 张 · ↩ 发送… · 拖动会一起带走 · Esc 退出多选", n) : L("已选 %lld 条 · ↩ 合并贴出 · Esc 退出多选", n)
    }

    private var firstHistory: Int? { model.rows.firstIndex { if case .history = $0.kind { return true } else { return false } } }
    private var firstSnippet: Int? { model.rows.firstIndex { if case .snippet = $0.kind { return true } else { return false } } }

    private func sectionLabel(_ text: String) -> some View {
        Text(text).font(.system(size: ZSize.label, weight: .medium)).foregroundStyle(ZapthenStyle.text2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, ZSpace.s2).padding(.top, ZSpace.s2).padding(.bottom, 2)
    }
}

/// 「发送…」展开后的一行（粘贴列表里缩进显示在被选中的那一条下面）
struct SendOptionRow: View {
    let option: SendOption
    let highlighted: Bool
    var iconPath: (String) -> String? = { _ in nil }

    var body: some View {
        HStack(spacing: ZSpace.s3) {
            if let id = option.appBundleID, let path = iconPath(id) {
                Image(nsImage: AppIconCache.icon(path)).resizable().frame(width: 18, height: 18)
            } else {
                Image(systemName: option.symbol).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2).frame(width: 18)
            }
            Text(option.title).font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text1).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 8)
            if highlighted { Keycap(text: "↩") }
        }
        .padding(.leading, 36).padding(.trailing, ZSpace.s3)
        .frame(height: ZRow.panel - 4)
        .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(highlighted ? ZapthenStyle.selFill : Color.clear))
    }
}

struct ClipRowView: View {
    let row: ClipRow
    let highlighted: Bool
    var selected = false
    var multi = false
    /// 这一行能发送：高亮时右边提示「→ 发送…」
    var canSend = false
    var qr: (QRAction, String) -> Void = { _, _ in }
    @State private var qrText: String?

    var body: some View {
        HStack(spacing: ZSpace.s3) {
            badge
            Text(qrText.map { L("二维码：%@", $0) } ?? titleText)
                .font(.system(size: ZSize.body, weight: row.kind == .current ? .semibold : .regular))
                .lineLimit(1).truncationMode(.tail)
                .layoutPriority(2)
            if let qrText { QRButtons(text: qrText, handler: qr) }
            if row.secret {
                Text(L("密钥"))
                    .font(.system(size: ZSize.label, weight: .medium))
                    .foregroundStyle(ZapthenStyle.text2)
                    .padding(.horizontal, ZSpace.s2).padding(.vertical, 2)
                    .background(Capsule().fill(ZapthenStyle.chipFill))
                    .lineLimit(1).fixedSize()
            }
            Spacer(minLength: 8)
            if let t = row.thumb, let img = NSImage(contentsOfFile: t) {
                // 卡 15：图片条目的缩略图，放在标题和来源之间，数字徽标与标题仍和别的行对齐
                Image(nsImage: img).resizable().scaledToFill().frame(width: 30, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: ZRadius.key, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: ZRadius.key, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
            }
            if row.kind != .enableHistory, !(row.secret) {
                Text(row.detail)
                    .font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2)
                    .lineLimit(1).fixedSize().layoutPriority(3)
            }
            if highlighted, canSend, !multi {
                Text(L("→ 发送到…")).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3).lineLimit(1).fixedSize()
            }
            if highlighted { Keycap(text: "↩") }
            else if let n = row.digit { Text("\(n)").font(.system(size: ZSize.meta).monospacedDigit()).foregroundStyle(ZapthenStyle.text3).frame(minWidth: 18, alignment: .trailing) }
        }
        .padding(.horizontal, ZSpace.s3)
        .frame(height: ZRow.panel)
        .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(highlighted || selected ? ZapthenStyle.selFill : Color.clear))
        .task(id: row.imagePath) {
            guard let p = row.imagePath else { return }
            let found: String? = await withCheckedContinuation { c in QRScanCache.shared.scan(path: p) { c.resume(returning: $0) } }
            qrText = found
            if let found { qr(.found, found) }
        }
    }

    private var titleText: String { row.title }

    @ViewBuilder private var badge: some View {
        // 0.27.0：左边永远是图标；编号挪到右边（别处的 ZapthenStyle.text3 淡数字），选中行右边是 ↩ 键帽
        if selected {
            // 0.32.0：多选中的行，左边换成对勾（开着的状态用墨蓝）
            Image(systemName: "checkmark.circle.fill").font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.switchOn).frame(width: 20, height: 18)
        } else {
            Image(systemName: row.symbol)
                .font(.system(size: ZSize.meta))
                .foregroundStyle(highlighted ? ZapthenStyle.text1 : ZapthenStyle.text2)
                .frame(width: 20, height: 18)
        }
    }
}
