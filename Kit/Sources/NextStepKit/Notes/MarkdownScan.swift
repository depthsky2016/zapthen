import Foundation

// 0.21.0 卡 21：笔记里的 Markdown 识别。纯 Foundation，不碰界面：编辑器按它给文字上样式，复制按它转 HTML，列表按它取标题。
// 范围（决策文档）：标题 # ~ ######、粗体、斜体、删除线、无序 / 有序列表、待办 `- [ ]`、引用、行内代码与代码块、链接、整行图片。
// 规矩按 CommonMark 习惯，并且更保守：旧笔记是纯文本，含 `*` `#` `_` 的普通句子不能被渲染得面目全非——
// 行首 `#` 后没有空格不是标题；单个 `*` 找不到配对不是斜体；两侧都是英文字母 / 数字的 `*` `_`（5*3、snake_case）不算强调。

public enum MDLineKind: Equatable, Sendable {
    case blank, paragraph
    case heading(Int)
    case bullet
    case ordered(Int)
    case todo(done: Bool)
    case quote
    /// ``` 或 ~~~ 那一行本身
    case fence
    /// 代码块里面的行
    case code
    case rule
    /// 整行只有一张图
    case image(alt: String, path: String)
}

public struct MDLine: Equatable, Sendable {
    public var kind: MDLineKind
    /// 整行（不含换行符）
    public var range: NSRange
    /// 行首的语法符号（# 、- 、1. 、> 、- [ ] ），不含前导缩进；没有就是长度 0
    public var marker: NSRange
    /// 去掉语法符号后的正文
    public var content: NSRange
    /// 前导缩进宽度（Tab 算 4）
    public var indent: Int
}

public enum MDInlineKind: Equatable, Sendable {
    case bold, italic, strike, code
    case link(url: String)
    case autolink(url: String)
}

public struct MDSpan: Equatable, Sendable {
    public var kind: MDInlineKind
    /// 含两端符号的整段
    public var range: NSRange
    /// 去掉符号后的正文（自动识别的链接没有符号，等于 range）
    public var content: NSRange
    /// 要淡化的符号（`**`、`[`、`](url)` 等）
    public var markers: [NSRange]
}

public struct MDDoc: Equatable, Sendable {
    public var lines: [MDLine]
    public var spans: [MDSpan]
}

public enum MarkdownScan {
    /// 超过这么长就只做块级识别，不做行内（避免超大文本卡住输入）
    public static let inlineLimit = 120_000

