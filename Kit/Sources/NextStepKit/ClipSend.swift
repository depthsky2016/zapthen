import Foundation

// 0.32.0（卡 32）：剪贴板里的东西发给别人。纯逻辑，没有 AppKit：单测直接测候选、选项、合并、发送步骤。
// 真正要改变的是「从看到剪贴板里的东西，到它出现在对方聊天框里」要几步：长按 → 选一条 →（发送…→ 选对话 App）。
// 误发零容忍：发到聊天 App 只做「写剪贴板 → 带到前台 → 按它『编辑 → 粘贴』菜单」，绝不按回车、不合成任何按键；回车留给用户。

// MARK: - 要发的是什么

public enum ClipPayloadKind: String, Equatable, Sendable { case text, url, image }

/// 一次发送（或拖出）的内容引用。不含正文，正文由 App 层按引用取（密钥片段永远不在里面）
public enum ClipPayload: Equatable, Sendable {
    /// 此刻系统剪贴板里的东西
    case current(ClipPayloadKind)
    /// 剪贴板历史里的一条或多条（多选）
    case history(ids: [Int64], kind: ClipPayloadKind)
    /// 一条不是密钥的常用片段
    case snippet(id: String)

    public var kind: ClipPayloadKind {
        switch self {
        case .current(let k): k
        case .history(_, let k): k
        case .snippet: .text
        }
    }

    public var count: Int {
        if case .history(let ids, _) = self { return ids.count }
        return 1
    }

    public var isMulti: Bool { count > 1 }
}

// MARK: - 发到哪里

public enum SendRoute: Equatable, Sendable {
    /// 最近用过的聊天 App
    case chat(bundleID: String)
    /// 系统共享菜单（隔空投送、信息、邮件、备忘录…系统给什么就是什么）
    case share
    /// 文字生成二维码，手机扫
    case qr
    /// 0.41.0：别的模块往「→ 展开」里登记的动作（文本变换「换格式」、钉在屏幕上）；参数是动作 id（`text.<变换 id>` / `pin`）
    case extra(String)
}

public struct ChatTarget: Equatable, Sendable, Identifiable {
    public let bundleID: String
    /// 显示名：运行时从 App 包里读，不在代码里写死
    public let name: String
    public var id: String { bundleID }
    public init(bundleID: String, name: String) { self.bundleID = bundleID; self.name = name }
}

public struct SendOption: Identifiable, Equatable, Sendable {
    public let route: SendRoute
    public let title: String
    public let symbol: String
    /// 聊天 App 用真图标：按这个 bundle id 取
    public let appBundleID: String?
    /// 0.41.0：只对文字有意义（转繁体、转拼音）；图片条目上不出现
    public let textOnly: Bool
    public var id: String {
        switch route {
        case .chat(let b): "chat-" + b
        case .share: "share"
        case .qr: "qr"
        case .extra(let e): "extra-" + e
        }
    }
    public init(route: SendRoute, title: String, symbol: String, appBundleID: String? = nil, textOnly: Bool = false) {
        self.route = route; self.title = title; self.symbol = symbol; self.appBundleID = appBundleID; self.textOnly = textOnly
    }
}

public enum SendOptions {
    /// 「发送…」展开后的几行：最近用过的聊天 App（最多 3 个）→ 系统共享 → 二维码（只对一段文字或网址，小工具「二维码」加载后才有）
    /// 0.41.0：`extras` 是别的模块登记的附加动作（已按插件加载状态筛过）；多选时不给（对一条才有意义），图片条目上只给不限文字的
    public static func build(payload: ClipPayload, chats: [ChatTarget], qrEnabled: Bool, extras: [SendOption] = []) -> [SendOption] {
        // 多张图没法一次贴进聊天框（剪贴板只放得下一张）：这时不给聊天 App，只给系统共享；拖动可以一起带走
        let chatsAllowed = !(payload.kind == .image && payload.isMulti)
        var out = (chatsAllowed ? chats : []).prefix(ChatAppCatalog.limit).map {
            SendOption(route: .chat(bundleID: $0.bundleID), title: L("发到 %@", $0.name), symbol: "paperplane", appBundleID: $0.bundleID)
        }
        out.append(SendOption(route: .share, title: L("系统共享…"), symbol: "square.and.arrow.up"))
        if qrEnabled, !payload.isMulti, payload.kind != .image {
            out.append(SendOption(route: .qr, title: L("生成二维码，手机扫"), symbol: "qrcode"))
        }
        if !payload.isMulti { out += extras.filter { !$0.textOnly || payload.kind != .image } }
        return out
    }

