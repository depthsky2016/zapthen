import Foundation

// 0.41.0（卡 41）：取色的数据部分——色值、五种复制格式、最近取过的颜色。纯函数 + 一张本机列表，没有任何系统调用，单测直接测。
// 格式：HEX #1E90FF · RGB rgb(30, 144, 255) · HSL hsl(210, 100%, 56%) · CSS color: #1e90ff; · Swift Color(red: 0.118, green: 0.565, blue: 1.000)
// 复算：scripts/verify_card41_color.py 用 Python 标准库 colorsys 独立算一遍边界值，数字写在任务卡里。

public enum ColorFormat: String, CaseIterable, Sendable {
    case hex, rgb, hsl, css, swift

    public var label: String {
        switch self {
        case .hex: "HEX"
        case .rgb: "RGB"
        case .hsl: "HSL"
        case .css: "CSS"
        case .swift: "Swift"
        }
    }
}

public struct RGB8: Equatable, Hashable, Sendable {
    public let r: Int
    public let g: Int
    public let b: Int

    public init(r: Int, g: Int, b: Int) {
        self.r = min(max(r, 0), 255); self.g = min(max(g, 0), 255); self.b = min(max(b, 0), 255)
    }

    /// 0～1 的浮点分量（sRGB）
    public init(red: Double, green: Double, blue: Double) {
        func q(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        self.init(r: q(red), g: q(green), b: q(blue))
    }

    /// 「1E90FF」「#1e90ff」（六位）
    public init?(hex: String) {
        var h = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if h.hasPrefix("#") { h.removeFirst() }
        guard h.count == 6, let v = Int(h, radix: 16) else { return nil }
        self.init(r: (v >> 16) & 0xFF, g: (v >> 8) & 0xFF, b: v & 0xFF)
    }

    /// 六位大写十六进制，不带 #
    public var hexDigits: String { String(format: "%02X%02X%02X", r, g, b) }

    /// 色相 0～359、饱和度 0～100、亮度 0～100，都四舍五入到整数
    public var hsl: (h: Int, s: Int, l: Int) {
        let rf = Double(r) / 255, gf = Double(g) / 255, bf = Double(b) / 255
        let mx = max(rf, gf, bf), mn = min(rf, gf, bf)
        let l = (mx + mn) / 2
        let d = mx - mn
        var h = 0.0, s = 0.0
        if d > 0 {
            s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn)
            if mx == rf { h = (gf - bf) / d + (gf < bf ? 6 : 0) }
            else if mx == gf { h = (bf - rf) / d + 2 }
            else { h = (rf - gf) / d + 4 }
            h *= 60
        }
        return (Int(h.rounded()) % 360, Int((s * 100).rounded()), Int((l * 100).rounded()))
    }

    public func string(_ f: ColorFormat) -> String {
        switch f {
        case .hex: return "#" + hexDigits
        case .rgb: return "rgb(\(r), \(g), \(b))"
        case .hsl: let c = hsl; return "hsl(\(c.h), \(c.s)%, \(c.l)%)"
        case .css: return "color: #" + hexDigits.lowercased() + ";"
        case .swift: return String(format: "Color(red: %.3f, green: %.3f, blue: %.3f)", Double(r) / 255, Double(g) / 255, Double(b) / 255)
        }
    }

    /// 结果卡里五行：格式名 + 可复制的值
    public var allFormats: [(format: ColorFormat, value: String)] { ColorFormat.allCases.map { ($0, string($0)) } }
}

// MARK: 最近取过的颜色（只存本机）

public struct RecentColor: Codable, Equatable, Sendable {
    public var hex: String
    public var at: Double
    public init(hex: String, at: Double) { self.hex = hex; self.at = at }
}

public final class RecentColorStore: @unchecked Sendable {
    public static let limit = 10
    private let store: UserListStore<RecentColor>
    public init(directory: URL? = nil) { store = UserListStore<RecentColor>(name: "recent-colors", version: 1, directory: directory) }

    /// 新的在前；同一个颜色再取一次挪到最前；最多 10 个
    public func add(_ rgb: RGB8, at date: Date = Date()) {
        let digits = rgb.hexDigits
        store.update { list in
            list.removeAll { $0.hex == digits }
            list.insert(RecentColor(hex: digits, at: date.timeIntervalSince1970), at: 0)
            if list.count > Self.limit { list = Array(list.prefix(Self.limit)) }
        }
    }

    public func list() -> [RGB8] { store.load().compactMap { RGB8(hex: $0.hex) } }
    public func clear() { store.save([]) }
}
