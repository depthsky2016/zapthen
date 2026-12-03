import AppKit
import ApplicationServices
import NextStepKit

/// 卡 16（0.16.1）：浏览器兼容的 App 层——给 `BrowserRegistry` 供数（http 处理程序、App 包特征），
/// 并对 Chromium / Electron 内核的 App 打开辅助功能接口（`AXManualAccessibility`，不支持时退到 `AXEnhancedUserInterface`）。
/// Chromium 内核默认不建网页的辅助功能树：没有检测到辅助技术时，网页里的选中文字、地址一律读不到；
/// 而且打开之后约 10 分钟浏览器会自己关掉（卡 59），所以「开着」以真实状态为准，见 `WebAXKeeper`。
enum BrowserSupport {

    // MARK: 供数

    static func configure() {
        BrowserRegistry.shared.install(httpHandlers: httpHandlerIDs, probe: probe(bundleID:))
        DispatchQueue.global(qos: .utility).async { _ = BrowserCatalog.isBrowser("warm.up") }       // 预热 http 处理程序名单
    }

    /// 在系统里登记了 http / https 的 App 的 Bundle ID
    static func httpHandlerIDs() -> Set<String> {
        var ids = Set<String>()
        for scheme in ["https", "http"] {
            guard let probeURL = URL(string: "\(scheme)://example.com") else { continue }
            for url in NSWorkspace.shared.urlsForApplications(toOpen: probeURL) {
                if let id = Bundle(url: url)?.bundleIdentifier { ids.insert(id) }
            }
        }
        return ids
    }

    /// 读 App 包里的框架：看有没有 Chromium 运行库（`<产品名> Framework.framework` 里有 libEGL / libvk_swiftshader，或带 Renderer 辅助进程）
    static func probe(bundleID: String) -> BundleProbe? {
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let fm = FileManager.default
        let frameworks = appURL.appendingPathComponent("Contents/Frameworks")
        let names = (try? fm.contentsOfDirectory(atPath: frameworks.path)) ?? []
        var chromium: [String] = []
        for name in names where name.hasSuffix(" Framework.framework") {
            let current = frameworks.appendingPathComponent(name).appendingPathComponent("Versions/Current")
            let hasLib = ["Libraries/libEGL.dylib", "Libraries/libvk_swiftshader.dylib"].contains { fm.fileExists(atPath: current.appendingPathComponent($0).path) }
            let helpers = (try? fm.contentsOfDirectory(atPath: current.appendingPathComponent("Helpers").path)) ?? []
            if hasLib || helpers.contains(where: { $0.contains("Helper (Renderer)") }) { chromium.append(name) }
        }
        return BundleProbe(frameworkNames: names, chromiumRuntimeFrameworks: chromium, executableName: Bundle(url: appURL)?.infoDictionary?["CFBundleExecutable"] as? String)
    }

    static func engine(of bundleID: String?) -> WebEngine { BrowserRegistry.shared.engine(of: bundleID) }

    // MARK: 打开辅助功能接口（卡 59：以真实状态为准，浏览器会自己关掉它）

    /// 唯一的状态与时间逻辑在 Kit 的 `WebAXKeeper`；这里注入真实的 AX 写入。浏览器和微信的网页进程共用。
    static let keeper = WebAXKeeper(access: SystemWebAXAccess())

    /// 前台 App 的网页区此刻是不是在（60 秒内确认过）。只给判定日志用。
    static func isAXOn(_ app: NSRunningApplication?) -> Bool {
        guard let app else { return false }
        return keeper.isOn(pid: app.processIdentifier)
    }

    /// 这个 App 是不是归我们开辅助功能：浏览器主动开；其它 Chromium / Electron App 只在 `allowOnDemand`（选中读不到）时开；
    /// 编辑器、不弹小条的 App、自己一律不碰。
    private static func plan(of app: NSRunningApplication, allowOnDemand: Bool) -> AccessibilityPolicy.Plan? {
        guard AXIsProcessTrusted() else { return nil }
        let id = app.bundleIdentifier
        let plan = AccessibilityPolicy.plan(bundleID: id, engine: engine(of: id), isBrowser: BrowserCatalog.isBrowser(id), excluded: Set(BarSettings().excluded))
        switch plan {
        case .never: return nil
        case .onDemand: return allowOnDemand ? plan : nil
        case .proactive: return plan
        }
    }

    /// 浏览器切到前台：主动重开一次（轻量属性写，不碰窗口）。可在任意线程调用。
    static func foregrounded(_ app: NSRunningApplication?) {
        guard let app, plan(of: app, allowOnDemand: false) == .proactive else { return }
        logOpen(app, trigger: "foreground", keeper.foregrounded(pid: app.processIdentifier, style: .browser))
    }

    nonisolated(unsafe) private static var lastTickAt = Date.distantPast      // 只在主线程的剪贴板拍里读写

