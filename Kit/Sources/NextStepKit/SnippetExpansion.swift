import Foundation

// 卡 18：片段缩写展开的纯逻辑。没有任何系统调用、不读键盘、不写文件、不打日志、不上报遥测：
// 键盘监听（App/SnippetExpander.swift）把「打了哪个字符」交给这里的缓冲，匹配到缩写后只把
// 「哪个片段、缩写多长」交给替换层。缓冲只在内存里，最多留最近 16 个字符。

// MARK: 缩写校验

public enum SnippetAbbr {
    /// 缓冲最多 16 个字符，缩写不能比它长
    public static let maxLength = 16
    public static let minLength = 2

    public enum Problem: Equatable, Sendable {
        case tooShort, tooLong, hasSpace, duplicate(String), suffixConflict(String)

        /// 编辑页的提示
        public var text: String {
            switch self {
            case .tooShort: L("缩写至少 %lld 个字符", SnippetAbbr.minLength)
            case .tooLong: L("缩写最多 %lld 个字符", SnippetAbbr.maxLength)
            case .hasSpace: L("缩写里不能有空格或换行")
            case .duplicate(let title): L("和片段「%@」的缩写重复", title)
            case .suffixConflict(let title): L("和片段「%@」的缩写互为结尾，会误触发", title)
            }
        }
    }

    /// 规范化：去掉首尾空白。空串表示没有缩写
    public static func normalize(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// 检查一条缩写。others：其他（未删除的）片段的 (标题, 缩写)。空缩写永远合法（= 不用缩写）。
    public static func validate(_ abbr: String, others: [(title: String, abbr: String)]) -> Problem? {
        let a = normalize(abbr)
        if a.isEmpty { return nil }
        if a.contains(where: { $0.isWhitespace || $0.isNewline }) { return .hasSpace }
        if a.count < minLength { return .tooShort }
        if a.count > maxLength { return .tooLong }
        for o in others where !o.abbr.isEmpty {
            if o.abbr == a { return .duplicate(o.title) }
            if o.abbr.hasSuffix(a) || a.hasSuffix(o.abbr) { return .suffixConflict(o.title) }
        }
        return nil
    }
}

// MARK: 字符缓冲 + 匹配

public struct AbbrEntry: Equatable, Sendable {
    public var id: String
    public var abbr: String
    public init(id: String, abbr: String) { self.id = id; self.abbr = abbr }
}

public enum KeyInput: Equatable, Sendable {
    /// 打出了这些字符（已按键盘布局转成文字）
    case chars(String)
    case backspace
    /// 空格、回车、制表、方向键、Home / End、Esc、⌘ / ⌃ 组合键、鼠标点击、切 App：缓冲清空
    case reset
}

/// 最近 16 个字符的环形缓冲 + 缩写匹配。**只在内存里**；没有任何落盘 / 日志 / 遥测入口。
public struct ExpansionEngine {
    public private(set) var buffer: [Character] = []
    public var entries: [AbbrEntry]

    public init(entries: [AbbrEntry] = []) { self.entries = entries }

    public mutating func reset() { buffer.removeAll(keepingCapacity: true) }

    /// 喂一次输入；匹配到缩写就返回它（并清空缓冲，免得展开后的字符再触发）
    public mutating func feed(_ input: KeyInput) -> AbbrEntry? {
        switch input {
        case .reset: reset(); return nil
        case .backspace: if !buffer.isEmpty { buffer.removeLast() }; return nil
        case .chars(let s):
            for c in s {
                if c.isWhitespace || c.isNewline || c.unicodeScalars.contains(where: { $0.value < 0x20 }) { reset(); continue }
                buffer.append(c)
                if buffer.count > SnippetAbbr.maxLength { buffer.removeFirst(buffer.count - SnippetAbbr.maxLength) }
                if let hit = match() { reset(); return hit }
            }
            return nil
        }
    }

