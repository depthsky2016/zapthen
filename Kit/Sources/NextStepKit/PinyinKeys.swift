import Foundation

// 卡 12（0.13.0）：搜索用的名字索引。一个名字算出五样东西：小写原文、去标点的紧凑写法、全拼（无声调）、首字母、英文词首。
// 中文按「连续一段」整体转拼音（保留上下文读音），英文按词和驼峰切词。纯函数，没有任何系统依赖。

public struct NameKeys: Equatable, Sendable {
    /// 小写原文（保留空格与标点）
    public let lower: String
    /// 小写、去掉空白与标点（Wi-Fi → wifi）
    public let compact: String
    /// 全拼，无声调无空格（微信 → weixin）；英文原样小写
    public let full: String
    /// 首字母：中文每字取拼音首字母，英文每个词取首字母（备忘录 → bwl，Visual Studio Code → vsc）
    public let initials: String
    /// 英文词（含驼峰拆分）小写
    public let words: [String]
}

public enum Pinyin {
    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var cache: [String: NameKeys] = [:]

    public static func keys(_ name: String) -> NameKeys {
        cacheLock.lock()
        if let hit = cache[name] { cacheLock.unlock(); return hit }
        cacheLock.unlock()
        let k = compute(name)
        cacheLock.lock()
        if cache.count > 4000 { cache.removeAll(keepingCapacity: true) }
        cache[name] = k
        cacheLock.unlock()
        return k
    }

    /// 用户输入归一：小写，去空白、撇号（拼音输入法组字时会带 `'` 和空格）
    public static func normalizeQuery(_ q: String) -> String {
        String(q.lowercased().unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) && $0 != "'" && $0 != "’" }.map(Character.init))
    }

    static func isCJK(_ c: Character) -> Bool {
        c.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value) }
    }

    /// 一段连续汉字 → 拼音音节（无声调）
    static func syllables(_ run: String) -> [String] {
        let m = NSMutableString(string: run)
        guard CFStringTransform(m, nil, kCFStringTransformMandarinLatin, false),
              CFStringTransform(m, nil, kCFStringTransformStripDiacritics, false) else { return [] }
        return (m as String).lowercased().split(separator: " ").map(String.init)
    }

    private static func compute(_ name: String) -> NameKeys {
        let lower = name.lowercased()
        var compact = "", full = "", initials = ""
        var words: [String] = []
        var cjkRun = ""
        var wordBuf = ""
        func flushWord() {
            guard !wordBuf.isEmpty else { return }
            // 驼峰拆分：WeChat → we, chat；QQMusic → qq, music；全大写与数字连着的保持一个词
            var parts: [String] = [], cur = ""
            let chars = Array(wordBuf)
            for (i, ch) in chars.enumerated() {
                let startsNew = i > 0 && ch.isUppercase && (chars[i - 1].isLowercase || (i + 1 < chars.count && chars[i + 1].isLowercase && chars[i - 1].isUppercase))
                if startsNew, !cur.isEmpty { parts.append(cur); cur = "" }
                cur.append(ch)
            }
            if !cur.isEmpty { parts.append(cur) }
            for p in parts { words.append(p.lowercased()); initials.append(p.lowercased().first!) }
            wordBuf = ""
        }
        func flushCJK() {
            guard !cjkRun.isEmpty else { return }
            for s in syllables(cjkRun) { full += s; if let f = s.first { initials.append(f) } }
            cjkRun = ""
        }
        for ch in name {
            if isCJK(ch) {
                flushWord()
                cjkRun.append(ch)
                compact.append(Character(ch.lowercased()))
            } else if ch.isLetter || ch.isNumber {
                flushCJK()
                wordBuf.append(ch)
                full += ch.lowercased()
                compact += ch.lowercased()
            } else {
                flushCJK(); flushWord()
            }
        }
        flushCJK(); flushWord()
        return NameKeys(lower: lower, compact: compact, full: full, initials: initials, words: words)
    }
}

/// 名字与输入的匹配分档。分数越大越靠前：完全相同 > 显示名前缀 > 词首 / 首字母 > 全拼前缀 > 包含
public enum NameMatch {
    public static let exact = 100.0, prefix = 90.0, initials = 80.0, pinyinPrefix = 70.0, contains = 50.0

    /// 返回命中的分档；没命中 nil。query 必须已经过 `Pinyin.normalizeQuery`
    public static func score(query q: String, keys k: NameKeys) -> Double? {
        guard !q.isEmpty else { return nil }
        if k.compact == q || k.lower == q { return exact }
        if k.lower.hasPrefix(q) || k.compact.hasPrefix(q) { return prefix }
        if k.initials.hasPrefix(q) || k.words.contains(where: { $0.hasPrefix(q) }) { return initials }
        if k.full.hasPrefix(q) { return pinyinPrefix }
        if k.compact.contains(q) || k.full.contains(q) { return contains }
        return nil
    }

    /// 多个名字（显示名、英文名、别名…）取最高分
    public static func best(query q: String, names: [String]) -> Double? {
        names.compactMap { score(query: q, keys: Pinyin.keys($0)) }.max()
    }
}
