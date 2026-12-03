import XCTest
@testable import NextStepKit

/// 0.21.0 卡 21：Markdown 识别（各格式正反例 + 旧笔记误渲染反例）、标题取首行、格式操作、复制转 HTML、粘贴富文本转 Markdown
final class NotesMarkdownTests: XCTestCase {
    override func setUp() { Localizer.languageOverride = "zh-Hans" }

    private func spans(_ s: String) -> [MDSpan] { MarkdownScan.scan(s).spans }
    private func kinds(_ s: String) -> [MDInlineKind] { spans(s).map(\.kind) }
    private func lineKinds(_ s: String) -> [MDLineKind] { MarkdownScan.scan(s).lines.map(\.kind) }
    private func sub(_ s: String, _ r: NSRange) -> String { (s as NSString).substring(with: r) }

    // MARK: 块级

    func testHeadings() {
        XCTAssertEqual(lineKinds("# 标题"), [.heading(1)])
        XCTAssertEqual(lineKinds("### 三级"), [.heading(3)])
        XCTAssertEqual(lineKinds("###### 六级"), [.heading(6)])
        let d = MarkdownScan.scan("## 小标题")
        XCTAssertEqual(sub("## 小标题", d.lines[0].marker), "## ")
        XCTAssertEqual(sub("## 小标题", d.lines[0].content), "小标题")
    }

    func testOldNotesAreNotMangledAtBlockLevel() {
        XCTAssertEqual(lineKinds("#投资观察 #项目跟进"), [.paragraph], "行首 # 后没有空格是标签不是标题")
        XCTAssertEqual(lineKinds("####### 七个"), [.paragraph])
        XCTAssertEqual(lineKinds("#"), [.paragraph])
        XCTAssertEqual(lineKinds("-5 度"), [.paragraph])
        XCTAssertEqual(lineKinds("--说明"), [.paragraph])
        XCTAssertEqual(lineKinds("3.14 是圆周率"), [.paragraph])
        XCTAssertEqual(lineKinds("2026-10-29 开会"), [.paragraph])
        XCTAssertEqual(lineKinds("*注意* 这里"), [.paragraph])
        XCTAssertEqual(lineKinds(">5 万"), [.quote], "CommonMark：> 后可以不空格")
        XCTAssertEqual(lineKinds("a > b"), [.paragraph])
    }

    func testListsTodosQuotesRules() {
        XCTAssertEqual(lineKinds("- 苹果"), [.bullet])
        XCTAssertEqual(lineKinds("* 苹果"), [.bullet])
        XCTAssertEqual(lineKinds("+ 苹果"), [.bullet])
        XCTAssertEqual(lineKinds("1. 第一"), [.ordered(1)])
        XCTAssertEqual(lineKinds("12) 第十二"), [.ordered(12)])
        XCTAssertEqual(lineKinds("- [ ] 买牛奶"), [.todo(done: false)])
        XCTAssertEqual(lineKinds("- [x] 买牛奶"), [.todo(done: true)])
        XCTAssertEqual(lineKinds("- [X] 买牛奶"), [.todo(done: true)])
        XCTAssertEqual(lineKinds("> 引用"), [.quote])
        XCTAssertEqual(lineKinds("---"), [.rule])
        XCTAssertEqual(lineKinds("* * *"), [.rule])
        XCTAssertEqual(lineKinds("  - 缩进的"), [.bullet])
        XCTAssertEqual(MarkdownScan.scan("  - 缩进的").lines[0].indent, 2)
        XCTAssertEqual(lineKinds("- [] 不是待办"), [.bullet])
    }

    func testFencedCode() {
        let t = "前\n```swift\nlet a = 1 * 2 * 3\n# 不是标题\n```\n后"
        XCTAssertEqual(lineKinds(t), [.paragraph, .fence, .code, .code, .fence, .paragraph])
        XCTAssertTrue(spans(t).isEmpty, "代码块里不做行内识别")
        XCTAssertEqual(lineKinds("```\n没闭合\n- 也是代码"), [.fence, .code, .code])
        XCTAssertEqual(lineKinds("```a`b\n- x"), [.paragraph, .bullet], "反引号围栏的说明里不能有反引号")
    }

    func testImageLine() {
        XCTAssertEqual(lineKinds("![封面](attachments/2026-10/a.png)"), [.image(alt: "封面", path: "attachments/2026-10/a.png")])
        XCTAssertEqual(lineKinds("看图 ![封面](a.png)"), [.paragraph])
    }

    // MARK: 行内

