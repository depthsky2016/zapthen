import Foundation

/// 2026-11-18：一段主线程活儿的分段计时。`mark` 记下从上一个标记到现在花了多久；`slow` 只列超过门槛的段，从慢到快。
/// 只记段名和毫秒，不记任何内容；用在「随手面板已显示」那行日志里找组装慢在哪。
public struct BuildLap {
    private var last: CFAbsoluteTime
    private let clock: () -> CFAbsoluteTime
    public private(set) var marks: [(name: String, seconds: Double)] = []

    public init(clock: @escaping () -> CFAbsoluteTime = CFAbsoluteTimeGetCurrent) {
        self.clock = clock
        self.last = clock()
    }

    public mutating func mark(_ name: String) {
        let now = clock()
        marks.append((name, now - last))
        last = now
    }

    /// 「笔记=12ms,今天一行=7ms」；没有超过门槛的段就是「无」
    public func slow(over threshold: Double) -> String {
        let hits = marks.filter { $0.seconds > threshold }.sorted { $0.seconds > $1.seconds }
        return hits.isEmpty ? "无" : hits.map { "\($0.name)=\(Int(($0.seconds * 1000).rounded()))ms" }.joined(separator: ",")
    }
}
