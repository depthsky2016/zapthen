import Foundation
import PDFKit
import Quartz
import ImageIO
import UniformTypeIdentifiers

// 0.24.0 PDF 与图片互转（访达里选中文件 → 面板）：合并、拆分、压缩、图片转 PDF、PDF 转图片。全部在本机（PDFKit / Quartz 滤镜 / ImageIO）。
// 共同规矩：输出放在原文件旁边，永远不覆盖原文件，重名自动加「 2」「 3」；压缩后反而更大就不生成（同图片压缩的 E10）。
// 加密的 PDF（要密码）不处理，提示一句。

public enum FileToolError: Error, Equatable { case unreadable, locked, empty, writeFailed, notSmaller, noSubject, badRange }

public enum PDFTools {
    public static let maxFiles = 50
    public static let maxPages = 500

    public static func isPDF(_ u: URL) -> Bool { u.pathExtension.lowercased() == "pdf" }

    static func open(_ u: URL) throws -> PDFDocument {
        guard let d = PDFDocument(url: u) else { throw FileToolError.unreadable }
        if d.isLocked { throw FileToolError.locked }
        guard d.pageCount > 0 else { throw FileToolError.empty }
        return d
    }

    /// 页数；打不开 / 有密码返回 0
    public static func pageCount(_ u: URL) -> Int { (try? open(u))?.pageCount ?? 0 }

    static func sizeOf(_ u: URL) -> Int64 { (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int64) ?? 0 }

    static func out(_ source: URL, suffix: String, ext: String) -> URL { ImageTools.outputURL(for: source, suffix: suffix, ext: ext) }

