import AppKit
import QuickLookThumbnailing

// 0.44.0（卡 45）统一文件动作之「空格预览」：用系统的缩略图服务画一张预览图，就地显示在展开的动作下面。
// 不开 Quick Look 窗口（那会激活 App、抢走输入框的焦点）；只在用户按空格或点「预览」时才生成，用完即丢，不缓存、不常驻。
public enum FilePreviewer {
    public static let side: CGFloat = 320

    public static func thumbnail(path: String, side: CGFloat = FilePreviewer.side) async -> NSImage? {
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let req = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: side, height: side), scale: scale, representationTypes: .all)
        return await withCheckedContinuation { cont in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { rep, _ in
                cont.resume(returning: rep?.nsImage)
            }
        }
    }
}

extension PanelHomeModel {
    /// 仅供离屏出图 / 测试：直接放一张预览图
    public func setPreviewForRender(path: String, image: NSImage?) {
        thumbnailLoader = { _ in image }
        if let ref = results.compactMap({ shelfRef(of: $0) }).first(where: { $0.path == path }) { togglePreview(of: ref) }
    }
}
