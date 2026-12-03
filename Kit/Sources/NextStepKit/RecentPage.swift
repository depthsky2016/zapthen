import Foundation

// 卡 09（0.12.0）：「刚才看的那页」。
// 用户从浏览器 / 微信文章切到聊天框，想把刚看的那页发出去时，不用切回去复制。
// 全是纯逻辑：只存在内存里，最近 1 条，10 分钟有效，退出即清；不写库、不进剪贴板历史。

/// 本机常见浏览器（入口面板「用别的浏览器打开」从这里挑装了的；记「刚才看的那页」认这些 + 系统登记的浏览器 + 微信）
public enum BrowserCatalog {
    public struct Browser: Equatable, Sendable {
        public let bundleID: String
        public let name: String
        public init(bundleID: String, name: String) { self.bundleID = bundleID; self.name = name }
    }

    public static let all: [Browser] = [
        .init(bundleID: "com.apple.Safari", name: "Safari"),
        .init(bundleID: "com.google.Chrome", name: "Google Chrome"),
        .init(bundleID: "com.microsoft.edgemac", name: "Microsoft Edge"),
        .init(bundleID: "company.thebrowser.Browser", name: "Arc"),
        .init(bundleID: "org.mozilla.firefox", name: "Firefox"),
        .init(bundleID: "com.brave.Browser", name: "Brave"),
        .init(bundleID: "com.vivaldi.Vivaldi", name: "Vivaldi"),
        .init(bundleID: "com.operasoftware.Opera", name: "Opera"),
        .init(bundleID: "com.apple.SafariTechnologyPreview", name: "Safari Technology Preview"),
        // 卡 16：本机实际装着、却不在旧名单里的浏览器（其余靠 http 处理程序 + 内核识别，见 BrowserRegistry）
        .init(bundleID: "com.tabbit-ai.Tabbit", name: "Tabbit"),
        .init(bundleID: "org.Twinkstar.Twinkstar", name: "Twinkstar"),
        .init(bundleID: "net.qihoo.360AIbrowser", name: "360AI 浏览器"),
        .init(bundleID: "com.kagi.kagimacOS", name: "Orion"),
        .init(bundleID: "com.duckduckgo.macos.browser", name: "DuckDuckGo"),
        .init(bundleID: "net.waterfox.waterfox", name: "Waterfox"),
        .init(bundleID: "org.torproject.torbrowser", name: "Tor Browser"),
        .init(bundleID: "org.chromium.Chromium", name: "Chromium"),
        .init(bundleID: "net.imput.helium", name: "Helium"),
        .init(bundleID: "com.primeum.Browser", name: "Ulaa"),
        .init(bundleID: "com.citrolabs.ego.lite", name: "ego lite"),
        .init(bundleID: "com.sigmaos.sigmaos.macos", name: "SigmaOS"),
        .init(bundleID: "com.gstudios.nook", name: "Nook"),
        .init(bundleID: "com.electron.min", name: "Min"),
    ]

    public static let ids: Set<String> = Set(all.map(\.bundleID)).union(RankingRules.browserIDs)
    /// 名单 ∪ 系统里登记了 http / https 且认得出内核的 App（`BrowserRegistry`，App 启动时注入取数函数）
    public static func isBrowser(_ bundleID: String?) -> Bool { BrowserRegistry.shared.isBrowser(bundleID) }
}

public struct RecentPage: Equatable, Sendable {
    public let title: String?
    public let url: String
    public let app: String?
    public let capturedAt: Date
}

/// 隐私窗口识别：只看窗口标题里的标记（Chrome「(Incognito)」、Edge「InPrivate」、Firefox「Private Browsing」等）。
/// 方向是宁可少记：标题里恰好写了这些词的普通页面也不记。Safari 的无痕窗口标题没有统一标记，真机里再验证。
public enum PrivateWindow {
    static let markers = ["incognito", "inprivate", "private browsing", "private window", "无痕", "無痕", "隐身", "隱身", "隐私浏览", "隱私瀏覽", "私密浏览", "私密瀏覽", "私人浏览"]

    public static func looksPrivate(windowTitle: String?) -> Bool {
        guard let t = windowTitle?.lowercased(), !t.isEmpty else { return false }
        return markers.contains { t.contains($0) }
    }
}