    /// 按文件名的自然顺序（第 2 个在第 10 个前面）
    public static func sortedByName(_ urls: [URL]) -> [URL] {
        urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    // MARK: 合并

    /// 把几个 PDF 按文件名顺序接成一个：「第一个文件名-合并.pdf」，放在第一个文件旁边
    public static func merge(_ urls: [URL]) throws -> (url: URL, pages: Int) {
        let list = sortedByName(urls).prefix(maxFiles)
        guard let first = list.first, list.count >= 2 else { throw FileToolError.empty }
        let merged = PDFDocument()
        for u in list {
            let d = try open(u)
            for i in 0..<d.pageCount {
                guard let page = d.page(at: i)?.copy() as? PDFPage else { continue }
                merged.insert(page, at: merged.pageCount)
            }
            if merged.pageCount > maxPages * 4 { break }
        }
        let dest = out(first, suffix: "-" + L("合并"), ext: "pdf")
        guard merged.write(to: dest), sizeOf(dest) > 0 else { try? FileManager.default.removeItem(at: dest); throw FileToolError.writeFailed }
        return (dest, merged.pageCount)
    }

    // MARK: 拆分

    /// 「1-3, 5, 8-」→ [1...3, 5...5, 8...总页数]。页码从 1 起；越界、倒序、乱写返回 nil
    public static func parseRanges(_ text: String, pageCount: Int) -> [ClosedRange<Int>]? {
        let cleaned = Norm.halfWidth(text).replacingOccurrences(of: "，", with: ",").replacingOccurrences(of: "、", with: ",")
            .replacingOccurrences(of: "～", with: "-").replacingOccurrences(of: "~", with: "-").replacingOccurrences(of: "到", with: "-").replacingOccurrences(of: "至", with: "-")
            .replacingOccurrences(of: " ", with: "")
        guard !cleaned.isEmpty else { return nil }
        var out: [ClosedRange<Int>] = []
        for part in cleaned.split(separator: ",", omittingEmptySubsequences: true) {
            let ends = part.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
            switch ends.count {
            case 1:
                guard let n = Int(ends[0]), (1...pageCount).contains(n) else { return nil }
                out.append(n...n)
            case 2:
                guard let a = Int(ends[0]) else { return nil }
                let b = ends[1].isEmpty ? pageCount : Int(ends[1])
                guard let b, a >= 1, b <= pageCount, a <= b else { return nil }
                out.append(a...b)
            default: return nil
            }
        }
        return out.isEmpty ? nil : out
    }

    static func pageSet(_ d: PDFDocument, _ r: ClosedRange<Int>) -> PDFDocument {
        let part = PDFDocument()
        for p in r { if let page = d.page(at: p - 1)?.copy() as? PDFPage { part.insert(page, at: part.pageCount) } }
        return part
    }

    /// 拆成单页：「名字-第1页.pdf」…
    public static func splitEachPage(_ url: URL) throws -> [URL] {
        let d = try open(url)
        guard d.pageCount >= 2, d.pageCount <= maxPages else { throw d.pageCount < 2 ? FileToolError.empty : FileToolError.badRange }
        return try writeParts(d, url, ranges: (1...d.pageCount).map { $0...$0 })
    }

    /// 按页码范围拆：每个范围一个文件，「名字-第1-3页.pdf」
    public static func split(_ url: URL, ranges text: String) throws -> [URL] {
        let d = try open(url)
        guard let ranges = parseRanges(text, pageCount: d.pageCount) else { throw FileToolError.badRange }
        return try writeParts(d, url, ranges: ranges)
    }

    static func writeParts(_ d: PDFDocument, _ source: URL, ranges: [ClosedRange<Int>]) throws -> [URL] {
        var outs: [URL] = []
        for r in ranges {
            let label = r.lowerBound == r.upperBound ? "\(r.lowerBound)" : "\(r.lowerBound)-\(r.upperBound)"
            let dest = out(source, suffix: "-" + L("第%@页", label), ext: "pdf")
            guard pageSet(d, r).write(to: dest), sizeOf(dest) > 0 else { try? FileManager.default.removeItem(at: dest); throw FileToolError.writeFailed }
            outs.append(dest)
        }
        return outs
    }

    // MARK: 压缩

    static let reduceFilter = URL(fileURLWithPath: "/System/Library/Filters/Reduce File Size.qfilter")

    /// 用系统的「缩小文件大小」滤镜另存一份。结果不比原件小就不留（抛 notSmaller）
    /// `writer` 只给单测用：替换实际的写盘（造出「压缩后更大」的情况）
    public static func compress(_ url: URL, writer: ((PDFDocument, URL) -> Bool)? = nil) throws -> (url: URL, before: Int64, after: Int64) {
        let d = try open(url)
        let dest = out(url, suffix: "-" + L("压缩"), ext: "pdf")
        var options: [PDFDocumentWriteOption: Any] = [:]
        if FileManager.default.fileExists(atPath: reduceFilter.path), let f = QuartzFilter(url: reduceFilter) { options[PDFDocumentWriteOption(rawValue: "QuartzFilter")] = f }
        let wrote = writer.map { $0(d, dest) } ?? d.write(to: dest, withOptions: options)
        guard wrote, sizeOf(dest) > 0 else { try? FileManager.default.removeItem(at: dest); throw FileToolError.writeFailed }
        let before = sizeOf(url), after = sizeOf(dest)
        if after >= before { try? FileManager.default.removeItem(at: dest); throw FileToolError.notSmaller }
        return (dest, before, after)
    }

    // MARK: 图片 ↔ PDF

    /// 几张图按文件名顺序做成一个 PDF（一张图一页）；只选一张就是「名字.pdf」，多张是「第一张名字-合集.pdf」
    public static func imagesToPDF(_ urls: [URL]) throws -> (url: URL, pages: Int) {
        let list = sortedByName(urls).filter(ImageTools.isImage).prefix(maxFiles)
        guard let first = list.first else { throw FileToolError.empty }
        let doc = PDFDocument()
        for u in list {
            guard let src = CGImageSourceCreateWithURL(u as CFURL, nil) else { continue }
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                         kCGImageSourceThumbnailMaxPixelSize: 6000, kCGImageSourceShouldCacheImmediately: true]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { continue }
            let ns = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            if let page = PDFPage(image: ns) { doc.insert(page, at: doc.pageCount) }
        }
        guard doc.pageCount > 0 else { throw FileToolError.unreadable }
        let dest = out(first, suffix: list.count > 1 ? "-" + L("合集") : "", ext: "pdf")
        guard doc.write(to: dest), sizeOf(dest) > 0 else { try? FileManager.default.removeItem(at: dest); throw FileToolError.writeFailed }
        return (dest, doc.pageCount)
    }

    /// PDF 每一页存成 PNG（约 144 dpi）：「名字-第1页.png」，最多 100 页
    public static func pdfToImages(_ url: URL, scale: CGFloat = 2, maxPageCount: Int = 100) throws -> [URL] {
        let d = try open(url)
        guard d.pageCount <= maxPageCount else { throw FileToolError.badRange }
        var outs: [URL] = []
        for i in 0..<d.pageCount {
            guard let page = d.page(at: i) else { continue }
            let box = page.bounds(for: .mediaBox)
            let size = NSSize(width: max(box.width * scale, 1), height: max(box.height * scale, 1))
            let img = page.thumbnail(of: size, for: .mediaBox)
            guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
            let dest = out(url, suffix: "-" + L("第%@页", String(i + 1)), ext: "png")
            guard let dst = CGImageDestinationCreateWithURL(dest as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw FileToolError.writeFailed }
            CGImageDestinationAddImage(dst, cg, nil)
            guard CGImageDestinationFinalize(dst), sizeOf(dest) > 0 else { try? FileManager.default.removeItem(at: dest); throw FileToolError.writeFailed }
            outs.append(dest)
        }
        guard !outs.isEmpty else { throw FileToolError.unreadable }
        return outs
    }
}
