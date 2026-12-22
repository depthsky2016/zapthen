import XCTest
import ItemsCore
@testable import NextStepKit

/// 2026-12-22 卡顿第二轮：搜索键、预演门槛、「用户动过没有」
final class LagRound2Tests: XCTestCase {
    // MARK: 搜索键

    func testFoldMatchesLikeLowercasedContains() {
        let texts = ["Hello World", "合同 2026 最终版.PDF", "ÉCOLE normale", "e\u{301}cole", "ＡＢＣ全角", "İstanbul", "Straße", "", "abc\ndef"]
        let needles = ["hello", "WORLD", "合同", "pdf", "école", "normale", "xyz", "c\nd", "", "straße", "全角"]
        for t in texts {
            for n in needles {
                let old = t.lowercased().contains(n.lowercased()) || n.isEmpty
                let new = SearchFold.contains(SearchFold.key(t), SearchFold.key(n))
                // 新写法只许比旧写法多认（合成形式不同的同一个字），不许漏
                if old { XCTAssertTrue(new, "漏了：「\(t)」里找「\(n)」") }
            }
        }
        // 分解形式的「é」和合成形式的互相找得到
        XCTAssertTrue(SearchFold.contains(SearchFold.key("e\u{301}cole"), SearchFold.key("école")))
        XCTAssertTrue(SearchFold.contains(SearchFold.key("école"), SearchFold.key("e\u{301}cole")))
        XCTAssertFalse(SearchFold.contains(SearchFold.key("abc"), SearchFold.key("abcd")))
    }

    func testKeyCacheNeverServesStaleKey() {
        let cache = SearchKeyCache<Int64>()
        let first = cache.withKeys { $0(7, "Alpha") }
        XCTAssertEqual(first, "alpha")
        // 同一个 id 换了内容（数据库行号被复用）：必须重折
        let second = cache.withKeys { $0(7, "Bravo") }
        XCTAssertEqual(second, "bravo")
        // 同长度、只差一个字母也认得出
        XCTAssertEqual(cache.withKeys { $0(7, "Bravp") }, "bravp")
        XCTAssertEqual(cache.count, 1)
    }

    func testKeyCacheRespectsByteLimitAndPrune() {
        let cache = SearchKeyCache<Int64>(byteLimit: 20)
        cache.withKeys { key in
            _ = key(1, "0123456789")        // 10 + 10 = 20，刚好放得下
            _ = key(2, "abcdefghij")        // 放不下：照样返回对的键，只是不存
        }
        XCTAssertEqual(cache.count, 1)
        XCTAssertEqual(cache.withKeys { $0(2, "ABC") }, "abc")
        let big = SearchKeyCache<Int64>()
        big.withKeys { key in for i in 0..<600 { _ = key(Int64(i), "t\(i)") } }
        big.prune(keeping: Set((0..<100).map(Int64.init)), liveCount: 100)
        XCTAssertEqual(big.count, 100)
        // 多出来的不到一截：不动
        big.withKeys { key in for i in 100..<200 { _ = key(Int64(i), "t\(i)") } }
        big.prune(keeping: Set((0..<100).map(Int64.init)), liveCount: 100)
        XCTAssertEqual(big.count, 200)
    }

    func testClipAndNoteSearchStillFindByContent() {
        let now = Date()
        let clips = [ClipItem(id: 1, text: "Deploy checklist for STAGING", app: nil, timestamp: now, useCount: 0),
                     ClipItem(id: 2, text: "会议纪要：预算评审", app: nil, timestamp: now, useCount: 0),
                     ClipItem(id: 3, text: "unrelated", app: nil, timestamp: now, useCount: 0)]
        var s = PanelSearchSources(clips: clips, now: now)
        s.toolContext = ToolContext(enabled: [])
        func clipIDs(_ q: String) -> [Int64] {
            PanelSearch.run(query: q, sources: s).compactMap { if case .clip(let id, _) = $0.command { id } else { nil } }
        }
        XCTAssertEqual(clipIDs("staging"), [1])
        XCTAssertEqual(clipIDs("预算"), [2])
        XCTAssertEqual(clipIDs("zzzqqq"), [])
        // 同一个 id 的内容换了，搜索跟着换（不吃旧键）
        s.clips[2] = ClipItem(id: 3, text: "now mentions staging too", app: nil, timestamp: now, useCount: 0)
        XCTAssertEqual(clipIDs("staging"), [1, 3])
    }

