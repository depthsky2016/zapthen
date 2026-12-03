import Foundation
import CoreGraphics

// 0.39.0（卡 39）：网站面板的纯逻辑。
// 用户在「小工具 → 网站面板」里添加自己常刷的网站（从模板选，或自己填），固定到常驻快捷方式或录一个快捷键，
// 点开是一个手机宽的浮动小窗，登录一次一直在，Esc 收起。
// 这个文件只放数据、导航规则、释放规则，不碰界面和 WebKit，单测直接测。窗口位置和大小不在这里：浮层底座按 id 记（`overlay.frame.web.<网站 id>`）。
// 网站列表放在底座的列表容器里（`UserListStore`），只存本机，不进「存到云盘」和同步。

// MARK: - 条目

public struct WebSite: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// 首页网址（只认 https）
    public var urlString: String
    /// 手机版（默认）/ 电脑版
    public var mobile: Bool
    /// 这个网站独立的登录存储（`WKWebsiteDataStore(forIdentifier:)`）
    public var storeID: UUID
    /// 拦截广告和跟踪（默认开，每站可关）
    public var blockTrackers: Bool
    /// 登录提示条点过「知道了」
    public var hintDismissed: Bool

    public init(id: String = UUID().uuidString, name: String, urlString: String, mobile: Bool = true, storeID: UUID = UUID(),
                blockTrackers: Bool = true, hintDismissed: Bool = false) {
        self.id = id; self.name = name; self.urlString = urlString; self.mobile = mobile; self.storeID = storeID
        self.blockTrackers = blockTrackers; self.hintDismissed = hintDismissed
    }

    // 以后加字段时旧文件照样读：缺的键用默认值
    enum CodingKeys: String, CodingKey { case id, name, urlString, mobile, storeID, blockTrackers, hintDismissed }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        urlString = try c.decode(String.self, forKey: .urlString)
        mobile = try c.decodeIfPresent(Bool.self, forKey: .mobile) ?? true
        storeID = try c.decode(UUID.self, forKey: .storeID)
        blockTrackers = try c.decodeIfPresent(Bool.self, forKey: .blockTrackers) ?? true
        hintDismissed = try c.decodeIfPresent(Bool.self, forKey: .hintDismissed) ?? false
    }

    public var url: URL? { WebURL.normalize(urlString) }
    public var host: String { url?.host ?? "" }
    /// 命令表 / 快捷键注册表里的命令 id
    public var commandID: String { ShortcutID.site(id) }
    /// 浮层 id（按它记窗口位置和大小）
    public var overlayID: String { "web." + id }
    /// 首字母方块用的字
    public var initial: String { WebURL.initial(of: name) }
}

extension ShortcutID {
    /// 网站面板里每个网站一条命令，id = site.<网站 id>
    public static let sitePrefix = "site."
    public static func site(_ siteID: String) -> String { sitePrefix + siteID }
    /// 命令 id → 网站 id；不是网站命令返回 nil
    public static func siteID(of commandID: String) -> String? {
        commandID.hasPrefix(sitePrefix) ? String(commandID.dropFirst(sitePrefix.count)) : nil
    }
}

public enum WebURL {
    /// 用户填的网址 → 可打开的 URL。没写协议补 https://；只认 https（App 的传输安全设置不放开明文 http）；要有带点的主机名；不许有空白
    public static func normalize(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(where: { $0.isWhitespace }) else { return nil }
        let full = t.contains("://") ? t : "https://" + t
        guard let u = URL(string: full), u.scheme?.lowercased() == "https", let host = u.host, host.contains("."), !host.hasPrefix("."), !host.hasSuffix(".") else { return nil }
        return u
    }

    public static func initial(of name: String) -> String {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let c = t.first else { return "?" }
        return String(c).uppercased()
    }
}

// MARK: - 模板

/// 「添加网站」里的预置模板。只有名字、网址、手机 / 电脑偏好（外加「可能需要代理」一个提示位）；
/// 不带推荐参数，不带对方的 logo，图标运行时才向站点请求。模板的名字只出现在「添加网站」的模板列表里。
public struct WebTemplate: Codable, Equatable, Identifiable, Sendable {
    public let name: String
    /// 英文界面里显示的名字（没有就用 name）
    public let en: String?
    public let url: String
    /// "mobile" / "desktop"
    public let view: String
    /// 在大陆直连可能打不开（需要代理才通）
    public let proxy: Bool?

    public var id: String { url }
    public var mobile: Bool { view != "desktop" }
    public var needsProxy: Bool { proxy == true }
    public var displayName: String { Localizer.effectiveLanguage.hasPrefix("zh") ? name : (en ?? name) }
    /// 模板文件里允许出现的键（`competitor_name_guard.sh` 的 site-templates 检查也按这一份）
    public static let allowedKeys: Set<String> = ["name", "en", "url", "view", "proxy"]
}

public enum WebTemplates {
    struct File: Codable { var templates: [WebTemplate] }

    public static func parse(_ data: Data) -> [WebTemplate] {
        ((try? JSONDecoder().decode(File.self, from: data))?.templates ?? []).filter { WebURL.normalize($0.url) != nil }
    }

