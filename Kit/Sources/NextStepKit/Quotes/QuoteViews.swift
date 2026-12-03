import SwiftUI

// 0.38.0（卡 38）行情：面板结果行右侧读数、迷你走势线、展开块。
// 颜色只用视觉令牌（涨跌用 ZapthenStyle.marketRed / marketGreen，由 QuoteSettings 决定谁涨谁跌）；颜色之外一定有 ▲▼ 和 +/-。

/// 迷你走势线：一条细线，最后一个点标一个小圆点。只画形状，不带坐标
struct MiniSparkline: View {
    let points: [Double]
    let color: Color
    var lineWidth: CGFloat = 1.4

    var body: some View {
        GeometryReader { geo in
            let pts = normalized(in: geo.size)
            if pts.count >= 2 {
                ZStack {
                    Path { p in
                        p.move(to: pts[0])
                        for q in pts.dropFirst() { p.addLine(to: q) }
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                    Circle().fill(color).frame(width: 3.6, height: 3.6).position(pts.last!)
                }
            }
        }
    }

    func normalized(in size: CGSize) -> [CGPoint] {
        guard points.count >= 2, let lo = points.min(), let hi = points.max() else { return [] }
        let span = max(hi - lo, abs(hi) * 1e-9, 1e-12)
        let pad: CGFloat = 3
        return points.enumerated().map { i, v in
            CGPoint(x: pad + CGFloat(i) / CGFloat(points.count - 1) * (size.width - 2 * pad),
                    y: pad + (1 - CGFloat((v - lo) / span)) * (size.height - 2 * pad))
        }
    }
}

/// 结果行右侧：小标 + 迷你线 + 现价 / 涨跌幅
struct ProviderTrailingView: View {
    let t: ProviderTrailing
    @ObservedObject private var settings = QuoteSettings.shared

    var body: some View {
        HStack(spacing: ZSpace.s3) {
            if !t.spark.isEmpty {
                MiniSparkline(points: t.spark, color: settings.color(t.tone)).frame(width: 64, height: 26)
            }
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: ZSpace.s1) {
                    ForEach(t.badges, id: \.self) { b in
                        Text(b).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3)
                            .padding(.horizontal, ZSpace.s1 + 1).padding(.vertical, 1)
                            .overlay(RoundedRectangle(cornerRadius: ZRadius.key, style: .continuous).stroke(ZapthenStyle.hairline, lineWidth: 1))
                    }
                    Text(t.value).font(.system(size: ZSize.row, weight: .semibold).monospacedDigit()).foregroundStyle(t.tone == .muted ? ZapthenStyle.text2 : ZapthenStyle.text1)
                }
                if !t.sub.isEmpty {
                    Text(t.sub).font(.system(size: ZSize.meta, weight: .medium).monospacedDigit()).foregroundStyle(t.tone == .warning ? ZapthenStyle.marketRed : settings.color(t.tone))      // 0.44.0：警告色（网络小工具的「已过期」「不一致」）
                }
            }
            .lineLimit(1).fixedSize()
        }
    }
}

/// 展开块：一张放大的走势图（分时 / 日线）+ 动作列表
struct ProviderExpandView: View {
    let row: SearchRow
    let cursor: Int
    let chart: Int
    let run: (Int) -> Void
    @ObservedObject private var settings = QuoteSettings.shared

    var body: some View {
        VStack(spacing: 1) {
            // 0.42.0：没有图的展开块可以带正文（每日一点的例句 / 全句）
            if row.charts.isEmpty, !row.extraLines.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(row.extraLines.enumerated()), id: \.offset) { i, t in
                        Text(t).font(.system(size: i == 0 ? ZSize.body : ZSize.meta)).foregroundStyle(i == 0 ? ZapthenStyle.text1 : ZapthenStyle.text2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, ZSpace.s3).padding(.vertical, ZSpace.s2)
            }
            if row.charts.indices.contains(chart), row.charts[chart].points.count >= 2 {
                VStack(alignment: .leading, spacing: ZSpace.s1) {
                    Text(row.charts[chart].title).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3)
                    MiniSparkline(points: row.charts[chart].points, color: settings.color(row.trailing?.tone ?? .neutral), lineWidth: 1.6).frame(height: 70)
                }
                .padding(.horizontal, ZSpace.s3).padding(.vertical, ZSpace.s2)
            }
            ForEach(Array(row.actions.enumerated()), id: \.offset) { k, a in
                HStack(spacing: ZSpace.s3) {
                    Image(systemName: a.symbol).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2).frame(width: 18)
                    Text(a.title).font(.system(size: ZSize.row)).foregroundStyle(ZapthenStyle.text1).lineLimit(1)
                    Spacer(minLength: 0)
                    if cursor == k { Keycap(text: "↩") }
                }
                .padding(.horizontal, ZSpace.s3)
                .frame(height: ZRow.panel - 8)
                .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(cursor == k ? ZapthenStyle.selFill : Color.clear))
                .contentShape(Rectangle())
                .onTapGesture { run(k) }
            }
        }
        .padding(.leading, ZSpace.s6 + ZSpace.s3)
    }
}
