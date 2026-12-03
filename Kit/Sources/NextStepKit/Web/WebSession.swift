import AppKit
import WebKit
import Combine

// 0.39.0（卡 39）：一个网站对应的网页视图会话。
// 红线（scripts/webpanel_guard.sh 机检）：不往页面里注入脚本（不用 WKUserScript），不对第三方页面执行脚本求值，
// 只读 title / url / estimatedProgress 这些元数据来显示标题栏和加载条。
// 每个网站一份独立的登录存储（`WKWebsiteDataStore(forIdentifier:)`），登录信息只存在这台 Mac。

// MARK: - 网页视图（补上没有主菜单时的编辑快捷键）

/// 键盘上的编辑快捷键 → 要发给网页的动作。Zapthen 是菜单栏 App，没有「编辑」主菜单，WKWebView 自己接不到 ⌘C / ⌘V
public enum WebEditKeys {
    public static func action(command: Bool, shift: Bool, option: Bool, control: Bool, key: String) -> Selector? {
        guard command, !option, !control else { return nil }
        switch (key.lowercased(), shift) {
        case ("c", false): return Selector(("copy:"))
        case ("v", false): return Selector(("paste:"))
        case ("x", false): return Selector(("cut:"))
        case ("a", false): return Selector(("selectAll:"))
        case ("z", false): return Selector(("undo:"))
        case ("z", true): return Selector(("redo:"))
        default: return nil
        }
    }
}

/// 网站面板用的网页视图：⌘C / ⌘V / ⌘X / ⌘A / ⌘Z 转给网页；Esc 没被网页用掉就一路传到小窗（小窗收起）
final class PanelWebView: WKWebView {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let f = event.modifierFlags
        if let sel = WebEditKeys.action(command: f.contains(.command), shift: f.contains(.shift), option: f.contains(.option), control: f.contains(.control),
                                        key: event.charactersIgnoringModifiers ?? ""),
           NSApp.sendAction(sel, to: nil, from: self) { return true }
        return super.performKeyEquivalent(with: event)
    }

    /// Esc：输入法没用掉、网页自己的脚本也没拦下，系统才会把它变成 cancelOperation——这时交给小窗，小窗收起
    override func cancelOperation(_ sender: Any?) {
        if let w = window { w.cancelOperation(sender) } else { super.cancelOperation(sender) }
    }
}

// MARK: - 会话

