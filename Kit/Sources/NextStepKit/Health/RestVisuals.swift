import SwiftUI
import AppKit

// 0.37.0（卡 37）：护眼与休息的屏幕形式。只在底座的浮层层（`OverlayHost`）上登记，不自己 new 窗口：
//   柔光   鼠标所在屏四边内缘约 24pt 的暖色渐变；淡入 0.6 秒、停 3 秒、淡出 1 秒（遵循「减弱动态效果」：不做渐变，静态亮 3 秒）。点击穿透、不抢焦点。
//   小卡   屏幕角落一张「看远处，20 秒」+ 圆环倒计时；到点淡出，点 × 算跳过。只有卡本身接鼠标，窗口只有卡那么大，不挡下面的操作，不成为 key。
//   遮罩   整屏模糊 + 圆环 + 一句话 +「跳过」（Esc / 点击）；默认不开。同一天跳过 ≥ 3 次提示一次「改用柔光？」。
// 柔光和遮罩只属于环境类，出门前过打扰策略（`DisturbPolicy`）；专注、开会时不出。倒计时的到点靠统一调度（`rest.visual`），不新开定时器。
// 全程不读按键内容：遮罩只认 Esc 一个键，小卡不接键盘。

/// 一次要放到屏幕上的形式
public struct VisualRequest: Equatable, Sendable {
    public var id: String
    public var kinds: [ReminderKind]
    public var glow: Bool
    public var scrim: Bool
    /// 角落小卡（护眼的柔光形式带它）：「看远处 N 秒」
    public var card: Bool
    public var seconds: Int
    public init(id: String, kinds: [ReminderKind], glow: Bool, scrim: Bool, card: Bool, seconds: Int) {
        self.id = id; self.kinds = kinds; self.glow = glow; self.scrim = scrim; self.card = card; self.seconds = seconds
    }
    public var isEmpty: Bool { !glow && !scrim && !card }
}

public enum VisualOutcome: Equatable, Sendable {
    /// 倒计时走完
    case completed
    /// 点了 ×、按了 Esc、点了遮罩
    case skipped
}

@MainActor
public protocol RestVisualPresenting: AnyObject {
    /// 放一次提醒的形式；用户的响应通过 `respond` 交回（`scrim` 告诉调用方这是遮罩还是小卡）
    func present(_ request: VisualRequest, respond: @escaping (VisualOutcome, _ scrim: Bool) -> Void)
    /// 手动「现在休息一下」：倒计时 `seconds` 秒的小卡（`scrim` 为真用整屏遮罩）
    func startRest(seconds: Int, scrim: Bool, respond: @escaping (VisualOutcome, _ scrim: Bool) -> Void)
    /// 「改用柔光？」提示
    func showGlowHint(accept: @escaping () -> Void)
    func dismissAll()
}

// MARK: 视图

public enum RestStyle {
    /// 暖色：柔光和圆环用同一组
    public static let warm = Color(red: 1.0, green: 0.72, blue: 0.38)
    public static let warmDeep = Color(red: 1.0, green: 0.55, blue: 0.25)
    public static let edge: CGFloat = 64
    public static let fadeIn: Double = 0.6, hold: Double = 5, fadeOut: Double = 1
}

/// 四边内缘的柔光。`progress` 为 nil 时由视图自己按「淡入 → 停留 → 淡出」播放；离屏出图时传一个固定的亮度
public struct GlowEdgesView: View {
    public var level: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = 0.0
    public init(level: Double? = nil) { self.level = level }

    public var body: some View {
        let a = level ?? shown
        ZStack {
            edge(.top, from: .top, to: .bottom); edge(.bottom, from: .bottom, to: .top)
            edge(.leading, from: .leading, to: .trailing); edge(.trailing, from: .trailing, to: .leading)
        }
        .opacity(a)
        .allowsHitTesting(false)
        .onAppear { if level == nil { play() } }
        .accessibilityHidden(true)
    }

