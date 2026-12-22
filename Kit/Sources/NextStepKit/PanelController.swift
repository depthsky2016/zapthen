import AppKit
import SwiftUI
import Combine

/// 管面板窗口：鼠标附近弹出、按键、点外面关闭。不激活 Zapthen。
@MainActor
public final class PanelController {
    private let panel = FloatingPanel()
    private var host: NSHostingView<PanelRootView>?
    public private(set) var model: PanelModel?
    private var outsideMonitor: OutsideClickMonitor?
    private var modeSub: AnyCancellable?
    private var aiSub: AnyCancellable?
    private var homeSub: AnyCancellable?
    private var toolSub: AnyCancellable?
    private var shelfSub: AnyCancellable?
    private var rowsSub: AnyCancellable?
    private var noticeToken = 0
    /// 最近一次关闭的原因（outside-click / esc / notice-timeout / replaced / api / model-close），排查「面板怎么没了」用
    public private(set) var lastCloseReason: String?
    /// 每次关闭都回调一次（App 层写进系统日志）
    public var onCloseLogged: ((String) -> Void)?

    /// 测试用：false 时不把面板夹回屏幕内，可以放到屏幕外量尺寸
    public var clampsToScreen = true
    public var frame: NSRect { panel.frame }
    public var isKeyWindow: Bool { panel.isKeyWindow }
    public var windowNumber: Int { panel.windowNumber }
    /// 自检用：当前第一响应者的类型名；输入法组字状态
    public var firstResponderName: String { panel.firstResponder.map { String(describing: type(of: $0)) } ?? "nil" }
    public var firstResponderIsEditing: Bool { (panel.firstResponder as? NSTextView)?.isFieldEditor ?? false }

    public init() {
        panel.keyHandler = { [weak self] event in self?.handleKey(event) ?? false }
    }

    public var isVisible: Bool { panel.isVisible }
    /// 这次上屏之后用户动过手没有（按键、点击、滚动）
    public var interactedSinceShow: Bool { panel.userEventCount != eventsAtShow }
    private var eventsAtShow = 0
    /// 当前显示的是随手面板（有输入框的那个）
    public var isHomeVisible: Bool {
        guard panel.isVisible, let model, case .home = model.mode else { return false }
        return true
    }

    /// 当前面板内容左上角对应的「鼠标点」：用它再 show 一次，新面板落在同一个位置
    public var anchorPoint: NSPoint {
        NSPoint(x: panel.frame.minX + PanelMetrics.shadowInset - 6, y: panel.frame.maxY - PanelMetrics.shadowInset + 6)
    }