    func testBoldItalicStrikeCode() {
        XCTAssertEqual(kinds("这是**重点**内容"), [.bold])
        let s = "这是**重点**内容"
        let sp = spans(s)[0]
        XCTAssertEqual(sub(s, sp.content), "重点")
        XCTAssertEqual(sp.markers.map { sub(s, $0) }, ["**", "**"])
        XCTAssertEqual(kinds("这是*强调*的话"), [.italic])
        XCTAssertEqual(kinds("_斜体_ 在此"), [.italic])
        XCTAssertEqual(kinds("~~作废~~"), [.strike])
        XCTAssertEqual(kinds("用 `a*b*c` 试试"), [.code], "代码里的 * 不再当斜体")
        XCTAssertEqual(kinds("__粗体__"), [.bold])
        XCTAssertEqual(kinds("**粗 *斜* 体**").sorted { "\($0)" < "\($1)" }.count, 2)
    }

    func testOldNotesAreNotMangledInline() {
        for plain in ["a * b * c", "5*3 and 2*4", "snake_case_name 和 another_var_x", "price*", "* 开头", "**未闭合", "只有一个 * 星号", "x ** y ** z",
                      "2*3=6，4*5=20", "[ ] 不是待办", "[文字] 后面没有括号", "(括号) 里 [方括号]", "100% ~ 200%", "a ~~ b", "__init__ 之外 _ 单个"] {
            let k = kinds(plain)
            // `__init__` 在 CommonMark 里就是粗体，这里只要求其余都没有格式
            if plain.hasPrefix("__init__") { continue }
            XCTAssertTrue(k.isEmpty, "「\(plain)」被误渲染成 \(k)")
        }
        XCTAssertTrue(kinds("https://a.com/a_b_c_d?x=1*2*3").allSatisfy { if case .autolink = $0 { return true } else { return false } })
    }

    func testEscapes() {
        XCTAssertTrue(kinds("\\*不是斜体\\*").isEmpty)
        XCTAssertTrue(kinds("\\**x**").count <= 1)
    }

    func testLinks() {
        let s = "看 [官网](https://zapthen.com/a) 吧"
        let sp = spans(s)
        XCTAssertEqual(sp.count, 1)
        guard case .link(let url) = sp[0].kind else { return XCTFail("应是链接") }
        XCTAssertEqual(url, "https://zapthen.com/a")
        XCTAssertEqual(sub(s, sp[0].content), "官网")
        XCTAssertEqual(sp[0].markers.map { sub(s, $0) }, ["[", "](https://zapthen.com/a)"])
        XCTAssertEqual(kinds("见 https://zapthen.com/x。").count, 1)
        XCTAssertEqual(sub("见 https://zapthen.com/x。", spans("见 https://zapthen.com/x。")[0].range), "https://zapthen.com/x")
        XCTAssertTrue(kinds("[](x)").isEmpty)
        XCTAssertTrue(kinds("[a](b c)").isEmpty)
    }

    func testSpansNeverCross() {
        for s in ["**a *b** c*", "*a **b* c**", "~~a **b~~ c**", "`a **b` c**"] {
            let sp = spans(s)
            for a in sp { for b in sp where a != b {
                let a0 = a.range.location, a1 = a0 + a.range.length, b0 = b.range.location, b1 = b0 + b.range.length
                XCTAssertFalse((a0 < b0 && b0 < a1 && a1 < b1) || (b0 < a0 && a0 < b1 && b1 < a1), "「\(s)」交叉")
            } }
        }
    }

    // MARK: 标题与摘要

    func testTitleFromFirstLine() {
        XCTAssertEqual(NoteText.title("# 周报\n- 内容"), "周报")
        XCTAssertEqual(NoteText.title("**重点** 事项\n正文"), "重点 事项")
        XCTAssertEqual(NoteText.title("- [ ] 买牛奶"), "买牛奶")
        XCTAssertEqual(NoteText.title("\n\n  \n第三行才有字"), "第三行才有字")
        XCTAssertEqual(NoteText.title("[官网](https://a.com) 很好"), "官网 很好")
        XCTAssertEqual(NoteText.title("> 引用的话"), "引用的话")
        XCTAssertEqual(NoteText.title("![](attachments/a.png)"), "图片")
        XCTAssertEqual(NoteText.title(""), "")
        XCTAssertEqual(NoteText.title("   \n  "), "")
        XCTAssertEqual(NoteText.title("#投资观察 本周"), "#投资观察 本周", "不是标题的 # 不去掉")
        XCTAssertEqual(NoteText.title("```\ncode\n```"), "code")
        XCTAssertEqual(NoteText.title(String(repeating: "字", count: 200)).count, 81)
        let (t, s) = NoteText.titleAndSummary("# 标题\n第二行 **加粗**\n第三行")
        XCTAssertEqual(t, "标题")
        XCTAssertEqual(s, "第二行 加粗 第三行")
    }

