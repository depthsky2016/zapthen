import AppKit
import NextStepKit

/// 离屏文本框夹具：NSTextView 放在一个从不上屏的窗口里，按 ExpansionTarget 暴露给替换逻辑（等价于辅助功能路径读写的那几个属性）
final class TextViewTarget: ExpansionTarget {
    let tv: NSTextView
    init(_ tv: NSTextView) { self.tv = tv }
    var fieldText: String? { tv.string }
    var selection: NSRange? { tv.selectedRange() }
    func setSelection(_ r: NSRange) -> Bool { tv.setSelectedRange(r); return tv.selectedRange() == r }
    func replaceSelection(with s: String) -> Bool { tv.insertText(s, replacementRange: tv.selectedRange()); return true }
}

/// 读不到文字的目标（Electron、终端一类）
private final class BlindTarget: ExpansionTarget {
    var fieldText: String? { nil }
    var selection: NSRange? { nil }
    func setSelection(_ r: NSRange) -> Bool { false }
    func replaceSelection(with s: String) -> Bool { false }
}

/// `--expand-selftest`（卡 18）：片段缩写展开的纯逻辑与替换计划自检。**不装键盘监听、不合成任何按键、不起界面（文本框在一个从不上屏的窗口里）、
/// 不读写通用剪贴板**，跑完直接 exit。用 `open -g -j --stdout <文件> -a Zapthen --args --expand-selftest` 启动（不要直接执行二进制）。
/// 输出 JSON；全部通过退出码 0，否则 1。运行前后 `NSPasteboard.general.changeCount` 必须不变。
extension SelfTest {
    static func runExpand() {
        let pbBefore = NSPasteboard.general.changeCount
        var checks: [[String: Any]] = []
        func check(_ name: String, _ ok: Bool, _ detail: String = "") { checks.append(["name": name, "ok": ok, "detail": detail]) }

        // 引擎：缓冲、边界、后缀、退格、重置
        var e = ExpansionEngine(entries: [AbbrEntry(id: "a", abbr: ";dd"), AbbrEntry(id: "b", abbr: "addr")])
        check("engine-hit", e.feed(.chars(";d")) == nil && e.feed(.chars("d"))?.id == "a")
        check("engine-clears-after-hit", e.buffer.isEmpty)
        check("engine-word-boundary", e.feed(.chars("xaddr")) == nil && e.feed(.chars(" addr"))?.id == "b")
        _ = e.feed(.reset)
        check("engine-backspace", e.feed(.chars(";d")) == nil && e.feed(.backspace) == nil && e.feed(.chars("d")) == nil && e.feed(.chars("d"))?.id == "a")
        _ = e.feed(.chars(";d")); _ = e.feed(.reset)
        check("engine-reset", e.feed(.chars("d")) == nil)
        _ = e.feed(.chars(String(repeating: "z", count: 40)))
        check("engine-buffer-capped-16", e.buffer.count == SnippetAbbr.maxLength, "\(e.buffer.count)")
        check("engine-space-clears", e.feed(.chars(";d d")) == nil)

        // 占位符
        let pinned = Date(timeIntervalSince1970: 1_793_000_000)
        let r = SnippetTemplate.render("日期{date} 时间{time} 剪贴板{clipboard}{cursor}完{cursor}", now: pinned, clipboard: { "CLIP" })
        check("template-placeholders", r.text.contains("CLIP") && !r.text.contains("{") && r.cursorOffset != nil, r.text)
        check("template-cursor-first-only", r.cursorOffset == (r.text as NSString).range(of: "完").location)

        // 离屏文本框：替换 / 光标 / 撤销
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 320, height: 120), styleMask: [.titled], backing: .buffered, defer: true)
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        tv.isEditable = true; tv.allowsUndo = true
        window.contentView?.addSubview(tv)
        let target = TextViewTarget(tv)
        tv.string = "你好 ;dd"
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        let rendered = SnippetTemplate.render("地址：上海{cursor}市")
        let um = window.undoManager
        um?.groupsByEvent = false
        um?.beginUndoGrouping()
        let outcome = ExpansionPlanner.apply(abbr: ";dd", rendered: rendered, to: target)
        um?.endUndoGrouping()
        check("replace-outcome", outcome == .replaced, "\(outcome)")
        check("replace-text", tv.string == "你好 地址：上海市", tv.string)
        check("replace-cursor", tv.selectedRange() == NSRange(location: 3 + (("地址：上海") as NSString).length, length: 0), "\(tv.selectedRange())")
        um?.undo()
        check("undo-back-to-abbr", tv.string == "你好 ;dd", tv.string)

        tv.string = "hello ;d"; tv.setSelectedRange(NSRange(location: 8, length: 0))
        check("mismatch-untouched", ExpansionPlanner.apply(abbr: ";dd", rendered: rendered, to: target) == .mismatch && tv.string == "hello ;d")
        tv.string = "abc ;dd"; tv.setSelectedRange(NSRange(location: 4, length: 3))
        check("selection-skipped", ExpansionPlanner.apply(abbr: ";dd", rendered: rendered, to: target) == .mismatch && tv.string == "abc ;dd")
        check("blind-target-unsupported", ExpansionPlanner.apply(abbr: ";dd", rendered: rendered, to: BlindTarget()) == .unsupported)

        let pbAfter = NSPasteboard.general.changeCount
        check("pasteboard-unchanged", pbBefore == pbAfter, "\(pbBefore)→\(pbAfter)")
        let failed = checks.filter { ($0["ok"] as? Bool) != true }
        let out: [String: Any] = ["expand-selftest": failed.isEmpty ? "PASS" : "FAIL", "total": checks.count, "failed": failed.map { $0["name"] ?? "" }, "checks": checks]
        if let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]), let text = String(data: data, encoding: .utf8) { print(text) }
        fflush(stdout)
        exit(failed.isEmpty ? 0 : 1)
    }
}
