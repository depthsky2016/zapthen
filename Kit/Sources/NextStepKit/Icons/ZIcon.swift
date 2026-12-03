import SwiftUI

// 0.46.0（卡 48）：专属图标。底座 = 分类色上下渐变 + 顶部细高光 + 圆角（与类型色方块同半径）；符号 = 白色主笔画 + 一处强调色。
// 符号层是矢量数据（Icons/ZIconData.swift，由 scripts/gen_icons.py 从 icons-src/svg 生成），用 Canvas 画，深浅色都可用，swift test 下可离屏渲染。
// 深色外观：底色亮度 ×0.9（和设计稿一致）。行里的图标一律经 RowIcon（找不到专属图标才回落到类型色方块 + SF Symbol）。

enum ZIconPalette {
    /// 分类 → (上色, 下色)，来自设计稿 _gen/render.py
    static let base: [String: (UInt32, UInt32)] = [
        "quotes": (0xF59A3E, 0xC2570A), "calc": (0xA878E6, 0x6A35B8), "dateTime": (0xFF7A72, 0xC72E33), "timer": (0x7C7CF0, 0x3C3CAE),
        "image": (0xFF86B0, 0xC22A68), "network": (0x2DB7C8, 0x00677A), "developer": (0x4A5B78, 0x1C2638), "health": (0x5FD08A, 0x17803F),
        "clip": (0x58A6FF, 0x0A58C8), "note": (0xF0B03A, 0xC47C00), "system": (0x8A93A6, 0x4B5262), "file": (0xB07A52, 0x6E4528),
        "text": (0x9A80D8, 0x5C3FA8), "resident": (0x5FD08A, 0x17803F), "fun": (0xEE8A3C, 0xB8480E),
    ]
    static let darkBrightness = 0.9

    static func color(_ hex: UInt32, dark: Bool) -> Color {
        let k = dark ? darkBrightness : 1
        return Color(red: Double((hex >> 16) & 0xFF) / 255 * k, green: Double((hex >> 8) & 0xFF) / 255 * k, blue: Double(hex & 0xFF) / 255 * k)
    }
}

extension ZIconData.Layer {
    /// 把展平的命令画成 Path（画布 64x64，乘 k）
    func path(scale k: CGFloat) -> Path {
        var p = Path()
        var i = 0
        func pt(_ a: Int) -> CGPoint { CGPoint(x: CGFloat(cmds[a]) * k, y: CGFloat(cmds[a + 1]) * k) }
        while i < cmds.count {
            switch Int(cmds[i]) {
            case 0: p.move(to: pt(i + 1)); i += 3
            case 1: p.addLine(to: pt(i + 1)); i += 3
            case 2: p.addCurve(to: pt(i + 5), control1: pt(i + 1), control2: pt(i + 3)); i += 7
            case 3: p.addQuadCurve(to: pt(i + 3), control: pt(i + 1)); i += 5
            default: p.closeSubpath(); i += 1
            }
        }
        return p
    }
}

/// 专属图标。`id` 形如 tool.fx / cat.calc / obj.sit；`accent` 可覆盖强调色（默认取设计稿里的那一个）
struct ZIcon: View {
    let id: String
    var size: CGFloat = 28
    var accent: Color? = nil
    @Environment(\.colorScheme) private var scheme

    static func has(_ id: String) -> Bool { ZIconData.all[id] != nil }

