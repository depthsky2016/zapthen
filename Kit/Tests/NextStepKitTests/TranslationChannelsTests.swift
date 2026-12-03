import XCTest
@testable import NextStepKit

final class TranslationChannelsTests: XCTestCase {
    struct Fake: TranslationChannel {
        let id: String
        var supportsFollowUp = false
        var can = true
        var output: [String] = []
        var failWith: Error?
        func canHandle(text: String) async -> Bool { can }
        func translate(text: String, messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
            AsyncThrowingStream { c in
                for p in output { c.yield(p) }
                if let failWith { c.finish(throwing: failWith) } else { c.finish() }
            }
        }
    }
    struct Boom: Error {}

    private func run(_ channels: [TranslationChannel], messages: [ChatMessage]? = nil) async -> (String, Error?) {
        let r = RoutedTranslator(channels: { channels })
        var out = ""
        do {
            for try await p in r.stream(messages: messages ?? Prompts.translateMessages(selection: "hello")) { out += p }
            return (out, nil)
        } catch { return (out, error) }
    }

    func testFirstHandlingChannelWins() async {
        let (out, err) = await run([Fake(id: "a", can: false, output: ["A"]), Fake(id: "b", output: ["B"]), Fake(id: "c", output: ["C"])])
        XCTAssertEqual(out, "B"); XCTAssertNil(err)
    }

    func testFailureBeforeFirstPieceFallsThrough() async {
        let (out, err) = await run([Fake(id: "a", failWith: Boom()), Fake(id: "b", output: ["B"])])
        XCTAssertEqual(out, "B"); XCTAssertNil(err)
    }

    func testFailureAfterOutputSurfacesError() async {
        let (out, err) = await run([Fake(id: "a", output: ["半截"], failWith: Boom()), Fake(id: "b", output: ["B"])])
        XCTAssertEqual(out, "半截"); XCTAssertNotNil(err)
    }

    func testNothingAvailableGivesGuidance() async {
        let (out, err) = await run([Fake(id: "a", can: false)])
        XCTAssertEqual(out, "")
        XCTAssertEqual(err as? TranslationError, .nothingAvailable)
        XCTAssertTrue(TranslationError.nothingAvailable.errorDescription!.contains("下载翻译语言包"))
        let (_, err2) = await run([])
        XCTAssertEqual(err2 as? TranslationError, .nothingAvailable)
    }

    func testFollowUpSkipsChannelsThatCannotChat() async {
        let msgs = Prompts.translateMessages(selection: "hello") + [.init(role: "user", content: "再口语一点")]
        let (out, _) = await run([Fake(id: "system", supportsFollowUp: false, output: ["S"]), Fake(id: "model", supportsFollowUp: true, output: ["M"])], messages: msgs)
        XCTAssertEqual(out, "M")
        let (out2, err2) = await run([Fake(id: "system", supportsFollowUp: false, output: ["S"])], messages: msgs)
        XCTAssertEqual(out2, ""); XCTAssertEqual(err2 as? TranslationError, .nothingAvailable)
    }

    func testOrderByEngine() {
        let s = Fake(id: "system"), m = Fake(id: "model")
        func ids(_ e: TranslateEngine, own: Bool) -> [String] {
            RoutedTranslator.order(engine: e, system: s, model: m, hasOwnModel: own).map(\.id)
        }
        XCTAssertEqual(ids(.auto, own: false), ["system", "model"])
        XCTAssertEqual(ids(.auto, own: true), ["model", "system"], "填过自己的模型就保持原行为")
        XCTAssertEqual(ids(.system, own: true), ["system"])
        XCTAssertEqual(ids(.model, own: false), ["model"])
    }

