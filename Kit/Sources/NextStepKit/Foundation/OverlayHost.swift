import AppKit
import SwiftUI

// 0.34.0（卡 34）底座 B1：屏幕浮层层。
// 后面的模块（网站面板、护眼柔光 / 休息遮罩、钉在屏幕上、取色提示）要往屏幕上放东西，一律在这里登记一个浮层，不再各自 new 一个 NSPanel。
// 三种形态，多个实例按 id 并存：
//   .interactive  可交互小窗：能成为 key window 收键盘（含输入法），可拖可缩，按 id 记位置和大小，Esc 收起，外壳 `.panelSurface()`
//   .passthrough  穿透浮层：点击穿透、不抢焦点、不进窗口循环、不入调度中心；鼠标所在屏或每块屏各一个；淡入淡出，遵循「减弱动态效果」
//   .scrim        整屏遮罩：盖住鼠标所在屏，接 Esc 与点击，不读按键内容
// 共同点：全程不调用 NSApp.activate；屏幕增减时重建或夹回可见区；三种形态都能离屏出图（`OverlayChrome` 是放进窗口的同一份根视图）。
// 不迁移的：随手面板 `PanelController` 与小条 `BarPanel` 是单实例主面板，迁移的风险大于收益（见卡 34「手段 → 真正变量 → 取舍」）。

public enum OverlayKind: String, Equatable, Sendable, CaseIterable { case interactive, passthrough, scrim }

public enum OverlayScreens: Equatable, Sendable {
    /// 鼠标所在的那块屏
    case underMouse
    /// 每块屏一个
    case every
}

/// 一块屏幕（和 NSScreen 解耦，单测可以随便造几块）
public struct OverlayScreen: Equatable, Sendable {
    public var id: Int
    public var frame: CGRect
    public var visibleFrame: CGRect
    public init(id: Int, frame: CGRect, visibleFrame: CGRect? = nil) { self.id = id; self.frame = frame; self.visibleFrame = visibleFrame ?? frame }
}

/// 放哪儿：拿到屏幕和内容的合适大小，返回窗口的 frame（全局坐标）
public typealias OverlayPlacement = @MainActor (OverlayScreen, CGSize) -> CGRect

public struct OverlaySpec {
    public var id: String
    public var kind: OverlayKind
    /// 0.43.0：收起方式，新建浮层必须写明（初始化参数没有默认值）。临时 = 点小窗外、切到别的 App、叫出随手面板都收起；常驻 = 只认 Esc 和 ×
    public var dismissal: OverlayDismissal
    public var content: AnyView
    /// nil = 按形态取默认：小窗 .floating，穿透 .popUpMenu，遮罩 .screenSaver
    public var level: NSWindow.Level?
    public var screens: OverlayScreens = .underMouse
    /// 淡入淡出秒数；0 = 不做动画。系统开了「减弱动态效果」时一律不做
    public var fade: TimeInterval = 0.15
    /// 小窗：内容区的默认大小 / 下限 / 上限（不含阴影留白）
    public var defaultSize = CGSize(width: 420, height: 320)
    public var minSize = CGSize(width: 240, height: 160)
    public var maxSize = CGSize(width: 1600, height: 1200)
    public var resizable = true
    /// 小窗以外的形态：窗口放哪儿；nil = 盖满屏幕
    public var placement: OverlayPlacement?
    /// Esc / 点击空白处收起之后调用
    public var onDismiss: (() -> Void)?
    /// 遮罩被点击（不含 Esc）
    public var onClick: (() -> Void)?
    /// 0.54.0：不进录屏、截屏和屏幕共享（提醒胶囊）
    public var excludedFromCapture = false
    /// 0.37.0：穿透浮层里的内容要接鼠标（角落小卡的 ×、按钮）。窗口只有 `placement` 给的那么大，其余地方照样点得穿；仍然不抢焦点、不成为 key
    public var acceptsClicks = false
    /// 0.41.0：小窗显示时要不要立刻成为 key（默认要，网站面板要马上能打字）。钉在屏幕上不要：不抢焦点，用户点一下小窗才成为 key
    public var takesKey = true
    /// 0.41.0：小窗要不要按 id 记位置大小（默认记）。钉在屏幕上是临时的，关掉不留数据，所以不记
    public var remembersFrame = true
    /// 0.41.0：没有记过位置时放哪儿（默认屏幕正中）。参数是目标屏幕和窗口大小（含阴影留白）
    public var initialFrame: (@MainActor (OverlayScreen, CGSize) -> CGRect)?
    /// 0.43.0：小窗是 key 时的组合键（⌘1～⌘9 切换网站）：返回 true = 已处理，不再交给里面的网页
    public var onKeyEquivalent: (@MainActor (NSEvent) -> Bool)?