    public static var all: [WebTemplate] {
        guard let url = Bundle.module.url(forResource: "WebPanelTemplates", withExtension: "json"), let data = try? Data(contentsOf: url) else { return [] }
        return parse(data)
    }
}

// MARK: - 站点图标

public enum WebIconRequest {
    /// 添加网站时向它请求的唯一一个地址：站点根目录的 favicon.ico（一次请求，不解析页面）
    public static func faviconURL(for urlText: String) -> URL? {
        guard let u = WebURL.normalize(urlText), let host = u.host else { return nil }
        var c = URLComponents()
        c.scheme = "https"; c.host = host; c.port = u.port; c.path = "/favicon.ico"
        return c.url
    }
    /// 图标文件最大 256 KB，再大的当取不到
    public static let maxBytes = 256 * 1024
}

// MARK: - 导航规则

public enum WebNavDecision: Equatable, Sendable {
    /// 留在小窗里
    case allow
    /// 新窗口请求但是同站：在当前小窗里打开
    case loadHere
    /// 交给默认浏览器
    case openExternal(URL)
    case cancel
}

public enum WebNavigationPolicy {
    private static let multiPartSuffixes: Set<String> = ["com.cn", "net.cn", "org.cn", "gov.cn", "edu.cn", "com.hk", "com.tw", "co.uk", "org.uk", "co.jp", "com.au"]

    /// 域名的「注册域」（近似）：example.com、sub.example.cn → example.cn、a.b.com.cn → b.com.cn。IP 地址原样
    public static func registrableDomain(_ host: String) -> String {
        let h = host.lowercased()
        let labels = h.split(separator: ".").map(String.init)
        if labels.count <= 2 || labels.allSatisfy({ Int($0) != nil }) { return h }
        let last2 = labels.suffix(2).joined(separator: ".")
        return multiPartSuffixes.contains(last2) ? labels.suffix(3).joined(separator: ".") : last2
    }

    public static func sameSite(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b, !a.isEmpty, !b.isEmpty else { return false }
        return registrableDomain(a) == registrableDomain(b)
    }

    /// 一次导航该怎么处理。
    /// - 子框架里的导航（嵌入的内容）一律放行；
    /// - 新窗口请求（target=_blank、window.open）：同站在当前小窗里开，跨站交给默认浏览器；
    /// - 主框架里用户点链接跨到别的站：交给默认浏览器；跳转、表单提交、刷新、前进后退不拦（登录流程常常跨域重定向）；
    /// - mailto / tel 交给系统；其余自定义协议（拉起别的 App 的深链）直接取消。
    public static func decide(url: URL?, isMainFrame: Bool, newWindow: Bool, userLink: Bool, siteHost: String?, currentHost: String?) -> WebNavDecision {
        guard let url, let scheme = url.scheme?.lowercased() else { return .cancel }
        switch scheme {
        case "mailto", "tel": return .openExternal(url)
        case "about", "blob", "data": return newWindow ? .cancel : .allow
        case "http", "https": break
        default: return .cancel
        }
        if !isMainFrame && !newWindow { return .allow }
        let same = sameSite(url.host, siteHost) || sameSite(url.host, currentHost)
        if newWindow { return same ? .loadHere : .openExternal(url) }
        return userLink && !same ? .openExternal(url) : .allow
    }
}

// MARK: - 用户代理

public enum WebUA {
    /// 加在默认用户代理后面的 Safari 标记：没有它，有的站点（实测）整页空白
    public static let applicationName = "Version/26.0 Safari/605.1.15"
    /// 手机版：iPhone 上 Safari 的用户代理
    public static let mobile = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1"
}

// MARK: - 释放

public enum WebReleasePolicy {
    /// 收起 10 分钟后释放网页视图（实测 6 秒内网页进程退出），下次打开还原到同一页
    public static let releaseAfter: TimeInterval = 600
    public static func shouldRelease(hiddenAt: Date, now: Date) -> Bool { now.timeIntervalSince(hiddenAt) >= releaseAfter }
}

// MARK: - 小窗大小

public enum WebWindowSize {
    public static func defaultSize(mobile: Bool) -> CGSize { mobile ? CGSize(width: 390, height: 720) : CGSize(width: 960, height: 720) }
    public static let minSize = CGSize(width: 320, height: 420)
    public static let maxSize = CGSize(width: 1600, height: 1200)
}

// MARK: - 下载文件名

public enum WebDownloadName {
    /// 网页给的建议文件名 → 「下载」文件夹里不重名的路径。去掉路径分隔符和开头的点；重名按访达的写法加「 2」
    public static func destination(suggested: String, in directory: URL, exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        var name = suggested.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        while name.hasPrefix(".") { name.removeFirst() }
        if name.isEmpty { name = "download" }
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var candidate = directory.appendingPathComponent(name)
        var n = 2
        while exists(candidate) {
            let next = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            candidate = directory.appendingPathComponent(next)
            n += 1
        }
        return candidate
    }
}
