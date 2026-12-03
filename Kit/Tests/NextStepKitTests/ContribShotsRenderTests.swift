import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit
@testable import ItemsCore

/// 2026-11-28 投稿配图（异次元软件世界）：简体中文 · 浅色 · 全部示例数据。一律离屏，零窗口上屏、无声音。
/// 写到 `NEXTSTEP_RENDER_DIR/zh-Hans/<name>-light.png`。
@MainActor
final class ContribShotsRenderTests: XCTestCase {
    override func setUp() { Localizer.languageOverride = "zh-Hans" }
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private let now = Date()
    private static let sysFiles = ["Notes", "Calendar", "Reminders", "Mail", "Messages", "Maps", "Music", "Photos"]
    private static let sysNames = ["备忘录", "日历", "提醒事项", "邮件", "信息", "地图", "音乐", "照片"]

    private static let installIcon: Void = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("App/Assets.xcassets/AppIcon.appiconset/icon_256x256@2x.png")
        if let img = NSImage(contentsOf: url) { img.setName("AppIcon") }
    }()

    private func homeModel(query: String) -> PanelHomeModel {
        let chips = zip(Self.sysFiles, Self.sysNames).map { f, n in AppChip(id: "com.apple.\(f)", name: n, path: "/System/Applications/\(f).app") }
        var entries = zip(Self.sysFiles, Self.sysNames).map { f, n in
            AppEntry(path: "/System/Applications/\(f).app", bundleID: "com.apple.\(f)", names: [n])
        }
        entries.insert(AppEntry(path: "/Applications/WeChat.app", bundleID: "com.tencent.xinWeChat", names: ["微信", "WeChat"]), at: 0)
        let inputs = EntryInputs(
            clipboard: .init(text: "下周三下午三点和示例公司的产品评审会", changedAt: now.addingTimeInterval(-40)),
            clipActions: [.translate, .ask, .flomo, .copy, .google],
            page: EntryPage(target: .web(url: "https://example.com/articles/42", title: "示例文章：如何写好一份周报"), source: .current, app: "com.apple.Safari"),
            installedBrowsers: BrowserCatalog.all,
            pinned: [PinnedEntry(kind: .url, name: "示例看板", value: "https://example.com/board")])
        let entry = EntryModel(inputs, now: now)
        let sources = PanelSearchSources(apps: entries, appBonus: [:], entryRows: entry.rows, clips: [], now: now)
        let home = PanelHomeModel(entry: entry, chips: chips, sources: sources)
        home.query = query
        return home
    }

    private func panel(_ home: PanelHomeModel) -> some View {
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = home.entry; model.home = home; model.mode = .home
        return PanelRootView(model: model)
    }

    func testRenderSearches() throws {
        _ = Self.installIcon
        let cases: [(String, String)] = [
            ("02-搜微信", "wx"), ("03-算式", "12*3+4"), ("04-蓝牙", "蓝牙"),
            ("08a-小工具-周末", "今年还剩几个周末"), ("08b-小工具-春节", "距离春节还有几天"),
            ("08c-小工具-今年", "今年还剩几天"), ("08d-小工具-房贷", "房贷 100万 30年 3.5%"),
        ]
        for (name, q) in cases {
            let home = homeModel(query: q)
            print("QUERY \(q) -> \(home.results.map { "\($0.kind.rawValue):\($0.title)" })")
            try RenderHarness.onDesktop(panel(home), dark: false, lang: "zh-Hans", name: name)
        }
    }

    // 选中文字小条：连同一页示例文档
    struct Scene: View {
        let title: String, before: String, selected: String, after: String
        let bar: BarModel
        var body: some View {
            ZStack(alignment: .topLeading) {
                Card27RenderTests.Desktop(dark: false)
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white)
                    .frame(width: 620, height: 290)
                    .overlay(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 14) {
                            Text(title).font(.system(size: 20, weight: .semibold))
                            Text(before)
                            Text(selected).background(Color(nsColor: .selectedTextBackgroundColor).opacity(0.5)).padding(.top, 44)
                            Text(after)
                        }
                        .font(.system(size: 14)).foregroundStyle(Color.black.opacity(0.85))
                        .padding(.horizontal, 28).padding(.top, 36)
                    }
                    .offset(x: 40, y: 40)
                BarView(model: bar).offset(x: 110, y: 132)
            }
            .frame(width: 720, height: 380)
        }
    }

    func testRenderBars() throws {
        let zhText = "记得周五下午 3 点前把报销单交给财务。"
        let zhRank = Ranker.rank(profile: ContentClassifier.classify(zhText), app: "com.apple.Notes", selection: zhText).map(\.action)
        print("RANK zh \(zhRank.map(\.rawValue))")
        try RenderHarness.capture(Scene(title: "本周待办", before: "周会上定了三件事，其余的下周再排。", selected: zhText,
                                        after: "报销单在共享盘的「示例报销」文件夹里。", bar: BarModel(ranking: zhRank, count: 6)),
                                  dark: false, lang: "zh-Hans", name: "05-选中句子小条")
        let enText = "serendipity"
        let enRank = Ranker.rank(profile: ContentClassifier.classify(enText), app: "com.apple.Safari", selection: enText).map(\.action)
        print("RANK en \(enRank.map(\.rawValue))")
        try RenderHarness.capture(Scene(title: "Reading notes", before: "The discovery felt like pure luck. The team called it", selected: enText,
                                        after: "and wrote it on the whiteboard.", bar: BarModel(ranking: enRank, count: 6)),
                                  dark: false, lang: "zh-Hans", name: "06a-选中单词小条")
    }

    func testRenderTranslateCard() async throws {
        _ = Self.installIcon
        let ask = AskModel(kind: .translate, client: FakeStreamer(pieces: ["意外发现美好事物的运气；", "机缘巧合。"]),
                           initialMessages: [.init(role: "user", content: "serendipity")])
        ask.start()
        for _ in 0..<200 where ask.isStreaming { try await Task.sleep(nanoseconds: 10_000_000) }
        let m = PanelModel(selection: "serendipity", sourceApp: "com.apple.Safari", ranking: [.translate])
        m.ask = ask; m.mode = .ask(.translate)
        try RenderHarness.onDesktop(PanelRootView(model: m), dark: false, lang: "zh-Hans", name: "06b-翻译结果卡", pad: 60)
    }

    func testRenderSettingsGeneral() throws {
        _ = Self.installIcon
        let cfg = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-contrib-cfg-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: cfg) }
        let suite = UserDefaults(suiteName: "zapthen.contrib.\(UUID().uuidString)")!
        BarSettings(defaults: suite).rightPressEnabled = true
        let model = ActionsSettingsModel(store: ActionConfigStore(url: cfg.appendingPathComponent("a.json")), defaults: suite)
        let root = SettingsRootView(make: { SettingsView(section: $0, defaults: suite, packReady: true, packStatus: { true }) },
                                    model: model, library: ExtensionLibraryModel(), page: .panel, height: 760)
        try RenderHarness.capture(root, dark: false, lang: "zh-Hans", name: "09-设置-随手面板")
    }

    private func sample(_ w: Int, _ h: Int, _ a: NSColor, _ b: NSColor) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGradient(starting: a, ending: b)?.draw(in: NSRect(x: 0, y: 0, width: w, height: h), angle: 35)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    func testRenderLibraryCleanLink() throws {
        _ = Self.installIcon
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-contrib-fixture-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        store.excludedApps = { [] }
        var clock = now.addingTimeInterval(-3_600 * 5)
        let pb = FakeClipPasteboard()
        var front: String? = "com.apple.Safari"
        let rec = ClipRecorder(pasteboard: pb, store: store, frontApp: { front }, excludedApps: { [] }, now: { clock })
        rec.baseline()
        func text(_ t: String, _ app: String, ago: TimeInterval) { front = app; clock = now.addingTimeInterval(-ago); pb.set(t, types: [ClipMarkers.plainText]); rec.poll() }
        text("示例公司的报价方案 v3，周五前给对方回复", "com.apple.Notes", ago: 9_000)
        text("https://www.example.com/articles/42", "com.apple.Safari", ago: 3_000)
        text("会议纪要：下周二上午评审，需要准备三页材料", "com.apple.Notes", ago: 1_200)
        text("https://www.example.com/products/zapthen", "com.apple.Safari", ago: 300)
        let names = ["com.apple.Notes": "备忘录", "com.apple.Safari": "Safari浏览器"]
        for var r in try store.items.all(kinds: [.clip]) { if let app = r.app, let n = names[app] { r.appName = n; try store.items.put(r) } }
        let suite = UserDefaults(suiteName: "zapthen.contrib.lib.\(UUID().uuidString)")!
        suite.set(true, forKey: BarSettings.clipHistoryKey)
        let model = LibraryModel(store: store, vault: MemoryVault(), defaults: suite, now: { [now] in now }, tab: .clipboard)
        model.reload()
        model.selection = [try XCTUnwrap(model.rows.first).id]
        try RenderHarness.capture(LibraryView(model: model), dark: false, lang: "zh-Hans", name: "10-剪贴板-干净链接", size: CGSize(width: 900, height: 620))
    }

    // MARK: 2026-12-01 APPSO 投稿配图（对比稿）· 图 01～08：简体中文 · 浅色 · 示例数据 · 全部离屏

    private func apsoRank(_ text: String, app: String, config: ActionConfig = .default, fromImage: Bool = false) -> [ActionID] {
        let ranked = Ranker.rank(profile: ContentClassifier.classify(text), app: app, config: config, selection: text, fromImage: fromImage)
            .map(\.action).filter { $0 != .flomo }      // 新装机没配 flomo：App 里 usable() 会把它筛掉，小条上没有
        return DevToolDetector.inject(into: ranked, text: text)
    }

    private func wechatRemarkConfig() -> ActionConfig {
        var cfg = ActionConfig.default
        let a = AIPresets.action(forPreset: AIPresets.wechatRemarkID)!
        cfg.custom = [a]; cfg.order += [a.id]
        return cfg
    }

    /// 图 01：同一位置依次选中四段字，小条第一个按钮跟着变（排序走真的 Ranker + DevToolDetector）
    func testRenderApsoFig01() throws {
        let samples: [(String, String)] = [
            ("g01-1-单词", "serendipity"),
            ("g01-2-待办", "记得周五下午 3 点前把报销单交给财务"),
            ("g01-3-网址", "https://example.com/weekly-report"),
            ("g01-4-JSON", #"{"项目":"周会","人数":8,"待办":["改稿","报销"]}"#),
        ]
        for (name, text) in samples {
            let rank = apsoRank(text, app: "com.apple.Notes")
            let cat = ActionCatalog.builtin
            print("APSO01 \(name) -> \(rank.prefix(6).map { cat.shortTitle($0) })")
            try RenderHarness.capture(ApsoDocScene(title: "本周整理", note: "周会纪要，下面这一行是刚选中的", selected: text, first: "第一个按钮：" + cat.shortTitle(rank[0]),
                                                  bar: BarModel(ranking: rank, count: 5)),
                                      dark: false, lang: "zh-Hans", name: name, size: CGSize(width: 480, height: 215), scale: 4)
        }
    }

    /// 图 02：名片图片上按住右键 → 识别 → 小条（微信备注排第一）→ 备注结果
    func testRenderApsoFig02() throws {
        _ = Self.installIcon
        let cfg = wechatRemarkConfig()
        let ocr = "星河数据\n周明远\n产品经理\n手机 138 0000 1234\nmingyuan.zhou@example.com"
        let rank = apsoRank(ocr, app: "com.apple.Preview", config: cfg, fromImage: true)
        let cat = ActionCatalog(config: cfg)
        print("APSO02 -> \(rank.prefix(6).map { cat.shortTitle($0) })")
        XCTAssertEqual(cat.shortTitle(rank[0]), "微信备注")
        let bar = BarModel(ranking: rank, count: 5, catalog: cat)
        let remark = try XCTUnwrap(WeChatRemark.clean("周明远|星河数据|产品"))
        print("APSO02 remark = \(remark.text)")
        let r = AIResultModel(title: L("微信备注"), symbol: "person.text.rectangle", state: .copied(text: remark.text, note: remark.truncated ? "截短" : nil))
        let m = PanelModel(selection: "", sourceApp: nil, ranking: []); m.aiResult = r; m.mode = .ai
        let result = AnyView(PanelRootView(model: m))
        let size = CGSize(width: 700, height: 310)
        for (name, step) in [("g02-1-按住右键", ApsoCardStep.press), ("g02-2-识别", .recognizing), ("g02-3-小条", .bar), ("g02-4-备注", .result)] {
            try RenderHarness.capture(ApsoCardScene(step: step, first: "第一个按钮：" + cat.shortTitle(rank[0]), bar: bar, result: result),
                                      dark: false, lang: "zh-Hans", name: name, size: size, scale: 3)
        }
    }

    /// 图 03：选中英文单词 → 翻译排第一 → 译文卡
    func testRenderApsoFig03() async throws {
        _ = Self.installIcon
        let rank = apsoRank("serendipity", app: "com.apple.Safari")
        let ask = AskModel(kind: .translate, client: FakeStreamer(pieces: ["意外发现美好事物的运气；", "机缘巧合。"]),
                           initialMessages: [.init(role: "user", content: "serendipity")])
        ask.start()
        for _ in 0..<200 where ask.isStreaming { try await Task.sleep(nanoseconds: 10_000_000) }
        let m = PanelModel(selection: "serendipity", sourceApp: "com.apple.Safari", ranking: [.translate]); m.ask = ask; m.mode = .ask(.translate)
        try RenderHarness.capture(ApsoTranslateScene(first: "第一个按钮：" + ActionCatalog.builtin.shortTitle(rank[0]), bar: BarModel(ranking: rank, count: 5), card: AnyView(PanelRootView(model: m))),
                                  dark: false, lang: "zh-Hans", name: "g03-翻译", size: CGSize(width: 1010, height: 560))
    }

    /// 图 04：面板里打「月供 8000 能贷多少」（数字由真实小工具算出）
    func testRenderApsoFig04() throws {
        _ = Self.installIcon
        let home = homeModel(query: "月供 8000 能贷多少")
        print("APSO04 -> \(home.results.prefix(3).map { "\($0.kind.rawValue):\($0.title)" })")
        try RenderHarness.capture(panel(home).padding(90).background(ApsoBackdrop()), dark: false, lang: "zh-Hans", name: "g04-月供")
    }

    /// 图 05：输入框里按住右键，粘贴小列表
    func testRenderApsoFig05() throws {
        _ = Self.installIcon
        let c = now
        let clips = [
            ClipItem(id: 1, text: "https://example.com/weekly-report", app: "com.apple.Safari", timestamp: c.addingTimeInterval(-120), useCount: 0),
            ClipItem(id: 2, text: "改稿意见：第二段太长，建议拆成两段", app: "com.apple.Notes", timestamp: c.addingTimeInterval(-780), useCount: 0),
            ClipItem(id: 3, text: "报销单编号 BX-20261201-07", app: "com.apple.Notes", timestamp: c.addingTimeInterval(-2_400), useCount: 0),
        ]
        let snippets = [
            SnippetRecord(id: "s1", title: "公司地址", body: "示例市示例区示例路 88 号 星河大厦 12 层", isSecret: false, pinned: true, order: 0, abbr: "dz"),
            SnippetRecord(id: "s2", title: "开票抬头", body: "示例公司 财务部", isSecret: false, pinned: true, order: 1, abbr: "kp"),
        ]
        let list = ClipListModel(historyEnabled: true, currentPreview: "周会纪要已发到群里", clips: clips, snippets: snippets, now: c, pasteTargetName: "信息")
        let m = PanelModel(selection: "", sourceApp: nil, ranking: []); m.clips = list; m.mode = .clips
        try RenderHarness.capture(ApsoPasteScene(list: AnyView(PanelRootView(model: m))), dark: false, lang: "zh-Hans", name: "g05-粘贴列表", size: CGSize(width: 720, height: 590), scale: 3)
    }

    /// 图 06：复制前后链接对比（清洁结果由真实 LinkCleaner 算出，下半是真实剪贴板窗口）
    func testRenderApsoFig06() throws {
        _ = Self.installIcon
        let dirty = "https://www.example.com/articles/42?utm_source=wechat&utm_medium=share&utm_campaign=weekly&id=42"
        let clean = try XCTUnwrap(LinkCleaner.cleaned(dirty))
        print("APSO06 clean = \(clean)")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-apso-fixture-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        store.excludedApps = { [] }
        var clock = now.addingTimeInterval(-3_600 * 3)
        let pb = FakeClipPasteboard()
        var front: String? = "com.apple.Notes"
        let rec = ClipRecorder(pasteboard: pb, store: store, frontApp: { front }, excludedApps: { [] }, now: { clock })
        rec.baseline()
        func text(_ t: String, _ app: String, ago: TimeInterval) { front = app; clock = now.addingTimeInterval(-ago); pb.set(t, types: [ClipMarkers.plainText]); rec.poll() }
        text("会议纪要：下周二上午评审，需要准备三页材料", "com.apple.Notes", ago: 1_800)
        text(clean, "com.apple.Safari", ago: 60)
        let names = ["com.apple.Notes": "备忘录", "com.apple.Safari": "Safari浏览器"]
        for var r in try store.items.all(kinds: [.clip]) { if let app = r.app, let n = names[app] { r.appName = n; try store.items.put(r) } }
        let suite = UserDefaults(suiteName: "zapthen.apso.lib.\(UUID().uuidString)")!
        suite.set(true, forKey: BarSettings.clipHistoryKey)
        let model = LibraryModel(store: store, vault: MemoryVault(), defaults: suite, now: { [now] in now }, tab: .clipboard)
        model.reload()
        model.selection = [try XCTUnwrap(model.rows.first).id]
        print("APSO06 first row = \(model.rows.first.map { String(describing: $0) } ?? "-")")
        let lib = AnyView(LibraryView(model: model).frame(width: 792, height: 470))
        try RenderHarness.capture(ApsoLinkCompare(dirty: dirty, clean: clean, library: lib), dark: false, lang: "zh-Hans", name: "g06-链接前后")
    }

    /// 图 07：设置里「让 AI 读到你记下的东西」+ 接入 Claude（只渲染 Zapthen 自己的设置页，配置展开）
    func testRenderApsoFig07() throws {
        _ = Self.installIcon
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-apso-ai-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        try store.items.setAIAccess(true)
        let ai = AIAccessModel(store: store, helperPath: "/Applications/Zapthen.app/Contents/Helpers/zapthen-mcp")
        ai.reload()
        let page = SettingsScroll(title: L("AI 与翻译"), subtitle: L("「问一下」和翻译用什么、让哪些 AI 读到你记下的东西")) {
            AIAccessGroups(model: ai, configOpen: .constant(true))
        }
        .frame(width: 594, height: 640).background(ZapthenStyle.pageBackground).tint(ZapthenStyle.controlTint)
        try RenderHarness.capture(page, dark: false, lang: "zh-Hans", name: "g07-设置-接给Claude", scale: 3)
    }

    /// 图 08：设置 → 菜单栏页（名单里的图标全是示意：系统自带 App + 系统图标）
    func testRenderApsoFig08() async throws {
        _ = Self.installIcon
        let suite = UserDefaults(suiteName: "zapthen.apso.mb.\(UUID().uuidString)")!
        func app(_ name: String, _ file: String, _ x: CGFloat) -> MenuBarIcon { MenuBarIcon(id: "/System/Applications/\(file).app", name: name, x: x) }
        let notes = app("备忘录", "Notes", 100), cal = app("日历", "Calendar", 200), music = app("音乐", "Music", 300)
        let reminders = app("提醒事项", "Reminders", 400), photos = app("照片", "Photos", 500)
        func sys(_ i: MenuBarSystemItem) -> MenuBarIcon { MenuBarIcon(id: i.id, name: i.title, x: 100_000 + CGFloat(i.rawValue)) }
        let hidden = [reminders, photos, sys(.bluetooth), sys(.wifi), sys(.battery)]
        suite.set(try JSONEncoder().encode(hidden), forKey: MenuBarTidyState.rememberedKey)
        suite.set(true, forKey: MenuBarTidyState.inputMenuFixKey); suite.set(true, forKey: MenuBarTidyState.systemDefaultKey)
        let state = MenuBarTidyState(defaults: suite, reader: { ([notes, cal, music, reminders, photos], nil, true) })
        state.useList(onChange: {})
        try await Task.sleep(nanoseconds: 600_000_000)
        let plugins = ToolPluginsModel(store: ToolPluginStore(defaults: suite))
        plugins.set(.menuBarTidy, true)
        print("APSO08 shown=\(state.icons.shown.map(\.name)) hidden=\(state.icons.hidden.map(\.name))")
        let page = MenuBarSettingsPage(plugins: plugins, state: state)
            .frame(width: 594, height: 760).background(ZapthenStyle.pageBackground).tint(ZapthenStyle.controlTint)
        try RenderHarness.capture(page, dark: false, lang: "zh-Hans", name: "g08-设置-菜单栏", scale: 3)
    }
}
