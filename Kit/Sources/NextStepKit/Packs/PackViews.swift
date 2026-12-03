import SwiftUI
import AppKit

// 0.53.0（卡 56）工具包的原生界面：块渲染、图标、实时卡、分享图。
// 包只给数据；字号、颜色、间距、深浅色、八语、「减弱动态效果」全在这里定，所以一百个包放在一起也是一个 Zapthen。

// MARK: 图标

enum PackPath {
    /// SVG path 数据（64×64 画布）→ Path。支持 M L H V C Q Z（大小写），弧线不支持（遇到就连直线）
    static func parse(_ d: String, scale k: CGFloat) -> Path {
        var tokens: [String] = []
        var cur = ""
        for ch in d {
            if ch.isLetter { if !cur.isEmpty { tokens.append(cur); cur = "" }; tokens.append(String(ch)) }
            else if ch == "," || ch == " " || ch == "\n" { if !cur.isEmpty { tokens.append(cur); cur = "" } }
            else if ch == "-" { if !cur.isEmpty { tokens.append(cur) }; cur = "-" }
            else { cur.append(ch) }
        }
        if !cur.isEmpty { tokens.append(cur) }
        var p = Path()
        var i = 0, cmd = "M"
        var pt = CGPoint.zero, start = CGPoint.zero
        func num() -> CGFloat? { guard i < tokens.count, let v = Double(tokens[i]) else { return nil }; i += 1; return CGFloat(v) }
        func at(_ x: CGFloat, _ y: CGFloat, rel: Bool) -> CGPoint { rel ? CGPoint(x: pt.x + x, y: pt.y + y) : CGPoint(x: x, y: y) }
        func s(_ q: CGPoint) -> CGPoint { CGPoint(x: q.x * k, y: q.y * k) }
        var guardCount = 0
        while i < tokens.count, guardCount < 4000 {
            guardCount += 1
            if tokens[i].count == 1, tokens[i].first!.isLetter { cmd = tokens[i]; i += 1; if cmd == "Z" || cmd == "z" { p.closeSubpath(); pt = start; continue } }
            let rel = cmd.first!.isLowercase
            switch cmd.uppercased() {
            case "M": guard let x = num(), let y = num() else { return p }; pt = at(x, y, rel: rel); start = pt; p.move(to: s(pt)); cmd = rel ? "l" : "L"
            case "L": guard let x = num(), let y = num() else { return p }; pt = at(x, y, rel: rel); p.addLine(to: s(pt))
            case "H": guard let x = num() else { return p }; pt = CGPoint(x: rel ? pt.x + x : x, y: pt.y); p.addLine(to: s(pt))
            case "V": guard let y = num() else { return p }; pt = CGPoint(x: pt.x, y: rel ? pt.y + y : y); p.addLine(to: s(pt))
            case "C":
                guard let a = num(), let b = num(), let c = num(), let d = num(), let e = num(), let f = num() else { return p }
                let c1 = at(a, b, rel: rel), c2 = at(c, d, rel: rel), to = at(e, f, rel: rel)
                p.addCurve(to: s(to), control1: s(c1), control2: s(c2)); pt = to
            case "Q":
                guard let a = num(), let b = num(), let c = num(), let d = num() else { return p }
                let c1 = at(a, b, rel: rel), to = at(c, d, rel: rel)
                p.addQuadCurve(to: s(to), control: s(c1)); pt = to
            default: return p
            }
        }
        return p
    }
}

/// 包图标：分类色渐变底 + 白色描边笔画（和内置专属图标同一语言，但数据来自包）
struct PackIconView: View {
    let icon: PackIcon?
    var size: CGFloat = 28
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let s = size * 0.82
        let dark = scheme == .dark
        let (top, bottom) = ZIconPalette.base[icon?.tint ?? "calc"] ?? ZIconPalette.base["calc"]!
        ZStack {
            RoundedRectangle(cornerRadius: ZRadius.tile(s), style: .continuous)
                .fill(LinearGradient(colors: [ZIconPalette.color(top, dark: dark), ZIconPalette.color(bottom, dark: dark)], startPoint: .top, endPoint: .bottom))
            if let icon {
                Canvas { ctx, sz in
                    let k = sz.width / 64
                    ctx.stroke(PackPath.parse(icon.path, scale: k), with: .color(.white), style: StrokeStyle(lineWidth: 4.4 * k, lineCap: .round, lineJoin: .round))
                }
                .padding(s * 0.12)     // style-guard-ok: 图标内边距按图标边长的比例，不是界面间距
            } else {
                Image(systemName: "sparkles").font(.system(size: s * 0.5, weight: .semibold)).foregroundStyle(.white)
            }
        }
        .frame(width: s, height: s)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: 块

enum PackBlocksStyle { case live, share }

struct PackBlocksView: View {
    let blocks: [PackBlock]
    var style: PackBlocksStyle = .live
    var onAction: (PackBlock) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var floats: [Int: String] = [:]

