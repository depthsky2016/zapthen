import XCTest
import AppKit
@testable import NextStepKit

private struct RecordingStreamer: ChatStreaming {
    final class Box: @unchecked Sendable { var messages: [ChatMessage] = [] }
    let box = Box()
    var pieces: [String] = []
    var failure: Error?
    func stream(messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        box.messages = messages
        let pieces = pieces, failure = failure
        return AsyncThrowingStream { c in
            for p in pieces { c.yield(p) }
            c.finish(throwing: failure)
        }
    }
}

private struct HangingStreamer: ChatStreaming {
    func stream(messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> { AsyncThrowingStream { _ in } }
}

final class AIActionTests: XCTestCase {
    private let remark = AIPresets.action(forPreset: AIPresets.wechatRemarkID)!

    // MARK: 微信备注：8 段真实风格的介绍 → 模型各种「不规矩」的输出 → 本地整形后一行

    /// (对方发来的介绍, 模型原样输出, 期望粘进备注框的一行)
    private let samples: [(intro: String, raw: String, expected: String)] = [
        ("您好，我是张伟，目前在字节跳动负责商业化产品，岗位是高级产品经理。", "张伟丨字节跳动丨高级产品经理", "张伟丨字节跳动丨高级产品经理"),
        ("Hi, I'm Lucy Chen, Product Lead at Notion Labs. Nice to meet you!", "Lucy Chen | Notion | Product Lead", "Lucy Chen丨Notion丨Product Lead"),
        ("我叫王磊，在美团", "「王磊丨美团」", "王磊丨美团"),
        ("李娜 小红书 运营总监 手机 13800138000 邮箱 lina@xiaohongshu.com", "李娜｜小红书｜运营总监\n（已去除电话和邮箱）", "李娜丨小红书丨运营总监"),
        ("我是陈默，这是我同事刘洋，做技术的。我们在做一个 AI 工具，我是创始人。", "```\n陈默丨某某科技丨创始人\n```", "陈默丨某某科技丨创始人"),
        ("赵敏，红杉中国，投资经理，很高兴认识你", "备注：赵敏 丨 红杉中国 丨 投资经理", "赵敏丨红杉中国丨投资经理"),
        ("孙悦，产品经理，目前在找新机会", "孙悦丨未知丨产品经理", "孙悦丨产品经理"),
        ("周杰，阿里云，解决方案架构师", "“周杰丨阿里云丨解决方案架构师”", "周杰丨阿里云丨解决方案架构师"),
    ]

    func testRemarkSamplesShapeToOneCleanLine() throws {
        XCTAssertEqual(samples.count, 8)
        for s in samples {
            let r = try XCTUnwrap(WeChatRemark.clean(s.raw), s.raw)
            XCTAssertEqual(r.text, s.expected, s.raw)
            XCTAssertFalse(r.text.contains("\n"))
            XCTAssertFalse(r.text.contains("|"), "分隔符必须是 U+4E28，不是竖线")
            XCTAssertFalse(r.truncated)
        }
        XCTAssertEqual(WeChatRemark.separator.unicodeScalars.first?.value, 0x4E28)
    }

    func testRemarkSamplesAreAllRecognizedAsIntros() {
        for s in samples { XCTAssertTrue(SelfIntroDetector.looksLikeIntro(s.intro), s.intro) }
    }

    func testRemarkEmptyOrOnlyPlaceholdersIsNil() {
        XCTAssertNil(WeChatRemark.clean(""))
        XCTAssertNil(WeChatRemark.clean("  \n \n"))
        XCTAssertNil(WeChatRemark.clean("未知丨无丨暂无"))
        XCTAssertNil(WeChatRemark.clean("```\n```"))
    }

