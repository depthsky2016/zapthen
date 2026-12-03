import XCTest
import SQLite3
@testable import NextStepKit

@MainActor
final class ActionConfigTests: XCTestCase {
    private func tmp() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("nextstep-cfg-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private func rank(_ text: String, app: String? = nil, history: HistoryStats = .empty, _ config: ActionConfig) -> [RankedAction] {
        Ranker.rank(profile: ContentClassifier.classify(text), app: app, history: history, config: config)
    }
    private func score(_ r: [RankedAction], _ a: ActionID) -> Double { r.first { $0.action == a }!.score }

    // MARK: 默认顺序 = 0.2.x 的默认排序

    func testDefaultOrderMatchesLegacyBaseScores() {
        let order = ActionConfig.defaultOrder
        XCTAssertEqual(order.count, ActionID.builtins.count)
        for (i, a) in order.enumerated() {
            XCTAssertEqual(RankingRules.baseline(atPosition: i), RankingRules.base[a], "\(a.rawValue) 的基线分应等于旧版 base")
        }
        XCTAssertEqual(order.first, .ask)
        XCTAssertEqual(order.last, .openURL)
    }

    // MARK: 智能排序开：顺序是基线，内容类型仍能压过

    func testSmartOnOrderIsBaselineNotOverride() {
        var cfg = ActionConfig.default
        // 把「翻译」拖到最后一位
        cfg.order.removeAll { $0 == "translate" }
        cfg.order.append("translate")
        let r = rank("serendipity", cfg)
        XCTAssertEqual(r.first?.action, .translate, "英文单词的内容加分（+70）仍然压过最后一位的基线")
        let base = rank("serendipity", .default)
        XCTAssertEqual(score(r, .translate), score(base, .translate) - 20, "translate 从台阶 20 掉到末位 0")
    }

    func testSmartOnMovingUpRaisesBaseline() {
        var cfg = ActionConfig.default
        cfg.order.removeAll { $0 == "copy" }
        cfg.order.insert("copy", at: 0)
        let plain = rank("好的", .default), moved = rank("好的", cfg)
        XCTAssertEqual(score(moved, .copy) - score(plain, .copy), 15, "copy 从台阶 15 升到 30")
    }

    func testSmartOnTieBrokenByUserOrder() {
        // dayOne 与 copy 在默认顺序里相邻，同是 15 分台阶，「好的」对两者都没有内容加分：互换后分数不变，名次按用户顺序
        let r0 = rank("好的", .default)
        XCTAssertEqual(score(r0, .dayOne), score(r0, .copy))
        XCTAssertLessThan(r0.firstIndex { $0.action == .dayOne }!, r0.firstIndex { $0.action == .copy }!)
        var cfg = ActionConfig.default
        let i = cfg.order.firstIndex(of: "dayOne")!, j = cfg.order.firstIndex(of: "copy")!
        cfg.order.swapAt(i, j)
        let r = rank("好的", cfg)
        XCTAssertEqual(score(r, .dayOne), score(r, .copy))
        XCTAssertLessThan(r.firstIndex { $0.action == .copy }!, r.firstIndex { $0.action == .dayOne }!)
    }

    func testHistoryAndAppStillStack() {
        var cfg = ActionConfig.default
        cfg.order.removeAll { $0 == "todo" }
        cfg.order.append("todo")           // 待办排最后
        let r = rank("请确认一下报价单", app: "com.apple.mail", cfg)
        let r0 = rank("请确认一下报价单", app: "com.apple.mail", .default)
        XCTAssertEqual(score(r, .todo), score(r0, .todo) - 10, "Mail 加分、内容加分照常叠加，只有基线变了（台阶 10 → 0）")
    }

    // MARK: 智能排序关：严格按顺序

    func testSmartOffFollowsOrderStrictly() {
        var cfg = ActionConfig.default
        cfg.smartRanking = false
        cfg.hidden = []            // 新装默认收起 Kagi；这条测试要验证严格按顺序，所以先放出来
        cfg.order = ["copy", "kagi", "translate"] + ActionConfig.default.order.filter { !["copy", "kagi", "translate"].contains($0) }
        let r = rank("serendipity", app: "com.apple.Safari", cfg).map(\.action)
        XCTAssertEqual(r.prefix(3).map(\.rawValue), ["copy", "kagi", "translate"], "英文单词也不再把翻译提到最前")
        XCTAssertFalse(r.contains(.openURL), "没有链接时「打开链接」仍然剔除")
        XCTAssertEqual(r.count, ActionID.builtins.count - 2, "「打开链接」和只在输入框里出现的「改写」不在里面")
    }

