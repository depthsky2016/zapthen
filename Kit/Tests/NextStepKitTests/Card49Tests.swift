import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 卡 49：设置视觉统一（首字图标 / 兜底链 / 侧栏与动作映射）+ 小浏览器（地址栏判定、面板口令、首页格子）
@MainActor
final class Card49Tests: XCTestCase {
    private func suite() -> UserDefaults { UserDefaults(suiteName: "c49.\(UUID().uuidString)")! }

    // MARK: 一、首字图标：哈希与首字

    func testMonogramHashKnownValues() {
        XCTAssertEqual(Monogram.fnv1a("a"), 0xE40C292C)
        XCTAssertEqual(Monogram.fnv1a(""), 0x811C9DC5)
        XCTAssertEqual(Monogram.colorIndex("flomo"), 0)
        XCTAssertEqual(Monogram.colorIndex("TradingView"), 3)
        XCTAssertEqual(Monogram.colorIndex("天眼查"), 6)
        XCTAssertEqual(Monogram.colorIndex("即刻"), 6)
        XCTAssertEqual(Monogram.colorIndex("x"), 7)
    }

    func testMonogramNameIsTrimmedAndLowercased() {
        XCTAssertEqual(Monogram.colorIndex("  FLOMO \n"), Monogram.colorIndex("flomo"))
        XCTAssertEqual(Monogram.colorIndex("TradingView"), Monogram.colorIndex("tradingview"))
        for n in ["a", "b", "天气", "Zapthen", "123", "#", "日本語"] { XCTAssertTrue((0..<8).contains(Monogram.colorIndex(n))) }
        XCTAssertEqual(Monogram.palette.count, 8)
    }

    func testMonogramLetter() {
        XCTAssertEqual(Monogram.letter("flomo"), "F")            // 拉丁转大写
        XCTAssertEqual(Monogram.letter("tradingview"), "T")
        XCTAssertEqual(Monogram.letter("天眼查"), "天")           // 汉字原样
        XCTAssertEqual(Monogram.letter("即刻"), "即")
        XCTAssertEqual(Monogram.letter("  3d 打印"), "3")         // 数字
        XCTAssertEqual(Monogram.letter("--- x"), "X")            // 跳过符号
        XCTAssertEqual(Monogram.letter("😀 äpfel"), "Ä")         // 跳过 emoji
        XCTAssertEqual(Monogram.letter("???"), "#")              // 全无用 #
        XCTAssertEqual(Monogram.letter(""), "#")
    }

    // MARK: 二、兜底链顺序

    func testFallbackChainOrder() {
        let has: (String) -> Bool = { $0 == "tool.fx" }
        XCTAssertEqual(IconFallback.resolve(id: "tool.fx", host: "a.com", name: "汇率", has: has), .dedicated("tool.fx"), "专属图标最先")
        XCTAssertEqual(IconFallback.resolve(id: "", host: "tianyancha.com", name: "天眼查", has: has), .site(host: "tianyancha.com", name: "天眼查"), "其次网站图标")
        XCTAssertEqual(IconFallback.resolve(id: "x.none", host: nil, name: "天眼查", has: has), .monogram("天眼查"), "再次首字图标")
        XCTAssertEqual(IconFallback.resolve(id: "", host: "", name: "flomo", has: has), .monogram("flomo"), "空主机名不算网站")
        XCTAssertEqual(IconFallback.resolve(id: "", host: nil, name: nil, has: has), .typeTile, "什么都没有才回落（只在 RowIcon 内部）")
        XCTAssertEqual(IconFallback.resolve(id: "", host: nil, name: "  ", has: has), .typeTile)
    }

    // MARK: 三、专属图标覆盖

    func testSidebarSixPagesHaveDedicatedIcons() {
        for p in ["general", "tools", "selection", "panel", "clipboard", "ai"] { XCTAssertTrue(ZIcon.has(IconCatalog.id(sidebar: p)), p) }
    }

