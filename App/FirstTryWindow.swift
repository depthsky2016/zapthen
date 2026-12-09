import AppKit
import NextStepKit

// 2026-12-09 卡「首日用到核心动作」：授权一到手就弹这扇小窗，让新用户当场做成一次「选中 → 小条 → 点动作」。
// 小窗里那个词是真能选的；选中后出的是真小条（AppController.tryBar），点任意动作就真的执行，回调后小窗变成「做到了」。
// 全局鼠标监听收不到本 App 自己窗口的事件，所以选区由小窗里的文字视图自己报。

final class FirstTryWindowController: NSObject, NSWindowDelegate {
    enum Phase { case select, bar, done }

    /// 选中了一段字：返回小条有没有弹出来
    var onSelect: ((_ text: String, _ down: CGPoint, _ up: CGPoint) -> Bool)?
    /// 小窗里按下鼠标（收起上一次的小条）
    var onMouseDown: (() -> Void)?
    /// 「完成」
    var onFinish: (() -> Void)?
    /// 「看看还能做什么」：打开设置的「开始」卡
    var onMore: (() -> Void)?
    /// 还没点动作就「先跳过」或关窗
    var onSkip: (() -> Void)?

    private(set) var phase: Phase = .select
    private var window: NSWindow?
    private let titleLabel = NSTextField(labelWithString: "")
    private let bodyLabel = NSTextField(wrappingLabelWithString: "")
    private let sampleView = FirstTrySampleView()
    private let skipButton = NSButton()
    private let moreButton = NSButton()
    private let finishButton = NSButton()
    private var closingQuietly = false

    var isVisible: Bool { window?.isVisible ?? false }
    var windowNumber: Int { window?.windowNumber ?? 0 }

    func show() {
        if window == nil { build() }
        render()
        window?.center()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// 小条上点了动作
    func markActed() {
        guard phase != .done else { return }
        phase = .done
        render()
    }

    func close() {
        closingQuietly = true
        window?.close()
        window = nil
    }

    // MARK: 自检用：程序里选中示例词，走和鼠标一样的路径

    func simulateSelectSample() -> Bool {
        sampleView.setSelectedRange(NSRange(location: 0, length: (sampleView.string as NSString).length))
        let r = sampleView.selectionScreenRect() ?? .zero
        return reportSelection(down: CGPoint(x: r.minX, y: r.midY), up: CGPoint(x: r.maxX, y: r.midY))
    }

    // MARK: 构建

    private static let coral = NSColor(name: nil) { ap in
        ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(srgbRed: 0xF1 / 255, green: 0x8E / 255, blue: 0x7C / 255, alpha: 1)
                                                             : NSColor(srgbRed: 0xE0 / 255, green: 0x60 / 255, blue: 0x4B / 255, alpha: 1)
    }

    private func build() {
        let size = NSSize(width: 460, height: 330)
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.level = .normal
        w.collectionBehavior = [.moveToActiveSpace]
        let content = NSView(frame: NSRect(origin: .zero, size: size))

        let kicker = NSTextField(labelWithString: L("第一次用 · 只要 10 秒"))
        kicker.font = .systemFont(ofSize: 12, weight: .medium)
        kicker.textColor = Self.coral

        titleLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        titleLabel.textColor = .labelColor

        sampleView.string = FirstTryState.sample
        sampleView.onMouseDown = { [weak self] in self?.onMouseDown?() }
        sampleView.onSelected = { [weak self] down, up in _ = self?.reportSelection(down: down, up: up) }
        let sampleBox = NSView()
        sampleBox.wantsLayer = true
        sampleBox.layer?.cornerRadius = 12
        sampleBox.layer?.borderWidth = 1
        sampleBox.layer?.borderColor = Self.coral.withAlphaComponent(0.45).cgColor
        sampleBox.layer?.backgroundColor = Self.coral.withAlphaComponent(0.06).cgColor
        sampleBox.addSubview(sampleView)

        bodyLabel.font = .systemFont(ofSize: 13)
        bodyLabel.textColor = .secondaryLabelColor
        bodyLabel.maximumNumberOfLines = 3

        for (b, t, a) in [(skipButton, L("先跳过"), #selector(tapSkip)), (moreButton, L("看看还能做什么"), #selector(tapMore)),
                          (finishButton, L("完成"), #selector(tapFinish))] {
            b.title = t; b.bezelStyle = .rounded; b.controlSize = .large; b.target = self; b.action = a
        }
        finishButton.keyEquivalent = "\r"
        finishButton.bezelColor = Self.coral

        let views: [NSView] = [kicker, titleLabel, sampleBox, bodyLabel, skipButton, moreButton, finishButton]
        views.forEach { $0.translatesAutoresizingMaskIntoConstraints = false; content.addSubview($0) }
        sampleView.translatesAutoresizingMaskIntoConstraints = false
        let pad: CGFloat = 28
        NSLayoutConstraint.activate([
            kicker.topAnchor.constraint(equalTo: content.topAnchor, constant: 36),
            kicker.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: pad),
            titleLabel.topAnchor.constraint(equalTo: kicker.bottomAnchor, constant: 6),
            titleLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: pad),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -pad),
            sampleBox.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 18),
            sampleBox.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: pad),
            sampleBox.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -pad),
            sampleBox.heightAnchor.constraint(equalToConstant: 84),
            sampleView.centerXAnchor.constraint(equalTo: sampleBox.centerXAnchor),
            sampleView.centerYAnchor.constraint(equalTo: sampleBox.centerYAnchor),
            sampleView.widthAnchor.constraint(equalToConstant: 260),
            sampleView.heightAnchor.constraint(equalToConstant: 48),
            bodyLabel.topAnchor.constraint(equalTo: sampleBox.bottomAnchor, constant: 14),
            bodyLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: pad),
            bodyLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -pad),
            skipButton.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: pad),
            skipButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -22),
            finishButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -pad),
            finishButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -22),
            moreButton.trailingAnchor.constraint(equalTo: finishButton.leadingAnchor, constant: -10),
            moreButton.bottomAnchor.constraint(equalTo: finishButton.bottomAnchor),
        ])
        w.contentView = content
        window = w
    }

    private func render() {
        switch phase {
        case .select:
            titleLabel.stringValue = L("选中下面这个词试试")
            bodyLabel.stringValue = L("用鼠标拖选，或者双击它。以后在任何 App 里选中文字，旁边都会弹出同样的小条。")
        case .bar:
            titleLabel.stringValue = L("小条出来了，点上面任意一个")
            bodyLabel.stringValue = L("翻译、搜索、复制……点一下就做完，不用再去找按钮。")
        case .done:
            titleLabel.stringValue = L("成了，就是这么用")
            bodyLabel.stringValue = L("以后在任何 App 里选中文字，小条都会这样出现。不想它弹出时，在菜单栏图标里可以暂停。")
        }
        skipButton.isHidden = phase == .done
        moreButton.isHidden = phase != .done
        finishButton.isHidden = phase != .done
    }

    private func reportSelection(down: CGPoint, up: CGPoint) -> Bool {
        let range = sampleView.selectedRange()
        guard range.length > 0 else { return false }
        let text = (sampleView.string as NSString).substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, onSelect?(text, down, up) == true else { return false }
        if phase == .select { phase = .bar; render() }
        return true
    }

    // MARK: 按钮

    @objc private func tapSkip() { onSkip?(); close() }
    @objc private func tapMore() { onMore?(); close() }
    @objc private func tapFinish() { onFinish?(); close() }

    func windowWillClose(_ notification: Notification) {
        guard !closingQuietly else { return }
        closingQuietly = true
        if phase == .done { onFinish?() } else { onSkip?() }
        window = nil
    }
}

