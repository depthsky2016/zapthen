import Foundation

// 0.36.0（卡 36）底座 B8 后半：统一调度。
// 以前全 App 有 11 个独立定时器（计时器 1 秒、防休眠 1 秒、提醒 15 秒…），各自判断「该不该跑」。现在周期性的工作都登记成一个「订阅」：
//   id、所属插件、可见时间隔、不可见时间隔、睡眠时是否暂停、唤醒后是否补一次、自定义「现在该不该跑」（行情休市用）。
// 规则：
//   - 插件没加载、或者订阅说自己没活（`isActive` 为 false），就不排进计划：全都没活时底层定时器也不开，零唤醒、零联网；
//   - 插件卸载，它的订阅自动停（每次排计划和每次到点都会再看一眼插件）；
//   - 同一时刻到点的订阅合并在一次唤醒里跑；
//   - 只有一个底层定时器（`TickDriver`），不许每个订阅一个 `Timer`；
//   - 「可见」= 随手面板或菜单栏下拉打开着：可见走 `visibleInterval`，不可见走 `hiddenInterval`；
//   - 睡眠暂停、唤醒补一次。
// 模块一律走这里（`foundation_guard`：模块代码不许新开 `Timer.scheduledTimer` / `DispatchSource.makeTimerSource`）。

/// 底层定时器：整个调度器只有一个。单测换成手动驱动的假实现
@MainActor
public protocol TickDriver: AnyObject {
    /// 在 `date` 唤醒一次（再次调用 = 改期）；到点调 `fire`
    func arm(at date: Date, fire: @escaping @MainActor () -> Void)
    func disarm()
}

