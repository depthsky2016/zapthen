import Foundation

// 卡 11：复制到的网址自动去跟踪参数、链接「复制标题和链接」、连续摘录攒成一篇、贴到哪就是哪种格式。
// 这里全是纯逻辑：剪贴板只认 `ClipPasteboard`，单测与自检用内存假件 / 私有命名剪贴板，永远不碰 `NSPasteboard.general`。

// MARK: - 网址

public enum LinkCleaner {
    /// 纯文本只有一个 http(s) 网址（去掉首尾空白后没有任何空白字符）时返回它
    public static func singleURL(_ text: String?) -> String? {
        guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, t.count <= 4_000,
              !t.contains(where: { $0.isWhitespace || $0.isNewline }) else { return nil }
        let lower = t.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://"),
              let c = URLComponents(string: t), let host = c.host, host.contains(".") else { return nil }
        return t
    }

    /// 去掉跟踪参数后的网址；没有可去的（查询参数一个都没少）返回 nil，调用方就不改写。
    /// 复制链接时保留 `#:~:text=`：「复制高亮链接」是用户特意要的。
    public static func cleaned(_ url: String) -> String? {
        guard let clean = Provenance.cleanURL(url, keepTextFragment: true), clean != url else { return nil }
        let before = URLComponents(string: url)?.percentEncodedQueryItems?.count ?? 0
        let after = URLComponents(string: clean)?.percentEncodedQueryItems?.count ?? 0
        return after < before ? clean : nil
    }
}

public enum TidyOutcome: Equatable, Sendable {
    /// 改写成了干净网址；changeCount 是改写后的值（交给记录器 `adopt`）
    case cleaned(changeCount: Int)
    /// 是网址但没有跟踪参数，或者根本不是单个网址
    case unchanged
    /// 隐藏标记 / 自有标记 / 名单 App / 带图片或文件：不碰
    case skipped
}

/// 复制到一个网址时就地去掉跟踪参数。每 0.5 s 由 App 层调一次 `check()`；改写打自有标记，记录器靠 `adopt` 只记干净的那一条。
public final class LinkTidier {
    /// 剪贴板里有这些类型就不是「只有一个网址」（图片、文件），不改
    static let blockingTypes: Set<String> = [
        "public.file-url", "public.tiff", "public.png", "public.jpeg", "public.heic", "com.compuserve.gif",
        "NSFilenamesPboardType", "com.apple.pasteboard.promised-file-url", "com.apple.NSFilePromiseItemMetaData",
    ]

    private let pasteboard: ClipPasteboard
    private let frontApp: () -> String?
    private let excludedApps: () -> Set<String>
    private var lastChange: Int

    public init(pasteboard: ClipPasteboard, frontApp: @escaping () -> String?, excludedApps: @escaping () -> Set<String>) {
        self.pasteboard = pasteboard
        self.frontApp = frontApp
        self.excludedApps = excludedApps
        lastChange = pasteboard.changeCount
    }

    /// 打开开关（或启动）时对表：此刻已经在剪贴板里的不算新复制
    public func baseline() { lastChange = pasteboard.changeCount }
    public var hasPendingChange: Bool { pasteboard.changeCount != lastChange }
    /// 系统的模式探测说这次不是网址：不读内容，直接跳过
    public func skipCurrent() { lastChange = pasteboard.changeCount }

    /// 没有变化返回 nil
    @discardableResult
    public func check() -> TidyOutcome? {
        let change = pasteboard.changeCount
        guard change != lastChange else { return nil }
        lastChange = change
        let types = pasteboard.typeNames()
        if ClipPrivacy.isConcealed(types: types) || types.contains(ClipMarkers.own) { return .skipped }
        if types.contains(where: Self.blockingTypes.contains) { return .skipped }
        if let app = frontApp(), excludedApps().contains(app) { return .skipped }
        guard let raw = LinkCleaner.singleURL(pasteboard.plainText()), let clean = LinkCleaner.cleaned(raw) else { return .unchanged }
        var items: [(type: String, value: String)] = [(ClipMarkers.plainText, clean)]
        if types.contains(ClipMarkers.url) { items.append((ClipMarkers.url, clean)) }
        if types.contains(ClipMarkers.urlName), let name = pasteboard.string(forType: ClipMarkers.urlName) { items.append((ClipMarkers.urlName, name)) }
        if types.contains(ClipMarkers.html), let html = pasteboard.string(forType: ClipMarkers.html) {
            items.append((ClipMarkers.html, Self.replace(raw, with: clean, inHTML: html)))
        }
        pasteboard.write(items, own: true, extraMarkers: [])
        lastChange = pasteboard.changeCount
        return .cleaned(changeCount: lastChange)
    }