    func testEveryBuiltinActionHasDedicatedIcon() {
        for a in ActionID.builtins + [.pasteHistory, .toolsMore] {
            XCTAssertTrue(ZIcon.has(IconCatalog.id(action: a, custom: nil)), a.rawValue)
        }
        XCTAssertEqual(IconCatalog.id(action: .tool(.jsonFormat), custom: nil), "action.toolsMore")
        let c = CustomAction(name: "天眼查", symbol: "link", urlTemplate: "https://www.tianyancha.com/search?key={text}")
        XCTAssertEqual(IconCatalog.id(action: c.actionID, custom: c), "", "自定义动作没有专属图标，走网站图标 → 首字")
    }

    func testSearchFixedRowsMapToDedicatedIcons() {
        func row(_ c: SearchCommand) -> SearchRow { SearchRow(id: 0, kind: .fallback, command: c, title: "t", detail: "", symbol: "x", iconPath: nil, score: 1, digit: nil) }
        let cmds: [SearchCommand] = [.fallbackNote(query: "a"), .fallbackTodo(query: "a"), .fallbackSearch(query: "a"), .fallbackAsk(query: "a"), .fallbackFlomo(query: "a"),
                                     .zapthenSettings(page: "tools"), .openLibrary, .webOpen(url: "https://a.com", builtin: true)]
        for c in cmds {
            let id = try? XCTUnwrap(row(c).iconID)
            XCTAssertTrue(id.map(ZIcon.has) ?? false, "\(c)")
        }
        XCTAssertEqual(row(.fallbackSearch(query: "a")).iconID, "searchrow.search")
        XCTAssertEqual(row(.fallbackFlomo(query: "a")).iconID, "searchrow.flomo")
    }

    func testTemplateHostForCustomActionIcons() {
        XCTAssertEqual(IconCatalog.host(ofTemplate: "https://www.tianyancha.com/search?key={text}"), "www.tianyancha.com")
        XCTAssertEqual(IconCatalog.host(ofTemplate: "http://Example.COM/a"), "example.com")
        XCTAssertEqual(IconCatalog.host(ofTemplate: "https://{param:host}/x"), nil)
        XCTAssertEqual(IconCatalog.host(ofTemplate: "obsidian://open?vault={param:vault}"), nil)
        XCTAssertEqual(IconCatalog.host(ofTemplate: "https://localhost/x"), nil, "没有点的主机名不取图标")
    }

    func testPinnedFeatureIconsAndMiniTile() {
        XCTAssertEqual(PinnedFeature.iconID(for: WebPanelModule.miniCommandID), "new.browser")
        XCTAssertTrue(ZIcon.has(PinnedFeature.iconID(for: ShortcutID.clip)))
        XCTAssertEqual(PinnedFeature.iconID(for: "no.such.command"), "")
        XCTAssertTrue(PinnedEntry(kind: .feature, name: "小浏览器", value: WebPanelModule.miniCommandID).isLocalOnly)
    }

    // MARK: 四、地址栏输入判定

    func testAddressInputURLs() {
        func url(_ s: String) -> String? { if case .url(let u) = AddressInput.classify(s) { return u.absoluteString }; return nil }
        XCTAssertEqual(url("example.com"), "https://example.com")
        XCTAssertEqual(url("https://example.com/a?b=1"), "https://example.com/a?b=1")
        XCTAssertEqual(url("http://example.com"), "https://example.com", "明文 http 升级成 https")
        XCTAssertEqual(url("  www.baidu.com/s?wd=天气  ")?.hasPrefix("https://www.baidu.com/s?wd="), true)
        XCTAssertEqual(url("sub.example.co.uk:8080/x"), "https://sub.example.co.uk:8080/x")
        XCTAssertEqual(url("192.168.1.1"), "https://192.168.1.1")
        XCTAssertEqual(url("github.com/apple/swift"), "https://github.com/apple/swift")
        XCTAssertNotNil(url("天气.com"))
    }