    private func edge(_ side: Alignment, from: UnitPoint, to: UnitPoint) -> some View {
        let horizontal = side == .top || side == .bottom
        return LinearGradient(colors: [RestStyle.warmDeep.opacity(0.95), RestStyle.warm.opacity(0.0)], startPoint: from, endPoint: to)
            .frame(width: horizontal ? nil : RestStyle.edge, height: horizontal ? RestStyle.edge : nil)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: side)
    }

    private func play() {
        if reduceMotion { shown = 1; return }                      // 减弱动态效果：不渐变，静态亮着（时长由控制器按 3 秒收）
        withAnimation(.easeOut(duration: RestStyle.fadeIn)) { shown = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + RestStyle.fadeIn + RestStyle.hold) {
            withAnimation(.easeIn(duration: RestStyle.fadeOut)) { shown = 0 }
        }
    }
}

/// 圆环倒计时：`remaining / total`
struct RestRing: View {
    var remaining: Double
    var total: Double
    var size: CGFloat = 34
    var lineWidth: CGFloat = 4
    var body: some View {
        ZStack {
            Circle().stroke(ZapthenStyle.hairline, lineWidth: lineWidth)
            Circle().trim(from: 0, to: total > 0 ? max(0, min(1, remaining / total)) : 0)
                .stroke(RestStyle.warmDeep, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)).rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 角落小卡：「看远处，20 秒」+ 圆环；右上角 ×
public struct RestCornerCard: View {
    public var title: String
    public var seconds: Int
    public var total: Int
    public var onSkip: () -> Void
    public init(title: String, seconds: Int, total: Int, onSkip: @escaping () -> Void = {}) { self.title = title; self.seconds = seconds; self.total = total; self.onSkip = onSkip }

    public var body: some View {
        HStack(spacing: ZSpace.s3) {
            ZStack {
                RestRing(remaining: Double(seconds), total: Double(total), size: total > 99 ? 46 : 34)
                Text(total > 99 ? RestFormat.clock(seconds) : "\(seconds)").font(.system(size: ZSize.meta, weight: .medium).monospacedDigit()).foregroundStyle(ZapthenStyle.text1)
            }
            Text(title).font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text1).lineLimit(1).fixedSize()
            Button(action: onSkip) {
                Image(systemName: "xmark").font(.system(size: ZSize.meta, weight: .semibold)).foregroundStyle(ZapthenStyle.text3)
                    .frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel(L("跳过"))
        }
        .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s3)
        .panelSurface()
        .padding(PanelMetrics.shadowInset)
    }
}

/// 休息遮罩的内容：圆环 + 一句话 + 「跳过」。背景模糊由 `RestScrimView` 铺
public struct RestScrimView: View {
    public var title: String
    public var detail: String
    public var seconds: Int
    public var total: Int
    public var onSkip: () -> Void
    public init(title: String, detail: String, seconds: Int, total: Int, onSkip: @escaping () -> Void = {}) {
        self.title = title; self.detail = detail; self.seconds = seconds; self.total = total; self.onSkip = onSkip
    }

    public var body: some View {
        VStack(spacing: ZSpace.s5) {
            ZStack {
                RestRing(remaining: Double(seconds), total: Double(total), size: 96, lineWidth: 6)
                Text(RestFormat.clock(seconds)).font(.system(size: ZSize.result + 4, weight: .light).monospacedDigit()).foregroundStyle(.white)
            }
            VStack(spacing: ZSpace.s2) {
                Text(title).font(.system(size: ZSize.result, weight: .medium)).foregroundStyle(.white)
                Text(detail).font(.system(size: ZSize.body)).foregroundStyle(.white.opacity(0.7))
            }
            Button(action: onSkip) {
                Text(L("跳过")).font(.system(size: ZSize.body)).foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, ZSpace.s5).padding(.vertical, ZSpace.s2)
                    .background(Capsule().fill(.white.opacity(0.14)))
            }
            .buttonStyle(.plain)
            Text(L("按 Esc 或点一下也可以跳过")).font(.system(size: ZSize.meta)).foregroundStyle(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RestBlur())
        .contentShape(Rectangle())
        .onTapGesture(perform: onSkip)
    }
}

/// 整屏模糊：窗口里用系统材质，离屏出图画近似层
struct RestBlur: View {
    var body: some View {
        if ZapthenStyle.offscreenMaterial { Color.black.opacity(0.35) } else { RestBlurMaterial() }
    }
}

private struct RestBlurMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow; v.blendingMode = .behindWindow; v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

/// 「改用柔光？」提示：同一天遮罩被跳过 3 次之后出一次
public struct GlowHintCard: View {
    public var onAccept: () -> Void
    public var onDismiss: () -> Void
    public init(onAccept: @escaping () -> Void = {}, onDismiss: @escaping () -> Void = {}) { self.onAccept = onAccept; self.onDismiss = onDismiss }

