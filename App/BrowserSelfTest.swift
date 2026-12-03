import AppKit
import ApplicationServices
import NextStepKit

/// `--browsers-selftest`（卡 16）：浏览器体检，只读。**不起界面、不连数据库、不读写剪贴板、不合成输入**，跑完直接 exit。
/// 用 `open -g -j --stdout <文件> -a Zapthen --args --browsers-selftest` 启动（不要直接执行二进制）。
/// ① 列出本机登记了 http / https 的 App 与名单里已装的浏览器：Bundle ID、内核、是否被识别为浏览器、辅助功能策略；
/// ② `--ax-probe=<Bundle ID>`：对一个正在运行的浏览器核对「打开 AXManualAccessibility 前后，窗口里有没有 AXWebArea」，
///    并读网页区的选中文字长度与地址的协议（不打印正文和网址本身）。
extension SelfTest {
    static func runBrowsers() {
        BrowserSupport.configure()
        let handlers = BrowserSupport.httpHandlerIDs()
        var ids = handlers
        for b in BrowserCatalog.all where NSWorkspace.shared.urlForApplication(withBundleIdentifier: b.bundleID) != nil { ids.insert(b.bundleID) }
        var rows: [[String: Any]] = []
        for id in ids.sorted() {
            let engine = BrowserSupport.engine(of: id)
            let isBrowser = BrowserCatalog.isBrowser(id)
            let plan = AccessibilityPolicy.plan(bundleID: id, engine: engine, isBrowser: isBrowser, excluded: Set(BarSettings().excluded))
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            rows.append(["bundle": id, "name": url.map { FileManager.default.displayName(atPath: $0.path) } ?? "?",
                         "httpHandler": handlers.contains(id), "inCatalog": BrowserCatalog.ids.contains(id), "engine": engine.rawValue,
                         "isBrowser": isBrowser, "axPlan": "\(plan)", "running": !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty])
        }
        var out: [String: Any] = ["browsers-selftest": "DONE", "trusted": AXIsProcessTrusted(), "rows": rows]
        if let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--ax-probe=") }) {
            out["axProbe"] = axProbe(bundleID: String(arg.dropFirst("--ax-probe=".count)))
        }
        if let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]), let text = String(data: data, encoding: .utf8) { print(text) }
        fflush(stdout)
        exit(0)
    }

    private static func axProbe(bundleID: String) -> [String: Any] {
        guard AXIsProcessTrusted() else { return ["error": "not-trusted"] }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return ["error": "not-running"] }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.5)
        func attr(_ el: AXUIElement, _ name: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil }
        func webArea(_ el: AXUIElement, depth: Int, deadline: Date) -> AXUIElement? {
            guard depth > 0, Date() < deadline else { return nil }
            for c in (attr(el, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
                if (attr(c, kAXRoleAttribute) as? String) == "AXWebArea" { return c }
                if let f = webArea(c, depth: depth - 1, deadline: deadline) { return f }
            }
            return nil
        }
        func anyWebArea() -> AXUIElement? {
            for w in (attr(ax, kAXWindowsAttribute) as? [AXUIElement]) ?? [] { if let f = webArea(w, depth: SelectionReader.webAreaDepth, deadline: Date().addingTimeInterval(0.5)) { return f } }
            return nil
        }
        func window() -> AXUIElement? {
            if let w = attr(ax, kAXFocusedWindowAttribute) { return (w as! AXUIElement) }
            return (attr(ax, kAXWindowsAttribute) as? [AXUIElement])?.first
        }
        var out: [String: Any] = ["bundle": bundleID, "engine": BrowserSupport.engine(of: bundleID).rawValue]
        var names: CFArray?
        if AXUIElementCopyAttributeNames(ax, &names) == .success, let n = names as? [String] {
            out["appAttributes"] = n.filter { $0.contains("Accessib") || $0.contains("Enhanced") || $0.contains("Window") || $0.contains("Focus") }
        }
        out["windowCount"] = (attr(ax, kAXWindowsAttribute) as? [AXUIElement])?.count ?? -1
        out["hidden"] = app.isHidden
        guard let win0 = window() else { out["error"] = "no-window"; return out }
        func roles(_ el: AXUIElement, depth: Int) -> [String] {
            guard depth > 0 else { return [] }
            return ((attr(el, kAXChildrenAttribute) as? [AXUIElement]) ?? []).prefix(12).flatMap { c -> [String] in
                let r = attr(c, kAXRoleAttribute) as? String ?? "?"
                return [r] + roles(c, depth: depth - 1).map { "  " + $0 }
            }
        }
        out["windowTree"] = roles(win0, depth: 3)
        func enhanced() -> Int { (attr(ax, "AXEnhancedUserInterface") as? Bool).map { $0 ? 1 : 0 } ?? -1 }
        // 卡 59 `--ax-sim-close`：先把 AXEnhancedUserInterface 写成 false，模拟浏览器自己关掉网页辅助功能（只读写属性，不动窗口、鼠标、键盘）
        if CommandLine.arguments.contains("--ax-sim-close") {
            out["enhancedBeforeSimClose"] = enhanced()
            _ = AXUIElementSetAttributeValue(ax, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse)
            Thread.sleep(forTimeInterval: 1.0)
            out["enhancedAfterSimClose"] = enhanced()
        }
        let before = anyWebArea()
        out["webAreaBefore"] = before != nil
        // 新逻辑的读取路径：读不到网页区就当场重开，2.5 s 内每 250 ms 重读（和选中读取走同一个入口）
        let t0 = Date()
        let r = BrowserSupport.readEnsuringWeb(app, allowOnDemand: true) { WebAXProbe(value: nil as String?, webArea: anyWebArea() != nil) }
        out["reopens"] = r.report.reopens
        out["waitedMs"] = r.report.waitedMs
        out["timedOut"] = r.report.timedOut
        out["openHow"] = r.report.open?.how ?? "-"
        out["openCode"] = r.report.open.map { Int($0.code) } ?? 0
        out["enhancedAfterRead"] = enhanced()
        out["keeperIsOn"] = BrowserSupport.keeper.isOn(pid: app.processIdentifier)
        let found = r.probe.webArea ? anyWebArea() : nil
        out["webAreaAfter"] = found != nil
        out["webAreaAppearedAfterSec"] = found != nil ? (Date().timeIntervalSince(t0) * 10).rounded() / 10 : -1
        if let f = found {
            let u = attr(f, kAXURLAttribute)
            let s = (u as? URL)?.absoluteString ?? (u as? String)
            out["webAreaURLScheme"] = s.flatMap { URL(string: $0)?.scheme } ?? "-"
            out["webAreaSelectedTextChars"] = (attr(f, kAXSelectedTextAttribute) as? String)?.count ?? -1
        }
        // 卡 59 `--ax-sidefx`：设 true 之后几秒内，读回值与窗口状态（全屏 / 最小化 / 窗口数 / 位置大小 / 屏幕上的窗口）有没有变化。只读。
        if CommandLine.arguments.contains("--ax-sidefx") {
            func snapshot() -> [String: Any] {
                let wins = (attr(ax, kAXWindowsAttribute) as? [AXUIElement]) ?? []
                let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
                let mine = list.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == app.processIdentifier }
                var snap: [String: Any] = ["axWindows": wins.count, "cgWindows": mine.count, "enhanced": enhanced(),
                                           "cgBounds": mine.map { "\($0[kCGWindowBounds as String] ?? "-") a=\($0[kCGWindowAlpha as String] ?? "-") l=\($0[kCGWindowLayer as String] ?? "-")" }.sorted()]
                if let w = window() {
                    snap["fullScreen"] = (attr(w, "AXFullScreen") as? Bool).map { $0 ? 1 : 0 } ?? -1
                    snap["minimized"] = (attr(w, kAXMinimizedAttribute) as? Bool).map { $0 ? 1 : 0 } ?? -1
                    var p = CGPoint.zero, sz = CGSize.zero
                    if let pv = attr(w, kAXPositionAttribute) { AXValueGetValue(pv as! AXValue, .cgPoint, &p) }
                    if let sv = attr(w, kAXSizeAttribute) { AXValueGetValue(sv as! AXValue, .cgSize, &sz) }
                    snap["posSize"] = "\(Int(p.x)),\(Int(p.y)) \(Int(sz.width))x\(Int(sz.height))"
                }
                return snap
            }
            var samples: [[String: Any]] = [snapshot()]
            for _ in 0..<3 {
                _ = BrowserSupport.keeper.reopen(pid: app.processIdentifier, style: .browser)
                Thread.sleep(forTimeInterval: 1.0)
                samples.append(snapshot())
            }
            let keysEqual = samples.dropFirst().allSatisfy { snap in
                ["axWindows", "cgWindows", "fullScreen", "minimized", "posSize"].allSatisfy { k in "\(snap[k] ?? "-")" == "\(samples[0][k] ?? "-")" }
            }
            out["sidefxSamples"] = samples.map { s in s.mapValues { "\($0)" } }
            out["sidefxWindowStateUnchanged"] = keysEqual
        }
        if let focused = attr(ax, kAXFocusedUIElementAttribute) {
            let el = focused as! AXUIElement
            out["focusedRole"] = attr(el, kAXRoleAttribute) as? String ?? "-"
            out["focusedSelectedTextChars"] = (attr(el, kAXSelectedTextAttribute) as? String)?.count ?? -1
        } else { out["focusedRole"] = "none" }
        return out
    }
}
