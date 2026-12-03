import XCTest
@testable import NextStepKit

// 0.69.0：本机模型路由、改写进小条、⌥空格 意图首行、结果接着改。
// 场景见 docs/research/2026-11-27-0.69-AI三项-用户场景与交互链.md

private struct LimitedStreamer: ChatStreaming {
    var inputLimit: Int? { 10 }
    func stream(messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { c in c.yield("好"); c.finish() }
    }
}

final class AI069Tests: XCTestCase {

    // MARK: 不填 key 也能用

    func testRouteOwnKeyWinsThenLocalThenUnavailable() {
        XCTAssertEqual(ModelRoute.resolve(hasKey: true, local: .available), .own)
        XCTAssertEqual(ModelRoute.resolve(hasKey: true, local: .notEligible), .own)
        XCTAssertEqual(ModelRoute.resolve(hasKey: false, local: .available), .local)
        XCTAssertEqual(ModelRoute.resolve(hasKey: false, local: .notEnabled, freeEnabled: false), .unavailable(.notEnabled))
        XCTAssertNil(ModelRoute.resolve(hasKey: false, local: .notReady, freeEnabled: false).kind)
    }

    func testAskAndRewriteNeedSetupOnlyWhenLocalUnavailable() {
        XCTAssertFalse(ModelSetup.needed(for: .ask, hasKey: false, engine: .auto, local: .available))
        XCTAssertFalse(ModelSetup.needed(for: .rewrite, hasKey: false, engine: .auto, local: .available))
        XCTAssertTrue(ModelSetup.needed(for: .ask, hasKey: false, engine: .auto, local: .notEnabled, freeEnabled: false))
        XCTAssertFalse(ModelSetup.needed(for: .ask, hasKey: true, engine: .auto, local: .notEligible))
        // 翻译照旧只看引擎
        XCTAssertFalse(ModelSetup.needed(for: .translate, hasKey: false, engine: .auto, local: .notEligible))
    }

    func testLocalSplitKeepsSingleTurnAndLabelsMultiTurn() {
        let one = LocalModelClient.split([.init(role: "system", content: "S"), .init(role: "user", content: "原文")])
        XCTAssertEqual(one.instructions, "S")
        XCTAssertEqual(one.prompt, "原文")
        let multi = LocalModelClient.split([.init(role: "system", content: "S"), .init(role: "user", content: "原文"),
                                            .init(role: "assistant", content: "第一版"), .init(role: "user", content: "更短")])
        XCTAssertTrue(multi.prompt.hasPrefix("原文"))
        XCTAssertTrue(multi.prompt.contains("你上一次的回答：\n第一版"))
        XCTAssertTrue(multi.prompt.contains("我接着说：\n更短"))
        let long = String(repeating: "字", count: LocalModelClient.inputLimit + 500)
        XCTAssertEqual(LocalModelClient.split([.init(role: "user", content: long)]).prompt.count, LocalModelClient.inputLimit)
    }

    func testClippedInputAddsNote() async {
        let action = AIPresets.rewrite
        let o = await AIRunner.run(action, text: "一二三四五六七八九十十一十二", app: "微信", client: LimitedStreamer())
        guard case .success(let text, let note) = o else { return XCTFail("\(o)") }
        XCTAssertEqual(text, "好")
        XCTAssertNotNil(note)
        XCTAssertEqual(AIRunner.clipInput("短", client: LimitedStreamer()).clipped, false)
    }

    func testLocalUnavailableMapsToNoModel() async {
        UserDefaults.standard.set("notEnabled", forKey: "localModelForceStatus")
        defer { UserDefaults.standard.removeObject(forKey: "localModelForceStatus") }
        let o = await AIRunner.run(AIPresets.rewrite, text: "我明天可能来不了了", app: nil, client: LocalModelClient())
        XCTAssertEqual(o, .failure(.noModel))
        XCTAssertTrue(AIFailure.noModel.message.contains("Apple"))
    }

    func testTelemetryCarriesModelKind() {
        let p = TelemetryEvent.actionResult(action: "rewrite", result: .ok, reason: nil, model: .local).properties
        XCTAssertEqual(p["model"] as? String, "local")
        XCTAssertTrue(Set(p.keys).isSubset(of: TelemetryEvent.allowedKeys["action_result"]!))
    }

