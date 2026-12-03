import Foundation

// 卡 16（0.16.1）：浏览器兼容。
// 「是不是浏览器」「是什么内核」不再靠一份写死的 Bundle ID 名单：
//   浏览器 = 名单（含新增的已知浏览器）∪ 在系统里登记了 http / https 的 App（且能认出内核）
//   内核   = 看 App 包里的框架：Chromium 系 / WebKit 系 / Gecko 系 / 其它
// 本文件只放纯逻辑；取 http 处理程序、读 App 包目录由 App 层注入（`BrowserSupport`）。

/// 网页内核
public enum WebEngine: String, Sendable, Equatable {
    case chromium, webkit, gecko, other
}

/// App 层读出来的 App 包特征（纯数据，方便单测）
public struct BundleProbe: Equatable, Sendable {
    /// `Contents/Frameworks` 下的一级项目名
    public var frameworkNames: [String]
    /// 其中长得像 Chromium 运行库的「<产品名> Framework.framework」：里面有 libEGL / libvk_swiftshader，或带 `Helper (Renderer).app`
    public var chromiumRuntimeFrameworks: [String]
    /// 主程序文件名（`CFBundleExecutable`）
    public var executableName: String?

    public init(frameworkNames: [String] = [], chromiumRuntimeFrameworks: [String] = [], executableName: String? = nil) {
        self.frameworkNames = frameworkNames
        self.chromiumRuntimeFrameworks = chromiumRuntimeFrameworks
        self.executableName = executableName
    }
}

public enum BrowserIdentity {
    /// Chromium 系浏览器装的网页应用（PWA）壳：包里没有框架，Bundle ID 以浏览器的 ID 为前缀
    static let chromiumPWAPrefixes = ["com.google.Chrome.app.", "com.microsoft.edgemac.app.", "com.brave.Browser.app.",
                                      "company.thebrowser.Browser.app.", "org.chromium.Chromium.app.", "com.vivaldi.Vivaldi.app.",
                                      "com.operasoftware.Opera.app."]
    static let chromiumFrameworkNames: Set<String> = [
        "Electron Framework.framework", "Chromium Framework.framework", "Google Chrome Framework.framework",
        "Microsoft Edge Framework.framework", "Chromium Embedded Framework.framework",
    ]
    static let geckoBundlePrefixes = ["org.mozilla.", "net.waterfox.", "org.torproject.", "app.zen-browser.", "io.gitlab.librewolf"]
    static let geckoExecutables: Set<String> = ["firefox", "waterfox", "zen", "librewolf"]
    static let geckoFrameworkMarkers = ["ChannelPrefs.framework", "XUL.framework", "libgkcodecs.dylib", "libmozavutil.dylib"]
    /// 没有自带 WebKit、用系统 WKWebView 的浏览器：包里认不出内核，按 Bundle ID 认
    static let systemWebKitBundles: Set<String> = [
        "com.duckduckgo.macos.browser", "com.gstudios.nook", "com.sigmaos.sigmaos.macos", "com.operasoftware.OperaGX.never",
    ]

    /// 按 App 包特征判内核。顺序：Chromium → Gecko → WebKit → 其它。
    public static func engine(bundleID: String?, probe: BundleProbe) -> WebEngine {
        let id = bundleID ?? ""
        if chromiumPWAPrefixes.contains(where: id.hasPrefix) { return .chromium }
        if probe.frameworkNames.contains(where: chromiumFrameworkNames.contains) || !probe.chromiumRuntimeFrameworks.isEmpty { return .chromium }
        if geckoBundlePrefixes.contains(where: id.hasPrefix)
            || probe.executableName.map({ geckoExecutables.contains($0.lowercased()) }) == true
            || probe.frameworkNames.contains(where: { name in geckoFrameworkMarkers.contains(where: name.hasPrefix) }) { return .gecko }
        if id.hasPrefix("com.apple.Safari") || systemWebKitBundles.contains(id)
            || probe.frameworkNames.contains("WebKit.framework") { return .webkit }
        return .other
    }
}

/// 浏览器识别器：静态名单 ∪ http 处理程序，内核按 Bundle ID 缓存。线程安全。
/// 取数函数由 App 层注入（`NSWorkspace` 与读目录）；默认什么都不给，Kit 单测只认静态名单。
public final class BrowserRegistry: @unchecked Sendable {
    public static let shared = BrowserRegistry()

    /// http 处理程序名单的缓存时长；装了新浏览器最迟这么久后认得出
    public static let handlerTTL: TimeInterval = 300

    private let lock = NSLock()
    private var httpHandlers: () -> Set<String>
    private var probe: (String) -> BundleProbe?
    private var now: () -> Date
    private var cachedHandlers: (set: Set<String>, at: Date)?
    private var engines: [String: WebEngine] = [:]

    public init(httpHandlers: @escaping () -> Set<String> = { [] }, probe: @escaping (String) -> BundleProbe? = { _ in nil },
                now: @escaping () -> Date = Date.init) {
        self.httpHandlers = httpHandlers; self.probe = probe; self.now = now
    }

