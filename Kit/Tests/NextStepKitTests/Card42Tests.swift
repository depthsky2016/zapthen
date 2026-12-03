import XCTest
import SwiftUI
@testable import NextStepKit

/// 卡 42「每日一点」：读数占位符取值、内容包、轮换规则（1000 次呼出）、模块（没加载时零构造 / 加载后的口令、动作、遥测）、源码约束
@MainActor
final class Card42Tests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    // MARK: 搭台

    final class Box { var plugins: Set<ToolPlugin>; init(_ p: Set<ToolPlugin>) { plugins = p } }

    struct Rig {
        let dir: URL
        let box: Box
        let settings: DailySettings
        let commands = CommandTable()
        let registry = PanelProviderRegistry()
        let readouts: ReadoutCenter
        let hooks: PluginHooks
        let module: DailyModule
        let clock: Clock
        let log: Log

        final class Clock { var now = Date(timeIntervalSince1970: 1_800_000_000) }
        final class Log { var messages: [String] = [], copied: [String] = [], notes: [String] = [], events: [TelemetryEvent] = [] }

        @MainActor init(loaded: Bool = true, dir: URL? = nil, seed: UInt64 = 7, language: String = "zh-Hans", defaults: UserDefaults? = nil) {
            self.dir = dir ?? FileManager.default.temporaryDirectory.appendingPathComponent("card42-\(UUID().uuidString)")
            box = Box(loaded ? [.spark] : [])
            let d = defaults ?? UserDefaults(suiteName: "card42-\(UUID().uuidString)")!
            settings = DailySettings(defaults: d)
            let b = box
            readouts = ReadoutCenter(plugins: { b.plugins })
            hooks = PluginHooks(plugins: { b.plugins })
            clock = Clock(); log = Log()
            module = DailyModule(settings: settings, commands: commands, registry: registry, readouts: readouts, hooks: hooks, plugins: { b.plugins },
                                 storeDirectory: self.dir, rng: DailySeededRNG(seed: seed))
            let c = clock, l = log
            module.now = { c.now }
            module.language = { language }
            module.message = { l.messages.append($0) }
            module.copyText = { l.copied.append($0) }
            module.saveNote = { l.notes.append($0); return true }
            module.track = { l.events.append($0) }
            module.calendar = { var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!; return cal }()
            module.install()
        }

        func answer(_ q: String) -> [ProviderRow] {
            for h in registry.hits(for: q, loaded: box.plugins) { if case .rows(let r) = h.answer { return r } }
            return []
        }
    }

    // MARK: A. Readout.placeholderText（唯一碰的底座文件）

    func testReadoutPlaceholderTextProjection() {
        let t = Date()
        XCTAssertEqual(Readout(id: "a", title: "T", value: "两行\n文字", updatedAt: t).placeholderText, "两行 文字", "没填 placeholder 就用 value，换行折成空格")
        XCTAssertEqual(Readout(id: "a", title: "T", value: "v", updatedAt: t, placeholder: "serendipity\u{3000}n. 意外").placeholderText, "serendipity\u{3000}n. 意外", "全角空格保留作分隔")
        XCTAssertEqual(Readout(id: "a", title: "T", value: "v", updatedAt: t, placeholder: "  a \n\n b  ").placeholderText, "a b")
        // 其余四个取值不受影响
        let r = Readout(id: "a", title: "T", value: "值", badge: "B", updatedAt: t, bar: "短")
        XCTAssertEqual(r.menuText, "B · 值"); XCTAssertEqual(r.searchTitle, "值"); XCTAssertEqual(r.barText, "短"); XCTAssertEqual(r.todaySegment, "值")
    }

    // MARK: B. 内容包

    func testBundledPacksLoadWithLicenseAndSize() throws {
        let words = try XCTUnwrap(DailyPack.bundled(.words)), poems = try XCTUnwrap(DailyPack.bundled(.poems))
        XCTAssertGreaterThan(words.entries.count, 250); XCTAssertGreaterThan(poems.entries.count, 200)
        XCTAssertEqual(Set(words.entries.map(\.id)).count, words.entries.count)
        XCTAssertEqual(Set(poems.entries.map(\.id)).count, poems.entries.count)
        for e in words.entries + poems.entries { XCTAssertFalse(e.license.isEmpty); XCTAssertFalse(e.sourceNote.isEmpty); XCTAssertFalse(e.placeholderLine.isEmpty) }
        XCTAssertTrue(words.supports(language: "zh-Hans")); XCTAssertTrue(words.supports(language: "zh-Hant"))
        for l in ["en", "ja", "ko", "de", "fr", "es"] { XCTAssertFalse(words.supports(language: l), l); XCTAssertFalse(poems.supports(language: l), l) }
        let w = try XCTUnwrap(words.entry("w-serendipity"))
        XCTAssertEqual(w.cardTitle, "serendipity\u{3000}/ˌsɛrənˈdɪpɪti/"); XCTAssertEqual(w.cardDetail, "n. 意外发现美好事物的运气")
        XCTAssertEqual(w.bodyLines.count, 2); XCTAssertTrue(w.copyText.contains("Finding this little bookshop"))
        let p = try XCTUnwrap(poems.entries.first { $0.primary.hasPrefix("春眠不觉晓") })
        XCTAssertEqual(p.placeholderLine, "春眠不觉晓，处处闻啼鸟。\u{3000}孟浩然《春晓》")
        let anon = try XCTUnwrap(poems.entries.first { $0.author == "佚名" })
        XCTAssertFalse(anon.credit!.contains("佚名"), "佚名的只写书名")
    }

    func testBadPackIsRejected() {
        XCTAssertNil(DailyPack(source: .words, data: Data("not json".utf8)))
        XCTAssertNil(DailyPack(source: .words, data: Data(#"{"id":"poems","version":1,"locales":["zh-Hans"],"license":"MIT","source":"s","items":[]}"#.utf8)), "id 对不上")
        XCTAssertNil(DailyPack(source: .words, data: Data(#"{"id":"words","version":1,"locales":["zh-Hans"],"license":"MIT","source":"s","items":[{"id":"x","w":"a","zh":""}]}"#.utf8)), "空释义的条目被丢掉，没有条目 = nil")
    }

    func testVerifyScriptPasses() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        try XCTSkipUnless(FileManager.default.fileExists(atPath: root.appendingPathComponent("scripts/verify_daily_pack.py").path), "跑 monorepo 的 scripts/verify_daily_pack.py，公开仓库不带，跳过")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = ["-I", root.appendingPathComponent("scripts/verify_daily_pack.py").path]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        try p.run(); p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0, String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "")
    }

    // MARK: C. 轮换（纯逻辑）

    private func pools(_ words: Int, _ poems: Int) -> [DailySourceID: [String]] {
        [.words: (0..<words).map { "w\($0)" }, .poems: (0..<poems).map { "p\($0)" }]
    }

    func testThousandCalloutsRotationRules() {
        var rng = DailySeededRNG(seed: 42)
        var st = DailyState()
        let pl = pools(30, 20)
        var t = Date(timeIntervalSince1970: 1_800_000_000)
        var seq: [(id: String, source: DailySourceID)] = []
        for _ in 0..<1000 {
            t.addTimeInterval(200)             // 每次呼出都超过 3 分钟，一定换条
            let r = DailyRotation.advance(&st, pools: pl, now: t, using: &rng)!
            seq.append(r)
        }
        // 不连续同源
        for i in 1..<seq.count { XCTAssertNotEqual(seq[i].source, seq[i - 1].source, "第 \(i) 次与上一次同源") }
        // 袋内不重复：每个源的序列按整袋切开，每袋恰好把全部条目各出一次；相邻两袋交界处不连出同一条
        for (src, n) in [(DailySourceID.words, 30), (.poems, 20)] {
            let ids = seq.filter { $0.source == src }.map(\.id)
            XCTAssertGreaterThan(ids.count, n * 2)
            var i = 0
            while i + n <= ids.count {
                XCTAssertEqual(Set(ids[i..<(i + n)]).count, n, "\(src) 第 \(i / n) 袋有重复")
                if i > 0 { XCTAssertNotEqual(ids[i], ids[i - 1], "\(src) 袋与袋交界连出了同一条") }
                i += n
            }
        }
        // 两个源大致各占一半
        XCTAssertEqual(Double(seq.filter { $0.source == .words }.count), 500, accuracy: 2)
    }

    func testStickyWithinThreeMinutesAndForce() {
        var rng = DailySeededRNG(seed: 1)
        var st = DailyState()
        let pl = pools(10, 0)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let a = DailyRotation.advance(&st, pools: pl, now: t0, using: &rng)!
        XCTAssertEqual(DailyRotation.advance(&st, pools: pl, now: t0.addingTimeInterval(10), using: &rng)!.id, a.id)
        XCTAssertEqual(DailyRotation.advance(&st, pools: pl, now: t0.addingTimeInterval(179), using: &rng)!.id, a.id, "3 分钟内重开保持同一条")
        XCTAssertEqual(DailyRotation.advance(&st, pools: pl, now: t0.addingTimeInterval(150), using: &rng)!.id, a.id, "多次重开也不顺延计时：从换条那一刻算")
        let b = DailyRotation.advance(&st, pools: pl, now: t0.addingTimeInterval(181), using: &rng)!
        XCTAssertNotEqual(b.id, a.id, "满 3 分钟换条")
        let c = DailyRotation.advance(&st, pools: pl, now: t0.addingTimeInterval(190), force: true, using: &rng)!
        XCTAssertNotEqual(c.id, b.id, "「换一条」不受 3 分钟限制")
        // 时钟被往回拨：不卡在旧条上
        let d = DailyRotation.advance(&st, pools: pl, now: t0.addingTimeInterval(-500), using: &rng)!
        XCTAssertNotEqual(d.id, c.id)
    }

    func testKnownNeverReturnsAndExhaustion() {
        var rng = DailySeededRNG(seed: 9)
        var st = DailyState()
        let pl = pools(12, 8)
        var t = Date(timeIntervalSince1970: 1_800_000_000)
        let known = ["w3", "w5", "p2", "p7"]
        for k in known { DailyRotation.markKnown(k, &st) }
        for _ in 0..<500 {
            t.addTimeInterval(200)
            let r = DailyRotation.advance(&st, pools: pl, now: t, using: &rng)!
            XCTAssertFalse(known.contains(r.id), "\(r.id) 标了「我会了」却又出现")
        }
        // 当前这一条被标「我会了」：下一次呼出（即使在 3 分钟内）不再是它
        let cur = DailyRotation.advance(&st, pools: pl, now: t.addingTimeInterval(10), using: &rng)!
        DailyRotation.markKnown(cur.id, &st)
        XCTAssertNotEqual(DailyRotation.advance(&st, pools: pl, now: t.addingTimeInterval(20), using: &rng)!.id, cur.id)
        // 一个源全标完 → 不参选；全部标完 → nil
        for i in 0..<8 { DailyRotation.markKnown("p\(i)", &st) }
        for _ in 0..<50 { t.addTimeInterval(200); XCTAssertEqual(DailyRotation.advance(&st, pools: pl, now: t, using: &rng)?.source, .words) }
        for i in 0..<12 { DailyRotation.markKnown("w\(i)", &st) }
        XCTAssertNil(DailyRotation.advance(&st, pools: pl, now: t.addingTimeInterval(500), using: &rng))
        XCTAssertNil(st.current)
    }

    func testSingleSourceAndSourceToggleMidway() {
        var rng = DailySeededRNG(seed: 3)
        var st = DailyState()
        var t = Date(timeIntervalSince1970: 1_800_000_000)
        var ids: [String] = []
        for _ in 0..<20 { t.addTimeInterval(200); ids.append(DailyRotation.advance(&st, pools: pools(10, 0), now: t, using: &rng)!.id) }
        XCTAssertEqual(Set(ids[0..<10]).count, 10); XCTAssertEqual(Set(ids[10..<20]).count, 10)
        XCTAssertNotEqual(ids[9], ids[10])
        // 中途把诗词也勾上：之后两个源交替
        var srcs: [DailySourceID] = []
        for _ in 0..<40 { t.addTimeInterval(200); srcs.append(DailyRotation.advance(&st, pools: pools(10, 10), now: t, using: &rng)!.source) }
        for i in 1..<srcs.count { XCTAssertNotEqual(srcs[i], srcs[i - 1]) }
        // 中途取消诗词：只剩单词
        for _ in 0..<10 { t.addTimeInterval(200); XCTAssertEqual(DailyRotation.advance(&st, pools: pools(10, 0), now: t, using: &rng)!.source, .words) }
    }

    func testStateRoundTripsThroughRecords() {
        var rng = DailySeededRNG(seed: 5)
        var st = DailyState()
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        _ = DailyRotation.advance(&st, pools: pools(10, 10), now: t, using: &rng)
        DailyRotation.markKnown("w1", &st)
        XCTAssertEqual(DailyState(records: st.records), st)
    }

    // MARK: D. 模块：没加载时一个对象都不构造

    func testNothingConstructedWhenPluginNotLoaded() {
        DailyInstances.reset()
        let rig = Rig(loaded: false)
        XCTAssertNil(rig.module.placeholder(now: rig.clock.now), "没加载：占位符不变（nil = 还是「搜索或算一下」）")
        for q in ["单词", "诗词", "每日一点", "word", "poem"] { XCTAssertTrue(rig.answer(q).isEmpty, q) }
        XCTAssertTrue(rig.readouts.readouts(now: rig.clock.now).isEmpty)
        XCTAssertNil(rig.module.localAction("next|any|w-serendipity"))
        XCTAssertEqual(rig.module.knownCount, 0)
        XCTAssertEqual(DailyInstances.count, 0, "内容包、轮换引擎、存储一个都没构造")
        XCTAssertNil(rig.module.engine)
        XCTAssertFalse(FileManager.default.fileExists(atPath: rig.dir.path), "也没有写任何文件")
        let home = PanelHomeModel(entry: EntryModel(EntryInputs(), now: Date()))
        home.dailyPlaceholder = rig.module.placeholder(now: rig.clock.now)
        XCTAssertEqual(home.searchPlaceholder, L("搜索或算一下"))
    }

    func testUnloadingDropsTheEngine() {
        let rig = Rig()
        XCTAssertNotNil(rig.module.placeholder(now: rig.clock.now))
        XCTAssertNotNil(rig.module.engine)
        rig.box.plugins = []
        rig.hooks.start()      // loaded = []（装载时快照）
        rig.box.plugins = [.spark]; rig.hooks.pluginsDidChange()
        rig.box.plugins = []; rig.hooks.pluginsDidChange()
        XCTAssertNil(rig.module.engine, "卸载时放掉内容槽")
        XCTAssertNil(rig.module.placeholder(now: rig.clock.now))
    }

    func testUnsupportedLanguageKeepsDefaultPlaceholder() {
        let rig = Rig(language: "ja")
        XCTAssertNil(rig.module.placeholder(now: rig.clock.now), "界面语言没有内容：不拿填充物凑数")
        XCTAssertTrue(rig.answer("单词").isEmpty)
        XCTAssertFalse(rig.module.hasContentForLanguage)
        XCTAssertTrue(Rig(language: "zh-Hant").module.hasContentForLanguage)
    }

    // MARK: E. 模块：加载后

    func testPlaceholderStickyAndPersistsAcrossRelaunch() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("card42-\(UUID().uuidString)")
        let d = UserDefaults(suiteName: "card42-\(UUID().uuidString)")!
        let a = Rig(dir: dir, defaults: d)
        let p1 = try XCTUnwrap(a.module.placeholder(now: a.clock.now))
        XCTAssertTrue(p1.contains("\u{3000}"), "单词 + 全角空格 + 释义")
        XCTAssertEqual(a.module.placeholder(now: a.clock.now.addingTimeInterval(60)), p1, "3 分钟内重开保持同一条")
        // 重启（新模块读同一份存储）：3 分钟内仍是同一条，之后换条
        let b = Rig(dir: dir, seed: 99, defaults: d)
        XCTAssertEqual(b.module.placeholder(now: a.clock.now.addingTimeInterval(120)), p1)
        let p2 = b.module.placeholder(now: a.clock.now.addingTimeInterval(400))
        XCTAssertNotEqual(p2, p1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("daily.json").path))
        // 默认只勾「每日一词」
        XCTAssertEqual(a.settings.enabledSources, [.words])
        XCTAssertFalse(a.module.readouts.readouts(now: a.clock.now).contains { $0.placeholderText.contains("《") }, "默认源是单词，不出诗句")
    }

    func testPlaceholderIsOneLineAndFits() {
        for lang in ["zh-Hans", "zh-Hant"] {
            Localizer.languageOverride = lang
            let rig = Rig(language: lang)
            rig.settings.setOn(.poems, true)
            var t = rig.clock.now
            for _ in 0..<600 {
                t.addTimeInterval(200)
                let p = rig.module.placeholder(now: t)!
                XCTAssertFalse(p.contains("\n"))
                XCTAssertLessThanOrEqual(DailyFit.width(p, font: .systemFont(ofSize: PanelMetrics.searchFontSize)), DailyFit.placeholderWidth + 0.5, p)
            }
        }
        XCTAssertEqual(DailyFit.fit("short", font: .systemFont(ofSize: 17), maxWidth: 500), "short")
        let long = String(repeating: "很长的一句话", count: 30)
        let cut = DailyFit.fit(long, font: .systemFont(ofSize: 17), maxWidth: 300)
        XCTAssertTrue(cut.hasSuffix("…")); XCTAssertLessThanOrEqual(DailyFit.width(cut, font: .systemFont(ofSize: 17)), 300)
    }

    func testPanelPlaceholderRestoresWhenTyping() {
        let home = PanelHomeModel(entry: EntryModel(EntryInputs(), now: Date()))
        home.dailyPlaceholder = "serendipity\u{3000}n. 意外发现"
        XCTAssertEqual(home.searchPlaceholder, "serendipity\u{3000}n. 意外发现")
        home.query = "a"
        XCTAssertEqual(home.searchPlaceholder, L("搜索或算一下"), "一打字就恢复")
        home.query = ""
        XCTAssertEqual(home.searchPlaceholder, "serendipity\u{3000}n. 意外发现")
    }

    func testCardForWordKeywordHasFourActions() throws {
        let rig = Rig()
        let rows = rig.answer("单词")
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(row.title.contains("/"), "有音标"); XCTAssertFalse(row.detail.isEmpty, "有释义"); XCTAssertEqual(row.extraLines.count, 2, "例句 + 翻译")
        XCTAssertEqual(row.actions.map(\.title), [L("我会了"), L("换一条"), L("复制"), L("收藏进笔记")])
        XCTAssertEqual(row.actions.map(\.commandID), [nil, nil, "daily.copy", "daily.save"])
        XCTAssertEqual(row.commandID, "daily.copy", "回车 = 复制")
        for q in ["單詞", "每日一词", "word"] { XCTAssertEqual(rig.answer(q).first?.title, row.title, q) }
        // 默认没勾诗词，口令「诗词」也照样给一张卡（口令是主动要看）
        let poem = try XCTUnwrap(rig.answer("诗词").first)
        XCTAssertTrue(poem.detail.contains("《")); XCTAssertEqual(poem.actions.count, 4)
        XCTAssertNotEqual(poem.title, row.title)
        XCTAssertNotNil(rig.answer("每日一点").first)
    }

    func testLocalActionsReplaceCardInPlaceAndMarkKnown() throws {
        let rig = Rig()
        _ = rig.module.placeholder(now: rig.clock.now)          // 真实流程里面板呼出时一定先换过条
        let row = try XCTUnwrap(rig.answer("单词").first)
        let id = row.actions[0].payload.components(separatedBy: "|")[2]
        let next = try XCTUnwrap(rig.module.localAction(row.actions[1].payload))
        XCTAssertNotEqual(next.title, row.title, "换一条")
        XCTAssertEqual(next.actions.count, 4)
        let id2 = next.actions[0].payload.components(separatedBy: "|")[2]
        XCTAssertEqual(rig.module.engine?.state.current?.id, id2, "卡上换的那一条同时成为占位符里的当前这一条")
        let after = try XCTUnwrap(rig.module.localAction(next.actions[0].payload))      // 我会了
        XCTAssertTrue(rig.module.engine!.state.known.contains(id2))
        XCTAssertNotEqual(after.title, next.title)
        // 我会了的条目再也不出：连着换 400 次
        for _ in 0..<400 {
            let r = try XCTUnwrap(rig.module.localAction("next|words|x"))
            let rid = r.actions[0].payload.components(separatedBy: "|")[2]
            XCTAssertNotEqual(rid, id2)
        }
        XCTAssertNotEqual(id, "")
        // 遥测：known 一次、next 401 次，shown 按天去重
        XCTAssertEqual(rig.log.events.filter { $0 == .dailyAction(action: "known") }.count, 1)
        XCTAssertEqual(rig.log.events.filter { $0 == .dailyShown(source: "words") }.count, 1, "同一天同一个源只记一次")
        XCTAssertNil(rig.module.localAction("garbage"))
    }

    func testCommandsCopySaveKnownNext() throws {
        let rig = Rig()
        _ = rig.module.placeholder(now: rig.clock.now)
        let cur = try XCTUnwrap(rig.module.engine?.state.current)
        XCTAssertTrue(rig.commands.run(commandID: "daily.copy", via: .home, payload: cur.id))
        XCTAssertEqual(rig.log.copied.count, 1); XCTAssertTrue(rig.log.copied[0].contains("\n"))
        XCTAssertTrue(rig.commands.run(commandID: "daily.save", via: .home, payload: cur.id))
        XCTAssertEqual(rig.log.notes, rig.log.copied)
        // 快捷键入口（没有 payload）：对当前这一条
        XCTAssertTrue(rig.commands.run(commandID: "daily.known", via: .hotkey))
        XCTAssertTrue(rig.module.engine!.state.known.contains(cur.id))
        let now = try XCTUnwrap(rig.module.engine?.state.current)
        XCTAssertNotEqual(now.id, cur.id)
        XCTAssertTrue(rig.commands.run(commandID: "daily.next", via: .hotkey))
        XCTAssertNotEqual(rig.module.engine?.state.current?.id, now.id)
        XCTAssertEqual(rig.log.messages.count, 4)
        XCTAssertEqual(rig.log.events.compactMap { e -> String? in if case .dailyAction(let a) = e { a } else { nil } }, ["copy", "save", "known", "next"])
        for id in ["daily.copy", "daily.save"] { XCTAssertFalse(rig.commands.spec(id)!.canPin, id) }
        for id in ["daily.known", "daily.next"] { XCTAssertTrue(rig.commands.spec(id)!.canPin, id + "（0.42.0 收口：不带参数的动作可以固定）") }
        XCTAssertTrue(rig.commands.spec("daily.next")!.canBind)
        // 插件卸载时命令仍登记着，但没引擎 = 什么也不做
        rig.box.plugins = []
        let copiedBefore = rig.log.copied.count
        rig.commands.run(commandID: "daily.copy", via: .hotkey)
        XCTAssertEqual(rig.log.copied.count, copiedBefore)
    }

    func testHomeModelRunsLocalActionInPlace() throws {
        let rig = Rig()
        var src = PanelSearchSources(now: rig.clock.now, toolContext: ToolContext(enabled: [.spark]))
        src.providers = rig.registry
        let home = PanelHomeModel(entry: EntryModel(EntryInputs(), now: rig.clock.now), sources: src)
        home.onLocalProviderAction = { rig.module.localAction($0) }
        home.query = "单词"
        let before = try XCTUnwrap(home.results.first { !$0.actions.isEmpty })
        let idx = before.id
        home.toggleExpand(row: idx)
        XCTAssertEqual(home.expandedResult, idx)
        home.runExpandedAction(1)             // 换一条
        let after = home.results[idx]
        XCTAssertNotEqual(after.title, before.title, "原地换成新的卡")
        XCTAssertEqual(home.expandedResult, idx, "展开保持，可以连着换")
        XCTAssertNil(home.pinToast)
    }

    func testSettingsSourcesDefaultAndToggle() {
        let d = UserDefaults(suiteName: "card42-\(UUID().uuidString)")!
        let s = DailySettings(defaults: d)
        XCTAssertEqual(s.enabledSources, [.words]); XCTAssertTrue(s.isOn(.words)); XCTAssertFalse(s.isOn(.poems))
        s.setOn(.poems, true); XCTAssertEqual(s.enabledSources, [.words, .poems])
        s.setOn(.words, false); XCTAssertEqual(s.enabledSources, [.poems])
        s.setOn(.poems, false); XCTAssertTrue(s.enabledSources.isEmpty, "全关 = 占位符还原")
        let rig = Rig(); rig.settings.setOn(.words, false)
        XCTAssertNil(rig.module.placeholder(now: rig.clock.now))
    }

    func testClearKnown() {
        let rig = Rig()
        _ = rig.module.placeholder(now: rig.clock.now)
        rig.commands.run(commandID: "daily.known", via: .hotkey)
        XCTAssertEqual(rig.module.knownCount, 1)
        rig.module.clearKnown()
        XCTAssertEqual(rig.module.knownCount, 0)
        XCTAssertEqual(DailyStore(directory: rig.dir).load().known.count, 0, "清空落盘")
    }

    // MARK: F. 遥测白名单

    func testTelemetryWhitelist() {
        XCTAssertEqual(TelemetryEvent.dailyShown(source: "words").name, "daily_shown")
        XCTAssertEqual(TelemetryEvent.dailyShown(source: "words").properties["source"] as? String, "words")
        XCTAssertEqual(TelemetryEvent.dailyShown(source: "serendipity").properties["source"] as? String, "other", "不记内容")
        XCTAssertEqual(TelemetryEvent.dailyAction(action: "save").properties["action"] as? String, "save")
        XCTAssertEqual(TelemetryEvent.dailyAction(action: "春眠不觉晓").properties["action"] as? String, "other")
        XCTAssertEqual(TelemetryEvent.allowedKeys["daily_shown"], ["source"]); XCTAssertEqual(TelemetryEvent.allowedKeys["daily_action"], ["action"])
    }

    // MARK: G. 源码约束与登记

    func testDailyFolderHasNoTimerNetworkOrWindow() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/NextStepKit/Daily")
        let files = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".swift") }
        XCTAssertGreaterThanOrEqual(files.count, 4)
        for f in files {
            let code = try String(contentsOf: root.appendingPathComponent(f), encoding: .utf8).components(separatedBy: "\n")
                .map { $0.components(separatedBy: "//").first ?? "" }.joined(separator: "\n")
            for bad in ["Timer", "URLSession", "NSPanel(", "NSApp.activate", "NSPasteboard.general"] { XCTAssertFalse(code.contains(bad), "\(f) 里不许出现 \(bad)") }
        }
    }

    func testPluginRegistration() {
        XCTAssertEqual(ToolPlugin.spark.category, .dateTime, "与节气、年进度同类")
        XCTAssertFalse(ToolPlugin.developer.contains(.spark))
        XCTAssertEqual(ToolPlugin.spark.tryQuery, L("单词"))
        XCTAssertNotNil(FeatureManifest.all.first { $0.id == "daily-spark" })
        XCTAssertEqual(FeatureManifest.all.first { $0.id == "daily-spark" }?.version, "0.42.0")
        XCTAssertTrue(ToolPluginsModelSupport.registeredSettingsBlock(.spark))
    }
}

/// 设置展开块是否登记（用公开的 registeredIDs）
enum ToolPluginsModelSupport {
    @MainActor static func registeredSettingsBlock(_ p: ToolPlugin) -> Bool { SettingsBlockRegistry.shared.registeredIDs.contains("\(p.rawValue).belowRow") }
}
