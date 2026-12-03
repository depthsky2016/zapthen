import SwiftUI
import AppKit

// 0.21.0 卡 21：笔记编辑器。NSTextView（TextKit 1，手动搭栈）+ MarkdownStyler 实时样式。
// 存的永远是 Markdown 纯文本；快捷键 / 右键菜单 / 工具条只是改这段文本。

@MainActor
final class NoteNSTextView: NSTextView {
    var onFormat: ((NoteFormat) -> Void)?
    var imageResolver: ((String) -> NSImage?)?
    /// 粘贴了一张图：返回要插入的相对路径，失败返回 nil
    var onPasteImage: ((Data) -> String?)?
    var onOpenURL: ((URL) -> Void)?
    /// 写剪贴板用哪一个（默认通用剪贴板；离屏渲染与测试不会触发）
    var pasteboard: NSPasteboard = .general
    /// 0.22.0：待办画成方框、`- ` 画成「•」、图片行藏起路径（只改显示，不改正文）
    let glyphDisplay = NoteGlyphDisplay()
    /// 0.23.0：围栏代码块（含两条围栏，字符范围）。底色画成一整块带圆角的底，围栏那两行不显示
    private(set) var codeBlocks: [NSRange] = []

    static func make() -> NoteNSTextView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        let tv = NoteNSTextView(frame: .zero, textContainer: container)
        layout.delegate = tv.glyphDisplay
        storage.delegate = tv.glyphDisplay
        tv.glyphDisplay.onEdited = { [weak tv] r, d in tv?.shiftCodeBlocks(r, d) }
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.isAutomaticDataDetectionEnabled = false
        tv.smartInsertDeleteEnabled = false
        tv.usesFindBar = true
        tv.textContainerInset = NSSize(width: 4, height: 8)
        tv.typingAttributes = MarkdownStyler.baseAttributes
        tv.font = NSFont.systemFont(ofSize: MarkdownStyler.baseSize)
        return tv
    }

    // MARK: 样式

    func restyle() {
        guard let storage = textStorage, !hasMarkedText() else { return }
        let doc = MarkdownScan.scan(string)
        MarkdownStyler.apply(to: storage, text: string, imageResolver: imageResolver, doc: doc)
        codeBlocks = Self.codeBlockRanges(doc)
        typingAttributes = MarkdownStyler.baseAttributes
        refreshDisplayPlan(doc: doc)
        needsDisplay = true
    }

    func shiftCodeBlocks(_ edited: NSRange, _ delta: Int) {
        codeBlocks = codeBlocks.map { NoteGlyphDisplay.shifted($0, editedRange: edited, changeInLength: delta) }
    }

    /// 围栏代码块的字符范围（从开围栏行首到收尾围栏行尾；没收尾的到文末）
    static func codeBlockRanges(_ doc: MDDoc) -> [NSRange] {
        var out: [NSRange] = []
        var start: Int?
        for l in doc.lines {
            guard case .fence = l.kind else { continue }
            if let s = start { out.append(NSRange(location: s, length: l.range.location + l.range.length - s)); start = nil } else { start = l.range.location }
        }
        if let s = start, let last = doc.lines.last { out.append(NSRange(location: s, length: last.range.location + last.range.length - s)) }
        return out
    }

    /// 重算「哪些字符换个画法」。光标所在行（编辑器有焦点时）不改写；计划变了才让字形重新生成
    func refreshDisplayPlan(doc: MDDoc? = nil) {
        guard let layout = layoutManager else { return }
        let focused = window?.firstResponder === self
        let plan = NoteDisplayPlan.build(doc: doc ?? MarkdownScan.scan(string), text: string as NSString, selections: focused ? selectedRanges.map(\.rangeValue) : nil,
                                         imageExists: { [weak self] in self?.imageResolver?($0) != nil })
        guard plan != glyphDisplay.plan else { return }
        glyphDisplay.plan = plan
        let whole = NSRange(location: 0, length: (string as NSString).length)
        layout.invalidateGlyphs(forCharacterRange: whole, changeInLength: 0, actualCharacterRange: nil)
        layout.invalidateLayout(forCharacterRange: whole, actualCharacterRange: nil)
        needsDisplay = true
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting stillSelectingFlag: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelectingFlag)
        if !stillSelectingFlag { refreshDisplayPlan() }
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { DispatchQueue.main.async { [weak self] in self?.refreshDisplayPlan() } }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { DispatchQueue.main.async { [weak self] in self?.refreshDisplayPlan() } }
        return ok
    }

    override func didChangeText() {
        super.didChangeText()
        restyle()
    }

    override func unmarkText() {
        super.unmarkText()
        restyle()
    }

    /// 把整段文本换成外面给的（切换笔记）：清掉撤销记录
    func load(_ text: String) {
        string = text
        undoManager?.removeAllActions()
        setSelectedRange(NSRange(location: 0, length: 0))
        restyle()
    }

    // MARK: 图片：画在图片行下面

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let storage = textStorage, let layout = layoutManager, let container = textContainer, storage.length > 0 else { return }
        let origin = textContainerOrigin
        // 0.23.0：代码块的底色——一整块带圆角的底，不随围栏那两行（不显示）断开
        let whole = storage.string as NSString
        for block in codeBlocks where NSMaxRange(block) <= storage.length && block.length > 0 {
            // 围栏那两行的字形是「空」的，字形自己报的位置会并进邻行；用各行末尾那个换行符的位置取版面，它不会被藏
            let open = whole.range(of: "\n", options: [], range: block)
            guard open.location != NSNotFound else { continue }
            let closeIdx = NSMaxRange(block) < whole.length ? NSMaxRange(block) : NSMaxRange(block) - 1
            let g1 = layout.glyphIndexForCharacter(at: open.location), g2 = layout.glyphIndexForCharacter(at: closeIdx)
            let first = layout.lineFragmentRect(forGlyphAt: g1, effectiveRange: nil)
            let last = layout.lineFragmentRect(forGlyphAt: g2, effectiveRange: nil)
            let r = NSRect(x: origin.x - 2, y: origin.y + first.minY, width: container.size.width + 4, height: last.maxY - first.minY)
            guard r.intersects(rect), r.width > 0, r.height > 0 else { continue }
            MarkdownStyler.codeBackground.setFill()
            NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6).fill()
        }
        let glyphs = layout.glyphRange(forBoundingRect: rect.offsetBy(dx: -origin.x, dy: -origin.y), in: container)
        let chars = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        storage.enumerateAttribute(.zapthenImage, in: chars, options: []) { value, range, _ in
            guard let path = value as? String, let image = imageResolver?(path) else { return }
            let g = layout.glyphIndexForCharacter(at: range.location)
            let used = layout.lineFragmentUsedRect(forGlyphAt: g, effectiveRange: nil)
            let size = MarkdownStyler.displaySize(of: image)
            let r = NSRect(x: origin.x + used.minX + 2, y: origin.y + used.maxY + 4, width: size.width, height: size.height)
            guard r.intersects(rect) else { return }
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6).addClip()
            image.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
            NSColor.separatorColor.setStroke()
            let stroke = NSBezierPath(roundedRect: r.insetBy(dx: 0.25, dy: 0.25), xRadius: 6, yRadius: 6)
            stroke.lineWidth = 0.5
            stroke.stroke()
        }
    }

    // MARK: 应用格式操作

    /// 把纯函数算出的新正文写回：只替换前后不同的中间一段，撤销栈里是一步
    func apply(_ result: NoteEditResult) {
        let old = string as NSString, new = result.text as NSString
        var prefix = 0
        let maxPrefix = min(old.length, new.length)
        while prefix < maxPrefix, old.character(at: prefix) == new.character(at: prefix) { prefix += 1 }
        var suffix = 0
        while suffix < maxPrefix - prefix, old.character(at: old.length - 1 - suffix) == new.character(at: new.length - 1 - suffix) { suffix += 1 }
        let oldRange = NSRange(location: prefix, length: old.length - prefix - suffix)
        let replacement = new.substring(with: NSRange(location: prefix, length: new.length - prefix - suffix))
        if shouldChangeText(in: oldRange, replacementString: replacement) {
            textStorage?.replaceCharacters(in: oldRange, with: replacement)
            didChangeText()
        }
        let total = (string as NSString).length
        let loc = min(result.selection.location, total)
        setSelectedRange(NSRange(location: loc, length: min(result.selection.length, total - loc)))
        scrollRangeToVisible(selectedRange())
    }

    func format(_ f: NoteFormat, level: Int = 1) {
        let sel = selectedRange()
        switch f {
        case .bold: apply(NoteEdit.toggleWrap(string, selection: sel, marker: "**"))
        case .italic: apply(NoteEdit.toggleWrap(string, selection: sel, marker: "*"))
        case .strike: apply(NoteEdit.toggleWrap(string, selection: sel, marker: "~~"))
        case .code: apply(NoteEdit.toggleWrap(string, selection: sel, marker: "`"))
        case .codeBlock: apply(NoteEdit.codeBlock(string, selection: sel))
        case .link:
            let clip = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let url = clip.flatMap { c in (c.lowercased().hasPrefix("http://") || c.lowercased().hasPrefix("https://")) && !c.contains(where: \.isWhitespace) ? c : nil }
            apply(NoteEdit.link(string, selection: sel, url: url))
        case .heading: apply(NoteEdit.setLineStyle(string, selection: sel, .heading(level)))
        case .bullet: apply(NoteEdit.setLineStyle(string, selection: sel, .bullet))
        case .ordered: apply(NoteEdit.setLineStyle(string, selection: sel, .ordered))
        case .todo: apply(NoteEdit.setLineStyle(string, selection: sel, .todo))
        case .quote: apply(NoteEdit.setLineStyle(string, selection: sel, .quote))
        case .image, .pasteRich, .todoCheck: return
        }
        onFormat?(f)
    }

    // MARK: 键盘

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if mods == .command {
            switch key {
            case "b": format(.bold); return true
            case "i": format(.italic); return true
            case "k": format(.link); return true
            case "e": format(.code); return true
            default: break
            }
        }
        if mods == [.command, .shift] {
            switch event.keyCode {
            case 26: format(.ordered); return true         // 7
            case 28: format(.bullet); return true          // 8
            case 25: format(.todo); return true            // 9
            case 11: format(.quote); return true           // B（引用）
            case 7: format(.strike); return true           // X
            default: break
            }
        }
        if mods == [.command, .option] {
            switch event.keyCode {
            case 18: format(.heading, level: 1); return true
            case 19: format(.heading, level: 2); return true
            case 20: format(.heading, level: 3); return true
            case 8: format(.codeBlock); return true         // C
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func insertNewline(_ sender: Any?) {
        if selectedRange().length == 0, let r = NoteEdit.newline(string, caret: selectedRange().location) { apply(r); return }
        super.insertNewline(sender)
    }

    override func insertTab(_ sender: Any?) {
        if let r = indentCurrentLine(+1) { apply(r); return }
        super.insertTab(sender)
    }

    override func insertBacktab(_ sender: Any?) {
        if let r = indentCurrentLine(-1) { apply(r); return }
        super.insertBacktab(sender)
    }

    /// 列表行按 Tab 缩进两格、Shift-Tab 退两格
    private func indentCurrentLine(_ dir: Int) -> NoteEditResult? {
        let ns = string as NSString
        let sel = selectedRange()
        let doc = MarkdownScan.scan(string)
        guard let line = doc.lines.first(where: { $0.range.location == ns.lineRange(for: NSRange(location: sel.location, length: 0)).location }) else { return nil }
        switch line.kind {
        case .bullet, .ordered, .todo: break
        default: return nil
        }
        if dir > 0 {
            return NoteEditResult(text: ns.replacingCharacters(in: NSRange(location: line.range.location, length: 0), with: "  "),
                                  selection: NSRange(location: sel.location + 2, length: sel.length))
        }
        let lead = ns.substring(with: NSRange(location: line.range.location, length: min(2, line.marker.location - line.range.location)))
        guard !lead.isEmpty else { return nil }
        return NoteEditResult(text: ns.replacingCharacters(in: NSRange(location: line.range.location, length: lead.count), with: ""),
                              selection: NSRange(location: max(sel.location - lead.count, line.range.location), length: sel.length))
    }

    // MARK: 复制 / 剪切 / 粘贴

    override func copy(_ sender: Any?) {
        let sel = selectedRange()
        guard sel.length > 0 else { return super.copy(sender) }
        NotePasteboard.write(markdown: (string as NSString).substring(with: sel), to: pasteboard)
    }

    override func cut(_ sender: Any?) {
        let sel = selectedRange()
        guard sel.length > 0 else { return super.cut(sender) }
        copy(sender)
        insertText("", replacementRange: sel)
    }

    override func paste(_ sender: Any?) {
        switch NotePasteboard.read(from: pasteboard) {
        case .markdown(let md):
            insertText(md, replacementRange: selectedRange())
            onFormat?(.pasteRich)
        case .plain(let t):
            insertText(t, replacementRange: selectedRange())
        case .image(let data):
            if let path = onPasteImage?(data) {
                apply(NoteEdit.insertImage(string, caret: selectedRange().location, path: path))
                onFormat?(.image)
            }
        case .none:
            super.paste(sender)
        }
    }

    override func pasteAsPlainText(_ sender: Any?) {
        if let t = pasteboard.string(forType: .string) { insertText(t, replacementRange: selectedRange()) }
    }

    // MARK: 鼠标：待办点一下勾上、⌘ 点链接打开

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let idx = characterIndexForInsertion(at: p)
        let len = (string as NSString).length
        if idx <= len, !event.modifierFlags.contains(.shift) {
            if event.modifierFlags.contains(.command), idx < len,
               let url = textStorage?.attribute(.zapthenURL, at: idx, effectiveRange: nil) as? String, let u = URL(string: url) {
                onOpenURL?(u); return
            }
            let doc = MarkdownScan.scan(string)
            if let l = doc.lines.first(where: { $0.range.location <= idx && idx <= $0.range.location + $0.range.length }), case .todo = l.kind {
                let marker = (string as NSString).substring(with: l.marker) as NSString
                let open = marker.range(of: "[")
                if open.location != NSNotFound {
                    let boxStart = l.marker.location + open.location
                    if idx >= l.marker.location, idx <= boxStart + 3, let toggled = NoteEdit.toggleTodo(string, atLocation: boxStart) {
                        let sel = selectedRange()
                        apply(NoteEditResult(text: toggled, selection: sel))
                        onFormat?(.todoCheck)
                        return
                    }
                }
            }
        }
        super.mouseDown(with: event)
    }

    // MARK: 右键菜单

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        let sub = NSMenu(title: L("格式"))
        func add(_ title: String, _ f: NoteFormat, level: Int = 1) {
            let item = NSMenuItem(title: title, action: #selector(menuFormat(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = [f.rawValue, String(level)]
            sub.addItem(item)
        }
        add(L("标题 1"), .heading, level: 1); add(L("标题 2"), .heading, level: 2); add(L("标题 3"), .heading, level: 3)
        sub.addItem(.separator())
        add(L("粗体"), .bold); add(L("斜体"), .italic); add(L("删除线"), .strike); add(L("行内代码"), .code); add(L("代码块"), .codeBlock); add(L("链接"), .link)
        sub.addItem(.separator())
        add(L("无序列表"), .bullet); add(L("有序列表"), .ordered); add(L("待办"), .todo); add(L("引用"), .quote)
        let host = NSMenuItem(title: L("格式"), action: nil, keyEquivalent: "")
        host.submenu = sub
        menu.insertItem(host, at: 0)
        menu.insertItem(.separator(), at: 1)
        return menu
    }

    @objc private func menuFormat(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2, let f = NoteFormat(rawValue: pair[0]) else { return }
        format(f, level: Int(pair[1]) ?? 1)
    }
}

