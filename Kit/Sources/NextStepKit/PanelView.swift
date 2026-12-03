import SwiftUI

public enum PanelMetrics {
    public static let listWidth: CGFloat = 340
    /// 剪贴板列表要放预览 + 来源 App + 多久前，比动作列表宽一点
    public static let clipWidth: CGFloat = 400
    /// 0.33.0：文件架视图（文件名 + 大小 / 放了几天）
    public static let shelfWidth: CGFloat = 440
    /// 0.26.0：随手面板（搜索框 + 常驻快捷方式大图标 + 列表）宽 640，13 寸屏（最窄可见区 1280）放得下
    public static let homeWidth: CGFloat = 640
    public static let searchFontSize: CGFloat = ZSize.query
    /// 常驻快捷方式：一排 8 格，每格 77pt 宽，图标 48pt；两侧各留 12pt
    public static let gridInset: CGFloat = 12
    public static let gridCell: CGFloat = (homeWidth - gridInset * 2) / 8
    public static let gridIcon: CGFloat = 48
    public static let askSize = CGSize(width: 460, height: 400)
    public static let cornerRadius: CGFloat = ZRadius.panel
    /// 环境影 r24 y12 要留出的边（0.27.0：18 → 28）
    public static let shadowInset: CGFloat = 28
}

/// 面板根视图：按模式切换列表 / 对话 / 提示。背景自己画，面板窗口本身是透明的。
public struct PanelRootView: View {
    @ObservedObject var model: PanelModel

    public init(model: PanelModel) { self.model = model }

    public var body: some View {
        Group {
            switch model.mode {
            case .list: PanelListView(model: model).frame(width: PanelMetrics.listWidth)
            case .ask:
                if let ask = model.ask {
                    AskView(model: ask, selection: model.selection, close: { model.onClose?() })
                        .frame(width: PanelMetrics.askSize.width, height: PanelMetrics.askSize.height)
                }
            case .notice(let text): NoticeView(text: text, action: model.noticeAction).frame(width: PanelMetrics.listWidth)
            case .ai:
                if let r = model.aiResult { AIResultView(model: r, close: { model.onClose?() }).frame(width: PanelMetrics.listWidth) }
            case .clips:
                if let c = model.clips { ClipListView(model: c, iconPath: model.appIconPath).frame(width: PanelMetrics.clipWidth) }
            case .entry:
                if let e = model.entry { EntryPanelView(model: e).frame(width: PanelMetrics.clipWidth) }
            case .home:
                if let h = model.home { PanelHomeView(model: h).frame(width: PanelMetrics.homeWidth) }
            case .item:
                if let w = model.itemWindow { ItemWindowView(model: w).frame(width: PanelMetrics.clipWidth) }
            case .tool:
                if let t = model.toolResult { ToolResultView(model: t).frame(width: PanelMetrics.clipWidth) }
            case .shelf:
                if let s = model.shelf { ShelfView(model: s, iconPath: model.appIconPath).frame(width: PanelMetrics.shelfWidth) }
            }
        }
        .panelSurface()
        .padding(PanelMetrics.shadowInset)
    }
}

struct PanelListView: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: ZSpace.s1) {
                if let app = model.sourceApp, !app.isEmpty {
                    Text(app).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3).lineLimit(1)
                }
                Text(model.selection)
                    .font(.system(size: ZSize.meta))
                    .foregroundStyle(ZapthenStyle.text2)
                    .lineLimit(2)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, ZSpace.s4)
            .padding(.top, ZSpace.s3)
            .padding(.bottom, ZSpace.s3)

            PanelDivider()

            VStack(spacing: 2) {
                ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
                    PanelRowView(index: index, row: row, highlighted: index == model.highlighted, showTopTag: model.smartRanking)
                        .contentShape(Rectangle())
                        .onTapGesture { model.choose(index: index) }
                }
            }
            .padding(ZSpace.inset)

            PanelDivider()
            HStack {
                Text(L("1–9 直选 · ↩ 选中高亮项 · Esc 关闭"))
                Spacer()
            }
            .font(.system(size: ZSize.label))
            .foregroundStyle(ZapthenStyle.text3)
            .padding(.horizontal, ZSpace.s4)
            .padding(.vertical, ZSpace.s2)
        }
    }
}

/// 面板里的发丝线：0.5pt，浅深两档
struct PanelDivider: View {
    var inset: CGFloat = 0
    var body: some View {
        Rectangle().fill(ZapthenStyle.hairline).frame(height: 0.5).padding(.horizontal, inset)
    }
}

struct PanelRowView: View {
    let index: Int
    let row: PanelRow
    let highlighted: Bool
    var showTopTag = true

    var body: some View {
        HStack(spacing: ZSpace.s3) {
            Image(systemName: row.symbol)
                .font(.system(size: ZSize.row))
                .foregroundStyle(highlighted ? ZapthenStyle.text1 : ZapthenStyle.text2)
                .frame(width: 20)
            Text(row.title)
                .font(.system(size: ZSize.row, weight: index == 0 ? .semibold : .regular))
                .foregroundStyle(ZapthenStyle.text1)
                .lineLimit(1).minimumScaleFactor(0.78).layoutPriority(2)      // 德语等长文案缩小而不是折行
            if index == 0 && showTopTag {
                Text(L("最可能"))
                    .font(.system(size: ZSize.label, weight: .medium))
                    .foregroundStyle(ZapthenStyle.text2)
                    .padding(.horizontal, ZSpace.s2).padding(.vertical, 2)
                    .background(Capsule().fill(ZapthenStyle.chipFill))
                    .lineLimit(1).fixedSize().layoutPriority(1)
            }
            Spacer(minLength: ZSpace.s2)
            Text(row.hint)
                .font(.system(size: ZSize.label))
                .foregroundStyle(ZapthenStyle.text3)
                .lineLimit(1)
                .truncationMode(.tail)
            if highlighted {
                Keycap(text: "↩")
            } else {
                Text("\(index + 1)").font(.system(size: ZSize.meta).monospacedDigit()).foregroundStyle(ZapthenStyle.text3)
                    .frame(minWidth: 18, alignment: .trailing)
            }
        }
        .padding(.horizontal, ZSpace.s3)
        .frame(height: ZRow.panel)
        .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(highlighted ? ZapthenStyle.selFill : Color.clear))
    }
}

struct NoticeView: View {
    let text: String
    var action: NoticeAction? = nil
    var body: some View {
        HStack(spacing: ZSpace.s3) {
            Image(systemName: "info.circle").foregroundStyle(ZapthenStyle.text2)
            Text(text).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text1).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let action {
                Button(action: action.run) {
                    Text(action.label)
                        .font(.system(size: ZSize.meta, weight: .medium))
                        .foregroundStyle(ZapthenStyle.accent)
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, ZSpace.s2).padding(.vertical, ZSpace.s1)
                }
                .buttonStyle(.plain)
                if action.undoKey { Keycap(text: "⌘Z") }
            }
        }
        .padding(ZSpace.s4)
    }
}
