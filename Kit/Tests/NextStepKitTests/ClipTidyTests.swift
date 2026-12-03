import XCTest
@testable import NextStepKit

/// 多类型内存剪贴板：永远不碰 NSPasteboard.general
final class MultiTypePasteboard: ClipPasteboard {
    private(set) var changeCount = 0
    private(set) var items: [String: String] = [:]
    private var order: [String] = []
    private(set) var writes = 0
    func typeNames() -> [String] { order }
    func plainText() -> String? { items[ClipMarkers.plainText] }
    func string(forType type: String) -> String? { items[type] }
    func writeText(_ t: String, own: Bool) { write([(ClipMarkers.plainText, t)], own: own, extraMarkers: []) }
    func writeRich(text: String, html: String) { write([(ClipMarkers.plainText, text), (ClipMarkers.html, html)], own: false, extraMarkers: []) }
    func write(_ list: [(type: String, value: String)], own: Bool, extraMarkers: [String]) {
        var markers = extraMarkers
        if own { markers.append(ClipMarkers.own) }
        items = Dictionary(list.map { ($0.type, $0.value) }, uniquingKeysWith: { a, _ in a })
        for m in markers { items[m] = "" }
        order = list.map(\.type) + markers
        changeCount += 2            // 与真剪贴板一致：clearContents + declareTypes 各加一次
        writes += 1
    }
    /// 模拟别的 App 复制
    func external(_ list: [(String, String)]) {
        items = Dictionary(list, uniquingKeysWith: { a, _ in a })
        order = list.map(\.0)
        changeCount += 1
    }
}

final class LinkCleanerTests: XCTestCase {
    private func clean(_ s: String) -> String? { LinkCleaner.cleaned(s) }

    func testXiaohongshu() {
        XCTAssertEqual(clean("https://www.xiaohongshu.com/explore/66a1b2c3d4e5f6?xsec_token=ABx9kQ%3D&xsec_source=pc_share&xhsshare=CopyLink&appuid=5f00&apptime=1730000000&share_id=abc"),
                       "https://www.xiaohongshu.com/explore/66a1b2c3d4e5f6")
    }

    func testBilibili() {
        XCTAssertEqual(clean("https://www.bilibili.com/video/BV1xx411c7mD/?spm_id_from=333.1007.tianma.1-1-1.click&vd_source=7a8b9c&share_source=copy_web"),
                       "https://www.bilibili.com/video/BV1xx411c7mD/")
        XCTAssertEqual(clean("https://www.bilibili.com/video/BV1xx411c7mD/?p=2&spm_id_from=333.1"), "https://www.bilibili.com/video/BV1xx411c7mD/?p=2",
                       "分 P 参数是正经参数，留着")
    }

    func testDouyin() {
        XCTAssertEqual(clean("https://www.douyin.com/video/7300000000000000000?previous_page=app_code_link&enter_from=main&u_code=1a2b&did=99&iid=88&with_sec_did=1&timestamp=1730000000"),
                       "https://www.douyin.com/video/7300000000000000000")
        XCTAssertEqual(clean("https://www.douyin.com/discover?modal_id=7300000000000000000&previous_page=app_code_link"),
                       "https://www.douyin.com/discover?modal_id=7300000000000000000")
    }

    func testZhihu() {
        XCTAssertEqual(clean("https://www.zhihu.com/question/12345/answer/67890?share_code=1a2b3c&utm_psn=1789&utm_source=wechat_session"),
                       "https://www.zhihu.com/question/12345/answer/67890")
    }

    func testWechatShortAndLong() {
        XCTAssertEqual(clean("https://mp.weixin.qq.com/s/zrW2so0jiam0uC8fKCs8kg?scene=1&click_id=3"), "https://mp.weixin.qq.com/s/zrW2so0jiam0uC8fKCs8kg")
        XCTAssertEqual(clean("https://mp.weixin.qq.com/s?__biz=MzA5&mid=2650&idx=1&sn=abc&chksm=8b&scene=21&sharer_shareinfo=x#wechat_redirect"),
                       "https://mp.weixin.qq.com/s?__biz=MzA5&mid=2650&idx=1&sn=abc")
    }

