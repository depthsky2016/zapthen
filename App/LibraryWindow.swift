import AppKit
import SwiftUI
import NextStepKit

/// 卡 15：「剪贴板与笔记」独立窗口。普通窗口，由用户从菜单栏 / 随手面板 / 设置里打开时才显示并激活（和设置窗口一样），
/// 其余时候不出现；窗口大小由系统记住（frame autosave），所在标签由 `LibraryModel` 记住。
@MainActor
final class LibraryWindowController: NSObject, NSWindowDelegate {
    private(set) var model: LibraryModel
    private var window: NSWindow?
    /// 打开窗口前的前台 App（bundle id）：「贴到前台」关窗后贴回它
    private(set) var targetApp: String?
    /// 窗口开着时每 2 秒刷新一次列表（新复制的东西自己出现）
    private var refresh: Timer?

    init(model: LibraryModel) {
        self.model = model
        super.init()
    }

    var isVisible: Bool { window?.isVisible == true }

    /// 打开（或把已开的窗口带到前面）。`tab` 非 nil 时切到那个标签
    func show(tab: LibraryWindowTab?) {
        let own = Bundle.main.bundleIdentifier
        if let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier != own, let id = front.bundleIdentifier {
            targetApp = id
        }
        if window == nil {
            let host = NSHostingController(rootView: LibraryView(model: model))
            let w = NSWindow(contentViewController: host)
            w.title = L("剪贴板与笔记")
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.isReleasedWhenClosed = false
            w.contentMinSize = NSSize(width: 780, height: 500)
            w.delegate = self
            if !w.setFrameUsingName("ZapthenLibraryWindow") {
                w.setContentSize(NSSize(width: 900, height: 620))
                w.center()
            }
            w.setFrameAutosaveName("ZapthenLibraryWindow")
            window = w
        }
        if let tab { model.tab = tab }
        model.reload()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        if refresh == nil {
            refresh = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { if self?.window?.isVisible == true { self?.model.reload() } }
            }
            refresh?.tolerance = 0.5
        }
    }

    /// 关窗（贴到前台之前）
    func hide() {
        model.finishEditing()
        window?.orderOut(nil)
        refresh?.invalidate()
        refresh = nil
    }

    func retitle() { window?.title = L("剪贴板与笔记") }

    func windowWillClose(_ notification: Notification) {
        model.finishEditing()
        refresh?.invalidate()
        refresh = nil
    }
}