    /// App 启动时注入真实取数函数，并清空缓存
    public func install(httpHandlers: @escaping () -> Set<String>, probe: @escaping (String) -> BundleProbe?) {
        lock.lock(); defer { lock.unlock() }
        self.httpHandlers = httpHandlers; self.probe = probe
        cachedHandlers = nil; engines = [:]
    }

    /// 内核：按 Bundle ID 缓存（读不到 App 包时记 other，不反复读盘）
    public func engine(of bundleID: String?) -> WebEngine {
        guard let bundleID, !bundleID.isEmpty else { return .other }
        lock.lock()
        if let e = engines[bundleID] { lock.unlock(); return e }
        let probeFn = probe
        lock.unlock()
        let e = BrowserIdentity.engine(bundleID: bundleID, probe: probeFn(bundleID) ?? BundleProbe())
        lock.lock(); engines[bundleID] = e; lock.unlock()
        return e
    }

    /// 是不是浏览器：静态名单，或登记了 http / https 且认得出内核（登记了 http 却认不出内核的，如终端、下载器，不算）
    public func isBrowser(_ bundleID: String?) -> Bool {
        guard let bundleID, !bundleID.isEmpty else { return false }
        if BrowserCatalog.ids.contains(bundleID) { return true }
        guard handlers().contains(bundleID) else { return false }
        return engine(of: bundleID) != .other
    }

    private func handlers() -> Set<String> {
        lock.lock()
        let t = now()
        if let c = cachedHandlers, t.timeIntervalSince(c.at) <= Self.handlerTTL { lock.unlock(); return c.set }
        let fn = httpHandlers
        lock.unlock()
        let set = fn()
        lock.lock(); cachedHandlers = (set, t); lock.unlock()
        return set
    }
}

// MARK: - 地址兜底

/// 读页面地址的兜底顺序：窗口 `AXDocument` → 网页区 `AXURL` → 地址栏文本框的值（只认像网址的）→ 窗口标题（只认像网址的）。
/// 纯函数；App 层把几处读到的原始值交进来，这里决定用谁。
public enum PageAddress {
    public struct Candidates: Equatable, Sendable {
        public var document: String?
        public var webAreaURL: String?
        public var addressField: String?
        public var windowTitle: String?
        public init(document: String? = nil, webAreaURL: String? = nil, addressField: String? = nil, windowTitle: String? = nil) {
            self.document = document; self.webAreaURL = webAreaURL; self.addressField = addressField; self.windowTitle = windowTitle
        }
    }

    public struct Result: Equatable, Sendable {
        public var url: String
        /// axdocument / webarea / addressbar / title，给诊断日志用
        public var source: String
    }

    public static func resolve(_ c: Candidates) -> Result? {
        if let u = httpURL(c.document) { return Result(url: u, source: "axdocument") }
        if let u = httpURL(c.webAreaURL) { return Result(url: u, source: "webarea") }
        if let u = looksLikeAddress(c.addressField) { return Result(url: u, source: "addressbar") }
        // 窗口标题只收带协议或带路径的（「Node.js」「example.com」这种可能只是页面标题）
        if let t = c.windowTitle?.trimmingCharacters(in: .whitespacesAndNewlines), t.lowercased().hasPrefix("http") || t.contains("/"),
           let u = looksLikeAddress(t) { return Result(url: u, source: "title") }
        return nil
    }

    private static func httpURL(_ s: String?) -> String? {
        guard let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), s.lowercased().hasPrefix("http://") || s.lowercased().hasPrefix("https://") else { return nil }
        return s
    }

    /// 像网址：带 http(s):// 的原样收；地址栏常省略协议（`example.com/a?b=1`、`localhost:3000`），补 https://（本机和 IP 补 http://）。
    /// 有空格（搜索词）、没有点号的单词（`hello`）、以点开头结尾的都不认。
    public static func looksLikeAddress(_ s: String?) -> String? {
        guard var t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, t.count <= 2048 else { return nil }
        if let u = httpURL(t) { return u }
        guard !t.contains(where: { $0.isWhitespace }), !t.contains("://") else { return nil }
        // 去掉地址栏可能带的「安全」前缀符号以外的东西不做；只看主机部分
        let hostPart = t.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? t
        let hostNoPort = hostPart.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? hostPart
        let isLocal = hostNoPort == "localhost" || hostNoPort.hasPrefix("127.") || hostNoPort.hasPrefix("192.168.") || hostNoPort.hasPrefix("10.")
        let labels = hostNoPort.split(separator: ".", omittingEmptySubsequences: false)
        guard isLocal || (labels.count >= 2 && labels.allSatisfy({ !$0.isEmpty })) else { return nil }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._")
        guard hostNoPort.unicodeScalars.allSatisfy({ allowed.contains($0) || $0.value > 127 }) else { return nil }
        // 最后一段至少 2 个字符且不是纯数字（排除「3.14」「v1.2」之类）；IP 与本机例外
        let isIP = labels.count == 4 && labels.allSatisfy { Int($0) != nil }
        if !isLocal && !isIP {
            guard let last = labels.last, last.count >= 2, !last.allSatisfy(\.isNumber) else { return nil }
        }
        t = (isLocal || isIP ? "http://" : "https://") + t
        return t
    }
}

