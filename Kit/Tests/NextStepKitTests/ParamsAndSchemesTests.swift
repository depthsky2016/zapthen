import XCTest
@testable import NextStepKit

/// 放宽 mailto: 等校验、`{param:…}` 用户参数、预设参数表单背后的逻辑，以及备忘录写入的纯逻辑部分。
@MainActor
final class ParamsAndSchemesTests: XCTestCase {
    private func tmp() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("nextstep-params-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private func model() -> ActionsSettingsModel {
        ActionsSettingsModel(store: ActionConfigStore(url: tmp().appendingPathComponent("actions.json")))
    }
    private func preset(_ id: String) -> ExtensionPreset { ExtensionCatalog.builtin.items.first { $0.id == id }! }
    private func expand(_ a: CustomAction, _ text: String = "hi", url: String? = nil) -> String? {
        URLTemplate.expand(a.urlTemplate, text: text, pageURL: url, params: a.paramValues)?.absoluteString
    }

    // MARK: scheme 白名单

    func testOpaqueSchemesAreAllowed() {
        for t in ["mailto:?body={text}", "mailto:me@example.com?subject=Hi&body={text}", "tel:{text}", "sms:{text}",
                  "facetime:{text}", "facetime-audio:{text}", "MAILTO:?body={text}"] {
            XCTAssertNil(URLTemplate.validate(t), "\(t) 应放行：\(URLTemplate.validate(t) ?? "")")
        }
        XCTAssertEqual(URLTemplate.expand("mailto:?body={text}", text: "a b&c", pageURL: nil)?.absoluteString, "mailto:?body=a%20b%26c")
        XCTAssertEqual(URLTemplate.expand("tel:{text}", text: "+86 138", pageURL: nil)?.absoluteString, "tel:%2B86%20138")
    }

    func testDangerousAndUnlistedSchemesAreRejected() {
        let bad = ["ssh://root@host/{text}", "ssh:{text}", "vnc://host/?{text}", "sftp://h/{text}", "telnet://h/{text}", "smb://h/{text}", "afp://h/{text}",
                   "x-apple.systempreferences:com.apple.preference.security?{text}", "x-apple.systempreferences://{text}",
                   "file:///etc/{text}", "javascript:alert({text})", "javascript://%0Aalert({text})", "data:text/plain,{text}", "vbscript:{text}",
                   "about:blank?{text}", "blob:https://x.example/{text}", "ftp://h/{text}",
                   "imessage:{text}", "x-man-page:{text}", "tel//{text}", "https:example.com/?q={text}", "obsidian:new?x={text}"]
        for t in bad { XCTAssertNotNil(URLTemplate.validate(t), "\(t) 必须拦住") }
        // 仍要有 {text} / {url}、不能有空白
        XCTAssertNotNil(URLTemplate.validate("mailto:me@example.com"))
        XCTAssertNotNil(URLTemplate.validate("mailto:?body={text} x"))
        XCTAssertNil(URLTemplate.validate("raycast://extensions/x?fallbackText={text}"), "带 // 的 App 自定义协议照旧放行")
    }

