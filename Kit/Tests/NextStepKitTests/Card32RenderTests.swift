import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit
@testable import ItemsCore

/// 0.32.0 卡 32 离屏出图：非输入框面板的剪贴板行（文字 / 图片，默认「发送…」）、展开最近 9 条、「发送…」展开（示例聊天 App + 系统共享 + 二维码）、
/// 粘贴列表顶部「贴到：备忘录 的输入框」、多选与底栏计数、合并贴出、一次性提示、提醒列表修好后的行、设置搜索路径。中英 × 深浅，零窗口上屏。
/// 聊天 App 的名字和图标全是示例，不出现真实品牌。设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。
@MainActor
final class Card32RenderTests: XCTestCase {
    private let cal = Card31EngineTests.cal
    private lazy var now = cal.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: 17, minute: 50))!

    override func setUp() { NewMarkCenter.shared.autoView = false }
    override func tearDown() {
        Localizer.languageOverride = "zh-Hans"
        NewMarkCenter.shared.autoView = true
        NewMarkCenter.shared.state = nil
    }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card32-render-\(ProcessInfo.processInfo.processIdentifier)")
    }

    private func capture<V: View>(_ view: V, dark: Bool, lang: String, name: String) throws {
        try RenderHarness.capture(view, dark: dark, lang: lang, name: name)
    }

    private func onDesktop<V: View>(_ view: V, dark: Bool, lang: String, name: String, pad: CGFloat = 8) throws {
        try capture(view.padding(pad).background(Card27RenderTests.Desktop(dark: dark).blur(radius: 9)), dark: dark, lang: lang, name: name)
    }

    // MARK: 示例素材

    /// 示例聊天 App：三个纯色圆角方块图标（临时目录里的 PNG），名字是「示例聊天 A / B / C」，不出现真实品牌
    private lazy var sampleDir: URL = {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("c32r-\(UUID().uuidString)", isDirectory: true)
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
        let png = NSBitmapImageRep(data: img.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        try? png.write(to: url)
        return url.path
    }

    private var chats: [ChatTarget] { [ChatTarget(bundleID: "sample.chat.a", name: names[0]), ChatTarget(bundleID: "sample.chat.b", name: names[1]), ChatTarget(bundleID: "sample.chat.c", name: names[2])] }
    private var names: [String] { Localizer.effectiveLanguage == "zh-Hans" ? ["示例聊天 A", "示例聊天 B", "示例聊天 C"] : ["Sample Chat A", "Sample Chat B", "Sample Chat C"] }

    private func iconPath(_ id: String) -> String? {
        switch id {
        case "sample.chat.a": return swatch("a", NSColor(srgbRed: 0.20, green: 0.62, blue: 0.40, alpha: 1), glyph: "A")
        case "sample.chat.b": return swatch("b", NSColor(srgbRed: 0.24, green: 0.45, blue: 0.82, alpha: 1), glyph: "B")
        case "sample.chat.c": return swatch("c", NSColor(srgbRed: 0.80, green: 0.48, blue: 0.20, alpha: 1), glyph: "C")
        default: return nil
        }
    }

    private func sampleImage(_ name: String, w: Int, h: Int) -> String {
        let url = sampleDir.appendingPathComponent(name + ".png")
        if FileManager.default.fileExists(atPath: url.path) { return url.path }
        let img = NSImage(size: NSSize(width: w, height: h))
        img.lockFocus()
        NSGradient(colors: [NSColor(srgbRed: 0.55, green: 0.72, blue: 0.92, alpha: 1), NSColor(srgbRed: 0.93, green: 0.80, blue: 0.62, alpha: 1)])!.draw(in: NSRect(x: 0, y: 0, width: w, height: h), angle: 35)
        NSColor.white.withAlphaComponent(0.7).setFill()
        NSBezierPath(ovalIn: NSRect(x: CGFloat(w) * 0.55, y: CGFloat(h) * 0.5, width: CGFloat(h) * 0.3, height: CGFloat(h) * 0.3)).fill()
        img.unlockFocus()
        try? NSBitmapImageRep(data: img.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: url)
        return url.path
    }

    private func recents(_ zh: Bool) -> [RecentClipItem] {
        let t = zh ? ["明天上午十点在示例会议室碰一下", "https://example.com/menu", "收到，我看完后今天回复你", "订单号 EX-20261030", "把这份文档转给示例同事", "周五之前把报价发过来", "示例小区 3 号楼 502", "下周二的会议改到下午", "谢谢，已经收到了"]
                    : ["Let’s meet at the Example room at 10 tomorrow", "https://example.com/menu", "Got it, I will reply today", "Order EX-20261030", "Forward this doc to the Example team", "Send the quote before Friday", "Example Court, Building 3, Unit 502", "Tuesday’s meeting moves to the afternoon", "Thanks, received"]
        return t.enumerated().map { RecentClipItem(id: Int64(100 - $0.offset), title: $0.element, detail: zh ? "\($0.offset + 2) 分钟前" : "\($0.offset + 2) min ago", isImage: false) }
    }

    private func entryHome(_ lang: String, image: Bool = false, inField: Bool = false, banner: HomeBanner? = nil) -> PanelHomeModel {
        let zh = lang == "zh-Hans"
        let img = EntryInputs.Clipboard.Image(thumbPath: sampleImage("thumb", w: 200, h: 140), size: "1600×1120", filePath: sampleImage("full", w: 1600, h: 1120))
        var inputs = EntryInputs(clipboard: .init(text: image ? nil : (zh ? "明天上午十点在示例会议室碰一下，带上报价单" : "Let’s meet at the Example room at 10 tomorrow, bring the quote"),
                                                    changedAt: now.addingTimeInterval(-40), image: image ? img : nil),
                                 clipActions: [.translate, .ask, .copy], pinned: [])
        inputs.clipSend = ClipSendConfig(inField: inField, chats: chats, qrEnabled: true, recent: recents(zh))
        inputs.banner = banner
        let home = PanelHomeModel(entry: EntryModel(inputs, now: now), chips: [], sources: PanelSearchSources(now: now))
        home.scheduler = { _, _ in }
        home.appIconPath = { [unowned self] in iconPath($0) }
        home.pinService = PinService(store: PinnedEntryStore(defaults: UserDefaults(suiteName: "c32r.\(UUID().uuidString)")!))
        return home
    }

    private func panel(_ home: PanelHomeModel) -> PanelRootView {
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = home.entry; model.home = home; model.mode = .home
        model.appIconPath = { [unowned self] in iconPath($0) }
        return PanelRootView(model: model)
    }

    private func clipList(_ lang: String, setup: (ClipListModel) -> Void = { _ in }) -> PanelRootView {
        let zh = lang == "zh-Hans"
        let img = ClipImage(path: sampleImage("full", w: 1600, h: 1120).replacingOccurrences(of: sampleDir.path + "/", with: ""), thumb: nil, width: 1600, height: 1120, bytes: 10, hash: "h")
        let items = [ClipItem(id: 9, text: zh ? "明天上午十点在示例会议室碰一下" : "Let’s meet at the Example room at 10 tomorrow", app: nil, timestamp: now.addingTimeInterval(-120), useCount: 0),
                     ClipItem(id: 8, text: zh ? "订单号 EX-20261030" : "Order EX-20261030", app: nil, timestamp: now.addingTimeInterval(-300), useCount: 0),
                     ClipItem(id: 7, text: "", app: nil, timestamp: now.addingTimeInterval(-600), useCount: 0, image: img),
                     ClipItem(id: 6, text: zh ? "周五之前把报价发过来" : "Send the quote before Friday", app: nil, timestamp: now.addingTimeInterval(-900), useCount: 0),
                     ClipItem(id: 5, text: zh ? "谢谢，已经收到了" : "Thanks, received", app: nil, timestamp: now.addingTimeInterval(-1200), useCount: 0)]
        let list = ClipListModel(historyEnabled: true, currentPreview: zh ? "明天上午十点在示例会议室碰一下" : "Let’s meet at the Example room at 10 tomorrow", clips: items, snippets: [], now: now,
                                 imageRoot: sampleDir, pasteTargetName: zh ? "备忘录" : "Notes", chats: chats, qrEnabled: true)
        setup(list)
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.clips = list; model.mode = .clips
        model.appIconPath = { [unowned self] in iconPath($0) }
        return PanelRootView(model: model)
    }

    private struct MergePreview: View {
        let title: String, text: String, caption: String
        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: ZSize.label, weight: .medium)).foregroundStyle(ZapthenStyle.text3)
                Text(text).font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text1).lineSpacing(3)
                    .padding(12).frame(width: 380, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.regularMaterial))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(ZapthenStyle.hairline, lineWidth: 0.5))
                Text(caption).font(.system(size: 10)).foregroundStyle(ZapthenStyle.text3)
            }
        }
    }

    // MARK: 出图

    func testRenderPanelClipRowOutsideField() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            for dark in [false, true] {
                try onDesktop(panel(entryHome(lang)), dark: dark, lang: lang, name: "01a-面板-剪贴板行-文字-默认发送")
                try onDesktop(panel(entryHome(lang, image: true)), dark: dark, lang: lang, name: "01b-面板-剪贴板行-图片-默认发送")
                try onDesktop(panel(entryHome(lang, image: true, inField: true)), dark: dark, lang: lang, name: "01c-面板-输入框里-图片仍是粘贴")
            }
        }
    }

    func testRenderExpandedRecentAndSend() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            for dark in [false, true] {
                let h = entryHome(lang)
                h.entry.homeExpand()
                try onDesktop(panel(h), dark: dark, lang: lang, name: "02-面板-展开-最近9条加打开粘贴列表")
                let s = entryHome(lang)
                s.entry.homeChooseHighlighted()
                try onDesktop(panel(s), dark: dark, lang: lang, name: "03-面板-发送展开-聊天App加系统共享加二维码")
                let im = entryHome(lang, image: true)
                im.entry.homeChooseHighlighted()
                try onDesktop(panel(im), dark: dark, lang: lang, name: "03b-面板-图片发送展开-无二维码")
            }
        }
    }

    func testRenderPasteList() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            for dark in [false, true] {
                try onDesktop(clipList(lang), dark: dark, lang: lang, name: "04-粘贴列表-顶部贴到备忘录")
                try onDesktop(clipList(lang) { m in
                    m.highlighted = 1
                    m.click(index: 1, command: true, shift: false); m.click(index: 2, command: true, shift: false); m.click(index: 4, command: true, shift: false)
                }, dark: dark, lang: lang, name: "05a-粘贴列表-多选文字-底栏计数")
                try onDesktop(clipList(lang) { m in m.highlighted = 3; m.click(index: 3, command: true, shift: false) }, dark: dark, lang: lang, name: "05b-粘贴列表-多选图片-底栏计数")
                try onDesktop(clipList(lang) { m in m.highlighted = 2; _ = m.openSend() }, dark: dark, lang: lang, name: "05c-粘贴列表-行内发送展开")
                let merged = zh ? "订单号 EX-20261030\n周五之前把报价发过来\n谢谢，已经收到了" : "Order EX-20261030\nSend the quote before Friday\nThanks, received"
                try onDesktop(MergePreview(title: zh ? "合并贴出：贴进输入框的内容" : "Paste merged: what lands in the text field", text: merged,
                                           caption: zh ? "示意：三条文字按复制先后用换行连成一段，贴进「备忘录」的输入框" : "Illustration: three texts joined by line breaks in the order copied, pasted into the Notes text field"),
                              dark: dark, lang: lang, name: "06-合并贴出")
            }
        }
    }

    func testRenderOneTimeTipAndFixes() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let e = FeatureManifest.entry("tip-paste-in-field")!
            let banner = HomeBanner(kind: .tip, featureID: e.id, text: e.text, tryAction: e.tryAction)
            let pin = FeatureManifest.entry("tip-pin-clip")!
            let pinBanner = HomeBanner(kind: .tip, featureID: pin.id, text: pin.text, tryAction: pin.tryAction)
            for dark in [false, true] {
                try onDesktop(panel(entryHome(lang, banner: banner)), dark: dark, lang: lang, name: "07a-一次性提示-输入框里按住右键可以直接贴")
                try onDesktop(panel(entryHome(lang, banner: pinBanner)), dark: dark, lang: lang, name: "07b-建议固定剪贴板")
                // 提醒列表：每行写明回车做什么
                var src = PanelSearchSources(now: now, toolContext: ToolContext(now: now, timeZone: cal.timeZone, language: lang, enabled: [.timer]))
                src.calendar = cal
                let texts = zh ? ["关火", "开会", "交报告"] : ["Turn off the stove", "Team meeting", "Send the report"]
                src.laterPending = texts.enumerated().map { LaterReminder(id: "r\($0.offset)", text: $0.element, due: now.addingTimeInterval(Double($0.offset + 1) * 1800), created: now) }
                let home = PanelHomeModel(entry: EntryModel(EntryInputs(), now: now), chips: [], sources: src)
                home.scheduler = { _, _ in }
                home.query = zh ? "提醒" : "reminders"
                try onDesktop(panel(home), dark: dark, lang: lang, name: "08-提醒列表-回车做什么")
                // 设置搜索路径
                var s2 = PanelSearchSources(now: now)
                s2.calendar = cal
                let search = PanelHomeModel(entry: EntryModel(EntryInputs(), now: now), chips: [], sources: s2)
                search.scheduler = { _, _ in }
                search.query = zh ? "夜间静默" : "quiet hours"
                try onDesktop(panel(search), dark: dark, lang: lang, name: "09-设置搜索-路径不再重复")
            }
        }
    }
}
