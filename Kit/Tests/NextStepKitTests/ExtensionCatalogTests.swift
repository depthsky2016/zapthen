import XCTest
import AppKit
@testable import NextStepKit

@MainActor
final class ExtensionCatalogTests: XCTestCase {
    private func tmp() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("nextstep-ext-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private func json(_ s: String) -> Data { Data(s.utf8) }
    private func model() -> ActionsSettingsModel {
        ActionsSettingsModel(store: ActionConfigStore(url: tmp().appendingPathComponent("actions.json")))
    }

    /// 内置清单允许的 App 协议（与 scripts/extract_extensions.py 的 APP_SCHEMES 保持一致，ParamsAndSchemesTests 对照）
    static let appSchemes: Set<String> = ["obsidian", "bear", "drafts", "ia-writer", "cubox", "shortcuts", "things", "omnifocus", "x-fantastical3", "dict", "maps"]

    // MARK: 内置清单本身必须合格

    func testBuiltinCatalogIsValid() {
        let items = ExtensionCatalog.builtin.items
        XCTAssertGreaterThanOrEqual(items.count, 20)
        XCTAssertEqual(Set(items.map(\.id)).count, items.count, "id 不重复")
        for p in items {
            XCTAssertNil(p.validationError, "\(p.id) 模板不合格：\(p.validationError ?? "")")
            XCTAssertNotNil(NSImage(systemSymbolName: p.symbol, accessibilityDescription: nil), "\(p.id) 的图标 \(p.symbol) 不存在")
            XCTAssertTrue(ExtensionCatalog.categoryOrder.contains(p.category), "\(p.id) 的分类 \(p.category) 不在展示顺序里")
            if p.urlTemplate.contains("://") {
                let scheme = p.urlTemplate.components(separatedBy: "://").first ?? ""
                XCTAssertTrue(scheme == "https" || Self.appSchemes.contains(scheme), "\(p.id) 应走 https 或登记过的 App 协议，实际是 \(scheme)")
            } else {
                let scheme = p.urlTemplate.components(separatedBy: ":").first ?? ""
                XCTAssertTrue(URLTemplate.opaqueSchemes.contains(scheme), "\(p.id) 不带 // 的写法只能是 mailto: 等白名单，实际是 \(scheme)")
            }
        }
        XCTAssertGreaterThanOrEqual(items.count, 120, "扩展库补全后至少 120 项")
        XCTAssertLessThanOrEqual(ExtensionCatalog.builtin.featuredItems.count, 12, "热门不超过 12 项")
        XCTAssertEqual(ExtensionCatalog.categoryOrder.count, 11)
        for c in ExtensionCatalog.categoryOrder {
            XCTAssertTrue(items.contains { $0.category == c }, "分类 \(c) 是空的")
        }
        for id in ["tianyancha", "qcc", "aiqicha", "perplexity", "baidu", "zhihu", "xiaohongshu", "bilibili", "github", "obsidian-inbox", "shortcuts-notes"] {
            XCTAssertTrue(items.contains { $0.id == id }, "缺少 \(id)")
        }
    }

    func testBuiltinTianyanchaExpandsToSearchURL() {
        let p = ExtensionCatalog.builtin.items.first { $0.id == "tianyancha" }!
        let url = URLTemplate.expand(p.urlTemplate, text: "小米 科技&x", pageURL: nil)!
        XCTAssertEqual(url.absoluteString, "https://www.tianyancha.com/search?key=%E5%B0%8F%E7%B1%B3%20%E7%A7%91%E6%8A%80%26x")
    }

    // MARK: 解码容错

    func testDecodeDropsBadItemsKeepsGoodOnes() {
        let c = ExtensionCatalog.decode(json("""
        {"version":1,"updated":"2026-11-01","items":[
          {"id":"a","name":"A","urlTemplate":"https://a.example/s?q={text}"},
          {"id":"b","name":"缺模板"},
          {"id":"c","name":"没有占位符","urlTemplate":"https://c.example/"},
          {"id":"d","name":"脚本","urlTemplate":"javascript://x/{text}"},
          {"id":"a","name":"重复 id","urlTemplate":"https://dup.example/?q={text}"},
          {"id":"e","name":"E","urlTemplate":"https://e.example/?q={text}","category":"新分类","extra":"未知字段"}
        ]}
        """))
        XCTAssertEqual(c?.items.map(\.id), ["a", "e"])
        XCTAssertEqual(c?.items.first?.category, "其他", "缺分类用默认")
        XCTAssertEqual(c?.items.first?.symbol, "link")
    }

    func testDecodeRejectsBrokenOrNewerVersion() {
        XCTAssertNil(ExtensionCatalog.decode(json("not json")))
        XCTAssertNil(ExtensionCatalog.decode(json(#"{"items":[]}"#)), "没有 version")
        XCTAssertNil(ExtensionCatalog.decode(json(#"{"version":99,"items":[]}"#)), "版本比本机认识的新")
        XCTAssertNil(ExtensionCatalog.decode(json(#"{"version":1}"#)), "没有 items")
    }

    // MARK: 合并与分组

    func testMergeRemoteOverridesSameIDAndAppendsNew() {
        let remote = ExtensionCatalog(updated: "2026-12-01", items: [
            ExtensionPreset(id: "baidu", name: "百度（新）", urlTemplate: "https://www.baidu.com/s?wd={text}&new=1", category: "搜一下"),
            ExtensionPreset(id: "brand-new", name: "新站", urlTemplate: "https://new.example/?q={text}", category: "新分类"),
        ])
        let m = ExtensionCatalog.merged(builtin: .builtin, remote: remote)
        XCTAssertEqual(m.items.first { $0.id == "baidu" }?.name, "百度（新）")
        XCTAssertEqual(m.items.firstIndex { $0.id == "baidu" }, ExtensionCatalog.builtin.items.firstIndex { $0.id == "baidu" }, "原位替换")
        XCTAssertEqual(m.items.last?.id, "brand-new")
        XCTAssertEqual(m.items.count, ExtensionCatalog.builtin.items.count + 1, "远程不能删内置项")
        XCTAssertEqual(m.grouped.last?.category, "新分类", "未知分类排在已知分类之后")
        XCTAssertEqual(ExtensionCatalog.merged(builtin: .builtin, remote: nil), .builtin)
    }

    // MARK: 一键添加

    func testAddIsIdempotentAndAppendsAtEnd() {
        let m = model()
        let p = ExtensionCatalog.builtin.items.first { $0.id == "tianyancha" }!
        XCTAssertFalse(m.isAdded(p))
        XCTAssertTrue(m.add(p))
        XCTAssertTrue(m.isAdded(p))
        XCTAssertFalse(m.add(p), "已添加的不重复")
        XCTAssertEqual(m.config.custom.count, 1)
        XCTAssertEqual(m.config.custom[0].presetID, "tianyancha")
        XCTAssertNil(m.config.custom[0].validationError, "生成的自定义动作可用")
        XCTAssertEqual(m.actions.last?.rawValue, m.config.custom[0].id, "排在末尾")
        // 可以像别的动作一样隐藏
        m.setHidden(m.config.custom[0].actionID, true)
        XCTAssertTrue(m.config.isHidden(m.config.custom[0].actionID))
    }

    func testHandTypedSameTemplateCountsAsAdded() {
        let m = model()
        m.upsert(CustomAction(name: "我的天眼查", urlTemplate: "https://www.tianyancha.com/search?key={text}"))
        let p = ExtensionCatalog.builtin.items.first { $0.id == "tianyancha" }!
        XCTAssertTrue(m.isAdded(p))
        XCTAssertFalse(m.add(p))
    }

    func testDeletingAllowsAddingAgain() {
        let m = model()
        let p = ExtensionCatalog.builtin.items.first { $0.id == "bilibili" }!
        m.add(p)
        m.delete(m.config.custom[0].actionID)
        XCTAssertFalse(m.isAdded(p))
        XCTAssertTrue(m.add(p))
    }

    func testPresetIDSurvivesSaveAndReload() {
        let url = tmp().appendingPathComponent("actions.json")
        let m = ActionsSettingsModel(store: ActionConfigStore(url: url))
        m.add(ExtensionCatalog.builtin.items.first { $0.id == "github" }!)
        let reloaded = ActionConfigStore(url: url).load()
        XCTAssertEqual(reloaded.custom.first?.presetID, "github")
    }

    func testOldCustomActionWithoutPresetIDStillDecodes() throws {
        let old = json(#"{"version":1,"custom":[{"id":"custom:abc","name":"旧","symbol":"link","urlTemplate":"https://x.example/?q={text}"}]}"#)
        let cfg = try JSONDecoder().decode(ActionConfig.self, from: old).normalized()
        XCTAssertEqual(cfg.custom.count, 1)
        XCTAssertNil(cfg.custom[0].presetID)
    }

    // MARK: 远程刷新与缓存

    func testRefreshWritesCacheAndCurrentReadsIt() async {
        let dir = tmp()
        let body = json(#"{"version":1,"updated":"2027-01-01","items":[{"id":"zz","name":"Z","urlTemplate":"https://z.example/?q={text}","category":"搜索引擎"}]}"#)
        let store = ExtensionCatalogStore(cacheURL: dir.appendingPathComponent("c.json"), fetch: { _ in body })
        XCTAssertFalse(store.current().items.contains { $0.id == "zz" })
        let fresh = await store.refresh()
        XCTAssertTrue(fresh?.items.contains { $0.id == "zz" } ?? false)
        XCTAssertTrue(store.current().items.contains { $0.id == "zz" }, "下次不联网也能看到")
    }

    func testRefreshFailureKeepsGoodCacheAndBuiltin() async {
        let dir = tmp()
        let cache = dir.appendingPathComponent("c.json")
        let good = json(#"{"version":1,"items":[{"id":"zz","name":"Z","urlTemplate":"https://z.example/?q={text}"}]}"#)
        _ = await ExtensionCatalogStore(cacheURL: cache, fetch: { _ in good }).refresh()

        for bad: Data in [json("<html>502</html>"), json(#"{"version":99,"items":[]}"#)] {
            let r = await ExtensionCatalogStore(cacheURL: cache, fetch: { _ in bad }).refresh()
            XCTAssertNil(r)
        }
        struct Boom: Error {}
        let r = await ExtensionCatalogStore(cacheURL: cache, fetch: { _ in throw Boom() }).refresh()
        XCTAssertNil(r)
        let cur = ExtensionCatalogStore(cacheURL: cache, fetch: { _ in throw Boom() }).current()
        XCTAssertTrue(cur.items.contains { $0.id == "zz" }, "坏响应不覆盖好缓存")
        XCTAssertGreaterThanOrEqual(cur.items.count, ExtensionCatalog.builtin.items.count)
    }

    func testCorruptCacheFallsBackToBuiltin() throws {
        let cache = tmp().appendingPathComponent("c.json")
        try Data("{{{".utf8).write(to: cache)
        let store = ExtensionCatalogStore(cacheURL: cache, fetch: { _ in Data() })
        XCTAssertEqual(store.current(), .builtin)
    }

    // MARK: 搜索与热门

    func testSearchByNamePinyinAndInitials() {
        let c = ExtensionCatalog.builtin
        XCTAssertEqual(c.search("tyc").first?.id, "tianyancha", "拼音首字母")
        XCTAssertEqual(c.search("tianyancha").first?.id, "tianyancha", "全拼")
        XCTAssertEqual(c.search("天眼").first?.id, "tianyancha", "汉字名称")
        XCTAssertEqual(c.search("BING").first?.id, "bing", "不分大小写")
        XCTAssertTrue(c.search("   ").isEmpty && c.search("").isEmpty, "空查询不返回东西")
        XCTAssertTrue(c.search("zzzqq").isEmpty)
    }

    func testNotesAndTasksAreSearchableAndAppSchemesExpand() throws {
        let c = ExtensionCatalog.builtin
        XCTAssertTrue(c.search("备忘录").map(\.id).contains("shortcuts-notes"), "按用户说法「备忘录」能找到（快捷指令版）")
        XCTAssertEqual(c.withBuiltinActions().search("备忘录").first?.id, "builtin:notes", "合进内置动作后，备忘录排第一的是原生那张")
        XCTAssertTrue(c.search("obsidian").map(\.id).contains("obsidian-inbox"))
        XCTAssertEqual(c.search("待办").first?.category, "任务与日程")
        let obs = try XCTUnwrap(c.items.first { $0.id == "obsidian-inbox" })
        XCTAssertEqual(obs.category, "笔记与收藏")
        let action = obs.makeAction()
        let url = try XCTUnwrap(URLTemplate.expand(action.urlTemplate, text: "第一行\n第二行 & 3", pageURL: nil, params: action.paramValues))
        XCTAssertTrue(url.absoluteString.hasPrefix("obsidian://new?file=Zapthen%20Inbox&content=%0A-%20"), url.absoluteString)
        XCTAssertTrue(url.absoluteString.hasSuffix("&append=true&silent=true"), "没填库名：vault 整项去掉")
        XCTAssertTrue(url.absoluteString.contains("%E7%AC%AC%E4%B8%80%E8%A1%8C%0A%E7%AC%AC%E4%BA%8C%E8%A1%8C%20%26%203"), "换行和 & 都被严格编码")
        XCTAssertEqual(url.scheme, "obsidian")
        let things = try XCTUnwrap(c.items.first { $0.id == "things-add" })
        XCTAssertEqual(URLTemplate.expand(things.urlTemplate, text: "买牛奶", pageURL: nil)?.absoluteString,
                       "things:///add?title=%E4%B9%B0%E7%89%9B%E5%A5%B6&notes=&reveal=false")
    }

    func testFeaturedItemsAreMarkedAndExistInCatalog() {
        let c = ExtensionCatalog.builtin
        XCTAssertGreaterThanOrEqual(c.featuredItems.count, 8)
        XCTAssertTrue(c.featuredItems.allSatisfy { f in c.items.contains { $0.id == f.id } })
        XCTAssertTrue(c.categories.allSatisfy { cat in c.items.contains { $0.category == cat } })
    }

    func testOldRemoteJSONWithoutNewFieldsStillDecodes() throws {
        let json = #"{"version":1,"items":[{"id":"x","name":"X","urlTemplate":"https://x.com/?q={text}"}]}"#
        let c = try XCTUnwrap(ExtensionCatalog.decode(Data(json.utf8)))
        XCTAssertEqual(c.items.first?.featured, false)
        XCTAssertEqual(c.items.first?.keywords, [])
    }

    // MARK: 0.8.2 分类按动作 / 站点类型命名（11 类）+ 内置动作进库

    private func ids(_ c: ExtensionCatalog, in category: String) -> [String] { c.items.filter { $0.category == category }.map(\.id) }

    func testCategoriesFollowActionAndSiteTypes() {
        let c = ExtensionCatalog.builtin
        XCTAssertEqual(c.categories, ExtensionCatalog.categoryOrder, "11 类都不空、顺序就是 categoryOrder")
        XCTAssertEqual(ExtensionCatalog.categoryOrder.first, "笔记与收藏")
        XCTAssertEqual(Set(ids(c, in: "邮件与通信")), ["mail-compose", "tel-call", "sms-send", "facetime-call"])
        XCTAssertTrue(ids(c, in: "笔记与收藏").contains("mail-self"), "邮件发给自己是存，留在笔记与收藏")
        XCTAssertEqual(Set(ids(c, in: "任务与日程")), ["things-add", "omnifocus-add", "fantastical"])
        XCTAssertTrue(ids(c, in: "词典与翻译").contains("google-translate"))
        XCTAssertTrue(ids(c, in: "百科与学术").contains("wikipedia-zh") && ids(c, in: "百科与学术").contains("arxiv"), "百科与学术：百科、论文、查询工具")
        XCTAssertFalse(ids(c, in: "词典与翻译").contains("wikipedia-zh"), "词典与翻译只放词典和翻译")
        XCTAssertEqual(ids(c, in: "词典与翻译").first, "google-translate")
        let old: Set<String> = ["记下来", "待办与日程", "发出去", "问 AI", "搜一下", "看看大家怎么说", "查词与资料", "查企业与行情", "写代码", "买与去",
                                "笔记收集", "任务日程", "企业财经", "社区内容", "学习阅读", "翻译词典", "购物出行"]
        XCTAssertTrue(Set(c.items.map(\.category)).isDisjoint(with: old), "旧分类名一个都不剩")
    }

    func testBuiltinActionCardsMergeIntoLibraryButNotIntoJSON() throws {
        XCTAssertTrue(ExtensionCatalog.builtin.items.allSatisfy { $0.builtinAction == nil }, "内置清单（会导出成线上 JSON）里没有内置动作卡")
        let lib = ExtensionCatalog.builtin.withBuiltinActions()
        XCTAssertEqual(lib.items.count, ExtensionCatalog.builtin.items.count + 6 + AIPresets.cards.count)
        XCTAssertEqual(lib.withBuiltinActions(), lib, "合并是幂等的")
        XCTAssertEqual(Set(ids(lib, in: "笔记与收藏")).intersection(["builtin:notes", "builtin:flomo", "builtin:dayOne"]).count, 3)
        XCTAssertEqual(Set(ids(lib, in: "任务与日程")).intersection(["builtin:todo", "builtin:calendar"]).count, 2)
        XCTAssertEqual(ids(lib, in: "笔记与收藏").first, "builtin:notes", "内置动作排在各自分类最前")
        XCTAssertEqual(lib.featuredItems.first?.id, "builtin:notes", "备忘录进热门并排最前")
        XCTAssertLessThanOrEqual(lib.featuredItems.count, 13, "热门不超过 13 项（12 项 URL 预设 + 微信备注）")
        for card in BuiltinActionCards.presets {
            let a = try XCTUnwrap(card.builtinAction)
            XCTAssertEqual(card.id, "builtin:" + a.rawValue)
            XCTAssertTrue(a.isBuiltin, "\(card.id) 对应的必须是真有的内置动作")
            XCTAssertNil(card.validationError)
            XCTAssertEqual(L(card.badge ?? ""), L("内置"))
            XCTAssertEqual(L(card.name), a.title, "卡片名与动作页的名字一致")
            XCTAssertNotNil(NSImage(systemSymbolName: card.symbol, accessibilityDescription: nil))
        }
        XCTAssertEqual(BuiltinActionCards.presets.first { $0.id == "builtin:notes" }?.note, "首次使用会弹一次系统授权，也可添加后点卡片上的「连接」先授权")
        // 远程清单里就算写了 builtinAction 也不认
        let c = try XCTUnwrap(ExtensionCatalog.decode(json(#"{"version":1,"items":[{"id":"x","name":"X","urlTemplate":"https://x.example/?q={text}","builtinAction":"notes"}]}"#)))
        XCTAssertNil(c.items.first?.builtinAction)
    }

    func testBuiltinActionCardsAreSearchedAndCounted() {
        let lib = ExtensionCatalog.builtin.withBuiltinActions()
        XCTAssertEqual(lib.search("备忘录").first?.id, "builtin:notes")
        XCTAssertEqual(lib.search("notes").first?.id, "builtin:notes", "英文别名")
        XCTAssertEqual(lib.search("flomo").first?.id, "builtin:flomo")
        XCTAssertTrue(lib.search("日程").map(\.id).contains("builtin:calendar"))
        XCTAssertTrue(lib.search("待办").map(\.id).contains("builtin:todo"))
        XCTAssertTrue(lib.search("mail").map(\.id).contains("mail-compose"))
        XCTAssertTrue(lib.search("邮件与通信").map(\.id).contains("sms-send"), "按分类名也搜得到")
        XCTAssertEqual(lib.items.filter { $0.category == "笔记与收藏" }.count, 11 + 3)
        XCTAssertEqual(lib.grouped.first?.category, "笔记与收藏")
    }

    func testAddingBuiltinActionCardUnhidesWithoutCreatingCustomAction() throws {
        let m = model()
        let notes = try XCTUnwrap(BuiltinActionCards.presets.first { $0.id == "builtin:notes" })
        XCTAssertTrue(m.isAdded(notes), "默认没隐藏 = 已在小条上")
        XCTAssertFalse(m.add(notes), "已添加的不重复")
        m.setHidden(.notes, true)
        XCTAssertFalse(m.isAdded(notes))
        XCTAssertTrue(m.add(notes), "隐藏之后点添加 = 重新启用")
        XCTAssertTrue(m.isAdded(notes))
        XCTAssertFalse(m.config.isHidden(.notes))
        XCTAssertTrue(m.config.custom.isEmpty, "不生成自定义动作")
        XCTAssertEqual(m.config.order.filter { $0 == "notes" }.count, 1, "顺序里没有重复")
    }

    func testLegacyRemoteCategoryDoesNotMovePresetBack() {
        // 0.8.0 / 0.8.1 的线上清单或本地缓存还用旧分类名：同 id 项沿用内置的新分类，别跑回旧分类；新增项的旧名换成现名
        let legacy = ExtensionCatalog(updated: "2026-10-22", items: [
            ExtensionPreset(id: "mail-compose", name: "写邮件", urlTemplate: "mailto:?body={text}", category: "发出去"),
            ExtensionPreset(id: "baidu", name: "百度搜索", urlTemplate: "https://www.baidu.com/s?wd={text}", category: "搜一下"),
            ExtensionPreset(id: "arxiv", name: "arXiv", urlTemplate: "https://arxiv.org/search/?query={text}", category: "查词与资料"),
            ExtensionPreset(id: "tianyancha", name: "天眼查", urlTemplate: "https://www.tianyancha.com/search?key={text}", category: "企业财经"),
            ExtensionPreset(id: "new-dict", name: "新词典", urlTemplate: "https://dict.example/?q={text}", category: "翻译词典"),
        ])
        let m = ExtensionCatalog.merged(builtin: .builtin, remote: legacy)
        XCTAssertEqual(m.items.first { $0.id == "mail-compose" }?.category, "邮件与通信")
        XCTAssertEqual(m.items.first { $0.id == "baidu" }?.category, "搜索引擎")
        XCTAssertEqual(m.items.first { $0.id == "arxiv" }?.category, "百科与学术", "旧「查词与资料」拆成两类，同 id 项按内置的走")
        XCTAssertEqual(m.items.first { $0.id == "tianyancha" }?.category, "企业与财经")
        XCTAssertEqual(m.items.first { $0.id == "new-dict" }?.category, "词典与翻译")
        XCTAssertEqual(m.categories, ExtensionCatalog.categoryOrder)
    }
}