    /// HTML 里的网址可能是原样，也可能 `&` 写成了 `&amp;`
    static func replace(_ raw: String, with clean: String, inHTML html: String) -> String {
        let esc = { (s: String) in s.replacingOccurrences(of: "&", with: "&amp;") }
        return html.replacingOccurrences(of: esc(raw), with: esc(clean)).replacingOccurrences(of: raw, with: clean)
    }
}

// MARK: - 一条内容的几种表示

/// 一条要写进剪贴板的内容的三种样子：引号版纯文本（默认）、Markdown、HTML（标题可点）。
/// 摘录、合并稿、「复制标题和链接」都用它，粘贴时按目标 App 选一种。
public struct RichClip: Equatable, Sendable {
    public let quote: String
    public let markdown: String
    public let html: String?

    public init(quote: String, markdown: String, html: String?) {
        self.quote = quote
        self.markdown = markdown
        self.html = html
    }

    /// 一段或多段摘录 + 一个出处（格式与卡 10 同源）
    public static func excerpt(texts: [String], source: Provenance.Source) -> RichClip {
        RichClip(quote: Provenance.excerptPlain(texts: texts, source: source, format: .quote),
                 markdown: Provenance.excerptPlain(texts: texts, source: source, format: .markdown),
                 html: Provenance.excerptHTML(texts: texts, source: source))
    }

    /// 「复制标题和链接」：纯文本 `《标题》网址`、Markdown `[标题](网址)`、HTML 里标题可点。没有标题时三种都是网址本身。
    public static func titledLink(title: String?, url: String) -> RichClip? {
        guard let clean = Provenance.cleanURL(url, keepTextFragment: true) else { return nil }
        let link = "<a href=\"\(Provenance.escapeAttr(clean))\">"
        guard let t = Provenance.cleanTitle(title, urls: [url, clean]) else {
            return RichClip(quote: clean, markdown: clean, html: "<meta charset=\"utf-8\">\(link)\(Provenance.escapeHTML(clean))</a>")
        }
        return RichClip(quote: "《\(t)》\(clean)", markdown: "[\(Provenance.markdownEscape(t))](\(Provenance.markdownURL(clean)))",
                        html: "<meta charset=\"utf-8\">\(link)\(Provenance.escapeHTML(t))</a>")
    }

    /// 按目标分组与设置里的格式选表示。自动：聊天只要纯文本（引号版），Markdown 类只要 Markdown 纯文本（不带 HTML，
    /// 免得 Obsidian / Typora 再把 HTML 转一遍），其余写纯文本 + HTML（备忘录 / 飞书文档里标题可点，只认纯文本的照样拿到引号版）。
    /// 固定格式（卡 10 的两个选项）不看目标：纯文本是那一种，HTML 照写。
    public func representation(for group: PasteGroup, format: ExcerptFormat) -> PasteRepresentation {
        switch format {
        case .quote: return PasteRepresentation(plain: quote, html: html)
        case .markdown: return PasteRepresentation(plain: markdown, html: html)
        case .auto:
            switch group {
            case .chat: return PasteRepresentation(plain: quote, html: nil)
            case .markdown: return PasteRepresentation(plain: markdown, html: nil)
            case .rich, .other: return PasteRepresentation(plain: quote, html: html)
            }
        }
    }

    // MARK: 从历史里的纯文本认回来

    private static let titledLinkRegex = try! NSRegularExpression(pattern: "^《(.+)》(https?://\\S+)$")
    private static let sourceFull = try! NSRegularExpression(pattern: "^🔗 《(.+)》(https?://\\S+)$")
    private static let sourceURL = try! NSRegularExpression(pattern: "^🔗 (https?://\\S+)$")
    private static let sourceTitleApp = try! NSRegularExpression(pattern: "^🔗 《(.+)》· (.+)$")
    private static let sourceTitle = try! NSRegularExpression(pattern: "^🔗 《(.+)》$")

    private static func groups(_ re: NSRegularExpression, _ s: String) -> [String]? {
        guard let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (1..<m.numberOfRanges).compactMap { Range(m.range(at: $0), in: s).map { String(s[$0]) } }
    }