    /// 遥测：这次发送属于哪一种（method, target_kind）。不含内容、App 名
    public static func telemetry(_ route: SendRoute) -> (method: TelemetryEvent.ClipSendMethod, target: TelemetryEvent.ClipSendTarget) {
        switch route {
        case .chat: (.chat, .chat)
        case .share: (.share, .system)
        case .qr: (.qr, .none)
        case .extra: (.share, .none)         // 附加动作各记各的遥测（text_transform / pin_screen），App 层在走到这里之前就分流了
        }
    }
}

// MARK: - 最近用过的聊天 App

public enum ChatAppCatalog {
    /// 候选最多几个
    public static let limit = 3

    /// 名单在数据文件里（只存 bundle id，名字运行时从 App 包读）
    public static var bundleIDs: [String] {
        guard let url = Bundle.module.url(forResource: "ChatApps", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ids = obj["bundleIDs"] as? [String] else { return [] }
        return ids
    }

    /// 最近在前台出现过、且本机已安装的聊天 App：最近的在前，最多 `limit` 个。
    /// events 是前台切换记录（`Store.appUsage`）；`isInstalled` / `displayName` 由 App 层查系统，Kit 不碰 NSWorkspace
    public static func targets(events: [AppUsageEvent], catalog: [String] = ChatAppCatalog.bundleIDs, now: Date = Date(),
                               isInstalled: (String) -> Bool, displayName: (String) -> String?) -> [ChatTarget] {
        let allowed = Set(catalog)
        var last: [String: Date] = [:]
        for e in events where e.kind == .front && allowed.contains(e.bundle) {
            guard now.timeIntervalSince(e.at) <= RecentAppRanker.window, e.at.timeIntervalSince(now) < 60 else { continue }
            if (last[e.bundle] ?? .distantPast) < e.at { last[e.bundle] = e.at }
        }
        let ordered = last.keys.sorted { last[$0]! != last[$1]! ? last[$0]! > last[$1]! : $0 < $1 }
        var out: [ChatTarget] = []
        for b in ordered where isInstalled(b) {
            guard let name = displayName(b), !name.isEmpty else { continue }
            out.append(ChatTarget(bundleID: b, name: name))
            if out.count == limit { break }
        }
        return out
    }
}

// MARK: - 多段文字合并

public enum ClipMerge {
    /// 合并贴出的连接符：换行（卡 32 定的）
    public static let separator = "\n"

    /// 多条文字按顺序用连接符连成一段；每条去掉首尾的空行，空条目丢掉
    public static func join(_ texts: [String], separator: String = ClipMerge.separator) -> String {
        texts.map { $0.trimmingCharacters(in: .newlines) }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: separator)
    }
}

// MARK: - 发到聊天 App 的步骤

/// 「编辑 → 粘贴」菜单项按下的结果（和 App 层 `SelectionReader.EditResult` 一一对应）
public enum PasteMenuResult: Equatable, Sendable { case done, disabled, notFound }

/// 发送只有这三类动作，没有按键。环境（写剪贴板、带前台、按菜单）由 App 层实现，单测换成记录器
@MainActor
public protocol ChatSendEnvironment: AnyObject {
    /// 把要发的内容写进剪贴板（带自有标记，不进剪贴板历史）
    func writeClipboard() -> Bool
    /// 把那个 App 带到前台；它没在运行返回 false
    func activate(bundleID: String) async -> Bool
    /// 按那个 App 的「编辑 → 粘贴」菜单项
    func pasteViaMenu(bundleID: String) async -> PasteMenuResult
}

public enum ChatSendOutcome: Equatable, Sendable {
    /// 已经贴进对方的输入框（没有按回车，回车留给你）
    case pasted
    /// 内容在剪贴板里，没能自动贴进去（App 没在运行 / 菜单不可用 / 没聚焦输入框）
    case copiedOnly
}

@MainActor
public enum ChatSender {
    /// 提示用户的那一句：不静默失败
    public static var copiedOnlyMessage: String { L("已复制，切到对话里按 ⌘V") }