    private var ink: Color { style == .share ? Color(red: 0.11, green: 0.12, blue: 0.16) : ZapthenStyle.text1 }
    private var ink2: Color { style == .share ? Color(red: 0.11, green: 0.12, blue: 0.16).opacity(0.62) : ZapthenStyle.text2 }
    private var ink3: Color { style == .share ? Color(red: 0.11, green: 0.12, blue: 0.16).opacity(0.4) : ZapthenStyle.text3 }

    func color(_ tone: PackTone) -> Color {
        switch tone {
        case .neutral: ink
        case .positive: ZapthenStyle.marketGreen
        case .negative: ZapthenStyle.marketRed
        case .accent: style == .share ? Color(red: 0.16, green: 0.21, blue: 0.31) : ZapthenStyle.switchOn
        case .muted: ink3
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ZSpace.s3) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { i, b in block(b, i) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func block(_ b: PackBlock, _ id: Int) -> some View {
        switch b.kind {
        case .hero:
            VStack(alignment: .leading, spacing: ZSpace.s1) {
                HStack(alignment: .firstTextBaseline, spacing: ZSpace.s1) {
                    Text(b.text).font(.system(size: ZSize.result * 1.7, weight: .semibold).monospacedDigit()).foregroundStyle(color(b.tone))     // style-guard-ok: 实时卡的大数字按结果字号放大
                        .lineLimit(1).minimumScaleFactor(0.5)
                    if !b.unit.isEmpty { Text(b.unit).font(.system(size: ZSize.body)).foregroundStyle(ink2) }
                }
                if !b.caption.isEmpty { Text(b.caption).font(.system(size: ZSize.meta)).foregroundStyle(ink2).fixedSize(horizontal: false, vertical: true) }
            }
        case .row:
            HStack(alignment: .firstTextBaseline) {
                Text(b.label).font(.system(size: ZSize.meta)).foregroundStyle(ink2)
                Spacer(minLength: ZSpace.s2)
                Text(b.text).font(.system(size: ZSize.body, weight: .medium).monospacedDigit()).foregroundStyle(color(b.tone)).lineLimit(1).minimumScaleFactor(0.7)
            }
        case .progress:
            VStack(alignment: .leading, spacing: ZSpace.s1) {
                HStack {
                    Text(b.label).font(.system(size: ZSize.meta)).foregroundStyle(ink2)
                    Spacer(minLength: ZSpace.s2)
                    Text(b.caption.isEmpty ? "\(Int((b.fraction * 100).rounded()))%" : b.caption).font(.system(size: ZSize.meta).monospacedDigit()).foregroundStyle(ink2)
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(ink.opacity(0.1))
                        Capsule().fill(b.tone == .neutral ? color(.accent) : color(b.tone)).frame(width: max(0, g.size.width * b.fraction))
                    }
                }
                .frame(height: 6)
            }
        case .list:
            VStack(alignment: .leading, spacing: ZSpace.s1) {
                ForEach(Array(b.items.enumerated()), id: \.offset) { _, t in
                    Text(t).font(.system(size: ZSize.body)).foregroundStyle(ink).fixedSize(horizontal: false, vertical: true)
                }
            }
        case .note:
            // 有语义色的 note 是「一句要被看见的话」（趣味换算）：放大、加粗、用语义色；没颜色的是小灰字
            if b.tone == .neutral || b.tone == .muted {
                Text(b.text).font(.system(size: ZSize.label)).foregroundStyle(ink2).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(b.text).font(.system(size: style == .share ? ZSize.glyph : ZSize.row, weight: .semibold)).foregroundStyle(style == .share ? color(b.tone) : ink)      // 实时卡上深色里墨蓝太暗：用正文色加粗放大，分享图用语义色
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .divider:
            Rectangle().fill(ink.opacity(0.1)).frame(height: 0.5)
        case .button where style == .live:
            Button { onAction(b) } label: {
                Text(b.text).font(.system(size: ZSize.meta)).padding(.horizontal, ZSpace.s3).padding(.vertical, ZSpace.s1)
                    .background(Capsule().fill(ZapthenStyle.chipFill))
            }
            .buttonStyle(.plain).foregroundStyle(ZapthenStyle.accent)
        case .tap where style == .live:
            Button {
                onAction(b)
                guard !reduceMotion, !b.payload.isEmpty else { return }
                floats[id] = b.payload
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { floats[id] = nil }
            } label: {
                Text(b.text).font(.system(size: ZSize.row, weight: .medium)).frame(maxWidth: .infinity).padding(.vertical, ZSpace.s3)
                    .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(ZapthenStyle.selFill))
            }
            .buttonStyle(.plain).foregroundStyle(ink)
            .overlay(alignment: .top) {
                if let t = floats[id] { Text(t).font(.system(size: ZSize.body, weight: .semibold)).foregroundStyle(ZapthenStyle.switchOn).offset(y: -22).transition(.opacity) }
            }
        default:
            EmptyView()
        }
    }
}

// MARK: 实时卡

/// 实时卡 / 小工具窗口里一个包的当前画面。刷新由 PackModule 驱动
@MainActor
public final class PackLiveModel: ObservableObject {
    public let packID: String
    @Published public private(set) var render: PackRender?
    @Published public private(set) var failed = false
    @Published public var pinned = false
    @Published public var flash: String?
    /// 小工具窗口里输入的值（`inputs`）；实时卡里为空
    @Published public var inputs: [String: String] = [:]
    var nonce = 0
    var inFlight = false
    weak var module: PackModule?