    func testCommonAdTrackers() {
        XCTAssertEqual(clean("https://example.com/post?id=7&utm_source=x&utm_medium=y&fbclid=IwAR0&gclid=Cj0&ttclid=1&_gl=1*abc"), "https://example.com/post?id=7")
    }

    func testSiteSpecificNamesStayOnOtherSites() {
        XCTAssertNil(clean("https://example.com/a?ts=1&t=2&s=3&si=4"), "ts / t / s / si 在别的站是正经参数")
        XCTAssertEqual(clean("https://x.com/jack/status/20?s=46&t=AbC"), "https://x.com/jack/status/20")
        XCTAssertEqual(clean("https://youtu.be/dQw4w9WgXcQ?si=Xy12"), "https://youtu.be/dQw4w9WgXcQ")
        XCTAssertNil(clean("https://www.youtube.com/watch?v=dQw4w9WgXcQ"), "没有跟踪参数不改")
    }

    func testCopyKeepsHighlightFragmentButExcerptDrops() {
        let u = "https://example.com/a?utm_source=x#:~:text=hello"
        XCTAssertEqual(clean(u), "https://example.com/a#:~:text=hello")
        XCTAssertEqual(Provenance.cleanURL(u), "https://example.com/a")
    }

    func testSingleURLOnly() {
        XCTAssertEqual(LinkCleaner.singleURL("  https://a.com/x?utm_source=1 \n"), "https://a.com/x?utm_source=1")
        XCTAssertNil(LinkCleaner.singleURL("看这个 https://a.com/x"))
        XCTAssertNil(LinkCleaner.singleURL("https://a.com https://b.com"))
        XCTAssertNil(LinkCleaner.singleURL("ftp://a.com/x"))
        XCTAssertNil(LinkCleaner.singleURL("https://localhost/x"))
    }
}

final class LinkTidierTests: XCTestCase {
    private var pb: MultiTypePasteboard!
    private var front: String? = "com.apple.Safari"
    private var tidier: LinkTidier!

    override func setUp() {
        pb = MultiTypePasteboard()
        tidier = LinkTidier(pasteboard: pb, frontApp: { [unowned self] in front }, excludedApps: { ["com.1password.1password"] })
    }

    func testRewritesDirtyURLWithOwnMarkerAndAllTypes() throws {
        let dirty = "https://www.xiaohongshu.com/explore/66a?xsec_token=AB&xsec_source=pc_share"
        pb.external([(ClipMarkers.plainText, dirty), (ClipMarkers.url, dirty), (ClipMarkers.urlName, "一篇笔记"),
                     (ClipMarkers.html, "<a href=\"\(dirty.replacingOccurrences(of: "&", with: "&amp;"))\">一篇笔记</a>")])
        let outcome = try XCTUnwrap(tidier.check())
        XCTAssertEqual(outcome, .cleaned(changeCount: pb.changeCount))
        let clean = "https://www.xiaohongshu.com/explore/66a"
        XCTAssertEqual(pb.plainText(), clean)
        XCTAssertEqual(pb.string(forType: ClipMarkers.url), clean)
        XCTAssertEqual(pb.string(forType: ClipMarkers.urlName), "一篇笔记")
        XCTAssertEqual(pb.string(forType: ClipMarkers.html), "<a href=\"\(clean)\">一篇笔记</a>")
        XCTAssertTrue(pb.typeNames().contains(ClipMarkers.own))
        XCTAssertNil(tidier.check(), "自己的改写不再处理")
    }

