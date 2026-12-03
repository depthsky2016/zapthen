import AppKit
import NextStepKit

// 0.32.0（卡 32）：发送的系统一侧。
// 发到聊天 App 只有三步：写剪贴板 → 把那个 App 带到前台 → 按它「编辑 → 粘贴」菜单项。
// 绝不按回车、不合成任何键鼠事件（误发零容忍）——回车留给用户自己按。这个文件里不许出现按键事件（单测扫描源码）。

@MainActor
final class ClipChatEnvironment: ChatSendEnvironment {
    private let write: () -> Bool
    init(write: @escaping () -> Bool) { self.write = write }

    func writeClipboard() -> Bool { write() }

    func activate(bundleID: String) async -> Bool {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return false }
        let ok = app.activate()
        try? await Task.sleep(nanoseconds: 250_000_000)         // 等它真的成为前台，菜单才按得动
        return ok
    }

    func pasteViaMenu(bundleID: String) async -> PasteMenuResult {
        switch SelectionReader.performEdit(.paste, bundleID: bundleID) {
        case .done: return .done
        case .disabled: return .disabled
        case .notFound: return .notFound
        }
    }
}

/// 系统共享菜单：在鼠标旁放一个看不见的小窗当锚点，弹 `NSSharingServicePicker`（隔空投送、信息、邮件、备忘录…系统给什么就是什么）。
/// 小窗不激活 Zapthen；选完（或点别处取消）后自己收掉。
@MainActor
final class ClipSharePresenter: NSObject, NSSharingServicePickerDelegate {
    private var anchor: NSPanel?
    private var picker: NSSharingServicePicker?
    var onShared: (() -> Void)?

    func present(items: [Any], near point: NSPoint) {
        guard !items.isEmpty else { return }
        let p = NSPanel(contentRect: NSRect(x: point.x, y: point.y, width: 2, height: 2), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.orderFrontRegardless()
        anchor = p
        let picker = NSSharingServicePicker(items: items)
        picker.delegate = self
        self.picker = picker
        if let v = p.contentView { picker.show(relativeTo: v.bounds, of: v, preferredEdge: .minY) }
    }

    nonisolated func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        Task { @MainActor in
            if service != nil { self.onShared?() }
            // 给系统一点时间把选中的服务（信息、邮件…）接过去，再收掉锚点小窗
            try? await Task.sleep(nanoseconds: 800_000_000)
            self.anchor?.orderOut(nil)
            self.anchor = nil
            self.picker = nil
        }
    }
}
