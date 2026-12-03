import Foundation

// 0.21.0 卡 21：编辑器里的格式操作，全是 (正文, 选区) → (正文, 选区) 的纯函数，单测直接调；界面层只负责把结果写回文本框。

public enum NoteFormat: String, Sendable, CaseIterable {
    case heading, bold, italic, strike, code, codeBlock = "code_block", link, bullet, ordered, todo, quote, image
    case pasteRich = "paste_rich", todoCheck = "todo_check"
}

public struct NoteEditResult: Equatable {
    public var text: String
    public var selection: NSRange
}

public enum NoteEdit {
    private static func lineRange(_ ns: NSString, _ sel: NSRange) -> NSRange { ns.lineRange(for: sel) }

    /// 粗体 / 斜体 / 删除线 / 行内代码：选中文字两侧加符号；已经加过就去掉；没选字就放一对符号、光标停在中间
    public static func toggleWrap(_ text: String, selection sel: NSRange, marker: String) -> NoteEditResult {
        let ns = text as NSString
        let m = (marker as NSString).length
        let s = NSRange(location: min(sel.location, ns.length), length: min(sel.length, ns.length - min(sel.location, ns.length)))
        // 选区本身带着符号：**字**
        if s.length >= 2 * m {
            let inner = ns.substring(with: s)
            if inner.hasPrefix(marker), inner.hasSuffix(marker) {
                let body = (inner as NSString).substring(with: NSRange(location: m, length: (inner as NSString).length - 2 * m))
                let out = ns.replacingCharacters(in: s, with: body)
                return NoteEditResult(text: out, selection: NSRange(location: s.location, length: (body as NSString).length))
            }
        }
        // 符号在选区外侧：**[字]**
        if s.location >= m, s.location + s.length + m <= ns.length,
           ns.substring(with: NSRange(location: s.location - m, length: m)) == marker,
           ns.substring(with: NSRange(location: s.location + s.length, length: m)) == marker {
            var out = ns.replacingCharacters(in: NSRange(location: s.location + s.length, length: m), with: "") as NSString
            out = out.replacingCharacters(in: NSRange(location: s.location - m, length: m), with: "") as NSString
            return NoteEditResult(text: out as String, selection: NSRange(location: s.location - m, length: s.length))
        }
        let body = ns.substring(with: s)
        let out = ns.replacingCharacters(in: s, with: marker + body + marker)
        return NoteEditResult(text: out, selection: NSRange(location: s.location + m, length: s.length))
    }

    /// 链接：选中的文字变成 `[文字](网址)`；剪贴板里是网址就直接填上，否则把「网址」二字选中等着改
    public static func link(_ text: String, selection sel: NSRange, url: String?) -> NoteEditResult {
        let ns = text as NSString
        let body = ns.substring(with: sel)
        let label = body.isEmpty ? "" : body
        let target = url ?? L("网址")
        let out = ns.replacingCharacters(in: sel, with: "[\(label)](\(target))")
        let tStart = sel.location + 1 + (label as NSString).length + 2
        if body.isEmpty { return NoteEditResult(text: out, selection: NSRange(location: sel.location + 1, length: 0)) }
        return NoteEditResult(text: out, selection: url == nil ? NSRange(location: tStart, length: (target as NSString).length) : NSRange(location: tStart + (target as NSString).length + 1, length: 0))
    }

    public enum LineStyle: Equatable { case heading(Int), bullet, ordered, todo, quote }

    /// 选区覆盖的每一行加（或去掉）行首符号。全部已经是这种行 → 去掉；否则统一换成这种
    public static func setLineStyle(_ text: String, selection sel: NSRange, _ style: LineStyle) -> NoteEditResult {
        let ns = text as NSString
        let block = lineRange(ns, sel)
        let body = ns.substring(with: block)
        let endsNewline = body.hasSuffix("\n")
        var lines = body.components(separatedBy: "\n")
        if endsNewline { lines.removeLast() }
        let scanned = MarkdownScan.scan(body)
        func stripped(_ i: Int) -> (indent: String, content: String, kind: MDLineKind?) {
            let l = lines[i] as NSString
            guard i < scanned.lines.count else { return ("", lines[i], nil) }
            let info = scanned.lines[i]
            let lead = NSRange(location: 0, length: min(l.length, info.marker.location - info.range.location))
            switch info.kind {
            case .heading, .bullet, .ordered, .todo, .quote:
                let indent = l.substring(with: lead)
                let c = info.content.location - info.range.location
                return (indent, l.substring(from: min(c, l.length)), info.kind)
            default: return ("", lines[i], info.kind)
            }
        }
        let alreadyAll: Bool = lines.indices.allSatisfy { i in
            guard i < scanned.lines.count else { return false }
            switch (style, scanned.lines[i].kind) {
            case (.heading(let n), .heading(let m)): return n == m
            case (.bullet, .bullet), (.ordered, .ordered), (.todo, .todo), (.quote, .quote): return true
            default: return false
            }
        }
        var counter = 0
        var out: [String] = []
        for i in lines.indices {
            let (indent, content, _) = stripped(i)
            if alreadyAll { out.append(indent + content); continue }
            counter += 1
            switch style {
            case .heading(let n): out.append(String(repeating: "#", count: n) + " " + content)
            case .bullet: out.append(indent + "- " + content)
            case .ordered: out.append(indent + "\(counter). " + content)
            case .todo: out.append(indent + "- [ ] " + content)
            case .quote: out.append(indent + "> " + content)
            }
        }
        let joined = out.joined(separator: "\n") + (endsNewline ? "\n" : "")
        let result = ns.replacingCharacters(in: block, with: joined)
        let newLen = (joined as NSString).length
        if sel.length == 0 {
            // 光标：放在新的这一行行尾
            let end = block.location + newLen - (endsNewline ? 1 : 0)
            return NoteEditResult(text: result, selection: NSRange(location: end, length: 0))
        }
        return NoteEditResult(text: result, selection: NSRange(location: block.location, length: newLen - (endsNewline ? 1 : 0)))
    }

