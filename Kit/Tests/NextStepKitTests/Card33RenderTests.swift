import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit
@testable import ItemsCore

/// 0.33.0 卡 33 离屏出图：文件架视图（常用 3 + 临时 4，其中 1 个「放了 7 天」）、面板打「名片」出文件行、行展开动作、发送展开（示例聊天 App）、
/// 拖到菜单栏主图标的落点提示、访达动作里的「放进文件架」、改名、撤销提示、设置「文件架」一组。中英 × 深浅，零窗口上屏。
/// 示例文件名全是虚构的（示例公司介绍.pdf、名片-示例.png…），文件建在临时目录里只为取系统图标；聊天 App 只有「示例聊天 A / B / C」。
/// 设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。
@MainActor
final class Card33RenderTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_700_000)

    override func setUp() { NewMarkCenter.shared.autoView = false }
    override func tearDown() {
        Localizer.languageOverride = "zh-Hans"
        NewMarkCenter.shared.autoView = true
        NewMarkCenter.shared.state = nil
    }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card33-render-\(ProcessInfo.processInfo.processIdentifier)")
    }

    private func capture<V: View>(_ view: V, dark: Bool, lang: String, name: String, size: CGSize? = nil) throws {
        try RenderHarness.capture(view, dark: dark, lang: lang, name: name, size: size)
    }

    private func onDesktop<V: View>(_ view: V, dark: Bool, lang: String, name: String, pad: CGFloat = 8) throws {
        try capture(view.padding(pad).background(Card27RenderTests.Desktop(dark: dark).blur(radius: 9)), dark: dark, lang: lang, name: name)
    }

    // MARK: 示例素材

    private lazy var sampleDir: URL = {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("c33r-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private func swatch(_ name: String, _ color: NSColor, glyph: String) -> String {
        let url = sampleDir.appendingPathComponent(name + ".png")
        if FileManager.default.fileExists(atPath: url.path) { return url.path }
        let img = NSImage(size: NSSize(width: 128, height: 128))
        img.lockFocus()
        color.setFill()
        NSBezierPath(roundedRect: NSRect(x: 8, y: 8, width: 112, height: 112), xRadius: 26, yRadius: 26).fill()
        (glyph as NSString).draw(at: NSPoint(x: 44, y: 34), withAttributes: [.font: NSFont.systemFont(ofSize: 56, weight: .bold), .foregroundColor: NSColor.white])
        img.unlockFocus()
        try? NSBitmapImageRep(data: img.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: url)
        return url.path
    }

    private func iconPath(_ id: String) -> String? {
        switch id {
        case "sample.chat.a": return swatch("a", NSColor(srgbRed: 0.20, green: 0.62, blue: 0.40, alpha: 1), glyph: "A")
        case "sample.chat.b": return swatch("b", NSColor(srgbRed: 0.24, green: 0.45, blue: 0.82, alpha: 1), glyph: "B")
        case "sample.chat.c": return swatch("c", NSColor(srgbRed: 0.80, green: 0.48, blue: 0.20, alpha: 1), glyph: "C")
        default: return nil
        }
    }

    private var names: [String] { Localizer.effectiveLanguage == "zh-Hans" ? ["示例聊天 A", "示例聊天 B", "示例聊天 C"] : ["Sample Chat A", "Sample Chat B", "Sample Chat C"] }
    private var chats: [ChatTarget] { [ChatTarget(bundleID: "sample.chat.a", name: names[0]), ChatTarget(bundleID: "sample.chat.b", name: names[1]), ChatTarget(bundleID: "sample.chat.c", name: names[2])] }

    /// 示例文件：建在临时目录里（取系统图标用），名字和显示名都是虚构的
    private func file(_ fileName: String) -> String {
        let u = sampleDir.appendingPathComponent(fileName)
        if !FileManager.default.fileExists(atPath: u.path) { try? Data("示例".utf8).write(to: u) }
        return u.path
    }

    private func refs(_ lang: String) -> [ShelfFileRef] {
        let zh = lang == "zh-Hans"
        func r(_ id: String, _ area: ShelfArea, _ display: String, _ fileName: String, size: String = "", age: String = "", old: Bool = false, original: Bool = true) -> ShelfFileRef {
            ShelfFileRef(id: id, area: area, displayName: display, fileName: fileName, path: file(fileName), hasOriginal: original, sizeText: size, ageText: age, isOld: old)
        }
        return zh ? [
            r("f1", .favorite, "名片", "名片-示例.png", size: "182 KB"),
            r("f2", .favorite, "公司介绍（中）", "示例公司介绍.pdf", size: "2.4 MB"),
            r("f3", .favorite, "报价单", "示例报价单.xlsx", size: "46 KB"),
            r("t1", .temp, "下周会议材料.pptx", "下周会议材料.pptx", age: "放了 7 天", old: true),
            r("t2", .temp, "示例合同草稿.docx", "示例合同草稿.docx", age: "2 天前"),
            r("t3", .temp, "示例照片.jpg", "示例照片.jpg", age: "昨天"),
            r("t4", .temp, "示例截图.png", "示例截图.png", age: "刚刚"),
        ] : [
            r("f1", .favorite, "Business card", "Card-Example.png", size: "182 KB"),
            r("f2", .favorite, "Company intro (EN)", "Company-Intro-Example.pdf", size: "2.4 MB"),
            r("f3", .favorite, "Price list", "Quote-Example.xlsx", size: "46 KB"),
            r("t1", .temp, "Meeting-Notes-Example.pptx", "Meeting-Notes-Example.pptx", age: "7 days here", old: true),
            r("t2", .temp, "Contract-Draft-Example.docx", "Contract-Draft-Example.docx", age: "2 days ago"),
            r("t3", .temp, "Photo-Example.jpg", "Photo-Example.jpg", age: "yesterday"),
            r("t4", .temp, "Screenshot-Example.png", "Screenshot-Example.png", age: "just now"),
        ]
    }

    private func shelfView(_ lang: String, _ setup: (ShelfViewModel) -> Void = { _ in }, renaming: String? = nil) -> PanelRootView {
        let v = ShelfViewModel(refs: refs(lang), chats: chats, renamingID: renaming)
        setup(v)
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.shelf = v; model.mode = .shelf
        model.appIconPath = { [unowned self] in iconPath($0) }
        return PanelRootView(model: model)
    }

    private func key(_ code: UInt16, shift: Bool = false) -> HomeKey { HomeKey(keyCode: code, shift: shift) }

    private func searchHome(_ lang: String, query: String, _ setup: (PanelHomeModel) -> Void = { _ in }) -> PanelRootView {
        var s = PanelSearchSources(now: now)
        s.shelf = refs(lang)
        s.shelfChats = chats
        let home = PanelHomeModel(entry: EntryModel(EntryInputs(), now: now), chips: [], sources: s)
        home.scheduler = { _, _ in }
        home.appIconPath = { [unowned self] in iconPath($0) }
        home.pinService = PinService(store: PinnedEntryStore(defaults: UserDefaults(suiteName: "c33r.\(UUID().uuidString)")!))
        home.caretAtEnd = { true }
        home.query = query
        home.highlighted = home.results.firstIndex { if case .shelfFile = $0.command { true } else { false } } ?? 0
        setup(home)
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = home.entry; model.home = home; model.mode = .home
        model.appIconPath = { [unowned self] in iconPath($0) }
        return PanelRootView(model: model)
    }

    private func finderHome(_ lang: String, _ setup: (EntryModel) -> Void = { _ in }) -> PanelRootView {
        var inputs = EntryInputs(pinned: [])
        inputs.filePaths = [file(lang == "zh-Hans" ? "示例公司介绍.pdf" : "Company-Intro-Example.pdf")]
        inputs.fileTools = [.pdf, .rename]
        let entry = EntryModel(inputs, now: now)
        setup(entry)
        let home = PanelHomeModel(entry: entry, chips: [], sources: PanelSearchSources(now: now))
        home.scheduler = { _, _ in }
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = entry; model.home = home; model.mode = .home
        return PanelRootView(model: model)
    }

    /// 菜单栏右侧的一截：图标被拖着的文件压住（高亮），下面浮出落点提示
    private struct MenuBarDrop: View {
        let dark: Bool
        var body: some View {
            VStack(alignment: .trailing, spacing: 0) {
                HStack(spacing: 14) {
                    Image(systemName: "wifi").font(.system(size: 13))
                    Image(systemName: "battery.75percent").font(.system(size: 14))
                    Image(systemName: "arrow.turn.down.right").font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(dark ? Color.white.opacity(0.22) : Color.black.opacity(0.14)))
                    Text("10:42").font(.system(size: 13, weight: .medium).monospacedDigit())
                }
                .foregroundStyle(dark ? Color.white : Color.black)
                .padding(.horizontal, 14).frame(height: 28)
                .frame(width: 420, alignment: .trailing)
                .background(Rectangle().fill(.regularMaterial))
                ShelfDropHintView().padding(.top, -PanelMetrics.shadowInset + 4).padding(.trailing, 40)
            }
        }
    }

    // MARK: 出图

    func testRenderShelfView() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            for dark in [false, true] {
                try onDesktop(shelfView(lang), dark: dark, lang: lang, name: "01-文件架视图-常用3加临时4")
                try onDesktop(shelfView(lang) { $0.highlighted = 1 }, dark: dark, lang: lang, name: "01b-文件架视图-高亮一行")
                try onDesktop(shelfView(lang) { $0.dropTarget = .temp }, dark: dark, lang: lang, name: "01c-文件架视图-拖入悬停在临时")
                try onDesktop(shelfView(lang) { v in v.highlighted = 1; _ = v.handle(self.key(124)) }, dark: dark, lang: lang, name: "02a-文件架视图-行展开动作-常用")
                try onDesktop(shelfView(lang) { v in v.highlighted = 3; _ = v.handle(self.key(124)) }, dark: dark, lang: lang, name: "02b-文件架视图-行展开动作-临时")
                try onDesktop(shelfView(lang) { v in v.highlighted = 1; _ = v.handle(self.key(36)) }, dark: dark, lang: lang, name: "03-文件架视图-发送展开-示例聊天App")
                try onDesktop(shelfView(lang) { v in v.click(index: 3, command: true, shift: false); v.click(index: 4, command: true, shift: false); v.click(index: 5, command: true, shift: false) },
                              dark: dark, lang: lang, name: "04-文件架视图-多选三个-底栏计数")
                try onDesktop(shelfView(lang, renaming: "f2"), dark: dark, lang: lang, name: "05-文件架视图-改名")
                try onDesktop(shelfView(lang) { $0.showToast(lang == "zh-Hans" ? "已放进临时" : "Added to Temporary", canUndo: true) }, dark: dark, lang: lang, name: "06a-文件架视图-撤销提示")
            }
        }
    }

    func testRenderPanelSearchRows() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let q = zh ? "名片" : "card"
            for dark in [false, true] {
                try onDesktop(searchHome(lang, query: q), dark: dark, lang: lang, name: "10-面板打名片-出文件行")
                try onDesktop(searchHome(lang, query: zh ? "公司介绍" : "company") { h in _ = h.handle(self.key(124)) }, dark: dark, lang: lang, name: "11-面板文件行-展开动作")
                try onDesktop(searchHome(lang, query: zh ? "公司介绍" : "company") { h in _ = h.handle(self.key(36)) }, dark: dark, lang: lang, name: "12-面板文件行-发送展开")
                try onDesktop(searchHome(lang, query: zh ? "文件架" : "shelf"), dark: dark, lang: lang, name: "13-面板打文件架-命令行")
                try onDesktop(searchHome(lang, query: zh ? "会议" : "meeting") { h in _ = h.handle(self.key(124)) }, dark: dark, lang: lang, name: "14-面板临时文件行-展开动作含挪回原处")
            }
        }
    }

    func testRenderMenuBarDropHint() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            for dark in [false, true] {
                try onDesktop(MenuBarDrop(dark: dark), dark: dark, lang: lang, name: "20-拖到菜单栏主图标-落点提示", pad: 20)
            }
        }
    }

    func testRenderFinderPutIntoShelf() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            for dark in [false, true] {
                try onDesktop(finderHome(lang) { $0.homeExpand() }, dark: dark, lang: lang, name: "21a-访达动作-放进文件架")
                try onDesktop(finderHome(lang) { e in
                    e.homeExpand()
                    if let line = e.lines.first(where: { $0.actions.contains { $0.command == .shelfPut } }), let k = line.actions.firstIndex(where: { $0.command == .shelfPut }) {
                        e.cursor = .action(line: line.id, index: k)
                        e.homeChoose(e.cursor)
                    }
                }, dark: dark, lang: lang, name: "21b-访达动作-放进文件架-二级临时或常用")
            }
        }
    }

    func testRenderUndoNoticeAndDropFeedback() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            for dark in [false, true] {
                let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
                model.mode = .notice(zh ? "已放进临时" : "Added to Temporary")
                model.noticeAction = NoticeAction(label: L("撤销"), undoKey: true, run: {})
                try onDesktop(PanelRootView(model: model), dark: dark, lang: lang, name: "30-撤销提示-3秒-⌘Z")
            }
        }
    }

    func testRenderSettingsGroup() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-c33s-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
            let suite = UserDefaults(suiteName: "zapthen.c33s.\(UUID().uuidString)")!
            suite.set(true, forKey: BarSettings.clipHistoryKey)
            let model = ClipboardSettingsModel(store: store, vault: MemoryVault(), defaults: suite)
            model.shelf.onRefresh = { (true, 2) }
            model.shelf.reload()
            for dark in [false, true] {
                let root = SettingsRootView(make: { SettingsView(section: $0, defaults: suite, packReady: true, packStatus: { true }, clipboard: model) },
                                            model: ActionsSettingsModel(store: ActionConfigStore(url: dir.appendingPathComponent("a.json"))),
                                            library: ExtensionLibraryModel(), page: .clipboard, height: 900)
                try capture(root, dark: dark, lang: lang, name: "40-设置-剪贴板与笔记-文件架一组")
                try capture(SettingsScroll(title: L("剪贴板与笔记"), subtitle: L("复制过的、存下的、截下的。")) { ShelfSettingsGroup(model: model.shelf) }
                    .frame(width: 640, height: 470).background(ZapthenStyle.pageBackground), dark: dark, lang: lang, name: "40b-设置-文件架一组-特写")
            }
        }
    }
}
