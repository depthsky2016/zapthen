import XCTest
import SQLite3
import ImageIO
import CryptoKit
@testable import NextStepKit
@testable import ItemsCore

/// 卡 17（0.17.0）第二段：访达图片处理、待办、书签搜索。图片全在临时目录里生成，书签三种来源都用夹具；不碰真实图片和浏览器数据。
@MainActor
final class Card17BTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        Localizer.languageOverride = "zh-Hans"
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card17b-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    // MARK: 夹具

    private func makeImage(_ name: String, w: Int, h: Int, type: NSBitmapImageRep.FileType, alpha: Bool = false) throws -> URL {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        if !alpha { NSColor.white.setFill(); NSBezierPath(rect: NSRect(x: 0, y: 0, width: w, height: h)).fill() }
        NSGradient(starting: .systemOrange, ending: .systemPurple)?.draw(in: NSRect(x: 0, y: 0, width: w / 2, height: h), angle: 20)
        NSGraphicsContext.restoreGraphicsState()
        let data = rep.representation(using: type, properties: type == .jpeg ? [.compressionFactor: 1.0] : [:])!
        let url = dir.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func pixelSize(_ url: URL) -> (Int, Int) {
        let src = CGImageSourceCreateWithURL(url as CFURL, nil)!
        let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as! [CFString: Any]
        return (p[kCGImagePropertyPixelWidth] as! Int, p[kCGImagePropertyPixelHeight] as! Int)
    }

    private func sha(_ url: URL) -> String { SHA256.hash(data: try! Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined() }

    // MARK: 图片处理

    func testOutputNamingNeverOverwrites() {
        let src = URL(fileURLWithPath: "/tmp/x/photo.png")
        var taken: Set<String> = []
        func next(_ suffix: String, _ ext: String) -> String {
            let u = ImageTools.outputURL(for: src, suffix: suffix, ext: ext, exists: { taken.contains($0.lastPathComponent) })
            taken.insert(u.lastPathComponent)
            return u.lastPathComponent
        }
        XCTAssertEqual(next("-压缩", "jpg"), "photo-压缩.jpg")
        XCTAssertEqual(next("-压缩", "jpg"), "photo-压缩 2.jpg")
        XCTAssertEqual(next("-压缩", "jpg"), "photo-压缩 3.jpg")
        XCTAssertEqual(next("", "jpg"), "photo.jpg")
        XCTAssertEqual(next("-2048", "png"), "photo-2048.png")
        XCTAssertEqual(ImageTools.outputURL(for: src, suffix: "", ext: "png", exists: { _ in false }).lastPathComponent, "photo 2.png", "和原图同名同扩展名时也不覆盖原图")
        XCTAssertEqual(ImageOperation.convert(.webp).telemetry, .webp)
    }

    func testCompressJPEGWritesBesideAndKeepsOriginal() throws {
        let src = try makeImage("a.jpg", w: 900, h: 600, type: .jpeg)
        let before = sha(src)
        let r = ImageTools.run([src], op: .compress)
        XCTAssertEqual(r.outputs.count, 1); XCTAssertEqual(r.failed, 0)
        let out = r.outputs[0]
        XCTAssertEqual(out.deletingLastPathComponent(), src.deletingLastPathComponent())
        XCTAssertTrue(out.lastPathComponent.hasPrefix("a-") && out.pathExtension == "jpg", out.lastPathComponent)
        XCTAssertEqual(sha(src), before, "原图一字节没动")
        XCTAssertLessThan(r.outputBytes, r.sourceBytes, "质量 80% 比 100% 的原图小")
        XCTAssertGreaterThan(r.savedBytes, 0)
        let again = ImageTools.run([src], op: .compress)
        XCTAssertNotEqual(again.outputs[0], out, "再压一次不覆盖上一次的结果")
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.path))
    }

    func testConvertFormatsAndSkipSame() throws {
        let png = try makeImage("b.png", w: 300, h: 200, type: .png)
        for f in [ImageFormat.jpeg, .heic] {
            let r = ImageTools.run([png], op: .convert(f))
            XCTAssertEqual(r.outputs.count, 1, f.label)
            XCTAssertEqual(r.outputs.first?.pathExtension, f.fileExtension)
            XCTAssertEqual(r.outputs.first?.deletingPathExtension().lastPathComponent, "b")
            XCTAssertEqual(pixelSize(r.outputs[0]).0, 300)
        }
        if ImageTools.canWriteWebP {
            let r = ImageTools.run([png], op: .convert(.webp))
            XCTAssertEqual(r.outputs.first?.pathExtension, "webp")
        }
        let same = ImageTools.run([png], op: .convert(.png))
        XCTAssertTrue(same.outputs.isEmpty); XCTAssertEqual(same.skipped, 1, "已经是 PNG 就跳过")
        XCTAssertEqual(ImageFormat.of(URL(fileURLWithPath: "/x/A.JPEG")), .jpeg)
        XCTAssertNil(ImageFormat.of(URL(fileURLWithPath: "/x/a.txt")))
    }

    func testTransparentPNGToJPEGGetsWhiteBackground() throws {
        let png = try makeImage("t.png", w: 120, h: 80, type: .png, alpha: true)
        let out = try XCTUnwrap(ImageTools.run([png], op: .convert(.jpeg)).outputs.first)
        let src = CGImageSourceCreateWithURL(out as CFURL, nil)!
        let cg = CGImageSourceCreateImageAtIndex(src, 0, nil)!
        let rep = NSBitmapImageRep(cgImage: cg)
        let c = rep.colorAt(x: 100, y: 40)!.usingColorSpace(.deviceRGB)!      // 渐变只铺左半边，右半边原来是透明
        XCTAssertGreaterThan(c.redComponent, 0.9); XCTAssertGreaterThan(c.greenComponent, 0.9); XCTAssertGreaterThan(c.blueComponent, 0.9)
    }

    func testResizeLongEdge() throws {
        let big = try makeImage("big.png", w: 1200, h: 800, type: .png)
        let small = try makeImage("small.png", w: 400, h: 300, type: .png)
        let r = ImageTools.run([big, small], op: .resize(longEdge: 600))
        XCTAssertEqual(r.outputs.count, 1); XCTAssertEqual(r.skipped, 1, "本来就比 600 小的不放大")
        XCTAssertEqual(r.outputs[0].lastPathComponent, "big-600.png")
        let (w, h) = pixelSize(r.outputs[0])
        XCTAssertEqual(max(w, h), 600); XCTAssertEqual(min(w, h), 400)
        let portrait = try makeImage("p.jpg", w: 500, h: 1000, type: .jpeg)
        let p = ImageTools.run([portrait], op: .resize(longEdge: 250))
        XCTAssertEqual(pixelSize(p.outputs[0]).1, 250)
    }

    func testBrokenFileCountsAsFailedNotCrash() throws {
        let bad = dir.appendingPathComponent("bad.png")
        try Data("not a png".utf8).write(to: bad)
        let good = try makeImage("ok.jpg", w: 200, h: 100, type: .jpeg)
        let r = ImageTools.run([bad, good], op: .compress)
        XCTAssertEqual(r.failed, 1); XCTAssertEqual(r.outputs.count, 1)
        XCTAssertTrue(ImageTools.summary(ImageToolResult()).count > 0)
    }

    func testSummaryText() {
        var r = ImageToolResult()
        r.outputs = [URL(fileURLWithPath: "/a"), URL(fileURLWithPath: "/b")]
        r.sourceBytes = 3_000_000; r.outputBytes = 1_000_000
        XCTAssertTrue(ImageTools.summary(r).hasPrefix("已存 2 张，省了 "), ImageTools.summary(r))
        r.outputBytes = 4_000_000
        XCTAssertEqual(ImageTools.summary(r), "已存 2 张")
    }

    func testEntryRowsForSelectedImages() {
        let m = EntryModel(EntryInputs(imagePaths: ["/x/a.png", "/x/b.jpg"], canWriteWebP: true))
        let cmds = m.rows.map(\.command)
        XCTAssertTrue(cmds.contains(.imageTool(.compress)))
        XCTAssertTrue(cmds.contains(.imageTool(.convert(.jpeg)))); XCTAssertTrue(cmds.contains(.imageTool(.convert(.png))))
        XCTAssertTrue(cmds.contains(.imageTool(.convert(.webp)))); XCTAssertTrue(cmds.contains(.imageTool(.resize(longEdge: 2048))))
        XCTAssertTrue(cmds.contains(.imageResizeCustom))
        XCTAssertTrue(m.rows.allSatisfy { $0.zone == .image })
        let noWebP = EntryModel(EntryInputs(imagePaths: ["/x/a.png"], canWriteWebP: false))
        XCTAssertFalse(noWebP.rows.map(\.command).contains(.imageTool(.convert(.webp))), "写不了 WebP 就不显示这一项")
        XCTAssertFalse(noWebP.rows.map(\.command).contains(.imageTool(.convert(.png))), "已经全是 PNG 就不列「转成 PNG」")
        XCTAssertEqual(m.sections.first?.preview, "2 张图片")
        XCTAssertTrue(EntryModel(EntryInputs()).rows.isEmpty)
    }

    // MARK: 待办

    func testTodoLinesParseAndToggle() {
        let text = "买东西\n- [ ] 牛奶\n* [x] 鸡蛋\n  - [X] 面包\n- [] 不算\n-[ ] 也不算\n普通 [ ] 行"
        let lines = TodoLines.parse(text)
        XCTAssertEqual(lines.map(\.id), [1, 2, 3])
        XCTAssertEqual(lines.map(\.text), ["牛奶", "鸡蛋", "面包"])
        XCTAssertEqual(lines.map(\.done), [false, true, true])
        let t1 = TodoLines.toggle(text, line: 1)
        XCTAssertTrue(t1.contains("- [x] 牛奶")); XCTAssertEqual(TodoLines.toggle(t1, line: 1), text, "再点一次回到原样")
        XCTAssertTrue(TodoLines.toggle(text, line: 2).contains("* [ ] 鸡蛋"))
        XCTAssertEqual(TodoLines.toggle(text, line: 0), text, "不是待办行不动"); XCTAssertEqual(TodoLines.toggle(text, line: 99), text)
    }

    func testItemWindowToggleSavesImmediately() {
        let item = ItemRecord(kind: .note, text: "- [ ] 写周报\n- [ ] 约会")
        let w = ItemWindowModel(item: item)
        var saved: [String] = []
        w.onSave = { _, t in saved.append(t) }
        XCTAssertEqual(w.todoLines.count, 2)
        w.toggleTodo(line: 0)
        XCTAssertEqual(saved, ["- [x] 写周报\n- [ ] 约会"])
        XCTAssertEqual(w.todoLines.map(\.done), [true, false])
    }

    func testFallbackTodoRowNextToNote() {
        let rows = PanelSearch.run(query: "周五交报销", sources: PanelSearchSources())
        let note = rows.firstIndex { if case .fallbackNote = $0.command { true } else { false } }
        let todo = rows.firstIndex { if case .fallbackTodo = $0.command { true } else { false } }
        XCTAssertNotNil(note); XCTAssertNotNil(todo)
        XCTAssertEqual(todo, note.map { $0 + 1 }, "「记成待办」紧挨在「记一下」后面")
        XCTAssertTrue(rows[todo!].title.hasPrefix("记成待办："))
    }

    // MARK: 书签

    private let chromiumJSON = """
    {"roots":{"bookmark_bar":{"type":"folder","name":"栏","children":[
      {"type":"url","name":"示例站点","url":"https://example.com/a"},
      {"type":"folder","name":"子目录","children":[{"type":"url","name":"Swift 文档","url":"https://docs.swift.org/"},{"type":"url","name":"脚本","url":"javascript:alert(1)"}]}]},
     "other":{"type":"folder","name":"其它","children":[{"type":"url","name":"","url":"http://no-title.test/x"}]}},"version":1}
    """

    func testChromiumParser() {
        let list = BookmarkParsers.chromium(json: Data(chromiumJSON.utf8), browserBundleID: "com.google.Chrome")
        XCTAssertEqual(list.map(\.url).sorted(), ["http://no-title.test/x", "https://docs.swift.org/", "https://example.com/a"], "javascript: 不收")
        XCTAssertEqual(list.first { $0.url.contains("no-title") }?.title, "http://no-title.test/x", "没有名字用网址")
        XCTAssertTrue(list.allSatisfy { $0.source == .chromium && $0.browserBundleID == "com.google.Chrome" })
        XCTAssertTrue(BookmarkParsers.chromium(json: Data("garbage".utf8), browserBundleID: "x").isEmpty)
        XCTAssertTrue(BookmarkParsers.chromium(json: Data("{}".utf8), browserBundleID: "x").isEmpty)
    }

    func testSafariParser() throws {
        let plist: [String: Any] = ["WebBookmarkType": "WebBookmarkTypeList", "Children": [
            ["WebBookmarkType": "WebBookmarkTypeLeaf", "URLString": "https://apple.com/", "URIDictionary": ["title": "Apple"]],
            ["WebBookmarkType": "WebBookmarkTypeList", "Title": "文件夹", "Children": [
                ["WebBookmarkType": "WebBookmarkTypeLeaf", "URLString": "https://swift.org/", "URIDictionary": ["title": "Swift"]]]],
            ["WebBookmarkType": "WebBookmarkTypeList", "Title": "com.apple.ReadingList", "Children": [
                ["WebBookmarkType": "WebBookmarkTypeLeaf", "URLString": "https://later.test/", "URIDictionary": ["title": "稍后读"]]]],
        ]]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        let list = BookmarkParsers.safari(plist: data)
        XCTAssertEqual(list.map(\.title), ["Apple", "Swift"], "阅读列表不算书签")
        XCTAssertTrue(list.allSatisfy { $0.source == .safari && $0.browserBundleID == "com.apple.Safari" })
        XCTAssertTrue(BookmarkParsers.safari(plist: Data("nope".utf8)).isEmpty)
    }

    private func makePlaces(at url: URL) {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
        CREATE TABLE moz_places (id INTEGER PRIMARY KEY, url TEXT, title TEXT);
        CREATE TABLE moz_bookmarks (id INTEGER PRIMARY KEY, type INTEGER, fk INTEGER, title TEXT);
        INSERT INTO moz_places VALUES (1, 'https://mozilla.org/', 'Mozilla'), (2, 'https://history-only.test/', 'H'), (3, 'place:sort=8', 'x'), (4, 'https://rust-lang.org/', NULL);
        INSERT INTO moz_bookmarks VALUES (1, 1, 1, '火狐主页'), (2, 2, NULL, '文件夹'), (3, 1, 3, 'place 查询'), (4, 1, 4, NULL);
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    }

    func testFirefoxParserCopiesAndLeavesSourceUntouched() throws {
        let places = dir.appendingPathComponent("places.sqlite")
        makePlaces(at: places)
        let before = sha(places)
        let list = BookmarkParsers.firefox(database: places, browserBundleID: "org.mozilla.firefox")
        XCTAssertEqual(list.map(\.url).sorted(), ["https://mozilla.org/", "https://rust-lang.org/"], "只收有书签记录的 http(s)，历史和 place: 不收")
        XCTAssertEqual(list.first { $0.url.contains("mozilla") }?.title, "火狐主页")
        XCTAssertEqual(list.first { $0.url.contains("rust") }?.title, "https://rust-lang.org/")
        XCTAssertEqual(sha(places), before)
        XCTAssertTrue(BookmarkParsers.firefox(database: dir.appendingPathComponent("missing.sqlite"), browserBundleID: "x").isEmpty)
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path))?.filter { $0.hasPrefix("zapthen-places-") } ?? []
        XCTAssertTrue(leftovers.isEmpty, "临时副本用完即删")
    }

    func testLocatorAndIndexRefreshOnlyOnChange() throws {
        let support = dir.appendingPathComponent("AppSupport", isDirectory: true)
        let chrome = support.appendingPathComponent("Google/Chrome/Default", isDirectory: true)
        let prof2 = support.appendingPathComponent("Google/Chrome/Profile 2", isDirectory: true)
        let ff = support.appendingPathComponent("Firefox/Profiles/abc.default", isDirectory: true)
        let shell = support.appendingPathComponent("Tabbit/Default", isDirectory: true)
        for d in [chrome, prof2, ff, shell] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        try Data(chromiumJSON.utf8).write(to: chrome.appendingPathComponent("Bookmarks"))
        try Data(chromiumJSON.utf8).write(to: prof2.appendingPathComponent("Bookmarks"))
        try Data(chromiumJSON.utf8).write(to: shell.appendingPathComponent("Bookmarks"))
        makePlaces(at: ff.appendingPathComponent("places.sqlite"))
        let browsers = [BookmarkBrowser(bundleID: "com.google.Chrome", name: "Google Chrome", engine: .chromium),
                        BookmarkBrowser(bundleID: "org.mozilla.firefox", name: "Firefox", engine: .gecko),
                        BookmarkBrowser(bundleID: "com.example.tabbit", name: "Tabbit", engine: .chromium),
                        BookmarkBrowser(bundleID: "com.apple.Safari", name: "Safari", engine: .webkit)]
        XCTAssertEqual(BookmarkLocator.chromiumFiles(for: browsers[0], appSupport: support).count, 2, "Default + Profile 2")
        XCTAssertEqual(BookmarkLocator.chromiumFiles(for: browsers[2], appSupport: support).count, 1, "套壳浏览器按产品名找目录")
        XCTAssertEqual(BookmarkLocator.firefoxFiles(for: browsers[1], appSupport: support).count, 1)
        XCTAssertTrue(BookmarkLocator.chromiumFiles(for: BookmarkBrowser(bundleID: "none", name: "Nope", engine: .chromium), appSupport: support).isEmpty)

        let index = BookmarkIndex()
        let done = expectation(description: "refresh")
        index.refresh(browsers: browsers, appSupport: support, safariPlist: dir.appendingPathComponent("no-safari.plist")) { n in
            XCTAssertEqual(n, 8); done.fulfill()
        }
        wait(for: [done], timeout: 10)
        let all = index.entries
        // Chrome 两个 profile 的书签完全相同 → 去重成 3；Tabbit 是另一个浏览器 → 再 3；Firefox 2
        XCTAssertEqual(all.filter { $0.browserBundleID == "com.google.Chrome" }.count, 3)
        XCTAssertEqual(all.filter { $0.browserBundleID == "com.example.tabbit" }.count, 3)
        XCTAssertEqual(all.filter { $0.source == .firefox }.count, 2)
        XCTAssertEqual(all.filter { $0.source == .safari }.count, 0, "Safari 读不到就静默跳过")
    }

    func testBookmarkSearchRows() {
        let marks = [BookmarkEntry(title: "示例站点", url: "https://example.com/a", source: .chromium, browserBundleID: "com.google.Chrome"),
                     BookmarkEntry(title: "Swift 文档", url: "https://docs.swift.org/", source: .firefox, browserBundleID: "org.mozilla.firefox"),
                     BookmarkEntry(title: "Swift 文档", url: "https://docs.swift.org/", source: .chromium, browserBundleID: "com.google.Chrome")]
        func rows(_ q: String) -> [SearchRow] { PanelSearch.run(query: q, sources: PanelSearchSources(bookmarks: marks)).filter { $0.kind == .bookmark } }
        XCTAssertEqual(rows("swift").count, 1, "同一网址只出一条")
        XCTAssertEqual(rows("swift").first?.command, .bookmark(url: "https://docs.swift.org/", browser: "org.mozilla.firefox", source: .firefox))
        XCTAssertEqual(rows("示例").first?.title, "示例站点")
        XCTAssertEqual(rows("slzd").first?.title, "示例站点", "拼音首字母")
        XCTAssertEqual(rows("xyz123").count, 0)
        XCTAssertEqual(rows("docs.swift").count, 1, "网址主机也能搜到")
        XCTAssertTrue(rows("s").isEmpty, "一个字符不搜书签")
        XCTAssertTrue(rows("swift").first!.detail.hasSuffix("docs.swift.org"))
    }

    func testTodoTelemetryAndNoTextInNewEvents() {
        for e: TelemetryEvent in [.todoSaved(result: .saved), .bookmarkSearch(source: .safari), .imageTool(op: .resize, count: 40), .kill(target: .app, force: false, result: .fail), .qr(op: .gen), .toolUse(tool: .tax, via: .window, mode: .form), .ratesFetch(result: .fail, source: "none"), .devtoolAction(kind: .uuid)] {
            let allowed = TelemetryEvent.allowedKeys[e.name]!
            XCTAssertTrue(Set(e.properties.keys).isSubset(of: allowed), e.name)
            XCTAssertTrue(allowed.isDisjoint(with: ["text", "url", "path", "title", "name", "file", "app", "query", "port", "bundle"]), e.name)
            for v in e.properties.values { XCTAssertFalse((v as? String).map { $0.contains("/") || $0.contains(" ") || $0.contains("http") } ?? false, "\(e.name) \(v)") }
        }
        XCTAssertEqual(TelemetryEvent.imageTool(op: .resize, count: 40).properties["count"] as? String, "6+")
    }
}