    func testModelChannelNeedsKey() async {
        struct Dummy: ChatStreaming { func stream(messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> { AsyncThrowingStream { $0.finish() } } }
        let no = ModelTranslationChannel(client: Dummy(), hasKey: { false })
        let yes = ModelTranslationChannel(client: Dummy(), hasKey: { true })
        let a = await no.canHandle(text: "x"), b = await yes.canHandle(text: "x")
        XCTAssertFalse(a); XCTAssertTrue(b)
    }

    func testSystemPlanDirection() {
        let en = SystemTranslationChannel.plan(for: "Structured concurrency makes asynchronous code easier to reason about.")
        XCTAssertEqual(en?.target, Locale.Language(identifier: "zh-Hans"))
        XCTAssertEqual(en?.source.languageCode?.identifier, "en")
        let zh = SystemTranslationChannel.plan(for: "选中之后的下一步，把最可能的动作排在第一位。")
        XCTAssertEqual(zh?.target.languageCode?.identifier, "en")
        XCTAssertEqual(zh?.source.languageCode?.identifier, "zh")
        let ja = SystemTranslationChannel.plan(for: "これは日本語の文章です。選択した文字を翻訳します。")
        XCTAssertEqual(ja?.source.languageCode?.identifier, "ja")
        XCTAssertEqual(ja?.target, Locale.Language(identifier: "zh-Hans"))
        XCTAssertNil(SystemTranslationChannel.plan(for: "1234 5678"), "没有语言信息不处理")
        // 短词 / 专有名词识别不准时，按文字种类兜底：拉丁字母有英文候选、汉字有中文候选，数字没有
        XCTAssertTrue(SystemTranslationChannel.candidatePlans(for: "iPhone 17 Pro").contains { $0.source.languageCode == Locale.LanguageCode("en") })
        XCTAssertTrue(SystemTranslationChannel.candidatePlans(for: "人工智能").contains { $0.target.languageCode == Locale.LanguageCode("en") })
        XCTAssertTrue(SystemTranslationChannel.candidatePlans(for: "1234 5678").isEmpty)
    }

    func testEngineDefaultsRoundTrip() {
        let d = UserDefaults(suiteName: "nextstep-test-\(UUID().uuidString)")!
        XCTAssertEqual(TranslateEngine.current(d), .auto)
        d.set("system", forKey: TranslateEngine.defaultsKey)
        XCTAssertEqual(TranslateEngine.current(d), .system)
        d.set("garbage", forKey: TranslateEngine.defaultsKey)
        XCTAssertEqual(TranslateEngine.current(d), .auto)
    }

    func testSettingsStatusLine() {
        typealias E = TranslateEngine
        XCTAssertTrue(E.status(engine: .auto, hasModelKey: true, packReady: false, model: "m").ok)          // 填了模型，自动就用模型
        XCTAssertTrue(E.status(engine: .auto, hasModelKey: true, packReady: false, model: "m").text.contains("你的模型"))
        XCTAssertTrue(E.status(engine: .auto, hasModelKey: false, packReady: true, model: "m").ok)          // 没模型，语言包好了 → 系统翻译
        XCTAssertFalse(E.status(engine: .auto, hasModelKey: false, packReady: false, model: "m").ok)        // 两样都没有 → 警告
        XCTAssertTrue(E.status(engine: .system, hasModelKey: true, packReady: nil, model: "m").ok)          // 还在查 → 不吓人
        XCTAssertFalse(E.status(engine: .model, hasModelKey: false, packReady: true, model: "m").ok)        // 指定用模型但没 key
        XCTAssertTrue(E.status(engine: .model, hasModelKey: true, packReady: nil, model: " deepseek ").text.contains("（deepseek）"))
    }

    /// 11-10：翻译服务刚醒时第一次查状态把已装好的包报成未就绪，不能因此直接报「翻译不了」，要照样去试
    func testUsablePlansKeepsSupportedAndPutsInstalledFirst() async {
        let text = "It fixes three things and the settings page stuttering when you unlock."
        let onlySupported = await SystemTranslationChannel.usablePlans(for: text, status: { _ in .supported })
        XCTAssertEqual(onlySupported.first?.source.languageCode, Locale.LanguageCode("en"))
        XCTAssertEqual(onlySupported.first?.target.languageCode, Locale.LanguageCode("zh"))
        let none = await SystemTranslationChannel.usablePlans(for: text, status: { _ in .unsupported })
        XCTAssertTrue(none.isEmpty)
        let mixedText = "这个工具很好用 Zapthen works great"
        XCTAssertGreaterThan(SystemTranslationChannel.candidatePlans(for: mixedText).count, 1)
        let mixed = await SystemTranslationChannel.usablePlans(for: mixedText, status: { $0.source.languageCode == Locale.LanguageCode("zh") ? .supported : .installed })
        XCTAssertNotEqual(mixed.first?.source.languageCode, Locale.LanguageCode("zh"), "已装好的方向排在前面")
        XCTAssertEqual(mixed.last?.source.languageCode, Locale.LanguageCode("zh"))
    }

    // MARK: 11-18 系统翻译服务冷启动：翻译本身报 notInstalled，等一下再试同一方向

    struct ColdMiss: Error, CustomStringConvertible { var description: String { "TranslationError(cause: Translation.TranslationError.Cause.notInstalled)" } }
    final class Counter: @unchecked Sendable { var n = 0 }

    private func systemRun(_ ch: SystemTranslationChannel, _ text: String) async -> (String, Error?) {
        var out = ""
        do { for try await p in ch.translate(text: text, messages: []) { out += p }; return (out, nil) }
        catch { return (out, error) }
    }

    func testColdStartMissIsRetriedOnSamePlan() async {
        let calls = Counter()
        let ch = SystemTranslationChannel(status: { _ in .installed }, warmRetryDelays: [.milliseconds(1), .milliseconds(1), .milliseconds(1)]) { plan, _ in
            calls.n += 1
            if calls.n < 3 { throw ColdMiss() }
            return "译文\(plan.target.minimalIdentifier)"
        }
        // 只有一个候选方向时（英文 → 中文），也要在同一方向上等服务醒来
        let (out, err) = await systemRun(ch, "What tends to trigger account bans is usually something else.")
        XCTAssertNil(err)
        XCTAssertTrue(out.hasPrefix("译文zh"))
        XCTAssertEqual(calls.n, 3)
    }

    func testRealMissingPackGivesUpAfterBudget() async {
        let calls = Counter()
        let ch = SystemTranslationChannel(status: { _ in .installed }, warmRetryDelays: [.milliseconds(1), .milliseconds(1)]) { _, _ in
            calls.n += 1
            throw ColdMiss()
        }
        let (_, err) = await systemRun(ch, "Hello there, this is plain English text.")
        XCTAssertEqual(err as? TranslationError, .nothingAvailable)
        let plans = SystemTranslationChannel.candidatePlans(for: "Hello there, this is plain English text.")
        // 重试额度整次共用：每个方向各试一次，外加 2 次冷启动重试
        XCTAssertEqual(calls.n, plans.count + 2)
    }

    func testOtherErrorsAreNotRetried() async {
        let calls = Counter()
        let ch = SystemTranslationChannel(status: { _ in .installed }, warmRetryDelays: [.milliseconds(1), .milliseconds(1)]) { _, _ in
            calls.n += 1
            throw Boom()
        }
        _ = await systemRun(ch, "Hello there, this is plain English text.")
        let plans = SystemTranslationChannel.candidatePlans(for: "Hello there, this is plain English text.")
        XCTAssertEqual(calls.n, plans.count)
    }

    func testWarmUpIsThrottled() {
        let clock = SystemTranslationChannel.WarmUpClock()
        let t0 = Date()
        XCTAssertTrue(clock.shouldFire(at: t0))
        XCTAssertFalse(clock.shouldFire(at: t0.addingTimeInterval(5)))
        XCTAssertTrue(clock.shouldFire(at: t0.addingTimeInterval(21)))
    }
}
