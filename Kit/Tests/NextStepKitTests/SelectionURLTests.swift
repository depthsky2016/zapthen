import XCTest
@testable import NextStepKit

final class SelectionURLTests: XCTestCase {
    private func parse(_ s: String) -> Result<SelectRequest, SelectionURL.ParseError> {
        SelectionURL.parse(URL(string: s)!)
    }

    func testFullParameters() throws {
        let r = try parse("nextstep://select?text=Hello%20world&app=com.apple.Safari&url=https%3A%2F%2Fexample.com%2Fa%3Fb%3D1&dry=1").get()
        XCTAssertEqual(r.text, "Hello world")
        XCTAssertEqual(r.app, "com.apple.Safari")
        XCTAssertEqual(r.url, "https://example.com/a?b=1")
        XCTAssertTrue(r.dry)
        XCTAssertEqual(r.source, "popclip")
    }

    func testChineseAndNewlinesDecoded() throws {
        let r = try parse("nextstep://select?text=%E6%98%8E%E5%A4%A9%E4%B8%8B%E5%8D%883%E7%82%B9%0A%E5%BC%80%E4%BC%9A").get()
        XCTAssertEqual(r.text, "明天下午3点\n开会")
        XCTAssertFalse(r.dry)
        XCTAssertNil(r.app)
    }

    func testPlusIsKeptLiteral() throws {
        let r = try parse("nextstep://select?text=a%2Bb%20c").get()
        XCTAssertEqual(r.text, "a+b c")
    }

    func testEmptyParamsBecomeNil() throws {
        let r = try parse("nextstep://select?text=hi&app=&url=").get()
        XCTAssertNil(r.app)
        XCTAssertNil(r.url)
    }

    func testErrors() {
        XCTAssertEqual(parse("https://select?text=hi"), .failure(.wrongScheme))
        XCTAssertEqual(parse("nextstep://other?text=hi"), .failure(.unknownHost("other")))
        XCTAssertEqual(parse("nextstep://select?text=%20%20"), .failure(.emptyText))
        XCTAssertEqual(parse("nextstep://select"), .failure(.emptyText))
    }

    func testTextIsCapped() throws {
        let long = String(repeating: "a", count: SelectionURL.maxTextLength + 500)
        let r = try parse("nextstep://select?text=\(long)").get()
        XCTAssertEqual(r.text.count, SelectionURL.maxTextLength)
    }

    func testSrcAndDryVariants() throws {
        XCTAssertEqual(try parse("nextstep://select?text=x&src=hotkey").get().source, "hotkey")
        XCTAssertFalse(try parse("nextstep://select?text=x&dry=0").get().dry)
        XCTAssertTrue(try parse("nextstep://select?text=x&dry=true").get().dry)
    }
}
