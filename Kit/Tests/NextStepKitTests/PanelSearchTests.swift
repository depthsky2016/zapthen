import XCTest
@testable import NextStepKit

/// 卡 12（0.13.0）：随手面板的搜索。拼音 / 首字母 / 英文名打分顺序、排除路径、算式、常用 App 衰减排序、
/// 数字键与 ⌘ 数字分派、组字中不执行、兜底三条、遥测白名单。全是纯逻辑，不读写系统通用剪贴板，不起界面。
@MainActor
final class PanelSearchTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func app(_ id: String, _ names: [String]) -> AppEntry { AppEntry(path: "/Applications/\(id).app", bundleID: "com.example.\(id)", names: names) }
    private var fakeApps: [AppEntry] {
        [app("wechat", ["微信", "WeChat"]), app("notes", ["备忘录", "Notes"]), app("calendar", ["日历", "Calendar"]),
         app("finder", ["访达", "Finder"]), app("safari", ["Safari 浏览器", "Safari"]), app("vscode", ["Visual Studio Code", "Code"])]
    }
    private func top(_ q: String, apps: [AppEntry]? = nil, entryRows: [EntryRow] = [], clips: [ClipItem] = [], bonus: [String: Double] = [:]) -> SearchRow? {
        let rows = PanelSearch.run(query: q, sources: PanelSearchSources(apps: apps ?? fakeApps, appBonus: bonus, entryRows: entryRows, clips: clips, now: now))
        return rows.isEmpty ? nil : rows[PanelSearch.topIndex(rows)]
    }

    // MARK: 拼音与打分

    func testPinyinKeys() {
        let wx = Pinyin.keys("微信")
        XCTAssertEqual(wx.full, "weixin"); XCTAssertEqual(wx.initials, "wx")
        XCTAssertEqual(Pinyin.keys("备忘录").initials, "bwl")
        XCTAssertEqual(Pinyin.keys("备忘录").full, "beiwanglu")
        let vsc = Pinyin.keys("Visual Studio Code")
        XCTAssertEqual(vsc.initials, "vsc"); XCTAssertEqual(vsc.words, ["visual", "studio", "code"])
        XCTAssertEqual(Pinyin.keys("WeChat").words, ["we", "chat"]); XCTAssertEqual(Pinyin.keys("WeChat").initials, "wc")
        XCTAssertEqual(Pinyin.keys("Wi-Fi").compact, "wifi")
        let qq = Pinyin.keys("QQ音乐")
        XCTAssertTrue(qq.full.hasPrefix("qqyin")); XCTAssertTrue(qq.compact.hasPrefix("qq"))
        XCTAssertEqual(Pinyin.normalizeQuery(" Wei'Xin "), "weixin", "拼音输入法组字时带撇号和空格")
    }

    func testMatchTiersOrder() {
        func s(_ q: String, _ name: String) -> Double? { NameMatch.score(query: Pinyin.normalizeQuery(q), keys: Pinyin.keys(name)) }
        XCTAssertEqual(s("notes", "Notes"), NameMatch.exact)
        XCTAssertEqual(s("备忘", "备忘录"), NameMatch.prefix)
        XCTAssertEqual(s("saf", "Safari"), NameMatch.prefix)
        XCTAssertEqual(s("wx", "微信"), NameMatch.initials)
        XCTAssertEqual(s("studio", "Visual Studio Code"), NameMatch.initials, "英文词首")
        XCTAssertEqual(s("weixin", "微信"), NameMatch.pinyinPrefix)
        XCTAssertEqual(s("xin", "微信"), NameMatch.contains)
        XCTAssertNil(s("zzzz", "微信"))
        XCTAssertGreaterThan(NameMatch.exact, NameMatch.prefix)
        XCTAssertGreaterThan(NameMatch.prefix, NameMatch.initials)
        XCTAssertGreaterThan(NameMatch.initials, NameMatch.pinyinPrefix)
        XCTAssertGreaterThan(NameMatch.pinyinPrefix, NameMatch.contains)
    }

    func testAppQueriesFromCard() {
        XCTAssertEqual(top("wx")?.title, "微信")
        XCTAssertEqual(top("weixin")?.title, "微信")
        XCTAssertEqual(top("bwl")?.title, "备忘录")
        XCTAssertEqual(top("notes")?.title, "备忘录", "英文名命中，显示名还是本机语言下的名字")
        XCTAssertEqual(top("备忘")?.title, "备忘录")
        XCTAssertEqual(top("vsc")?.title, "Visual Studio Code")
        XCTAssertEqual(top("wei xin")?.title, "微信", "组字中的拼音带空格")
    }

    func testSameTierOrderedByUsageBonusButNeverAcrossTiers() {
        let apps = [app("a1", ["Pages"]), app("a2", ["Preview"]), app("a3", ["Podcasts"])]
        // 都是前缀档：加成高的在前
        let rows = PanelSearch.run(query: "p", sources: PanelSearchSources(apps: apps, appBonus: ["com.example.a3": 8, "com.example.a2": 3]))
        XCTAssertEqual(rows.filter { $0.kind == .app }.map(\.title), ["Podcasts", "Preview", "Pages"])
        // 加成再高也不能压过更高的档：「Notes」完全相同 > 「Notebook」前缀
        let two = [app("n1", ["Notebook"]), app("n2", ["Notes"])]
        let r2 = PanelSearch.run(query: "notes", sources: PanelSearchSources(apps: two, appBonus: ["com.example.n1": 9]))
        XCTAssertEqual(r2.first?.title, "Notes")
    }

    func testShorterNameWinsWithinSameTier() {
        let apps = [app("l", ["日历清单"]), app("c", ["日历"])]
        let rows = PanelSearch.run(query: "rl", sources: PanelSearchSources(apps: apps))
        XCTAssertEqual(rows.filter { $0.kind == .app }.map(\.title), ["日历", "日历清单"])
    }

    func testGroupsOrderedAndCappedAtFive() {
        let many = (0..<9).map { app("m\($0)", ["Mail\($0)"]) }
        let rows = PanelSearch.run(query: "mail", sources: PanelSearchSources(apps: many))
        XCTAssertEqual(rows.filter { $0.kind == .app }.count, 5)
        // 算式在最前、再 App
        let both = PanelSearch.run(query: "1+1", sources: PanelSearchSources(apps: [app("c", ["1+1 Calculator"])]))
        XCTAssertEqual(both.first?.kind, .calc)
        XCTAssertEqual(PanelSearch.topIndex(both), 0)
    }

    func testRowsCappedAtTwelveKeepingCalcAndFallbackOut() {
        let apps = (0..<9).map { app("p\($0)", ["Pro\($0)"]) }
        let clips = (0..<9).map { ClipItem(id: Int64($0), text: "pro note \($0)", app: nil, timestamp: now, useCount: 0) }
        let rows = PanelSearch.run(query: "pro", sources: PanelSearchSources(apps: apps, clips: clips, now: now))
        XCTAssertLessThanOrEqual(rows.count, PanelSearch.maxRows)
        XCTAssertTrue(rows.contains { $0.kind == .app })
    }

    // MARK: 系统设置

    func testSettingsQueries() {
        XCTAssertEqual(top("蓝牙", apps: [])?.command, .settings(id: "bluetooth"))
        XCTAssertEqual(top("bluetooth", apps: [])?.command, .settings(id: "bluetooth"))
        XCTAssertEqual(top("lanya", apps: [])?.command, .settings(id: "bluetooth"), "拼音")
        XCTAssertEqual(top("wifi", apps: [])?.command, .settings(id: "wifi"))
        XCTAssertEqual(top("wi-fi", apps: [])?.command, .settings(id: "wifi"))
        XCTAssertEqual(top("jpbh", apps: [])?.kind, .fallback, "不认识的首字母")
        XCTAssertEqual(top("jianpan", apps: [])?.command, .settings(id: "keyboard"), "全拼")
        XCTAssertEqual(top("jp", apps: [])?.command, .settings(id: "keyboard"), "首字母")
        XCTAssertEqual(top("wx", apps: [])?.command, .settings(id: "wifi"), "别名「无线网」的首字母")
    }

    func testSettingsTableIsWellFormed() {
        let items = SystemSettingsCatalog.items
        XCTAssertGreaterThanOrEqual(items.count, 20)
        XCTAssertEqual(Set(items.map(\.id)).count, items.count, "id 不重复")
        XCTAssertEqual(Set(items.map(\.paneID)).count, items.count, "面板 ID 不重复")
        for it in items {
            XCTAssertTrue(it.url.absoluteString.hasPrefix("x-apple.systempreferences:com.apple."), it.id)
            XCTAssertFalse(it.paneID.contains(" "), it.id)
            XCTAssertFalse(it.displayName.isEmpty)
        }
    }

    // MARK: 排除路径与扫描

    func testExcludedPaths() {
        for p in ["/Users/x/Proj/build/Release/App.app", "/Users/x/Library/Developer/Xcode/DerivedData/A/Build/A.app", "/Users/x/Proj/_worktrees/w/App.app",
                  "/private/tmp/x/App.app", "/Users/x/.app-backups/Foo/App.app"] {
            XCTAssertTrue(AppIndexer.isExcluded(path: p), p)
        }
        for p in ["/Applications/Safari.app", "/System/Applications/Utilities/Terminal.app", "/Users/x/Applications/Foo.app"] {
            XCTAssertFalse(AppIndexer.isExcluded(path: p), p)
        }
    }

    func testScanLevelsExclusionsAndDedup() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-scan-\(UUID().uuidString).noindex")
        defer { try? FileManager.default.removeItem(at: root) }
        func mk(_ rel: String, id: String, extra: [String: Any] = [:]) throws {
            let dir = root.appendingPathComponent(rel + "/Contents")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var d: [String: Any] = ["CFBundleIdentifier": id, "CFBundleName": rel.split(separator: "/").last!.replacingOccurrences(of: ".app", with: "")]
            d.merge(extra) { $1 }
            (d as NSDictionary).write(to: dir.appendingPathComponent("Info.plist"), atomically: true)
        }
        try mk("A.app", id: "x.a")
        try mk("Folder/B.app", id: "x.b")                    // 二层：要
        try mk("Folder/Deep/C.app", id: "x.c")                // 三层：不要
        try mk("A.app/Contents/Inner.app", id: "x.inner")     // .app 包内部：不要
        try mk("build/D.app", id: "x.d")                      // 路径含 /build/：不要
        try mk("Helper.app", id: "x.h", extra: ["LSBackgroundOnly": true])
        try mk("Folder/A2.app", id: "x.a")                    // 同 bundle id：只留先扫到的
        let found = AppIndexer.scan(roots: [root.path])
        XCTAssertEqual(Set(found.compactMap(\.bundleID)), ["x.a", "x.b"])
        XCTAssertEqual(found.count, 2)
    }

    // MARK: 算式

    func testCalculator() {
        XCTAssertEqual(Calculator.evaluate("12*3+4"), "40")
        XCTAssertEqual(Calculator.evaluate("12×3+4"), "40", "中文 ×")
        XCTAssertEqual(Calculator.evaluate("100÷8"), "12.5", "中文 ÷")
        XCTAssertEqual(Calculator.evaluate("（1＋2）×３"), "9", "全角")
        XCTAssertEqual(Calculator.evaluate("2^10"), "1024")
        XCTAssertEqual(Calculator.evaluate("2^3^2"), "512", "乘方右结合")
        XCTAssertEqual(Calculator.evaluate("-2^2"), "-4")
        XCTAssertEqual(Calculator.evaluate("2*-3"), "-6")
        XCTAssertEqual(Calculator.evaluate("10%3"), "1", "取余")
        XCTAssertEqual(Calculator.evaluate("50%"), "0.5", "百分号")
        XCTAssertEqual(Calculator.evaluate("200*10%"), "20")
        XCTAssertEqual(Calculator.evaluate("0.1+0.2"), "0.3")
        XCTAssertEqual(Calculator.evaluate("1/3"), "0.333333333333")
        XCTAssertEqual(Calculator.evaluate(" 3 . 5 * 2 "), "7", "空白忽略")
        XCTAssertEqual(Calculator.evaluate("(1+2)*(3+4)"), "21")
    }

    func testCalculatorRejectsBadInputWithoutCrashing() {
        for bad in ["", "   ", "12", "-5", "(5)", "abc", "12*", "*12", "(1+2", "1+2)", "1..2+3", "1/0", "5%0", "0/0", "1+a", "２０２４年", "2^", "()", "1 2",
                    "9999999999^9999999999", "1e5+1", "0x10+1", "$1+2", String(repeating: "(", count: 500) + "1" + String(repeating: ")", count: 500),
                    String(repeating: "1+", count: 400) + "1", String(repeating: "-", count: 300) + "1+1", "99999999999999999999999^99"] {
            XCTAssertNil(Calculator.evaluate(bad), "「\(bad.prefix(20))」不该算出结果")
        }
        XCTAssertNil(Calculator.value(of: "1/0"))
    }

    func testCalcRowIsFirstAndNotForPlainNumbers() {
        XCTAssertEqual(top("12*3+4")?.command, .calc(result: "40"))
        XCTAssertNotEqual(top("2024")?.kind, .calc)
        XCTAssertEqual(top("1/0")?.kind, .fallback, "除零不出算式，掉到兜底")
    }

    // MARK: 常用 App

    func testRecentAppsDecayAndExclusion() {
        func ev(_ b: String, daysAgo: Double, kind: AppUsageEvent.Kind = .front) -> AppUsageEvent { AppUsageEvent(bundle: b, kind: kind, at: now.addingTimeInterval(-daysAgo * 86_400)) }
        // A：10 天前 12 次；B：今天 5 次；C：1 天前 3 次；D：窗口外；S：自己；F：前台
        let events = (0..<12).map { _ in ev("A", daysAgo: 10) } + (0..<5).map { _ in ev("B", daysAgo: 0.1) } + (0..<3).map { _ in ev("C", daysAgo: 1) }
            + [ev("D", daysAgo: 20), ev("D", daysAgo: 30)] + (0..<50).map { _ in ev("S", daysAgo: 0.1) } + (0..<50).map { _ in ev("F", daysAgo: 0.1) }
            + (0..<50).map { _ in ev("P", daysAgo: 0.1, kind: .panelOpen) }
        let top = RecentAppRanker.top(events: events, now: now, exclude: ["S", "F"])
        XCTAssertEqual(top, ["B", "C", "A"], "次数 × 衰减；窗口外、自己、前台、只在面板里打开过的不上榜")
        XCTAssertEqual(RecentAppRanker.top(events: events, now: now, exclude: ["S", "F"], limit: 2), ["B", "C"])
        XCTAssertEqual(RecentAppRanker.top(events: events, now: now, exclude: ["S", "F"], isAvailable: { $0 != "B" }), ["C", "A"])
        XCTAssertEqual(RecentAppRanker.minimumToShow, 3)
    }

    func testRecentAppsTieBreakByLatestThenName() {
        let a = AppUsageEvent(bundle: "a", kind: .front, at: now.addingTimeInterval(-100))
        let b = AppUsageEvent(bundle: "b", kind: .front, at: now.addingTimeInterval(-100))
        XCTAssertEqual(RecentAppRanker.top(events: [b, a], now: now, exclude: []), ["a", "b"])
    }

    func testAppUsageStoreRoundTripAndPrune() throws {
        let path = NSTemporaryDirectory() + "zapthen-usage-\(UUID().uuidString).sqlite"
        defer { try? FileManager.default.removeItem(atPath: path) }
        let store = try Store(path: path)
        try store.logAppUsage(bundle: "com.example.old", kind: .front, at: now.addingTimeInterval(-20 * 86_400))
        try store.logAppUsage(bundle: "com.example.a", kind: .front, at: now.addingTimeInterval(-3600))
        try store.logAppUsage(bundle: "com.example.a", kind: .panelOpen, at: now)
        let ev = try store.appUsage(since: now.addingTimeInterval(-RecentAppRanker.window))
        XCTAssertEqual(ev.map(\.bundle), ["com.example.a", "com.example.a"])
        XCTAssertEqual(ev.map(\.kind), [.front, .panelOpen])
        XCTAssertEqual(try store.appUsageCount(), 2, "写入时顺手清掉 14 天前的")
        let b = RecentAppRanker.bonuses(events: ev, now: now)
        XCTAssertGreaterThan(b["com.example.a"] ?? 0, 2)
        XCTAssertLessThanOrEqual(b["com.example.a"] ?? 99, 9)
    }

    // MARK: 动作 / 剪贴板 / 常用入口

    private func entryRows() -> [EntryRow] {
        let inputs = EntryInputs(clipboard: .init(text: "示例文字", changedAt: now), clipActions: [.translate, .ask, .flomo, .copy, .google, .notes],
                                 page: EntryPage(target: .web(url: "https://example.com/a", title: "示例"), source: .current, app: "com.apple.Safari"),
                                 installedBrowsers: [], pinned: [PinnedEntry(kind: .url, name: "示例看板", value: "https://example.com/board")])
        return EntryModel(inputs, now: now).rows
    }

    func testActionsAndPinnedMatchByName() {
        let rows = entryRows()
        let t = top("翻译", apps: [], entryRows: rows)
        XCTAssertEqual(t?.kind, .action)
        XCTAssertEqual(top("markdown", apps: [], entryRows: rows)?.kind, .action)
        XCTAssertEqual(top("fanyi", apps: [], entryRows: rows)?.kind, .action, "动作名也能用拼音搜")
        XCTAssertEqual(top("看板", apps: [], entryRows: rows)?.kind, .pinned)
        XCTAssertFalse(PanelSearch.run(query: "更多", sources: PanelSearchSources(entryRows: rows)).contains { $0.command == .entry(rows.first { $0.command == .clipMore }!) },
                       "「更多动作」不进搜索")
    }

    func testClipSearchSkipsSensitive() {
        let clips = [ClipItem(id: 1, text: "项目周报草稿 v2", app: "com.apple.Notes", timestamp: now, useCount: 0),
                     ClipItem(id: 2, text: "sk-abcdefghijklmnopqrstuvwxyz0123456789 周报", app: nil, timestamp: now, useCount: 0),
                     ClipItem(id: 3, text: "周报模板", app: nil, timestamp: now.addingTimeInterval(-60), useCount: 0)]
        let rows = PanelSearch.run(query: "周报", sources: PanelSearchSources(clips: clips, now: now)).filter { $0.kind == .clip }
        XCTAssertEqual(rows.compactMap { r -> Int64? in if case .clip(let id, _) = r.command { return id }; return nil }, [1, 3], "命中敏感规则的不出现")
        XCTAssertTrue(PanelSearch.run(query: "周报", sources: PanelSearchSources(clips: [], now: now)).allSatisfy { $0.kind != .clip }, "历史关着传空")
    }

    // MARK: 兜底

    func testFallbackAppearsOnlyWhenFewerThanThree() {
        let none = PanelSearch.run(query: "zzzz", sources: PanelSearchSources(apps: fakeApps))
        XCTAssertEqual(none.map(\.kind), [.fallback, .fallback, .fallback, .fallback, .fallback])
        XCTAssertEqual(none.map(\.command), [.fallbackNote(query: "zzzz"), .fallbackTodo(query: "zzzz"), .fallbackSearch(query: "zzzz"), .fallbackAsk(query: "zzzz"), .fallbackFlomo(query: "zzzz")])
        XCTAssertEqual(PanelSearch.topIndex(none), 0, "卡 14：记一下排兜底第一位，也是默认高亮")
        // 1 条结果：追加在最后
        let one = PanelSearch.run(query: "bwl", sources: PanelSearchSources(apps: fakeApps))
        XCTAssertEqual(one.map(\.kind), [.app, .fallback, .fallback, .fallback, .fallback, .fallback])
        XCTAssertEqual(PanelSearch.topIndex(one), 0, "兜底分最低，不抢高亮")
        // 3 条结果：不追加
        let apps = (0..<3).map { app("q\($0)", ["Quick\($0)"]) }
        XCTAssertTrue(PanelSearch.run(query: "quick", sources: PanelSearchSources(apps: apps)).allSatisfy { $0.kind == .app })
        XCTAssertTrue(PanelSearch.run(query: "  ", sources: PanelSearchSources(apps: apps)).isEmpty)
    }

    // MARK: 按键分派

    private func homeModel(rows: Int = 4, chips: [AppChip] = []) -> (PanelHomeModel, Recorder) {
        let clipActions: [ActionID] = [.translate, .ask, .flomo, .copy, .google].prefix(rows).map { $0 }
        // 0.25.0：首页一个对象一行——刚复制的 1 行 + 3 条最近算过 = 4 行，数字 1～4 直选（0.26.0 起常用入口进网格，不再占行）
        var inputs = EntryInputs(clipboard: .init(text: "示例文字", changedAt: now), clipActions: clipActions)
        inputs.toolRecents = (0..<3).map { ToolShortcut(id: "t\($0)", tool: .mortgage, values: [:], title: "房贷 \($0)", answer: "13,471", plain: "13471", isFavorite: false) }
        let entry = EntryModel(inputs, now: now)
        let rec = Recorder()
        entry.onChoose = { _, i in rec.entryChosen.append(i) }
        let home = PanelHomeModel(entry: entry, chips: chips, sources: PanelSearchSources(apps: fakeApps, now: now))
        home.onChooseResult = { row, rank, cmd in rec.results.append((row.kind, rank, cmd)) }
        home.onClose = { rec.closed += 1 }
        home.scheduler = { _, work in rec.timers.append(work) }
        return (home, rec)
    }
    @MainActor final class Recorder {
        var entryChosen: [Int] = []
        var results: [(SearchKind, Int, Bool)] = []
        var closed = 0
        var timers: [@MainActor () -> Void] = []
    }
    private func key(_ c: String, code: UInt16 = 0, cmd: Bool = false, composing: Bool = false) -> HomeKey {
        HomeKey(keyCode: code, characters: c, command: cmd, composing: composing)
    }

    func testDigitDirectSelectWhenEmptyAfterHold() {
        let (h, r) = homeModel()
        XCTAssertTrue(h.handle(key("2", code: 19)), "空输入框里的数字被扣住，不进输入框")
        XCTAssertEqual(h.query, "")
        XCTAssertTrue(r.entryChosen.isEmpty, "等待期内还没选")
        r.timers.forEach { $0() }
        XCTAssertEqual(r.entryChosen, [1], "2 = 第二行")
    }

    func testDigitThenCharacterIsTypedExpression() {
        let (h, r) = homeModel()
        XCTAssertTrue(h.handle(key("1", code: 18)))
        // 紧接着又来一个数字：前一个归输入框，后一个也交给输入框（返回 false）
        XCTAssertFalse(h.handle(key("2", code: 19)))
        XCTAssertEqual(h.query, "1")
        r.timers.forEach { $0() }                      // 旧定时器作废，不会误选
        XCTAssertTrue(r.entryChosen.isEmpty)
        XCTAssertFalse(h.handle(key("*", code: 28)))
        // 数字之后直接来了运算符也一样
        let (h2, r2) = homeModel()
        XCTAssertTrue(h2.handle(key("3", code: 20)))
        XCTAssertFalse(h2.handle(key("+", code: 24)))
        XCTAssertEqual(h2.query, "3")
        r2.timers.forEach { $0() }
        XCTAssertTrue(r2.entryChosen.isEmpty)
    }

    func testDigitWithoutMatchingRowGoesToField() {
        let (h, _) = homeModel(rows: 2)
        XCTAssertFalse(h.handle(key("9", code: 25)), "没有第 9 行：数字归输入框")
    }

    func testDigitsAndCommandDigitsWhenTyping() {
        let (h, r) = homeModel()
        h.query = "wx"
        XCTAssertEqual(h.results.first?.kind, .app)
        XCTAssertFalse(h.handle(key("1", code: 18)), "有字之后数字进输入框")
        XCTAssertTrue(r.timers.isEmpty)
        XCTAssertTrue(h.handle(key("1", code: 18, cmd: true)), "⌘1 直选")
        XCTAssertEqual(r.results.last?.0, .app); XCTAssertEqual(r.results.last?.1, 1); XCTAssertEqual(r.results.last?.2, true)
        XCTAssertTrue(h.handle(key("3", code: 20, cmd: true)))
        XCTAssertEqual(r.results.last?.1, 3)
        // 空输入框里 ⌘ 数字不处理
        h.query = ""
        XCTAssertFalse(h.handle(key("1", code: 18, cmd: true)))
    }

    func testReturnArrowsAndEscTwice() {
        let (h, r) = homeModel()
        // 空：回车选 ③④ 高亮行，↓ 移动
        XCTAssertTrue(h.handle(key("", code: 125)))
        XCTAssertEqual(h.entry.cursor, .line(1))
        XCTAssertTrue(h.handle(key("", code: 36)))
        XCTAssertEqual(r.entryChosen, [1])
        // 有字：回车执行高亮的结果
        h.query = "bwl"
        XCTAssertTrue(h.handle(key("", code: 36)))
        XCTAssertEqual(r.results.last?.0, .app)
        // Esc：先清空，再关
        XCTAssertTrue(h.handle(key("", code: 53)))
        XCTAssertEqual(h.query, ""); XCTAssertEqual(r.closed, 0)
        XCTAssertTrue(h.handle(key("", code: 53)))
        XCTAssertEqual(r.closed, 1)
    }

    func testPendingDigitCancelledByEsc() {
        let (h, r) = homeModel()
        XCTAssertTrue(h.handle(key("1", code: 18)))
        XCTAssertTrue(h.handle(key("", code: 53)))
        r.timers.forEach { $0() }
        XCTAssertTrue(r.entryChosen.isEmpty)
        XCTAssertEqual(r.closed, 1)
    }

    func testComposingNeverExecutes() {
        let (h, r) = homeModel()
        h.query = "wei xin"                     // 组字中的拼音，已经在实时搜
        XCTAssertEqual(h.results.first?.title, "微信")
        for code: UInt16 in [36, 76, 126, 125, 53] {
            XCTAssertFalse(h.handle(key("", code: code, composing: true)), "组字中 \(code) 交给输入法")
        }
        XCTAssertFalse(h.handle(key("1", code: 18, composing: true)))
        XCTAssertFalse(h.handle(key("1", code: 18, cmd: true, composing: true)))
        XCTAssertTrue(r.results.isEmpty); XCTAssertEqual(r.closed, 0)
        XCTAssertEqual(h.query, "wei xin")
    }

    func testHighlightFollowsTopScoreAndArrowsWrap() {
        let (h, _) = homeModel()
        h.query = "蓝牙"
        XCTAssertEqual(h.highlighted, PanelSearch.topIndex(h.results))
        let n = h.results.count
        h.highlighted = n - 1
        h.moveHighlight(1)
        XCTAssertEqual(h.highlighted, 0)
    }

    func testAppRowShownOnlyWithThreeOrMore() {
        let chips = (0..<3).map { AppChip(id: "c\($0)", name: "App\($0)", path: "/Applications/App\($0).app") }
        XCTAssertFalse(homeModel(chips: Array(chips.prefix(2))).0.showsAppRow)
        XCTAssertTrue(homeModel(chips: chips).0.showsAppRow)
        let (h, _) = homeModel(chips: chips)
        var clicked: [Int] = []
        h.onChooseChip = { _, rank in clicked.append(rank) }
        h.chooseChip(index: 1)
        XCTAssertEqual(clicked, [2])
    }

    // MARK: 遥测

    func testPanelTelemetryCarriesNoText() {
        let p = TelemetryEvent.panelSearch(inputLength: 12, kind: .app, rank: 1, commandDigit: false).properties
        XCTAssertEqual(p["len"] as? String, "5+"); XCTAssertEqual(p["kind"] as? String, "app"); XCTAssertEqual(p["rank"] as? String, "1"); XCTAssertEqual(p["cmd"] as? Bool, false)
        XCTAssertEqual(TelemetryEvent.panelSearch(inputLength: 2, kind: .calc, rank: 3, commandDigit: true).properties["len"] as? String, "2")
        XCTAssertEqual(TelemetryEvent.panelAppRow(shown: true, clicked: 5).properties["clicked"] as? String, "4-9")
        XCTAssertNil(TelemetryEvent.panelAppRow(shown: false).properties["clicked"])
        for name in ["panel_search", "panel_app_row"] {
            let keys = try! XCTUnwrap(TelemetryEvent.allowedKeys[name])
            XCTAssertFalse(keys.contains { ["text", "query", "input", "title", "name", "app", "bundle", "bundle_id", "id"].contains($0) }, "\(name) 白名单里不能有文字 / App 名 / bundle id 字段")
        }
        XCTAssertEqual(Set(SearchKind.allCases.map(\.rawValue)), ["calc", "app", "settings", "action", "library", "note", "clip", "pinned", "fallback", "process", "tool", "toolOpen", "bookmark", "zapthenSettings", "shelf"])
    }
}
