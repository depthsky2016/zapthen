import Foundation

// 0.33.0（卡 33）：文件架在面板、文件架视图、访达动作里共用的纯逻辑——一行文件的材料、行内菜单（动作 / 发送…）、搜索命中、发送选项。
// 没有 AppKit：单测直接测候选、菜单按键、搜索命中、遥测对应。

/// 一个文件在界面上要用的全部（App 层按索引 + 实际路径生成；Kit 不碰系统）
public struct ShelfFileRef: Equatable, Sendable, Identifiable {
    public let id: String
    public let area: ShelfArea
    public let displayName: String
    public let fileName: String
    public let path: String
    /// 记着原位置（临时「挪回原处」才有）
    public let hasOriginal: Bool
    public let sizeText: String
    public let ageText: String
    /// 临时里放满了设置的天数
    public let isOld: Bool
    public let localOnly: Bool
    /// 0.44.0（卡 45）：在文件架里吗。搜索来源给的文件不在架里，菜单里多一项「放进文件架」，没有架内专属的动作（拖出以外的挪动 / 改名）
    public let isOnShelf: Bool

    public init(id: String, area: ShelfArea, displayName: String, fileName: String, path: String, hasOriginal: Bool = false,
                sizeText: String = "", ageText: String = "", isOld: Bool = false, localOnly: Bool = false, isOnShelf: Bool = true) {
        self.id = id; self.area = area; self.displayName = displayName; self.fileName = fileName; self.path = path
        self.hasOriginal = hasOriginal; self.sizeText = sizeText; self.ageText = ageText; self.isOld = isOld; self.localOnly = localOnly
        self.isOnShelf = isOnShelf
    }

    /// 0.44.0：搜索来源给的一个文件 / 文件夹（不在文件架里）；id 就是路径
    public init(searchPath path: String, name: String) {
        self.init(id: path, area: .temp, displayName: name, fileName: (path as NSString).lastPathComponent, path: path, isOnShelf: false)
    }

    public init(entry e: ShelfEntry, url: URL, now: Date, oldDays: Int) {
        self.init(id: e.id, area: e.area, displayName: e.displayName, fileName: e.fileName, path: url.path,
                  hasOriginal: e.originalPath != nil, sizeText: ShelfText.sizeText(e.size),
                  ageText: ShelfText.ageText(e, now: now, oldDays: oldDays),
                  isOld: e.area == .temp && now.timeIntervalSince(e.addedAt) >= TimeInterval(oldDays) * 86_400, localOnly: e.localOnly)
    }

    /// 行右边的小字：常用写大小（只存本机的加一句）；临时写「放了 7 天」或多久前
    public var detail: String {
        switch area {
        case .favorite: return localOnly ? sizeText + " · " + L("只存本机") : sizeText
        case .temp: return ageText
        }
    }

    /// 面板搜索结果行右边：所在格 + 小字
    public var searchDetail: String { area.title + (detail.isEmpty ? "" : " · " + detail) }

    public var url: URL { URL(fileURLWithPath: path) }
}

extension ShelfStore {
    /// 界面用的列表（带真实路径）。`oldDays` 是设置里「放满几天提示」
    public func refs(now: Date = Date(), oldDays: Int = ShelfConfig.defaultOldDays) -> [ShelfFileRef] {
        (list(.favorite) + list(.temp)).map { ShelfFileRef(entry: $0, url: url(of: $0), now: now, oldDays: oldDays) }
    }
}

// MARK: - 动作

public enum ShelfAction: Equatable, Sendable {
    case send, drag, reveal, copyPath, moveToFavorite, moveBack, rename
    /// 0.44.0（卡 45 统一文件动作）：打开、放进文件架、空格预览——文件架里的文件和搜索来源给的文件共用
    case open, putOnShelf, preview
    /// 0.44.0（卡 46）：搜索来源给的文件，展开末尾的「设置…」（打开设置 → 随手面板 → 搜索范围，入口规则和卡 44 的小工具一致）
    case searchSettings
    /// 0.48.0（卡 50）：普通搜索里同名的那个文件，展开里的「只搜文件」
    case scopeOnly

    public var title: String {
        switch self {
        case .open: L("打开")
        case .putOnShelf: L("收进文件架")
        case .preview: L("预览")
        case .searchSettings: L("设置…")
        case .scopeOnly: L("只搜文件")
        case .send: L("发送…")
        case .drag: L("拖出")
        case .reveal: L("在访达中显示")
        case .copyPath: L("复制路径")
        case .moveToFavorite: L("挪到常用")
        case .moveBack: L("挪回原处")
        case .rename: L("改名")
        }
    }

