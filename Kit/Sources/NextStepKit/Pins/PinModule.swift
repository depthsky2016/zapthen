import SwiftUI
import AppKit

// 0.41.0（卡 41）：「钉在屏幕上」在底座上的全部注册。模块不另造窗口、定时器、联网层：
//   小窗      每个钉住的东西是一个可交互小窗（多个并存，可拖可缩，Esc 或 × 关）                        → OverlayHost（B1 可交互小窗）
//   入口      命令「钉在屏幕上」（钉剪贴板里最近一条，可固定、可绑键）；粘贴列表每条 → 展开里的「钉在屏幕上」   → CommandTable（B4）+ SendOptions 附加动作
// 取舍：钉住是临时的——重启不恢复，关掉不留任何数据（不记位置、不存内容）；不抢焦点，点一下才成为 key。
// 没加载「钉在屏幕上」时：命令不出现、→ 展开里没有这一项、不建任何窗口。

public enum PinKind: String, CaseIterable, Sendable { case text, image }

public enum PinContent: Equatable, Sendable {
    case text(String)
    case image(Data)

    public var kind: PinKind {
        switch self { case .text: .text; case .image: .image }
    }
}

public enum PinGeometry {
    /// 同时最多钉几个
    public static let maxPins = 8
    /// 文字最多钉多长（再长的只钉前面一段）
    public static let maxText = 8_000
    /// 图片最大字节（再大的不钉）
    public static let maxImageBytes = 30_000_000
    public static let textWidth: CGFloat = 300
    public static let narrowTextWidth: CGFloat = 200
    public static let imageLimit: CGFloat = 360
    static let imageMin: CGFloat = 80

    /// 小窗内容区的大小（不含阴影留白）。文字：按字数估行数；图片：等比缩进 360 × 360 的框，不放大
    public static func size(for content: PinContent, imageSize: CGSize? = nil) -> CGSize {
        switch content {
        case .text(let t):
            let paragraphs = t.split(separator: "\n", omittingEmptySubsequences: false)
            let longest = paragraphs.map(\.count).max() ?? 0
            let width = longest <= 12 ? narrowTextWidth : textWidth
            let cols = width == narrowTextWidth ? 18 : 30
            let lines = min(14, paragraphs.reduce(0) { $0 + max(1, Int((Double($1.count) / Double(cols)).rounded(.up))) })
            return CGSize(width: width, height: min(max(CGFloat(lines) * 20 + 34, 76), 340))
        case .image(let data):
            let raw = imageSize ?? NSImage(data: data)?.size ?? CGSize(width: imageLimit, height: imageLimit)
            guard raw.width > 0, raw.height > 0 else { return CGSize(width: imageLimit, height: imageLimit) }
            let scale = min(1, imageLimit / max(raw.width, raw.height))
            let w = max(raw.width * scale, imageMin), h = max(raw.height * scale, imageMin)
            return CGSize(width: w.rounded() + 16, height: h.rounded() + 16)      // 四周各留 8pt，图贴着小窗圆角会不好看
        }
    }

    /// 屏幕右上角：离右、上边缘各 24pt，每多一个往左下错开 28pt（循环 6 档），免得叠在一起。`inset` 是阴影留白，窗口 frame 比内容大一圈
    public static func cornerFrame(in visible: CGRect, windowSize: CGSize, index: Int, inset: CGFloat) -> CGRect {
        let step = CGFloat(index % 6) * 28
        return CGRect(x: visible.maxX - windowSize.width - 24 + inset - step, y: visible.maxY - windowSize.height - 24 + inset - step, width: windowSize.width, height: windowSize.height)
    }
}

@MainActor
public enum PinModule {
    /// App 层接的：剪贴板里最近一条（文字或图片）、底部轻提示
    public static var latestClip: () -> PinContent? = { nil }
    public static var showMessage: (String) -> Void = { _ in }
    public static var track: (TelemetryEvent) -> Void = { Telemetry.shared.track($0) }

    public static let commandID = "pin.screen"
    /// 此刻钉着的：浮层 id → 内容
    public private(set) static var pinned: [String: PinContent] = [:]
    private static var serial = 0