    /// near：内容左上角贴着这个点（长按出面板）；topThirdOf：放在这个点所在屏幕的上方三分之一、水平居中（快捷键出面板，卡 13）
    public func show(model: PanelModel, near point: NSPoint, topThirdOf screenPoint: NSPoint? = nil) {
        var lap = BuildLap()
        close(reason: "replaced")
        OverlayHost.shared.dismissTransient(reason: .outside)          // 0.43.0：叫出随手面板 = 临时浮层收起
        lap.mark("收旧")
        attach(model)
        lap.mark("建界面")

        let size = fittingSize()
        lap.mark("量尺寸")
        panel.setContentSize(size)
        if let screenPoint {
            let screen = NSScreen.screens.first { NSMouseInRect(screenPoint, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
            panel.setFrameOrigin(PanelPlacement.topThirdOrigin(size: size, visibleFrame: screen.visibleFrame))
        } else {
            panel.setFrameOrigin(origin(for: size, near: point))
        }
        lap.mark("定位")
        eventsAtShow = panel.userEventCount
        panel.orderFrontRegardless()
        lap.mark("上屏幕")
        panel.makeKey()
        lap.mark("取键盘")
        TickScheduler.shared.setVisible(true, source: "panel")        // 0.36.0：面板开着 = 「可见」，周期性刷新走快节奏
        retryKeyIfHome(model)
        installOutsideMonitor()
        lap.mark("收尾")
        lastShowLaps = lap.marks.map { "\($0.name)=\(Int(($0.seconds * 1000).rounded()))" }.joined(separator: ",")
    }

    /// 2026-12-22：最近一次上屏各小段的毫秒（收旧 / 建界面 / 量尺寸 / 定位 / 上屏幕 / 取键盘 / 收尾），写进「随手面板已显示」那行日志
    public private(set) var lastShowLaps = ""

    /// 2026-12-22：同一次呼出里把内容换成另一份（读前台 App 超过预算时面板先上屏，读完再补上选中的文字、当前页）。
    /// 窗口不关、不重新定位，左上角不动，只按新内容重新量高度。面板没开着就什么都不做，返回 false。
    @discardableResult
    public func replace(model: PanelModel) -> Bool {
        guard panel.isVisible else { return false }
        attach(model)
        resize()
        if !panel.isKeyWindow { panel.makeKey() }
        retryKeyIfHome(model)
        return true
    }

    /// 随手面板有输入框：没成 key 的话键盘会落进下面的 App，下一拍再试一次（App 层会把结果写进日志）
    private func retryKeyIfHome(_ model: PanelModel) {
        guard case .home = model.mode else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel.isVisible, !self.panel.isKeyWindow else { return }
            self.panel.makeKey()
        }
    }

    /// 把模型接到窗口上：新建界面树、订阅会改变高度的那些变化
    private func attach(_ model: PanelModel) {
        self.model = model
        model.onClose = { [weak self] in self?.close(reason: "model-close") }
        let host = NSHostingView(rootView: PanelRootView(model: model))
        self.host = host
        panel.contentView = host
        modeSub = model.$mode.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.resize() }
        // AI 结果在同一个模式里换状态（生成中 → 已复制 → 展开），高度会变，也要重新量
        aiSub = model.aiResult?.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.scheduleResize(settle: 0.05)
        }

