import Foundation
import AppKit

// 0.21.0 卡 21：粘贴富文本 → Markdown。网页、Word、备忘录、飞书复制出来的内容带 HTML / RTF，转成笔记里的 Markdown；
// 只保留决策文档里那一档格式（标题、粗体、斜体、删除线、行内代码、链接、列表、待办、引用、代码块、图片链接），其余样式丢掉只留文字。
// 没有这些语义的 HTML（比如代码编辑器复制出来的带颜色的一行行文字）返回 nil，调用方按纯文本原样粘贴。

public enum RichPaste {
    /// 优先 HTML，其次 RTF；都转不出格式就返回 nil（调用方原样粘贴纯文本）
    @MainActor
    public static func markdown(html: String?, rtf: Data?) -> String? {
        if let html, let md = markdown(fromHTML: html) { return md }
        if let rtf, let md = markdown(fromRTF: rtf) { return md }
        return nil
    }

    // MARK: HTML

    private static let semantic = try! NSRegularExpression(
        pattern: #"<(?:h[1-6]|ul|ol|li|blockquote|pre|b|strong|i|em|del|s|strike|code|table|a\s[^>]*href|img\s)\b|font-weight\s*:\s*(?:bold|[6-9]00)|font-style\s*:\s*italic|line-through"#, options: .caseInsensitive)

    public static func markdown(fromHTML html: String) -> String? {
        let range = NSRange(location: 0, length: (html as NSString).length)
        guard semantic.firstMatch(in: html, range: range) != nil else { return nil }
        var conv = HTMLToMarkdown()
        let md = conv.convert(html)
        return md.isEmpty ? nil : md
    }

    // MARK: RTF

    @MainActor
    public static func markdown(fromRTF data: Data) -> String? {
        guard let attr = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) else { return nil }
        return markdown(from: attr)
    }

    /// 带样式的字符串 → Markdown；没有任何格式（转出来和纯文字一样）返回 nil
    public static func markdown(from attr: NSAttributedString) -> String? {
        let ns = attr.string as NSString
        var lines: [String] = []
        var pos = 0
        var any = false
        while pos < ns.length {
            let pr = ns.paragraphRange(for: NSRange(location: pos, length: 0))
            var contentEnd = pr.location + pr.length
            while contentEnd > pr.location, [10, 13].contains(ns.character(at: contentEnd - 1)) { contentEnd -= 1 }
            let r = NSRange(location: pr.location, length: contentEnd - pr.location)
            var line = renderRuns(attr, r, any: &any)
            // 列表符号：RTF 里是 `\t•\t` / `\t1.\t` 这样的文字
            if let m = try? NSRegularExpression(pattern: #"^[ \t]*([•◦▪‣–-]|\d{1,3}[.)])[ \t]+"#).firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) {
                let sym = (line as NSString).substring(with: m.range(at: 1))
                let rest = (line as NSString).substring(from: m.range.location + m.range.length)
                line = (sym.first?.isNumber == true ? sym : "-") + " " + rest
                if sym.first?.isNumber != true { line = "- " + rest }
                any = true
            }
            lines.append(line)
            pos = pr.location + pr.length
        }
        guard any else { return nil }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private struct RunMarks: Equatable { var bold = false, italic = false, strike = false, code = false, link: String? }

    private static func renderRuns(_ attr: NSAttributedString, _ r: NSRange, any: inout Bool) -> String {
        var runs: [(String, RunMarks)] = []
        attr.enumerateAttributes(in: r, options: []) { attrs, range, _ in
            var m = RunMarks()
            if let f = attrs[.font] as? NSFont {
                let t = NSFontManager.shared.traits(of: f)
                m.bold = t.contains(.boldFontMask) || f.fontDescriptor.symbolicTraits.contains(.bold)
                m.italic = t.contains(.italicFontMask) || f.fontDescriptor.symbolicTraits.contains(.italic)
                m.code = f.isFixedPitch
            }
            if let o = attrs[.obliqueness] as? Double, o > 0 { m.italic = true }
            if let s = attrs[.strikethroughStyle] as? Int, s != 0 { m.strike = true }
            if let l = attrs[.link] { m.link = (l as? URL)?.absoluteString ?? (l as? String) }
            runs.append((attr.attributedSubstring(from: range).string, m))
        }
        // 相邻同样式的并成一段，免得出现 `**a****b**`
        var merged: [(String, RunMarks)] = []
        for run in runs {
            if let last = merged.last, last.1 == run.1 { merged[merged.count - 1].0 += run.0 } else { merged.append(run) }
        }
        var out = ""
        for (text, m) in merged {
            if text.trimmingCharacters(in: .whitespaces).isEmpty { out += text; continue }
            let lead = String(text.prefix { $0 == " " || $0 == "\t" })
            let trail = String(text.reversed().prefix { $0 == " " || $0 == "\t" }.reversed())
            var core = String(text.dropFirst(lead.count).dropLast(trail.count))
            if m.code { core = "`" + core + "`" }
            else {
                if m.bold { core = "**" + core + "**"; any = true }
                if m.italic { core = "*" + core + "*"; any = true }
                if m.strike { core = "~~" + core + "~~"; any = true }
            }
            if m.code { any = true }
            if let l = m.link, l.lowercased().hasPrefix("http") || l.lowercased().hasPrefix("mailto:") { core = "[\(core)](\(l))"; any = true }
            out += lead + core + trail
        }
        return out
    }
}

// MARK: - HTML → Markdown 转换器

struct HTMLToMarkdown {
    private var out = ""
    private var quoteDepth = 0
    private var lists: [(ordered: Bool, n: Int)] = []
    private var pre = 0
    private var skipUntil: String?
    private var nextID = 0
    private var pending: [(id: Int, mark: String)] = []
    private var flushed: Set<Int> = []
    private struct Frame { var tag: String; var id: Int?; var mark: String?; var href: String?; var startIndex: Int = 0 }
    private var stack: [Frame] = []

