import XCTest
@testable import NextStepKit

private final class FakePasteboard: PasteboardLike {
    var changeCount = 0
    var items: [[String: Data]]
    init(items: [[String: Data]]) { self.items = items }
    func snapshot() -> [[String: Data]] { items }
    func restore(_ items: [[String: Data]]) { self.items = items; changeCount += 1 }
    func string() -> String? { items.first?["public.utf8-plain-text"].flatMap { String(data: $0, encoding: .utf8) } }
    func set(_ s: String) { items = [["public.utf8-plain-text": Data(s.utf8)]]; changeCount += 1 }
}

final class CopyFallbackTests: XCTestCase {
    func testReadsSelectionAndRestoresOriginalClipboard() {
        let pb = FakePasteboard(items: [["public.utf8-plain-text": Data("用户原来复制的内容".utf8), "public.html": Data("<b>x</b>".utf8)]])
        let original = pb.items
        let r = CopyFallback.read(pasteboard: pb, trigger: { pb.set("选中的字"); return true }, pause: {})
        XCTAssertEqual(try r.get(), "选中的字")
        XCTAssertEqual(pb.items, original, "剪贴板必须还原成原来的多类型内容")
    }

    func testTriggerFailureLeavesClipboardUntouched() {
        let pb = FakePasteboard(items: [["public.utf8-plain-text": Data("keep".utf8)]])
        let count = pb.changeCount
        let r = CopyFallback.read(pasteboard: pb, trigger: { false }, pause: {})
        XCTAssertEqual(r, .failure(.triggerFailed))
        XCTAssertEqual(pb.changeCount, count)
    }

    func testClipboardUnchangedMeansNothingSelected() {
        let pb = FakePasteboard(items: [["public.utf8-plain-text": Data("keep".utf8)]])
        var pauses = 0
        let r = CopyFallback.read(pasteboard: pb, trigger: { true }, pause: { pauses += 1 }, maxChecks: 5)
        XCTAssertEqual(r, .failure(.clipboardUnchanged))
        XCTAssertEqual(pauses, 5, "最多等 maxChecks 次")
        XCTAssertEqual(pb.string(), "keep")
    }

    func testNonTextCopyStillRestores() {
        let pb = FakePasteboard(items: [["public.utf8-plain-text": Data("keep".utf8)]])
        let r = CopyFallback.read(pasteboard: pb, trigger: { pb.items = [["public.png": Data([1, 2, 3])]]; pb.changeCount += 1; return true }, pause: {})
        XCTAssertEqual(r, .failure(.notText))
        XCTAssertEqual(pb.string(), "keep")
    }
}
