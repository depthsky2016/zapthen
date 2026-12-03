import SwiftUI
import AppKit

// 卡 17：计算稿纸小窗。左边是可编辑的多行文字，每一行的结果画在同一行的右边（在文本视图自己的 draw 里画，滚动、折行都不会错位）。
// ⌘回车复制光标所在行的结果；点结果也复制。内容存本机，下次打开还在。

@MainActor
public final class CalcPadModel: ObservableObject {
    @Published public var text: String {
        didSet {
            guard text != oldValue else { return }
            lines = ScratchPad.evaluate(text)
            store.save(text)
        }
    }
    @Published public private(set) var lines: [ScratchPad.Line]
    @Published public private(set) var copiedLine: Int?
    @Published public private(set) var copiedAll = false
    private let store: CalcPadStore
    /// 复制一行的结果（App 层写剪贴板）
    public var onCopy: ((String) -> Void)?
    private var flashToken = 0

    public init(store: CalcPadStore = CalcPadStore(), initialText: String? = nil) {
        self.store = store
        let t = initialText ?? store.load()
        self.text = t
        self.lines = ScratchPad.evaluate(t)
    }

    /// 复制第 i 行的结果；没有结果返回 false
    @discardableResult
    public func copyLine(_ i: Int) -> Bool {
        guard lines.indices.contains(i), let r = lines[i].result else { return false }
        onCopy?(r)
        copiedLine = i
        flashToken += 1
        let t = flashToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.flashToken == t else { return }
            self.copiedLine = nil
        }
        return true
    }

    /// 0.23.0 A9：复制全部结果（一行一个）；没有结果返回 false
    @discardableResult
    public func copyAll() -> Bool {
        let t = ScratchPad.allResults(lines)
        guard !t.isEmpty else { return false }
        onCopy?(t)
        copiedAll = true
        flashToken += 1
        let tk = flashToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.flashToken == tk else { return }
            self.copiedAll = false
        }
        return true
    }

    /// 光标所在行（App 面板的 ⌘回车用）
    @discardableResult
    public func copyLine(atUTF16Location loc: Int) -> Bool {
        copyLine(ScratchPad.lineIndex(in: text, utf16Location: loc))
    }
}

/// 文本视图：在每一行的右侧画结果。结果画在盖在文本上的一层透明视图里（直接在文本视图的 draw 里画，画不出来）。
final class CalcTextView: NSTextView {
    var results: [String?] = [] { didSet { overlay.needsDisplay = true } }
    var copiedLine: Int? { didSet { overlay.needsDisplay = true } }
    var onClickResult: ((Int) -> Void)?
    private let overlay = CalcResultsOverlay()

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) { super.init(frame: frameRect, textContainer: container); install() }
    required init?(coder: NSCoder) { super.init(coder: coder); install() }
    private func install() {
        overlay.owner = self
        addSubview(overlay)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        textContainer?.containerSize = NSSize(width: max(120, newSize.width * 0.58), height: CGFloat.greatestFiniteMagnitude)
        overlay.frame = NSRect(origin: .zero, size: newSize)
    }

    override func didChangeText() { super.didChangeText(); overlay.needsDisplay = true }
}

final class CalcResultsOverlay: NSView {
    weak var owner: CalcTextView?
    private var resultRects: [(Int, NSRect)] = []
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let tv = owner, let lm = tv.layoutManager else { return }
        let ns = tv.string as NSString
        resultRects.removeAll()
        guard ns.length > 0 else { return }
        var starts = [0]
        for i in 0..<ns.length where ns.character(at: i) == 10 { starts.append(i + 1) }
        let origin = tv.textContainerOrigin
        for (i, r) in tv.results.enumerated() where i < starts.count {
            guard let r, starts[i] < ns.length else { continue }
            let glyph = lm.glyphIndexForCharacter(at: starts[i])
            let frag = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let copied = tv.copiedLine == i
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: ZSize.body, weight: .medium),
                .foregroundColor: copied ? NSColor.systemGreen : NSColor.controlAccentColor,
            ]
            let text = (copied ? "✓ " : "= ") + r
            let size = (text as NSString).size(withAttributes: attrs)
            let x = max(bounds.width * 0.58 + 10, bounds.width - 10 - size.width)
            let rect = NSRect(x: x, y: frag.minY + origin.y + (frag.height - size.height) / 2, width: max(10, min(size.width, bounds.width - x - 6)), height: size.height)
            (text as NSString).draw(in: rect, withAttributes: attrs)
            resultRects.append((i, rect.insetBy(dx: -4, dy: -2)))
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        return resultRects.contains { $0.1.contains(p) } ? self : nil      // 只有结果文字接鼠标，其余都穿透给文本
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let hit = resultRects.first(where: { $0.1.contains(p) }) { owner?.onClickResult?(hit.0) }
    }
}

struct CalcTextEditor: NSViewRepresentable {
    @ObservedObject var model: CalcPadModel

    func makeCoordinator() -> Coordinator { Coordinator(model) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        // TextKit 1：要按行取版面位置来画结果
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 208, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = false
        layout.addTextContainer(container)
        let tv = CalcTextView(frame: NSRect(x: 0, y: 0, width: 360, height: 200), textContainer: container)
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = NSSize(width: 208, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainerInset = NSSize(width: 6, height: 8)
        tv.font = NSFont.monospacedSystemFont(ofSize: ZSize.body, weight: .regular)
        tv.drawsBackground = false
        tv.isRichText = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.delegate = context.coordinator
        tv.string = model.text
        tv.results = model.lines.map(\.result)
        tv.onClickResult = { [weak model] i in model?.copyLine(i) }
        scroll.documentView = tv
        context.coordinator.textView = tv
        DispatchQueue.main.async { tv.window?.makeFirstResponder(tv); tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0)) }
        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let tv = nsView.documentView as? CalcTextView else { return }
        if tv.string != model.text { tv.string = model.text }
        tv.results = model.lines.map(\.result)
        tv.copiedLine = model.copiedLine
        tv.needsDisplay = true
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        let model: CalcPadModel
        weak var textView: CalcTextView?
        init(_ model: CalcPadModel) { self.model = model }
        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            model.text = tv.string
        }
    }
}

/// 「小工具」窗口里的自由计算：随便写算式，每行一个结果；⌘回车复制光标所在行的结果
public struct CalcPadView: View {
    @ObservedObject var model: CalcPadModel
    @ObservedObject private var lang = LanguageStore.shared
    public init(model: CalcPadModel) { self.model = model }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CalcTextEditor(model: model)
            Divider().opacity(0.6)
            HStack(spacing: ZSpace.s3) {
                Text(L("随便写算式，每行一个结果 · ans 是上一行 · 写一行「合计」加上面的数 · ⌘↩ 复制当前行"))
                    .font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2).lineLimit(2)
                Spacer(minLength: 8)
                Button { model.copyAll() } label: {
                    Label(model.copiedAll ? L("已复制") : L("复制全部结果"), systemImage: model.copiedAll ? "checkmark" : "doc.on.doc").font(.system(size: ZSize.label))
                }
                .buttonStyle(.plain).foregroundStyle(ZapthenStyle.accent).disabled(ScratchPad.allResults(model.lines).isEmpty)
                .help(L("一行一个结果，可以直接贴进表格"))
            }
            .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s2)
        }
    }
}