    func testSmartOffKeepsURLActionWhenEligible() {
        var cfg = ActionConfig.default
        cfg.smartRanking = false
        let r = rank("https://example.com/x", cfg).map(\.action)
        XCTAssertEqual(r.last, .openURL, "严格按顺序：默认顺序里「打开链接」在最后，不因为是链接被提前")
    }

    // MARK: 隐藏

    func testHiddenActionsNeverAppear() {
        var cfg = ActionConfig.default
        cfg.hidden = ["ask", "flomo"]
        for smart in [true, false] {
            cfg.smartRanking = smart
            let r = rank("这是一段很长的中文内容，需要被理解。", cfg).map(\.action)
            XCTAssertFalse(r.contains(.ask)); XCTAssertFalse(r.contains(.flomo))
            XCTAssertEqual(r.count, ActionID.builtins.count - 4, "两个隐藏 + 没有链接时的「打开链接」+ 不在输入框里时的「改写」")
        }
    }

    func testHidingDoesNotShiftOtherBaselines() {
        var cfg = ActionConfig.default
        let before = rank("serendipity", cfg)
        cfg.hidden = ["ask"]
        let after = rank("serendipity", cfg)
        XCTAssertEqual(score(after, .translate), score(before, .translate), "隐藏不让后面的动作顶上更高的台阶")
    }

    // MARK: 条数 3～6

    func testBarCountClamped() {
        XCTAssertEqual(ActionConfig(barCount: 1).normalized().barCount, 3)
        XCTAssertEqual(ActionConfig(barCount: 9).normalized().barCount, 6)
        XCTAssertEqual(ActionConfig(barCount: 5).normalized().barCount, 5)
        let ids = ActionID.builtins
        for n in 3...6 { XCTAssertEqual(BarModel(ranking: ids, count: n).items.count, n) }
        XCTAssertEqual(BarModel(ranking: ids, count: 2).items.count, 3)
        XCTAssertEqual(BarModel(ranking: ids, count: 99).items.count, 6)
        XCTAssertEqual(BarModel(ranking: Array(ids.prefix(2)), count: 5).items.count, 2, "动作不够时有几个显示几个")
    }

    // MARK: 自定义动作

    func testCustomActionRanksAndRendersWithItsOwnNameAndSymbol() {
        let c = CustomAction(name: "Perplexity", symbol: "questionmark.bubble", urlTemplate: "https://www.perplexity.ai/search?q={text}")
        var cfg = ActionConfig.default
        cfg.custom = [c]
        let n = cfg.normalized()
        XCTAssertEqual(n.order.last, c.id, "新加的自定义动作排在末尾")
        // 拖到第一位后基线 30，短语里就能进前几名
        cfg.order = [c.id] + ActionConfig.default.order
        let r = rank("loose coupling", cfg).map(\.action)
        XCTAssertTrue(r.contains(c.actionID))
        let cat = ActionCatalog(config: cfg)
        XCTAssertEqual(cat.title(c.actionID), "Perplexity")
        XCTAssertEqual(cat.symbol(c.actionID), "questionmark.bubble")
        XCTAssertEqual(cat.hint(c.actionID), "自定义 · www.perplexity.ai")
        XCTAssertEqual(cat.title(.ask), "问一下")
        let model = BarModel(ranking: r, count: 6, catalog: cat)
        XCTAssertTrue(model.items.contains { $0.label == "Perplexity" && $0.symbol == "questionmark.bubble" })
    }

    func testCustomActionHistoryAffectsRank() {
        let c = CustomAction(name: "P", urlTemplate: "https://p.example/s?q={text}")
        var cfg = ActionConfig.default
        cfg.custom = [c]
        let h = HistoryStats(contextual: [c.actionID: 10], global: [c.actionID: 10])
        let with = rank("好的", history: h, cfg), without = rank("好的", cfg)
        XCTAssertGreaterThan(score(with, c.actionID), score(without, c.actionID))
    }

    // MARK: URL 模板

