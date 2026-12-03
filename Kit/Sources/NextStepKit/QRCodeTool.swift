import Foundation
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins

// 卡 17：二维码。生成用 CoreImage 的 CIQRCodeGenerator，识别用 CIDetector。全部在本机。

public enum QRCodeTool {
    /// 能放进一个码的文字上限（纠错 M 档）
    public static let maxTextLength = 1_200

    /// 生成 PNG：每个格子 scale 像素，四周留 4 格白边
    public static func generate(_ text: String, scale: Int = 8) -> Data? {
        guard !text.isEmpty, text.count <= maxTextLength, let data = text.data(using: .utf8) else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "M"
        guard let out = filter.outputImage else { return nil }
        let ctx = CIContext(options: [.useSoftwareRenderer: true])
        guard let cg = ctx.createCGImage(out, from: out.extent) else { return nil }
        let modules = cg.width, quiet = 4
        let side = (modules + quiet * 2) * scale
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: side, height: side))
        c.interpolationQuality = .none
        c.draw(cg, in: CGRect(x: quiet * scale, y: quiet * scale, width: modules * scale, height: modules * scale))
        guard let img = c.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])
    }

    /// 图片里所有二维码的内容（识别不出来是空数组）
    public static func decode(imageData: Data) -> [String] {
        guard let ci = CIImage(data: imageData) else { return [] }
        return decode(ciImage: ci)
    }

    public static func decode(imageURL: URL) -> [String] {
        guard let ci = CIImage(contentsOf: imageURL) else { return [] }
        return decode(ciImage: ci)
    }

    static func decode(ciImage: CIImage) -> [String] {
        guard let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: CIContext(options: [.useSoftwareRenderer: true]),
                                        options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) else { return [] }
        let found = detector.features(in: ciImage).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        return found.filter { !$0.isEmpty }
    }

    /// 识别出来的内容能不能「打开」：只放行 http / https
    public static func openableURL(_ s: String) -> URL? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.contains(where: \.isWhitespace), let u = URL(string: t), let scheme = u.scheme?.lowercased(),
              scheme == "http" || scheme == "https", u.host?.isEmpty == false else { return nil }
        return u
    }
}

/// 图片里的二维码识别结果缓存（按文件路径）：列表每次出现不重复识别。识别在后台线程做，结果回主线程。
public final class QRScanCache: @unchecked Sendable {
    public static let shared = QRScanCache()
    private let lock = NSLock()
    private var cache: [String: String?] = [:]
    private let queue = DispatchQueue(label: "dev.local.zapthen.qrscan", qos: .utility)

    /// 已有结果直接给（`.some(nil)` = 扫过，没有二维码）；没有结果返回 nil 并在后台识别，完成后调 done
    public func cached(_ path: String) -> String?? {
        guard ToolPluginStore().isEnabled(.qr) else { return .some(nil) }          // 「二维码」小工具没加载：当作没有二维码
        lock.lock(); defer { lock.unlock() }
        return cache[path]
    }

    public func scan(path: String, done: @escaping @Sendable (String?) -> Void) {
        guard ToolPluginStore().isEnabled(.qr) else { done(nil); return }
        if let hit = cached(path) { done(hit); return }
        queue.async { [self] in
            let first = QRCodeTool.decode(imageURL: URL(fileURLWithPath: path)).first
            lock.lock(); cache[path] = .some(first); lock.unlock()
            DispatchQueue.main.async { done(first) }
        }
    }
}