    func testAddressInputSearches() {
        func search(_ s: String) -> String? { if case .search(let q) = AddressInput.classify(s) { return q }; return nil }
        XCTAssertEqual(search("天气"), "天气")
        XCTAssertEqual(search("北京 天气"), "北京 天气", "含空格一定是搜索")
        XCTAssertEqual(search("example"), "example", "没有点")
        XCTAssertEqual(search("3.14"), "3.14", "顶级域不是字母")
        XCTAssertEqual(search("v1.2"), "v1.2")
        XCTAssertEqual(search("a.b"), "a.b", "顶级域只有一个字母")
        XCTAssertEqual(search("javascript:alert(1)"), "javascript:alert(1)")
        XCTAssertEqual(search("file:///etc/hosts"), "file:///etc/hosts")
        XCTAssertEqual(search("e.g."), "e.g.")
        XCTAssertEqual(search("-a.com"), "-a.com")
        XCTAssertEqual(AddressInput.classify("   "), .empty)
    }

    func testAddressDestinationUsesSearchEngine() {
        let u = AddressInput.destination("天气", engine: .bing)?.absoluteString ?? ""
        XCTAssertTrue(u.hasPrefix("https://www.bing.com/search?q="), u)
        XCTAssertTrue((AddressInput.destination("天气", engine: .kagi)?.absoluteString ?? "").hasPrefix("https://kagi.com/search"))
        XCTAssertEqual(AddressInput.destination("example.com", engine: .google)?.absoluteString, "https://example.com")
        XCTAssertNil(AddressInput.destination("", engine: .google))
        // 默认搜索引擎取用户在设置里选的那份
        let d = suite()
        SearchEngine.set(.duckduckgo, d)
        XCTAssertEqual(SearchEngine.current(d), .duckduckgo)
    }

    // MARK: 五、面板：网址 / `w 关键词`

    func testPanelQueryParse() {
        XCTAssertEqual(MiniBrowserQuery.parse("example.com"), .url(URL(string: "https://example.com")!))
        XCTAssertEqual(MiniBrowserQuery.parse("w 天气"), .search("天气"))
        XCTAssertEqual(MiniBrowserQuery.parse("W 北京 天气"), .search("北京 天气"))
        XCTAssertEqual(MiniBrowserQuery.parse("w　天气"), .search("天气"), "全角空格")
        XCTAssertEqual(MiniBrowserQuery.parse("w example.com"), .url(URL(string: "https://example.com")!))
        XCTAssertNil(MiniBrowserQuery.parse("w"), "光有 w 不出")
        XCTAssertNil(MiniBrowserQuery.parse("w "))
        XCTAssertNil(MiniBrowserQuery.parse("天气"), "不带 w 的普通词不出")
        XCTAssertNil(MiniBrowserQuery.parse("weather"), "w 开头的单词不是前缀")
        XCTAssertNil(MiniBrowserQuery.parse("3.14"))
        XCTAssertEqual(MiniBrowserQuery.detail(.url(URL(string: "https://example.com/a/b")!)), "example.com/a/b")
    }

    func testMiniProviderRowAndCommand() {
        let reg = PanelProviderRegistry()
        WebPanelModule.registerMiniProvider(manager: WebSiteManager(directory: FileManager.default.temporaryDirectory.appendingPathComponent("c49-\(UUID().uuidString)")), providers: reg)
        let hits = reg.hits(for: "example.com", loaded: [.web])
        XCTAssertEqual(hits.count, 1)
        let none = reg.hits(for: "天气", loaded: [.web])
        XCTAssertTrue(none.isEmpty)
        XCTAssertTrue(reg.hits(for: "w 天气", loaded: [.web]).count == 1)
        XCTAssertTrue(reg.hits(for: "example.com", loaded: []).isEmpty, "网站面板没加载就不出")
    }

    // MARK: 六、最近打开

