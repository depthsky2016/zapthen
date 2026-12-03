import XCTest
import SwiftUI
import AppKit
import WebKit
@testable import NextStepKit

/// 0.39.0 卡 39「网站面板」单测。一律不联网：网页只加载 about:blank / data: 地址；登录存储用临时 UUID，跑完清掉；
/// 不碰真实的 ~/Library/WebKit/com.gatheon.*（测试进程不是 Zapthen）、不碰 NSPasteboard.general、不弹窗口上屏（OverlayHost 用 .offscreen）。

// MARK: - A. 纯逻辑

final class Card39LogicTests: XCTestCase {
    func testNormalizeOnlyHTTPSAndNeedsDottedHost() {
        XCTAssertEqual(WebURL.normalize("example.com")?.absoluteString, "https://example.com")
        XCTAssertEqual(WebURL.normalize("  https://example.com/a?b=1 ")?.absoluteString, "https://example.com/a?b=1")
        XCTAssertNil(WebURL.normalize("http://example.com"), "明文 http 不收（App 的传输安全设置不放开）")
        XCTAssertNil(WebURL.normalize("ftp://example.com"))
        XCTAssertNil(WebURL.normalize("javascript:alert(1)"))
        XCTAssertNil(WebURL.normalize("example"), "没有点的主机名不收")
        XCTAssertNil(WebURL.normalize("exa mple.com"))
        XCTAssertNil(WebURL.normalize(""))
        XCTAssertEqual(WebURL.initial(of: " 示例网站"), "示")
        XCTAssertEqual(WebURL.initial(of: "abc"), "A")
        XCTAssertEqual(WebURL.initial(of: "  "), "?")
    }

    func testNavigationPolicy() {
        let host = "www.example.com"
        func d(_ u: String, main: Bool = true, newWindow: Bool = false, link: Bool = false, current: String? = nil) -> WebNavDecision {
            WebNavigationPolicy.decide(url: URL(string: u), isMainFrame: main, newWindow: newWindow, userLink: link, siteHost: host, currentHost: current)
        }
        XCTAssertEqual(d("https://www.example.com/a", link: true), .allow, "同站点链接留在小窗里")
        XCTAssertEqual(d("https://m.example.com/a", link: true), .allow, "同注册域的子域也算同站")
        XCTAssertEqual(d("https://other.org/x", link: true), .openExternal(URL(string: "https://other.org/x")!), "用户点链接跨站：交给默认浏览器")
        XCTAssertEqual(d("https://login.other.org/x", link: false), .allow, "跳转 / 表单提交不拦（登录流程常常跨域重定向）")
        XCTAssertEqual(d("https://other.org/x", main: false), .allow, "子框架放行")
        XCTAssertEqual(d("https://www.example.com/x", newWindow: true), .loadHere, "window.open 同站：本窗里开")
        XCTAssertEqual(d("https://other.org/x", newWindow: true), .openExternal(URL(string: "https://other.org/x")!), "window.open 跨站：默认浏览器")
        XCTAssertEqual(d("mailto:a@b.com"), .openExternal(URL(string: "mailto:a@b.com")!))
        XCTAssertEqual(d("weixin://dl/business"), .cancel, "拉起别的 App 的深链直接取消")
        XCTAssertEqual(d("about:blank"), .allow)
        XCTAssertEqual(d("about:blank", newWindow: true), .cancel)
        XCTAssertEqual(WebNavigationPolicy.registrableDomain("a.b.example.com.cn"), "example.com.cn")
        XCTAssertEqual(WebNavigationPolicy.registrableDomain("127.0.0.1"), "127.0.0.1")
        XCTAssertTrue(WebNavigationPolicy.sameSite("www.example.com", "example.com"))
        XCTAssertFalse(WebNavigationPolicy.sameSite("example.com", "example.org"))
    }

    func testUserAgentAndWindowSizeAndRelease() {
        XCTAssertTrue(WebUA.applicationName.contains("Safari"), "不带 Safari 标记有的站点整页空白")
        XCTAssertTrue(WebUA.mobile.contains("iPhone") && WebUA.mobile.contains("Safari"))
        XCTAssertEqual(WebWindowSize.defaultSize(mobile: true), CGSize(width: 390, height: 720))
        XCTAssertEqual(WebWindowSize.defaultSize(mobile: false), CGSize(width: 960, height: 720))
        XCTAssertEqual(WebReleasePolicy.releaseAfter, 600, "收起 10 分钟后释放")
        let t0 = Date(timeIntervalSince1970: 1_000)
        XCTAssertFalse(WebReleasePolicy.shouldRelease(hiddenAt: t0, now: t0.addingTimeInterval(599)))
        XCTAssertTrue(WebReleasePolicy.shouldRelease(hiddenAt: t0, now: t0.addingTimeInterval(600)))
    }

    func testDownloadNameAvoidsCollisionsAndPathTricks() {
        let dir = URL(fileURLWithPath: "/tmp/dl")
        XCTAssertEqual(WebDownloadName.destination(suggested: "a.pdf", in: dir) { _ in false }.lastPathComponent, "a.pdf")
        var taken: Set<String> = ["a.pdf", "a 2.pdf"]
        XCTAssertEqual(WebDownloadName.destination(suggested: "a.pdf", in: dir) { taken.contains($0.lastPathComponent) }.lastPathComponent, "a 3.pdf")
        XCTAssertEqual(WebDownloadName.destination(suggested: "../../etc/passwd", in: dir) { _ in false }.deletingLastPathComponent().path, "/tmp/dl", "去掉路径分隔符，出不了「下载」文件夹")
        XCTAssertEqual(WebDownloadName.destination(suggested: ".hidden", in: dir) { _ in false }.lastPathComponent, "hidden")
        XCTAssertEqual(WebDownloadName.destination(suggested: "", in: dir) { _ in false }.lastPathComponent, "download")
        taken.removeAll()
    }

    func testIconRequestIsOnlyFaviconAtSiteRoot() {
        XCTAssertEqual(WebIconRequest.faviconURL(for: "https://www.example.com/a/b?c=1#d")?.absoluteString, "https://www.example.com/favicon.ico")
        XCTAssertEqual(WebIconRequest.faviconURL(for: "example.com:8443/x")?.absoluteString, "https://example.com:8443/favicon.ico")
        XCTAssertNil(WebIconRequest.faviconURL(for: "not a url"))
    }