    private static let tagRx = try! NSRegularExpression(pattern: #"<!--[\s\S]*?-->|<(/?)([a-zA-Z][a-zA-Z0-9-]*)((?:[^>"']|"[^"]*"|'[^']*')*)>"#)
    private static let attrRx = try! NSRegularExpression(pattern: #"([a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*(?:=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+)))?"#)
    private static let skipTags: Set<String> = ["head", "style", "script", "title", "template", "noscript"]
    private static let blockTags: Set<String> = ["p", "div", "section", "article", "header", "footer", "main", "aside", "figure", "figcaption", "table", "tr", "dl", "dt", "dd", "form"]

    mutating func convert(_ html: String) -> String {
        let ns = html as NSString
        var pos = 0
        for m in Self.tagRx.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            if m.range.location > pos { text(ns.substring(with: NSRange(location: pos, length: m.range.location - pos))) }
            pos = m.range.location + m.range.length
            guard m.range(at: 2).location != NSNotFound else { continue }       // 注释
            let closing = ns.substring(with: m.range(at: 1)) == "/"
            let tag = ns.substring(with: m.range(at: 2)).lowercased()
            let attrs = parseAttrs(ns.substring(with: m.range(at: 3)))
            if let until = skipUntil { if closing && tag == until { skipUntil = nil }; continue }
            if !closing, Self.skipTags.contains(tag) { skipUntil = tag; continue }
            if closing { end(tag) } else { start(tag, attrs, selfClosed: ns.substring(with: m.range(at: 3)).hasSuffix("/")) }
        }
        if pos < ns.length { text(ns.substring(from: pos)) }
        while pre > 0 { pre -= 1; breakLine(); out += "```\n" }
        return finish(out)
    }

    private func parseAttrs(_ s: String) -> [String: String] {
        var d: [String: String] = [:]
        let ns = s as NSString
        for m in Self.attrRx.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            let k = ns.substring(with: m.range(at: 1)).lowercased()
            for g in 2...4 where m.range(at: g).location != NSNotFound { d[k] = Self.decode(ns.substring(with: m.range(at: g))); break }
            if d[k] == nil { d[k] = "" }
        }
        return d
    }

    private func finish(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "[ \t]+\n", with: "\n", options: .regularExpression)
        t = t.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: 换行与前缀

    private var atLineStart: Bool { out.isEmpty || out.hasSuffix("\n") }

    private mutating func breakLine() {
        flushNothing()
        if !out.isEmpty, !out.hasSuffix("\n") { out += "\n" }
    }

    private mutating func blankLine() {
        breakLine()
        if !out.isEmpty, !out.hasSuffix("\n\n") { out += "\n" }
    }

    private mutating func flushNothing() { pending.removeAll() }

    private mutating func prefixIfNeeded() {
        if atLineStart, quoteDepth > 0, pre == 0 { out += String(repeating: "> ", count: quoteDepth) }
    }

    // MARK: 标签

