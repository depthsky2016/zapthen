import AppKit
import os
import NextStepKit

/// 「长按右键」的可拦截事件监听——Zapthen 唯一的例外（STATUS「合规约束」，2026-10-28 作者 拍板）：
/// 只订右键按下 / 拖动 / 抬起，不碰键盘、左键、⌘C；唯一发出的事件是短按 / 拖动时补发那一次被吞掉的右键按下（带自有标记）。
/// 开关关着时这个对象根本不创建，进程里没有任何事件监听。
///
/// 监听跑在自己的线程和 run loop 上：主线程忙（读辅助功能、画面板）也不会拖慢右键、不会让系统判超时。
/// 回调里只做状态机判定和放行 / 吞掉，结果异步交给主线程。
final class RightPressTap {
    private struct Shared { var frontApp: String?; var config: RightPressMachine.Config }
    private let shared: OSAllocatedUnfairLock<Shared>

    // 以下只在监听线程上读写
    private var machine = RightPressMachine()
    private var port: CFMachPort?
    private var savedDown: CGEvent?
    private var timer: CFRunLoopTimer?
    private var timeoutCount = 0

    // 只在主线程上读写
    private var runLoop: CFRunLoop?

    /// 长按满了：按下点（事件坐标，左上角原点）、当时的前台 App。主线程调用
    var onLongPress: ((CGPoint, String?) -> Void)?
    /// 10 分钟内第 3 次被系统判超时：应关掉开关。主线程调用
    var onAutoDisable: (() -> Void)?

    init(config: RightPressMachine.Config, frontApp: String?) {
        shared = OSAllocatedUnfairLock(initialState: Shared(frontApp: frontApp, config: config))
    }

    func update(config: RightPressMachine.Config) { shared.withLock { $0.config = config } }
    func setFrontApp(_ id: String?) { shared.withLock { $0.frontApp = id } }

    /// 起监听线程并装上监听。返回 false = 系统没给（多半是辅助功能未授权）
    func start() -> Bool {
        let ready = DispatchSemaphore(value: 0)
        let result = OSAllocatedUnfairLock<CFRunLoop?>(initialState: nil)
        let thread = Thread { [self] in
            let mask = (1 << CGEventType.rightMouseDown.rawValue) | (1 << CGEventType.rightMouseDragged.rawValue)
                | (1 << CGEventType.rightMouseUp.rawValue)
            guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                               eventsOfInterest: CGEventMask(mask), callback: rightPressCallback,
                                               userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
                ready.signal()
                return
            }
            self.port = port
            let rl = CFRunLoopGetCurrent()!
            CFRunLoopAddSource(rl, CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            result.withLock { $0 = rl }
            ready.signal()
            CFRunLoopRun()          // stop() 让它返回；线程随之结束，同时放掉对 self 的引用
        }
        thread.name = "dev.local.zapthen.rightpress"
        thread.qualityOfService = .userInteractive
        thread.start()
        _ = ready.wait(timeout: .now() + 2)
        runLoop = result.withLock { $0 }
        return runLoop != nil
    }

    /// 卸掉监听、结束线程。正吞着的按下直接作废（极少见：恰好在按着右键时关开关）
    func stop() {
        guard let rl = runLoop else { return }
        runLoop = nil
        CFRunLoopPerformBlock(rl, CFRunLoopMode.commonModes.rawValue) { [self] in
            if let port { CGEvent.tapEnable(tap: port, enable: false); CFMachPortInvalidate(port) }
            cancelTimer()
            port = nil
            savedDown = nil
            CFRunLoopStop(CFRunLoopGetCurrent())
        }
        CFRunLoopWakeUp(rl)
    }

    // MARK: 监听线程

    fileprivate func handle(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout:
            cancelTimer()
            savedDown = nil
            timeoutCount += 1
            if machine.tapTimedOut(at: Date()) {
                Log.info("gesture", "右键监听 超时禁用（10 分钟内第 \(RightPressMachine.timeoutLimit) 次）→ 自动关闭「长按右键」")
                DispatchQueue.main.async { [weak self] in self?.onAutoDisable?() }
            } else {
                if let port { CGEvent.tapEnable(tap: port, enable: true) }
                Log.info("gesture", "右键监听 超时禁用 → 已重新打开（累计 \(timeoutCount) 次）")
            }
            return Unmanaged.passUnretained(event)
        case .tapDisabledByUserInput:
            cancelTimer()
            savedDown = nil
            machine.reset()
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            Log.info("gesture", "右键监听 被用户输入停用 → 已重新打开")
            return Unmanaged.passUnretained(event)
        case .rightMouseDown, .rightMouseDragged, .rightMouseUp:
            break
        default:
            return Unmanaged.passUnretained(event)
        }

        let own = event.getIntegerValueField(.eventSourceUserData) == RightPressMachine.ownMarker
        let kind: RightPressMachine.Kind = type == .rightMouseDown ? .down : type == .rightMouseDragged ? .dragged : .up
        let snapshot = shared.withLock { $0 }
        if kind == .down { machine.config = snapshot.config }
        let out = machine.handle(kind, point: event.location, frontApp: snapshot.frontApp, own: own,
                                 now: ProcessInfo.processInfo.systemUptime)

        if kind == .down, !out.pass {
            // 吞掉的按下留一份副本（位置、修饰键、点击次数原样），打上自有标记，短按 / 拖动时补发
            savedDown = event.copy()
            savedDown?.setIntegerValueField(.eventSourceUserData, value: RightPressMachine.ownMarker)
        }
        if out.repostDown {
            cancelTimer()
            savedDown?.tapPostEvent(proxy)      // 从监听所在位置往下游发，先于当前事件到达
            savedDown = nil
        }
        if let arm = out.arm { schedule(token: arm.token, after: arm.after) }
        if let outcome = out.outcome { log(outcome, out, app: snapshot.frontApp) }
        return out.pass ? Unmanaged.passUnretained(event) : nil
    }

    private func schedule(token: Int, after: TimeInterval) {
        cancelTimer()
        let t = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + after, 0, 0, 0) { [weak self] _ in
            self?.holdElapsed(token: token)
        }
        timer = t
        CFRunLoopAddTimer(CFRunLoopGetCurrent(), t, .commonModes)
    }

    private func cancelTimer() {
        if let timer { CFRunLoopTimerInvalidate(timer) }
        timer = nil
    }

    private func holdElapsed(token: Int) {
        timer = nil
        guard let out = machine.holdElapsed(token: token, now: ProcessInfo.processInfo.systemUptime), let at = out.fire else { return }
        savedDown = nil              // 长按：这次按下不再交给系统，随后的抬起也吞掉，系统右键菜单不出
        let app = shared.withLock { $0.frontApp }
        if let outcome = out.outcome { log(outcome, out, app: app) }
        DispatchQueue.main.async { [weak self] in self?.onLongPress?(at, app) }
    }

    /// 不记坐标、不记文字
    private func log(_ outcome: RightPressMachine.Outcome, _ out: RightPressMachine.Output, app: String?) {
        var line = "右键按下 结局=\(outcome.rawValue)"
        if let ms = out.heldMs { line += " 时长=\(ms)ms" }
        if let d = out.driftPt { line += " 漂移=\(d)pt" }
        Log.info("gesture", line + " app=\(app ?? "?")")
    }
}

private func rightPressCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    return Unmanaged<RightPressTap>.fromOpaque(refcon).takeUnretainedValue().handle(proxy: proxy, type: type, event: event)
}
