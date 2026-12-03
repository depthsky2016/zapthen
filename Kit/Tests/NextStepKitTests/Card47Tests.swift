import XCTest
@testable import NextStepKit
import ItemsCore

/// 卡 47（0.45.0）：行身份（类型 / 来源 / 密钥）、密钥识别与遮盖、三处同遮、类型色对比度、能力地图。
@MainActor
final class Card47Tests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    override func setUp() { Localizer.languageOverride = "zh-Hans" }
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    // MARK: RowIdentity

    func testIdentityKindAndSourceForEachType() {
        XCTAssertEqual(RowIdentity.make(.web, source: RowIdentity.webSource(browserName: "Microsoft Edge", recent: false)).source, "Edge 当前页")
        XCTAssertEqual(RowIdentity.webSource(browserName: nil, recent: false), "当前页")
        XCTAssertEqual(RowIdentity.webSource(browserName: "Safari", recent: true), "Safari 刚才看的页")
        XCTAssertEqual(RowIdentity.make(.clipboard).source, "刚复制")
        XCTAssertEqual(RowIdentity.make(.selection).source, "选中的文字")
        XCTAssertEqual(RowIdentity.make(.note, source: RowIdentity.noteSource(excerpt: false)).source, "你的笔记")
        XCTAssertEqual(RowIdentity.noteSource(excerpt: true), "你的摘录")
        XCTAssertEqual(RowIdentity.healthSource(glyph: "drop.fill"), "喝水提醒")
        XCTAssertEqual(RowIdentity.healthSource(glyph: "figure.walk"), "久坐提醒")
        XCTAssertEqual(RowIdentity.make(.calc).source, "算过")
        XCTAssertEqual(RowIdentity.make(.favorite).source, "收藏")
        XCTAssertEqual(RowIdentity.make(.file).source, "访达里选中的")
        XCTAssertEqual(RowIdentity.make(.tool(.network)).source, ToolCategory.network.title)
        XCTAssertEqual(RowIdentity.make(.note, source: "x").detail(time: "23 小时前"), "x · 23 小时前")
        XCTAssertEqual(RowIdentity.make(.clipboard).detail(time: nil), "刚复制")
    }

    func testSecretRowOverridesSourceAndSymbol() {
        let id = RowIdentity.make(.note, text: "sk-5de0aa11bb22cc33dd44ee55ff66227a")
        XCTAssertTrue(id.secret)
        XCTAssertEqual(id.source, "像是密钥，已遮住")
        XCTAssertEqual(id.symbol(default: "note.text"), "lock.fill")
        XCTAssertEqual(id.detail(time: "1 天前"), "像是密钥，已遮住 · 1 天前")
        XCTAssertEqual(RowIdentity.make(.note, text: "今天这个天气怎么样").symbol(default: "note.text"), "note.text")
    }

    // MARK: 密钥识别

    func testSecretPositives() {
        let yes = ["sk-5de0aa11bb22cc33dd44ee55ff66227a", "ghp_abcdefghijklmnopqrstuvwxyz0123456789", "AKIAIOSFODNN7EXAMPLE",
                   "xoxb-123456789012-abcdefghijkl", "0123456789abcdef0123456789abcdef", "github_pat_11ABCDEFG0abcdefghijklmnop",
                   "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abc123SIGN", "Zm9vYmFyMTIzNDU2Nzg5MEFCQ0RFRkdISUpLTE1O",
                   "password: hunter2hunter2", "api_key=abcDEF123456"]
        for t in yes { XCTAssertTrue(SecretMask.looksSecret(t), "应识别为密钥：\(t)") }
        XCTAssertGreaterThanOrEqual(yes.count, 8)
    }

    func testSecretNegatives() {
        let no = ["https://example.com/a/very/long/path/with-many-segments?token_ok=1", "550e8400-e29b-41d4-a716-446655440000",
                  "internationalization-and-localization-of-software", "今天这个天气怎么样", "sk-learn is a Python library",
                  "The quick brown fox jumps over the lazy dog again and again", "hello world", "2026-10-31", "supercalifragilisticexpialidocious",
                  "https://github.com/sk-5de0aa11bb22cc33dd44ee55ff66227a", "", "    "]
        for t in no { XCTAssertFalse(SecretMask.looksSecret(t), "不该识别为密钥：\(t)") }
        XCTAssertGreaterThanOrEqual(no.count, 8)
    }

    func testMaskedShape() {
        XCTAssertEqual(SecretMask.masked("sk-5de0aa11bb22cc33dd44ee55ff66227a"), "sk-5de…227a")
        XCTAssertEqual(SecretMask.masked("password: hunter2hunter2hunter2"), "password: hunter…ter2")
        XCTAssertFalse(SecretMask.masked("sk-5de0aa11bb22cc33dd44ee55ff66227a").contains("aa11bb22"))
        XCTAssertEqual(SecretMask.display("普通一句话"), "普通一句话")
    }

    // MARK: 三处同遮：首页 / 搜索 / 粘贴列表

    func testSameSecretMaskedOnHomeSearchAndClipList() throws {
        let secret = "sk-5de0aa11bb22cc33dd44ee55ff66227a"
        let masked = SecretMask.masked(secret)
        // 首页：最近笔记
        var inputs = EntryInputs(pinned: [])
        inputs.recentNotes = [ItemRecord(id: "n1", kind: .note, text: secret, created: now.addingTimeInterval(-86_400))]
        let home = EntryModel(inputs, now: now).lines.first { $0.kind == .note }
        XCTAssertEqual(home?.title, masked)
        XCTAssertEqual(home?.secret, true)
        XCTAssertEqual(home?.symbol, "lock.fill")
        XCTAssertTrue(home?.detailText.hasPrefix("像是密钥，已遮住 · ") ?? false)
        XCTAssertEqual(home?.actions.first.map { if case .openNote(let id) = $0.command { id } else { "" } }, "n1", "回车仍然打开原笔记")
        // 搜索：笔记命中
        var src = PanelSearchSources(now: now)
        src.notes = [ItemRecord(id: "n1", kind: .note, text: secret, created: now)]
        let rows = PanelSearch.run(query: "sk-5de0", sources: src)
        let note = rows.first { $0.kind == .note }
        XCTAssertEqual(note?.title, masked)
        XCTAssertEqual(note?.secretMasked, true)
        XCTAssertFalse(rows.contains { $0.title.contains("aa11bb22") })
        // 粘贴列表：历史条目
        let list = ClipListModel(historyEnabled: true, currentPreview: nil, clips: [ClipItem(id: 1, text: secret, app: nil, timestamp: now, useCount: 0)], now: now)
        let h = list.rows.first { if case .history = $0.kind { true } else { false } }
        XCTAssertEqual(h?.title, masked)
        XCTAssertEqual(h.flatMap { list.texts[$0.id] }, secret, "粘贴仍拿原文")
    }

    func testHomeClipboardSecretIsMaskedButActionKept() {
        let secret = "ghp_abcdefghijklmnopqrstuvwxyz0123456789"
        var inputs = EntryInputs(pinned: [])
        inputs.clipboard = .init(text: secret, changedAt: now)
        inputs.clipActions = [.copy]
        let line = EntryModel(inputs, now: now).lines.first { $0.kind == .clipboard }
        XCTAssertEqual(line?.secret, true)
        XCTAssertFalse(line?.title.contains("abcdefghijklmnopqrst") ?? true)
    }

    // MARK: 首页版面

    func testHeadersAndSourcesOnHome() {
        var inputs = EntryInputs(pinned: [])
        inputs.clipboard = .init(text: "一句话", changedAt: now.addingTimeInterval(-120))
        inputs.clipActions = [.copy, .flomo]
        inputs.page = EntryPage(target: .web(url: "https://example.com", title: "示例"), source: .current, app: "com.microsoft.edgemac")
        inputs.installedBrowsers = BrowserCatalog.all
        inputs.recentNotes = [ItemRecord(id: "n", kind: .note, text: "笔记正文", created: now.addingTimeInterval(-3600))]
        let m = EntryModel(inputs, now: now)
        XCTAssertEqual(HomeLayout.headers(m.lines).map(\.label), ["此刻", "最近"])
        let web = m.lines.first { $0.kind == .web }
        XCTAssertEqual(web?.source, "Edge 当前页")
        XCTAssertEqual(web?.badgeAppID, "com.microsoft.edgemac")
        XCTAssertEqual(m.lines.first { $0.kind == .clipboard }?.source, "刚复制")
        XCTAssertTrue(m.lines.first { $0.kind == .clipboard }?.detailText.hasPrefix("刚复制 · ") ?? false)
        XCTAssertEqual(m.lines.first { $0.kind == .note }?.source, "你的笔记")
        XCTAssertLessThanOrEqual(m.lines.count, HomeLayout.lineLimit)
        XCTAssertLessThanOrEqual(HomeLayout.headers(m.lines).count, 2)
        XCTAssertGreaterThan(m.lines.first { $0.kind == .clipboard }?.moreCount ?? 0, 0, "默认动作旁边提示还有别的")
    }

    func testHealthGlyphFollowsContent() {
        var h = HealthSnapshot(); h.waterEnabled = true
        XCTAssertEqual(HealthGlyph.symbol(h), "drop.fill")
        var sit = HealthSnapshot(); sit.sitEnabled = true
        XCTAssertEqual(HealthGlyph.symbol(sit), "figure.walk")
        var both = HealthSnapshot(); both.waterEnabled = true; both.sitEnabled = true; both.nextKind = .sit
        XCTAssertEqual(HealthGlyph.symbol(both), "figure.walk", "多种提醒：下一次要提醒的那一种")
        var inputs = EntryInputs(pinned: [])
        var line = HealthHomeLine(text: "今天 1 / 8 杯 · 下一次 15:15", paused: false, hasWater: true)
        line.glyph = "drop.fill"
        inputs.healthLine = line
        let l = EntryModel(inputs, now: now).lines.first { $0.kind == .health }
        XCTAssertEqual(l?.symbol, "drop.fill")
        XCTAssertEqual(l?.source, "喝水提醒")
    }

    // MARK: 类型色对比度

    func testTypeColorsContrastWithWhiteSymbol() {
        var kinds: [RowKind] = [.clipboard, .selection, .note, .health, .calc, .favorite]
        kinds += ToolCategory.allCases.map { .tool($0) }
        for k in kinds {
            for dark in [false, true] {
                let r = k.color(dark: dark).contrastWithWhite
                XCTAssertGreaterThanOrEqual(r, 4.5, "\(k) \(dark ? "深" : "浅") 白字对比 \(r)")
            }
        }
        XCTAssertGreaterThanOrEqual(kinds.count, 4)
    }

    func testSameKindSameColorEverywhere() {
        XCTAssertEqual(RowKind.note.color(dark: false), RowKind.note.color(dark: false))
        XCTAssertEqual(RowKind.tool(.calc).lightColor, RowKind.calc.lightColor, "算过的结果与计算类小工具同为紫")
        XCTAssertEqual(RowKind.tool(.resident).lightColor, RowKind.health.lightColor)
        XCTAssertFalse(RowKind.web.hasTypeColor)
        XCTAssertFalse(RowKind.file.hasTypeColor)
    }

    // MARK: 能力地图

    func testReachCountsAndSuggestions() {
        let uses: [ToolPlugin: Int] = [.fx: 12, .date: 1]
        let reach = ToolReach.build(enabled: [.fx, .date, .timer], uses: uses, misses: [.network: 2, .fx: 5])
        XCTAssertEqual(reach.total, ToolPlugin.allCases.count)
        XCTAssertEqual(reach.used, 2)
        XCTAssertEqual(reach.categories.first { $0.category == .calc }?.used, 1)
        XCTAssertEqual(reach.categories.reduce(0) { $0 + $1.total }, reach.total)
        XCTAssertEqual(reach.suggestions.map(\.plugin), [.network], "只推没开启、且真的搜过没结果的")
        XCTAssertEqual(reach.suggestions.first?.text, "你搜过\(ToolPlugin.network.category.title)类的内容，打开「\(ToolPlugin.network.title)」就能直接用", "说明按命中的类别说，不带原词")
        XCTAssertTrue(ToolReach.build(enabled: [], uses: [:], misses: [:]).suggestions.isEmpty, "没有信号不硬推")
    }

    func testReachOrderingAndStatusAndPlaceholder() {
        let list: [ToolPlugin] = [.fx, .mortgage, .tax]
        XCTAssertEqual(ToolReach.ordered(list, enabled: [.fx, .tax], uses: [.fx: 3]), [.tax, .fx, .mortgage], "开着没用过的排最前")
        XCTAssertEqual(ToolReach.statusText(uses: 0), "还没用过")
        XCTAssertEqual(ToolReach.statusText(uses: 12), "用过 12 次")
        XCTAssertNotNil(ToolReach.placeholderTry(enabled: [.network], uses: [:], pick: 7))
        XCTAssertNil(ToolReach.placeholderTry(enabled: [.network], uses: [.network: 1], pick: 7), "全用过：回到固定文字")
    }

    func testLedgersRecordLocally() {
        let d = UserDefaults(suiteName: "card47-\(UUID().uuidString)")!
        let u = ToolUseLedger(defaults: d)
        u.record(.fx); u.record(.fx)
        XCTAssertEqual(u.counts()[.fx], 2)
        XCTAssertEqual(ToolUseLedger.plugin(for: .toolUse(tool: .fx, via: .panel, mode: .nl)), .fx)
        XCTAssertEqual(ToolUseLedger.plugin(for: .quoteQuery), .quotes)
        XCTAssertEqual(ToolMissLedger.plugin(matching: "ip", enabled: []), .network)
        XCTAssertNil(ToolMissLedger.plugin(matching: "ip", enabled: [.network]))
        XCTAssertNil(ToolMissLedger.plugin(matching: "今天天气", enabled: []))
    }

    func testPlaceholderUsesTryHint() {
        let home = PanelHomeModel(entry: EntryModel(EntryInputs(pinned: []), now: now), chips: [], sources: PanelSearchSources(now: now))
        XCTAssertEqual(home.searchPlaceholder, "搜索或算一下")
        home.tryHint = "ip"
        XCTAssertEqual(home.searchPlaceholder, "搜索或算一下　试试：ip")
        home.query = "a"
        XCTAssertEqual(home.searchPlaceholder, "搜索或算一下")
    }
}
