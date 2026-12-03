import XCTest
@testable import NextStepKit
@testable import ItemsCore

/// 0.26.0（卡 26）：访达里按住右键选中的文件必须出这个文件能做的事（判定纯逻辑）；随手面板首页的「常驻快捷方式」大图标网格；
/// 设置搜索跳到收在「更多」里的项。纯逻辑，不起界面。
@MainActor
final class Card26Tests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let finder = PressRouter.finderID

    // MARK: A. 判定：访达里文件先于文字

    private func route(_ app: String?, _ target: PressTargetKind, editable: Bool = false, files: Int = 0, text: Int = 0) -> PressRoute {
        PressRouter.route(PressContext(frontApp: app, target: target, focusEditable: editable, fileCount: files, selectedTextCount: text))
    }

    /// 10-30 10:08 日志里的现场：访达把选中文件的名字当文字报出来（target = 文字），旧逻辑弹「复制这段字」
    func testFinderFilesWinOverTheFileNameReportedAsText() {
        // 列表 / 图标 / 分栏 / 画廊四种视图在判定层是同一组输入：鼠标下是文件名（文字）或什么都读不到，选中 N 个文件
        for view in ["列表", "图标", "分栏", "画廊"] {
            for target in [PressTargetKind.text, .nothing] {
                XCTAssertEqual(route(finder, target, files: 1), .files, "\(view)视图选中 1 个 PDF，鼠标下 \(target)")
                XCTAssertEqual(route(finder, target, files: 3), .files, "\(view)视图选中多个 PDF")
                XCTAssertEqual(route(finder, target, files: 2), .files, "\(view)视图选中 2 张图")
                XCTAssertEqual(route(finder, target, files: 4), .files, "\(view)视图混选")
            }
        }
        XCTAssertEqual(route(finder, .text, files: 1, text: 33), .files, "访达把文件名当选中文字时，文件优先")
    }

    func testFinderDesktopFilesGoToFilesToo() {
        XCTAssertEqual(route(finder, .nothing, files: 1), .files, "桌面上的文件（读法不同，判定同一条）")
        XCTAssertEqual(route(finder, .text, files: 2), .files)
    }

    func testFinderRenamingSearchFieldAndPathBarStayText() {
        XCTAssertEqual(route(finder, .text, editable: true, files: 1, text: 5), .selectionActions, "改名中的文件名框里选着字：按文字处理")
        XCTAssertEqual(route(finder, .text, editable: true, files: 1), .copyText, "焦点在可编辑文字：不走文件")
        XCTAssertEqual(route(finder, .editable, editable: true, files: 1), .editableList, "搜索框 / 路径栏")
        XCTAssertEqual(route(finder, .editable, files: 1), .editableList, "鼠标正压在输入框上也是粘贴列表")
    }

    func testFinderWithoutFilesBehavesAsBefore() {
        XCTAssertEqual(route(finder, .text), .copyText)
        XCTAssertEqual(route(finder, .text, text: 4), .selectionActions)
        XCTAssertEqual(route(finder, .nothing), .entryPanel)
        XCTAssertEqual(route(finder, .link), .link)
    }

    func testOtherAppsNeverTakeTheFilesRoute() {
        XCTAssertEqual(route("com.apple.Safari", .text, files: 3), .copyText, "文件只认访达")
        XCTAssertEqual(route(nil, .nothing, files: 3), .entryPanel)
        XCTAssertEqual(route("com.apple.Notes", .editable), .editableList)
        XCTAssertEqual(route("com.apple.Notes", .text, text: 9), .selectionActions)
        XCTAssertEqual(route("com.apple.Notes", .link), .link)
    }

    func testSecureAndOwnWindowAlwaysIgnored() {
        XCTAssertEqual(route(finder, .secure, files: 2), .ignored)
        XCTAssertEqual(route(finder, .ownWindow, files: 2), .ignored)
        XCTAssertEqual(route("com.apple.Notes", .secure, text: 4), .ignored)
    }

    func testFilePickUsesWholeSelectionOrOnlyTheOneUnderMouse() {
        let sel = ["/t/a.pdf", "/t/b.pdf", "/t/c.png"]
        XCTAssertEqual(FinderFilePick.resolve(selection: sel, underMouse: "/t/b.pdf"), sel, "压着的在选区里：整个选区")
        XCTAssertEqual(FinderFilePick.resolve(selection: sel, underMouse: "/t/z.pdf"), ["/t/z.pdf"], "压着的不在选区里：只对它一个")
        XCTAssertEqual(FinderFilePick.resolve(selection: sel, underMouse: nil), sel, "读不到鼠标下的文件：用选区")
        XCTAssertEqual(FinderFilePick.resolve(selection: [], underMouse: "/t/z.pdf"), ["/t/z.pdf"], "桌面上没有选区也行")
        XCTAssertTrue(FinderFilePick.resolve(selection: [], underMouse: nil).isEmpty)
    }

    func testFileKindForTheLog() {
        XCTAssertEqual(FinderFileKind.of([]), .none)
        XCTAssertEqual(FinderFileKind.of(["/t/a.pdf"]), .pdf)
        XCTAssertEqual(FinderFileKind.of(["/t/a.PDF", "/t/b.pdf", "/t/c.pdf"]), .pdf)
        XCTAssertEqual(FinderFileKind.of(["/t/a.png", "/t/b.JPG"]), .image)
        XCTAssertEqual(FinderFileKind.of(["/t/a.pdf", "/t/b.png"]), .mixed)
        XCTAssertEqual(FinderFileKind.of(["/t/a.pdf", "/t/b.txt"]), .mixed)
        XCTAssertEqual(FinderFileKind.of(["/t/a.txt", "/t/b.zip"]), .other)
    }

    func testFinderFilesVerdictReasonIsInTheLogWhitelist() {
        let v = SelectionVerdict(app: finder, engine: .other, axOn: true, outcome: .shown, reason: "finder-files")
        XCTAssertTrue(v.line.contains("原因=finder-files"), v.line)
    }

    // MARK: A3. 没加载插件：面板里给「去加载」

    func testHintRowOnlyWhenNothingUsableAndTypeHasPlugin() {
        var pdf = EntryInputs(); pdf.filePaths = ["/t/a.pdf"]
        pdf.imageToolsEnabled = false
        let m = EntryModel(pdf, now: now)
        XCTAssertEqual(m.rows.map(\.command), [.fileToolsHint(.pdf), .shelfPut], "0.33.0：提示行之后是「放进文件架…」")
        XCTAssertEqual(m.lines.count, 1)
        XCTAssertEqual(m.lines[0].title, L("这类文件可以用的小工具"))
        XCTAssertEqual(m.lines[0].actionName, L("去加载"))
        XCTAssertEqual(m.lines[0].meta, "a.pdf")

        var img = EntryInputs(); img.imagePaths = ["/t/a.png"]; img.filePaths = ["/t/a.png"]; img.imageToolsEnabled = false
        XCTAssertEqual(EntryModel(img, now: now).rows.map(\.command), [.fileToolsHint(.image), .shelfPut])

        var txt = EntryInputs(); txt.filePaths = ["/t/a.txt"]
        XCTAssertEqual(EntryModel(txt, now: now).rows.map(\.command), [.shelfPut], "单个文本文件没有对应的小工具：不出提示，只有「放进文件架…」")

        var loaded = EntryInputs(); loaded.filePaths = ["/t/a.pdf"]; loaded.fileTools = [.pdf]
        XCTAssertFalse(EntryModel(loaded, now: now).rows.contains { if case .fileToolsHint = $0.command { true } else { false } }, "已有可用的小工具：不再提示")
    }

    func testSuggestedPluginsFollowTheFileType() {
        XCTAssertEqual(FileOps.suggestedPlugins(paths: ["/t/a.pdf"]), [.pdf, .pdfImage])
        XCTAssertEqual(FileOps.suggestedPlugins(paths: ["/t/a.png"]), [.image, .ocr, .pdfImage, .cutout])
        XCTAssertEqual(FileOps.suggestedPlugins(paths: ["/t/a.txt", "/t/b.txt"]), [.rename])
        XCTAssertEqual(FileOps.suggestedPlugins(paths: ["/t/a.txt"]), [])
    }

    func testHintNeverAppearsOnPanelWhenNoFinderFiles() {
        XCTAssertTrue(EntryModel(EntryInputs(), now: now).rows.isEmpty)
    }

    // MARK: B. 常驻快捷方式网格

    private func chip(_ i: Int, id: String? = nil) -> AppChip { AppChip(id: id ?? "com.example.app\(i)", name: "App \(i)", path: "/Applications/App\(i).app") }
    private func pin(_ i: Int) -> PinnedEntry { PinnedEntry(id: "p\(i)", kind: .url, name: "站点 \(i)", value: "https://example.com/\(i)") }

    func testGridPinnedFirstThenRecentAppsFillToSixteen() {
        let items = HomeGrid.build(pinned: (0..<3).map(pin), chips: (0..<20).map { chip($0) })
        XCTAssertEqual(items.count, 16)
        XCTAssertEqual(items.prefix(3).map(\.name), ["站点 0", "站点 1", "站点 2"], "固定的排在前面")
        XCTAssertTrue(items.prefix(3).allSatisfy(\.isPinned))
        XCTAssertEqual(items[3].name, "App 0")
        XCTAssertFalse(items[3].isPinned)
        XCTAssertEqual(HomeGrid.rows(items).map(\.count), [8, 8], "一排 8 个，最多 2 排")
    }

    func testGridDedupesPinnedAppsAndCapsAtSixteen() {
        let pinnedApp = PinnedEntry(id: "pa", kind: .app, name: "App 1", value: "com.example.app1")
        let items = HomeGrid.build(pinned: [pinnedApp], chips: (0..<5).map { chip($0) })
        XCTAssertEqual(items.map(\.name), ["App 1", "App 0", "App 2", "App 3", "App 4"], "已固定的 App 不在补位里再出现一次")
        XCTAssertEqual(items[0].appBundleID, "com.example.app1", "App 类固定入口用真图标")
        let many = HomeGrid.build(pinned: (0..<20).map(pin), chips: (0..<5).map { chip($0) })
        XCTAssertEqual(many.count, 16)
        XCTAssertTrue(many.allSatisfy(\.isPinned), "固定的比 16 个多：全是固定的")
    }

    func testGridHiddenWhenNothingPinnedAndFewerThanThreeApps() {
        XCTAssertTrue(HomeGrid.build(pinned: [], chips: (0..<2).map { chip($0) }).isEmpty)
        XCTAssertEqual(HomeGrid.build(pinned: [], chips: (0..<3).map { chip($0) }).count, 3)
        XCTAssertEqual(HomeGrid.build(pinned: [pin(0)], chips: []).count, 1, "有固定的就显示，哪怕只有一个")
    }

    func testGridSymbolsAndShortNames() {
        let url = PinnedEntry(kind: .url, name: "示例看板", value: "https://example.com/b")
        let sc = PinnedEntry(kind: .shortcut, name: "整理桌面", value: "整理桌面")
        let items = HomeGrid.build(pinned: [url, sc], chips: [])
        XCTAssertEqual(items.map(\.symbol), ["link", "square.stack.3d.up"])
        XCTAssertNil(items[0].appBundleID)
        XCTAssertEqual(HomeGridItem(source: .recentApp(chip(0))).symbol, "macwindow", "App 取不到图标时的占位不是空方块")
        XCTAssertEqual(AppChipName.gridShort("Microsoft Edge"), "Edge")
        XCTAssertEqual(AppChipName.gridShort("Final Cut Pro"), "Final Cut Pro", "格子更宽：多词名字尽量整名")
        XCTAssertEqual(AppChipName.gridShort("Adobe Illustrator"), "Illustrator")
        XCTAssertEqual(AppChipName.gridShort("备忘录"), "备忘录")
        XCTAssertLessThanOrEqual(AppChipName.units(AppChipName.gridShort("Microsoft Remote Desktop Connection Manager").replacingOccurrences(of: "…", with: "")), 8.4)
    }

    func testGridNavigationBetweenRowsAndEdges() {
        // 12 个：第一排 8 个，第二排 4 个
        XCTAssertEqual(HomeGrid.move(from: 0, .right, count: 12), 1)
        XCTAssertEqual(HomeGrid.move(from: 7, .right, count: 12), 7, "不换行")
        XCTAssertEqual(HomeGrid.move(from: 0, .left, count: 12), 0)
        XCTAssertEqual(HomeGrid.move(from: 11, .right, count: 12), 11)
        XCTAssertEqual(HomeGrid.move(from: 3, .down, count: 12), 11, "下一排比上一排短：落在最后一个")
        XCTAssertEqual(HomeGrid.move(from: 1, .down, count: 12), 9)
        XCTAssertNil(HomeGrid.move(from: 9, .down, count: 12), "最后一排再按 ↓ = 回列表")
        XCTAssertEqual(HomeGrid.move(from: 9, .up, count: 12), 1)
        XCTAssertNil(HomeGrid.move(from: 3, .up, count: 12))
        XCTAssertNil(HomeGrid.move(from: 3, .down, count: 5), "只有一排：↓ 回列表")
    }

    private func homeWith(pinned: [PinnedEntry], chips: [AppChip], lines: Bool = true) -> (PanelHomeModel, [Int]) {
        var inputs = EntryInputs(clipboard: lines ? .init(text: "示例文字", changedAt: now) : nil, clipActions: [.translate, .copy], pinned: pinned)
        inputs.toolRecents = lines ? [ToolShortcut(id: "t", tool: .mortgage, values: [:], title: "房贷", answer: "13,471", plain: "13471", isFavorite: false)] : []
        let entry = EntryModel(inputs, now: now)
        return (PanelHomeModel(entry: entry, chips: chips), [])
    }

    private func key(_ code: UInt16) -> HomeKey { HomeKey(keyCode: code) }

    func testKeyboardUpFromFirstLineEntersGridAndDownReturns() {
        let (h, _) = homeWith(pinned: (0..<3).map(pin), chips: (0..<10).map { chip($0) })
        XCTAssertNil(h.gridCursor)
        XCTAssertTrue(h.handle(key(125))); XCTAssertNil(h.gridCursor, "↓ 先在列表里移动")
        XCTAssertTrue(h.handle(key(126))); XCTAssertNil(h.gridCursor, "回到第一行")
        XCTAssertTrue(h.handle(key(126))); XCTAssertEqual(h.gridCursor, 0, "第一行再按 ↑ 进网格")
        XCTAssertTrue(h.handle(key(124))); XCTAssertEqual(h.gridCursor, 1)
        XCTAssertTrue(h.handle(key(125))); XCTAssertEqual(h.gridCursor, 9, "↓ 到第二排")
        XCTAssertTrue(h.handle(key(123))); XCTAssertEqual(h.gridCursor, 8)
        XCTAssertTrue(h.handle(key(126))); XCTAssertEqual(h.gridCursor, 0)
        XCTAssertTrue(h.handle(key(126))); XCTAssertEqual(h.gridCursor, 0, "第一排 ↑ 不动")
        XCTAssertTrue(h.handle(key(125)))
        XCTAssertTrue(h.handle(key(125)))
        XCTAssertNil(h.gridCursor, "最后一排 ↓ = 回列表")
    }

    func testKeyboardEnterOpensGridItemAndEscLeavesGrid() {
        let (h, _) = homeWith(pinned: [pin(0), pin(1)], chips: (0..<4).map { chip($0) })
        var opened: [EntryRow] = []; var chips: [String] = []
        h.entry.onChoose = { r, _ in opened.append(r) }
        h.onChooseChip = { c, _ in chips.append(c.id) }
        _ = h.handle(key(126))
        XCTAssertEqual(h.gridCursor, 0)
        XCTAssertTrue(h.handle(key(36)))
        XCTAssertEqual(opened.last?.command, .pinned(pin(0)), "回车打开固定的入口")
        _ = h.handle(key(124)); _ = h.handle(key(124))
        XCTAssertTrue(h.handle(key(36)))
        XCTAssertEqual(chips, ["com.example.app0"], "回车打开补位的 App")
        var closed = false; h.onClose = { closed = true }
        XCTAssertTrue(h.handle(key(53))); XCTAssertNil(h.gridCursor); XCTAssertFalse(closed, "Esc 先离开网格")
        XCTAssertTrue(h.handle(key(53))); XCTAssertTrue(closed)
    }

    func testGridWithEmptyListEntersOnArrowAndTypingLeavesGrid() {
        let (h, _) = homeWith(pinned: [pin(0)], chips: [], lines: false)
        XCTAssertTrue(h.entry.lines.isEmpty)
        XCTAssertTrue(h.handle(key(125))); XCTAssertEqual(h.gridCursor, 0, "列表是空的：↓ 也进网格")
        h.query = "a"
        XCTAssertNil(h.gridCursor, "一打字就离开网格")
        XCTAssertFalse(h.handle(key(126)) && h.gridCursor != nil)
    }

    func testNoGridMeansArrowKeysBehaveAsBefore() {
        let (h, _) = homeWith(pinned: [], chips: (0..<2).map { chip($0) })
        XCTAssertTrue(h.grid.isEmpty)
        XCTAssertTrue(h.handle(key(126)))
        XCTAssertNil(h.gridCursor)
    }

    func testTogglePinRefreshesGridAndNewPinCanBeOpened() {
        let (h, _) = homeWith(pinned: [pin(0)], chips: (0..<4).map { chip($0) })
        XCTAssertEqual(h.grid.count, 5)
        let newPin = PinnedEntry(id: "np", kind: .app, name: "App 0", value: "com.example.app0")
        h.setPinned([pin(0), newPin])
        XCTAssertEqual(h.grid.map(\.name), ["站点 0", "App 0", "App 1", "App 2", "App 3"], "刚固定的 App 移到固定区，补位里不重复")
        var opened: EntryRow?
        h.entry.onChoose = { r, _ in opened = r }
        h.chooseGrid(index: 1)
        XCTAssertEqual(opened?.command, .pinned(newPin), "刚固定的入口不在入口数据里，也能打开")
        h.setPinned([])
        XCTAssertEqual(h.grid.count, 4)
        XCTAssertTrue(h.showsAppRow)
    }

    func testPinnedLimitSixteenReadsOldDataAsIs() {
        let suite = UserDefaults(suiteName: "zapthen.c26.pins.\(UUID().uuidString)")!
        let store = PinnedEntryStore(defaults: suite)
        store.save((0..<8).map(pin))
        XCTAssertEqual(store.load().map(\.id), (0..<8).map { "p\($0)" }, "旧数据（8 个）原样读")
        for i in 8..<20 { _ = store.add(pin(i)) }
        XCTAssertEqual(store.load().count, 16)
        XCTAssertEqual(PinnedEntryStore.limit, 16)
        XCTAssertEqual(RecentAppRanker.maximum, 16)
    }

    // MARK: B. 首页预算：列表不含入口，网格不占行

    func testHomeListBudgetStillSixRowsTwoGroupsWithFullGrid() {
        var inputs = EntryInputs(clipboard: .init(text: "示例文字", changedAt: now), clipActions: [.translate, .copy],
                                 page: EntryPage(target: .web(url: "https://example.com/p", title: "示例"), source: .current, app: nil),
                                 pinned: (0..<16).map(pin), recentNotes: (0..<3).map { ItemRecord(id: "n\($0)", kind: .note, text: "笔记 \($0)", created: now) })
        inputs.toolFavorites = (0..<3).map { ToolShortcut(id: "f\($0)", tool: .tax, values: [:], title: "税后 \($0)", answer: "1", plain: "1", isFavorite: true) }
        inputs.toolRecents = (0..<3).map { ToolShortcut(id: "r\($0)", tool: .mortgage, values: [:], title: "房贷 \($0)", answer: "1", plain: "1", isFavorite: false) }
        let m = EntryModel(inputs, now: now)
        XCTAssertLessThanOrEqual(m.lines.count, HomeLayout.lineLimit)
        XCTAssertLessThanOrEqual(HomeLayout.headers(m.lines).count, 2)
        XCTAssertFalse(m.lines.contains { $0.primary.zone == .pinned })
        let home = PanelHomeModel(entry: m, chips: (0..<8).map { chip($0) })
        XCTAssertEqual(home.grid.count, 16)
        XCTAssertEqual(home.grid.filter(\.isPinned).count, 16)
    }

    // MARK: 首页去重：★ 常用和最近算过是同一条结果只留一行

    func testFavoriteAndRecentOfTheSameResultShowOnce() {
        func sc(_ id: String, _ values: [String: String], fav: Bool, title: String = "房贷 300 万 30 年") -> ToolShortcut {
            ToolShortcut(id: id, tool: .mortgage, values: values, title: title, answer: "13,471", plain: "13471", isFavorite: fav)
        }
        var inputs = EntryInputs()
        inputs.toolFavorites = [sc("f", ["amount": "300", "years": "30"], fav: true)]
        // 同一输入换了空白、千分位逗号、大小写写法；另一条是真的不同的输入；最近里自己也重复了一次
        inputs.toolRecents = [sc("r1", ["amount": " 300 ", "years": "30"], fav: false), sc("r2", ["amount": "400", "years": "30"], fav: false, title: "房贷 400 万 30 年"),
                              sc("r3", ["years": "30", "amount": "400"], fav: false, title: "房贷 400 万 30 年")]
        let m = EntryModel(inputs, now: now)
        XCTAssertEqual(m.lines.map(\.title), ["房贷 300 万 30 年 = 13,471", "房贷 400 万 30 年 = 13,471"])
        XCTAssertEqual(m.lines.first?.symbol, "star.fill", "同一条结果留 ★ 常用那一行")
        XCTAssertEqual(m.lines.first?.primary.zone, .toolFavorite)
        // 旧数据没有输入值：按标题去重
        var old = EntryInputs()
        old.toolFavorites = [sc("f2", [:], fav: true)]
        old.toolRecents = [sc("r4", [:], fav: false)]
        XCTAssertEqual(EntryModel(old, now: now).lines.count, 1)
        // 不同工具同一个输入不算重复
        var other = EntryInputs()
        other.toolFavorites = [sc("f3", ["amount": "300"], fav: true)]
        other.toolRecents = [ToolShortcut(id: "r5", tool: .tax, values: ["amount": "300"], title: "税后", answer: "1", plain: "1", isFavorite: false)]
        XCTAssertEqual(EntryModel(other, now: now).lines.count, 2)
    }

    // MARK: C. 设置搜索跳到「更多」里的项

    func testMoreItemsCarryFocusKeysOnTheRightPages() {
        func item(_ title: String) -> ZapthenSettingsItem? { ZapthenSettingsIndex.items.first { $0.title == L(title) } }
        XCTAssertEqual(item("读不到选中文字时改用拷贝")?.focus, SettingsFocus.copyFallback)
        XCTAssertEqual(item("读不到选中文字时改用拷贝")?.page, .selection)
        XCTAssertEqual(item("复制网址时去掉跟踪参数")?.focus, SettingsFocus.linkClean)
        XCTAssertEqual(item("复制网址时去掉跟踪参数")?.page, .clipboard)
        XCTAssertEqual(item("重新看一遍开始卡")?.focus, SettingsFocus.onboarding)
        XCTAssertEqual(item("重新看一遍开始卡")?.page, .general)
        XCTAssertNotNil(item("常驻快捷方式"))
        XCTAssertNil(ZapthenSettingsIndex.items.first { $0.title == L("常用入口") }, "旧名字不再作为条目标题（别名仍搜得到）")
    }

    func testNavigatorSeparatesPluginFocusFromRowFocus() {
        let nav = SettingsNavigator.shared
        nav.setFocus(SettingsFocus.linkClean)
        XCTAssertEqual(nav.focusRow, SettingsFocus.linkClean)
        XCTAssertNil(nav.focusPlugin)
        nav.setFocus(ToolPlugin.fx.rawValue)
        XCTAssertEqual(nav.focusPlugin, .fx)
        XCTAssertNil(nav.focusRow)
        nav.setFocus(nil)
        XCTAssertNil(nav.focusPlugin); XCTAssertNil(nav.focusRow)
        nav.go(.tools)
        XCTAssertNil(nav.focusRow)
        nav.page = nil
    }

    func testSearchForMoreItemOpensItsPageAndRow() {
        let rows = PanelSearch.run(query: "跟踪参数", sources: PanelSearchSources(now: now))
        guard let hit = rows.first(where: { if case .zapthenSettings = $0.command { true } else { false } }),
              case .zapthenSettings(let page, let focus) = hit.command else { return XCTFail("搜不到") }
        XCTAssertEqual(page, "clipboard")
        XCTAssertEqual(focus, SettingsFocus.linkClean)
    }

    // MARK: A4. 小工具页：用法句提到行内

    func testFileAndImageRowsHaveInlineUsageLine() {
        for p in ToolPlugin.fileGroup + [.image, .ocr] {
            let line = p.usageLine
            XCTAssertNotNil(line, "\(p) 缺用法句")
            XCTAssertTrue(line?.contains("访达") == true && line?.contains("按住右键") == true, "\(p)：\(line ?? "")")
        }
        XCTAssertNil(ToolPlugin.fx.usageLine)
    }

    // MARK: 尺寸

    func testPanelWidthAndGridGeometry() {
        XCTAssertEqual(PanelMetrics.homeWidth, 640)
        XCTAssertEqual(PanelMetrics.gridCell * 8 + PanelMetrics.gridInset * 2, 640, accuracy: 0.001, "一排 8 格正好铺满")
        XCTAssertEqual(PanelMetrics.gridCell, 77, accuracy: 0.001)
        XCTAssertEqual(PanelMetrics.gridIcon, 48)
        // 最窄的 13 寸可见区宽度 1280：面板（含阴影边距）放得下
        XCTAssertLessThan(PanelMetrics.homeWidth + PanelMetrics.shadowInset * 2, 1280)
    }
}
