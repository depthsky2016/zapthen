import SwiftUI
import AppKit

// 0.25.0：随手面板首页的行。一个对象一行：左图标、中标题、右边高亮时写「↩ 动作名 ›」，其余只有一个很淡的数字。

struct HomeLinesView: View {
    @ObservedObject var model: EntryModel
    var iconPath: (String) -> String?
    /// 键盘在上方的快捷方式网格里时，列表不显示高亮
    var suppressHighlight = false
    /// 0.45.0：说明行怎么出（离屏量高度后选定的默认值）
    var detailStyle: HomeDetailStyle = HomeLinesView.defaultDetailStyle
    static var defaultDetailStyle: HomeDetailStyle = .allLines
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        let headers = Dictionary(uniqueKeysWithValues: HomeLayout.headers(model.lines).map { ($0.lineID, $0.label) })
        VStack(spacing: 1) {
            ForEach(model.lines) { line in
                if let h = headers[line.id] {
                    Text(h).font(.system(size: ZSize.label, weight: .semibold)).tracking(0.3).foregroundStyle(ZapthenStyle.text2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, ZSpace.s3).padding(.top, line.id == 0 ? ZSpace.s1 : ZSpace.s3).padding(.bottom, ZSpace.s1)
                }
                HomeLineView(line: line, highlighted: !suppressHighlight && model.cursor == .line(line.id), expanded: model.expanded == line.id, iconPath: iconPath, detailStyle: detailStyle)
                    .contentShape(Rectangle())
                    .onTapGesture { model.homeChoose(.line(line.id)) }
                if model.expanded == line.id {
                    ForEach(Array(model.actions(of: line).enumerated()), id: \.offset) { k, row in
                        if Self.isFirstRecent(model.actions(of: line), k) {
                            Text(L("最近复制")).font(.system(size: ZSize.label, weight: .medium)).foregroundStyle(ZapthenStyle.text3)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 52).padding(.top, ZSpace.s2).padding(.bottom, 2)
                        }
                        HomeActionView(row: row, highlighted: !suppressHighlight && model.cursor == .action(line: line.id, index: k), iconPath: iconPath)
                            .background(RowInteractionLayer(onClick: { _ in model.homeChoose(.action(line: line.id, index: k)) }, dragItems: dragProvider(row),
                                                            onDragBegan: { if let p = Self.payload(of: row) { model.onDragBegan?(p) } },
                                                            onDragEnded: { model.onDragEnded?($0) }))
                            .contentShape(Rectangle())
                            .onTapGesture { model.homeChoose(.action(line: line.id, index: k)) }
                    }
                }
            }
        }
        .padding(ZSpace.inset)
    }

    /// 展开列表里「最近复制」的第一行（前面加一个小标题）
    static func isFirstRecent(_ rows: [EntryRow], _ k: Int) -> Bool {
        guard case .clipRecent = rows[k].command else { return false }
        return k == 0 || { if case .clipRecent = rows[k - 1].command { return false } else { return true } }()
    }

    /// 能拖走的行：「拖出」和最近 9 条里的每一条
    static func payload(of row: EntryRow) -> ClipPayload? {
        switch row.command {
        case .clipDrag(let p): return p
        case .clipRecent(let id, let isImage): return .history(ids: [id], kind: isImage ? .image : .text)
        default: return nil
        }
    }

    private func dragProvider(_ row: EntryRow) -> (() -> [ClipDragItem])? {
        guard let p = Self.payload(of: row) else { return nil }
        return { model.resolveDrag?(p) ?? [] }
    }
}

struct HomeLineView: View {
    let line: HomeLine
    let highlighted: Bool
    let expanded: Bool
    let iconPath: (String) -> String?
    var detailStyle: HomeDetailStyle = HomeLinesView.defaultDetailStyle

    /// 这一行此刻是不是两行高
    private var showsDetail: Bool { detailStyle == .allLines || highlighted || expanded }

