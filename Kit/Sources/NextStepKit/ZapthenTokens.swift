import SwiftUI
import AppKit

// 0.27.0 视觉方向 A「系统同款」的设计令牌。全文 docs/research/2026-10-30-视觉语言与质感.md（作者 10-30：按 A 做）。
// 规则：珊瑚只给「按下就会发生的动作」，墨蓝给「开着的状态」，其余一律中性；选中是中性灰底，不用品牌色淡底。
// 新代码字号只用 ZSize、间距只用 ZSpace、圆角只用 ZRadius；scripts/style_regression_guard.sh 防回潮。

/// 字阶：整数、六档加一档大号图标符号。数字一律配 .monospacedDigit()
public enum ZSize {
    /// 面板输入、设置页标题（semibold）
    public static let query: CGFloat = 20
    /// 算出来的那个数（semibold）
    public static let result: CGFloat = 22
    /// 面板行
    public static let row: CGFloat = 14
    /// 设置行、设置页副标题
    public static let body: CGFloat = 13
    /// 元信息、行内动作字、按钮
    public static let meta: CGFloat = 12
    /// 分组标签（semibold）、网格名字、键帽、脚注
    public static let label: CGFloat = 11
    /// 大号图标符号（空状态、方块里的符号）
    public static let glyph: CGFloat = 24
}

/// 间距刻度（4 的倍数）。0 / 1 / 2 只给发丝线和紧贴的上下行
public enum ZSpace {
    public static let s1: CGFloat = 4
    public static let s2: CGFloat = 8
    public static let s3: CGFloat = 12
    public static let s4: CGFloat = 16
    public static let s5: CGFloat = 20
    public static let s6: CGFloat = 24
    public static let s8: CGFloat = 32
    /// 面板列表四周的内边距：外圆角 16 = 行圆角 10 + 6（同心）
    public static let inset: CGFloat = 6
}

/// 圆角（同心：外圆角 = 内圆角 + 内边距）
public enum ZRadius {
    public static let panel: CGFloat = 16
    /// 面板内的行（内边距 6）
    public static let row: CGFloat = 10
    public static let group: CGFloat = 10
    public static let control: CGFloat = 6
    public static let key: CGFloat = 4
    /// 小条格子（高 32 的胶囊里）
    public static let barCell: CGFloat = 13
    /// 自制入口方块：边长 × 22.5%（与 App 图标同比例）
    public static func tile(_ side: CGFloat) -> CGFloat { side * 0.225 }
}

/// 行高
public enum ZRow {
    public static let panel: CGFloat = 40
    public static let settings: CGFloat = 38
    public static let settingsWithDetail: CGFloat = 46
    /// 0.45.0：首页行带说明行（标题 + 来源 · 时间）
    public static let panelWithDetail: CGFloat = 46
    public static let sidebar: CGFloat = 30
    public static let search: CGFloat = 56
}

extension ZapthenStyle {
    // MARK: 品牌三色（App 图标与官网：墨蓝 / 天空 / 珊瑚）

    /// 墨蓝：开关「开」、固定标记；深色提亮一档保证白圆钮看得清
    static let switchOn = dynamic(0x2A3550, 0x5876A8)
    /// 珊瑚实底上的字：浅色白，深色（珊瑚提亮后）用近黑，保证对比度
    static let onAccent = dynamic(0xFFFFFF, 0x1D1D1F)
    /// 天空蓝：自制入口方块的底
    static let skyTop = dynamic(0xEEF4FB, 0x34476A)
    static let skyBottom = dynamic(0xC9DCF2, 0x24324D)
    static let skyInk = dynamic(0x2A3550, 0xDCE8F6)

    // MARK: 中性色阶（文字三档 + 线两档）

    static let text1 = dynamic(0x1D1D1F, 0xF2F2F4)
    static let text2 = dynamic(0x6E6E73, 0xA1A1A6)
    /// 只给编号、时间、占位符三类
    static let text3 = dynamic(0xA1A1A6, 0x6E6E73)
    static let hairline = dynamic(0x000000, 0xFFFFFF, lightAlpha: 0.08, darkAlpha: 0.09)
    static let stroke = dynamic(0x000000, 0xFFFFFF, lightAlpha: 0.10, darkAlpha: 0.13)

    // MARK: 状态面

    /// 键盘选中：中性灰底（浅色是墨蓝 8.5%，深色是白 11%）
    static let selFill = dynamic(0x2A3550, 0xFFFFFF, lightAlpha: 0.085, darkAlpha: 0.11)
    static let hoverFill = dynamic(0x000000, 0xFFFFFF, lightAlpha: 0.045, darkAlpha: 0.06)
    static let keyFill = dynamic(0x000000, 0xFFFFFF, lightAlpha: 0.055, darkAlpha: 0.10)
    static let keyEdge = dynamic(0x000000, 0x000000, lightAlpha: 0.13, darkAlpha: 0.45)
    static let controlFill = dynamic(0xFFFFFF, 0xFFFFFF, lightAlpha: 1, darkAlpha: 0.14)

    // MARK: 行情涨跌色（0.38.0）

    /// 红 / 绿各一档，深色提亮。珊瑚只给「按下就会发生的动作」，涨跌用这两个；颜色之外一定还有 ▲▼ 和 +/-（色盲和无障碍友好）
    static let marketRed = dynamic(0xD13A3A, 0xFF6B6B)
    static let marketGreen = dynamic(0x1F9D61, 0x3DD68C)

