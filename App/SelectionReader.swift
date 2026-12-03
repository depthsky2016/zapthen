import AppKit
import ApplicationServices
import NextStepKit

/// 用辅助功能接口读当前选中文本。热键路径读不到就报错；小条路径可对指定 App 走「编辑 → 拷贝」兜底。
enum SelectionReader {
    struct Result { var text: String; var app: String?; var url: String? }
    enum Failure: Error {
        case notTrusted, nothingSelected
        var message: String {
            switch self {
            case .notTrusted: L("需要先授予辅助功能权限：系统设置 → 隐私与安全性 → 辅助功能 → 打开 Zapthen，然后再按一次快捷键。")
            case .nothingSelected: L("读不到选中的文字。这个 App 可能不暴露选区（终端、部分 Electron 应用）。可以在设置里为它开启「拷贝兜底」。")
            }
        }
    }

    /// 小条用的读取结果：给状态机的 ReadResult，加上来源 App 和页面地址
    /// engine / axOn / detail 只给诊断日志用（`SelectionVerdict`）；detail 是比 reason 更细的原因代码
    struct BarRead { var result: SelectionDetector.ReadResult; var app: String?; var url: String?; var editable = false
                     var engine: WebEngine = .other; var axOn = false; var detail: String?
                     var reopens = 0; var waitedMs = 0 }

    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func requestTrust() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    // MARK: 热键路径

    static func read() -> Swift.Result<Result, Failure> {
        guard AXIsProcessTrusted() else { return .failure(.notTrusted) }
        let front = NSWorkspace.shared.frontmostApplication
        if let r = axSelectedPrimed(front: front).text {
            return .success(Result(text: r, app: front?.bundleIdentifier, url: documentURL(of: front)))
        }
        return .failure(.nothingSelected)
    }

    // MARK: 小条路径（在后台线程调用）

    /// 点在这些控件上的拖动不是选文字（拖滚动条、拖按钮、拖标题栏之类）
    private static let nonTextRoles: Set<String> = [
        "AXButton", "AXScrollBar", "AXToolbar", "AXMenuBar", "AXMenuBarItem", "AXMenuItem", "AXMenuButton", "AXMenu",
        "AXSlider", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXIncrementor", "AXSplitter", "AXDockItem",
        "AXGrowArea", "AXValueIndicator", "AXTabGroup",
    ]

    /// downPoint 是鼠标按下点（Cocoa 屏幕坐标）。allowCopyFallback 为 true 且该 App 已开启兜底时，AX 读不到再试「拷贝」。
    static func readForBar(downPoint: CGPoint, copyFallbackApps: Set<String>, allowCopyFallback: Bool) -> BarRead {
        guard AXIsProcessTrusted() else { return BarRead(result: .unavailable(reason: "not-trusted"), app: nil, url: nil) }
        let front = NSWorkspace.shared.frontmostApplication
        let app = front?.bundleIdentifier
        let url = documentURL(of: front)
        let engine = BrowserSupport.engine(of: app)
        var reopens = 0, waitedMs = 0
        func done(_ r: SelectionDetector.ReadResult, editable: Bool = false, detail: String? = nil) -> BarRead {
            BarRead(result: r, app: app, url: url, editable: editable, engine: engine, axOn: BrowserSupport.isAXOn(front), detail: detail,
                    reopens: reopens, waitedMs: waitedMs)
        }

        if let role = roleAt(cocoaPoint: downPoint), nonTextRoles.contains(role) {
            return done(.ignored(reason: "non-text-target"))
        }
        if focusedIsSecure(front: front) {
            return done(.ignored(reason: "secure-field"))
        }
        let probe = axSelectedPrimed(front: front)
        reopens = probe.reopens; waitedMs = probe.waitedMs
        if let text = probe.text {
            // 整篇文档全选之类：不是「选了个词句要做下一步」，也避免把几 MB 文字塞进分类和数据库
            if text.count > 20_000 { return done(.ignored(reason: "too-long")) }
            return done(.text(text), editable: focusedIsEditable(front: front))
        }
        if allowCopyFallback, let app, copyFallbackApps.contains(app), let front {
            switch CopyFallback.read(pasteboard: SystemPasteboard(), trigger: { pressCopyMenu(pid: front.processIdentifier) }) {
            case .success(let text): return done(.text(text))
            case .failure(let why): return done(.empty(reason: "copy-\(why)"))
            }
        }
        return done(.empty(reason: "no-selection"), detail: probe.why)
    }

    // MARK: AX 小工具