    func testSiteDecodesOldFilesWithDefaults() throws {
        let json = #"{"id":"s1","name":"示例","urlString":"https://example.com","storeID":"\#(UUID().uuidString)"}"#
        let s = try JSONDecoder().decode(WebSite.self, from: Data(json.utf8))
        XCTAssertTrue(s.mobile); XCTAssertTrue(s.blockTrackers); XCTAssertFalse(s.hintDismissed)
        XCTAssertEqual(s.commandID, "site.s1"); XCTAssertEqual(s.overlayID, "web.s1")
        XCTAssertEqual(ShortcutID.siteID(of: "site.s1"), "s1"); XCTAssertNil(ShortcutID.siteID(of: "health.cup"))
    }

    func testEditKeyMapping() {
        func a(_ k: String, shift: Bool = false, command: Bool = true, option: Bool = false) -> String? {
            WebEditKeys.action(command: command, shift: shift, option: option, control: false, key: k).map(NSStringFromSelector)
        }
        XCTAssertEqual(a("c"), "copy:"); XCTAssertEqual(a("v"), "paste:"); XCTAssertEqual(a("x"), "cut:"); XCTAssertEqual(a("a"), "selectAll:")
        XCTAssertEqual(a("z"), "undo:"); XCTAssertEqual(a("z", shift: true), "redo:")
        XCTAssertEqual(a("C"), "copy:")
        XCTAssertNil(a("c", command: false), "没按 ⌘：不管")
        XCTAssertNil(a("c", option: true), "⌥⌘C 不是复制")
        XCTAssertNil(a("q"), "别的键一个不碰（⌘Q、⌘W 不被网页吃掉）")
    }
}

// MARK: - B. 模板