    /// 缓冲以某条缩写结尾就命中；多条时取最长。缩写以字母 / 数字开头时，前一个字符不能也是字母 / 数字（别在「add」里认出「dd」）
    func match() -> AbbrEntry? {
        var best: AbbrEntry?
        for e in entries where !e.abbr.isEmpty {
            let a = Array(e.abbr)
            guard buffer.count >= a.count, Array(buffer.suffix(a.count)) == a else { continue }
            if let first = a.first, first.isLetter || first.isNumber, buffer.count > a.count {
                let before = buffer[buffer.count - a.count - 1]
                if before.isLetter || before.isNumber { continue }
            }
            if best == nil || a.count > best!.abbr.count { best = e }
        }
        return best
    }
}

// MARK: 占位符

public struct RenderedSnippet: Equatable, Sendable {
    public var text: String
    /// 光标应停在展开文字开头之后的第几个 UTF-16 单位；nil = 停在末尾
    public var cursorOffset: Int?
}

public enum SnippetTemplate {
    /// `{date}` `{time}` `{datetime}`（跟随系统区域格式）、`{clipboard}`（纯文本；取不到就是空）、`{cursor}`（至多一个）
    public static func render(_ body: String, now: Date = Date(), locale: Locale = .current, calendar: Calendar = .current,
                              clipboard: () -> String? = { nil }) -> RenderedSnippet {
        func fmt(_ date: DateFormatter.Style, _ time: DateFormatter.Style) -> String {
            let f = DateFormatter(); f.locale = locale; f.calendar = calendar; f.timeZone = calendar.timeZone
            f.dateStyle = date; f.timeStyle = time
            return f.string(from: now)
        }
        var s = body
        if s.contains("{clipboard}") { s = s.replacingOccurrences(of: "{clipboard}", with: clipboard() ?? "") }
        s = s.replacingOccurrences(of: "{datetime}", with: fmt(.medium, .short))
        s = s.replacingOccurrences(of: "{date}", with: fmt(.medium, .none))
        s = s.replacingOccurrences(of: "{time}", with: fmt(.none, .short))
        // 光标只认第一个 {cursor}，其余当没写
        var cursor: Int?
        if let r = s.range(of: "{cursor}") {
            cursor = s[..<r.lowerBound].utf16.count
            s.removeSubrange(r)
            s = s.replacingOccurrences(of: "{cursor}", with: "")
        }
        return RenderedSnippet(text: s, cursorOffset: cursor)
    }
}

// MARK: 替换计划

/// 目标输入框的最小读写能力：真实实现走辅助功能（App 层），自检与单测用 NSTextView / 内存夹具。
public protocol ExpansionTarget: AnyObject {
    /// 整个输入框的文字；读不到（Electron、终端等）是 nil
    var fieldText: String? { get }
    /// 当前选区（UTF-16）；读不到是 nil
    var selection: NSRange? { get }
    func setSelection(_ r: NSRange) -> Bool
    /// 用文字替换当前选区（走对方 App 自己的插入路径，所以能进撤销栈）
    func replaceSelection(with s: String) -> Bool
}

public enum ExpansionOutcome: Equatable, Sendable {
    case replaced
    /// 读不到文字 / 选区，或写入被拒：可以退回「退格 + 粘贴」
    case unsupported
    /// 读得到但缩写前面不是预期的缩写（最后一个字符还没落进输入框，或用户已经移开）：什么也没动
    case mismatch
    /// 写了但回读对不上：不再重试，免得重复
    case failed
}

public enum ExpansionPlanner {
    /// 把光标前的 `abbr` 换成 `rendered`。只在「光标前恰好是这条缩写、且没有选中文字」时才动手。
    public static func apply(abbr: String, rendered: RenderedSnippet, to target: ExpansionTarget) -> ExpansionOutcome {
        guard let text = target.fieldText, let sel = target.selection else { return .unsupported }
        let n = (abbr as NSString).length
        guard sel.length == 0, sel.location >= n, sel.location <= (text as NSString).length else { return .mismatch }
        let range = NSRange(location: sel.location - n, length: n)
        guard (text as NSString).substring(with: range) == abbr else { return .mismatch }
        guard target.setSelection(range), target.replaceSelection(with: rendered.text) else {
            _ = target.setSelection(sel)          // 没写成：把选区放回去
            return .unsupported
        }
        // 回读：缩写所在位置现在应该是展开文字
        let expected = (rendered.text as NSString)
        if let after = target.fieldText {
            let a = after as NSString
            guard a.length >= range.location + expected.length, a.substring(with: NSRange(location: range.location, length: expected.length)) == rendered.text else { return .failed }
        }
        if let off = rendered.cursorOffset {
            _ = target.setSelection(NSRange(location: range.location + min(max(off, 0), expected.length), length: 0))
        }
        return .replaced
    }
}
