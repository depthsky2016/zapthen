import XCTest
import SQLite3
@testable import NextStepKit
@testable import ItemsCore

/// 卡 14：本机 AI 接口（zapthen-mcp 的协议层）。用临时库，不碰正式库。
final class MCPServerTests: XCTestCase {
    var dir: URL!
    var store: Store!
    var server: MCPServer!
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    var nextID = 1

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("mcp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let path = dir.appendingPathComponent("z.sqlite").path
        store = try Store(path: path)
        server = MCPServer(dbPath: path, now: { self.t0.addingTimeInterval(100) })
        try store.items.insert(ItemRecord(id: "id-note", kind: .note, text: "周五前给 A 回报价", app: "com.apple.Safari", appName: "Safari",
                                          url: "https://example.com/q", title: "示例", created: t0))
        try store.items.insert(ItemRecord(id: "id-ex", kind: .excerpt, text: "报价区间 10-20 万",
                                          attachments: [ItemAttachment(path: "attachments/2026-10/a.png", type: "image/png", size: 5)],
                                          app: "com.apple.Safari", appName: "Safari",
                                          url: "https://www.example.com/p", title: "示例页", created: t0.addingTimeInterval(10)))
        try store.items.insert(ItemRecord(id: "id-clip", kind: .clip, text: "https://example.org/x", app: "com.apple.Notes", appName: "备忘录", created: t0.addingTimeInterval(20)))
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    @discardableResult
    func rpc(_ method: String, _ params: [String: Any]? = nil, id: Any? = nil) throws -> [String: Any] {
        var msg: [String: Any] = ["jsonrpc": "2.0", "method": method, "id": id ?? nextID]
        nextID += 1
        if let params { msg["params"] = params }
        let line = String(data: try JSONSerialization.data(withJSONObject: msg), encoding: .utf8)!
        let out = try XCTUnwrap(server.handle(line: line), method)
        XCTAssertFalse(out.contains("\n"), "stdio 一行一条")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any])
    }

    func call(_ tool: String, _ args: [String: Any] = [:]) throws -> (result: [String: Any], payload: [String: Any]) {
        let r = try rpc("tools/call", ["name": tool, "arguments": args])
        XCTAssertEqual(r["jsonrpc"] as? String, "2.0")
        let result = try XCTUnwrap(r["result"] as? [String: Any])
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        XCTAssertEqual(content.first?["type"] as? String, "text")
        let text = try XCTUnwrap(content.first?["text"] as? String)
        let payload = (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:]
        return (result, payload)
    }

    func testInitializeAndNotifications() throws {
        let r = try rpc("initialize", ["protocolVersion": "2025-06-18", "capabilities": [String: Any](), "clientInfo": ["name": "t", "version": "1"]], id: 7)
        XCTAssertEqual(r["id"] as? Int, 7)
        let res = try XCTUnwrap(r["result"] as? [String: Any])
        XCTAssertEqual(res["protocolVersion"] as? String, "2025-06-18")
        XCTAssertNotNil((res["capabilities"] as? [String: Any])?["tools"])
        XCTAssertEqual((res["serverInfo"] as? [String: Any])?["name"] as? String, "zapthen")
        XCTAssertNotNil(res["instructions"] as? String)
        // 客户端要老版本就回老版本；不认识的回我们的版本
        let old = try rpc("initialize", ["protocolVersion": "2024-11-05"])
        XCTAssertEqual((old["result"] as? [String: Any])?["protocolVersion"] as? String, "2024-11-05")
        let odd = try rpc("initialize", ["protocolVersion": "1999-01-01"])
        XCTAssertEqual((odd["result"] as? [String: Any])?["protocolVersion"] as? String, MCPServer.protocolVersion)
        XCTAssertNil(server.handle(line: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#), "通知不回")
        XCTAssertNotNil(try rpc("ping")["result"])
    }

    func testErrors() throws {
        let parse = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try XCTUnwrap(server.handle(line: "{not json")).utf8)) as? [String: Any])
        XCTAssertEqual((parse["error"] as? [String: Any])?["code"] as? Int, -32700)
        XCTAssertNil(parse["result"])
        XCTAssertEqual((try rpc("nope")["error"] as? [String: Any])?["code"] as? Int, -32601)
        XCTAssertEqual((try rpc("tools/call", ["name": "drop_tables"])["error"] as? [String: Any])?["code"] as? Int, -32602)
        XCTAssertNil(server.handle(line: "   "))
        // 参数错误是工具结果里的 isError，不是协议错误
        let badKind = try call("search_items", ["kind": "bogus"])
        XCTAssertEqual(badKind.result["isError"] as? Bool, true)
        let badDate = try call("search_items", ["since": "昨天"])
        XCTAssertEqual(badDate.result["isError"] as? Bool, true)
        XCTAssertEqual(try call("get_item", [:]).result["isError"] as? Bool, true)
        XCTAssertEqual(try call("get_item", ["id": "nope"]).result["isError"] as? Bool, true)
        XCTAssertEqual(try call("remember", [:]).result["isError"] as? Bool, true)
    }

    func testToolsList() throws {
        let tools = try XCTUnwrap((try rpc("tools/list")["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.compactMap { $0["name"] as? String }, ["search_items", "recent_items", "get_item", "list_sources", "remember"])
        for t in tools {
            XCTAssertFalse((t["description"] as? String ?? "").isEmpty)
            let schema = try XCTUnwrap(t["inputSchema"] as? [String: Any])
            XCTAssertEqual(schema["type"] as? String, "object")
            XCTAssertNotNil(schema["properties"] as? [String: Any])
        }
        let search = try XCTUnwrap(tools.first { $0["name"] as? String == "search_items" })
        let props = try XCTUnwrap((search["inputSchema"] as? [String: Any])?["properties"] as? [String: Any])
        XCTAssertEqual(Set(props.keys), ["query", "kind", "app", "site", "since", "until", "limit"])
        let desc = try XCTUnwrap(search["description"] as? String)
        for field in ["id", "kind", "text", "app_name", "url", "title", "created", "attachments"] { XCTAssertTrue(desc.contains(field), field) }
        XCTAssertEqual(((tools.first { $0["name"] as? String == "get_item" }?["inputSchema"]) as? [String: Any])?["required"] as? [String], ["id"])
    }

    func testSearchAndRecentFields() throws {
        let s = try call("search_items", ["query": "报价"])
        XCTAssertEqual(s.result["isError"] as? Bool, false)
        XCTAssertNotNil(s.result["structuredContent"])
        let items = try XCTUnwrap(s.payload["items"] as? [[String: Any]])
        XCTAssertEqual(s.payload["count"] as? Int, 2)
        XCTAssertEqual(items.compactMap { $0["id"] as? String }, ["id-ex", "id-note"], "新的在前")
        for key in ["id", "kind", "text", "app_name", "url", "title", "created", "attachments", "app"] { XCTAssertNotNil(items[0][key], key) }
        XCTAssertEqual(items[0]["kind"] as? String, "excerpt")
        XCTAssertEqual((items[0]["attachments"] as? [[String: Any]])?.first?["type"] as? String, "image/png")
        XCTAssertNotNil((items[0]["attachments"] as? [[String: Any]])?.first?["path"], "卡 15：搜索结果也带原文件的绝对路径，AI 可以直接读图")
        XCTAssertTrue((items[0]["created"] as? String ?? "").contains("T"))
        // 过滤
        XCTAssertEqual((try call("search_items", ["query": "报价", "kind": "note"]).payload["count"]) as? Int, 1)
        XCTAssertEqual((try call("search_items", ["site": "example.com"]).payload["count"]) as? Int, 2)
        XCTAssertEqual((try call("search_items", ["app": "备忘录"]).payload["count"]) as? Int, 1)
        XCTAssertEqual((try call("search_items", ["since": "2027-03-01"]).payload["count"]) as? Int, 0)
        XCTAssertEqual((try call("search_items", ["limit": 1]).payload["items"] as? [Any])?.count, 1)
        let r = try call("recent_items", ["kind": "clip"])
        XCTAssertEqual((r.payload["items"] as? [[String: Any]])?.first?["text"] as? String, "https://example.org/x")
        XCTAssertEqual((try call("recent_items").payload["count"]) as? Int, 3)
    }

    func testLongTextTruncatedInSearchButFullInGetItem() throws {
        let long = String(repeating: "长", count: 2500)
        try store.items.insert(ItemRecord(id: "id-long", kind: .note, text: long, created: t0.addingTimeInterval(30)))
        let s = try call("recent_items", ["limit": 1])
        let it = try XCTUnwrap((s.payload["items"] as? [[String: Any]])?.first)
        XCTAssertEqual(it["truncated"] as? Bool, true)
        XCTAssertEqual(it["text_length"] as? Int, 2500)
        XCTAssertEqual((it["text"] as? String)?.count, MCPServer.textLimit + 1, "2000 字 + 省略号")
        let g = try call("get_item", ["id": "id-long"])
        XCTAssertEqual(((g.payload["item"] as? [String: Any])?["text"] as? String)?.count, 2500)
    }

    func testGetItemFullFieldsAndAbsoluteAttachmentPath() throws {
        let g = try call("get_item", ["id": "id-ex"])
        let item = try XCTUnwrap(g.payload["item"] as? [String: Any])
        for key in ["id", "kind", "text", "created", "updated", "app", "app_name", "url", "title", "tags", "extra", "attachments"] { XCTAssertNotNil(item[key], key) }
        let path = try XCTUnwrap((item["attachments"] as? [[String: Any]])?.first?["path"] as? String)
        XCTAssertEqual(path, dir.appendingPathComponent("attachments/2026-10/a.png").path)
        XCTAssertTrue(path.hasPrefix("/"))
    }

    func testListSources() throws {
        let r = try call("list_sources")
        let sites = try XCTUnwrap(r.payload["sites"] as? [[String: Any]])
        XCTAssertEqual(sites.first?["site"] as? String, "example.com"); XCTAssertEqual(sites.first?["count"] as? Int, 2)
        let apps = try XCTUnwrap(r.payload["apps"] as? [[String: Any]])
        XCTAssertEqual(apps.first?["app"] as? String, "Safari"); XCTAssertEqual(apps.first?["count"] as? Int, 2)
        XCTAssertEqual((r.payload["by_kind"] as? [String: Int])?["clip"], 1)
        let recent = try call("list_sources", ["since": "2027-03-01"])
        XCTAssertEqual((recent.payload["sites"] as? [Any])?.count, 0)
        XCTAssertNotNil(recent.payload["since"])
    }

    func testRememberWritesNoteFromAIAndNothingElseWrites() throws {
        let before = try store.items.total()
        _ = try call("search_items", ["query": "报价"]); _ = try call("recent_items"); _ = try call("list_sources"); _ = try call("get_item", ["id": "id-note"])
        XCTAssertEqual(try store.items.total(), before, "读工具不写库")
        let r = try call("remember", ["text": "请记住：A 的报价 12 万", "tags": ["报价", "A"], "url": "https://example.com/r", "title": "示例"])
        XCTAssertEqual(r.result["isError"] as? Bool, false)
        let id = try XCTUnwrap(r.payload["id"] as? String)
        XCTAssertEqual(try store.items.total(), before + 1)
        let note = try XCTUnwrap(try store.items.item(id: id))
        XCTAssertEqual(note.kind, .note); XCTAssertEqual(note.app, "ai"); XCTAssertEqual(note.tags, ["报价", "A"])
        XCTAssertEqual(note.url, "https://example.com/r"); XCTAssertEqual(note.title, "示例")
        // 刚记的能立刻 get_item 出来，也能被搜到
        let g = try call("get_item", ["id": id])
        XCTAssertEqual((g.payload["item"] as? [String: Any])?["text"] as? String, "请记住：A 的报价 12 万")
        XCTAssertEqual((try call("search_items", ["query": "12 万"]).payload["count"]) as? Int, 1)
    }

    func testDisabledSwitchBlocksEveryCallAndKeepsInitialize() throws {
        try store.items.setAIAccess(false)
        for (tool, args) in [("search_items", [String: Any]()), ("recent_items", [:]), ("get_item", ["id": "id-note"]), ("list_sources", [:]), ("remember", ["text": "不该写进去"])] as [(String, [String: Any])] {
            let r = try call(tool, args)
            XCTAssertEqual(r.result["isError"] as? Bool, true, tool)
            let text = ((r.result["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
            XCTAssertTrue(text.contains("已在 Zapthen 设置里关闭"), "\(tool): \(text)")
        }
        XCTAssertEqual(try store.items.total(), 3, "关着时 remember 也不写")
        XCTAssertNotNil(try rpc("initialize", ["protocolVersion": "2025-06-18"])["result"], "连接本身照常，调用才报错")
        XCTAssertNotNil(try rpc("tools/list")["result"])
        // 重新打开立即生效，不用重启
        try store.items.setAIAccess(true)
        XCTAssertEqual(try call("recent_items").result["isError"] as? Bool, false)
    }

    func testCallLogCarriesToolAndResultOnly() throws {
        _ = try call("search_items", ["query": "报价"])
        try store.items.setAIAccess(false)
        _ = try call("get_item", ["id": "id-note"])
        try store.items.setAIAccess(true)
        _ = try call("get_item", ["id": "nope"])
        let calls = McpCallLog.drain(directory: dir)
        XCTAssertEqual(calls.map(\.tool), ["search_items", "get_item", "get_item"])
        XCTAssertEqual(calls.map(\.result), ["ok", "disabled", "error"])
        let raw = (try? String(contentsOf: dir.appendingPathComponent(McpCallLog.fileName))) ?? ""
        XCTAssertTrue(raw.isEmpty, "取走后文件已清")
        XCTAssertTrue(McpCallLog.drain(directory: dir).isEmpty)
    }

    func testMissingTableGivesReadableError() throws {
        let bare = dir.appendingPathComponent("old.sqlite").path
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(bare, &db), SQLITE_OK)
        sqlite3_exec(db, "CREATE TABLE clips (id INTEGER)", nil, nil, nil)
        sqlite3_close(db)
        let r = try XCTUnwrap(MCPServer(dbPath: bare).handle(line: #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"recent_items","arguments":{}}}"#))
        XCTAssertTrue(r.contains("isError\":true"), r)
        // 路径不存在
        let r2 = try XCTUnwrap(MCPServer(dbPath: dir.appendingPathComponent("none.sqlite").path).handle(line: #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"recent_items"}}"#))
        XCTAssertTrue(r2.contains("isError\":true"), r2)
    }

    /// Zapthen 没开着时（用户的 AI 客户端照样会拉起 helper）：库干净关闭后没有 -wal / -shm，只读连接打不开，helper 要能照常读
    func testReadsWalDatabaseWhenAppIsNotRunning() throws {
        store = nil
        let wal = dir.appendingPathComponent("z.sqlite-wal").path, shm = dir.appendingPathComponent("z.sqlite-shm").path
        try? FileManager.default.removeItem(atPath: wal); try? FileManager.default.removeItem(atPath: shm)
        let r = try call("recent_items", ["limit": 2])
        XCTAssertEqual(r.result["isError"] as? Bool, false, "\(r.result)")
        XCTAssertEqual(r.payload["count"] as? Int, 2)
        XCTAssertEqual((try call("get_item", ["id": "id-note"]).result["isError"]) as? Bool, false)
        // 这条读连接是 query_only，写工具仍然走自己的读写连接
        XCTAssertEqual(try call("remember", ["text": "Zapthen 没开着时 AI 记的"]).result["isError"] as? Bool, false)
    }

    func testDefaultPathHonoursEnvironment() {
        XCTAssertEqual(MCPServer.defaultDBPath(environment: ["ZAPTHEN_DB": "/tmp/x.sqlite"]), "/tmp/x.sqlite")
        XCTAssertTrue(MCPServer.defaultDBPath(environment: [:]).hasSuffix("/Library/Application Support/Zapthen/zapthen.sqlite"))
    }

    func testDateParsing() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let day = MCPServer.parseDate("2026-10-29", endOfDay: false, calendar: cal)
        let end = MCPServer.parseDate("2026-10-29", endOfDay: true, calendar: cal)
        XCTAssertEqual(end!.timeIntervalSince(day!), 86_399.999, accuracy: 0.01)
        XCTAssertEqual(MCPServer.parseDate("2026-10-29T09:30:00+08:00", endOfDay: false, calendar: cal)?.timeIntervalSince1970,
                       cal.date(from: DateComponents(year: 2026, month: 10, day: 29, hour: 9, minute: 30))?.timeIntervalSince1970)
        XCTAssertNil(MCPServer.parseDate("昨天", endOfDay: false, calendar: cal))
    }
}
