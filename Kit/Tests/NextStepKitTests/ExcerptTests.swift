import XCTest
@testable import NextStepKit

/// 卡 10：摘录与出处。拼法、清理规则、排序、进剪贴板历史、遥测白名单。全部用内存假剪贴板，不碰 NSPasteboard.general。
final class ExcerptTests: XCTestCase {
    override func setUp() { Localizer.languageOverride = "zh-Hans" }

    private let sampleURL = "https://mp.weixin.qq.com/s/AbCdEfGh0123456789xyzQ"

    // MARK: 网址

    func testSampleExampleWechatShortLinkLosesAllQuery() {
        XCTAssertEqual(Provenance.cleanURL(sampleURL + "?scene=1&click_id=3"), sampleURL)
        XCTAssertEqual(Provenance.cleanURL(sampleURL + "?scene=1&click_id=3#wechat_redirect"), sampleURL)
        XCTAssertEqual(Provenance.cleanURL(sampleURL + "?anything=else"), sampleURL, "短链去掉全部查询参数")
    }

    func testWechatLongLinkKeepsOnlyFourParams() {
        let long = "https://mp.weixin.qq.com/s?__biz=MzA1&mid=2247&idx=1&sn=abc123&chksm=ff&scene=27&key=zzz#rd"
        XCTAssertEqual(Provenance.cleanURL(long), "https://mp.weixin.qq.com/s?__biz=MzA1&mid=2247&idx=1&sn=abc123")
    }

    func testTrackingParamsStrippedOthersKept() {
        XCTAssertEqual(Provenance.cleanURL("https://example.com/a?id=7&utm_source=x&UTM_Medium=y&spm=a.b&from=feed&share_token=t&q=swift"),
                       "https://example.com/a?id=7&q=swift")
        XCTAssertEqual(Provenance.cleanURL("https://example.com/a?fbclid=1&gclid=2&sessionid=3"), "https://example.com/a")
        XCTAssertEqual(Provenance.cleanURL("https://example.com/p?q=%E4%B8%AD"), "https://example.com/p?q=%E4%B8%AD", "保持原有百分号编码")
    }

    func testOnlyHttpAndNoCredentialsNoTextFragment() {
        XCTAssertNil(Provenance.cleanURL("file:///Users/x/a.pdf"))
        XCTAssertNil(Provenance.cleanURL("javascript:alert(1)"))
        XCTAssertNil(Provenance.cleanURL("not a url"))
        XCTAssertNil(Provenance.cleanURL(nil))
        XCTAssertNil(Provenance.cleanURL("  "))
        XCTAssertEqual(Provenance.cleanURL("https://user:pw@example.com/a#:~:text=hello"), "https://example.com/a")
        XCTAssertEqual(Provenance.cleanURL("https://example.com/a#section-2"), "https://example.com/a#section-2")
    }

    // MARK: 标题

    func testBrowserSuffixesRemoved() {
        XCTAssertEqual(Provenance.cleanTitle("深度学习入门 - Google Chrome"), "深度学习入门")
        XCTAssertEqual(Provenance.cleanTitle("深度学习入门 — Microsoft Edge"), "深度学习入门")
        XCTAssertEqual(Provenance.cleanTitle("深度学习入门 - 个人 - Microsoft Edge"), "深度学习入门")
        XCTAssertEqual(Provenance.cleanTitle("深度学习入门 和另外 3 个页面 - 个人 - Microsoft Edge"), "深度学习入门")
        XCTAssertEqual(Provenance.cleanTitle("深度学习入门 — Safari"), "深度学习入门")
        XCTAssertEqual(Provenance.cleanTitle("Swift Concurrency – Mozilla Firefox"), "Swift Concurrency")
        XCTAssertEqual(Provenance.cleanTitle("Notes - Google Chrome - Work"), "Notes")
        XCTAssertEqual(Provenance.cleanTitle("  多行\n标题   带空白 - Google Chrome \n"), "多行 标题 带空白")
    }

    func testOnlyKnownBrowserSuffixAndOnlyOnce() {
        XCTAssertEqual(Provenance.cleanTitle("苹果 - 维基百科"), "苹果 - 维基百科", "不认识的后缀不动")
        XCTAssertEqual(Provenance.cleanTitle("Chrome 使用技巧 - Google Chrome"), "Chrome 使用技巧")
        XCTAssertEqual(Provenance.cleanTitle("Safari 16 新功能 - Safari"), "Safari 16 新功能")
    }