    func testLeavesEverythingElseAlone() {
        pb.external([(ClipMarkers.plainText, "https://example.com/a?id=1")])
        XCTAssertEqual(tidier.check(), .unchanged)
        pb.external([(ClipMarkers.plainText, "看这个 https://example.com/a?utm_source=1")])
        XCTAssertEqual(tidier.check(), .unchanged, "不只一个网址")
        pb.external([(ClipMarkers.plainText, "https://example.com/a?utm_source=1"), ("public.png", "x")])
        XCTAssertEqual(tidier.check(), .skipped, "带图片")
        pb.external([(ClipMarkers.plainText, "https://example.com/a?utm_source=1"), ("public.file-url", "file:///tmp/a")])
        XCTAssertEqual(tidier.check(), .skipped, "带文件")
        pb.external([(ClipMarkers.plainText, "https://example.com/a?utm_source=1"), ("org.nspasteboard.ConcealedType", "")])
        XCTAssertEqual(tidier.check(), .skipped, "密码管理器")
        pb.external([(ClipMarkers.plainText, "https://example.com/a?utm_source=1"), (ClipMarkers.own, "")])
        XCTAssertEqual(tidier.check(), .skipped, "自己写的")
        front = "com.1password.1password"
        pb.external([(ClipMarkers.plainText, "https://example.com/a?utm_source=1")])
        XCTAssertEqual(tidier.check(), .skipped, "名单 App")
        XCTAssertEqual(pb.writes, 0, "以上都没改写")
    }

    func testSkipCurrentAndBaseline() {
        pb.external([(ClipMarkers.plainText, "https://example.com/a?utm_source=1")])
        XCTAssertTrue(tidier.hasPendingChange)
        tidier.skipCurrent()
        XCTAssertFalse(tidier.hasPendingChange)
        XCTAssertNil(tidier.check())
    }

    /// 历史开着时：同一拍里先清再记，历史只有一条、是干净的
    func testHistoryRecordsOnlyCleanURL() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tidy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        let recorder = ClipRecorder(pasteboard: pb, store: store, frontApp: { "com.apple.Safari" }, excludedApps: { [] })
        pb.external([(ClipMarkers.plainText, "https://www.bilibili.com/video/BV1?spm_id_from=333&vd_source=ab")])
        if case .cleaned(let c)? = tidier.check() { recorder.adopt(changeCount: c) } else { XCTFail("应当改写") }
        XCTAssertEqual(recorder.poll(), .recorded)
        XCTAssertEqual(try store.recentClips().map(\.text), ["https://www.bilibili.com/video/BV1"])
        XCTAssertNil(recorder.poll())
        // 之后 Zapthen 自己写的（带标记、没 adopt）照旧不记
        pb.writeText("https://example.com", own: true)
        XCTAssertEqual(recorder.poll(), .skippedOwn)
        XCTAssertEqual(try store.clipCount(), 1)
    }
}