    /// 前台期间的定时拍（搭在 0.5 s 的剪贴板拍上，不新开计时器；最多每 5 s 真正检查一次，检查在后台线程）：
    /// 浏览器 / 微信的网页进程距上次重开满 5 分钟就再开一次。
    static func tick(front app: NSRunningApplication?) {
        let t = Date()
        guard t.timeIntervalSince(lastTickAt) >= 5, let app, app.processIdentifier != getpid() else { return }
        lastTickAt = t
        DispatchQueue.global(qos: .utility).async {
            if SelectionReader.isEmbeddedHost(app.bundleIdentifier) { SelectionReader.primeWebAccessibility(for: app.bundleIdentifier, force: false); return }
            guard plan(of: app, allowOnDemand: false) == .proactive else { return }
            if let r = keeper.tick(pid: app.processIdentifier, style: .browser) { logOpen(app, trigger: "tick-5min", r) }
        }
    }

    /// 读页面地址时网页区不在：浏览器重开一次（浏览器之外的 App 不碰）。返回 nil = 没有重开，true = 已重开。
    static func reopenForPage(_ app: NSRunningApplication) -> Bool? {
        guard plan(of: app, allowOnDemand: false) == .proactive else { return nil }
        let r = keeper.reopen(pid: app.processIdentifier, style: .browser)
        logOpen(app, trigger: "page-no-web-area", r)
        return r?.ok == true
    }

    /// 读选中：读不到值、焦点窗口里也没有网页区就当场重开并在 2.5 s 内重读（见 `WebAXKeeper.read`）。不归我们管的 App 只读一次。
    static func readEnsuringWeb<T>(_ app: NSRunningApplication?, allowOnDemand: Bool, probe: () -> WebAXProbe<T>) -> (probe: WebAXProbe<T>, report: WebAXKeeper.Report) {
        guard let app, let plan = plan(of: app, allowOnDemand: allowOnDemand) else { return (probe(), WebAXKeeper.Report()) }
        let r = keeper.read(pid: app.processIdentifier, style: .browser, probe: probe)
        if r.report.reopens > 0 {
            logOpen(app, trigger: plan == .proactive ? "no-web-area" : "no-selection", r.report.open, waitedMs: r.report.waitedMs, gotWebArea: r.probe.webArea)
        }
        return r
    }

    static func logOpen(_ app: NSRunningApplication, trigger: String, _ r: WebAXOpenResult?, waitedMs: Int? = nil, gotWebArea: Bool? = nil) {
        let id = app.bundleIdentifier ?? "?", kind = engine(of: app.bundleIdentifier).rawValue
        guard let r else { Log.info("provenance", "内核辅助功能 app=\(id) 触发=\(trigger) 结果=跳过(连续失败退避)"); return }
        let state = r.ok ? "reopened" : "failed"
        guard let waitedMs else { Log.info("provenance", "内核辅助功能 app=\(id) 内核=\(kind) 触发=\(trigger) 方式=\(r.how) 结果=\(state) 返回码=\(r.code)"); return }
        let seen = gotWebArea == true
        Log.info("provenance", "内核辅助功能 app=\(id) 内核=\(kind) 触发=\(trigger) 方式=\(r.how) 结果=\(state) 返回码=\(r.code) 等了=\(waitedMs)ms 网页区=\(seen ? "出现" : "未出现")")
    }
}

/// 真实的 AX 写入。只写 true，**不读回、不还原成 false**：Chromium 拦截这两个属性并打开自己的网页辅助功能，
/// 读回 true 是它自己的正常状态，写 false 会把刚建好的网页树关掉。
final class SystemWebAXAccess: WebAXAccess {
    func open(pid: Int32, style: WebAXOpenStyle) -> WebAXOpenResult {
        let ax = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(ax, 0.3)
        switch style {
        case .browser:
            // 先试 AXManualAccessibility（Electron 认）。Chromium 系浏览器（Tabbit、Edge 实测）的应用对象只列出 AXEnhancedUserInterface，
            // 设 AXManualAccessibility 返回 attributeUnsupported(-25205)：这时退到 AXEnhancedUserInterface，Chromium 返回 notImplemented(-25208)，也算成功。
            let manual = AXUIElementSetAttributeValue(ax, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            if manual != .attributeUnsupported { return WebAXOpenResult(ok: manual == .success, how: "manual", code: manual.rawValue) }
            let err = AXUIElementSetAttributeValue(ax, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            return WebAXOpenResult(ok: err == .success || err == .notImplemented, how: "enhanced", code: err.rawValue)
        case .embeddedHost:
            // 微信的网页进程沿用卡 10 验证过的做法：两个属性都设
            _ = AXUIElementSetAttributeValue(ax, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            let err = AXUIElementSetAttributeValue(ax, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            return WebAXOpenResult(ok: err == .success || err == .notImplemented, how: "both", code: err.rawValue)
        }
    }
}
