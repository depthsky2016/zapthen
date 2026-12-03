import Foundation

// 0.24.0 访达里选中文件后能做的事。入口面板的「选中的文件」一区、结果提示、遥测都用这一份。

public enum FileOperation: Equatable, Sendable {
    case pdfMerge, pdfSplitPages, pdfSplitRanges, pdfCompress
    case imagesToPDF, pdfToImages
    case cutout
    case rename

    public var telemetry: TelemetryEvent.FileToolType {
        switch self {
        case .pdfMerge: .pdfMerge
        case .pdfSplitPages, .pdfSplitRanges: .pdfSplit
        case .pdfCompress: .pdfCompress
        case .imagesToPDF: .imageToPDF
        case .pdfToImages: .pdfToImage
        case .cutout: .cutout
        case .rename: .rename
        }
    }

    public var plugin: ToolPlugin {
        switch self {
        case .pdfMerge, .pdfSplitPages, .pdfSplitRanges, .pdfCompress: .pdf
        case .imagesToPDF, .pdfToImages: .pdfImage
        case .cutout: .cutout
        case .rename: .rename
        }
    }
}

/// 一次文件类处理的结果（提示里写几个成功、几个不行、省了多少）
public struct FileToolOutcome: Equatable, Sendable {
    public var outputs: [URL] = []
    public var failed = 0
    public var locked = 0
    public var notSmaller = 0
    public var noSubject = 0
    public var before: Int64 = 0
    public var after: Int64 = 0
    /// 一句话成果（「3 个 PDF 合并成 12 页」）；失败时为空
    public var headline: String?
    public init() {}
}

public enum FileOps {
    /// 访达选中的文件最多处理几个
    public static let maxSelection = 50

    /// 入口面板里这一组文件的可做之事（按选中的文件种类和已加载的插件）。纯函数，单测直接覆盖。
    /// 返回 (操作, 标题, 说明, 图标)。没有可做的返回空，面板里就不出现这一区。
    public static func rows(paths: [String], enabled: Set<ToolPlugin>) -> [(op: FileOperation, title: String, detail: String, symbol: String)] {
        let urls = paths.map { URL(fileURLWithPath: $0) }
        let pdfs = urls.filter(PDFTools.isPDF), images = urls.filter(ImageTools.isImage)
        var out: [(FileOperation, String, String, String)] = []
        if enabled.contains(.pdf) {
            if pdfs.count >= 2 { out.append((.pdfMerge, L("合并 %lld 个 PDF", pdfs.count), L("按文件名顺序"), "doc.on.doc")) }
            if pdfs.count == 1 {
                out.append((.pdfSplitPages, L("拆成单页"), "", "square.split.2x1"))
                out.append((.pdfSplitRanges, L("按页码拆分…"), L("比如 1-3, 5"), "scissors"))
            }
            if !pdfs.isEmpty { out.append((.pdfCompress, L("压缩 PDF"), L("变大就不生成"), "arrow.down.right.and.arrow.up.left")) }
        }
        if enabled.contains(.pdfImage) {
            if !images.isEmpty { out.append((.imagesToPDF, images.count == 1 ? L("转成 PDF") : L("合成一个 PDF"), images.count == 1 ? "" : L("一张图一页"), "doc.richtext")) }
            if !pdfs.isEmpty { out.append((.pdfToImages, L("每页存成图片"), "PNG", "photo.on.rectangle")) }
        }
        if enabled.contains(.cutout), !images.isEmpty { out.append((.cutout, L("抠图（去背景）"), L("存成透明底 PNG"), "person.crop.rectangle")) }
        if enabled.contains(.rename), urls.count >= 2 { out.append((.rename, L("批量改名…"), L("先预览，可撤销"), "pencil.and.list.clipboard")) }
        return out
    }