    public var symbol: String {
        switch self {
        case .open: "arrow.up.right.square"
        case .putOnShelf: "tray.and.arrow.down"
        case .preview: "eye"
        case .searchSettings: "gearshape"
        case .scopeOnly: "magnifyingglass"
        case .send: "paperplane"
        case .drag: "hand.draw"
        case .reveal: "folder"
        case .copyPath: "doc.on.doc"
        case .moveToFavorite: "star"
        case .moveBack: "arrow.uturn.backward"
        case .rename: "pencil"
        }
    }

    public var detail: String { self == .drag ? L("按住拖到对话里") : self == .preview ? L("空格") : "" }

    /// 这几个文件能做的动作，按顺序。多选时只留对一批文件有意义的。
    /// 0.44.0：统一文件动作——凡是「一个文件」，不管来自文件架、文件搜索还是最近项目，前面一律是
    /// 打开 · 发送… ·（拖出）· 在访达中显示 ·（放进文件架）· 复制路径 · 预览，后面才是文件架里专属的（挪到常用 / 挪回原处 / 改名）。
    /// 预览要面板里就地画缩略图，所以由 `previewable` 控制（文件架窗口里没有）
    public static func actions(for refs: [ShelfFileRef], previewable: Bool = false, searchSettings: Bool = false, scopeOnly: Bool = false) -> [ShelfAction] {
        guard let first = refs.first else { return [] }
        if refs.count > 1 {
            var out: [ShelfAction] = [.open, .send, .reveal, .copyPath]
            if refs.allSatisfy({ $0.area == .temp && $0.isOnShelf }) { out.append(.moveToFavorite) }
            return out
        }
        let tail: [ShelfAction] = previewable ? [.copyPath, .preview] : [.copyPath]
        guard first.isOnShelf else { return [.open, .send, .reveal, .putOnShelf] + tail + (scopeOnly ? [.scopeOnly] : []) + (searchSettings ? [.searchSettings] : []) }
        switch first.area {
        case .temp: return [.open, .send, .drag, .reveal] + tail + [.moveToFavorite] + (first.hasOriginal ? [.moveBack] : [])
        case .favorite: return [.open, .send, .drag, .reveal] + tail + [.rename]
        }
    }

    /// 对应的遥测方式；不算「出去」的（发送在选了路线时记、挪到常用记成放入、改名不记）返回 nil
    public var outMethod: TelemetryEvent.ShelfOutMethod? {
        switch self {
        case .drag: .drag
        case .reveal: .reveal
        case .copyPath: .copyPath
        case .moveBack: .moveBack
        case .send, .moveToFavorite, .rename, .open, .putOnShelf, .preview, .searchSettings, .scopeOnly: nil
        }
    }
}

extension SendOptions {
    /// 文件的「发送…」：最近用过的聊天 App（最多 3 个；只写文件进剪贴板、只贴不回车）→ 系统共享。文件不出二维码
    public static func buildForFiles(chats: [ChatTarget]) -> [SendOption] {
        var out = chats.prefix(ChatAppCatalog.limit).map {
            SendOption(route: .chat(bundleID: $0.bundleID), title: L("发到 %@", $0.name), symbol: "paperplane", appBundleID: $0.bundleID)
        }
        out.append(SendOption(route: .share, title: L("系统共享…"), symbol: "square.and.arrow.up"))
        return out
    }

    /// 文件发送的遥测方式
    public static func shelfMethod(_ route: SendRoute) -> TelemetryEvent.ShelfOutMethod {
        switch route {
        case .chat: .sendChat
        case .share, .qr, .extra: .share
        }
    }
}

extension TelemetryEvent.ShelfAreaValue {
    /// 一批文件跨了两格就记 mixed
    public static func of(_ refs: [ShelfFileRef]) -> TelemetryEvent.ShelfAreaValue {
        let areas = Set(refs.map(\.area))
        if areas.count > 1 { return .mixed }
        return areas.first == .favorite ? .favorite : .temp
    }
}

// MARK: - 行内菜单（面板搜索结果行和文件架视图共用）