        // 随手面板：输入、结果变了，高度跟着变（左上角不动）
        homeSub = model.home?.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.scheduleResize(settle: 0.03)
        }

        toolSub = model.toolResult?.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.scheduleResize(settle: 0.02, now: false)
        }

        // 0.33.0：文件架里放进 / 拿走文件、展开行内菜单，高度跟着变
        shelfSub = model.shelf?.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.scheduleResize(settle: 0.02, now: false)
        }

        rowsSub = model.$rows.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.scheduleResize(settle: 0.02, now: false)
        }
    }

    // MARK: 预演（2026-12-22 卡顿第二轮）

    /// 预演用的窗口：全透明、放在所有屏幕之外、不收鼠标、不拿键盘。没有人看得见它，只用来让界面照真实的上屏路径走一遍
    private lazy var rehearsalPanel: FloatingPanel = {
        let p = FloatingPanel()      // foundation-guard-ok: 预演用的窗口全透明且在屏幕之外，不是给人看的浮层，不进 OverlayHost
        p.alphaValue = 0
        p.ignoresMouseEvents = true
        return p
    }()
    /// 所有屏幕之外的一个点（多块屏幕拼起来也到不了这里）
    private static let offscreen = NSPoint(x: -30000, y: -30000)

    /// 把这份面板照真实路径完整走一遍再丢掉：新建界面 → 量尺寸 → 在屏幕之外上一下屏（全透明）→ 收起。不抢键盘、不动当前面板、没有人看得见。
    ///
    /// 为什么要做：菜单栏 App 闲着的时候，内存紧的系统会把它的代码页和数据页收走。12-22 本机实测，放 45 秒再开面板要从磁盘读回近 300 页，
    /// 同一段路从 23ms 变成 64ms；装了一天的真实进程 95MB 里 85MB 已换出，呼出要 440～950ms。隔一阵把这条路走一遍，页面就留得住，
    /// 真正呼出时不用再等磁盘。必须走真的上屏路径：只把界面画进位图的做法实测保不住（放 45 秒后仍要读回 97 页）。
    /// 用面板自己的窗口走：实测放 40 秒后真实开面板 18～22ms，另开一个窗口来走是 27～39ms（`sameWindow: false` 只留给自检做这组对照）。
    /// 返回（建界面与量尺寸的秒数，上屏的秒数）；面板正开着时不做，返回 nil。
    @discardableResult
    public func rehearse(model: PanelModel, sameWindow: Bool = true) -> (layout: TimeInterval, draw: TimeInterval)? {
        guard !panel.isVisible else { return nil }
        // sameWindow：直接用面板自己那个窗口来走（全透明、屏幕之外、不收鼠标、不拿键盘，走完恢复原样）；false = 用另一个专门的窗口
        let w: FloatingPanel = sameWindow ? panel : rehearsalPanel
        let t0 = CFAbsoluteTimeGetCurrent()
        let host = NSHostingView(rootView: PanelRootView(model: model))
        let alpha = w.alphaValue, ignores = w.ignoresMouseEvents
        w.alphaValue = 0
        w.ignoresMouseEvents = true
        w.contentView = host
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        w.setContentSize(size)
        w.setFrameOrigin(Self.offscreen)
        let t1 = CFAbsoluteTimeGetCurrent()
        if size.width > 0, size.height > 0 {
            w.orderFrontRegardless()      // 不 makeKey：键盘焦点留在用户正在用的 App 里
            w.displayIfNeeded()
            CATransaction.flush()
            w.orderOut(nil)
        }
        let t2 = CFAbsoluteTimeGetCurrent()
        w.contentView = nil
        w.alphaValue = alpha
        w.ignoresMouseEvents = ignores
        return (t1 - t0, t2 - t1)
    }

    public func close(reason: String = "api") {
        if panel.isVisible { lastCloseReason = reason; onCloseLogged?(reason) }
        noticeToken += 1
        model?.ask?.cancel()
        model?.aiResult?.cancel()
        model?.itemWindow?.commit()          // 卡 14：笔记小窗关闭前把没存的改动存下
        panel.orderOut(nil)
        TickScheduler.shared.setVisible(false, source: "panel")
        modeSub = nil
        aiSub = nil
        homeSub = nil
        toolSub = nil
        shelfSub = nil
        rowsSub = nil
        outsideMonitor?.stop(); outsideMonitor = nil
        host = nil
        model = nil
    }

    /// 在面板里显示一句提示，片刻后自动关闭
    public func notice(_ text: String, closeAfter seconds: Double = 1.4) {
        guard let model else { return }
        model.mode = .notice(text)
        noticeToken += 1
        let token = noticeToken
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.noticeToken == token else { return }
            self.close(reason: "notice-timeout")
        }
    }

    /// 不换模式，只安排 / 取消自动关闭（AI 结果面板：已复制后留一会儿，展开全文后不再自动关）
    public func scheduleClose(after seconds: Double?) {
        noticeToken += 1
        guard let seconds else { return }
        let token = noticeToken
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.noticeToken == token else { return }
            self.close(reason: "notice-timeout")
        }
    }

    // MARK: 内部

    private func fittingSize() -> NSSize {
        guard let host else { return .zero }
        host.layoutSubtreeIfNeeded()
        return host.fittingSize
    }

    /// 2026-11-18：合并重新量尺寸。原来每次 objectWillChange 都量两遍（马上一次、过一会儿再一次），打一个字会改好几个
    /// @Published，屏幕外探针实测一个字量 18 遍，结果条数变的那一下要 28～66ms。现在同一拍里只量一次（排到这一拍末尾，
    /// 那时 SwiftUI 已经拿到新值），再在 settle 秒后补量一次；同一时间最多各排一个。尺寸没变就不碰窗口。
    private var resizeQueued = false
    private var settleQueued = false
    private func scheduleResize(settle: TimeInterval, now: Bool = true) {
        if now, !resizeQueued {
            resizeQueued = true
            DispatchQueue.main.async { [weak self] in self?.resizeQueued = false; self?.resize() }
        }
        if !settleQueued {
            settleQueued = true
            DispatchQueue.main.asyncAfter(deadline: .now() + settle) { [weak self] in self?.settleQueued = false; self?.resize() }
        }
    }

    /// 性能探针用：重新量尺寸的次数与累计耗时（`--perf-selftest` 读它，日常不打印）
    public private(set) var resizeCount = 0
    public private(set) var resizeSeconds: TimeInterval = 0
    public func resetResizeStats() { resizeCount = 0; resizeSeconds = 0 }

    /// 模式切换后重新量尺寸，保持左上角不动
    private func resize() {
        guard panel.isVisible else { return }
        let t0 = CFAbsoluteTimeGetCurrent()
        defer { resizeCount += 1; resizeSeconds += CFAbsoluteTimeGetCurrent() - t0 }
        let size = fittingSize()
        let current = panel.frame.size
        if abs(current.width - size.width) < 0.5, abs(current.height - size.height) < 0.5 { return }
        let top = panel.frame.maxY
        let x = panel.frame.minX
        panel.setFrame(NSRect(x: x, y: top - size.height, width: size.width, height: size.height), display: true)
        clampToScreen()
    }

    private func origin(for size: NSSize, near mouse: NSPoint) -> NSPoint {
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        return PanelPlacement.origin(size: size, mouse: mouse, visibleFrame: screen.visibleFrame, clamp: clampsToScreen)
    }

    private func clampToScreen() {
        guard clampsToScreen else { return }
        guard let screen = panel.screen ?? NSScreen.main else { return }
        let v = screen.visibleFrame
        let inset = PanelMetrics.shadowInset
        var f = panel.frame
        f.origin.x = min(max(f.origin.x, v.minX - inset + 4), v.maxX - f.width + inset - 4)
        f.origin.y = min(max(f.origin.y, v.minY - inset + 4), v.maxY - f.height + inset - 4)
        panel.setFrameOrigin(f.origin)
    }

    /// 0.43.0：点外面关面板改成和浮层底座共用的判定（松手时、拖动不算、组字不算、菜单栏图标算外面），两个例外照旧
    private func installOutsideMonitor() {
        outsideMonitor?.stop()
        let monitor = OutsideClickMonitor(composing: { [weak self] in
            guard let self else { return false }
            return OutsideClick.isComposing(self.panel.firstResponder)
        }, onClick: { [weak self] sample in
            guard let self, let model = self.model else { return }
            let generating = model.aiResult?.isGenerating == true || model.aiResult?.refining == true
            guard OutsideClick.panelClosesOnOutside(mode: model.mode, aiGenerating: generating, askStaysOpen: model.ask?.staysOpen == true) else { return }
            if OutsideClick.shouldDismiss(sample, protected: [self.panel.frame]) { self.close(reason: "outside-click") }
        })
        monitor.start()
        outsideMonitor = monitor
    }

    /// 返回 true 表示按键已处理
    private func handleKey(_ event: NSEvent) -> Bool {
        // 随手面板：Esc 先清空输入、再按一次才关；输入法组字中的按键全部交给输入法
        if let model, case .home = model.mode, let home = model.home {
            home.onClose = { [weak self] in self?.close(reason: "esc") }
            let mods = event.modifierFlags
            let composing = (panel.firstResponder as? NSTextView)?.hasMarkedText() ?? false
            return home.handle(HomeKey(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers,
                                       command: mods.contains(.command), option: mods.contains(.option), control: mods.contains(.control),
                                       shift: mods.contains(.shift), composing: composing))
        }
        // 0.32.0：粘贴列表的按键整个交给列表模型（多选、行内展开发送…）；Esc 它不处理（没有多选、没有展开）才关窗
        if let model, case .clips = model.mode, let clips = model.clips {
            let m = event.modifierFlags
            let handled = clips.handle(HomeKey(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers, command: m.contains(.command),
                                               option: m.contains(.option), control: m.contains(.control), shift: m.contains(.shift)))
            if handled { return true }
            if event.keyCode == 53 { close(reason: "esc"); return true }
            return false
        }
        // 0.33.0：带「撤销」的提示条：⌘Z = 撤销
        if let model, case .notice = model.mode, let a = model.noticeAction, a.undoKey, event.keyCode == 6,
           event.modifierFlags.intersection([.command, .option, .control, .shift]) == [.command] {
            a.run()
            return true
        }
        // 0.33.0：文件架视图的按键整个交给它的模型（多选、行内菜单、改名）；Esc 它不处理（没有改名、菜单、多选）才关窗
        if let model, case .shelf = model.mode, let shelf = model.shelf {
            let m = event.modifierFlags
            let composing = (panel.firstResponder as? NSTextView)?.hasMarkedText() ?? false
            if shelf.handle(HomeKey(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers, command: m.contains(.command),
                                    option: m.contains(.option), control: m.contains(.control), shift: m.contains(.shift), composing: composing)) { return true }
            if event.keyCode == 53 { close(reason: "esc"); return true }
            return false
        }
        if event.keyCode == 53 { close(reason: "esc"); return true }             // Esc
        guard let model else { return false }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if case .entry = model.mode, let entry = model.entry {
            guard mods.isEmpty else { return false }
            switch event.keyCode {
            case 126: entry.moveHighlight(-1); return true
            case 125: entry.moveHighlight(1); return true
            case 36, 76: entry.chooseHighlighted(); return true
            default:
                if let ch = event.charactersIgnoringModifiers, ch.count == 1, let n = Int(ch), (1...9).contains(n) { entry.chooseDigit(n); return true }
                return false
            }
        }
        // 卡 14：笔记小窗里的编辑命令。Zapthen 没有菜单栏，⌘C / ⌘V / ⌘X / ⌘A / ⌘Z 没人认，这里直接交给输入焦点
        var editing = false
        if case .item = model.mode { editing = true }
        if editing {
            guard mods == [.command] || mods == [.command, .shift] else { return false }
            let action: Selector?
            switch (event.charactersIgnoringModifiers ?? "").lowercased() {
            case "c": action = #selector(NSText.copy(_:))
            case "v": action = #selector(NSText.paste(_:))
            case "x": action = #selector(NSText.cut(_:))
            case "a": action = #selector(NSText.selectAll(_:))
            case "z": action = mods.contains(.shift) ? Selector(("redo:")) : Selector(("undo:"))
            default: action = nil
            }
            guard let action, let responder = panel.firstResponder else { return false }
            return responder.tryToPerform(action, with: nil)
        }
        guard case .list = model.mode else { return false }
        guard mods.isEmpty else { return false }
        switch event.keyCode {
        case 126: model.moveHighlight(-1); return true              // ↑
        case 125: model.moveHighlight(1); return true               // ↓
        case 36, 76: model.chooseHighlighted(); return true         // 回车
        default:
            if let ch = event.charactersIgnoringModifiers, ch.count == 1, let n = Int(ch), (1...9).contains(n) {
                model.choose(index: n - 1)
                return true
            }
            return false
        }
    }
}

