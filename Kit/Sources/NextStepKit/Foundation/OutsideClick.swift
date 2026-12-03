import AppKit

// 0.43.0（卡 44）底座第十样「工具生命周期约定」之一：收起。
// 一个浮层从出现到离开，要有统一的约定：临时的（点小窗外任意处就收起）和常驻的（只认 Esc 和 ×）。
// 判断「这一下算不算点了外面」只有这一个纯函数，随手面板（PanelController）和浮层底座（OverlayHost）共用，不各写一份。

/// 浮层的收起方式：新建浮层必须写明（`OverlaySpec` 的初始化参数没有默认值；foundation_guard 规则 18 再查一遍）
public enum OverlayDismissal: String, Equatable, Sendable, CaseIterable {
    /// 临时：点小窗外任意处、切到别的 App、叫出随手面板，都收起；Esc、× 照旧
    case transient
    /// 常驻：只认 Esc 和 ×（钉在屏幕上、遮罩、提示）
    case persistent
}

/// 浮层是怎么离开的（遥测 `overlay_dismiss` 的取值）
public enum OverlayDismissReason: String, Equatable, Sendable, CaseIterable {
    /// 点了小窗外面，或叫出了随手面板
    case outside
    /// 切到了别的 App
    case appSwitch = "app_switch"
    case esc
    /// 点了小窗上的 ×
    case close
}

/// 一次完整的鼠标点击（按下到松手）
public struct ClickSample: Equatable, Sendable {
    public var down: CGPoint
    public var up: CGPoint
    /// 按住期间离按下点最远走到哪（拖动判定用，比只看起止点更准：拖出去再拖回来也是拖动）
    public var travel: CGFloat
    /// 按下或松手时，正在用输入法组字
    public var composing: Bool
    public init(down: CGPoint, up: CGPoint, travel: CGFloat? = nil, composing: Bool = false) {
        self.down = down; self.up = up; self.composing = composing
        self.travel = max(travel ?? 0, OutsideClick.distance(down, up))
    }
}

public enum OutsideClick {
    /// 按住后挪动超过这么多点就算拖动，不算点击
    public static let dragSlop: CGFloat = 4

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    /// 这一下该不该把「护着的区域」里的浮层收起。纯函数：
    /// - 松手时才判定（`ClickSample` 是按下到松手的整段），不在按下时判定；
    /// - 移动超过 4 pt 算拖动（比如从访达往网站小窗里拖图片），不收起；
    /// - 组字中不收起（输入法的候选框属于另一个进程，点候选字在系统看来是点了外面）；
    /// - 按下或松手有一个落在护着的区域里（小窗、它的阴影留白），不收起；
    /// - 其余都算「外面」，包括 Zapthen 自己的菜单栏图标（它不在护着的区域里）。
    public static func shouldDismiss(_ s: ClickSample, protected frames: [CGRect]) -> Bool {
        guard !s.composing else { return false }
        guard s.travel <= dragSlop else { return false }
        if frames.contains(where: { $0.contains(s.down) || $0.contains(s.up) }) { return false }
        return true
    }

    /// 随手面板里点外面的两个例外照旧：对话模式（用户常要回源 App 复制东西）、AI 生成中（只有 Esc 能取消）
    public static func panelClosesOnOutside(mode: PanelMode, aiGenerating: Bool, askFailed: Bool = false) -> Bool {
        if case .ask = mode { return askFailed }          // 对话出错了就没有要回头复制的内容，点外面也能关，免得报错窗口置顶关不掉
        if case .ai = mode, aiGenerating { return false }
        return true
    }

    /// 这个第一响应者正在用输入法组字吗（普通文本框 / 网页都问一遍）
    @MainActor
    public static func isComposing(_ responder: NSResponder?) -> Bool {
        guard let responder else { return false }
        if let client = responder as? NSTextInputClient { return client.hasMarkedText() }
        let sel = NSSelectorFromString("hasMarkedText")
        guard responder.responds(to: sel), let imp = responder.method(for: sel) else { return false }
        typealias Fn = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(imp, to: Fn.self)(responder, sel)
    }
}

/// 监听鼠标点击（本 App 之外的由全局监听收，本 App 之内的由本地监听收），每次松手交出一份 `ClickSample`。
/// 只记录自己见过按下的点击：监听是在一次点击中途装上的（比如点一下图标打开小窗），那次点击不算。
@MainActor
public final class OutsideClickMonitor {
    private var global: Any?
    private var local: Any?
    private var downs: [Int: (point: CGPoint, composing: Bool)] = [:]
    private var travel: [Int: CGFloat] = [:]
    private let location: () -> CGPoint
    private let composing: () -> Bool
    private let onClick: (ClickSample) -> Void

    public init(location: @escaping () -> CGPoint = { NSEvent.mouseLocation }, composing: @escaping () -> Bool, onClick: @escaping (ClickSample) -> Void) {
        self.location = location; self.composing = composing; self.onClick = onClick
    }

    deinit {
        if let g = global { NSEvent.removeMonitor(g) }
        if let l = local { NSEvent.removeMonitor(l) }
    }

    public var isRunning: Bool { global != nil }

    private static let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp, .rightMouseUp, .otherMouseUp,
                                                      .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]

    public func start() {
        guard global == nil else { return }
        global = NSEvent.addGlobalMonitorForEvents(matching: Self.mask) { [weak self] e in
            let t = e.type, n = e.buttonNumber
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.handle(type: t, button: n) } }
        }
        local = NSEvent.addLocalMonitorForEvents(matching: Self.mask) { [weak self] e in
            let t = e.type, n = e.buttonNumber
            MainActor.assumeIsolated { self?.handle(type: t, button: n) }
            return e
        }
    }

    public func stop() {
        if let g = global { NSEvent.removeMonitor(g); global = nil }
        if let l = local { NSEvent.removeMonitor(l); local = nil }
        downs = [:]; travel = [:]
    }

    /// 事件入口（单测直接调，不用造真事件）
    public func handle(type: NSEvent.EventType, button: Int) {
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            downs[button] = (location(), composing())
            travel[button] = 0
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            if let d = downs[button] { travel[button] = max(travel[button] ?? 0, OutsideClick.distance(d.point, location())) }
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            guard let d = downs.removeValue(forKey: button) else { return }
            let far = travel.removeValue(forKey: button) ?? 0
            let up = location()
            onClick(ClickSample(down: d.point, up: up, travel: max(far, OutsideClick.distance(d.point, up)), composing: d.composing || composing()))
        default: break
        }
    }
}
