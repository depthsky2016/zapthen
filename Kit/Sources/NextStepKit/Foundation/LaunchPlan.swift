import Foundation

// 0.54.0：启动分片。`applicationDidFinishLaunching` 只做首屏前必须的事（数据库、菜单栏图标、快捷键、右键手势），其余登记成一步一步，
// 主线程每做完一步让出事件循环：菜单栏图标先画出来，用户这时按快捷键也能插队。每步自带计时，写进日志。
// 依据：docs/research/2026-11-03-启动与按需加载架构.md 5.2、2026-11-05-提醒体系-设置分页-启动分期.md 第三节。

@MainActor
public final class LaunchPlan {
    public typealias Step = (name: String, run: @MainActor () -> Void)

    private var steps: [Step] = []
    private let schedule: (@escaping @MainActor () -> Void) -> Void
    private let now: () -> Date
    public private(set) var timings: [(name: String, ms: Int)] = []

    public init(schedule: @escaping (@escaping @MainActor () -> Void) -> Void = { work in DispatchQueue.main.async { MainActor.assumeIsolated { work() } } },
                now: @escaping () -> Date = { Date() }) {
        self.schedule = schedule; self.now = now
    }

    public func add(_ name: String, _ run: @escaping @MainActor () -> Void) { steps.append((name, run)) }
    public func add(_ more: [Step]) { steps += more }

    /// 从下一轮事件循环开始，一步一步跑；全部跑完调 `done`
    public func start(done: @escaping @MainActor () -> Void = {}) {
        schedule { [self] in runNext(0, done: done) }
    }

    private func runNext(_ i: Int, done: @escaping @MainActor () -> Void) {
        guard i < steps.count else { done(); return }
        let t = now()
        steps[i].run()
        timings.append((steps[i].name, Int((now().timeIntervalSince(t) * 1000).rounded())))
        schedule { [self] in runNext(i + 1, done: done) }
    }

    public var summary: String { timings.map { "\($0.name)=\($0.ms)ms" }.joined(separator: " ") }
}