/// 面板放哪：内容左上角贴着鼠标右下，再夹回屏幕可见区域内。纯函数，方便单测。
public enum PanelPlacement {
    public static func origin(size: NSSize, mouse: NSPoint, visibleFrame v: NSRect, clamp: Bool = true) -> NSPoint {
        let inset = PanelMetrics.shadowInset
        var x = mouse.x + 6 - inset
        var y = mouse.y - 6 + inset - size.height
        if clamp {
            x = min(max(x, v.minX - inset + 4), v.maxX - size.width + inset - 4)
            y = min(max(y, v.minY - inset + 4), v.maxY - size.height + inset - 4)
        }
        return NSPoint(x: x, y: y)
    }

    /// 快捷键出面板：内容顶边在屏幕可见区域自上往下三分之一处，水平居中（和 Spotlight / uTools 一样）。纯函数，方便单测。
    /// 之后输入、结果变化时 `PanelController.resize` 保持顶边和左边不动，面板向下长。
    public static func topThirdOrigin(size: NSSize, visibleFrame v: NSRect) -> NSPoint {
        let inset = PanelMetrics.shadowInset
        let contentTop = v.maxY - v.height / 3
        let x = v.midX - size.width / 2
        var y = contentTop + inset - size.height
        y = max(y, v.minY - inset + 4)
        return NSPoint(x: x, y: y)
    }
}
