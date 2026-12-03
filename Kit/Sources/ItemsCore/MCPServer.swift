import Foundation

/// 本机 AI 接口：MCP（Model Context Protocol，2025-06-18 版）的最小 stdio 服务端。
/// JSON-RPC 2.0，每行一条消息；实现 `initialize`、`ping`、`tools/list`、`tools/call` 和 `notifications/initialized`。
/// 不依赖第三方包。读用只读连接，写（`remember`）只在那一个工具里开读写连接、单条事务。
public final class MCPServer {
    public static let protocolVersion = "2025-06-18"
    public static let supportedVersions: Set<String> = ["2025-06-18", "2025-03-26", "2024-11-05"]
    public static let serverVersion = "0.15.0"
    public static let disabledMessage = "已在 Zapthen 设置里关闭 (Disabled: \"Let AI read what I've saved\" is turned off in Zapthen Settings > AI)"
    public static let textLimit = 2000
    public static let toolNames = ["search_items", "recent_items", "get_item", "list_sources", "remember"]

    private let dbPath: String
    private let now: () -> Date
    private let calendar: Calendar

    /// ZAPTHEN_DB 指到别处（测试用）；没有就是 Zapthen 的正式库
    public static func defaultDBPath(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let p = environment["ZAPTHEN_DB"], !p.isEmpty { return p }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Zapthen/zapthen.sqlite").path
    }

    public init(dbPath: String, now: @escaping () -> Date = Date.init, calendar: Calendar = .current) {
        self.dbPath = dbPath; self.now = now; self.calendar = calendar
    }

    private var directory: URL { URL(fileURLWithPath: dbPath).deletingLastPathComponent() }

    // MARK: JSON-RPC