public struct RecentPageTracker {
    /// 离开浏览器之后多久还算「刚才」
    public static let lifetime: TimeInterval = 10 * 60
    /// 这些 App 切走时记下它前台窗口的页面：浏览器 + 微信（文章窗口）
    public static let wechatID = "com.tencent.xinWeChat"

    public static func isSource(_ bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return bundleID == wechatID || BrowserCatalog.isBrowser(bundleID)
    }

    public enum Verdict: Equatable {
        case recorded
        case notSource
        case excludedApp
        case privateWindow
        case noURL
        case sensitive
    }

    public private(set) var latest: RecentPage?

    public init() {}

    /// 一次离开：记下（覆盖上一条）或拒绝。title / url 传读到的原始值，里面的清洗在这里做。
    /// excludedApps = 「不弹小条的 App」（密码管理器等）；windowTitle 用来判断无痕窗口。
    @discardableResult
    public mutating func record(app: String?, windowTitle: String?, pageTitle: String?, url rawURL: String?,
                                excludedApps: Set<String>, at now: Date) -> Verdict {
        guard Self.isSource(app) else { return .notSource }
        if let app, excludedApps.contains(app) { return .excludedApp }
        if PrivateWindow.looksPrivate(windowTitle: windowTitle) || PrivateWindow.looksPrivate(windowTitle: pageTitle) { return .privateWindow }
        guard let url = Provenance.cleanURL(rawURL, keepTextFragment: true) else { return .noURL }
        let title = Provenance.cleanTitle(pageTitle ?? windowTitle, urls: [rawURL, url])
        // 现有敏感规则：标题或网址像验证码 / 卡号 / 密钥（含 token=…、password=… 这类参数）都不记
        if let title, Self.looksSensitive(title) { return .sensitive }
        if ClipPrivacy.classify(url) != nil { return .sensitive }
        latest = RecentPage(title: title, url: url, app: app, capturedAt: now)
        return .recorded
    }

    /// 整个标题，或标题里的某个词，命中现有敏感规则。词级的验证码只认 6 位以上数字，免得「2024 年报」这类年份被误伤
    static func looksSensitive(_ text: String) -> Bool {
        if ClipPrivacy.classify(text) != nil { return true }
        for tok in text.split(whereSeparator: { $0.isWhitespace }) {
            if let r = ClipPrivacy.classify(String(tok)), r != .otp || tok.filter(\.isNumber).count >= 6 { return true }
        }
        return false
    }

    /// 10 分钟内（含第 10 分钟整）有效；过期返回 nil
    public func current(at now: Date) -> RecentPage? {
        guard let p = latest, now >= p.capturedAt, now.timeIntervalSince(p.capturedAt) <= Self.lifetime else { return nil }
        return p
    }

    public mutating func clear() { latest = nil }
}

extension RichClip {
    /// 「刚才看的那页」贴出去的样子：聊天里 `标题` + 换行 + `链接`（纯文本）；富文本里标题可点；Markdown 类 `[标题](链接)`。
    /// 没有标题时三种都是链接本身。
    public static func pageLink(title: String?, url: String) -> RichClip? {
        guard let clean = Provenance.cleanURL(url, keepTextFragment: true) else { return nil }
        let link = "<a href=\"\(Provenance.escapeAttr(clean))\">"
        guard let t = Provenance.cleanTitle(title, urls: [url, clean]) else {
            return RichClip(quote: clean, markdown: clean, html: "<meta charset=\"utf-8\">\(link)\(Provenance.escapeHTML(clean))</a>")
        }
        return RichClip(quote: "\(t)\n\(clean)", markdown: "[\(Provenance.markdownEscape(t))](\(Provenance.markdownURL(clean)))",
                        html: "<meta charset=\"utf-8\">\(link)\(Provenance.escapeHTML(t))</a>")
    }
}

/// 剪贴板最近一次变化的时间。App 层每 0.5 s 报一次 changeCount；启动前就在剪贴板里的内容时间未知（nil），不算「刚复制」。
public struct ClipboardClock: Sendable {
    private var lastCount: Int?
    public private(set) var changedAt: Date?

    public init() {}

    public mutating func observe(changeCount: Int, at now: Date) {
        if let last = lastCount, last != changeCount { changedAt = now }
        lastCount = changeCount
    }
}
