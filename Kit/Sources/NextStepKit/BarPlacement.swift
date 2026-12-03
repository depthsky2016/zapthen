import Foundation
import CoreGraphics

/// 小条放哪：锚点是鼠标抬起点（选区末尾），小条出现在手继续移动的方向上，不盖已选文字、不被箭头光标挡。纯函数。
/// - 向下拖或同一行（抬起点不高于按下点，双击 / 三击也算）：放在抬起点那一行的下方。
/// - 向上拖（抬起点明显高于按下点）：放在抬起点那一行的上方。
/// - 水平：第一个图标（最可能用的）压在抬起点正下 / 正上，顺序永不反转；夹边时整体平移。
/// - 放不下就翻到另一侧，左右夹进可见区域。
public enum BarPlacement {
    public static let shadowInset: CGFloat = 14
    /// 放在下方：内容顶边在抬起点下方这么多（系统箭头光标从热点向下延伸约 20pt）
    public static let belowGap: CGFloat = 24
    /// 放在上方：内容底边在抬起点上方这么多（行高一半加间隙）
    public static let aboveGap: CGFloat = 12
    /// 抬起点比按下点高出这么多才算「向上拖」；更小的算同一行（行内手抖、双击）
    public static let sameLineTolerance: CGFloat = 8
    /// 第一个图标中心距内容左缘：左内边距 3 + 半个图标
    public static let firstItemCenterOffset: CGFloat = 3 + BarMetrics.itemWidth / 2
    /// 第一个图标中心相对抬起点的水平偏移（略偏左，鼠标稍向右移就落在图标上）
    public static let firstItemBias: CGFloat = -4

    /// size 是含阴影边距的窗口尺寸；down / up 是鼠标按下 / 抬起点（屏幕坐标，原点在左下）。
    public static func origin(size: CGSize, down: CGPoint, up: CGPoint, visibleFrame v: CGRect) -> CGPoint {
        let inset = shadowInset
        let contentH = size.height - inset * 2
        let draggedUp = up.y - down.y > sameLineTolerance

        var x = up.x + firstItemBias - firstItemCenterOffset - inset
        let belowY = up.y - belowGap - contentH - inset       // 内容顶边在抬起点下方 belowGap
        let aboveY = up.y + aboveGap - inset                  // 内容底边在抬起点上方 aboveGap
        let minY = v.minY - inset + 4, maxY = v.maxY - size.height + inset - 4
        let fitsBelow = belowY >= minY
        let fitsAbove = aboveY <= maxY
        var y: CGFloat
        if draggedUp { y = fitsAbove ? aboveY : (fitsBelow ? belowY : aboveY) }
        else { y = fitsBelow ? belowY : (fitsAbove ? aboveY : belowY) }
        x = min(max(x, v.minX - inset + 4), v.maxX - size.width + inset - 4)
        y = min(max(y, minY), maxY)
        return CGPoint(x: x, y: y)
    }

    /// 点到矩形的距离（在矩形内为 0）
    public static func distance(from p: CGPoint, to rect: CGRect) -> Double {
        let dx = max(rect.minX - p.x, 0, p.x - rect.maxX)
        let dy = max(rect.minY - p.y, 0, p.y - rect.maxY)
        return Double(hypot(dx, dy))
    }
}
