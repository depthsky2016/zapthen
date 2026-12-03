import XCTest
@testable import NextStepKit

final class ActionLinksTests: XCTestCase {
    func testSearchLinks() {
        XCTAssertEqual(ActionLinks.google("a b&c")?.absoluteString, "https://www.google.com/search?q=a%20b%26c")
        XCTAssertEqual(ActionLinks.kagi("c++ 模板")?.host, "kagi.com")
        XCTAssertTrue(ActionLinks.kagi("c++")!.absoluteString.hasSuffix("q=c%2B%2B"))
    }

    func testFantastical() {
        let u = ActionLinks.fantastical(sentence: "明天下午3点开会\n带电脑", notes: "来自 Mail")!
        XCTAssertEqual(u.scheme, "x-fantastical3")
        XCTAssertEqual(u.host, "parse")
        let items = URLComponents(url: u, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(items.first { $0.name == "sentence" }?.value, "明天下午3点开会")
        XCTAssertEqual(items.first { $0.name == "notes" }?.value, "来自 Mail")
    }

    func testDayOne() {
        let d = ActionLinks.dayOne(entry: "一段话\n第二行")!
        XCTAssertEqual(d.absoluteString, "dayone://post?entry=%E4%B8%80%E6%AE%B5%E8%AF%9D%0A%E7%AC%AC%E4%BA%8C%E8%A1%8C")
    }

    func testOpenableAddsScheme() {
        XCTAssertEqual(ActionLinks.openable("apple.com/mac")?.absoluteString, "https://apple.com/mac")
        XCTAssertEqual(ActionLinks.openable("  http://a.com/x ")?.absoluteString, "http://a.com/x")
    }

    func testOneLine() {
        XCTAssertEqual(ActionLinks.oneLine("a   b\nc", limit: 10), "a b")
        XCTAssertEqual(ActionLinks.oneLine(String(repeating: "x", count: 300), limit: 200).count, 200)
    }

    func testFlomoSanitizeAndContent() {
        XCTAssertEqual(ActionLinks.flomoSanitize("<6 月 >实缴"), "＜6 月 ＞实缴")
        let c = ActionLinks.flomoContent(text: " 选中的话 <b> ", app: "com.apple.Safari", url: "https://a.com/x")
        XCTAssertEqual(c, "选中的话 ＜b＞\n\n🔗 https://a.com/x\n\n#zapthen")
        // 带标题：和「摘录」同一种出处；网址里的跟踪参数清掉，标题里的浏览器后缀去掉
        let t = ActionLinks.flomoContent(text: "原文", app: "Safari", url: "https://mp.weixin.qq.com/s/abc?scene=1&click_id=3", title: "文章标题 — Safari")
        XCTAssertEqual(t, "原文\n\n🔗 《文章标题》https://mp.weixin.qq.com/s/abc\n\n#zapthen")
        XCTAssertEqual(ActionLinks.flomoContent(text: "原文", app: "微信", url: nil, title: "标题"), "原文\n\n🔗 《标题》· 微信\n\n#zapthen")
        XCTAssertFalse(c.contains("<"))
        XCTAssertEqual(ActionLinks.flomoContent(text: "hi", app: nil, url: nil), "hi\n\n#zapthen")
    }
}