    func testRemarkFitsWeChatLimitByShorteningCompanyThenDroppingPosition() throws {
        XCTAssertEqual(WeChatRemark.maxWidth, 32, "微信备注 16 个汉字（2026-11-16 作者 实测）")
        // 作者 实测粘贴不进去的那条：公司去掉 Inc. 后仍超，去掉岗位
        var r = try XCTUnwrap(WeChatRemark.clean("Anna Wong | Pinewood Wisdom Inc. | Capital Market VP"))
        XCTAssertTrue(r.truncated)
        XCTAssertEqual(r.text, "Anna Wong丨Pinewood Wisdom")
        // 去掉「有限公司」就放得下：岗位保留
        r = try XCTUnwrap(WeChatRemark.clean("王小明丨北京源奇智能科技有限公司丨CEO"))
        XCTAssertEqual(r.text, "王小明丨北京源奇智能丨CEO")
        XCTAssertLessThanOrEqual(WeChatRemark.width(r.text), WeChatRemark.maxWidth)
        // 姓名 + 很长的公司：岗位去掉，公司截短，姓名不动
        let longCompany = String(repeating: "某某发展", count: 8)
        r = try XCTUnwrap(WeChatRemark.clean("张伟丨\(longCompany)丨产品经理"))
        XCTAssertTrue(r.truncated)
        XCTAssertLessThanOrEqual(WeChatRemark.width(r.text), WeChatRemark.maxWidth)
        XCTAssertTrue(r.text.hasPrefix("张伟丨某某发展"))
        XCTAssertTrue(r.text.hasSuffix("…"))
        XCTAssertFalse(r.text.contains("产品经理"), "岗位被去掉")
        // 刚好放得下不动（作者 实测能粘贴的那条 24）
        XCTAssertEqual(WeChatRemark.width("胡珍妮丨唯快资本丨合伙人"), 24)
        XCTAssertEqual(try XCTUnwrap(WeChatRemark.clean("胡珍妮丨唯快资本丨合伙人")).truncated, false)
        let fit = "张伟丨" + String(repeating: "字", count: 13)
        XCTAssertEqual(WeChatRemark.width(fit), 32)
        XCTAssertEqual(try XCTUnwrap(WeChatRemark.clean(fit)).truncated, false)
        // 英文按 1 算
        XCTAssertEqual(WeChatRemark.width("Lucy Chen丨Notion"), 9 + 2 + 6)
    }

    func testRemarkPromptCarriesLengthRuleAndImageHint() throws {
        var config = ActionConfig()
        config.custom = [remark]
        let action = try XCTUnwrap(config.normalized().custom.first)
        let plain = AIRunner.messages(for: action, text: "我是张伟", app: "微信").last!.content
        XCTAssertTrue(plain.contains("不超过 16 个汉字"))
        XCTAssertFalse(plain.contains("自动识别"))
        let image = AIRunner.messages(for: action, text: "张伟", app: "微信", fromImage: true).last!.content
        XCTAssertTrue(image.contains("自动识别"))
        XCTAssertTrue(image.contains("不许根据拼音、英文名或邮箱前缀改字"), "姓名不许按拼音改字（11-16 孙箫笛被改成孙晓迪）")
        // 普通 AI 指令不加
        let other = CustomAction.ai(name: "润色", symbol: "pencil", prompt: "润色：{text}", presetID: nil, post: nil)
        XCTAssertFalse(AIRunner.messages(for: other, text: "x", app: nil, fromImage: true).last!.content.contains("补充规则"))
    }

    func testRemarkPromptPrefersBrandAndCarriesProminentLines() throws {
        var config = ActionConfig()
        config.custom = [remark]
        let action = try XCTUnwrap(config.normalized().custom.first)
        let plain = AIRunner.messages(for: action, text: "我是松果出行的 Nina", app: "微信").last!.content
        XCTAssertTrue(plain.contains("品牌或产品名"), "不是图片来的也优先品牌名")
        XCTAssertTrue(plain.contains("不要把英文公司名自己音译"))
        let card = AIRunner.messages(for: action, text: "DemoBot\n王小明", app: "微信", fromImage: true, prominent: ["王小明", "DemoBot"]).last!.content
        XCTAssertTrue(card.contains("字号最大的几行是：「王小明」、「DemoBot」"))
        let noHint = AIRunner.messages(for: action, text: "x", app: nil, fromImage: true).last!.content
        XCTAssertFalse(noHint.contains("字号最大的几行"))
    }

    /// 字号明显大的行：名片上的品牌和姓名；标语、地址这种长行不算；行太少不判
    func testProminentLinesPickLargeShortLines() {
        let lines = [ImageText.Line(text: "DemoBot", height: 0.08), ImageText.Line(text: "把具身智能带给每一个人", height: 0.015),
                     ImageText.Line(text: "王小明", height: 0.12), ImageText.Line(text: "Phone", height: 0.015),
                     ImageText.Line(text: "wang@example.com", height: 0.016), ImageText.Line(text: "创始人&", height: 0.02),
                     ImageText.Line(text: "Beijing Example Intelligent Technology Co. Ltd. 9th Floor", height: 0.09)]
        XCTAssertEqual(ImageText.prominent(lines), ["王小明", "DemoBot"])
        XCTAssertEqual(ImageText.prominent(Array(lines.prefix(2))), [], "两行以下不判")
        let flat = (0..<6).map { ImageText.Line(text: "第\($0)行", height: 0.02) }
        XCTAssertEqual(ImageText.prominent(flat), [], "字一样大就没有大字")
    }

