import XCTest
@testable import NextStepKit

/// 卡 16（0.16.1）：浏览器兼容——识别、内核、辅助功能策略、地址兜底、诊断日志。
final class BrowserCompatTests: XCTestCase {
    // MARK: 内核

    func testEngineChromiumByKnownFrameworkNames() {
        for fw in ["Electron Framework.framework", "Google Chrome Framework.framework", "Microsoft Edge Framework.framework", "Chromium Framework.framework"] {
            XCTAssertEqual(BrowserIdentity.engine(bundleID: "x.y", probe: BundleProbe(frameworkNames: [fw, "Sparkle.framework"])), .chromium, fw)
        }
    }

    func testEngineChromiumByRuntimeMarkerForRenamedFramework() {
        // Tabbit / 星愿 / 360 这类 Chromium 套壳：框架叫「<产品名> Framework.framework」，由 App 层核对运行库后给出
        let probe = BundleProbe(frameworkNames: ["Tabbit Framework.framework"], chromiumRuntimeFrameworks: ["Tabbit Framework.framework"], executableName: "Tabbit")
        XCTAssertEqual(BrowserIdentity.engine(bundleID: "com.tabbit-ai.Tabbit", probe: probe), .chromium)
        // 名字像但里面没有运行库：不算
        XCTAssertEqual(BrowserIdentity.engine(bundleID: "x.y", probe: BundleProbe(frameworkNames: ["Foo Framework.framework"])), .other)
    }

    func testEngineChromiumPWAShell() {
        XCTAssertEqual(BrowserIdentity.engine(bundleID: "com.google.Chrome.app.abcdef", probe: BundleProbe()), .chromium)
        XCTAssertEqual(BrowserIdentity.engine(bundleID: "com.microsoft.edgemac.app.xyz", probe: BundleProbe()), .chromium)
    }

    func testEngineGecko() {
        XCTAssertEqual(BrowserIdentity.engine(bundleID: "org.mozilla.firefox", probe: BundleProbe()), .gecko)
        XCTAssertEqual(BrowserIdentity.engine(bundleID: "org.torproject.torbrowser", probe: BundleProbe(frameworkNames: ["ChannelPrefs.framework", "libgkcodecs.dylib"], executableName: "firefox")), .gecko)
        XCTAssertEqual(BrowserIdentity.engine(bundleID: "net.waterfox.waterfox", probe: BundleProbe(frameworkNames: ["ChannelPrefs.framework"])), .gecko)
    }

    func testEngineWebKit() {
        XCTAssertEqual(BrowserIdentity.engine(bundleID: "com.apple.Safari", probe: BundleProbe()), .webkit)
        XCTAssertEqual(BrowserIdentity.engine(bundleID: "com.kagi.kagimacOS", probe: BundleProbe(frameworkNames: ["WebKit.framework", "WebCore.framework"])), .webkit)
        XCTAssertEqual(BrowserIdentity.engine(bundleID: "com.duckduckgo.macos.browser", probe: BundleProbe(frameworkNames: ["GRDB.framework"])), .webkit)
    }

    func testEngineOther() {
        XCTAssertEqual(BrowserIdentity.engine(bundleID: "com.googlecode.iterm2", probe: BundleProbe(frameworkNames: ["Sparkle.framework"])), .other)
        XCTAssertEqual(BrowserIdentity.engine(bundleID: nil, probe: BundleProbe()), .other)
    }

    // MARK: 识别器

    func testRegistryUnionOfNamesAndHttpHandlers() {
        let probes: [String: BundleProbe] = [
            "com.tabbit-ai.Tabbit": BundleProbe(frameworkNames: ["Tabbit Framework.framework"], chromiumRuntimeFrameworks: ["Tabbit Framework.framework"]),
            "new.chromium.browser": BundleProbe(frameworkNames: ["Foo Framework.framework"], chromiumRuntimeFrameworks: ["Foo Framework.framework"]),
            "com.googlecode.iterm2": BundleProbe(frameworkNames: ["Sparkle.framework"]),
            "com.microsoft.VSCode": BundleProbe(frameworkNames: ["Electron Framework.framework"]),
        ]
        let r = BrowserRegistry(httpHandlers: { ["new.chromium.browser", "com.googlecode.iterm2"] }, probe: { probes[$0] })
        XCTAssertTrue(r.isBrowser("com.apple.Safari"), "名单里的浏览器")
        XCTAssertTrue(r.isBrowser("com.tabbit-ai.Tabbit"), "新增进名单的浏览器，不依赖 http 处理程序")
        XCTAssertTrue(r.isBrowser("new.chromium.browser"), "没进名单、但登记了 http 且是 Chromium 内核")
        XCTAssertFalse(r.isBrowser("com.googlecode.iterm2"), "登记了 http 但认不出内核（终端）")
        XCTAssertFalse(r.isBrowser("com.microsoft.VSCode"), "Electron 内核但没登记 http")
        XCTAssertFalse(r.isBrowser(nil))
        XCTAssertEqual(r.engine(of: "com.microsoft.VSCode"), .chromium)
    }