    func testURLTemplateExpandEncodesStrictly() throws {
        let u = try XCTUnwrap(URLTemplate.expand("https://www.perplexity.ai/search?q={text}", text: "a b&c=d+e#f/中?", pageURL: nil))
        XCTAssertEqual(u.absoluteString, "https://www.perplexity.ai/search?q=a%20b%26c%3Dd%2Be%23f%2F%E4%B8%AD%3F")
        let u2 = try XCTUnwrap(URLTemplate.expand("https://x.example/?q={text}&from={url}", text: "hi", pageURL: "https://a.com/p?x=1"))
        XCTAssertEqual(u2.absoluteString, "https://x.example/?q=hi&from=https%3A%2F%2Fa.com%2Fp%3Fx%3D1")
        let u3 = try XCTUnwrap(URLTemplate.expand("https://x.example/?q={text}", text: String(repeating: "a", count: 5000), pageURL: nil))
        XCTAssertEqual(u3.absoluteString.count, "https://x.example/?q=".count + URLTemplate.maxTextLength)
    }

    func testURLTemplateValidation() {
        XCTAssertNil(URLTemplate.validate("https://www.perplexity.ai/search?q={text}"))
        XCTAssertNil(URLTemplate.validate("raycast://extensions/raycast/raycast-ai/ai-chat?fallbackText={text}"), "App 自定义协议允许")
        XCTAssertNotNil(URLTemplate.validate(""))
        XCTAssertNotNil(URLTemplate.validate("https://example.com/search"), "没有 {text}")
        XCTAssertNotNil(URLTemplate.validate("www.example.com/?q={text}"), "没有协议")
        XCTAssertNotNil(URLTemplate.validate("https://example.com/?q= {text}"), "含空格")
        XCTAssertNotNil(URLTemplate.validate("file:///Users/x/{text}"))
        XCTAssertNotNil(URLTemplate.validate("javascript://%0Aalert({text})"))
        XCTAssertNotNil(URLTemplate.validate("data://text/plain,{text}"))
        XCTAssertNotNil(URLTemplate.validate("https:///?q={text}"), "缺域名")
        XCTAssertNotNil(CustomAction(name: " ", urlTemplate: "https://a.com/?q={text}").validationError)
        XCTAssertNil(CustomAction(name: "A", urlTemplate: "https://a.com/?q={text}").validationError)
    }

    // MARK: 迁移与容错