final class ExcerptChainTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let article = Provenance.Source(title: "文章标题", url: "https://mp.weixin.qq.com/s/abc?scene=1", app: "微信")

    func testSecondExcerptOffersMergeWithinWindow() throws {
        var chain = ExcerptChain()
        XCTAssertEqual(chain.add("第一段", source: article, at: t0), 0)
        XCTAssertNil(chain.merged)
        XCTAssertEqual(chain.add("第二段", source: article, at: t0 + ExcerptChain.window), 1, "正好 10 分钟仍算连续")
        XCTAssertEqual(chain.add("第三段", source: article, at: t0 + ExcerptChain.window + 60), 2)
        let merged = try XCTUnwrap(chain.merged)
        XCTAssertEqual(merged.quote, "“第一段”\n\n“第二段”\n\n“第三段”\n\n🔗 《文章标题》https://mp.weixin.qq.com/s/abc")
        XCTAssertEqual(merged.markdown, "> 第一段\n\n> 第二段\n\n> 第三段\n\n[文章标题](https://mp.weixin.qq.com/s/abc)")
        XCTAssertEqual(merged.html, "<meta charset=\"utf-8\"><blockquote>第一段</blockquote><blockquote>第二段</blockquote><blockquote>第三段</blockquote><p>🔗 <a href=\"https://mp.weixin.qq.com/s/abc\">《文章标题》</a></p>")
    }

    func testGapOverWindowRestarts() {
        var chain = ExcerptChain()
        chain.add("第一段", source: article, at: t0)
        XCTAssertEqual(chain.add("第二段", source: article, at: t0 + ExcerptChain.window + 1), 0)
        XCTAssertEqual(chain.segments, ["第二段"])
    }

    func testDifferentSourceRestarts() {
        var chain = ExcerptChain()
        chain.add("第一段", source: article, at: t0)
        let other = Provenance.Source(title: "另一篇", url: "https://example.com/b", app: "Safari")
        XCTAssertEqual(chain.add("别处一段", source: other, at: t0 + 30), 0)
        XCTAssertEqual(chain.add("又回来", source: article, at: t0 + 60), 0, "中间换过出处就不再连续")
    }

    func testSameURLDifferentTrackersCountsAsSame() {
        var chain = ExcerptChain()
        chain.add("一", source: article, at: t0)
        let again = Provenance.Source(title: "文章标题 - Google Chrome", url: "https://mp.weixin.qq.com/s/abc?click_id=9", app: "Chrome")
        XCTAssertEqual(chain.add("二", source: again, at: t0 + 10), 1)
    }

    func testTitleKeyWithoutURLAndNoSourceNoMerge() {
        var chain = ExcerptChain()
        let titleOnly = Provenance.Source(title: "读书笔记", url: nil, app: "微信读书")
        chain.add("一", source: titleOnly, at: t0)
        XCTAssertEqual(chain.add("二", source: titleOnly, at: t0 + 5), 1)
        XCTAssertEqual(chain.merged?.quote, "“一”\n\n“二”\n\n🔗 《读书笔记》· 微信读书")
        let none = Provenance.Source(title: nil, url: nil, app: "预览")
        chain.add("三", source: none, at: t0 + 6)
        XCTAssertEqual(chain.add("四", source: none, at: t0 + 7), 0, "没有出处不攒")
    }

    func testSameSegmentTwiceAndCap() {
        var chain = ExcerptChain()
        chain.add("同一段", source: article, at: t0)
        XCTAssertEqual(chain.add("同一段 ", source: article, at: t0 + 1), 0, "同一段点两次不算两段")
        for i in 0..<20 { chain.add("段\(i)", source: article, at: t0 + Double(2 + i)) }
        XCTAssertEqual(chain.segments.count, ExcerptChain.maxSegments)
        XCTAssertEqual(chain.segments.last, "段19")
    }
}

final class PasteTargetsTests: XCTestCase {
    private let clip = RichClip.excerpt(texts: ["正文"], source: .init(title: "标题", url: "https://a.com/x", app: nil))

    func testChatApps() {
        for id in ["com.tencent.xinWeChat", "com.tencent.qq", "com.tinyspeck.slackmacgap", "ru.keepcoder.Telegram", "com.apple.MobileSMS"] {
            XCTAssertEqual(PasteTargets.group(for: id), .chat, id)
        }
        XCTAssertEqual(clip.representation(for: .chat, format: .auto), PasteRepresentation(plain: "“正文”\n\n🔗 《标题》https://a.com/x", html: nil))
    }

    func testRichApps() {
        for id in ["com.apple.Notes", "com.apple.iWork.Pages", "com.microsoft.Word", "com.electron.lark", "com.apple.mail", "notion.id"] {
            XCTAssertEqual(PasteTargets.group(for: id), .rich, id)
        }
        let rep = clip.representation(for: .rich, format: .auto)
        XCTAssertEqual(rep.plain, clip.quote)
        XCTAssertEqual(rep.html, clip.html)
    }

    func testMarkdownApps() {
        for id in ["md.obsidian", "abnerworks.Typora", "net.shinyfrog.bear", "com.microsoft.VSCode", "com.apple.dt.Xcode", "com.apple.Terminal",
                   "com.googlecode.iterm2", "com.mitchellh.ghostty", "com.jetbrains.intellij"] {
            XCTAssertEqual(PasteTargets.group(for: id), .markdown, id)
        }
        XCTAssertEqual(clip.representation(for: .markdown, format: .auto), PasteRepresentation(plain: "> 正文\n\n[标题](https://a.com/x)", html: nil))
    }

    func testUnknownAppsGetDefaultMultiType() {
        XCTAssertEqual(PasteTargets.group(for: "com.example.whatever"), .other)
        XCTAssertEqual(PasteTargets.group(for: nil), .other)
        XCTAssertEqual(clip.representation(for: .other, format: .auto).html, clip.html)
    }

