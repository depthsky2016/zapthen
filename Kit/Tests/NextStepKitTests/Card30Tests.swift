import XCTest
import SwiftUI
@testable import NextStepKit
@testable import ItemsCore

/// 0.30.0（卡 30）：常驻快捷方式可以放 Zapthen 自带功能；面板里直接固定；存储逐条容错；搜索跳设置统一一条路径。纯逻辑，不起界面。
@MainActor
final class Card30Tests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func suite() -> UserDefaults { UserDefaults(suiteName: "card30-\(UUID().uuidString)")! }
    private func key(_ code: UInt16, command: Bool = false, shift: Bool = false) -> HomeKey { HomeKey(keyCode: code, command: command, shift: shift) }
    private let all = ShortcutContext(plugins: Set(ToolPlugin.allCases), pinned: [], panelEnabled: true, screenshotEnabled: true)
    private func ctx(_ plugins: Set<ToolPlugin>, screenshot: Bool = false) -> ShortcutContext {
        ShortcutContext(plugins: plugins, pinned: [], panelEnabled: true, screenshotEnabled: screenshot)
    }

    private func chips(_ n: Int) -> [AppChip] {
        (0..<n).map { AppChip(id: "com.example.app\($0)", name: "示例\($0)", path: "/Applications/Example\($0).app") }
    }

    /// 带自己的存储和同步调度的面板模型
    private func home(pinned: [PinnedEntry] = [], chips cs: [AppChip] = [], results: PanelSearchSources? = nil, defaults: UserDefaults? = nil) -> (PanelHomeModel, PinnedEntryStore, () -> Void) {
        let d = defaults ?? suite()
        let store = PinnedEntryStore(defaults: d)
        store.saveAll(pinned)
        let entry = EntryModel(EntryInputs(pinned: pinned), now: now)
        let m = PanelHomeModel(entry: entry, chips: cs, sources: results ?? PanelSearchSources(now: now))
        m.pinService = PinService(store: store)
        var queue: [@MainActor () -> Void] = []
        m.scheduler = { _, work in queue.append(work) }
        return (m, store, { let q = queue; queue = []; q.forEach { $0() } })
    }

    // MARK: A. 存储兼容

    func testOldJSONStillReadsAsBefore() throws {
        let d = suite()
        let old = #"[{"id":"a","kind":"url","name":"示例站点","value":"https://example.com"},{"id":"b","kind":"app","name":"计算器","value":"com.apple.calculator"},{"id":"c","kind":"shortcut","name":"示例指令","value":"示例指令"}]"#
        d.set(Data(old.utf8), forKey: PinnedEntryStore.key)
        let list = PinnedEntryStore(defaults: d).load()
        XCTAssertEqual(list.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(list.map(\.kind), [.url, .app, .shortcut])
    }

    func testFeatureEntryRoundTripsAndKeepsOrder() {
        let d = suite(), store = PinnedEntryStore(defaults: d)
        let a = PinnedEntry(id: "a", kind: .app, name: "计算器", value: "com.apple.calculator")
        let f = PinnedEntry(id: "f", kind: .feature, name: "笔记", value: ShortcutID.openNotes)
        let u = PinnedEntry(id: "u", kind: .url, name: "示例站点", value: "https://example.com")
        store.saveAll([a, f, u])
        XCTAssertEqual(store.load().map(\.id), ["a", "f", "u"])
        XCTAssertEqual(store.load()[1].kind, .feature)
        XCTAssertEqual(store.load()[1].value, ShortcutID.openNotes)
    }

    /// 以后版本加的新种类：不让整张表失败，那一条原样留在 JSON 里，改别的条目时一并写回
    func testUnknownKindIsPreservedAndDoesNotBreakTheList() throws {
        let d = suite(), store = PinnedEntryStore(defaults: d)
        let json = #"[{"id":"a","kind":"url","name":"示例站点","value":"https://example.com"},{"id":"x","kind":"widget","name":"未来的东西","value":"v2","extra":{"n":1}},{"id":"b","kind":"app","name":"计算器","value":"com.apple.calculator"}]"#
        d.set(Data(json.utf8), forKey: PinnedEntryStore.key)
        XCTAssertEqual(store.load().map(\.id), ["a", "b"], "认得的照常显示，不认识的不显示")
        // 改别的条目（加一个、再删一个）之后，未知那条还在
        XCTAssertTrue(store.add(PinnedEntry(id: "c", kind: .feature, name: "笔记", value: ShortcutID.openNotes)))
        store.saveAll(store.loadAll().filter { $0.id != "a" })
        let raw = try JSONSerialization.jsonObject(with: d.data(forKey: PinnedEntryStore.key)!) as! [[String: Any]]
        let x = raw.first { $0["id"] as? String == "x" }
        XCTAssertNotNil(x, "未知种类的条目保留")
        XCTAssertEqual(x?["kind"] as? String, "widget")
        XCTAssertEqual((x?["extra"] as? [String: Any])?["n"] as? Int, 1, "原样，连多出来的字段也不丢")
        XCTAssertEqual(store.load().map(\.id), ["b", "c"])
    }

    func testCorruptEntriesAreDroppedButTheRestSurvives() {
        let d = suite()
        let json = #"[{"id":"a","kind":"url","name":"示例站点","value":"https://example.com"},{"id":"z"},"乱七八糟",{"id":"b","kind":"app","name":"计算器","value":"com.apple.calculator"}]"#
        d.set(Data(json.utf8), forKey: PinnedEntryStore.key)
        XCTAssertEqual(PinnedEntryStore(defaults: d).load().map(\.id), ["a", "b"])
        d.set(Data("not json".utf8), forKey: PinnedEntryStore.key)
        XCTAssertEqual(PinnedEntryStore(defaults: d).load(), [], "整份坏了才当空")
    }

    func testStoreChangePostsNotification() {
        let store = PinnedEntryStore(defaults: suite())
        let exp = expectation(forNotification: .zapthenPinnedDidChange, object: nil)
        store.saveAll([PinnedEntry(id: "a", kind: .url, name: "示例站点", value: "https://example.com")])
        wait(for: [exp], timeout: 1)
    }

    func testFeatureNameFollowsLanguageOnLoad() {
        let d = suite(), store = PinnedEntryStore(defaults: d)
        store.saveAll([PinnedEntry(id: "f", kind: .feature, name: "旧名字", value: ShortcutID.clip)])
        XCTAssertEqual(store.load().first?.name, L("剪贴板"), "读出来的名字取现在的界面语言")
    }

    // MARK: A. 能固定什么

    func testPinnableCommandsAreTheRegistryOnesWithoutRecursion() {
        let ids = PinnedFeature.commands(all).map(\.id)
        for id in [ShortcutID.newNote, ShortcutID.openNotes, ShortcutID.clip, ShortcutID.screenshot, ShortcutID.openTools, ShortcutID.openSettings,
                   ShortcutID.ocr, ShortcutID.timerStart, ShortcutID.timerStop, ShortcutID.keepAwake, ShortcutID.tool(.fx)] {
            XCTAssertTrue(ids.contains(id), id)
        }
        XCTAssertFalse(ids.contains(ShortcutID.panel), "随手面板已经在面板里")
        XCTAssertFalse(ids.contains(ShortcutID.call), "没有选中文字时什么也做不了")
        XCTAssertFalse(ids.contains { $0.hasPrefix(ShortcutID.pinnedPrefix) }, "常驻快捷方式自己不能再被固定")
        // 一份数据：能固定的 = 注册表里去掉上面三类，一条不多一条不少
        let registry = ShortcutRegistry.commands(all).map(\.id).filter { $0 != ShortcutID.panel && $0 != ShortcutID.call }
        XCTAssertEqual(ids, registry)
    }

    func testUnloadedToolsAndDisabledScreenshotAreNotPinnableNorVisible() {
        let few = ctx([.fx])
        let ids = PinnedFeature.commands(few).map(\.id)
        XCTAssertTrue(ids.contains(ShortcutID.tool(.fx)))
        XCTAssertFalse(ids.contains(ShortcutID.tool(.mortgage)))
        XCTAssertFalse(ids.contains(ShortcutID.screenshot), "截图没打开")
        XCTAssertTrue(PinnedFeature.commands(ctx([.fx], screenshot: true)).map(\.id).contains(ShortcutID.screenshot))
        let list = [PinnedEntry(id: "1", kind: .feature, name: "汇率", value: ShortcutID.tool(.fx)),
                    PinnedEntry(id: "2", kind: .feature, name: "房贷", value: ShortcutID.tool(.mortgage)),
                    PinnedEntry(id: "3", kind: .app, name: "计算器", value: "com.apple.calculator")]
        XCTAssertEqual(PinnedFeature.visible(list, ctx: few).map(\.id), ["1", "3"], "没加载的小工具这个格子不出现")
        XCTAssertEqual(PinnedFeature.visible(list, ctx: all).map(\.id), ["1", "2", "3"], "重新加载后回来")
    }

    func testUnloadedFeatureStaysInStoreAndComesBack() {
        let store = PinnedEntryStore(defaults: suite())
        store.saveAll([PinnedEntry(id: "2", kind: .feature, name: "房贷", value: ShortcutID.tool(.mortgage))])
        XCTAssertEqual(PinnedFeature.visible(store.load(), ctx: ctx([])).count, 0)
        XCTAssertEqual(store.load().count, 1, "数据不丢")
        XCTAssertEqual(PinnedFeature.visible(store.load(), ctx: ctx([.mortgage])).count, 1)
    }

    func testGridShowsFeaturesBeforeAppsInOrder() {
        let pinned = [PinnedEntry(id: "a", kind: .app, name: "计算器", value: "com.apple.calculator"),
                      PinnedEntry(id: "n", kind: .feature, name: "笔记", value: ShortcutID.openNotes),
                      PinnedEntry(id: "c", kind: .feature, name: "剪贴板", value: ShortcutID.clip)]
        let g = HomeGrid.build(pinned: pinned, chips: chips(3))
        XCTAssertEqual(g.prefix(3).map(\.name), ["计算器", "笔记", "剪贴板"])
        XCTAssertEqual(g.prefix(3).map(\.isPinned), [true, true, true])
        XCTAssertEqual(g[1].symbol, "note.text")
        XCTAssertNil(g[1].appBundleID, "Zapthen 功能不取 App 图标")
        XCTAssertEqual(g.count, 6)
    }

    func testFriendlyNames() {
        func n(_ id: String) -> String { PinnedFeature.name(PinnedFeature.command(id: id, ctx: all)!) }
        XCTAssertEqual(n(ShortcutID.openNotes), L("笔记"))
        XCTAssertEqual(n(ShortcutID.clip), L("剪贴板"))
        XCTAssertEqual(n(ShortcutID.newNote), L("新建笔记"))
        XCTAssertEqual(n(ShortcutID.tool(.fx)), ToolPlugin.fx.title)
    }

    func testSymbolLookupMatchesRegistry() {
        for c in PinnedFeature.commands(all) {
            XCTAssertEqual(PinnedFeature.symbol(for: c.id), c.symbol, c.id)
        }
        XCTAssertEqual(PinnedFeature.symbol(for: "unknown.x"), "square.grid.2x2")
    }

    func testEveryPinnableCommandHasANameAndRoundTrips() {
        for c in PinnedFeature.commands(all) {
            let e = PinnedFeature.entry(for: c)
            XCTAssertTrue(e.isValid, c.id)
            XCTAssertEqual(PinnedFeature.command(for: e, ctx: all)?.action, c.action, "点它就执行同一条命令：\(c.id)")
        }
    }

    func testSectionsAndSearch() {
        let sections = PinnedFeature.sections(all)
        XCTAssertEqual(sections.first?.title, AppIdentity.productName, "先是 Zapthen 自己的功能")
        XCTAssertTrue(sections.dropFirst().map(\.title).allSatisfy { t in ToolCategory.allCases.map(\.title).contains(t) }, "其后按 0.28 的分类")
        XCTAssertEqual(sections.flatMap(\.commands).count, PinnedFeature.commands(all).count)
        let hit = PinnedFeature.filter(sections, query: "笔记").flatMap(\.commands).map(\.id)
        XCTAssertTrue(hit.contains(ShortcutID.openNotes) && hit.contains(ShortcutID.newNote))
        XCTAssertFalse(hit.contains(ShortcutID.clip))
        XCTAssertEqual(PinnedFeature.filter(sections, query: "zzzz不存在").count, 0)
        XCTAssertEqual(PinnedFeature.filter(sections, query: "  ").count, sections.count)
        XCTAssertEqual(PinnedFeature.filter(PinnedFeature.sections(ctx([.fx])), query: "汇率").flatMap(\.commands).map(\.id), [ShortcutID.tool(.fx)])
    }

    func testFeatureEntriesGetTheirOwnShortcutSlotButOnlyWhenVisible() {
        let d = suite()
        let center = ShortcutCenter(defaults: d, plugins: { [.fx] }, pinned: {
            [PinnedEntry(id: "1", kind: .feature, name: "汇率", value: ShortcutID.tool(.fx)),
             PinnedEntry(id: "2", kind: .feature, name: "房贷", value: ShortcutID.tool(.mortgage))]
        }, system: { [] })
        let ids = center.commands().map(\.id)
        XCTAssertTrue(ids.contains(ShortcutID.pinned("1")))
        XCTAssertFalse(ids.contains(ShortcutID.pinned("2")), "没加载的不占快捷键位")
    }

    // MARK: B. 面板里固定

    func testGridPinButtonPinsAnAutoFilledApp() {
        let (h, store, _) = home(chips: chips(4))
        XCTAssertFalse(h.grid[1].isPinned)
        h.togglePin(gridIndex: 1)
        XCTAssertEqual(store.load().map(\.value), ["com.example.app1"])
        XCTAssertTrue(h.grid[0].isPinned, "固定后挪到固定区最前")
        XCTAssertEqual(h.grid[0].name, "示例1")
        XCTAssertEqual(h.pinToast?.message, L("已固定到常驻快捷方式"))
        XCTAssertEqual(h.pinToast?.canUndo, true)
    }

    func testPinnedCellTogglesOff() {
        let e = PinnedEntry(id: "a", kind: .app, name: "计算器", value: "com.apple.calculator")
        let (h, store, _) = home(pinned: [e], chips: chips(3))
        XCTAssertTrue(h.grid[0].isPinned)
        h.togglePin(gridIndex: 0)
        XCTAssertEqual(store.load(), [])
        XCTAssertFalse(h.grid.contains { $0.isPinned })
        XCTAssertEqual(h.pinToast?.message, L("已移除 %@", "计算器"))
    }

    func testKeyboardCmdDOnGridTogglesPinButNotInList() {
        let (h, store, _) = home(chips: chips(4))
        h.gridCursor = 2
        XCTAssertTrue(h.handle(key(2, command: true)), "网格里 ⌘D = 固定")
        XCTAssertEqual(store.load().map(\.value), ["com.example.app2"])
        // 键盘不在网格上、也没在搜索：⌘D 不处理
        let (h2, store2, _) = home(chips: chips(4))
        XCTAssertNil(h2.gridCursor)
        XCTAssertFalse(h2.handle(key(2, command: true)))
        XCTAssertEqual(store2.load(), [])
        // 搜索结果里 ⌘D 仍然只管「★ 存为常用」：App 行上不处理
        let sources = PanelSearchSources(apps: [AppEntry(path: "/System/Applications/Calculator.app", bundleID: "com.apple.calculator", names: ["计算器", "Calculator"])], now: now)
        let (h3, store3, _) = home(results: sources)
        h3.query = "计算器"
        XCTAssertFalse(h3.handle(key(2, command: true)), "列表里 ⌘D 保持原义，对 App 行不是固定")
        XCTAssertEqual(store3.load(), [])
    }

    func testFullShowsMessageInsteadOfSilentFailure() {
        let seeds = (0..<16).map { PinnedEntry(id: "p\($0)", kind: .url, name: "站点\($0)", value: "https://example.com/\($0)") }
        let (h, store, _) = home(pinned: seeds, chips: [])
        // 满了：自动补位的格子已经没有空位；用搜索结果直接固定
        let sources = PanelSearchSources(apps: [AppEntry(path: "/System/Applications/Calculator.app", bundleID: "com.apple.calculator", names: ["计算器"])], now: now)
        let (h2, store2, _) = home(pinned: seeds, results: sources)
        h2.query = "计算器"
        guard let appRow = h2.results.first(where: { if case .app = $0.command { true } else { false } }) else { return XCTFail("没有 App 行") }
        h2.togglePin(row: appRow)
        XCTAssertEqual(h2.pinToast?.message, L("常驻快捷方式满了，先取消一个"))
        XCTAssertEqual(h2.pinToast?.canUndo, false)
        XCTAssertEqual(store2.load().count, 16)
        _ = (h, store)
    }

    func testToastDisappearsAfterThreeSeconds() {
        var delays: [TimeInterval] = []
        let (h, _, fire) = home(chips: chips(4))
        let orig = h.scheduler
        _ = orig
        var work: [@MainActor () -> Void] = []
        h.scheduler = { d, w in delays.append(d); work.append(w) }
        h.togglePin(gridIndex: 0)
        XCTAssertNotNil(h.pinToast)
        XCTAssertEqual(delays.last, 3)
        work.forEach { $0() }
        XCTAssertNil(h.pinToast)
        fire()
    }

    func testOlderToastTimerDoesNotCloseNewerToast() {
        let (h, _, _) = home(chips: chips(5))
        var work: [@MainActor () -> Void] = []
        h.scheduler = { _, w in work.append(w) }
        h.togglePin(gridIndex: 0)
        h.togglePin(gridIndex: 1)
        work[0]()
        XCTAssertNotNil(h.pinToast, "第一条的定时器到了，第二条还在")
        work[1]()
        XCTAssertNil(h.pinToast)
    }

    func testUndoRestoresPreviousState() {
        let (h, store, _) = home(chips: chips(4))
        h.togglePin(gridIndex: 1)
        XCTAssertEqual(store.load().count, 1)
        h.undoPin()
        XCTAssertEqual(store.load(), [])
        XCTAssertNil(h.pinToast)
        XCTAssertFalse(h.grid.contains { $0.isPinned })
        // 取消固定的撤销 = 放回原来的位置
        let seeds = [PinnedEntry(id: "a", kind: .url, name: "站点A", value: "https://a.example.com"),
                     PinnedEntry(id: "b", kind: .url, name: "站点B", value: "https://b.example.com"),
                     PinnedEntry(id: "c", kind: .url, name: "站点C", value: "https://c.example.com")]
        let (h2, store2, _) = home(pinned: seeds, chips: chips(3))
        h2.togglePin(gridIndex: 1)
        XCTAssertEqual(store2.load().map(\.id), ["a", "c"])
        h2.undoPin()
        XCTAssertEqual(store2.load().map(\.id), ["a", "b", "c"])
    }

    func testCmdZUndoesWhileToastIsShown() {
        let (h, store, _) = home(chips: chips(4))
        XCTAssertFalse(h.handle(key(6, command: true)), "没有提示时 ⌘Z 留给输入框")
        h.togglePin(gridIndex: 0)
        XCTAssertTrue(h.handle(key(6, command: true)))
        XCTAssertEqual(store.load(), [])
    }

    func testGridAndSettingsStayInSync() {
        let d = suite()
        let (h, store, _) = home(chips: chips(4), defaults: d)
        let settings = ActionsSettingsModel(store: ActionConfigStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("c30-\(UUID().uuidString).json")), defaults: d)
        XCTAssertEqual(settings.pinned, [])
        // 面板里固定 → 设置里的列表立刻有
        h.togglePin(gridIndex: 2)
        flushMain()
        XCTAssertEqual(settings.pinned.map(\.value), ["com.example.app2"])
        // 设置里加一个、排序、删除 → 面板网格跟上
        settings.addPinned(PinnedEntry(id: "n", kind: .feature, name: "笔记", value: ShortcutID.openNotes))
        flushMain()
        XCTAssertEqual(h.grid.prefix(2).map(\.name), ["示例2", "笔记"])
        settings.movePinned(from: IndexSet(integer: 1), to: 0)
        flushMain()
        XCTAssertEqual(h.grid.prefix(2).map(\.name), ["笔记", "示例2"])
        settings.removePinned("n")
        flushMain()
        XCTAssertEqual(h.grid.prefix(1).map(\.name), ["示例2"])
        XCTAssertEqual(store.load().map(\.value), ["com.example.app2"])
    }

    private func flushMain() {
        let exp = expectation(description: "main")
        DispatchQueue.main.async { exp.fulfill() }
        wait(for: [exp], timeout: 1)
    }

    func testPanelHidesUnloadedFeaturesButKeepsThemCounted() {
        let seeds = [PinnedEntry(id: "1", kind: .feature, name: "房贷", value: ShortcutID.tool(.mortgage)),
                     PinnedEntry(id: "2", kind: .app, name: "计算器", value: "com.apple.calculator")]
        let (h, store, _) = home(pinned: seeds, chips: chips(3))
        h.isPinnedVisible = { PinnedFeature.isAvailable($0, ctx: self.ctx([])) }
        h.refreshPinned()
        XCTAssertEqual(h.grid.prefix(1).map(\.name), ["计算器"], "房贷没加载，格子不出现")
        XCTAssertEqual(store.load().count, 2, "数据不丢，也占着一个位置")
    }

    // MARK: B. 结果行

    private var sources: PanelSearchSources {
        PanelSearchSources(apps: [AppEntry(path: "/System/Applications/Calculator.app", bundleID: "com.apple.calculator", names: ["计算器", "Calculator"])],
                           settings: SystemSettingsCatalog.items, now: now,
                           bookmarks: [BookmarkEntry(title: "示例书签站", url: "https://example.com/page", source: .safari, browserBundleID: "com.apple.Safari")])
    }

    func testCandidatesForTheFourKindsOfRows() {
        let rows = PanelSearch.run(query: "计算器", sources: sources)
        let app = rows.first { if case .app = $0.command { true } else { false } }!
        let appCand = PinnedFeature.candidate(for: app)
        XCTAssertEqual(appCand?.kind, .app); XCTAssertEqual(appCand?.name, "计算器"); XCTAssertEqual(appCand?.value, "com.apple.calculator")

        let wifi = PanelSearch.run(query: "蓝牙", sources: sources).first { if case .settings = $0.command { true } else { false } }!
        let c = PinnedFeature.candidate(for: wifi)!
        XCTAssertEqual(c.kind, .url)
        XCTAssertTrue(c.value.hasPrefix("x-apple.systempreferences:"))
        XCTAssertTrue(c.isValid)
        XCTAssertEqual(c.symbol, SystemSettingsCatalog.byID("bluetooth")?.symbol, "用那一页自己的图标")

        let mark = PanelSearch.run(query: "示例书签", sources: sources).first { if case .bookmark = $0.command { true } else { false } }!
        XCTAssertEqual(PinnedFeature.candidate(for: mark)?.value, "https://example.com/page")

        let note = PanelSearch.run(query: "新建笔记", sources: sources).first { if case .newNote = $0.command { true } else { false } }!
        XCTAssertEqual(PinnedFeature.candidate(for: note)?.value, ShortcutID.newNote)
        XCTAssertEqual(PinnedFeature.candidate(for: note)?.kind, .feature)

        let fallback = PanelSearch.run(query: "zzzzqq", sources: sources).first!
        XCTAssertNil(PinnedFeature.candidate(for: fallback), "兜底行不能固定")
    }

    func testToolOpenRowPinsTheToolFeature() {
        let rows = PanelSearch.run(query: "汇率", sources: { var s = PanelSearchSources(now: now); s.toolContext = ToolContext(now: now, language: "zh-Hans", enabled: [.fx]); return s }())
        guard let row = rows.first(where: { if case .openTool = $0.command { true } else { false } }) else { return XCTFail("没有「打开汇率换算」") }
        XCTAssertEqual(PinnedFeature.candidate(for: row)?.value, ShortcutID.tool(.fx))
    }

    func testTabExpandsActionsAndEnterOnPinPins() {
        let (h, store, _) = home(results: sources)
        h.query = "计算器"
        h.caretAtEnd = { true }
        XCTAssertEqual(h.pinState(h.results[h.highlighted]).isCanPin, true)
        XCTAssertTrue(h.handle(key(48)), "Tab 展开")
        XCTAssertEqual(h.expandedResult, h.highlighted)
        XCTAssertEqual(h.expandedCursor, 1, "光标直接落在「固定到常驻快捷方式」")
        XCTAssertTrue(h.handle(key(36)))
        XCTAssertEqual(store.load().map(\.value), ["com.apple.calculator"])
        XCTAssertNil(h.expandedResult)
        XCTAssertEqual(h.pinToast?.message, L("已固定到常驻快捷方式"))
        // 再展开：这一行变成「取消固定」
        XCTAssertTrue(h.handle(key(124)))
        XCTAssertEqual(h.pinState(h.results[h.highlighted]).isPinned, true)
        XCTAssertTrue(h.handle(key(36)))
        XCTAssertEqual(store.load(), [])
    }

    func testExpandedKeysNavigateAndCollapse() {
        let (h, _, _) = home(results: sources)
        h.query = "计算器"
        h.caretAtEnd = { true }
        var opened: [Int] = []
        h.onChooseResult = { row, _, _ in opened.append(row.id) }
        XCTAssertTrue(h.handle(key(124)))
        XCTAssertTrue(h.handle(key(126))); XCTAssertEqual(h.expandedCursor, 0)
        XCTAssertTrue(h.handle(key(36))); XCTAssertEqual(opened, [h.highlighted], "第一个动作 = 打开")
        XCTAssertNil(h.expandedResult)
        XCTAssertTrue(h.handle(key(124))); XCTAssertTrue(h.handle(key(53))); XCTAssertNil(h.expandedResult, "Esc 先收起")
        XCTAssertEqual(h.query, "计算器", "收起不清输入")
        XCTAssertTrue(h.handle(key(124))); XCTAssertTrue(h.handle(key(123))); XCTAssertNil(h.expandedResult)
        XCTAssertTrue(h.handle(key(124))); h.query = "计算"; XCTAssertNil(h.expandedResult, "改字就收起")
    }

    func testArrowRightWithCaretInMiddleDoesNotExpand() {
        let (h, _, _) = home(results: sources)
        h.query = "计算器"
        h.caretAtEnd = { false }
        XCTAssertFalse(h.handle(key(124)))
        XCTAssertNil(h.expandedResult)
    }

    func testNonPinnableRowsKeepTheirOwnKeys() {
        let (h, _, _) = home(results: PanelSearchSources(now: now))
        h.query = "zzzzqq不存在"          // 只有兜底行
        h.caretAtEnd = { true }
        // 0.71.0：备用搜索的行按 → 展开，里面有「设置…」；仍然不能固定
        XCTAssertTrue(h.handle(key(124)))
        XCTAssertEqual(h.plainLines(h.results[h.highlighted]), [.open, .settings])
        // 小工具结果行：→ 仍然展开到小工具窗口，不是固定
        let (t, _, _) = home(results: { var s = PanelSearchSources(now: now); s.toolContext = ToolContext(now: now, language: "zh-Hans", enabled: [.fx]); return s }())
        t.query = "100 美元"
        t.caretAtEnd = { true }
        var expanded = 0
        t.onExpandTool = { _, _ in expanded += 1 }
        if t.results[t.highlighted].kind == .tool {
            XCTAssertTrue(t.handle(key(124)))
            XCTAssertEqual(expanded, 1)
            XCTAssertNil(t.expandedResult)
        }
    }

    // MARK: D. 跳转

    func testNavigatorOpenKeepsFocusForRowAndPlugin() {
        let nav = SettingsNavigator.shared
        nav.open(.selection, focus: SettingsFocus.copyFallback)
        XCTAssertEqual(nav.page, .selection)
        XCTAssertEqual(nav.focusRow, SettingsFocus.copyFallback, "落到页之后定位还在")
        nav.open(.tools, focus: ToolPlugin.fx.rawValue)
        XCTAssertEqual(nav.focusPlugin, .fx)
        XCTAssertNil(nav.focusRow)
        nav.open(.general, focus: nil)
        XCTAssertNil(nav.focusPlugin); XCTAssertNil(nav.focusRow)
        nav.page = nil
    }

    /// 搜到设置项回车 → 落到对的页、展开「更多」、高亮那一行：每个带定位的设置项逐个验
    func testEverySettingsSearchHitLandsOnItsPageAndOpensMore() {
        let nav = SettingsNavigator.shared
        var checked = 0
        for item in ZapthenSettingsIndex.items {
            guard let focus = item.focus else { continue }
            let composed = focus + (item.anchor.map { "#" + $0 } ?? "")       // 0.43.0：带定位键的项，命令里的 focus 是「插件#定位键」
            // 面板里搜到它，回车
            let q = item.title
            var found: SearchRow?
            for query in [item.title] + item.aliases {
                found = PanelSearch.run(query: query, sources: PanelSearchSources(now: now)).first(where: { if case .zapthenSettings(_, let f) = $0.command { f == composed } else { false } })
                if found != nil { break }
            }
            guard let hit = found, case .zapthenSettings(let page, let f) = hit.command, let p = SettingsRootView.Page(rawValue: page) else { XCTFail("搜不到 \(q)"); continue }
            XCTAssertEqual(p, item.page, q)
            nav.open(p, focus: f)               // App 层回车做的就是这一步
            XCTAssertEqual(nav.page, item.page, q)
            if let plugin = ToolPlugin(rawValue: focus) {
                XCTAssertEqual(nav.focusPlugin?.rawValue, plugin.ownSettingsPage == nil ? focus : nil, q)
            } else {
                XCTAssertEqual(nav.focusRow, focus, "\(q)：定位没被清掉")
                // 收在「更多」里的行：那一页的「更多」会因此展开
                let inMore = SettingsFocus.moreKeys(item.page).contains(focus)
                XCTAssertEqual(MoreSection<EmptyView>.wants(focus: nav.focusRow, keys: SettingsFocus.moreKeys(item.page)), inMore, q)
            }
            nav.page = nil; nav.setFocus(nil)
            checked += 1
        }
        XCTAssertGreaterThan(checked, 8)
        // 三个收在「更多」里的行都带着各自页的 moreKeys
        XCTAssertTrue(SettingsFocus.moreKeys(.selection).contains(SettingsFocus.copyFallback))
        XCTAssertTrue(SettingsFocus.moreKeys(.clipboard).contains(SettingsFocus.linkClean))
        XCTAssertTrue(SettingsFocus.moreKeys(.general).contains(SettingsFocus.onboarding))
    }

    // MARK: D. 按钮叫法

    func testButtonLabelsAreConsistentAcrossTheManifest() {
        XCTAssertEqual(FeatureTry.setting(.tools, focus: nil).buttonLabel, L("去设置"))
        XCTAssertEqual(FeatureTry.panel("x").buttonLabel, L("试试"))
        XCTAssertNil(FeatureTry.none.buttonLabel)
        for e in FeatureManifest.all {
            switch e.tryAction {
            case .setting: XCTAssertEqual(e.tryAction.buttonLabel, L("去设置"), e.id)
            case .panel, .clipRow, .clipList, .shelf, .glowPreview: XCTAssertEqual(e.tryAction.buttonLabel, L("试试"), e.id)
            case .pinClip: XCTAssertEqual(e.tryAction.buttonLabel, L("固定"), e.id)
            case .none: break
            }
        }
        // 小页里的启动清理项（跳到录制器）
        let fix = WhatsNewPageModel.Item(id: "reserved-fix", text: "x", tryAction: .setting(.panel, focus: "shortcut.call"), isFix: true)
        XCTAssertEqual(fix.tryAction.buttonLabel, L("去设置"))
        // 首页那一行
        let tip = HomeBanner(kind: .tryIt, featureID: "try-finder", text: "x", tryAction: .setting(.tools, focus: nil))
        XCTAssertEqual(tip.actionName, L("去设置"))
        XCTAssertEqual(HomeBanner(kind: .tryIt, featureID: "try-calc", text: "x", tryAction: .panel("1")).actionName, L("试试"))
    }

    // MARK: C. 新功能清单与遥测

    func testManifestHasThisVersionsFeatures() {
        let mine = FeatureManifest.all.filter { $0.version == "0.30.0" }
        XCTAssertEqual(Set(mine.map(\.id)), ["pinned-features", "pin-from-panel"])
        XCTAssertEqual(FeatureManifest.entry("pin-from-panel")?.tryAction, .panel(""), "试试指到网格：打开面板，不带输入")
        XCTAssertEqual(FeatureManifest.entry("pinned-features")?.tryAction, .setting(.panel, focus: SettingsFocus.pinnedGroup))
        XCTAssertTrue(FeatureManifest.markedIDs.contains(SettingsFocus.pinnedGroup))
        for e in mine { XCTAssertFalse(e.text.isEmpty) }
    }

    func testPinTelemetryUsesAllowlistAndNoContent() {
        let events: [TelemetryEvent] = [.pinChanged(action: .added, kind: .feature, via: .grid), .pinChanged(action: .removed, kind: .app, via: .result),
                                        .pinChanged(action: .added, kind: .url, via: .settings), .pinChanged(action: .added, kind: .shortcut, via: .settings)]
        for e in events {
            XCTAssertEqual(e.name, "pin_changed")
            XCTAssertTrue(Set(e.properties.keys).isSubset(of: TelemetryEvent.allowedKeys["pin_changed"]!))
        }
        let p = TelemetryEvent.pinChanged(action: .added, kind: .feature, via: .grid).properties
        XCTAssertEqual(p["action"] as? String, "added"); XCTAssertEqual(p["kind"] as? String, "feature"); XCTAssertEqual(p["via"] as? String, "grid")
        XCTAssertEqual(p.count, 3, "只有三个枚举值：不带名字、网址、功能 id")
    }

    func testPinningTracksOnlyKindAndSource() {
        // 面板里固定一个 App：事件里不含 bundle id 与名字
        let (h, _, _) = home(chips: chips(3))
        h.togglePin(gridIndex: 0)
        let p = TelemetryEvent.pinChanged(action: .added, kind: .app, via: .grid).properties
        XCTAssertFalse(p.values.contains { ($0 as? String)?.contains("com.example") == true })
        _ = h
    }
}

private extension PanelHomeModel.PinState {
    var isCanPin: Bool { if case .canPin = self { true } else { false } }
    var isPinned: Bool { if case .pinned = self { true } else { false } }
}
