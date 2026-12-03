import AppKit

// 0.21.0 卡 21：笔记编辑器与「复制 / 贴到前台」的剪贴板读写。写：纯 Markdown + HTML 两种类型，打自有标记（不进剪贴板历史）。
// 读：自有标记 → 纯文本；HTML / RTF 里有格式 → 转 Markdown；纯文字原样；只有图片 → 图片。传入 NSPasteboard，单测用私有命名剪贴板。

public enum NotePasteboard {
    public enum Incoming: Equatable {
        case markdown(String)
        case plain(String)
        case image(Data)
        case none
    }

    /// 同时写 Markdown（`public.utf8-plain-text`）和 HTML，带自有标记
    public static func write(markdown: String, to pb: NSPasteboard) {
        NSPasteboardAdapter(pb).write([(ClipMarkers.plainText, markdown), (ClipMarkers.html, MarkdownHTML.fragment(markdown))], own: true, extraMarkers: [])
    }

    @MainActor
    public static func read(from pb: NSPasteboard) -> Incoming {
        let types = (pb.types ?? []).map(\.rawValue)
        let plain = pb.string(forType: .string)
        if types.contains(ClipMarkers.own), let plain { return .plain(plain) }
        let html = pb.string(forType: NSPasteboard.PasteboardType(ClipMarkers.html))
        let rtf = pb.data(forType: .rtf)
        if let md = RichPaste.markdown(html: html, rtf: rtf) { return .markdown(md) }
        if let plain, !plain.isEmpty { return .plain(plain) }
        if let png = pb.data(forType: .png) { return .image(png) }
        if let tiff = pb.data(forType: .tiff), let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) { return .image(png) }
        return .none
    }
}
