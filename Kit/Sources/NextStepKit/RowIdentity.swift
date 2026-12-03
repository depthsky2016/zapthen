import Foundation

// 0.45.0（卡 47）：每一行带一份「身份」——这是什么（kind，决定图标底色）、从哪来（source，说明行第一段）、像不像密钥（secret，决定要不要遮）。
// 首页、搜索结果、粘贴列表、设置小工具列表共用这一份，行图标必须经它（foundation_guard 规则 20）。纯逻辑，没有 AppKit。
// 规则全文：docs/research/2026-10-31-首页标识与工具感知.md 第三节 R7～R9。

/// 行的类型。一种类型一种颜色，同一类型在首页、搜索、设置里颜色一致。
public enum RowKind: Hashable, Sendable {
    /// 当前网页 / 刚才看的页：图标用浏览器的 App 图标（取不到网站图标时），不上类型色
    case web
    /// 刚复制的内容
    case clipboard
    /// 选中的文字（和剪贴板同色，来源不同）
    case selection
    case note
    case health
    /// 算过的结果
    case calc
    /// ★ 收藏
    case favorite
    /// 文件：用系统文件图标，不上类型色
    case file
    /// 小工具，颜色按分类
    case tool(ToolCategory)

    /// 默认符号（行里没有更具体的符号时用）
    public var symbol: String {
        switch self {
        case .web: "globe"
        case .clipboard: "doc.on.clipboard"
        case .selection: "text.cursor"
        case .note: "note.text"
        case .health: "drop.fill"
        case .calc: "function"
        case .favorite: "star.fill"
        case .file: "doc"
        case .tool: "puzzlepiece.extension"
        }
    }

    /// 自家对象是否画「类型色方块 + 白色符号」；网页和文件保持真图标原样
    public var hasTypeColor: Bool {
        switch self { case .web, .file: false; default: true }
    }

    /// 底色（浅色外观）。白色符号对它 ≥ 4.5:1（单测逐个验）
    public var lightColor: TileRGB {
        switch self {
        case .clipboard, .selection: TileRGB(0.00, 0.38, 0.80)          // 蓝
        case .note: TileRGB(0.58, 0.38, 0.00)                           // 黄，深一档保证白字对比
        case .health: TileRGB(0.13, 0.50, 0.25)                         // 绿
        case .calc: TileRGB(0.50, 0.28, 0.78)                           // 紫
        case .favorite: TileRGB(0.72, 0.33, 0.00)                       // 橙
        case .web, .file: TileRGB(0.32, 0.40, 0.52)                     // 不用：兜底灰蓝
        case .tool(let c): c.tileColor
        }
    }

    /// 深色外观：同一色相再深一点，白字对比更高，黑底上也不刺眼
    public var darkColor: TileRGB { lightColor.scaled(0.9) }

    public func color(dark: Bool) -> TileRGB { dark ? darkColor : lightColor }
}

extension ToolCategory {
    /// 小工具分类色：计算 紫、日期时间 红、网络 青、开发者 灰蓝、图片 粉、文件 棕、常驻 绿（设计第三节），其余分类补同一色板里的色
    public var tileColor: TileRGB {
        switch self {
        case .calc: TileRGB(0.50, 0.28, 0.78)
        case .dateTime: TileRGB(0.78, 0.18, 0.20)
        case .network: TileRGB(0.00, 0.45, 0.52)
        case .fun: TileRGB(0.72, 0.30, 0.10)
        case .developer: TileRGB(0.32, 0.40, 0.52)
        case .image: TileRGB(0.80, 0.20, 0.45)
        case .file: TileRGB(0.50, 0.33, 0.20)
        case .resident: TileRGB(0.13, 0.50, 0.25)
        case .timer: TileRGB(0.30, 0.30, 0.75)
        case .text: TileRGB(0.45, 0.35, 0.70)
        case .health: TileRGB(0.13, 0.50, 0.25)
        case .system: TileRGB(0.42, 0.42, 0.46)
        case .quotes: TileRGB(0.72, 0.33, 0.00)
        }
    }