    // MARK: 格式操作

    func testToggleWrap() {
        var r = NoteEdit.toggleWrap("hello world", selection: NSRange(location: 6, length: 5), marker: "**")
        XCTAssertEqual(r.text, "hello **world**")
        XCTAssertEqual(r.selection, NSRange(location: 8, length: 5))
        r = NoteEdit.toggleWrap(r.text, selection: r.selection, marker: "**")
        XCTAssertEqual(r.text, "hello world", "再按一次去掉")
        r = NoteEdit.toggleWrap("hello **world**", selection: NSRange(location: 6, length: 9), marker: "**")
        XCTAssertEqual(r.text, "hello world", "选区包含符号也能去掉")
        r = NoteEdit.toggleWrap("ab", selection: NSRange(location: 1, length: 0), marker: "*")
        XCTAssertEqual(r.text, "a**b")
        XCTAssertEqual(r.selection, NSRange(location: 2, length: 0))
    }

    func testLinkAndLineStyles() {
        var r = NoteEdit.link("看官网吧", selection: NSRange(location: 1, length: 2), url: "https://a.com")
        XCTAssertEqual(r.text, "看[官网](https://a.com)吧")
        r = NoteEdit.link("看官网吧", selection: NSRange(location: 1, length: 2), url: nil)
        XCTAssertEqual(r.text, "看[官网](网址)吧")
        XCTAssertEqual((r.text as NSString).substring(with: r.selection), "网址")

        r = NoteEdit.setLineStyle("a\nb", selection: NSRange(location: 0, length: 3), .bullet)
        XCTAssertEqual(r.text, "- a\n- b")
        r = NoteEdit.setLineStyle(r.text, selection: NSRange(location: 0, length: r.text.count), .bullet)
        XCTAssertEqual(r.text, "a\nb", "全是列表再按一次就还原")
        r = NoteEdit.setLineStyle("a\nb\n", selection: NSRange(location: 0, length: 3), .ordered)
        XCTAssertEqual(r.text, "1. a\n2. b\n")
        r = NoteEdit.setLineStyle("- a", selection: NSRange(location: 0, length: 0), .todo)
        XCTAssertEqual(r.text, "- [ ] a")
        r = NoteEdit.setLineStyle("标题", selection: NSRange(location: 0, length: 0), .heading(2))
        XCTAssertEqual(r.text, "## 标题")
        r = NoteEdit.setLineStyle("# 标题", selection: NSRange(location: 0, length: 0), .heading(2))
        XCTAssertEqual(r.text, "## 标题")
        r = NoteEdit.setLineStyle("引用", selection: NSRange(location: 0, length: 0), .quote)
        XCTAssertEqual(r.text, "> 引用")
        let c = NoteEdit.codeBlock("let a = 1", selection: NSRange(location: 0, length: 0))
        XCTAssertEqual(c.text, "```\nlet a = 1\n```")
    }

    func testNewlineContinuesLists() {
        var r = NoteEdit.newline("- 苹果", caret: 4)
        XCTAssertEqual(r?.text, "- 苹果\n- ")
        XCTAssertEqual(r?.selection, NSRange(location: 7, length: 0))
        r = NoteEdit.newline("- ", caret: 2)
        XCTAssertEqual(r?.text, "", "空条目再回车 = 结束列表")
        r = NoteEdit.newline("2. 第二", caret: 5)
        XCTAssertEqual(r?.text, "2. 第二\n3. ")
        r = NoteEdit.newline("- [x] 做完", caret: 8)
        XCTAssertEqual(r?.text, "- [x] 做完\n- [ ] ")
        r = NoteEdit.newline("> 引用", caret: 4)
        XCTAssertEqual(r?.text, "> 引用\n> ")
        XCTAssertNil(NoteEdit.newline("普通一行", caret: 4))
        XCTAssertNil(NoteEdit.newline("# 标题", caret: 4))
        r = NoteEdit.newline("  - 缩进", caret: 6)
        XCTAssertEqual(r?.text, "  - 缩进\n  - ")
        XCTAssertNil(NoteEdit.newline("- 苹果", caret: 1), "光标在符号里面走默认")
    }