    func testFixedFormatsIgnoreTarget() {
        for g in PasteGroup.allCases {
            XCTAssertEqual(clip.representation(for: g, format: .quote), PasteRepresentation(plain: clip.quote, html: clip.html))
            XCTAssertEqual(clip.representation(for: g, format: .markdown), PasteRepresentation(plain: clip.markdown, html: clip.html))
        }
    }

    func testTitledLink() throws {
        let c = try XCTUnwrap(RichClip.titledLink(title: "  一篇 [好] 文章 ", url: "https://a.com/p?utm_source=x&id=2"))
        XCTAssertEqual(c.quote, "《一篇 [好] 文章》https://a.com/p?id=2")
        XCTAssertEqual(c.markdown, "[一篇 \\[好\\] 文章](https://a.com/p?id=2)")
        XCTAssertEqual(c.html, "<meta charset=\"utf-8\"><a href=\"https://a.com/p?id=2\">一篇 [好] 文章</a>")
        let bare = try XCTUnwrap(RichClip.titledLink(title: "https://a.com/p", url: "https://a.com/p"))
        XCTAssertEqual(bare.quote, "https://a.com/p", "标题就是网址时当没有标题")
        XCTAssertNil(RichClip.titledLink(title: "x", url: "javascript:alert(1)"))
    }

    func testParseRoundTrip() throws {
        let sources: [Provenance.Source] = [
            .init(title: "标题", url: "https://a.com/x", app: nil), .init(title: nil, url: "https://a.com/x", app: nil),
            .init(title: "读书笔记", url: nil, app: "微信读书"),
        ]
        for s in sources {
            let one = RichClip.excerpt(texts: ["第一段\n\n还是第一段"], source: s)
            XCTAssertEqual(RichClip.parse(one.quote), one, one.quote)
            let two = RichClip.excerpt(texts: ["一", "二"], source: s)
            XCTAssertEqual(RichClip.parse(two.quote), two, two.quote)
        }
        // 0.32.0：只有标题、既没有网址也没有 App 名，不出出处行，摘录就只是引文
        XCTAssertEqual(RichClip.excerpt(texts: ["一"], source: .init(title: "只有标题", url: nil, app: nil)).quote, "“一”")
        let link = try XCTUnwrap(RichClip.titledLink(title: "标题", url: "https://a.com/x"))
        XCTAssertEqual(RichClip.parse(link.quote), link)
        XCTAssertNil(RichClip.parse("随便复制的一段话"))
        XCTAssertNil(RichClip.parse("“没有出处”"))
        XCTAssertNil(RichClip.parse("“半截\n\n🔗 《标题》https://a.com/x"))
    }
}

final class ClipFormatterTests: XCTestCase {
    private var pb: MultiTypePasteboard!
    private var format = ExcerptFormat.auto
    private var formatter: ClipFormatter!
    private let clip = RichClip.excerpt(texts: ["正文"], source: .init(title: "标题", url: "https://a.com/x", app: nil))

    override func setUp() {
        pb = MultiTypePasteboard()
        formatter = ClipFormatter(pasteboard: pb, format: { [unowned self] in format }, ownBundleID: "dev.local.zapthen")
    }

    func testSwitchesToMarkdownAndBackOnlyWhileStillOurs() {
        formatter.write(clip, targetApp: "com.apple.Safari", own: false)
        XCTAssertEqual(pb.plainText(), clip.quote)
        XCTAssertNotNil(pb.string(forType: ClipMarkers.html))
        XCTAssertFalse(pb.typeNames().contains(ClipMarkers.own), "摘录本身是用户的一次复制，历史要记")
        XCTAssertNil(formatter.frontAppChanged(to: "com.apple.Notes"), "备忘录要的和现在一样，不改写")
        XCTAssertEqual(formatter.frontAppChanged(to: "md.obsidian"), .markdown)
        XCTAssertEqual(pb.plainText(), clip.markdown)
        XCTAssertNil(pb.string(forType: ClipMarkers.html), "Markdown 类不带 HTML")
        XCTAssertTrue(pb.typeNames().contains(ClipMarkers.own))
        XCTAssertTrue(pb.typeNames().contains(ClipMarkers.autoGenerated))
        XCTAssertNil(formatter.frontAppChanged(to: "dev.local.zapthen"), "切到自己不动")
        XCTAssertEqual(formatter.frontAppChanged(to: "com.tencent.xinWeChat"), .chat)
        XCTAssertEqual(pb.plainText(), clip.quote)
        XCTAssertEqual(formatter.frontAppChanged(to: "com.apple.Notes"), .rich)
        XCTAssertEqual(pb.string(forType: ClipMarkers.html), clip.html)
        // 用户又复制了别的：从此不碰
        pb.external([(ClipMarkers.plainText, "别的")])
        let writes = pb.writes
        XCTAssertNil(formatter.frontAppChanged(to: "md.obsidian"))
        XCTAssertEqual(pb.plainText(), "别的")
        XCTAssertEqual(pb.writes, writes)
    }