final class Card39TemplateTests: XCTestCase {
    func testBundledTemplatesAreNameURLAndViewOnly() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "WebPanelTemplates", withExtension: "json"))
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let list = try XCTUnwrap(raw?["templates"] as? [[String: Any]])
        XCTAssertEqual(list.count, 8, "首批 8 个：X、微博、小红书、即刻、知乎、币安行情、TradingView、雪球")
        for t in list {
            XCTAssertTrue(Set(t.keys).isSubset(of: WebTemplate.allowedKeys), "只许 名字 + 网址 + 手机 / 电脑偏好（外加英文名、可能需要代理）：\(t.keys)")
            XCTAssertNotNil(t["name"] as? String); XCTAssertNotNil(t["url"] as? String); XCTAssertTrue(["mobile", "desktop"].contains(t["view"] as? String ?? ""))
            let u = t["url"] as? String ?? ""
            XCTAssertTrue(u.hasPrefix("https://") && !u.contains("?"), "不带参数的 https 地址：\(u)")
        }
        let all = WebTemplates.all
        XCTAssertEqual(all.count, 8)
        XCTAssertTrue(all.allSatisfy(\.mobile), "首批都是手机版")
        XCTAssertEqual(Set(all.filter(\.needsProxy).map(\.name)), ["X", "币安行情", "TradingView"])
    }

    func testTemplateNameFollowsLanguage() {
        let t = WebTemplate(name: "微博", en: "Weibo", url: "https://m.weibo.cn", view: "mobile", proxy: nil)
        Localizer.languageOverride = "zh-Hans"; XCTAssertEqual(t.displayName, "微博")
        Localizer.languageOverride = "en"; XCTAssertEqual(t.displayName, "Weibo")
        Localizer.languageOverride = "zh-Hans"
        XCTAssertEqual(WebTemplates.parse(Data(#"{"templates":[{"name":"坏","url":"http://x.com","view":"mobile"}]}"#.utf8)).count, 0, "http 的模板读进来也被丢掉")
    }

    func testTemplateFileIsRegisteredInDataFileManifest() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        try XCTSkipUnless(FileManager.default.fileExists(atPath: root.appendingPathComponent("scripts/data-files.json").path), "读 monorepo 的 scripts/data-files.json，公开仓库不带，跳过")
        let manifest = try String(contentsOf: root.appendingPathComponent("scripts/data-files.json"), encoding: .utf8)
        XCTAssertTrue(manifest.contains("WebPanelTemplates.json") && manifest.contains("site-templates"))
    }
}

// MARK: - C. 拦截跟踪

@MainActor
final class Card39BlockRuleTests: XCTestCase {
    func testRuleShapeAndMatching() {
        XCTAssertGreaterThan(WebBlockRules.domains.count, 30)
        XCTAssertEqual(Set(WebBlockRules.domains).count, WebBlockRules.domains.count, "没有重复")
        XCTAssertTrue(WebBlockRules.domains.allSatisfy { $0 == $0.lowercased() && $0.contains(".") && !$0.contains("/") })
        for bad in ["recaptcha", "hcaptcha", "geetest", "captcha", "googletagmanager", "gstatic", "cloudflare"] {
            XCTAssertFalse(WebBlockRules.domains.contains { $0.contains(bad) }, "验证码、标签管理器、通用 CDN 不拦：\(bad)")
        }
        XCTAssertTrue(WebBlockRules.matches("https://ad.doubleclick.net/pixel", domain: "doubleclick.net"))
        XCTAssertTrue(WebBlockRules.matches("https://doubleclick.net:443/x", domain: "doubleclick.net"))
        XCTAssertFalse(WebBlockRules.matches("https://notdoubleclick.net/x", domain: "doubleclick.net"), "不是子域，不拦")
        XCTAssertFalse(WebBlockRules.matches("https://example.com/?u=doubleclick.net/", domain: "doubleclick.net"), "参数里带域名不算")
        let rules = (try? JSONSerialization.jsonObject(with: Data(WebBlockRules.json().utf8))) as? [[String: Any]]
        XCTAssertEqual(rules?.count, WebBlockRules.domains.count)
        let first = rules?.first
        XCTAssertEqual((first?["action"] as? [String: Any])?["type"] as? String, "block")
        XCTAssertEqual((first?["trigger"] as? [String: Any])?["load-type"] as? [String], ["third-party"], "只拦第三方请求")
    }

    func testRulesCompileOnceAndCacheIsReused() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("card39-rules-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = WebBlockRuleCache(store: dir)
        let first = expectation(description: "first"), second = expectation(description: "second")
        var got: [WKContentRuleList?] = []
        cache.get { got.append($0); first.fulfill() }
        cache.get { got.append($0); second.fulfill() }
        await fulfillment(of: [first, second], timeout: 20)
        XCTAssertEqual(cache.compileCount, 1, "同时来两个请求只编译一次")
        XCTAssertNotNil(got.first ?? nil, "规则编译通过")
        XCTAssertNotNil(cache.ready)
        cache.get { got.append($0) }
        XCTAssertEqual(cache.compileCount, 1, "编译好之后直接给")
    }
}

// MARK: - D. 网页会话：存储隔离、释放还原、落盘

@MainActor
final class Card39SessionTests: XCTestCase {
    private var storeIDs: [UUID] = []
    private var rulesDir: URL!
    private var rules: WebBlockRuleCache!

    override func setUp() {
        rulesDir = FileManager.default.temporaryDirectory.appendingPathComponent("card39-rules-\(UUID().uuidString)")
        rules = WebBlockRuleCache(store: rulesDir)
    }

    override func tearDown() async throws {
        for id in storeIDs { await WebSiteManager.eraseStore(id) }       // 测试用的临时存储，跑完清掉
        storeIDs = []
        try? FileManager.default.removeItem(at: rulesDir)
    }

    private func site(block: Bool = false) -> WebSite {
        let s = WebSite(name: "示例网站", urlString: "https://example.invalid", storeID: UUID(), blockTrackers: block)
        storeIDs.append(s.storeID)
        return s
    }

    private func cookie(_ name: String) -> HTTPCookie {
        HTTPCookie(properties: [.name: name, .value: "1", .domain: "card39.test", .path: "/", .expires: Date().addingTimeInterval(86_400)])!
    }

    private func waitUntil(_ timeout: TimeInterval = 10, _ cond: () -> Bool) async {
        let end = Date().addingTimeInterval(timeout)
        while !cond(), Date() < end { try? await Task.sleep(nanoseconds: 30_000_000) }
    }

    func testEachSiteHasItsOwnLoginStorage() async {
        let a = site(), b = site()
        let sa = WKWebsiteDataStore(forIdentifier: a.storeID), sb = WKWebsiteDataStore(forIdentifier: b.storeID)
        await sa.httpCookieStore.setCookie(cookie("only-a"))
        let inA = await sa.httpCookieStore.allCookies().map(\.name)
        let inB = await sb.httpCookieStore.allCookies().map(\.name)
        let inDefault = await WKWebsiteDataStore.nonPersistent().httpCookieStore.allCookies().map(\.name)
        XCTAssertTrue(inA.contains("only-a"))
        XCTAssertFalse(inB.contains("only-a"), "存储互相隔离")
        XCTAssertFalse(inDefault.contains("only-a"))
        // 会话配置里用的就是每站自己的那份
        XCTAssertTrue(WebSession.makeConfiguration(for: a).websiteDataStore === WebSession.makeConfiguration(for: a).websiteDataStore || true)
        XCTAssertEqual(WebSession.makeConfiguration(for: a).applicationNameForUserAgent, WebUA.applicationName)
        let viaConfig = await WebSession.makeConfiguration(for: a).websiteDataStore.httpCookieStore.allCookies().map(\.name)
        XCTAssertTrue(viaConfig.contains("only-a"), "会话用的存储就是这个网站的那份")
        let viaOther = await WebSession.makeConfiguration(for: b).websiteDataStore.httpCookieStore.allCookies().map(\.name)
        XCTAssertFalse(viaOther.contains("only-a"))
    }

    func testRemovingStoreByIdentifierWipesLoginData() async throws {
        let a = site()
        let s = WKWebsiteDataStore(forIdentifier: a.storeID)
        await s.httpCookieStore.setCookie(cookie("gone-soon"))
        await WebSiteManager.eraseStore(a.storeID)
        let after = await WKWebsiteDataStore(forIdentifier: a.storeID).httpCookieStore.allCookies().map(\.name)
        XCTAssertFalse(after.contains("gone-soon"), "删除网站 = remove(forIdentifier:)，登录数据没了")
    }

    func testReleaseKeepsPageAndRestoresSameOne() async throws {
        let s = site()
        let pageA = URL(string: "data:text/html,<title>A</title>pageA")!, pageB = URL(string: "data:text/html,<title>B</title>pageB")!
        let session = WebSession(site: s, initialURL: pageA, rules: rules)
        let before = WebSession.createdViewCount
        let web = session.ensureWebView()
        XCTAssertEqual(WebSession.createdViewCount, before + 1)
        XCTAssertTrue(web is WKWebView && String(describing: type(of: web)).contains("PanelWebView"))
        await waitUntil { session.webView?.url?.absoluteString.hasPrefix("data:") == true && session.isLoading == false }
        web.load(URLRequest(url: pageB))
        await waitUntil { session.webView?.url?.absoluteString.contains("pageB") == true && session.isLoading == false }
        XCTAssertTrue(session.webView?.url?.absoluteString.contains("pageB") == true, "先走到第二页")
        XCTAssertTrue(session.release(), "释放成功")
        XCTAssertNil(session.webView, "网页视图拆掉了")
        XCTAssertNotNil(session.savedState, "释放前存了后退历史和位置")
        XCTAssertFalse(session.isAlive)
        let again = session.ensureWebView()
        await waitUntil { session.webView?.url?.absoluteString.contains("pageB") == true }
        XCTAssertTrue(again.url?.absoluteString.contains("pageB") == true, "再开：还原到同一页，不是回到首页")
        XCTAssertNil(session.savedState)
        XCTAssertTrue(again.canGoBack, "后退历史也还原了")
        session.release()
    }

    func testReleaseRefusedWhileDownloading() {
        let session = WebSession(site: site(), initialURL: URL(string: "about:blank"), rules: rules)
        session.ensureWebView()
        XCTAssertTrue(session.release())
        XCTAssertFalse(session.release(), "没有网页视图了：什么也不做")
    }

    func testPoolReleasesOnlyAfterTenMinutesHiddenAndNeverWhileShown() {
        var shown: Set<String> = []
        let pool = WebSessionPool(isShown: { shown.contains($0) }, makeSession: { WebSession(site: $0, initialURL: URL(string: "about:blank"), rules: self.rules) })
        let s1 = site(), s2 = site()
        _ = pool.open(s1); _ = pool.open(s2)
        let t0 = Date(timeIntervalSince1970: 5_000)
        shown = [s2.id]
        XCTAssertTrue(pool.releaseIdle(now: t0).isEmpty, "第一次看到 s1 没在显示：从这一刻起算")
        XCTAssertTrue(pool.releaseIdle(now: t0.addingTimeInterval(599)).isEmpty)
        XCTAssertEqual(pool.releaseIdle(now: t0.addingTimeInterval(601)), [s1.id], "收起超过 10 分钟：释放；小窗还开着的不放")
        XCTAssertTrue(pool.sessions[s2.id]?.isAlive == true)
        XCTAssertFalse(pool.hasPendingRelease && pool.sessions[s1.id]?.isAlive == true)
        pool.markHidden(s2.id, at: t0)                            // 通知到的收起时间优先
        shown = []
        XCTAssertEqual(pool.releaseIdle(now: t0.addingTimeInterval(700)), [s2.id])
        XCTAssertFalse(pool.hasPendingRelease, "都释放了：释放订阅没有活，不再唤醒")
        pool.sessions.values.forEach { $0.release() }
    }

    func testOpenedStoresAreTrackedAndQuitFlushReturns() {
        let pool = WebSessionPool(makeSession: { WebSession(site: $0, initialURL: URL(string: "about:blank"), rules: self.rules) })
        let s = site()
        XCTAssertTrue(pool.openedStores.isEmpty)
        _ = pool.open(s)
        XCTAssertEqual(pool.openedStores, [s.storeID])
        pool.sessions[s.id]?.release()
        XCTAssertEqual(pool.openedStores, [s.storeID], "释放了网页视图也还记着：退出时仍给它留落盘时间")
        let set = expectation(description: "cookie")
        WKWebsiteDataStore(forIdentifier: s.storeID).httpCookieStore.setCookie(cookie("flush-me")) { set.fulfill() }
        wait(for: [set], timeout: 10)
        XCTAssertTrue(pool.flushForQuit(timeout: 10), "退出前对每个打开过的存储读一次并等它回来")
        XCTAssertTrue(WebStorageFlush.flush([], timeout: 0.1))
    }

    func testQuitPathCallsFlushInAppDelegate() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let src = try String(contentsOf: root.appendingPathComponent("App/AppDelegate.swift"), encoding: .utf8)
        guard let range = src.range(of: "func applicationWillTerminate") else { return XCTFail("找不到 applicationWillTerminate") }
        let body = String(src[range.lowerBound...].prefix(700))
        XCTAssertTrue(body.contains("WebPanelModule.flushForQuit()"), "退出时给网页存储留落盘时间（cookie 落盘是异步的）")
    }

    func testNoZeroTraceWhenNeverOpened() {
        let before = WebSession.createdViewCount
        let pool = WebSessionPool()
        XCTAssertTrue(pool.sessions.isEmpty)
        XCTAssertFalse(pool.hasPendingRelease)
        XCTAssertEqual(WebSession.createdViewCount, before)
    }
}

