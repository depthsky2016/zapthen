import Foundation
import ItemsCore

/// 哪些东西不进条目（卡 14）：命中隐藏标记 / 敏感规则的、来自「不弹小条的 App」（密码管理器等）的。
/// 隐藏标记在剪贴板记录器里已经拦过（`ClipPrivacy.isConcealed`），这里是文字本身和来源 App 两道。
public enum ItemPolicy {
    public static func allows(text: String, app: String?, excluded: Set<String>) -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if let app, excluded.contains(app) { return false }
        return ClipPrivacy.classify(text) == nil
    }

    /// 卡 15：图片条目只看来源 App（图片没有文字可查敏感形态）
    public static func allowsImage(app: String?, excluded: Set<String>) -> Bool {
        if let app, excluded.contains(app) { return false }
        return true
    }

    /// 来源 App 的显示名；`ai` 是 AI 通过接口写入的标记
    public static func appName(_ bundleID: String?) -> String? {
        guard let id = bundleID, !id.isEmpty else { return nil }
        return id == "ai" ? "AI" : AppNames.display(id)
    }
}

/// 附件文件：放在数据库所在目录的 `attachments/yyyy-mm/` 下，库里只存相对路径。单个上限 20 MB。
public struct AttachmentStore {
    public static let sizeLimit = 20 * 1024 * 1024
    public let root: URL
    public init(root: URL) { self.root = root }

    public func save(_ data: Data, ext: String = "png", type: String = "image/png", now: Date = Date(), calendar: Calendar = .current) -> ItemAttachment? {
        guard !data.isEmpty, data.count <= Self.sizeLimit else { return nil }
        let c = calendar.dateComponents([.year, .month], from: now)
        let rel = String(format: "attachments/%04d-%02d", c.year ?? 1970, c.month ?? 1)
        let dir = root.appendingPathComponent(rel, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let name = UUID().uuidString.lowercased() + "." + ext
            try data.write(to: dir.appendingPathComponent(name), options: .atomic)
            return ItemAttachment(path: rel + "/" + name, type: type, size: data.count)
        } catch { return nil }
    }

    public func url(for a: ItemAttachment) -> URL { root.appendingPathComponent(a.path) }

    public func remove(_ list: [ItemAttachment]) {
        for a in list { try? FileManager.default.removeItem(at: url(for: a)) }
    }
}