    /// 围栏代码块：选中的行（没选就当前行）包进 ``` 里
    public static func codeBlock(_ text: String, selection sel: NSRange) -> NoteEditResult {
        let ns = text as NSString
        let block = lineRange(ns, sel)
        var body = ns.substring(with: block)
        let hadNewline = body.hasSuffix("\n")
        if !hadNewline { body += "\n" }
        let wrapped = "```\n" + body + "```" + (hadNewline ? "\n" : "")
        let out = ns.replacingCharacters(in: block, with: wrapped)
        return NoteEditResult(text: out, selection: NSRange(location: block.location + 4, length: (body as NSString).length - 1))
    }

    /// 回车：在列表 / 待办 / 引用行里接着写下一条；当前这条是空的（只有符号）就去掉符号、结束列表。不是这类行返回 nil，交给文本框默认处理
    public static func newline(_ text: String, caret: Int) -> NoteEditResult? {
        let ns = text as NSString
        guard caret >= 0, caret <= ns.length else { return nil }
        let lr = ns.lineRange(for: NSRange(location: caret, length: 0))
        let doc = MarkdownScan.scan(text)
        guard let line = doc.lines.first(where: { NSLocationInRange(caret, NSRange(location: $0.range.location, length: $0.range.length + 1)) && $0.range.location == lr.location }) else { return nil }
        // 光标必须在符号之后，否则就是在符号中间换行，走默认
        guard caret >= line.content.location else { return nil }
        let indentStr = ns.substring(with: NSRange(location: line.range.location, length: line.marker.location - line.range.location))
        let next: String
        switch line.kind {
        case .bullet: next = indentStr + ns.substring(with: NSRange(location: line.marker.location, length: 1)) + " "
        case .todo: next = indentStr + ns.substring(with: NSRange(location: line.marker.location, length: 1)) + " [ ] "
        case .ordered(let n):
            let m = ns.substring(with: line.marker)
            let sep = m.contains(")") ? ")" : "."
            next = indentStr + "\(n + 1)\(sep) "
        case .quote: next = indentStr + "> "
        default: return nil
        }
        let contentText = ns.substring(with: line.content).trimmingCharacters(in: .whitespaces)
        if contentText.isEmpty, caret >= line.content.location + line.content.length {
            // 空条目：把整行换成空行
            let r = NSRange(location: line.range.location, length: line.range.length)
            let out = ns.replacingCharacters(in: r, with: "")
            return NoteEditResult(text: out, selection: NSRange(location: line.range.location, length: 0))
        }
        let ins = "\n" + next
        let out = ns.replacingCharacters(in: NSRange(location: caret, length: 0), with: ins)
        return NoteEditResult(text: out, selection: NSRange(location: caret + (ins as NSString).length, length: 0))
    }

    /// 在光标处（所在行的下一行）插入一张图的 Markdown
    public static func insertImage(_ text: String, caret: Int, path: String) -> NoteEditResult {
        let ns = text as NSString
        let c = min(max(caret, 0), ns.length)
        let needLeading = c > 0 && ns.character(at: c - 1) != 10
        let ins = (needLeading ? "\n" : "") + "![](\(path))\n"
        let out = ns.replacingCharacters(in: NSRange(location: c, length: 0), with: ins)
        return NoteEditResult(text: out, selection: NSRange(location: c + (ins as NSString).length, length: 0))
    }

    /// 点中某一行的 `[ ]` / `[x]` 勾上或取消；返回新正文，不是待办行返回 nil
    public static func toggleTodo(_ text: String, atLocation loc: Int) -> String? {
        let ns = text as NSString
        guard loc >= 0, loc <= ns.length else { return nil }
        let doc = MarkdownScan.scan(text)
        guard let l = doc.lines.first(where: { $0.range.location <= loc && loc <= $0.range.location + $0.range.length }), case .todo = l.kind else { return nil }
        let marker = ns.substring(with: l.marker)
        let open = (marker as NSString).range(of: "[")
        guard open.location != NSNotFound else { return nil }
        let boxRange = NSRange(location: l.marker.location + open.location + 1, length: 1)
        let cur = ns.substring(with: boxRange)
        return ns.replacingCharacters(in: boxRange, with: cur == " " ? "x" : " ")
    }
}
