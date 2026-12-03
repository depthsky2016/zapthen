import XCTest
@testable import NextStepKit

// 0.50.0 卡 52「首页网格：点图钉误取消固定」单测。
// 固定格不再有悬停按钮；自动补的格子点「＋」固定并留在固定区；取消只走右键 / ⌘D，并出「已移除 X　撤销」；`w 关键词` 的兜底行用去前缀的词。

@MainActor
final class Card52Tests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private func suite() -> UserDefaults { UserDefaults(suiteName: "c52.\(UUID().uuidString)")! }
    private func site(_ id: String) -> PinnedEntry { PinnedEntry(id: id, kind: .url, name: "站点\(id)", value: "https://\(id).example.com") }
    private func chips(_ n: Int) -> [AppChip] { (0..<n).map { AppChip(id: "com.example.app\($0)", name: "示例\($0)", path: "/Applications/Example\($0).app") } }
    private func key(_ code: UInt16, command: Bool = false) -> HomeKey { HomeKey(keyCode: code, command: command, shift: false) }

    private func home(pinned: [PinnedEntry], chips cs: [AppChip]) -> (PanelHomeModel, PinnedEntryStore, delays: () -> [TimeInterval]) {
        let store = PinnedEntryStore(defaults: suite())
        store.saveAll(pinned)
        let h = PanelHomeModel(entry: EntryModel(EntryInputs(pinned: pinned), now: Date()), chips: cs, sources: PanelSearchSources(now: Date()))
        h.pinService = PinService(store: store)
        var seen: [TimeInterval] = []
        h.scheduler = { d, _ in seen.append(d) }
        return (h, store, { seen })
    }

    // MARK: 一、已固定格没有任何悬停按钮，自动补格才有「＋」

    func testPinnedCellNeverShowsAButton() {
        for hover in [false, true] {
            for kb in [false, true] {
                XCTAssertFalse(HomeGridCell.plusVisible(isPinned: true, hovering: hover, keyboardSelected: kb), "已固定：hover=\(hover) kb=\(kb)")
            }
        }
        XCTAssertFalse(HomeGridCell.plusVisible(isPinned: false, hovering: false, keyboardSelected: false))
        XCTAssertTrue(HomeGridCell.plusVisible(isPinned: false, hovering: true, keyboardSelected: false))
        XCTAssertTrue(HomeGridCell.plusVisible(isPinned: false, hovering: false, keyboardSelected: true))
    }

    // MARK: 二、点「＋」固定：位置

    func testPlusRightAfterFixedCellStaysInPlace() {
        let (h, store, _) = home(pinned: [site("a"), site("b")], chips: chips(5))
        XCTAssertEqual(h.grid.map(\.name), ["站点a", "站点b", "示例0", "示例1", "示例2", "示例3", "示例4"])
        h.pinGrid(index: 2)
        XCTAssertEqual(h.grid.map(\.name), ["站点a", "站点b", "示例0", "示例1", "示例2", "示例3", "示例4"], "整张网格顺序不变")
        XCTAssertTrue(h.grid[2].isPinned)
        XCTAssertEqual(store.loadAll().map(\.name), ["站点a", "站点b", "示例0"], "成为第 3 个固定项")
        XCTAssertEqual(h.pinToast?.canUndo, true)
    }

    func testPlusInMiddleJoinsEndOfFixedBlockKeepingOthersInOrder() {
        let (h, store, _) = home(pinned: [site("a"), site("b")], chips: chips(5))
        h.pinGrid(index: 4)       // 示例2
        XCTAssertEqual(store.loadAll().map(\.name), ["站点a", "站点b", "示例2"])
        XCTAssertEqual(h.grid.map(\.name), ["站点a", "站点b", "示例2", "示例0", "示例1", "示例3", "示例4"], "固定后落在固定区末尾，其余自动补的相对顺序不变")
        XCTAssertEqual(h.grid.map(\.isPinned), [true, true, true, false, false, false, false])
    }

    func testPlusOnLastCellAndWhenNothingPinned() {
        let (h, store, _) = home(pinned: [site("a"), site("b")], chips: chips(5))
        h.pinGrid(index: 6)       // 示例4
        XCTAssertEqual(store.loadAll().map(\.name), ["站点a", "站点b", "示例4"])
        XCTAssertEqual(h.grid.count, 7)
        let (h2, store2, _) = home(pinned: [], chips: chips(4))
        h2.pinGrid(index: 0)
        XCTAssertEqual(store2.loadAll().map(\.name), ["示例0"])
        XCTAssertEqual(h2.grid.map(\.name), ["示例0", "示例1", "示例2", "示例3"], "第一格点＋，原位不动")
    }

    func testPlusInsertsAfterLastVisibleFixedEvenWithHiddenFeatureBetween() {
        let hidden = PinnedEntry(id: "h", kind: .feature, name: "隐藏功能", value: ShortcutID.tool(.fx))
        let a = site("a"), b = site("b")
        let (h, store, _) = home(pinned: [a, b], chips: chips(3))
        h.isPinnedVisible = { $0.id != "h" }
        store.saveAll([a, hidden, b])      // 存储里 a 和 b 之间有一条这台暂时看不到的功能
        h.refreshPinned()
        XCTAssertEqual(h.grid.map(\.name), ["站点a", "站点b", "示例0", "示例1", "示例2"])
        h.pinGrid(index: 2)
        XCTAssertEqual(Array(store.loadAll().map(\.id).prefix(3)), ["a", "h", "b"], "插在最后一个可见固定项之后，隐藏项位置不动")
        XCTAssertEqual(store.loadAll().count, 4)
        XCTAssertEqual(store.loadAll()[3].name, "示例0")
    }

    func testPlusWhenStoreIsFullShowsFullToast() {
        let many = (0..<15).map { site("s\($0)") }
        let hidden = PinnedEntry(id: "h", kind: .feature, name: "隐藏功能", value: ShortcutID.tool(.fx))
        let (h, store, _) = home(pinned: many, chips: chips(3))
        h.isPinnedVisible = { $0.id != "h" }
        store.saveAll(many + [hidden])      // 存储满了 16 条（含 1 条这台看不到的），网格里还有 1 格自动补
        h.refreshPinned()
        XCTAssertFalse(h.grid[15].isPinned)
        h.pinGrid(index: 15)
        XCTAssertEqual(h.pinToast?.canUndo, false)
        XCTAssertEqual(store.loadAll().count, 16, "满了不静默失败也不挤掉别的")
    }

    // MARK: 三、移除：右键 / ⌘D，撤销回原位

    func testRemoveShowsRemovedToastAndUndoRestoresPosition() {
        let (h, store, delays) = home(pinned: [site("a"), site("b"), site("c")], chips: chips(3))
        h.unpinGrid(index: 1)
        XCTAssertEqual(store.loadAll().map(\.id), ["a", "c"])
        XCTAssertEqual(h.pinToast?.message, L("已移除 %@", "站点b"))
        XCTAssertEqual(h.pinToast?.canUndo, true)
        XCTAssertEqual(delays().last, 5, "移除提示 5 秒")
        h.undoPin()
        XCTAssertEqual(store.loadAll().map(\.id), ["a", "b", "c"], "撤销回到原位置")
        XCTAssertNil(h.pinToast)
    }

    func testCmdDOnPinnedCellRemovesAndCmdZUndoes() {
        let (h, store, _) = home(pinned: [site("a"), site("b")], chips: chips(3))
        h.gridCursor = 0
        XCTAssertTrue(h.handle(key(2, command: true)))
        XCTAssertEqual(store.loadAll().map(\.id), ["b"])
        XCTAssertTrue(h.handle(key(6, command: true)))
        XCTAssertEqual(store.loadAll().map(\.id), ["a", "b"])
    }

    func testCmdDOnAutoCellPinsInPlace() {
        let (h, store, _) = home(pinned: [site("a")], chips: chips(3))
        h.gridCursor = 1
        XCTAssertTrue(h.handle(key(2, command: true)))
        XCTAssertEqual(store.loadAll().map(\.name), ["站点a", "示例0"])
    }

    func testRemovalToastDisappearsOnNextAction() {
        let (h, _, _) = home(pinned: [site("a"), site("b")], chips: chips(3))
        h.unpinGrid(index: 0)
        XCTAssertNotNil(h.pinToast)
        _ = h.handle(key(125))       // 下一次操作：按下方向键
        XCTAssertNil(h.pinToast)
        let (h2, _, _) = home(pinned: [site("a"), site("b")], chips: chips(3))
        h2.unpinGrid(index: 0)
        h2.chooseGrid(index: 0)
        XCTAssertNil(h2.pinToast, "点格子也算下一次操作")
    }

    func testResultRowUnpinAlsoUsesRemovalToast() {
        let e = PinnedEntry(id: "a", kind: .app, name: "计算器", value: "com.apple.calculator")
        let (h, store, _) = home(pinned: [e], chips: chips(3))
        let row = SearchRow(id: 0, kind: .app, command: .app(path: "/System/Applications/Calculator.app", usageKey: "com.apple.calculator"), title: "计算器", detail: "", symbol: "x", iconPath: nil, score: 1, digit: nil)
        h.togglePin(row: row)
        XCTAssertEqual(store.loadAll(), [])
        XCTAssertEqual(h.pinToast?.message, L("已移除 %@", "计算器"))
        XCTAssertEqual(h.pinToast?.canUndo, true)
        h.undoPin()
        XCTAssertEqual(store.loadAll().map(\.id), ["a"])
    }

    // MARK: 四、`w 关键词` 兜底行

    func testPrefixStripping() {
        XCTAssertEqual(MiniBrowserQuery.strippingPrefix("w 天气"), "天气")
        XCTAssertEqual(MiniBrowserQuery.strippingPrefix("W　北京 天气"), "北京 天气")
        XCTAssertEqual(MiniBrowserQuery.strippingPrefix("weather"), "weather", "w 开头的单词不是前缀")
        XCTAssertEqual(MiniBrowserQuery.strippingPrefix("w"), "w")
        XCTAssertEqual(MiniBrowserQuery.strippingPrefix("天气"), "天气")
    }

    func testFallbackRowsUseQueryWithoutWPrefix() {
        let providers = PanelProviderRegistry()
        WebPanelModule.registerMiniProvider(manager: WebSiteManager(directory: FileManager.default.temporaryDirectory.appendingPathComponent("c52-\(UUID().uuidString)")), providers: providers)
        var src = PanelSearchSources(now: Date(), toolContext: ToolContext(enabled: [.web]))
        src.providers = providers
        let h = PanelHomeModel(entry: EntryModel(EntryInputs(), now: Date()), chips: [], sources: src)
        h.scheduler = { _, _ in }
        h.query = "w 关键词"
        var seen: [String] = []
        for r in h.results {
            switch r.command {
            case .fallbackNote(let q), .fallbackTodo(let q), .fallbackSearch(let q), .fallbackAsk(let q), .fallbackFlomo(let q): seen.append(q)
            default: break
            }
        }
        XCTAssertEqual(seen, ["关键词", "关键词", "关键词", "关键词", "关键词"], "五条兜底行都用去掉 w 的词")
        XCTAssertTrue(h.results.contains { if case .providerAction(let id, _) = $0.command { id == WebPanelModule.miniOpenCommandID } else { false } }, "第一行「在小浏览器里打开」仍在")
    }
}