    func testRegistryCachesEngineAndHandlersWithTTL() {
        var probeCalls = 0, handlerCalls = 0
        var clock = Date(timeIntervalSince1970: 1_000)
        let r = BrowserRegistry(httpHandlers: { handlerCalls += 1; return ["a.b.c"] }, probe: { _ in probeCalls += 1; return BundleProbe(frameworkNames: ["Electron Framework.framework"]) }, now: { clock })
        XCTAssertEqual(r.engine(of: "a.b.c"), .chromium)
        XCTAssertEqual(r.engine(of: "a.b.c"), .chromium)
        XCTAssertEqual(probeCalls, 1, "内核按 Bundle ID 缓存")
        XCTAssertTrue(r.isBrowser("a.b.c")); XCTAssertTrue(r.isBrowser("a.b.c"))
        XCTAssertEqual(handlerCalls, 1)
        clock = clock.addingTimeInterval(BrowserRegistry.handlerTTL + 1)
        XCTAssertTrue(r.isBrowser("a.b.c"))
        XCTAssertEqual(handlerCalls, 2, "超过缓存时长重新取")
    }

    func testCatalogCoversInstalledBrowsersWithoutHandlers() {
        for id in ["com.tabbit-ai.Tabbit", "org.Twinkstar.Twinkstar", "net.qihoo.360AIbrowser", "com.duckduckgo.macos.browser", "org.torproject.torbrowser", "com.kagi.kagimacOS"] {
            XCTAssertTrue(BrowserCatalog.ids.contains(id), id)
        }
    }

    // MARK: 辅助功能策略

    func testAccessibilityPlan() {
        typealias P = AccessibilityPolicy
        XCTAssertEqual(P.plan(bundleID: "com.tabbit-ai.Tabbit", engine: .chromium, isBrowser: true, excluded: []), .proactive)
        XCTAssertEqual(P.plan(bundleID: "com.tinyspeck.slackmacgap", engine: .chromium, isBrowser: false, excluded: []), .onDemand)
        XCTAssertEqual(P.plan(bundleID: "com.microsoft.VSCode", engine: .chromium, isBrowser: false, excluded: []), .never, "编辑器不开，免得被切到读屏模式")
        XCTAssertEqual(P.plan(bundleID: "com.apple.Safari", engine: .webkit, isBrowser: true, excluded: []), .never, "非 Chromium 不需要")
        XCTAssertEqual(P.plan(bundleID: "com.google.Chrome", engine: .chromium, isBrowser: true, excluded: ["com.google.Chrome"]), .never, "不弹小条的 App 不碰")
        XCTAssertEqual(P.plan(bundleID: AppIdentity.bundleID, engine: .chromium, isBrowser: true, excluded: []), .never, "自己不碰")
        XCTAssertEqual(P.plan(bundleID: nil, engine: .chromium, isBrowser: true, excluded: []), .never)
    }

    // MARK: 地址兜底顺序

    func testAddressFallbackOrder() {
        typealias C = PageAddress.Candidates
        let all = C(document: "https://a.com/doc", webAreaURL: "https://b.com/web", addressField: "c.com/bar", windowTitle: "https://d.com/title")
        XCTAssertEqual(PageAddress.resolve(all), .init(url: "https://a.com/doc", source: "axdocument"))
        var c = all; c.document = nil
        XCTAssertEqual(PageAddress.resolve(c), .init(url: "https://b.com/web", source: "webarea"))
        c.webAreaURL = nil
        XCTAssertEqual(PageAddress.resolve(c), .init(url: "https://c.com/bar", source: "addressbar"))
        c.addressField = nil
        XCTAssertEqual(PageAddress.resolve(c), .init(url: "https://d.com/title", source: "title"))
        c.windowTitle = nil
        XCTAssertNil(PageAddress.resolve(c))
        // AXDocument 不是网址（file://）时不算，继续往下
        XCTAssertEqual(PageAddress.resolve(C(document: "file:///tmp/a.pdf", webAreaURL: "https://b.com")), .init(url: "https://b.com", source: "webarea"))
    }

