import AppKit
import SwiftUI
import NextStepKit

/// 0.20.0：「小工具」独立窗口（原来面板里的计算稿纸换成它）。普通窗口，由用户从菜单栏 / 随手面板打开时才显示并激活，
/// 其余时候不出现；窗口大小由系统记住（frame autosave）；最后用的工具和输入存在 UserDefaults（见 ToolsPrefsStore）。
@MainActor
final class ToolsWindowController: NSObject, NSWindowDelegate {
    let model: ToolsWindowModel
    private var window: NSWindow?
    private var keyMonitor: Any?

    init(model: ToolsWindowModel) {
        self.model = model
        super.init()
    }

    var isVisible: Bool { window?.isVisible == true }

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: ToolsWindowView(model: model))
            let w = NSWindow(contentViewController: host)
            w.title = L("小工具")
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.isReleasedWhenClosed = false
            w.contentMinSize = NSSize(width: 700, height: 460)
            w.delegate = self
            if !w.setFrameUsingName("ZapthenToolsWindow") {
                w.setContentSize(NSSize(width: 780, height: 560))
                w.center()
            }
            w.setFrameAutosaveName("ZapthenToolsWindow")
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        installKeyMonitor()
    }

    func hide() {
        window?.orderOut(nil)
        removeKeyMonitor()
    }

    func windowWillClose(_ notification: Notification) { removeKeyMonitor() }

    /// 0.22.0 H6：窗口键盘流。只在这扇窗是 key 窗口时拦：⌘C 复制答案（文本里有选区时还给系统）、⌘↩ 贴回刚才的 App、⌘1～9 切工具、⌘F 过滤、Esc 先清过滤再关窗
    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let w = self.window, w.isKeyWindow else { return event }
            let editor = w.firstResponder as? NSTextView
            let f = event.modifierFlags
            guard let key = ToolsWindowKeys.action(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers,
                                                   command: f.contains(.command), option: f.contains(.option), control: f.contains(.control), shift: f.contains(.shift),
                                                   textSelection: (editor?.selectedRange().length ?? 0) > 0, composing: editor?.hasMarkedText() ?? false) else { return event }
            return self.model.perform(key) ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
    }

    func retitle() { window?.title = L("小工具") }
}