    func testOpaqueSchemeListMatchesPythonExporter() throws {
        let py = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("scripts/extract_extensions.py")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: py.path), "读 monorepo 的 scripts/extract_extensions.py，公开仓库不带，跳过")
        let src = try String(contentsOf: py, encoding: .utf8)
        func set(_ name: String) throws -> Set<String> {
            let line = try XCTUnwrap(src.components(separatedBy: "\n").first { $0.hasPrefix("\(name) = {") }, "找不到 \(name)")
            let body = try XCTUnwrap(line.components(separatedBy: "{").last?.components(separatedBy: "}").first)
            return Set(body.components(separatedBy: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"")) })
        }
        XCTAssertEqual(try set("OPAQUE_SCHEMES"), URLTemplate.opaqueSchemes, "scripts/extract_extensions.py 的 OPAQUE_SCHEMES 要与 URLTemplate.opaqueSchemes 一致")
        XCTAssertEqual(try set("APP_SCHEMES"), ExtensionCatalogTests.appSchemes, "APP_SCHEMES 要与单测里的白名单一致")
    }

    // MARK: {param:…}

    func testParamsDoNotReplaceTextPlaceholder() {
        XCTAssertNotNil(URLTemplate.validate("https://x.example/?v={param:vault}"), "只有 param 没有 {text}：不行")
        XCTAssertNil(URLTemplate.validate("https://x.example/?q={text}&v={param:vault}"))
        XCTAssertNil(URLTemplate.validate("mailto:{param:email}?body={text}"))
        for t in ["https://x.example/?q={text}&v={param:}", "https://x.example/?q={text}&v={param:a/b}", "https://x.example/?q={text}&v={param:vault",
                  "https://x.example/?q={text}&v={param:{text}}", "https://x.example/?q={text}&v={param:" + String(repeating: "a", count: 33) + "}"] {
            XCTAssertNotNil(URLTemplate.validate(t), "\(t) 参数写法不对")
        }
        XCTAssertEqual(URLTemplate.paramNames(in: "x://?a={param:b}&c={param:a}&d={param:b}&q={text}"), ["b", "a"], "按首次出现的先后、去重")
        XCTAssertEqual(URLTemplate.paramNames(in: "https://x.example/?q={text}"), [])
        XCTAssertTrue(URLTemplate.isValidParamName("库名-1_a") && !URLTemplate.isValidParamName("a b") && !URLTemplate.isValidParamName(""))
    }

    func testParamExpansionEncodesAndDropsEmptyQueryItems() {
        let t = "obsidian://new?file={param:file}&content={text}&silent=true&vault={param:vault}"
        func e(_ p: [String: String]) -> String { URLTemplate.expand(t, text: "x", pageURL: nil, params: p)!.absoluteString }
        XCTAssertEqual(e(["file": "收集", "vault": "My Vault&x"]), "obsidian://new?file=%E6%94%B6%E9%9B%86&content=x&silent=true&vault=My%20Vault%26x")
        XCTAssertEqual(e(["file": "收集", "vault": "   "]), "obsidian://new?file=%E6%94%B6%E9%9B%86&content=x&silent=true", "选填留空：整项去掉，不留 &vault=")
        XCTAssertEqual(e(["file": " a "]), "obsidian://new?file=a&content=x&silent=true", "没给 = 留空；首尾空白去掉")
        XCTAssertEqual(e([:]), "obsidian://new?content=x&silent=true", "第一项留空：连同后面的 & 一起去掉")
        XCTAssertEqual(URLTemplate.expand("https://x.example/?v={param:v}", text: "x", pageURL: nil)?.absoluteString, "https://x.example/", "唯一一项留空：? 也不留")
        XCTAssertEqual(URLTemplate.expand("https://x.example/?v={param:v}#top&q={text}", text: "x", pageURL: nil, params: [:])?.absoluteString,
                       "https://x.example/#top&q=x", "# 之后不算查询串")
        XCTAssertEqual(URLTemplate.expand("mailto:{param:email}?body={text}", text: "x", pageURL: nil, params: ["email": "me@example.com"])?.absoluteString,
                       "mailto:me%40example.com?body=x")
        XCTAssertEqual(URLTemplate.expand("mailto:{param:email}?body={text}", text: "x", pageURL: nil)?.absoluteString, "mailto:?body=x", "路径位置留空只去掉 token")
        // 参数值里的花括号 / 占位符不会被二次展开
        XCTAssertEqual(URLTemplate.expand("https://x.example/?a={param:p}&q={text}", text: "T", pageURL: nil, params: ["p": "{text}"])?.absoluteString,
                       "https://x.example/?a=%7Btext%7D&q=T")
        let long = String(repeating: "a", count: 900)
        XCTAssertEqual(URLTemplate.expand("https://x.example/?a={param:p}&q={text}", text: "T", pageURL: nil, params: ["p": long])?.absoluteString.count,
                       "https://x.example/?a=&q=T".count + URLTemplate.maxParamValueLength)
    }

    // MARK: 预设与表单

    func testPresetJSONIsBackwardCompatibleAndParsesParams() throws {
        let old = try XCTUnwrap(ExtensionCatalog.decode(Data(#"{"version":1,"items":[{"id":"x","name":"X","urlTemplate":"https://x.com/?q={text}"}]}"#.utf8)))
        XCTAssertEqual(old.items.first?.params, [])
        XCTAssertEqual(old.items.first?.needsForm, false)
        let new = try XCTUnwrap(ExtensionCatalog.decode(Data(#"""
        {"version":1,"items":[
          {"id":"a","name":"A","urlTemplate":"https://a.example/?q={text}&v={param:vault}","params":[{"name":"vault","label":"库名","default":"Main","required":false}]},
          {"id":"b","name":"B","urlTemplate":"https://b.example/?q={text}&v={param:vault}","params":[{"name":"vault"}]},
          {"id":"c","name":"C","urlTemplate":"https://c.example/?v={param:vault}","params":[{"name":"vault"}]},
          {"id":"d","name":"D","urlTemplate":"https://d.example/?q={text}","params":[{"name":"bad name"}]},
          {"id":"e","name":"E","urlTemplate":"https://e.example/?q={text}&a={param:p}","params":[{"name":"p"},{"name":"p"}]}
        ]}
        """#.utf8)))
        XCTAssertEqual(new.items.map(\.id), ["a", "b"], "c 只有 param 没有 {text}；d 参数名不合法；e 参数重名")
        XCTAssertEqual(new.items[0].params, [PresetParam(name: "vault", label: "库名", defaultValue: "Main", required: false)])
        XCTAssertEqual(new.items[1].params.first?.label, "vault", "没写说明就用名称")
        XCTAssertEqual(new.items[1].params.first?.required, true, "默认必填")
        XCTAssertTrue(new.items[0].needsForm)
    }

    func testBuiltinPresetsWithParamsAreConsistent() {
        let withParams = ExtensionCatalog.builtin.items.filter(\.needsForm)
        XCTAssertTrue(["obsidian-inbox", "obsidian-daily", "obsidian-search", "bear-append", "mail-self", "shortcuts-notes", "shortcuts-run"]
            .allSatisfy { id in withParams.contains { $0.id == id } })
        for p in withParams {
            let names = Set(URLTemplate.paramNames(in: p.urlTemplate))
            XCTAssertEqual(Set(p.params.map(\.name)), names, "\(p.id) 声明的参数要和模板里的一致")
        }
        XCTAssertEqual(preset("shortcuts-notes").params.first?.defaultValue, "Zapthen Notes")
        XCTAssertEqual(preset("obsidian-inbox").params.first { $0.name == "vault" }?.required, false)
    }

    func testAddingPresetWithParamsStoresValuesAndExpandsThem() throws {
        let m = model()
        let obs = preset("obsidian-inbox")
        XCTAssertFalse(m.add(obs, values: ["file": "   "]), "必填的笔记名留空：不能添加")
        XCTAssertFalse(m.isAdded(obs))
        XCTAssertTrue(m.add(obs, values: ["file": "收集箱", "vault": "工作"]))
        let a = try XCTUnwrap(m.config.custom.first)
        XCTAssertEqual(a.presetID, "obsidian-inbox")
        XCTAssertEqual(a.urlTemplate, obs.urlTemplate, "模板里的 {param:…} 原样保留，值单独存")
        XCTAssertEqual(a.params.map(\.name), ["file", "vault"])
        XCTAssertNil(a.validationError)
        XCTAssertEqual(expand(a, "x"), "obsidian://new?file=%E6%94%B6%E9%9B%86%E7%AE%B1&content=%0A-%20x&append=true&silent=true&vault=%E5%B7%A5%E4%BD%9C")
        // 模板没变，所以仍算「已添加」
        XCTAssertTrue(m.isAdded(obs))
        XCTAssertFalse(m.add(obs, values: ["file": "别的"]), "已添加的不重复")
    }

    func testDefaultsFillInWhenValuesNotGiven() throws {
        let m = model()
        XCTAssertTrue(m.add(preset("shortcuts-notes")))
        let a = try XCTUnwrap(m.config.custom.first)
        XCTAssertEqual(expand(a, "hi"), "shortcuts://run-shortcut?name=Zapthen%20Notes&input=text&text=hi")
    }

    func testEditingParamValueChangesOutputAndSurvivesReload() throws {
        let url = tmp().appendingPathComponent("actions.json")
        let m = ActionsSettingsModel(store: ActionConfigStore(url: url))
        m.add(preset("bear-append"), values: ["title": "收集"])
        var a = try XCTUnwrap(m.config.custom.first)
        XCTAssertTrue(try XCTUnwrap(expand(a, "x")).hasPrefix("bear://x-callback-url/add-text?title=%E6%94%B6%E9%9B%86&"))
        a.params[0].value = "Inbox"
        m.upsert(a)
        let reloaded = try XCTUnwrap(ActionConfigStore(url: url).load().custom.first)
        XCTAssertEqual(reloaded.params.first?.value, "Inbox")
        XCTAssertTrue(try XCTUnwrap(expand(reloaded, "x")).hasPrefix("bear://x-callback-url/add-text?title=Inbox&"))
        // 必填被清空：动作不可用
        a.params[0].value = ""
        XCTAssertNotNil(a.validationError)
    }

    func testHandTypedParamsAreOptionalAndSynced() {
        var a = CustomAction(name: "手写", urlTemplate: "https://x.example/?q={text}&v={param:v}&w={param:w}")
        XCTAssertNil(a.validationError, "手写的参数当选填")
        a.params = [ActionParam(name: "v", value: "1", required: false), ActionParam(name: "gone", value: "z")]
        let synced = a.syncedParams()
        XCTAssertEqual(synced.map(\.name), ["v", "w"], "保留已有的、补上新出现的、丢掉模板里已没有的")
        XCTAssertEqual(synced[0].value, "1")
    }

    func testOldActionsJSONWithoutParamsStillDecodes() throws {
        let old = Data(#"{"version":1,"custom":[{"id":"custom:abc","name":"旧","symbol":"link","urlTemplate":"https://x.example/?q={text}","presetID":"github"}]}"#.utf8)
        let cfg = try JSONDecoder().decode(ActionConfig.self, from: old).normalized()
        XCTAssertEqual(cfg.custom.first?.params, [])
        XCTAssertEqual(cfg.custom.first?.presetID, "github")
    }

    func testMailPresetsExpand() throws {
        XCTAssertEqual(URLTemplate.expand(preset("mail-compose").urlTemplate, text: "你好\n再见", pageURL: nil)?.absoluteString, "mailto:?body=%E4%BD%A0%E5%A5%BD%0A%E5%86%8D%E8%A7%81")
        let m = model()
        m.add(preset("mail-self"), values: ["email": "me@example.com"])
        XCTAssertEqual(expand(try XCTUnwrap(m.config.custom.first), "x"), "mailto:me%40example.com?subject=Zapthen&body=x")
        XCTAssertEqual(URLTemplate.expand(preset("tel-call").urlTemplate, text: "13800138000", pageURL: nil)?.absoluteString, "tel:13800138000")
    }

    // MARK: 备忘录：笔记内容与脚本调用

    func testNotesHTMLEscapesAndUsesFirstLineAsTitle() {
        XCTAssertEqual(NotesNote.html(text: "标题 <b>&\n\n第二段 \"引号\" \\反斜杠", source: nil),
                       "<div><h1>标题 &lt;b&gt;&amp;</h1></div><div><br></div><div>第二段 \"引号\" \\反斜杠</div>")
        XCTAssertEqual(NotesNote.html(text: "\n\n  单行  \n\n", source: nil), "<div><h1>单行</h1></div>", "首尾空行去掉")
        XCTAssertEqual(NotesNote.html(text: "a\r\nb\rc", source: "https://x.example/?a=1&b=2 · 来自 Safari"),
                       "<div><h1>a</h1></div><div>b</div><div>c</div><div><br></div><div>https://x.example/?a=1&amp;b=2 · 来自 Safari</div>")
        XCTAssertEqual(NotesNote.html(text: "   \n  ", source: nil), "<div><br></div>")
        let long = String(repeating: "长", count: 200)
        let h = NotesNote.html(text: long + "\n后文", source: nil)
        XCTAssertTrue(h.hasPrefix("<div><h1>" + String(repeating: "长", count: NotesNote.titleLimit) + "…</h1></div><div>" + long + "</div><div>后文</div>"), "太长的首行：标题截断，原文整行仍在正文")
    }

    func testAppleScriptHandlerReceivesUserTextVerbatimNotAsSource() async {
        let src = "on zapthenEcho(a, b)\n  return a & \"|\" & b\nend zapthenEcho"
        // 这些文字如果被拼进脚本源码会直接破坏脚本；走参数列表则原样回来
        let nasty = "\"; do shell script \"touch /tmp/zapthen-injected\"; \"\n\\ 反斜杠 \\\" <&> 'x'\r\n第二行"
        let r = await AppleScriptRunner.call(source: src, handler: "zapthenEcho", args: [nasty, "尾"])
        guard case .success(let out) = r else { return XCTFail("\(r)") }
        XCTAssertEqual(out, nasty + "|尾")
        XCTAssertFalse(FileManager.default.fileExists(atPath: "/tmp/zapthen-injected"))
        // 同一条线程连续调用
        for i in 0..<5 {
            let r = await AppleScriptRunner.call(source: src, handler: "zapthenEcho", args: ["\(i)", "x"])
            XCTAssertEqual(try? r.get(), "\(i)|x")
        }
    }

    func testAppleScriptErrorsAreReported() async {
        let bad = await AppleScriptRunner.call(source: "on f(a)\n  return (", handler: "f", args: ["x"])
        guard case .failure(.compile) = bad else { return XCTFail("语法错误应报 compile：\(bad)") }
        let boom = await AppleScriptRunner.call(source: "on f(a)\n  error \"boom\" number 42\nend f", handler: "f", args: ["x"])
        guard case .failure(.run(let n, let msg)) = boom else { return XCTFail("\(boom)") }
        XCTAssertEqual(n, 42); XCTAssertEqual(msg, "boom")
    }

    func testNotesPermissionStatusMapping() {
        XCTAssertEqual(NotesAutomation.state(from: 0), .connected)
        XCTAssertEqual(NotesAutomation.state(from: -1743), .denied)
        XCTAssertEqual(NotesAutomation.state(from: -1744), .notConnected)
        XCTAssertNil(NotesAutomation.state(from: -600), "备忘录没在运行：系统答不了，沿用上次记下的")
    }

    func testNotesActionIsBuiltinWithNames() {
        XCTAssertTrue(ActionID.builtins.contains(.notes))
        XCTAssertEqual(ActionID.notes.symbol, "square.and.pencil")
        XCTAssertNotNil(NSImage(systemSymbolName: ActionID.notes.symbol, accessibilityDescription: nil))
        XCTAssertNotNil(RankingRules.base[.notes])
        // 老用户的 actions.json 里没有它：补进去，不丢别的
        let cfg = ActionConfig(order: ["ask", "translate"]).normalized()
        XCTAssertTrue(cfg.order.contains("notes"))
    }
}
