import SwiftUI
import AppKit

// 0.47.0（卡 49）：首字图标。专属图标和网站图标都没有时，用「渐变底 + 白色首字」，颜色由名字哈希定，同一个名字在哪里都是同一个颜色。
// 规则（设计稿 首字图标规范.png）：名字 trim + 小写 → UTF-8 → FNV-1a 32 位（初值 0x811C9DC5，素数 0x01000193）% 8 选色；
// 首字 = 第一个字母或数字（拉丁转大写、汉字原样，全无用 #）；圆角 = 边长 × 0.2266；圆体 semibold，字号 = 边长 × 0.52；白色，0.5pt 黑 20% 下投影；深色外观亮度 × 0.9。

public enum Monogram {
    /// 8 色（上色, 下色）：紫 蓝 青 绿 橙 红 粉 石板
    public static let palette: [(UInt32, UInt32)] = [
        (0xA878E6, 0x6A35B8), (0x58A6FF, 0x0A58C8), (0x2DB7C8, 0x00677A), (0x5FD08A, 0x17803F),
        (0xF59A3E, 0xC2570A), (0xFF7A72, 0xC72E33), (0xFF86B0, 0xC22A68), (0x4A5B78, 0x1C2638),
    ]

    public static func normalized(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    public static func fnv1a(_ s: String) -> UInt32 {
        var h: UInt32 = 0x811C9DC5
        for b in s.utf8 { h ^= UInt32(b); h = h &* 0x01000193 }
        return h
    }

    /// 名字 → 色号 0...7
    public static func colorIndex(_ name: String) -> Int { Int(fnv1a(normalized(name)) % UInt32(palette.count)) }

    /// 名字 → 要画的那个字
    public static func letter(_ name: String) -> String {
        for c in name where c.isLetter || c.isNumber { return String(c).uppercased() }
        return "#"
    }
}

struct MonogramIcon: View {
    let name: String
    var size: CGFloat = 28
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let s = size * 0.82
        let dark = scheme == .dark
        let (top, bottom) = Monogram.palette[Monogram.colorIndex(name)]
        let r = s * 0.2266
        ZStack {
            RoundedRectangle(cornerRadius: r, style: .continuous)
                .fill(LinearGradient(colors: [ZIconPalette.color(top, dark: dark), ZIconPalette.color(bottom, dark: dark)], startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: r, style: .continuous)
                .strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(dark ? 0.35 : 0.55), location: 0), .init(color: .white.opacity(0), location: 0.28)],
                                             startPoint: .top, endPoint: .bottom), lineWidth: max(0.5, s * 0.035))
            Text(Monogram.letter(name))
                .font(.system(size: s * 0.52, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.white)
                .shadow(color: .black.opacity(0.2), radius: 0, y: 0.5)
        }
        .frame(width: s, height: s)
        .shadow(color: .black.opacity(dark ? 0.35 : 0.12), radius: max(0.5, s * 0.03), y: s * 0.02)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 网站图标装进同尺寸方块：白色圆角底（深色外观略灰），图标占 72%
struct SiteImageTile: View {
    let image: NSImage
    var size: CGFloat = 28
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let s = size * 0.82
        Image(nsImage: image).resizable().interpolation(.high).frame(width: s * 0.72, height: s * 0.72)
            .frame(width: s, height: s)
            .background(RoundedRectangle(cornerRadius: s * 0.2266, style: .continuous).fill(scheme == .dark ? Color.white.opacity(0.92) : Color.white))
            .overlay(RoundedRectangle(cornerRadius: s * 0.2266, style: .continuous).strokeBorder(ZapthenStyle.hairline, lineWidth: 0.75))
            .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.12), radius: max(0.5, s * 0.03), y: s * 0.02)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// 网站图标（按主机名走 `SiteIconStore`：磁盘缓存、负缓存、只经数据源底座联网）；取不到或还没回来时画首字图标
struct SiteIcon: View {
    let host: String
    let name: String
    var size: CGFloat = 28
    var store: SiteIconStore = .shared
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image { SiteImageTile(image: image, size: size) } else { MonogramIcon(name: name, size: size) }
        }
        .task(id: host) {
            image = store.cachedIcon(host: host)
            if image == nil { image = await store.icon(host: host) }
        }
    }
}

/// 兜底链：专属图标 → 网站图标 → 首字图标（纯函数，顺序由单测钉住）
enum IconFallback: Equatable {
    case dedicated(String)
    case site(host: String, name: String)
    case monogram(String)
    case typeTile

    static func resolve(id: String, host: String?, name: String?, has: (String) -> Bool = ZIcon.has) -> IconFallback {
        if has(id) { return .dedicated(id) }
        if let host, !host.isEmpty { return .site(host: host, name: name ?? host) }
        if let name, !name.trimmingCharacters(in: .whitespaces).isEmpty { return .monogram(name) }
        return .typeTile
    }
}
