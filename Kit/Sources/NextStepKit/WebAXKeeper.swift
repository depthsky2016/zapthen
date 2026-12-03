import Foundation

// 卡 59（0.53.2）：Chromium 内核浏览器的网页辅助功能会被浏览器自己关掉（实测约 10 分钟），不能「开过一次就当一直开着」。
// 这里只放纯逻辑：什么时候信「开着」、什么时候重开、读不到网页区时怎么重开再等。真正读写辅助功能属性的是 App 层注入的 `WebAXAccess`。
// 浏览器和微信的网页进程共用这一个机制。

/// 怎么打开：浏览器只试 AXManualAccessibility，不支持就退到 AXEnhancedUserInterface；内嵌网页宿主（微信的网页进程）两个都设
public enum WebAXOpenStyle: Sendable, Equatable { case browser, embeddedHost }

public struct WebAXOpenResult: Equatable, Sendable {
    public var ok: Bool
    /// manual / enhanced / both，给诊断日志用
    public var how: String
    public var code: Int32
    public init(ok: Bool, how: String, code: Int32) { self.ok = ok; self.how = how; self.code = code }
}

/// App 层注入：只做一件事——对一个进程写「打开网页辅助功能」。**只会写 true，从不写 false**
/// （Chromium 读回 true 是它自己的正常状态，写回 false 会把刚建好的网页树关掉）。
public protocol WebAXAccess: AnyObject {
    func open(pid: Int32, style: WebAXOpenStyle) -> WebAXOpenResult
}

/// 一次读取的结果：读到的值 + 此刻焦点窗口里有没有网页区（AXWebArea）
public struct WebAXProbe<T> {
    public var value: T?
    public var webArea: Bool
    public init(value: T?, webArea: Bool) { self.value = value; self.webArea = webArea }
}

public final class WebAXKeeper: @unchecked Sendable {
    /// 「上次确认网页区存在」只在这么久内可信
    public static let trustWindow: TimeInterval = 60
    /// 前台期间主动重开的间隔
    public static let refreshInterval: TimeInterval = 300
    /// 读不到网页区时，重开后最多等多久、多久重读一次
    public static let reopenBudget: TimeInterval = 2.5
    public static let reopenPoll: TimeInterval = 0.25
    /// 连续写失败两次后，只按 `refreshInterval` 间隔再试
    public static let failureLimit = 2

    /// 一次读取过程中的重开情况（进判定日志）
    public struct Report: Equatable, Sendable {
        public var reopens = 0
        public var waitedMs = 0
        public var timedOut = false
        public var open: WebAXOpenResult?
        public init() {}
    }

    private let lock = NSLock()
    private let access: WebAXAccess
    private let now: () -> Date
    private let sleep: (TimeInterval) -> Void
    private var confirmedAt: [Int32: Date] = [:]
    private var lastOpenAt: [Int32: Date] = [:]
    private var failures: [Int32: Int] = [:]

    public init(access: WebAXAccess, now: @escaping () -> Date = Date.init,
                sleep: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }) {
        self.access = access; self.now = now; self.sleep = sleep
    }

    /// 网页区此刻（60 秒内确认过）在不在。不是「我们设过」。
    public func isOn(pid: Int32) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let t = confirmedAt[pid] else { return false }
        return now().timeIntervalSince(t) <= Self.trustWindow
    }

    /// 读到网页区就记一笔
    public func confirm(pid: Int32) {
        lock.lock(); confirmedAt[pid] = now(); lock.unlock()
    }

    /// 重开一次（轻量属性写）。连续失败过多且没到间隔时跳过，返回 nil。
    @discardableResult
    public func reopen(pid: Int32, style: WebAXOpenStyle) -> WebAXOpenResult? {
        lock.lock()
        let t = now()
        if (failures[pid] ?? 0) >= Self.failureLimit, let last = lastOpenAt[pid], t.timeIntervalSince(last) < Self.refreshInterval {
            lock.unlock(); return nil
        }
        lastOpenAt[pid] = t
        lock.unlock()
        let r = access.open(pid: pid, style: style)
        lock.lock()
        if r.ok { failures[pid] = 0 } else { failures[pid, default: 0] += 1 }
        lock.unlock()
        return r
    }

    /// 切到前台：无条件重开一次
    @discardableResult
    public func foregrounded(pid: Int32, style: WebAXOpenStyle) -> WebAXOpenResult? { reopen(pid: pid, style: style) }

    /// 前台期间的定时拍：距上次重开满 `refreshInterval` 才重开
    @discardableResult
    public func tick(pid: Int32, style: WebAXOpenStyle) -> WebAXOpenResult? {
        lock.lock()
        let due = lastOpenAt[pid].map { now().timeIntervalSince($0) >= Self.refreshInterval } ?? true
        lock.unlock()
        return due ? reopen(pid: pid, style: style) : nil
    }

    /// 读一次；读不到值、焦点窗口里也没有网页区（网页辅助功能被关了）就当场重开，
    /// 在 `reopenBudget` 内每 `reopenPoll` 重读，读到值或网页区出现就停；超时才返回「没有」。
    /// 网页区在但没选中文字不算超时（那是真的没选中）。
    public func read<T>(pid: Int32, style: WebAXOpenStyle, probe: () -> WebAXProbe<T>) -> (probe: WebAXProbe<T>, report: Report) {
        var p = probe()
        var report = Report()
        if p.webArea { confirm(pid: pid) }
        if p.value != nil || p.webArea { return (p, report) }
        guard let opened = reopen(pid: pid, style: style) else { return (p, report) }
        report.reopens = 1
        report.open = opened
        let start = now()
        while now().timeIntervalSince(start) < Self.reopenBudget {
            sleep(Self.reopenPoll)
            p = probe()
            if p.webArea { confirm(pid: pid) }
            if p.value != nil || p.webArea { break }
        }
        report.waitedMs = Int((now().timeIntervalSince(start) * 1000).rounded())
        report.timedOut = p.value == nil && !p.webArea
        return (p, report)
    }
}