/// 一行（或一批多选）文件展开后的菜单：先是动作列表，选「发送…」后换成发送选项。纯值类型，按键直接喂进来，返回要做的事
public struct ShelfMenu: Equatable, Sendable {
    public enum Mode: Equatable, Sendable { case actions, send }
    public enum Event: Equatable, Sendable {
        case none
        /// 收起菜单
        case close
        case perform(ShelfAction, ids: [String])
        case send(SendRoute, ids: [String])
        /// 这个键菜单不管
        case unhandled
    }

    public var ids: [String]
    public var mode: Mode
    public var actions: [ShelfAction]
    public var sendOptions: [SendOption]
    public var cursor: Int

    public init(refs: [ShelfFileRef], chats: [ChatTarget], startWithSend: Bool, previewable: Bool = false, searchSettings: Bool = false, scopeOnly: Bool = false) {
        ids = refs.map(\.id)
        actions = ShelfAction.actions(for: refs, previewable: previewable, searchSettings: searchSettings, scopeOnly: scopeOnly)
        sendOptions = SendOptions.buildForFiles(chats: chats)
        mode = startWithSend ? .send : .actions
        cursor = 0
    }

    public var count: Int { mode == .actions ? actions.count : sendOptions.count }

    public mutating func handle(_ k: HomeKey) -> Event {
        guard !k.command, !k.option, !k.control else { return .unhandled }
        switch k.keyCode {
        case 126:                                    // ↑
            if cursor > 0 { cursor -= 1; return .none }
            return .close
        case 125:                                    // ↓
            if cursor < count - 1 { cursor += 1 }
            return .none
        case 36, 76:                                 // 回车
            return choose(cursor)
        case 53, 123, 48:                            // Esc / ← / Tab：发送选项先退回动作列表，再收起
            if mode == .send { mode = .actions; cursor = 0; return .none }
            return .close
        default: return .unhandled
        }
    }

    public mutating func choose(_ index: Int) -> Event {
        switch mode {
        case .actions:
            guard actions.indices.contains(index) else { return .none }
            if actions[index] == .send { mode = .send; cursor = 0; return .none }
            cursor = index
            return .perform(actions[index], ids: ids)
        case .send:
            guard sendOptions.indices.contains(index) else { return .none }
            cursor = index
            return .send(sendOptions[index].route, ids: ids)
        }
    }
}

// MARK: - 搜索

public enum ShelfSearch {
    /// 面板命令「文件架」的搜索别名
    public static let commandNames = ["文件架", "暂存", "临时文件", "常用文件", "文件暂存", "shelf", "file shelf", "files shelf", "temp files", "favorite files"]

    /// 搜索框里的字能不能去匹配文件：中文一个字就够，字母要两个以上（免得一个字母把文件塞满结果）
    public static func isSearchable(_ trimmed: String, normalized q: String) -> Bool {
        trimmed.unicodeScalars.contains(where: { $0.value > 0x2E80 }) || q.count >= 2
    }

    /// 显示名或文件名命中（含拼音）。返回命中的文件和分数（越高越靠前），最多 `limit` 条
    public static func match(query q: String, in refs: [ShelfFileRef], limit: Int = 5) -> [(ref: ShelfFileRef, score: Double)] {
        var hits: [(ShelfFileRef, Double)] = []
        for r in refs {
            let stem = (r.fileName as NSString).deletingPathExtension
            guard let tier = NameMatch.best(query: q, names: [r.displayName, stem, r.fileName]) else { continue }
            hits.append((r, min(tier, 88) + (r.area == .favorite ? 0.2 : 0)))
        }
        let sorted = hits.enumerated().sorted { $0.element.1 != $1.element.1 ? $0.element.1 > $1.element.1 : $0.offset < $1.offset }
        return sorted.prefix(limit).map { (ref: $0.element.0, score: $0.element.1) }
    }
}

/// 拖进来的东西哪些算数（拖到菜单栏主图标、拖进文件架视图共用）
public enum ShelfDrop {
    /// 过滤出能放进文件架的：必须是本机文件 URL；文件架自己目录里的不收（拖回自己没有意义）
    public static func accept(_ urls: [URL], store: ShelfStore) -> [URL] {
        urls.filter { $0.isFileURL && !store.isInsideShelf($0) }
    }

    /// 拖放时按住 ⌥ = 复制（临时默认移进来）
    public static func copies(optionHeld: Bool) -> Bool { optionHeld }
}
