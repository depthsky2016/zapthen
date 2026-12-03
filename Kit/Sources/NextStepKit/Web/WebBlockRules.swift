import Foundation
import WebKit

// 0.39.0（卡 39，W3 加固）：拦截广告和跟踪。纯声明式的内容规则（`WKContentRuleList`），不往页面里注入任何脚本。
// 范围：只拦「第三方」请求（页面自己的域名永远不拦，登录、验证码、支付一概不碰）；每个网站可以单独关，默认开。
//
// 来源与许可：域名取自 Peter Lowe 的广告与跟踪服务器清单（pgl.yoyo.org/adservers），2026-10-31 逐条核对过（本清单每一条都在那份清单里）。
// 那份清单没有正式的许可证文本，页面上写明可以自由合并、转载（"Feel free to combine this list with yours or lists from other sites"）；
// 所以这里只取「某个域名是广告 / 跟踪域名」这一事实，自行挑选、自行整理成下面这份小清单，不拷贝它的文件，也不依赖它运行（规则内置，不联网更新）。
// 故意不收：验证码（reCAPTCHA / hCaptcha / 极验）、登录与支付、通用 CDN、标签管理器（googletagmanager，会连带破坏正常功能）。

public enum WebBlockRules {
    public static let identifier = "dev.local.zapthen.webpanel.trackers.v1"

    /// 广告与跟踪域名（注册域；子域一并拦）
    public static let domains: [String] = [
        // 广告网络、竞价平台
        "doubleclick.net", "googlesyndication.com", "googleadservices.com", "googletagservices.com", "2mdn.net",
        "adnxs.com", "adsrvr.org", "advertising.com", "adtechus.com", "adform.net", "amazon-adsystem.com",
        "casalemedia.com", "contextweb.com", "indexww.com", "lijit.com", "openx.net", "rubiconproject.com", "sovrn.com",
        "smartadserver.com", "spotxchange.com", "yieldmo.com", "zedo.com", "bidswitch.net", "sharethrough.com", "teads.tv",
        // 重定向广告、内容推荐
        "criteo.com", "criteo.net", "taboola.com", "outbrain.com", "revcontent.com", "mgid.com", "media.net",
        // 数据与受众跟踪
        "google-analytics.com", "scorecardresearch.com", "quantserve.com", "moatads.com", "bluekai.com", "krxd.net",
        "demdex.net", "everesttech.net", "mathtag.com", "rlcdn.com", "tapad.com", "turn.com", "33across.com", "atdmt.com", "hotjar.com",
    ]

    /// 一条域名 → 一条规则：第三方请求命中就拦
    static func rule(for domain: String) -> [String: Any] {
        let escaped = domain.replacingOccurrences(of: ".", with: "\\.")
        return [
            "trigger": ["url-filter": "^https?://([^/:]+\\.)?" + escaped + "[:/]", "load-type": ["third-party"]],
            "action": ["type": "block"],
        ]
    }

    /// 编译用的 JSON 文本
    public static func json(domains: [String] = WebBlockRules.domains) -> String {
        let rules = domains.map(rule(for:))
        guard let d = try? JSONSerialization.data(withJSONObject: rules, options: [.sortedKeys]), let s = String(data: d, encoding: .utf8) else { return "[]" }
        return s
    }

    /// 用来在单测里判断「这个网址会不会被这条规则命中」的同款正则
    public static func matches(_ urlString: String, domain: String) -> Bool {
        let pattern = (rule(for: domain)["trigger"] as? [String: Any])?["url-filter"] as? String ?? ""
        return urlString.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

/// 把规则编译一次、之后复用。规则库放在系统给的默认位置（跟这个 App 的网页数据在一起）；单测传自己的临时目录
@MainActor
public final class WebBlockRuleCache {
    public static let shared = WebBlockRuleCache(store: nil)

    private let storeURL: URL?
    private var list: WKContentRuleList?
    private var compiling = false
    private var waiters: [(WKContentRuleList?) -> Void] = []
    /// 编译过几次（单测断言只编译一次）
    public private(set) var compileCount = 0

    public init(store: URL?) { self.storeURL = store }

    private var store: WKContentRuleListStore? {
        if let storeURL { return WKContentRuleListStore(url: storeURL) }
        return WKContentRuleListStore.default()
    }

    public var ready: WKContentRuleList? { list }

    /// 拿到规则；编译失败给 nil（那就不拦，不影响打开网页）
    public func get(_ done: @escaping (WKContentRuleList?) -> Void) {
        if let list { done(list); return }
        waiters.append(done)
        guard !compiling else { return }
        compiling = true
        compileCount += 1
        store?.compileContentRuleList(forIdentifier: WebBlockRules.identifier, encodedContentRuleList: WebBlockRules.json()) { [weak self] l, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.list = l
                self.compiling = false
                let ws = self.waiters; self.waiters = []
                for w in ws { w(l) }
            }
        }
    }
}