    var body: some View {
        let s = size * 0.82
        let dark = scheme == .dark
        let def = ZIconData.all[id]
        let (top, bottom) = ZIconPalette.base[def?.category ?? "calc"] ?? (0xA878E6, 0x6A35B8)
        let r = ZRadius.tile(s)
        ZStack {
            RoundedRectangle(cornerRadius: r, style: .continuous)
                .fill(LinearGradient(colors: [ZIconPalette.color(top, dark: dark), ZIconPalette.color(bottom, dark: dark)], startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: r, style: .continuous)       // 顶部细高光：只在上沿，往下渐隐
                .strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(dark ? 0.35 : 0.55), location: 0), .init(color: .white.opacity(0), location: 0.28)],
                                             startPoint: .top, endPoint: .bottom), lineWidth: max(0.5, s * 0.035))
            if let def { Symbol(def: def, accent: accent ?? def.accent.map { ZIconPalette.color($0, dark: false) } ?? .white) }
        }
        .frame(width: s, height: s)
        .shadow(color: .black.opacity(dark ? 0.35 : 0.12), radius: max(0.5, s * 0.03), y: s * 0.02)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private struct Symbol: View {
        let def: ZIconData.Def
        let accent: Color
        var body: some View {
            Canvas { ctx, sz in
                let k = sz.width / 64
                for l in def.layers {
                    let p = l.path(scale: k)
                    let color = l.accent ? accent : Color.white
                    if l.stroke {
                        ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: 4.4 * k, lineCap: .round, lineJoin: .round, dash: l.dash.map { CGFloat($0) * k }))
                    } else {
                        ctx.fill(p, with: .color(color))
                    }
                }
            }
            .shadow(color: .black.opacity(0.22), radius: 0, y: 0.7)      // 符号下方 ~1pt 的硬阴影，托出层次
        }
    }
}

/// 行 / 方块里要画哪个专属图标：工具 → tool.x，分类 → cat.x，首页对象 → obj.x；没有就是 nil（调用方回落）
enum IconCatalog {
    static func id(plugin: ToolPlugin) -> String { "tool." + plugin.rawValue }

    static func id(toolID: ToolID) -> String {
        switch toolID {
        case .dev: "cat.developer"
        case .calc: "cat.calc"
        default: "tool." + toolID.rawValue
        }
    }

    static func id(category c: ToolCategory) -> String {
        switch c {
        case .calc: "cat.calc"
        case .dateTime: "cat.dateTime"
        case .timer: "cat.timer"
        case .image: "cat.image"
        case .file: "cat.file"
        case .text: "cat.text"
        case .resident: "cat.resident"
        case .health: "cat.health"
        case .system: "cat.system"
        case .quotes: "cat.quotes"
        case .network: "cat.network"
        case .fun: "cat.fun"
        case .developer: "cat.developer"
        }
    }

    /// 选中文字小条上的动作：内置动作 action.x（开发者小工具类都用 action.toolsMore），自定义的 AI 指令 / 变换 / 网址没有专属图标（空串，调用方走网站图标 → 首字）
    static func id(action: ActionID, custom: CustomAction?) -> String {
        if custom != nil { return "" }
        if action == .toolsMore || action.toolKind != nil { return "action.toolsMore" }
        return "action." + action.rawValue
    }

    /// 设置侧栏六页
    static func id(sidebar page: String) -> String { "sidebar." + page }

    /// 自定义动作模板里的域名（`https://www.tianyancha.com/search?key={text}` → www.tianyancha.com）；域名本身带占位符 / 不是 http(s) → nil
    static func host(ofTemplate t: String) -> String? {
        guard let rx = try? NSRegularExpression(pattern: #"^https?://([^/{?#:]+)"#, options: [.caseInsensitive]),
              let m = rx.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), let r = Range(m.range(at: 1), in: t) else { return nil }
        let h = String(t[r]).lowercased()
        return h.contains(".") ? h : nil
    }

    /// 首页 / 搜索行：按类型 + 行符号。密钥一律 obj.secret；健康行按符号分喝水 / 久坐 / 护眼；工具行按分类
    static func id(kind: RowKind, symbol: String? = nil, secret: Bool = false) -> String {
        if secret { return "obj.secret" }
        switch kind {
        case .web: return "obj.web"
        case .clipboard: return "obj.clipboard"
        case .selection: return "obj.selection"
        case .note: return "obj.note"
        case .health:
            switch symbol {
            case "drop.fill", "drop": return "obj.water"
            case "figure.walk": return "obj.sit"
            case "eye": return "obj.eye"
            default: return "cat.health"
            }
        case .calc: return "obj.result"
        case .favorite: return "obj.favorite"
        case .file: return "obj.folder"
        case .tool(let c): return id(category: c)
        }
    }
}

