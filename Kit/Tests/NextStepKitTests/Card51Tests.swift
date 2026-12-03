import XCTest
@testable import NextStepKit

// 0.49.0 卡 51「搜文件入口从搜索框挪到首页网格」单测。
// 不碰真实文件和 Spotlight：后端是假的；偏好、常驻快捷方式都放在一次性的 UserDefaults 套件里。

@MainActor
final class Card51Tests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private func suite() -> UserDefaults { UserDefaults(suiteName: "c51.\(UUID().uuidString)")! }

    private func home(pinned: [PinnedEntry] = [], commands: Bool = false) -> (PanelHomeModel, [String]) {
        let reg = SearchSourceRegistry(defaults: suite())
        reg.register(LocalFileSource(backend: FakeBackend()))
        let providers = PanelProviderRegistry()
        reg.install(into: providers)
        var src = PanelSearchSources(now: Date(), toolContext: ToolContext(enabled: []))
        src.providers = providers; src.searchSources = reg
        if commands {
            src.commandEntries = [PanelCommandEntry(id: SearchModule.scopeCommandID, title: L("搜文件"), symbol: "doc.text.magnifyingglass", keywords: SearchModule.scopeKeywords)]
        }
        let h = PanelHomeModel(entry: EntryModel(EntryInputs(), now: Date()), chips: [], sources: src)
        h.scheduler = { _, _ in }
        h.pinService = PinService(store: PinnedEntryStore(defaults: suite()))
        h.setPinned(pinned)
        return (h, [])
    }

    private let fileTile = PinnedEntry(kind: .feature, name: "搜文件", value: SearchModule.scopeCommandID)

    // MARK: 一、搜索框里没有常驻元素，范围里只有一个胶囊

    func testSearchFieldHasNoScopeElementOutsideScope() {
        let (h, _) = home()
        for q in ["", "报告", "合同 2026"] {
            h.query = q
            XCTAssertNil(h.scopeSource, "「\(q)」不在范围里")
            XCTAssertNil(h.scopeCapsuleTitle, "不在范围里搜索框不出任何范围元素")
            XCTAssertNil(h.scopeCapsuleIcon)
            XCTAssertEqual(h.fieldDisplayText, q)
        }
    }

    func testExactlyOneCapsuleInsideScope() {
        let (h, _) = home()
        h.query = "f 报告"
        XCTAssertEqual(h.scopeSource?.id, "file")
        XCTAssertEqual(h.scopeCapsuleTitle, "文件")
        XCTAssertEqual(h.scopeCapsuleIcon, "cat.file")
        XCTAssertEqual(h.fieldDisplayText, "报告", "输入框里只剩要找的字，前缀由胶囊替它显示")
        h.query = "内容 报告"
        XCTAssertEqual(h.scopeCapsuleTitle, "文件内容")
    }

    func testCapsuleCrossAndDeleteKeyBothLeaveScope() {
        let (h, _) = home()
        h.query = "f 报告"
        h.exitScope()
        XCTAssertNil(h.scopeSource)
        XCTAssertEqual(h.query, "报告", "退出后范围后面的字留着照旧搜")
        h.query = "f "
        XCTAssertNotNil(h.scopeSource)
        XCTAssertTrue(h.handle(HomeKey(keyCode: 51, characters: "")), "空输入按删除键退出")
        XCTAssertNil(h.scopeSource)
    }

    // MARK: 二、首页网格的「搜文件」格：只放一次

    func testSeedFilesTileOnceAndNotBackAfterRemoval() {
        let d = suite(), pinned = PinnedEntryStore(defaults: d)
        _ = pinned.add(PinnedEntry(kind: .app, name: "备忘录", value: "com.apple.Notes"))
        XCTAssertTrue(SearchModule.seedFilesTile(pinned: pinned, defaults: d))
        XCTAssertEqual(pinned.loadAll().map(\.name), ["备忘录", "搜文件"])
        XCTAssertEqual(pinned.loadAll().last?.value, SearchModule.scopeCommandID)
        XCTAssertFalse(SearchModule.seedFilesTile(pinned: pinned, defaults: d), "只放一次")
        PinService(store: pinned).unpin(id: pinned.loadAll().first { $0.value == SearchModule.scopeCommandID }!.id)   // 卡 53：用户移走走用户路径（记移除记号）
        XCTAssertFalse(SearchModule.seedFilesTile(pinned: pinned, defaults: d), "用户移走后不再放回")
        XCTAssertEqual(pinned.loadAll().map(\.name), ["备忘录"])
    }

    func testSeedDoesNotDuplicateWhenAlreadyPinned() {
        let d = suite(), pinned = PinnedEntryStore(defaults: d)
        _ = pinned.add(fileTile)
        XCTAssertFalse(SearchModule.seedFilesTile(pinned: pinned, defaults: d))
        XCTAssertEqual(pinned.loadAll().filter { $0.value == SearchModule.scopeCommandID }.count, 1)
    }

    func testSeedCoexistsWithMiniAndWebsiteTiles() {
        let d = suite(), pinned = PinnedEntryStore(defaults: d)
        XCTAssertTrue(WebPanelModule.seedMiniTile(pinned: pinned, defaults: d))
        XCTAssertTrue(SearchModule.seedFilesTile(pinned: pinned, defaults: d))
        XCTAssertEqual(pinned.loadAll().map(\.value), [WebPanelModule.miniCommandID, SearchModule.scopeCommandID])
        // 小浏览器 / 网站插件的种子再跑一遍也不动搜文件格；两个 key 互不相干
        XCTAssertFalse(WebPanelModule.seedMiniTile(pinned: pinned, defaults: d))
        XCTAssertEqual(pinned.loadAll().count, 2)
        WebPanelModule.removeEntryTile(pinned: pinned, defaults: d)
        XCTAssertEqual(pinned.loadAll().map(\.value), [SearchModule.scopeCommandID], "卸载网站插件只拿掉自己的格")
    }

    func testSeedAppendsAtEndWhenGridFullWithoutDisplacingUserTiles() {
        let d = suite(), pinned = PinnedEntryStore(defaults: d)
        let mine = (0..<PinnedEntryStore.limit).map { PinnedEntry(kind: .url, name: "站\($0)", value: "https://example.com/\($0)") }
        pinned.saveAll(mine)
        XCTAssertTrue(SearchModule.seedFilesTile(pinned: pinned, defaults: d))
        let all = pinned.loadAll()
        XCTAssertEqual(all.count, PinnedEntryStore.limit + 1)
        XCTAssertEqual(Array(all.prefix(PinnedEntryStore.limit)).map(\.name), mine.map(\.name), "用户自己的 16 格一个不动")
        XCTAssertEqual(all.last?.value, SearchModule.scopeCommandID, "排在末尾")
        XCTAssertEqual(pinned.load().count, PinnedEntryStore.limit, "首页只显示前 16 格，多出来的不丢")
    }

    func testGridShowsFilesTileWithDedicatedIconAndName() {
        let items = HomeGrid.build(pinned: [fileTile], chips: [])
        XCTAssertTrue(items.isEmpty || items.first?.iconID == "cat.file")
        XCTAssertEqual(HomeGridItem(source: .pinned(fileTile)).iconID, "cat.file")
        XCTAssertEqual(PinnedFeature.iconID(for: SearchModule.scopeCommandID), "cat.file")
    }

    // MARK: 三、四种进入方式得到同一个状态

    private func assertFileScope(_ h: PanelHomeModel, _ how: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(h.scopeSource?.id, "file", how, file: file, line: line)
        XCTAssertEqual(h.scopeCapsuleTitle, "文件", how, file: file, line: line)
        XCTAssertEqual(h.fieldDisplayText, "", how, file: file, line: line)
        XCTAssertEqual(h.query, "f ", how, file: file, line: line)
    }

    func testFourEntriesReachSameStateAndTelemetry() {
        // 1. 网格点击
        let (g, _) = home(pinned: [fileTile])
        var seen: [(String, String)] = []
        g.onScopeEnter = { seen.append(($0, $1)) }
        var closed = false
        g.onClose = { closed = true }
        XCTAssertEqual(g.grid.first?.name, "搜文件")
        g.chooseGrid(index: 0)
        assertFileScope(g, "网格")
        XCTAssertFalse(closed, "面板保持打开")
        XCTAssertEqual(seen.count, 1); XCTAssertEqual(seen.first?.0, "file"); XCTAssertEqual(seen.first?.1, "grid")

        // 2. 命令（口令「搜文件」「找文件」「files」）
        for word in SearchModule.scopeKeywords {
            let (c, _) = home(commands: true)
            var got: [String] = []
            c.onScopeEnter = { got.append($1) }
            c.query = word
            let i = c.results.firstIndex { $0.command == .command(id: SearchModule.scopeCommandID) }
            XCTAssertNotNil(i, "口令「\(word)」到得了")
            if let i { c.choose(index: i) }
            assertFileScope(c, "口令 \(word)")
            XCTAssertEqual(got, ["command"])
        }

        // 3. 前缀
        let (p, _) = home()
        var viaPrefix: [String] = []
        p.onScopeEnter = { viaPrefix.append($1) }
        p.query = "f "
        assertFileScope(p, "前缀")
        XCTAssertEqual(viaPrefix, ["prefix"])
        let (p2, _) = home()
        p2.query = "文件 "
        XCTAssertEqual(p2.scopeSource?.id, "file")

        // 4. 汇总行（回车把输入换成「前缀 + 原来的字」）
        let (s, _) = home()
        var viaSummary: [String] = []
        s.onScopeEnter = { viaSummary.append($1) }
        s.query = "报告"
        XCTAssertNil(s.scopeSource)
        XCTAssertTrue(s.enterScope(ofCommand: SearchModule.scopeCommandID, via: "summary"))
        XCTAssertEqual(s.scopeSource?.id, "file")
        XCTAssertEqual(s.scopeCapsuleTitle, "文件")
        XCTAssertEqual(viaSummary, ["summary"])
    }

    func testEnterScopeOfUnknownCommandDoesNothing() {
        let (h, _) = home()
        XCTAssertFalse(h.enterScope(ofCommand: "no.such.command", via: "grid"))
        XCTAssertNil(h.scopeSource)
    }

    // MARK: 四、命令本身：口令、绑键、固定

    func testScopeCommandIsPinnableBindableAndKeywordReachable() {
        let table = CommandTable()
        SearchModule.shared.registerCommands(table)
        let spec = table.spec(SearchModule.scopeCommandID)
        XCTAssertNotNil(spec)
        XCTAssertEqual(spec?.canPin, true)
        XCTAssertEqual(spec?.canBind, true)
        XCTAssertEqual(Set(spec?.panelKeywords ?? []), Set(["搜文件", "找文件", "files"]))
        let cmd = ShortcutRegistry.commands(ShortcutContext(plugins: [], pinned: [], panelEnabled: true, screenshotEnabled: false), table: table).first { $0.id == SearchModule.scopeCommandID }
        XCTAssertNotNil(cmd)
        XCTAssertNil(cmd?.defaultSpec, "默认不占键")
        XCTAssertEqual(cmd.map(PinnedFeature.isPinnable), true)
        XCTAssertTrue(table.panelEntries(plugins: []).contains { $0.id == SearchModule.scopeCommandID })
    }

    func testRunningCommandOpensPanelWithFileScopePrefix() {
        let table = CommandTable()
        let module = SearchModule()
        var opened: [String] = []
        module.openPanel = { opened.append($0) }
        module.registerCommands(table)
        _ = table.run(commandID: SearchModule.scopeCommandID, via: .hotkey)
        XCTAssertEqual(opened, ["f "])
    }

    // MARK: 五、清单字段与遥测

    func testManifestDeclaresGridEntry() {
        let e = LocalFileSource(backend: FakeBackend()).scopeEntry
        XCTAssertEqual(e?.commandID, SearchModule.scopeCommandID)
        XCTAssertEqual(e?.iconID, "cat.file")
        XCTAssertEqual(e?.name, "文件")
        XCTAssertNil(RecentProjectSource(backend: FakeBackend()).scopeEntry)
    }

    func testTelemetryStateWhitelist() {
        for ok in ["on", "off", "grid", "command", "prefix", "summary"] {
            XCTAssertEqual(TelemetryEvent.searchSource(source: "file", state: ok).properties["state"] as? String, ok)
        }
        XCTAssertEqual(TelemetryEvent.searchSource(source: "file", state: "button").properties["state"] as? String, "off", "0.48.0 的 button 已取消，不在白名单")
        XCTAssertEqual(TelemetryEvent.searchSource(source: "/Users/x/secret.pdf", state: "grid").properties["source"] as? String, "other")
    }
}