    /// 剪贴板历史只存纯文本（引号版）。经粘贴列表贴出历史里的摘录 / 标题链接时，从纯文本认回三种表示；
    /// 认不出、或重新拼出来和原文不一字不差，就返回 nil（调用方原样贴纯文本），绝不改写用户自己复制的东西。
    public static func parse(_ plain: String) -> RichClip? {
        if !plain.contains("\n"), let g = groups(titledLinkRegex, plain), g.count == 2,
           let clip = titledLink(title: g[0], url: g[1]), clip.quote == plain { return clip }
        let parts = plain.components(separatedBy: "\n\n")
        guard parts.count >= 2, let last = parts.last else { return nil }
        let source: Provenance.Source
        if let g = groups(sourceFull, last), g.count == 2 { source = .init(title: g[0], url: g[1], app: nil) }
        else if let g = groups(sourceURL, last), g.count == 1 { source = .init(title: nil, url: g[0], app: nil) }
        else if let g = groups(sourceTitleApp, last), g.count == 2 { source = .init(title: g[0], url: nil, app: g[1]) }
        else if let g = groups(sourceTitle, last), g.count == 1 { source = .init(title: g[0], url: nil, app: nil) }
        else { return nil }
        var segments: [String] = []
        var current: String?
        for part in parts.dropLast() {
            if let c = current { current = c + "\n\n" + part } else {
                guard part.hasPrefix("“") else { return nil }
                current = part
            }
            if let c = current, c.count >= 2, c.hasSuffix("”") {
                segments.append(String(c.dropFirst().dropLast()))
                current = nil
            }
        }
        guard current == nil, !segments.isEmpty else { return nil }
        let clip = excerpt(texts: segments, source: source)
        return clip.quote == plain ? clip : nil
    }
}

/// 实际写进剪贴板的一种表示
public struct PasteRepresentation: Equatable, Sendable {
    public let plain: String
    public let html: String?
    public init(plain: String, html: String?) { self.plain = plain; self.html = html }
    var items: [(type: String, value: String)] {
        [(ClipMarkers.plainText, plain)] + (html.map { [(ClipMarkers.html, $0)] } ?? [])
    }
}

// MARK: - 贴到哪个 App

/// 粘贴目标的分组：决定写哪种表示
public enum PasteGroup: String, Sendable, CaseIterable {
    /// 聊天：只读纯文本（微信已在卡 10 真机验证），或读 HTML 会渲染成不像聊天的富文本
    case chat
    /// 富文本文档：读 HTML / RTF，标题可点
    case rich
    /// Markdown 编辑器、代码编辑器、终端：只要 Markdown 纯文本
    case markdown
    /// 没登记的 App：默认写法（纯文本 + HTML）
    case other
}

public enum PasteTargets {
    /// 聊天类。飞书 / Lark 不在这里：聊天和云文档是同一个 App，按富文本写（纯文本 + HTML），两边都带链接
    static let chat: Set<String> = [
        "com.tencent.xinWeChat", "com.tencent.qq", "com.tencent.qqdesktop", "com.tencent.WeWorkMac", "com.alibaba.DingTalkMac",
        "com.dingtalk.real", "ru.keepcoder.Telegram", "com.tdesktop.Telegram", "com.apple.MobileSMS", "com.tinyspeck.slackmacgap",
        "com.hnc.Discord", "net.whatsapp.WhatsApp", "desktop.WhatsApp", "jp.naver.line.mac",
    ]
    /// 富文本文档类
    static let rich: Set<String> = [
        "com.apple.Notes", "com.apple.iWork.Pages", "com.apple.iWork.Keynote", "com.apple.iWork.Numbers", "com.apple.mail",
        "com.apple.TextEdit", "com.microsoft.Word", "com.microsoft.Outlook", "com.microsoft.Powerpoint", "com.microsoft.onenote.mac",
        "com.electron.lark", "com.bytedance.lark", "com.larksuite.larkApp", "notion.id", "com.kingsoft.wpsoffice.mac",
        "com.flomoapp.mac", "com.lukilabs.lukiapp", "com.evernote.Evernote", "com.yinxiang.Mac",
    ]
    /// Markdown / 代码 / 终端类
    static let markdown: Set<String> = [
        "md.obsidian", "abnerworks.Typora", "net.shinyfrog.bear", "net.shinyfrog.bear-beta", "com.logseq.logseq", "com.electron.logseq",
        "com.coderforart.MWeb3", "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.todesktop.230313mzl4w4u92",
        "com.exafunction.windsurf", "dev.zed.Zed", "com.sublimetext.4", "com.barebones.bbedit", "com.panic.Nova", "com.apple.dt.Xcode",
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable", "net.kovidgoyal.kitty",
        "com.github.wez.wezterm", "io.alacritty",
    ]

