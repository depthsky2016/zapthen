import XCTest
@testable import NextStepKit

final class RankerTests: XCTestCase {
    private func top(_ text: String, app: String? = nil, history: HistoryStats = .empty, n: Int = 1) -> [ActionID] {
        Array(Ranker.rank(profile: ContentClassifier.classify(text), app: app, history: history).prefix(n).map(\.action))
    }

    func testURLFirstOpensLink() {
        XCTAssertEqual(top("https://example.com/post"), [.openURL])
        XCTAssertEqual(top("apple.com", app: "com.apple.Safari"), [.openURL])
    }

    func testOpenURLOnlyForURLs() {
        let ranking = Ranker.rank(profile: ContentClassifier.classify("serendipity"), app: nil).map(\.action)
        XCTAssertFalse(ranking.contains(.openURL))
        XCTAssertEqual(ranking.count, ActionID.allCases.count - 2 - ActionConfig.defaultHidden.count, "除了「打开链接」和只在输入框里出现的「改写」，默认收起的 Kagi 也不在里面")
    }

    func testEnglishWordTranslatesFirst() {
        XCTAssertEqual(top("serendipity"), [.translate])
        XCTAssertEqual(top("loose coupling", app: "com.apple.Safari"), [.translate])
    }

    func testDateGoesToCalendar() {
        XCTAssertEqual(top("明天下午3点和老王开会"), [.calendar])
    }

    func testTodoSentence() {
        XCTAssertEqual(top("记得把合同发给法务确认"), [.todo])
        XCTAssertEqual(top("记得周五前把报销单交给财务", n: 2).first, .todo)
    }

    func testLongEnglishInDevToolAsks() {
        let p = String(repeating: "This function walks the tree and collects every leaf node. ", count: 4)
        XCTAssertEqual(top(p), [.translate])                         // 没有 App 线索：英文 → 翻译
        XCTAssertEqual(top(p, app: "com.apple.dt.Xcode"), [.ask])     // 在 Xcode 里：问一下
    }

    func testLongChineseAsksThenFlomo() {
        let zh = String(repeating: "这是一段很长的中文内容，需要被理解。", count: 8)
        XCTAssertEqual(top(zh, n: 2), [.ask, .flomo])
    }

    func testMailBoostsTodoAndCalendar() {
        let plain = Ranker.rank(profile: ContentClassifier.classify("请确认一下报价单"), app: nil)
        let mail = Ranker.rank(profile: ContentClassifier.classify("请确认一下报价单"), app: "com.apple.mail")
        func score(_ r: [RankedAction], _ a: ActionID) -> Double { r.first { $0.action == a }!.score }
        XCTAssertEqual(score(mail, .todo) - score(plain, .todo), 25)
        XCTAssertEqual(score(mail, .calendar) - score(plain, .calendar), 20)
    }

    func testDeterministicTieBreak() {
        let a = Ranker.rank(profile: ContentClassifier.classify("serendipity"), app: nil).map(\.action)
        let b = Ranker.rank(profile: ContentClassifier.classify("serendipity"), app: nil).map(\.action)
        XCTAssertEqual(a, b)
    }

    func testHistoryCanFlipTopChoice() {
        let none = top("serendipity", app: "com.apple.Safari")
        XCTAssertEqual(none, [.translate])
        // 在 Safari 里选单词，十次里十次都是记到 flomo
        let h = HistoryStats(contextual: [.flomo: 10], global: [.flomo: 10])
        XCTAssertEqual(top("serendipity", app: "com.apple.Safari", history: h), [.flomo])
    }

    func testOneOffHistoryDoesNotFlip() {
        let h = HistoryStats(contextual: [.flomo: 1], global: [.flomo: 1])
        XCTAssertEqual(top("serendipity", app: "com.apple.Safari", history: h), [.translate])
    }

    func testPanelShowsAllAvailableUpToMax() {
        let m = MainActor.assumeIsolated {
            PanelModel(selection: "x", sourceApp: nil, ranking: Ranker.rank(profile: ContentClassifier.classify("https://a.com"), app: nil).map(\.action))
        }
        MainActor.assumeIsolated { XCTAssertEqual(m.rows.count, min(ActionID.builtins.count - 1 - ActionConfig.defaultHidden.count, RankingRules.maxVisible)) }   // 「改写」只在输入框里
    }

    func testBarOrderPullsCopyIntoLastVisibleSlot() {
        let r: [ActionID] = [.translate, .lookup, .ask, .google, .copy, .flomo]
        XCTAssertEqual(Ranker.barOrder(r, count: 4, smartRanking: true), [.translate, .lookup, .ask, .copy, .google, .flomo])
        XCTAssertEqual(Ranker.barOrder(r, count: 3, smartRanking: true).prefix(3), [.translate, .lookup, .copy])
    }

    func testBarOrderLeavesOtherCasesAlone() {
        let inside: [ActionID] = [.translate, .copy, .ask, .google, .flomo]
        XCTAssertEqual(Ranker.barOrder(inside, count: 4, smartRanking: true), inside)                         // 复制已在小条里
        let far: [ActionID] = [.translate, .lookup, .ask, .google, .copy]
        XCTAssertEqual(Ranker.barOrder(far, count: 4, smartRanking: false), far)                              // 智能排序关：严格按用户顺序
        let hidden: [ActionID] = [.translate, .lookup, .ask, .google, .flomo]
        XCTAssertEqual(Ranker.barOrder(hidden, count: 4, smartRanking: true), hidden)                         // 复制被隐藏：不硬塞
        XCTAssertEqual(Ranker.barOrder([], count: 4, smartRanking: true), [])
    }
}
