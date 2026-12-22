import AppKit
import NextStepKit

/// 选中小条的事件源：全局鼠标 / 滚轮 / 按键监听 → 状态机 → 读选区 → 弹小条。
/// 只读事件，不合成任何输入；小条窗口非激活，不抢前台。
@MainActor
final class SelectionWatcher {
    private var detector: SelectionDetector
    private let controller: AppController
    private let store: Store
    private var monitors: [Any] = []
    private var moveMonitor: Any?
    private var activationSubscription: SystemSignalObserver.Subscription?
    private var lastDown = CGPoint.zero
    private var upAt = Date()
    /// 「长按右键」的可拦截监听；开关关着时为 nil（进程里不存在任何可拦截监听）
    private var rightTap: RightPressTap?
    private var pendingURL: String?
    private var pendingEditable = false
    let settings: BarSettings

    init(controller: AppController, store: Store, settings: BarSettings = BarSettings()) {
        self.controller = controller
        self.store = store
        self.settings = settings
        detector = SelectionDetector(config: settings.detectorConfig())
        controller.onBarGone = { [weak self] in self?.barGone() }
        controller.onExternalBarShown = { [weak self] in
            guard let self else { return }
            self.detector.barShownExternally()
            self.installMoveMonitor()
        }
    }

    func start() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            // 全局监听只收到别的 App 的事件；Zapthen 自己的窗口（小条、面板）点击不会进来
            let snapshot = GestureEvent(event)       // 只读对应类型的属性，见 GestureEvent 注释
            Task { @MainActor in self?.handle(snapshot) }
        }) { monitors.append(m) }
        let c = detector.config
        Log.info("gesture", "监听装配 全局监听=\(monitors.isEmpty ? "失败" : "已装") 辅助功能=\(AXIsProcessTrusted() ? "已授权" : "未授权") 小条=\(c.enabled ? "开" : "关") 长按右键=\(settings.rightPressEnabled ? "开" : "关") 排除=\(c.excluded.count)个")
        // 0.35.0：前台 App 切换由 SystemSignalObserver 统一订阅系统，这里只订它
        SystemSignalObserver.shared.start()
        activationSubscription = SystemSignalObserver.shared.onApp([.activated]) { [weak self] _, app in
            let id = app?.bundleIdentifier
            self?.rightTap?.setFrontApp(id)
            self?.run(self?.detector.handle(.appActivated(bundleID: id), frontApp: id) ?? [])
        }
        applyRightPress()
    }

    func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        removeMoveMonitor()
        activationSubscription?.cancel(); activationSubscription = nil
        removeRightTap()
        controller.hideBar()
        detector.barDismissed()
    }

    /// 设置变了（开关、排除列表、暂停）：重读配置；关掉时立刻收起小条
    func reloadSettings() {
        let old = detector.config
        detector.config = settings.detectorConfig()
        if old.enabled != detector.config.enabled { Log.info("gesture", "设置变化 小条=\(detector.config.enabled ? "开" : "关")") }
        if !detector.config.enabled { controller.hideBar(); detector.barDismissed(); removeMoveMonitor() }
        if !monitors.isEmpty { applyRightPress() }
    }

    // MARK: 长按右键

    private var rightPressConfig: RightPressMachine.Config {
        RightPressMachine.Config(passThrough: settings.rightPressPassThrough, pausedUntil: settings.pausedUntil, holdDelay: settings.rightPressHold)
    }

    /// 开关开（且小条总开关开）→ 装监听；否则卸掉。开着时把最新的放行名单 / 暂停交给监听
    private func applyRightPress() {
        let want = settings.rightPressEnabled && settings.enabled
        if want, let tap = rightTap { tap.update(config: rightPressConfig); return }
        if !want { removeRightTap(); return }
        let tap = RightPressTap(config: rightPressConfig, frontApp: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        tap.onLongPress = { [weak self] point, app in self?.rightLongPress(at: point, app: app) }
        tap.onAutoDisable = { [weak self] in
            Log.info("gesture", "长按右键 已自动关闭（右键监听反复超时）")
            self?.settings.rightPressAutoPaused = true      // 菜单栏出一行「已暂停」
            Telemetry.shared.track(.rightPress(state: .autoDisabled, reason: .timeout))
            self?.settings.rightPressEnabled = false       // 设置变化通知 → reloadSettings → 卸掉监听
        }
        guard tap.start() else {
            Log.info("gesture", "右键监听装配 结果=失败（系统没给，辅助功能=\(AXIsProcessTrusted() ? "已授权" : "未授权")）")
            return
        }
        rightTap = tap
        Telemetry.shared.track(.rightPress(state: .enabled, holdMs: settings.rightPressHoldMs))
        Log.info("gesture", "右键监听装配 结果=已装 只订=右键按下/拖动/抬起 长按=\(settings.rightPressHoldMs)ms 拖动阈值=\(Int(RightPressMachine.dragThreshold))pt 放行名单=\(settings.rightPressPassThrough.count)个")
    }

    private func removeRightTap() {
        guard let tap = rightTap else { return }
        tap.stop()
        rightTap = nil
        Log.info("gesture", "右键监听卸载")
    }

    /// 长按满了：按下点从事件坐标（左上角原点）换成 Cocoa 坐标（左下角原点），再按鼠标下的元素分路
    private func rightLongPress(at point: CGPoint, app: String?) {
        let height = NSScreen.screens.first?.frame.height ?? 0
        resolvePress(at: CGPoint(x: point.x, y: height - point.y), app: app)
    }

    /// 快捷键被按下：最近 3 秒内有一次没弹出来的选择，记一条漏弹
    func hotkeyPressed() {
        guard let miss = detector.hotkeyPressed() else { return }
        try? store.logBar(event: "miss", app: miss.app, reason: miss.reason, latencyMs: miss.ageMs)
        Telemetry.shared.track(.barMiss(reason: miss.reason))
        Log.info("gesture", "漏弹 app=\(miss.app ?? "?") reason=\(miss.reason) age=\(miss.ageMs)ms")
    }

    // MARK: 事件

    private func handle(_ e: GestureEvent) {
        if e.isLeftMouseDown { lastDown = e.location }
        if e.isLeftMouseUp { upAt = Date() }
        guard let event = e.detectorEvent else { return }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let skipsBefore = detector.skipCount
        run(detector.handle(event, frontApp: front), at: e.location)
        if detector.skipCount != skipsBefore {           // 选了字但没去读：开关关着 / 暂停 / 排除名单
            logVerdict(SelectionVerdict(app: front, engine: BrowserSupport.engine(of: front), axOn: BrowserSupport.isAXOn(NSWorkspace.shared.frontmostApplication),
                                        outcome: .excluded, reason: detector.lastSkipReason ?? "other"))
        }
    }

    /// 每次选中 / 长按右键判定记一行（不含正文和网址，字段白名单见 `SelectionVerdict`）
    nonisolated private func logVerdict(_ v: SelectionVerdict) { Log.info("verdict", v.line) }

    // MARK: 长按右键的结果

    /// 读鼠标下的元素（后台线程，AX 可能慢），回主线程分路（判定顺序是 `PressRouter.route`，纯逻辑有单测）：
    /// 访达里选中的文件 → 入口面板的文件模式（访达把文件名当「选中文字」报出来，所以文件要先于文字判）；
    /// 输入框 → 粘贴列表；链接 → 复制标题和链接；有选中的文字 → 面板里的那一排动作；不可编辑但有字 → 「复制这段字」；没字 → 入口面板
    private func resolvePress(at point: CGPoint, app: String?) {
        DispatchQueue.global(qos: .userInitiated).async {
            let target = SelectionReader.targetAt(cocoaPoint: point)
            let kind = SelectionReader.kind(of: target)
            let frontApp = NSWorkspace.shared.frontmostApplication
            // 访达：先读选中的文件（不记文件名）。焦点在改名框 / 搜索框 / 路径栏里就不读，按文字处理
            var files: [String] = []
            var focusEditable = false
            if app == PressRouter.finderID, kind != .secure, kind != .ownWindow {
                focusEditable = SelectionReader.focusedIsEditableText(front: frontApp)
                if !focusEditable, kind != .editable {
                    let selection = SelectionReader.finderSelection(limit: FileOps.maxSelection).map(\.path)
                    let under = SelectionReader.finderFileUnder(cocoaPoint: point)?.path
                    files = FinderFilePick.resolve(selection: selection, underMouse: under)
                }
            }
            // 有选中的文字：只在鼠标下不是输入框 / 链接 / 密码框、也没有文件时看（只读 AX 的选区，不走「拷贝」兜底）
            var selected: SelectionReader.Result?
            if files.isEmpty, kind == .text || kind == .nothing {
                if case .success(let r) = SelectionReader.read(), r.text.count <= 20_000 { selected = r }
            }
            let route = PressRouter.route(PressContext(frontApp: app, target: kind, focusEditable: focusEditable, fileCount: files.count,
                                                       selectedTextCount: selected?.text.count ?? 0))
            let engine = BrowserSupport.engine(of: app), axOn = BrowserSupport.isAXOn(frontApp)
            Task { @MainActor [weak self] in
                guard let self else { return }
                func verdict(_ o: SelectionVerdict.Outcome, _ why: String) { self.logVerdict(SelectionVerdict(app: app, engine: engine, axOn: axOn, outcome: o, reason: why)) }
                switch route {
                case .files:
                    verdict(.shown, "finder-files")
                    Log.info("gesture", "长按结果 app=\(app ?? "?") 目标=文件(\(files.count)) 类型=\(FinderFileKind.of(files).rawValue) → 入口面板")
                    self.controller.showEntry(at: point, frontApp: app, finderFiles: files, route: route)
                case .selectionActions:
                    guard let selected else { return }
                    verdict(.shown, "selection")
                    Log.info("gesture", "长按结果 app=\(app ?? "?") 目标=选中的文字(\(selected.text.count)字) → 动作面板")
                    self.controller.handle(SelectRequest(text: selected.text, app: selected.app ?? app, url: selected.url, dry: false, source: "rightpress"), mouse: point)
                case .ignored:
                    verdict(.excluded, target == .secure ? "secure-field" : "own-window")
                    Log.info("gesture", "长按结果 app=\(app ?? "?") 目标=ignored（密码框 / 自家窗口）")
                case .editableList:
                    verdict(.shown, "editable-list")
                    Log.info("gesture", "长按结果 app=\(app ?? "?") 目标=输入框 → 剪贴板列表")
                    self.controller.showClipList(via: .longpress, near: point, targetApp: app)
                case .copyText:
                    guard case .text(let t) = target else { return }
                    verdict(.shown, "copy-text")
                    Log.info("gesture", "长按结果 app=\(app ?? "?") 目标=文字(\(t.count)字) → 复制这段字")
                    self.controller.showCopyTextBar(t, at: point)
                case .link:
                    guard case .link(let url, let title) = target else { return }
                    verdict(.shown, "link")
                    Log.info("gesture", "长按结果 app=\(app ?? "?") 目标=链接(标题\(title == nil ? "无" : "有")) → 复制标题和链接")
                    self.controller.showLinkBar(url: url, title: title, at: point)
                case .entryPanel:
                    // 没有字：先看鼠标下是不是一张图 / 一个气泡（名片、截图、聊天里的图），能识别出字就当选中的文字走动作面板
                    let cgPoint = CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.height ?? 0) - point.y)
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        // 上一次还没识别完：不再开第二个，只再提示一次
                        guard PressImageText.inFlight.withLock({ busy -> Bool in if busy { return false }; busy = true; return true }) else {
                            self.controller.showMessage(PressImageText.waitingHint, mouse: point, closeAfter: 60)
                            return
                        }
                        // 一般 0.2～0.3 秒。系统清掉了识别模型的编译缓存时要现编（11-20 实测约 17 秒，ANECompilerService），
                        // 超过 0.3 秒先出一句；超过 3 秒改成说清楚要等多久、好了会自己弹出。提示一直留到识别完（原来 4.5 秒就消失，像没反应）
                        var working = false
                        PressImageText.waitingHint = L("正在识别文字…")
                        let hint = Task { @MainActor in
                            try await Task.sleep(nanoseconds: 300_000_000)
                            working = true
                            self.controller.showMessage(PressImageText.waitingHint, mouse: point, closeAfter: 60)
                            try await Task.sleep(nanoseconds: 2_700_000_000)
                            PressImageText.waitingHint = L("这次识别要多等十几秒，好了会自动弹出…")
                            self.controller.showMessage(PressImageText.waitingHint, mouse: point, closeAfter: 60)
                        }
                        let result = await PressImageText.recognize(at: cgPoint)
                        PressImageText.inFlight.withLock { $0 = false }
                        hint.cancel()
                        if working, case .failure = result { self.controller.closePanel() }
                        switch result {
                        case .success(let hit):
                            verdict(.shown, "image-text")
                            Log.info("gesture", "长按结果 app=\(app ?? "?") 目标=图片(\(Int(hit.pixels.width))×\(Int(hit.pixels.height))px) 识别=\(hit.text.count)字 大字=\(hit.prominent.count)行 用时=\(hit.ms)ms（截屏 \(hit.captureMs)ms）→ 动作面板")
                            Telemetry.shared.track(.ocrRun(source: .press, result: .ok))
                            PressImageText.noteUsed()
                            var request = SelectRequest(text: hit.text, app: app, url: nil, dry: false, source: "rightpress-image")
                            request.prominent = hit.prominent
                            self.controller.handle(request, mouse: point)
                        case .failure(let miss):
                            verdict(.shown, "entry-panel")
                            Log.info("gesture", "长按结果 app=\(app ?? "?") 目标=没有字（图片：\(miss.reason.rawValue)）→ 入口面板")
                            self.controller.showEntry(at: point, frontApp: app, finderFiles: app == PressRouter.finderID ? [] : nil, route: route)
                        }
                    }
                }
            }
        }
    }

    private func run(_ commands: [SelectionDetector.Command], at up: CGPoint = NSEvent.mouseLocation) {
        for c in commands {
            switch c {
            case .read(let token, let after):
                Log.info("gesture", "选择手势 → \(Int(after * 1000))ms 后读选区")
                scheduleRead(token: token, after: after)
            case .show(let text, let down, let upPoint, let app): show(text: text, down: down, up: upPoint, app: app)
            case .hide:
                controller.hideBar()
                removeMoveMonitor()
            }
        }
    }

    private func scheduleRead(token: Int, after: TimeInterval) {
        let down = lastDown
        let fallback = Set(settings.copyFallbackApps)
        let isRetry = after >= SelectionDetector.retryDelay
        DispatchQueue.main.asyncAfter(deadline: .now() + after) { [weak self] in
            DispatchQueue.global(qos: .userInitiated).async {
                let read = SelectionReader.readForBar(downPoint: down, copyFallbackApps: fallback, allowCopyFallback: isRetry)
                Task { @MainActor in
                    guard let self else { return }
                    self.pendingURL = read.url
                    self.pendingEditable = read.editable
                    Log.info("gesture", "小条读选区 app=\(read.app ?? "?") 结果=\(Self.describe(read.result))")   // 不记选中的文字
                    let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
                    let commands = self.detector.readFinished(token: token, result: read.result, frontApp: read.app ?? front)
                    // 还要重试的那一次不算最终判定
                    let retrying = commands.contains { if case .read = $0 { return true } else { return false } }
                    if !retrying {
                        var v = SelectionVerdict.from(read: read.result, app: read.app ?? front, engine: read.engine, axOn: read.axOn, reopens: read.reopens, waitedMs: read.waitedMs)
                        if case .empty = read.result, let d = read.detail { v.reason = d }      // 比 no-selection 更细的原因
                        self.logVerdict(v)
                    }
                    self.run(commands)
                }
            }
        }
    }

    private static func describe(_ r: SelectionDetector.ReadResult) -> String {
        switch r {
        case .text(let t): "text(\(t.count) chars)"
        case .empty(let why): "empty(\(why))"
        case .ignored(let why): "ignored(\(why))"
        case .unavailable(let why): "unavailable(\(why))"
        }
    }

    private func show(text: String, down: CGPoint, up: CGPoint, app: String?) {
        let request = SelectRequest(text: text, app: app, url: pendingURL, dry: false, source: "bar", editable: pendingEditable)
        guard controller.showBar(request, down: down, up: up, since: upAt) else {
            detector.barDismissed()
            return
        }
        let latency = Int(Date().timeIntervalSince(upAt) * 1000)
        Log.info("gesture", "小条已弹出 app=\(app ?? "?") 延迟=\(latency)ms")
        try? store.logBar(event: "shown", app: app, latencyMs: latency)
        installMoveMonitor()
        // 微信文章页：提前让内嵌网页暴露地址，点「摘录」时就拿得到（AX 调用放后台，到点才重开）
        DispatchQueue.global(qos: .utility).async { SelectionReader.primeWebAccessibility(for: app, force: false) }
    }

    private func barGone() {
        detector.barDismissed()
        removeMoveMonitor()
    }

    // 鼠标移动监听只在小条可见时挂着，离得远了就收
    private func installMoveMonitor() {
        guard moveMonitor == nil else { return }
        moveMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            let p = NSEvent.mouseLocation
            Task { @MainActor in
                guard let self else { return }
                self.run(self.detector.handle(.mouseMoved(distanceFromBar: self.controller.barDistance(from: p)),
                                              frontApp: NSWorkspace.shared.frontmostApplication?.bundleIdentifier))
            }
        }
    }

    private func removeMoveMonitor() {
        if let m = moveMonitor { NSEvent.removeMonitor(m); moveMonitor = nil }
    }
}
