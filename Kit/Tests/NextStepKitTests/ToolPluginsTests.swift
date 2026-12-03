import XCTest
@testable import NextStepKit

/// 0.20.0 追加：小工具是用户自己挑的插件，默认全部不加载。覆盖三种状态：未加载（解析器返回空、入口不出现、不联网）、加载后（正常出结果）、关闭后（网络服务不调度）。
@MainActor
final class ToolPluginsTests: XCTestCase {
    func ctx(_ enabled: Set<ToolPlugin>) -> ToolContext {
        let tz = TimeZone(identifier: "Asia/Shanghai")!
        var c = Calendar(identifier: .gregorian); c.timeZone = tz
        return ToolContext(now: c.date(from: DateComponents(year: 2026, month: 10, day: 29, hour: 12))!, timeZone: tz, rates: .bundled, holidays: .bundled, language: "zh-Hans", enabled: enabled)
    }

    /// 每个日常工具各一句
    static let sentences: [ToolPlugin: String] = [
        .fx: "100 美元", .date: "到元旦几天", .mortgage: "房贷 300万 30年 3.5%", .tax: "月薪 30000 到手", .holiday: "国庆放几天", .unit: "5 km 转 mi",
        .timezone: "纽约现在几点", .percent: "200 打8折", .rmb: "大写 12345.67", .timestamp: "1730000000",
    ]

    func withSuite(_ body: (UserDefaults) throws -> Void) rethrows {
        let name = "zapthen.plugins.\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: name)!
        defer { suite.removePersistentDomain(forName: name) }
        try body(suite)
    }

    // MARK: 状态一：未加载

    func testDefaultIsNothingLoaded() {
        withSuite { suite in
            XCTAssertEqual(ToolPluginStore(defaults: suite).enabled, [.packs], "只有「趣味与在线小工具」默认加载（0.53.0）")
            XCTAssertEqual(ToolPluginsModel(store: ToolPluginStore(defaults: suite)).enabled, [.packs])
        }
    }

    func testUnloadedToolSentencesReturnNothing() {
        let none = ctx([])
        for (plugin, s) in Self.sentences {
            XCTAssertNil(ToolParser.parse(s, ctx: none), "\(plugin.rawValue)：没加载，「\(s)」不解析")
            XCTAssertNotNil(ToolParser.parse(s, ctx: ctx([plugin])), "\(plugin.rawValue)：加载后正常出结果")
        }
        // 只加载一个，别的仍然不出
        let onlyFX = ctx([.fx])
        XCTAssertEqual(ToolParser.parse("100 美元", ctx: onlyFX)?.tool, .fx)
        XCTAssertNil(ToolParser.parse("到元旦几天", ctx: onlyFX))
        XCTAssertNil(ToolParser.parse("月薪 30000 到手", ctx: onlyFX))
    }

    func testUnloadedToolsNeverAppearInThePanel() {
        func rows(_ q: String, _ enabled: Set<ToolPlugin>) -> [SearchRow] {
            PanelSearch.run(query: q, sources: PanelSearchSources(runningApps: [RunningAppRef(pid: 100, bundleID: "com.example.chat", name: "微信")], ownPID: 1,
                                                                  portLookup: { _ in [PortProcess(pid: 4000, command: "node", uid: 501)] }, currentUID: 501, toolContext: ctx(enabled)))
        }
        let none: Set<ToolPlugin> = []
        for q in ["100 美元", "到元旦几天", "200 打8折", "大写 12345.67", "汇率", "房贷", "个税", "日期", "倒数日", "时区", "大写", "hl", "fd", "关闭 微信", "端口 3000"] {
            for r in rows(q, none) {
                XCTAssertNotEqual(r.kind, .tool, q); XCTAssertNotEqual(r.kind, .process, q)
                if case .openTool(let t, _) = r.command { XCTAssertTrue(t == nil || t == .calc, "\(q) 不能出现没加载的工具入口") }
                // 也不提示「开启 X 可以…」
                XCTAssertFalse(r.title.contains("开启") || r.detail.contains("开启"), "\(q): \(r.title)")
            }
        }
        // 核心常驻：算式、自由计算、总入口
        XCTAssertEqual(rows("12*3+4", none).first?.kind, .calc)
        XCTAssertTrue(rows("计算器", none).contains { if case .openTool(.calc?, _) = $0.command { true } else { false } })
        XCTAssertTrue(rows("小工具", none).contains { if case .openTool(nil, _) = $0.command { true } else { false } })
        // 加载后出现
        XCTAssertEqual(rows("100 美元", [.fx]).first?.kind, .tool)
        XCTAssertTrue(rows("汇率", [.fx]).contains { if case .openTool(.fx?, _) = $0.command { true } else { false } })
        XCTAssertTrue(rows("关闭 微信", [.kill]).contains { $0.kind == .process })
        XCTAssertFalse(rows("关闭 微信", [.fx]).contains { $0.kind == .process })
    }

