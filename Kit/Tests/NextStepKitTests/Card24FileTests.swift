import XCTest
import PDFKit
import AppKit
import ImageIO
import UniformTypeIdentifiers
@testable import NextStepKit

/// 0.24.0 文件类工具：全部在临时目录里生成样例文件，不碰任何真实文件夹。
final class Card24FileTests: XCTestCase {
    var dir: URL!
    let fm = FileManager.default

    override func setUpWithError() throws {
        dir = fm.temporaryDirectory.appendingPathComponent("zapthen-card24-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? fm.removeItem(at: dir) }

    func touch(_ name: String, in d: URL? = nil, _ content: String = "x") throws -> URL {
        let u = (d ?? dir).appendingPathComponent(name)
        try content.write(to: u, atomically: true, encoding: .utf8)
        return u
    }
    func names(_ d: URL? = nil) -> [String] { ((try? fm.contentsOfDirectory(atPath: (d ?? dir).path)) ?? []).filter { !$0.hasPrefix(".") }.sorted() }

    /// 画一张带渐变和噪点条纹的图（避免压成极小的文件）
    func makeImage(size: Int = 600, noisy: Bool = false) -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for i in 0..<size {
            let t = CGFloat(i) / CGFloat(size)
            c.setFillColor(CGColor(red: t, green: 1 - t, blue: noisy ? CGFloat((i * 7919) % 255) / 255 : 0.5, alpha: 1))
            c.fill(CGRect(x: 0, y: i, width: size, height: 1))
        }
        if noisy { var g = SystemRandomNumberGenerator(); for _ in 0..<(size * size / 6) { c.setFillColor(CGColor(red: .random(in: 0...1, using: &g), green: .random(in: 0...1, using: &g), blue: .random(in: 0...1, using: &g), alpha: 1)); c.fill(CGRect(x: Int.random(in: 0..<size, using: &g), y: Int.random(in: 0..<size, using: &g), width: 2, height: 2)) } }
        return c.makeImage()!
    }

    func writePNG(_ cg: CGImage, to name: String) throws -> URL {
        let u = dir.appendingPathComponent(name)
        let d = CGImageDestinationCreateWithURL(u as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, cg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(d))
        return u
    }

    func makePDF(_ name: String, pages: Int, noisy: Bool = false, size: Int = 300) throws -> URL {
        let doc = PDFDocument()
        for _ in 0..<pages { doc.insert(PDFPage(image: NSImage(cgImage: makeImage(size: size, noisy: noisy), size: NSSize(width: size, height: size)))!, at: doc.pageCount) }
        let u = dir.appendingPathComponent(name)
        XCTAssertTrue(doc.write(to: u))
        return u
    }

    // MARK: 批量重命名

    func testRenamePlanSequenceUsesFinderOrderAndKeepsExtension() throws {
        let urls = try ["照片10.jpg", "照片2.jpg", "照片1.JPG", "说明"].map { try touch($0) }
        var rule = RenameRule(); rule.mode = .sequence; rule.base = "旅行"; rule.start = 1; rule.digits = 2
        let plan = BatchRename.plan(urls, rule: rule)
        // Finder 自然顺序（中文按拼音：说明 < 照片；数字按大小：1 < 2 < 10）
        XCTAssertEqual(plan.map(\.oldName), ["说明", "照片1.JPG", "照片2.jpg", "照片10.jpg"])
        XCTAssertEqual(plan.map(\.newName), ["旅行-01", "旅行-02.JPG", "旅行-03.jpg", "旅行-04.jpg"])
        rule.base = ""; rule.start = 8; rule.digits = 3; rule.separator = "_"
        XCTAssertEqual(BatchRename.plan(urls, rule: rule).map(\.newName), ["说明_008", "照片1_009.JPG", "照片2_010.jpg", "照片10_011.jpg"])
    }

    func testRenameReplacePrefixSuffix() throws {
        let urls = try ["a-draft.txt", "b-draft.txt"].map { try touch($0) }
        var r = RenameRule(); r.mode = .replace; r.find = "-draft"; r.replacement = ""
        XCTAssertEqual(BatchRename.plan(urls, rule: r).map(\.newName), ["a.txt", "b.txt"])
        r.find = ""; XCTAssertTrue(BatchRename.plan(urls, rule: r).allSatisfy { $0.status == .unchanged }, "没写要找的文字 = 不动")
        r.mode = .prefix; r.prefix = "2026-"
        XCTAssertEqual(BatchRename.plan(urls, rule: r).map(\.newName), ["2026-a-draft.txt", "2026-b-draft.txt"])
        r.mode = .suffix; r.suffix = "（终）"
        XCTAssertEqual(BatchRename.plan(urls, rule: r).map(\.newName), ["a-draft（终）.txt", "b-draft（终）.txt"], "后缀加在扩展名前")
        XCTAssertEqual(BatchRename.split(".gitignore").1, "", ".gitignore 没有扩展名")
        XCTAssertEqual(BatchRename.split("报告.final.pdf").0, "报告.final")
    }

    func testRenameConflictsAutoNumberAndInvalidNames() throws {
        let a = try touch("a.txt"), b = try touch("b.txt")
        _ = try touch("x.txt", "已有的文件")
        var r = RenameRule(); r.mode = .replace; r.find = "a"; r.replacement = "x"
        var plan = BatchRename.plan([a, b], rule: r)
        XCTAssertEqual(plan.first { $0.oldName == "a.txt" }?.newName, "x 2.txt", "和已有文件重名：自动加序号，不覆盖")
        XCTAssertEqual(plan.first { $0.oldName == "a.txt" }?.adjusted, true)
        // 两个文件改成同一个名字
        r.mode = .replace; r.find = ".txt"; r.replacement = ""; r.mode = .prefix; r.prefix = ""
        let c = try touch("c1.txt"), d = try touch("c2.txt")
        var same = RenameRule(); same.mode = .replace; same.find = "1"; same.replacement = "2"
        plan = BatchRename.plan([c, d], rule: same)
        XCTAssertEqual(plan.first { $0.oldName == "c1.txt" }?.newName, "c2 2.txt", "c2.txt 本来就在批里且不变：c1 改成 c2 会撞，自动加序号")
        var invalid = RenameRule(); invalid.mode = .prefix; invalid.prefix = "a/b"
        XCTAssertEqual(BatchRename.plan([a], rule: invalid).first?.status, .invalid("名字里不能有 / 或 :"))
        var empty = RenameRule(); empty.mode = .replace; empty.find = "a"; empty.replacement = ""
        let dot = try touch("a.md")
        XCTAssertEqual(BatchRename.plan([dot], rule: empty).first?.status, .invalid("名字不能是空的"))
    }

    func testRenameApplyNeverOverwritesAndHandlesSwap() throws {
        let a = try touch("a.txt", "AAA"), b = try touch("b.txt", "BBB")
        _ = try touch("keep.txt", "KEEP")
        // 互换：a→b，b→a（同一批里）
        let items = [RenameItem(source: a, newName: "b.txt", status: .ok, adjusted: false), RenameItem(source: b, newName: "a.txt", status: .ok, adjusted: false)]
        let r = BatchRename.apply(items)
        XCTAssertEqual(r.renamed, 2); XCTAssertEqual(r.failed, 0)
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("a.txt")), "BBB")
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("b.txt")), "AAA")
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("keep.txt")), "KEEP")
        XCTAssertTrue(fm.contentsOfDirectoryNames(dir).allSatisfy { !$0.hasPrefix(".zapthen-rename") }, "临时名不残留")
        // 只改大小写
        let c = try touch("case.txt")
        let r2 = BatchRename.apply([RenameItem(source: c, newName: "CASE.txt", status: .ok, adjusted: false)])
        XCTAssertEqual(r2.renamed, 1)
        XCTAssertTrue(names().contains("CASE.txt"))
    }

    func testRenameUndoPersistsAcrossRestartAndSkipsMovedFiles() throws {
        let urls = try ["x1.txt", "x2.txt", "x3.txt"].map { try touch($0) }
        var r = RenameRule(); r.mode = .prefix; r.prefix = "new-"
        let journalDir = dir.appendingPathComponent("journal")
        let journal = RenameJournal(directory: journalDir)
        let res = BatchRename.apply(BatchRename.plan(urls, rule: r))
        journal.record(res.moves)
        XCTAssertEqual(names().filter { $0.hasPrefix("new-") }.count, 3)
        // 「重启」：新建一个指向同一目录的 journal
        let again = RenameJournal(directory: journalDir)
        XCTAssertEqual(again.latest?.moves.count, 3)
        // 其中一个被用户挪走了：撤销时跳过它
        try fm.removeItem(at: dir.appendingPathComponent("new-x2.txt"))
        let u = try XCTUnwrap(again.undoLatest())
        XCTAssertEqual(u.restored, 2); XCTAssertEqual(u.skipped, 1)
        XCTAssertEqual(names().filter { $0.hasPrefix("x") }, ["x1.txt", "x3.txt"])
        XCTAssertNil(RenameJournal(directory: journalDir).latest, "撤销过的批次从记录里划掉")
    }

    func testRenameJournalKeepsLastTenBatches() {
        let j = RenameJournal(directory: dir)
        for i in 0..<14 { j.record([RenameMove(from: "/a\(i)", to: "/b\(i)")]) }
        XCTAssertEqual(j.load().count, 10)
        XCTAssertEqual(j.load().first?.moves.first?.from, "/a4")
        XCTAssertNil(RenameJournal(directory: dir.appendingPathComponent("none")).record([]))
    }

    @MainActor func testRenameModelPreviewApplyAndUndo() throws {
        let urls = try ["m1.txt", "m2.txt"].map { try touch($0) }
        let model = BatchRenameModel(urls: urls, journal: RenameJournal(directory: dir.appendingPathComponent("j")))
        model.rule.mode = .prefix; model.rule.prefix = "z-"
        XCTAssertEqual(model.changeCount, 2); XCTAssertFalse(model.canUndo)
        var renamed = 0
        model.onRenamed = { renamed = $0 }
        model.apply()
        XCTAssertEqual(renamed, 2); XCTAssertTrue(model.applied); XCTAssertTrue(model.canUndo)
        XCTAssertEqual(names().filter { $0.hasPrefix("z-") }.count, 2)
        model.undo()
        XCTAssertFalse(model.applied)
        XCTAssertEqual(names().filter { $0.hasPrefix("m") }, ["m1.txt", "m2.txt"])
    }

    // MARK: PDF

    func testMergePDFsInNaturalOrderAndNeverOverwrites() throws {
        let p2 = try makePDF("b2.pdf", pages: 2), p10 = try makePDF("b10.pdf", pages: 3), p1 = try makePDF("b1.pdf", pages: 1)
        let m = try PDFTools.merge([p10, p1, p2])
        XCTAssertEqual(m.pages, 6)
        XCTAssertEqual(m.url.lastPathComponent, "b1-合并.pdf", "放在第一个文件旁边")
        XCTAssertEqual(PDFDocument(url: m.url)?.pageCount, 6)
        let again = try PDFTools.merge([p10, p1, p2])
        XCTAssertEqual(again.url.lastPathComponent, "b1-合并 2.pdf", "重名自动加序号")
        XCTAssertTrue(fm.fileExists(atPath: m.url.path))
        XCTAssertThrowsError(try PDFTools.merge([p1]))
    }

    func testSplitPDF() throws {
        let p = try makePDF("doc.pdf", pages: 5)
        let each = try PDFTools.splitEachPage(p)
        XCTAssertEqual(each.map(\.lastPathComponent), ["doc-第1页.pdf", "doc-第2页.pdf", "doc-第3页.pdf", "doc-第4页.pdf", "doc-第5页.pdf"])
        XCTAssertTrue(each.allSatisfy { PDFDocument(url: $0)?.pageCount == 1 })
        let parts = try PDFTools.split(p, ranges: "1-2, 5")
        XCTAssertEqual(parts.map { PDFDocument(url: $0)?.pageCount }, [2, 1])
        XCTAssertEqual(parts.first?.lastPathComponent, "doc-第1-2页.pdf")
        XCTAssertThrowsError(try PDFTools.split(p, ranges: "9")) { XCTAssertEqual($0 as? FileToolError, .badRange) }
        XCTAssertEqual(PDFTools.parseRanges("1-3，5、7~", pageCount: 8), [1...3, 5...5, 7...8])
        XCTAssertNil(PDFTools.parseRanges("3-1", pageCount: 8)); XCTAssertNil(PDFTools.parseRanges("0", pageCount: 8)); XCTAssertNil(PDFTools.parseRanges("a", pageCount: 8)); XCTAssertNil(PDFTools.parseRanges("", pageCount: 8))
    }

    func testCompressShrinksBigPDFAndSkipsWhenNotSmaller() throws {
        let big = try makePDF("big.pdf", pages: 2, noisy: true, size: 1800)
        let c = try PDFTools.compress(big)
        XCTAssertLessThan(c.after, c.before, "压缩后更小")
        XCTAssertEqual(c.url.lastPathComponent, "big-压缩.pdf")
        // 压缩后反而更大（写出来比原件大）：不留文件，抛 notSmaller（E10）
        let fatten: (PDFDocument, URL) -> Bool = { _, dest in (try? (Data(contentsOf: big) + Data(repeating: 0, count: 4096)).write(to: dest)) != nil }
        do { _ = try PDFTools.compress(big, writer: fatten); XCTFail("应该抛 notSmaller") } catch { XCTAssertEqual(error as? FileToolError, .notSmaller) }
        XCTAssertFalse(names().contains(where: { $0.hasPrefix("big-压缩 2") }), "没变小的不留文件")
        XCTAssertEqual(FileOps.summary(.pdfCompress, { var o = FileToolOutcome(); o.notSmaller = 1; return o }()), "这个 PDF 已经是最小了，没有生成新文件")
    }

    func testImagesToPDFAndPDFToImages() throws {
        let i1 = try writePNG(makeImage(size: 200), to: "p1.png"), i2 = try writePNG(makeImage(size: 300), to: "p2.png")
        let pdf = try PDFTools.imagesToPDF([i2, i1])
        XCTAssertEqual(pdf.pages, 2); XCTAssertEqual(pdf.url.lastPathComponent, "p1-合集.pdf")
        let single = try PDFTools.imagesToPDF([i1])
        XCTAssertEqual(single.url.lastPathComponent, "p1.pdf")
        let imgs = try PDFTools.pdfToImages(pdf.url)
        XCTAssertEqual(imgs.map(\.lastPathComponent), ["p1-合集-第1页.png", "p1-合集-第2页.png"])
        for u in imgs { XCTAssertNotNil(CGImageSourceCreateWithURL(u as CFURL, nil)) }
        XCTAssertThrowsError(try PDFTools.pdfToImages(pdf.url, maxPageCount: 1)) { XCTAssertEqual($0 as? FileToolError, .badRange) }
    }

    func testLockedAndBrokenPDFs() throws {
        let junk = try touch("broken.pdf", "not a pdf")
        XCTAssertThrowsError(try PDFTools.compress(junk)) { XCTAssertEqual($0 as? FileToolError, .unreadable) }
        let outcome = FileOps.run(.pdfCompress, urls: [junk])
        XCTAssertEqual(outcome.failed, 1); XCTAssertTrue(outcome.outputs.isEmpty)
        XCTAssertTrue(FileOps.summary(.pdfCompress, outcome).contains("1 个没处理成功"))
    }

    // MARK: 抠图

    /// 合成图：深蓝渐变背景上一个带阴影的橙色球（直径 360，面积约 101,736 像素）。抠完应该背景透明、球不透明
    func testCutoutKeepsSubjectAndMakesBackgroundTransparent() throws {
        let size = 800
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let bg = CGGradient(colorsSpace: space, colors: [CGColor(red: 0.2, green: 0.35, blue: 0.55, alpha: 1), CGColor(red: 0.1, green: 0.2, blue: 0.3, alpha: 1)] as CFArray, locations: [0, 1])!
        c.drawLinearGradient(bg, start: .zero, end: CGPoint(x: size, y: size), options: [])
        c.saveGState()
        c.setShadow(offset: CGSize(width: 12, height: -18), blur: 28, color: CGColor(gray: 0, alpha: 0.6))
        c.setFillColor(CGColor(red: 0.95, green: 0.45, blue: 0.1, alpha: 1)); c.fillEllipse(in: CGRect(x: 220, y: 220, width: 360, height: 360))
        c.restoreGState()
        let ball = CGGradient(colorsSpace: space, colors: [CGColor(red: 1, green: 0.85, blue: 0.5, alpha: 1), CGColor(red: 0.85, green: 0.25, blue: 0.05, alpha: 1)] as CFArray, locations: [0, 1])!
        c.saveGState(); c.addEllipse(in: CGRect(x: 220, y: 220, width: 360, height: 360)); c.clip()
        c.drawRadialGradient(ball, startCenter: CGPoint(x: 340, y: 470), startRadius: 10, endCenter: CGPoint(x: 400, y: 400), endRadius: 200, options: [])
        c.restoreGState()
        let src = try writePNG(c.makeImage()!, to: "subject.png")
        let out = try CutoutTool.cutout(src)
        XCTAssertEqual(out.lastPathComponent, "subject-抠图.png", "放在原图旁边，不覆盖原图")
        XCTAssertTrue(fm.fileExists(atPath: src.path))
        let img = try XCTUnwrap(CGImageSourceCreateWithURL(out as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        XCTAssertEqual(img.width, 800)
        var data = [UInt8](repeating: 0, count: img.width * img.height * 4)
        let cc = CGContext(data: &data, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        cc.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        var transparent = 0, opaque = 0
        for i in stride(from: 3, to: data.count, by: 4) { if data[i] < 10 { transparent += 1 } else if data[i] > 245 { opaque += 1 } }
        XCTAssertGreaterThan(transparent, 500_000, "背景透明")
        XCTAssertTrue((85_000...115_000).contains(opaque), "主体保留（球的面积约 101,736）：\(opaque)")
        XCTAssertEqual(try CutoutTool.cutout(src).lastPathComponent, "subject-抠图 2.png", "再抠一次不覆盖")
    }

    func testCutoutOnFlatImageFindsNoSubjectAndLeavesNoFile() throws {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let c = CGContext(data: nil, width: 300, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 300, height: 300))
        let flat = try writePNG(c.makeImage()!, to: "flat.png")
        do { _ = try CutoutTool.cutout(flat); XCTFail("纯色图不该抠出主体") } catch { XCTAssertEqual(error as? FileToolError, .noSubject) }
        XCTAssertEqual(names(), ["flat.png"], "没抠出来不留文件")
        let outcome = FileOps.run(.cutout, urls: [flat])
        XCTAssertEqual(outcome.noSubject, 1)
        XCTAssertTrue(FileOps.summary(.cutout, outcome).contains("没找到主体"))
        let junk = try touch("junk.png", "nope")
        do { _ = try CutoutTool.cutout(junk); XCTFail() } catch { XCTAssertEqual(error as? FileToolError, .unreadable) }
    }

    // MARK: 入口行

    func testFileRowsFollowSelectionAndLoadedPlugins() throws {
        let all = Set(ToolPlugin.fileGroup)
        let p1 = try makePDF("r1.pdf", pages: 1), p2 = try makePDF("r2.pdf", pages: 1)
        let img = try writePNG(makeImage(size: 50), to: "r.png")
        func ops(_ paths: [URL], _ enabled: Set<ToolPlugin> = all) -> [FileOperation] { FileOps.rows(paths: paths.map(\.path), enabled: enabled).map(\.op) }
        XCTAssertEqual(ops([p1, p2]), [.pdfMerge, .pdfCompress, .pdfToImages, .rename])
        XCTAssertEqual(ops([p1]), [.pdfSplitPages, .pdfSplitRanges, .pdfCompress, .pdfToImages])
        XCTAssertEqual(ops([img]), [.imagesToPDF, .cutout])
        XCTAssertEqual(ops([img, p1]), [.pdfSplitPages, .pdfSplitRanges, .pdfCompress, .imagesToPDF, .pdfToImages, .cutout, .rename])
        XCTAssertTrue(ops([p1, p2], []).isEmpty, "一个都没加载 = 零入口")
        XCTAssertEqual(ops([p1, p2], [.rename]), [.rename])
        XCTAssertTrue(ops([try touch("t.txt")], [.pdf, .pdfImage, .cutout]).isEmpty)
    }

    @MainActor func testEntryModelSectionAppearsOnlyWhenSomethingIsLoaded() throws {
        let p1 = try makePDF("e1.pdf", pages: 1), p2 = try makePDF("e2.pdf", pages: 1)
        var inputs = EntryInputs(imagePaths: [])
        inputs.filePaths = [p1.path, p2.path]
        XCTAssertFalse(EntryModel(inputs).rows.contains { if case .fileTool = $0.command { true } else { false } }, "没加载任何文件类插件：不出现任何文件操作")
        // 0.26.0：只留一行「这类文件可以用的小工具 › 去加载」，指向这类文件对应的第一个插件
        XCTAssertEqual(EntryModel(inputs).rows.map(\.command), [.fileToolsHint(.pdf), .shelfPut], "0.33.0：选中文件一律多一行「放进文件架…」")
        inputs.fileTools = [.pdf]
        let m = EntryModel(inputs)
        XCTAssertEqual(m.sections.first?.label, "选中的文件")
        XCTAssertTrue(m.rows.contains { $0.command == .fileTool(.pdfMerge) })
        XCTAssertFalse(m.rows.contains { $0.command == .fileTool(.rename) })
    }
}

private extension FileManager {
    func contentsOfDirectoryNames(_ d: URL) -> [String] { (try? contentsOfDirectory(atPath: d.path)) ?? [] }
}
