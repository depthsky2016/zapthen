import Foundation
import Vision
import CoreImage
import ImageIO
import UniformTypeIdentifiers

// 0.24.0 抠图（去背景）：访达里选中图片 → 面板。用系统的前景识别（Vision，macOS 14+，离线），找出画面里的主体，
// 背景变透明，存成「名字-抠图.png」放在原图旁边，不覆盖原图。找不到主体的图不生成文件，提示「没找到主体」。

public enum CutoutTool {
    public static let maxFiles = 20
    /// 太大的图先缩到这个长边再识别（识别速度和内存），输出也是这个尺寸
    static let maxEdge = 4096

    public static func cutout(_ url: URL) throws -> URL {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(src) > 0 else { throw FileToolError.unreadable }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxEdge, kCGImageSourceShouldCacheImmediately: true]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { throw FileToolError.unreadable }
        let masked = try foregroundImage(cg)
        let dest = ImageTools.outputURL(for: url, suffix: "-" + L("抠图"), ext: "png")
        guard let dst = CGImageDestinationCreateWithURL(dest as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw FileToolError.writeFailed }
        CGImageDestinationAddImage(dst, masked, nil)
        guard CGImageDestinationFinalize(dst), PDFTools.sizeOf(dest) > 0 else { try? FileManager.default.removeItem(at: dest); throw FileToolError.writeFailed }
        return dest
    }

    /// 前景主体保留、背景透明的图。没有识别到主体抛 noSubject
    public static func foregroundImage(_ cg: CGImage) throws -> CGImage {
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        let request = VNGenerateForegroundInstanceMaskRequest()
        do { try handler.perform([request]) } catch { throw FileToolError.noSubject }
        guard let obs = request.results?.first, !obs.allInstances.isEmpty else { throw FileToolError.noSubject }
        let buffer: CVPixelBuffer
        do { buffer = try obs.generateMaskedImage(ofInstances: obs.allInstances, from: handler, croppedToInstancesExtent: false) } catch { throw FileToolError.noSubject }
        let ci = CIImage(cvPixelBuffer: buffer)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let out = CIContext(options: [.useSoftwareRenderer: false]).createCGImage(ci, from: ci.extent, format: .RGBA8, colorSpace: space) else { throw FileToolError.writeFailed }
        return out
    }
}
