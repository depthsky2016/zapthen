import XCTest
import AppKit
@testable import NextStepKit

/// 回归：全局监听里对键盘事件读 clickCount、对鼠标事件读 keyCode 会抛异常，导致小条完全不弹（0.2.0 真机事故）。
/// 这里用 NSEvent 对象（只构造，不投递）逐种类型走一遍映射，任何一种抛异常测试就会崩。
final class GestureEventTests: XCTestCase {
    private let p = CGPoint(x: 10, y: 20)

    private func mouse(_ type: NSEvent.EventType, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }

    func testMouseEventsMap() {
        XCTAssertEqual(GestureEvent(mouse(.leftMouseDown, clicks: 2), location: p).detectorEvent, .mouseDown(clickCount: 2, point: p))
        XCTAssertEqual(GestureEvent(mouse(.leftMouseDragged), location: p).detectorEvent, .mouseDragged(point: p))
        XCTAssertEqual(GestureEvent(mouse(.leftMouseUp, clicks: 3), location: p).detectorEvent, .mouseUp(clickCount: 3, point: p, shift: false))
        XCTAssertEqual(GestureEvent(mouse(.leftMouseUp, flags: .shift), location: p).detectorEvent, .mouseUp(clickCount: 1, point: p, shift: true))
        XCTAssertEqual(GestureEvent(mouse(.rightMouseDown), location: p).detectorEvent, .secondaryMouseDown(point: p))
    }

    func testKeyEventDoesNotTouchClickCount() {
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                 characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 53)!
        XCTAssertEqual(GestureEvent(e, location: p).detectorEvent, .keyDown(keyCode: 53))
    }

    func testScrollEventDoesNotTouchClickCountOrKeyCode() throws {
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 5, wheel2: 0, wheel3: 0))
        let e = try XCTUnwrap(NSEvent(cgEvent: cg))
        XCTAssertEqual(e.type, .scrollWheel)
        XCTAssertEqual(GestureEvent(e, location: p).detectorEvent, .scroll)
    }

    func testZeroDeltaScrollIsNotAScroll() throws {
        // 手指搭上触控板 / 按停惯性滚动时系统发的滚动事件位移为 0：不收小条、不取消按住
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: 0, wheel3: 0))
        XCTAssertNil(GestureEvent(try XCTUnwrap(NSEvent(cgEvent: cg)), location: p).detectorEvent)
    }

    func testMouseMovedIgnored() {
        let e = NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
        XCTAssertNil(GestureEvent(e, location: p).detectorEvent)
    }
}