    func testTitleEqualToURLOrEmptyIsNothing() {
        XCTAssertNil(Provenance.cleanTitle(nil))
        XCTAssertNil(Provenance.cleanTitle("   "))
        XCTAssertNil(Provenance.cleanTitle("Google Chrome"))
        XCTAssertNil(Provenance.cleanTitle("https://example.com/a - Google Chrome", urls: ["https://example.com/a"]))
        XCTAssertNil(Provenance.cleanTitle("example.com/a", urls: ["https://example.com/a"]))
        XCTAssertNil(Provenance.cleanTitle("https://anything.example"))
    }

    // MARK: 拼法

    func testSampleExamplePlainText() {
        let s = Provenance.Source(title: "文章标题 - Google Chrome", url: sampleURL + "?scene=1&click_id=3", app: "Google Chrome")
        XCTAssertEqual(s.completeness, .full)
        XCTAssertEqual(Provenance.excerptPlain(text: "选中的那段原文……", source: s),
                       "“选中的那段原文……”\n\n🔗 《文章标题》" + sampleURL)
    }

    func testFourCombinations() {
        let body = "正文"
        let both = Provenance.Source(title: "标题", url: "https://a.com/x", app: "微信")
        let urlOnly = Provenance.Source(title: nil, url: "https://a.com/x", app: "微信")
        let titleOnly = Provenance.Source(title: "标题", url: nil, app: "微信")
        let none = Provenance.Source(title: nil, url: nil, app: "微信")
        XCTAssertEqual(Provenance.excerptPlain(text: body, source: both), "“正文”\n\n🔗 《标题》https://a.com/x")
        XCTAssertEqual(Provenance.excerptPlain(text: body, source: urlOnly), "“正文”\n\n🔗 https://a.com/x")
        XCTAssertEqual(Provenance.excerptPlain(text: body, source: titleOnly), "“正文”\n\n🔗 《标题》· 微信")
        XCTAssertEqual(Provenance.excerptPlain(text: body, source: none), "“正文”\n\n— 摘自 微信")
        XCTAssertEqual([both, urlOnly, titleOnly, none].map(\.completeness), [.full, .urlOnly, .titleOnly, .none])
        // 连 App 名也没有：只有正文
        XCTAssertEqual(Provenance.excerptPlain(text: body, source: Provenance.Source(title: nil, url: nil, app: nil)), "“正文”")
        XCTAssertNil(Provenance.Source(title: nil, url: nil, app: " ").plainLine)
    }

    func testBodyTrimmedKeepsInnerQuotesAndParagraphs() {
        let s = Provenance.Source(title: "T", url: "https://a.com", app: nil)
        let out = Provenance.excerptPlain(text: "\n  他说“你好”。\r\n\r\n第二段\n第三行  \n", source: s)
        XCTAssertEqual(out, "“他说“你好”。\n\n第二段\n第三行”\n\n🔗 《T》https://a.com")
    }

    func testMarkdownFormat() {
        let s = Provenance.Source(title: "带[括号]的标题", url: "https://a.com/p(1)", app: "Safari")
        XCTAssertEqual(Provenance.excerptPlain(text: "第一段\n\n第二段", source: s, format: .markdown),
                       "> 第一段\n>\n> 第二段\n\n[带\\[括号\\]的标题](https://a.com/p%281%29)")
        let none = Provenance.Source(title: nil, url: nil, app: "Safari")
        XCTAssertEqual(Provenance.excerptPlain(text: "x", source: none, format: .markdown), "> x\n\n— 摘自 Safari")
        let urlOnly = Provenance.Source(title: nil, url: "https://a.com", app: nil)
        XCTAssertEqual(Provenance.excerptPlain(text: "x", source: urlOnly, format: .markdown), "> x\n\nhttps://a.com")
    }

    func testHTMLHasBlockquoteAndClickableTitle() {
        let s = Provenance.Source(title: "A & B <标题>", url: "https://a.com/x?a=1&b=2", app: nil)
        let html = Provenance.excerptHTML(text: "第一行 <b>\n第二行", source: s)
        XCTAssertTrue(html.contains("<blockquote>第一行 &lt;b&gt;<br>第二行</blockquote>"), html)
        XCTAssertTrue(html.contains("<a href=\"https://a.com/x?a=1&amp;b=2\">《A &amp; B &lt;标题&gt;》</a>"), html)
        let noTitle = Provenance.excerptHTML(text: "x", source: Provenance.Source(title: nil, url: "https://a.com", app: nil))
        XCTAssertTrue(noTitle.contains("<a href=\"https://a.com\">https://a.com</a>"), noTitle)
        let titleOnly = Provenance.excerptHTML(text: "x", source: Provenance.Source(title: "标题", url: nil, app: "微信"))
        XCTAssertTrue(titleOnly.contains("🔗 《标题》· 微信") && !titleOnly.contains("<a "), titleOnly)
    }

