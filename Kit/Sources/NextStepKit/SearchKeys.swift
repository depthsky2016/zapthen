import Foundation

// 2026-12-22（卡顿第二轮）：面板里每敲一个字，都要在剪贴板历史（最多 2000 条）和笔记（最多 400 条）里做一遍「包含」匹配。
// 原来的写法是每条现转一次小写再按字符比：本机 2000 条、16.6 万字，敲一个字光这一段就要 5.6～11.5ms，占整次搜索的一半以上。
// 现在：每条文字只折一次（小写 + 合成形式），折好的键留在进程里；匹配按 UTF-8 字节找子串。
// 键按「条目 id」存，取用前拿原文逐字节核对，对不上就重折——同一个 id 换了内容（笔记被改、数据库行号被复用）也不会用到旧键。

enum SearchFold {
    /// 折成匹配用的键：小写；含非 ASCII 时再转成合成形式（NFC），这样「é」不管原文是一个码位还是「e + 重音」都能搜到
    static func key(_ s: String) -> String {
        var k = s.lowercased()
        if !k.utf8.allSatisfy({ $0 < 0x80 }) { k = k.precomposedStringWithCanonicalMapping }
        k.makeContiguousUTF8()
        return k
    }

    /// 两边都是 `key(_:)` 折过的。空的 needle 算包含（和 `String.contains("")` 一致）
    static func contains(_ hay: String, _ needle: String) -> Bool {
        if needle.utf8.isEmpty { return true }
        let fast = hay.utf8.withContiguousStorageIfAvailable { h -> Bool? in
            needle.utf8.withContiguousStorageIfAvailable { n -> Bool in
                guard h.count >= n.count, let hb = h.baseAddress, let nb = n.baseAddress else { return false }
                return memmem(hb, h.count, nb, n.count) != nil
            }
        }
        if let hit = fast ?? nil { return hit }
        return hay.contains(needle)
    }

    static func sameBytes(_ a: String, _ b: String) -> Bool {
        guard a.utf8.count == b.utf8.count else { return false }
        let fast = a.utf8.withContiguousStorageIfAvailable { x -> Bool? in
            b.utf8.withContiguousStorageIfAvailable { y -> Bool in
                guard let xb = x.baseAddress, let yb = y.baseAddress else { return x.count == 0 }
                return memcmp(xb, yb, x.count) == 0
            }
        }
        if let same = fast ?? nil { return same }
        return a == b
    }
}

/// 折好的键，按条目 id 存。整个进程一份（剪贴板一份、笔记一份），跨呼出复用：新复制的那几条才需要现折
final class SearchKeyCache<ID: Hashable>: @unchecked Sendable {
    private struct Entry { let source: String; let key: String }
    private var entries: [ID: Entry] = [:]
    private var bytes = 0
    private let lock = NSLock()
    /// 存的原文 + 键一共最多占这么多字节；超了就不再往里存（现折现用，慢但不涨内存）
    let byteLimit: Int

    init(byteLimit: Int = 8 << 20) { self.byteLimit = byteLimit }

    var count: Int { lock.lock(); defer { lock.unlock() }; return entries.count }

    /// 一次取一批（只上一次锁）。`body` 里用 `key(id, text)` 拿折好的键
    func withKeys<R>(_ body: (_ key: (ID, String) -> String) -> R) -> R {
        lock.lock(); defer { lock.unlock() }
        return body { id, text in
            if let e = self.entries[id], SearchFold.sameBytes(e.source, text) { return e.key }
            let k = SearchFold.key(text)
            if let old = self.entries[id] { self.bytes -= old.source.utf8.count + old.key.utf8.count; self.entries[id] = nil }
            let cost = text.utf8.count + k.utf8.count
            if self.bytes + cost <= self.byteLimit {
                self.entries[id] = Entry(source: text, key: k)
                self.bytes += cost
            }
            return k
        }
    }

    /// 只留这些 id（条目被删、被挤出最近 2000 条之后把键也放掉）。存的不比在用的多出一截就不动
    func prune(keeping ids: @autoclosure () -> Set<ID>, liveCount: Int) {
        lock.lock(); defer { lock.unlock() }
        guard entries.count > liveCount + 256 else { return }
        let keep = ids()
        for (id, e) in entries where !keep.contains(id) {
            bytes -= e.source.utf8.count + e.key.utf8.count
            entries[id] = nil
        }
    }

    func removeAll() { lock.lock(); entries.removeAll(); bytes = 0; lock.unlock() }
}