    private mutating func start(_ tag: String, _ a: [String: String], selfClosed: Bool) {
        let style = (a["style"] ?? "").lowercased().replacingOccurrences(of: " ", with: "")
        switch tag {
        case "br":
            out += pre > 0 ? "\n" : "\n"
        case "hr":
            blankLine(); prefixIfNeeded(); out += "---\n\n"
        case "h1", "h2", "h3", "h4", "h5", "h6":
            blankLine(); prefixIfNeeded()
            out += String(repeating: "#", count: Int(String(tag.last!))!) + " "
            stack.append(Frame(tag: tag))
        case "p", "div", "section", "article", "header", "footer", "main", "aside", "figure", "figcaption", "dl", "dt", "dd", "form":
            if lists.isEmpty { (tag == "p" ? blankLine() : breakLine()) } else { breakLineKeepList(tag) }
            stack.append(Frame(tag: tag))
        case "table": blankLine(); stack.append(Frame(tag: tag))
        case "tr": breakLine(); stack.append(Frame(tag: tag))
        case "td", "th":
            if !atLineStart, !out.hasSuffix(" ") { out += " | " }
            stack.append(Frame(tag: tag))
        case "ul", "ol":
            if lists.isEmpty { blankLine() } else { breakLine() }
            lists.append((tag == "ol", 0))
            stack.append(Frame(tag: tag))
        case "li":
            breakLine()
            prefixIfNeeded()
            let depth = max(lists.count - 1, 0)
            out += String(repeating: "  ", count: depth)
            if lists.isEmpty { lists.append((false, 0)) }
            var top = lists[lists.count - 1]
            top.n += 1
            lists[lists.count - 1] = top
            out += top.ordered ? "\(top.n). " : "- "
            stack.append(Frame(tag: tag))
        case "input":
            if (a["type"] ?? "").lowercased() == "checkbox", out.hasSuffix("- ") {
                out += a["checked"] != nil ? "[x] " : "[ ] "
            }
        case "blockquote":
            blankLine(); quoteDepth += 1
            stack.append(Frame(tag: tag))
        case "pre":
            blankLine(); prefixIfNeeded(); out += "```\n"; pre += 1
            stack.append(Frame(tag: tag))
        case "img":
            if let src = a["src"], src.lowercased().hasPrefix("http") {
                prefixIfNeeded()
                out += "![\(Self.escapeAlt(a["alt"] ?? ""))](\(src))"
            }
        case "a":
            let href = a["href"] ?? ""
            let ok = href.lowercased().hasPrefix("http") || href.lowercased().hasPrefix("mailto:")
            if ok { let id = push("["); stack.append(Frame(tag: tag, id: id, mark: "[", href: href)) } else { stack.append(Frame(tag: tag)) }
        case "b", "strong", "i", "em", "del", "s", "strike", "code", "span", "font", "u", "mark", "sub", "sup":
            var mark: String?
            let bold = style.contains("font-weight:bold") || style.range(of: #"font-weight:[6-9]00"#, options: .regularExpression) != nil
            let normalWeight = style.contains("font-weight:normal") || style.contains("font-weight:400")
            switch tag {
            case "b", "strong": mark = normalWeight ? nil : "**"
            case "i", "em": mark = style.contains("font-style:normal") ? nil : "*"
            case "del", "s", "strike": mark = "~~"
            case "code": mark = pre > 0 ? nil : "`"
            default:
                if bold { mark = "**" } else if style.contains("font-style:italic") { mark = "*" } else if style.contains("line-through") { mark = "~~" }
            }
            if let mark { let id = push(mark); stack.append(Frame(tag: tag, id: id, mark: mark)) } else { stack.append(Frame(tag: tag)) }
        default:
            if !selfClosed { stack.append(Frame(tag: tag)) }
        }
    }

    private mutating func breakLineKeepList(_ tag: String) {
        // 列表项里的 <p>：不另起空行，接着上一行写
        if tag != "p", !atLineStart, !(out.hasSuffix(" ")) { out += " " }
    }

    private mutating func push(_ mark: String) -> Int {
        nextID += 1
        pending.append((nextID, mark))
        return nextID
    }

    private mutating func end(_ tag: String) {
        guard let idx = stack.lastIndex(where: { $0.tag == tag }) else {
            if tag == "br" { out += "\n" }
            return
        }
        // 把没正常关闭的内层元素一起收掉
        while stack.count > idx + 1 { let f = stack.removeLast(); close(f) }
        let f = stack.removeLast()
        close(f)
    }

    private mutating func close(_ f: Frame) {
        if let id = f.id, let mark = f.mark {
            if let pi = pending.firstIndex(where: { $0.id == id }) { pending.remove(at: pi); return }       // 里面没有字：丢掉
            guard flushed.contains(id) else { return }
            var trailing = ""
            while let last = out.last, last == " " || last == "\t" { trailing.insert(last, at: trailing.startIndex); out.removeLast() }
            if mark == "[", let href = f.href {
                let startsAt = out.index(out.startIndex, offsetBy: min(f.startIndex, out.count))
                let label = String(out[startsAt...])
                if label == "[" + href || label == "[" + Self.escapeText(href) {
                    out.removeSubrange(startsAt...); out += href
                } else { out += "](\(href))" }
            } else { out += mark }
            out += trailing
            return
        }
        switch f.tag {
        case "h1", "h2", "h3", "h4", "h5", "h6": blankLine()
        case "p": if lists.isEmpty { blankLine() } else { breakLine() }
        case "div", "section", "article", "header", "footer", "main", "aside", "figure", "figcaption", "dl", "dt", "dd", "form", "tr": breakLine()
        case "table": blankLine()
        case "ul", "ol": if !lists.isEmpty { lists.removeLast() }; if lists.isEmpty { blankLine() } else { breakLine() }
        case "li": breakLine()
        case "blockquote": quoteDepth = max(quoteDepth - 1, 0); blankLine()
        case "pre": pre = max(pre - 1, 0); breakLine(); prefixIfNeeded(); out += "```\n\n"
        default: break
        }
    }

    // MARK: 文字

    private mutating func text(_ raw: String) {
        if skipUntil != nil { return }
        var t = Self.decode(raw)
        if pre > 0 {
            guard !t.isEmpty else { return }
            t = t.replacingOccurrences(of: "\r\n", with: "\n")
            for (i, line) in t.components(separatedBy: "\n").enumerated() {
                if i > 0 { out += "\n" }
                prefixIfNeeded()
                out += line
            }
            return
        }
        t = t.replacingOccurrences(of: "[ \t\r\n\u{00A0}]+", with: " ", options: .regularExpression)
        if atLineStart || out.hasSuffix(" ") || (pending.isEmpty && out.hasSuffix("- ")) { while t.hasPrefix(" ") { t.removeFirst() } }
        guard !t.isEmpty else { return }
        // 开着的符号等第一个字出来才写；前导空格写在符号外面
        let lead = String(t.prefix { $0 == " " })
        if !lead.isEmpty { out += lead; t.removeFirst(lead.count) }
        guard !t.isEmpty else { return }
        prefixIfNeeded()
        for p in pending {
            flushed.insert(p.id)
            out += p.mark
            if let fi = stack.lastIndex(where: { $0.id == p.id }) { stack[fi].startIndex = out.count - p.mark.count }
        }
        pending.removeAll()
        out += Self.escapeText(t)
    }

    static func escapeText(_ s: String) -> String {
        var o = ""
        let chars = Array(s)
        for (i, c) in chars.enumerated() {
            switch c {
            case "*", "`": o += "\\" + String(c)
            case "_":
                let prevAlnum = i > 0 && chars[i - 1].isASCII && (chars[i - 1].isLetter || chars[i - 1].isNumber)
                let nextAlnum = i + 1 < chars.count && chars[i + 1].isASCII && (chars[i + 1].isLetter || chars[i + 1].isNumber)
                o += (prevAlnum && nextAlnum) ? "_" : "\\_"
            case "~": o += (i + 1 < chars.count && chars[i + 1] == "~") || (i > 0 && chars[i - 1] == "~") ? "\\~" : "~"
            default: o.append(c)
            }
        }
        return o
    }

    static func escapeAlt(_ s: String) -> String { s.replacingOccurrences(of: "]", with: "\\]").replacingOccurrences(of: "[", with: "\\[") }

    private static let named: [String: String] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "ndash": "–", "mdash": "—",
                                                  "hellip": "…", "copy": "©", "reg": "®", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "bull": "•", "middot": "·", "yen": "¥", "times": "×"]
    private static let entityRx = try! NSRegularExpression(pattern: #"&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);"#)

    static func decode(_ s: String) -> String {
        guard s.contains("&") else { return s }
        let ns = s as NSString
        var out = "", pos = 0
        for m in entityRx.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: pos, length: m.range.location - pos))
            pos = m.range.location + m.range.length
            let body = ns.substring(with: m.range(at: 1))
            if body.hasPrefix("#x"), let v = UInt32(body.dropFirst(2), radix: 16), let u = Unicode.Scalar(v) { out.unicodeScalars.append(u) }
            else if body.hasPrefix("#"), let v = UInt32(body.dropFirst()), let u = Unicode.Scalar(v) { out.unicodeScalars.append(u) }
            else if let r = named[body] { out += r }
            else { out += ns.substring(with: m.range) }
        }
        out += ns.substring(from: pos)
        return out
    }
}
