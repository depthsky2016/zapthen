import AppKit

// 0.22.0：笔记显示打磨（作者 不懂 Markdown 也要看着舒服）。存盘的 Markdown 一个字不改，只改「画出来的样子」：
//   - 待办 `- [ ]` / `- [x]` 画成空心 / 打勾的方框（点方框就是勾上 / 取消，原来的点击逻辑照旧）
//   - 无序列表的 `- ` 画成「•」
//   - 图片那一行 `![](attachments/…)` 的长路径藏起来，只显示图
//   - 光标（编辑器有焦点时）所在的那一行不改写，照常露出原始符号，改起来不迷路
// 0.23.0 追加：非光标行把 Markdown 标记也藏起来——`**` `*` `~~` `` ` `` 、标题前的 `#`、链接的 `[` 和 `](网址)`、代码块的 ``` 围栏。
//   光标所在行、选区覆盖到的行原样显示；代码块里只要有一行被选中，两条围栏都露出来。链接只显示文字（⌘ 点击打开）。
//   输入法组字时文字在变：计划表按编辑位置平移（NSTextStorageDelegate），不会错位成「藏错了字」，也不会为此重算整篇。
// 做法是 TextKit 1 的 NSLayoutManagerDelegate：生成字形时把指定位置的字形换成别的字形，或标成「无字形、零宽」。正文字符串、复制、撤销都不受影响。

enum NoteDisplayAction: Equatable {
    case hide
    case bullet
    case box(done: Bool)
}

enum NoteDisplayPlan {
    /// 兼容老写法：只有光标位置（没有选区）
    static func build(doc: MDDoc, text: NSString, caret: Int?, imageExists: (String) -> Bool) -> [Int: NoteDisplayAction] {
        build(doc: doc, text: text, selections: caret.map { [NSRange(location: $0, length: 0)] }, imageExists: imageExists)
    }

    /// 字符位置 → 怎么画。`selections` 是当前选区（编辑器有焦点才传，nil = 没有焦点，所有行都藏）；
    /// 被光标 / 选区碰到的行原样显示。`imageExists` 决定图片行要不要藏路径（图不在就别藏，免得整行消失）
    static func build(doc: MDDoc, text: NSString, selections: [NSRange]?, imageExists: (String) -> Bool) -> [Int: NoteDisplayAction] {
        var plan: [Int: NoteDisplayAction] = [:]
        func touched(_ r: NSRange) -> Bool {
            guard let sels = selections else { return false }
            return sels.contains { sel in sel.location <= r.location + r.length && sel.location + sel.length >= r.location }
        }
        func hide(_ r: NSRange) { for i in 0..<max(r.length, 0) { plan[r.location + i] = .hide } }

        // 每一行是否被光标 / 选区碰到；围栏代码块整块一起算
        var active = doc.lines.map { touched($0.range) }
        var open: Int?
        for (i, l) in doc.lines.enumerated() {
            if case .fence = l.kind {
                if let o = open {
                    if active[o...i].contains(true) { for k in o...i { active[k] = true } }
                    open = nil
                } else { open = i }
            }
        }
        if let o = open, active[o...].contains(true) { for k in o..<doc.lines.count { active[k] = true } }       // 没收尾的围栏：一直到文末

        for (i, line) in doc.lines.enumerated() {
            if active[i] { continue }
            switch line.kind {
            case .bullet:
                guard line.marker.length > 0, "-*+".contains(text.substring(with: NSRange(location: line.marker.location, length: 1))) else { continue }
                plan[line.marker.location] = .bullet
            case .todo(let done):
                let m = line.marker
                guard m.length >= 5 else { continue }
                let marker = text.substring(with: m) as NSString
                let open = marker.range(of: "[")
                guard open.location != NSNotFound, open.location + 2 < marker.length else { continue }
                for i in 0..<(open.location + 3) {
                    let at = m.location + i
                    plan[at] = i == open.location ? .box(done: done) : .hide      // 「- 」藏起来，「[」画成方框，「 」「]」藏起来
                }
            case .image(_, let path):
                guard imageExists(path) else { continue }
                hide(line.range)
            case .heading:
                hide(line.marker)                                                 // 「## 」
            case .fence:
                hide(line.range)                                                  // 围栏那一行整行不显示，底色由编辑器画成一整块
            default: break
            }
        }
        // 行内：粗体 / 斜体 / 删除线 / 行内代码 / 链接的符号
        for span in doc.spans {
            // 这个 span 在哪一行：行首 ≤ span 起点 ≤ 行尾
            var idx: Int?
            for (i, l) in doc.lines.enumerated() where l.range.location <= span.range.location && span.range.location <= l.range.location + l.range.length { idx = i; break }
            guard let idx, !active[idx] else { continue }
            for m in span.markers { hide(m) }
        }
        return plan
    }
}