@MainActor
public final class WebSession: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    public private(set) var site: WebSite
    @Published public private(set) var title = ""
    @Published public private(set) var canGoBack = false
    @Published public private(set) var isLoading = false
    @Published public private(set) var progress: Double = 0
    /// 打不开（网络不通、超时、被拦）：界面显示友好页
    @Published public private(set) var failed = false
    public private(set) var webView: WKWebView?
    /// 0.43.0：这次打开期间「别收起」（顶栏图钉）；收起后下次打开恢复成点外面收起
    @Published public var keepsOpen = false
    /// 0.47.0：当前页的网址（地址栏显示用）
    @Published public private(set) var urlString = ""
    /// 0.47.0：小浏览器的临时网页——链接点到别的站也留在小窗里（网站面板里的网站仍然跨站交给默认浏览器）
    public var freeNavigation = false
    private var started = true
    private var pendingLoad: URL?
    /// 释放前存下的后退历史和滚动位置；下次建视图时还原
    public private(set) var savedState: Any?
    private var observers: [NSKeyValueObservation] = []
    private var activeDownloads = 0
    private var downloadTargets: [ObjectIdentifier: URL] = [:]
    private let initialURL: URL?
    private let rules: WebBlockRuleCache

    /// 交给默认浏览器
    public var onOpenExternal: ((URL) -> Void)?
    /// 下载完成（文件已在「下载」文件夹里）
    public var onDownloadFinished: ((URL) -> Void)?

    /// 进程里一共建过几个网页视图（单测断言「没加载插件 = 一个都没建」）
    nonisolated(unsafe) public static var createdViewCount = 0

    /// `initialURL`：单测用，指到本地文件；平时 nil = 打开网站的首页
    public init(site: WebSite, initialURL: URL? = nil, rules: WebBlockRuleCache = .shared) {
        self.site = site; self.initialURL = initialURL; self.rules = rules
    }

    public var isAlive: Bool { webView != nil }
    public var hasActiveDownloads: Bool { activeDownloads > 0 }
    public var currentURL: URL? { webView?.url }

    /// 配置：独立登录存储、Safari 标记；没有任何用户脚本
    public static func makeConfiguration(for site: WebSite) -> WKWebViewConfiguration {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = WKWebsiteDataStore(forIdentifier: site.storeID)
        c.applicationNameForUserAgent = WebUA.applicationName
        c.mediaTypesRequiringUserActionForPlayback = [.audio]       // 信息流里的视频可以静音自动播，有声音的要点一下
        return c
    }

    /// 改了名字 / 手机版电脑版 / 拦截开关之后同步进来（手机版电脑版、拦截变了要重新加载）
    public func apply(_ new: WebSite) {
        let old = site
        site = new
        guard let web = webView else { return }
        if new.mobile != old.mobile {
            web.customUserAgent = new.mobile ? WebUA.mobile : nil
            reloadFromOrigin()
        }
        if new.blockTrackers != old.blockTrackers {
            if new.blockTrackers {
                rules.get { [weak self, weak web] l in
                    guard let self, let web, self.webView === web, let l else { return }
                    web.configuration.userContentController.add(l)
                    web.reload()
                }
            } else if let l = rules.ready {
                web.configuration.userContentController.remove(l)
                web.reload()
            }
        }
    }

    private func reloadFromOrigin() {
        guard let w = webView, let u = initialURL ?? site.url else { return }
        failed = false
        w.load(URLRequest(url: u, timeoutInterval: 20))
    }

    /// 取（没有就建）网页视图；建的时候还原上次的页面，没有就打开首页
    @discardableResult
    public func ensureWebView() -> WKWebView {
        if let w = webView { return w }
        let w = PanelWebView(frame: NSRect(origin: .zero, size: WebWindowSize.defaultSize(mobile: site.mobile)), configuration: Self.makeConfiguration(for: site))
        Self.createdViewCount += 1
        w.navigationDelegate = self
        w.uiDelegate = self
        w.allowsBackForwardNavigationGestures = true
        w.customUserAgent = site.mobile ? WebUA.mobile : nil
        webView = w
        observe(w)
        let state = savedState
        savedState = nil
        failed = false
        started = false
        let start: () -> Void = { [weak self, weak w] in
            guard let self, let w, self.webView === w else { return }
            self.started = true
            if let u = self.pendingLoad { self.pendingLoad = nil; w.load(URLRequest(url: u, timeoutInterval: 20)) }
            else if let state { w.interactionState = state }
            else if let u = self.initialURL ?? self.site.url { w.load(URLRequest(url: u, timeoutInterval: 20)) }
        }
        if site.blockTrackers, rules.ready == nil {
            // 第一次：规则编译好再加载，免得头一个页面漏拦
            rules.get { [weak w] l in
                if let l, let w { w.configuration.userContentController.add(l) }
                start()
            }
        } else {
            if site.blockTrackers, let l = rules.ready { w.configuration.userContentController.add(l) }
            start()
        }
        return w
    }

    private func observe(_ w: WKWebView) {
        observers = [
            w.observe(\.title, options: [.initial, .new]) { [weak self] v, _ in let t = v.title ?? ""; MainActor.assumeIsolated { self?.title = t } },
            w.observe(\.url, options: [.initial, .new]) { [weak self] v, _ in let u = v.url?.absoluteString ?? ""; MainActor.assumeIsolated { self?.urlString = u } },
            w.observe(\.canGoBack, options: [.initial, .new]) { [weak self] v, _ in let b = v.canGoBack; MainActor.assumeIsolated { self?.canGoBack = b } },
            w.observe(\.isLoading, options: [.initial, .new]) { [weak self] v, _ in let b = v.isLoading; MainActor.assumeIsolated { self?.isLoading = b } },
            w.observe(\.estimatedProgress, options: [.initial, .new]) { [weak self] v, _ in let p = v.estimatedProgress; MainActor.assumeIsolated { self?.progress = p } },
        ]
    }

    /// 收起超过 10 分钟后释放：先存下当前页，再拆掉视图（实测 6 秒内网页进程退出）。有下载在进行时不释放
    @discardableResult
    public func release() -> Bool {
        guard let w = webView, activeDownloads == 0 else { return false }
        savedState = w.interactionState
        observers = []
        w.navigationDelegate = nil
        w.uiDelegate = nil
        w.stopLoading()
        w.removeFromSuperview()
        webView = nil
        isLoading = false; progress = 0; canGoBack = false
        return true
    }

    /// 丢掉存下的页面（清除登录数据后，下次从首页开始）
    public func forgetSavedState() { savedState = nil }

    public func reload() {
        guard let w = webView else { return }
        failed = false
        if w.url == nil { reloadFromOrigin() } else { w.reload() }
    }

    public func goBack() { webView?.goBack() }

    /// 0.47.0：载入一个网址（小浏览器地址栏用）。网页视图第一次建时，等拦截规则编译好再载入
    public func load(_ url: URL) {
        if webView == nil { forgetSavedState() }
        let w = ensureWebView()
        failed = false
        if started { w.load(URLRequest(url: url, timeoutInterval: 20)) } else { pendingLoad = url }
    }

    // MARK: 导航

    public func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        if navigationAction.shouldPerformDownload { decisionHandler(.download); return }
        var decision = WebNavigationPolicy.decide(url: navigationAction.request.url, isMainFrame: navigationAction.targetFrame?.isMainFrame ?? true,
                                                  newWindow: navigationAction.targetFrame == nil, userLink: navigationAction.navigationType == .linkActivated,
                                                  siteHost: site.host, currentHost: webView.url?.host)
        if freeNavigation, case .openExternal(let u) = decision, ["http", "https"].contains(u.scheme?.lowercased() ?? "") {
            decision = navigationAction.targetFrame == nil ? .loadHere : .allow
        }
        switch decision {
        case .allow: decisionHandler(.allow)
        case .cancel: decisionHandler(.cancel)
        case .openExternal(let u): decisionHandler(.cancel); onOpenExternal?(u)
        case .loadHere: decisionHandler(.cancel); webView.load(navigationAction.request)
        }
    }

    public func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void) {
        let attachment = ((navigationResponse.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? "").lowercased().hasPrefix("attachment")
        decisionHandler(navigationResponse.canShowMIMEType && !attachment ? .allow : .download)
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { failed = false }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { noteFailure(error) }
    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { noteFailure(error) }

    private func noteFailure(_ error: Error) {
        let e = error as NSError
        // 用户自己点了停止 / 被我们取消的跳转不算打不开
        if e.domain == NSURLErrorDomain, e.code == NSURLErrorCancelled { return }
        if e.domain == "WebKitErrorDomain", e.code == 102 { return }        // 被转成下载的响应
        failed = true
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

    // MARK: 下载

    public func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self; activeDownloads += 1 }
    public func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self; activeDownloads += 1 }

    public func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping @MainActor @Sendable (URL?) -> Void) {
        guard let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { completionHandler(nil); return }
        let dest = WebDownloadName.destination(suggested: suggestedFilename, in: dir)
        downloadTargets[ObjectIdentifier(download)] = dest
        completionHandler(dest)
    }

    public func downloadDidFinish(_ download: WKDownload) {
        activeDownloads = max(0, activeDownloads - 1)
        if let u = downloadTargets.removeValue(forKey: ObjectIdentifier(download)) { onDownloadFinished?(u) }
    }

    public func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        activeDownloads = max(0, activeDownloads - 1)
        downloadTargets.removeValue(forKey: ObjectIdentifier(download))
    }

    // MARK: 界面代理：网页弹窗、选文件、新窗口、摄像头麦克风
    // 小窗不在前台时 App 也不在前台：弹窗一律作为小窗的 sheet 出现；小窗已经没了就按「取消」处理，不另起模态窗口。

    private func present(_ alert: NSAlert, _ done: @escaping (NSApplication.ModalResponse) -> Void, fallback: NSApplication.ModalResponse = .alertSecondButtonReturn) {
        if let w = webView?.window { alert.beginSheetModal(for: w, completionHandler: done) } else { done(fallback) }
    }

    private func originName(_ frame: WKFrameInfo) -> String { frame.request.url?.host ?? site.name }

    public func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable () -> Void) {
        let a = NSAlert()
        a.messageText = originName(frame); a.informativeText = message
        a.addButton(withTitle: L("好"))
        present(a) { _ in completionHandler() }
    }

    public func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable (Bool) -> Void) {
        let a = NSAlert()
        a.messageText = originName(frame); a.informativeText = message
        a.addButton(withTitle: L("好")); a.addButton(withTitle: L("取消"))
        present(a) { completionHandler($0 == .alertFirstButtonReturn) }
    }

    public func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable (String?) -> Void) {
        let a = NSAlert()
        a.messageText = originName(frame); a.informativeText = prompt
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultText ?? ""
        a.accessoryView = field
        a.addButton(withTitle: L("好")); a.addButton(withTitle: L("取消"))
        present(a) { completionHandler($0 == .alertFirstButtonReturn ? field.stringValue : nil) }
    }

    public func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable ([URL]?) -> Void) {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = parameters.allowsMultipleSelection
        p.canChooseDirectories = parameters.allowsDirectories
        p.canChooseFiles = true
        guard let w = webView.window else { completionHandler(nil); return }
        p.beginSheetModal(for: w) { completionHandler($0 == .OK ? p.urls : nil) }
    }

    /// window.open / target=_blank：同站在本窗里开，跨站交给默认浏览器；不新建任何网页窗口
    public func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        var decision = WebNavigationPolicy.decide(url: navigationAction.request.url, isMainFrame: true, newWindow: true, userLink: true, siteHost: site.host, currentHost: webView.url?.host)
        if freeNavigation, case .openExternal(let u) = decision, ["http", "https"].contains(u.scheme?.lowercased() ?? "") { decision = .loadHere }
        switch decision {
        case .loadHere: webView.load(navigationAction.request)
        case .openExternal(let u): onOpenExternal?(u)
        case .allow, .cancel: break
        }
        return nil
    }

    /// 摄像头、麦克风一律拒绝
    public func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }
}