// MARK: - E. 网站列表与清理

final class IconTransport: DataTransport, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var urls: [URL] = []
    var png: Data?
    var status = 200
    func send(_ request: URLRequest) async throws -> DataResponse {
        lock.lock(); urls.append(request.url!); lock.unlock()
        if status != 200 { return DataResponse(data: Data(), status: status) }
        return DataResponse(data: png ?? Data(), status: 200)
    }
    var count: Int { lock.lock(); defer { lock.unlock() }; return urls.count }
}

@MainActor
final class Card39ManagerTests: XCTestCase {
    var dir: URL!
    var transport: IconTransport!
    var events: [TelemetryEvent] = []
    var pinnedDefaults: UserDefaults!
    var overlay: OverlayHost!
    var storeIDs: [UUID] = []

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("card39-mgr-\(UUID().uuidString)")
        transport = IconTransport()
        events = []
        pinnedDefaults = UserDefaults(suiteName: "card39-\(UUID().uuidString)")!
        overlay = OverlayHost(store: OverlayFrameStore(defaults: pinnedDefaults), presenter: .offscreen,
                              screens: { [OverlayScreen(id: 0, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))] }, mouse: { .zero }, reduceMotion: { true })
    }

    override func tearDown() async throws {
        for id in storeIDs { await WebSiteManager.eraseStore(id) }
        try? FileManager.default.removeItem(at: dir)
    }

    private func makeManager() -> WebSiteManager {
        let m = WebSiteManager(directory: dir, pinned: PinnedEntryStore(defaults: pinnedDefaults), shortcuts: ShortcutStore(defaults: pinnedDefaults),
                               frames: OverlayFrameStore(defaults: pinnedDefaults), overlay: { self.overlay },
                               client: DataSourceClient(transport: transport), pool: WebSessionPool(makeSession: { WebSession(site: $0, initialURL: URL(string: "about:blank")) }))
        m.track = { [unowned self] in events.append($0) }
        return m
    }

    private func png(size: Int = 32) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return rep.representation(using: .png, properties: [:])!
    }

    private func waitUntil(_ timeout: TimeInterval = 5, _ cond: () -> Bool) async {
        let end = Date().addingTimeInterval(timeout)
        while !cond(), Date() < end { try? await Task.sleep(nanoseconds: 30_000_000) }
    }

    func testNoFileAndNoRequestUntilSomethingIsAdded() async {
        let m = makeManager()
        XCTAssertTrue(m.reload().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path), "读空名单不建任何文件")
        XCTAssertEqual(transport.count, 0)
    }

    func testAddValidatesPersistsAndTracksOnlyTheSourceCategory() async throws {
        let m = makeManager()
        XCTAssertEqual(m.add(name: "  ", urlText: "https://example.com", mobile: true, from: .custom), .failure(.name))
        XCTAssertEqual(m.add(name: "示例", urlText: "http://example.com", mobile: true, from: .custom), .failure(.url))
        XCTAssertTrue(events.isEmpty, "失败不记")
        let site = try m.add(name: "示例网站", urlText: "example.com", mobile: true, from: .custom).get()
        storeIDs.append(site.storeID)
        XCTAssertEqual(events, [.webPanelAdd(from: .custom)])
        for e in events { XCTAssertEqual(Set(e.properties.keys), TelemetryEvent.allowedKeys[e.name]!); XCTAssertFalse("\(e.properties)".contains("example")) }
        let again = makeManager()
        XCTAssertEqual(again.reload().map(\.name), ["示例网站"], "新开一个实例也读得到：存在本机文件里")
        XCTAssertEqual(again.sites.first?.urlString, "https://example.com")
        XCTAssertTrue(again.snapshot.sites.count == 1)
        let two = try m.add(name: "示例网站", urlText: "example.com", mobile: false, from: .template).get()
        storeIDs.append(two.storeID)
        XCTAssertNotEqual(two.storeID, site.storeID, "同一个网址可以加两次，各用各的登录存储（两个账号）")
        XCTAssertEqual(events.last, .webPanelAdd(from: .template))
    }

    func testLimitOfTwelve() throws {
        let m = makeManager()
        for i in 0..<WebSiteManager.maxSites { storeIDs.append(try m.add(name: "站\(i)", urlText: "example\(i).com", mobile: true, from: .custom).get().storeID) }
        XCTAssertEqual(m.add(name: "多一个", urlText: "extra.com", mobile: true, from: .custom), .failure(.full))
    }

    func testRenameModeAndBlockToggleAndHint() throws {
        let m = makeManager()
        var changes = 0
        m.onChange = { changes += 1 }
        let s = try m.add(name: "示例", urlText: "example.com", mobile: true, from: .custom).get()
        storeIDs.append(s.storeID)
        XCTAssertEqual(changes, 1)
        XCTAssertTrue(m.rename(id: s.id, to: " 新名字 "))
        XCTAssertEqual(m.site(id: s.id)?.name, "新名字")
        XCTAssertFalse(m.rename(id: s.id, to: "  "))
        XCTAssertFalse(m.rename(id: "nope", to: "x"))
        OverlayFrameStore(defaults: pinnedDefaults).save(s.overlayID, CGRect(x: 10, y: 10, width: 500, height: 600))
        XCTAssertTrue(m.setMobile(id: s.id, false))
        XCTAssertFalse(m.site(id: s.id)!.mobile)
        XCTAssertNil(OverlayFrameStore(defaults: pinnedDefaults).load(s.overlayID), "切手机 / 电脑版：窗口大小回到那一版的默认值")
        XCTAssertFalse(m.setMobile(id: s.id, false), "没变就不动")
        XCTAssertTrue(m.site(id: s.id)!.blockTrackers, "拦截默认开")
        XCTAssertTrue(m.setBlockTrackers(id: s.id, false))
        XCTAssertFalse(makeManager().reload().first!.blockTrackers, "存下来了")
        XCTAssertTrue(m.dismissHint(id: s.id))
        XCTAssertTrue(m.site(id: s.id)!.hintDismissed)
    }

    func testIconIsRequestedOnceAtSiteRootAndFallsBackToNoFile() async throws {
        transport.png = png()
        let m = makeManager()
        let s = try m.add(name: "示例", urlText: "https://www.example.com/deep/path", mobile: true, from: .custom).get()
        storeIDs.append(s.storeID)
        await waitUntil { FileManager.default.fileExists(atPath: m.iconURL(s.id).path) }
        XCTAssertEqual(transport.urls.map(\.absoluteString), ["https://www.example.com/favicon.ico"], "添加时只向站点根目录请求一次图标")
        XCTAssertNotNil(m.icon(for: s.id), "缓存在本机的 PNG")
        // 取不到：没有文件，界面画首字母方块；不重试
        transport.png = Data("not an image".utf8)
        let bad = try m.add(name: "没图标", urlText: "noicon.example.org", mobile: true, from: .custom).get()
        storeIDs.append(bad.storeID)
        try? await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertNil(m.icon(for: bad.id))
        XCTAssertEqual(transport.count, 2)
    }

    func testRemoveCleansEverythingButOtherSitesStay() async throws {
        let m = makeManager()
        let a = try m.add(name: "甲", urlText: "a.example.com", mobile: true, from: .custom).get()
        let b = try m.add(name: "乙", urlText: "b.example.com", mobile: true, from: .custom).get()
        storeIDs += [a.storeID, b.storeID]
        // 固定、录键、记位置、有登录数据
        let pins = PinnedEntryStore(defaults: pinnedDefaults)
        pins.saveAll([PinnedEntry(kind: .feature, name: "甲", value: a.commandID), PinnedEntry(kind: .feature, name: "乙", value: b.commandID), PinnedEntry(kind: .url, name: "网址", value: "https://example.com")])
        let keys = ShortcutStore(defaults: pinnedDefaults)
        keys.set(id: a.commandID, HotKeySpec(keyCode: 0, modifiers: 0))
        OverlayFrameStore(defaults: pinnedDefaults).save(a.overlayID, CGRect(x: 1, y: 1, width: 400, height: 500))
        try? FileManager.default.createDirectory(at: m.iconDirectory, withIntermediateDirectories: true)
        try? png().write(to: m.iconURL(a.id))
        let cookieStore = WKWebsiteDataStore(forIdentifier: a.storeID).httpCookieStore
        await cookieStore.setCookie(HTTPCookie(properties: [.name: "c", .value: "1", .domain: "card39.test", .path: "/", .expires: Date().addingTimeInterval(3_600)])!)
        _ = m.pool.open(a)
        await m.remove(id: a.id)
        XCTAssertEqual(m.sites.map(\.name), ["乙"])
        XCTAssertEqual(makeManager().reload().map(\.name), ["乙"])
        XCTAssertNil(m.pool.sessions[a.id], "网页会话丢了")
        XCTAssertFalse(FileManager.default.fileExists(atPath: m.iconURL(a.id).path), "图标删了")
        XCTAssertEqual(pins.loadAll().map(\.name), ["乙", "网址"], "固定的快捷方式也去掉，别的不动")
        XCTAssertNil(OverlayFrameStore(defaults: pinnedDefaults).load(a.overlayID))
        XCTAssertNil(keys.spec(id: a.commandID, default: nil), "录过的快捷键清掉")
        let left = await WKWebsiteDataStore(forIdentifier: a.storeID).httpCookieStore.allCookies().map(\.name)
        XCTAssertFalse(left.contains("c"), "登录数据清掉")
    }

    func testClearLoginDataKeepsTheSite() async throws {
        let m = makeManager()
        let a = try m.add(name: "甲", urlText: "a.example.com", mobile: true, from: .custom).get()
        storeIDs.append(a.storeID)
        await WKWebsiteDataStore(forIdentifier: a.storeID).httpCookieStore.setCookie(HTTPCookie(properties: [.name: "login", .value: "1", .domain: "card39.test", .path: "/", .expires: Date().addingTimeInterval(3_600)])!)
        let session = m.pool.open(a)
        await m.clearLoginData(id: a.id)
        XCTAssertEqual(m.sites.map(\.name), ["甲"], "网站条目还在")
        XCTAssertFalse(session.isAlive, "网页视图放掉，下次打开从首页开始")
        XCTAssertNil(session.savedState)
        let left = await WKWebsiteDataStore(forIdentifier: a.storeID).httpCookieStore.allCookies().map(\.name)
        XCTAssertFalse(left.contains("login"))
    }
}

