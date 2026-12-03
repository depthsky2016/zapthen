import AppKit
import CoreAudio
import NextStepKit

// 0.35.0（卡 35）底座 B6：系统信号的唯一观察者。
// 以前 NSWorkspace / 分布式通知散在 AppDelegate（前台 App 切换、启动、退出）、ReminderController（睡眠、锁屏、屏保）、SelectionWatcher（前台 App 切换）三处各订各的。
// 现在全 App 只有这一个文件向系统订这些通知：
//   - 睡眠 / 唤醒 / 锁屏 / 解锁 / 屏保 → 写进 `SystemSignalBus.shared.state`（健康提醒与打扰策略读）；
//   - 前台 App 切换 / 启动 / 退出 → 其余地方 `onApp(…)` 订阅这里，不再自己订 NSWorkspace；
//   - 音频设备变化、深色模式变化 → 只发事件到总线（0.40 起有人用）。
// 只读「发生了什么」：不监听按键内容，不读任何窗口内容。`foundation_guard.sh` 守着：别处不许再订这些通知。

@MainActor
final class SystemSignalObserver {
    static let shared = SystemSignalObserver()

    enum AppEvent: Hashable { case activated, deactivated, launched, terminated }

    final class Subscription {
        fileprivate var cancelAction: (() -> Void)?
        func cancel() { cancelAction?(); cancelAction = nil }
        deinit { cancelAction?() }
    }

    private var started = false
    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
    private var handlers: [Int: (events: Set<AppEvent>, run: @MainActor (AppEvent, NSRunningApplication?) -> Void)] = [:]
    private var nextID = 0
    private let bus = SystemSignalBus.shared

    /// 订阅前台 App 的变化。返回的 Subscription 被释放或 cancel 就退订
    func onApp(_ events: Set<AppEvent>, _ run: @escaping @MainActor (AppEvent, NSRunningApplication?) -> Void) -> Subscription {
        nextID += 1
        let id = nextID
        handlers[id] = (events, run)
        let s = Subscription()
        s.cancelAction = { [weak self] in Task { @MainActor in self?.handlers[id] = nil } }
        return s
    }

    func start() {
        guard !started else { return }
        started = true
        let ws = NSWorkspace.shared.notificationCenter
        let dn = DistributedNotificationCenter.default()
        let state = bus.state

        func watch(_ c: NotificationCenter, _ name: Notification.Name, _ change: @escaping @MainActor (SystemStateSignal) -> Void) {
            tokens.append((c, c.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated { change(state) } }))
        }
        watch(ws, NSWorkspace.willSleepNotification) { $0.asleep = true; TickScheduler.shared.setSleeping(true) }       // 0.36.0：统一调度睡眠暂停
        watch(ws, NSWorkspace.didWakeNotification) { $0.asleep = false; TickScheduler.shared.setSleeping(false) }     // 唤醒后各订阅补一次
        watch(ws, NSWorkspace.screensDidSleepNotification) { $0.asleep = true }
        watch(ws, NSWorkspace.screensDidWakeNotification) { $0.asleep = false }
        watch(dn, Notification.Name("com.apple.screenIsLocked")) { $0.locked = true }
        watch(dn, Notification.Name("com.apple.screenIsUnlocked")) { $0.locked = false }
        watch(dn, Notification.Name("com.apple.screensaver.didstart")) { $0.screensaver = true }
        watch(dn, Notification.Name("com.apple.screensaver.didstop")) { $0.screensaver = false }

        let appEvents: [(Notification.Name, AppEvent)] = [
            (NSWorkspace.didActivateApplicationNotification, .activated), (NSWorkspace.didDeactivateApplicationNotification, .deactivated),
            (NSWorkspace.didLaunchApplicationNotification, .launched), (NSWorkspace.didTerminateApplicationNotification, .terminated)]
        for (name, event) in appEvents {
            tokens.append((ws, ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                Task { @MainActor in self?.dispatch(event, app) }
            }))
        }

        // 深色模式变化（只发事件）
        tokens.append((dn, dn.addObserver(forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.bus.post(.appearanceChanged) }
        }))
        // 音频设备增减 / 默认输入输出变化（只发事件）
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDefaultOutputDevice] {
            var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main) { [weak self] _, _ in
                Task { @MainActor in self?.bus.post(.audioDevicesChanged) }
            }
        }
        // 真读取器（麦克风、投屏、全屏、断言、前台 App、专注）
        bus.readers = SystemSignalReaders.make()
        bus.micGrace = 90          // 0.54.1：语音输入不算通话
    }

    private func dispatch(_ event: AppEvent, _ app: NSRunningApplication?) {
        for h in handlers.values where h.events.contains(event) { h.run(event, app) }
    }
}