    // MARK: 自我介绍识别

    func testSelfIntroDetectorIsConservative() {
        for t in ["今天天气不错，适合出去走走。", "https://example.com/a/b", "serendipity", "记得周五下午 3 点前把报销单交给财务", String(repeating: "天气", count: 30)] {
            XCTAssertFalse(SelfIntroDetector.looksLikeIntro(t), t)
        }
        XCTAssertTrue(SelfIntroDetector.looksLikeIntro("联系我 13912345678"))
        XCTAssertTrue(SelfIntroDetector.looksLikeIntro("my name is Tom, founder at Acme"))
    }

    // MARK: 排序：微信 × 自我介绍

    func testRankerBoostsWechatRemarkOnlyInWeChatForIntro() throws {
        var config = ActionConfig()
        config.custom = [remark]
        config = config.normalized()
        let intro = samples[0].intro
        func top(_ text: String, app: String) -> ActionID {
            Ranker.rank(profile: ContentClassifier.classify(text), app: app, config: config, selection: text).first!.action
        }
        XCTAssertEqual(top(intro, app: "com.tencent.xinWeChat"), remark.actionID, "微信里的自我介绍：备注排第一")
        XCTAssertNotEqual(top(intro, app: "com.apple.Safari"), remark.actionID, "其他 App 按普通自定义动作排")
        XCTAssertNotEqual(top("今天晚上一起吃饭吧", app: "com.tencent.xinWeChat"), remark.actionID, "微信里不像介绍的内容不加分")
        // 没传 selection（旧调用）等于没有加分
        let noText = Ranker.rank(profile: ContentClassifier.classify(intro), app: "com.tencent.xinWeChat", config: config).first!.action
        XCTAssertNotEqual(noText, remark.actionID)
        // 智能排序关闭：严格按用户顺序，不加分
        config.smartRanking = false
        XCTAssertNotEqual(top(intro, app: "com.tencent.xinWeChat"), remark.actionID)
    }

    /// 从图片（名片、截图）上识别出来的介绍：任何 App 里都把备注排第一（飞书、预览、浏览器里收到的名片图）
    func testRankerBoostsWechatRemarkForCardTextFromImageInAnyApp() throws {
        var config = ActionConfig()
        config.custom = [remark]
        config = config.normalized()
        let card = "张三\n星河科技有限公司\n产品总监\n手机 13812345678\nzhangsan@xinghe.com"
        func top(_ text: String, app: String, fromImage: Bool) -> ActionID {
            Ranker.rank(profile: ContentClassifier.classify(text), app: app, config: config, selection: text, fromImage: fromImage).first!.action
        }
        XCTAssertEqual(top(card, app: "com.electron.lark", fromImage: true), remark.actionID, "飞书里长按名片图：备注排第一")
        XCTAssertEqual(top(card, app: "com.apple.Preview", fromImage: true), remark.actionID)
        XCTAssertNotEqual(top(card, app: "com.apple.Preview", fromImage: false), remark.actionID, "不是图片来的照旧只在微信里加分")
        XCTAssertNotEqual(top("今天晚上一起吃饭吧", app: "com.apple.Preview", fromImage: true), remark.actionID, "图片上不像介绍的字不加分")
    }

    // MARK: 运行：提示词、整形、失败枚举

    func testRunnerSendsRenderedPromptAndShapesOutput() async throws {
        let client = RecordingStreamer(pieces: ["“张伟 | 字节跳动 | ", "产品经理”\n多说的一句"])
        let outcome = await AIRunner.run(remark, text: samples[0].intro, app: "微信", client: client)
        XCTAssertEqual(outcome, .success(text: "张伟丨字节跳动丨产品经理", note: nil))
        let user = try XCTUnwrap(client.box.messages.last { $0.role == "user" }).content
        XCTAssertTrue(user.contains(samples[0].intro))
        XCTAssertFalse(user.contains("{text}"))
        XCTAssertTrue(user.contains("丨"), "提示词里明确了分隔符")
    }

    func testRunnerTruncationNote() async {
        let raw = "张伟丨字节跳动丨" + String(repeating: "资深产品", count: 10)
        let outcome = await AIRunner.run(remark, text: "x", app: nil, client: RecordingStreamer(pieces: [raw]))
        guard case .success(let text, let note) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(text, "张伟丨字节跳动", "岗位放不下整段去掉，不截半截")
        XCTAssertNotNil(note)
    }

