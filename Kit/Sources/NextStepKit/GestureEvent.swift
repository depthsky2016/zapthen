import AppKit

/// 把全局 NSEvent 压成状态机的抽象事件。
/// 🔴 NSEvent 的 `clickCount` 只对鼠标事件有效、`keyCode` 只对键盘事件有效，对别的类型取值会抛 NSInternalInconsistencyException
/// （全局监听回调里抛了只会被 AppKit 吞掉并打一段堆栈，表现为「完全没反应」）。所以每个属性只在对应类型里读。
public struct GestureEvent {
    public let type: NSEvent.EventType
    public let clickCount: Int
    public let shift: Bool
    public let keyCode: UInt16
    public let location: CGPoint
    /// 滚轮 / 触控板滚动的位移（只对 scrollWheel 读）。手指搭上触控板、惯性滚动被按停时，系统会发位移为 0 的滚动事件
    /// （相位 mayBegin / ended / cancelled），屏幕上什么都没动——这类事件不算「滚动」，不收小条、不取消按住。
    public let scrollDelta: CGFloat

    public init(_ e: NSEvent, location: CGPoint = NSEvent.mouseLocation) {
        type = e.type
        switch e.type {
        case .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .otherMouseDown:
            clickCount = e.clickCount
        default: clickCount = 0
        }
        keyCode = e.type == .keyDown ? e.keyCode : 0
        scrollDelta = e.type == .scrollWheel ? abs(e.scrollingDeltaX) + abs(e.scrollingDeltaY) : 0
        shift = e.modifierFlags.contains(.shift)
        self.location = location
    }

    /// 不认识的类型返回 nil
    public var detectorEvent: SelectionDetector.Event? {
        switch type {
        case .leftMouseDown: return .mouseDown(clickCount: max(clickCount, 1), point: location)
        case .rightMouseDown, .otherMouseDown: return .secondaryMouseDown(point: location)
        case .leftMouseDragged: return .mouseDragged(point: location)
        case .leftMouseUp: return .mouseUp(clickCount: max(clickCount, 1), point: location, shift: shift)
        case .scrollWheel: return scrollDelta > 0 ? .scroll : nil
        case .keyDown: return .keyDown(keyCode: keyCode)
        default: return nil
        }
    }

    public var isLeftMouseDown: Bool { type == .leftMouseDown }
    public var isLeftMouseUp: Bool { type == .leftMouseUp }
}
