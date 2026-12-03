import AppKit
import ApplicationServices
import Carbon.HIToolbox
import NextStepKit

// 卡 18：缩写匹配到之后的替换层。拿到的只有「哪条缩写、展开成什么」，看不到任何按键。
// 优先走辅助功能：读焦点输入框的文字和光标，确认光标前正是这条缩写，再把它换成展开文字（走对方 App 自己的插入路径，所以能进它的撤销栈）；
// 读不到 / 写不了（Electron、终端等）才退回：补发 N 个退格 + 写自有标记的剪贴板 + 按「编辑 → 粘贴」菜单项 + 还原剪贴板（不合成 ⌘V）。
// 日志只记「走了哪条路、成不成功」，不记缩写和内容。

/// 真实输入框：辅助功能元素
final class AXExpansionTarget: ExpansionTarget {
    let element: AXUIElement
    init(_ element: AXUIElement) { self.element = element }

    /// 前台 App 当前焦点元素。secure = 它是密码框（调用方直接放弃）
    static func focused() -> (target: AXExpansionTarget, secure: Bool)? {
        guard AXIsProcessTrusted(), let front = NSWorkspace.shared.frontmostApplication else { return nil }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.3)
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &ref) == .success, let ref else { return nil }
        let el = ref as! AXUIElement
        AXUIElementSetMessagingTimeout(el, 0.3)
        var sub: CFTypeRef?
        _ = AXUIElementCopyAttributeValue(el, kAXSubroleAttribute as CFString, &sub)
        let secure = (sub as? String) == "AXSecureTextField"
        return (AXExpansionTarget(el), secure)
    }

    var fieldText: String? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &v) == .success else { return nil }
        return v as? String
    }

    var selection: NSRange? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &v) == .success, let v,
              CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var r = CFRange()
        guard AXValueGetValue(v as! AXValue, .cfRange, &r), r.location >= 0, r.length >= 0 else { return nil }
        return NSRange(location: r.location, length: r.length)
    }

    func setSelection(_ r: NSRange) -> Bool {
        var cf = CFRange(location: r.location, length: r.length)
        guard let v = AXValueCreate(.cfRange, &cf) else { return false }
        return AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, v) == .success
    }

    func replaceSelection(with s: String) -> Bool {
        AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, s as CFString) == .success
    }
}

/// 什么时候整段不处理
enum ExpansionGuard {
    /// 安全输入（密码框 / 终端安全键盘输入）、「这些 App 里不出现 Zapthen」名单里的前台 App、
    /// 非 ASCII 输入法（中文等输入法组字时，打的字不是直接进输入框）
    static func isSuppressed(excluded: Set<String>) -> Bool {
        if IsSecureEventInputEnabled() { return true }
        if let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, excluded.contains(id) { return true }
        return !inputSourceIsASCIICapable()
    }

    static func inputSourceIsASCIICapable() -> Bool {
        guard let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let p = TISGetInputSourceProperty(src, kTISPropertyInputSourceIsASCIICapable) else { return true }
        return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(p).takeUnretainedValue())
    }
}

@MainActor
final class SnippetExpandPerformer {
    private let service: SnippetService
    private let ownPasteboard: ClipPasteboard
    private let clipboardForPlaceholder: () -> String?
    private let report: (TelemetryEvent.ExpandVia, TelemetryEvent.ExpandResult) -> Void
    /// 退回路径展开后 3 秒内按 ⌘Z，要把缩写写回去
    private var lastFallback: (abbr: String, at: Date)?
    static let undoWindow: TimeInterval = 3

    init(service: SnippetService, ownPasteboard: ClipPasteboard, clipboardForPlaceholder: @escaping () -> String?,
         report: @escaping (TelemetryEvent.ExpandVia, TelemetryEvent.ExpandResult) -> Void) {
        self.service = service; self.ownPasteboard = ownPasteboard
        self.clipboardForPlaceholder = clipboardForPlaceholder; self.report = report
    }

    func expand(_ hit: AbbrEntry) {
        guard let rec = service.list().first(where: { $0.id == hit.id }), let body = service.body(of: rec) else { report(.ax, .failed); return }
        let rendered = SnippetTemplate.render(body, clipboard: clipboardForPlaceholder)
        attempt(hit, rendered, retries: 1, delay: 0.05)
    }

    /// 监听是 listenOnly：按键和我们同时在路上，等最后一个字符落进输入框再动手
    private func attempt(_ hit: AbbrEntry, _ rendered: RenderedSnippet, retries: Int, delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            guard let (target, secure) = AXExpansionTarget.focused() else { self.fallback(hit, rendered); return }
            if secure { return }
            switch ExpansionPlanner.apply(abbr: hit.abbr, rendered: rendered, to: target) {
            case .replaced: self.report(.ax, .ok)
            case .unsupported: self.fallback(hit, rendered)
            case .mismatch:
                if retries > 0 { self.attempt(hit, rendered, retries: retries - 1, delay: 0.07) } else { self.report(.ax, .failed) }
            case .failed: self.report(.ax, .failed)
            }
        }
    }

    // MARK: 退回路径：退格 + 菜单粘贴

    private func fallback(_ hit: AbbrEntry, _ rendered: RenderedSnippet) {
        guard AXIsProcessTrusted() else { report(.fallback, .failed); return }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let n = hit.abbr.count
        postBackspaces(n)
        let wait = 0.05 + 0.006 * Double(n)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self else { return }
            guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == front else { self.report(.fallback, .failed); return }
            let ok = self.pasteViaMenu(rendered.text, bundleID: front)
            if ok {
                self.lastFallback = (hit.abbr, Date())
                self.report(.fallback, .ok)
                if let off = rendered.cursorOffset { self.moveCursorBack(by: (rendered.text as NSString).length - off) }
            } else {
                self.report(.fallback, .failed)
            }
        }
    }

    /// 写自有标记的剪贴板、按目标 App 的「编辑 → 粘贴」菜单项、稍后还原原来的剪贴板
    private func pasteViaMenu(_ text: String, bundleID: String?) -> Bool {
        let sys = SystemPasteboard()
        let snapshot = sys.snapshot()
        ownPasteboard.writeText(text, own: true)
        let ok = SelectionReader.performEdit(.paste, bundleID: bundleID) == .done
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { sys.restore(snapshot) }
        return ok
    }

    /// {cursor}：退回路径里只能靠辅助功能挪光标（不补发方向键）；读不到就停在末尾
    private func moveCursorBack(by n: Int) {
        guard n > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            guard let (target, secure) = AXExpansionTarget.focused(), !secure, let sel = target.selection, sel.length == 0, sel.location >= n else { return }
            _ = target.setSelection(NSRange(location: sel.location - n, length: 0))
        }
    }

    private func postBackspaces(_ n: Int) {
        let src = CGEventSource(stateID: .combinedSessionState)
        for _ in 0..<n {
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_Delete), keyDown: down) else { continue }
                e.setIntegerValueField(.eventSourceUserData, value: SnippetExpander.syntheticMarker)
                e.post(tap: .cghidEventTap)
            }
        }
    }

    // MARK: ⌘Z

    /// 退回路径展开后 3 秒内收到 ⌘Z：对方的撤销只会撤掉粘贴，缩写已被退格删掉，这里把缩写写回去
    func handleUndoKey() {
        guard let last = lastFallback, Date().timeIntervalSince(last.at) < Self.undoWindow else { return }
        lastFallback = nil
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, NSWorkspace.shared.frontmostApplication?.bundleIdentifier == front else { return }
            self.report(.fallback, self.pasteViaMenu(last.abbr, bundleID: front) ? .undone : .failed)
        }
    }
}
