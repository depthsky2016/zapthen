import AppKit
import SwiftUI
import NextStepKit

// 0.24.0 批量重命名窗口：从入口面板「批量重命名…」打开，一次一个窗口。关窗即丢弃，撤销记录在本机文件里，下次还能撤。

@MainActor
final class RenameWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private(set) var model: BatchRenameModel?
    var onClosed: (() -> Void)?

    func show(model: BatchRenameModel) {
        self.model = model
        model.onClose = { [weak self] in self?.window?.close() }
        let host = NSHostingController(rootView: BatchRenameView(model: model))
        let w = window ?? NSWindow(contentViewController: host)
        w.contentViewController = host
        w.title = L("批量重命名")
        w.styleMask = [.titled, .closable, .resizable]
        w.isReleasedWhenClosed = false
        w.delegate = self
        if window == nil { w.setContentSize(NSSize(width: 640, height: 520)); w.center() }
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { model = nil; onClosed?() }
}
