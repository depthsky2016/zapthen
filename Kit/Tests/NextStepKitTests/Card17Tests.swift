import XCTest
@testable import NextStepKit

/// 卡 17（0.17.0）第一段：选中就会处理、计算稿纸、二维码、关掉卡住的程序。全是纯逻辑 / 本机计算，
/// 不读写通用剪贴板、不结束任何进程、不起界面。
@MainActor
final class Card17Tests: XCTestCase {
    private let sh = TimeZone(identifier: "Asia/Shanghai")!
    private let utc = TimeZone(identifier: "UTC")!

    // MARK: 识别器

    func testRecognizeJSON() {
        XCTAssertEqual(DevToolDetector.recognize(#"{"a":1,"b":[1,2]}"#), [.jsonFormat, .jsonMinify])
        XCTAssertEqual(DevToolDetector.recognize("{\n  \"a\": 1\n}"), [.jsonMinify, .jsonFormat], "已经是多行的：压缩排前面")
        XCTAssertEqual(DevToolDetector.recognize("[1, 2, 3]"), [.jsonFormat, .jsonMinify])
        XCTAssertEqual(DevToolDetector.recognize("[{\"a\":1}]"), [.jsonFormat, .jsonMinify])
    }

    func testNotJSON() {
        for t in ["{a:1}", "[1]", "{}", "[]", "hello {world}", "{\"a\":", "[引用 1]", "{\"a\":1} trailing"] {
            XCTAssertFalse(DevToolDetector.recognize(t).contains(.jsonFormat), t)
        }
    }

    func testRecognizeTimestamp() {
        XCTAssertEqual(DevToolDetector.recognize("1700000000"), [.tsToDate])
        XCTAssertEqual(DevToolDetector.recognize("1700000000123"), [.tsToDate])
        XCTAssertEqual(DevToolDetector.recognize(" 1700000000\n"), [.tsToDate])
    }

    func testPlainNumbersAreNotTimestamps() {
        for t in ["12345", "13812345678", "4111111111111111", "20261029", "9999999999", "0000000001", "1700000000.5", "170000000", "1700000000a", "999999999999"] {
            XCTAssertFalse(DevToolDetector.recognize(t).contains(.tsToDate), t)
        }
    }

    func testRecognizeDateTime() {
        for t in ["2026-10-29 16:43:00", "2026-10-29 16:43", "2026/10/29 16:43:00", "2026-10-29T16:43:00+08:00", "2026-10-29T08:43:00Z", "2026年10月29日 16:43"] {
            XCTAssertTrue(DevToolDetector.recognize(t).contains(.dateToTs), t)
        }
        XCTAssertFalse(DevToolDetector.recognize("2026-10-29").contains(.dateToTs), "光是一个日期留给加日程")
        XCTAssertFalse(DevToolDetector.recognize("明天下午3点").contains(.dateToTs))
        XCTAssertFalse(DevToolDetector.recognize("2026-13-45 99:99").contains(.dateToTs))
    }

    func testRecognizeBase64() {
        XCTAssertEqual(DevToolDetector.recognize("SGVsbG8sIFphcHRoZW4h"), [.base64Decode])
        XCTAssertEqual(Base64Tool.decode("5L2g5aW95LiW55WM"), "你好世界")
        XCTAssertEqual(Base64Tool.decode("SGVsbG8s\nIFphcHRoZW4h"), "Hello, Zapthen!", "按行折过的 Base64 也行")
    }

    func testPlainWordsAreNotBase64() {
        for t in ["hello", "information", "organization", "application", "development", "Calendar", "abcdefgh", "5d41402abc4b2a76b9719d911017c592",
                  "deadbeefdeadbeef", "Hello World example text", "12345678", "AAAAAAAA", "ABCDEFGH", "+/+/+/+/"] {
            XCTAssertNil(Base64Tool.decode(t), t)
            XCTAssertFalse(DevToolDetector.recognize(t).contains(.base64Decode), t)
        }
    }

    func testRecognizeURLEncoded() {
        XCTAssertEqual(DevToolDetector.recognize("%E4%BD%A0%E5%A5%BD"), [.urlDecode])
        XCTAssertEqual(DevToolDetector.recognize("a%20b%26c"), [.urlDecode])
        XCTAssertTrue(DevToolDetector.recognize("100%").isEmpty)
        XCTAssertTrue(DevToolDetector.recognize("50% off today").isEmpty)
        XCTAssertTrue(DevToolDetector.recognize("%ZZ").isEmpty)
    }

    func testRecognizeJWT() {
        let jwt = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkpvaG4gRG9lIiwiaWF0IjoxNTE2MjM5MDIyfQ.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c"
        XCTAssertEqual(DevToolDetector.recognize(jwt), [.jwtDecode])
        let out = DevToolRunner.run(.jwtDecode, text: jwt, timeZone: utc)
        XCTAssertTrue(out?.primary.contains("\"name\": \"John Doe\"") == true)
        XCTAssertTrue(out?.detail?.contains("HS256") == true)
        XCTAssertTrue(out?.detail?.contains("iat  2018-01-18 01:30:22") == true, out?.detail ?? "")
        XCTAssertNil(JWTTool.decode("a.b.c"))
        XCTAssertNil(JWTTool.decode("www.example.com"))
        XCTAssertNil(JWTTool.decode("one.two.three words"))
    }

    func testEmptyAndHugeAreIgnored() {
        XCTAssertTrue(DevToolDetector.recognize("   ").isEmpty)
        XCTAssertTrue(DevToolDetector.recognize(String(repeating: "a", count: DevToolDetector.maxLength + 1)).isEmpty)
    }

    // MARK: JSON 往返

    func testJSONFormatMinifyRoundTrip() {
        let src = #"{"z":1,"a":{"k":[1,2,{"x":"a,b:c{d}"}],"e":{}},"s":"q\"uote","n":1.50}"#
        let pretty = JSONTool.format(src)!
        XCTAssertTrue(pretty.hasPrefix("{\n  \"z\": 1,\n  \"a\": {"), pretty)
        XCTAssertTrue(pretty.contains("\"e\": {}"))
        XCTAssertTrue(pretty.contains("\"x\": \"a,b:c{d}\""), "字符串里的符号不动")
        XCTAssertTrue(pretty.contains("1.50"), "数字写法不变")
        XCTAssertLessThan(pretty.range(of: "\"z\"")!.lowerBound, pretty.range(of: "\"a\"")!.lowerBound, "键顺序不变")
        XCTAssertEqual(JSONTool.minify(pretty), src)
        XCTAssertEqual(JSONTool.format(pretty), pretty)
        XCTAssertNil(JSONTool.format("{bad"))
        XCTAssertNil(JSONTool.minify("hello"))
        let out = DevToolRunner.run(.jsonFormat, text: src)
        XCTAssertEqual(out?.primary, pretty); XCTAssertEqual(out?.replaceable, true)
    }

    // MARK: 时间

    func testTimestampBothWaysWithTimeZones() {
        let a = DevToolRunner.run(.tsToDate, text: "1700000000", timeZone: sh)!
        XCTAssertEqual(a.primary, "2023-11-15 06:13:20")
        XCTAssertTrue(a.detail!.contains("UTC+08:00 (Asia/Shanghai)"), a.detail!)
        XCTAssertTrue(a.detail!.contains("UTC  2023-11-14 22:13:20"), a.detail!)
        XCTAssertEqual(DevToolRunner.run(.tsToDate, text: "1700000000", timeZone: utc)!.primary, "2023-11-14 22:13:20")
        XCTAssertEqual(DevToolRunner.run(.tsToDate, text: "1700000000123", timeZone: sh)!.primary, "2023-11-15 06:13:20", "13 位按毫秒")
        let b = DevToolRunner.run(.dateToTs, text: "2023-11-15 06:13:20", timeZone: sh)!
        XCTAssertEqual(b.primary, "1700000000")
        XCTAssertTrue(b.detail!.contains("1700000000000"))
        XCTAssertEqual(DevToolRunner.run(.dateToTs, text: "2023-11-15 06:13:20", timeZone: utc)!.primary, "1700028800")
        XCTAssertEqual(DevToolRunner.run(.dateToTs, text: "2023-11-14T22:13:20Z", timeZone: sh)!.primary, "1700000000", "字符串自带时区时不受本机时区影响")
        XCTAssertNil(DevToolRunner.run(.tsToDate, text: "12345", timeZone: sh))
        XCTAssertTrue(TimeTool.zoneLabel(TimeZone(identifier: "America/New_York")!, at: Date(timeIntervalSince1970: 1_700_000_000)).hasPrefix("UTC-05:00"))
    }

    // MARK: 编码 / 哈希 / 其它

    func testEncodersAndHashes() {
        XCTAssertEqual(DevToolRunner.run(.base64Encode, text: "你好")?.primary, "5L2g5aW9")
        XCTAssertEqual(DevToolRunner.run(.base64Decode, text: "5L2g5aW95LiW55WM")?.primary, "你好世界")
        XCTAssertEqual(DevToolRunner.run(.urlEncode, text: "a b&c=你")?.primary, "a%20b%26c%3D%E4%BD%A0")
        XCTAssertEqual(DevToolRunner.run(.urlDecode, text: "a%20b%26c%3D%E4%BD%A0")?.primary, "a b&c=你")
        XCTAssertEqual(DevToolRunner.run(.md5, text: "abc")?.primary, "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(DevToolRunner.run(.sha256, text: "abc")?.primary, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(DevToolRunner.run(.uuid, text: "", uuid: { UUID(uuidString: "123E4567-E89B-12D3-A456-426614174000")! })?.primary,
                       "123e4567-e89b-12d3-a456-426614174000")
        XCTAssertEqual(DevToolRunner.run(.upper, text: "Hello zapthen")?.primary, "HELLO ZAPTHEN")
        XCTAssertEqual(DevToolRunner.run(.lower, text: "Hello ZAPTHEN")?.primary, "hello zapthen")
        XCTAssertNil(DevToolRunner.run(.md5, text: "  "))
        XCTAssertEqual(DevToolRunner.run(.base64Decode, text: "not base64!"), nil)
    }

    func testRadix() {
        XCTAssertEqual(Radix.parse("255"), 255); XCTAssertEqual(Radix.parse("0xFF"), 255); XCTAssertEqual(Radix.parse("0b1010"), 10)
        XCTAssertEqual(Radix.parse("0o17"), 15); XCTAssertEqual(Radix.parse("-16"), -16); XCTAssertEqual(Radix.parse("1_000"), 1000)
        XCTAssertNil(Radix.parse("12ab")); XCTAssertNil(Radix.parse("")); XCTAssertNil(Radix.parse("0x"))
        XCTAssertEqual(DevToolRunner.run(.radix, text: "255")?.primary, "DEC  255\nHEX  0xFF\nBIN  0b11111111\nOCT  0o377")
        XCTAssertEqual(DevToolRunner.run(.radix, text: "-8")?.primary, "DEC  -8\nHEX  -0x8\nBIN  -0b1000\nOCT  -0o10")
    }

    func testToolActionIDs() {
        for k in DevToolKind.allCases {
            let id = ActionID.tool(k)
            XCTAssertEqual(id.toolKind, k)
            XCTAssertFalse(id.isBuiltin); XCTAssertFalse(id.isCustom == false && id.rawValue.hasPrefix("custom:"))
            XCTAssertFalse(id.title.isEmpty); XCTAssertFalse(id.shortTitle.isEmpty); XCTAssertFalse(id.symbol.isEmpty)
            XCTAssertEqual(TelemetryEvent.devtoolAction(kind: k).properties["kind"] as? String, k.rawValue)
        }
        XCTAssertNil(ActionID.toolsMore.toolKind)
        XCTAssertEqual(DevToolKind.moreList.count, 10)
        let base: [ActionID] = [.ask, .translate, .copy, .google]
        XCTAssertEqual(DevToolDetector.inject(into: base, text: #"{"a":1,"b":2}"#).prefix(2), [.tool(.jsonFormat), .tool(.jsonMinify)])
        XCTAssertEqual(DevToolDetector.inject(into: base, text: "hello").map(\.rawValue), ["ask", "translate", "copy", "tool:qr_code", "google"])
        let link = DevToolDetector.inject(into: [.openURL, .copy, .flomo, .ask, .google], text: "https://a.com/%E4%BD%A0")
        XCTAssertEqual(link.prefix(2), [.openURL, .tool(.urlDecode)], "链接里的解码排在打开链接后面")
        XCTAssertEqual(link[3], .tool(.qrCode))
        XCTAssertEqual(DevToolDetector.inject(into: base, text: String(repeating: "x", count: 300), enabled: Set(ToolPlugin.allCases).subtracting([.wordcount])), base, "长文字不出二维码")
    }

    // MARK: 计算稿纸

    func testScratchPadVariablesAndAns() {
        let r = ScratchPad.evaluate("a = 3\nb = a * 4\nans + 1\nb / a\n\n// 注释\nhello world\nsqrt(16) + pi")
        XCTAssertEqual(r.map(\.result), ["3", "12", "13", "4", nil, nil, nil, "7.14159265359"])
        XCTAssertEqual(r[2].value, 13)
    }

    func testScratchPadAnsBeforeAnyValueAndBadInput() {
        let r = ScratchPad.evaluate("ans + 1\n1 / 0\n((((\n= 5\n2 +\n未知变量 * 2\n1e999999\n" + String(repeating: "9", count: 300))
        XCTAssertTrue(r.allSatisfy { $0.result == nil }, "\(r.map(\.result))")
        XCTAssertEqual(ScratchPad.evaluate("").count, 1)
        XCTAssertEqual(ScratchPad.evaluate(String(repeating: "1\n", count: 500)).count, 501, "超过行数上限的行不算，但行数对得上")
    }

    func testScratchPadUnits() {
        func one(_ s: String) -> String? { ScratchPad.evaluate(s).first?.result }
        XCTAssertEqual(one("5 km 转 mi"), "3.10686 mi", "单位换算最多 6 位有效数字")
        XCTAssertEqual(one("3 GB in MB"), "3000 MB")
        XCTAssertEqual(one("3 GiB to MiB"), "3072 MiB")
        XCTAssertEqual(one("100 c to f"), "212 °F")
        XCTAssertEqual(one("0°C 转 K"), "273.15 K")
        XCTAssertEqual(one("2 h to min"), "120 min")
        XCTAssertEqual(one("1.5小时转分钟"), "90 min")
        XCTAssertEqual(one("10 斤 转 kg"), "5 kg")
        XCTAssertEqual(one("1 lb to g"), "453.592 g")
        XCTAssertEqual(one("2 周 转 天"), "14 d")
        XCTAssertNil(one("5 km to kg"), "长度不能换成重量")
        XCTAssertNil(one("5 foo to km"))
        let chain = ScratchPad.evaluate("n = 2\nn * 3 km to m\nans / 2")
        XCTAssertEqual(chain.map(\.result), ["2", "6000 m", "3000"])
    }

    func testCalculatorExtendedKeepsSearchBehaviour() {
        XCTAssertNil(Calculator.evaluate("ans+1"), "搜索框里的单行计算器不认变量")
        XCTAssertNil(Calculator.evaluate("sqrt(16)+1"))
        XCTAssertEqual(Calculator.evaluate("1+2*3"), "7")
        XCTAssertEqual(Calculator.value(of: "x*2", variables: ["x": 4]), 8)
        XCTAssertEqual(ScratchPad.lineIndex(in: "a\nb\nc", utf16Location: 4), 2)
        XCTAssertEqual(ScratchPad.lineIndex(in: "a\nb\nc", utf16Location: 0), 0)
    }

    func testCalcPadModelCopiesLineAndPersists() {
        let suite = UserDefaults(suiteName: "zapthen-card17-\(UUID().uuidString)")!
        let store = CalcPadStore(defaults: suite)
        let m = CalcPadModel(store: store)
        var copied: [String] = []
        m.onCopy = { copied.append($0) }
        m.text = "1+1\n\n2*8"
        XCTAssertEqual(m.lines.map(\.result), ["2", nil, "16"])
        XCTAssertTrue(m.copyLine(atUTF16Location: 6))
        XCTAssertFalse(m.copyLine(1))
        XCTAssertEqual(copied, ["16"])
        XCTAssertEqual(CalcPadModel(store: CalcPadStore(defaults: suite)).text, "1+1\n\n2*8", "下次打开还在")
    }

    // MARK: 二维码

    func testQRRoundTrip() throws {
        for text in ["https://zapthen.com/?a=1&b=2", "hello 你好 Zapthen", "x"] {
            let png = try XCTUnwrap(QRCodeTool.generate(text), text)
            XCTAssertEqual(QRCodeTool.decode(imageData: png), [text])
        }
        XCTAssertNil(QRCodeTool.generate(""))
        XCTAssertNil(QRCodeTool.generate(String(repeating: "a", count: QRCodeTool.maxTextLength + 1)))
        XCTAssertTrue(QRCodeTool.decode(imageData: Data("not an image".utf8)).isEmpty)
        let blank = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        XCTAssertTrue(QRCodeTool.decode(imageData: blank.representation(using: .png, properties: [:])!).isEmpty, "没有二维码的图")
    }

    func testQROpenOnlyHttp() {
        XCTAssertNotNil(QRCodeTool.openableURL("https://example.com/a?b=1"))
        XCTAssertNotNil(QRCodeTool.openableURL(" http://example.com "))
        for bad in ["file:///etc/passwd", "javascript:alert(1)", "tel:123", "zapthen://x", "example.com", "hello world", "https://", "https://a b.com", "ftp://x.com"] {
            XCTAssertNil(QRCodeTool.openableURL(bad), bad)
        }
    }

    func testQRScanCacheDecodesFileAndCaches() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-qr-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("a.png")
        try QRCodeTool.generate("https://example.com/qr")!.write(to: file)
        let cache = QRScanCache()
        XCTAssertNil(cache.cached(file.path))
        let done = expectation(description: "scan")
        cache.scan(path: file.path) { XCTAssertEqual($0, "https://example.com/qr"); done.fulfill() }
        wait(for: [done], timeout: 10)
        XCTAssertEqual(cache.cached(file.path), .some("https://example.com/qr"))
    }

    // MARK: 关掉卡住的程序

    func testParseProcessCommands() {
        XCTAssertEqual(ProcessCommandParser.parse("关闭 微信"), .quitApp(name: "微信", force: false))
        XCTAssertEqual(ProcessCommandParser.parse("退出微信"), .quitApp(name: "微信", force: false))
        XCTAssertEqual(ProcessCommandParser.parse("强制退出 Safari"), .quitApp(name: "Safari", force: true))
        XCTAssertEqual(ProcessCommandParser.parse("kill chrome"), .quitApp(name: "chrome", force: true))
        XCTAssertEqual(ProcessCommandParser.parse("quit Notes"), .quitApp(name: "Notes", force: false))
        XCTAssertEqual(ProcessCommandParser.parse("端口 3000"), .port(3000))
        XCTAssertEqual(ProcessCommandParser.parse("端口:8080"), .port(8080))
        XCTAssertEqual(ProcessCommandParser.parse("port 5173"), .port(5173))
        XCTAssertEqual(ProcessCommandParser.parse("kill :3000"), .port(3000))
        XCTAssertEqual(ProcessCommandParser.parse("kill 3000"), .port(3000))
        XCTAssertEqual(ProcessCommandParser.parse("结束端口 9000"), .port(9000))
        for no in ["关闭", "退出", "killer", "closer app", "quitting", "端口", "端口 0", "端口 70000", "端口 abc", "kill", "微信", "", String(repeating: "关闭 ", count: 30)] {
            XCTAssertNil(ProcessCommandParser.parse(no), no)
        }
    }

    func testProcessPolicyHidesSystemAndSelf() {
        let own = "dev.local.zapthen"
        func ok(_ id: String?, pid: Int32 = 500, regular: Bool = true) -> Bool {
            ProcessPolicy.isListable(RunningAppRef(pid: pid, bundleID: id, name: "x", isRegular: regular), ownBundleID: own, ownPID: 999)
        }
        XCTAssertTrue(ok("com.tencent.xinWeChat"))
        XCTAssertTrue(ok("com.apple.Safari"))
        XCTAssertFalse(ok(own)); XCTAssertFalse(ok("com.tencent.xinWeChat", pid: 999))
        XCTAssertFalse(ok("com.apple.finder")); XCTAssertFalse(ok("com.apple.dock")); XCTAssertFalse(ok("com.apple.loginwindow"))
        XCTAssertFalse(ok("com.apple.systemuiserver")); XCTAssertFalse(ok("x", regular: false)); XCTAssertFalse(ok("x", pid: 1))
        func killable(_ cmd: String, pid: Int32 = 4000, uid: UInt32 = 501) -> Bool { ProcessPolicy.isKillable(PortProcess(pid: pid, command: cmd, uid: uid), uid: 501, ownPID: 999) }
        XCTAssertTrue(killable("node")); XCTAssertTrue(killable("python3"))
        XCTAssertFalse(killable("node", uid: 0), "不是当前用户的进程"); XCTAssertFalse(killable("launchd")); XCTAssertFalse(killable("WindowServer"))
        XCTAssertFalse(killable("node", pid: 999)); XCTAssertFalse(killable("node", pid: 1))
    }

    func testLsofParser() {
        let out = "p4321\ncnode\nu501\np4321\ncnode\nu501\np88\ncpython3\nu501\np1\ncladpd\nu0\n"
        XCTAssertEqual(LsofParser.parse(out), [PortProcess(pid: 4321, command: "node", uid: 501), PortProcess(pid: 88, command: "python3", uid: 501), PortProcess(pid: 1, command: "ladpd", uid: 0)])
        XCTAssertTrue(LsofParser.parse("").isEmpty)
        XCTAssertTrue(LsofParser.parse("garbage\n\n").isEmpty)
    }

    func testSearchRowsForQuitAndPort() {
        let apps = [RunningAppRef(pid: 100, bundleID: "com.tencent.xinWeChat", name: "微信", otherNames: ["WeChat"]),
                    RunningAppRef(pid: 101, bundleID: "dev.local.zapthen", name: "Zapthen"),
                    RunningAppRef(pid: 102, bundleID: "com.apple.finder", name: "访达", otherNames: ["Finder"]),
                    RunningAppRef(pid: 103, bundleID: "com.apple.Safari", name: "Safari")]
        let src = PanelSearchSources(runningApps: apps, ownBundleID: "dev.local.zapthen", ownPID: 101,
                                     portLookup: { $0 == 3000 ? [PortProcess(pid: 4000, command: "node", uid: 501), PortProcess(pid: 1, command: "launchd", uid: 0)] : [] }, currentUID: 501)
        func rows(_ q: String) -> [SearchRow] { PanelSearch.run(query: q, sources: src).filter { $0.kind == .process } }
        XCTAssertEqual(rows("关闭 微信").map(\.command), [.quitApp(pid: 100, name: "微信", force: false)])
        XCTAssertEqual(rows("强制退出 wechat").map(\.command), [.quitApp(pid: 100, name: "微信", force: true)])
        XCTAssertEqual(rows("退出 wx").map(\.command), [.quitApp(pid: 100, name: "微信", force: false)], "拼音首字母")
        func killable(_ q: String) -> [SearchCommand] { rows(q).map(\.command).filter { if case .notice = $0 { return false }; return true } }
        func notices(_ q: String) -> Int { rows(q).filter { if case .notice = $0.command { return true }; return false }.count }
        XCTAssertTrue(killable("退出 zapthen").isEmpty, "自己不列"); XCTAssertEqual(notices("退出 zapthen"), 1, "0.22.0 A27：没匹配时给一句说明")
        XCTAssertTrue(killable("退出 访达").isEmpty); XCTAssertTrue(killable("kill finder").isEmpty, "系统进程不列")
        XCTAssertEqual(rows("端口 3000").map(\.command), [.killPort(pid: 4000, command: "node", port: 3000)], "launchd 不列")
        XCTAssertTrue(killable("端口 3001").isEmpty); XCTAssertEqual(notices("端口 3001"), 1, "端口没占用：说明一句")
        XCTAssertEqual(rows("端口 3001").first?.title, "没有程序在用端口 3001")
        XCTAssertFalse(rows("端口 3001").first!.needsConfirm, "说明行回车不执行任何事")
        XCTAssertTrue(rows("关闭 微信").first?.needsConfirm == true)
        XCTAssertEqual(PanelSearch.topIndex(PanelSearch.run(query: "关闭 微信", sources: src)), 0, "结束进程那一行排第一")
    }

    func testCalcPadRowAndConfirmFlow() throws {
        let rows = PanelSearch.run(query: "稿纸", sources: PanelSearchSources())
        XCTAssertTrue(rows.contains { $0.kind == .toolOpen })
        XCTAssertTrue(PanelSearch.run(query: "calc", sources: PanelSearchSources()).contains { $0.command == .openTool(tool: .calc, seed: "") })

        let src = PanelSearchSources(runningApps: [RunningAppRef(pid: 100, bundleID: "com.tencent.xinWeChat", name: "微信")], ownPID: 1)
        let home = PanelHomeModel(entry: EntryModel(EntryInputs()), sources: src)
        var chosen: [SearchCommand] = []
        var pad: [String] = []
        home.onChooseResult = { row, _, _ in chosen.append(row.command) }
        home.onOpenCalcPad = { pad.append($0) }
        home.query = "关闭 微信"
        XCTAssertTrue(home.handle(HomeKey(keyCode: 36)))
        XCTAssertTrue(chosen.isEmpty, "第一次回车只是进入行内确认")
        XCTAssertNotNil(home.confirming)
        XCTAssertTrue(home.handle(HomeKey(keyCode: 53)))
        XCTAssertNil(home.confirming, "Esc 取消确认")
        XCTAssertEqual(home.query, "关闭 微信", "第一次 Esc 只取消确认，不清输入")
        _ = home.handle(HomeKey(keyCode: 36)); _ = home.handle(HomeKey(keyCode: 125))
        XCTAssertNil(home.confirming, "移动高亮取消确认")
        _ = home.handle(HomeKey(keyCode: 126))
        _ = home.handle(HomeKey(keyCode: 36))
        XCTAssertTrue(home.handle(HomeKey(keyCode: 36)))
        XCTAssertEqual(chosen, [.quitApp(pid: 100, name: "微信", force: false)])

        home.query = "12*3+4"
        XCTAssertTrue(home.handle(HomeKey(keyCode: 36, command: true)))
        XCTAssertEqual(pad, ["12*3+4"], "计算结果行上 ⌘回车开稿纸")
        XCTAssertEqual(chosen.count, 1)
    }
}