    public var body: some View {
        VStack(alignment: .leading, spacing: ZSpace.s3) {
            Text(L("改用柔光？")).font(.system(size: ZSize.body, weight: .medium)).foregroundStyle(ZapthenStyle.text1)
            Text(L("今天已经跳过 3 次遮罩了。柔光只在屏幕边上亮一圈，不会盖住你的内容。")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: ZSpace.s3) {
                Button(L("改用柔光"), action: onAccept).buttonStyle(.borderedProminent).tint(ZapthenStyle.accent)
                Button(L("不用"), action: onDismiss)
            }
            .controlSize(.small)
        }
        .frame(width: 260, alignment: .leading)
        .padding(ZSpace.s4)
        .panelSurface()
        .padding(PanelMetrics.shadowInset)
    }
}

public enum RestFormat {
    /// 秒 → 「0:20」「5:00」
    public static func clock(_ s: Int) -> String { String(format: "%d:%02d", max(0, s) / 60, max(0, s) % 60) }
}

// MARK: 控制器

/// 把请求放到屏幕上：柔光（穿透）+ 角落小卡（只接鼠标）/ 遮罩，用统一调度的 `rest.visual` 订阅推进倒计时和到点收起。
@MainActor
public final class RestVisualController: RestVisualPresenting, ObservableObject {
    public static let shared = RestVisualController()
    public static let tickID = "rest.visual"
    static let glowID = "rest.glow", cardID = "rest.card", scrimID = "rest.scrim", hintID = "rest.hint"

    private struct Session {
        var request: VisualRequest
        var started: Date
        var total: Int
        var scrimOn: Bool
        var cardOn: Bool
        var respond: (VisualOutcome, Bool) -> Void
        var finished = false
    }

    private let host: OverlayHost
    private let scheduler: TickScheduler
    private let now: () -> Date
    private let reduceMotion: () -> Bool
    @Published private var remaining = 0
    private var session: Session?
    private var glowUntil: Date?
    private var hintOn = false
    private var subscribed = false

    public init(host: OverlayHost = .shared, scheduler: TickScheduler = .shared, now: @escaping () -> Date = { Date() },
                reduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) {
        self.host = host; self.scheduler = scheduler; self.now = now; self.reduceMotion = reduceMotion
    }

    public var isShowing: Bool { session != nil || glowUntil != nil || hintOn }

    private func ensureSubscribed() {
        guard !subscribed else { return }
        subscribed = true
        scheduler.subscribe(TickSubscription(id: Self.tickID, visibleInterval: 1, hiddenInterval: 1, catchUpOnWake: false,
                                             isActive: { [weak self] in self?.isShowing ?? false }, run: { [weak self] t in self?.tick(t) }))
    }

    // MARK: 放

    public func present(_ request: VisualRequest, respond: @escaping (VisualOutcome, Bool) -> Void) {
        guard !request.isEmpty else { return }
        ensureSubscribed()
        let t = now()
        if request.glow || request.card { showGlow(until: t.addingTimeInterval(RestStyle.fadeIn + RestStyle.hold + RestStyle.fadeOut), staticSeconds: RestStyle.hold) }
        if request.scrim { startSession(request, total: max(1, request.seconds), scrim: true, card: false, respond: respond) }
        else if request.card { startSession(request, total: max(1, request.seconds), scrim: false, card: true, respond: respond) }
        scheduler.poke()
    }

    public func startRest(seconds: Int, scrim: Bool, respond: @escaping (VisualOutcome, Bool) -> Void) {
        ensureSubscribed()
        let req = VisualRequest(id: "rest-now", kinds: [], glow: false, scrim: scrim, card: !scrim, seconds: seconds)
        startSession(req, total: max(1, seconds), scrim: scrim, card: !scrim, respond: respond)
        scheduler.poke()
    }

    private func showGlow(until: Date, staticSeconds: Double) {
        var spec = OverlaySpec(id: Self.glowID, kind: .passthrough, dismissal: .persistent) { GlowEdgesView() }
        spec.fade = 0
        host.show(spec)
        // 减弱动态效果：不渐变，静态亮 3 秒就收
        glowUntil = reduceMotion() ? now().addingTimeInterval(staticSeconds) : until
    }