    func testTodoToggleAndImageInsert() {
        XCTAssertEqual(NoteEdit.toggleTodo("a\n- [ ] 买\n- [x] 卖", atLocation: 3), "a\n- [x] 买\n- [x] 卖")
        XCTAssertEqual(NoteEdit.toggleTodo("a\n- [ ] 买\n- [x] 卖", atLocation: 14), "a\n- [ ] 买\n- [ ] 卖")
        XCTAssertNil(NoteEdit.toggleTodo("普通", atLocation: 1))
        XCTAssertEqual(NoteEdit.insertImage("ab", caret: 2, path: "attachments/x.png").text, "ab\n![](attachments/x.png)\n")
        XCTAssertEqual(NoteEdit.insertImage("", caret: 0, path: "attachments/x.png").text, "![](attachments/x.png)\n")
    }

    // MARK: 复制 → HTML

    func testMarkdownToHTML() {
        XCTAssertEqual(MarkdownHTML.render("# 标题"), "<h1>标题</h1>")
        XCTAssertEqual(MarkdownHTML.render("**粗** 和 *斜* 和 ~~删~~ 和 `码`"), "<p><strong>粗</strong> 和 <em>斜</em> 和 <del>删</del> 和 <code>码</code></p>")
        XCTAssertEqual(MarkdownHTML.render("第一行\n第二行\n\n新段"), "<p>第一行<br>第二行</p><p>新段</p>")
        XCTAssertEqual(MarkdownHTML.render("- a\n- b"), "<ul><li>a</li><li>b</li></ul>")
        XCTAssertEqual(MarkdownHTML.render("1. a\n2. b"), "<ol><li>a</li><li>b</li></ol>")
        XCTAssertEqual(MarkdownHTML.render("- a\n  - b\n- c"), "<ul><li>a<ul><li>b</li></ul></li><li>c</li></ul>")
        XCTAssertEqual(MarkdownHTML.render("- [x] 做完\n- [ ] 没做"), "<ul><li><input type=\"checkbox\" disabled checked> 做完</li><li><input type=\"checkbox\" disabled> 没做</li></ul>")
        XCTAssertEqual(MarkdownHTML.render("> 引用\n> 两行"), "<blockquote><p>引用<br>两行</p></blockquote>")
        XCTAssertEqual(MarkdownHTML.render("```\na < b\n```"), "<pre><code>a &lt; b</code></pre>")
        XCTAssertEqual(MarkdownHTML.render("[官网](https://a.com/?x=1&y=2)"), "<p><a href=\"https://a.com/?x=1&amp;y=2\">官网</a></p>")
        XCTAssertEqual(MarkdownHTML.render("a < b & c"), "<p>a &lt; b &amp; c</p>")
        XCTAssertEqual(MarkdownHTML.render("---"), "<hr>")
        XCTAssertEqual(MarkdownHTML.render("\\*字面\\*"), "<p>*字面*</p>")
        XCTAssertEqual(MarkdownHTML.render("[坏链接](javascript:x)"), "<p>坏链接</p>", "不输出危险协议")
        XCTAssertEqual(MarkdownHTML.render("![封面](attachments/a.png)"), "<p>封面</p>", "本地图片带不出去，只留说明")
        XCTAssertEqual(MarkdownHTML.render("emoji 😀 **粗😀**"), "<p>emoji 😀 <strong>粗😀</strong></p>")
        XCTAssertEqual(MarkdownHTML.render("5*3 和 2*4"), "<p>5*3 和 2*4</p>")
        XCTAssertTrue(MarkdownHTML.fragment("x").hasPrefix("<meta charset='utf-8'>"))
    }

    // MARK: 粘贴 → Markdown

    func testPasteHTMLWeb() {
        let html = "<html><head><style>p{color:red}</style><title>t</title></head><body><h2>小标题</h2><p>这是<strong>重点</strong>和<em>斜体</em>，见<a href=\"https://a.com\">官网</a>。</p><ul><li>苹果</li><li>香蕉<ul><li>小的</li></ul></li></ul><ol><li>一</li><li>二</li></ol><blockquote><p>引用</p></blockquote><pre><code>let a = 1\nlet b = 2</code></pre></body></html>"
        let md = RichPaste.markdown(fromHTML: html)
        XCTAssertEqual(md, "## 小标题\n\n这是**重点**和*斜体*，见[官网](https://a.com)。\n\n- 苹果\n- 香蕉\n  - 小的\n\n1. 一\n2. 二\n\n> 引用\n\n```\nlet a = 1\nlet b = 2\n```")
    }

