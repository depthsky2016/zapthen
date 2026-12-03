import Foundation
import ImageIO
import UniformTypeIdentifiers
import CoreGraphics

// 卡 17：访达里选中图片后的处理：压缩（质量 80%）、转 JPEG / PNG / HEIC / WebP、改尺寸。全部是本机 ImageIO，
// 输出放在原图旁边，永远不覆盖原图（重名就加序号）。元数据（拍摄位置等）不带进新文件。

public enum ImageFormat: String, CaseIterable, Sendable {
    case jpeg, png, heic, webp

    var typeIdentifier: String {
        switch self { case .jpeg: "public.jpeg"; case .png: "public.png"; case .heic: "public.heic"; case .webp: "org.webmproject.webp" }
    }
    public var fileExtension: String { self == .jpeg ? "jpg" : rawValue }
    public var label: String {
        switch self { case .jpeg: "JPEG"; case .png: "PNG"; case .heic: "HEIC"; case .webp: "WebP" }
    }
    var isLossy: Bool { self != .png }

    public static func of(_ url: URL) -> ImageFormat? {
        switch url.pathExtension.lowercased() {
        case "jpg", "jpeg": .jpeg
        case "png": .png
        case "heic", "heif": .heic
        case "webp": .webp
        default: nil
        }
    }
}

public enum ImageOperation: Equatable, Sendable {
    case compress
    case convert(ImageFormat)
    case resize(longEdge: Int)

    public var telemetry: TelemetryEvent.ImageToolOp {
        switch self {
        case .compress: .compress
        case .convert(let f): switch f { case .jpeg: .jpeg; case .png: .png; case .heic: .heic; case .webp: .webp }
        case .resize: .resize
        }
    }
}

public struct ImageToolResult: Equatable, Sendable {
    /// 0.22.0：每张处理前后的大小（提示里写明）
    public struct Item: Equatable, Sendable {
        public let name: String
        public let before: Int64
        public let after: Int64
        public init(name: String, before: Int64, after: Int64) { self.name = name; self.before = before; self.after = after }
    }
    public var outputs: [URL] = []
    public var items: [Item] = []
    public var skipped = 0
    public var failed = 0
    /// 0.22.0 E10：压缩后反而更大（或一样大），没有生成新文件的张数
    public var notSmaller = 0
    public var sourceBytes: Int64 = 0
    public var outputBytes: Int64 = 0
    /// 省下的字节（输出比原图小时才为正）
    public var savedBytes: Int64 { max(0, sourceBytes - outputBytes) }
    public init() {}
}

