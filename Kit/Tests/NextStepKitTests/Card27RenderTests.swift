import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit
@testable import ItemsCore

/// 0.27.0 卡 27 离屏出图：视觉方向 A「系统同款」落地后的面板首页（最满）、打字后结果、访达选中 PDF 展开、选中文字小条、粘贴列表、
/// 设置六页、小工具窗口、笔记窗口、批量重命名、结果提示，中英 × 深浅，零窗口上屏。
/// 系统材质（NSVisualEffectView）离屏渲染不出来：测试里 `ZapthenStyle.offscreenMaterial` 自动为 true，面板外壳改画近似层，
/// 再垫一张「桌面」（渐变 + 一扇远处的窗口 + 一块珊瑚色光斑）让半透明看得出来。
/// 设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。
@MainActor
final class Card27RenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card27-render-\(ProcessInfo.processInfo.processIdentifier)")
    }

    private static let installIcon: Void = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("App/Assets.xcassets/AppIcon.appiconset/icon_256x256@2x.png")
        if let img = NSImage(contentsOf: url) { img.setName("AppIcon") }
    }()

    // MARK: 桌面

    private static func hex(_ h: UInt32, _ a: Double = 1) -> Color {
        Color(.sRGB, red: Double((h >> 16) & 255) / 255, green: Double((h >> 8) & 255) / 255, blue: Double(h & 255) / 255, opacity: a)
    }

    /// 给半透明材质一点可透的东西：渐变底、一扇远处的文档窗口、一块珊瑚色光斑
    struct Desktop: View {
        let dark: Bool
        var body: some View {
            ZStack {
                LinearGradient(colors: dark ? [Card27RenderTests.hex(0x1A2232), Card27RenderTests.hex(0x2B2A33), Card27RenderTests.hex(0x3A2E2A)]
                                            : [Card27RenderTests.hex(0xC9D9EA), Card27RenderTests.hex(0xE4E3EA), Card27RenderTests.hex(0xF1E3D3)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                GeometryReader { geo in
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(dark ? Card27RenderTests.hex(0x2A2A2D) : .white)
                        .frame(width: 420, height: 300)
                        .overlay(alignment: .topLeading) {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(0..<9, id: \.self) { i in
                                    RoundedRectangle(cornerRadius: 3).fill(dark ? Color.white.opacity(0.12) : Color.black.opacity(0.10))
                                        .frame(width: CGFloat([300, 260, 340, 180, 320, 280, 220, 330, 150][i]), height: 8)
                                }
                            }.padding(28).padding(.top, 20)
                        }
                        .offset(x: -230, y: 60)
                    Circle().fill(Card27RenderTests.hex(0xF18E7C, dark ? 0.35 : 0.45)).frame(width: 220)
                        .offset(x: geo.size.width - 120, y: geo.size.height - 120)
                }
            }
        }
    }

    // MARK: 出图

    private func capture<V: View>(_ view: V, dark: Bool, lang: String, name: String, size: CGSize? = nil) throws {
        try RenderHarness.capture(view, dark: dark, lang: lang, name: name, size: size)
    }

    /// 面板 / 小条：放在桌面上
    private func onDesktop<V: View>(_ view: V, dark: Bool, lang: String, name: String, pad: CGFloat = 36) throws {
        // 桌面糊一点：近似系统材质「透出来的是模糊后的背景」
        try capture(view.padding(pad).background(Desktop(dark: dark).blur(radius: 9)), dark: dark, lang: lang, name: name)
    }

    // MARK: 数据（沿用卡 26 的示例：系统自带 App 与虚构文字）

    private let now = Date()
    private static let sysApps: [(file: String, zh: String, en: String)] = [
        ("Notes", "备忘录", "Notes"), ("Calendar", "日历", "Calendar"), ("Reminders", "提醒事项", "Reminders"), ("Mail", "邮件", "Mail"),
        ("Messages", "信息", "Messages"), ("Maps", "地图", "Maps"), ("Music", "音乐", "Music"), ("Photos", "照片", "Photos"),
        ("FaceTime", "FaceTime 通话", "FaceTime"), ("Contacts", "通讯录", "Contacts"), ("Books", "图书", "Books"), ("Stocks", "股市", "Stocks"),
        ("Weather", "天气", "Weather"), ("Preview", "预览", "Preview"), ("TextEdit", "文本编辑", "TextEdit"), ("Calculator", "计算器", "Calculator"),
    ]
    private func chips(_ lang: String, count: Int) -> [AppChip] {
        Self.sysApps.compactMap { a -> AppChip? in
            let path = "/System/Applications/\(a.file).app"
            guard FileManager.default.fileExists(atPath: path) else { return nil }
            return AppChip(id: "com.apple.\(a.file)", name: lang == "zh-Hans" ? a.zh : a.en, path: path)
        }.prefix(count).map { $0 }
    }

    private func home(_ lang: String, clip: Bool = true, page: Bool = true, recents: Int = 2, pinned: Int = 3, chipCount: Int = 16,
                      files: [String] = [], fileTools: Set<ToolPlugin> = []) -> PanelHomeModel {
        let zh = lang == "zh-Hans"
        let allPins = [PinnedEntry(kind: .app, name: zh ? "日历" : "Calendar", value: "com.apple.Calendar"),
                       PinnedEntry(kind: .url, name: zh ? "示例看板" : "Example board", value: "https://example.com/board"),
                       PinnedEntry(kind: .shortcut, name: zh ? "整理桌面" : "Tidy desktop", value: "Tidy desktop")]
        var inputs = EntryInputs(
            clipboard: clip ? .init(text: zh ? "下周三下午三点和示例公司的产品评审会" : "Product review with Example Co. next Wednesday at 3 pm", changedAt: now.addingTimeInterval(-40)) : nil,
            clipActions: [.translate, .ask, .flomo, .copy, .google],
            page: page ? EntryPage(target: .web(url: "https://example.com/articles/42", title: zh ? "示例文章：如何写好一份周报" : "Example article: writing a good weekly report"), source: .current, app: "com.apple.Safari") : nil,
            installedBrowsers: BrowserCatalog.all, pinned: Array(allPins.prefix(pinned)))
        func sc(_ i: Int) -> ToolShortcut {
            ToolShortcut(id: "s\(i)", tool: .mortgage, values: ["amount": "\(300 + i * 100)"], title: zh ? "房贷 \(300 + i * 100) 万 30 年" : "Mortgage \(3 + i)M 30 years",
                         answer: i == 0 ? "13,471" : "17,961", plain: i == 0 ? "13471" : "17961", isFavorite: false)
        }
        inputs.toolRecents = (0..<recents).map(sc)
        inputs.filePaths = files
        inputs.fileTools = fileTools
        let entry = EntryModel(inputs, now: now)
        let h = PanelHomeModel(entry: entry, chips: chips(lang, count: chipCount))
        h.appIconPath = { id in id.hasPrefix("com.apple.") ? "/System/Applications/" + String(id.dropFirst("com.apple.".count)) + ".app" : nil }
        return h
    }

    private func panel(_ home: PanelHomeModel) -> PanelRootView {
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = home.entry; model.home = home; model.mode = .home
        return PanelRootView(model: model)
    }

    // MARK: 1. 面板

    func testRenderPanels() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let full = home(lang)
            let c = ToolContext(now: now, timeZone: TimeZone(identifier: "Asia/Shanghai")!, rates: .bundled, holidays: .bundled, language: lang)
            let typedEntry = EntryModel(EntryInputs(), now: now)
            var s = PanelSearchSources(apps: [], now: now, toolContext: c)
            s.webShortcuts = WebShortcutCatalog.builtins
            let typed = PanelHomeModel(entry: typedEntry, sources: s)
            typed.query = zh ? "房贷 300 30年" : "mortgage 300 30 years"
            let all: Set<ToolPlugin> = [.pdf, .pdfImage, .cutout, .rename]
            let pdf = "/Users/example/Documents/" + (zh ? "示例报告.pdf" : "Sample report.pdf")
            let finder = home(lang, clip: false, page: false, recents: 0, files: [pdf], fileTools: all)
            finder.entry.homeExpand()
            let kb = home(lang); kb.gridCursor = 2
            let calcEntry = EntryModel(EntryInputs(), now: now)
            let calc = PanelHomeModel(entry: calcEntry, sources: PanelSearchSources(apps: [], now: now, toolContext: c))
            calc.query = "12*3+4"
            for dark in [false, true] {
                try onDesktop(panel(full), dark: dark, lang: lang, name: "01-面板首页-最满", pad: 8)
                try onDesktop(panel(kb), dark: dark, lang: lang, name: "01b-面板首页-网格键盘选中", pad: 8)
                try onDesktop(panel(typed), dark: dark, lang: lang, name: "02-面板打字后-结果", pad: 8)
                try onDesktop(panel(calc), dark: dark, lang: lang, name: "02b-面板打字后-算式", pad: 8)
                try onDesktop(panel(finder), dark: dark, lang: lang, name: "03-访达选中PDF-展开", pad: 8)
            }
        }
    }

    // MARK: 2. 选中文字小条（放在一页文档的真实选区上）

    struct DocScene: View {
        let dark: Bool
        let zh: Bool
        let bar: BarModel
        var body: some View {
            ZStack(alignment: .topLeading) {
                Desktop(dark: dark)
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(dark ? Card27RenderTests.hex(0x252527) : .white)
                    .frame(width: 620, height: 250)
                    .overlay(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 14) {
                            Text(zh ? "周会记录" : "Weekly notes").font(.system(size: 20, weight: .semibold))
                            HStack(spacing: 0) {
                                Text(zh ? "本周进展顺利。" : "Good progress this week. ")
                                Text(zh ? "下周三下午三点和示例公司开产品评审会" : "Product review with Example Co. next Wednesday at 3 pm")
                                    .background(Color(nsColor: .selectedTextBackgroundColor).opacity(0.5))
                            }
                            Text(zh ? "会前把演示版准备好，资料发到群里。" : "Prepare the demo before then and send the files to the group.")
                        }
                        .font(.system(size: 14)).foregroundStyle(dark ? Color.white.opacity(0.9) : Color.black.opacity(0.85))
                        .padding(.horizontal, 28).padding(.top, 36)
                    }
                    .offset(x: 40, y: 40)
                BarView(model: bar).offset(x: 160, y: 24)
            }
            .frame(width: 720, height: 340)
        }
    }

    func testRenderBar() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let ranking: [ActionID] = [.translate, .ask, .copy, .flomo, .google].filter { _ in true }
            let bar = BarModel(ranking: ranking, count: 5)
            let copyOnly = BarModel(items: [BarItem(action: .copy, label: L("复制这段字"), symbol: "doc.on.doc")])
            copyOnly.showsLabels = true
            for dark in [false, true] {
                try capture(DocScene(dark: dark, zh: zh, bar: bar), dark: dark, lang: lang, name: "04-选中文字小条")
                try onDesktop(BarView(model: copyOnly), dark: dark, lang: lang, name: "04b-小条-带文字", pad: 8)
            }
        }
    }

    // MARK: 3. 粘贴列表、结果提示

    func testRenderClipListAndNotices() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let clips: [(String, String)] = zh
                ? [("示例公司的报价方案 v3，周五前给对方回复", "com.apple.Notes"), ("https://www.example.com/products/zapthen", "com.apple.Safari"), ("会议纪要：下周二上午评审，需要准备三页材料", "com.apple.Notes")]
                : [("Example Co. pricing proposal v3, reply before Friday", "com.apple.Notes"), ("https://www.example.com/products/zapthen", "com.apple.Safari"), ("Meeting notes: review next Tuesday, three pages needed", "com.apple.Notes")]
            let items = clips.enumerated().map { ClipItem(id: Int64($0.offset + 1), text: $0.element.0, app: $0.element.1, timestamp: now.addingTimeInterval(-Double($0.offset * $0.offset + 1) * 90), useCount: 0) }
            let snippets = [SnippetRecord(id: "s0", title: zh ? "常用回复：收到" : "Reply: received", body: zh ? "收到，我看完后今天回复你。" : "Got it, I will reply today.", isSecret: false, pinned: true, order: 0),
                            SnippetRecord(id: "s1", title: zh ? "测试令牌" : "Test token", body: "demo-secret-value-0000", isSecret: true, pinned: true, order: 1)]
            let list = ClipListModel(historyEnabled: true, currentPreview: zh ? "下周三下午三点和示例公司开产品评审会" : "Product review with Example Co. next Wednesday", currentHidden: false,
                                     clips: items, snippets: snippets, now: now)
            let clipModel = PanelModel(selection: "", sourceApp: nil, ranking: [])
            clipModel.clips = list; clipModel.mode = .clips
            let actionModel = PanelModel(selection: zh ? "下周三下午三点和示例公司开产品评审会" : "Product review with Example Co. next Wednesday at 3 pm", sourceApp: zh ? "备忘录" : "Notes",
                                         ranking: [.translate, .ask, .copy, .flomo, .google])
            let notice = PanelModel(selection: "", sourceApp: nil, ranking: [])
            notice.mode = .notice(L("已摘录，带上了出处"))
            notice.noticeAction = NoticeAction(label: L("连同前面 %lld 段一起", 2)) {}
            for dark in [false, true] {
                try onDesktop(PanelRootView(model: clipModel), dark: dark, lang: lang, name: "05-粘贴列表", pad: 8)
                try onDesktop(PanelRootView(model: actionModel), dark: dark, lang: lang, name: "05b-选中文字面板-动作列表", pad: 8)
                try onDesktop(PanelRootView(model: notice), dark: dark, lang: lang, name: "09-结果提示", pad: 8)
            }
        }
    }

    // MARK: 4. 设置六页（窗口自己的底，不垫桌面）

    func testRenderSettingsPages() throws {
        _ = Self.installIcon
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-c27-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        let login = SettingsView.LoginItemHook(isEnabled: { true }, set: { _ in true })
        let update = SettingsView.UpdateHook(autoCheck: { true }, setAutoCheck: { _ in }, lastCheck: { self.now.addingTimeInterval(-3600 * 5) }, checkNow: {}, version: "0.27.0")
        let all: [PermissionItem: PermissionStatus] = [.accessibility: .granted, .reminders: .granted, .notes: .granted, .fullDisk: .granted]
        let heights: [SettingsRootView.Page: CGFloat] = [.general: 1120, .selection: 1620, .panel: 940, .clipboard: 720, .tools: 1840, .ai: 720]
        let names: [SettingsRootView.Page: String] = [.general: "06a-设置-通用", .selection: "06b-设置-选中文字", .panel: "06c-设置-随手面板",
                                                       .clipboard: "06d-设置-剪贴板与笔记", .tools: "06e-设置-小工具", .ai: "06f-设置-AI与翻译"]
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let suite = UserDefaults(suiteName: "zapthen.c27.\(UUID().uuidString)")!
            suite.set(true, forKey: BarSettings.rightPressKey)
            suite.set(true, forKey: BarSettings.clipHistoryKey)
            suite.set(true, forKey: OnboardingState.doneKey)
            let ps = PinnedEntryStore(defaults: suite)
            _ = ps.add(PinnedEntry(kind: .app, name: zh ? "日历" : "Calendar", value: "com.apple.iCal"))
            _ = ps.add(PinnedEntry(kind: .url, name: zh ? "示例看板" : "Example board", value: "https://example.com/board"))
            _ = ps.add(PinnedEntry(kind: .shortcut, name: zh ? "整理桌面" : "Tidy desktop", value: "Tidy desktop"))
            let plugins = ToolPluginsModel(store: ToolPluginStore(defaults: suite))
            for p in [ToolPlugin.fx, .mortgage, .pdf, .image] { plugins.set(p, true) }
            let clip = ClipboardSettingsModel(store: store, vault: MemoryVault(), defaults: suite)
            let cfg = dir.appendingPathComponent("\(lang)-actions.json")
            func root(_ page: SettingsRootView.Page, _ h: CGFloat) -> SettingsRootView {
                SettingsRootView(make: { SettingsView(section: $0, defaults: suite, login: login, update: update, hasCredential: { _ in true }, packReady: true,
                                                      packStatus: { true }, clipboard: clip, rightTapConflicts: { [] }, onboarding: false) },
                                 model: ActionsSettingsModel(store: ActionConfigStore(url: cfg), defaults: suite),
                                 library: ExtensionLibraryModel(store: ExtensionCatalogStore(cacheURL: dir.appendingPathComponent("\(lang)-ext.json"), fetch: { _ in throw URLError(.notConnectedToInternet) }), catalog: .builtin),
                                 ai: AIAccessModel(store: store, helperPath: "/Applications/Zapthen.app/Contents/Helpers/zapthen-mcp"), page: page, height: h,
                                 permissions: PermissionsModel(initial: all, autoRefresh: false), tryPanel: { _ in }, plugins: plugins)
            }
            for dark in [false, true] {
                for page in SettingsRootView.Page.allCases where heights[page] != nil {
                    try capture(root(page, heights[page]!), dark: dark, lang: lang, name: names[page]!)
                }
            }
        }
    }

    // MARK: 5. 小工具窗口、笔记与剪贴板窗口、批量重命名、结果提示

    private func toolsModel(_ ctx: ToolContext) -> ToolsWindowModel {
        let suite = UserDefaults(suiteName: "zapthen.c27.tools.\(UUID().uuidString)")!
        let pad = CalcPadModel(store: CalcPadStore(defaults: suite), initialText: "")
        let ps = ToolPluginStore(defaults: suite)
        for p in ToolPlugin.daily { ps.set(p, true) }
        return ToolsWindowModel(store: ToolsPrefsStore(defaults: suite), calc: pad, plugins: ToolPluginsModel(store: ps), context: { ctx })
    }

    func testRenderToolsWindows() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let tz = TimeZone(identifier: "Asia/Shanghai")!
            var cal = Calendar(identifier: .gregorian); cal.timeZone = tz
            let c = ToolContext(now: cal.date(from: DateComponents(year: 2026, month: 10, day: 29, hour: 12))!, timeZone: tz, rates: .bundled, holidays: .bundled, language: lang)
            let mortgage = toolsModel(c)
            mortgage.open(.mortgage, values: ["type": "commercial", "method": "annuity", "amount": "300", "years": "30", "crate": "3.5"])
            mortgage.showTable = true
            let calc = toolsModel(c)
            calc.calc.text = "// \(zh ? "报销" : "expenses")\nprice = 128\nprice * 3\nans + 15.5\n5 km \(zh ? "转" : "to") mi"
            calc.open(.calc, values: nil)
            let errors = toolsModel(c)
            errors.open(.mortgage, values: ["type": "commercial", "method": "annuity", "amount": "300", "years": "2.5", "crate": "31"])
            for dark in [false, true] {
                try capture(ToolsWindowView(model: mortgage), dark: dark, lang: lang, name: "07a-小工具窗口-房贷", size: CGSize(width: 780, height: 760))
                try capture(ToolsWindowView(model: calc), dark: dark, lang: lang, name: "07b-小工具窗口-自由计算", size: CGSize(width: 780, height: 560))
                try capture(ToolsWindowView(model: errors), dark: dark, lang: lang, name: "07c-小工具窗口-字段出错", size: CGSize(width: 780, height: 560))
            }
        }
    }

    private func gradientPNG(_ w: Int, _ h: Int, _ a: NSColor, _ b: NSColor) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGradient(starting: a, ending: b)?.draw(in: NSRect(x: 0, y: 0, width: w, height: h), angle: 35)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    func testRenderLibraryWindows() throws {
        _ = Self.installIcon
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            for tab in [LibraryWindowTab.clipboard, .notes, .snippets] {
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-c27-lib-\(UUID().uuidString)")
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
                text(zh ? "示例公司的报价方案 v3，周五前给对方回复" : "Example Co. pricing proposal v3, reply before Friday", "com.apple.Notes", ago: 9_000)
                pb.setImage(gradientPNG(900, 560, NSColor(calibratedRed: 0.95, green: 0.55, blue: 0.40, alpha: 1), NSColor(calibratedRed: 0.40, green: 0.35, blue: 0.75, alpha: 1)))
                front = "com.apple.Safari"; clock = now.addingTimeInterval(-5_400); rec.poll()
                text("https://www.example.com/products/zapthen", "com.apple.Safari", ago: 3_000)
                text(zh ? "会议纪要：下周二上午评审，需要准备三页材料" : "Meeting notes: review next Tuesday morning, three pages needed", "com.apple.Notes", ago: 300)
                _ = try store.saveNote(NoteDraft(text: zh ? "# 周五前给示例公司回报价\n要点：含税、分两期付款\n- [x] 确认含税\n- [ ] 发出报价" : "# Send Example Co. the quote before Friday\nKey points: tax included, two payments\n- [x] Confirm tax\n- [ ] Send the quote"),
                                       app: "com.apple.Safari", page: PageRef(title: zh ? "示例报价单" : "Example quote sheet", url: "https://www.example.com/quote"), now: now.addingTimeInterval(-600))
                _ = try store.saveNote(NoteDraft(text: zh ? "想法：把常用回复存成片段" : "Idea: keep common replies as snippets"), app: nil, page: nil, now: now.addingTimeInterval(-7_200))
                let suite = UserDefaults(suiteName: "zapthen.c27.lib.\(UUID().uuidString)")!
                suite.set(true, forKey: BarSettings.clipHistoryKey)
                let model = LibraryModel(store: store, vault: MemoryVault(), defaults: suite, now: { self.now }, tab: tab)
                for (t, b, secret) in [(zh ? "常用回复：收到" : "Reply: received", zh ? "收到，我看完后今天回复你。" : "Got it, I will reply today.", false),
                                       (zh ? "公司地址" : "Office address", zh ? "示例路 88 号\n示例大厦 12 层" : "88 Example Road\nExample Tower, 12F", false),
                                       (zh ? "测试令牌" : "Test token", "demo-secret-value-0000", true)] {
                    _ = model.service.add(title: t, body: b, isSecret: secret, pinned: true)
                }
                model.reload()
                switch tab {
                case .clipboard: model.selection = [try XCTUnwrap(model.rows.first { $0.shape == .image }).id]
                case .notes: model.selection = [try XCTUnwrap(model.rows.first).id]
                default: model.selection = [try XCTUnwrap(model.snippets.first { $0.isSecret }).id]
                }
                let names: [LibraryWindowTab: String] = [.clipboard: "08a-窗口-剪贴板", .notes: "08b-窗口-笔记", .snippets: "08c-窗口-片段"]
                for dark in [false, true] { try capture(LibraryView(model: model), dark: dark, lang: lang, name: names[tab]!, size: CGSize(width: 900, height: 620)) }
            }
        }
    }

    func testRenderBatchRename() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-c27-rn-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let sub = dir.appendingPathComponent(lang); try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            let urls = try (1...6).map { i -> URL in
                let u = sub.appendingPathComponent("IMG_\(String(format: "%04d", 20 + i * 3)).jpg"); try "x".write(to: u, atomically: true, encoding: .utf8); return u
            }
            let m = BatchRenameModel(urls: urls, journal: RenameJournal(directory: sub.appendingPathComponent("j")))
            m.rule.mode = .sequence; m.rule.base = zh ? "旅行" : "Trip"; m.rule.digits = 2
            for dark in [false, true] { try capture(BatchRenameView(model: m).background(Color(nsColor: .windowBackgroundColor)), dark: dark, lang: lang, name: "08d-批量重命名窗口") }
        }
    }

    func testRenderResultAndAIPanels() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let text = zh ? "本周五 15:00\n会议室 B 座 12 层\n请带上笔记本电脑" : "Friday 15:00\nRoom 12, Building B\nPlease bring your laptop"
            let result = ToolResultModel(title: L("识别出的文字"), symbol: "text.viewfinder", body: .text(text, detail: nil),
                                         buttons: [ToolResultModel.Button(id: "c", title: L("复制"), symbol: "doc.on.doc", primary: true) {}, ToolResultModel.Button(id: "n", title: L("记成笔记"), symbol: "note.text") {}])
            let ocr = PanelModel(selection: "", sourceApp: nil, ranking: [])
            ocr.toolResult = result; ocr.mode = .tool
            for dark in [false, true] { try onDesktop(PanelRootView(model: ocr), dark: dark, lang: lang, name: "09b-结果提示-识别结果", pad: 8) }
        }
    }
}