    func testDeveloperToolsFollowTheirSwitch() {
        let json = #"{"a":1,"b":[1,2]}"#
        XCTAssertEqual(DevToolDetector.inject(into: [.copy], text: json, enabled: []), [.copy])
        XCTAssertTrue(DevToolDetector.inject(into: [.copy], text: json, enabled: [.json]).contains(.tool(.jsonFormat)))
        XCTAssertFalse(DevToolDetector.inject(into: [.copy], text: json, enabled: [.hash]).contains(.tool(.jsonFormat)))
        XCTAssertFalse(DevToolDetector.inject(into: [.copy], text: "https://example.com", enabled: []).contains(.tool(.qrCode)))
        XCTAssertTrue(DevToolDetector.inject(into: [.copy], text: "https://example.com", enabled: [.qr]).contains(.tool(.qrCode)))
        XCTAssertTrue(DevToolDetector.inject(into: [.copy], text: "1730000000", enabled: [.timestamp]).contains(.tool(.tsToDate)), "时间戳转换同一个开关管小条和面板")
        XCTAssertEqual(PanelModel.withToolsRow([.copy], enabled: []), [.copy], "一个开发者小工具都没加载：不出「开发者小工具…」")
        XCTAssertTrue(PanelModel.withToolsRow([.copy], enabled: [.uuid]).contains(.toolsMore))
        let model = PanelModel(selection: "x", sourceApp: nil, ranking: [.copy])
        model.showMoreTools(enabled: [.uuid, .hash])
        XCTAssertEqual(Set(model.rows.map(\.action)), [.tool(.uuid), .tool(.md5), .tool(.sha256)])
        for k in DevToolKind.allCases { XCTAssertTrue(ToolPlugin.allCases.contains(k.plugin)) }
    }

    // MARK: 状态二：加载 / 卸载

    func testToggleStoresNotifiesAndSurvivesRestart() {
        withSuite { suite in
            let store = ToolPluginStore(defaults: suite)
            let model = ToolPluginsModel(store: store)
            var posted = 0
            let obs = NotificationCenter.default.addObserver(forName: .zapthenToolPluginsDidChange, object: nil, queue: nil) { _ in posted += 1 }
            defer { NotificationCenter.default.removeObserver(obs) }
            var toggles: [String] = []
            model.onToggle = { p, on in toggles.append("\(p.rawValue):\(on)") }
            model.set(.fx, true); model.set(.fx, true); model.set(.json, true)
            XCTAssertEqual(model.enabled, [.packs, .fx, .json])
            XCTAssertEqual(toggles, ["fx:true", "json:true"], "没变化不重复通知")
            XCTAssertEqual(posted, 2)
            XCTAssertEqual(ToolPluginStore(defaults: suite).enabled, [.packs, .fx, .json])
            XCTAssertEqual(ToolPluginsModel(store: ToolPluginStore(defaults: suite)).enabledTools, [.fx, .dev], "加载了任何一种开发者处理，窗口里就有「开发者工具」")
            model.set(.fx, false)
            XCTAssertEqual(ToolPluginStore(defaults: suite).enabled, [.packs, .json])
            XCTAssertNil(UserDefaults.standard.object(forKey: "toolPlugins.shouldNotExist"))
        }
    }

    func testEveryPluginHasCopyAndAliases() {
        for p in ToolPlugin.allCases {
            XCTAssertFalse(p.title.isEmpty); XCTAssertFalse(p.summary.isEmpty); XCTAssertFalse(p.aliases.isEmpty); XCTAssertFalse(p.symbol.isEmpty)
        }
        XCTAssertEqual(ToolPlugin.daily.count, 12)
        XCTAssertEqual(Set(ToolPlugin.daily.compactMap(\.tool)), Set(ToolID.allCases.filter { $0 != .calc && $0 != .dev }))
    }

