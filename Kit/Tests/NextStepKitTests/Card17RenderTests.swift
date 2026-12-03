import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit
@testable import ItemsCore

/// 卡 17（0.17.0）离屏出图：小条认出 JSON / 时间戳时的第一位动作、结果面板、计算稿纸、二维码结果、面板「关闭 微信」确认行、
/// 访达图片动作、记成待办（兜底行 + 笔记里的待办勾选）、书签结果，中英 × 深浅，零窗口上屏。全部是示例文字、示例书签、程序生成的二维码，不含真实目录和真实书签。
/// 设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。
@MainActor
final class Card17RenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card17-render-\(ProcessInfo.processInfo.processIdentifier)")
    }

    private func render<V: View>(_ view: V, dark: Bool, lang: String, name: String) throws {
        let backdrop = dark ? Color(red: 0.11, green: 0.12, blue: 0.14) : Color(red: 0.93, green: 0.94, blue: 0.95)
        let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light).padding(10).background(backdrop))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)   // 不 orderFront
        window.appearance = host.appearance
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25))
        host.layoutSubtreeIfNeeded()
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(png.count, 2_500, "\(lang)/\(name) 渲染结果过小，疑似空白")
        let dir = outDir.appendingPathComponent(lang, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try png.write(to: dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }

    private func panel(tool: ToolResultModel) -> some View {
        let m = PanelModel(selection: "", sourceApp: nil, ranking: [])
        m.toolResult = tool; m.mode = .tool
        return PanelRootView(model: m)
    }

    private func panel(home: PanelHomeModel) -> some View {
        let m = PanelModel(selection: "", sourceApp: nil, ranking: [])
        m.entry = home.entry; m.home = home; m.mode = .home
        return PanelRootView(model: m)
    }

    private func buttons(_ replace: Bool) -> [ToolResultModel.Button] {
        var b = [ToolResultModel.Button(id: "copy", title: L("复制"), symbol: "doc.on.doc", primary: true) {}]
        if replace { b.append(ToolResultModel.Button(id: "replace", title: L("替换"), symbol: "arrow.left.arrow.right") {}) }
        return b
    }

    func testRenderCard17() throws {
        let now = Date()
        let sh = TimeZone(identifier: "Asia/Shanghai")!
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"

            // 小条：认出 JSON / 时间戳时的第一位
            let jsonBar = BarModel(ranking: [.tool(.jsonFormat), .tool(.jsonMinify), .translate, .ask, .copy])
            let tsBar = BarModel(ranking: [.tool(.tsToDate), .ask, .translate, .copy])
            // 结果面板
            let json = DevToolRunner.run(.jsonFormat, text: #"{"name":"Zapthen","version":"0.17.0","tools":["json","time","qr"],"ok":true}"#)!
            let ts = DevToolRunner.run(.tsToDate, text: "1761727380", timeZone: sh)!
            let jsonResult = ToolResultModel(title: ActionID.tool(.jsonFormat).title, symbol: "curlybraces", body: .text(json.primary, detail: nil), buttons: buttons(true))
            let tsResult = ToolResultModel(title: ActionID.tool(.tsToDate).title, symbol: "clock", body: .text(ts.primary, detail: ts.detail), buttons: buttons(true))
            // 二维码
            let png = QRCodeTool.generate("https://example.com/hello")!
            let qrResult = ToolResultModel(title: L("生成二维码"), symbol: "qrcode", body: .image(png, caption: "https://example.com/hello"),
                                           buttons: [ToolResultModel.Button(id: "c", title: L("复制图片"), symbol: "doc.on.doc", primary: true) {}, ToolResultModel.Button(id: "s", title: L("存到下载"), symbol: "arrow.down.circle") {}])
            // 随手面板：关闭 微信（确认态）/ 访达图片 / 记成待办 / 书签
            let apps = [RunningAppRef(pid: 100, bundleID: "com.tencent.xinWeChat", name: zh ? "微信" : "WeChat", otherNames: ["WeChat", "微信"])]
            func home(query: String, inputs: EntryInputs = EntryInputs(), bookmarks: [BookmarkEntry] = []) -> PanelHomeModel {
                let entry = EntryModel(inputs, now: now)
                let h = PanelHomeModel(entry: entry, sources: PanelSearchSources(entryRows: entry.rows, now: now, runningApps: apps, ownPID: 1, bookmarks: bookmarks))
                h.query = query
                return h
            }
            let killHome = home(query: zh ? "关闭 微信" : "quit wechat")
            killHome.choose(index: killHome.highlighted)             // 第一次回车：进入行内二次确认
            XCTAssertNotNil(killHome.confirming)
            let imagesHome = home(query: "", inputs: EntryInputs(imagePaths: ["/Users/example/Pictures/photo-1.png", "/Users/example/Pictures/photo-2.jpg"]))      // WebP 写入能力跟这台 Mac 一致：写不了就不画「转成 WebP」
            let todoHome = home(query: zh ? "周五前把报销单交给财务" : "send the expense report to finance by Friday")
            let marks = [BookmarkEntry(title: zh ? "Swift 官方文档" : "Swift documentation", url: "https://docs.swift.org/", source: .chromium, browserBundleID: "com.google.Chrome"),
                         BookmarkEntry(title: "Swift Forums", url: "https://forums.swift.org/", source: .firefox, browserBundleID: "org.mozilla.firefox"),
                         BookmarkEntry(title: "Swift.org", url: "https://swift.org/", source: .safari, browserBundleID: "com.apple.Safari")]
            let markHome = home(query: "swift", bookmarks: marks)
            // 笔记小窗：待办勾选
            let note = ItemRecord(kind: .note, text: zh ? "周五前\n- [x] 订会议室\n- [ ] 把报销单交给财务\n- [ ] 约客户吃饭" : "Before Friday\n- [x] Book the room\n- [ ] Send the expense report\n- [ ] Dinner with the client", appName: zh ? "备忘录" : "Notes", created: now)
            let noteModel = PanelModel(selection: "", sourceApp: nil, ranking: []); noteModel.itemWindow = ItemWindowModel(item: note); noteModel.mode = .item

            XCTAssertEqual(markHome.results.filter { $0.kind == .bookmark }.count, 3)
            XCTAssertTrue(todoHome.results.contains { if case .fallbackTodo = $0.command { true } else { false } })

            for dark in [false, true] {
                try render(BarView(model: jsonBar), dark: dark, lang: lang, name: "01-小条-认出JSON")
                try render(BarView(model: tsBar), dark: dark, lang: lang, name: "02-小条-认出时间戳")
                try render(panel(tool: jsonResult), dark: dark, lang: lang, name: "03-结果面板-JSON格式化")
                try render(panel(tool: tsResult), dark: dark, lang: lang, name: "04-结果面板-时间戳转本地时间")
                try render(panel(tool: qrResult), dark: dark, lang: lang, name: "06-二维码结果")
                try render(panel(home: killHome), dark: dark, lang: lang, name: "07-面板-关闭微信-行内确认")
                try render(panel(home: imagesHome), dark: dark, lang: lang, name: "08-访达图片动作")
                try render(panel(home: todoHome), dark: dark, lang: lang, name: "09-记成待办-兜底行")
                try render(PanelRootView(model: noteModel), dark: dark, lang: lang, name: "10-笔记-待办勾选")
                try render(panel(home: markHome), dark: dark, lang: lang, name: "11-书签搜索结果")
            }
        }
    }
}
