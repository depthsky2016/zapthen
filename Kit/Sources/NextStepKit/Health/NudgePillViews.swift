import SwiftUI
import AppKit

// 0.54.0：提醒舞台的界面。胶囊（图标 + 一句话 + 按钮）、菜单栏小标记、点完之后的回执。
// 全部放在底座浮层层（`OverlayHost`）上：不抢焦点、不进录屏和共享。窗口只有内容那么大，其余地方点得穿。

enum NudgeTint {
    static func color(_ kindID: String?) -> Color {
        switch kindID {
        case "water": Color(red: 0.16, green: 0.52, blue: 0.96)
        case "sit": Color(red: 0.96, green: 0.42, blue: 0.27)
        case "eye": Color(red: 0.18, green: 0.68, blue: 0.48)
        default: Color(red: 0.55, green: 0.42, blue: 0.92)
        }
    }
}

private struct NudgeSurface: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background { if ZapthenStyle.offscreenMaterial { Capsule().fill(ZapthenStyle.pageBackground) } else { Capsule().fill(.regularMaterial) } }
            .overlay(Capsule().strokeBorder(ZapthenStyle.hairline, lineWidth: 0.5))
            .shadow(color: .black.opacity(0.28), radius: 12, y: 5)
    }
}

/// 胶囊：左边规则图标，中间一句话，右边按钮。「完成」类按钮用规则的颜色
public struct NudgePillView: View {
    public var item: StageItem
    public var onButton: (String) -> Void
    /// 离屏出图时固定成最终状态
    public var still: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    @State private var halo = false
    public init(item: StageItem, still: Bool = false, onButton: @escaping (String) -> Void = { _ in }) { self.item = item; self.still = still; self.onButton = onButton }

    private var tint: Color { NudgeTint.color(item.kinds.first?.rawValue) }
    private var settled: Bool { shown || reduceMotion || still }

    public var body: some View {
        HStack(spacing: ZSpace.s3) {
            ZStack {
                Circle().fill(tint)
                Image(systemName: HealthGlyph.symbol(for: item.kinds.first?.rawValue)).font(.system(size: ZSize.query, weight: .semibold)).foregroundStyle(.white)
            }
            .frame(width: 46, height: 46)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.notice.title).font(.system(size: ZSize.row + 3, weight: .semibold)).foregroundStyle(ZapthenStyle.text1).lineLimit(1).fixedSize()
                if !item.notice.body.isEmpty {
                    Text(item.notice.body).font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text2).lineLimit(1).fixedSize()
                }
            }
            HStack(spacing: ZSpace.s2) {
                ForEach(Array(item.buttons.enumerated()), id: \.element.id) { i, b in
                    let primary = i < max(1, item.kinds.count)
                    Button { onButton(b.id) } label: {
                        Text(b.title).font(.system(size: ZSize.body, weight: primary ? .semibold : .regular))
                            .foregroundStyle(primary ? Color.white : ZapthenStyle.text2)
                            .padding(.horizontal, ZSpace.s3).frame(height: 32)
                            .background(Capsule().fill(primary ? AnyShapeStyle(tint) : AnyShapeStyle(ZapthenStyle.chipFill)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain).fixedSize()
                }
            }
            .padding(.leading, ZSpace.s2)
        }
        .padding(.leading, ZSpace.s3).padding(.trailing, ZSpace.s4).frame(height: 72)
        .modifier(NudgeSurface())
        .overlay(Capsule().strokeBorder(tint.opacity(0.75), lineWidth: 1.5))
        .overlay(Capsule().stroke(tint, lineWidth: 2).scaleEffect(halo ? 1.06 : 1).opacity(halo || reduceMotion || still ? 0 : 0.9))
        .padding(.horizontal, ZSpace.s6).padding(.top, ZSpace.inset).padding(.bottom, ZSpace.s6)
        .scaleEffect(settled ? 1 : 0.92, anchor: .top)
        .offset(y: settled ? 0 : -10)
        .opacity(settled ? 1 : 0)
        .onAppear {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.72)) { shown = true }
            withAnimation(.easeOut(duration: 1.1).repeatCount(2, autoreverses: false)) { halo = true }
        }
    }
}

/// 菜单栏那一条里的小标记：有颜色、不遮内容。点一下展开
public struct NudgeChipView: View {
    public var item: StageItem
    public var onTap: () -> Void
    public init(item: StageItem, onTap: @escaping () -> Void = {}) { self.item = item; self.onTap = onTap }

