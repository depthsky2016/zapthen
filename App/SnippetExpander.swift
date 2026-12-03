import AppKit
import Carbon.HIToolbox
import NextStepKit

// 卡 18：片段缩写展开的键盘监听。**全仓唯一一个监听键盘的文件**（STATUS 合规约束第二例外）：
// - 只在「输入缩写自动展开」打开、且有输入监控权限时才创建；关着时进程里没有任何键盘监听；
// - `.listenOnly`：只听不拦，按键照常送到目标 App；
// - 字符只交给内存里的 `ExpansionEngine`（最近 16 个字符），匹配到缩写后向外只交出「哪条缩写」，不交出按键；
// - 本文件不写文件、不打日志、不上报遥测、不碰剪贴板（scripts/keylog_guard.sh 机检）。
@MainActor
final class SnippetExpander {
    /// 我们自己补发的退格带这个标记，监听里直接跳过（见 SnippetExpandPerformer）
    static let syntheticMarker: Int64 = 0x5A41_5054

    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var engine = ExpansionEngine()

    /// 匹配到一条缩写（只含 id 与缩写本身，来自用户自己写的片段）
    var onMatch: ((AbbrEntry) -> Void)?
    /// 收到 ⌘Z（展开后短时间内用来「撤销回缩写」）
    var onUndoKey: (() -> Void)?
    /// 安全输入 / 名单里的 App / 输入法组字：返回 true 时整段不处理，缓冲清空
    var isSuppressed: () -> Bool = { false }

    var isRunning: Bool { port != nil }

    func setEntries(_ entries: [AbbrEntry]) { engine.entries = entries; engine.reset() }
    func resetBuffer() { engine.reset() }

    /// 装上监听。返回 false = 系统没给（多半是输入监控还没生效）
    func start() -> Bool {
        guard port == nil else { return true }
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.leftMouseDown.rawValue)
            | (1 << CGEventType.rightMouseDown.rawValue) | (1 << CGEventType.otherMouseDown.rawValue)
        guard let p = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                        eventsOfInterest: mask, callback: snippetExpanderCallback,
                                        userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        let src = CFMachPortCreateRunLoopSource(nil, p, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: p, enable: true)
        port = p; source = src
        return true
    }

    func stop() {
        if let p = port { CGEvent.tapEnable(tap: p, enable: false); CFMachPortInvalidate(p) }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        port = nil; source = nil
        engine.reset()
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let p = port { CGEvent.tapEnable(tap: p, enable: true) }
            engine.reset()
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            engine.reset()
        case .keyDown:
            if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticMarker { return }
            if isSuppressed() { engine.reset(); return }
            let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
            let flags = event.flags
            if flags.contains(.maskCommand) || flags.contains(.maskControl) {
                if code == kVK_ANSI_Z, flags.contains(.maskCommand), !flags.contains(.maskShift) { onUndoKey?() }
                engine.reset()
                return
            }
            switch code {
            case kVK_Delete: _ = engine.feed(.backspace); return
            case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Tab, kVK_Escape, kVK_ForwardDelete, kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown,
                 kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow:
                engine.reset(); return
            default: break
            }
            var length = 0
            var chars = [UniChar](repeating: 0, count: 8)
            event.keyboardGetUnicodeString(maxStringLength: 8, actualStringLength: &length, unicodeString: &chars)
            guard length > 0 else { return }
            if let hit = engine.feed(.chars(String(utf16CodeUnits: chars, count: length))) { onMatch?(hit) }
        default:
            break
        }
    }
}

private let snippetExpanderCallback: CGEventTapCallBack = { _, type, event, refcon in
    if let refcon {
        let me = Unmanaged<SnippetExpander>.fromOpaque(refcon).takeUnretainedValue()
        MainActor.assumeIsolated { me.handle(type: type, event: event) }
    }
    return Unmanaged.passUnretained(event)         // 只听不拦
}
