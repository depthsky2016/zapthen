import Foundation

// 0.36.0（卡 36）：现有周期性工作迁到统一调度上的那四个订阅。
// 以前是四个独立的 `Timer`：计时器 1 秒、防休眠 1 秒、提醒 15 秒，汇率 / 节假日只在出面板、开窗口、插件开关变化时顺带检查。
// 迁移后行为不变：
//   - `timer.tick`：有计时在跑才有活，每秒一次（可见不可见都一样），common 模式，菜单展开时也继续走；
//   - `keepawake.tick`：防休眠开着才有活，每秒一次；
//   - `reminder.tick`：健康或计时器加载了、或还有没响的稍后提醒才有活，每 15 秒一次；
//   - `data.daily`：汇率 / 节假日对应的小工具加载了才有活，每小时看一眼「是不是该拉了」——真正拉取仍是距上次成功 20 小时以上才发请求，所以一天最多一次；
//     出面板、开窗口、插件刚加载时照旧「马上看一眼」（`runNow`）。
// 睡眠时都暂停，唤醒后各补一次（和原来 Timer 睡醒后立刻补发一次一样）。

public enum StandardTicks {
    public static let timerID = "timer.tick"
    public static let keepAwakeID = "keepawake.tick"
    public static let reminderID = "reminder.tick"
    public static let dataID = "data.daily"
    /// 汇率与节假日的小工具：任何一个加载了，数据订阅才有活
    public static let dataPlugins: Set<ToolPlugin> = [.fx, .holiday, .date, .quotes]

    /// 各订阅要跑的事由 App 层给（控制器在 App 里）
    public struct Hooks {
        public var timerActive: @MainActor () -> Bool
        public var timerTick: @MainActor () -> Void
        public var keepAwakeActive: @MainActor () -> Bool
        public var keepAwakeTick: @MainActor () -> Void
        public var reminderTick: @MainActor () -> Void
        public var refreshData: @MainActor () -> Void
        public init(timerActive: @escaping @MainActor () -> Bool, timerTick: @escaping @MainActor () -> Void,
                    keepAwakeActive: @escaping @MainActor () -> Bool, keepAwakeTick: @escaping @MainActor () -> Void,
                    reminderTick: @escaping @MainActor () -> Void, refreshData: @escaping @MainActor () -> Void) {
            self.timerActive = timerActive; self.timerTick = timerTick; self.keepAwakeActive = keepAwakeActive; self.keepAwakeTick = keepAwakeTick
            self.reminderTick = reminderTick; self.refreshData = refreshData
        }
    }

    @MainActor
    public static func install(on scheduler: TickScheduler, reminders: ReminderCenter, plugins: @escaping () -> Set<ToolPlugin> = { ToolPluginStore().enabled }, hooks: Hooks) {
        scheduler.subscribe(TickSubscription(id: timerID, plugins: [.timer], visibleInterval: 1, hiddenInterval: 1, catchUpOnWake: true,
                                             isActive: hooks.timerActive, run: { _ in hooks.timerTick() }))
        scheduler.subscribe(TickSubscription(id: keepAwakeID, plugins: [.keepAwake], visibleInterval: 1, hiddenInterval: 1, catchUpOnWake: true,
                                             isActive: hooks.keepAwakeActive, run: { _ in hooks.keepAwakeTick() }))
        // 提醒 tick：健康或计时器加载了就要跑（喝水 / 久坐 / 稍后提醒），都没加载但还有没响的稍后提醒也要跑（到点补发）
        scheduler.subscribe(TickSubscription(id: reminderID, visibleInterval: ReminderEngine.tickSeconds, hiddenInterval: ReminderEngine.tickSeconds, catchUpOnWake: true,
                                             isActive: { let p = plugins(); return p.contains(.health) || p.contains(.timer) || !reminders.pending.isEmpty },
                                             run: { _ in hooks.reminderTick() }))
        scheduler.subscribe(TickSubscription(id: dataID, plugins: dataPlugins, visibleInterval: 3600, hiddenInterval: 3600, catchUpOnWake: true,
                                             run: { _ in hooks.refreshData() }))
    }
}