// MARK: - 诊断日志

/// 一次「选中 / 长按右键」判定的诊断行。只写 App ID、内核、AX 开关、结果与原因代码，
/// 🔴 绝不写选中的文字、网址、标题：原因只收白名单里的代码，其它一律记 other；App 只收 Bundle ID 形状的字符串。
public struct SelectionVerdict: Equatable, Sendable {
    public enum Outcome: String, Sendable { case shown = "弹出", noText = "无文字", readFailed = "读取失败", excluded = "被排除" }

    public var app: String?
    public var engine: WebEngine
    public var axOn: Bool
    public var outcome: Outcome
    public var reason: String
    /// 卡 59：这次读取里重开了几次网页辅助功能、等了多少毫秒（0 = 没重开，日志里不写）
    public var reopens: Int
    public var waitedMs: Int

    public init(app: String?, engine: WebEngine, axOn: Bool, outcome: Outcome, reason: String, reopens: Int = 0, waitedMs: Int = 0) {
        self.app = app; self.engine = engine; self.axOn = axOn; self.outcome = outcome; self.reason = reason
        self.reopens = reopens; self.waitedMs = waitedMs
    }

    /// 原因代码白名单（含探针细分出的 no-focus / no-text-attr / empty-text）
    public static let allowedReasons: Set<String> = [
        "text", "selection", "no-selection", "no-focus", "no-text-attr", "no-web-area", "empty-text", "blank", "non-text-target", "secure-field", "too-long",
        "not-trusted", "excluded", "paused", "disabled", "copy-triggerFailed", "copy-clipboardUnchanged", "copy-notText",
        "editable-list", "copy-text", "link", "entry-panel", "finder-files", "own-window", "no-text-under-mouse", "other",
    ]

    static func sanitizedApp(_ s: String?) -> String {
        guard let s, !s.isEmpty, s.count <= 128,
              s.unicodeScalars.allSatisfy({ ($0.value < 128) && (CharacterSet.alphanumerics.contains($0) || $0 == "." || $0 == "-" || $0 == "_") }),
              s.contains(".") else { return "?" }
        return s
    }

    public var line: String {
        let r = Self.allowedReasons.contains(reason) ? reason : "other"
        let base = "选中判定 app=\(Self.sanitizedApp(app)) 内核=\(engine.rawValue) 已开AX=\(axOn) 结果=\(outcome.rawValue) 原因=\(r)"
        return reopens > 0 || waitedMs > 0 ? base + " 重开=\(reopens) 等了=\(waitedMs)ms" : base
    }

    /// 状态机的读取结果 → 判定。`.empty` 的原因要是代码；`copy-xxx` 在白名单里。
    public static func from(read: SelectionDetector.ReadResult, app: String?, engine: WebEngine, axOn: Bool, reopens: Int = 0, waitedMs: Int = 0) -> SelectionVerdict {
        func v(_ o: Outcome, _ why: String) -> SelectionVerdict {
            SelectionVerdict(app: app, engine: engine, axOn: axOn, outcome: o, reason: why, reopens: reopens, waitedMs: waitedMs)
        }
        switch read {
        case .text: return v(.shown, "text")
        case .empty(let why): return v(.noText, why)
        case .ignored(let why): return v(.excluded, why)
        case .unavailable(let why): return v(.readFailed, why)
        }
    }
}

/// 不去碰辅助功能接口的 Chromium / Electron 类 App：编辑器一旦检测到辅助技术就切到「读屏优化」模式（编辑区改用文本框渲染，大文件变慢），
/// 所以只对浏览器主动打开，对这类 App 一律不开。
public enum AccessibilityPolicy {
    public static let neverPrime: Set<String> = [
        "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.visualstudio.code.oss", "com.todesktop.230313mzl4w4u92",
        "com.exafunction.windsurf", "dev.zed.Zed", "com.vscodium",
    ]

    public enum Plan: Equatable { case proactive, onDemand, never }

    /// 前台切到某 App 时是否主动打开它的辅助功能接口（proactive：浏览器）；
    /// 其它 Chromium / Electron 内核 App 只在选中读不到时按需打开（onDemand）；其余不碰。
    public static func plan(bundleID: String?, engine: WebEngine, isBrowser: Bool, excluded: Set<String>, own: String = AppIdentity.bundleID) -> Plan {
        guard let bundleID, engine == .chromium, bundleID != own, !excluded.contains(bundleID), !neverPrime.contains(bundleID) else { return .never }
        return isBrowser ? .proactive : .onDemand
    }
}
