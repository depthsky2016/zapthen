import XCTest
import AppKit
@testable import NextStepKit

/// 0.23.0：笔记非光标行隐藏 Markdown 标记（存盘文本一个字节都不变）。
@MainActor
final class Card23NotesTests: XCTestCase {
    let doc1 = "# 标题一\n\n这是**粗体**和*斜体*还有~~删除~~与`代码`。\n\n[官网](https://example.com/a?b=1) 与 https://bare.example.com 链接\n\n```swift\nlet a = 1\n```\n\n- 列表 **加粗**\n> 引用 *斜*\n结尾"

    func plan(_ text: String, selection: NSRange?) -> [Int: NoteDisplayAction] {
        NoteDisplayPlan.build(doc: MarkdownScan.scan(text), text: text as NSString, selections: selection.map { [$0] }, imageExists: { _ in true })
    }
    func hidden(_ p: [Int: NoteDisplayAction], _ ns: NSString, _ s: String, occurrence: Int = 0) -> Bool {
        var r = ns.range(of: s); var n = 0
        while n < occurrence, r.location != NSNotFound { r = ns.range(of: s, range: NSRange(location: r.location + 1, length: ns.length - r.location - 1)); n += 1 }
        guard r.location != NSNotFound else { return false }
        return (0..<r.length).allSatisfy { p[r.location + $0] == .hide }
    }

    func testPlanHidesInlineMarksOnNonCaretLines() {
        let ns = doc1 as NSString
        let p = plan(doc1, selection: nil)                         // 没有焦点：全部藏
        XCTAssertTrue(hidden(p, ns, "# "), "标题前的 #"); XCTAssertFalse(hidden(p, ns, "标题一"))
        XCTAssertTrue(hidden(p, ns, "**", occurrence: 0)); XCTAssertTrue(hidden(p, ns, "**", occurrence: 1)); XCTAssertFalse(hidden(p, ns, "粗体"))
        XCTAssertTrue(hidden(p, ns, "~~")); XCTAssertTrue(hidden(p, ns, "`代码`") == false, "行内代码只藏反引号，里面的字留着")
        XCTAssertEqual(p[ns.range(of: "`代码").location], .hide); XCTAssertEqual(p[ns.range(of: "代码`").location + 2], .hide)
        // 链接：只显示文字
        XCTAssertTrue(hidden(p, ns, "[")); XCTAssertTrue(hidden(p, ns, "](https://example.com/a?b=1)")); XCTAssertFalse(hidden(p, ns, "官网"))
        XCTAssertFalse(hidden(p, ns, "https://bare.example.com"), "裸网址没有标记，原样")
        // 围栏：两条围栏整行藏，代码留着
        XCTAssertTrue(hidden(p, ns, "```swift")); XCTAssertTrue(hidden(p, ns, "```\n\n- 列表".components(separatedBy: "\n")[0], occurrence: 1)); XCTAssertFalse(hidden(p, ns, "let a = 1"))
        XCTAssertNil(p[ns.range(of: "> 引用").location], "引用不动")
    }

    func testCaretLineAndSelectionShowRawMarks() {
        let ns = doc1 as NSString
        let boldLine = ns.range(of: "这是**粗体**")
        let atCaret = plan(doc1, selection: NSRange(location: boldLine.location + 5, length: 0))
        XCTAssertFalse(hidden(atCaret, ns, "**", occurrence: 0), "光标所在行显示原始标记"); XCTAssertFalse(hidden(atCaret, ns, "~~"))
        XCTAssertTrue(hidden(atCaret, ns, "# "), "别的行照旧藏"); XCTAssertTrue(hidden(atCaret, ns, "[")); XCTAssertTrue(hidden(atCaret, ns, "**", occurrence: 2), "列表里的粗体在另一行")
        // 光标在行尾也算在这一行
        let end = plan(doc1, selection: NSRange(location: boldLine.location + ns.substring(with: ns.lineRange(for: boldLine)).count - 1, length: 0))
        XCTAssertFalse(hidden(end, ns, "~~"))
        // 选区跨两行：两行都露出来
        let sel = plan(doc1, selection: NSRange(location: ns.range(of: "标题一").location, length: ns.range(of: "斜体").location - ns.range(of: "标题一").location))
        XCTAssertFalse(hidden(sel, ns, "# ")); XCTAssertFalse(hidden(sel, ns, "**", occurrence: 0)); XCTAssertTrue(hidden(sel, ns, "["))
        // 光标落在代码块里：两条围栏一起露出来
        let inCode = plan(doc1, selection: NSRange(location: ns.range(of: "let a").location + 2, length: 0))
        XCTAssertFalse(hidden(inCode, ns, "```swift")); XCTAssertNil(inCode[ns.range(of: "```\n\n- 列表").location])
        // 多个选区
        let multi = NoteDisplayPlan.build(doc: MarkdownScan.scan(doc1), text: ns, selections: [NSRange(location: 0, length: 0), NSRange(location: ns.range(of: "~~").location, length: 0)], imageExists: { _ in true })
        XCTAssertFalse(hidden(multi, ns, "# ")); XCTAssertFalse(hidden(multi, ns, "~~")); XCTAssertTrue(hidden(multi, ns, "["))
    }

