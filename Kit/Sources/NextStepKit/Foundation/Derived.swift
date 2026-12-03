import Foundation

// 卡 60（启动与面板三个乘数）：派生表缓存。
// 一张表是「别的东西的纯函数」（命令表 = 已加载的小工具 × 截图开关 × 界面语言），就按「它依赖的全部输入」当 key 存一份，
// key 一样就直接用，不再每次从零重建。key 本身就是失效条件：输入变了，key 变了，取到的就是另一份——没有「漏通知」这回事。
// 容量很小（几份就够），满了丢最久没用的。线程安全：命令表在后台线程也会读。

public final class Derived<Key: Hashable, Value>: @unchecked Sendable {
    public let capacity: Int
    private let lock = NSLock()
    private var store: [Key: Value] = [:]
    private var order: [Key] = []        // 最近用的在后
    /// 真正建了几次（单测断言「只建一次」用）
    public private(set) var builds = 0

    public init(capacity: Int = 8) { self.capacity = max(1, capacity) }

    public func value(for key: Key, build: () -> Value) -> Value {
        lock.lock()
        if let hit = store[key] {
            if order.last != key, let i = order.firstIndex(of: key) { order.remove(at: i); order.append(key) }
            lock.unlock()
            return hit
        }
        lock.unlock()
        let made = build()
        lock.lock(); defer { lock.unlock() }
        builds += 1
        if store[key] == nil {
            if store.count >= capacity, let oldest = order.first { store[oldest] = nil; order.removeFirst() }
            order.append(key)
        }
        store[key] = made
        return made
    }

    public func removeAll() {
        lock.lock(); store = [:]; order = []; lock.unlock()
    }

    public var count: Int { lock.lock(); defer { lock.unlock() }; return store.count }
}