    /// 处理一行输入，返回要写回的一行（通知没有返回）
    public func handle(line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let obj = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)), let msg = obj as? [String: Any] else {
            return Self.encode(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
        }
        let id = msg["id"]
        guard let method = msg["method"] as? String else {
            // 客户端回的响应（我们没发过请求）：忽略
            return id == nil || msg["result"] != nil || msg["error"] != nil ? nil
                : Self.encode(["jsonrpc": "2.0", "id": id!, "error": ["code": -32600, "message": "Invalid Request"]])
        }
        guard let id else { return nil }                       // 通知（notifications/initialized 等）不回
        let params = msg["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize": return reply(id, initializeResult(params))
        case "ping": return reply(id, [:])
        case "tools/list": return reply(id, ["tools": Self.tools])
        case "tools/call": return callTool(id: id, params: params)
        default: return error(id, -32601, "Method not found: \(method)")
        }
    }

    private func initializeResult(_ params: [String: Any]) -> [String: Any] {
        let asked = params["protocolVersion"] as? String
        return [
            "protocolVersion": asked.flatMap { Self.supportedVersions.contains($0) ? $0 : nil } ?? Self.protocolVersion,
            "capabilities": ["tools": ["listChanged": false]],
            "serverInfo": ["name": "zapthen", "title": "Zapthen", "version": Self.serverVersion],
            "instructions": "Zapthen keeps everything the user copied, excerpted, selected or noted on this Mac, each with its source (app, web page URL and title, time). Use search_items to find things the user saw or saved before, list_sources to see where they came from, and remember to save a note for the user.",
        ]
    }

    private func reply(_ id: Any, _ result: [String: Any]) -> String { Self.encode(["jsonrpc": "2.0", "id": id, "result": result]) }
    private func error(_ id: Any, _ code: Int, _ message: String) -> String {
        Self.encode(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
    }

    private func callTool(id: Any, params: [String: Any]) -> String {
        guard let name = params["name"] as? String, Self.toolNames.contains(name) else {
            return error(id, -32602, "Unknown tool: \(params["name"] as? String ?? "")")
        }
        let args = params["arguments"] as? [String: Any] ?? [:]
        var outcome = "ok"
        var result: [String: Any]
        do {
            let db = try ItemsDB(path: dbPath, readOnly: true)
            guard db.aiAccessEnabled else { throw ToolError.disabled }
            result = try run(name, args, db)
        } catch let e as ToolError {
            switch e {
            case .disabled: outcome = "disabled"; result = Self.errorResult(Self.disabledMessage)
            case .invalid(let m): outcome = "error"; result = Self.errorResult(m)
            }
        } catch ItemsError.missingTable {
            outcome = "error"; result = Self.errorResult("Zapthen's item store is not ready yet. Open Zapthen 0.15.0 or later once, then try again.")
        } catch {
            outcome = "error"; result = Self.errorResult("\(error)")
        }
        McpCallLog.append(directory: directory, tool: name, result: outcome, at: now())
        return reply(id, result)
    }

    enum ToolError: Error { case disabled, invalid(String) }

    static func errorResult(_ message: String) -> [String: Any] {
        ["content": [["type": "text", "text": message]], "isError": true]
    }

    static func okResult(_ payload: [String: Any]) -> [String: Any] {
        ["content": [["type": "text", "text": encode(payload)]], "structuredContent": payload, "isError": false]
    }

    // MARK: 工具

    private func run(_ name: String, _ a: [String: Any], _ db: ItemsDB) throws -> [String: Any] {
        switch name {
        case "search_items":
            let since = try date(a, "since", endOfDay: false), until = try date(a, "until", endOfDay: true)
            let q = ItemQuery(query: string(a, "query"), kind: try kind(a), app: string(a, "app"), site: string(a, "site"),
                              since: since, until: until, limit: int(a, "limit") ?? 20)
            let items = try db.search(q)
            return Self.okResult(["count": items.count, "items": items.map { summary($0, db: db) }])
        case "recent_items":
            let items = try db.recent(kind: try kind(a), limit: int(a, "limit") ?? 20)
            return Self.okResult(["count": items.count, "items": items.map { summary($0, db: db) }])
        case "get_item":
            guard let id = string(a, "id") else { throw ToolError.invalid("Missing required argument: id") }
            guard let item = try db.item(id: id) else { throw ToolError.invalid("No item with id \(id)") }
            return Self.okResult(["item": full(item, db: db)])
        case "list_sources":
            let since = try date(a, "since", endOfDay: false)
            let s = try db.sources(since: since)
            var out: [String: Any] = [
                "sites": s.sites.map { ["site": $0.name, "count": $0.count] },
                "apps": s.apps.map { ["app": $0.name, "count": $0.count] },
                "by_kind": s.byKind,
            ]
            if let since { out["since"] = iso(since) }
            return Self.okResult(out)
        case "remember":
            guard let text = string(a, "text") else { throw ToolError.invalid("Missing required argument: text") }
            let tags = (a["tags"] as? [Any])?.compactMap { $0 as? String }.filter { !$0.isEmpty } ?? []
            let writer = try ItemsDB(path: dbPath, readOnly: false)
            let id = try writer.remember(text: text, tags: tags, url: string(a, "url"), title: string(a, "title"), at: now())
            return Self.okResult(["id": id, "kind": "note"])
        default:
            throw ToolError.invalid("Unknown tool: \(name)")
        }
    }

    private func summary(_ r: ItemRecord, db: ItemsDB) -> [String: Any] {
        var o: [String: Any] = ["id": r.id, "kind": r.kind.rawValue, "created": iso(r.created)]
        let chars = Array(r.text)
        if chars.count > Self.textLimit {
            o["text"] = String(chars.prefix(Self.textLimit)) + "…"
            o["truncated"] = true
            o["text_length"] = chars.count
        } else {
            o["text"] = r.text
        }
        o["app"] = r.app ?? NSNull()
        o["app_name"] = r.appName ?? NSNull()
        o["url"] = r.url ?? NSNull()
        o["title"] = r.title ?? NSNull()
        o["attachments"] = r.attachments.map { attachmentJSON($0, db: db) }
        return o
    }

    private func full(_ r: ItemRecord, db: ItemsDB) -> [String: Any] {
        [
            "id": r.id, "kind": r.kind.rawValue, "text": r.text, "created": iso(r.created), "updated": iso(r.updated),
            "app": r.app ?? NSNull(), "app_name": r.appName ?? NSNull(), "url": r.url ?? NSNull(), "title": r.title ?? NSNull(),
            "tags": r.tags, "extra": r.extra,
            "attachments": r.attachments.map { attachmentJSON($0, db: db) },
        ]
    }

    /// 卡 15：附件一律给原文件的绝对路径（图片还有像素宽高），AI 可以直接读图
    private func attachmentJSON(_ a: ItemAttachment, db: ItemsDB) -> [String: Any] {
        var o: [String: Any] = ["path": db.baseDirectory.appendingPathComponent(a.path).path, "type": a.type, "size": a.size]
        if let w = a.width { o["width"] = w }
        if let h = a.height { o["height"] = h }
        return o
    }

    // MARK: 参数

    private func string(_ a: [String: Any], _ key: String) -> String? {
        guard let s = a[key] as? String else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : s
    }

    private func int(_ a: [String: Any], _ key: String) -> Int? {
        if let n = a[key] as? Int { return n }
        if let d = a[key] as? Double { return Int(d) }
        return nil
    }

    private func kind(_ a: [String: Any]) throws -> ItemKind? {
        guard let s = string(a, "kind") else { return nil }
        guard let k = ItemKind(rawValue: s) else { throw ToolError.invalid("Invalid kind \"\(s)\". Use one of: clip, excerpt, note, selection") }
        return k
    }

    /// 接受 ISO 8601（带或不带时区）、`yyyy-MM-dd`、`yyyy-MM-dd HH:mm`、Unix 秒。只有日期时：since = 当天 0 点，until = 当天结束
    private func date(_ a: [String: Any], _ key: String, endOfDay: Bool) throws -> Date? {
        guard let raw = a[key] else { return nil }
        if let n = raw as? Double { return Date(timeIntervalSince1970: n) }
        guard let s = string(a, key) else { return nil }
        if let d = Self.parseDate(s, endOfDay: endOfDay, calendar: calendar) { return d }
        throw ToolError.invalid("Invalid \(key) \"\(s)\". Use an ISO 8601 date such as 2026-10-29 or 2026-10-29T09:30:00+08:00")
    }

    static func parseDate(_ s: String, endOfDay: Bool, calendar: Calendar) -> Date? {
        if let n = Double(s), s.count >= 9 { return Date(timeIntervalSince1970: n) }
        let iso = ISO8601DateFormatter()
        for opts: ISO8601DateFormatter.Options in [[.withInternetDateTime, .withFractionalSeconds], [.withInternetDateTime]] {
            iso.formatOptions = opts
            if let d = iso.date(from: s) { return d }
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = calendar.timeZone
        for fmt in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm"] {
            f.dateFormat = fmt
            if let d = f.date(from: s) { return d }
        }
        f.dateFormat = "yyyy-MM-dd"
        if let d = f.date(from: s) {
            return endOfDay ? calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: d))!.addingTimeInterval(-0.001) : calendar.startOfDay(for: d)
        }
        return nil
    }

    private func iso(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = calendar.timeZone
        return f.string(from: d)
    }

    static func encode(_ obj: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes]),
              let s = String(data: data, encoding: .utf8) else { return "{}" }
        return s
    }

    // MARK: 工具清单

    private static func schema(_ props: [String: Any], required: [String] = []) -> [String: Any] {
        var s: [String: Any] = ["type": "object", "properties": props, "additionalProperties": false]
        if !required.isEmpty { s["required"] = required }
        return s
    }

    private static let kindProp: [String: Any] = ["type": "string", "enum": ItemKind.allCases.map(\.rawValue),
        "description": "Item kind: clip = text the user copied; excerpt = text the user excerpted from a page together with its source; note = a note the user (or an AI via remember) wrote; selection = text the user selected and then ran an action on."]

    static let tools: [[String: Any]] = [
        ["name": "search_items", "title": "Search saved items",
         "description": "Full-text search over everything the user has copied, excerpted, selected or noted in Zapthen on this Mac, newest first. Each result has: id, kind (clip|excerpt|note|selection), text (cut at 2000 characters; then truncated=true and text_length give the full size, use get_item for all of it), app (bundle id), app_name (where it came from, e.g. Safari), url and title (the web page it came from, when known), created (ISO 8601 time with timezone), attachments (absolute file path, type, size and, for images, pixel width and height of attached files; images copied in the clipboard are items with kind clip and an image attachment, you can read the image file directly). All filters are optional and combine with AND.",
         "inputSchema": schema([
            "query": ["type": "string", "description": "Words to look for; whitespace-separated words must all appear. Substring match, works for Chinese and English."],
            "kind": kindProp,
            "app": ["type": "string", "description": "Only items from this app (display name such as \"Safari\" or bundle id)."],
            "site": ["type": "string", "description": "Only items from this website, e.g. \"github.com\" (also matches its subdomains)."],
            "since": ["type": "string", "description": "Only items created at or after this time. ISO 8601 date or datetime, e.g. 2026-10-29."],
            "until": ["type": "string", "description": "Only items created at or before this time. A bare date means the end of that day."],
            "limit": ["type": "integer", "minimum": 1, "maximum": 200, "default": 20, "description": "Maximum number of items to return."],
         ])],
        ["name": "recent_items", "title": "Recent items",
         "description": "The most recent items, newest first, optionally of one kind. Same fields as search_items: id, kind, text (cut at 2000 characters), app, app_name, url, title, created, attachments (absolute path, type, size, width and height).",
         "inputSchema": schema(["kind": kindProp, "limit": ["type": "integer", "minimum": 1, "maximum": 200, "default": 20, "description": "Maximum number of items to return."]])],
        ["name": "get_item", "title": "Get one item",
         "description": "One item in full. Returns id, kind, the complete text, app, app_name, url, title, created, updated, tags, extra (e.g. the action chosen for a selection), and attachments with absolute file paths on this Mac (path, type, size, and width and height for images).",
         "inputSchema": schema(["id": ["type": "string", "description": "The id returned by search_items or recent_items."]], required: ["id"])],
        ["name": "list_sources", "title": "List where items came from",
         "description": "Counts of saved items grouped by website (sites: site, count) and by app (apps: app, count), plus by_kind counts, most frequent first. Use it for questions like \"which sites did I excerpt from this week\".",
         "inputSchema": schema(["since": ["type": "string", "description": "Only count items created at or after this time. ISO 8601 date or datetime."]])],
        ["name": "remember", "title": "Save a note",
         "description": "Save a note for the user in Zapthen. It is stored as kind=note with source app \"ai\" and shows up in the user's own note search. Returns the new item's id. Only call it when the user asks you to remember or save something.",
         "inputSchema": schema([
            "text": ["type": "string", "description": "The note text."],
            "tags": ["type": "array", "items": ["type": "string"], "description": "Optional tags."],
            "url": ["type": "string", "description": "Optional web page the note is about."],
            "title": ["type": "string", "description": "Optional title of that page."],
         ], required: ["text"])],
    ]
}