// MARK: - 池：每个网站一个会话

/// 全部网站会话。收起超过 10 分钟的释放网页视图；退出前给网页存储一次落盘的机会。
@MainActor
public final class WebSessionPool {
    public private(set) var sessions: [String: WebSession] = [:]
    private var hiddenAt: [String: Date] = [:]
    /// 这次运行里打开过的登录存储（退出时逐个留落盘时间，包括已经释放了网页视图的）
    public private(set) var openedStores: Set<UUID> = []
    /// 这个网站的小窗此刻在不在屏幕上
    private let isShown: (String) -> Bool
    private let makeSession: @MainActor (WebSite) -> WebSession

    public init(isShown: @escaping (String) -> Bool = { _ in false }, makeSession: @escaping @MainActor (WebSite) -> WebSession = { WebSession(site: $0) }) {
        self.isShown = isShown; self.makeSession = makeSession
    }

    public func session(for site: WebSite) -> WebSession {
        if let s = sessions[site.id] { s.apply(site); return s }
        let s = makeSession(site)
        sessions[site.id] = s
        return s
    }

    /// 取到视图并记下它的存储（小窗要显示时调）
    public func open(_ site: WebSite) -> WebSession {
        let s = session(for: site)
        openedStores.insert(site.storeID)
        hiddenAt[site.id] = nil
        s.ensureWebView()
        return s
    }