    // MARK: 预演门槛

    func testRehearsalGates() {
        let now = Date()
        XCTAssertFalse(PanelRehearsal.hasRecentSummon(last: nil, now: now))
        XCTAssertTrue(PanelRehearsal.hasRecentSummon(last: now.addingTimeInterval(-3600), now: now))
        XCTAssertFalse(PanelRehearsal.hasRecentSummon(last: now.addingTimeInterval(-PanelRehearsal.recentWindow - 1), now: now))
        XCTAssertFalse(PanelRehearsal.hasRecentSummon(last: now.addingTimeInterval(60), now: now), "时钟往回拨过：不算")

        XCTAssertTrue(PanelRehearsal.shouldRun(.init()))
        XCTAssertFalse(PanelRehearsal.shouldRun(.init(overlayVisible: true)))
        XCTAssertFalse(PanelRehearsal.shouldRun(.init(appActive: true)))
        XCTAssertFalse(PanelRehearsal.shouldRun(.init(asleep: true)))
        XCTAssertFalse(PanelRehearsal.shouldRun(.init(locked: true)))
        XCTAssertFalse(PanelRehearsal.shouldRun(.init(lowPower: true)))
        XCTAssertFalse(PanelRehearsal.shouldRun(.init(idleSeconds: PanelRehearsal.idleLimit)))
        XCTAssertTrue(PanelRehearsal.shouldRun(.init(idleSeconds: PanelRehearsal.idleLimit - 1)))
    }

    func testRehearsalPaceShortensWhenColdAndCreepsBackUp() {
        var pace = PanelRehearsal.Pace()
        XCTAssertEqual(pace.interval, PanelRehearsal.startInterval)
        // 读回很多页 = 凉了：间隔减半，直到下限
        pace.record(pageins: 300)
        XCTAssertEqual(pace.interval, 15)
        pace.record(pageins: 300)
        XCTAssertEqual(pace.interval, PanelRehearsal.minInterval)
        pace.record(pageins: 300)
        XCTAssertEqual(pace.interval, PanelRehearsal.minInterval)
        // 之后一直是热的：往上长，但不超过上次凉掉那个间隔的七成
        for _ in 0..<10 { pace.record(pageins: 0) }
        XCTAssertEqual(pace.interval, PanelRehearsal.minInterval, "上次在 10 秒凉掉，七成是 7，不低于下限")
        // 连着 30 次都是热的：把上限往上放一点，试试隔久一点
        for _ in 0..<60 { pace.record(pageins: 0) }
        XCTAssertGreaterThan(pace.interval, PanelRehearsal.minInterval)
        XCTAssertLessThanOrEqual(pace.interval, PanelRehearsal.maxInterval)
        // 读不到计数：不动
        let before = pace
        pace.record(pageins: nil)
        XCTAssertEqual(pace, before)
    }

    func testRehearsalPaceReachesMaxOnRoomyMachine() {
        var pace = PanelRehearsal.Pace()
        for _ in 0..<12 { pace.record(pageins: 2) }
        XCTAssertEqual(pace.interval, PanelRehearsal.maxInterval, "内存宽裕的机器停在最长间隔上")
        // 人离开了一阵、刚睡醒：隔得比计划久得多，这次的读数不算
        XCTAssertFalse(pace.counts(gap: 900))
        XCTAssertTrue(pace.counts(gap: PanelRehearsal.maxInterval + 5))
    }

    // MARK: 用户动过没有

    @MainActor func testHomeTouchedOnlyByUser() {
        let home = PanelHomeModel(entry: EntryModel(EntryInputs()))
        XCTAssertFalse(home.touched)
        home.prefill("刚复制的字")
        XCTAssertFalse(home.touched, "预填不算用户动过")
        home.query = "刚复制的字x"
        XCTAssertTrue(home.touched)

        let other = PanelHomeModel(entry: EntryModel(EntryInputs()))
        _ = other.handle(HomeKey(keyCode: 125))
        XCTAssertTrue(other.touched, "按了方向键算动过")
    }
}