    // MARK: 改写只在可编辑框里、一句话以上时进小条，不抢剪切 / 复制 / 粘贴

    private func bar(_ text: String, editable: Bool, app: String = "com.tencent.xinWeChat") -> [ActionID] {
        let ranked = Ranker.rank(profile: ContentClassifier.classify(text), app: app, editable: editable, selection: text).map(\.action)
        let r = Ranker.withRewriteSlot(Ranker.barOrder(ranked, count: ActionConfig.defaultBarCount, smartRanking: true), count: ActionConfig.defaultBarCount)
        return Array(r.order.prefix(r.count))
    }

    func testRewriteAppearsOnBarInEditableSentence() {
        let order = bar("我明天下午可能来不了了，改到周五行吗", editable: true)
        let i = order.firstIndex(of: .rewrite)
        XCTAssertNotNil(i, "改写要在小条上看得见：\(order)")
        for a in [ActionID.cut, .copy, .paste] { XCTAssertLessThan(order.firstIndex(of: a)!, i!, "\(a) 应在改写前：\(order)") }
        // 带日期的一句：加日程照旧在条上，改写多一格，不挤掉任何一个
        XCTAssertTrue(order.contains(.calendar))
        XCTAssertEqual(order.count, ActionConfig.defaultBarCount + 1)
    }

    func testRewriteHiddenWhenNotEditableOrTooShortOrURL() {
        XCTAssertFalse(bar("我明天下午可能来不了了", editable: false).contains(.rewrite))
        XCTAssertFalse(bar("好的", editable: true).contains(.rewrite))
        XCTAssertFalse(bar("https://zapthen.com/zh/", editable: true).contains(.rewrite))
    }

    func testReadingFlowUnchanged() {
        // 读英文时第一格仍是翻译（数据里 232 次、平均名次 1.09，不能被打乱）
        XCTAssertEqual(bar("The quick brown fox jumps over the lazy dog", editable: false, app: "com.apple.Safari").first, .translate)
    }

    // MARK: ⌥空格 意图首行

    func testQuestionDetection() {
        for q in ["mac 怎么截长图", "什么是 CGNAT", "微信可以定时发消息吗", "为啥我的 Mac 风扇一直转", "how do I take a scrolling screenshot", "端口被占用怎么办？"] {
            XCTAssertEqual(QueryIntent.detect(q), .ask(q), q)
        }
        for q in ["微信", "wx", "关闭微信", "端口 3000", "3*7+2", "明天下午3点开会", "github.com", "怎么"] {
            XCTAssertNil(QueryIntent.detect(q), q)
        }
    }

    func testForeignSentenceDetection() {
        let s = "This approach looks good to me overall"
        XCTAssertEqual(QueryIntent.detect(s, uiLanguage: "zh-Hans"), .translate(s))
        XCTAssertNil(QueryIntent.detect(s, uiLanguage: "en"), "英文界面下英文句子不是外文")
        XCTAssertNil(QueryIntent.detect("Send A the quote before Friday", uiLanguage: "zh-Hans"), "像待办 / 带日期的不判成翻译")
        XCTAssertEqual(QueryIntent.detect("明日の会議は延期になりました", uiLanguage: "zh-Hans"), .translate("明日の会議は延期になりました"))
        XCTAssertNil(QueryIntent.detect("明日の会議は延期になりました", uiLanguage: "ja"))
        XCTAssertEqual(QueryIntent.detect("翻译 我明天来不了"), .translate("我明天来不了"))
        XCTAssertNil(QueryIntent.detect("Google Chrome", uiLanguage: "zh-Hans"))
        XCTAssertNil(QueryIntent.detect("visual studio code", uiLanguage: "zh-Hans"))
        XCTAssertNil(QueryIntent.detect("翻译"))
    }

