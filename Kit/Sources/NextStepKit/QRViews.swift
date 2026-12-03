import SwiftUI
import AppKit

// 卡 17：剪贴板里的图片含二维码时，在粘贴列表和「剪贴板与笔记」窗口里直接显示识别出来的内容，可复制，是网址可打开。
// 识别在后台线程做、按路径缓存；识别不出来什么都不显示。

public enum QRAction: Sendable { case found, copy, open }

/// 窗口右栏图片下面的一条：识别出的内容 + 复制 + 打开
struct QRFoundBar: View {
    let path: String
    let handler: (QRAction, String) -> Void
    @State private var text: String?

    var body: some View {
        Group {
            if let text {
                HStack(spacing: ZSpace.s2) {
                    Image(systemName: "qrcode").font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.accent)
                    Text(text).font(.system(size: ZSize.meta)).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                    Spacer(minLength: 4)
                    QRButtons(text: text, handler: handler)
                }
                .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s2)
                .background(Color(nsColor: .quaternarySystemFill))
            }
        }
        .task(id: path) {
            text = nil
            let found: String? = await withCheckedContinuation { c in QRScanCache.shared.scan(path: path) { c.resume(returning: $0) } }
            text = found
            if found != nil { handler(.found, found!) }
        }
    }
}

struct QRButtons: View {
    let text: String
    let handler: (QRAction, String) -> Void

    var body: some View {
        HStack(spacing: ZSpace.s2) {
            Button { handler(.copy, text) } label: { Image(systemName: "doc.on.doc").frame(width: 16) }
                .buttonStyle(.plain).foregroundStyle(ZapthenStyle.accent).help(L("复制识别出的内容"))
            if QRCodeTool.openableURL(text) != nil {
                Button { handler(.open, text) } label: { Image(systemName: "safari").frame(width: 16) }
                    .buttonStyle(.plain).foregroundStyle(ZapthenStyle.accent).help(L("在浏览器里打开"))
            }
        }
    }
}