    func testRunnerFailuresMapToEnumeratedReasons() async {
        let noKey = await AIRunner.run(remark, text: "x", app: nil, client: RecordingStreamer(failure: LLMError.noAPIKey))
        XCTAssertEqual(noKey, .failure(.noModel))
        let api = await AIRunner.run(remark, text: "x", app: nil, client: RecordingStreamer(failure: LLMError.http(500, "boom")))
        guard case .failure(.apiError(let why)) = api else { return XCTFail("\(api)") }
        XCTAssertTrue(why.contains("500"))
        let empty = await AIRunner.run(remark, text: "x", app: nil, client: RecordingStreamer(pieces: ["  \n"]))
        XCTAssertEqual(empty, .failure(.emptyResult))
        let timeout = await AIRunner.run(remark, text: "x", app: nil, client: HangingStreamer(), timeout: 0.2)
        XCTAssertEqual(timeout, .failure(.timeout))
        XCTAssertEqual(AIFailure.noModel.telemetryReason.rawValue, "no_model")
        XCTAssertEqual(AIFailure.timeout.telemetryReason.rawValue, "timeout")
        XCTAssertEqual(AIFailure.apiError("x").telemetryReason.rawValue, "api_error")
        XCTAssertEqual(AIFailure.emptyResult.telemetryReason.rawValue, "empty_result")
    }

    func testGenericAIActionKeepsMultilineButStripsFences() async {
        let custom = CustomAction.ai(name: "摘要", prompt: "总结：{text}")
        let outcome = await AIRunner.run(custom, text: "x", app: nil, client: RecordingStreamer(pieces: ["```text\n第一行\n第二行\n```"]))
        XCTAssertEqual(outcome, .success(text: "第一行\n第二行", note: nil))
    }

    // MARK: 遥测：只有枚举，没有文字

    func testAITelemetryCarriesOnlyEnumsAndPresetID() {
        for reason in [TelemetryEvent.FailReason.noModel, .timeout, .apiError, .emptyResult] {
            let e = TelemetryEvent.actionResult(action: "wechat-remark", result: .fail, reason: reason)
            XCTAssertTrue(Set(e.properties.keys).isSubset(of: TelemetryEvent.allowedKeys["action_result"]!))
            XCTAssertEqual(e.properties["action"] as? String, "wechat-remark")
            XCTAssertEqual(e.properties["reason"] as? String, reason.rawValue)
        }
        // 提示词 / 选中文字就算被误传进来，也只会被收成 other
        let leak = TelemetryEvent.actionResult(action: "请把「张伟丨字节跳动」整理成备注", result: .ok, reason: nil)
        XCTAssertEqual(leak.properties["action"] as? String, "other")
        XCTAssertEqual(TelemetryEvent.actionResult(action: "custom-ai", result: .ok, reason: nil).properties["action"] as? String, "custom-ai")
    }

    // MARK: 配置：旧版兼容、编辑校验、预设添加

    func testOldCustomActionJSONDecodesAsURLKind() throws {
        let json = #"{"id":"custom:a","name":"X","symbol":"link","urlTemplate":"https://x.example/?q={text}"}"#
        let c = try JSONDecoder().decode(CustomAction.self, from: Data(json.utf8))
        XCTAssertEqual(c.kind, .url)
        XCTAssertEqual(c.prompt, "")
        XCTAssertNil(c.post)
        XCTAssertNil(c.validationError)
    }

    func testAIActionRoundTripAndValidation() throws {
        let data = try JSONEncoder().encode(remark)
        XCTAssertEqual(try JSONDecoder().decode(CustomAction.self, from: data), remark)
        XCTAssertNil(remark.validationError)
        var bad = remark; bad.prompt = "没有占位符"
        XCTAssertNotNil(bad.validationError)
        bad.prompt = "  "
        XCTAssertNotNil(bad.validationError)
        XCTAssertNil(AIPrompt.validate(AIPrompt.defaultTemplate), "默认模板自己合法")
        XCTAssertEqual(AIPrompt.render("{app}：{text}", text: "你好", app: "微信"), "微信：你好")
        XCTAssertEqual(AIPrompt.render("{text}", text: String(repeating: "字", count: 9000), app: nil).count, AIPrompt.maxTextLength)
    }

