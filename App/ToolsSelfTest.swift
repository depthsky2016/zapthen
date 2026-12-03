import AppKit
import SQLite3
import NextStepKit

/// `--tools-selftest`（卡 17）：只跑纯逻辑与本机计算，**不起界面、不连数据库、不读写剪贴板、不结束任何进程、不碰真实图片和浏览器数据**，跑完直接 exit。
/// 用 `open -g -j --stdout <文件> -a Zapthen --args --tools-selftest` 启动（不要直接执行二进制）。
/// 夹具：识别器正反例、稿纸、小工具（0.20.0，10 个工具各 2 句以上，用内置汇率 / 节假日快照 = 离线）、二维码往返、书签三种格式（临时目录里现造）、图片压缩 / 转格式 / 改尺寸（临时目录里现造，跑完删除）。
/// 输出 JSON；全部通过退出码 0，否则 1。运行前后 `NSPasteboard.general.changeCount` 必须不变（只读取计数，不读内容）。
extension SelfTest {
    static func runTools() {
        let pbBefore = NSPasteboard.general.changeCount
        var checks: [[String: Any]] = []
        func check(_ name: String, _ ok: Bool, _ detail: String = "") { checks.append(["name": name, "ok": ok, "detail": detail]) }

        // 识别器
        let jwt = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abc"
        let cases: [(String, String, [DevToolKind])] = [
            ("json", #"{"a":1,"b":[1,2]}"#, [.jsonFormat, .jsonMinify]), ("timestamp", "1700000000", [.tsToDate]),
            ("datetime", "2026-10-29 16:43:00", [.dateToTs]), ("base64", "SGVsbG8sIFphcHRoZW4h", [.base64Decode]),
            ("urlencoded", "%E4%BD%A0%E5%A5%BD", [.urlDecode]), ("jwt", jwt, [.jwtDecode]),
            ("plain-number", "13812345678", []), ("plain-word", "information", []), ("hex-hash", "5d41402abc4b2a76b9719d911017c592", []),
        ]
        for (n, text, want) in cases { let got = DevToolDetector.recognize(text); check("detect-\(n)", got == want, got.map(\.rawValue).joined(separator: ",")) }
        let utc = TimeZone(identifier: "UTC")!
        check("ts-to-date", DevToolRunner.run(.tsToDate, text: "1700000000", timeZone: utc)?.primary == "2023-11-14 22:13:20")
        check("json-roundtrip", JSONTool.minify(JSONTool.format(#"{"z":1,"a":[1,2]}"#) ?? "") == #"{"z":1,"a":[1,2]}"#)
        check("sha256", DevToolRunner.run(.sha256, text: "abc")?.primary.hasPrefix("ba7816bf") == true)

        // 稿纸
        let pad = ScratchPad.evaluate("a = 3\nb = a * 4\nans + 1\n5 km 转 mi\n3 GB in MB")
        check("scratchpad", pad.map(\.result) == ["3", "12", "13", "3.10686 mi", "3000 MB"], pad.map { $0.result ?? "-" }.joined(separator: " | "))

        // 0.20.0 小工具：每个工具至少 2 句自然语言 → 结果；数据用内置快照（相当于断网），固定「现在」= 2026-10-29 12:00 北京时间
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let tctx = ToolContext(now: cal.date(from: DateComponents(year: 2026, month: 10, day: 29, hour: 12))!, timeZone: cal.timeZone,
                               rates: .bundled, holidays: .bundled, language: "zh-Hans")
        let toolSamples: [(ToolID, [String])] = [
            (.fx, ["100 美元", "5000 日元多少人民币", "€200 in USD"]), (.date, ["到元旦几天", "今天+90天", "3月8日到6月1日"]),
            (.mortgage, ["房贷 300万 30年 3.5%", "公积金 100万 30年"]), (.tax, ["月薪 30000 到手", "年终奖 60000 个税"]),
            (.holiday, ["国庆放几天", "农历八月十五", "今天农历几号"]), (.unit, ["5 km 转 mi", "100 斤 kg"]),
            (.timezone, ["纽约现在几点", "下午3点 北京 转 旧金山"]), (.percent, ["200 打8折", "15% of 85", "从80到100涨了多少"]),
            (.rmb, ["大写 12345.67", "100 转大写"]), (.timestamp, ["1730000000", "时间戳 2026-10-29 20:30"]),
        ]
        var toolResults: [[String: String]] = []
        for (tool, sentences) in toolSamples {
            for s in sentences {
                let m = ToolParser.parse(s, ctx: tctx)
                check("tool-\(tool.rawValue)-\(s)", m?.tool == tool && !(m?.output.answer.isEmpty ?? true), m?.output.answer ?? "nil")
                toolResults.append(["tool": tool.rawValue, "input": s, "answer": m?.output.answer ?? "", "summary": m?.output.summary ?? ""])
            }
        }
        for s in ["12*3+4", "hello", "13812345678", "房贷", "100"] { check("tool-not-\(s)", ToolParser.parse(s, ctx: tctx) == nil, s) }
        let offline = ToolsDataService(directory: nil)           // 没联网、没缓存：用内置快照
        check("rates-offline-bundled", offline.rates.source == "bundled" && offline.rates.rate(from: "USD", to: "CNY") != nil, offline.rates.date)
        check("holidays-offline-bundled", offline.holidays.hasYear(2026) && offline.holidays.days["2026-10-01"]?.isOff == true)
        check("fx-offline", ToolParser.parse("100 美元", ctx: ToolContext(now: tctx.now, timeZone: tctx.timeZone, rates: offline.rates, holidays: offline.holidays, language: "zh-Hans"))?.output.summary.contains("汇率 10-29") == true)

        // 0.20.0 追加：小工具是用户自己挑的插件，默认全部不加载。第二轮「全未加载」：句子不解析、面板入口不出现、小条不识别、不联网
        let none = ToolContext(now: tctx.now, timeZone: tctx.timeZone, rates: .bundled, holidays: .bundled, language: "zh-Hans", enabled: [])
        var leaked: [String] = []
        for (_, sentences) in toolSamples { for s in sentences where ToolParser.parse(s, ctx: none) != nil { leaked.append(s) } }
        check("plugins-none-parse", leaked.isEmpty, leaked.joined(separator: " | "))
        var entryLeaks: [String] = []
        for q in ["汇率", "房贷", "个税", "日期", "时区", "大写", "100 美元", "到元旦几天", "关闭 微信", "端口 3000"] {
            let rows = PanelSearch.run(query: q, sources: PanelSearchSources(runningApps: [RunningAppRef(pid: 100, bundleID: "com.example.chat", name: "微信")], ownPID: 1,
                                                                             portLookup: { _ in [PortProcess(pid: 4000, command: "node", uid: 501)] }, currentUID: 501, toolContext: none))
            for r in rows { if r.kind == .tool || r.kind == .process { entryLeaks.append(q) }; if r.kind == .toolOpen, case .openTool(let tool?, _) = r.command, tool != .calc { entryLeaks.append(q) } }
        }
        check("plugins-none-panel", entryLeaks.isEmpty, entryLeaks.joined(separator: ","))
        check("plugins-none-bar", DevToolDetector.inject(into: [.copy], text: #"{"a":1}"#, enabled: []) == [.copy]
              && DevToolDetector.inject(into: [.copy], text: #"{"a":1}"#, enabled: Set(ToolPlugin.allCases)).contains(.tool(.jsonFormat)))
        check("plugins-none-more-row", PanelModel.withToolsRow([.copy], enabled: []) == [.copy])
        check("plugins-none-no-network", !ToolsDataService(directory: nil).refreshIfDue(enabled: []))
        let pluginSuite = "zapthen.selftest.plugins.\(UUID().uuidString)"
        let pdefaults = UserDefaults(suiteName: pluginSuite)!
        check("plugins-default-empty", ToolPluginStore(defaults: pdefaults).enabled.isEmpty)
        ToolPluginStore(defaults: pdefaults).set(.fx, true)
        check("plugins-toggle-persists", ToolPluginStore(defaults: pdefaults).enabled == [.fx])
        pdefaults.removePersistentDomain(forName: pluginSuite)
        let onlyFX = ToolContext(now: tctx.now, timeZone: tctx.timeZone, rates: .bundled, holidays: .bundled, language: "zh-Hans", enabled: [.fx])
        check("plugins-only-fx", ToolParser.parse("100 美元", ctx: onlyFX)?.tool == .fx && ToolParser.parse("到元旦几天", ctx: onlyFX) == nil)

        // 二维码往返
        let qr = QRCodeTool.generate("https://example.com/qr?x=1").map { QRCodeTool.decode(imageData: $0) } ?? []
        check("qr-roundtrip", qr == ["https://example.com/qr?x=1"], "\(qr.count)")

        // 进程命令
        check("kill-parse", ProcessCommandParser.parse("强制退出 微信") == .quitApp(name: "微信", force: true) && ProcessCommandParser.parse("端口 3000") == .port(3000))
        check("lsof-parse", LsofParser.parse("p12\ncnode\nu501\n") == [PortProcess(pid: 12, command: "node", uid: 501)])

        // 书签三种格式 + 图片：都在临时目录里现造
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("zapthen-tools-selftest-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let chromiumJSON = #"{"roots":{"bookmark_bar":{"type":"folder","children":[{"type":"url","name":"示例","url":"https://example.com/a"}]}}}"#
        let c = BookmarkParsers.chromium(json: Data(chromiumJSON.utf8), browserBundleID: "com.example.chromium")
        let plist = try? PropertyListSerialization.data(fromPropertyList: ["WebBookmarkType": "WebBookmarkTypeList", "Children": [["WebBookmarkType": "WebBookmarkTypeLeaf", "URLString": "https://swift.org/", "URIDictionary": ["title": "Swift"]]]], format: .binary, options: 0)
        let s = plist.map { BookmarkParsers.safari(plist: $0) } ?? []
        let places = tmp.appendingPathComponent("places.sqlite")
        var db: OpaquePointer?
        if sqlite3_open(places.path, &db) == SQLITE_OK {
            _ = sqlite3_exec(db, "CREATE TABLE moz_places (id INTEGER PRIMARY KEY, url TEXT, title TEXT); CREATE TABLE moz_bookmarks (id INTEGER PRIMARY KEY, type INTEGER, fk INTEGER, title TEXT); INSERT INTO moz_places VALUES (1,'https://mozilla.org/','M'); INSERT INTO moz_bookmarks VALUES (1,1,1,'Mozilla');", nil, nil, nil)
        }
        sqlite3_close(db)
        let f = BookmarkParsers.firefox(database: places, browserBundleID: "org.mozilla.firefox")
        check("bookmarks-chromium", c.count == 1 && c[0].title == "示例")
        check("bookmarks-safari", s.count == 1 && s[0].url == "https://swift.org/")
        check("bookmarks-firefox", f.count == 1 && f[0].title == "Mozilla")

        // 图片：生成 → 压缩 / 转 HEIC / 改尺寸 → 原图不变
        var image: [String: Any] = [:]
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 800, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGradient(starting: .systemOrange, ending: .systemPurple)?.draw(in: NSRect(x: 0, y: 0, width: 1200, height: 800), angle: 30)
        NSGraphicsContext.restoreGraphicsState()
        let src = tmp.appendingPathComponent("sample.jpg")
        try? rep.representation(using: .jpeg, properties: [.compressionFactor: 1.0])?.write(to: src)
        let before = (try? Data(contentsOf: src)) ?? Data()
        let compress = ImageTools.run([src], op: .compress)
        let heic = ImageTools.run([src], op: .convert(.heic))
        let resize = ImageTools.run([src], op: .resize(longEdge: 600))
        image = ["srcBytes": before.count, "compressBytes": compress.outputBytes, "compressOut": compress.outputs.first?.lastPathComponent ?? "-",
                 "heicOut": heic.outputs.first?.lastPathComponent ?? "-", "resizeOut": resize.outputs.first?.lastPathComponent ?? "-", "webpWritable": ImageTools.canWriteWebP]
        check("image-compress", compress.outputs.count == 1 && compress.outputBytes < Int64(before.count))
        check("image-heic", heic.outputs.first?.pathExtension == "heic")
        check("image-resize", resize.outputs.first?.lastPathComponent == "sample-600.jpg")
        check("image-source-untouched", ((try? Data(contentsOf: src)) ?? Data()) == before)

        let pbAfter = NSPasteboard.general.changeCount
        check("pasteboard-unchanged", pbBefore == pbAfter, "\(pbBefore)→\(pbAfter)")
        let failed = checks.filter { ($0["ok"] as? Bool) != true }
        let out: [String: Any] = ["tools-selftest": failed.isEmpty ? "PASS" : "FAIL", "total": checks.count, "failed": failed.map { $0["name"] ?? "" }, "checks": checks, "image": image, "tools": toolResults]
        if let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]), let text = String(data: data, encoding: .utf8) { print(text) }
        fflush(stdout)
        exit(failed.isEmpty ? 0 : 1)
    }
}