/// 示例词：只读、可选中；松开鼠标时如果选中了东西就报出来（屏幕坐标，左下角原点）
final class FirstTrySampleView: NSTextView {
    var onMouseDown: (() -> Void)?
    var onSelected: ((_ down: CGPoint, _ up: CGPoint) -> Void)?

    convenience init() {
        self.init(frame: NSRect(x: 0, y: 0, width: 260, height: 48))
        isEditable = false
        isSelectable = true
        isRichText = false
        drawsBackground = false
        font = .systemFont(ofSize: 32, weight: .semibold)
        textColor = .labelColor
        alignment = .center
        textContainerInset = NSSize(width: 0, height: 4)
        textContainer?.lineFragmentPadding = 0
        isVerticallyResizable = false
        selectedTextAttributes = [.backgroundColor: NSColor.selectedTextBackgroundColor]
    }

    override func mouseDown(with event: NSEvent) {
        onMouseDown?()
        let down = NSEvent.mouseLocation
        super.mouseDown(with: event)        // NSTextView 在这里自己跟踪拖选 / 双击，松开鼠标后才返回
        guard selectedRange().length > 0 else { return }
        onSelected?(down, NSEvent.mouseLocation)
    }

    /// 选区在屏幕上的位置（自检用）
    func selectionScreenRect() -> CGRect? {
        guard let window, let lm = layoutManager, let tc = textContainer else { return nil }
        let glyphs = lm.glyphRange(forCharacterRange: selectedRange(), actualCharacterRange: nil)
        var r = lm.boundingRect(forGlyphRange: glyphs, in: tc)
        r.origin.x += textContainerOrigin.x; r.origin.y += textContainerOrigin.y
        return window.convertToScreen(convert(r, to: nil))
    }
}