    private static func rx(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p) }
    private static let fenceRx = rx(#"^( {0,3})(`{3,}|~{3,})(.*)$"#)
    private static let headingRx = rx(#"^( {0,3})(#{1,6})([ \t]+)(\S.*)$"#)
    private static let ruleRx = rx(#"^ {0,3}([-*_])(?:[ \t]*\1){2,}[ \t]*$"#)
    private static let todoRx = rx(#"^([ \t]*)([-*+])([ \t]+)\[( |x|X)\](?:[ \t]+|$)(.*)$"#)
    private static let bulletRx = rx(#"^([ \t]*)([-*+])([ \t]+)(.*)$"#)
    private static let orderedRx = rx(#"^([ \t]*)(\d{1,9})([.)])([ \t]+)(.*)$"#)
    private static let quoteRx = rx(#"^( {0,3})(> ?)(.*)$"#)
    private static let imageRx = rx(#"^[ \t]*!\[([^\]]*)\]\(([^)\s]+)(?:[ \t]+"[^"]*")?\)[ \t]*$"#)
    private static let autolinkRx = rx(#"https?://[^\s<>"'`\]\[)）】」』，。；！？、]+"#)

    private static func indentWidth(_ s: Substring) -> Int { s.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) } }

    public static func scan(_ text: String) -> MDDoc {
        let ns = text as NSString
        var lines: [MDLine] = []
        var loc = 0
        var fence: (char: Character, len: Int)?
        while loc < ns.length {
            var start = 0, end = 0, contentsEnd = 0
            ns.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: loc, length: 0))
            let range = NSRange(location: start, length: contentsEnd - start)
            lines.append(classify(ns.substring(with: range), range: range, fence: &fence))
            loc = end
        }
        var spans: [MDSpan] = []
        if ns.length <= inlineLimit {
            var buf = [unichar](repeating: 0, count: ns.length)
            ns.getCharacters(&buf, range: NSRange(location: 0, length: ns.length))
            for l in lines {
                switch l.kind {
                case .paragraph, .heading, .bullet, .ordered, .todo, .quote:
                    spans += inline(buf, lo: l.content.location, hi: l.content.location + l.content.length)
                default: break
                }
            }
        }
        return MDDoc(lines: lines, spans: spans)
    }

    // MARK: 块级

    private static func classify(_ line: String, range: NSRange, fence: inout (char: Character, len: Int)?) -> MDLine {
        let full = NSRange(location: 0, length: (line as NSString).length)
        func abs(_ r: NSRange) -> NSRange { NSRange(location: range.location + r.location, length: r.length) }
        func make(_ kind: MDLineKind, marker: NSRange, content: NSRange, indent: Int = 0) -> MDLine {
            MDLine(kind: kind, range: range, marker: abs(marker), content: abs(content), indent: indent)
        }
        let empty = NSRange(location: 0, length: 0)
        let ns = line as NSString
        func group(_ m: NSTextCheckingResult, _ i: Int) -> NSRange { m.range(at: i) }

        // 代码块里面：只认收尾的围栏
        if let f = fence {
            if let m = fenceRx.firstMatch(in: line, range: full), group(m, 3).length >= 0 {
                let run = ns.substring(with: group(m, 2))
                let rest = ns.substring(with: group(m, 3)).trimmingCharacters(in: .whitespaces)
                if run.first == f.char, run.count >= f.len, rest.isEmpty {
                    fence = nil
                    return make(.fence, marker: full, content: empty)
                }
            }
            return make(.code, marker: empty, content: full)
        }
        if let m = fenceRx.firstMatch(in: line, range: full) {
            let run = ns.substring(with: group(m, 2))
            let info = ns.substring(with: group(m, 3))
            if !(run.first == "`" && info.contains("`")) {
                fence = (run.first!, run.count)
                return make(.fence, marker: full, content: empty)
            }
        }
        if line.trimmingCharacters(in: .whitespaces).isEmpty { return make(.blank, marker: empty, content: full) }
        if let m = headingRx.firstMatch(in: line, range: full) {
            let hashes = group(m, 2), body = group(m, 4)
            return make(.heading(hashes.length), marker: NSRange(location: hashes.location, length: body.location - hashes.location),
                        content: body, indent: group(m, 1).length)
        }
        if ruleRx.firstMatch(in: line, range: full) != nil { return make(.rule, marker: full, content: empty) }
        if let m = todoRx.firstMatch(in: line, range: full) {
            let sym = group(m, 2), body = group(m, 5)
            let mark = ns.substring(with: group(m, 4))
            return make(.todo(done: mark != " "), marker: NSRange(location: sym.location, length: body.location - sym.location), content: body,
                        indent: indentWidth(Substring(ns.substring(with: group(m, 1)))))
        }
        if let m = bulletRx.firstMatch(in: line, range: full) {
            let sym = group(m, 2), body = group(m, 4)
            return make(.bullet, marker: NSRange(location: sym.location, length: body.location - sym.location), content: body,
                        indent: indentWidth(Substring(ns.substring(with: group(m, 1)))))
        }
        if let m = orderedRx.firstMatch(in: line, range: full) {
            let num = group(m, 2), body = group(m, 5)
            return make(.ordered(Int(ns.substring(with: num)) ?? 1), marker: NSRange(location: num.location, length: body.location - num.location), content: body,
                        indent: indentWidth(Substring(ns.substring(with: group(m, 1)))))
        }
        if let m = quoteRx.firstMatch(in: line, range: full) {
            return make(.quote, marker: group(m, 2), content: group(m, 3), indent: group(m, 1).length)
        }
        if let m = imageRx.firstMatch(in: line, range: full) {
            return make(.image(alt: ns.substring(with: group(m, 1)), path: ns.substring(with: group(m, 2))), marker: full, content: empty)
        }
        return make(.paragraph, marker: empty, content: full)
    }

    // MARK: 行内

    private static func isSpace(_ c: unichar) -> Bool { c == 32 || c == 9 || c == 10 || c == 13 || c == 0x3000 || c == 0xA0 }
    private static func isASCIIAlnum(_ c: unichar) -> Bool { (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) }
    private static func isLetterOrDigit(_ c: unichar) -> Bool {
        guard let s = Unicode.Scalar(c) else { return false }
        return CharacterSet.alphanumerics.contains(s)
    }

    /// 在 [lo, hi) 里找行内格式。结果互相只会并列或嵌套，不会交叉
    static func inline(_ u: [unichar], lo: Int, hi: Int) -> [MDSpan] {
        guard hi > lo else { return [] }
        let n = hi - lo
        var masked = [Bool](repeating: false, count: n)
        var spans: [MDSpan] = []
        func at(_ i: Int) -> unichar { u[i] }
        func isMasked(_ i: Int) -> Bool { masked[i - lo] }
        func mask(_ r: Range<Int>) { for i in r { masked[i - lo] = true } }
        func crosses(_ r: NSRange) -> Bool {
            let a = r.location, b = r.location + r.length
            return spans.contains { s in
                let c = s.range.location, d = c + s.range.length
                return (a < c && c < b && b < d) || (c < a && a < d && d < b)
            }
        }
        func add(_ kind: MDInlineKind, _ range: Range<Int>, content: Range<Int>, markers: [Range<Int>]) {
            func ns(_ r: Range<Int>) -> NSRange { NSRange(location: r.lowerBound, length: r.count) }
            spans.append(MDSpan(kind: kind, range: ns(range), content: ns(content), markers: markers.map(ns)))
        }

        // 0. 反斜杠转义：被转义的符号不参与配对
        var i = lo
        while i < hi - 1 {
            if at(i) == 0x5C, at(i + 1) < 128, !isASCIIAlnum(at(i + 1)), at(i + 1) != 32 { masked[i + 1 - lo] = true; i += 2 } else { i += 1 }
        }

        // 1. 行内代码：同样长度的反引号配对，里面的内容原样
        i = lo
        while i < hi {
            guard at(i) == 0x60, !isMasked(i) else { i += 1; continue }
            var r = i
            while r < hi, at(r) == 0x60, !isMasked(r) { r += 1 }
            let run = r - i
            var j = r, found: Int?
            while j < hi {
                if at(j) == 0x60, !isMasked(j) {
                    var e = j
                    while e < hi, at(e) == 0x60 { e += 1 }
                    if e - j == run { found = j; break }
                    j = e
                } else { j += 1 }
            }
            if let j = found, j > r {
                add(.code, i..<(j + run), content: r..<j, markers: [i..<r, j..<(j + run)])
                mask(i..<(j + run))
                i = j + run
            } else { i = r }
        }

        // 2. 链接 [文字](网址)
        i = lo
        while i < hi {
            guard at(i) == 0x5B, !isMasked(i) else { i += 1; continue }
            var depth = 0, j = i
            while j < hi {
                if isMasked(j) { j += 1; continue }
                if at(j) == 0x5B { depth += 1 } else if at(j) == 0x5D { depth -= 1; if depth == 0 { break } }
                j += 1
            }
            guard j < hi - 1, depth == 0, at(j + 1) == 0x28, j > i + 1 else { i += 1; continue }
            var k = j + 2
            while k < hi, at(k) != 0x29, !isSpace(at(k)) { k += 1 }
            guard k < hi, at(k) == 0x29, k > j + 2 else { i += 1; continue }
            let url = String(utf16CodeUnits: Array(u[(j + 2)..<k]), count: k - j - 2)
            let range = NSRange(location: i, length: k + 1 - i)
            if crosses(range) { i += 1; continue }
            add(.link(url: url), i..<(k + 1), content: (i + 1)..<j, markers: [i..<(i + 1), j..<(k + 1)])
            mask(j..<(k + 1)); mask(i..<(i + 1))
            i = k + 1
        }

        // 3. 裸网址
        let chunk = String(utf16CodeUnits: Array(u[lo..<hi]), count: n)
        let chunkNS = chunk as NSString
        for m in autolinkRx.matches(in: chunk, range: NSRange(location: 0, length: chunkNS.length)) {
            var r = m.range
            while r.length > 0, let last = Unicode.Scalar(chunkNS.character(at: r.location + r.length - 1)), ".,;:!?".unicodeScalars.contains(last) { r.length -= 1 }
            guard r.length > 8 else { continue }
            let abs = NSRange(location: r.location + lo, length: r.length)
            let overlapsLink = spans.contains { s in
                if case .link = s.kind { return NSIntersectionRange(s.range, abs).length > 0 }
                return false
            }
            guard !overlapsLink, !(abs.location..<(abs.location + abs.length)).contains(where: { isMasked($0) }) else { continue }
            add(.autolink(url: chunkNS.substring(with: r)), abs.location..<(abs.location + abs.length), content: abs.location..<(abs.location + abs.length), markers: [])
            mask(abs.location..<(abs.location + abs.length))
        }

        // 4. 强调：粗体 ** __，删除线 ~~，斜体 * _
        func emphasis(char c: unichar, len: Int, kind: MDInlineKind) {
            var i = lo
            while i < hi {
                guard at(i) == c, !isMasked(i) else { i += 1; continue }
                var r = i
                while r < hi, at(r) == c, !isMasked(r) { r += 1 }
                let run = r - i
                guard len == 1 ? run == 1 : run >= len, r < hi else { i = r; continue }
                // 能不能做开头
                let next = at(r), prev: unichar? = i > lo ? at(i - 1) : nil
                var canOpen = !isSpace(next)
                if canOpen, c == 0x2A || c == 0x5F, let p = prev, isASCIIAlnum(p), isASCIIAlnum(next) { canOpen = false }
                if canOpen, c == 0x5F, let p = prev, isLetterOrDigit(p) { canOpen = false }
                guard canOpen else { i = r; continue }
                // 往后找最近的合格结尾
                var k = r, matched: (Int, Int)?
                while k < hi {
                    guard at(k) == c, !isMasked(k) else { k += 1; continue }
                    var e = k
                    while e < hi, at(e) == c, !isMasked(e) { e += 1 }
                    let crun = e - k
                    let okLen = len == 1 ? crun == 1 : crun >= len
                    if okLen, k > r, !isSpace(at(k - 1)) {
                        let after: unichar? = e < hi ? at(e) : nil
                        var canClose = true
                        if c == 0x2A || c == 0x5F, let a = after, isASCIIAlnum(at(k - 1)), isASCIIAlnum(a) { canClose = false }
                        if c == 0x5F, let a = after, isLetterOrDigit(a) { canClose = false }
                        if canClose { matched = (e - len, e); break }
                    }
                    k = e
                }
                if let (cs, ce) = matched {
                    let range = NSRange(location: i, length: ce - i)
                    if !crosses(range), cs > i + len {
                        add(kind, i..<ce, content: (i + len)..<cs, markers: [i..<(i + len), cs..<ce])
                        mask(i..<(i + len)); mask(cs..<ce)
                        i = i + len
                        continue
                    }
                }
                i = r
            }
        }
        emphasis(char: 0x2A, len: 2, kind: .bold)
        emphasis(char: 0x5F, len: 2, kind: .bold)
        emphasis(char: 0x7E, len: 2, kind: .strike)
        emphasis(char: 0x2A, len: 1, kind: .italic)
        emphasis(char: 0x5F, len: 1, kind: .italic)

        return spans.sorted { $0.range.location != $1.range.location ? $0.range.location < $1.range.location : $0.range.length > $1.range.length }
    }
}