    func testRecentsLimitDedupeAndHttpsOnly() {
        let r = MiniBrowserRecents(defaults: suite())
        for i in 1...7 { r.add(URL(string: "https://e\(i).com/")!) }
        XCTAssertEqual(r.load().count, 5)
        XCTAssertEqual(r.load().first, "https://e7.com/")
        r.add(URL(string: "https://e5.com/")!)
        XCTAssertEqual(r.load().first, "https://e5.com/", "再打开一次挪到最前")
        XCTAssertEqual(Set(r.load()).count, 5, "不重复")
        r.add(URL(string: "http://plain.com")!)
        XCTAssertFalse(r.load().contains("http://plain.com"))
        r.clear()
        XCTAssertTrue(r.load().isEmpty)
    }

    // MARK: 七、首页「小浏览器」格

    func testMiniTileSeededOnceForNewUser() {
        let d = suite()
        let pinned = PinnedEntryStore(defaults: d)
        pinned.add(PinnedEntry(kind: .app, name: "备忘录", value: "com.apple.Notes"))
        XCTAssertTrue(WebPanelModule.seedMiniTile(pinned: pinned, defaults: d))
        XCTAssertEqual(pinned.loadAll().map(\.name), ["备忘录", "小浏览器"])
        XCTAssertEqual(pinned.loadAll().last?.value, WebPanelModule.miniCommandID)
        XCTAssertFalse(WebPanelModule.seedMiniTile(pinned: pinned, defaults: d), "只放一次")
        PinService(store: pinned).unpin(id: pinned.loadAll().first { $0.value == WebPanelModule.miniCommandID }!.id)   // 卡 53：用户移走走用户路径（记移除记号）
        XCTAssertFalse(WebPanelModule.seedMiniTile(pinned: pinned, defaults: d), "用户移走后不再放回")
        XCTAssertEqual(pinned.loadAll().map(\.name), ["备忘录"])
    }

    func testMiniTileRenamesOldWebsiteTileWithoutDuplicates() {
        let d = suite()
        let pinned = PinnedEntryStore(defaults: d)
        pinned.add(PinnedEntry(kind: .app, name: "备忘录", value: "com.apple.Notes"))
        XCTAssertTrue(WebPanelModule.seedEntryTile(pinned: pinned, defaults: d), "0.43 放了「网站」格")
        pinned.add(PinnedEntry(kind: .app, name: "访达", value: "com.apple.finder"))
        let oldID = pinned.loadAll()[1].id
        XCTAssertTrue(WebPanelModule.seedMiniTile(pinned: pinned, defaults: d))
        let all = pinned.loadAll()
        XCTAssertEqual(all.map(\.name), ["备忘录", "小浏览器", "访达"], "原地改名，位置不动")
        XCTAssertEqual(all[1].value, WebPanelModule.miniCommandID)
        XCTAssertEqual(all[1].id, oldID)
        XCTAssertEqual(all.filter { $0.kind == .feature }.count, 1, "不出现两格")
        XCTAssertFalse(WebPanelModule.seedMiniTile(pinned: pinned, defaults: d))
        XCTAssertEqual(pinned.loadAll().filter { $0.kind == .feature }.count, 1)
    }

    func testMiniTileNotAddedBackForUserWhoRemovedWebsiteTile() {
        let d = suite()
        let pinned = PinnedEntryStore(defaults: d)
        d.set(true, forKey: WebPanelModule.tileSeededKey)          // 0.43 已经放过，用户后来移走了
        XCTAssertFalse(WebPanelModule.seedMiniTile(pinned: pinned, defaults: d))
        XCTAssertTrue(pinned.loadAll().isEmpty)
    }

    func testHomeGridShowsMiniTileWithDedicatedIcon() {
        let e = PinnedEntry(kind: .feature, name: "小浏览器", value: WebPanelModule.miniCommandID)
        let items = HomeGrid.build(pinned: [e], chips: [])
        XCTAssertTrue(items.isEmpty || items.first?.iconID == "new.browser")
        XCTAssertEqual(HomeGridItem(source: .pinned(e)).iconID, "new.browser")
        let url = PinnedEntry(kind: .url, name: "某站", value: "https://www.example.com/x")
        XCTAssertEqual(HomeGridItem(source: .pinned(url)).iconHost, "www.example.com")
    }
}