public enum ImageTools {
    public static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "webp", "tif", "tiff", "bmp", "gif"]
    public static let compressQuality = 0.8
    public static let maxSelection = 50

    public static func isImage(_ url: URL) -> Bool { imageExtensions.contains(url.pathExtension.lowercased()) }

    /// 这台 Mac 的 ImageIO 能不能写 WebP（不能就不显示「转 WebP」）
    public static var canWriteWebP: Bool {
        (CGImageDestinationCopyTypeIdentifiers() as? [String])?.contains(ImageFormat.webp.typeIdentifier) == true
    }

    /// 输出文件名：原名 + 后缀 + 扩展名；已存在就加 " 2"、" 3"…（`exists` 可注入，单测不碰磁盘）
    public static func outputURL(for source: URL, suffix: String, ext: String, exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        let dir = source.deletingLastPathComponent()
        let base = source.deletingPathExtension().lastPathComponent + suffix
        var candidate = dir.appendingPathComponent(base).appendingPathExtension(ext)
        var n = 2
        while exists(candidate) || candidate.path == source.path {
            candidate = dir.appendingPathComponent("\(base) \(n)").appendingPathExtension(ext)
            n += 1
        }
        return candidate
    }

    /// 这种处理对这张图用什么格式、什么后缀；不需要处理（已是目标格式、本来就比目标小）返回 nil
    static func plan(_ op: ImageOperation, source: URL, pixelSize: (Int, Int), hasAlpha: Bool) -> (format: ImageFormat, suffix: String, maxPixel: Int)? {
        let longEdge = max(pixelSize.0, pixelSize.1)
        let src = ImageFormat.of(source)
        switch op {
        case .compress:
            let fmt: ImageFormat
            switch src {
            case .jpeg?: fmt = .jpeg
            case .heic?: fmt = .heic
            case .webp? where canWriteWebP: fmt = .webp
            default: fmt = hasAlpha ? .png : .jpeg
            }
            return (fmt, "-" + L("压缩"), longEdge)
        case .convert(let f):
            if src == f { return nil }
            return (f, "", longEdge)
        case .resize(let edge):
            guard edge >= 16, edge < longEdge else { return nil }
            let fmt: ImageFormat = src.map { $0 == .webp && !canWriteWebP ? .png : $0 } ?? (hasAlpha ? .png : .jpeg)
            return (fmt, "-\(edge)", edge)
        }
    }

    enum ToolError: Error { case unreadable, writeFailed, notSmaller }

    /// 处理一张图。返回 nil = 不需要处理（已是目标格式 / 本来就比目标小）。出错抛 ToolError。
    public static func process(_ url: URL, op: ImageOperation) throws -> URL? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(src) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int else { throw ToolError.unreadable }
        let hasAlpha = (props[kCGImagePropertyHasAlpha] as? Bool) ?? false
        guard let plan = plan(op, source: url, pixelSize: (w, h), hasAlpha: hasAlpha) else { return nil }
        let thumbOpts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                          kCGImageSourceThumbnailMaxPixelSize: plan.maxPixel, kCGImageSourceShouldCacheImmediately: true]
        guard var cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary) else { throw ToolError.unreadable }
        if plan.format == .jpeg { cg = flattenedOnWhite(cg) }            // JPEG 没有透明度：透明处铺白，免得变黑
        let out = outputURL(for: url, suffix: plan.suffix, ext: plan.format.fileExtension)
        guard let dest = CGImageDestinationCreateWithURL(out as CFURL, plan.format.typeIdentifier as CFString, 1, nil) else { throw ToolError.writeFailed }
        var options: [CFString: Any] = [:]
        if plan.format.isLossy { options[kCGImageDestinationLossyCompressionQuality] = compressQuality }
        CGImageDestinationAddImage(dest, cg, options as CFDictionary)
        guard CGImageDestinationFinalize(dest), let size = try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int64, size > 0 else {
            try? FileManager.default.removeItem(at: out)
            throw ToolError.writeFailed
        }
        // 0.22.0 E10：压缩的结果不比原图小（已经压过的 JPEG、带透明的 PNG）就不留这个文件
        if case .compress = op, let new = try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int64,
           let old = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64, new >= old {
            try? FileManager.default.removeItem(at: out)
            throw ToolError.notSmaller
        }
        return out
    }

    static func flattenedOnWhite(_ cg: CGImage) -> CGImage {
        guard cg.alphaInfo != .none, cg.alphaInfo != .noneSkipFirst, cg.alphaInfo != .noneSkipLast,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return cg }
        c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        c.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        return c.makeImage() ?? cg
    }

    /// 批量处理，逐张统计（一张出错不影响其它）
    public static func run(_ urls: [URL], op: ImageOperation) -> ImageToolResult {
        var r = ImageToolResult()
        for u in urls.prefix(maxSelection) {
            let size = (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int64) ?? 0
            do {
                if let out = try process(u, op: op) {
                    let after = (try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int64) ?? 0
                    r.outputs.append(out)
                    r.items.append(.init(name: u.lastPathComponent, before: size, after: after))
                    r.sourceBytes += size
                    r.outputBytes += after
                } else { r.skipped += 1 }
            } catch ToolError.notSmaller { r.notSmaller += 1 } catch { r.failed += 1 }
        }
        return r
    }

    /// 「已存 3 张，省了 1.2 MB」+ 每张前后大小（最多列 3 张）；压缩后更大的不生成，单独说一句
    public static func summary(_ r: ImageToolResult) -> String {
        let f = ByteCountFormatter(); f.countStyle = .file
        var head: String
        if r.outputs.isEmpty {
            if r.notSmaller > 0 { return r.notSmaller == 1 ? L("这张图已经是最小了，没有生成新文件") : L("这 %lld 张图已经是最小了，没有生成新文件", r.notSmaller) }
            return r.failed > 0 ? L("图片没能处理") : L("没有需要处理的图片（已经是目标格式或尺寸）")
        }
        if r.savedBytes > 0 { head = L("已存 %lld 张，省了 %@", r.outputs.count, f.string(fromByteCount: r.savedBytes)) } else { head = L("已存 %lld 张", r.outputs.count) }
        if r.notSmaller > 0 { head += L("；另有 %lld 张已经是最小，没有生成", r.notSmaller) }
        let detail = r.items.prefix(3).map { $0.name + "  " + f.string(fromByteCount: $0.before) + " → " + f.string(fromByteCount: $0.after) }
        return ([head] + detail).joined(separator: "\n")
    }
}