    var body: some View {
        HStack(spacing: ZSpace.s3) {
            icon
            if showsDetail {
                VStack(alignment: .leading, spacing: 1) {
                    Text(line.title).font(.system(size: ZSize.row)).foregroundStyle(ZapthenStyle.text1).lineLimit(1).truncationMode(.tail)
                    Text(line.detailText).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3).lineLimit(1).truncationMode(.tail)
                }
                .layoutPriority(2)
            } else {
                Text(line.title).font(.system(size: ZSize.row)).foregroundStyle(ZapthenStyle.text1).lineLimit(1).truncationMode(.tail).layoutPriority(2)
                Text(line.detailText).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text3).lineLimit(1).truncationMode(.tail).layoutPriority(1)
            }
            Spacer(minLength: ZSpace.s2)
            trailing.fixedSize().layoutPriority(3)
        }
        .padding(.horizontal, ZSpace.s3)
        .frame(height: showsDetail ? ZRow.panelWithDetail : ZRow.panel)
        .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(highlighted ? ZapthenStyle.selFill : Color.clear))
    }

    @ViewBuilder private var icon: some View {
        if let t = line.thumbPath, let img = NSImage(contentsOfFile: t) {
            Image(nsImage: img).resizable().scaledToFill().frame(width: 28, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: ZRadius.key, style: .continuous))
        } else if line.kind == .web, line.siteHost != nil || line.badgeAppID != nil {
            WebRowIcon(host: line.siteHost, browserIconPath: line.badgeAppID.flatMap(iconPath))
        } else if let id = line.appBundleID ?? (line.kind == .web ? line.badgeAppID : nil), let path = iconPath(id) {
            Image(nsImage: AppIconCache.icon(path)).resizable().frame(width: 28, height: 28)
        } else {
            RowIcon(kind: line.kind, symbol: line.symbol, secret: line.secret, size: 28)
        }
    }

    /// 选中 = 珊瑚动作字 + ↩ 键帽 + ›；没选中只有一个很淡的编号
    @ViewBuilder private var trailing: some View {
        if highlighted || expanded {
            HStack(spacing: ZSpace.s2) {
                if highlighted {
                    Text(line.actionName).font(.system(size: ZSize.meta, weight: .medium)).foregroundStyle(ZapthenStyle.accent).lineLimit(1)
                    Keycap(text: "↩")
                    if line.moreCount > 0, !expanded {
                        Text(L("→ 还有 %lld 个", line.moreCount)).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3).lineLimit(1)
                    }
                }
                if line.expandable {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.system(size: ZSize.label, weight: .semibold)).foregroundStyle(ZapthenStyle.text3)
                }
            }
        } else if let n = line.digit {
            Text("\(n)").font(.system(size: ZSize.meta).monospacedDigit()).foregroundStyle(ZapthenStyle.text3)
        }
    }
}

struct HomeActionView: View {
    let row: EntryRow
    let highlighted: Bool
    var iconPath: (String) -> String? = { _ in nil }

    var body: some View {
        HStack(spacing: ZSpace.s3) {
            if let id = row.appBundleID, let path = iconPath(id) {
                Image(nsImage: AppIconCache.icon(path)).resizable().frame(width: 20, height: 20)
            } else {
                Image(systemName: row.symbol).font(.system(size: ZSize.row)).foregroundStyle(ZapthenStyle.text2).frame(width: 20)
            }
            Text(row.title).font(.system(size: ZSize.row)).foregroundStyle(ZapthenStyle.text1).lineLimit(1).truncationMode(.tail).layoutPriority(2)
            Spacer(minLength: ZSpace.s2)
            if !row.detail.isEmpty { Text(row.detail).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3).lineLimit(1).fixedSize() }
            if highlighted { Keycap(text: "↩") }
        }
        .padding(.leading, 52).padding(.trailing, ZSpace.s3)
        .frame(height: ZRow.panel - 4)
        .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(highlighted ? ZapthenStyle.selFill : Color.clear))
    }
}
