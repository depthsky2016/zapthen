import AppKit
import NextStepKit

// 0.23.0 计时器：菜单栏常驻读数 + 到点无声通知。状态与时间计算都在 Kit 的 TimerSession（纯逻辑，有单测）；
// 这里只管菜单栏图标、每秒刷新、发通知。一次只跑一个，开始新的会替换旧的；没加载「计时器」小工具时菜单栏上什么都没有。

@MainActor
final class TimerController: NSObject {
    private var item: NSStatusItem?
    private let store: TimerStore
    private(set) var session: TimerSession?
    private var finishedBanner: Date?
    private var askedPermission = false

    init(store: TimerStore = TimerStore()) {
        self.store = store
        super.init()
    }

    var current: TimerSession? { session }

    // MARK: 开始 / 暂停 / 停止

    func start(_ spec: TimerSpec, now: Date = Date()) {
        let s = TimerSession(spec: spec, now: now)
        adopt(s)
        Telemetry.shared.track(.timerStarted(kind: spec.kind))
        requestPermissionIfNeeded()
        Log.info("timer", "开始计时 类型=\(spec.kind.rawValue)")
    }

    func perform(_ action: TimerAction, now: Date = Date()) {
        guard var s = session else { return }
        switch action {
        case .pause: s.pause(at: now); adopt(s)
        case .resume: s.resume(at: now); adopt(s)
        case .stop: stop()
        }
    }

    func stop() {
        session = nil
        finishedBanner = nil
        store.save(nil)
        removeItem()
        TickScheduler.shared.poke()
        if merged { SystemModule.shared.refreshBar() }
    }

    /// 启动时：把上次没跑完的接着跑（只有「计时器」已加载才恢复）
    func restore(now: Date = Date()) {
        guard ToolPluginStore().isEnabled(.timer), var s = store.load() else { store.save(nil); return }
        var guardCount = 0
        // 退出期间已经到点：补一条通知；番茄钟顺着时间一直推进到现在这一段
        while s.isDone(at: now), guardCount < 60 {
            guardCount += 1
            if s.kind == .pomodoro, let n = s.nextPhase() { s = n; continue }
            break
        }
        if s.isDone(at: now) { notifyFinish(s); store.save(nil); return }
        adopt(s)
    }

    private func adopt(_ s: TimerSession) {
        session = s
        finishedBanner = nil
        store.save(s)
        ensureItem()
        refresh(now: Date())
        TickScheduler.shared.poke()          // 每秒刷新由统一调度（timer.tick，common 模式，菜单展开时也继续走）管
    }

    // MARK: 每秒

    /// 统一调度每秒调一次（订阅 timer.tick，有计时在跑才有活）
    func tick(now: Date = Date()) {
        guard var s = session else { return }
        if let until = finishedBanner {
            if now >= until { stop() } else { refresh(now: now) }
            return
        }
        if s.isDone(at: now) {
            notifyFinish(s)
            if s.kind == .pomodoro, let n = s.nextPhase() {
                s = n
                session = s; store.save(s)
            } else {
                // 倒计时到点：读数停在「时间到」一分钟，再从菜单栏消失
                finishedBanner = now.addingTimeInterval(60)
                store.save(nil)
            }
        }
        refresh(now: now)
    }

    // MARK: 菜单栏

    /// 0.40.0：「菜单栏读数」打开时，计时器的读数合进那一个项，这里不再单独出现图标
    private var merged: Bool { SystemModule.shared.barIsMerging }

    /// 合并读数里的计时器那一段（没在跑 = nil）
    func readoutText(now: Date = Date()) -> String? {
        guard let s = session else { return nil }
        return ReadoutProviders.timer(s, now: now, finished: finishedBanner != nil).barText
    }

    /// 菜单栏读数打开 / 关闭后：该合并的去掉自己的图标，不合并的补回来
    func syncItem() {
        guard session != nil else { return }
        if merged { removeItem() } else { ensureItem(); refresh(now: Date()) }
    }

    private func removeItem() {
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
    }

    private func ensureItem() {
        guard item == nil, !merged else { return }
        let it = ZapthenStatusItem.make(MenuBarTidy.timerName)
        it.button?.image = NSImage(systemSymbolName: "timer", accessibilityDescription: L("计时器"))
        it.button?.imagePosition = .imageLeading
        it.button?.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        item = it
    }

    private func refresh(now: Date) {
        if merged { SystemModule.shared.refreshBar(); return }
        guard let it = item, let s = session else { return }
        // 0.34.0：菜单栏旁的读数由读数提供者给（原先在这里拼字符串）
        it.button?.title = " " + ReadoutProviders.timer(s, now: now, finished: finishedBanner != nil).barText
        it.menu = buildMenu(s, now: now)
    }

    /// 合并进菜单栏读数时，计时器的控制项（暂停 / 重新开始 / 停止）放进那一个项的菜单
    func currentMenu(now: Date = Date()) -> NSMenu? { session.map { buildMenu($0, now: now) } }

    private func buildMenu(_ s: TimerSession, now: Date) -> NSMenu {
        let m = NSMenu()
        let head: String
        switch s.kind {
        case .stopwatch: head = L("秒表")
        case .countdown: head = L("倒计时 %@", TimerFormat.spoken(s.duration))
        case .pomodoro: head = L("番茄钟") + " · " + s.phaseTitle
        }
        let title = NSMenuItem(title: head, action: nil, keyEquivalent: "")
        title.isEnabled = false
        m.addItem(title)
        m.addItem(.separator())
        if finishedBanner == nil {
            let pause = NSMenuItem(title: s.isPaused ? L("继续") : L("暂停"), action: #selector(togglePause), keyEquivalent: "")
            pause.target = self
            m.addItem(pause)
            let restart = NSMenuItem(title: L("重新开始"), action: #selector(restart), keyEquivalent: "")
            restart.target = self
            m.addItem(restart)
            if s.kind == .pomodoro {
                let skip = NSMenuItem(title: L("跳到下一段"), action: #selector(skipPhase), keyEquivalent: "")
                skip.target = self
                m.addItem(skip)
            }
        }
        let stop = NSMenuItem(title: finishedBanner == nil ? L("停止") : L("好的"), action: #selector(stopFromMenu), keyEquivalent: "")
        stop.target = self
        m.addItem(stop)
        return m
    }

    @objc private func togglePause() { if let s = session { perform(s.isPaused ? .resume : .pause) } }
    @objc private func stopFromMenu() { stop() }
    @objc private func restart() {
        guard let s = session else { return }
        var n = s
        n.startedAt = Date(); n.pausedAt = nil; n.notified = false
        if s.kind == .pomodoro { n.phase = .focus; n.round = 1; n.duration = s.focus }
        adopt(n)
    }
    @objc private func skipPhase() {
        guard var s = session, let n = s.nextPhase() else { return }
        s = n; s.startedAt = Date()
        adopt(s)
    }

    // MARK: 通知（无声）

    /// 通知授权走统一的可选授权组件（和健康提醒是同一个入口，只在第一次用到时请求一次）
    private func requestPermissionIfNeeded() {
        guard !askedPermission else { return }
        askedPermission = true
        OptionalPermissions.shared.use(.notifications)
    }

    /// 计时器到点属于「用户刚动手的」：过打扰策略时照旧出，一律不出声
    private func notifyFinish(_ s: TimerSession) {
        let text = s.finishText()
        NotificationGate.shared.send(OutgoingNotification(id: "zapthen.timer.\(Int(Date().timeIntervalSince1970))", title: text.title, body: text.body, sound: false, disturb: .userAction))
    }
}
