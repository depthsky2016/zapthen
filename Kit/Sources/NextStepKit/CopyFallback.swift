import AppKit

/// 取词兜底：AX 读不到选区的 App（按 App 逐个开启，默认关）。
/// 触发一次「编辑 → 拷贝」，读出剪贴板里的字，再把剪贴板原样还原。
/// 触发动作由调用方注入（App 层用辅助功能按菜单项，不合成按键）；这里只管状态和还原，所以可以单测。
public protocol PasteboardLike: AnyObject {
    var changeCount: Int { get }
    func snapshot() -> [[String: Data]]
    func restore(_ items: [[String: Data]])
    func string() -> String?
}

public final class SystemPasteboard: PasteboardLike {
    private let pb: NSPasteboard
    public init(_ pb: NSPasteboard = .general) { self.pb = pb }
    public var changeCount: Int { pb.changeCount }
    public func snapshot() -> [[String: Data]] {
        (pb.pasteboardItems ?? []).map { item in
            var d: [String: Data] = [:]
            for t in item.types { if let data = item.data(forType: t) { d[t.rawValue] = data } }
            return d
        }
    }
    public func restore(_ items: [[String: Data]]) {
        pb.clearContents()
        let objs: [NSPasteboardItem] = items.map { d in
            let it = NSPasteboardItem()
            for (t, data) in d { it.setData(data, forType: NSPasteboard.PasteboardType(t)) }
            return it
        }
        if !objs.isEmpty { pb.writeObjects(objs) }
    }
    public func string() -> String? { pb.string(forType: .string) }
}

public enum CopyFallback {
    public enum Failure: Error, Equatable { case triggerFailed, clipboardUnchanged, notText }

    /// `trigger` 返回 false 表示没找到可按的拷贝菜单；`pause` 在两次检查之间等一小会儿（测试里传空）。
    public static func read(pasteboard pb: PasteboardLike, trigger: () -> Bool, pause: () -> Void = { Thread.sleep(forTimeInterval: 0.03) },
                            maxChecks: Int = 10) -> Result<String, Failure> {
        let saved = pb.snapshot()
        let before = pb.changeCount
        guard trigger() else { return .failure(.triggerFailed) }
        var checks = 0
        while pb.changeCount == before, checks < maxChecks { pause(); checks += 1 }
        guard pb.changeCount != before else { return .failure(.clipboardUnchanged) }
        let text = pb.string()
        pb.restore(saved)                    // 无论读到什么，都还原用户原来的剪贴板
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .failure(.notText) }
        return .success(text)
    }
}