    public init<C: View>(id: String, kind: OverlayKind, dismissal: OverlayDismissal, @ViewBuilder content: () -> C) {
        self.id = id; self.kind = kind; self.dismissal = dismissal; self.content = AnyView(content())
    }

    public var effectiveLevel: NSWindow.Level {
        if let level { return level }
        switch kind {
        case .interactive: return .floating
        case .passthrough: return .popUpMenu
        case .scrim: return .screenSaver
        }
    }
}

// MARK: 根视图（窗口里放的和离屏出图画的是同一份）

public struct OverlayChrome: View {
    public let kind: OverlayKind
    public let content: AnyView
    public init(kind: OverlayKind, content: AnyView) { self.kind = kind; self.content = content }

    public var body: some View {
        switch kind {
        case .interactive:
            content.panelSurface().padding(PanelMetrics.shadowInset)
        case .passthrough:
            content
        case .scrim:
            ZStack { Color.black.opacity(0.55); content }
        }
    }
}

// MARK: 几何（纯函数）

public enum OverlayGeometry {
    /// 把 frame 夹回可见区：和某块可见区重叠不到一半就挪到重叠最多（都不重叠取第一块）的那块里；尺寸不超过那块
    public static func clamp(_ frame: CGRect, to visible: [CGRect]) -> CGRect {
        guard !visible.isEmpty else { return frame }
        func overlap(_ v: CGRect) -> CGFloat { let i = frame.intersection(v); return i.isNull ? 0 : i.width * i.height }
        let best = visible.max { overlap($0) < overlap($1) } ?? visible[0]
        let area = max(frame.width * frame.height, 1)
        if overlap(best) >= area * 0.5 { return frame }
        var out = frame
        out.size.width = min(out.width, best.width)
        out.size.height = min(out.height, best.height)
        out.origin.x = min(max(out.minX, best.minX), best.maxX - out.width)
        out.origin.y = min(max(out.minY, best.minY), best.maxY - out.height)
        return out
    }

    /// 默认位置：可见区正中
    public static func centered(size: CGSize, in visible: CGRect) -> CGRect {
        CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height)
    }

    /// 菜单栏图标下方的提示条：水平居中于图标窗口，上沿压在图标下面，阴影留白吃掉 2pt
    public static func belowWindow(_ anchor: CGRect, size: CGSize) -> CGRect {
        CGRect(x: anchor.midX - size.width / 2, y: anchor.minY - size.height + PanelMetrics.shadowInset - 2, width: size.width, height: size.height)
    }
}

/// 小窗的位置与大小记忆：按 id 存在 UserDefaults（`overlay.frame.<id>`），不同步
public struct OverlayFrameStore {
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    static func key(_ id: String) -> String { "overlay.frame.\(id)" }
    public func load(_ id: String) -> CGRect? {
        guard let s = defaults.string(forKey: Self.key(id)) else { return nil }
        let r = NSRectFromString(s)
        return r.width > 0 && r.height > 0 ? r : nil
    }
    // view-guard-ok: 浮层位置记忆的存取，由窗口移动 / 缩放的事件回调写，不是视图 body 里的副作用
    public func save(_ id: String, _ frame: CGRect) { defaults.set(NSStringFromRect(frame), forKey: Self.key(id)) }
    public func forget(_ id: String) { defaults.removeObject(forKey: Self.key(id)) }
}

// MARK: 窗口