    public static func group(for bundleID: String?) -> PasteGroup {
        guard let id = bundleID else { return .other }
        if chat.contains(id) { return .chat }
        if markdown.contains(id) { return .markdown }
        if rich.contains(id) { return .rich }
        if id.hasPrefix("com.jetbrains.") { return .markdown }
        return .other
    }
}

/// 写一条 `RichClip` 进剪贴板，并在前台 App 切换那一刻按目标改写：
/// 只在设置是「自动」、剪贴板仍是我们写的那一条（changeCount 没变）、而且目标要的表示和现在不同时才改写；
/// 改写打自有标记 + AutoGeneratedType（自己的历史和别的剪贴板工具都不重复记）。
public final class ClipFormatter {
    private let pasteboard: ClipPasteboard
    private let format: () -> ExcerptFormat
    private let ownBundleID: String?
    public private(set) var last: (clip: RichClip, changeCount: Int, representation: PasteRepresentation)?

    public init(pasteboard: ClipPasteboard, format: @escaping () -> ExcerptFormat, ownBundleID: String? = nil) {
        self.pasteboard = pasteboard
        self.format = format
        self.ownBundleID = ownBundleID
    }

    /// own：是不是「自己写的」（粘贴列表贴历史时为 true；摘录 / 复制标题和链接是用户的一次复制，为 false，历史要记）
    @discardableResult
    public func write(_ clip: RichClip, targetApp: String?, own: Bool) -> PasteRepresentation {
        let rep = clip.representation(for: PasteTargets.group(for: targetApp), format: format())
        pasteboard.write(rep.items, own: own, extraMarkers: [])
        last = (clip, pasteboard.changeCount, rep)
        return rep
    }

    /// 前台换了：返回改写后的目标分组；没改写返回 nil
    @discardableResult
    public func frontAppChanged(to app: String?) -> PasteGroup? {
        guard let last else { return nil }
        guard pasteboard.changeCount == last.changeCount else { self.last = nil; return nil }    // 用户又复制了别的：以后都不碰
        guard app != ownBundleID, format() == .auto else { return nil }
        let group = PasteTargets.group(for: app)
        let rep = last.clip.representation(for: group, format: .auto)
        guard rep != last.representation else { return nil }
        pasteboard.write(rep.items, own: true, extraMarkers: [ClipMarkers.autoGenerated])
        self.last = (last.clip, pasteboard.changeCount, rep)
        return group
    }
}

// MARK: - 连续摘录

/// 同一出处连续摘录攒成一篇。同一出处 = 清洗后网址相同；没有网址时标题相同；两样都没有不攒。
/// 两次摘录间隔 ≤ 10 分钟算连续：读长文划重点，两段之间通常 1～5 分钟，隔了 10 分钟多半已经换了事。换了出处就从头开始。
public struct ExcerptChain: Sendable {
    public static let window: TimeInterval = 10 * 60
    public static let maxSegments = 12

    public private(set) var segments: [String] = []
    public private(set) var source: Provenance.Source?
    private var key: String?
    private var lastAt: Date?

    public init() {}

    static func key(of s: Provenance.Source) -> String? {
        if let u = s.url { return "url:" + u }
        return s.title.map { "title:" + $0 }
    }

    /// 记下一次摘录，返回这次可以连同的「前面几段」（0 = 没有可并的）
    @discardableResult
    public mutating func add(_ text: String, source: Provenance.Source, at now: Date) -> Int {
        let k = Self.key(of: source)
        let continues = k != nil && k == key && lastAt.map { now.timeIntervalSince($0) <= Self.window && now >= $0 } == true
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if continues {
            if segments.last?.trimmingCharacters(in: .whitespacesAndNewlines) != trimmed { segments.append(text) }   // 同一段点两次不重复
            if segments.count > Self.maxSegments { segments.removeFirst(segments.count - Self.maxSegments) }
        } else {
            segments = [text]
        }
        key = k
        self.source = source
        lastAt = now
        return segments.count - 1
    }

    /// 合并稿（至少两段才有）
    public var merged: RichClip? {
        guard segments.count >= 2, let source else { return nil }
        return .excerpt(texts: segments, source: source)
    }
}