    func testSettingsSearchFindsEveryToolAndJumpsToTheLibraryRow() {
        for p in ToolPlugin.allCases {
            let item = ZapthenSettingsIndex.items.first { $0.focus == p.rawValue && $0.title == p.title }
            XCTAssertEqual(item?.page, p.ownSettingsPage ?? .tools, p.rawValue); XCTAssertEqual(item?.title, p.title)
        }
        let rows = PanelSearch.run(query: "房贷计算器", sources: PanelSearchSources(toolContext: ctx([])))
        let hit = rows.first { if case .zapthenSettings(_, let f) = $0.command { return f == "mortgage" } else { return false } }
        XCTAssertNotNil(hit, "没加载时搜工具名，能找到设置里那一行")
        XCTAssertEqual(hit?.kind, .zapthenSettings)
        if case .zapthenSettings(let page, _)? = hit?.command { XCTAssertEqual(page, "tools") }
    }

    // MARK: 状态三：关闭后不联网

    struct CountingFetcher: ToolsFetching {
        let counter: Counter
        func data(from url: URL) async throws -> Data { counter.bump(url.absoluteString); throw URLError(.cannotConnectToHost) }
    }
    final class Counter: @unchecked Sendable {
        private let lock = NSLock(); private(set) var urls: [String] = []
        func bump(_ u: String) { lock.lock(); urls.append(u); lock.unlock() }
    }

    func testNoNetworkUnlessMatchingToolIsLoaded() async {
        let counter = Counter()
        let svc = ToolsDataService(directory: nil, fetcher: CountingFetcher(counter: counter))
        XCTAssertFalse(svc.refreshIfDue(enabled: []), "一个小工具都没加载：不调度")
        XCTAssertFalse(svc.refreshIfDue(enabled: [.rmb, .percent, .json, .kill]), "加载的都是离线工具：不调度")
        XCTAssertFalse(svc.refreshIfDue(now: Date(), force: true, enabled: []), "force 也不行")
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertTrue(counter.urls.isEmpty)
        // 加载汇率：只拉汇率
        let done1 = expectation(description: "fx")
        XCTAssertTrue(svc.refreshIfDue(enabled: [.fx], done: { done1.fulfill() }))
        await fulfillment(of: [done1], timeout: 5)
        XCTAssertFalse(counter.urls.isEmpty)
        XCTAssertTrue(counter.urls.allSatisfy { $0.contains("frankfurter") || $0.contains("currency-api") }, "加载汇率不拉节假日：\(counter.urls)")
        // 加载日期计算 / 节假日：拉节假日，不拉汇率
        let counter2 = Counter()
        let svc2 = ToolsDataService(directory: nil, fetcher: CountingFetcher(counter: counter2))
        let done2 = expectation(description: "holiday")
        XCTAssertTrue(svc2.refreshIfDue(enabled: [.holiday], done: { done2.fulfill() }))
        await fulfillment(of: [done2], timeout: 5)
        XCTAssertTrue(counter2.urls.allSatisfy { $0.contains("holiday-cn") }, "\(counter2.urls)")
        // 关掉之后不再调度
        let counter3 = Counter()
        let svc3 = ToolsDataService(directory: nil, fetcher: CountingFetcher(counter: counter3))
        XCTAssertFalse(svc3.refreshIfDue(enabled: []))
        XCTAssertTrue(counter3.urls.isEmpty)
    }

    func testTelemetryToggleEventCarriesOnlyIDAndState() {
        let on = TelemetryEvent.toolToggle(plugin: .mortgage, on: true)
        XCTAssertEqual(on.name, "tool_toggle")
        XCTAssertEqual(on.properties as? [String: String], ["tool": "mortgage", "state": "on"])
        XCTAssertEqual(TelemetryEvent.toolToggle(plugin: .kill, on: false).properties as? [String: String], ["tool": "kill", "state": "off"])
        XCTAssertTrue(Set(on.properties.keys).isSubset(of: TelemetryEvent.allowedKeys["tool_toggle"]!))
    }
}