    public func markHidden(_ id: String, at date: Date = Date()) { hiddenAt[id] = date }

    public var hasPendingRelease: Bool { sessions.values.contains { $0.isAlive } }

    /// 到点的释放掉；返回释放了哪几个。小窗还在屏幕上的永远不放。小窗被收起但没人通知到的，第一次看到时记下时间
    @discardableResult
    public func releaseIdle(now: Date = Date()) -> [String] {
        var done: [String] = []
        for (id, s) in sessions where s.isAlive {
            if isShown(id) { hiddenAt[id] = nil; continue }
            guard let at = hiddenAt[id] else { hiddenAt[id] = now; continue }
            if WebReleasePolicy.shouldRelease(hiddenAt: at, now: now), s.release() { done.append(id); hiddenAt[id] = nil }
        }
        return done
    }

    public func drop(_ id: String) {
        sessions[id]?.release()
        sessions[id] = nil
        hiddenAt[id] = nil
    }

    /// 退出前：对每个打开过的网页存储发一次读取并等它回来（最长 `timeout` 秒），给网页存储留一小段落盘时间（cookie 落盘是异步的）。
    @discardableResult
    public func flushForQuit(timeout: TimeInterval = 1.5) -> Bool {
        WebStorageFlush.flush(openedStores.map { WKWebsiteDataStore(forIdentifier: $0) }, timeout: timeout)
    }
}

public enum WebStorageFlush {
    @discardableResult
    public static func flush(_ stores: [WKWebsiteDataStore], timeout: TimeInterval) -> Bool {
        guard !stores.isEmpty else { return true }
        var pending = stores.count
        for s in stores {
            s.fetchDataRecords(ofTypes: [WKWebsiteDataTypeCookies, WKWebsiteDataTypeLocalStorage]) { _ in pending -= 1 }
        }
        let deadline = Date().addingTimeInterval(timeout)
        while pending > 0, Date() < deadline { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
        return pending == 0
    }
}