/// 可交互小窗：nonactivating，能成为 key（键盘与输入法进得来），不成为 main；Esc 收起
final class InteractiveOverlayWindow: NSPanel {
    var onEscape: (() -> Void)?
    var onKeyEquivalent: (@MainActor (NSEvent) -> Bool)?
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: true)
        isFloatingPanel = true
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false                       // 阴影由 SwiftUI 的 panelSurface 画
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEscape?() } else { super.keyDown(with: event) }
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let h = onKeyEquivalent, MainActor.assumeIsolated({ h(event) }) { return true }
        return super.performKeyEquivalent(with: event)
    }
}

/// 穿透浮层：点击穿透、不抢焦点、不进窗口循环、不入调度中心
final class PassthroughOverlayWindow: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// 整屏遮罩：接 Esc 与点击。只认 Esc 这一个键，其余按键一概吞掉、不读内容
final class ScrimOverlayWindow: NSPanel {
    var onEscape: (() -> Void)?
    var onClick: (() -> Void)?
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { onEscape?() } }
    override func mouseDown(with event: NSEvent) { onClick?() }
}

// MARK: 管理器

@MainActor
public final class OverlayHost {
    public static let shared = OverlayHost()

    public enum Presenter: Sendable {
        /// 真的把窗口放上屏幕
        case live
        /// 只建窗口、不 orderFront（单测断言窗口属性用，零窗口上屏）
        case offscreen
    }

    private struct Entry {
        var spec: OverlaySpec
        var windows: [NSWindow]
        var tokens: [NSObjectProtocol]
    }

    private let store: OverlayFrameStore
    private let presenter: Presenter
    private let screensProvider: () -> [OverlayScreen]
    private let mouseProvider: () -> CGPoint
    private let reduceMotion: () -> Bool
    private var entries: [String: Entry] = [:]
    private var screenToken: NSObjectProtocol?
    /// 0.43.0：临时浮层的收起——点外面（鼠标监听）与切到别的 App（工作区通知），只在有临时浮层时才装
    private var clickMonitor: OutsideClickMonitor?
    private var appSwitchToken: NSObjectProtocol?
    private let ownBundleID: String?
    /// 遥测出口：浮层是怎么离开的。测试换成记录器
    public var trackDismiss: (OverlayDismissReason) -> Void = { Telemetry.shared.track(.overlayDismiss(reason: $0)) }