    /// 卡 11 起默认是「自动」（按粘贴的 App 换）；明确选过的值照旧，乱值回到默认
    func testExcerptFormatSettingDefaultsToAuto() {
        let name = "excerpt-test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        let bar = BarSettings(defaults: d)
        XCTAssertEqual(bar.excerptFormat, .auto)
        bar.excerptFormat = .markdown
        XCTAssertEqual(BarSettings(defaults: d).excerptFormat, .markdown)
        d.set("garbage", forKey: BarSettings.excerptFormatKey)
        XCTAssertEqual(BarSettings(defaults: d).excerptFormat, .auto)
    }

    // MARK: flomo / 备忘录共用出处

    func testFlomoAndNotesShareTheSameLine() {
        let s = Provenance.Source(title: "文章标题 - Safari", url: sampleURL + "?scene=1", app: "Safari")
        XCTAssertEqual(ActionLinks.flomoContent(text: "原文", app: "Safari", url: sampleURL + "?scene=1", title: "文章标题 - Safari"),
                       "原文\n\n" + s.plainLine! + "\n\n#zapthen")
        XCTAssertEqual(s.plainLine, "🔗 《文章标题》" + sampleURL)
        // 备忘录：出处行作为 source 进 HTML，标题和网址都在
        let html = NotesNote.html(text: "原文", source: s.plainLine)
        XCTAssertTrue(html.contains("🔗 《文章标题》" + sampleURL))
        // flomo 的尖括号净化仍然生效
        XCTAssertFalse(ActionLinks.flomoContent(text: "a<b", app: nil, url: nil, title: "<标题>").contains("<"))
    }

    // MARK: 排序

    private func ranking(_ text: String, app: String?, url: Bool, config: ActionConfig = .default) -> [ActionID] {
        Ranker.rank(profile: ContentClassifier.classify(text), app: app, config: config, hasSourceURL: url).map(\.action)
    }

    func testExcerptIsInBuiltinsAndDefaultRankingNextToCopy() {
        XCTAssertTrue(ActionID.builtins.contains(.excerpt))
        XCTAssertEqual(ActionID.excerpt.title, "摘录")
        let order = ActionConfig.defaultOrder
        XCTAssertEqual(order.firstIndex(of: .excerpt)! - order.firstIndex(of: .copy)!, 1, "默认顺序里紧挨在复制后面")
    }

    func testExcerptBeforeCopyWithURLAfterWithout() {
        let texts = ["serendipity", "这是一句比较长的中文句子，用来测试摘录和复制的先后顺序。", "明天下午3点和老王开会"]
        for app in [nil, "com.apple.Safari", "com.google.Chrome", "com.tencent.xinWeChat"] as [String?] {
            for t in texts {
                let withURL = ranking(t, app: app, url: true)
                XCTAssertLessThan(withURL.firstIndex(of: .excerpt)!, withURL.firstIndex(of: .copy)!, "有网址：摘录在复制前 \(app ?? "-") \(t)")
                let without = ranking(t, app: app, url: false)
                XCTAssertGreaterThan(without.firstIndex(of: .excerpt)!, without.firstIndex(of: .copy)!, "没网址：摘录在复制后 \(app ?? "-") \(t)")
                XCTAssertEqual(withURL.firstIndex(of: .copy)! - withURL.firstIndex(of: .excerpt)!, 1, "紧挨")
            }
        }
    }

    func testExcerptRuleHoldsForSavedOldOrder() {
        // 旧版保存过的顺序里没有 excerpt：normalized 会把它补到末尾，排序规则仍然把它放在复制旁边
        var cfg = ActionConfig(order: ActionConfig.defaultOrder.filter { $0 != .excerpt }.map(\.rawValue))
        cfg = cfg.normalized()
        XCTAssertEqual(cfg.order.last, "excerpt")
        let r = ranking("一句中文句子", app: "com.apple.Safari", url: true, config: cfg)
        XCTAssertEqual(r.firstIndex(of: .copy)! - r.firstIndex(of: .excerpt)!, 1)
    }