    func testLooksLikeAddress() {
        XCTAssertEqual(PageAddress.looksLikeAddress("https://example.com/a?b=1"), "https://example.com/a?b=1")
        XCTAssertEqual(PageAddress.looksLikeAddress("example.com/a?b=1"), "https://example.com/a?b=1")
        XCTAssertEqual(PageAddress.looksLikeAddress("www.zapthen.com"), "https://www.zapthen.com")
        XCTAssertEqual(PageAddress.looksLikeAddress("localhost:3000/x"), "http://localhost:3000/x")
        XCTAssertEqual(PageAddress.looksLikeAddress("192.168.1.2:8080"), "http://192.168.1.2:8080")
        XCTAssertNil(PageAddress.looksLikeAddress("hello"), "没有点号的单词")
        XCTAssertNil(PageAddress.looksLikeAddress("how to cook rice.com"), "有空格是搜索词")
        XCTAssertNil(PageAddress.looksLikeAddress("3.14"), "数字")
        XCTAssertNil(PageAddress.looksLikeAddress("v1.2"), "版本号不算")
        XCTAssertNil(PageAddress.looksLikeAddress("a..b"))
        XCTAssertNil(PageAddress.looksLikeAddress(""))
        XCTAssertNil(PageAddress.looksLikeAddress(nil))
        // 窗口标题只收带协议或路径的：「Node.js」这种页面标题不能当网址
        XCTAssertNil(PageAddress.resolve(.init(windowTitle: "Node.js")))
        XCTAssertNil(PageAddress.resolve(.init(windowTitle: "example.com")))
    }

    // MARK: 诊断日志

    func testVerdictLineFormat() {
        let v = SelectionVerdict(app: "com.tabbit-ai.Tabbit", engine: .chromium, axOn: true, outcome: .noText, reason: "no-text-attr")
        XCTAssertEqual(v.line, "选中判定 app=com.tabbit-ai.Tabbit 内核=chromium 已开AX=true 结果=无文字 原因=no-text-attr")
    }

    func testVerdictNeverLeaksTextOrURL() {
        // 即使有人把选中的文字、网址、标题塞进 reason / app，也一律被白名单挡掉
        let leaks = ["https://secret.example.com/a?token=1", "我的银行卡 6222", "hello world", "example.com", "password123"]
        for leak in leaks {
            let v1 = SelectionVerdict(app: "com.apple.Safari", engine: .webkit, axOn: false, outcome: .noText, reason: leak)
            XCTAssertTrue(v1.line.hasSuffix("原因=other"), v1.line)
            let v2 = SelectionVerdict(app: leak, engine: .other, axOn: false, outcome: .shown, reason: "text")      // app 只来自系统给的 Bundle ID；形状不对的一律记 ?
            if leak != "example.com" { XCTAssertTrue(v2.line.hasPrefix("选中判定 app=? "), v2.line) }
            XCTAssertFalse(v1.line.contains(leak))
            if leak != "example.com" { XCTAssertFalse(v2.line.contains(leak)) }
        }
    }

    func testVerdictFromReadResult() {
        func line(_ r: SelectionDetector.ReadResult) -> String { SelectionVerdict.from(read: r, app: "com.google.Chrome", engine: .chromium, axOn: true).line }
        XCTAssertTrue(line(.text("正文不应出现")).contains("结果=弹出 原因=text"))
        XCTAssertFalse(line(.text("正文不应出现")).contains("正文"))
        XCTAssertTrue(line(.empty(reason: "no-selection")).contains("结果=无文字 原因=no-selection"))
        XCTAssertTrue(line(.ignored(reason: "secure-field")).contains("结果=被排除 原因=secure-field"))
        XCTAssertTrue(line(.unavailable(reason: "not-trusted")).contains("结果=读取失败 原因=not-trusted"))
        XCTAssertTrue(line(.empty(reason: "copy-notText")).contains("原因=copy-notText"))
    }

    func testDetectorReportsSkips() {
        var d = SelectionDetector(config: .init(excluded: ["com.1password.1password"]))
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        _ = d.handle(.mouseDown(clickCount: 1, point: CGPoint(x: 0, y: 0)), frontApp: "com.1password.1password", now: t0)
        _ = d.handle(.mouseDragged(point: CGPoint(x: 100, y: 0)), frontApp: "com.1password.1password", now: t0)
        XCTAssertEqual(d.skipCount, 0)
        _ = d.handle(.mouseUp(clickCount: 1, point: CGPoint(x: 100, y: 0), shift: false), frontApp: "com.1password.1password", now: t0)
        XCTAssertEqual(d.skipCount, 1)
        XCTAssertEqual(d.lastSkipReason, "excluded")
    }
}