    func testPanelPutsAskFirstAndDropsDuplicateFallback() {
        let rows = PanelSearch.run(query: "mac 怎么截长图", sources: PanelSearchSources())
        XCTAssertFalse(rows.isEmpty)
        let top = rows[PanelSearch.topIndex(rows)]
        XCTAssertEqual(top.command, .fallbackAsk(query: "mac 怎么截长图"))
        XCTAssertEqual(rows.filter { if case .fallbackAsk = $0.command { return true }; return false }.count, 1)
    }

    func testPanelTranslateRowForForeignSentence() {
        Localizer.languageOverride = "zh-Hans"
        defer { Localizer.languageOverride = nil }
        let s = "This approach looks good to me overall"
        let rows = PanelSearch.run(query: s, sources: PanelSearchSources())
        XCTAssertEqual(rows[PanelSearch.topIndex(rows)].command, .fallbackTranslate(query: s))
    }

    func testToolSentenceKeepsToolFirst() {
        Localizer.languageOverride = "zh-Hans"
        defer { Localizer.languageOverride = nil }
        let rows = PanelSearch.run(query: "8pm new york to beijing", sources: PanelSearchSources(toolContext: ToolContext(language: "zh-Hans")))
        XCTAssertFalse(rows.contains { if case .fallbackTranslate = $0.command { return true }; return false }, "认出了小工具就不加翻译行")
    }

    func testCalcStillWinsOverIntent() {
        let rows = PanelSearch.run(query: "3*7+2", sources: PanelSearchSources())
        XCTAssertEqual(rows[PanelSearch.topIndex(rows)].kind, .calc)
    }

    // MARK: 结果接着改

    @MainActor
    func testRefineReplacesResultKeepsHistoryAndCopies() async throws {
        let model = AIResultModel(title: "改写", symbol: "wand.and.stars")
        var copied: [String] = []
        model.copy = { copied.append($0) }
        final class Box: @unchecked Sendable { var calls: [[ChatMessage]] = [] }
        let box = Box()
        let replies = ["第一版很长很长", "短版"]
        model.start(messages: [.init(role: "user", content: "原文")]) { msgs in
            box.calls.append(msgs)
            return .success(text: replies[min(box.calls.count - 1, 1)], note: nil)
        }
        try await waitUntil { if case .copied = model.state { return true }; return false }
        XCTAssertTrue(model.canRefine)
        model.refine(AIRunner.RefineAsk.shorter)
        XCTAssertTrue(model.refining)
        try await waitUntil { !model.refining }
        XCTAssertEqual(model.state, .copied(text: "短版", note: nil))
        XCTAssertEqual(model.revision, 1)
        XCTAssertEqual(copied, ["第一版很长很长", "短版"])
        XCTAssertEqual(box.calls[1].map(\.role), ["user", "assistant", "user"])
        XCTAssertEqual(box.calls[1][1].content, "第一版很长很长")
    }

    @MainActor
    func testRefineFailureKeepsPreviousVersion() async throws {
        let model = AIResultModel(title: "改写", symbol: "wand.and.stars")
        final class Box: @unchecked Sendable { var n = 0 }
        let box = Box()
        model.start(messages: [.init(role: "user", content: "原文")]) { _ in
            box.n += 1
            return box.n == 1 ? .success(text: "第一版", note: nil) : .failure(.timeout)
        }
        try await waitUntil { if case .copied = model.state { return true }; return false }
        model.refine("更正式")
        try await waitUntil { !model.refining }
        XCTAssertEqual(model.state, .copied(text: "第一版", note: nil))
        XCTAssertNotNil(model.refineError)
        XCTAssertEqual(model.revision, 0)
    }

    func testQuickRefinesSwitchLanguageChip() async {
        await MainActor.run {
            let m = AIResultModel(title: "t", symbol: "s")
            XCTAssertEqual(m.quickRefines(for: "我明天来不了").last?.instruction, AIRunner.RefineAsk.toEnglish)
            XCTAssertEqual(m.quickRefines(for: "I can't make it tomorrow").last?.instruction, AIRunner.RefineAsk.toChinese)
        }
    }

    @MainActor
    private func waitUntil(_ cond: @MainActor () -> Bool, timeout: TimeInterval = 2) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !cond() {
            if Date() > end { XCTFail("等超时"); return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}
