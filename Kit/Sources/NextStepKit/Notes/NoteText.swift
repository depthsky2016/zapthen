import Foundation

// 0.21.0 卡 21：笔记正文的纯文本辅助。标题 = 第一行去掉格式符号；摘要 = 标题之后的第一段文字。

public enum NoteText {
    /// 去掉一行里的 Markdown 符号后的纯文字（粗体 / 斜体 / 删除线 / 代码的符号去掉，链接只留文字，整行图片留说明或「图片」）
    static func plain(line: MDLine, doc: MDDoc, in ns: NSString) -> String {
        switch line.kind {
        case .blank, .fence, .rule: return ""
        case .image(let alt, _): return alt.trimmingCharacters(in: .whitespaces).isEmpty ? L("图片") : alt
        case .code: return ns.substring(with: line.range).trimmingCharacters(in: .whitespaces)
        default: break
        }
        let lo = line.content.location, hi = lo + line.content.length
        var drop = [NSRange]()
        for s in doc.spans where s.range.location >= lo && s.range.location + s.range.length <= hi {
            switch s.kind {
            case .link(let url) where url.isEmpty: break
            default: drop += s.markers
            }
        }
        drop.sort { $0.location < $1.location }
        var out = "", pos = lo
        for r in drop where r.location >= pos {
            out += ns.substring(with: NSRange(location: pos, length: r.location - pos))
            pos = r.location + r.length
        }
        if pos < hi { out += ns.substring(with: NSRange(location: pos, length: hi - pos)) }
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// 列表里显示的标题：第一行有字的内容，去掉 `#`、列表符号、粗体符号等；整篇没有字时返回空串（界面显示「新笔记」）
    public static func title(_ text: String, limit: Int = 80) -> String {
        let (title, _) = titleAndSummary(text, limit: limit)
        return title
    }

    /// 标题之后第一段有字的内容（最多两行并成一行），列表第二行的摘要
    public static func summary(_ text: String, limit: Int = 80) -> String {
        titleAndSummary(text, limit: limit).summary
    }

    public static func titleAndSummary(_ text: String, limit: Int = 80) -> (title: String, summary: String) {
        let head = text.count > 4000 ? String(text.prefix(4000)) : text
        let ns = head as NSString
        let doc = MarkdownScan.scan(head)
        var title: String?
        var rest: [String] = []
        for l in doc.lines {
            let p = plain(line: l, doc: doc, in: ns).replacingOccurrences(of: "\t", with: " ")
            guard !p.isEmpty else { continue }
            if title == nil { title = p } else { rest.append(p); if rest.count >= 2 { break } }
        }
        func clip(_ s: String) -> String { s.count > limit ? String(s.prefix(limit)) + "…" : s }
        return (clip(title ?? ""), clip(rest.joined(separator: " ")))
    }

    /// 字数（不含空白与换行），页脚显示用
    public static func charCount(_ text: String) -> Int { text.reduce(0) { $0 + ($1.isWhitespace ? 0 : 1) } }
}
