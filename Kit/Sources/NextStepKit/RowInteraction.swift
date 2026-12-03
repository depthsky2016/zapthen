import SwiftUI
import AppKit

// 0.32.0（卡 32）：列表行的鼠标交互层。放在行的背景里：
// ① 按住行拖动 → 把内容拖出去（图片拖出的是图片文件，文字拖出的是文字，拖进任何 App 的输入框或访达都行）；
// ② 点击时带上 ⌘ / ⇧ 键（多选用）。
// 只要这一层收到了点击，就由它回调；收不到时（事件被上层的 SwiftUI 手势先拿走），行上原来的 onTapGesture 照常工作，只是不能拖——两条路只会走一条，不会点一次触发两次。

struct RowInteractionLayer: NSViewRepresentable {
    var onClick: (NSEvent.ModifierFlags) -> Void
    /// nil = 这一行不能拖
    var dragItems: (() -> [ClipDragItem])?
    var onDragBegan: () -> Void = {}
    var onDragEnded: (Bool) -> Void = { _ in }

    func makeNSView(context: Context) -> RowInteractionView { RowInteractionView() }

    func updateNSView(_ v: RowInteractionView, context: Context) {
        v.onClick = onClick; v.dragItems = dragItems; v.onDragBegan = onDragBegan; v.onDragEnded = onDragEnded
    }
}

final class RowInteractionView: NSView, NSDraggingSource {
    var onClick: (NSEvent.ModifierFlags) -> Void = { _ in }
    var dragItems: (() -> [ClipDragItem])?
    var onDragBegan: () -> Void = {}
    var onDragEnded: (Bool) -> Void = { _ in }
    private var down: NSEvent?
    private var dragging = false

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) { down = event; dragging = false }

    override func mouseDragged(with event: NSEvent) {
        guard !dragging, let start = down, let provider = dragItems else { return }
        let dx = event.locationInWindow.x - start.locationInWindow.x, dy = event.locationInWindow.y - start.locationInWindow.y
        guard dx * dx + dy * dy >= 16 else { return }
        let items = provider()
        guard !items.isEmpty else { return }
        dragging = true
        let dragItems: [NSDraggingItem] = items.enumerated().map { k, item in
            let writer: NSPasteboardWriting
            let image: NSImage
            switch item {
            case .text(let t): writer = t as NSString; image = DragPreview.text(t)
            case .file(let u): writer = u as NSURL; image = DragPreview.file(u)
            }
            let d = NSDraggingItem(pasteboardWriter: writer)
            let base = convert(start.locationInWindow, from: nil)
            let off = CGFloat(min(k, 3)) * 4
            d.setDraggingFrame(NSRect(x: base.x - image.size.width / 2 + off, y: base.y - image.size.height / 2 - off, width: image.size.width, height: image.size.height), contents: image)
            return d
        }
        onDragBegan()
        beginDraggingSession(with: dragItems, event: start, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        defer { down = nil }
        if !dragging { onClick(event.modifierFlags) }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        dragging = false
        onDragEnded(operation != [])
    }
}

/// 拖动时跟着鼠标的小图：文字取开头几个字，文件取缩略图
enum DragPreview {
    static func text(_ s: String) -> NSImage {
        let flat = s.split(whereSeparator: \.isNewline).first.map(String.init) ?? s
        let shown = flat.count > 24 ? String(flat.prefix(24)) + "…" : flat
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: ZSize.meta), .foregroundColor: NSColor.labelColor]
        let size = (shown as NSString).size(withAttributes: attrs)
        let img = NSImage(size: NSSize(width: size.width + 20, height: size.height + 10))
        img.lockFocus()
        NSColor.windowBackgroundColor.withAlphaComponent(0.92).setFill()
        NSBezierPath(roundedRect: NSRect(origin: .zero, size: img.size), xRadius: 6, yRadius: 6).fill()
        (shown as NSString).draw(at: NSPoint(x: 10, y: 5), withAttributes: attrs)
        img.unlockFocus()
        return img
    }

    static func file(_ u: URL) -> NSImage {
        if let img = NSImage(contentsOf: u) {
            let scale = min(64 / max(img.size.width, 1), 64 / max(img.size.height, 1), 1)
            img.size = NSSize(width: img.size.width * scale, height: img.size.height * scale)
            return img
        }
        return NSWorkspace.shared.icon(forFile: u.path)
    }
}