    init(packID: String, module: PackModule) { self.packID = packID; self.module = module }

    func apply(_ r: PackRender?) { render = r; failed = (r == nil) }

    func showFlash(_ text: String) {
        flash = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in if self?.flash == text { self?.flash = nil } }
    }
}

struct PackLiveCardView: View {
    @ObservedObject var model: PackLiveModel
    let title: String
    let icon: PackIcon?
    var onPin: () -> Void = {}
    var onShare: () -> Void = {}
    var onClose: () -> Void = {}
    var onAction: (PackBlock) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: ZSpace.s4) {
            HStack(spacing: ZSpace.s2) {
                PackIconView(icon: icon, size: 24)
                Text(model.render?.title.isEmpty == false ? model.render!.title : title).font(.system(size: ZSize.row, weight: .semibold)).foregroundStyle(ZapthenStyle.text1).lineLimit(1)
                Spacer(minLength: ZSpace.s2)
                Button(action: onShare) { Label(L("分享"), systemImage: "square.and.arrow.up").font(.system(size: ZSize.meta)) }
                    .buttonStyle(.plain).foregroundStyle(ZapthenStyle.accent).help(L("把这张卡复制成图片（按住 ⌥ 点击存到桌面）"))
                Button(action: onPin) { Image(systemName: model.pinned ? "pin.fill" : "pin").font(.system(size: ZSize.meta, weight: .medium)) }
                    .buttonStyle(.plain).foregroundStyle(model.pinned ? ZapthenStyle.switchOn : ZapthenStyle.text2).help(model.pinned ? L("取消钉住") : L("钉住，不会自己收起"))
                Button(action: onClose) { Image(systemName: "xmark").font(.system(size: ZSize.label, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(ZapthenStyle.text2).help(L("收起（Esc）"))
            }
            if let r = model.render {
                PackBlocksView(blocks: r.blocks, onAction: onAction)
            } else {
                Text(model.failed ? L("这个工具出了点问题，已暂停") : L("正在算…")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
            }
            if let f = model.flash { Text(f).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2) }
        }
        .padding(ZSpace.s4)
        .frame(width: 320, alignment: .leading)
    }
}

// MARK: 分享图

/// 3:4 的分享卡片：实时卡的内容 + 底部小字。固定一套浅色配色，不随系统外观变，发出去的图在哪都一样
struct PackShareCard: View {
    let title: String
    let icon: PackIcon?
    let blocks: [PackBlock]
    /// 默认 false：`sensitive` 的块打码（金额）；用户在包设置里打开「分享图显示金额」才为 true
    var revealAmounts = false
    static let size = CGSize(width: 360, height: 480)

    var body: some View {
        VStack(alignment: .leading, spacing: ZSpace.s5) {
            HStack(spacing: ZSpace.s2) {
                PackIconView(icon: icon, size: 28)
                Text(title).font(.system(size: ZSize.row, weight: .semibold)).foregroundStyle(Color(red: 0.11, green: 0.12, blue: 0.16))
            }
            Spacer(minLength: 0)
            PackBlocksView(blocks: Self.shown(blocks, reveal: revealAmounts), style: .share)
            Spacer(minLength: 0)
            Text("Zapthen · zapthen.com").font(.system(size: ZSize.label)).foregroundStyle(Color(red: 0.11, green: 0.12, blue: 0.16).opacity(0.4))
        }
        .padding(ZSpace.s6)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .background(LinearGradient(colors: [Color(red: 0.93, green: 0.96, blue: 0.99), Color(red: 0.80, green: 0.87, blue: 0.95)], startPoint: .topLeading, endPoint: .bottomTrailing))
        .environment(\.colorScheme, .light)
    }

    /// 分享图上要画的块：去掉按钮；默认把金额类（sensitive）打码
    static func shown(_ blocks: [PackBlock], reveal: Bool) -> [PackBlock] {
        blocks.filter { $0.kind != .button && $0.kind != .tap }.map { reveal ? $0 : $0.masked() }
    }

    /// 离屏渲染成 2× PNG（ImageRenderer，不开任何窗口）
    @MainActor
    static func png(title: String, icon: PackIcon?, blocks: [PackBlock], revealAmounts: Bool = false) -> Data? {
        let r = ImageRenderer(content: PackShareCard(title: title, icon: icon, blocks: blocks, revealAmounts: revealAmounts))
        r.scale = 2
        guard let cg = r.cgImage else { return nil }
        let rep = NSBitmapImageRep(cgImage: cg)
        return rep.representation(using: .png, properties: [:])
    }
}