    func testPasteHTMLWordAndGoogleDocs() {
        let docs = "<meta charset='utf-8'><b style=\"font-weight:normal;\" id=\"docs-internal-guid-1\"><p dir=\"ltr\"><span style=\"font-weight:700;\">加粗</span><span> 普通 </span><span style=\"font-style:italic;\">斜</span><span style=\"text-decoration:line-through\">删</span></p></b>"
        XCTAssertEqual(RichPaste.markdown(fromHTML: docs), "**加粗** 普通 *斜*~~删~~")
        let spaced = "<p><b>粗 </b>后面</p>"
        XCTAssertEqual(RichPaste.markdown(fromHTML: spaced), "**粗** 后面", "符号里的空格移到外面")
        XCTAssertEqual(RichPaste.markdown(fromHTML: "<p>空<b></b>的<i> </i>好</p>"), "空的 好")
        XCTAssertEqual(RichPaste.markdown(fromHTML: "<ul><li><input type=\"checkbox\" checked> 完成</li><li><input type=\"checkbox\"> 待做</li></ul>"), "- [x] 完成\n- [ ] 待做")
        XCTAssertEqual(RichPaste.markdown(fromHTML: "<p>1 &lt; 2 &amp;&amp; 3&nbsp;&gt; 2 &#20013;&#x6587;<b>x</b></p>"), "1 < 2 && 3 > 2 中文**x**")
        XCTAssertEqual(RichPaste.markdown(fromHTML: "<p><a href=\"https://a.com\">https://a.com</a></p>"), "https://a.com")
        XCTAssertEqual(RichPaste.markdown(fromHTML: "<p>a<br>b<b>c</b></p>"), "a\nb**c**")
    }

    func testPasteEscapesAndSkips() {
        XCTAssertEqual(RichPaste.markdown(fromHTML: "<p>2*3=6 和 snake_case 和 a_b_ 和 `x`<b>y</b></p>"), "2\\*3=6 和 snake_case 和 a_b\\_ 和 \\`x\\`**y**")
        XCTAssertNil(RichPaste.markdown(fromHTML: "<div style=\"color:#fff\"><span style=\"color:red\">let a = 1</span></div>"), "没有语义的 HTML 按纯文本粘贴")
        XCTAssertNil(RichPaste.markdown(fromHTML: "<p>普通一句</p>"))
        XCTAssertEqual(RichPaste.markdown(fromHTML: "<script>alert(1)</script><p><b>ok</b></p>"), "**ok**")
        XCTAssertEqual(RichPaste.markdown(fromHTML: "<table><tr><td>a</td><td>b</td></tr><tr><td>c</td><td>d</td></tr></table><b>.</b>"), "a | b\nc | d\n\n**.**")
        XCTAssertEqual(RichPaste.markdown(fromHTML: "<p>图 <img src=\"https://a.com/x.png\" alt=\"猫\"> <img src=\"data:image/png;base64,AAA\"><b>.</b></p>"), "图 ![猫](https://a.com/x.png) **.**")
    }

    func testPasteRoundTripThroughOurOwnHTML() {
        let md = "# 标题\n\n**粗** 和 *斜* 和 [链](https://a.com)\n\n- 一\n- 二\n\n1. 甲\n2. 乙\n\n> 引用\n\n```\ncode\n```"
        let html = MarkdownHTML.render(md)
        XCTAssertEqual(RichPaste.markdown(fromHTML: html), md, "我们复制出去的 HTML 贴回来要得到同样的 Markdown")
    }

    @MainActor func testPasteRTF() throws {
        let a = NSMutableAttributedString(string: "普通 ", attributes: [.font: NSFont.systemFont(ofSize: 13)])
        a.append(NSAttributedString(string: "粗体", attributes: [.font: NSFont.boldSystemFont(ofSize: 13)]))
        a.append(NSAttributedString(string: " 链接", attributes: [.font: NSFont.systemFont(ofSize: 13), .link: URL(string: "https://a.com")!]))
        let data = try a.data(from: NSRange(location: 0, length: a.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        let md = RichPaste.markdown(html: nil, rtf: data)
        XCTAssertEqual(md, "普通 **粗体** [链接](https://a.com)")
        let plain = NSAttributedString(string: "只有文字", attributes: [.font: NSFont.systemFont(ofSize: 13)])
        let pd = try plain.data(from: NSRange(location: 0, length: plain.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        XCTAssertNil(RichPaste.markdown(html: nil, rtf: pd))
    }
}
