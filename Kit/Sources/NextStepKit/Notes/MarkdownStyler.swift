import AppKit

// 0.21.0 卡 21：给 NSTextStorage 上 Markdown 样式（实时渲染编辑）。正文一个字不改，只加属性；语法符号淡化但保留，
// 光标走到哪都能看到、改到。图片行额外留出空位，由 NoteNSTextView 把图画在那一行下面。

extension NSAttributedString.Key {
    /// 整行图片的路径（`![](…)` 里的那段）
    static let zapthenImage = NSAttributedString.Key("zapthen.image")
    static let zapthenURL = NSAttributedString.Key("zapthen.url")
}

@MainActor
enum MarkdownStyler {
    static let baseSize: CGFloat = 14
    static let maxImageWidth: CGFloat = 380
    static let maxImageHeight: CGFloat = 280
    static let accent = NSColor(name: nil) { ap in
        ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.96, green: 0.58, blue: 0.50, alpha: 1)
            : NSColor(srgbRed: 0.90, green: 0.42, blue: 0.34, alpha: 1)
    }
    static var fade: NSColor { .tertiaryLabelColor }
    static var codeBackground: NSColor { NSColor.labelColor.withAlphaComponent(0.07) }

    static var baseParagraph: NSMutableParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 3
        p.paragraphSpacing = 2
        return p
    }

    static var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: baseSize), .foregroundColor: NSColor.labelColor, .paragraphStyle: baseParagraph]
    }

    static func headingSize(_ level: Int) -> CGFloat { [24, 20, 17, 15.5, 14.5, 14][min(max(level, 1), 6) - 1] }

    /// 图片在编辑器里的显示尺寸（按最大宽高等比缩小，不放大）
    static func displaySize(of image: NSImage) -> NSSize {
        let s = image.size
        guard s.width > 0, s.height > 0 else { return .zero }
        let k = min(1, maxImageWidth / s.width, maxImageHeight / s.height)
        return NSSize(width: (s.width * k).rounded(), height: (s.height * k).rounded())
    }

    /// 待办方框用的字体：系统字体没有 ☐ ☑ 时退到 Apple Symbols
    static var boxFont: NSFont { NSFont(name: "Apple Symbols", size: baseSize + 3) ?? NSFont.systemFont(ofSize: baseSize + 3) }

    static func apply(to storage: NSTextStorage, text: String, imageResolver: ((String) -> NSImage?)?, doc scanned: MDDoc? = nil) {
        let doc = scanned ?? MarkdownScan.scan(text)
        let ns = text as NSString
        guard storage.length == ns.length else { return }
        storage.beginEditing()
        defer { storage.endEditing() }
        storage.setAttributes(baseAttributes, range: NSRange(location: 0, length: storage.length))

        func paragraph(_ configure: (NSMutableParagraphStyle) -> Void) -> NSMutableParagraphStyle {
            let p = baseParagraph
            configure(p)
            return p
        }
        func prefixWidth(_ line: MDLine, font: NSFont) -> CGFloat {
            let r = NSRange(location: line.range.location, length: max(line.content.location - line.range.location, 0))
            return NSAttributedString(string: ns.substring(with: r), attributes: [.font: font]).size().width
        }

        for line in doc.lines {
            guard line.range.length > 0 else { continue }
            let whole = line.range
            switch line.kind {
            case .heading(let n):
                let font = NSFont.systemFont(ofSize: headingSize(n), weight: .bold)
                storage.addAttributes([.font: font, .paragraphStyle: paragraph { $0.paragraphSpacingBefore = n <= 2 ? 8 : 4; $0.paragraphSpacing = 3 }], range: whole)
                storage.addAttribute(.foregroundColor, value: fade, range: line.marker)
            case .bullet, .ordered:
                let font = NSFont.systemFont(ofSize: baseSize)
                let w = prefixWidth(line, font: font)
                storage.addAttribute(.paragraphStyle, value: paragraph { $0.headIndent = w }, range: whole)
                storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: line.marker)
            case .todo(let done):
                // 显示成「☐ 」：换行后的缩进按方框的宽度，不按 `- [ ] ` 原文
                let w = NSAttributedString(string: "\u{2610} ", attributes: [.font: boxFont]).size().width
                storage.addAttribute(.paragraphStyle, value: paragraph { $0.headIndent = w }, range: whole)
                storage.addAttributes([.foregroundColor: accent, .font: boxFont], range: line.marker)
                if done, line.content.length > 0 {
                    storage.addAttributes([.foregroundColor: NSColor.secondaryLabelColor, .strikethroughStyle: NSUnderlineStyle.single.rawValue], range: line.content)
                }
            case .quote:
                storage.addAttribute(.paragraphStyle, value: paragraph { $0.headIndent = 14; $0.firstLineHeadIndent = 0 }, range: whole)
                storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: whole)
                storage.addAttribute(.foregroundColor, value: fade, range: line.marker)
            case .fence:
                storage.addAttributes([.foregroundColor: fade, .font: NSFont.monospacedSystemFont(ofSize: baseSize - 1, weight: .regular)], range: whole)       // 0.23.0：底色由编辑器画成一整块
            case .code:
                storage.addAttributes([.font: NSFont.monospacedSystemFont(ofSize: baseSize - 1, weight: .regular)], range: whole)
            case .rule:
                storage.addAttribute(.foregroundColor, value: fade, range: whole)
            case .image(_, let path):
                storage.addAttributes([.foregroundColor: fade, .zapthenImage: path], range: whole)
                if let img = imageResolver?(path) {
                    let h = displaySize(of: img).height
                    storage.addAttribute(.paragraphStyle, value: paragraph { $0.paragraphSpacing = h + 10 }, range: whole)
                }
            case .blank, .paragraph:
                break
            }
        }

        for span in doc.spans {
            let content = span.content
            func font(at loc: Int) -> NSFont { (storage.attribute(.font, at: loc, effectiveRange: nil) as? NSFont) ?? NSFont.systemFont(ofSize: baseSize) }
            switch span.kind {
            case .bold:
                if content.length > 0 {
                    storage.enumerateAttribute(.font, in: content, options: []) { v, r, _ in
                        let f = (v as? NSFont) ?? NSFont.systemFont(ofSize: baseSize)
                        storage.addAttribute(.font, value: f.isFixedPitch
                            ? NSFont.monospacedSystemFont(ofSize: f.pointSize, weight: .bold) : NSFont.systemFont(ofSize: f.pointSize, weight: .bold), range: r)
                    }
                }
            case .italic:
                storage.addAttribute(.obliqueness, value: 0.2, range: content)
            case .strike:
                storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: content)
            case .code:
                storage.addAttributes([.font: NSFont.monospacedSystemFont(ofSize: font(at: content.location).pointSize - 1, weight: .regular), .backgroundColor: codeBackground,
                                       .foregroundColor: NSColor.labelColor], range: content)
            case .link(let url), .autolink(let url):
                storage.addAttributes([.foregroundColor: accent, .underlineStyle: NSUnderlineStyle.single.rawValue, .zapthenURL: url], range: content)
            }
            for m in span.markers { storage.addAttribute(.foregroundColor, value: fade, range: m) }
        }
    }
}