    public static func install(commands: CommandTable = .shared) {
        commands.register(CommandSpec(id: commandID, title: { L("钉在屏幕上") }, symbol: "pin", plugin: .pinScreen,
                                      panelKeywords: ["钉住", "釘住", "钉在屏幕上", "钉剪贴板", "pin", "pin to screen", "pin clipboard", "float", "ピン留め", "고정", "anheften", "épingler", "fijar"], group: { L("钉在屏幕上") }) { _ in pinLatest() })
    }

    /// 命令「钉在屏幕上」：钉剪贴板里最近一条
    public static func pinLatest(overlay: OverlayHost = .shared) {
        guard let content = latestClip() else { showMessage(L("剪贴板里没有可钉的文字或图片")); return }
        pin(content, overlay: overlay)
    }

    /// 钉一个东西。返回浮层 id；超过上限 / 太大 / 空的返回 nil（已经用轻提示说明）
    @discardableResult
    public static func pin(_ content: PinContent, overlay: OverlayHost = .shared) -> String? {
        var content = content
        switch content {
        case .text(let t):
            let trimmed = t.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { showMessage(L("剪贴板里没有可钉的文字或图片")); return nil }
            content = .text(String(trimmed.prefix(PinGeometry.maxText)))
        case .image(let d):
            guard !d.isEmpty, d.count <= PinGeometry.maxImageBytes, NSImage(data: d) != nil else { showMessage(L("这张图太大或打不开，没法钉")); return nil }
        }
        guard pinned.count < PinGeometry.maxPins else { showMessage(L("最多同时钉 %lld 个，先关掉几个", PinGeometry.maxPins)); return nil }
        serial += 1
        let id = "pin.\(serial)"
        let index = pinned.count
        let size = PinGeometry.size(for: content)
        var spec = OverlaySpec(id: id, kind: .interactive, dismissal: .persistent) {
            PinnedContentView(content: content, close: { close(id, overlay: overlay) })
        }
        spec.defaultSize = size
        spec.minSize = CGSize(width: 120, height: 70)
        spec.maxSize = CGSize(width: 900, height: 900)
        spec.takesKey = false                   // 不抢焦点：源 App 里还能接着打字，点一下小窗才成为 key
        spec.remembersFrame = false             // 临时的：不记位置，关掉不留数据，重启不恢复
        spec.initialFrame = { screen, windowSize in PinGeometry.cornerFrame(in: screen.visibleFrame, windowSize: windowSize, index: index, inset: PanelMetrics.shadowInset) }
        spec.onDismiss = { pinned[id] = nil }  // Esc 收起
        pinned[id] = content
        overlay.show(spec)
        track(.pinScreen(kind: content.kind))
        return id
    }

    public static func close(_ id: String, overlay: OverlayHost = .shared) {
        overlay.hide(id)
        pinned[id] = nil
    }

    public static func closeAll(overlay: OverlayHost = .shared) { for id in Array(pinned.keys) { close(id, overlay: overlay) } }

    /// 粘贴列表 / 面板剪贴板行的 → 展开里的「钉在屏幕上」
    public static func sendOption(loaded: Set<ToolPlugin>) -> [SendOption] {
        loaded.contains(.pinScreen) ? [SendOption(route: .extra(sendID), title: L("钉在屏幕上"), symbol: "pin")] : []
    }
    public static let sendID = "pin"
}

/// 「→ 展开」里的全部附加动作：文本变换的「换格式」+ 钉在屏幕上，都已按插件加载状态筛过
@MainActor
public enum ClipSendExtras {
    public static func options(loaded: Set<ToolPlugin>, registry: TextTransformRegistry = .shared) -> [SendOption] {
        registry.sendOptions(loaded: loaded) + PinModule.sendOption(loaded: loaded)
    }
}

// MARK: 视图

struct PinnedContentView: View {
    let content: PinContent
    let close: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            switch content {
            case .text(let t):
                ScrollView(.vertical) {
                    Text(t)
                        .font(.system(size: ZSize.body))
                        .foregroundStyle(ZapthenStyle.text1)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, ZSpace.s4).padding(.trailing, ZSpace.s6).padding(.vertical, ZSpace.s3)
                }
            case .image(let d):
                if let img = NSImage(data: d) {
                    Image(nsImage: img).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: ZRadius.control, style: .continuous))
                        .padding(ZSpace.s2)
                }
            }
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: ZSize.label, weight: .semibold)).foregroundStyle(ZapthenStyle.text2)
                    .frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("关闭"))
            .padding(ZSpace.s2)
        }
    }
}
