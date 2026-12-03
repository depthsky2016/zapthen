import Foundation
import ItemsCore

// 卡 14：快捷笔记。面板里打一句话，回车 / ⌘回车 / ⌥回车记成一条 note。纯逻辑，剪贴板内容由 App 层读好传进来。

public enum NoteVia: String, Sendable { case enter, cmdEnter = "cmd_enter", optEnter = "opt_enter" }

/// 「刚复制的」：2 分钟内的文字 / 链接 / 图片（App 层读剪贴板，没有或过期传 .none）
public enum RecentClipboard: Equatable {
    case none
    case text(String)
    /// PNG 数据
    case image(Data)
}

public struct NoteDraft: Equatable {
    public var text: String
    /// 带上的是一个链接时，这里是干净的链接
    public var url: String?
    public var image: Data?
    /// 刚复制的是图片但超过 20 MB，没带上
    public var imageTooLarge = false
    public init(text: String, url: String? = nil, image: Data? = nil, imageTooLarge: Bool = false) {
        self.text = text; self.url = url; self.image = image; self.imageTooLarge = imageTooLarge
    }
}

public enum QuickNote {
    /// 「刚复制的」多新算数：与入口面板一致
    public static let freshness: TimeInterval = 120

    public static func isFresh(changedAt: Date?, now: Date) -> Bool {
        guard let at = changedAt, now >= at else { return false }
        return now.timeIntervalSince(at) <= freshness
    }

    /// 「记一下」那一行提示里的刚复制内容：压成一行、截短
    public static func preview(_ text: String, limit: Int = 12) -> String { ClipListModel.oneLine(text, limit) }

    /// 笔记正文 = 输入的字；⌥回车带上刚复制的：链接接在后面（另起一行），文字另起一行，图片存成附件。
    /// 命中敏感规则的文字不带；空白输入返回 nil。
    public static func compose(query: String, clip: RecentClipboard, withClip: Bool) -> NoteDraft? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return nil }
        guard withClip else { return NoteDraft(text: q) }
        switch clip {
        case .none:
            return NoteDraft(text: q)
        case .text(let raw):
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, ClipPrivacy.classify(t) == nil else { return NoteDraft(text: q) }
            if !t.contains(where: \.isWhitespace), let link = Provenance.cleanURL(t) {
                return NoteDraft(text: q + "\n" + link, url: link)
            }
            return NoteDraft(text: q + "\n" + t)
        case .image(let data):
            guard data.count <= AttachmentStore.sizeLimit else { return NoteDraft(text: q, imageTooLarge: true) }
            return NoteDraft(text: q, image: data)
        }
    }
}