    func testPlanShiftsWithEditsForCompositionSafety() {
        let ns = doc1 as NSString
        let p = plan(doc1, selection: NSRange(location: 0, length: 0))
        // 在第 0 行（光标行）连续插入 2 个字（输入法组字）：后面的键跟着平移，被藏的仍然是原来那些字符
        let edited = ("你好" + doc1) as NSString
        let moved = NoteGlyphDisplay.shifted(p, editedRange: NSRange(location: 0, length: 2), changeInLength: 2)
        XCTAssertTrue(hidden(moved, edited, "**", occurrence: 0)); XCTAssertTrue(hidden(moved, edited, "~~")); XCTAssertEqual(moved.count, p.count)
        for (k, v) in p { XCTAssertEqual(moved[k + 2], v) }
        // 组字被替换（长度变化）：范围内的键作废、之后的平移
        let replaced = NoteGlyphDisplay.shifted(p, editedRange: NSRange(location: 0, length: 3), changeInLength: 1)
        XCTAssertEqual(replaced.count, p.filter { $0.key >= 2 }.count)
        // 纯属性变化（restyle）不平移 → delta 0 且 length 0 时原样
        XCTAssertEqual(NoteGlyphDisplay.shifted(p, editedRange: NSRange(location: 5, length: 0), changeInLength: 0), p)
        XCTAssertEqual(NoteGlyphDisplay.shifted(NSRange(location: 10, length: 20), editedRange: NSRange(location: 0, length: 2), changeInLength: 2), NSRange(location: 12, length: 20))
        XCTAssertEqual(NoteGlyphDisplay.shifted(NSRange(location: 10, length: 20), editedRange: NSRange(location: 15, length: 3), changeInLength: 3), NSRange(location: 10, length: 23), "编辑落在块里面：块变长")
    }

