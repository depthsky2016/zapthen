import XCTest
import SwiftUI
import AppKit
import PDFKit
import ImageIO
import UniformTypeIdentifiers
@testable import NextStepKit

/// 0.24.0 卡 24 离屏出图：面板 uuid / md5、开发者窗口粘贴区、JSON 出错位置、时区「纽约晚上8点」、批量重命名预览、PDF 合并入口、抠图前后、
/// 防休眠菜单（示意）、网页快开设置、房贷附加行（带标签），中英 × 深浅，零窗口上屏。文件类样例全部在临时目录里生成，名字是示例。
/// 设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。
@MainActor
final class Card24RenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card24-render-\(ProcessInfo.processInfo.processIdentifier)")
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
        var s = PanelSearchSources(now: c.now, toolContext: c)
        s.webShortcuts = WebShortcutCatalog.builtins
        let home = PanelHomeModel(entry: entry, sources: s)
        home.query = query
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = entry; model.home = home; model.mode = .home
        return PanelRootView(model: model)
    }

    private func windowModel(_ c: ToolContext) -> ToolsWindowModel {
        let suite = UserDefaults(suiteName: "zapthen.c24r.\(UUID().uuidString)")!
        let ps = ToolPluginStore(defaults: suite)
        for p in ToolPlugin.allCases { ps.set(p, true) }
        return ToolsWindowModel(store: ToolsPrefsStore(defaults: suite), calc: CalcPadModel(store: CalcPadStore(defaults: suite), initialText: ""), plugins: ToolPluginsModel(store: ps),
                                history: ToolHistoryStore(defaults: suite), context: { c })
    }

    // MARK: 面板

    func testRenderPanelDevTools() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let c = ctx(lang)
            for (name, q) in [("a1-面板uuid", "uuid 3"), ("a2-面板md5", "md5 hello"), ("a3-面板base64", "base64 你好"), ("a4-面板命名风格", "snake userName getID")] {
                let root = panel(q, c)
                XCTAssertEqual(root.model.home!.results.first?.kind, .tool, "\(lang) \(q) → \(root.model.home!.results.map(\.title))")
                for dark in [false, true] { try render(root, dark: dark, lang: lang, name: name) }
            }
        }
    }

    func testRenderTimezoneAndMortgage() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let c = ctx(lang)
            let tzRoot = panel(zh ? "纽约晚上8点是北京几点" : "8pm new york to beijing", c)
            XCTAssertEqual(tzRoot.model.home!.results.first?.kind, .tool, tzRoot.model.home!.results.map(\.title).joined())
            let abbr = panel(zh ? "3pm PST 是几点" : "3pm PST", c)
            XCTAssertEqual(abbr.model.home!.results.first?.kind, .tool)
            let mort = panel(zh ? "房贷 300 30年" : "mortgage 300 30 years", c)
            XCTAssertEqual(mort.model.home!.results.first?.kind, .tool)
            let units = panel(zh ? "180cm 是几尺几寸" : "180 cm to ft in", c)
            XCTAssertEqual(units.model.home!.results.first?.kind, .tool)
            for dark in [false, true] {
                try render(tzRoot, dark: dark, lang: lang, name: "b1-时区纽约晚上8点")
                try render(abbr, dark: dark, lang: lang, name: "b2-时区缩写PST")
                try render(mort, dark: dark, lang: lang, name: "b3-房贷附加行带标签")
                try render(units, dark: dark, lang: lang, name: "b4-单位复合输出")
            }
        }
    }

    func testRenderWebShortcutAndKeepAwakeRows() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let c = ctx(lang)
            let web = panel(zh ? "bd 北京天气" : "g swift concurrency", c)
            XCTAssertEqual(web.model.home!.results.first?.kind, .action)
            let awake = panel(zh ? "防休眠" : "keep awake", c)
            for dark in [false, true] {
                try render(web, dark: dark, lang: lang, name: "j1-网页快开面板行")
                try render(awake, dark: dark, lang: lang, name: "k2-防休眠面板行")
            }
        }
    }

    // MARK: 开发者窗口

    func testRenderDevWindow() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let c = ctx(lang)
            let json = "{\"name\": \"\(zh ? "示例" : "demo")\", \"tags\": [\"a\", \"b\"], \"count\": 3}"
            let ok = windowModel(c)
            ok.open(.dev, values: ["op": "jsonFormat", "text": json])
            XCTAssertNotNil(ok.output)
            let bad = windowModel(c)
            bad.open(.dev, values: ["op": "jsonFormat", "text": "{\n  \"name\": \"demo\",\n  \"tags\": [\"a\", \"b\"\n  \"count\": 3,\n}"])
            XCTAssertNil(bad.output); XCTAssertNotNil(bad.issues["text"], "出错位置写在粘贴区下面")
            let hash = windowModel(c)
            hash.open(.dev, values: ["op": "sha256", "text": zh ? "把这段文字贴进来" : "paste this text here"])
            for dark in [false, true] {
                try render(ToolsWindowView(model: ok).frame(width: 800, height: 640), dark: dark, lang: lang, name: "c1-开发者窗口粘贴区")
                try render(ToolsWindowView(model: bad).frame(width: 800, height: 640), dark: dark, lang: lang, name: "c2-JSON出错位置")
                try render(ToolsWindowView(model: hash).frame(width: 800, height: 640), dark: dark, lang: lang, name: "c3-哈希")
            }
        }
    }

    // MARK: 文件类

    private func tempDir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-c24-render-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    private func samplePDF(_ dir: URL, _ name: String) throws -> URL {
        let doc = PDFDocument()
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let c = CGContext(data: nil, width: 120, height: 160, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(red: 0.9, green: 0.9, blue: 0.95, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 120, height: 160))
        doc.insert(PDFPage(image: NSImage(cgImage: c.makeImage()!, size: NSSize(width: 120, height: 160)))!, at: 0)
        let u = dir.appendingPathComponent(name)
        doc.write(to: u)
        return u
    }

    func testRenderBatchRenamePreview() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let sub = dir.appendingPathComponent(lang); try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            let urls = try (1...6).map { i -> URL in
                let u = sub.appendingPathComponent("IMG_\(String(format: "%04d", 20 + i * 3)).jpg"); try "x".write(to: u, atomically: true, encoding: .utf8); return u
            }
            try "y".write(to: sub.appendingPathComponent(zh ? "旅行-01.jpg" : "Trip-01.jpg"), atomically: true, encoding: .utf8)
            let m = BatchRenameModel(urls: urls, journal: RenameJournal(directory: sub.appendingPathComponent("j")))
            m.rule.mode = .sequence; m.rule.base = zh ? "旅行" : "Trip"; m.rule.digits = 2
            XCTAssertEqual(m.changeCount, 6)
            XCTAssertTrue(m.items.contains { $0.adjusted }, "撞了已有的 01，自动加序号")
            for dark in [false, true] { try render(BatchRenameView(model: m), dark: dark, lang: lang, name: "e1-批量重命名预览") }
            m.apply()
            XCTAssertTrue(m.applied)
            for dark in [false, true] { try render(BatchRenameView(model: m), dark: dark, lang: lang, name: "e2-批量重命名完成可撤销") }
        }
    }

    func testRenderPDFMergeEntry() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let c = ctx(lang)
            let a = try samplePDF(dir, zh ? "合同-第一部分.pdf" : "Contract-part-1.pdf"), b = try samplePDF(dir, zh ? "合同-第二部分.pdf" : "Contract-part-2.pdf")
            var inputs = EntryInputs()
            inputs.filePaths = [a.path, b.path]
            inputs.fileTools = Set(ToolPlugin.fileGroup)
            let root = panel("", c, entry: inputs)
            XCTAssertTrue(root.model.entry!.rows.contains { $0.command == .fileTool(.pdfMerge) })
            for dark in [false, true] { try render(root, dark: dark, lang: lang, name: "f1-PDF合并入口") }
            // 真合并一遍，确认入口背后的东西是通的
            let merged = try PDFTools.merge([a, b])
            XCTAssertEqual(merged.pages, 2)
            let done = FileOps.summary(.pdfMerge, { var o = FileToolOutcome(); o.headline = L("%1$lld 个 PDF 合并成 %2$lld 页", 2, merged.pages); return o }())
            XCTAssertFalse(done.isEmpty)
        }
    }

    private struct Checker: View {
        var body: some View {
            Canvas { ctx, size in
                let s: CGFloat = 12
                for y in 0..<Int(size.height / s) + 1 { for x in 0..<Int(size.width / s) + 1 where (x + y) % 2 == 0 {
                    ctx.fill(Path(CGRect(x: CGFloat(x) * s, y: CGFloat(y) * s, width: s, height: s)), with: .color(Color.gray.opacity(0.25)))
                } }
            }
        }
    }

    private struct BeforeAfter: View {
        let before: NSImage, after: NSImage
        var body: some View {
            HStack(spacing: 24) {
                card(before, label: L("抠图前"), checker: false)
                Image(systemName: "arrow.right").font(.system(size: 22, weight: .semibold)).foregroundStyle(ZapthenStyle.accent)
                card(after, label: L("抠图后（透明底）"), checker: true)
            }
            .padding(24).background(Color(nsColor: .windowBackgroundColor))
        }
        func card(_ img: NSImage, label: String, checker: Bool) -> some View {
            VStack(spacing: 8) {
                ZStack {
                    if checker { Checker() } else { Color.clear }
                    Image(nsImage: img).resizable().scaledToFit()
                }
                .frame(width: 240, height: 240).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color(nsColor: .separatorColor), lineWidth: 0.5))
                Text(label).font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
        }
    }

    func testRenderCutoutBeforeAfter() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let size = 800
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let bg = CGGradient(colorsSpace: space, colors: [CGColor(red: 0.2, green: 0.35, blue: 0.55, alpha: 1), CGColor(red: 0.1, green: 0.2, blue: 0.3, alpha: 1)] as CFArray, locations: [0, 1])!
        c.drawLinearGradient(bg, start: .zero, end: CGPoint(x: size, y: size), options: [])
        c.saveGState(); c.setShadow(offset: CGSize(width: 12, height: -18), blur: 28, color: CGColor(gray: 0, alpha: 0.6))
        c.setFillColor(CGColor(red: 0.95, green: 0.45, blue: 0.1, alpha: 1)); c.fillEllipse(in: CGRect(x: 220, y: 220, width: 360, height: 360)); c.restoreGState()
        let ball = CGGradient(colorsSpace: space, colors: [CGColor(red: 1, green: 0.85, blue: 0.5, alpha: 1), CGColor(red: 0.85, green: 0.25, blue: 0.05, alpha: 1)] as CFArray, locations: [0, 1])!
        c.saveGState(); c.addEllipse(in: CGRect(x: 220, y: 220, width: 360, height: 360)); c.clip()
        c.drawRadialGradient(ball, startCenter: CGPoint(x: 340, y: 470), startRadius: 10, endCenter: CGPoint(x: 400, y: 400), endRadius: 200, options: []); c.restoreGState()
        let src = dir.appendingPathComponent("sample.png")
        let d = CGImageDestinationCreateWithURL(src as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, c.makeImage()!, nil); CGImageDestinationFinalize(d)
        let out = try CutoutTool.cutout(src)
        let before = try XCTUnwrap(NSImage(contentsOf: src)), after = try XCTUnwrap(NSImage(contentsOf: out))
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            for dark in [false, true] { try render(BeforeAfter(before: before, after: after), dark: dark, lang: lang, name: "g1-抠图前后") }
        }
    }

    // MARK: 防休眠菜单（示意：系统菜单栏图标不能离屏渲染，这里用同样的读数和菜单文案拼一张）

    private struct MenuBarMock: View {
        let readout: String
        let items: [(String, Bool)]
        var body: some View {
            VStack(alignment: .trailing, spacing: 6) {
                HStack(spacing: 12) {
                    Spacer()
                    HStack(spacing: 4) { Image(systemName: "cup.and.saucer.fill"); Text(readout).font(.system(size: 13, design: .monospaced)) }
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.14)))
                    Image(systemName: "wifi"); Image(systemName: "battery.75")
                }
                .font(.system(size: 13)).padding(.horizontal, 12).frame(width: 380, height: 26)
                .background(Color(nsColor: .windowBackgroundColor).opacity(0.9))
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                        if it.0 == "-" { Divider().padding(.vertical, 3) }
                        else { HStack(spacing: 6) { Text(it.1 ? "✓" : " ").frame(width: 12); Text(it.0).font(.system(size: 13)) }.padding(.horizontal, 10).padding(.vertical, 3) }
                    }
                }
                .frame(width: 250, alignment: .leading).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 0.5))
                .padding(.trailing, 40)
            }
            .padding(10).frame(width: 400).background(Color(nsColor: .underPageBackgroundColor))
        }
    }

    func testRenderKeepAwakeMenu() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let t0 = ctx(lang).now
            let e = KeepAwakeEngine(assertion: SystemPowerAssertion())
            XCTAssertTrue(e.start(.hours2, now: t0))
            defer { e.stop() }
            let readout = try XCTUnwrap(e.display(now: t0.addingTimeInterval(60 * 8 + 30)))
            var items: [(String, Bool)] = KeepAwakeChoice.allCases.map { (L("开启 · %@", $0.title), $0 == .hours2) }
            items += [("-", false), (L("关闭防休眠"), false)]
            for dark in [false, true] { try render(MenuBarMock(readout: readout, items: items), dark: dark, lang: lang, name: "k1-防休眠菜单") }
        }
    }

    // MARK: 网页快开设置

    func testRenderWebShortcutSettings() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            for dark in [false, true] {
                try render(SettingsGroup(L("网页快开")) { WebShortcutRows() }.frame(width: 640).padding(16).background(Color(nsColor: .windowBackgroundColor)), dark: dark, lang: lang, name: "j2-网页快开设置")
            }
        }
    }
}