    /// 分类方块里的符号
    public var symbol: String {
        switch self {
        case .calc: "function"
        case .dateTime: "calendar"
        case .timer: "timer"
        case .image: "photo"
        case .file: "doc.on.doc"
        case .text: "doc.plaintext"
        case .resident: "pin.fill"
        case .health: "heart.fill"
        case .system: "switch.2"
        case .quotes: "chart.line.uptrend.xyaxis"
        case .network: "network"
        case .fun: "sparkles"
        case .developer: "curlybraces"
        }
    }
}

/// sRGB 0...1。只用来取色和算对比度，不依赖 AppKit。
public struct TileRGB: Equatable, Sendable {
    public let r: Double, g: Double, b: Double
    public init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }

    public func scaled(_ k: Double) -> TileRGB { TileRGB(r * k, g * k, b * k) }

    /// WCAG 相对亮度
    public var luminance: Double {
        func lin(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    /// 白色符号对这个底色的对比度
    public var contrastWithWhite: Double { 1.05 / (luminance + 0.05) }
}

/// 一行的身份
public struct RowIdentity: Equatable, Sendable {
    public let kind: RowKind
    /// 说明行第一段，2～6 个字（「Edge 当前页」「刚复制」「你的笔记」）；密钥行是「像是密钥，已遮住」
    public let source: String
    public let secret: Bool

    /// 图标符号：密钥行统一是锁
    public func symbol(default fallback: String? = nil) -> String { secret ? "lock.fill" : (fallback ?? kind.symbol) }

    /// 说明行全文：来源 · 时间
    public func detail(time: String?) -> String {
        guard let time, !time.isEmpty else { return source }
        return source + " · " + time
    }

    /// - text：这一行的正文（用来判断是不是密钥；nil = 不判断）
    public static func make(_ kind: RowKind, text: String? = nil, source: String? = nil) -> RowIdentity {
        let secret = text.map(SecretMask.looksSecret) ?? false
        return RowIdentity(kind: kind, source: secret ? L("像是密钥，已遮住") : (source ?? defaultSource(kind)), secret: secret)
    }

    public static func defaultSource(_ kind: RowKind) -> String {
        switch kind {
        case .web: L("当前页")
        case .clipboard: L("刚复制")
        case .selection: L("选中的文字")
        case .note: L("你的笔记")
        case .health: L("健康提醒")
        case .calc: L("算过")
        case .favorite: L("收藏")
        case .file: L("访达里选中的")
        case .tool(let c): c.title
        }
    }

    /// 网页行：「Edge 当前页」。浏览器名取不到就只写「当前页」
    public static func webSource(browserName: String?, recent: Bool) -> String {
        guard let browserName, !browserName.isEmpty else { return recent ? L("刚才看的页") : L("当前页") }
        let short = AppChipName.short(browserName)
        return recent ? L("%@ 刚才看的页", short) : L("%@ 当前页", short)
    }

    /// 笔记行：笔记 / 摘录
    public static func noteSource(excerpt: Bool) -> String { excerpt ? L("你的摘录") : L("你的笔记") }

    /// 健康行：按图标说明是哪一种提醒
    public static func healthSource(glyph: String) -> String {
        switch glyph {
        case "drop.fill": L("喝水提醒")
        case "figure.walk": L("久坐提醒")
        case "eye": L("护眼提醒")
        default: L("健康提醒")
        }
    }

    /// 搜索结果的类型 → 行类型（nil = 保持原来的显示：App 图标、设置项、动作等）
    public static func kind(forSearch k: SearchKind) -> RowKind? {
        switch k {
        case .calc: .calc
        case .note: .note
        case .clip: .clipboard
        case .tool, .toolOpen: .tool(.calc)
        default: nil
        }
    }

    /// 搜索里的小工具行：按行符号找回是哪个小工具，取它的分类色（找不到用计算色）
    public static func toolKind(symbol: String) -> RowKind {
        .tool(ToolPlugin.allCases.first { $0.symbol == symbol }?.category ?? .calc)
    }
}

/// 密钥识别与遮盖（R9）。失败方向：宁可多遮一条（遮住的行回车 / 复制仍拿原文），不让明文上屏。
public enum SecretMask {
    private static let uuid = try! NSRegularExpression(pattern: #"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"#)
    private static let keyValue = try! NSRegularExpression(
        pattern: #"(?i)(api[_-]?key|secret|token|password|passwd|pwd|\#u{79C1}\#u{94A5}|\#u{5BC6}\#u{94A5}|\#u{5BC6}\#u{7801})\s*[:\#u{FF1A}=]\s*\S{6,}"#)
    private static let prefixed = try! NSRegularExpression(
        pattern: #"^(sk-[A-Za-z0-9_\-]{16,}|sk_[A-Za-z0-9_\-]{16,}|ghp_[A-Za-z0-9]{20,}|gho_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|xox[bpoa]-[A-Za-z0-9\-]{10,}|(AKIA|ASIA)[A-Z0-9]{16}|AIza[A-Za-z0-9_\-]{30,}|ya29\.[A-Za-z0-9_\-.]{20,}|eyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{4,})$"#)
    private static let hex = try! NSRegularExpression(pattern: #"^[0-9a-fA-F]{32,}$"#)
    private static let base64 = try! NSRegularExpression(pattern: #"^[A-Za-z0-9+/_\-]{32,}={0,2}$"#)

    /// 像不像密钥：已知前缀的令牌、≥ 32 位十六进制、≥ 32 位含大小写与数字的 base64 串、「名字: 值」形态。
    /// 网址、UUID、普通长英文单词、带空格的句子都不算。
    public static func looksSecret(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= 400 else { return false }
        let whole = NSRange(t.startIndex..., in: t)
        if uuid.firstMatch(in: t, range: whole) != nil { return false }
        if t.contains("://") || t.lowercased().hasPrefix("www.") { return false }
        if keyValue.firstMatch(in: t, range: whole) != nil { return true }
        if t.contains(where: \.isWhitespace) { return false }
        if prefixed.firstMatch(in: t, range: whole) != nil { return true }
        if hex.firstMatch(in: t, range: whole) != nil { return true }
        if base64.firstMatch(in: t, range: whole) != nil {
            var upper = false, lower = false, digit = false
            for c in t.unicodeScalars {
                switch c.value {
                case 0x30...0x39: digit = true
                case 0x41...0x5A: upper = true
                case 0x61...0x7A: lower = true
                default: break
                }
            }
            return digit && (upper || lower) && !(upper && !lower && !digit)
        }
        return false
    }

    /// 遮住的样子：前 6 位 + … + 后 4 位（太短的只留前 2 位 + …）
    public static func masked(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let one = t.split(whereSeparator: \.isNewline).first.map(String.init) ?? t
        if let r = keyValue.firstMatch(in: one, range: NSRange(one.startIndex..., in: one)), let range = Range(r.range, in: one) {
            // 「password: xxxx」只遮值，名字留着
            let hit = String(one[range])
            if let sep = hit.firstIndex(where: { ":\u{FF1A}=".contains($0) }) {
                let value = hit[hit.index(after: sep)...].trimmingCharacters(in: .whitespaces)
                return String(hit[...sep]) + " " + masked(value)
            }
        }
        guard one.count > 12 else { return String(one.prefix(2)) + "…" }
        return String(one.prefix(6)) + "…" + String(one.suffix(4))
    }

    /// 首页 / 搜索 / 粘贴列表三处显示正文都过这一个出口：像密钥就遮，否则原样
    public static func display(_ text: String) -> String { looksSecret(text) ? masked(text) : text }
}
