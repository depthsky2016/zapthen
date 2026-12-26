import Foundation

// 卡 14（0.15.0）：积累层。Zapthen 里记下的所有东西统一成一种「条目」，AI 通过本机接口（zapthen-mcp）读取。
// 这个模块只依赖 Foundation 和 SQLite3：主 App 和命令行小程序 zapthen-mcp 共用同一份读写与协议代码。

public enum ItemKind: String, Sendable, CaseIterable, Codable {
    case clip, excerpt, note, selection
}

/// 条目的一个附件。`path` 相对于数据库所在目录（`~/Library/Application Support/Zapthen/`），例如 `attachments/2026-10/xxx.png`
public struct ItemAttachment: Codable, Equatable, Sendable {
    public var path: String
    public var type: String
    public var size: Int
    /// 卡 15：图片附件的像素宽高（旧附件没有）
    public var width: Int?
    public var height: Int?
    public init(path: String, type: String, size: Int, width: Int? = nil, height: Int? = nil) {
        self.path = path; self.type = type; self.size = size; self.width = width; self.height = height
    }
}

public struct ItemRecord: Equatable, Sendable, Identifiable {
    public var id: String
    public var kind: ItemKind
    public var text: String
    public var attachments: [ItemAttachment]
    /// 出处 App 的 bundle id（AI 写入的记为 `ai`）
    public var app: String?
    public var appName: String?
    public var url: String?
    public var title: String?
    public var created: Date
    public var updated: Date
    public var tags: [String]
    /// 附加信息，如选中后用了哪个动作（`action` / `rank`）
    public var extra: [String: String]

    public init(id: String = UUID().uuidString, kind: ItemKind, text: String, attachments: [ItemAttachment] = [],
                app: String? = nil, appName: String? = nil, url: String? = nil, title: String? = nil,
                created: Date = Date(), updated: Date? = nil, tags: [String] = [], extra: [String: String] = [:]) {
        self.id = id; self.kind = kind; self.text = text; self.attachments = attachments
        self.app = app; self.appName = appName; self.url = url; self.title = title
        self.created = created; self.updated = updated ?? created; self.tags = tags; self.extra = extra
    }

    /// 网址的主机名（去掉 `www.`），聚合「从哪些网站摘的」用
    public var site: String? { ItemRecord.host(of: url) }

    public static func host(of url: String?) -> String? {
        guard let url, let h = URL(string: url)?.host?.lowercased(), !h.isEmpty else { return nil }
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }
}

/// 查询条件（`search_items`）。`query` 里空白分隔的每一段都要命中（AND）。
public struct ItemQuery: Equatable, Sendable {
    /// 0.59.0：一次查询最多载入多少条。原来硬钳 200，会把保留期内的历史挡在窗口外；
    /// 放宽后仍只是「一次载入窗口」，不是存储上限，也不删数据。
    public static let maxLimit = 10_000
    /// 卡 15：剪贴板窗口的类型筛选（图片 = 带图片附件或「图片过大未保存」；链接 = 整条只有一个网址；文字 = 其余）
    public enum Shape: String, Sendable { case text, link, image }
    public var query: String?
    public var kind: ItemKind?
    public var shape: Shape?
    /// true = 只要固定的
    public var pinnedOnly = false
    /// 0.71.0：只要带这个标签的（剪贴板窗口顶部的标签）
    public var tag: String?
    public var app: String?
    public var site: String?
    public var since: Date?
    public var until: Date?
    public var limit: Int
    public init(query: String? = nil, kind: ItemKind? = nil, app: String? = nil, site: String? = nil,
                since: Date? = nil, until: Date? = nil, limit: Int = 20, shape: Shape? = nil, pinnedOnly: Bool = false) {
        self.query = query; self.kind = kind; self.app = app; self.site = site
        self.since = since; self.until = until; self.limit = limit; self.shape = shape; self.pinnedOnly = pinnedOnly
    }
}

public struct ItemSourceCount: Equatable, Sendable {
    public var name: String
    public var count: Int
}

public struct ItemSources: Equatable, Sendable {
    public var sites: [ItemSourceCount]
    public var apps: [ItemSourceCount]
    public var byKind: [String: Int]
}

/// 写入哪些内容不进条目（命中隐藏标记 / 敏感规则 / 「不弹小条的 App」）的判断在 NextStepKit 的 ClipPrivacy 里，这里只管存取。
public enum ItemsError: Error, Equatable {
    case open(String), sql(String), missingTable
}

public extension Notification.Name {
    /// 卡 19：笔记 / 摘录有增删改（不含剪贴板与选区条目）
    static let zapthenItemsDidChange = Notification.Name("zapthenItemsDidChange")
}