    func testFixedFormatNeverRewrites() {
        format = .quote
        formatter.write(clip, targetApp: "com.apple.Safari", own: false)
        XCTAssertNil(formatter.frontAppChanged(to: "md.obsidian"))
        XCTAssertEqual(pb.plainText(), clip.quote)
        format = .markdown
        formatter.write(clip, targetApp: "com.apple.Safari", own: false)
        XCTAssertEqual(pb.plainText(), clip.markdown)
        XCTAssertNil(formatter.frontAppChanged(to: "com.tencent.xinWeChat"))
    }

    func testInitialWritePicksTargetGroup() {
        formatter.write(clip, targetApp: "com.apple.Terminal", own: true)
        XCTAssertEqual(pb.plainText(), clip.markdown)
        XCTAssertTrue(pb.typeNames().contains(ClipMarkers.own))
    }

    /// 改写打的 AutoGeneratedType 让自己的历史也不重复记
    func testRecorderDoesNotDoubleRecordRewrites() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fmt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        let recorder = ClipRecorder(pasteboard: pb, store: store, frontApp: { "com.apple.Safari" }, excludedApps: { [] })
        formatter.write(clip, targetApp: "com.apple.Safari", own: false)
        XCTAssertEqual(recorder.poll(), .recorded)
        formatter.frontAppChanged(to: "md.obsidian")
        XCTAssertNotEqual(recorder.poll(), .recorded)
        XCTAssertEqual(try store.recentClips().map(\.text), [clip.quote])
    }
}

final class ClipTidyTelemetryTests: XCTestCase {
    func testClipTidyPropertiesWhitelisted() {
        let events: [TelemetryEvent] = [
            .clipTidy(kind: .linkCleaned), .clipTidy(kind: .titleLink), .clipTidy(kind: .merged, segments: 3),
            .clipTidy(kind: .formatSwitch, target: .markdown), .settingChange(field: .linkClean, value: "off"),
        ]
        for e in events {
            let allowed = TelemetryEvent.allowedKeys[e.name] ?? []
            XCTAssertTrue(Set(e.properties.keys).isSubset(of: allowed), e.name)
            for v in e.properties.values { XCTAssertFalse("\(v)".contains("http"), "不含网址") }
        }
        XCTAssertEqual(TelemetryEvent.clipTidy(kind: .merged, segments: 3).properties["segments"] as? String, "2-3")
        XCTAssertEqual(TelemetryEvent.settingChange(field: .linkClean, value: "off").properties["value"] as? String, "off")
        XCTAssertEqual(TelemetryEvent.settingChange(field: .excerptFormat, value: "auto").properties["value"] as? String, "auto")
    }

    func testLinkCleanDefaultsOnAndExcerptFormatDefaultsAuto() {
        let suite = UserDefaults(suiteName: "zapthen.card11.\(UUID().uuidString)")!
        let s = BarSettings(defaults: suite)
        XCTAssertTrue(s.linkCleanEnabled)
        XCTAssertEqual(s.excerptFormat, .auto)
        s.excerptFormat = .markdown
        XCTAssertEqual(BarSettings(defaults: suite).excerptFormat, .markdown, "0.10.0 明确选过的值照旧")
    }
}