    public var body: some View {
        Button(action: onTap) {
            HStack(spacing: 4) {
                ForEach(item.kinds.prefix(3), id: \.rawValue) { k in
                    Image(systemName: HealthGlyph.symbol(for: k.rawValue)).font(.system(size: ZSize.label - 1, weight: .bold))
                }
                Text(ReminderKindRegistry.shared.spec(item.kinds.first ?? .water)?.title() ?? "").font(.system(size: ZSize.label, weight: .semibold)).fixedSize()
            }
            .foregroundStyle(.white)
            .padding(.horizontal, ZSpace.s2).frame(height: 20)
            .background(Capsule().fill(NudgeTint.color(item.kinds.first?.rawValue)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.notice.title)
    }
}

/// 点完之后的一句回执
public struct NudgeAckView: View {
    public var text: String
    public init(text: String) { self.text = text }
    public var body: some View {
        HStack(spacing: ZSpace.s2) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(ZapthenStyle.switchOn)
            Text(text).font(.system(size: ZSize.body, weight: .medium)).foregroundStyle(ZapthenStyle.text1).fixedSize()
        }
        .padding(.horizontal, ZSpace.s4).frame(height: 40)
        .modifier(NudgeSurface())
        .padding(.horizontal, ZSpace.s6).padding(.top, ZSpace.inset).padding(.bottom, ZSpace.s6)
    }
}

/// 把舞台的状态放到屏幕上
@MainActor
public final class NudgeStagePresenter {
    public static let shared = NudgeStagePresenter()
    public static let tickID = "health.stage"
    static let pillID = "nudge.pill", chipID = "nudge.chip"

    private let host: OverlayHost
    private let scheduler: TickScheduler
    private var shownKey: String?
    private var subscribed = false

    public init(host: OverlayHost = .shared, scheduler: TickScheduler = .shared) { self.host = host; self.scheduler = scheduler }

    /// 接到提醒中心上。只有 App 真跑起来才调；单测和离屏出图不走这里
    public func install(center: ReminderCenter) {
        guard !subscribed else { return }
        subscribed = true
        center.stageHovering = { [weak self] in self?.isHovering ?? false }
        center.stageSync = { [weak self, weak center] in if let center { self?.sync(center) } }
        center.stageEnabled = true
        scheduler.subscribe(TickSubscription(id: Self.tickID, visibleInterval: 1, hiddenInterval: 1, catchUpOnWake: false,
                                             isActive: { [weak center] in center?.stage.isActive ?? false },
                                             run: { [weak center] _ in center?.stageTick() }))
    }

    private var isHovering: Bool {
        let p = NSEvent.mouseLocation
        return (host.windows(Self.pillID) + host.windows(Self.chipID)).contains { $0.frame.contains(p) }
    }

    func sync(_ center: ReminderCenter) {
        scheduler.poke()
        let stage = center.stage
        let key: String?
        switch stage.display {
        case .none: key = nil
        case .pill: key = "pill-\(stage.item?.id ?? "")"
        case .chip: key = "chip-\(stage.item?.id ?? "")"
        case .ack(let t): key = "ack-\(t)"
        }
        guard key != shownKey else { return }
        shownKey = key
        host.hide(Self.pillID); host.hide(Self.chipID)
        switch stage.display {
        case .none: break
        case .pill:
            guard let item = stage.item else { return }
            show(Self.pillID, placement: { s, size in NudgeGeometry.pill(size: size, screen: s) }) {
                NudgePillView(item: item, onButton: { [weak center] in center?.stageButton($0) })
            }
        case .chip:
            guard let item = stage.item else { return }
            show(Self.chipID, fade: 0.2, placement: { s, size in NudgeGeometry.chip(size: size, screen: s, notchRight: Self.notchRight(s)) }) {
                NudgeChipView(item: item, onTap: { [weak center] in center?.stageExpand() })
            }
        case .ack(let t):
            show(Self.pillID, placement: { s, size in NudgeGeometry.pill(size: size, screen: s) }) { NudgeAckView(text: t) }
        }
    }

    private func show<C: View>(_ id: String, fade: TimeInterval = 0, placement: @escaping OverlayPlacement, @ViewBuilder content: () -> C) {
        var spec = OverlaySpec(id: id, kind: .passthrough, dismissal: .persistent, content: content)
        spec.fade = fade
        spec.acceptsClicks = true
        spec.excludedFromCapture = true
        spec.placement = placement
        host.show(spec)
    }

    /// 有刘海的屏：刘海右边缘的 x（全局坐标）
    private static func notchRight(_ s: OverlayScreen) -> CGFloat? {
        guard let ns = NSScreen.screens.first(where: { $0.frame == s.frame }), ns.safeAreaInsets.top > 0, let right = ns.auxiliaryTopRightArea else { return nil }
        return right.minX
    }
}