    // 编辑器：存盘文本逐字节不变；字形层确实藏了；组字、撤销、复制行为不变
    func makeEditor(_ text: String) -> (NoteNSTextView, NSWindow) {
        let tv = NoteNSTextView.make()
        tv.frame = NSRect(x: 0, y: 0, width: 420, height: 400)
        tv.pasteboard = NSPasteboard(name: NSPasteboard.Name("zapthen.c23.notes.\(UUID().uuidString)"))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 400), styleMask: .borderless, backing: .buffered, defer: true)       // 不 orderFront
        window.contentView = tv
        tv.load(text)
        return (tv, window)
    }

    func glyphHidden(_ tv: NoteNSTextView, _ charIndex: Int) -> Bool {
        let layout = tv.layoutManager!
        layout.ensureLayout(for: tv.textContainer!)
        return layout.propertyForGlyph(at: layout.glyphIndexForCharacter(at: charIndex)).contains(.null)
    }

    func testEditorKeepsSavedTextByteIdentical() throws {
        let (tv, window) = makeEditor(doc1)
        defer { window.contentView = nil }
        let original = Data(doc1.utf8)
        let ns = doc1 as NSString
        XCTAssertEqual(Data(tv.string.utf8), original, "载入后")
        // 没有焦点：全部藏
        XCTAssertTrue(glyphHidden(tv, ns.range(of: "**").location)); XCTAssertTrue(glyphHidden(tv, 0), "标题的 #")
        XCTAssertFalse(glyphHidden(tv, ns.range(of: "粗体").location))
        // 给它焦点，光标移到各行，再选一段：正文一个字节都不变
        XCTAssertTrue(window.makeFirstResponder(tv))
        for loc in [0, ns.range(of: "粗体").location, ns.range(of: "官网").location, ns.range(of: "let a").location, ns.length] {
            tv.setSelectedRange(NSRange(location: loc, length: 0))
            tv.refreshDisplayPlan()
            XCTAssertEqual(Data(tv.string.utf8), original, "光标在 \(loc)")
            XCTAssertEqual(Data(tv.textStorage!.string.utf8), original)
        }
        // 光标在粗体那一行：这一行的 ** 露出来，别的行还藏着
        tv.setSelectedRange(NSRange(location: ns.range(of: "粗体").location, length: 0)); tv.refreshDisplayPlan()
        XCTAssertFalse(glyphHidden(tv, ns.range(of: "**").location)); XCTAssertFalse(glyphHidden(tv, ns.range(of: "~~").location))
        XCTAssertTrue(glyphHidden(tv, 0), "标题行没碰到，# 仍然藏着"); XCTAssertTrue(glyphHidden(tv, ns.range(of: "[官网]").location), "链接的 [")
        // 选区跨到标题行：标题的 # 也露出来
        tv.setSelectedRange(NSRange(location: 2, length: ns.range(of: "粗体").location - 2)); tv.refreshDisplayPlan()
        XCTAssertFalse(glyphHidden(tv, 0))
        // 复制 = 原始 Markdown（含被藏的标记）
        tv.setSelectedRange(NSRange(location: ns.range(of: "这是").location, length: ns.range(of: "还有").location - ns.range(of: "这是").location)); tv.copy(nil)
        XCTAssertEqual(tv.pasteboard.string(forType: .string), "这是**粗体**和*斜体*", "复制出来仍带标记")
        XCTAssertEqual(Data(tv.string.utf8), original)
    }

    func testCompositionDoesNotMisplaceHiddenMarks() throws {
        let (tv, window) = makeEditor("第一行\n\n这是**粗体**和~~删除~~")
        defer { window.contentView = nil }
        XCTAssertTrue(window.makeFirstResponder(tv))
        tv.setSelectedRange(NSRange(location: 3, length: 0)); tv.refreshDisplayPlan()
        let before = tv.string
        // 输入法组字：在第一行末尾放进 marked text（"ni" → "你"）
        tv.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: 3, length: 0))
        XCTAssertTrue(tv.hasMarkedText())
        XCTAssertEqual(tv.string, "第一行ni\n\n这是**粗体**和~~删除~~", "组字中的字在正文里，其余不变"); XCTAssertEqual(before, "第一行\n\n这是**粗体**和~~删除~~")
        let s = tv.string as NSString
        let star = s.range(of: "**").location
        XCTAssertTrue(glyphHidden(tv, star), "组字期间第三行的 ** 仍然藏着，没有错位"); XCTAssertTrue(glyphHidden(tv, star + 1))
        XCTAssertFalse(glyphHidden(tv, s.range(of: "粗体").location), "粗体两个字不会被误藏"); XCTAssertFalse(glyphHidden(tv, s.range(of: "和").location))
        XCTAssertTrue(glyphHidden(tv, s.range(of: "~~").location))
        // 第一行的字（光标行）不被藏
        XCTAssertFalse(glyphHidden(tv, 1)); XCTAssertFalse(glyphHidden(tv, 3))
        // 组字完成
        tv.insertText("你", replacementRange: tv.markedRange())
        XCTAssertFalse(tv.hasMarkedText())
        XCTAssertEqual(tv.string, "第一行你\n\n这是**粗体**和~~删除~~", "组字结果进正文，其余一字不差")
        let s2 = tv.string as NSString
        XCTAssertTrue(glyphHidden(tv, s2.range(of: "**").location)); XCTAssertFalse(glyphHidden(tv, s2.range(of: "粗体").location))
    }

    func testUndoAndFormatShortcutsStillWork() throws {
        let (tv, window) = makeEditor("hello **world** end")
        defer { window.contentView = nil }
        XCTAssertTrue(window.makeFirstResponder(tv))
        // ⌘B：选中 hello 加粗；再来一次取消——正文就是 Markdown 文本的增减
        tv.setSelectedRange(NSRange(location: 0, length: 5))
        tv.format(.bold)
        XCTAssertEqual(tv.string, "**hello** **world** end")
        tv.format(.bold)
        XCTAssertEqual(tv.string, "hello **world** end")
        // 撤销栈里是一步一步的
        tv.setSelectedRange(NSRange(location: 6, length: 0))
        tv.insertText("X", replacementRange: NSRange(location: 6, length: 0))
        XCTAssertEqual(tv.string, "hello X**world** end")
        tv.undoManager?.undo()
        XCTAssertEqual(tv.string, "hello **world** end", "撤销回到编辑前，逐字节一致")
        // 链接 ⌘K 与 ⌘ 点链接用到的属性仍在
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        let doc = "[官网](https://example.com)"
        tv.load(doc)
        XCTAssertEqual(tv.textStorage?.attribute(.zapthenURL, at: 1, effectiveRange: nil) as? String, "https://example.com", "链接文字上带着网址，⌘ 点击能打开")
        XCTAssertNil(tv.textStorage?.attribute(.zapthenURL, at: 0, effectiveRange: nil), "被藏的 [ 不是点击区")
    }

    func testCodeBlockRanges() {
        let d = MarkdownScan.scan("a\n```\nx\n```\nb\n~~~\nopen")
        XCTAssertEqual(NoteNSTextView.codeBlockRanges(d), [NSRange(location: 2, length: 9), NSRange(location: 14, length: 8)], "收尾的一块 + 没收尾到文末的一块")
        XCTAssertTrue(NoteNSTextView.codeBlockRanges(MarkdownScan.scan("没有代码块")).isEmpty)
    }
}