    /// 这组文件有哪些小工具能处理（按种类）；没加载任何一个时，面板里给「去加载」。纯函数。
    public static func suggestedPlugins(paths: [String]) -> [ToolPlugin] {
        let urls = paths.map { URL(fileURLWithPath: $0) }
        var out: [ToolPlugin] = []
        if urls.contains(where: PDFTools.isPDF) { out += [.pdf, .pdfImage] }
        if urls.contains(where: ImageTools.isImage) { out += [.image, .ocr, .pdfImage, .cutout] }
        if urls.count >= 2 { out.append(.rename) }
        var seen = Set<ToolPlugin>()
        return out.filter { seen.insert($0).inserted }
    }

    /// 结果提示：成功几个、哪几个不行
    public static func summary(_ op: FileOperation, _ r: FileToolOutcome) -> String {
        var parts: [String] = []
        if let h = r.headline { parts.append(h) }
        if r.after > 0, r.before > r.after {
            let f = ByteCountFormatter(); f.countStyle = .file
            parts.append(L("%1$@ → %2$@，省了 %3$@", f.string(fromByteCount: r.before), f.string(fromByteCount: r.after), f.string(fromByteCount: r.before - r.after)))
        }
        if r.notSmaller > 0 { parts.append(r.notSmaller == 1 ? L("这个 PDF 已经是最小了，没有生成新文件") : L("%lld 个 PDF 已经是最小了，没有生成新文件", r.notSmaller)) }
        if r.noSubject > 0 { parts.append(L("%lld 张图没找到主体，没有生成", r.noSubject)) }
        if r.locked > 0 { parts.append(L("%lld 个文件有密码，没法处理", r.locked)) }
        if r.failed > 0 { parts.append(L("%lld 个没处理成功", r.failed)) }
        return parts.isEmpty ? L("没有可以处理的文件") : parts.joined(separator: "\n")
    }

    /// 在后台线程跑：返回结果。rename 不走这里（有预览窗口）。
    public static func run(_ op: FileOperation, urls: [URL], ranges: String? = nil) -> FileToolOutcome {
        var r = FileToolOutcome()
        let pdfs = urls.filter(PDFTools.isPDF), images = urls.filter(ImageTools.isImage)
        func note(_ e: Error) {
            switch e as? FileToolError {
            case .locked?: r.locked += 1
            case .notSmaller?: r.notSmaller += 1
            case .noSubject?: r.noSubject += 1
            default: r.failed += 1
            }
        }
        switch op {
        case .pdfMerge:
            do {
                let m = try PDFTools.merge(pdfs)
                r.outputs = [m.url]; r.headline = L("%1$lld 个 PDF 合并成 %2$lld 页", pdfs.count, m.pages)
            } catch { note(error) }
        case .pdfSplitPages, .pdfSplitRanges:
            guard let u = pdfs.first else { break }
            do {
                r.outputs = op == .pdfSplitPages ? try PDFTools.splitEachPage(u) : try PDFTools.split(u, ranges: ranges ?? "")
                r.headline = L("拆成了 %lld 个 PDF", r.outputs.count)
            } catch { note(error) }
        case .pdfCompress:
            for u in pdfs.prefix(PDFTools.maxFiles) {
                do { let c = try PDFTools.compress(u); r.outputs.append(c.url); r.before += c.before; r.after += c.after } catch { note(error) }
            }
            if !r.outputs.isEmpty { r.headline = L("压缩了 %lld 个 PDF", r.outputs.count) }
        case .imagesToPDF:
            do {
                let m = try PDFTools.imagesToPDF(images)
                r.outputs = [m.url]; r.headline = L("%1$lld 张图做成 %2$lld 页 PDF", images.count, m.pages)
            } catch { note(error) }
        case .pdfToImages:
            for u in pdfs.prefix(PDFTools.maxFiles) {
                do { r.outputs += try PDFTools.pdfToImages(u) } catch { note(error) }
            }
            if !r.outputs.isEmpty { r.headline = L("存了 %lld 张图片", r.outputs.count) }
        case .cutout:
            for u in images.prefix(CutoutTool.maxFiles) {
                do { r.outputs.append(try CutoutTool.cutout(u)) } catch { note(error) }
            }
            if !r.outputs.isEmpty { r.headline = L("已抠出 %lld 张透明底图", r.outputs.count) }
        case .rename: break
        }
        return r
    }
}