    @MainActor
    func testWechatRemarkPresetAddsAsAIAction() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ai-preset-\(UUID().uuidString).json")
        let model = ActionsSettingsModel(store: ActionConfigStore(url: tmp))
        let card = try XCTUnwrap(AIPresets.cards.first)
        XCTAssertNil(card.validationError)
        XCTAssertFalse(model.isAdded(card))
        XCTAssertTrue(model.add(card))
        XCTAssertTrue(model.isAdded(card))
        XCTAssertFalse(model.add(card), "不重复添加")
        let added = try XCTUnwrap(model.config.custom.first)
        XCTAssertTrue(added.isAI)
        XCTAssertEqual(added.presetID, AIPresets.wechatRemarkID)
        XCTAssertEqual(added.post, .wechatRemark)
        // 持久化后再读还在
        XCTAssertEqual(ActionConfigStore(url: tmp).load().custom.first?.prompt, added.prompt)
        // 卡片在扩展库里：邮件与通信、热门
        let lib = ExtensionCatalog.builtin.withBuiltinActions()
        XCTAssertEqual(lib.items.first { $0.id == card.id }?.category, "邮件与通信")
        XCTAssertTrue(lib.featuredItems.contains { $0.id == card.id })
        XCTAssertEqual(lib.search("微信").first?.id, card.id)
        XCTAssertEqual(lib.search("名片").first?.id, card.id)
        XCTAssertTrue(ExtensionCatalog.builtin.items.allSatisfy { !$0.aiPreset }, "线上 JSON 里没有 AI 卡")
    }

    // MARK: 结果状态模型

    @MainActor
    func testResultModelCopiesOnSuccessAndNotOnCancelOrFailure() async throws {
        var copied: [String] = []
        let m = AIResultModel(title: "微信备注", symbol: "person")
        m.copy = { copied.append($0) }
        var outcomes: [AIOutcome] = []
        m.onOutcome = { outcomes.append($0) }
        XCTAssertTrue(m.isGenerating)
        m.start { .success(text: "张伟丨字节跳动", note: nil) }
        for _ in 0..<100 where m.isGenerating { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(m.state, .copied(text: "张伟丨字节跳动", note: nil))
        XCTAssertEqual(copied, ["张伟丨字节跳动"])
        m.copyAgain()
        XCTAssertEqual(copied.count, 2)
        XCTAssertTrue(m.recopied)

        // 取消：不复制、不回调
        let c = AIResultModel(title: "x", symbol: "x")
        var copiedC: [String] = []
        c.copy = { copiedC.append($0) }
        c.start { try? await Task.sleep(nanoseconds: 300_000_000); return .success(text: "不该复制", note: nil) }
        c.cancel()
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertTrue(copiedC.isEmpty)
        XCTAssertTrue(c.isGenerating)

        let n = AIResultModel(title: "x", symbol: "x")
        n.start { .failure(.noModel) }
        for _ in 0..<100 where n.isGenerating { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(n.state, .noModel)
        let f = AIResultModel(title: "x", symbol: "x")
        f.start { .failure(.timeout) }
        for _ in 0..<100 where f.isGenerating { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(f.state, .failed(AIFailure.timeout.message))
    }

    // MARK: 图片 → 文字

    func testOCRReadsBusinessCardLikeImage() throws {
        let size = NSSize(width: 900, height: 260)
        let img = NSImage(size: size, flipped: false) { rect in
            NSColor.white.setFill(); rect.fill()
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 54), .foregroundColor: NSColor.black]
            "张伟  字节跳动".draw(at: NSPoint(x: 30, y: 150), withAttributes: attrs)
            "高级产品经理".draw(at: NSPoint(x: 30, y: 70), withAttributes: attrs)
            return true
        }
        var rect = NSRect(origin: .zero, size: size)
        let cg = try XCTUnwrap(img.cgImage(forProposedRect: &rect, context: nil, hints: nil))
        let text = try ImageText.recognize(cg)
        XCTAssertTrue(text.contains("字节跳动"), text)
        XCTAssertTrue(text.contains("产品经理"), text)
    }

    func testPasteboardImageDetection() throws {
        let pb = NSPasteboard(name: NSPasteboard.Name("zapthen-test-\(UUID().uuidString)"))
        pb.clearContents()
        XCTAssertFalse(ImageText.hasImage(in: pb))
        let img = NSImage(size: NSSize(width: 40, height: 40), flipped: false) { r in NSColor.red.setFill(); r.fill(); return true }
        pb.writeObjects([img])
        XCTAssertTrue(ImageText.hasImage(in: pb))
        XCTAssertNotNil(ImageText.image(from: pb))
        pb.clearContents()
        pb.setString("纯文字", forType: .string)
        XCTAssertFalse(ImageText.hasImage(in: pb))
    }
}
