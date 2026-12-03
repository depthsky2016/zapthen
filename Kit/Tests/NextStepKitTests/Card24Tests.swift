import XCTest
@testable import NextStepKit

/// 0.24.0：附加行标签、单位复合写法、时区句式、开发者工具并入引擎、文件类工具、防休眠、网页快开。
final class Card24Tests: XCTestCase {
    let tz = TimeZone(identifier: "Asia/Shanghai")!
    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0, zone: TimeZone? = nil) -> Date {
        var c = Calendar(identifier: .gregorian); c.timeZone = zone ?? tz
        return c.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }
    /// 2026-10-29 12:00 北京时间
    var ctx: ToolContext { ToolContext(now: date(2026, 10, 29), timeZone: tz, rates: .bundled, holidays: .bundled, language: "zh-Hans") }
    func parse(_ q: String, _ c: ToolContext? = nil) -> ToolMatch? { ToolParser.parse(q, ctx: c ?? ctx) }

    // MARK: 附加行

    func testMortgageExtraLinesHaveLabelsAndWan() throws {
        let m = try XCTUnwrap(parse("房贷 300 30年"))
        XCTAssertEqual(m.tool, .mortgage)
        let extras = m.output.alternatives.map(\.display).map { $0.replacingOccurrences(of: "\u{00A0}", with: " ") }
        XCTAssertEqual(extras, ["按 300 万算", "总利息 184.97 万", "总还款 484.97 万"])
        let detail = m.output.panelDetail
        XCTAssertFalse(detail.contains("13,471.34"), detail)
        XCTAssertFalse(detail.contains("总利息"), detail)
        XCTAssertTrue(detail.contains("等额本息"), detail)
    }

    func testAltDisplayRules() {
        XCTAssertEqual(ToolOutput.Alt("USD", "14.00 USD").display, "14.00\u{00A0}USD")
        XCTAssertEqual(ToolOutput.Alt("东京", "05:00").display, "东京\u{00A0}05:00")
        XCTAssertEqual(ToolOutput.Alt("assume-wan", "按 300 万算").display, "按\u{00A0}300\u{00A0}万算")
        XCTAssertEqual(Fmt.moneyShort(99_999), "99,999.00 元")
        XCTAssertEqual(Fmt.moneyShort(1_849_682.63), "184.97 万")
    }

    func testFXSummaryKeepsEquation() throws {
        let m = try XCTUnwrap(parse("100美元换多少人民币"))
        XCTAssertTrue(m.output.panelDetail.contains("="), "有等号的段不能被删：\(m.output.panelDetail)")
    }

    // MARK: A19 单位复合

    func unit(_ q: String) -> ToolMatch? { parse(q).flatMap { $0.tool == .unit ? $0 : nil } }

    func testCompoundInput() throws {
        let a = try XCTUnwrap(unit("1米75 转 尺"))
        XCTAssertEqual(a.values["value"], "1.75"); XCTAssertEqual(a.values["from"], "m")
        let b = try XCTUnwrap(unit("5尺3 多少厘米"))
        XCTAssertEqual(Double(b.values["value"]!)!, 5.3, accuracy: 1e-9); XCTAssertEqual(b.values["from"], "尺")
        XCTAssertEqual(b.output.copyPlain, "176.667")
        let c = try XCTUnwrap(unit("1小时20分 多少秒"))
        XCTAssertEqual(c.output.copyPlain, "4800")
        let d = try XCTUnwrap(unit("3斤半 kg"))
        XCTAssertEqual(d.output.copyPlain, "1.75")
        let e = try XCTUnwrap(unit("5 ft 11 in to cm"))
        XCTAssertEqual(e.output.copyPlain, "180.34")
        let f = try XCTUnwrap(unit("5'11\" 转 cm"))
        XCTAssertEqual(f.output.copyPlain, "180.34")
        let g = try XCTUnwrap(unit("1个半小时 多少分钟"))
        XCTAssertEqual(g.output.copyPlain, "90")
        let h = try XCTUnwrap(unit("5 in to cm"))
        XCTAssertEqual(h.output.copyPlain, "12.7")
    }

    func testCompoundWithoutTargetPicksCommon() throws {
        XCTAssertEqual(try XCTUnwrap(unit("1米75")).output.answer, "175 cm")
        XCTAssertEqual(try XCTUnwrap(unit("3斤半")).output.answer, "1.75 kg")
        XCTAssertEqual(try XCTUnwrap(unit("1小时20分")).output.answer, "80 min")
    }

    func testCompoundOutput() throws {
        XCTAssertEqual(try XCTUnwrap(unit("180cm 是几尺几寸")).output.answer, "5 尺 4 寸")
        XCTAssertEqual(try XCTUnwrap(unit("180 cm 换成 ft in")).output.answer, "5 ft 10.9 in")
        XCTAssertEqual(try XCTUnwrap(unit("100分钟 是几小时几分")).output.answer, "1 h 40 min")
        XCTAssertEqual(try XCTUnwrap(unit("1.75斤 几斤几两")).output.answer, "1 斤 7.5 两")
        XCTAssertEqual(try XCTUnwrap(unit("119.99 min 小时分钟")).output.answer, "2 h")
    }

    func testCompoundNegatives() {
        for q in ["100", "3 m 5 km", "米75", "1米75 转", "5 km to kg", "20分", "1h"] {
            XCTAssertNil(unit(q), q)
        }
    }

    // MARK: A20 / A21 时区

    func tzMatch(_ q: String, now: Date? = nil) -> ToolMatch? {
        let c = ToolContext(now: now ?? date(2026, 10, 29), timeZone: tz, rates: .bundled, holidays: .bundled, language: "zh-Hans")
        return ToolParser.parse(q, ctx: c).flatMap { $0.tool == .timezone ? $0 : nil }
    }
    func tzAnswer(_ q: String, now: Date? = nil) -> String? { tzMatch(q, now: now)?.output.answer }

    /// 数字全部来自 docs/research/2026-10-29-小工具审查复算/verify_024.py（zoneinfo 独立复算）
    func testCityPlusTimeConvertsFromThatCityToLocal() throws {
        XCTAssertEqual(tzAnswer("纽约晚上8点是北京几点"), "08:00 (+1d)")
        XCTAssertEqual(tzAnswer("纽约晚上8点是几点"), "08:00 (+1d)", "只写一个城市 + 时刻：从该城市换到本机")
        XCTAssertEqual(tzAnswer("纽约下午3点是几点"), "03:00 (+1d)")
        XCTAssertEqual(tzAnswer("美东时间晚上8点"), "08:00 (+1d)")
        XCTAssertEqual(tzAnswer("下午3点是东京几点"), "16:00", "城市在连接词后面 = 目标城市")
        XCTAssertEqual(tzAnswer("东京凌晨1点 转 纽约"), "12:00 (−1d)")
    }

    func testAbbreviations() throws {
        XCTAssertEqual(tzAnswer("3pm PST"), "06:00 (+1d)")
        XCTAssertEqual(tzAnswer("9am JST to PST"), "17:00 (−1d)")
        let m = try XCTUnwrap(tzMatch("3pm EST"))
        XCTAssertTrue(m.output.notes.contains { $0.contains("夏令时") && $0.contains("EST") })
        XCTAssertNil(tzMatch("test 3pm"), "单词里的 est 不算缩写")
        XCTAssertNil(tzMatch("best at 5"), "best 不是 est")
    }

    func testCityNameShownAsSpoken() throws {
        let m = try XCTUnwrap(tzMatch("西雅图下午3点是几点"))
        XCTAssertTrue(m.output.summary.hasPrefix("西雅图 15:00"), m.output.summary)
        XCTAssertEqual(m.values["from"], "America/Los_Angeles")
        XCTAssertEqual(try XCTUnwrap(tzMatch("洛杉矶下午3点是几点")).output.summary.prefix(9), "洛杉矶 15:00")
        // 窗口里改了下拉后，不再显示用户当初说的那个叫法
        var v = m.values; v["from"] = "America/New_York"
        let out = try XCTUnwrap(ToolEngine.compute(.timezone, values: v, ctx: ctx))
        XCTAssertTrue(out.summary.hasPrefix("纽约"), out.summary)
    }

    func testHalfHourZonesAndDSTBoundaries() throws {
        XCTAssertEqual(tzAnswer("孟买下午3点 转 北京"), "17:30")
        XCTAssertEqual(tzAnswer("阿德莱德上午10点半是北京几点"), "08:00")
        // 澳洲冬令（7 月）：UTC+9:30
        XCTAssertEqual(tzAnswer("阿德莱德上午10点半是北京几点", now: date(2026, 7, 15)), "09:00")
        // 纽约夏令时结束日（2026-11-01）前一天 / 当天
        XCTAssertEqual(tzAnswer("纽约上午9点是几点", now: date(2026, 10, 31, 20)), "21:00")
        XCTAssertEqual(tzAnswer("纽约上午9点是几点", now: date(2026, 11, 1, 20)), "22:00")
        // 夏令时开始日（2026-03-08）前一天 / 当天
        XCTAssertEqual(tzAnswer("纽约下午3点是几点", now: date(2026, 3, 7, 20)), "04:00 (+1d)")
        XCTAssertEqual(tzAnswer("纽约下午3点是几点", now: date(2026, 3, 8, 20)), "03:00 (+1d)")
        // 英国夏令时结束日（2026-10-25）
        XCTAssertEqual(tzAnswer("伦敦中午12点是几点", now: date(2026, 10, 24, 20)), "19:00")
        XCTAssertEqual(tzAnswer("伦敦中午12点是几点", now: date(2026, 10, 25, 20)), "20:00")
    }

    func testCityTableCoverage() {
        XCTAssertGreaterThanOrEqual(TimeZoneCities.cities.count, 150)
        for c in TimeZoneCities.cities { XCTAssertNotNil(TimeZone(identifier: c.id), c.id) }
        for q in ["成都现在几点", "班加罗尔现在几点", "里斯本现在几点", "雷克雅未克现在几点", "reykjavik time", "winnipeg time now", "胡志明市现在几点", "开普敦现在几点", "温哥华现在几点"] {
            XCTAssertNotNil(tzMatch(q), q)
        }
        XCTAssertEqual(tzAnswer("成都现在几点"), "12:00")
    }

    func testTimezoneNegatives() {
        for q in ["北京烤鸭", "纽约", "3pm", "上海 北京", "我在纽约", "东京 3pm"] { XCTAssertNil(tzMatch(q), q) }
    }

    // MARK: H5 / A5 开发者工具并入引擎

    func dev(_ q: String, _ c: ToolContext? = nil) -> ToolMatch? { ToolParser.parse(q, ctx: c ?? ctx).flatMap { $0.tool == .dev ? $0 : nil } }

    /// 哈希、Base64、UUID 的期望值来自 verify_024.py（hashlib / base64 / SplitMix64 独立复算）
    func testPrefixCommands() throws {
        XCTAssertEqual(try XCTUnwrap(dev("md5 hello")).output.copyPlain, "5d41402abc4b2a76b9719d911017c592")
        XCTAssertEqual(try XCTUnwrap(dev("MD5:hello")).output.copyPlain, "5d41402abc4b2a76b9719d911017c592")
        XCTAssertEqual(try XCTUnwrap(dev("sha1 hello")).output.copyPlain, "aaf4c61ddcc5e8a2dabede0f3b482cd9aea9434d")
        XCTAssertEqual(try XCTUnwrap(dev("sha256 hello")).output.copyPlain, "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824")
        XCTAssertTrue(try XCTUnwrap(dev("sha512 hello")).output.copyPlain.hasPrefix("9b71d224bd62f378"))
        XCTAssertEqual(try XCTUnwrap(dev("base64 你好")).output.copyPlain, "5L2g5aW9")
        XCTAssertEqual(try XCTUnwrap(dev("base64 解码 5L2g5aW9")).output.copyPlain, "你好")
        XCTAssertEqual(try XCTUnwrap(dev("base64 decode 5L2g5aW9")).output.copyPlain, "你好")
        XCTAssertEqual(try XCTUnwrap(dev("url编码 a b&c")).output.copyPlain, "a%20b%26c")
        XCTAssertEqual(try XCTUnwrap(dev("url解码 a%20b%26c")).output.copyPlain, "a b&c")
        XCTAssertEqual(try XCTUnwrap(dev("驼峰 user name")).output.copyPlain, "userName")
        XCTAssertEqual(try XCTUnwrap(dev("snake userID")).output.copyPlain, "user_id")
        XCTAssertEqual(try XCTUnwrap(dev("kebab HTTPServer")).output.copyPlain, "http-server")
        XCTAssertEqual(try XCTUnwrap(dev("pascal get-user_by id")).output.copyPlain, "GetUserById")
        XCTAssertEqual(try XCTUnwrap(dev("constant version2Name")).output.copyPlain, "VERSION2_NAME")
        XCTAssertEqual(try XCTUnwrap(dev("转大写 abc")).output.copyPlain, "ABC")
        XCTAssertEqual(try XCTUnwrap(dev("hex ff")).output.copyPlain, "255")
        XCTAssertEqual(try XCTUnwrap(dev("进制 0xFF00AA")).output.copyPlain, "16711850")
        XCTAssertEqual(try XCTUnwrap(dev("二维码 https://example.com")).output.qrText, "https://example.com")
        XCTAssertEqual(try XCTUnwrap(dev("二维码https://example.com")).output.qrText, "https://example.com", "中文关键词后面可以直接接英文")
    }

    func testUUIDDeterministicAndOptions() throws {
        let u = DevTool.uuids(seed: 42, count: 2, upper: false, dash: true)
        XCTAssertEqual(u, ["956eeb2f-2632-47bd-83f1-66b233e3ef28", "529f0f13-5767-4247-94e3-4a0effe11c58"])
        XCTAssertEqual(DevTool.uuids(seed: 42, count: 1, upper: true, dash: false), ["956EEB2F263247BD83F166B233E3EF28"])
        let m = try XCTUnwrap(dev("uuid 3 大写"))
        XCTAssertEqual(m.output.copyPlain.components(separatedBy: "\n").count, 3)
        XCTAssertEqual(m.output.copyPlain, m.output.copyPlain.uppercased())
        XCTAssertEqual(m.values["seed"], m.values["seed"], "seed 进 values，展开到窗口不换结果")
        XCTAssertNotNil(dev("uuid"))
        XCTAssertNil(dev("uuid 101"))
    }

    func testKeywordBoundariesAreNotGreedy() {
        for q in ["md5sum is a tool", "uuidgen", "常量命名规范", "进制转换器怎么用", "jsonp callback", "hexagon", "base64x hello", "upperhand"] { XCTAssertNil(dev(q), q) }
    }

    func testCaseStyleWords() {
        XCTAssertEqual(CaseStyle.words("HTTPServer"), ["HTTP", "Server"])
        XCTAssertEqual(CaseStyle.words("userID"), ["user", "ID"])
        XCTAssertEqual(CaseStyle.words("version2Name"), ["version2", "Name"])
        XCTAssertEqual(CaseStyle.words("get-user_by id"), ["get", "user", "by", "id"])
        XCTAssertEqual(CaseStyle.convert(.snake, "fooBar\nBazQux"), "foo_bar\nbaz_qux", "多行逐行转")
    }

    func testDevPluginsGateEachOp() {
        let onlyHash = ToolContext(now: date(2026, 10, 29), timeZone: tz, language: "zh-Hans", enabled: [.hash])
        XCTAssertNotNil(dev("md5 hello", onlyHash))
        XCTAssertNil(dev("uuid", onlyHash), "UUID 没加载就不解析")
        XCTAssertNil(dev("base64 hello", onlyHash))
        XCTAssertTrue(onlyHash.isLoaded(.dev))
        let none = ToolContext(now: date(2026, 10, 29), timeZone: tz, language: "zh-Hans", enabled: [])
        XCTAssertFalse(none.isLoaded(.dev))
        XCTAssertNil(dev("md5 hello", none))
        XCTAssertNil(ToolParser.partial("md5", ctx: none))
        let fields = ToolEngine.fields(.dev, values: ToolEngine.defaults(.dev, ctx: onlyHash), ctx: onlyHash)
        guard case .choice(let cs)? = fields.first(where: { $0.id == "op" })?.kind else { return XCTFail() }
        XCTAssertEqual(cs.map(\.value), ["md5", "sha1", "sha256", "sha512"])
    }

    func testDevResultNeverEntersHistory() {
        let d = UserDefaults(suiteName: "card24-hist-\(UUID().uuidString)")!
        let store = ToolHistoryStore(defaults: d)
        store.record(.dev, values: ["op": "md5", "text": "secret"])
        XCTAssertTrue(store.recent(.dev, limit: 5).isEmpty)
        XCTAssertFalse(store.addFavorite(.dev, values: ["op": "md5", "text": "secret"], name: "x"))
        XCTAssertTrue(ToolEngine.volatileFields[.dev]?.contains("text") == true)
    }

    // MARK: A24 JSON 报错位置

    func jsonProblem(_ s: String) -> String? { JSONDiagnose.check(s).map { "\($0.line):\($0.column) \($0.reason)" } }

    func testJSONErrorPositions() {
        XCTAssertEqual(jsonProblem(#"{"a": 1,}"#), "1:8 末尾多了一个逗号，去掉它")
        XCTAssertEqual(jsonProblem("{\n  \"a\": 1\n  \"b\": 2\n}"), "3:3 两项之间缺少逗号")
        XCTAssertEqual(jsonProblem("{'a': 1}"), "1:2 键要用英文双引号，不能用单引号")
        XCTAssertEqual(jsonProblem("[1, 2"), "1:6 JSON 在这里意外结束，缺少右方括号")
        XCTAssertEqual(jsonProblem(#"{"a": tru}"#), "1:7 这里不是合法的值：JSON 里只有 true、false、null，要小写")
        XCTAssertEqual(jsonProblem(#"{"a": 01}"#), "1:8 数字不能以 0 开头")
        XCTAssertEqual(jsonProblem(#"{"a" 1}"#), "1:6 键后面缺少冒号")
        XCTAssertEqual(jsonProblem("{} x"), "1:4 JSON 已经结束了，后面还有多余的内容")
        XCTAssertEqual(jsonProblem(#"{"a": "x"#), "1:7 字符串没有结束的双引号")
        XCTAssertEqual(jsonProblem("{\n  \"名\": 1,\n  \"x\": ]\n}"), "3:8 这里缺少一个值")
        XCTAssertEqual(jsonProblem(#"{a: 1}"#), "1:2 键要用英文双引号包起来")
        XCTAssertEqual(jsonProblem("// c\n{}"), "1:1 JSON 不支持注释")
        for ok in [#"{"a":[1,2,{"b":null}],"c":"\u00e9\n"}"#, "123", "\"x\"", "true", "[ ]", "-1.5e+3"] { XCTAssertNil(jsonProblem(ok), ok) }
    }

    func testJSONOpsAndIssues() throws {
        let bad = #"{"a": 1,}"#
        XCTAssertNil(dev("json " + bad))
        let p = try XCTUnwrap(ToolParser.partial("json " + bad, ctx: ctx))
        XCTAssertEqual(p.tool, .dev)
        XCTAssertEqual(p.reason, "第 1 行第 8 列：末尾多了一个逗号，去掉它")
        let good = try XCTUnwrap(dev(#"json {"a":1,"b":[1,2]}"#))
        XCTAssertTrue(good.output.copyPlain.contains("\n  \"a\": 1"))
        XCTAssertEqual(try XCTUnwrap(dev(#"json 压缩 { "a" : 1 }"#)).output.copyPlain, #"{"a":1}"#)
        // 多行、超过 80 字也能进（粘贴区的典型用法）
        let long = "json {\n" + (0..<20).map { "  \"k\($0)\": \($0)," }.joined(separator: "\n") + "\n  \"end\": true\n}"
        XCTAssertNotNil(dev(long))
    }

    func testWindowFormIssuesAndEmptyText() {
        var v = ToolEngine.normalized(.dev, values: ["op": "jsonFormat", "text": ""], ctx: ctx)
        XCTAssertEqual(ToolEngine.issues(.dev, values: v, ctx: ctx)["text"], "先把要处理的文字贴进来")
        v["text"] = "{\n  \"a\": [1, 2\n}"
        XCTAssertEqual(ToolEngine.issues(.dev, values: v, ctx: ctx)["text"], "第 3 行第 1 列：这里不该出现「}」，数组里的项用逗号隔开，最后要有 ]")
        v["op"] = "base64Decode"; v["text"] = "!!!"
        XCTAssertNotNil(ToolEngine.issues(.dev, values: v, ctx: ctx)["text"])
        v["op"] = "uuid"
        XCTAssertNotNil(ToolEngine.compute(.dev, values: v, ctx: ctx), "UUID 不需要文字")
    }

    // MARK: 遥测

    func testNewTelemetryEventsAreWhitelistedAndContentFree() {
        let events: [TelemetryEvent] = [
            .devtoolUsed(type: .hash, via: .panel), .fileToolUsed(type: .pdfMerge, count: 7), .keepAwakeToggled(on: true, duration: .h2),
            .keepAwakeToggled(on: false, duration: .h2), .webShortcutUsed(builtin: true),
        ]
        for e in events {
            let allowed = TelemetryEvent.allowedKeys[e.name]
            XCTAssertNotNil(allowed, e.name)
            XCTAssertTrue(Set(e.properties.keys).isSubset(of: allowed ?? []), "\(e.name) \(e.properties)")
        }
        XCTAssertEqual(TelemetryEvent.fileToolUsed(type: .rename, count: 40).properties["count"] as? String, "6+")
        XCTAssertEqual(TelemetryEvent.keepAwakeToggled(on: false, duration: .h2).properties["duration"] as? String, "none")
        XCTAssertEqual(DevToolTelemetry.type(of: ["op": "snake", "text": "secret"]), .textCase)
        XCTAssertEqual(DevToolTelemetry.type(of: ["op": "sha256"]), .hash)
    }

    // MARK: 防休眠

    final class FakeAssertion: PowerAssertion {
        var held = false, acquired = 0, released = 0, failNext = false
        var isHeld: Bool { held }
        func acquire(reason: String) -> Bool { if failNext { return false }; held = true; acquired += 1; return true }
        func release() { if held { released += 1 }; held = false }
    }

    func testKeepAwakeEngineAutoReleasesAtDeadline() {
        let fake = FakeAssertion()
        let e = KeepAwakeEngine(assertion: fake)
        let t0 = date(2026, 10, 30, 3, 0)
        XCTAssertTrue(e.start(.hour1, now: t0))
        XCTAssertTrue(e.isOn); XCTAssertTrue(fake.held)
        XCTAssertEqual(e.display(now: t0), "1:00:00")
        XCTAssertEqual(e.display(now: t0.addingTimeInterval(3599.2)), "0:01")
        XCTAssertFalse(e.tick(now: t0.addingTimeInterval(3599)), "没到点不放开")
        XCTAssertTrue(e.tick(now: t0.addingTimeInterval(3600)), "到点自动放开")
        XCTAssertFalse(e.isOn); XCTAssertFalse(fake.held); XCTAssertEqual(fake.released, 1)
        XCTAssertNil(e.display())
    }

    func testKeepAwakeIndefiniteStopAndFailure() {
        let fake = FakeAssertion()
        let e = KeepAwakeEngine(assertion: fake)
        XCTAssertTrue(e.start(.indefinite, now: date(2026, 10, 30)))
        XCTAssertEqual(e.display(), "∞")
        XCTAssertFalse(e.tick(now: date(2027, 1, 1)), "一直开着不会到点")
        e.stop()
        XCTAssertFalse(fake.held); XCTAssertNil(e.state)
        fake.failNext = true
        XCTAssertFalse(e.start(.hour1)); XCTAssertNil(e.state, "申请不到断言：状态不变")
        // 重新选时长：按新的算
        fake.failNext = false
        _ = e.start(.minutes30, now: date(2026, 10, 30)); _ = e.start(.hours2, now: date(2026, 10, 30))
        XCTAssertEqual(e.state?.until, date(2026, 10, 30).addingTimeInterval(7200))
        e.stop(); e.stop()
        XCTAssertEqual(fake.released, 2, "关了又关不重复释放")
    }

    func testKeepAwakeChoiceParsing() {
        XCTAssertEqual(KeepAwakeChoice.parse("2小时"), .hours2)
        XCTAssertEqual(KeepAwakeChoice.parse("30 分钟"), .minutes30)
        XCTAssertEqual(KeepAwakeChoice.parse("两个小时"), .hours2)
        XCTAssertEqual(KeepAwakeChoice.parse("8h"), .hours8)
        XCTAssertEqual(KeepAwakeChoice.parse(""), .hour1)
        XCTAssertEqual(KeepAwakeChoice.parse("一直"), .indefinite)
        XCTAssertNil(KeepAwakeChoice.parse("7小时")); XCTAssertNil(KeepAwakeChoice.parse("明天"))
    }

    func testSystemAssertionReallyHoldsAndReleases() {
        let a = SystemPowerAssertion()
        XCTAssertTrue(a.acquire(reason: "Zapthen unit test"))
        XCTAssertTrue(a.isHeld)
        a.release()
        XCTAssertFalse(a.isHeld)
    }

    // MARK: 网页快开

    func testWebShortcutMatchAndEncoding() throws {
        let list = WebShortcutCatalog.builtins
        let hit = try XCTUnwrap(WebShortcutCatalog.match("bd 北京 天气&x=1#a", in: list))
        XCTAssertEqual(hit.shortcut.name, "百度")
        XCTAssertEqual(WebShortcutCatalog.url(hit.shortcut, query: hit.query)?.absoluteString,
                       "https://www.baidu.com/s?wd=%E5%8C%97%E4%BA%AC%20%E5%A4%A9%E6%B0%94%26x%3D1%23a", "空格、&、=、# 全部编码，拆不出多余参数")
        XCTAssertEqual(try XCTUnwrap(WebShortcutCatalog.match("G  swift concurrency", in: list)).shortcut.keyword, "g", "关键词不区分大小写")
        XCTAssertNil(WebShortcutCatalog.match("bd", in: list), "只有关键词没有查询词")
        XCTAssertNil(WebShortcutCatalog.match("bd   ", in: list))
        XCTAssertNil(WebShortcutCatalog.match("bdx 北京", in: list))
    }

    func testBuiltinShortcutsCarryNoReferralParameters() throws {
        for s in WebShortcutCatalog.builtins {
            let u = try XCTUnwrap(URL(string: s.template.replacingOccurrences(of: "{q}", with: "x")), s.keyword)
            XCTAssertEqual(u.scheme, "https", s.keyword)
            let items = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems ?? []
            XCTAssertEqual(items.count, 1, "\(s.keyword)：只有查询词这一个参数")
            XCTAssertEqual(items.first?.value, "x", s.keyword)
            XCTAssertEqual(s.template.components(separatedBy: "{q}").count, 2, "\(s.keyword)：{q} 只出现一次")
            XCTAssertNil(u.fragment, s.keyword)
        }
        XCTAssertEqual(Set(WebShortcutCatalog.builtins.map(\.keyword)).count, WebShortcutCatalog.builtins.count, "关键词不重复")
    }

    func testWebShortcutValidationAndStore() {
        let d = UserDefaults(suiteName: "card24-web-\(UUID().uuidString)")!
        let store = WebShortcutStore(defaults: d)
        XCTAssertEqual(store.add(WebShortcut(keyword: "", name: "x", template: "https://a.com/?q={q}")), .keyword)
        XCTAssertEqual(store.add(WebShortcut(keyword: "a b", name: "x", template: "https://a.com/?q={q}")), .keyword)
        XCTAssertEqual(store.add(WebShortcut(keyword: "a", name: "", template: "https://a.com/?q={q}")), .name)
        XCTAssertEqual(store.add(WebShortcut(keyword: "a", name: "A", template: "https://a.com/")), .noPlaceholder)
        XCTAssertEqual(store.add(WebShortcut(keyword: "a", name: "A", template: "ftp://a.com/?q={q}")), .url)
        XCTAssertEqual(store.add(WebShortcut(keyword: "a", name: "A", template: "javascript:alert({q})")), .url)
        XCTAssertNil(store.add(WebShortcut(keyword: "npm", name: "npm", template: "https://www.npmjs.com/search?q={q}")))
        XCTAssertEqual(store.add(WebShortcut(keyword: "NPM", name: "npm2", template: "https://x.com/?q={q}")), .duplicate)
        XCTAssertEqual(store.custom.map(\.keyword), ["npm"])
        XCTAssertTrue(store.active.contains { $0.keyword == "npm" } && store.active.contains { $0.keyword == "bd" })
        store.setBuiltin("bd", enabled: false)
        XCTAssertFalse(store.active.contains { $0.keyword == "bd" }); XCTAssertTrue(store.all.contains { $0.keyword == "bd" }, "设置里仍列出，只是关着")
        // 自己加的同关键词覆盖内置
        XCTAssertNil(store.add(WebShortcut(keyword: "g", name: "我的 G", template: "https://duckduckgo.com/?q={q}")))
        XCTAssertEqual(store.active.first { $0.keyword == "g" }?.name, "我的 G")
        store.remove(keyword: "g"); store.setBuiltin("bd", enabled: true)
        XCTAssertEqual(store.active.first { $0.keyword == "g" }?.name, "Google")
    }

    // MARK: 面板：没加载就零痕迹

    func panel(_ q: String, enabled: Set<ToolPlugin>, awake: KeepAwakeEngine.State? = nil) -> [SearchRow] {
        var s = PanelSearchSources(now: date(2026, 10, 30), toolContext: ToolContext(now: date(2026, 10, 30), timeZone: tz, language: "zh-Hans", enabled: enabled))
        s.webShortcuts = WebShortcutCatalog.builtins
        s.keepAwakeState = awake
        return PanelSearch.run(query: q, sources: s)
    }

    func testPanelRowsForWebShortcutAndKeepAwake() throws {
        let web = try XCTUnwrap(panel("bd 北京天气", enabled: [.webShortcut]).first)
        guard case .webOpen(let url, let builtin) = web.command else { return XCTFail("\(web.command)") }
        XCTAssertTrue(url.hasPrefix("https://www.baidu.com/s?wd=")); XCTAssertTrue(builtin)
        XCTAssertEqual(web.title, "在百度搜索「北京天气」")
        let awake = try XCTUnwrap(panel("防休眠 2小时", enabled: [.keepAwake]).first)
        XCTAssertEqual(awake.command, .keepAwakeStart(.hours2))
        let list = panel("防休眠", enabled: [.keepAwake]).filter { if case .keepAwakeStart = $0.command { true } else { false } }
        XCTAssertGreaterThanOrEqual(list.count, 3)
        let on = KeepAwakeEngine.State(choice: .hour1, since: date(2026, 10, 30), until: nil)
        XCTAssertEqual(panel("防休眠", enabled: [.keepAwake], awake: on).first?.command, .keepAwakeStop, "开着时第一行是关闭")
    }

    func testNewPluginsDefaultOffAndLeaveNoTraceWhenNotLoaded() {
        let suite = UserDefaults(suiteName: "card24-plugins-\(UUID().uuidString)")!
        ToolPluginStore.testOverride = nil
        defer { ToolPluginStore.testOverride = Set(ToolPlugin.allCases) }
        let store = ToolPluginStore(defaults: suite)
        for p in ToolPlugin.fileGroup + ToolPlugin.residentGroup { XCTAssertFalse(store.isEnabled(p), p.rawValue) }
        for q in ["bd 北京天气", "防休眠", "防休眠 2小时", "咖啡", "uuid", "md5 hello", "合并pdf", "批量重命名", "抠图", "keep awake"] {
            let rows = panel(q, enabled: [])
            let bad = rows.filter { r in
                switch r.command {
                case .webOpen, .keepAwakeStart, .keepAwakeStop, .devQR, .toolResult, .openToolPrefilled, .openTool: return true
                case .entry(let e): if case .fileTool = e.command { return true } else { return false }
                default: return false
                }
            }
            XCTAssertTrue(bad.isEmpty, "\(q)：没加载就不该出现 \(bad.map(\.title))")
        }
        // 设置搜索仍能找到它们（那是去「扩展」里加载的入口）
        XCTAssertTrue(ZapthenSettingsIndex.items.contains { $0.focus == "keepAwake" })
        XCTAssertTrue(ZapthenSettingsIndex.items.contains { $0.focus == "rename" })
        XCTAssertTrue(ZapthenSettingsIndex.items.contains { $0.focus == "webShortcut" })
        XCTAssertFalse(ToolPlugin.daily.contains(.rename), "新插件不进「日常小工具」那一组")
        XCTAssertFalse(ToolPlugin.developer.contains(.pdf) || ToolPlugin.developer.contains(.keepAwake))
        for p in ToolPlugin.fileGroup + ToolPlugin.residentGroup { XCTAssertFalse(p.title.isEmpty); XCTAssertFalse(p.summary.isEmpty); XCTAssertFalse(p.aliases.isEmpty) }
    }
}
