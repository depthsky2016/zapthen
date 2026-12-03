import Foundation

/// 「摘录」的格式（设置 → 动作）：自动（按要贴进的 App 换，默认）/ 固定引号 + 🔗《标题》链接 / 固定 Markdown 引用
public enum ExcerptFormat: String, CaseIterable, Sendable {
    case auto, quote, markdown
}

/// 出处：页面标题 + 清过跟踪参数的链接 + 来源 App，三者任意缺省。
/// 摘录、记到 flomo、记到备忘录共用这一种拼法，纯函数，方便单测。
public enum Provenance {
    /// 出处有多完整。遥测只记这个分档，不记标题和网址本身。
    public enum Completeness: String, Sendable {
        case full, urlOnly = "url_only", titleOnly = "title_only", none
    }

    public struct Source: Equatable, Sendable {
        public let title: String?
        public let url: String?
        public let app: String?

        /// 传入原始值：标题去浏览器后缀，网址清跟踪参数；整理后为空的当作没有
        public init(title: String?, url: String?, app: String?) {
            let cleanURL = Provenance.cleanURL(url)
            self.url = cleanURL
            self.title = Provenance.cleanTitle(title, urls: [url, cleanURL])
            let a = app?.trimmingCharacters(in: .whitespacesAndNewlines)
            self.app = (a?.isEmpty ?? true) ? nil : a
        }

        public var completeness: Completeness {
            switch (title != nil, url != nil) {
            case (true, true): .full
            case (false, true): .urlOnly
            case (true, false): app == nil ? .none : .titleOnly      // 0.32.0：只有标题、没有网址也没有 App 名，不出出处行，算没有出处
            case (false, false): .none
            }
        }

        /// 纯文本出处行（引号格式、flomo、备忘录用）。什么都没有、连 App 名也没有时返回 nil。
        public var plainLine: String? {
            switch (title, url) {
            case let (t?, u?): return "🔗 《\(t)》\(u)"
            case let (nil, u?): return "🔗 \(u)"
            case let (t?, nil): return app.map { "🔗 《\(t)》· \($0)" }          // 0.32.0：只有标题、没有 App 名不出行（新标签页之类的标题单独成行没有意义）
            case (nil, nil): return app.map { L("— 摘自 %@", $0) }
            }
        }

        /// Markdown 出处行：`[标题](网址)`
        public var markdownLine: String? {
            switch (title, url) {
            case let (t?, u?): return "[\(Provenance.markdownEscape(t))](\(Provenance.markdownURL(u)))"
            case let (nil, u?): return u
            case let (t?, nil): return app.map { "《\(t)》· \($0)" }
            case (nil, nil): return app.map { L("— 摘自 %@", $0) }
            }
        }

        /// 富文本出处行：标题（没有标题就是网址本身）做成可点的链接
        public var htmlLine: String? {
            switch (title, url) {
            case let (t?, u?): return "🔗 <a href=\"\(Provenance.escapeAttr(u))\">《\(Provenance.escapeHTML(t))》</a>"
            case let (nil, u?): return "🔗 <a href=\"\(Provenance.escapeAttr(u))\">\(Provenance.escapeHTML(u))</a>"
            default: return plainLine.map(Provenance.escapeHTML)
            }
        }
    }

    // MARK: 摘录正文

