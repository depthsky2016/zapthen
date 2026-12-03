import Foundation

// 0.21.0 卡 21：Markdown → HTML。「复制」时和纯 Markdown 一起写进剪贴板，贴进微信 / 飞书 / 邮件保留格式。
// 只覆盖决策文档里那一档格式；本地图片（attachments/…）带不出去，复制时只留说明文字。

public enum MarkdownHTML {
    public static func escape(_ s: String) -> String {
        var o = ""
        o.reserveCapacity(s.count)
        for c in s {
            switch c {
            case "&": o += "&amp;"
            case "<": o += "&lt;"
            case ">": o += "&gt;"
            case "\"": o += "&quot;"
            default: o.append(c)
            }
        }
        return o
    }

    private static func safeURL(_ u: String) -> String? {
        let l = u.lowercased()
        return (l.hasPrefix("http://") || l.hasPrefix("https://") || l.hasPrefix("mailto:")) ? u : nil
    }

    /// 带 `<meta charset>` 的完整片段，直接写进 `public.html`
    public static func fragment(_ md: String) -> String {
        "<meta charset='utf-8'>" + render(md)
    }

    public static func render(_ md: String) -> String {
        let ns = md as NSString
        let doc = MarkdownScan.scan(md)
        var out = ""
        var para: [String] = []
        var quote: [String] = []
        var codeLines: [String] = []
        var listStack: [(indent: Int, ordered: Bool)] = []
        var inCode = false

        func inlineHTML(_ line: MDLine) -> String {
            let lo = line.content.location, hi = lo + line.content.length
            return renderInline(ns, lo: lo, hi: hi, spans: doc.spans.filter { $0.range.location >= lo && $0.range.location + $0.range.length <= hi })
        }
        func flushPara() {
            if !para.isEmpty { out += "<p>" + para.joined(separator: "<br>") + "</p>"; para = [] }
        }
        func flushQuote() {
            if !quote.isEmpty { out += "<blockquote><p>" + quote.joined(separator: "<br>") + "</p></blockquote>"; quote = [] }
        }
        func closeLists(to indent: Int?) {
            while let top = listStack.last, indent == nil || top.indent > indent! {
                out += "</li></\(top.ordered ? "ol" : "ul")>"
                listStack.removeLast()
            }
        }
        func openItem(_ line: MDLine, ordered: Bool, body: String) {
            closeLists(to: line.indent)
            if let top = listStack.last, top.indent == line.indent {
                if top.ordered == ordered { out += "</li>" }
                else {
                    out += "</li></\(top.ordered ? "ol" : "ul")>"; listStack.removeLast()
                    out += "<\(ordered ? "ol" : "ul")>"; listStack.append((line.indent, ordered))
                }
            } else {
                out += "<\(ordered ? "ol" : "ul")>"; listStack.append((line.indent, ordered))
            }
            out += "<li>" + body
        }

        for line in doc.lines {
            if inCode {
                if case .fence = line.kind { out += "<pre><code>" + escape(codeLines.joined(separator: "\n")) + "</code></pre>"; codeLines = []; inCode = false }
                else { codeLines.append(ns.substring(with: line.range)) }
                continue
            }
            switch line.kind {
            case .fence:
                flushPara(); flushQuote(); closeLists(to: nil)
                inCode = true
            case .code: break
            case .blank:
                flushPara(); flushQuote(); closeLists(to: nil)
            case .heading(let n):
                flushPara(); flushQuote(); closeLists(to: nil)
                out += "<h\(n)>" + inlineHTML(line) + "</h\(n)>"
            case .rule:
                flushPara(); flushQuote(); closeLists(to: nil)
                out += "<hr>"
            case .image(let alt, let path):
                flushPara(); flushQuote(); closeLists(to: nil)
                if safeURL(path) != nil { out += "<p><img src=\"\(escape(path))\" alt=\"\(escape(alt))\"></p>" }
                else if !alt.isEmpty { out += "<p>\(escape(alt))</p>" }
            case .quote:
                flushPara(); closeLists(to: nil)
                quote.append(inlineHTML(line))
            case .bullet:
                flushPara(); flushQuote()
                openItem(line, ordered: false, body: inlineHTML(line))
            case .ordered:
                flushPara(); flushQuote()
                openItem(line, ordered: true, body: inlineHTML(line))
            case .todo(let done):
                flushPara(); flushQuote()
                openItem(line, ordered: false, body: "<input type=\"checkbox\" disabled\(done ? " checked" : "")> " + inlineHTML(line))
            case .paragraph:
                flushQuote(); closeLists(to: nil)
                para.append(inlineHTML(line))
            }
        }
        if inCode { out += "<pre><code>" + escape(codeLines.joined(separator: "\n")) + "</code></pre>" }
        flushPara(); flushQuote(); closeLists(to: nil)
        return out
    }

    /// 把 [lo, hi) 里的文字按 spans（只并列或嵌套）输出成 HTML：符号不输出，文字转义
    static func renderInline(_ ns: NSString, lo: Int, hi: Int, spans: [MDSpan]) -> String {
        var events: [(pos: Int, order: Int, text: String)] = []   // order: 0 = 关闭先于打开
        var skip = [NSRange]()
        for s in spans {
            let a = s.range.location, b = a + s.range.length
            var open = "", close = ""
            switch s.kind {
            case .bold: open = "<strong>"; close = "</strong>"
            case .italic: open = "<em>"; close = "</em>"
            case .strike: open = "<del>"; close = "</del>"
            case .code: open = "<code>"; close = "</code>"
            case .link(let url), .autolink(let url):
                if let u = safeURL(url) { open = "<a href=\"\(escape(u))\">"; close = "</a>" }
            }
            events.append((a, 1, open)); events.append((b, 0, close))
            skip += s.markers
        }
        events.sort { $0.pos != $1.pos ? $0.pos < $1.pos : ($0.order != $1.order ? $0.order < $1.order : false) }
        let skipped = { (i: Int) -> Bool in skip.contains { NSLocationInRange(i, $0) } }
        var codeRanges = [NSRange]()
        for s in spans { if case .code = s.kind { codeRanges.append(s.range) } }
        var out = "", pos = lo, ei = 0
        func emitText(upTo end: Int) {
            guard end > pos else { return }
            var units = [unichar]()
            var i = pos
            while i < end {
                if !skipped(i) {
                    let c = ns.character(at: i)
                    let escapes = c == 0x5C && i + 1 < end && ns.character(at: i + 1) < 128 && ns.character(at: i + 1) != 32
                        && !(ns.character(at: i + 1) >= 48 && ns.character(at: i + 1) <= 57) && !((ns.character(at: i + 1) | 32) >= 97 && (ns.character(at: i + 1) | 32) <= 122)
                        && !codeRanges.contains { NSLocationInRange(i, $0) }
                    if !escapes { units.append(c) }
                }
                i += 1
            }
            out += escape(String(utf16CodeUnits: units, count: units.count))
            pos = end
        }
        while ei < events.count {
            let e = events[ei]
            emitText(upTo: min(max(e.pos, pos), hi))
            pos = max(pos, e.pos)
            out += e.text
            ei += 1
        }
        emitText(upTo: hi)
        return out
    }
}
