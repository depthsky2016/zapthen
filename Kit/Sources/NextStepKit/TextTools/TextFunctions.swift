import Foundation
import Security

// 0.41.0（卡 41）：繁简、拼音、密码——纯函数，没有任何系统副作用（随机数源可注入），单测直接测。
// 离线：繁简用系统自带的 ICU 变换（Hans-Hant / Hant-Hans），拼音用 CFStringTransform 的 MandarinLatin，密码用 SecRandomCopyBytes。
// 这些调用只许出现在本目录（foundation_guard 规则 12），其余地方一律经文本变换注册表（Foundation/TextTransforms.swift）。

public enum ChineseText {
    /// 简体 → 繁体（ICU Hans-Hant）。港台用词差异（软件 / 軟體）不做；只转字形
    public static func toTraditional(_ s: String) -> String? { s.applyingTransform(StringTransform("Hans-Hant"), reverse: false) }
    /// 繁体 → 简体（ICU Hant-Hans）
    public static func toSimplified(_ s: String) -> String? { s.applyingTransform(StringTransform("Hant-Hans"), reverse: false) }
}

public enum PinyinText {
    /// 带声调：「你好」→ nǐ hǎo。多音字按系统词库的整句判断，可能不准
    public static func withTones(_ s: String) -> String? {
        guard containsHan(s) else { return nil }
        let m = NSMutableString(string: s)
        guard CFStringTransform(m, nil, kCFStringTransformMandarinLatin, false) else { return nil }
        return m as String
    }

    /// 无声调：「你好」→ ni hao
    public static func plain(_ s: String) -> String? {
        guard let t = withTones(s) else { return nil }
        let m = NSMutableString(string: t)
        guard CFStringTransform(m, nil, kCFStringTransformStripDiacritics, false) else { return nil }
        return m as String
    }

    /// 首字母：「你好世界」→ nhsj。汉字连成一段整段转（多音字有上下文），每个音节取第一个字母；英文、数字、标点原样保留
    public static func initials(_ s: String) -> String? {
        guard containsHan(s) else { return nil }
        var out = ""
        var run = ""
        func flush() {
            guard !run.isEmpty else { return }
            if let p = plain(run) { out += p.split(separator: " ").compactMap { $0.first.map(String.init) }.joined() }
            run = ""
        }
        for ch in s {
            if isHan(ch) { run.append(ch) } else { flush(); out.append(ch) }
        }
        flush()
        return out
    }

    /// 汉字（基本区、扩展 A、兼容区；不含标点、日文假名）
    static func isHan(_ ch: Character) -> Bool {
        guard let v = ch.unicodeScalars.first?.value, ch.unicodeScalars.count == 1 else { return false }
        return (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0xF900...0xFAFF).contains(v)
    }
    public static func containsHan(_ s: String) -> Bool { s.contains(where: isHan) }
}

public struct PasswordOptions: Equatable, Sendable {
    public static let defaultLength = 16
    public static let lengthRange = 4...64
    public var length: Int
    public var symbols: Bool
    public init(length: Int = PasswordOptions.defaultLength, symbols: Bool = true) {
        self.length = min(max(length, Self.lengthRange.lowerBound), Self.lengthRange.upperBound)
        self.symbols = symbols
    }

    /// 面板口令「密码 16」「密码 20 无符号」「密码 无符号」里前缀之后的部分
    public static func parse(_ rest: String, base: PasswordOptions = ToolDefaults.password()) -> PasswordOptions {
        var length = base.length, symbols = base.symbols
        for token in rest.lowercased().split(whereSeparator: { $0 == " " || $0 == "　" || $0 == "，" || $0 == "," }) {
            if let n = Int(token) { length = n }
            else if ["无符号", "不含符号", "无特殊字符", "nosymbol", "nosymbols", "plain"].contains(String(token)) { symbols = false }
            else if ["有符号", "带符号", "含符号", "symbol", "symbols"].contains(String(token)) { symbols = true }
        }
        return PasswordOptions(length: length, symbols: symbols)
    }
}

public enum PasswordGenerator {
    public static let lower = Array("abcdefghijklmnopqrstuvwxyz")
    public static let upper = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
    public static let digits = Array("0123456789")
    public static let symbols = Array("!@#$%^&*-_=+?")

    /// 系统安全随机数；失败返回 nil（极少见，调用方当作「生成不了」）
    public static let systemRandom: @Sendable (Int) -> [UInt8]? = { n in
        var bytes = [UInt8](repeating: 0, count: n)
        return SecRandomCopyBytes(kSecRandomDefault, n, &bytes) == errSecSuccess ? bytes : nil
    }

    /// 生成密码：每一类（小写、大写、数字、符号）至少一个，其余从全集里均匀抽（拒绝采样，没有取模偏差），最后整体洗牌。`random` 可注入（单测用确定的字节流）
    public static func generate(_ options: PasswordOptions = PasswordOptions(), random: @escaping (Int) -> [UInt8]? = systemRandom) -> String? {
        var classes: [[Character]] = [lower, upper, digits]
        if options.symbols { classes.append(symbols) }
        let pool = classes.flatMap { $0 }
        var source = ByteSource(random)
        var chars: [Character] = []
        for c in classes { guard let ch = source.pick(from: c) else { return nil }; chars.append(ch) }
        while chars.count < options.length { guard let ch = source.pick(from: pool) else { return nil }; chars.append(ch) }
        // Fisher–Yates 洗牌，把「每类至少一个」的前几位打散
        var i = chars.count - 1
        while i > 0 {
            guard let j = source.index(below: i + 1) else { return nil }
            chars.swapAt(i, j)
            i -= 1
        }
        return String(chars.prefix(options.length))
    }

    /// 按需取字节的小口袋：拒绝采样用
    struct ByteSource {
        let fetch: (Int) -> [UInt8]?
        var buffer: [UInt8] = []
        init(_ fetch: @escaping (Int) -> [UInt8]?) { self.fetch = fetch }
        mutating func next() -> UInt8? {
            if buffer.isEmpty { guard let b = fetch(64), !b.isEmpty else { return nil }; buffer = b }
            return buffer.removeLast()
        }
        /// 均匀取 0..<n（n ≤ 256）
        mutating func index(below n: Int) -> Int? {
            let limit = 256 - (256 % n)          // 大于等于它的字节丢掉，避免取模偏差
            while true {
                guard let b = next() else { return nil }
                if Int(b) < limit { return Int(b) % n }
            }
        }
        mutating func pick(from chars: [Character]) -> Character? { index(below: chars.count).map { chars[$0] } }
    }
}
