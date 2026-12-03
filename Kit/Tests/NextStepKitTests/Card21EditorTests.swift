import XCTest
import AppKit
@testable import NextStepKit

/// 0.21.0 卡 21：编辑器（NSTextView）的样式属性与键盘 / 剪贴板动作。不上屏、不碰通用剪贴板（注入私有命名剪贴板）。
@MainActor
final class Card21EditorTests: XCTestCase {
    override func setUp() { Localizer.languageOverride = "zh-Hans" }

    private func editor(_ text: String) -> NoteNSTextView {
        let tv = NoteNSTextView.make()
        tv.frame = NSRect(x: 0, y: 0, width: 500, height: 400)
        tv.pasteboard = NSPasteboard(name: NSPasteboard.Name("zapthen.card21.ed.\(UUID().uuidString)"))
        tv.load(text)
        return tv
    }

    private func attr(_ tv: NoteNSTextView, _ key: NSAttributedString.Key, at i: Int) -> Any? { tv.textStorage?.attribute(key, at: i, effectiveRange: nil) }
    private func color(_ tv: NoteNSTextView, at i: Int) -> NSColor? { attr(tv, .foregroundColor, at: i) as? NSColor }
    private func font(_ tv: NoteNSTextView, at i: Int) -> NSFont { attr(tv, .font, at: i) as! NSFont }

    // MARK: 样式

    func testStylesHeadingBoldItalicStrikeCodeAndFadesMarkers() {
        let tv = editor("# 标题\n**bold** *斜* ~~删~~ `code`")
        XCTAssertGreaterThan(font(tv, at: 3).pointSize, MarkdownStyler.baseSize + 4, "标题字号变大")
        XCTAssertEqual(color(tv, at: 0), MarkdownStyler.fade, "# 淡化但还在")
        XCTAssertEqual((tv.string as NSString).substring(to: 2), "# ")
        let body = (tv.string as NSString).range(of: "**bold**")
        XCTAssertEqual(color(tv, at: body.location), MarkdownStyler.fade, "** 淡化")
        let traits = font(tv, at: body.location + 2).fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
        XCTAssertGreaterThan((traits?[.weight] as? CGFloat) ?? 0, 0.2, "粗体")
        let it = (tv.string as NSString).range(of: "*斜*")
        XCTAssertEqual(attr(tv, .obliqueness, at: it.location + 1) as? Double, 0.2)
        let st = (tv.string as NSString).range(of: "~~删~~")
        XCTAssertNotNil(attr(tv, .strikethroughStyle, at: st.location + 2))
        let code = (tv.string as NSString).range(of: "`code`")
        XCTAssertTrue(font(tv, at: code.location + 1).isFixedPitch)
        XCTAssertEqual(tv.string, "# 标题\n**bold** *斜* ~~删~~ `code`", "样式不改正文")
    }

    func testOldPlainNotesKeepPlainAttributes() {
        for text in ["5*3 和 2*4 一共 #投资观察", "a * b * c snake_case_name", "只有一个 * 星号", "-5 度，2026-10-29，3.14"] {
            let tv = editor(text)
            let n = (text as NSString).length
            for i in 0..<n {
                XCTAssertEqual(font(tv, at: i).pointSize, MarkdownStyler.baseSize, "「\(text)」第 \(i) 个字字号被改")
                XCTAssertEqual(color(tv, at: i), NSColor.labelColor, "「\(text)」第 \(i) 个字颜色被改")
                XCTAssertNil(attr(tv, .obliqueness, at: i))
                XCTAssertNil(attr(tv, .strikethroughStyle, at: i))
            }
        }
    }

    func testTodoDoneIsStruck() {
        let tv = editor("- [x] 做完了\n- [ ] 没做")
        XCTAssertNotNil(attr(tv, .strikethroughStyle, at: 8))
        XCTAssertNil(attr(tv, .strikethroughStyle, at: (tv.string as NSString).length - 1))
    }

    // MARK: 键盘动作

    func testFormatBoldAndUndoIsOneStep() {
        let tv = editor("hello world")
        tv.setSelectedRange(NSRange(location: 6, length: 5))
        var used: [NoteFormat] = []
        tv.onFormat = { used.append($0) }
        tv.format(.bold)
        XCTAssertEqual(tv.string, "hello **world**")
        XCTAssertEqual(tv.selectedRange(), NSRange(location: 8, length: 5))
        XCTAssertEqual(used, [.bold])
        tv.format(.bold)
        XCTAssertEqual(tv.string, "hello world")
    }

