import Foundation
import AppKit
import ImageIO
import CryptoKit
import UniformTypeIdentifiers
import ItemsCore

// 卡 15（0.16.0）：剪贴板里的图片。纯逻辑 + 文件读写，不碰 NSPasteboard.general（剪贴板由 ClipPasteboard 注入）。
// 原图存 `<数据目录>/clips/<yyyy-mm>/<id>.<ext>`，缩略图 `<id>.thumb.png`（最长边 200 px）。

/// 剪贴板上认的图片类型，按优先级：PNG > JPEG > HEIC > TIFF（TIFF 是未压缩的，转成 PNG 再存）
public enum ClipImageType: String, CaseIterable, Sendable {
    case png = "public.png", jpeg = "public.jpeg", heic = "public.heic", tiff = "public.tiff"

    public var fileExtension: String {
        switch self { case .png, .tiff: return "png"; case .jpeg: return "jpg"; case .heic: return "heic" }
    }
    /// 写进条目附件的 MIME
    public var mime: String {
        switch self { case .png, .tiff: return "image/png"; case .jpeg: return "image/jpeg"; case .heic: return "image/heic" }
    }
    /// 存下来之后的类型（TIFF 存成 PNG）
    public var storedType: ClipImageType { self == .tiff ? .png : self }

    public static func preferred(in typeNames: [String]) -> ClipImageType? {
        for t in allCases where typeNames.contains(t.rawValue) { return t }
        return nil
    }

    public static func fromExtension(_ ext: String) -> ClipImageType? {
        switch ext.lowercased() { case "png": return .png; case "jpg", "jpeg": return .jpeg; case "heic": return .heic; default: return nil }
    }
}

/// 图片和同时存在的文字谁说了算
public enum ClipImagePolicy {
    /// 单张上限 20 MB
    public static let sizeLimit = 20 * 1024 * 1024
    /// TIFF 等未压缩数据超过这个就不再尝试转码（直接记「图片过大未保存」）
    public static let rawLimit = 120 * 1024 * 1024
    /// 总量上限 1 GB
    public static let totalLimit = 1 << 30

    /// 剪贴板里图片和文字同时存在时：没有文字，或文字只是一个网址（浏览器「拷贝图片」会附上图片地址）→ 记图片；
    /// 其余（表格、富文本复制时系统顺手附的一张渲染图）仍按文字记
    public static func imageWins(text: String?) -> Bool {
        guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return true }
        return !t.contains(where: \.isWhitespace) && Provenance.cleanURL(t) != nil
    }
}

public struct PreparedClipImage: Equatable, Sendable {
    public var data: Data
    public var type: ClipImageType
    public var width: Int
    public var height: Int
    public var hash: String
}

public enum ClipImageCodec {
    public static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// 像素宽高；读不出来返回 nil（当作不是图片）
    public static func pixelSize(_ data: Data) -> (w: Int, h: Int)? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else { return nil }
        return (w, h)
    }

    /// 任意图片数据 → PNG
    public static func pngData(_ data: Data) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil), let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cg, nil)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }

    /// 剪贴板上读到的原始数据 → 要存的数据（TIFF 转 PNG，其余原样）。读不出图返回 nil
    public static func prepare(raw: Data, type: ClipImageType) -> PreparedClipImage? {
        let stored = type.storedType
        let data: Data
        if type == .tiff {
            guard let png = pngData(raw) else { return nil }
            data = png
        } else {
            data = raw
        }
        guard let size = pixelSize(data) else { return nil }
        return PreparedClipImage(data: data, type: stored, width: size.w, height: size.h, hash: sha256(data))
    }

    /// 最长边 200 px 的缩略图（PNG）
    public static func thumbnail(_ data: Data, maxPixel: Int = 200) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxPixel]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cg, nil)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }
}

/// 图片文件的存放：库里只存相对路径（相对数据库所在目录）
public struct ClipImageStore {
    public let root: URL
    public init(root: URL) { self.root = root }

    public func url(_ relative: String) -> URL { root.appendingPathComponent(relative) }

    public static func thumbPath(for relative: String) -> String {
        (relative as NSString).deletingPathExtension + ".thumb.png"
    }

    /// 写原图 + 缩略图，返回 (相对路径, 缩略图相对路径)；失败返回 nil（不留半截文件）
    public func save(_ image: PreparedClipImage, now: Date = Date(), calendar: Calendar = .current) -> (path: String, thumb: String?)? {
        let c = calendar.dateComponents([.year, .month], from: now)
        let rel = String(format: "clips/%04d-%02d", c.year ?? 1970, c.month ?? 1)
        let dir = root.appendingPathComponent(rel, isDirectory: true)
        let name = UUID().uuidString.lowercased() + "." + image.type.fileExtension
        let path = rel + "/" + name
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try image.data.write(to: url(path), options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: url(path))
            return nil
        }
        var thumb: String?
        if let t = ClipImageCodec.thumbnail(image.data) {
            let tp = Self.thumbPath(for: path)
            if (try? t.write(to: url(tp), options: .atomic)) != nil { thumb = tp }
        }
        return (path, thumb)
    }

    public func read(_ relative: String) -> Data? { try? Data(contentsOf: url(relative)) }

    /// 删原图和缩略图（不存在不算错）
    public func remove(_ relative: String) {
        try? FileManager.default.removeItem(at: url(relative))
        try? FileManager.default.removeItem(at: url(Self.thumbPath(for: relative)))
    }

    public func remove(_ list: [ItemAttachment], keeping: Set<String> = []) {
        for a in list where !keeping.contains(a.path) { remove(a.path) }
    }

    /// `clips/` 下的文件个数（自检、测试用）
    public func fileCount() -> Int {
        guard let e = FileManager.default.enumerator(at: root.appendingPathComponent("clips"), includingPropertiesForKeys: [.isRegularFileKey]) else { return 0 }
        var n = 0
        for case let u as URL in e where (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { n += 1 }
        return n
    }
}

/// 剪贴板历史里一张图的元数据（`clips` 表的 img_* 列）
public struct ClipImage: Equatable, Sendable {
    /// 原图相对路径；「图片过大未保存」时为空
    public var path: String
    public var thumb: String?
    public var width: Int
    public var height: Int
    public var bytes: Int
    public var hash: String
    public var tooLarge: Bool
    public init(path: String, thumb: String?, width: Int, height: Int, bytes: Int, hash: String, tooLarge: Bool = false) {
        self.path = path; self.thumb = thumb; self.width = width; self.height = height; self.bytes = bytes; self.hash = hash; self.tooLarge = tooLarge
    }

    public var sizeText: String { "\(width)×\(height)" }
}
