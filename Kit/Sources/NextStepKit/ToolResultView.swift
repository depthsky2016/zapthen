import SwiftUI
import AppKit

// 卡 17：处理结果面板。开发者小工具（JSON、时间戳、解码…）、二维码、图片处理的结果都在这一个面板里显示：
// 标题 + 结果正文（可滚动）+ 按钮（复制 / 替换 / 复制图片 / 存到下载 / 打开 / 在访达中显示）。

@MainActor
public final class ToolResultModel: ObservableObject {
    public enum Body: Equatable {
        case text(String, detail: String?)
        case image(Data, caption: String?)
        case message(String)
        /// 改尺寸：自定义长边（像素）
        case resizeInput
        /// 0.24.0：PDF 按页码拆分：输入「1-3, 5」
        case rangeInput(pageHint: String)
        /// 0.41.0：取色结果：色块 + HEX / RGB / HSL / CSS / Swift 五行，点哪行复制哪种
        case color(ColorCard)
    }

    public struct Button: Identifiable {
        public let id: String
        public let title: String
        public let symbol: String
        public let primary: Bool
        public let run: () -> Void
        public init(id: String, title: String, symbol: String, primary: Bool = false, run: @escaping () -> Void) {
            self.id = id; self.title = title; self.symbol = symbol; self.primary = primary; self.run = run
        }
    }

    public let title: String
    public let symbol: String
    @Published public var body: Body
    @Published public var buttons: [Button]
    /// 按钮点过之后短暂显示的一句（「已复制」）
    @Published public var flash: String?
    @Published public var resizeText = "1600"
    public var onResize: ((Int) -> Void)?
    @Published public var rangeText = ""
    public var onRange: ((String) -> Void)?
    /// 0.41.0：取色结果卡里点了某一行格式
    public var onCopyFormat: ((ColorFormat) -> Void)?
    private var flashToken = 0

    /// 0.46.0：专属图标 id（tool.qr 等）；nil = 用 symbol 画 SF Symbol
    public var iconID: String?

    public init(title: String, symbol: String, body: Body, buttons: [Button] = [], iconID: String? = nil) {
        self.iconID = iconID
        self.title = title; self.symbol = symbol; self.body = body; self.buttons = buttons
    }

    public func showFlash(_ text: String) {
        flash = text
        flashToken += 1
        let t = flashToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let self, self.flashToken == t else { return }
            self.flash = nil
        }
    }

    public var copyableText: String? {
        if case .text(let t, _) = body { return t }
        return nil
    }
}

public struct ToolResultView: View {
    @ObservedObject var model: ToolResultModel
    @ObservedObject private var lang = LanguageStore.shared
    public init(model: ToolResultModel) { self.model = model }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: ZSpace.s2) {
                if let id = model.iconID, ZIcon.has(id) { ZIcon(id: id, size: 24) } else { Image(systemName: model.symbol).font(.system(size: ZSize.body, weight: .semibold)).foregroundStyle(ZapthenStyle.accent) }
                Text(model.title).font(.system(size: ZSize.body, weight: .semibold))
                Spacer(minLength: 4)
                if let f = model.flash {
                    Label(f, systemImage: "checkmark.circle.fill").font(.system(size: ZSize.label)).foregroundStyle(.green.opacity(0.85))
                }
            }
            .padding(.horizontal, ZSpace.s4).padding(.top, ZSpace.s3).padding(.bottom, ZSpace.s2)
            Divider().opacity(0.6)
            content
            if !model.buttons.isEmpty {
                Divider().opacity(0.6)
                HStack(spacing: ZSpace.s2) {
                    ForEach(model.buttons) { b in
                        Button(action: b.run) {
                            Label(b.title, systemImage: b.symbol)
                                .font(.system(size: ZSize.meta, weight: .medium))
                                .foregroundStyle(b.primary ? ZapthenStyle.onAccent : ZapthenStyle.accent)
                                .lineLimit(1).fixedSize()
                                .padding(.horizontal, ZSpace.s3).frame(height: 26)
                                .background(Capsule().fill(b.primary ? ZapthenStyle.accent : ZapthenStyle.chipFill))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 0)
                    Text(L("Esc 关闭")).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2)
                }
                .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s2)
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch model.body {
        case .text(let text, let detail):
            VStack(alignment: .leading, spacing: ZSpace.s2) {
                ScrollView(.vertical) {
                    Text(text)
                        .font(.system(size: ZSize.meta, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 200)
                .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail)
                        .font(.system(size: ZSize.label, design: .monospaced)).foregroundStyle(ZapthenStyle.text2)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(ZSpace.s4)
        case .image(let data, let caption):
            VStack(spacing: ZSpace.s2) {
                if let img = NSImage(data: data) {
                    Image(nsImage: img).interpolation(.none).resizable().scaledToFit().frame(width: 180, height: 180)
                        .background(Color.white).clipShape(RoundedRectangle(cornerRadius: ZRadius.control, style: .continuous))
                }
                if let caption {
                    Text(caption).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2).lineLimit(2).truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(ZSpace.s4)
        case .color(let card):
            ColorCardView(card: card) { model.onCopyFormat?($0) }
        case .message(let text):
            Text(text).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(ZSpace.s4)
        case .rangeInput(let hint):
            VStack(alignment: .leading, spacing: ZSpace.s2) {
                HStack(spacing: ZSpace.s2) {
                    Text(L("页码")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                    TextField("1-3, 5", text: $model.rangeText).textFieldStyle(.roundedBorder).frame(width: 200)
                        .onSubmit { model.onRange?(model.rangeText) }
                    Spacer(minLength: 0)
                }
                Text(hint).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2)
            }
            .padding(ZSpace.s4)
        case .resizeInput:
            HStack(spacing: ZSpace.s2) {
                Text(L("长边")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                TextField("1600", text: $model.resizeText)
                    .textFieldStyle(.roundedBorder).frame(width: 90)
                    .onSubmit { if let n = Int(model.resizeText) { model.onResize?(n) } }
                Text(L("像素")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                Spacer(minLength: 0)
            }
            .padding(ZSpace.s4)
        }
    }
}
