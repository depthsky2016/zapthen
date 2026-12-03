import CoreGraphics

/// 长按右键按在「没有字」的地方（聊天里的图片 / 气泡、网页和预览里的图）：
/// 从鼠标下截一块屏幕，找出按住的那张图或那个气泡的边界，交给文字识别。纯像素逻辑，单测覆盖。
///
/// 做法：整块截图里出现最多的颜色当底色；鼠标点本身是底色、四周也没有一圈边框把它围住 = 按在空白上（照旧出入口面板）；
/// 否则从鼠标点起往四边一像素一像素地撑，直到四条外边都是纯底色——得到的框就是这张图 / 这个气泡。
/// 撑到截图的两条边以上 = 没有清楚的边界（整窗都是内容），不当图片处理。
public enum ImageRegion {
    public struct Pixels: Sendable {
        public let width: Int
        public let height: Int
        /// RGBA8，每行 width * 4 字节，左上角原点
        public let data: [UInt8]

        public init(width: Int, height: Int, data: [UInt8]) {
            self.width = width; self.height = height; self.data = data
        }

        /// 把 CGImage 画进 RGBA8 缓冲（左上角原点）
        public init?(image: CGImage) {
            let w = image.width, h = image.height
            guard w > 0, h > 0 else { return nil }
            var buf = [UInt8](repeating: 0, count: w * h * 4)
            let ok: Bool = buf.withUnsafeMutableBytes { raw in
                guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            guard ok else { return nil }
            self.init(width: w, height: h, data: buf)
        }

        @inline(__always) func rgb(_ x: Int, _ y: Int) -> UInt32 {
            let i = (y * width + x) * 4
            return UInt32(data[i]) << 16 | UInt32(data[i + 1]) << 8 | UInt32(data[i + 2])
        }
    }

    public enum Outcome: Equatable, Sendable {
        /// 鼠标点是底色：按在空白上
        case blank
        /// 框太小（图标、头像、单个字）
        case tooSmall
        /// 撑到了截图的两条边以上：没有清楚的边界
        case unbounded
        /// 找到的图 / 气泡（像素坐标，左上角原点）
        case region(CGRect)
    }

    /// 两个颜色每个通道都差不超过这个数就算同色（屏幕像素是精确的，留一点给抗锯齿和色彩管理）
    public static let tolerance = 4

    @inline(__always) static func same(_ a: UInt32, _ b: UInt32, tolerance: Int) -> Bool {
        abs(Int(a >> 16 & 0xFF) - Int(b >> 16 & 0xFF)) <= tolerance
            && abs(Int(a >> 8 & 0xFF) - Int(b >> 8 & 0xFF)) <= tolerance
            && abs(Int(a & 0xFF) - Int(b & 0xFF)) <= tolerance
    }

    /// 出现最多的颜色（每 `stride` 像素取一个样）
    public static func background(_ p: Pixels, stride step: Int = 4) -> UInt32 {
        var counts: [UInt32: Int] = [:]
        counts.reserveCapacity(4096)
        for y in Swift.stride(from: 0, to: p.height, by: step) {
            for x in Swift.stride(from: 0, to: p.width, by: step) { counts[p.rgb(x, y), default: 0] += 1 }
        }
        return counts.max { $0.value < $1.value }?.key ?? 0
    }

    /// - Parameters:
    ///   - point: 鼠标点（像素坐标，左上角原点）
    ///   - minSize: 框至少多大（像素）才算一张图
    public static func find(in p: Pixels, at point: (x: Int, y: Int), minSize: (width: Int, height: Int),
                            tolerance: Int = tolerance) -> Outcome {
        guard p.width > 0, p.height > 0 else { return .unbounded }
        let px = min(max(point.x, 0), p.width - 1), py = min(max(point.y, 0), p.height - 1)
        let bg = background(p)
        let isBg = { (x: Int, y: Int) in same(p.rgb(x, y), bg, tolerance: tolerance) }
        if !isBg(px, py) { return judge(grow(p, from: (px, py), isBg: isBg), in: p, minSize: minSize) }

        // 鼠标点和底色同色：多数是按在空白上；但也可能是一张和背景同色、只靠一圈细边框围起来的图
        // （11-20 微信里的名片：上半截浅灰和聊天背景几乎同色，按在姓名旁边被判成空白）。
        // 往四个方向各走到第一个不是底色的像素，四边都碰到东西才试：从碰到的点撑出一个框，框把鼠标点包在里面才算按在这张图上。
        var hits: [(x: Int, y: Int, d: Int)] = []
        for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
            var x = px + dx, y = py + dy, d = 1
            while x >= 0, y >= 0, x < p.width, y < p.height, isBg(x, y) { x += dx; y += dy; d += 1 }
            guard x >= 0, y >= 0, x < p.width, y < p.height else { return .blank }
            hits.append((x, y, d))
        }
        for h in hits.sorted(by: { $0.d < $1.d }) {
            let box = grow(p, from: (h.x, h.y), isBg: isBg)
            guard box.l < px, px < box.r, box.t < py, py < box.b else { continue }
            if case .region(let rect) = judge(box, in: p, minSize: minSize) { return .region(rect) }
        }
        return .blank
    }

    /// 从一个有内容的点起往四边一像素一像素地撑，直到四条外边都是纯底色
    static func grow(_ p: Pixels, from seed: (x: Int, y: Int), isBg: (Int, Int) -> Bool) -> (l: Int, t: Int, r: Int, b: Int) {
        func columnHasContent(_ x: Int, _ top: Int, _ bottom: Int) -> Bool {
            for y in top...bottom where !isBg(x, y) { return true }
            return false
        }
        func rowHasContent(_ y: Int, _ left: Int, _ right: Int) -> Bool {
            for x in left...right where !isBg(x, y) { return true }
            return false
        }
        var l = seed.x, r = seed.x, t = seed.y, b = seed.y
        var changed = true
        while changed {
            changed = false
            while l > 0, columnHasContent(l - 1, t, b) { l -= 1; changed = true }
            while r < p.width - 1, columnHasContent(r + 1, t, b) { r += 1; changed = true }
            while t > 0, rowHasContent(t - 1, l, r) { t -= 1; changed = true }
            while b < p.height - 1, rowHasContent(b + 1, l, r) { b += 1; changed = true }
        }
        return (l, t, r, b)
    }

    /// 撑到截图两条边以上 = 没有清楚的边界；太小 = 图标、头像、单个字
    static func judge(_ box: (l: Int, t: Int, r: Int, b: Int), in p: Pixels, minSize: (width: Int, height: Int)) -> Outcome {
        let edges = (box.l == 0 ? 1 : 0) + (box.t == 0 ? 1 : 0) + (box.r == p.width - 1 ? 1 : 0) + (box.b == p.height - 1 ? 1 : 0)
        if edges >= 2 { return .unbounded }
        let w = box.r - box.l + 1, h = box.b - box.t + 1
        if w < minSize.width || h < minSize.height { return .tooSmall }
        return .region(CGRect(x: box.l, y: box.t, width: w, height: h))
    }

    /// 截图里按点找图并裁出来；找不到返回 outcome 说明原因
    public static func crop(_ image: CGImage, at point: (x: Int, y: Int), minSize: (width: Int, height: Int)) -> (CGImage?, Outcome) {
        guard let p = Pixels(image: image) else { return (nil, .unbounded) }
        let outcome = find(in: p, at: point, minSize: minSize)
        guard case .region(let rect) = outcome else { return (nil, outcome) }
        return (image.cropping(to: rect), outcome)
    }
}
