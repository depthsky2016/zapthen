import AppKit

/// 非激活面板：能接收键盘，但不会把 Zapthen 变成前台 App，源 App 的选区保持。
public final class FloatingPanel: NSPanel {
    /// 返回 true 表示按键已处理
    public var keyHandler: ((NSEvent) -> Bool)?

    public init() {
        super.init(contentRect: .zero,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .popUpMenu
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false          // 阴影由 SwiftUI 自己画
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        animationBehavior = .none
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    /// 2026-12-22：这个窗口收到过几次「人动手」的事件（按键、鼠标按下、滚动）。面板先上屏、内容后补时，用它判断用户是不是已经开始用了
    public private(set) var userEventCount = 0

    public override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel: userEventCount &+= 1
        default: break
        }
        if event.type == .keyDown, keyHandler?(event) == true { return }
        super.sendEvent(event)
    }

    public override func cancelOperation(_ sender: Any?) {
        _ = keyHandler?(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                         windowNumber: 0, context: nil, characters: "\u{1b}",
                                         charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!)
    }
}