/// 真实现：一个不重复的 `Timer`，挂在主 RunLoop 的 common 模式（菜单展开时也继续走，和原来的计时器一样）
@MainActor
public final class RunLoopTickDriver: TickDriver {
    private var timer: Timer?
    public init() {}
    public func arm(at date: Date, fire: @escaping @MainActor () -> Void) {
        timer?.invalidate()
        let t = Timer(fire: date, interval: 0, repeats: false) { _ in MainActor.assumeIsolated { fire() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    public func disarm() { timer?.invalidate(); timer = nil }
}

public struct TickSubscription {
    public let id: String
    /// 所属插件：空 = 不看插件；非空 = 其中任何一个加载了才跑（卸载了自动停）
    public var plugins: Set<ToolPlugin>
    /// 可见（面板或下拉打开着）时多久一次；`.infinity` = 可见时也不跑
    public var visibleInterval: TimeInterval
    /// 不可见时多久一次；`.infinity` = 不可见时不跑（只在可见时跑的刷新）
    public var hiddenInterval: TimeInterval
    /// 系统睡眠时暂停
    public var pauseOnSleep: Bool
    /// 唤醒后立刻补一次
    public var catchUpOnWake: Bool
    /// 这一刻有没有活：没有活就不排进计划（不唤醒）。状态变了要 `poke()`；到点时也会再看一次
    public var isActive: @MainActor () -> Bool
    /// 到点时临时判断要不要真跑（行情休市）；false = 这一轮跳过，下一轮再看
    public var shouldRun: @MainActor (Date) -> Bool
    public var run: @MainActor (Date) -> Void

    public init(id: String, plugins: Set<ToolPlugin> = [], visibleInterval: TimeInterval, hiddenInterval: TimeInterval, pauseOnSleep: Bool = true,
                catchUpOnWake: Bool = false, isActive: @escaping @MainActor () -> Bool = { true },
                shouldRun: @escaping @MainActor (Date) -> Bool = { _ in true }, run: @escaping @MainActor (Date) -> Void) {
        self.id = id; self.plugins = plugins; self.visibleInterval = visibleInterval; self.hiddenInterval = hiddenInterval
        self.pauseOnSleep = pauseOnSleep; self.catchUpOnWake = catchUpOnWake; self.isActive = isActive; self.shouldRun = shouldRun; self.run = run
    }
}

@MainActor
public final class TickScheduler {
    public static let shared = TickScheduler()

    private struct Entry {
        var sub: TickSubscription
        var nextDue: Date
        var lastRun: Date?
        var base: Date          // 订阅时刻：没跑过时按它起算
        var wasActive: Bool
    }

    /// 两个订阅到点时间差在这个范围内算「同一时刻」，合并在一次唤醒里
    public static let mergeWindow: TimeInterval = 0.05

    private var entries: [String: Entry] = [:]
    private var visibleSources: Set<String> = []
    private var sleeping = false
    private let driver: TickDriver
    private let plugins: () -> Set<ToolPlugin>
    private let now: () -> Date

    /// 统计（单测与总账断言用）：底层定时器唤醒了几次、排过几次计划、每个订阅真跑了几次
    public private(set) var wakeCount = 0
    public private(set) var armCount = 0
    public private(set) var runCounts: [String: Int] = [:]

    public init(driver: TickDriver? = nil, plugins: @escaping () -> Set<ToolPlugin> = { ToolPluginStore().enabled }, now: @escaping () -> Date = { Date() }) {
        self.driver = driver ?? RunLoopTickDriver()
        self.plugins = plugins
        self.now = now
    }

    public var isVisible: Bool { !visibleSources.isEmpty }
    public var subscriptionIDs: [String] { entries.keys.sorted() }
    /// 下一次唤醒的时间（没有活 = nil）
    public var nextWake: Date? { earliest() }

    // MARK: 订阅

    /// 登记一个订阅（同一个 id 再登记 = 替换）。第一次到点在「一个间隔之后」
    public func subscribe(_ sub: TickSubscription) {
        let t = now()
        var e = Entry(sub: sub, nextDue: t, lastRun: nil, base: t, wasActive: false)
        e.nextDue = t.addingTimeInterval(interval(of: sub))
        entries[sub.id] = e
        rearm()
    }

    public func unsubscribe(_ id: String) {
        entries[id] = nil
        rearm()
    }

    /// 立刻跑一次这个订阅（启动时、开面板时、插件刚加载时的「马上检查一次」）；不改它的节奏，插件没加载 / 没活 / 现在不该跑就什么也不做
    @discardableResult
    public func runNow(_ id: String) -> Bool {
        guard let e = entries[id], isActive(e.sub), e.sub.shouldRun(now()) else { return false }
        runCounts[id, default: 0] += 1
        e.sub.run(now())
        return true
    }

    // MARK: 状态信号

    /// 面板 / 菜单下拉打开或关上。`source` 是谁（"panel" / "menu"），任何一个开着就算可见
    public func setVisible(_ visible: Bool, source: String) {
        let was = isVisible
        if visible { visibleSources.insert(source) } else { visibleSources.remove(source) }
        guard was != isVisible else { return }
        // 可见变快：把已排的到点时间往前拉到「上次跑 + 新间隔」；变慢：往后放
        for (id, var e) in entries {
            e.nextDue = (e.lastRun ?? e.base).addingTimeInterval(interval(of: e.sub))
            if e.nextDue < now() { e.nextDue = now() }
            entries[id] = e
        }
        rearm()
    }

    /// 系统睡眠 / 唤醒。睡眠时设了「睡眠暂停」的订阅停；唤醒时设了「补一次」的立刻跑一次，其余从现在起重新计时
    public func setSleeping(_ asleep: Bool) {
        guard asleep != sleeping else { return }
        sleeping = asleep
        if asleep { driver.disarm(); return }
        let t = now()
        for (id, var e) in entries where e.sub.pauseOnSleep {
            e.nextDue = e.sub.catchUpOnWake ? t : t.addingTimeInterval(interval(of: e.sub))
            entries[id] = e
        }
        wakeCount += 1
        runDue(at: t)
    }

    /// 插件加载 / 卸载了：重新排计划（卸载的订阅自动停，刚加载的按「一个间隔之后」起算）
    public func pluginsChanged() { rearm() }

    /// 某个订阅的「有没有活」变了（计时器开始了、提醒新增了）
    public func poke() { rearm() }

    // MARK: 排计划与到点

    private func interval(of s: TickSubscription) -> TimeInterval { isVisible ? s.visibleInterval : s.hiddenInterval }

    private func isActive(_ s: TickSubscription) -> Bool {
        if !s.plugins.isEmpty, s.plugins.isDisjoint(with: plugins()) { return false }
        return s.isActive()
    }

    private func isPaused(_ s: TickSubscription) -> Bool { sleeping && s.pauseOnSleep }

    private func earliest() -> Date? {
        entries.values.filter { isActive($0.sub) && !isPaused($0.sub) && interval(of: $0.sub).isFinite }.map(\.nextDue).min()
    }

    private func rearm() {
        let t = now()
        // 刚变得「有活」的订阅，从现在起按一个间隔重新计时（不让过期的到点时间立刻触发）
        for (id, var e) in entries {
            let active = isActive(e.sub)
            if active, !e.wasActive {
                e.nextDue = t.addingTimeInterval(interval(of: e.sub))
                e.base = t
                e.lastRun = nil
            }
            e.wasActive = active
            entries[id] = e
        }
        guard !sleeping, let at = earliest() else { driver.disarm(); return }
        armCount += 1
        driver.arm(at: max(at, t)) { [weak self] in self?.fire() }
    }

    /// 底层定时器到点
    private func fire() {
        wakeCount += 1
        runDue(at: now())
    }

    private func runDue(at t: Date) {
        let due = entries.values
            .filter { isActive($0.sub) && !isPaused($0.sub) && interval(of: $0.sub).isFinite && $0.nextDue <= t.addingTimeInterval(Self.mergeWindow) }
            .sorted { $0.sub.id < $1.sub.id }
        for e in due {
            guard var cur = entries[e.sub.id] else { continue }
            let step = interval(of: cur.sub)
            var next = cur.nextDue.addingTimeInterval(step)
            if next <= t { next = t.addingTimeInterval(step) }       // 错过的轮次不补，只补一次
            cur.nextDue = next
            cur.lastRun = t
            entries[cur.sub.id] = cur
            guard cur.sub.shouldRun(t) else { continue }
            runCounts[cur.sub.id, default: 0] += 1
            cur.sub.run(t)
        }
        rearm()
    }
}
