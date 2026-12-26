import XCTest
import SwiftUI
import AppKit
import SQLite3
@testable import NextStepKit
@testable import ItemsCore

private func suite() -> UserDefaults { UserDefaults(suiteName: "card62-\(UUID().uuidString)")! }
private func tempDir() -> URL {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card62-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

// MARK: - 0.71.0 A. 备用搜索

@MainActor
final class Card62FallbackTests: XCTestCase {
    override func setUp() { Localizer.languageOverride = "zh-Hans" }
    private let jd = FallbackItem(id: "jd", kind: .site, name: "京东", template: "https://search.jd.com/Search?keyword={text}")
    private let bili = FallbackItem(id: "bili", kind: .site, name: "哔哩哔哩", template: "https://search.bilibili.com/all?keyword={text}")

    private func sources(_ items: [FallbackItem], _ p: FallbackPlacement = .auto) -> PanelSearchSources {
        var s = PanelSearchSources(settings: [], toolContext: ToolContext(enabled: []))
        s.fallbacks = items; s.fallbackPlacement = p
        return s
    }
    private func opened(_ r: SearchRow) -> String? { if case .providerAction(FallbackSearch.openCommandID, let u) = r.command { u } else { nil } }

    func testDefaultIsExactlyTheOldFiveInTheOldOrder() {
        XCTAssertEqual(FallbackStore(directory: tempDir(), defaults: suite(), language: { "zh-Hans" }).shown.map(\.kind), [.note, .todo, .search, .ask, .flomo])
        XCTAssertEqual(FallbackStore(directory: tempDir(), defaults: suite()).placement, .auto)
        let rows = PanelSearch.run(query: "zzqqzz", sources: PanelSearchSources())
        XCTAssertEqual(rows.map(\.command), [.fallbackNote(query: "zzqqzz"), .fallbackTodo(query: "zzqqzz"), .fallbackSearch(query: "zzqqzz"), .fallbackAsk(query: "zzqqzz"), .fallbackFlomo(query: "zzqqzz")])
        XCTAssertEqual(PanelSearch.topIndex(rows), 0)
    }

    func testMySiteFirstMeansReturnGoesThere() {
        let rows = PanelSearch.run(query: "机械键盘 & 轴", sources: sources([jd, bili] + FallbackStore.builtins))
        XCTAssertEqual(PanelSearch.topIndex(rows), 0)
        XCTAssertEqual(opened(rows[0]), "https://search.jd.com/Search?keyword=%E6%9C%BA%E6%A2%B0%E9%94%AE%E7%9B%98%20%26%20%E8%BD%B4")
        XCTAssertEqual(rows[0].title, "在京东搜索「机械键盘 & 轴」")
        XCTAssertEqual(rows[0].iconHost, "search.jd.com")
        XCTAssertEqual(rows.count, 7)
    }

    func testRealResultsStayOnTopWhateverThePlacement() {
        let now = Date()
        let app = AppEntry(path: "/System/Applications/Notes.app", bundleID: "com.apple.Notes", names: ["备忘录", "Notes"])
        for p in FallbackPlacement.allCases {
            var s = sources([jd], p); s.apps = [app]
            s.clips = [ClipItem(id: 1, text: "about notes", app: nil, timestamp: now, useCount: 0)]
            let rows = PanelSearch.run(query: "notes", sources: s)
            XCTAssertEqual(rows[PanelSearch.topIndex(rows)].kind, .app, "\(p)")
            XCTAssertEqual(rows.first?.kind, .app, "\(p)")
            let calc = PanelSearch.run(query: "12*3", sources: s)
            XCTAssertEqual(calc[PanelSearch.topIndex(calc)].kind, .calc, "\(p)")
        }
    }

    func testBeforePlacementGoesAboveClipsAndNotesAndWinsReturn() {
        let now = Date()
        var s = sources([jd, bili], .before)
        s.clips = (0..<6).map { ClipItem(id: Int64($0), text: "键盘 \($0)", app: nil, timestamp: now, useCount: 0) }
        s.notes = [ItemRecord(kind: .note, text: "键盘清单", created: now)]
        s.bookmarks = []
        let rows = PanelSearch.run(query: "键盘", sources: s)
        XCTAssertNotNil(opened(rows[0])); XCTAssertNotNil(opened(rows[1]))
        XCTAssertEqual(PanelSearch.topIndex(rows), 0)
        XCTAssertTrue(rows[2...].allSatisfy { [.note, .clip].contains($0.kind) }, "\(rows.map(\.kind))")
        // 默认：剪贴板有 3 条以上就不出备用搜索；「总是，排在最后」：出，但真结果在前
        s.fallbackPlacement = .auto
        XCTAssertTrue(PanelSearch.run(query: "键盘", sources: s).allSatisfy { $0.kind != .fallback })
        s.fallbackPlacement = .after
        let after = PanelSearch.run(query: "键盘", sources: s)
        XCTAssertEqual(after.suffix(2).map(\.kind), [.fallback, .fallback])
        XCTAssertNotEqual(after[PanelSearch.topIndex(after)].kind, .fallback)
    }

    func testListNeverExceedsMaxRowsAndRealResultsKeepRoom() {
        let now = Date()
        let nine = (0..<9).map { FallbackItem(id: "s\($0)", kind: .site, name: "站\($0)", template: "https://a\($0).example.com/?q={text}") }
        for p in [FallbackPlacement.after, .before] {
            var s = sources(nine, p)
            s.clips = (0..<9).map { ClipItem(id: Int64($0), text: "周报 \($0)", app: nil, timestamp: now, useCount: 0) }
            s.apps = (0..<9).map { AppEntry(path: "/A\($0).app", bundleID: "com.example.a\($0)", names: ["周报\($0)"]) }
            let rows = PanelSearch.run(query: "周报", sources: s)
            XCTAssertLessThanOrEqual(rows.count, PanelSearch.maxRows, "\(p)")
            XCTAssertEqual(rows.filter { $0.kind == .fallback }.count, 9, "\(p)")
            XCTAssertTrue(rows.contains { $0.kind == .app })
        }
    }

    func testRowTitlesReadNaturally() {
        func t(_ id: String) -> String { FallbackPresets.item(FallbackPresets.preset(id)!).rowTitle("键盘") }
        XCTAssertEqual(t("jd"), "在京东搜索「键盘」"); XCTAssertEqual(t("baidu"), "在百度搜索「键盘」")
        XCTAssertEqual(t("google-translate"), "Google 翻译：键盘"); XCTAssertEqual(t("fb-claude"), "Claude：键盘")
    }

    func testAskIsNotRepeatedWhenAlreadyOfferedAbove() {
        let rows = PanelSearch.run(query: "mac 怎么截长图", sources: sources(FallbackStore.builtins + [jd], .after))
        XCTAssertEqual(rows.filter { if case .fallbackAsk = $0.command { true } else { false } }.count, 1)
        XCTAssertTrue(rows.contains { opened($0) != nil })
    }

    func testTemplatesPastedFromElsewhereAreAccepted() {
        XCTAssertEqual(FallbackItem.canonical(" www.example.com/s?k={query} "), "https://www.example.com/s?k={text}")
        XCTAssertEqual(FallbackItem.canonical("https://a.com/?q=%s"), "https://a.com/?q={text}")
        XCTAssertEqual(FallbackItem.canonical("https://a.com/?q={q}"), "https://a.com/?q={text}")
        XCTAssertNil(FallbackItem.templateProblem("https://a.com/?q={text}"))
        for bad in ["", "https://a.com/", "javascript:alert({text})", "file:///{text}", "https://a.com/{param:x}?q={text}", "https://a.com/a b?q={text}"] {
            XCTAssertNotNil(FallbackItem.templateProblem(bad), bad)
        }
    }

    func testStoreKeepsOrderAcrossLaunchesAndNeverLosesBuiltins() {
        let dir = tempDir(), d = suite()
        let m = FallbackSettingsModel(store: FallbackStore(directory: dir, defaults: d, language: { "zh-Hans" }), track: { _, _ in })
        XCTAssertEqual(m.items.filter { !$0.on }.map(\.name), ["百度搜索", "哔哩哔哩", "淘宝", "京东"], "常用的几个先放着、关着")
        XCTAssertTrue(m.upsert(FallbackItem(kind: .site, name: " 我的站 ", template: "example.com/s?q={query}")))
        let mine = try! XCTUnwrap(m.items.first { $0.name == "我的站" })
        XCTAssertEqual(m.items.firstIndex(of: mine), 5, "新加的接在开着的后面，不落到关着的下面")
        m.moveToTop(id: mine.id); m.setOn("flomo", false); m.placement = .before
        m.remove("note")
        XCTAssertTrue(m.items.contains { $0.kind == .note }, "自带的删不掉")
        XCTAssertFalse(m.upsert(FallbackItem(kind: .site, name: "", template: "https://a.com/{text}")))
        let again = FallbackStore(directory: dir, defaults: d, language: { "zh-Hans" })
        XCTAssertEqual(again.shown.map(\.displayName), ["我的站", "记成笔记", "记成待办", "默认搜索引擎", "问一下"])
        XCTAssertEqual(again.placement, .before)
        m.reset()
        XCTAssertEqual(FallbackStore(directory: dir, defaults: d, language: { "zh-Hans" }).shown.map(\.kind), FallbackStore.builtinOrder)
    }

    func testAddingAPresetThatIsAlreadyThereJustTurnsItOn() {
        let m = FallbackSettingsModel(store: FallbackStore(directory: tempDir(), defaults: suite(), language: { "zh-Hans" }), track: { _, _ in })
        let n = m.items.count
        m.add(FallbackPresets.preset("jd")!)
        XCTAssertEqual(m.items.count, n); XCTAssertTrue(m.items.first { $0.name == "京东" }!.on)
        m.add(FallbackPresets.preset("fb-x")!)
        XCTAssertEqual(m.items.count, n + 1)
    }

    func testPresetsAreAllUsableAndCoverWhatWasAskedFor() {
        for p in FallbackPresets.all { XCTAssertNil(FallbackPresets.item(p).problem, p.id); XCTAssertNotNil(FallbackPresets.item(p).url("a b&c"), p.id) }
        XCTAssertEqual(Set(FallbackPresets.all.map(\.id)).count, FallbackPresets.all.count)
        for id in ["fb-google", "bilibili", "youtube", "jd", "taobao", "apple-maps", "fb-x", "google-translate"] { XCTAssertNotNil(FallbackPresets.preset(id), id) }
        for l in ["zh-Hans", "zh-Hant", "en", "ja"] { XCTAssertEqual(FallbackPresets.seedIDs(language: l).compactMap(FallbackPresets.preset).count, 4, l) }
        XCTAssertTrue(FallbackPresets.sections(query: "tb").flatMap(\.items).contains { $0.id == "taobao" }, "拼音首字母找得到")
        XCTAssertTrue(FallbackPresets.sections(query: "没有这种网站").isEmpty)
    }

    func testRightArrowLeadsToSettingsAndTelemetryNeverCarriesNames() {
        let home = PanelHomeModel(entry: EntryModel(EntryInputs()), sources: sources([jd]))
        home.query = "键盘"
        XCTAssertEqual(home.plainLines(home.results[0]), [.open, .settings])
        var got: SearchCommand?
        home.onChooseResult = { r, _, _ in got = r.command }
        home.runPlainLine(1, row: 0)
        XCTAssertEqual(got, .providerAction(id: FallbackSearch.settingsCommandID, payload: ""))
        var kind: String?
        home.onSearchFallback = { kind = $0 }
        home.choose(index: 0)
        XCTAssertEqual(kind, "site")
        XCTAssertEqual(TelemetryEvent.searchFallback(kind: "site").properties["kind"] as? String, "site")
        XCTAssertEqual(TelemetryEvent.searchFallback(kind: "京东").properties["kind"] as? String, "other")
        XCTAssertEqual(TelemetryEvent.settingChange(field: .fallbackList, value: "https://a.com").properties["value"] as? String, "other")
        XCTAssertEqual(TelemetryEvent.settingChange(field: .fallbackPlacement, value: "before").properties["value"] as? String, "before")
    }

    func testCommandsOpenTheURLAndTheSettingsPage() {
        let t = CommandTable(); t.track = { _ in }
        var url: URL?, settings = 0
        FallbackSearch.install(commands: t, open: { url = $0 }, openSettings: { settings += 1 })
        t.run(commandID: FallbackSearch.openCommandID, via: .home, payload: "https://a.com/?q=x")
        t.run(commandID: FallbackSearch.settingsCommandID, via: .home)
        XCTAssertEqual(url?.absoluteString, "https://a.com/?q=x"); XCTAssertEqual(settings, 1)
        XCTAssertTrue(PinnedFeature.commands(ShortcutContext()).allSatisfy { !$0.id.hasPrefix("fallback.") }, "内部命令不出现在「能固定的功能」里")
    }

    func testSettingsSearchFindsAllThreeNewGroups() {
        for (q, focus) in [("备用搜索", SettingsFocus.fallbackGroup), ("下拉菜单", SettingsFocus.menuGroup), ("剪贴板标签", SettingsFocus.clipTags)] {
            XCTAssertTrue(PanelSearch.run(query: q, sources: PanelSearchSources(settings: [])).contains { if case .zapthenSettings(_, focus) = $0.command { true } else { false } }, q)
        }
        XCTAssertEqual(FeatureManifest.all.filter { $0.version == "0.71.0" }.map(\.id), ["fallback-search", "menu-list", "clip-tags"])
    }
}

// MARK: - 0.71.0 B. 菜单栏下拉

@MainActor
final class Card62MenuTests: XCTestCase {
    override func setUp() { Localizer.languageOverride = "zh-Hans" }

    private func host(_ store: MenuListStore, hidden: Set<String> = [], opened: @escaping (PinnedEntry) -> Void = { _ in }, ran: @escaping (String) -> Void = { _ in }) -> MenuListHost {
        MenuListHost(store: store, special: { hidden.contains($0) ? .hidden : MenuListStore.defaults.map(\.value).contains($0) ? .item(NSMenuItem(title: $0, action: nil, keyEquivalent: "")) : .none },
                     feature: { id in MenuLine(title: "f:" + id) { ran(id) } }, open: opened)
    }
    private func titles(_ items: [NSMenuItem]) -> [String] { items.map { $0.isSeparatorItem ? "-" : $0.title } }

    func testDefaultOrderIsTheOldMenu() {
        XCTAssertEqual(titles(host(MenuListStore(directory: tempDir())).resolve()),
                       ["system.output", "system.mic_mute", "system.dark", "system.hide_desktop", "-", "panel", "clip", "newNote", "openTools", "screenshot", "keepAwake", "-", "bar.toggle", "bar.pause"])
        // 没加载系统开关、没开截图和防休眠的人：不多出线，也不多出行
        XCTAssertEqual(titles(host(MenuListStore(directory: tempDir()), hidden: ["system.output", "system.mic_mute", "system.dark", "system.hide_desktop", "screenshot", "keepAwake"]).resolve()),
                       ["panel", "clip", "newNote", "openTools", "-", "bar.toggle", "bar.pause"])
    }

    func testAddSortHideAndPersist() {
        let dir = tempDir()
        let m = MenuListModel(store: MenuListStore(directory: dir), track: { _ in })
        XCTAssertTrue(m.add(MenuEntry(PinnedEntry(id: "u", kind: .url, name: "看板", value: "https://example.com"))))
        XCTAssertTrue(m.add(MenuEntry(kind: .feature, name: "锁定屏幕", value: "system.lock")))
        XCTAssertFalse(m.add(MenuEntry(kind: .url, name: "坏的", value: "")))
        m.setOn("menu.panel", false); m.move(id: "menu.clip", by: -100)
        m.remove("menu.clip")
        XCTAssertTrue(m.items.contains { $0.id == "menu.clip" }, "自带的只能关")
        var opened: [String] = [], ran: [String] = []
        let items = host(MenuListStore(directory: dir), opened: { opened.append($0.value) }, ran: { ran.append($0) }).resolve()
        XCTAssertEqual(Array(titles(items).prefix(4)), ["clip", "f:system.lock", "看板", "system.output"])
        XCTAssertFalse(titles(items).contains("panel"))
        for i in items.prefix(3) { if let a = i.action { NSApp?.sendAction(a, to: i.target, from: i); if NSApp == nil { _ = i.target?.perform(a) } } }
        XCTAssertEqual(opened, ["https://example.com"]); XCTAssertEqual(ran, ["system.lock"])
        m.reset()
        XCTAssertEqual(MenuListStore(directory: dir).items, MenuListStore.defaults)
    }

    func testSameFeatureIsTurnedOnInsteadOfAddedTwice() {
        let m = MenuListModel(store: MenuListStore(directory: tempDir()), track: { _ in })
        m.setOn("menu." + ShortcutID.openTools, false)
        let n = m.items.count
        m.add(MenuEntry(kind: .feature, value: ShortcutID.openTools))
        XCTAssertEqual(m.items.count, n); XCTAssertTrue(m.items.first { $0.value == ShortcutID.openTools }!.on)
    }

    func testRefreshingTwiceLeavesNoDuplicatesAndFixedRowsStayBelow() {
        let store = MenuListStore(directory: tempDir())
        let menu = NSMenu(), top = NSMenuItem.separator(), tail = NSMenuItem(title: "设置…", action: nil, keyEquivalent: "")
        menu.addItem(top); menu.addItem(tail)
        let h = host(store)
        h.refresh(in: menu, after: top); let once = titles(menu.items)
        h.refresh(in: menu, after: top)
        XCTAssertEqual(titles(menu.items), once)
        XCTAssertEqual(once.suffix(2), ["bar.pause", "设置…"], "默认顺序：小条两项和下面固定的几行之间不画线，和以前一样")
        MenuListModel(store: store, track: { _ in }).moveToTop(id: "menu.bar.pause")
        MenuListModel(store: store, track: { _ in }).moveToTop(id: "menu.bar.toggle")
        h.refresh(in: menu, after: top)
        XCTAssertEqual(titles(menu.items).suffix(2), ["-", "设置…"])
    }

    func testEverythingOffLeavesOnlyFixedRows() {
        let store = MenuListStore(directory: tempDir())
        let m = MenuListModel(store: store, track: { _ in })
        for e in m.items { m.setOn(e.id, false) }
        XCTAssertTrue(host(store).resolve().isEmpty)
    }

    func testSwitchRowsLeaveTheSectionButStillShareTheBudget() {
        let r = MenuSectionRegistry(plugins: { [] })
        r.register(MenuSection(id: "a", slot: .readout, maxLines: 5, lines: { (0..<5).map { .info("a\($0)") } }))
        r.register(MenuSection(id: "b", slot: .health, maxLines: 5, lines: { (0..<5).map { .info("b\($0)") } }))
        r.register(MenuSection(id: SystemModule.switchSectionID, slot: .system, lines: { [.info("s")] }))
        XCTAssertEqual(r.resolve(excluding: [SystemModule.switchSectionID]).map(\.id), ["a", "b"])
        XCTAssertEqual(r.resolve(excluding: [SystemModule.switchSectionID], reserved: 4).map(\.lines.count).reduce(0, +), 8)
    }

    func testNamesExistForEveryDefaultRowInEveryLanguage() {
        defer { Localizer.languageOverride = "zh-Hans" }
        for l in ["zh-Hans", "zh-Hant", "en", "ja", "ko", "de", "fr", "es"] {
            Localizer.languageOverride = l
            for e in MenuListStore.defaults { XCTAssertFalse(e.displayName.isEmpty, "\(l) \(e.value)") }
        }
    }
}

// MARK: - 0.71.0 C. 剪贴板标签

@MainActor
final class Card62TagTests: XCTestCase {
    override func setUp() { Localizer.languageOverride = "zh-Hans" }
    private let day: TimeInterval = 86_400

    private func store(_ dir: URL = tempDir()) throws -> Store {
        let s = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        s.excludedApps = { [] }; s.clipRetention = { .oneMonth }
        return s
    }
    @discardableResult private func copy(_ s: Store, _ t: String, at d: Date) throws -> String {
        try s.recordClip(text: t, app: "com.example.app", at: d)
        return try XCTUnwrap(s.recordClipItem(text: t, app: "com.example.app", at: d))
    }
    private func image(_ s: Store, _ hash: String, at d: Date) throws -> (id: String, file: URL) {
        let path = "attachments/clips/\(hash).png", file = s.items.baseDirectory.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: file)
        let img = ClipImage(path: path, thumb: nil, width: 1, height: 1, bytes: 3, hash: hash, tooLarge: false)
        try s.recordClipImage(img, app: nil, at: d)
        return (try XCTUnwrap(s.recordClipImageItem(img, app: nil, at: d)), file)
    }

    func testTaggedItemsOutliveRetentionInBothTablesAndUntaggedOnesDoNot() throws {
        let s = try store(), now = Date(), old = now.addingTimeInterval(-29 * day)
        let keep = try copy(s, "留下的", at: old); try copy(s, "会到期的", at: old)
        let pic = try image(s, "h1", at: old), gone = try image(s, "h2", at: old)
        try s.addClipTag(name: "常用")
        try s.setClipTag("常用", on: true, itemIDs: [keep, pic.id])
        try s.pruneClips(now: now.addingTimeInterval(5 * day))
        XCTAssertEqual(Set(try s.items.search(ItemQuery(kind: .clip, limit: 50)).map(\.id)), [keep, pic.id])
        XCTAssertEqual(Set(try s.recentClips(limit: 50).map { $0.image?.hash ?? $0.text }), ["留下的", "h1"], "粘贴列表和面板搜索里也还在")
        XCTAssertTrue(FileManager.default.fileExists(atPath: pic.file.path)); XCTAssertFalse(FileManager.default.fileExists(atPath: gone.file.path))
        // 去掉标签后按原来的规则到期
        try s.setClipTag("常用", on: false, itemIDs: [keep, pic.id])
        try s.pruneClips(now: now.addingTimeInterval(5 * day))
        XCTAssertEqual(try s.items.search(ItemQuery(kind: .clip, limit: 50)).count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pic.file.path))
    }

    func testClearHistoryKeepsTaggedOnes() throws {
        let s = try store(), now = Date()
        let keep = try copy(s, "a", at: now); try copy(s, "b", at: now); let pic = try image(s, "h", at: now)
        try s.addClipTag(name: "x"); try s.setClipTag("x", on: true, itemIDs: [keep, pic.id])
        try s.clearClips()
        XCTAssertEqual(try s.clipCount(), 2); XCTAssertEqual(try s.taggedClipCount(), 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: pic.file.path))
    }

    func testImageBudgetSkipsTaggedPictures() throws {
        let s = try store(), now = Date()
        let a = try image(s, "a", at: now.addingTimeInterval(-60))
        try s.addClipTag(name: "x"); try s.setClipTag("x", on: true, itemIDs: [a.id])
        s.clipImageBudget = 4
        _ = try image(s, "b", at: now)
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.file.path))
    }

    func testCopyingAgainKeepsTagsAndDeletingRemovesTheItem() throws {
        let s = try store(), now = Date()
        let id = try copy(s, "a", at: now); try s.addClipTag(name: "x"); try s.setClipTag("x", on: true, itemIDs: [id])
        XCTAssertEqual(try copy(s, "a", at: now.addingTimeInterval(9)), id)
        XCTAssertEqual(try s.items.item(id: id)?.tags, ["x"])
        s.deleteItem(id: id)
        XCTAssertEqual(try s.clipCount(), 0); XCTAssertEqual(try s.clipTags().first?.count, 0)
    }

    func testRenameRecolorReorderDelete() throws {
        let s = try store(), now = Date()
        let id = try copy(s, "a", at: now)
        let x = try s.addClipTag(name: "  工作   资料 "), y = try s.addClipTag(name: "y'\"%")
        XCTAssertEqual(x.name, "工作 资料"); XCTAssertNotEqual(x.color, y.color)
        try s.setClipTag(x.name, on: true, itemIDs: [id]); try s.setClipTag(y.name, on: true, itemIDs: [id])
        try s.updateClipTag(id: x.id, name: "引用", color: .purple)
        XCTAssertEqual(try s.items.item(id: id)?.tags, ["引用", "y'\"%"])
        try s.setClipTagOrder([y.id, x.id])
        XCTAssertEqual(try s.clipTags().map(\.name), ["y'\"%", "引用"]); XCTAssertEqual(try s.clipTags()[1].color, .purple); XCTAssertEqual(try s.clipTags().map(\.count), [1, 1])
        XCTAssertThrowsError(try s.addClipTag(name: "引用")); XCTAssertThrowsError(try s.addClipTag(name: " Y'\"% ")); XCTAssertThrowsError(try s.addClipTag(name: "  "))
        try s.updateClipTag(id: x.id, name: "引用", color: .red)
        try s.deleteClipTag(id: y.id)
        XCTAssertEqual(try s.items.item(id: id)?.tags, ["引用"], "删标签不删记录")
    }

    func testTagsNeverTouchNotes() throws {
        let s = try store(), now = Date()
        let n = ItemRecord(kind: .note, text: "n", created: now, tags: ["x"]); try s.items.insert(n)
        let x = try s.addClipTag(name: "x")
        XCTAssertEqual(try s.clipTags().first?.count, 0)
        try s.setClipTag("x", on: false, itemIDs: [n.id]); try s.deleteClipTag(id: x.id)
        XCTAssertEqual(try s.items.item(id: n.id)?.tags, ["x"])
    }

    func testOldDatabaseGainsTheTableAndKeepsEveryRow() throws {
        let dir = tempDir(), path = dir.appendingPathComponent("t.sqlite").path
        do { let s = try store(dir); for i in 0..<30 { try copy(s, "旧记录 \(i)", at: Date()) } }
        var db: OpaquePointer?; sqlite3_open(path, &db)
        XCTAssertEqual(sqlite3_exec(db, "DROP TABLE clip_tags; DROP INDEX idx_items_tagged", nil, nil, nil), SQLITE_OK); sqlite3_close(db)
        let s = try store(dir)
        XCTAssertEqual(try s.clipCount(), 30); XCTAssertEqual(try s.items.search(ItemQuery(kind: .clip, limit: 99)).count, 30)
        XCTAssertTrue(try s.clipTags().isEmpty)
        _ = try store(dir)      // 再开一次也没事
    }

    /// 真库副本上验升级：`ZAPTHEN_UPGRADE_DB=<sqlite 副本>`。只打印条数
    func testUpgradeOnACopyOfARealDatabase() throws {
        guard let src = ProcessInfo.processInfo.environment["ZAPTHEN_UPGRADE_DB"] else { throw XCTSkip("没给 ZAPTHEN_UPGRADE_DB") }
        func counts(_ p: String) -> [String: Int] {
            var db: OpaquePointer?, out: [String: Int] = [:]
            sqlite3_open_v2(p, &db, SQLITE_OPEN_READWRITE, nil); defer { sqlite3_close(db) }
            for (k, q) in [("clips", "SELECT COUNT(*) FROM clips"), ("items", "SELECT COUNT(*) FROM items"), ("snippets", "SELECT COUNT(*) FROM snippets"), ("clipItems", "SELECT COUNT(*) FROM items WHERE kind='clip'"),
                           ("tagged", "SELECT COUNT(*) FROM items WHERE kind='clip' AND tags<>'[]'"), ("textBytes", "SELECT SUM(LENGTH(text)) FROM items")] {
                var st: OpaquePointer?; sqlite3_prepare_v2(db, q, -1, &st, nil); sqlite3_step(st); out[k] = Int(sqlite3_column_int64(st, 0)); sqlite3_finalize(st)
            }
            return out
        }
        let before = counts(src)
        let t0 = CFAbsoluteTimeGetCurrent()
        let s = try Store(path: src); s.clipRetention = { .forever }; s.excludedApps = { [] }
        let open = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        XCTAssertEqual(counts(src), before)
        let ids = try s.items.search(ItemQuery(kind: .clip, limit: 200)).map(\.id)
        let tag = try s.addClipTag(name: "升级验证"); try s.setClipTag(tag.name, on: true, itemIDs: ids)
        XCTAssertEqual(try s.taggedClipCount(), ids.count)
        var ms: [Double] = []
        for i in 0..<15 { let t = CFAbsoluteTimeGetCurrent(); try s.recordClip(text: "升级验证 \(i)", app: nil); ms.append((CFAbsoluteTimeGetCurrent() - t) * 1000) }
        try s.deleteClipTag(id: tag.id)
        XCTAssertEqual(try s.taggedClipCount(), 0)
        print("【升级】", before, String(format: "打开 %.0f ms，记一条中位 %.2f ms", open, ms.sorted()[7]))
    }

    func testWindowModelFiltersTogglesAndSteps() throws {
        let s = try store(), now = Date()
        for t in ["一", "二", "三"] { try copy(s, t, at: now) }
        let m = LibraryModel(store: s, vault: MemoryVault(), defaults: suite(), now: { now }, tab: .clipboard)
        XCTAssertNil(m.createTag(name: "常用", applying: false)); XCTAssertEqual(m.createTag(name: "常用", applying: false), L("已经有同名的标签"))
        m.selection = Set(m.rows.prefix(2).map(\.id))
        XCTAssertNil(m.submitTag("cy"), "打拼音首字母、只剩一个时回车就是它")
        XCTAssertEqual(m.mark(m.tags[0]), .all)
        XCTAssertNil(m.submitTag("引用")); XCTAssertEqual(m.tags.map(\.name), ["常用", "引用"]); XCTAssertEqual(m.tags.map(\.count), [2, 2])
        m.selection = Set(m.rows.map(\.id)); XCTAssertEqual(m.mark(m.tags[0]), .some)
        m.stepTag(1); XCTAssertEqual(m.activeTag?.name, "常用"); XCTAssertEqual(m.rows.count, 2)
        m.stepTag(-1); XCTAssertNil(m.tagFilter); XCTAssertEqual(m.rows.count, 3)
        m.stepTag(-1); XCTAssertEqual(m.activeTag?.name, "引用")
        m.updateTag(m.tags[1].id, name: "摘抄", color: .gray); XCTAssertEqual(m.rows.count, 2, "改名后还停在这个标签上")
        m.query = "一"; XCTAssertLessThanOrEqual(m.rows.count, 1); m.query = ""
        m.deleteTag(m.tags[1].id); XCTAssertNil(m.tagFilter); XCTAssertEqual(m.rows.count, 3)
        XCTAssertTrue(m.clearHistoryPrompt.contains("2"))
        m.tagFilter = m.tags[0].id; m.tab = .notes; XCTAssertNil(m.tagFilter); m.tab = .clipboard
        XCTAssertEqual(TelemetryEvent.libraryAction(tab: .clipboard, action: .tag, batch: 2).properties["action"] as? String, "tag")
    }
}