    /// 读选区，并说明读不到的原因：no-focus（没有焦点元素）/ no-text-attr（焦点元素不提供选中文字）/ empty-text（有属性但没选）。
    /// 焦点元素读不到时，再到窗口里的网页区（AXWebArea）上读一次——Chromium 的选区有时挂在网页区上。
    private static func axSelectedProbe(front: NSRunningApplication?) -> (text: String?, why: String, webArea: Bool) {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.3)
        var roots: [AXUIElement] = [system]
        if let front {
            let a = AXUIElementCreateApplication(front.processIdentifier)
            AXUIElementSetMessagingTimeout(a, 0.3)
            roots.append(a)
        }
        var why = "no-focus"
        for root in roots {
            guard let focused = attribute(root, kAXFocusedUIElementAttribute) else { continue }
            let el = focused as! AXUIElement
            if let text = attribute(el, kAXSelectedTextAttribute) as? String {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return (trimmed, "text", false) }
                why = "empty-text"
            } else if why == "no-focus" {
                why = "no-text-attr"
            }
        }
        var webArea = false
        if let front, BrowserSupport.engine(of: front.bundleIdentifier) == .chromium {
            let axApp = AXUIElementCreateApplication(front.processIdentifier)
            AXUIElementSetMessagingTimeout(axApp, 0.3)
            let web = attribute(axApp, kAXFocusedWindowAttribute).flatMap {
                findElement(in: $0 as! AXUIElement, role: "AXWebArea", depth: webAreaDepth, deadline: Date().addingTimeInterval(0.3))
            }
            webArea = web != nil
            if let text = web.flatMap({ attribute($0, kAXSelectedTextAttribute) as? String }) {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return (trimmed, "text", true) }
            } else if web == nil, why != "empty-text" {
                why = "no-web-area"          // 前台窗口里没有网页区：网页辅助功能树没建出来（或被浏览器自己关了）
            }
        }
        return (nil, why, webArea)
    }

    /// 读选区；读不到、焦点窗口里也没有网页区，且前台是 Chromium / Electron 内核的 App 时，按策略重开它的辅助功能接口，
    /// 在 2.5 s 内每 250 ms 重读（卡 59：网页辅助功能会被浏览器自己关掉，不能假设开过就一直开着）。
    private static func axSelectedPrimed(front: NSRunningApplication?) -> (text: String?, why: String, reopens: Int, waitedMs: Int) {
        var why = "no-focus"
        let r = BrowserSupport.readEnsuringWeb(front, allowOnDemand: true) {
            let p = axSelectedProbe(front: front)
            why = p.why
            return WebAXProbe(value: p.text, webArea: p.webArea)
        }
        return (r.probe.value, why, r.report.reopens, r.report.waitedMs)
    }

    /// 焦点在可编辑的输入框里（文本框 / 文本区 / 可写选区）：剪切、粘贴才有意义
    private static func focusedIsEditable(front: NSRunningApplication?) -> Bool {
        guard let front else { return false }
        let a = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(a, 0.3)
        guard let focused = attribute(a, kAXFocusedUIElementAttribute) else { return false }
        let el = focused as! AXUIElement
        if let role = attribute(el, kAXRoleAttribute) as? String, ["AXTextField", "AXTextArea", "AXComboBox"].contains(role) { return true }
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(el, kAXSelectedTextAttribute as CFString, &settable) == .success && settable.boolValue
    }

    private static func focusedIsSecure(front: NSRunningApplication?) -> Bool {
        guard let front else { return false }
        let a = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(a, 0.3)
        guard let focused = attribute(a, kAXFocusedUIElementAttribute) else { return false }
        let el = focused as! AXUIElement
        return (attribute(el, kAXSubroleAttribute) as? String) == "AXSecureTextField"
    }

    private static func roleAt(cocoaPoint p: CGPoint) -> String? {
        guard let primary = NSScreen.screens.first else { return nil }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.3)
        var el: AXUIElement?
        let ay = primary.frame.height - p.y            // Cocoa 原点在左下，AX 在左上
        guard AXUIElementCopyElementAtPosition(system, Float(p.x), Float(ay), &el) == .success, let el else { return nil }
        return attribute(el, kAXRoleAttribute) as? String
    }

    // MARK: 按住不动（卡 08）：读鼠标下的元素

    /// 鼠标按下点下面是什么
    enum PointTarget: Equatable {
        case secure                     // 密码框：永不读
        case ownWindow                  // Zapthen 自己的小条 / 面板
        case editable                   // 输入框：出粘贴列表
        case text(String)               // 不可编辑但有字：出「复制这段字」
        case link(url: String, title: String?)   // 链接（卡 11）：出「复制标题和链接」
        case nothing                    // 读不到字
    }

    /// 路由判定用的种类（去掉附带的文字和网址）
    static func kind(of t: PointTarget) -> PressTargetKind {
        switch t {
        case .secure: .secure
        case .ownWindow: .ownWindow
        case .editable: .editable
        case .text: .text
        case .link: .link
        case .nothing: .nothing
        }
    }

    private static let editableRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]
    /// 这些元素上的字不是用户想复制的（Dock 图标名、菜单项、滚动条…）
    private static let noCopyRoles: Set<String> = [
        "AXDockItem", "AXMenuBarItem", "AXMenuBar", "AXMenuItem", "AXMenu", "AXScrollBar", "AXSplitter", "AXGrowArea",
        "AXValueIndicator", "AXToolbar", "AXWindow", "AXApplication",
    ]

    /// 在后台线程调用。downPoint 是 Cocoa 屏幕坐标。
    static func targetAt(cocoaPoint p: CGPoint) -> PointTarget {
        guard AXIsProcessTrusted(), let primary = NSScreen.screens.first else { return .nothing }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.3)
        var found: AXUIElement?
        let axY = primary.frame.height - p.y
        guard AXUIElementCopyElementAtPosition(system, Float(p.x), Float(axY), &found) == .success, let el = found else { return .nothing }
        var pid: pid_t = 0
        if AXUIElementGetPid(el, &pid) == .success, pid == getpid() { return .ownWindow }
        AXUIElementSetMessagingTimeout(el, 0.3)
        let role = attribute(el, kAXRoleAttribute) as? String
        let subrole = attribute(el, kAXSubroleAttribute) as? String
        if subrole == "AXSecureTextField" { return .secure }
        if let role, editableRoles.contains(role) || (subrole.map(editableRoles.contains) ?? false) { return .editable }
        if let link = linkAt(el) { return .link(url: link.url, title: link.title) }
        var settable: DarwinBoolean = false
        if AXUIElementIsAttributeSettable(el, kAXValueAttribute as CFString, &settable) == .success, settable.boolValue { return .editable }
        if let role, noCopyRoles.contains(role) { return .nothing }
        if let t = ownText(el, role: role) { return .text(t) }
        // 自身没有字：往上找最多 2 层，要么祖先本身是静态文字，要么祖先下面压在鼠标点上的静态文字
        var current = el
        for _ in 0..<2 {
            guard let parent = attribute(current, kAXParentAttribute) else { break }
            let up = parent as! AXUIElement
            AXUIElementSetMessagingTimeout(up, 0.3)
            if (attribute(up, kAXRoleAttribute) as? String) == "AXStaticText", let t = ownText(up, role: "AXStaticText") { return .text(t) }
            for child in children(of: up).prefix(16) where (attribute(child, kAXRoleAttribute) as? String) == "AXStaticText" {
                if frame(of: child, axPoint: CGPoint(x: p.x, y: axY)), let t = ownText(child, role: "AXStaticText") { return .text(t) }
            }
            current = up
        }
        return .nothing
    }

    /// 鼠标下的元素自己是链接，或 3 层内的祖先是链接（按在链接文字上时，命中的通常是链接里的 AXStaticText）。
    /// 网址读 `AXURL`，只收 http(s)；标题取链接自己的 AXTitle / AXDescription，没有就把子元素的文字拼起来（最多 2 层）。
    private static func linkAt(_ start: AXUIElement) -> (url: String, title: String?)? {
        var current: AXUIElement? = start
        for _ in 0..<4 {
            guard let el = current else { return nil }
            AXUIElementSetMessagingTimeout(el, 0.3)
            if (attribute(el, kAXRoleAttribute) as? String) == "AXLink" {
                let v = attribute(el, kAXURLAttribute)
                guard let url = (v as? URL)?.absoluteString ?? (v as? String), url.lowercased().hasPrefix("http") else { return nil }
                return (url, linkTitle(el))
            }
            current = attribute(el, kAXParentAttribute).map { $0 as! AXUIElement }
        }
        return nil
    }

    private static func linkTitle(_ link: AXUIElement) -> String? {
        for name in [kAXTitleAttribute, kAXDescriptionAttribute] {
            if let s = attribute(link, name) as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return s }
        }
        var parts: [String] = []
        func collect(_ el: AXUIElement, depth: Int) {
            guard depth > 0, parts.count < 20 else { return }
            for child in children(of: el).prefix(20) {
                if let v = attribute(child, kAXValueAttribute) as? String, !v.isEmpty { parts.append(v) }
                else { collect(child, depth: depth - 1) }
            }
        }
        collect(link, depth: 2)
        let joined = parts.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? nil : joined
    }

    /// 元素自己的字。卡 13 起按角色白名单判断（`PointTextPolicy`）：文字类角色读 AXValue → AXTitle → AXDescription，
    /// 容器、列表、网页区域这类角色只认 AXValue 字符串（桌面这种描述是「桌面」的容器不再被当成字）。
    private static func ownText(_ el: AXUIElement, role: String?) -> String? {
        let decision = PointTextPolicy.decide(role: role, value: attribute(el, kAXValueAttribute) as? String,
                                              title: attribute(el, kAXTitleAttribute) as? String,
                                              description: attribute(el, kAXDescriptionAttribute) as? String)
        if case .text(let t) = decision { return t }
        return nil
    }

    /// `--underMouse-selftest` 用：读某个点下的元素，返回角色、子角色、三个属性是否有字，以及 targetAt 的判定。只读，不改任何东西。
    static func diagnose(cocoaPoint p: CGPoint) -> [String: Any] {
        guard AXIsProcessTrusted(), let primary = NSScreen.screens.first else { return ["trusted": AXIsProcessTrusted(), "target": "nothing(not-trusted)"] }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.5)
        var found: AXUIElement?
        let axY = primary.frame.height - p.y
        var out: [String: Any] = ["trusted": true, "cocoaPoint": "\(Int(p.x)),\(Int(p.y))", "axPoint": "\(Int(p.x)),\(Int(axY))"]
        guard AXUIElementCopyElementAtPosition(system, Float(p.x), Float(axY), &found) == .success, let el = found else {
            out["element"] = "none"; out["target"] = describe(targetAt(cocoaPoint: p)); return out
        }
        AXUIElementSetMessagingTimeout(el, 0.5)
        var pid: pid_t = 0
        _ = AXUIElementGetPid(el, &pid)
        let owner = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "?"
        func len(_ name: String) -> Int { (attribute(el, name) as? String)?.count ?? 0 }
        out["ownerApp"] = owner
        out["role"] = attribute(el, kAXRoleAttribute) as? String ?? "-"
        out["subrole"] = attribute(el, kAXSubroleAttribute) as? String ?? "-"
        out["valueChars"] = len(kAXValueAttribute)
        out["titleChars"] = len(kAXTitleAttribute)
        out["descriptionChars"] = len(kAXDescriptionAttribute)
        out["target"] = describe(targetAt(cocoaPoint: p))
        return out
    }

    private static func describe(_ t: PointTarget) -> String {
        switch t {
        case .secure: "secure"
        case .ownWindow: "ownWindow"
        case .editable: "editable"
        case .text(let s): "text(\(s.count) chars)"
        case .link: "link"
        case .nothing: "nothing"
        }
    }

    private static func frame(of el: AXUIElement, axPoint pt: CGPoint) -> Bool {
        var pos = CGPoint.zero, size = CGSize.zero
        guard let pv = attribute(el, kAXPositionAttribute), let sv = attribute(el, kAXSizeAttribute),
              AXValueGetValue(pv as! AXValue, .cgPoint, &pos), AXValueGetValue(sv as! AXValue, .cgSize, &size) else { return false }
        return CGRect(origin: pos, size: size).insetBy(dx: -2, dy: -2).contains(pt)
    }

    /// 输入框里光标的位置（Cocoa 坐标，光标行下沿）；读不到返回 nil，调用方改用鼠标位置
    static func caretPoint() -> CGPoint? {
        guard AXIsProcessTrusted(), let primary = NSScreen.screens.first, let front = NSWorkspace.shared.frontmostApplication else { return nil }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.3)
        guard let focused = attribute(app, kAXFocusedUIElementAttribute) else { return nil }
        let el = focused as! AXUIElement
        guard let range = attribute(el, kAXSelectedTextRangeAttribute) else { return nil }
        var bounds: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(el, kAXBoundsForRangeParameterizedAttribute as CFString, range, &bounds) == .success,
              let b = bounds else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(b as! AXValue, .cgRect, &rect), rect.width.isFinite, rect.height > 0, rect.height < 200 else { return nil }
        return CGPoint(x: rect.minX, y: primary.frame.height - rect.maxY)
    }

    enum EditCommand: String { case copy = "C", cut = "X", paste = "V" }
    enum EditResult { case done, disabled, notFound }

    /// 对来源 App 的当前选区执行「编辑」菜单里的剪切 / 粘贴（按菜单项，不合成按键，不激活本 App）。
    /// 不能用时（比如网页正文里不能剪切）返回 .disabled，由调用方提示。
    static func performEdit(_ cmd: EditCommand, bundleID: String?) -> EditResult {
        guard AXIsProcessTrusted() else { return .notFound }
        let app = bundleID.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first } ?? NSWorkspace.shared.frontmostApplication
        guard let app else { return .notFound }
        switch pressMenu(pid: app.processIdentifier, char: cmd.rawValue) {
        case .some(true): return .done
        case .some(false): return .disabled
        case .none: return .notFound
        }
    }

    private static func pressCopyMenu(pid: pid_t) -> Bool { pressMenu(pid: pid, char: "C") ?? false }

    /// 在目标 App 的菜单栏里找「⌘+字母」菜单项并按下。语言无关：认 cmdChar 且只带 ⌘。
    /// 返回 nil = 没找到这个菜单项；false = 找到但不可用 / 按失败；true = 已按下。
    private static func pressMenu(pid: pid_t, char: String) -> Bool? {
        let a = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(a, 0.5)
        guard let bar = attribute(a, kAXMenuBarAttribute) else { return nil }
        for top in children(of: bar as! AXUIElement) {
            for menu in children(of: top) {
                for item in children(of: menu) {
                    guard let ch = attribute(item, "AXMenuItemCmdChar" ) as? String, ch.uppercased() == char else { continue }
                    let mods = (attribute(item, "AXMenuItemCmdModifiers") as? NSNumber)?.intValue ?? -1
                    guard mods == 0 else { continue }
                    if (attribute(item, kAXEnabledAttribute) as? Bool) == false { return false }
                    return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
                }
            }
        }
        return nil
    }

    private static func children(of el: AXUIElement) -> [AXUIElement] {
        (attribute(el, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    private static func attribute(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, name as CFString, &value) == .success ? value : nil
    }

    // MARK: 出处（摘录 / flomo / 备忘录）

    /// 前台窗口的标题和页面地址，点动作那一刻在后台线程现读（不拖慢小条弹出）。
    /// 地址：先 AXDocument；没有就在窗口里找 AXWebArea 读 AXURL（最多 16 层、总共 0.3 s）。
    /// 内嵌 Chromium 的 App（微信文章页 = WeChatAppEx）默认不建网页的辅助功能树，窗口里只有标签栏：
    /// 先打开它的辅助功能接口（`primeWebAccessibility`），再等最多 1.5 s 让网页区出现；Chromium 浏览器走 `BrowserSupport.foregrounded` / `readEnsuringWeb`（同一个 `WebAXKeeper`）。
    /// 标题：网页区自己的标题比窗口标题准（微信窗口标题恒为「微信 (窗口)」），窗口标题不含网页标题时用网页的。
    /// 只有来源 App 此刻仍在前台才读，免得把别的窗口的标题当成出处。`source` 只给诊断日志用。
    static func pageInfo(bundleID: String?) -> (title: String?, url: String?, source: String) {
        // 0.32.0：没有来源 App 就不读（以前 nil 会去读当时前台的任意 App，面板里打的字因此带上了浏览器新标签页的标题）
        guard let bundleID else { return (nil, nil, "no-app") }
        guard AXIsProcessTrusted(), let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier == bundleID else { return (nil, nil, "not-front") }
        let r = readPage(of: front, waitForWebArea: true)
        return (r.title, r.url, r.source)
    }

    /// 卡 09「刚才看的那页」：App 刚切走时读它的前台窗口（此刻它已不是前台，所以不做 not-front 检查）。
    /// 不等网页区出现（内嵌网页宿主没准备好就读不到，下次再说），免得每次离开微信都耗 1.5 s。
    /// 另返回窗口标题原文，用来判断无痕窗口。
    static func pageSnapshot(of app: NSRunningApplication) -> (windowTitle: String?, title: String?, url: String?, source: String) {
        guard AXIsProcessTrusted() else { return (nil, nil, nil, "not-trusted") }
        return readPage(of: app, waitForWebArea: false)
    }

    private static func readPage(of app: NSRunningApplication, waitForWebArea: Bool) -> (windowTitle: String?, title: String?, url: String?, source: String) {
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(axApp, 0.3)
        guard let winRef = attribute(axApp, kAXFocusedWindowAttribute) else { return (nil, nil, nil, "no-window") }
        let win = winRef as! AXUIElement
        let title = attribute(win, kAXTitleAttribute) as? String
        // 地址兜底顺序见 PageAddress.resolve：AXDocument → 网页区 AXURL → 地址栏文本框 → 窗口标题
        var cand = PageAddress.Candidates(document: attribute(win, kAXDocumentAttribute) as? String)
        if let r = PageAddress.resolve(cand) { return (title, title, r.url, r.source) }
        func merged(_ web: (url: String, title: String?)) -> String? {
            guard let wt = web.title?.trimmingCharacters(in: .whitespacesAndNewlines), !wt.isEmpty else { return title }
            if let title, title.contains(wt) { return title }
            return wt
        }
        if let web = webArea(in: win, depth: webAreaDepth, deadline: Date().addingTimeInterval(0.3)) { return (title, merged(web), web.url, "webarea") }
        // 网页区不在（辅助功能被浏览器自己关了，或还没建）：重开后等它出现。内嵌网页宿主（微信）最多 1.5 s；Chromium 浏览器最多 0.8 s
        let embeddedHost = waitForWebArea && primeWebAccessibility(for: app.bundleIdentifier)
        var reopenedBrowser = false
        if waitForWebArea, !embeddedHost, let r = BrowserSupport.reopenForPage(app) { reopenedBrowser = r }
        let waitLimit: TimeInterval = embeddedHost ? 1.5 : (reopenedBrowser ? 0.8 : 0)
        var waited = false
        if waitLimit > 0 {
            waited = true
            let until = Date().addingTimeInterval(waitLimit)
            while Date() < until {
                Thread.sleep(forTimeInterval: 0.15)
                if let web = webArea(in: win, depth: webAreaDepth, deadline: Date().addingTimeInterval(0.3)) { return (title, merged(web), web.url, "webarea-primed") }
            }
        }
        cand.addressField = addressFieldValue(in: win)
        cand.windowTitle = title
        if let r = PageAddress.resolve(cand) { return (title, title, r.url, r.source) }
        return (title, title, nil, waited ? "webarea-timeout" : "none")
    }

    /// 窗口里（网页区以外）第一个值像网址的文本框，一般就是地址栏。最多 6 层、总共 0.3 s；不进网页区，免得读到网页里的输入框。
    private static func addressFieldValue(in win: AXUIElement) -> String? {
        let deadline = Date().addingTimeInterval(0.3)
        var found: String?
        func walk(_ el: AXUIElement, depth: Int) {
            guard found == nil, depth > 0 else { return }
            for child in children(of: el) {
                if found != nil || Date() >= deadline { return }
                let role = attribute(child, kAXRoleAttribute) as? String
                if role == "AXWebArea" { continue }
                if role == "AXTextField" || role == "AXComboBox" {
                    if let v = attribute(child, kAXValueAttribute) as? String, PageAddress.looksLikeAddress(v) != nil { found = v; return }
                    continue
                }
                walk(child, depth: depth - 1)
            }
        }
        walk(win, depth: 6)
        return found
    }

    /// 在窗口里找第一个指定角色的元素（不进已命中元素的子树）。最多 depth 层、到 deadline 为止。
    /// 找网页区往下搜的层数。Edge 实测网页区在第 11 层（窗口 → 工具栏 / 侧栏 / 分组层层包着），原来只找 6 层，
    /// 焦点不在网页里时（`no-web-area`，约三成选中读不到）永远找不到；整棵树只有一百多个元素，16 层遍历约 0.03 s，另有 0.3 s 总时限兜底。
    static let webAreaDepth = 16

    private static func findElement(in el: AXUIElement, role: String, depth: Int, deadline: Date) -> AXUIElement? {
        guard depth > 0, Date() < deadline else { return nil }
        for child in children(of: el) {
            if Date() >= deadline { return nil }
            if (attribute(child, kAXRoleAttribute) as? String) == role { return child }
            if let found = findElement(in: child, role: role, depth: depth - 1, deadline: deadline) { return found }
        }
        return nil
    }

    /// 入口面板用：前台窗口的标题和 `AXDocument`（http 网址或 file:// 路径都原样给），后台线程调用
    static func frontDocument() -> (app: String?, title: String?, document: String?) {
        guard AXIsProcessTrusted(), let front = NSWorkspace.shared.frontmostApplication else { return (nil, nil, nil) }
        let axApp = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(axApp, 0.3)
        guard let winRef = attribute(axApp, kAXFocusedWindowAttribute) else { return (front.bundleIdentifier, nil, nil) }
        let win = winRef as! AXUIElement
        return (front.bundleIdentifier, attribute(win, kAXTitleAttribute) as? String, attribute(win, kAXDocumentAttribute) as? String)
    }

    // MARK: 访达里选中的文件（卡 17）

    /// 访达里选中的文件，用辅助功能读（`AXSelectedRows` / `AXSelectedChildren`，每项的 `AXURL` 是文件引用，解成路径），
    /// 不用 Apple 事件，不会弹自动化授权。后台线程调用，最多 0.8 秒。
    /// 先读前台窗口（列表 / 图标 / 分栏 / 画廊视图）；窗口里没有选中项再读桌面（桌面是访达 App 下的一块滚动区，不在任何窗口里）。
    static func finderSelection(limit: Int = ImageTools.maxSelection) -> [URL] {
        guard AXIsProcessTrusted(), let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == "com.apple.finder",
              front.processIdentifier != getpid() else { return [] }
        let axApp = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(axApp, 0.4)
        let deadline = Date().addingTimeInterval(0.8)
        var out: [URL] = []
        if let win = attribute(axApp, kAXFocusedWindowAttribute) {
            collectSelectedFiles(win as! AXUIElement, depth: 10, deadline: deadline, into: &out)
        }
        if out.isEmpty {
            for c in children(of: axApp) where (attribute(c, kAXRoleAttribute) as? String) == "AXScrollArea" {
                collectSelectedFiles(c, depth: 6, deadline: deadline, into: &out)
            }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.path).inserted && FileManager.default.fileExists(atPath: $0.path) }.prefix(limit).map { $0 }
    }

    /// 鼠标正压着的文件（窗口里的图标 / 行 / 桌面图标）。按住右键时访达收不到那次按下，压着的文件不一定在选区里，要单独认。
    /// 从鼠标下的元素往上找最多 7 层：带 `AXURL` 的元素，或一行（`AXRow`）里带 `AXURL` 的单元格。后台线程调用。
    static func finderFileUnder(cocoaPoint p: CGPoint) -> URL? {
        guard AXIsProcessTrusted(), let primary = NSScreen.screens.first, let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier == "com.apple.finder" else { return nil }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.3)
        var found: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(p.x), Float(primary.frame.height - p.y), &found) == .success, var cur = found else { return nil }
        var pid: pid_t = 0
        guard AXUIElementGetPid(cur, &pid) == .success, pid == front.processIdentifier else { return nil }
        for _ in 0..<7 {
            AXUIElementSetMessagingTimeout(cur, 0.3)
            let role = attribute(cur, kAXRoleAttribute) as? String
            if role == "AXRow", let u = fileURL(in: cur, depth: 3) { return u.isFileURL && FileManager.default.fileExists(atPath: u.path) ? u : nil }
            if let u = fileURL(of: cur) { return FileManager.default.fileExists(atPath: u.path) ? u : nil }
            if let role, finderListRoles.contains(role) || role == "AXScrollArea" || role == "AXWindow" { return nil }
            guard let parent = attribute(cur, kAXParentAttribute) else { return nil }
            cur = parent as! AXUIElement
        }
        return nil
    }

    /// 焦点在可编辑的文字上：改名中的文件名框、搜索框、路径栏、普通输入框。访达里按住右键时，这时才按文字处理
    static func focusedIsEditableText(front: NSRunningApplication?) -> Bool {
        guard let front else { return false }
        let a = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(a, 0.3)
        guard let focused = attribute(a, kAXFocusedUIElementAttribute) else { return false }
        let el = focused as! AXUIElement
        let role = attribute(el, kAXRoleAttribute) as? String
        let sub = attribute(el, kAXSubroleAttribute) as? String
        if sub == "AXSecureTextField" { return false }
        if let role, editableRoles.contains(role) { return true }
        if let sub, editableRoles.contains(sub) { return true }
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(el, kAXValueAttribute as CFString, &settable) == .success && settable.boolValue
    }

    private static func fileURL(of el: AXUIElement) -> URL? {
        guard let v = attribute(el, kAXURLAttribute) else { return nil }
        let u = (v as? URL) ?? (v as? String).flatMap(URL.init(string:))
        guard let u, u.isFileURL else { return nil }
        return (u as NSURL).filePathURL ?? u            // 访达给的是 file:///.file/id=… 形式的文件引用
    }

    private static func fileURL(in el: AXUIElement, depth: Int) -> URL? {
        if let u = fileURL(of: el) { return u }
        guard depth > 0 else { return nil }
        for c in children(of: el).prefix(8) { if let u = fileURL(in: c, depth: depth - 1) { return u } }
        return nil
    }

    private static let finderListRoles: Set<String> = ["AXOutline", "AXList", "AXTable", "AXBrowser"]
    /// 桌面：AXScrollArea「桌面」→ AXGroup（带 AXSelectedChildren）→ 每个图标是带 AXURL 的 AXImage（2026-10-30 在本机用只读脚本实测）
    private static let finderSelectionRoles: Set<String> = finderListRoles.union(["AXGroup"])
    private static let finderContainerRoles: Set<String> = ["AXSplitGroup", "AXScrollArea", "AXGroup", "AXBrowser", "AXUnknown"]

    private static func collectSelectedFiles(_ el: AXUIElement, depth: Int, deadline: Date, into out: inout [URL]) {
        guard depth > 0, Date() < deadline else { return }
        let role = attribute(el, kAXRoleAttribute) as? String ?? ""
        if finderSelectionRoles.contains(role) {
            for name in ["AXSelectedRows", "AXSelectedChildren"] {
                if let sel = attribute(el, name) as? [AXUIElement], !sel.isEmpty {
                    for s in sel.prefix(ImageTools.maxSelection) { if let u = fileURL(in: s, depth: 4) { out.append(u) } }
                    break
                }
            }
        }
        // 只往容器里走；列表里的行、单元格不展开（目录里有上万项时不拖慢）
        guard role == "AXWindow" || finderContainerRoles.contains(role) else { return }
        for c in children(of: el) { collectSelectedFiles(c, depth: depth - 1, deadline: deadline, into: &out) }
    }

    /// 宿主 App → 它内嵌的 Chromium 进程（这些进程只在辅助功能客户端打开 AXEnhancedUserInterface 后才建网页树）
    private static let embeddedWebHosts: [String: [String]] = [
        "com.tencent.xinWeChat": ["com.tencent.xinWeChat.WeChatAppEx"],
    ]
    static func isEmbeddedHost(_ bundleID: String?) -> Bool { bundleID.map { embeddedWebHosts[$0] != nil } ?? false }

    /// 来源 App 是已知的内嵌网页宿主时，重开其网页进程的辅助功能接口（只写属性，不碰界面、不碰剪贴板），状态与时间逻辑和浏览器共用 `WebAXKeeper`。
    /// force = 无条件重开（微信到前台、读地址时网页区没出现）；否则距上次重开满 5 分钟才开（小条弹出、前台定时拍）。
    /// 返回 true = 这是宿主 App（调用方可以等网页区出现）。可在任意线程调用。
    @discardableResult
    static func primeWebAccessibility(for bundleID: String?, force: Bool = true) -> Bool {
        guard let bundleID, let helpers = embeddedWebHosts[bundleID], AXIsProcessTrusted() else { return false }
        for helper in helpers {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: helper) {
                let pid = app.processIdentifier
                let r = force ? BrowserSupport.keeper.reopen(pid: pid, style: .embeddedHost) : BrowserSupport.keeper.tick(pid: pid, style: .embeddedHost)
                if let r { Log.info("provenance", "内嵌网页辅助功能 \(helper) pid=\(pid) \(r.ok ? "已重开" : "打开失败") 返回码=\(r.code)") }
            }
        }
        return true
    }

    private static func webArea(in el: AXUIElement, depth: Int, deadline: Date) -> (url: String, title: String?)? {
        guard depth > 0, Date() < deadline else { return nil }
        for child in children(of: el) {
            if Date() >= deadline { return nil }
            if (attribute(child, kAXRoleAttribute) as? String) == "AXWebArea" {
                let v = attribute(child, kAXURLAttribute)
                let url = (v as? URL)?.absoluteString ?? (v as? String)
                if let url, url.hasPrefix("http") { return (url, attribute(child, kAXTitleAttribute) as? String) }
                continue
            }
            if let found = webArea(in: child, depth: depth - 1, deadline: deadline) { return found }
        }
        return nil
    }

    /// 尽力而为：Safari 等浏览器的窗口会暴露 AXDocument（当前页面地址）
    private static func documentURL(of app: NSRunningApplication?) -> String? {
        guard let app else { return nil }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(axApp, 0.3)
        guard let win = attribute(axApp, kAXFocusedWindowAttribute) else { return nil }
        let doc = attribute(win as! AXUIElement, kAXDocumentAttribute) as? String
        return doc?.hasPrefix("http") == true ? doc : nil
    }
}