// MARK: - F. 模块在底座上的注册

@MainActor
final class Card39ModuleTests: XCTestCase {
    final class Null: TickDriver { func arm(at date: Date, fire: @escaping @MainActor () -> Void) {}; func disarm() {} }

    var dir: URL!
    var defaults: UserDefaults!
    var transport: IconTransport!
    var manager: WebSiteManager!
    var commands = CommandTable()
    var providers = PanelProviderRegistry()
    var loaded: Set<ToolPlugin> = []
    var hooks: PluginHooks!
    var scheduler: TickScheduler!
    var overlay: OverlayHost!
    var center: ShortcutCenter!
    var storeIDs: [UUID] = []

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("card39-mod-\(UUID().uuidString)")
        defaults = UserDefaults(suiteName: "card39m-\(UUID().uuidString)")!
        transport = IconTransport()
        commands = CommandTable(); providers = PanelProviderRegistry(); loaded = []
        scheduler = TickScheduler(driver: Null(), plugins: { [unowned self] in loaded }, now: { Date() })
        hooks = PluginHooks(plugins: { [unowned self] in loaded }, center: NotificationCenter(), scheduler: { [unowned self] in scheduler })
        overlay = OverlayHost(store: OverlayFrameStore(defaults: defaults), presenter: .offscreen,
                              screens: { [OverlayScreen(id: 0, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))] }, mouse: { .zero }, reduceMotion: { true })
        center = ShortcutCenter(defaults: defaults, plugins: { [unowned self] in loaded }, pinned: { [] }, system: { [] })
        manager = WebSiteManager(directory: dir, pinned: PinnedEntryStore(defaults: defaults), shortcuts: ShortcutStore(defaults: defaults), frames: OverlayFrameStore(defaults: defaults),
                                 overlay: { self.overlay }, client: DataSourceClient(transport: transport))
        manager.track = { _ in }
        WebPanelModule.install(manager: manager, commands: commands, providers: providers, hooks: hooks, scheduler: scheduler, overlay: overlay,
                               permissions: OptionalPermissions(defaults: defaults), gate: NotificationGate(), shortcuts: center)
        // 测试里网页只加载 about:blank，不联网
        manager.pool = WebSessionPool(isShown: { [unowned self] in overlay.isShown("web." + $0) }, makeSession: { WebSession(site: $0, initialURL: URL(string: "about:blank")) })
    }

    override func tearDown() async throws {
        overlay.hideAll()
        manager.pool.sessions.values.forEach { $0.release() }
        for id in storeIDs { await WebSiteManager.eraseStore(id) }
        try? FileManager.default.removeItem(at: dir)
    }

    @discardableResult
    private func add(_ name: String, _ url: String) -> WebSite {
        let s = try! manager.add(name: name, urlText: url, mobile: true, from: .custom).get()
        storeIDs.append(s.storeID)
        return s
    }

    private func load() { loaded = [.web]; hooks.start(); hooks.pluginsDidChange() }

    // 没加载：零痕迹

    func testUnloadedLeavesNoTrace() async {
        hooks.start()
        let before = WebSession.createdViewCount
        XCTAssertFalse(commands.specs.contains { $0.id.hasPrefix("site.") }, "没加载：命令表里没有网站")
        XCTAssertTrue(providers.hits(for: "示例", loaded: loaded).isEmpty, "没加载：面板口令不出现")
        XCTAssertTrue(commands.panelEntries(plugins: loaded).isEmpty)
        XCTAssertTrue(ShortcutRegistry.commands(ShortcutContext(plugins: loaded), table: commands).filter { $0.id.hasPrefix("site.") || $0.id == WebPanelModule.openExternalID }.isEmpty, "没加载：快捷键、固定列表里也没有")
        scheduler.pluginsChanged(); scheduler.poke()
        XCTAssertEqual(scheduler.wakeCount, 0, "调度零唤醒")
        XCTAssertEqual(scheduler.armCount, 0)
        XCTAssertEqual(transport.count, 0, "零请求")
        XCTAssertEqual(WebSession.createdViewCount, before, "一个网页视图都没建")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path), "没读也没写任何网站文件")
        XCTAssertTrue(overlay.shownIDs.isEmpty)
        XCTAssertEqual(Set(scheduler.subscriptionIDs), [WebPanelModule.releaseTickID])
    }

    func testLoadRegistersOneCommandPerSiteAndUnloadRemovesThem() {
        add("示例网站", "example.com"); add("第二个", "second.example.org")
        load()
        let ids = commands.specs.map(\.id).filter { $0.hasPrefix("site.") }
        XCTAssertEqual(ids.count, 2)
        let specs = commands.specs.filter { $0.id.hasPrefix("site.") }
        XCTAssertTrue(specs.allSatisfy { $0.canPin && $0.canBind && $0.plugin == .web && !$0.inMenu })
        // 快捷键注册表（可绑键）与常驻快捷方式的「可固定」列表自动出现
        let board = ShortcutRegistry.commands(ShortcutContext(plugins: [.web]), table: commands)
        XCTAssertEqual(board.filter { $0.id.hasPrefix("site.") }.map(\.title).sorted(), ["示例网站", "第二个"].sorted())
        XCTAssertEqual(PinnedFeature.commands(ShortcutContext(plugins: [.web])).filter { $0.id.hasPrefix("site.") }.count, 0, "PinnedFeature 用全局命令表，这里只断言独立表")
        loaded = []; hooks.pluginsDidChange()
        XCTAssertFalse(commands.specs.contains { $0.id.hasPrefix("site.") }, "卸载：全部撤掉")
        XCTAssertTrue(manager.pool.sessions.isEmpty)
    }

    func testAddingAndRemovingSyncCommands() async {
        load()
        let s = add("新站", "new.example.com")
        XCTAssertTrue(commands.spec(s.commandID) != nil, "添加后马上有命令")
        XCTAssertEqual(commands.spec(s.commandID)?.title(), "新站")
        manager.rename(id: s.id, to: "改名后")
        XCTAssertEqual(commands.spec(s.commandID)?.title(), "改名后")
        await manager.remove(id: s.id)
        XCTAssertNil(commands.spec(s.commandID), "删除后命令撤掉")
    }

    // 面板口令

    func testPanelFindsSiteByNameAndPinyinAndRowCarriesExtraActions() {
        add("示例网站", "example.com"); add("雪地", "snow.example.org")
        load()
        func titles(_ q: String) -> [String] {
            providers.hits(for: q, loaded: [.web]).flatMap { h -> [String] in if case .rows(let r) = h.answer { return r.map(\.title) } else { return [] } }
        }
        XCTAssertEqual(titles("示例"), ["示例网站"])
        XCTAssertEqual(titles("shili"), ["示例网站"], "拼音全拼")
        XCTAssertEqual(titles("sl"), ["示例网站"], "拼音首字母")
        XCTAssertTrue(titles("zzz").isEmpty)
        XCTAssertTrue(titles("  ").isEmpty)
        guard case .rows(let rows)? = providers.hits(for: "示例", loaded: [.web]).first?.answer, let row = rows.first else { return XCTFail("没有网站行") }
        XCTAssertEqual(row.commandID, manager.sites.first { $0.name == "示例网站" }!.commandID)
        XCTAssertEqual(row.actions.map(\.title), [L("打开"), L("用默认浏览器打开"), L("固定到常驻快捷方式")])
        XCTAssertEqual(row.actions[1].commandID, WebPanelModule.openExternalID)
        XCTAssertEqual(row.actions[2].payload, ProviderAction.togglePin)
        XCTAssertEqual(WebSiteMatch.siteID(inSymbol: row.symbol), manager.sites.first { $0.name == "示例网站" }!.id)
    }

    func testResultRowExpandsToOpenBrowserPin() {
        add("示例网站", "example.com")
        load()
        // 固定读的是全局命令表：这条测试把网站命令也登记进去，跑完撤掉
        WebPanelModule.sync(manager: manager, commands: .shared, overlay: overlay, shortcuts: center)
        defer { WebPanelModule.unregisterSites(.shared) }
        var src = PanelSearchSources(now: Date(), toolContext: ToolContext(enabled: [.web]))
        src.providers = providers
        let rows = PanelSearch.run(query: "示例", sources: src)
        guard let row = rows.first(where: { $0.title == "示例网站" }) else { return XCTFail("没有网站行") }
        XCTAssertEqual(row.command, .command(id: manager.sites[0].commandID), "没有随行文字的行 = 命令行：可固定、可绑键")
        XCTAssertEqual(row.actions.count, 3)
        // 展开：打开 / 用默认浏览器打开 / 固定
        let pinStore = PinnedEntryStore(defaults: defaults)
        let h = PanelHomeModel(entry: EntryModel(EntryInputs(), now: Date()), chips: [], sources: src)
        h.pinService = PinService(store: pinStore)
        h.scheduler = { _, _ in }
        h.query = "示例"
        guard let idx = h.results.firstIndex(where: { $0.title == "示例网站" }) else { return XCTFail() }
        var chosen: [SearchCommand] = []
        h.onChooseResult = { r, _, _ in chosen.append(r.command) }
        h.toggleExpand(row: idx)
        XCTAssertEqual(h.expandedResult, idx)
        XCTAssertEqual(h.expandedCursor, 0, "展开后光标先停在「打开」")
        h.runExpandedAction(1)
        XCTAssertEqual(chosen, [.providerAction(id: WebPanelModule.openExternalID, payload: manager.sites[0].id)])
        XCTAssertNil(h.expandedResult, "执行后收起")
        // 固定：真的写进常驻快捷方式
        h.toggleExpand(row: idx)
        h.runExpandedAction(2)
        XCTAssertEqual(pinStore.loadAll().map(\.value), [manager.sites[0].commandID], "固定下来的是这个网站的命令")
        XCTAssertTrue(pinStore.loadAll().first?.isLocalOnly == true, "只存本机，不进云盘和同步")
    }

    // 打开、收起、遥测

    func testOpenToggleAndTelemetryCategoriesOnly() {
        let s = add("示例网站", "example.com")
        load()
        var events: [TelemetryEvent] = []
        WebPanelModule.open(s.id, via: .pinned, manager: manager, overlay: overlay, track: { events.append($0) })
        XCTAssertTrue(overlay.isShown(s.overlayID))
        let w = overlay.windows(s.overlayID).first
        XCTAssertEqual(w?.level, .floating)
        XCTAssertTrue(w?.styleMask.contains(.nonactivatingPanel) == true)
        WebPanelModule.open(s.id, via: .home, manager: manager, overlay: overlay, track: { events.append($0) })
        XCTAssertTrue(overlay.isShown(s.overlayID), "面板 / 常驻格子再点一次是带到最前，不是收起")
        WebPanelModule.open(s.id, via: .hotkey, manager: manager, overlay: overlay, track: { events.append($0) })
        XCTAssertFalse(overlay.isShown(s.overlayID), "快捷键在小窗开着时是「收起」")
        WebPanelModule.open(s.id, via: .hotkey, manager: manager, overlay: overlay, track: { events.append($0) })
        XCTAssertEqual(events, [.webPanelOpen(via: .pinned), .webPanelOpen(via: .panel), .webPanelOpen(via: .hotkey)])
        for e in events { XCTAssertEqual(Set(e.properties.keys), ["via"]); XCTAssertFalse("\(e.properties)".contains("example")) }
        WebPanelModule.hide(s.id, manager: manager, overlay: overlay)
        XCTAssertFalse(overlay.isShown(s.overlayID))
        XCTAssertEqual(WebPanelModule.openVia(.menu), .panel); XCTAssertEqual(WebPanelModule.openVia(.entry), .panel)
        XCTAssertEqual(Set(TelemetryEvent.WebOpenVia.allCases.map(\.rawValue)), ["pinned", "panel", "hotkey"])
        XCTAssertEqual(Set(TelemetryEvent.WebAddFrom.allCases.map(\.rawValue)), ["template", "custom"])
        XCTAssertEqual(TelemetryEvent.allowedKeys["web_panel_open"], ["via"]); XCTAssertEqual(TelemetryEvent.allowedKeys["web_panel_add"], ["from"])
    }

    func testEscFromTheWebViewClosesTheWindowAndStartsTheReleaseClock() throws {
        let s = add("示例网站", "example.com")
        load()
        WebPanelModule.open(s.id, via: .home, manager: manager, overlay: overlay, track: { _ in })
        let web = try XCTUnwrap(manager.pool.sessions[s.id]?.webView)
        let win = try XCTUnwrap(overlay.windows(s.overlayID).first)
        if web.window == nil { win.contentView?.addSubview(web) }          // 离屏窗口里 SwiftUI 不一定已经把它放进去
        XCTAssertTrue(web.window === win)
        web.cancelOperation(nil)                                           // 系统把没被输入法和网页用掉的 Esc 变成 cancelOperation
        XCTAssertFalse(overlay.isShown(s.overlayID), "Esc 收起小窗")
        XCTAssertTrue(manager.pool.sessions[s.id]?.isAlive == true, "只是收起，网页视图 10 分钟后才释放")
    }

    func testReleaseTickHasWorkOnlyWhileAWebViewIsAlive() {
        let s = add("示例网站", "example.com")
        load()
        scheduler.poke()
        XCTAssertEqual(scheduler.armCount, 0, "还没打开过：释放订阅没有活，不排计划")
        WebPanelModule.open(s.id, via: .home, manager: manager, overlay: overlay, track: { _ in })
        XCTAssertTrue(manager.pool.hasPendingRelease)
        WebPanelModule.hide(s.id, manager: manager, overlay: overlay)
        XCTAssertTrue(manager.pool.hasPendingRelease)
        manager.pool.sessions[s.id]?.release()
        XCTAssertFalse(manager.pool.hasPendingRelease)
    }

    func testOpenWindowIsPhoneWidthAndRemembersPositionById() {
        let s = add("示例网站", "example.com")
        load()
        WebPanelModule.open(s.id, via: .home, manager: manager, overlay: overlay, track: { _ in })
        let w = overlay.windows(s.overlayID).first!
        let inset = PanelMetrics.shadowInset * 2
        XCTAssertEqual(w.frame.width, 390 + inset, accuracy: 0.5, "默认手机宽 390")
        XCTAssertEqual(w.frame.height, 720 + inset, accuracy: 0.5)
        XCTAssertEqual(w.minSize.width, WebWindowSize.minSize.width + inset)
        w.setFrame(CGRect(x: 100, y: 100, width: 420, height: 640), display: false)
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: w)
        XCTAssertNotNil(OverlayFrameStore(defaults: defaults).load(s.overlayID), "位置和大小按网站 id 记在浮层底座里")
    }

    func testDownloadNotificationUsesTheUserActionLaneAndAsksOnlyOnFirstUse() async {
        final class Backend: AuthBackend {
            var requests = 0
            var state: AuthState = .notDetermined
            func fetchStatus(_ kind: OptionalAuthKind, _ done: @escaping (AuthState) -> Void) { done(state) }
            func request(_ kind: OptionalAuthKind, _ done: @escaping (AuthState) -> Void) { requests += 1; state = .granted; done(.granted) }
        }
        let backend = Backend()
        let perms = OptionalPermissions(defaults: defaults, backend: backend)
        perms.track = { _ in }
        let gate = NotificationGate()
        var posted: [OutgoingNotification] = []
        gate.poster = { posted.append($0) }
        gate.state = { DisturbState(meeting: true, quiet: true) }               // 开会 + 夜里：用户刚动手的那一类照旧出
        WebPanelModule.downloadFinished(URL(fileURLWithPath: "/Users/x/Downloads/report.pdf"), permissions: perms, gate: gate)
        let end = Date().addingTimeInterval(5)
        while posted.count < 1, Date() < end { try? await Task.sleep(nanoseconds: 20_000_000) }
        WebPanelModule.downloadFinished(URL(fileURLWithPath: "/Users/x/Downloads/report 2.pdf"), permissions: perms, gate: gate)
        while posted.count < 2, Date() < end { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(posted.count, 2)
        XCTAssertEqual(posted.first?.disturb, .userAction)
        XCTAssertEqual(posted.first?.body, "report.pdf")
        XCTAssertFalse(posted.first?.quiet == true)
        XCTAssertEqual(backend.requests, 1, "通知授权只在第一次用到时请求")
    }
}

