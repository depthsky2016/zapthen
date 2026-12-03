import SwiftUI

// 0.45.0（卡 47）：类型色方块。首页、搜索、设置小工具列表的行图标都经 RowIdentity 取色（foundation_guard 规则 20），
// 一种类型一种颜色：底色是类型色，符号是白色（对比度 ≥ 4.5:1 由单测逐个验）。

struct TypeTile: View {
    let kind: RowKind
    var symbol: String? = nil
    var size: CGFloat = 28
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let s = size * 0.82
        let dark = scheme == .dark
        let c = kind.color(dark: dark)
        let base = Color(red: c.r, green: c.g, blue: c.b)
        let top = Color(red: min(1, c.r * 1.12), green: min(1, c.g * 1.12), blue: min(1, c.b * 1.12))
        ZStack {
            RoundedRectangle(cornerRadius: ZRadius.tile(s), style: .continuous)
                .fill(LinearGradient(colors: [top, base], startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: ZRadius.tile(s), style: .continuous)
                .strokeBorder(dark ? Color.white.opacity(0.14) : Color.white.opacity(0.55), lineWidth: 0.75)
            Image(systemName: symbol ?? kind.symbol)
                .font(.system(size: s * 0.46, weight: .medium))
                .foregroundStyle(Color.white)
        }
        .frame(width: s, height: s)
        .shadow(color: .black.opacity(dark ? 0.35 : 0.12), radius: max(0.5, s * 0.03), y: s * 0.02)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 首页行的说明行怎么出：两种都出离屏图量面板高度，选不超过现高 115% 的那种
public enum HomeDetailStyle: Sendable {
    /// 每一行都是两行高（标题 + 说明）
    case allLines
    /// 只有高亮行（和展开行）显示说明行，其余行把说明并到标题右侧灰字
    case highlightedOnly
}
