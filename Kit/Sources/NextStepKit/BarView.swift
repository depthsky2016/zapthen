import SwiftUI
import AppKit

/// 小条上的一格
public struct BarItem: Identifiable, Equatable {
    public var id: ActionID { action }
    public let action: ActionID
    public let label: String
    public let symbol: String
    public init(action: ActionID, label: String? = nil, symbol: String? = nil) {
        self.action = action
        self.label = label ?? action.shortTitle
        self.symbol = symbol ?? action.symbol
    }
}

@MainActor
public final class BarModel: ObservableObject {
    @Published public var items: [BarItem]
    public var onChoose: ((Int) -> Void)?
    public var onMore: (() -> Void)?
    /// 单格带文字的小条（「复制这段字」）：显示图标 + 名字，并且不出「…」
    public var showsLabels = false

    public static let maxItems = ActionConfig.defaultBarCount

    /// count：小条上显示几个图标（设置里 3～6）
    public init(ranking: [ActionID], count: Int = ActionConfig.defaultBarCount, catalog: ActionCatalog = .builtin) {
        let n = min(max(count, ActionConfig.barCountRange.lowerBound), ActionConfig.barCountRange.upperBound)
        items = ranking.prefix(n).map { BarItem(action: $0, label: catalog.shortTitle($0), symbol: catalog.symbol($0)) }
    }

    public init(items: [BarItem]) { self.items = items }
}

public enum BarMetrics {
    /// 0.27.0：高 32 的材质胶囊，格子圆角 13（= 高度一半的同心圆角）
    public static let height: CGFloat = 32
    public static let itemWidth: CGFloat = 28
}

/// 选中小条：横向胶囊，排序前几个动作（只有图标），第一个高亮，右侧「…」展开完整面板。背景自己画，窗口是透明的。
public struct BarView: View {
    @ObservedObject var model: BarModel

    public init(model: BarModel) { self.model = model }

    public var body: some View {
        HStack(spacing: 1) {
            ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                BarItemView(item: item, highlighted: index == 0, showsLabel: model.showsLabels)
                    .contentShape(Capsule())
                    .onTapGesture { model.onChoose?(index) }
            }
            if !model.showsLabels {
                Rectangle().fill(ZapthenStyle.hairline).frame(width: 0.5, height: ZSize.row)
                Image(systemName: "ellipsis")
                    .font(.system(size: ZSize.body, weight: .semibold))
                    .foregroundStyle(ZapthenStyle.text2)
                    .frame(width: 24, height: BarMetrics.height - 6)
                    .contentShape(Capsule())
                    .onTapGesture { model.onMore?() }
            }
        }
        .padding(.horizontal, ZSpace.s1)
        .frame(height: BarMetrics.height)
        .panelSurface(radius: BarMetrics.height / 2, compact: true)
        .padding(BarPlacement.shadowInset)
        .fixedSize()
    }
}

/// 只显示图标（作者 10-19 真机反馈：带文字太大）；名字放在悬停提示里。
/// 0.27.0：默认动作只把符号染成珊瑚，不再画实心圆；悬停用中性底
struct BarItemView: View {
    let item: BarItem
    let highlighted: Bool
    var showsLabel = false
    @State private var hovering = false

    var body: some View {
        HStack(spacing: ZSpace.s1) {
            Image(systemName: item.symbol)
                .font(.system(size: ZSize.row, weight: highlighted ? .semibold : .regular))
            if showsLabel { Text(item.label).font(.system(size: ZSize.meta, weight: .medium)).lineLimit(1).fixedSize() }
        }
        .foregroundStyle(highlighted ? ZapthenStyle.accent : ZapthenStyle.text1.opacity(0.78))
        .padding(.horizontal, showsLabel ? ZSpace.s3 : 0)
        .frame(width: showsLabel ? nil : BarMetrics.itemWidth, height: BarMetrics.height - 6)
        .background(Capsule().fill(hovering ? ZapthenStyle.hoverFill : Color.clear))
        .onHover { hovering = $0 }
        .help(item.label)
        .accessibilityLabel(item.label)
    }
}

/// 给 NSHostingView 加上「点第一下就响应」：小条所在的 App 不是前台，第一下点击不能被吃掉
final class BarHostingView: NSHostingView<BarView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// 小条窗口：非激活、永远不成为 key，点它不会改变源 App 的前台和选区
public final class BarPanel: NSPanel {
    public init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .popUpMenu
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        animationBehavior = .none
    }
    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }
}

@MainActor
public final class BarController {
    private let panel = BarPanel()
    public private(set) var model: BarModel?
    /// 测试用：false 时不夹进屏幕、不动位置夹取
    public var clampsToScreen = true

    public init() {}

    public var isVisible: Bool { panel.isVisible }
    public var frame: NSRect { panel.frame }
    public var windowNumber: Int { panel.windowNumber }
    public var windowLevel: NSWindow.Level { panel.level }
    public var canBecomeKey: Bool { panel.canBecomeKey }

    public func show(model: BarModel, down: CGPoint, up: CGPoint) {
        hide()
        self.model = model
        let host = BarHostingView(rootView: BarView(model: model))
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        panel.contentView = host
        panel.setContentSize(size)
        let screen = NSScreen.screens.first { NSMouseInRect(up, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        var origin = BarPlacement.origin(size: size, down: down, up: up, visibleFrame: screen.visibleFrame)
        if !clampsToScreen { origin = CGPoint(x: up.x - size.width / 2, y: up.y) }
        panel.setFrameOrigin(origin)
        panel.orderFrontRegardless()          // 不 makeKey：永远不拿键盘
    }

    public func hide() {
        panel.orderOut(nil)
        panel.contentView = nil
        model = nil
    }

    /// 小条内容区（去掉阴影边距）左下角，面板展开时贴着它放
    public var contentOrigin: CGPoint {
        CGPoint(x: panel.frame.minX + BarPlacement.shadowInset, y: panel.frame.minY + BarPlacement.shadowInset)
    }

    public func distance(from p: CGPoint) -> Double {
        let r = panel.frame.insetBy(dx: BarPlacement.shadowInset, dy: BarPlacement.shadowInset)
        return BarPlacement.distance(from: p, to: r)
    }
}