    public init(store: OverlayFrameStore = OverlayFrameStore(), presenter: Presenter = .live,
                screens: (() -> [OverlayScreen])? = nil, mouse: (() -> CGPoint)? = nil, reduceMotion: (() -> Bool)? = nil) {
        self.store = store
        self.presenter = presenter
        self.screensProvider = screens ?? {
            NSScreen.screens.enumerated().map { OverlayScreen(id: $0.offset, frame: $0.element.frame, visibleFrame: $0.element.visibleFrame) }
        }
        self.ownBundleID = Bundle.main.bundleIdentifier
        self.mouseProvider = mouse ?? { NSEvent.mouseLocation }
        self.reduceMotion = reduceMotion ?? { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        screenToken = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
    }

    deinit {
        if let t = screenToken { NotificationCenter.default.removeObserver(t) }
        if let t = appSwitchToken { NSWorkspace.shared.notificationCenter.removeObserver(t) }
    }

    // MARK: 查询

    public func isShown(_ id: String) -> Bool { entries[id] != nil }
    public var shownIDs: [String] { entries.keys.sorted() }
    public func windows(_ id: String) -> [NSWindow] { entries[id]?.windows ?? [] }

    // MARK: 显示与收起

    /// 显示一个浮层。同一个 id 已经在显示：小窗直接带到最前并成为 key；其余形态按新的内容重建
    public func show(_ spec: OverlaySpec) {
        if let existing = entries[spec.id] {
            if spec.kind == .interactive, existing.spec.kind == .interactive, let w = existing.windows.first {
                bringToFront(w, takesKey: spec.takesKey)
                return
            }
            tearDown(spec.id, animated: false)
        }
        let screens = screensProvider()
        guard !screens.isEmpty else { return }
        let targets = targetScreens(for: spec, screens: screens)
        var windows: [NSWindow] = []
        var tokens: [NSObjectProtocol] = []
        for screen in targets {
            let w = makeWindow(spec, screen: screen, all: screens)
            windows.append(w)
            if spec.kind == .interactive, spec.remembersFrame { tokens += observeFrame(of: w, id: spec.id) }
        }
        entries[spec.id] = Entry(spec: spec, windows: windows, tokens: tokens)
        updateDismissMonitors()
        guard presenter == .live else { return }
        for w in windows { present(w, spec: spec) }
    }

    /// 收起一个浮层（淡出后关掉）。没在显示就什么也不做。reason 非空 = 用户亲手收的（点 ×），记一次遥测
    public func hide(_ id: String, reason: OverlayDismissReason? = nil) {
        guard entries[id] != nil else { return }
        if let reason { trackDismiss(reason) }
        tearDown(id, animated: true)
    }

    /// 0.43.0：这个浮层的收起方式（网站小窗的「别收起」图钉在这里把临时改成常驻）
    public func dismissal(_ id: String) -> OverlayDismissal? { entries[id]?.spec.dismissal }

    public func setDismissal(_ id: String, _ d: OverlayDismissal) {
        guard entries[id] != nil else { return }
        entries[id]?.spec.dismissal = d
        updateDismissMonitors()
    }

    /// 0.43.0：把所有临时浮层收起（切到别的 App、叫出随手面板时）；常驻的不动。返回收起了几个
    @discardableResult
    public func dismissTransient(reason: OverlayDismissReason) -> Int {
        let ids = entries.filter { $0.value.spec.dismissal == .transient }.map(\.key)
        for id in ids { dismiss(id, reason: reason) }
        return ids.count
    }

    /// 点击判定：只收「护着的区域（它自己的窗口）」之外的临时浮层
    func handleClick(_ sample: ClickSample) {
        let ids = entries.filter { $0.value.spec.dismissal == .transient }.map(\.key)
        for id in ids {
            guard let e = entries[id] else { continue }
            if OutsideClick.shouldDismiss(sample, protected: e.windows.map(\.frame)) { dismiss(id, reason: .outside) }
        }
    }

    private func updateDismissMonitors() {
        let need = entries.values.contains { $0.spec.dismissal == .transient }
        guard presenter == .live else { return }
        if need {
            if clickMonitor == nil {
                clickMonitor = OutsideClickMonitor(composing: { [weak self] in self?.anyComposing() ?? false }, onClick: { [weak self] in self?.handleClick($0) })
            }
            clickMonitor?.start()
            if appSwitchToken == nil {
                appSwitchToken = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                    let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        if let own = self.ownBundleID, app?.bundleIdentifier == own { return }
                        self.dismissTransient(reason: .appSwitch)
                    }
                }
            }
        } else {
            clickMonitor?.stop()
            if let t = appSwitchToken { NSWorkspace.shared.notificationCenter.removeObserver(t); appSwitchToken = nil }
        }
    }

    private func anyComposing() -> Bool {
        entries.values.contains { $0.windows.contains { OutsideClick.isComposing($0.firstResponder) } }
    }

    public func hideAll() { for id in entries.keys { tearDown(id, animated: false) } }

    /// 屏幕增减 / 分辨率变了：小窗夹回可见区；穿透与遮罩按新的屏幕重建
    public func screensChanged() {
        let screens = screensProvider()
        let visible = screens.map(\.visibleFrame)
        for (id, entry) in entries {
            switch entry.spec.kind {
            case .interactive:
                guard let w = entry.windows.first else { continue }
                let clamped = OverlayGeometry.clamp(w.frame, to: visible)
                if clamped != w.frame { w.setFrame(clamped, display: true) }
            case .passthrough, .scrim:
                var spec = entry.spec
                spec.fade = 0
                tearDown(id, animated: false)
                if !screens.isEmpty { show(spec) }
            }
        }
    }

    // MARK: 建窗口

    private func targetScreens(for spec: OverlaySpec, screens: [OverlayScreen]) -> [OverlayScreen] {
        let mouse = mouseProvider()
        let under = screens.first { $0.frame.contains(mouse) } ?? screens[0]
        switch spec.kind {
        case .interactive, .scrim: return [under]
        case .passthrough: return spec.screens == .every ? screens : [under]
        }
    }

    private func makeWindow(_ spec: OverlaySpec, screen: OverlayScreen, all: [OverlayScreen]) -> NSWindow {
        let host = NSHostingView(rootView: OverlayChrome(kind: spec.kind, content: spec.content))
        host.layoutSubtreeIfNeeded()
        let fit = host.fittingSize
        let window: NSWindow
        switch spec.kind {
        case .interactive:
            let w = InteractiveOverlayWindow()
            w.onEscape = { [weak self] in self?.dismiss(spec.id) }
            w.onKeyEquivalent = spec.onKeyEquivalent
            let inset = PanelMetrics.shadowInset * 2
            if spec.resizable {
                w.minSize = CGSize(width: spec.minSize.width + inset, height: spec.minSize.height + inset)
                w.maxSize = CGSize(width: spec.maxSize.width + inset, height: spec.maxSize.height + inset)
            } else {
                w.styleMask.remove(.resizable)
            }
            let size = CGSize(width: spec.defaultSize.width + inset, height: spec.defaultSize.height + inset)
            let visible = all.map(\.visibleFrame)
            let saved = spec.remembersFrame ? store.load(spec.id) : nil
            let frame = saved.map { OverlayGeometry.clamp($0, to: visible) } ?? spec.initialFrame?(screen, size) ?? OverlayGeometry.centered(size: size, in: screen.visibleFrame)
            w.setFrame(frame, display: false)
            window = w
        case .passthrough:
            let w = PassthroughOverlayWindow()
            w.ignoresMouseEvents = !spec.acceptsClicks
            w.setFrame(spec.placement?(screen, fit) ?? screen.frame, display: false)
            window = w
        case .scrim:
            let w = ScrimOverlayWindow()
            w.onEscape = { [weak self] in self?.dismiss(spec.id) }
            w.onClick = { [weak self] in spec.onClick?(); self?.dismiss(spec.id, reason: .close) }
            w.setFrame(spec.placement?(screen, fit) ?? screen.frame, display: false)
            window = w
        }
        window.level = spec.effectiveLevel
        if spec.excludedFromCapture { window.sharingType = .none }
        window.contentView = host
        return window
    }

    private func observeFrame(of w: NSWindow, id: String) -> [NSObjectProtocol] {
        let save: (Notification) -> Void = { [weak self, weak w] _ in
            MainActor.assumeIsolated { if let self, let w { self.store.save(id, w.frame) } }
        }
        return [NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: w, queue: .main, using: save),
                NotificationCenter.default.addObserver(forName: NSWindow.didEndLiveResizeNotification, object: w, queue: .main, using: save)]
    }

    // MARK: 上屏与收起（只有 .live 才走）

    private var animates: Bool { !reduceMotion() }

    private func bringToFront(_ w: NSWindow, takesKey: Bool = true) {
        guard presenter == .live else { return }
        w.orderFrontRegardless()
        if takesKey { w.makeKey() }         // 不 NSApp.activate：源 App 保持前台，键盘仍然进得来
    }

    private func present(_ w: NSWindow, spec: OverlaySpec) {
        let fades = spec.fade > 0 && animates && spec.kind != .interactive
        if fades { w.alphaValue = 0 }
        w.orderFrontRegardless()
        if spec.kind != .passthrough, spec.takesKey { w.makeKey() }
        if fades { NSAnimationContext.runAnimationGroup { $0.duration = spec.fade; w.animator().alphaValue = 1 } }
    }

    /// Esc / 点外面 / 切 App 触发的收起：先收，再回调，并记遥测
    private func dismiss(_ id: String, reason: OverlayDismissReason = .esc) {
        guard let callback = entries[id].map({ $0.spec.onDismiss }) else { return }
        trackDismiss(reason)
        tearDown(id, animated: true)
        callback?()
    }

    private func tearDown(_ id: String, animated: Bool) {
        guard let entry = entries.removeValue(forKey: id) else { return }
        defer { updateDismissMonitors() }
        for t in entry.tokens { NotificationCenter.default.removeObserver(t) }
        let fades = animated && presenter == .live && entry.spec.fade > 0 && animates && entry.spec.kind != .interactive
        for w in entry.windows {
            if fades {
                NSAnimationContext.runAnimationGroup({ $0.duration = entry.spec.fade; w.animator().alphaValue = 0 }, completionHandler: { w.orderOut(nil); w.contentView = nil })
            } else {
                w.orderOut(nil)
                w.contentView = nil
            }
        }
    }
}