final class NoteGlyphDisplay: NSObject, NSLayoutManagerDelegate, NSTextStorageDelegate, @unchecked Sendable {
    var plan: [Int: NoteDisplayAction] = [:]
    /// 正文被编辑时通知编辑器（代码块的范围要跟着平移）
    var onEdited: ((NSRange, Int) -> Void)?

    /// 正文被编辑（含输入法组字）：计划表里编辑位置之后的键跟着平移，被改掉那一段里的键作废
    static func shifted(_ plan: [Int: NoteDisplayAction], editedRange: NSRange, changeInLength delta: Int) -> [Int: NoteDisplayAction] {
        guard delta != 0 || editedRange.length > 0, !plan.isEmpty else { return plan }
        let oldEnd = editedRange.location + editedRange.length - delta         // 编辑前被替换那一段的结尾
        var out: [Int: NoteDisplayAction] = [:]
        for (k, v) in plan {
            if k < editedRange.location { out[k] = v }
            else if k >= oldEnd { out[k + delta] = v }
        }
        return out
    }

    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        plan = Self.shifted(plan, editedRange: editedRange, changeInLength: delta)
        onEdited?(editedRange, delta)
    }

    /// 范围平移：整段在编辑位置之前不动；整段在编辑之后跟着挪；编辑落在段里面就按长度变化伸缩；其余情况（编辑跨过边界）交给下一次重算
    static func shifted(_ r: NSRange, editedRange: NSRange, changeInLength delta: Int) -> NSRange {
        let oldEnd = editedRange.location + editedRange.length - delta
        if NSMaxRange(r) <= editedRange.location { return r }
        if r.location >= oldEnd { return NSRange(location: r.location + delta, length: r.length) }
        if r.location <= editedRange.location, NSMaxRange(r) >= oldEnd { return NSRange(location: r.location, length: max(0, r.length + delta)) }
        return r
    }

    func layoutManager(_ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties props: UnsafePointer<NSLayoutManager.GlyphProperty>, characterIndexes charIndexes: UnsafePointer<Int>,
                       font aFont: NSFont, forGlyphRange glyphRange: NSRange) -> Int {
        guard !plan.isEmpty else { return 0 }
        let n = glyphRange.length
        var g = Array(UnsafeBufferPointer(start: glyphs, count: n))
        var p = Array(UnsafeBufferPointer(start: props, count: n))
        var changed = false
        for i in 0..<n {
            guard let action = plan[charIndexes[i]] else { continue }
            switch action {
            case .hide:
                p[i] = .null; changed = true
            case .bullet:
                if let gl = Self.glyph("\u{2022}", in: aFont) { g[i] = gl; changed = true }
            case .box(let done):
                if let gl = Self.glyph(done ? "\u{2611}" : "\u{2610}", in: aFont) { g[i] = gl; changed = true }
            }
        }
        guard changed else { return 0 }
        g.withUnsafeBufferPointer { gp in
            p.withUnsafeBufferPointer { pp in
                layoutManager.setGlyphs(gp.baseAddress!, properties: pp.baseAddress!, characterIndexes: charIndexes, font: aFont, forGlyphRange: glyphRange)
            }
        }
        return n
    }

    static func glyph(_ s: String, in font: NSFont) -> CGGlyph? {
        var chars = Array(s.utf16)
        var out = [CGGlyph](repeating: 0, count: chars.count)
        guard CTFontGetGlyphsForCharacters(font as CTFont, &chars, &out, chars.count), out[0] != 0 else { return nil }
        return out[0]
    }
}
