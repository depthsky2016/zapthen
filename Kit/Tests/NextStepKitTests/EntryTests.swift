import XCTest
@testable import NextStepKit

/// 卡 09（0.12.0）：入口面板 EntryModel、刚才看的那页、常用入口、遥测白名单。纯逻辑，不读写系统通用剪贴板。
@MainActor
final class EntryTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let url = "https://example.com/post/42"

    private func model(clip: EntryInputs.Clipboard? = nil, actions: [ActionID] = [.translate, .ask, .flomo, .copy, .google, .notes],
                       page: EntryPage? = nil, browsers: [BrowserCatalog.Browser] = [], pinned: [PinnedEntry] = []) -> EntryModel {
        EntryModel(EntryInputs(clipboard: clip, clipActions: actions, page: page, installedBrowsers: browsers, pinned: pinned), now: now)
    }

    // MARK: 刚复制

    func testClipboardFreshnessBoundary() {
        func has(_ age: TimeInterval?) -> Bool {
            model(clip: .init(text: "示例文字", changedAt: age.map { now.addingTimeInterval(-$0) })).sections.contains { $0.rows.contains { $0.zone == .clip } }
        }
        XCTAssertTrue(has(0))
        XCTAssertTrue(has(600), "整 10 分钟仍算刚复制（0.25.0 起从 2 分钟放宽到 10 分钟）")
        XCTAssertFalse(has(600.5))
        XCTAssertFalse(has(nil), "不知道什么时候复制的不算")
    }

    func testClipActionsCappedAtFourWithMore() {
        let m = model(clip: .init(text: "示例文字", changedAt: now))
        XCTAssertEqual(m.rows.count, 5)
        XCTAssertEqual(m.rows.prefix(4).map(\.command), [.clipAction(.translate), .clipAction(.ask), .clipAction(.flomo), .clipAction(.copy)])
        XCTAssertEqual(m.rows[4].command, .clipMore)
        let few = model(clip: .init(text: "示例文字", changedAt: now), actions: [.translate, .copy])
        XCTAssertFalse(few.rows.contains { $0.command == .clipMore })
        XCTAssertEqual(m.sections[0].preview, "示例文字")
    }

    func testHiddenClipboardShowsOnlyHiddenNotice() {
        let m = model(clip: .init(text: "sk-secret-secret-secret", hidden: true, changedAt: now))
        XCTAssertEqual(m.sections.count, 1)
        XCTAssertEqual(m.sections[0].preview, L("内容已隐藏"))
        XCTAssertTrue(m.rows.isEmpty, "隐藏的内容不给任何动作")
        XCTAssertFalse(m.sections[0].preview!.contains("sk-"))
        XCTAssertTrue(m.lines.isEmpty, "0.25.0：隐藏的内容首页不占一行")
    }

    func testNonTextClipboardIgnored() {
        XCTAssertTrue(model(clip: .init(text: nil, changedAt: now)).sections.isEmpty)
        XCTAssertTrue(model(clip: .init(text: "  \n ", changedAt: now)).sections.isEmpty)
    }

    // MARK: 页面 / 文件

    func testWebPageActionsExcludeSourceBrowser() {
        let browsers = BrowserCatalog.all
        let page = EntryPage(target: .web(url: url, title: "示例标题"), source: .current, app: "com.apple.Safari")
        let m = model(page: page, browsers: browsers)
        XCTAssertEqual(m.rows.prefix(3).map(\.command), [.pageFlomo, .pageNotes, .pageMarkdownLink])
        let opens = m.rows.compactMap { r -> String? in if case .pageOpenIn(let id) = r.command { return id }; return nil }
        XCTAssertEqual(opens.count, EntryModel.browserLimit)
        XCTAssertFalse(opens.contains("com.apple.Safari"))
        XCTAssertEqual(m.sections[0].label, L("当前页面"))
        XCTAssertEqual(m.sections[0].preview, "示例标题")
        XCTAssertTrue(m.rows.allSatisfy { $0.zone == .page })
    }

    func testRecentPageUsesItsOwnZoneAndLabel() {
        let m = model(page: EntryPage(target: .web(url: url, title: "示例标题"), source: .recent, app: "com.google.Chrome"))
        XCTAssertEqual(m.sections[0].label, L("刚才看的那页"))
        XCTAssertTrue(m.rows.allSatisfy { $0.zone == .recentPage })
        XCTAssertEqual(m.pageKind, .recentPage)
    }

    func testFileActions() {
        let m = model(page: EntryPage(target: .file(path: "/Users/example/Documents/report.pdf"), source: .current, app: "com.apple.Preview"))
        XCTAssertEqual(m.rows.map(\.command), [.fileCopyPath, .fileReveal, .fileFlomo, .fileNotes])
        XCTAssertEqual(m.sections[0].preview, "report.pdf")
        XCTAssertEqual(m.pageKind, .file)
    }

    func testMarkdownLinkEscapesBracketsInTitle() throws {
        let clip = try XCTUnwrap(RichClip.pageLink(title: "[草稿] 示例 [v2]", url: url))
        XCTAssertEqual(clip.markdown, "[\\[草稿\\] 示例 \\[v2\\]](\(url))")
    }

    // MARK: 固定入口与全空

    func testPinnedLimitSixteen() {
        let suite = UserDefaults(suiteName: "zapthen.entry.\(UUID().uuidString)")!
        let store = PinnedEntryStore(defaults: suite)
        for i in 0..<20 { store.add(PinnedEntry(kind: .url, name: "站点\(i)", value: "https://example.com/\(i)")) }
        XCTAssertEqual(store.load().count, 16)
        XCTAssertFalse(store.add(PinnedEntry(kind: .url, name: "第十七个", value: "https://example.com/9")))
        // 即使存档被手改成 20 个，面板也只列 16 个
        let many = (0..<20).map { PinnedEntry(kind: .shortcut, name: "指令\($0)", value: "指令\($0)") }
        let m = model(pinned: many)
        XCTAssertEqual(m.pinnedCount, 16)
        XCTAssertFalse(PinnedEntry(kind: .url, name: "", value: "https://example.com").isValid)
        XCTAssertFalse(PinnedEntry(kind: .url, name: "坏", value: "not a url").isValid)
        XCTAssertEqual(PinnedEntry(kind: .shortcut, name: "转写", value: "转 写").openURL?.absoluteString, "shortcuts://run-shortcut?name=%E8%BD%AC%20%E5%86%99")
    }

    func testAllEmptyShowsHint() {
        let m = model()
        XCTAssertTrue(m.sections.isEmpty)
        XCTAssertTrue(m.rows.isEmpty)
        XCTAssertEqual(m.emptyHint, L("复制点什么、在网页或文档上，或者在设置里加几个常驻快捷方式"))
    }

    func testDigitsRunAcrossSectionsAndStopAtNine() {
        let many = (0..<8).map { PinnedEntry(kind: .shortcut, name: "指令\($0)", value: "指令\($0)") }
        let m = model(clip: .init(text: "示例", changedAt: now), page: EntryPage(target: .web(url: url, title: nil), source: .current, app: nil), pinned: many)
        XCTAssertEqual(m.rows.first?.digit, 1)
        XCTAssertEqual(m.rows[8].digit, 9)
        XCTAssertNil(m.rows[9].digit)
        var chosen: EntryRow?
        m.onChoose = { r, _ in chosen = r }
        m.chooseDigit(1)
        XCTAssertEqual(chosen?.zone, .clip)
    }

    // MARK: 解析当前页面 / 刚才看的那页

    func testResolver() {
        let recent = RecentPage(title: "最近一页", url: url, app: "com.google.Chrome", capturedAt: now.addingTimeInterval(-60))
        // 前台是浏览器且读到网址：当前页
        let cur = EntryPageResolver.resolve(frontApp: "com.apple.Safari", document: "https://example.org/a?utm_source=x", windowTitle: "当前页 — Safari", recent: recent, now: now)
        XCTAssertEqual(cur?.source, .current)
        XCTAssertEqual(cur?.target, .web(url: "https://example.org/a", title: "当前页"))
        // 前台是浏览器但读不到：不拿别的页凑数
        XCTAssertNil(EntryPageResolver.resolve(frontApp: "com.apple.Safari", document: nil, windowTitle: nil, recent: recent, now: now))
        // 前台不是浏览器：用刚才看的那页
        let r = EntryPageResolver.resolve(frontApp: "com.tencent.xinWeChat", document: nil, windowTitle: nil, recent: recent, now: now)
        XCTAssertEqual(r?.source, .recent)
        XCTAssertEqual(r?.target, .web(url: url, title: "最近一页"))
        // 过期不显示
        let old = RecentPage(title: "旧", url: url, app: nil, capturedAt: now.addingTimeInterval(-601))
        XCTAssertNil(EntryPageResolver.resolve(frontApp: "com.tencent.xinWeChat", document: nil, windowTitle: nil, recent: old, now: now))
        // 文件
        let f = EntryPageResolver.resolve(frontApp: "com.apple.Preview", document: "file:///Users/example/Docs/a%20b.pdf", windowTitle: nil, recent: recent, now: now)
        XCTAssertEqual(f?.target, .file(path: "/Users/example/Docs/a b.pdf"))
    }

    // MARK: 刚才看的那页

    func testRecentPageExpiryBoundary() {
        var t = RecentPageTracker()
        XCTAssertEqual(t.record(app: "com.apple.Safari", windowTitle: nil, pageTitle: "示例", url: url, excludedApps: [], at: now), .recorded)
        XCTAssertNotNil(t.current(at: now))
        XCTAssertNotNil(t.current(at: now.addingTimeInterval(600)), "整 10 分钟仍有效")
        XCTAssertNil(t.current(at: now.addingTimeInterval(600.5)))
        XCTAssertNil(t.current(at: now.addingTimeInterval(-1)))
    }

    func testRecentPageKeepsOnlyLatest() {
        var t = RecentPageTracker()
        t.record(app: "com.apple.Safari", windowTitle: nil, pageTitle: "第一页", url: "https://example.com/1", excludedApps: [], at: now)
        t.record(app: "com.google.Chrome", windowTitle: nil, pageTitle: "第二页", url: "https://example.com/2", excludedApps: [], at: now.addingTimeInterval(30))
        XCTAssertEqual(t.latest?.url, "https://example.com/2")
        XCTAssertEqual(t.latest?.title, "第二页")
        // 被拒绝的不覆盖已有的
        XCTAssertEqual(t.record(app: "com.apple.Safari", windowTitle: "Private Browsing", pageTitle: "无痕页", url: "https://example.com/3", excludedApps: [], at: now.addingTimeInterval(60)), .privateWindow)
        XCTAssertEqual(t.latest?.url, "https://example.com/2")
        t.clear()
        XCTAssertNil(t.latest)
    }

    func testRecentPagePrivacyList() {
        var t = RecentPageTracker()
        func rec(_ app: String?, window: String? = nil, title: String? = "示例", _ u: String? = "https://example.com/a", excluded: Set<String> = []) -> RecentPageTracker.Verdict {
            t.record(app: app, windowTitle: window, pageTitle: title, url: u, excludedApps: excluded, at: now)
        }
        XCTAssertEqual(rec("com.apple.TextEdit"), .notSource)
        XCTAssertEqual(rec("com.google.Chrome", excluded: ["com.google.Chrome"]), .excludedApp, "「不弹小条的 App」不记")
        XCTAssertEqual(rec("com.google.Chrome", window: "示例 - Google Chrome (Incognito)"), .privateWindow)
        XCTAssertEqual(rec("com.microsoft.edgemac", window: "示例 - InPrivate - Microsoft Edge"), .privateWindow)
        XCTAssertEqual(rec("org.mozilla.firefox", window: "示例 — Private Browsing"), .privateWindow)
        XCTAssertEqual(rec("com.apple.Safari", window: "无痕浏览"), .privateWindow)
        XCTAssertEqual(rec("com.apple.Safari", nil), .noURL)
        XCTAssertEqual(rec("com.apple.Safari", "file:///Users/example/a.html"), .noURL)
        XCTAssertEqual(rec("com.apple.Safari", title: "你的验证码 482913"), .sensitive)
        XCTAssertEqual(rec("com.apple.Safari", "https://example.com/reset?access_token=abcdef123456"), .sensitive)
        XCTAssertNil(t.latest, "一条都没记下")
        XCTAssertEqual(rec("com.tencent.xinWeChat", "https://mp.weixin.qq.com/s/abc123"), .recorded, "微信文章窗口可以记")
    }

    func testPageLinkThreeFormatsByTarget() throws {
        let clip = try XCTUnwrap(RichClip.pageLink(title: "示例标题", url: "https://example.com/post/42?utm_source=x"))
        // 聊天：标题 + 换行 + 链接，纯文本，没有 HTML
        let chat = clip.representation(for: .chat, format: .auto)
        XCTAssertEqual(chat.plain, "示例标题\nhttps://example.com/post/42")
        XCTAssertNil(chat.html)
        // 富文本：标题可点
        let rich = clip.representation(for: .rich, format: .auto)
        XCTAssertEqual(rich.plain, chat.plain)
        XCTAssertEqual(rich.html, "<meta charset=\"utf-8\"><a href=\"https://example.com/post/42\">示例标题</a>")
        // Markdown 类
        let md = clip.representation(for: .markdown, format: .auto)
        XCTAssertEqual(md.plain, "[示例标题](https://example.com/post/42)")
        XCTAssertNil(md.html)
        // 没有标题：三种都是链接本身
        let bare = try XCTUnwrap(RichClip.pageLink(title: nil, url: url))
        XCTAssertEqual(bare.representation(for: .chat, format: .auto).plain, url)
        XCTAssertEqual(bare.representation(for: .markdown, format: .auto).plain, url)
    }

    func testClipboardClockOnlyKnowsChangesAfterFirstObservation() {
        var c = ClipboardClock()
        c.observe(changeCount: 10, at: now)
        XCTAssertNil(c.changedAt, "启动前就在剪贴板里的内容时间未知")
        c.observe(changeCount: 10, at: now.addingTimeInterval(5))
        XCTAssertNil(c.changedAt)
        c.observe(changeCount: 11, at: now.addingTimeInterval(9))
        XCTAssertEqual(c.changedAt, now.addingTimeInterval(9))
    }

    // MARK: 剪贴板列表里的「刚才看的那页」

    func testClipListPutsRecentPageOnTopButKeepsPasteHighlighted() {
        let page = RecentPage(title: "示例标题", url: url, app: "com.apple.Safari", capturedAt: now.addingTimeInterval(-120))
        let list = ClipListModel(historyEnabled: false, currentPreview: "x", recentPage: page, now: now)
        XCTAssertEqual(list.rows.first?.kind, .recentPage)
        XCTAssertEqual(list.rows.first?.title, L("刚才看的那页：%@", "示例标题"))
        XCTAssertEqual(list.rows[list.highlighted].kind, .current, "回车仍是粘贴剪贴板")
        let expired = RecentPage(title: "旧", url: url, app: nil, capturedAt: now.addingTimeInterval(-601))
        let none = ClipListModel(historyEnabled: false, currentPreview: "x", recentPage: expired, now: now)
        XCTAssertEqual(none.rows.first?.kind, .current)
        XCTAssertEqual(none.highlighted, 0)
    }

    // MARK: 遥测

    func testEntryTelemetryWhitelistAndNoTextFields() {
        let events: [TelemetryEvent] = [
            .entryShown(via: .right, clip: true, page: .recentPage, pinned: 5),
            .entryChosen(zone: .recentPage, rank: 3),
            .rightPress(state: .enabled),
            .rightPress(state: .autoDisabled, reason: .timeout),
            .clipPasted(source: .recentPage, rank: 0, result: .ok),
        ]
        for e in events {
            let allowed = try! XCTUnwrap(TelemetryEvent.allowedKeys[e.name])
            XCTAssertTrue(Set(e.properties.keys).isSubset(of: allowed), e.name)
            for (k, v) in e.properties {
                XCTAssertTrue(v is Bool || v is Int || (v as? String).map { $0.count <= 20 && !$0.contains("/") && !$0.contains(" ") } == true, "\(e.name).\(k) 不该是自由文字")
            }
        }
        XCTAssertEqual(TelemetryEvent.entryShown(via: .right, clip: false, page: .file, pinned: 0).properties["page"] as? String, "file")
        XCTAssertEqual(TelemetryEvent.entryShown(via: .right, clip: false, page: .none, pinned: 7).properties["pinned"] as? String, "6-8")
        XCTAssertEqual(TelemetryEvent.entryChosen(zone: .recentPage, rank: 1).properties["zone"] as? String, "recent_page")
        for name in ["entry_shown", "entry_chosen", "right_press"] {
            let keys = try! XCTUnwrap(TelemetryEvent.allowedKeys[name])
            XCTAssertTrue(keys.isDisjoint(with: ["text", "url", "path", "title", "app"]), name)
        }
    }
}