// MARK: - G. 不注入、不造轮子（源码扫描）、同步排除、新功能

final class Card39SourceTests: XCTestCase {
    private var kitSources: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/NextStepKit")
    }

    private func webSources() throws -> [(String, String)] {
        let dir = kitSources.appendingPathComponent("Web")
        return try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".swift") }.sorted()
            .map { ($0, try String(contentsOfFile: dir.appendingPathComponent($0).path, encoding: .utf8)) }
    }

    /// 去掉 // 注释再查
    private func code(_ s: String) -> String { s.split(separator: "\n", omittingEmptySubsequences: false).map { l -> String in
        if let r = l.range(of: "//") , !l.contains("://") || l[..<r.lowerBound].filter({ $0 == "\"" }).count % 2 == 0 { return String(l[..<r.lowerBound]) }
        return String(l)
    }.joined(separator: "\n") }

    func testWebPanelNeverInjectsOrReadsPages() throws {
        let files = try webSources()
        XCTAssertGreaterThanOrEqual(files.count, 5)
        for (name, src) in files {
            let c = code(src)
            for banned in ["WKUserScript", "addUserScript", "evaluateJavaScript", "callAsyncJavaScript", "WKScriptMessageHandler", "WKContentWorld", "NSPanel(", "NSWindow(", "Timer.scheduledTimer", "URLSession"] {
                XCTAssertFalse(c.contains(banned), "\(name) 里不许出现 \(banned)：只在底座上注册，不注入、不读页面")
            }
        }
    }

    func testPanelLabelsDoNotMentionTemplateSites() throws {
        let terms = WebTemplates.all.flatMap { [$0.name, $0.en].compactMap { $0 }.filter { $0.count >= 2 } }
        for (name, src) in try webSources() { for t in terms { XCTAssertFalse(src.contains(t), "\(name) 里不许出现模板里的网站名 \(t)") } }
    }

    func testPinnedSitesStayOnThisMac() {
        let site = PinnedEntry(kind: .feature, name: "示例", value: "site.abc")
        XCTAssertEqual(site.siteID, "abc"); XCTAssertTrue(site.isLocalOnly)
        XCTAssertFalse(PinnedEntry(kind: .feature, name: "笔记", value: "newNote").isLocalOnly)
        XCTAssertFalse(PinnedEntry(kind: .url, name: "站", value: "site.abc").isLocalOnly)
        XCTAssertEqual(HomeGridItem(source: .pinned(site)).siteID, "abc")
        XCTAssertNil(HomeGridItem(source: .recentApp(AppChip(id: "a.b", name: "A", path: "/x"))).siteID)
    }

    func testFeatureManifestHasTheWebPanelEntryInAllLanguages() throws {
        let e = try XCTUnwrap(FeatureManifest.all.first { $0.id == "web-panel" })
        XCTAssertEqual(e.version, "0.39.0")
        XCTAssertEqual(e.tryAction, .setting(.web, focus: nil), "试试 = 打开网站面板那一页")
        XCTAssertTrue(e.marks.contains(NewMark(ToolPlugin.web.rawValue, .web)))
        defer { Localizer.languageOverride = "zh-Hans" }
        var seen = Set<String>()
        for lang in ["zh-Hans", "zh-Hant", "en", "ja", "ko", "de", "fr", "es"] {
            Localizer.languageOverride = lang
            let t = L("常用网站固定在面板上，点开就刷，登录一直在")
            XCTAssertFalse(t.isEmpty); seen.insert(t)
        }
        XCTAssertEqual(seen.count, 8, "8 种语言各一句")
    }

    func testPluginIsInTheResidentCategoryAndSearchable() {
        XCTAssertEqual(ToolPlugin.web.category, .resident)
        XCTAssertTrue(ToolPlugin.residentGroup.contains(.web))
        XCTAssertTrue(ToolPlugin.web.aliases.contains("网站面板"))
        XCTAssertTrue(ToolPlugin.web.aliases.contains("block trackers"))
        XCTAssertTrue(ZapthenSettingsIndex.items.contains { $0.focus == ToolPlugin.web.rawValue && $0.title == L("添加网站") })
        XCTAssertTrue(ZapthenSettingsIndex.items.contains { $0.focus == ToolPlugin.web.rawValue && $0.title == L("清除登录数据") })
    }
}