    /// 写剪贴板 → 带前台 → 按「编辑 → 粘贴」。绝不按回车、不合成按键。
    public static func send(to bundleID: String, env: ChatSendEnvironment) async -> ChatSendOutcome {
        guard env.writeClipboard() else { return .copiedOnly }
        guard await env.activate(bundleID: bundleID) else { return .copiedOnly }
        return await env.pasteViaMenu(bundleID: bundleID) == .done ? .pasted : .copiedOnly
    }
}

// MARK: - 拖出

/// 拖出去的一项：文字，或一个文件（图片拖出的是图片文件）
public enum ClipDragItem: Equatable, Sendable {
    case text(String)
    case file(URL)
}

// MARK: - 首页剪贴板那一行的材料

/// 展开后「最近 9 条」里的一条
public struct RecentClipItem: Equatable, Sendable, Identifiable {
    public let id: Int64
    public let title: String
    public let detail: String
    public let isImage: Bool
    public init(id: Int64, title: String, detail: String, isImage: Bool) { self.id = id; self.title = title; self.detail = detail; self.isImage = isImage }

    /// 历史（新的在前）→ 展开后的最近 9 条。第一条就是此刻剪贴板里的这一份时跳过（它已经是上面那一行了）
    public static func recent(from clips: [ClipItem], currentText: String?, currentIsImage: Bool, now: Date, limit: Int = ClipSendConfig.recentLimit) -> [RecentClipItem] {
        var list = clips
        if let first = list.first {
            let isCurrent = currentIsImage ? first.image != nil : (currentText != nil && first.image == nil && first.text == currentText)
            if isCurrent { list.removeFirst() }
        }
        return list.prefix(limit).map { c in
            if let img = c.image {
                return RecentClipItem(id: c.id, title: img.tooLarge ? L("图片过大未保存") : L("图片 %@", img.sizeText), detail: ClipListModel.detail(app: c.app, at: c.timestamp, now: now), isImage: true)
            }
            return RecentClipItem(id: c.id, title: ClipListModel.oneLine(c.text, 40), detail: ClipListModel.detail(app: c.app, at: c.timestamp, now: now), isImage: false)
        }
    }
}

/// 面板首页剪贴板那一行要用的材料（App 层查好传进来；Kit 不碰系统）
public struct ClipSendConfig: Equatable, Sendable {
    /// 光标在输入框里、能直接贴。判定和长按路由是同一个结果（`PressRouter.allowsPaste`）
    public var inField: Bool
    public var chats: [ChatTarget]
    public var qrEnabled: Bool
    public var recent: [RecentClipItem]
    /// 0.41.0：「→ 展开」里的附加动作（换格式、钉在屏幕上）
    public var extras: [SendOption]
    /// 展开后最多列几条最近复制的
    public static let recentLimit = 9
    public init(inField: Bool, chats: [ChatTarget] = [], qrEnabled: Bool = false, recent: [RecentClipItem] = [], extras: [SendOption] = []) {
        self.inField = inField; self.chats = chats; self.qrEnabled = qrEnabled; self.recent = recent; self.extras = extras
    }

    /// 非输入框里：剪贴板那一行的默认动作是「发送…」，不是没地方可贴的「粘贴」
    public var defaultsToSend: Bool { !inField }
}

extension PressRouter {
    /// 这条长按路线算不算「光标在输入框里、能贴」：只有输入框（粘贴列表那条路）。
    /// 随手面板剪贴板行的默认动作、粘贴列表顶部的「贴到：…」都问这一个函数，不另写一套判定
    public static func allowsPaste(_ route: PressRoute) -> Bool { route == .editableList }

    /// 用快捷键叫出面板时：只知道焦点是不是在可编辑文字上，按同一套路由规则折算
    public static func routeForHotkey(frontApp: String?, focusEditable: Bool, fileCount: Int = 0) -> PressRoute {
        route(PressContext(frontApp: frontApp, target: focusEditable ? .editable : .nothing, focusEditable: focusEditable, fileCount: fileCount))
    }
}

extension ClipPayloadKind {
    /// 一段文字是不是只有一个网址
    public static func of(text: String) -> ClipPayloadKind {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !t.isEmpty && !t.contains(where: \.isWhitespace) && Provenance.cleanURL(t) != nil ? .url : .text
    }
}

/// 面板命令「发送剪贴板里的内容…」的搜索别名
public enum ClipSendCommand {
    public static let names = ["发送", "发送剪贴板", "发给别人", "发给", "分享剪贴板", "send", "share", "send clipboard", "share clipboard"]
}