/// 工具条按钮够得到文本框：编辑器把自己交给它
@MainActor
final class NoteEditorHandle: ObservableObject {
    weak var view: NoteNSTextView?
    func format(_ f: NoteFormat, level: Int = 1) { view?.format(f, level: level) }
}

/// SwiftUI 外壳：双向绑定正文；`docID` 变了（换了一条笔记）整段重载并清撤销；`focusToken` 变了就把光标放进来
struct NoteEditorView: NSViewRepresentable {
    @Binding var text: String
    var docID: String?
    var focusToken: Int
    var imageResolver: ((String) -> NSImage?)?
    var onFormat: (NoteFormat) -> Void
    var onPasteImage: (Data) -> String?
    var onOpenURL: (URL) -> Void
    var onBlur: () -> Void
    var handle: NoteEditorHandle?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let tv = NoteNSTextView.make()
        tv.delegate = context.coordinator
        context.coordinator.view = tv
        let sv = NSScrollView()
        sv.drawsBackground = false
        sv.hasVerticalScroller = true
        sv.autohidesScrollers = true
        sv.documentView = tv
        return sv
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        guard let tv = sv.documentView as? NoteNSTextView else { return }
        let c = context.coordinator
        c.parent = self
        tv.imageResolver = imageResolver
        tv.onFormat = onFormat
        tv.onPasteImage = onPasteImage
        tv.onOpenURL = onOpenURL
        handle?.view = tv
        if c.docID != docID {
            c.docID = docID
            c.updating = true
            tv.load(text)
            c.updating = false
        } else if tv.string != text, !tv.hasMarkedText() {
            let sel = tv.selectedRange()
            c.updating = true
            tv.string = text
            tv.setSelectedRange(NSRange(location: min(sel.location, (text as NSString).length), length: 0))
            tv.restyle()
            c.updating = false
        }
        if c.focusToken != focusToken {
            c.focusToken = focusToken
            DispatchQueue.main.async {
                tv.window?.makeFirstResponder(tv)
                tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NoteEditorView?
        weak var view: NoteNSTextView?
        var docID: String?
        var focusToken = 0
        var updating = false

        func textDidChange(_ notification: Notification) {
            guard !updating, let tv = view else { return }
            if parent?.text != tv.string { parent?.text = tv.string }
        }

        func textDidEndEditing(_ notification: Notification) { parent?.onBlur() }
    }
}