    func testReturnContinuesListAndEmptyItemEndsIt() {
        let tv = editor("- 苹果")
        tv.setSelectedRange(NSRange(location: 4, length: 0))
        tv.insertNewline(nil)
        XCTAssertEqual(tv.string, "- 苹果\n- ")
        tv.insertNewline(nil)
        XCTAssertEqual(tv.string, "- 苹果\n", "空条目回车结束列表")
        tv.insertNewline(nil)
        XCTAssertEqual(tv.string, "- 苹果\n\n", "普通行回车走默认")
    }

    func testTabIndentsListLines() {
        let tv = editor("- 一\n- 二")
        tv.setSelectedRange(NSRange(location: 6, length: 0))
        tv.insertTab(nil)
        XCTAssertEqual(tv.string, "- 一\n  - 二")
        tv.insertBacktab(nil)
        XCTAssertEqual(tv.string, "- 一\n- 二")
    }

    // MARK: 剪贴板

    func testCopyAndCutWriteMarkdownPlusHTMLWithOwnMarker() {
        let tv = editor("# 标题\n**粗**")
        tv.setSelectedRange(NSRange(location: 0, length: (tv.string as NSString).length))
        tv.copy(nil)
        XCTAssertEqual(tv.pasteboard.string(forType: .string), "# 标题\n**粗**")
        XCTAssertEqual(tv.pasteboard.string(forType: NSPasteboard.PasteboardType(ClipMarkers.html)), "<meta charset='utf-8'><h1>标题</h1><p><strong>粗</strong></p>")
        XCTAssertTrue((tv.pasteboard.types ?? []).contains { $0.rawValue == ClipMarkers.own })
        tv.cut(nil)
        XCTAssertEqual(tv.string, "")
        tv.pasteboard.releaseGlobally()
    }

    func testPasteRichHTMLBecomesMarkdownAndPlainStaysPlain() {
        let tv = editor("")
        let pb = tv.pasteboard
        var used: [NoteFormat] = []
        tv.onFormat = { used.append($0) }
        pb.declareTypes([.string, NSPasteboard.PasteboardType(ClipMarkers.html)], owner: nil)
        pb.setString("标题 粗体 链接", forType: .string)
        pb.setString("<h2>标题</h2><p><b>粗体</b> <a href=\"https://a.com\">链接</a></p>", forType: NSPasteboard.PasteboardType(ClipMarkers.html))
        tv.paste(nil)
        XCTAssertEqual(tv.string, "## 标题\n\n**粗体** [链接](https://a.com)")
        XCTAssertEqual(used, [.pasteRich])
        XCTAssertEqual(tv.textStorage?.attribute(.zapthenURL, at: (tv.string as NSString).range(of: "链接").location, effectiveRange: nil) as? String, "https://a.com")
        tv.load("")
        pb.clearContents(); pb.setString("原样 *不动* # 文字", forType: .string)
        tv.paste(nil)
        XCTAssertEqual(tv.string, "原样 *不动* # 文字")
        pb.releaseGlobally()
    }

    func testPasteImageInsertsReferenceThroughCallback() {
        let tv = editor("文字")
        tv.setSelectedRange(NSRange(location: 2, length: 0))
        tv.onPasteImage = { _ in "attachments/2026-10/a.png" }
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        tv.pasteboard.clearContents()
        tv.pasteboard.setData(rep.representation(using: .png, properties: [:])!, forType: .png)
        tv.paste(nil)
        XCTAssertEqual(tv.string, "文字\n![](attachments/2026-10/a.png)\n")
        tv.pasteboard.releaseGlobally()
    }

    func testImageLineReservesSpaceForTheImage() {
        let tv = editor("![](attachments/a.png)")
        XCTAssertNotNil(attr(tv, .zapthenImage, at: 0))
        XCTAssertNil(tv.imageResolver)
        tv.imageResolver = { _ in NSImage(size: NSSize(width: 800, height: 400)) }
        tv.restyle()
        let p = attr(tv, .paragraphStyle, at: 0) as? NSParagraphStyle
        XCTAssertGreaterThan(p?.paragraphSpacing ?? 0, 150, "按缩放后的高度留空，图画在这一行下面")
    }
}
