import XCTest
@testable import NextStepKit

final class ClassifierTests: XCTestCase {
    private func kinds(_ s: String) -> Set<ContentKind> { ContentClassifier.classify(s).kinds }

    func testURLs() {
        for s in ["https://example.com/a?b=1", "http://localhost:3000", "www.apple.com", "apple.com/mac", "example.org", "nextstep://select?text=1"] {
            XCTAssertEqual(kinds(s), [.url], s)
        }
        for s in ["e.g.", "file.txt", "hello world.com is good", "3.14", "v1.2.3"] {
            XCTAssertFalse(kinds(s).contains(.url), s)
        }
    }

    func testEnglishShortPhrase() {
        XCTAssertEqual(kinds("serendipity"), [.english, .shortPhrase])
        XCTAssertEqual(kinds("loose coupling"), [.english, .shortPhrase])
    }

    func testChineseShortPhrase() {
        XCTAssertEqual(kinds("第一性原理"), [.chinese, .shortPhrase])
    }

    func testLongParagraph() {
        let p = String(repeating: "This is a sentence about something. ", count: 6)
        XCTAssertTrue(kinds(p).contains(.longParagraph))
        XCTAssertTrue(kinds(p).contains(.english))
        let zh = String(repeating: "这是一段很长的中文内容。", count: 12)
        XCTAssertTrue(kinds(zh).contains(.longParagraph))
        XCTAssertTrue(kinds(zh).contains(.chinese))
    }

    func testMultilineMediumIsLong() {
        XCTAssertTrue(kinds("第一行内容在这里，写得比较长一点，再多写几个字凑数，这一行足够长了\n第二行内容也在这里，同样很长，也多写几个字凑数，这一行也一样\n第三行内容").contains(.longParagraph))
    }

    func testSentence() {
        let k = kinds("The quick brown fox jumps over the lazy dog today.")
        XCTAssertTrue(k.contains(.sentence))
        XCTAssertTrue(k.contains(.english))
    }

    func testDates() {
        for s in ["明天下午3点和老王开会", "周五 15:00", "10月20日", "下周三上午十点", "2026-10-21", "3点半", "tomorrow at 5pm"] {
            XCTAssertTrue(kinds(s).contains(.dateTime), s)
        }
        for s in ["serendipity", "第一性原理"] {
            XCTAssertFalse(kinds(s).contains(.dateTime), s)
        }
    }

    func testDateInsideLongTextIsNotDateTime() {
        let long = String(repeating: "这是一大段背景介绍，", count: 12) + "会议定在明天下午3点。"
        XCTAssertFalse(kinds(long).contains(.dateTime))
    }

    func testTodoLike() {
        for s in ["记得周五前把报销单交给财务", "需要确认供应商的报价", "- [ ] 写周报", "TODO: refactor the parser", "Remind me to call Alice", "别忘了带证件", "follow up with the vendor"] {
            XCTAssertTrue(kinds(s).contains(.todoLike), s)
        }
        for s in ["serendipity", "今天天气不错", "https://example.com/需要"] {
            XCTAssertFalse(kinds(s).contains(.todoLike), s)
        }
    }

    func testPrimaryPriority() {
        XCTAssertEqual(ContentClassifier.classify("https://a.com").primary, .url)
        XCTAssertEqual(ContentClassifier.classify("记得周五前交报告").primary, .todoLike)
        XCTAssertEqual(ContentClassifier.classify("明天下午3点开会").primary, .dateTime)
        XCTAssertEqual(ContentClassifier.classify("serendipity").primary, .shortPhrase)
    }

    func testEmptyIsSafe() {
        XCTAssertEqual(ContentClassifier.classify("   ").primary, .sentence)
    }
}
