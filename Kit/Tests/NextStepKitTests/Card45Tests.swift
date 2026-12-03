import XCTest
import SwiftUI
@testable import NextStepKit

// 0.44.0 卡 45「搜索底座 + 本地文件」单测。
// 不碰真实文件和 Spotlight：来源和后端都是假的，时间一律是假时钟 / 假睡眠，文件一律是临时目录里的假名字。

final class C45Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var t: Date
    init(_ t: Date = Date(timeIntervalSince1970: 1_800_000_000)) { self.t = t }
    var now: Date { lock.lock(); defer { lock.unlock() }; return t }
    func advance(_ s: TimeInterval) { lock.lock(); t = t.addingTimeInterval(s); lock.unlock() }
}

/// 假睡眠：`sleep(t)` 挂起，直到测试 `advance` 到 t；任务被取消时立刻放行（和真的 Task.sleep 一样）
final class FakeSleeper: @unchecked Sendable {
    private let lock = NSLock()
    private var waiters: [(id: Int, until: Double, cont: CheckedContinuation<Void, Never>)] = []
    private var next = 0
    private(set) var requested: [Double] = []
    private var elapsed = 0.0

    func sleep(_ t: TimeInterval) async {
        let id: Int = lock.withLock { next += 1; return next }
        await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                lock.lock()
                requested.append(t)
                if t <= elapsed { lock.unlock(); c.resume(); return }
                waiters.append((id, t, c))
                lock.unlock()
            }
        } onCancel: {
            lock.lock()
            let w = waiters.filter { $0.id == id }
            waiters.removeAll { $0.id == id }
            lock.unlock()
            w.forEach { $0.cont.resume() }
        }
    }

    /// 时间走到 t：所有不晚于它的睡眠醒来
    func advance(to t: Double) {
        lock.lock()
        elapsed = max(elapsed, t)
        let due = waiters.filter { $0.until <= t }
        waiters.removeAll { $0.until <= t }
        lock.unlock()
        due.forEach { $0.cont.resume() }
    }
    var pending: Int { lock.withLock { waiters.count } }
}

final class FakeSource: SearchSource, @unchecked Sendable {
    let id: String
    var category: SearchSourceCategory
    var titleText = "示例来源"
    var title: String { titleText }
    var detailText: String { "示例" }
    var symbol = "doc"
    var prefixes: [String]
    var scopeNames: [String]
    var defaultEnabled = true
    var hasSlow = true
    var fastHits: [SearchHit] = []
    var onFast: (() -> Void)?
    var slowRun: @Sendable (SearchQuery) async -> [SearchHit] = { _ in [] }
    private let lock = NSLock()
    private(set) var started: [String] = []
    private(set) var cancelled: [String] = []
    private(set) var finished: [String] = []
    private(set) var fastCalls = 0

    init(id: String = "fake", category: SearchSourceCategory = .file, prefixes: [String] = ["f"], scopeNames: [String] = ["文件"]) {
        self.id = id; self.category = category; self.prefixes = prefixes; self.scopeNames = scopeNames
    }

    func fast(_ q: SearchQuery) -> [SearchHit] { lock.withLock { fastCalls += 1 }; onFast?(); return fastHits }
    func slow(_ q: SearchQuery, budget: TimeInterval) async -> [SearchHit] {
        lock.withLock { started.append(q.text) }
        let r = await slowRun(q)
        lock.withLock { if Task.isCancelled { cancelled.append(q.text) } else { finished.append(q.text) } }
        return r
    }
    /// 一直等到被取消的慢查询（模拟系统查询还在跑）
    static let hang: @Sendable (SearchQuery) async -> [SearchHit] = { _ in
        while !Task.isCancelled { try? await Task.sleep(nanoseconds: 5_000_000) }
        return []
    }
}

func hit(_ key: String, tier: Double = 80, recency: Date? = nil, title: String? = nil, source: String = "file") -> SearchHit {
    SearchHit(key: key, title: title ?? (key as NSString).lastPathComponent, detail: "~/示例", symbol: "doc", iconPath: key, tier: tier, recency: recency,
              commandID: "search.open", payload: key, filePath: key)
}

/// 一道门：`wait()` 挂起直到 `open()`
final class AsyncGate: @unchecked Sendable {
    private let lock = NSLock()
    private var conts: [CheckedContinuation<Void, Never>] = []
    private var isOpen = false
    func wait() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            lock.lock()
            if isOpen { lock.unlock(); c.resume(); return }
            conts.append(c); lock.unlock()
        }
    }
    func open() { lock.lock(); isOpen = true; let cs = conts; conts = []; lock.unlock(); cs.forEach { $0.resume() } }
}

/// 假后端：按查询类型给固定结果，记下每次被问了什么
final class FakeBackend: FileIndexBackend, @unchecked Sendable {
    private let lock = NSLock()
    var items: [FileIndexItem] = []
    private(set) var asked: [FileIndexQuery] = []
    private(set) var scopesAsked: [[String]] = []
    var hang = false
    private(set) var cancelledCount = 0
    func search(_ query: FileIndexQuery, scopes: [String], budget: TimeInterval, cap: Int) async -> [FileIndexItem] {
        lock.withLock { asked.append(query); scopesAsked.append(scopes) }
        if hang {
            while !Task.isCancelled { try? await Task.sleep(nanoseconds: 5_000_000) }
            lock.withLock { cancelledCount += 1 }
            return []
        }
        return items
    }
}

@MainActor
final class Card45Tests: XCTestCase {
    struct Rig {
        let defaults: UserDefaults
        let clock: C45Clock
        let sleeper: FakeSleeper
        let registry: SearchSourceRegistry
        let providers: PanelProviderRegistry
    }

    private func rig() -> Rig {
        let d = UserDefaults(suiteName: "c45.\(UUID().uuidString)")!
        let clock = C45Clock(), sleeper = FakeSleeper()
        let reg = SearchSourceRegistry(defaults: d, now: { clock.now }, sleep: { await sleeper.sleep($0) })
        return Rig(defaults: d, clock: clock, sleeper: sleeper, registry: reg, providers: PanelProviderRegistry())
    }

    private func install(_ r: Rig, _ sources: [SearchSource]) { sources.forEach { r.registry.register($0) }; r.registry.install(into: r.providers) }

    private func sources(_ r: Rig, apps: [AppEntry] = []) -> PanelSearchSources {
        var s = PanelSearchSources(apps: apps, now: r.clock.now, toolContext: ToolContext(enabled: []))
        s.providers = r.providers
        s.searchSources = r.registry
        return s
    }

    private func model(_ r: Rig, apps: [AppEntry] = []) -> PanelHomeModel {
        let h = PanelHomeModel(entry: EntryModel(EntryInputs(), now: r.clock.now), chips: [], sources: sources(r, apps: apps))
        h.scheduler = { _, _ in }
        h.pinService = PinService(store: PinnedEntryStore(defaults: UserDefaults(suiteName: "c45p.\(UUID().uuidString)")!))
        return h
    }