    private static func body(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 纯文本摘录：`“正文”` + 空行 + 出处行；Markdown 格式是 `> 正文`（逐行加 `> `）+ 空行 + 出处行。`.auto` 按引号版拼
    public static func excerptPlain(text: String, source: Source, format: ExcerptFormat = .quote) -> String {
        excerptPlain(texts: [text], source: source, format: format)
    }

    /// 多段摘录（卡 11「连同前面 N 段一起」）：每段一个引用，段与段之间空一行，最后一行出处
    public static func excerptPlain(texts: [String], source: Source, format: ExcerptFormat = .quote) -> String {
        let bodies = texts.map(body)
        switch format {
        case .quote, .auto:
            return (bodies.map { "“\($0)”" } + [source.plainLine].compactMap { $0 }).joined(separator: "\n\n")
        case .markdown:
            let quoted = bodies.map { b in b.components(separatedBy: "\n").map { $0.isEmpty ? ">" : "> \($0)" }.joined(separator: "\n") }
            return (quoted + [source.markdownLine].compactMap { $0 }).joined(separator: "\n\n")
        }
    }

    /// 富文本摘录（写进剪贴板的 HTML 那一份）：`<blockquote>` 正文 + 出处行，标题是指向网址的链接
    public static func excerptHTML(text: String, source: Source) -> String {
        excerptHTML(texts: [text], source: source)
    }

    public static func excerptHTML(texts: [String], source: Source) -> String {
        var out = "<meta charset=\"utf-8\">"
        for t in texts {
            out += "<blockquote>" + body(t).components(separatedBy: "\n").map(escapeHTML).joined(separator: "<br>") + "</blockquote>"
        }
        if let line = source.htmlLine { out += "<p>\(line)</p>" }
        return out
    }

    // MARK: 标题

    /// 浏览器窗口标题里自带的后缀（Chrome / Edge / Safari 等），按名字认，不认其它「 - xxx」。
    static let browserNames = ["Google Chrome", "Microsoft Edge", "Safari", "Mozilla Firefox", "Firefox", "Brave", "Vivaldi", "Opera", "Chromium", "Arc",
                                    "Tabbit", "Twinkstar", "360AI浏览器", "360AI Browser", "DuckDuckGo", "Waterfox", "Tor Browser", "Helium", "Ulaa", "SigmaOS"]
    /// Edge / Chrome 在多用户配置下插在浏览器名前的配置文件名：「标题 - 个人 - Microsoft Edge」
    static let profileNames = ["个人", "工作", "学校", "访客", "默认", "Personal", "Work", "School", "Guest", "Default", "Profile \\d+"]

    private static let dash = "[-—–|]"
    private static let suffixRegex: NSRegularExpression = {
        let browsers = browserNames.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        let profiles = profileNames.joined(separator: "|")
        // 可选的配置文件名 + 浏览器名 + 可选的尾部配置名（Chrome 多用户：「标题 - Google Chrome - 小王」）
        let pattern = "(?:\\s+\(dash)\\s+(?:\(profiles)))?\\s+\(dash)\\s+(?:\(browsers))(?:\\s+\(dash)\\s+[^-—–|]{1,20})?$"
        return try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()
    /// Edge 的「标题 和另外 3 个页面」
    private static let morePagesRegex = try! NSRegularExpression(pattern: "\\s*(?:和另外\\s*\\d+\\s*个页面|and\\s+\\d+\\s+more\\s+pages?)$", options: [.caseInsensitive])

    public static let titleLimit = 200

    /// 0.32.0：浏览器的占位页标题（新标签页、起始页、空白页…）不是页面标题，当没有。整句相等才算（不分大小写）
    public static let placeholderTitles = ["新标签页", "新建标签页", "新标签", "新分頁", "新增分頁", "新規タブ", "새 탭", "New Tab", "Neuer Tab", "Nouvel onglet", "Nueva pestaña",
                                           "起始页", "起始頁", "Start Page", "Startpage", "无标题", "無標題", "Untitled", "about:blank", "收藏夹", "收藏夾", "Favorites", "Top Sites"]

    /// 0.32.0：要不要去读前台窗口取出处。出处只属于「从某个页面或 App 里选中的文字」：
    /// 面板里自己打的字（source == "entry"）没有出处；不知道来源 App 时也不读（读到的只会是当时碰巧在前台的任意窗口）
    public static func readsPage(source: String, app: String?) -> Bool {
        source != "entry" && !(app?.isEmpty ?? true)
    }

    /// 窗口标题 → 页面标题：折叠空白，去浏览器后缀；空，或者就是网址本身，都当没有。
    /// urls 是页面的原始网址和清理后的网址，用来判断「标题等于网址」。
    public static func cleanTitle(_ raw: String?, urls: [String?] = []) -> String? {
        guard let raw else { return nil }
        var t = raw.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        func strip(_ re: NSRegularExpression) {
            let r = NSRange(t.startIndex..., in: t)
            if let m = re.firstMatch(in: t, range: r), let range = Range(m.range, in: t) { t.removeSubrange(range) }
        }
        strip(suffixRegex)
        strip(morePagesRegex)
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !browserNames.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) else { return nil }
        if placeholderTitles.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) { return nil }
        let lower = t.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return nil }
        for u in urls.compactMap({ $0 }) {
            let bare = u.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
            if t == u || t == bare || t == bare.trimmingCharacters(in: CharacterSet(charactersIn: "/")) { return nil }
        }
        return t.count > titleLimit ? String(t.prefix(titleLimit)) + "…" : t
    }

    // MARK: 网址

    /// 通用跟踪参数（整个名字，不分大小写）
    static let trackerExact: Set<String> = [
        "scene", "click_id", "from", "spm", "chksm", "sessionid", "fbclid", "gclid", "dclid", "msclkid", "igshid", "yclid",
        "mc_cid", "mc_eid", "_hsenc", "_hsmi", "vd_source",
        // 卡 11 补：广告点击 id、谷歌 / 领英 / 营销邮件的跟踪参数
        "twclid", "ttclid", "wbraid", "gbraid", "_gl", "srsltid", "mkt_tok", "ref_src", "ref_url", "oly_anon_id", "oly_enc_id", "_openstat",
    ]
    /// 通用跟踪参数（前缀）
    static let trackerPrefixes = ["utm_", "share_", "spm_"]
    /// 只在某些站点上算跟踪参数的名字（在别的站点可能是正经参数，如 `ts` `t` `s` `si`）。键是域名后缀，名字一律小写。
    static let siteTrackers: [(host: String, names: Set<String>)] = [
        // 小红书分享链接：xsec_token 是分享者的会话令牌
        ("xiaohongshu.com", ["xsec_token", "xsec_source", "xhsshare", "appuid", "apptime", "share_id", "author_share", "shareredid",
                             "exsource", "share_from_user_hidden", "wechatwid", "wechatorigin"]),
        // B 站：spm_id_from / share_* 由通用前缀覆盖
        ("bilibili.com", ["bbid", "ts", "unique_k", "buvid", "up_id", "from_spmid", "plat_id", "timestamp", "seid", "from_source",
                          "msource", "is_story_h5", "launch_id", "live_from", "session_id"]),
        ("b23.tv", ["bbid", "ts", "unique_k", "buvid", "up_id", "plat_id", "timestamp"]),
        // 抖音网页分享：modal_id / sec_uid 是定位内容的，不动
        ("douyin.com", ["previous_page", "enter_from", "extra_params", "u_code", "did", "iid", "with_sec_did", "timestamp", "region",
                        "schema_type", "share_sign", "share_version", "ts", "tt_from", "from_ssr", "enter_method"]),
        ("iesdouyin.com", ["previous_page", "enter_from", "u_code", "did", "iid", "with_sec_did", "timestamp", "region", "schema_type",
                           "share_sign", "share_version", "ts", "tt_from"]),
        ("zhihu.com", ["share_code", "zhida_source", "zh_forcehybrid"]),
        ("weibo.com", ["wm", "sourcetype", "luicode", "lfid", "featurecode", "retcode", "jumpfrom"]),
        ("weibo.cn", ["wm", "sourcetype", "luicode", "lfid", "featurecode", "retcode", "jumpfrom"]),
        ("youtube.com", ["si", "feature", "pp"]),
        ("youtu.be", ["si", "feature"]),
        ("spotify.com", ["si", "context"]),
        ("instagram.com", ["igsh"]),
        ("x.com", ["s", "t"]),
        ("twitter.com", ["s", "t"]),
    ]
    /// 公众号长链 `mp.weixin.qq.com/s?__biz=…` 只留能定位文章的四个参数
    static let wechatKeep: Set<String> = ["__biz", "mid", "idx", "sn"]

    /// 只收 http(s)。去掉跟踪参数、账号口令和锚点里的文字片段；公众号短链去掉全部查询参数。
    /// keepTextFragment：用户自己「复制高亮链接」时 `#:~:text=` 是想要的（卡 11 复制链接走这里）；摘录正文已经带了原文，去掉。
    public static func cleanURL(_ raw: String?, keepTextFragment: Bool = false) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty, !raw.contains(where: \.isWhitespace),
              var c = URLComponents(string: raw), let scheme = c.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = c.host, !host.isEmpty else { return nil }
        c.user = nil
        c.password = nil
        let isWechat = host.lowercased() == "mp.weixin.qq.com"
        if isWechat {
            c.fragment = nil
            if c.path.hasPrefix("/s/") {
                c.percentEncodedQuery = nil
            } else {
                let kept = (c.percentEncodedQueryItems ?? []).filter { wechatKeep.contains($0.name) }
                c.percentEncodedQueryItems = kept.isEmpty ? nil : kept
            }
        } else {
            if !keepTextFragment, let f = c.fragment, f.hasPrefix(":~:") { c.fragment = nil }
            let site = siteTrackerNames(host: host.lowercased())
            let kept = (c.percentEncodedQueryItems ?? []).filter { !isTracker($0.name) && !site.contains($0.name.lowercased()) }
            c.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        }
        return c.string
    }

    static func siteTrackerNames(host: String) -> Set<String> {
        siteTrackers.reduce(into: Set<String>()) { acc, rule in
            if host == rule.host || host.hasSuffix("." + rule.host) { acc.formUnion(rule.names) }
        }
    }

    private static func isTracker(_ name: String) -> Bool {
        let n = name.lowercased()
        return trackerExact.contains(n) || trackerPrefixes.contains { n.hasPrefix($0) }
    }

    // MARK: 转义

    static func escapeHTML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    static func escapeAttr(_ s: String) -> String { escapeHTML(s).replacingOccurrences(of: "\"", with: "&quot;") }

    static func markdownEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
    }

    static func markdownURL(_ s: String) -> String {
        s.replacingOccurrences(of: " ", with: "%20").replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
    }
}