    func testMissingFileGivesDefaultsAndWritesNothing() {
        let dir = tmp(); let store = ActionConfigStore(url: dir.appendingPathComponent("actions.json"))
        let cfg = store.load()
        XCTAssertEqual(cfg, ActionConfig.default.normalized())
        XCTAssertTrue(cfg.smartRanking)
        XCTAssertEqual(cfg.barCount, 4)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url.path), "读不应在用户没改动时落盘")
    }

    func testRoundTripSaveLoad() {
        let dir = tmp(); let store = ActionConfigStore(url: dir.appendingPathComponent("actions.json"))
        var cfg = ActionConfig.default
        cfg.smartRanking = false; cfg.barCount = 6; cfg.hidden = ["kagi"]
        cfg.custom = [CustomAction(id: "custom:abc", name: "P", symbol: "star", urlTemplate: "https://p.example/?q={text}")]
        cfg.order = ["custom:abc"] + cfg.order
        XCTAssertTrue(store.save(cfg))
        XCTAssertEqual(store.load(), cfg.normalized())
        XCTAssertEqual(store.load().order.first, "custom:abc")
    }

    func testPartialAndUnknownContentIsRepaired() throws {
        let dir = tmp(); let url = dir.appendingPathComponent("actions.json")
        // 旧 / 手改 / 未来版本写出的 JSON：缺字段、有未知动作、少了 copy 和 todo、条数越界、多出未知字段、版本号更高
        let json = """
        {"version": 99, "order": ["kagi", "ghost", "ask", "kagi", "custom:gone"], "hidden": ["ghost", "copy"], "barCount": 2, "futureField": {"a": 1}}
        """
        try json.write(to: url, atomically: true, encoding: .utf8)
        let cfg = ActionConfigStore(url: url).load()
        XCTAssertEqual(Array(cfg.order.prefix(2)), ["kagi", "ask"])
        XCTAssertEqual(Set(cfg.order), Set(ActionID.builtins.map(\.rawValue)), "缺的内置动作补回末尾，未知与重复的丢掉")
        XCTAssertEqual(cfg.order.count, ActionID.builtins.count)
        XCTAssertEqual(cfg.hidden, ["copy"])
        XCTAssertEqual(cfg.barCount, 3)
        XCTAssertTrue(cfg.smartRanking, "缺省字段取默认")
        XCTAssertEqual(cfg.version, ActionConfig.currentVersion)
    }

    func testEmptyObjectIsValidV0() throws {
        let dir = tmp(); let url = dir.appendingPathComponent("actions.json")
        try "{}".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(ActionConfigStore(url: url).load(), ActionConfig.default.normalized())
    }

    func testCorruptFileIsBackedUpNotDeleted() throws {
        let dir = tmp(); let url = dir.appendingPathComponent("actions.json")
        try "not json {{{".write(to: url, atomically: true, encoding: .utf8)
        let cfg = ActionConfigStore(url: url).load()
        XCTAssertEqual(cfg, ActionConfig.default.normalized())
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("actions.json.corrupt-") }, "坏文件备份留底，用户的东西不静默丢")
    }

    func testNewBuiltinAddedLaterIsAppended() {
        // 模拟「旧版配置里还没有某个新内置动作」：order 少了 copy
        var cfg = ActionConfig.default
        cfg.order.removeAll { $0 == "copy" }
        let n = cfg.normalized()
        XCTAssertEqual(n.order.last, "copy")
        XCTAssertEqual(n.order.count, ActionID.builtins.count)
    }

    func testDuplicateCustomIDsCollapsed() {
        var cfg = ActionConfig.default
        let a = CustomAction(id: "custom:1", name: "A", urlTemplate: "https://a.com/?q={text}")
        let b = CustomAction(id: "custom:1", name: "B", urlTemplate: "https://b.com/?q={text}")
        cfg.custom = [a, b]
        XCTAssertEqual(cfg.normalized().custom, [a])
    }

    // MARK: 旧版升级：记录与 UserDefaults 原样保留

    /// 用 0.2.2 的建表语句造一个旧库（排名里是旧的内置 id），新版 Store 打开后记录与历史都完整
    func testLegacyDatabaseKeepsAllRecords() throws {
        let dir = tmp(); let path = dir.appendingPathComponent("nextstep.sqlite").path
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        let ddl = """
        CREATE TABLE selections (id INTEGER PRIMARY KEY AUTOINCREMENT, ts REAL NOT NULL, text TEXT NOT NULL, app TEXT, url TEXT,
            source TEXT NOT NULL DEFAULT 'popclip', dry INTEGER NOT NULL DEFAULT 0, kinds TEXT NOT NULL DEFAULT '',
            ranking TEXT NOT NULL DEFAULT '[]', chosen TEXT, chosen_rank INTEGER);
        CREATE TABLE archives (id INTEGER PRIMARY KEY AUTOINCREMENT, selection_id INTEGER NOT NULL, ts REAL NOT NULL, kind TEXT NOT NULL, transcript TEXT NOT NULL);
        CREATE TABLE bar_log (id INTEGER PRIMARY KEY AUTOINCREMENT, ts REAL NOT NULL, event TEXT NOT NULL, app TEXT, reason TEXT, latency_ms INTEGER, dry INTEGER NOT NULL DEFAULT 0);
        INSERT INTO selections (ts, text, app, source, dry, kinds, ranking, chosen, chosen_rank) VALUES
            (\(Date().timeIntervalSince1970), 'serendipity', 'com.apple.Safari', 'bar', 0, 'english,shortPhrase', '["translate","ask","google"]', 'translate', 1),
            (\(Date().timeIntervalSince1970), '明天下午3点开会', 'com.apple.mail', 'bar', 0, 'dateTime,chinese', '["calendar","todo","ask"]', 'todo', 2);
        INSERT INTO archives (selection_id, ts, kind, transcript) VALUES (1, 0, 'ask', '问：x 答：y');
        INSERT INTO bar_log (ts, event, app, latency_ms, dry) VALUES (0, 'shown', 'com.apple.Safari', 120, 0);
        """
        XCTAssertEqual(sqlite3_exec(db, ddl, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)

        let store = try Store(path: path)
        let r1 = try XCTUnwrap(store.record(id: 1))
        XCTAssertEqual(r1.ranking, [.translate, .ask, .google])
        XCTAssertEqual(r1.chosen, .translate)
        XCTAssertEqual(r1.chosenRank, 1)
        XCTAssertEqual(try XCTUnwrap(store.record(id: 2)).chosen, .todo)
        XCTAssertEqual(try store.archiveCount(), 1)
        XCTAssertEqual(try store.barSummary().first?.shown, 1)
        let h = try store.history(app: "com.apple.Safari", primary: ContentClassifier.classify("serendipity").primary)
        XCTAssertEqual(h.contextual[.translate], 1)
        // 新版继续往旧库写
        let id = try store.insert(request: SelectRequest(text: "x"), profile: ContentClassifier.classify("x"), ranking: [.ask, ActionID(rawValue: "custom:z")])
        XCTAssertEqual(try store.record(id: id)?.ranking.last?.rawValue, "custom:z")
    }

    /// 动作配置是新文件，不碰 UserDefaults 里的小条设置
    func testLoadingActionConfigLeavesLegacyDefaultsUntouched() {
        let suite = "nextstep.test.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        d.set(false, forKey: BarSettings.enabledKey)
        d.set(["com.example.x"], forKey: BarSettings.excludedKey)
        d.set(["com.example.y"], forKey: BarSettings.copyFallbackKey)
        d.set(49, forKey: BarSettings.hotkeyCodeKey); d.set(256, forKey: BarSettings.hotkeyModsKey)
        d.set("deepseek-chat", forKey: "llmModel")
        let before = d.dictionaryRepresentation().filter { !$0.key.hasPrefix("Apple") && !$0.key.hasPrefix("NS") && !$0.key.hasPrefix("AK") }

        let dir = tmp(); let store = ActionConfigStore(url: dir.appendingPathComponent("actions.json"))
        _ = store.load(); _ = store.save(ActionConfig.default)

        let after = d.dictionaryRepresentation().filter { !$0.key.hasPrefix("Apple") && !$0.key.hasPrefix("NS") && !$0.key.hasPrefix("AK") }
        XCTAssertEqual(NSDictionary(dictionary: before), NSDictionary(dictionary: after))
        let s = BarSettings(defaults: d)
        XCTAssertFalse(s.enabled); XCTAssertEqual(s.excluded, ["com.example.x"]); XCTAssertEqual(s.copyFallbackApps, ["com.example.y"])
        XCTAssertEqual(s.hotkey, HotKeySpec(keyCode: 49, modifiers: 256))
    }

    // MARK: 常用右键功能（剪切 / 复制 / 粘贴 / 查词典）

    func testBasicEditActionsExistAndAreEligibleEverywhere() {
        for a in [ActionID.cut, .paste, .lookup, .copy] {
            XCTAssertTrue(ActionID.builtins.contains(a))
            XCTAssertTrue(rank("好的", .default).contains { $0.action == a }, a.rawValue)
        }
        XCTAssertEqual(ActionID.cut.title, "剪切"); XCTAssertEqual(ActionID.paste.title, "粘贴"); XCTAssertEqual(ActionID.lookup.title, "查词典")
    }

    func testEditableSelectionPutsCutCopyPasteFirst() {
        let r = Ranker.rank(profile: ContentClassifier.classify("这是输入框里选中的一句话。"), app: "com.apple.Notes", config: .default, editable: true).map(\.action)
        XCTAssertEqual(Array(r.prefix(3)), [.cut, .copy, .paste], "可编辑输入框里先是剪切 / 复制 / 粘贴")
        let plain = Ranker.rank(profile: ContentClassifier.classify("这是网页里选中的一句话。"), app: "com.apple.Safari", config: .default, editable: false).map(\.action)
        XCTAssertFalse(Array(plain.prefix(3)).contains(.cut), "只读内容里剪切不抢前几位")
        XCTAssertFalse(Array(plain.prefix(3)).contains(.paste))
    }

    func testDefaultRankingForExistingActionsUnchangedByNewBuiltins() {
        // 新增 3 个内置动作后，原有动作的默认得分与 0.2.x 一致（台阶只在末尾多了 5、5、5）
        let r = rank("serendipity", app: "com.apple.Safari", .default)
        XCTAssertEqual(r.first?.action, .translate)
        XCTAssertEqual(score(r, .ask), 30 + 10 + 20)  // 基线 30 + 英文 10 + 短语 20
        XCTAssertEqual(score(r, .flomo), 30 + 10)     // 基线 30 + 浏览器 10
    }

    func testLegacyConfigGetsNewBuiltinsAppended() {
        var cfg = ActionConfig.default
        cfg.order.removeAll { ["cut", "paste", "lookup"].contains($0) }
        let n = cfg.normalized()
        XCTAssertEqual(n.order.suffix(3).sorted(), ["cut", "lookup", "paste"])
        XCTAssertEqual(n.order.count, ActionID.builtins.count)
    }

    func testPanelShowsAllBuiltinsNotCutAtNine() {
        let rows = rank("serendipity", .default).map(\.action)
        XCTAssertGreaterThan(rows.count, 9)
        // 「改写」只在输入框里出现，输入框里又默认收起 Kagi：任何时候能进候选的内置动作都不超过 builtins - 1
        XCTAssertGreaterThanOrEqual(RankingRules.maxVisible, ActionID.builtins.count - 1)
    }
}