/// 所有「行里的图标」的唯一出口：专属图标 → 网站图标（`host`）→ 首字图标（`name`）；三样都没有才回落到类型色方块 + SF Symbol（只在这里面出现）
struct RowIcon: View {
    let id: String
    var kind: RowKind = .tool(.calc)
    var symbol: String? = nil
    var size: CGFloat = 28
    var host: String? = nil
    var name: String? = nil

    init(id: String, kind: RowKind = .tool(.calc), symbol: String? = nil, size: CGFloat = 28, host: String? = nil, name: String? = nil) {
        self.id = id; self.kind = kind; self.symbol = symbol; self.size = size; self.host = host; self.name = name
    }
    init(plugin: ToolPlugin, size: CGFloat = 28) { self.init(id: IconCatalog.id(plugin: plugin), kind: .tool(plugin.category), symbol: plugin.symbol, size: size) }
    init(toolID: ToolID, size: CGFloat = 28) { self.init(id: IconCatalog.id(toolID: toolID), kind: .tool(.calc), symbol: toolID.symbol, size: size) }
    init(category: ToolCategory, size: CGFloat = 28) { self.init(id: IconCatalog.id(category: category), kind: .tool(category), symbol: category.symbol, size: size) }
    init(kind: RowKind, symbol: String? = nil, secret: Bool = false, size: CGFloat = 28) {
        self.init(id: IconCatalog.id(kind: kind, symbol: symbol, secret: secret), kind: kind, symbol: secret ? "lock.fill" : symbol, size: size)
    }
    /// 选中文字小条上的动作：内置的有专属图标，自定义网址动作取模板域名的网站图标，都没有就是名字的首字
    init(action: ActionID, catalog: ActionCatalog = .builtin, size: CGFloat = 28) {
        let c = catalog.custom[action.rawValue]
        self.init(id: IconCatalog.id(action: action, custom: c), size: size, host: c.flatMap { $0.kind == .url ? IconCatalog.host(ofTemplate: $0.urlTemplate) : nil }, name: catalog.title(action))
    }
    /// 动作库里的一张预设卡
    init(preset: ExtensionPreset, size: CGFloat = 28) {
        let builtin = preset.builtinAction
        self.init(id: builtin.map { IconCatalog.id(action: $0, custom: nil) } ?? "", size: size,
                  host: builtin == nil && !preset.aiPreset && preset.transformID == nil ? IconCatalog.host(ofTemplate: preset.urlTemplate) : nil, name: preset.name)
    }

    var body: some View {
        switch IconFallback.resolve(id: id, host: host, name: name) {
        case .dedicated(let i): ZIcon(id: i, size: size)
        case .site(let h, let n): SiteIcon(host: h, name: n, size: size)
        case .monogram(let n): MonogramIcon(name: n, size: size)
        case .typeTile: TypeTile(kind: kind, symbol: symbol, size: size)
        }
    }
}

/// 网页行（当前页 / 刚才看的页）的图标：左边是网站自己的图标（取不到画「网页兜底」专属图标），右下角叠来源浏览器的小图标（14pt）
struct WebRowIcon: View {
    let host: String?
    let browserIconPath: String?
    var size: CGFloat = 28
    var store: SiteIconStore = .shared
    @State private var image: NSImage?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            main
            if let p = browserIconPath {
                Image(nsImage: AppIconCache.icon(p)).resizable().interpolation(.high).frame(width: 14, height: 14).offset(x: 2, y: 2)
            }
        }
        .frame(width: size, height: size)
        .task(id: host) {
            guard let host else { return }
            image = store.cachedIcon(host: host)
            if image == nil { image = await store.icon(host: host) }
        }
    }

    @ViewBuilder private var main: some View {
        if let image {
            SiteImageTile(image: image, size: size)
        } else {
            ZIcon(id: "obj.web", size: size)
        }
    }
}