    private func startSession(_ request: VisualRequest, total: Int, scrim: Bool, card: Bool, respond: @escaping (VisualOutcome, Bool) -> Void) {
        finishSession(.skipped, silently: true)
        session = Session(request: request, started: now(), total: total, scrimOn: scrim, cardOn: card, respond: respond)
        remaining = total
        if scrim {
            var spec = OverlaySpec(id: Self.scrimID, kind: .scrim, dismissal: .persistent) { RestScrimHost(controller: self) }
            spec.fade = 0.25
            spec.onDismiss = { [weak self] in self?.finishSession(.skipped) }
            host.show(spec)
        } else if card {
            // 0.54.0：护眼小卡点外面不算跳过（继续干活的一次点击不是拒绝），只有 × 才算；手动休息沿用「点外面 = 不休息了」
            var spec = OverlaySpec(id: Self.cardID, kind: .passthrough, dismissal: request.kinds.isEmpty ? .transient : .persistent) { RestCardHost(controller: self) }
            spec.fade = 0.25
            spec.acceptsClicks = true
            spec.onDismiss = { [weak self] in self?.finishSession(.skipped) }
            spec.placement = { screen, size in
                let w = max(size.width, 240), h = max(size.height, 70)
                return NudgeGeometry.pill(size: CGSize(width: w, height: h), screen: screen).offsetBy(dx: 0, dy: -8)
            }
            host.show(spec)
        }
    }

    public func showGlowHint(accept: @escaping () -> Void) {
        ensureSubscribed()
        hintOn = true
        var spec = OverlaySpec(id: Self.hintID, kind: .passthrough, dismissal: .persistent) {
            GlowHintCard(onAccept: { [weak self] in accept(); self?.hideHint() }, onDismiss: { [weak self] in self?.hideHint() })
        }
        spec.fade = 0.25
        spec.acceptsClicks = true
        spec.placement = { screen, size in
            let w = max(size.width, 290), h = max(size.height, 120)
            return CGRect(x: screen.visibleFrame.maxX - w - 12, y: screen.visibleFrame.maxY - h - 8, width: w, height: h)
        }
        host.show(spec)
        hintUntil = now().addingTimeInterval(20)
        scheduler.poke()
    }
    private var hintUntil: Date?
    private func hideHint() { hintOn = false; hintUntil = nil; host.hide(Self.hintID) }

    public func dismissAll() {
        finishSession(.skipped, silently: true)
        glowUntil = nil; host.hide(Self.glowID)
        hideHint()
    }

    // MARK: 推进（统一调度每秒一次）

    func tick(_ t: Date) {
        if let until = glowUntil, t >= until { glowUntil = nil; host.hide(Self.glowID) }
        if let until = hintUntil, t >= until { hideHint() }
        if let s = session {
            let left = s.total - Int(t.timeIntervalSince(s.started).rounded(.down))
            remaining = max(0, left)
            if left <= 0 { finishSession(.completed) }
        }
    }

    private func finishSession(_ outcome: VisualOutcome, silently: Bool = false) {
        guard var s = session, !s.finished else { return }
        s.finished = true
        session = nil
        host.hide(s.scrimOn ? Self.scrimID : Self.cardID)
        if !silently { s.respond(outcome, s.scrimOn) }
    }

    fileprivate func skip() { finishSession(.skipped) }
    fileprivate var secondsLeft: Int { remaining }
    fileprivate var totalSeconds: Int { session?.total ?? 0 }
    fileprivate var restTitle: String {
        (session?.request.kinds.isEmpty ?? true) ? L("休息一下") : L("看远处，%lld 秒", totalSeconds)
    }
}

private struct RestCardHost: View {
    @ObservedObject var controller: RestVisualController
    var body: some View {
        RestCornerCard(title: controller.restTitle, seconds: controller.secondsLeft, total: controller.totalSeconds, onSkip: { controller.skip() })
    }
}

private struct RestScrimHost: View {
    @ObservedObject var controller: RestVisualController
    var body: some View {
        RestScrimView(title: controller.restTitle, detail: L("让眼睛离开屏幕一会儿"), seconds: controller.secondsLeft, total: controller.totalSeconds, onSkip: { controller.skip() })
    }
}