    func testBarOrderKeepsExcerptVisibleWhenSourceHasURL() {
        // 复制和摘录都排在小条之外：有网址时末尾两格是「摘录 + 复制」
        let r: [ActionID] = [.ask, .flomo, .translate, .google, .excerpt, .copy, .kagi]
        XCTAssertEqual(Ranker.barOrder(r, count: 4, smartRanking: true, excerptVisible: true), [.ask, .flomo, .excerpt, .copy, .translate, .google, .kagi])
        // 没网址：只照旧把复制拉进来，摘录留在「…」里
        XCTAssertEqual(Ranker.barOrder(r, count: 4, smartRanking: true), [.ask, .flomo, .translate, .copy, .google, .excerpt, .kagi])
        // 已经在小条里：不动
        let inside: [ActionID] = [.ask, .excerpt, .copy, .translate, .google]
        XCTAssertEqual(Ranker.barOrder(inside, count: 4, smartRanking: true, excerptVisible: true), inside)
        // 智能排序关：严格按用户顺序
        XCTAssertEqual(Ranker.barOrder(r, count: 4, smartRanking: false, excerptVisible: true), r)
        // 复制被隐藏：摘录占最后一格
        let noCopy: [ActionID] = [.ask, .flomo, .translate, .google, .excerpt]
        XCTAssertEqual(Ranker.barOrder(noCopy, count: 4, smartRanking: true, excerptVisible: true), [.ask, .flomo, .translate, .excerpt, .google])
    }

    func testRealBarShowsExcerptOnWebpageSelection() {
        // 端到端：默认配置、浏览器里选一段话，小条 4 格里必须有摘录
        let r = ranking("这是一句比较长的中文句子，来自网页上的一段话。", app: "com.apple.Safari", url: true)
        let bar = Ranker.barOrder(r, count: 4, smartRanking: true, excerptVisible: true)
        XCTAssertTrue(bar.prefix(4).contains(.excerpt), "\(bar.prefix(4))")
        XCTAssertTrue(bar.prefix(4).contains(.copy))
    }

    func testBrowserIDsAreTheBrowserBonusGroup() {
        XCTAssertTrue(RankingRules.browserIDs.contains("com.apple.Safari"))
        XCTAssertEqual(Set(RankingRules.appGroups[0].ids), RankingRules.browserIDs)
    }

    // MARK: 进剪贴板历史

    func testExcerptWriteIsRecordedAsNewClipNotSkippedAsOwn() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("excerpt-clip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        let pb = FakeClipPasteboard()
        let recorder = ClipRecorder(pasteboard: pb, store: store, frontApp: { "com.apple.Safari" }, excludedApps: { [] })
        recorder.baseline()
        let s = Provenance.Source(title: "文章标题", url: sampleURL, app: "Safari")
        let plain = Provenance.excerptPlain(text: "选中的那段原文……", source: s)
        pb.writeRich(text: plain, html: Provenance.excerptHTML(text: "选中的那段原文……", source: s))
        XCTAssertFalse(pb.typeNames().contains(ClipMarkers.own), "摘录不打自有标记")
        XCTAssertTrue(pb.typeNames().contains("public.html"))
        XCTAssertEqual(recorder.poll(), .recorded)
        XCTAssertEqual(try store.recentClips().map(\.text), [plain])
    }

    // MARK: 遥测

    func testTelemetryOnlyCompletenessBucket() {
        for c in [Provenance.Completeness.full, .urlOnly, .titleOnly, .none] {
            let p = TelemetryEvent.actionResult(action: "excerpt", result: .ok, reason: nil, provenance: c).properties
            XCTAssertEqual(p["provenance"] as? String, c.rawValue)
            XCTAssertTrue(Set(p.keys).isSubset(of: TelemetryEvent.allowedKeys["action_result"]!))
        }
        XCTAssertEqual(["full", "url_only", "title_only", "none"], [Provenance.Completeness.full, .urlOnly, .titleOnly, .none].map(\.rawValue))
        XCTAssertNil(TelemetryEvent.actionResult(action: "flomo", result: .ok, reason: nil).properties["provenance"])
        XCTAssertEqual(TelemetryEvent.actionResult(action: "excerpt", result: .ok, reason: nil).properties["action"] as? String, "excerpt")
        XCTAssertEqual(TelemetryEvent.settingChange(field: .excerptFormat, value: "markdown").properties["value"] as? String, "markdown")
        XCTAssertEqual(TelemetryEvent.settingChange(field: .excerptFormat, value: "自定义模板 https://a.com").properties["value"] as? String, "other")
        // 标题和网址永远进不了属性
        let all = TelemetryEvent.actionResult(action: "excerpt", result: .ok, reason: nil, provenance: .full).properties.values.map { "\($0)" }.joined()
        XCTAssertFalse(all.contains("http") || all.contains("标题"))
    }
}