    // MARK: 设置窗口

    static let windowBG = dynamic(0xF5F5F7, 0x1C1C1E)
    static let sidebarBG = dynamic(0xEBEBEF, 0x262628)
    static let groupFill = dynamic(0xFFFFFF, 0xFFFFFF, lightAlpha: 1, darkAlpha: 0.045)

    // MARK: 面板材质

    /// 离屏出图用的近似层（系统材质离屏渲染不出来）：浅色白 97.5% @72%，深色黑 12% @72%
    static let panelTint = dynamic(0xF9F9F9, 0x1F1F1F, lightAlpha: 0.72, darkAlpha: 0.72)

    /// 离屏出图（单测）里为 true：面板外壳不用 NSVisualEffectView，改画近似层，保证离屏图不是空白。
    /// 判据是「XCTest 已加载」，产品进程里不会有 XCTestCase，所以产品里永远是 false
    nonisolated(unsafe) static var offscreenMaterial = NSClassFromString("XCTestCase") != nil
}

// MARK: - 系统材质

/// NSVisualEffectView 的 SwiftUI 包装。面板是非激活窗口，state 固定 .active，不然永远是失焦时的灰
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .active
        v.isEmphasized = false
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
}

/// 面板外壳：系统材质 + 内描边（上沿亮线）+ 外描边 + 两层阴影（贴近的接触影 + 大而淡的环境影）。
/// compact = 小条这种小件，阴影更短
struct PanelSurface: ViewModifier {
    var radius: CGFloat = ZRadius.panel
    var compact = false
    var material: NSVisualEffectView.Material = .popover
    @Environment(\.colorScheme) private var scheme
    @Environment(\.drawsMaterialOffscreen) private var offscreen

    func body(content: Content) -> some View {
        if compact { surface(content, Capsule(style: .continuous)) }
        else { surface(content, RoundedRectangle(cornerRadius: radius, style: .continuous)) }
    }

    private func surface<S: InsettableShape>(_ content: Content, _ shape: S) -> some View {
        let dark = scheme == .dark
        return content
            .background {
                if ZapthenStyle.offscreenMaterial || offscreen { ZapthenStyle.panelTint } else { VisualEffectBackground(material: material) }
            }
            .clipShape(shape)
            // 描边画成「先 stroke 再裁回形状内」的内描边：strokeBorder 在圆角等于半高的胶囊上离屏渲染会在两端多出竖线
            .overlay(shape.stroke(
                LinearGradient(colors: dark ? [Color.white.opacity(0.20), Color.white.opacity(0.04)] : [Color.white.opacity(0.95), Color.white.opacity(0.35)],
                               startPoint: .top, endPoint: .bottom), lineWidth: 2).clipShape(shape))
            .overlay(shape.stroke(dark ? Color.black.opacity(0.7) : Color.black.opacity(0.12), lineWidth: 1).clipShape(shape))
            .compositingGroup()
            .shadow(color: .black.opacity(dark ? 0.45 : 0.10), radius: 1.5, y: 0.5)
            .shadow(color: .black.opacity(dark ? 0.50 : (compact ? 0.14 : 0.16)), radius: compact ? 10 : 24, y: compact ? 4 : 12)
    }
}

/// 2026-12-02：产品里离屏出图（装上以来的分享图）时，面板外壳也改画近似层：系统材质画不进图片
private struct DrawsMaterialOffscreenKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var drawsMaterialOffscreen: Bool {
        get { self[DrawsMaterialOffscreenKey.self] }
        set { self[DrawsMaterialOffscreenKey.self] = newValue }
    }
}

extension View {
    func panelSurface(radius: CGFloat = ZRadius.panel, compact: Bool = false) -> some View {
        modifier(PanelSurface(radius: radius, compact: compact, material: compact ? .hudWindow : .popover))
    }
}

// MARK: - 公共件

/// 键帽：物理按键的样子（底边加深 1px），只在需要按的地方出现（选中行、底栏、设置里的快捷键）
struct Keycap: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: ZSize.label, weight: .medium).monospacedDigit())
            .foregroundStyle(ZapthenStyle.text2)
            .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18)
            .background(RoundedRectangle(cornerRadius: ZRadius.key, style: .continuous).fill(ZapthenStyle.keyFill))
            .overlay(RoundedRectangle(cornerRadius: ZRadius.key, style: .continuous).strokeBorder(ZapthenStyle.keyEdge.opacity(0.6), lineWidth: 0.5))
            .overlay(alignment: .bottom) { Rectangle().fill(ZapthenStyle.keyEdge).frame(height: 1).padding(.horizontal, 2) }
            .accessibilityHidden(true)
    }
}

/// 一组快捷键显示成并排键帽：开头的修饰键（⌃⌥⇧⌘）各一个，剩下的一个（「空格」「V」「N」）
struct KeycapRow: View {
    let display: String
    var body: some View {
        let mods = "⌃⌥⇧⌘"
        let head = display.prefix { mods.contains($0) }
        let rest = String(display.dropFirst(head.count))
        HStack(spacing: 3) {
            ForEach(Array(head).map(String.init), id: \.self) { Keycap(text: $0) }
            if !rest.isEmpty { Keycap(text: rest) }
        }
    }
}