    private func eventually(_ seconds: TimeInterval = 3, _ cond: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if cond() { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return cond()
    }

    // MARK: 1. 快慢分层

    func testFastRowsAreSynchronousAndSlowSourceGetsAPlaceholder() {
        let r = rig()
        let s = FakeSource()
        s.fastHits = [hit("/tmp/c45/快.txt", tier: 80)]
        s.slowRun = FakeSource.hang
        install(r, [s])
        let rows = PanelSearch.run(query: "合同", sources: sources(r))
        // 第一帧：同步行 + 一行占位；慢查询还没有开始（占位行是同步造出来的，不等任何系统调用）
        let src = rows.filter { $0.kind == .action }
        XCTAssertEqual(src.count, 2)
        XCTAssertEqual(src[0].filePath, "/tmp/c45/快.txt")
        XCTAssertNotNil(src[1].providerKey, "占位行带回填用的键")
        XCTAssertEqual(src[1].detail, L("正在找…"))
        XCTAssertEqual(s.started, [], "慢查询在真正开始回填时才起，第一帧不等它")
        XCTAssertEqual(s.fastCalls, 1)
    }

    func testSlowSourceFillsInPlaceWithoutMovingRows() async throws {
        let r = rig()
        let s = FakeSource()
        s.slowRun = { _ in [hit("/tmp/c45/甲.txt", tier: 85), hit("/tmp/c45/乙.txt", tier: 70)] }
        install(r, [s])
        let apps = [AppEntry(path: "/Applications/示例.app", bundleID: "x.demo", names: ["示例合同"])]
        let h = model(r, apps: apps)
        h.query = "合同"
        let before = h.results.map(\.title)
        XCTAssertEqual(before.first, "示例合同", "App 在前")
        let idx = try XCTUnwrap(h.results.firstIndex { $0.providerKey != nil })
        let ok = await eventually { h.results.contains { $0.filePath == "/tmp/c45/甲.txt" } }
        XCTAssertTrue(ok)
        XCTAssertEqual(h.results.map(\.title).prefix(idx), before.prefix(idx), "占位行前面的行一动不动")
        XCTAssertEqual(h.results[idx].title, "甲.txt", "回填就在占位行的位置")
        XCTAssertEqual(h.results[idx + 1].title, "乙.txt")
        XCTAssertTrue(h.results.allSatisfy { $0.providerKey == nil }, "回填后不再有占位")
    }

    func testSlowSourceWithinBudgetNeverTouchesTheHardLimit() async {
        let r = rig()
        let s = FakeSource()
        s.slowRun = { _ in [hit("/tmp/c45/a.txt")] }
        install(r, [s])
        let h = model(r)
        h.query = "合同"
        let ok = await eventually { h.results.contains { $0.filePath != nil } }
        XCTAssertTrue(ok)
        XCTAssertEqual(r.sleeper.requested, [SearchSourceRegistry.hardLimit], "只设了一个 0.5 秒的硬限，没有触发")
        XCTAssertLessThan(SearchSourceRegistry.slowBudget, 0.3, "回填目标 300 ms：查询预算 250 ms + 收尾")
        XCTAssertEqual(SearchSourceRegistry.fastBudget, 0.05, "同步部分 50 ms")
    }

    func testHardLimitDropsPlaceholderAndCancelsTheSource() async {
        let r = rig()
        let s = FakeSource()
        s.slowRun = FakeSource.hang
        install(r, [s])
        let h = model(r)
        h.query = "合同"
        XCTAssertTrue(h.results.contains { $0.providerKey != nil })
        let started = await eventually { !s.started.isEmpty && r.sleeper.pending == 1 }
        XCTAssertTrue(started)
        r.sleeper.advance(to: SearchSourceRegistry.hardLimit)       // 假时钟走到 0.5 秒
        let gone = await eventually { !h.results.contains { $0.providerKey != nil } }
        XCTAssertTrue(gone, "超时：占位行消失，不留「正在找…」")
        let cancelled = await eventually { s.cancelled == ["合同"] }
        XCTAssertTrue(cancelled, "超时后慢查询被取消")
        XCTAssertEqual(r.registry.takeZeroCategories(), [], "超时不算零结果")
    }

    func testFastSourceOverFiftyMillisecondsIsReported() {
        let r = rig()
        let s = FakeSource()
        s.hasSlow = false
        s.fastHits = [hit("/tmp/c45/a.txt")]
        s.onFast = { r.clock.advance(0.2) }       // 假时钟：同步部分花了 200 ms
        install(r, [s])
        _ = PanelSearch.run(query: "合同", sources: sources(r))
        XCTAssertEqual(r.registry.fastOverBudget, ["fake"])
    }

    func testTwoSourcesInFlightOneRemovedTheOtherStillFills() async {
        let r = rig()
        let a = FakeSource(id: "a", prefixes: ["f"]), b = FakeSource(id: "b", category: .project, prefixes: ["p"])
        a.slowRun = { _ in [] }                                   // 先回来、零结果：自己的占位行消失
        let gate = AsyncGate()
        b.slowRun = { _ in await gate.wait(); return [hit("/tmp/c45/乙.txt")] }
        install(r, [a, b])
        let h = model(r)
        h.query = "合同"
        let aGone = await eventually { a.finished.contains("合同") && h.results.filter { $0.providerKey != nil }.count == 1 }
        XCTAssertTrue(aGone, "a 的占位行消失，b 的还在")
        gate.open()
        let filled = await eventually { h.results.contains { $0.filePath == "/tmp/c45/乙.txt" } }
        XCTAssertTrue(filled, "b 回来时还能认出自己的占位行，原地回填")
    }

    // MARK: 2. 取消旧查询

    func testNewInputCancelsTheOldQuery() async {
        let r = rig()
        let s = FakeSource()
        s.slowRun = FakeSource.hang
        install(r, [s])
        let h = model(r)
        h.query = "合同"
        let a = await eventually { s.started.contains("合同") }
        XCTAssertTrue(a)
        h.query = "合同书"
        let b = await eventually { s.cancelled.contains("合同") }
        XCTAssertTrue(b, "输入又变了：上一轮的查询被取消")
        XCTAssertFalse(s.cancelled.contains("合同书"))
        h.closeSearch()
    }

    // MARK: 3. 排序学习

    func testLearningLiftsWhatYouChoseAndFadesOverTime() {
        let d = UserDefaults(suiteName: "c45l.\(UUID().uuidString)")!
        let clock = C45Clock()
        let l = SearchLearner(defaults: d, now: { clock.now })
        XCTAssertEqual(l.boost(query: "合同", sourceID: "file", hitKey: "/a"), 0)
        l.record(query: "合同", sourceID: "file", hitKey: "/a")
        let once = l.boost(query: "合同", sourceID: "file", hitKey: "/a")
        XCTAssertGreaterThan(once, 10, "选过一次就能越过同名 App")
        l.record(query: "合同", sourceID: "file", hitKey: "/a")
        l.record(query: "合同", sourceID: "file", hitKey: "/a")
        XCTAssertGreaterThan(l.boost(query: "合同", sourceID: "file", hitKey: "/a"), once, "选得越多越靠前")
        XCTAssertLessThanOrEqual(l.boost(query: "合同", sourceID: "file", hitKey: "/a"), SearchLearner.cap + 0.001)
        XCTAssertGreaterThan(l.boost(query: "别的词", sourceID: "file", hitKey: "/a"), 0, "换个词只剩「这个东西常被选」那一小份")
        XCTAssertLessThan(l.boost(query: "别的词", sourceID: "file", hitKey: "/a"), l.boost(query: "合同", sourceID: "file", hitKey: "/a"))
        XCTAssertEqual(l.boost(query: "合同", sourceID: "file", hitKey: "/b"), 0, "没选过的不受影响")
        // 半衰期：单独拿一次选择来量，免得被 40 分的封顶盖住
        let d2 = UserDefaults(suiteName: "c45l2.\(UUID().uuidString)")!
        let clock2 = C45Clock()
        let l2 = SearchLearner(defaults: d2, now: { clock2.now })
        l2.record(query: "词", sourceID: "file", hitKey: "/z")
        let fresh = l2.boost(query: "词", sourceID: "file", hitKey: "/z")
        clock2.advance(14 * 86_400)
        XCTAssertEqual(l2.boost(query: "词", sourceID: "file", hitKey: "/z"), fresh / 2, accuracy: 0.001, "半衰期两周")
        clock2.advance(120 * 86_400)
        XCTAssertLessThan(l2.boost(query: "词", sourceID: "file", hitKey: "/z"), 1, "几个月前的选择基本不算了")
        // 只存本机，且不存文件名和输入的字
        let raw = (d.dictionary(forKey: SearchLearner.defaultsKey) ?? [:]).keys.joined()
        XCTAssertFalse(raw.contains("合同")); XCTAssertFalse(raw.contains("/a"))
    }

    func testLearningIsBounded() {
        let d = UserDefaults(suiteName: "c45b.\(UUID().uuidString)")!
        let clock = C45Clock()
        let l = SearchLearner(defaults: d, now: { clock.now })
        for i in 0..<400 { clock.advance(1); l.record(query: "词\(i)", sourceID: "file", hitKey: "/f\(i)") }
        XCTAssertLessThanOrEqual(l.entryCount, SearchLearner.capacity)
        XCTAssertGreaterThan(l.boost(query: "词399", sourceID: "file", hitKey: "/f399"), 0, "留下的是最近的")
    }

    func testChosenFileMovesAboveAnAppForTheSameWord() {
        let r = rig()
        let s = FakeSource()
        s.hasSlow = false
        s.fastHits = [hit("/tmp/c45/合同.pdf", tier: 85)]
        install(r, [s])
        let app = AppEntry(path: "/Applications/合同助手.app", bundleID: "x.contract", names: ["合同助手"])
        var rows = PanelSearch.run(query: "合同", sources: sources(r, apps: [app]))
        XCTAssertEqual(rows[PanelSearch.topIndex(rows)].kind, .app, "没选过：名字更靠前的 App 在最前")
        r.registry.learner.record(query: "合同", sourceID: "fake", hitKey: "/tmp/c45/合同.pdf")
        rows = PanelSearch.run(query: "合同", sources: sources(r, apps: [app]))
        XCTAssertEqual(rows[PanelSearch.topIndex(rows)].filePath, "/tmp/c45/合同.pdf", "上次选的是文件，下次文件就排前")
        XCTAssertEqual(rows.firstIndex { $0.kind == .app }, 0, "组顺序固定：App 组仍在文件组前面，变的是最佳一条")
    }

    func testChoosingARowRecordsLearning() {
        let r = rig()
        let s = FakeSource()
        s.hasSlow = false
        s.fastHits = [hit("/tmp/c45/甲.txt")]
        install(r, [s])
        let h = model(r)
        var chosen: SearchRow?
        h.onChooseResult = { row, _, _ in chosen = row }
        h.query = "甲"
        let i = h.results.firstIndex { $0.filePath != nil }!
        h.choose(index: i)
        XCTAssertEqual(chosen?.filePath, "/tmp/c45/甲.txt")
        XCTAssertGreaterThan(r.registry.learner.boost(query: "甲", sourceID: "fake", hitKey: "/tmp/c45/甲.txt"), 0)
    }

    func testLearnedAffinityLetsThePlaceholderTakeTheHighlightEarly() async {
        let r = rig()
        let s = FakeSource()
        s.slowRun = { _ in [hit("/tmp/c45/合同.pdf", tier: 85)] }
        install(r, [s])
        r.registry.learner.record(query: "合同", sourceID: "fake", hitKey: "/tmp/c45/合同.pdf")
        let app = AppEntry(path: "/Applications/合同助手.app", bundleID: "x.contract", names: ["合同助手"])
        let h = model(r, apps: [app])
        h.query = "合同"
        XCTAssertNotNil(h.results[h.highlighted].providerKey, "这个词你选过文件：占位行一出来就先拿着高亮")
        let ok = await eventually { h.results.contains { $0.filePath != nil } }
        XCTAssertTrue(ok)
        XCTAssertEqual(h.results[h.highlighted].filePath, "/tmp/c45/合同.pdf", "回填后高亮停在文件上，回车就是打开")
    }

    func testHighlightMovesToTheFileWhenNothingElseMatchesWellAndUserHasNotMoved() async {
        let r = rig()
        let s = FakeSource()
        s.slowRun = { _ in [hit("/tmp/c45/报告.pdf", tier: 85)] }
        install(r, [s])
        let h = model(r)
        h.query = "报告"
        let ok = await eventually { h.results.contains { $0.filePath != nil } }
        XCTAssertTrue(ok)
        XCTAssertEqual(h.results[h.highlighted].filePath, "/tmp/c45/报告.pdf")
    }

    // MARK: 4. 范围前缀

    func testScopePrefixesAndTabCompletion() {
        let r = rig()
        install(r, [FakeSource(prefixes: ["f", "文件"], scopeNames: ["文件", "file"])])
        XCTAssertEqual(r.registry.scope(of: "f 合同")?.query.text, "合同")
        XCTAssertEqual(r.registry.scope(of: "F 合同")?.query.text, "合同", "前缀不分大小写")
        XCTAssertEqual(r.registry.scope(of: "文件 合同")?.query.text, "合同")
        XCTAssertEqual(r.registry.scope(of: "文件 合同 书")?.query.text, "合同 书")
        XCTAssertNil(r.registry.scope(of: "文件架"), "「文件架」是文件架的口令，不是范围")
        XCTAssertNil(r.registry.scope(of: "fun"), "前缀后面必须是空格")
        XCTAssertNil(r.registry.scope(of: "f"), "只有前缀不算进入范围")
        XCTAssertEqual(r.registry.tabCompletion(for: "文件"), "f ", "打来源名按 Tab：补成前缀加空格")
        XCTAssertEqual(r.registry.tabCompletion(for: "File"), "f ")
        XCTAssertEqual(r.registry.tabCompletion(for: "f"), "f ")
        XCTAssertNil(r.registry.tabCompletion(for: "合同"))
        r.registry.setEnabled("fake", false)
        XCTAssertNil(r.registry.scope(of: "f 合同"), "关掉的来源没有范围")
        XCTAssertNil(r.registry.tabCompletion(for: "文件"))
    }

    func testScopedSearchShowsOnlyThatSourceAndNoFallback() async {
        let r = rig()
        let s = FakeSource()
        s.hasSlow = false
        s.fastHits = (0..<9).map { hit("/tmp/c45/文\($0).txt", tier: 80 - Double($0)) }
        install(r, [s])
        let app = AppEntry(path: "/Applications/f合同.app", bundleID: "x.f", names: ["合同"])
        let rows = PanelSearch.run(query: "f 合同", sources: sources(r, apps: [app]))
        XCTAssertEqual(rows.count, 9, "范围里不限 5 条")
        XCTAssertTrue(rows.allSatisfy { $0.filePath != nil }, "App、设置、兜底都不出")
        // 快速重复：每次都一样
        XCTAssertEqual(PanelSearch.run(query: "f 合同", sources: sources(r)).map(\.title), rows.map(\.title))
    }

    func testPrefixConflictsAreCaught() {
        let r = rig()
        install(r, [FakeSource(id: "a", prefixes: ["f", "文件"]), FakeSource(id: "b", category: .project, prefixes: ["p", "项目"])])
        XCTAssertEqual(r.registry.conflicts(), [])
        r.registry.register(FakeSource(id: "c", category: .mail, prefixes: ["F"]))
        XCTAssertEqual(r.registry.conflicts().count, 1, "两个来源声明了同一个前缀")
        XCTAssertTrue(r.registry.conflicts()[0].contains("f"))
        XCTAssertEqual(r.registry.conflicts(reserved: ["P"]).count, 2, "和面板已有口令前缀撞了也拦")
    }

    func testRealSourcesHaveNoPrefixConflictWithExistingPanelWords() {
        let r = rig()
        let backend = FakeBackend()
        r.registry.register(LocalFileSource(backend: backend))
        r.registry.register(RecentProjectSource(backend: backend))
        r.registry.register(MailSource(backend: backend, fullDiskGranted: { true }))
        // 面板里已有的整词 / 前缀口令：网页快开的内置关键词、行情、进程命令
        let reserved = WebShortcutCatalog.builtins.map(\.keyword) + ["行情", "q", "关闭", "退出", "强制退出", "端口", "连接", "断开", "connect", "disconnect"]
        XCTAssertEqual(r.registry.conflicts(reserved: reserved), [])
        XCTAssertEqual(Set(r.registry.sources.flatMap(\.prefixes)).count, r.registry.sources.flatMap(\.prefixes).count)
    }

    // MARK: 5. 更多（→ 展开）

    func testMoreRowAfterFiveAndEnterScopesTheQuery() async {
        let r = rig()
        let s = FakeSource()
        s.slowRun = { _ in (0..<8).map { hit("/tmp/c45/甲\($0).txt", tier: 80 - Double($0)) } }
        install(r, [s])
        let h = model(r)
        h.query = "甲"
        let ok = await eventually { h.results.contains { $0.filePath != nil } }
        XCTAssertTrue(ok)
        XCTAssertEqual(h.results.filter { $0.filePath != nil }.count, 5, "每组最多 5 条")
        let more = h.results.firstIndex { if case .providerAction(let id, _) = $0.command { id == SearchScopeCommand.id } else { false } }
        XCTAssertNotNil(more, "第 6 行是「还有 3 个」")
        XCTAssertTrue(h.results[more!].title.contains("3"))
        h.highlighted = more!
        h.caretAtEnd = { true }
        XCTAssertTrue(h.handle(HomeKey(keyCode: 124)), "→ 展开看全部")
        XCTAssertEqual(h.query, "f 甲")
        let all = await eventually { h.results.filter { $0.filePath != nil }.count == 8 }
        XCTAssertTrue(all, "进入范围后 8 条都在")
    }

    func testTabOnSourceNameEntersScope() {
        let r = rig()
        install(r, [FakeSource(prefixes: ["f", "文件"], scopeNames: ["文件"])])
        let h = model(r)
        h.query = "文件"
        XCTAssertTrue(h.handle(HomeKey(keyCode: 48)))
        XCTAssertEqual(h.query, "f ")
    }

    // MARK: 6. 零结果、兜底计数

    func testZeroResultUnscopedDropsPlaceholderAndRecordsCategoryOnly() async {
        let r = rig()
        let s = FakeSource(category: .project)
        s.slowRun = { _ in [] }
        install(r, [s])
        let h = model(r)
        var zeros: [String] = []
        h.onSearchZero = { zeros.append($0) }
        h.query = "没有的东西"
        let gone = await eventually { !h.results.contains { $0.providerKey != nil } }
        XCTAssertTrue(gone, "没有命中：占位行消失")
        h.flushSearchStats()
        XCTAssertEqual(zeros, ["project"], "只记来源类别")
        h.flushSearchStats()
        XCTAssertEqual(zeros, ["project"], "取走即清空，不重复记")
    }

    func testZeroResultScopedShowsANotice() async {
        let r = rig()
        let s = FakeSource()
        s.slowRun = { _ in [] }
        install(r, [s])
        let h = model(r)
        h.query = "f 没有的"
        let ok = await eventually { h.results.contains { $0.title.contains("没有") } }
        XCTAssertTrue(ok)
        XCTAssertTrue(h.results.allSatisfy { $0.kind == .action }, "范围里只有这一行说明，没有兜底")
    }

    func testPreviousQueriesDoNotLeakIntoZeroCount() async {
        let r = rig()
        let s = FakeSource()
        s.slowRun = { q in q.text == "有" ? [hit("/tmp/c45/有.txt")] : [] }
        install(r, [s])
        let h = model(r)
        var zeros: [String] = []
        h.onSearchZero = { zeros.append($0) }
        h.query = "没"
        _ = await eventually { s.finished.contains("没") }
        h.query = "有"
        _ = await eventually { h.results.contains { $0.filePath != nil } }
        h.flushSearchStats()
        XCTAssertEqual(zeros, [], "最后一轮有结果：前面打字过程中的零结果不算")
    }

    func testFallbackRowChoiceIsCountedByKind() {
        let r = rig()
        let h = model(r)
        var kinds: [String] = []
        h.onSearchFallback = { kinds.append($0) }
        h.onChooseResult = { _, _, _ in }
        h.query = "zzqq 没有任何东西"
        for (i, row) in h.results.enumerated() where row.kind == .fallback { h.choose(index: i) }
        XCTAssertEqual(kinds, ["note", "todo", "search", "ask", "flomo"])
    }

    func testTelemetryWhitelistForTheThreeNewEvents() {
        XCTAssertEqual(TelemetryEvent.searchZero(source: "file").name, "search_zero")
        XCTAssertEqual(TelemetryEvent.searchZero(source: "file").properties["source"] as? String, "file")
        XCTAssertEqual(TelemetryEvent.searchZero(source: "/Users/某人/合同.pdf").properties["source"] as? String, "other", "文件名进不了遥测")
        XCTAssertEqual(TelemetryEvent.searchFallback(kind: "ask").properties["kind"] as? String, "ask")
        XCTAssertEqual(TelemetryEvent.searchFallback(kind: "合同").properties["kind"] as? String, "other")
        XCTAssertEqual(TelemetryEvent.searchSource(source: "mail", state: "on").properties["state"] as? String, "on")
        for e in [TelemetryEvent.searchZero(source: "file"), .searchFallback(kind: "note"), .searchSource(source: "file", state: "off")] {
            XCTAssertTrue(Set(e.properties.keys).isSubset(of: TelemetryEvent.allowedKeys[e.name] ?? []), e.name)
        }
        XCTAssertEqual(SearchSourceCategory.allCases.map(\.rawValue).sorted(), ["file", "mail", "project"])
    }

    // MARK: 7. 开关

    func testSourceSwitchDefaultsAndPersistence() {
        let r = rig()
        let backend = FakeBackend()
        r.registry.register(LocalFileSource(backend: backend))
        r.registry.register(RecentProjectSource(backend: backend))
        r.registry.register(MailSource(backend: backend, fullDiskGranted: { true }))
        XCTAssertTrue(r.registry.isEnabled("file"), "文件默认开")
        XCTAssertTrue(r.registry.isEnabled("project"))
        XCTAssertFalse(r.registry.isEnabled("mail"), "邮件默认关")
        r.registry.setEnabled("mail", true)
        r.registry.setEnabled("file", false)
        XCTAssertTrue(r.registry.isEnabled("mail")); XCTAssertFalse(r.registry.isEnabled("file"))
        // 新的登记表读同一份偏好
        let again = SearchSourceRegistry(defaults: r.defaults)
        again.register(LocalFileSource(backend: backend)); again.register(MailSource(backend: backend, fullDiskGranted: { true }))
        XCTAssertFalse(again.isEnabled("file")); XCTAssertTrue(again.isEnabled("mail"))
    }

    func testSwitchingTheSourceOffSilencesItInSearch() {
        let r = rig()
        let s = FakeSource()
        s.hasSlow = false
        s.fastHits = [hit("/tmp/c45/a.txt")]
        install(r, [s])
        XCTAssertTrue(PanelSearch.run(query: "合同", sources: sources(r)).contains { $0.filePath != nil })
        r.registry.setEnabled("fake", false)
        XCTAssertFalse(PanelSearch.run(query: "合同", sources: sources(r)).contains { $0.filePath != nil })
        XCTAssertEqual(s.fastCalls, 1, "关掉的来源根本不被问")
    }

    @MainActor func testTogglingASourceRecordsOnlyItsCategory() {
        let r = rig()
        let module = SearchModule()
        var events: [TelemetryEvent] = []
        module.track = { events.append($0) }
        module.setEnabled(FakeSource(category: .mail), true, registry: r.registry)
        XCTAssertEqual(events, [.searchSource(source: "mail", state: "on")])
    }

    // MARK: 8. 本地文件来源

    func testExcludeRules() {
        let home = "/Users/示例"
        func ex(_ p: String, extra: [String] = []) -> Bool { FileSearchRules.isExcluded(home + p, home: home, extra: extra) }
        XCTAssertTrue(ex("/Library/Preferences/a.plist"))
        XCTAssertTrue(ex("/Library"))
        XCTAssertFalse(ex("/Documents/Library/笔记.md"), "只排除用户目录下的 Library，不是名字叫 Library 的任何文件夹")
        XCTAssertTrue(ex("/项目/app/node_modules/x/index.js"))
        XCTAssertTrue(ex("/项目/app/.git/config"))
        XCTAssertTrue(ex("/项目/.env"), "隐藏文件")
        XCTAssertTrue(ex("/项目/.hidden/文件.txt"), "隐藏文件夹里的")
        XCTAssertTrue(ex("/项目/app/DerivedData/Build/x.o"))
        XCTAssertTrue(ex("/项目/app/build/out.bin"))
        XCTAssertTrue(ex("/项目/app/.build/debug/x"))
        XCTAssertTrue(ex("/Documents/某.app/Contents/Info.plist"), "包里面的不单独出现")
        XCTAssertFalse(ex("/Documents/某.app"), "包本身可以搜到")
        XCTAssertFalse(ex("/Documents/合同/正本.pdf"))
        XCTAssertFalse(ex("/Documents/building/x.txt"), "build 是整段名字，不是前缀")
        XCTAssertTrue(ex("/Documents/归档/旧.txt", extra: ["归档"]), "用户自己加的文件夹名")
        XCTAssertEqual(FileSearchRules.parseExtra("备份, 归档、旧稿\n临时"), ["备份", "归档", "旧稿", "临时"])
        XCTAssertEqual(FileSearchRules.parentText(home + "/Documents/合同/正本.pdf", home: home), "~/Documents/合同")
    }

    func testScopesSkipLibraryAndHiddenFolders() throws {
        let home = NSTemporaryDirectory() + "c45home-\(UUID().uuidString)"
        let fm = FileManager.default
        for d in ["Documents", "Downloads", "Desktop", "Library", ".ssh", "Applications", "代码"] { try fm.createDirectory(atPath: home + "/" + d, withIntermediateDirectories: true) }
        fm.createFile(atPath: home + "/散文件.txt", contents: Data())
        defer { try? fm.removeItem(atPath: home) }
        let names = FileSearchRules.scopes(home: home, fm: fm).map { ($0 as NSString).lastPathComponent }
        XCTAssertEqual(names.sorted(), ["Desktop", "Documents", "Downloads", "代码"].sorted())
    }

    func testFileSourceRanksNameHitsFirstThenRecentAndSkipsExcluded() async {
        let home = "/Users/示例"
        let backend = FakeBackend()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        backend.items = [
            FileIndexItem(path: home + "/Documents/年度合同汇总.xlsx", lastUsed: now.addingTimeInterval(-86_400 * 200)),     // 包含，很久以前
            FileIndexItem(path: home + "/Documents/合同.pdf", lastUsed: now.addingTimeInterval(-86_400 * 90)),              // 完全相同，较早
            FileIndexItem(path: home + "/Documents/合同书.docx", lastUsed: now.addingTimeInterval(-3600)),                 // 前缀，刚用过
            FileIndexItem(path: home + "/Documents/合同书 副本.docx", lastUsed: now.addingTimeInterval(-86_400 * 5)),        // 前缀，较近
            FileIndexItem(path: home + "/项目/node_modules/pkg/合同.js"),
            FileIndexItem(path: home + "/Library/Mail/合同.emlx"),
            FileIndexItem(path: home + "/Documents/.合同隐藏"),
            FileIndexItem(path: home + "/Documents/合同资料", isDirectory: true, lastUsed: now.addingTimeInterval(-86_400 * 30)),
        ]
        let src = LocalFileSource(backend: backend, home: home, scopes: { [home + "/Documents"] })
        let hits = await src.slow(SearchQuery(raw: "f 合同", text: "合同", scoped: true, prefix: "f"), budget: 0.3)
        XCTAssertEqual(backend.asked, [.name("合同")])
        XCTAssertEqual(backend.scopesAsked, [[home + "/Documents"]])
        let names = hits.map(\.title)
        XCTAssertEqual(names.first, "合同.pdf", "完全相同的名字排最前，哪怕它不是最近的")
        XCTAssertFalse(names.contains("合同.js")); XCTAssertFalse(names.contains("合同.emlx")); XCTAssertFalse(names.contains(".合同隐藏"))
        XCTAssertTrue(names.contains("合同资料"), "文件夹也算")
        XCTAssertEqual(hits.first { $0.title == "合同资料" }?.symbol, "folder")
        // 同一档里最近用过的在前：合同书（1 小时前）在 合同书 副本（5 天前）前面
        let i1 = names.firstIndex(of: "合同书.docx")!, i2 = names.firstIndex(of: "合同书 副本.docx")!
        XCTAssertLessThan(i1, i2)
        // 底座再按「名字档 + 最近 + 学习」排：同样的顺序
        let reg = rig().registry
        let ranked = reg.ranked(hits, source: src, query: "合同").map(\.hit.title)
        XCTAssertEqual(ranked.first, "合同.pdf")
        XCTAssertLessThan(ranked.firstIndex(of: "合同书.docx")!, ranked.firstIndex(of: "年度合同汇总.xlsx")!, "名字命中档在最近程度之前")
    }

    func testContentPrefixSearchesFullText() async {
        let backend = FakeBackend()
        backend.items = [FileIndexItem(path: "/Users/示例/Documents/会议纪要.md")]
        let src = LocalFileSource(backend: backend, home: "/Users/示例", scopes: { ["/Users/示例/Documents"] })
        let hits = await src.slow(SearchQuery(raw: "内容 预算", text: "预算", scoped: true, prefix: "内容"), budget: 0.3)
        XCTAssertEqual(backend.asked, [.content("预算")], "「内容 xxx」走全文")
        XCTAssertEqual(hits.count, 1)
        XCTAssertTrue(src.prefixes.contains("内容"))
    }

    func testFileSourceNeedsAuthorizationBeforeAnyQuery() {
        var granted = false
        let backend = FakeBackend()
        let src = LocalFileSource(backend: backend, isAuthorized: { granted })
        guard case .needsSetup(let p) = src.availability() else { return XCTFail("没授权：先出「开启文件搜索」") }
        XCTAssertEqual(p.commandID, LocalFileSource.authorizeCommand)
        let r = rig()
        r.registry.register(src); r.registry.install(into: r.providers)
        let rows = PanelSearch.run(query: "合同", sources: sources(r))
        XCTAssertTrue(rows.contains { $0.title == L("开启文件搜索") })
        XCTAssertEqual(backend.asked.count, 0, "没授权不碰系统索引，也就不会弹隐私窗")
        granted = true
        XCTAssertEqual(src.availability(), .ready)
    }

    func testRecentProjectsPickOnlyProjectFoldersNewestFirst() async {
        let home = "/Users/示例"
        let backend = FakeBackend()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        backend.items = [
            FileIndexItem(path: home + "/代码/旧项目", isDirectory: true, lastUsed: now.addingTimeInterval(-86_400 * 40)),
            FileIndexItem(path: home + "/代码/新项目", isDirectory: true, lastUsed: now.addingTimeInterval(-3600)),
            FileIndexItem(path: home + "/Documents/家庭照片", isDirectory: true, lastUsed: now.addingTimeInterval(-60)),      // 不是项目
            FileIndexItem(path: home + "/代码/新项目/node_modules/pkg", isDirectory: true, lastUsed: now),
            FileIndexItem(path: home + "/Library/Developer", isDirectory: true, lastUsed: now),
        ]
        let src = RecentProjectSource(backend: backend, home: home, now: { now }, scopes: { [home + "/代码"] }, isProject: { !$0.contains("家庭照片") })
        let all = await src.slow(SearchQuery(raw: "最近", text: "", scoped: false), budget: 0.3)
        XCTAssertEqual(all.map(\.title), ["新项目", "旧项目"], "按最近打开排，非项目文件夹和排除的不出")
        XCTAssertEqual(backend.asked, [.recentFolders(since: now.addingTimeInterval(-90 * 86_400))])
        let one = await src.slow(SearchQuery(raw: "项目 旧", text: "旧", scoped: true, prefix: "项目"), budget: 0.3)
        XCTAssertEqual(one.map(\.title), ["旧项目"])
        XCTAssertEqual(all[0].commandID, "search.openProject")
        // 只有「最近」「项目」这类整句才出；平常打字不带项目
        XCTAssertEqual(src.unscopedText("最近"), "")
        XCTAssertEqual(src.unscopedText("Projects"), "")
        XCTAssertNil(src.unscopedText("合同"))
        XCTAssertNil(src.unscopedText("最近的合同"))
    }

    func testRecentProjectsAppearOnlyOnTheKeywordNotOnEmptyInput() async {
        let r = rig()
        let backend = FakeBackend()
        backend.items = [FileIndexItem(path: "/Users/示例/代码/新项目", isDirectory: true, lastUsed: r.clock.now)]
        r.registry.register(RecentProjectSource(backend: backend, home: "/Users/示例", now: { r.clock.now }, scopes: { ["/Users/示例/代码"] }, isProject: { _ in true }))
        r.registry.install(into: r.providers)
        XCTAssertTrue(PanelSearch.run(query: "", sources: sources(r)).isEmpty, "空输入不出")
        XCTAssertFalse(PanelSearch.run(query: "合同", sources: sources(r)).contains { $0.providerKey != nil }, "平常打字不查项目")
        let h = model(r)
        h.query = "最近"
        let ok = await eventually { h.results.contains { $0.title == "新项目" } }
        XCTAssertTrue(ok)
        let again = model(r)
        again.query = "项目 新"
        let okAgain = await eventually { again.results.contains { $0.title == "新项目" } }
        XCTAssertTrue(okAgain)
    }

    func testProjectDetectionLooksForRealMarkers() throws {
        let root = NSTemporaryDirectory() + "c45proj-\(UUID().uuidString)"
        let fm = FileManager.default
        defer { try? fm.removeItem(atPath: root) }
        try fm.createDirectory(atPath: root + "/甲/.git", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: root + "/乙", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: root + "/丙/示例.xcodeproj", withIntermediateDirectories: true)
        fm.createFile(atPath: root + "/丁包.json", contents: Data())
        try fm.createDirectory(atPath: root + "/丁", withIntermediateDirectories: true)
        fm.createFile(atPath: root + "/丁/package.json", contents: Data())
        XCTAssertTrue(RecentProjectSource.looksLikeProject(root + "/甲"))
        XCTAssertFalse(RecentProjectSource.looksLikeProject(root + "/乙"))
        XCTAssertTrue(RecentProjectSource.looksLikeProject(root + "/丙"))
        XCTAssertTrue(RecentProjectSource.looksLikeProject(root + "/丁"))
    }

    func testMailSourceIsOffByDefaultAndNeedsFullDiskAccess() async {
        let backend = FakeBackend()
        backend.items = [FileIndexItem(path: "/Users/示例/Library/Mail/V10/1.emlx", modified: Date(), subject: "季度预算", sender: "示例发件人")]
        var fda = false
        let src = MailSource(backend: backend, home: "/Users/示例", fullDiskGranted: { fda })
        XCTAssertFalse(src.defaultEnabled)
        guard case .needsSetup(let p) = src.availability() else { return XCTFail() }
        XCTAssertEqual(p.commandID, MailSource.fullDiskCommand)
        fda = true
        XCTAssertEqual(src.availability(), .ready)
        let hits = await src.slow(SearchQuery(raw: "邮件 预算", text: "预算", scoped: true, prefix: "邮件"), budget: 0.3)
        XCTAssertEqual(hits.first?.title, "季度预算")
        XCTAssertTrue(hits.first?.detail.contains("示例发件人") == true)
        XCTAssertNil(hits.first?.filePath, "邮件不走文件动作")
        XCTAssertEqual(hits.first?.commandID, "search.open", "回车用系统邮件打开")
        XCTAssertEqual(backend.asked, [.mail("预算")])
    }

    func testSpotlightPredicatesStayShortForShortLatinWords() {
        func fmt(_ q: FileIndexQuery) -> String { SpotlightBackend.predicate(q).predicateFormat }
        XCTAssertTrue(fmt(.name("ab")).contains("BEGINSWITH"), "一两个英文字母只认词首")
        XCTAssertFalse(fmt(.name("abc")).contains("BEGINSWITH"))
        XCTAssertTrue(fmt(.name("合同")).contains("CONTAINS"))
        XCTAssertTrue(fmt(.name("合同 2026")).contains("AND"), "多个词是「且」")
        XCTAssertTrue(fmt(.content("预算")).contains("kMDItemTextContent"))
        XCTAssertTrue(fmt(.mail("预算")).contains("com.apple.mail.emlx"))
        XCTAssertTrue(fmt(.recentFolders(since: Date())).contains("kMDItemLastUsedDate"))
    }

    /// 真机探针抓到的坑：NSMetadataQuery 遇到只有一个子条件的「且 / 或」会抛异常。所有查询的条件树里不许有
    func testSpotlightPredicatesNeverHaveSingleChildCompounds() {
        func check(_ p: NSPredicate) -> Bool {
            guard let c = p as? NSCompoundPredicate else { return true }
            return c.subpredicates.count >= 2 && c.subpredicates.allSatisfy { check($0 as! NSPredicate) }
        }
        let qs: [FileIndexQuery] = [.name("合同"), .name("ab"), .name("合同 2026"), .name("ab cd"), .content("预算"), .content("预算 表"), .mail("预算"), .mail("预算 表"), .recentFolders(since: Date())]
        for q in qs { XCTAssertTrue(check(SpotlightBackend.predicate(q)), "\(q)") }
    }

    // MARK: 9. 统一文件动作

    func testUnifiedFileActionsAreTheSameInThreePlaces() {
        func shelf(_ area: ShelfArea) -> ShelfFileRef { ShelfFileRef(id: "s", area: area, displayName: "示例.pdf", fileName: "示例.pdf", path: "/tmp/c45/示例.pdf", hasOriginal: false) }
        let search = ShelfFileRef(searchPath: "/tmp/c45/示例.pdf", name: "示例.pdf")
        let project = ShelfFileRef(searchPath: "/tmp/c45/示例项目", name: "示例项目")
        let commonList: [ShelfAction] = [.open, .send, .reveal, .copyPath, .preview]
        func onlyCommon(_ list: [ShelfAction]) -> [ShelfAction] { list.filter { commonList.contains($0) } }
        for ref in [shelf(.temp), shelf(.favorite), search, project] {
            XCTAssertEqual(onlyCommon(ShelfAction.actions(for: [ref], previewable: true)), commonList, "\(ref.id) 的公共动作和顺序一致")
        }
        XCTAssertTrue(ShelfAction.actions(for: [search], previewable: true).contains(.putOnShelf), "不在文件架里的多一项「放进文件架」")
        XCTAssertFalse(ShelfAction.actions(for: [shelf(.temp)], previewable: true).contains(.putOnShelf))
        XCTAssertEqual(ShelfAction.actions(for: [search], previewable: true), [.open, .send, .reveal, .putOnShelf, .copyPath, .preview])
        XCTAssertEqual(ShelfAction.actions(for: [project], previewable: true), ShelfAction.actions(for: [search], previewable: true), "最近项目和文件搜索同一套")
        XCTAssertFalse(ShelfAction.actions(for: [search]).contains(.preview), "文件架窗口里没有就地预览")
        // 标题、图标只有一份定义
        XCTAssertEqual([ShelfAction.open, .putOnShelf, .preview].map(\.title), [L("打开"), L("收进文件架"), L("预览")])
    }

    func testSearchFileRowExpandsTheSameMenuAndRunsThroughTheSameExecutor() {
        let r = rig()
        let s = FakeSource()
        s.hasSlow = false
        s.fastHits = [hit("/tmp/c45/示例.pdf", tier: 85)]
        install(r, [s])
        let h = model(r)
        var performed: [(ShelfAction, [String])] = []
        var sent: [[String]] = []
        h.onShelfAction = { a, refs in performed.append((a, refs.map(\.path))) }
        h.onShelfSend = { _, refs in sent.append(refs.map(\.path)) }
        h.query = "示例"
        let i = h.results.firstIndex { $0.filePath != nil }!
        XCTAssertTrue(h.isShelfRow(i)); XCTAssertFalse(h.isOwnShelfRow(i))
        h.highlighted = i
        XCTAssertTrue(h.handle(HomeKey(keyCode: 48)), "Tab 展开动作")
        XCTAssertEqual(h.shelfMenu?.actions, [.open, .send, .reveal, .putOnShelf, .copyPath, .preview, .searchSettings], "0.44.0 卡 46：搜索来源的文件展开末尾多一条「设置…」")
        // ↓ 到「放进文件架」回车
        _ = h.handle(HomeKey(keyCode: 125)); _ = h.handle(HomeKey(keyCode: 125)); _ = h.handle(HomeKey(keyCode: 125))
        XCTAssertTrue(h.handle(HomeKey(keyCode: 36)))
        XCTAssertEqual(performed.count, 1)
        XCTAssertEqual(performed.first?.0, .putOnShelf)
        XCTAssertEqual(performed.first?.1, ["/tmp/c45/示例.pdf"])
        // 发送…走同一个剪贴板发送
        h.highlighted = i
        h.openShelfMenu(row: i, startWithSend: true)
        XCTAssertTrue(h.handle(HomeKey(keyCode: 36)))
        XCTAssertEqual(sent, [["/tmp/c45/示例.pdf"]])
        XCTAssertGreaterThan(r.registry.learner.boost(query: "示例", sourceID: "fake", hitKey: "/tmp/c45/示例.pdf"), 0, "用菜单里的动作也算「选过」")
    }

    func testEnterOnASearchFileOpensItAndShelfFilesStillSendFirst() {
        let r = rig()
        let s = FakeSource(); s.hasSlow = false; s.fastHits = [hit("/tmp/c45/示例.pdf")]
        install(r, [s])
        var src = sources(r)
        src.shelf = [ShelfFileRef(id: "sh", area: .favorite, displayName: "名片", fileName: "名片.pdf", path: "/tmp/c45/名片.pdf")]
        let h = PanelHomeModel(entry: EntryModel(EntryInputs(), now: r.clock.now), chips: [], sources: src)
        var chosen: SearchRow?
        h.onChooseResult = { row, _, _ in chosen = row }
        h.query = "示例"
        h.choose(index: h.results.firstIndex { $0.filePath != nil }!)
        XCTAssertEqual(chosen?.command, .providerAction(id: "search.open", payload: "/tmp/c45/示例.pdf"), "回车 = 打开")
        h.query = "名片"
        let shelfIdx = h.results.firstIndex { if case .shelfFile = $0.command { true } else { false } }!
        h.choose(index: shelfIdx)
        XCTAssertNotNil(h.shelfMenu, "文件架里的文件回车仍是「发送…」")
        XCTAssertEqual(h.shelfMenu?.mode, ShelfMenu.Mode.send)
    }

    func testSpacePreviewTogglesInsideTheOpenMenu() async {
        let r = rig()
        let s = FakeSource(); s.hasSlow = false; s.fastHits = [hit("/tmp/c45/示例.pdf")]
        install(r, [s])
        let h = model(r)
        h.thumbnailLoader = { _ in NSImage(size: NSSize(width: 10, height: 10)) }
        h.query = "示例"
        let i = h.results.firstIndex { $0.filePath != nil }!
        h.highlighted = i
        XCTAssertFalse(h.handle(HomeKey(keyCode: 49, characters: " ")), "没展开菜单：空格是输入框里的空格")
        h.openShelfMenu(row: i, startWithSend: false)
        XCTAssertTrue(h.handle(HomeKey(keyCode: 49, characters: " ")))
        XCTAssertEqual(h.previewPath, "/tmp/c45/示例.pdf")
        let shown = await eventually { h.previewImage != nil }
        XCTAssertTrue(shown)
        XCTAssertTrue(h.handle(HomeKey(keyCode: 49, characters: " ")), "再按一次收起")
        XCTAssertNil(h.previewPath); XCTAssertNil(h.previewImage)
        h.query = "示例x"
        XCTAssertNil(h.previewPath)
    }

    // MARK: 10. 零后台开销

    func testClosingThePanelStopsTheRunningQueryAtOnce() async {
        let r = rig()
        let backend = FakeBackend()
        backend.hang = true
        r.registry.register(LocalFileSource(backend: backend, home: "/Users/示例", scopes: { ["/Users/示例/Documents"] }))
        r.registry.install(into: r.providers)
        let h = model(r)
        h.query = "合同"
        let asked0 = await eventually { backend.asked.count >= 1 }
        XCTAssertTrue(asked0)
        h.closeSearch()                                                  // 面板关了
        let stopped = await eventually { backend.cancelledCount == 1 }
        XCTAssertTrue(stopped, "面板一关，系统查询随任务取消，立刻停")
        let asked = backend.asked.count
        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(backend.asked.count, asked, "关掉之后不再有新的查询")
    }

    func testNothingRunsWithoutTyping() {
        let r = rig()
        let s = FakeSource(); s.slowRun = FakeSource.hang
        install(r, [s])
        let h = model(r)
        _ = h
        XCTAssertEqual(s.fastCalls, 0); XCTAssertEqual(s.started, [])
        XCTAssertTrue(PanelSearch.run(query: "   ", sources: sources(r)).isEmpty)
        XCTAssertEqual(s.fastCalls, 0, "没打字不查")
        XCTAssertNil(r.registry.source("fake").flatMap { $0.unscopedText("a") }, "只一个英文字母不查")
    }

    // MARK: 11. 设置、新功能清单、设置搜索

    func testSettingsSearchFindsFilesScopeAndExclude() {
        let r = rig()
        for q in ["文件", "搜索范围", "排除"] {
            let rows = PanelSearch.run(query: q, sources: sources(r))
            XCTAssertTrue(rows.contains { if case .zapthenSettings(let page, _) = $0.command { page == SettingsRootView.Page.panel.rawValue } else { false } }, "搜「\(q)」能到随手面板设置")
        }
        let ex = PanelSearch.run(query: "排除", sources: sources(r)).compactMap { row -> String? in if case .zapthenSettings(_, let f) = row.command { f } else { nil } }
        XCTAssertTrue(ex.contains("search.exclude"))
    }

    func testFeatureManifestHasTheFileSearchEntry() throws {
        let e = try XCTUnwrap(FeatureManifest.all.first { $0.id == "file-search" })
        XCTAssertEqual(e.version, "0.44.0")
        XCTAssertEqual(e.text, L("搜索框直接找到本地文件"))
        if case .panel(let q) = e.tryAction { XCTAssertFalse(q.isEmpty) } else { XCTFail("试试 = 面板打好一个示例词") }
        XCTAssertTrue(e.marks.contains(NewMark(SettingsFocus.searchSources, .panel)))
    }

    func testSourceSettingsBlocksAreRegisteredForEveryRealSource() {
        let module = SearchModule()
        let r = rig()
        module.install(registry: r.registry, providers: r.providers, commands: CommandTable(), backend: FakeBackend())
        XCTAssertEqual(r.registry.sources.map(\.id).sorted(), ["file", "mail", "project"])
        for s in r.registry.sources { XCTAssertNotNil(SettingsBlockRegistry.shared.sourceBlock(s.id), "\(s.id) 有设置块") }
        XCTAssertEqual(r.registry.conflicts(), [])
        XCTAssertEqual(r.providers.ids.sorted(), ["search.settings", "src.file", "src.mail", "src.project"], "0.44.0 卡 46：多一个口令「搜索 设置」")
    }

    func testCommandsAreRegisteredAndRunOnTheirClosures() {
        let module = SearchModule()
        let table = CommandTable()
        var opened: [String] = [], projects: [String] = []
        module.openPath = { opened.append($0) }
        module.openProject = { projects.append($0) }
        module.install(registry: rig().registry, providers: PanelProviderRegistry(), commands: table, backend: FakeBackend())
        table.run(commandID: "search.open", via: .home, payload: "/tmp/c45/a.txt")
        table.run(commandID: "search.openProject", via: .home, payload: "/tmp/c45/项目")
        XCTAssertEqual(opened, ["/tmp/c45/a.txt"]); XCTAssertEqual(projects, ["/tmp/c45/项目"])
        XCTAssertNotNil(table.spec(LocalFileSource.authorizeCommand)); XCTAssertNotNil(table.spec(MailSource.fullDiskCommand))
    }

    func testFilesAuthorizationIsAnOptionalPermissionKind() {
        XCTAssertTrue(OptionalAuthKind.allCases.contains(.files))
        XCTAssertEqual(AuthTable.spec(.files).usedBy, ["本机文件搜索", "最近项目"])
    }
}
