import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 0.23.0 卡 23 离屏出图：面板「最近算过」与「★ 常用」、房贷「按 300 万算」附加行、提前还款结果、计时器菜单栏、随机 / 抽签、字数统计、
/// 笔记非光标行隐藏标记（光标在标题行 / 不在各一张），中英 × 深浅，零窗口上屏。示例数字与固定的「现在」（2026-10-29），不含真实文件夹名与数据。
/// 设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。
@MainActor
final class Card23RenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card23-render-\(ProcessInfo.processInfo.processIdentifier)")
    }

    private func write(_ rep: NSBitmapImageRep, dark: Bool, lang: String, name: String) throws {
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(png.count, 4_000, "\(lang)/\(name) 渲染结果过小，疑似空白")
        let dir = outDir.appendingPathComponent(lang, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try png.write(to: dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }

    private func bitmap(_ size: NSSize) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        return rep
    }

    private func render<V: View>(_ view: V, dark: Bool, lang: String, name: String) throws {
        try autoreleasepool {
            let host = NSHostingView(rootView: AnyView(view.environment(\.colorScheme, dark ? .dark : .light)))
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
            window.appearance = host.appearance
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            let size = host.fittingSize
            host.frame = NSRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25))
            host.layoutSubtreeIfNeeded()
            let rep = bitmap(size)
            host.cacheDisplay(in: host.bounds, to: rep)
            defer { host.rootView = AnyView(EmptyView()); window.contentView = nil }
            try write(rep, dark: dark, lang: lang, name: name)
        }
    }

    private func ctx(_ lang: String) -> ToolContext {
        let tz = TimeZone(identifier: "Asia/Shanghai")!
        var c = Calendar(identifier: .gregorian); c.timeZone = tz
        return ToolContext(now: c.date(from: DateComponents(year: 2026, month: 10, day: 29, hour: 12))!, timeZone: tz, rates: .bundled, holidays: .bundled, language: lang)
    }

    private func panel(_ query: String, _ c: ToolContext, entry inputs: EntryInputs = EntryInputs()) -> PanelRootView {
        let entry = EntryModel(inputs, now: c.now)
        let home = PanelHomeModel(entry: entry, sources: PanelSearchSources(now: c.now, toolContext: c))
        home.query = query
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = entry; model.home = home; model.mode = .home
        return PanelRootView(model: model)
    }

    private func windowModel(_ c: ToolContext) -> ToolsWindowModel {
        let suite = UserDefaults(suiteName: "zapthen.c23r.\(UUID().uuidString)")!
        let ps = ToolPluginStore(defaults: suite)
        for p in ToolPlugin.daily { ps.set(p, true) }
        return ToolsWindowModel(store: ToolsPrefsStore(defaults: suite), calc: CalcPadModel(store: CalcPadStore(defaults: suite), initialText: ""), plugins: ToolPluginsModel(store: ps),
                                history: ToolHistoryStore(defaults: suite), context: { c })
    }

    // MARK: 面板

    func testRenderHistoryAndFavorites() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let c = ctx(lang)
            let suite = UserDefaults(suiteName: "zapthen.c23h.\(UUID().uuidString)")!
            let h = ToolHistoryStore(defaults: suite)
            h.addFavorite(.mortgage, values: ["amount": "300", "years": "30", "crate": "3.5"], name: zh ? "我的房贷" : "My mortgage")
            h.addFavorite(.tax, values: ["mode": "salary", "salary": "20000"], name: zh ? "我的工资" : "My salary")
            h.record(.fx, values: ["amount": "100", "from": "USD", "to": "CNY"], now: c.now)
            h.record(.percent, values: ["mode": "discount", "a": "200", "b": "8"], now: c.now.addingTimeInterval(1))
            h.record(.date, values: ["mode": "weekday", "on": "2026-12-25", "ask": "weekday"], now: c.now.addingTimeInterval(2))
            var inputs = EntryInputs(pinned: [PinnedEntry(kind: .url, name: zh ? "示例站点" : "Example site", value: "https://example.com")])
            inputs.toolFavorites = h.favoriteShortcuts(ctx: c); inputs.toolRecents = h.recentShortcuts(ctx: c)
            XCTAssertEqual(inputs.toolFavorites.count, 2); XCTAssertEqual(inputs.toolRecents.count, 3)
            let root = panel("", c, entry: inputs)
            for dark in [false, true] { try render(root, dark: dark, lang: lang, name: "h1-最近算过与常用") }
        }
    }

    func testRenderMortgageRows() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let c = ctx(lang)
            let scenarios: [(String, String, SearchKind)] = [
                ("m1-房贷按300万算", zh ? "房贷 300 30年" : "mortgage 300 30 years", .tool),
                ("m2-提前还款结果", zh ? "提前还款 房贷100万 30年 3.5% 第36期 一次还20万 缩短年限" : "prepay mortgage 1m 30 years 3.5% 36 payments lump sum 200k", .tool),
                ("m3-首付与LPR加点", zh ? "房价500万 首付3成 30年 LPR+20bp" : "price 5m down payment 30% 30 years lpr+20bp", .tool),
            ]
            for (name, q, kind) in scenarios {
                if !zh && name != "m1-房贷按300万算" { continue }                  // 英文版只出第一张：其余句式暂只认中文
                let root = panel(q, c)
                XCTAssertEqual(root.model.home!.results.first?.kind, kind, "\(lang) \(q) → \(root.model.home!.results.map(\.title))")
                for dark in [false, true] { try render(root, dark: dark, lang: lang, name: name) }
            }
            // 窗口：提前还款
            let model = windowModel(c)
            model.open(.mortgage, values: ["goal": "prepay", "amount": "100", "years": "30", "crate": "3.5", "prepayAt": "36", "prepayAmt": "20", "prepayMode": "shorten"])
            XCTAssertNotNil(model.output)
            for dark in [false, true] { try render(ToolsWindowView(model: model).frame(width: 780, height: 640), dark: dark, lang: lang, name: "m4-窗口提前还款") }
        }
    }

    func testRenderRandomAndWordCount() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let c = ctx(lang)
            let rows: [(String, String)] = [
                ("r1-抽签", zh ? "抽签 火锅 烧烤 日料" : "pick one pizza sushi tacos"),
                ("r2-随机数", zh ? "随机数 1-100" : "random number 1-100"),
                ("r3-字数统计", zh ? "字数 你好，世界！Hello world 2026 年有 3.5 万人。" : "word count Hello world, this is a short sentence of ten words."),
            ]
            for (name, q) in rows {
                let root = panel(q, c)
                XCTAssertEqual(root.model.home!.results.first?.kind, .tool, "\(lang) \(q) → \(root.model.home!.results.map(\.title))")
                for dark in [false, true] { try render(root, dark: dark, lang: lang, name: name) }
            }
            let model = windowModel(c)
            model.open(.random, values: ["kind": "draw", "options": zh ? "火锅 烧烤 日料 面馆" : "pizza sushi tacos ramen", "drawCount": "1", "seed": "7"])
            XCTAssertNotNil(model.output)
            for dark in [false, true] { try render(ToolsWindowView(model: model).frame(width: 780, height: 560), dark: dark, lang: lang, name: "r4-窗口抽签") }
            model.open(.wordcount, values: ["text": zh ? "第一段：这是一个示例，用来看字数统计。\n\n第二段 has some English words 与 2026 年的数字。\n" : "First paragraph: a sample text for counting.\n\nSecond paragraph with 3 numbers, 2026 and more.\n"])
            XCTAssertNotNil(model.output)
            for dark in [false, true] { try render(ToolsWindowView(model: model).frame(width: 780, height: 640), dark: dark, lang: lang, name: "r5-窗口字数统计") }
        }
    }

    // MARK: 计时器菜单栏（示意：系统菜单栏图标不能离屏渲染，这里用同样的读数和菜单文案拼一张）

    private struct MenuBarMock: View {
        let readout: String
        let items: [String]
        let dark: Bool
        var body: some View {
            VStack(alignment: .trailing, spacing: 6) {
                HStack(spacing: 12) {
                    Spacer()
                    HStack(spacing: 4) { Image(systemName: "timer"); Text(readout).font(.system(size: 13, design: .monospaced)) }
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.14)))
                    Image(systemName: "arrow.turn.down.right")
                    Image(systemName: "wifi"); Image(systemName: "battery.75")
                }
                .font(.system(size: 13)).padding(.horizontal, 12).frame(width: 360, height: 26)
                .background(Color(nsColor: .windowBackgroundColor).opacity(0.9))
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.offset) { i, t in
                        if t == "-" { Divider().padding(.vertical, 3) }
                        else { Text(t).font(.system(size: 13)).foregroundStyle(i == 0 ? Color.secondary : Color.primary).padding(.horizontal, 14).padding(.vertical, 3) }
                    }
                }
                .frame(width: 190, alignment: .leading).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 0.5))
                .padding(.trailing, 60)
            }
            .padding(10).frame(width: 380).background(Color(nsColor: .underPageBackgroundColor))
        }
    }

    func testRenderTimer() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let c = ctx(lang)
            let t0 = c.now
            let sess = TimerSession(spec: TimerSpec(kind: .pomodoro), now: t0)
            let at = t0.addingTimeInterval(60 * 3 + 12)
            let items = [L("番茄钟") + " · " + sess.phaseTitle, "-", L("暂停"), L("重新开始"), L("跳到下一段"), L("停止")]
            for dark in [false, true] {
                try render(MenuBarMock(readout: sess.display(at: at), items: items, dark: dark), dark: dark, lang: lang, name: "t1-计时器菜单栏")
                let root = panel(zh ? "倒计时 5分钟" : "timer 5 min", c)
                XCTAssertEqual(root.model.home!.results.first?.title, zh ? "倒计时 5 分钟" : "Countdown 5 min")
                try render(root, dark: dark, lang: lang, name: "t2-计时器面板行")
            }
        }
    }

    // MARK: 笔记：非光标行隐藏标记

    func testRenderNoteHiddenMarks() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let text = zh ? """
            # 本周周报

            这周把**笔记本**做完了：*新建*、~~纯文本~~、`代码`，详见 [官网](https://example.com/notes?from=weekly)。

            ## 待办
            - [x] 新建笔记入口
            - [ ] 真机试一遍
            - 列表里也有 **加粗**

            > 引用里的 *斜体*

            ```swift
            let total = 3 + 4
            print(total)
            ```

            结尾一行普通文字
            """ : """
            # Weekly report

            Finished the **notebook** this week: *new*, ~~plain text~~, `code`, see [the site](https://example.com/notes?from=weekly).

            ## To do
            - [x] New note entry
            - [ ] Try it on a real Mac
            - Lists can have **bold** too

            > A quote with *italics*

            ```swift
            let total = 3 + 4
            print(total)
            ```

            One last plain line
            """
            let ns = text as NSString
            for (variant, caretOn) in [("n2-光标在标题行", "# "), ("n1-光标在正文行", "")] {
                for dark in [false, true] {
                    let tv = NoteNSTextView.make()
                    tv.frame = NSRect(x: 0, y: 0, width: 520, height: 420)
                    let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
                    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 420), styleMask: .borderless, backing: .buffered, defer: true)     // 不 orderFront
                    window.appearance = appearance
                    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 520, height: 420))
                    scroll.drawsBackground = true; scroll.backgroundColor = .textBackgroundColor
                    scroll.documentView = tv
                    window.contentView = scroll
                    tv.load(text)
                    XCTAssertTrue(window.makeFirstResponder(tv))
                    // 光标位置：标题行第 3 个字符，或者最后一行普通文字的末尾
                    tv.setSelectedRange(NSRange(location: caretOn.isEmpty ? ns.length : 4, length: 0))
                    tv.refreshDisplayPlan()
                    XCTAssertEqual(tv.string, text, "存盘内容不变")
                    tv.layoutManager?.ensureLayout(for: tv.textContainer!)
                    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
                    let rep = bitmap(NSSize(width: 520, height: 420))
                    scroll.cacheDisplay(in: scroll.bounds, to: rep)
                    try write(rep, dark: dark, lang: lang, name: variant)
                    window.contentView = nil
                }
            }
        }
    }
}
