import XCTest
@testable import NextStepKit

/// 只要有网络请求发出就让测试失败：flomo 在测试里一律 dry-run
final class ForbidNetwork: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var hits = 0
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { Self.hits += 1; client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    override func stopLoading() {}
}

final class FlomoTests: XCTestCase {
    func testDryRunNeverTouchesNetwork() async {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [ForbidNetwork.self]
        ForbidNetwork.hits = 0
        let client = FlomoClient(dry: true, session: URLSession(configuration: cfg), webhook: { "https://flomoapp.com/iwh/x/y/" })
        let r = await client.send(text: "<hi>", app: "com.apple.Safari", url: nil)
        XCTAssertEqual(r, .dryRun(content: "＜hi＞\n\n— 摘自 com.apple.Safari\n\n#zapthen"))
        XCTAssertEqual(ForbidNetwork.hits, 0)
    }

    func testRealModeWithoutWebhookFailsWithoutNetwork() async {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [ForbidNetwork.self]
        ForbidNetwork.hits = 0
        let client = FlomoClient(dry: false, session: URLSession(configuration: cfg), webhook: { nil })
        let r = await client.send(text: "hi", app: nil, url: nil)
        if case .failed(let why, let reason) = r {
            XCTAssertEqual(reason, .notConnected, "没填地址是还没设置，不算网络故障")
            XCTAssertFalse(why.contains("seed-credentials"), "给用户看的话不能是开发者命令")
        } else { XCTFail("expected failure, got \(r)") }
        XCTAssertEqual(ForbidNetwork.hits, 0)
    }

    func testTransportErrorIsNetwork() async {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [ForbidNetwork.self]
        let client = FlomoClient(dry: false, session: URLSession(configuration: cfg), webhook: { "https://flomoapp.com/iwh/x/y/" })
        let r = await client.send(text: "hi", app: nil, url: nil)
        if case .failed(_, let reason) = r { XCTAssertEqual(reason, .network) } else { XCTFail("expected failure, got \(r)") }
    }
}

/// 0.58.6：问 AI / 翻译的失败原因按错误类型归类（看板上「没配密钥」不再算故障）
final class FailReasonTests: XCTestCase {
    func testClassify() {
        XCTAssertEqual(TelemetryEvent.FailReason(LLMError.noAPIKey), .noKey)
        XCTAssertEqual(TelemetryEvent.FailReason(LLMError.quota), .apiError)
        XCTAssertEqual(TelemetryEvent.FailReason(LLMError.http(500, "x")), .apiError)
        XCTAssertEqual(TelemetryEvent.FailReason(TranslationError.nothingAvailable), .noLanguagePack)
        XCTAssertEqual(TelemetryEvent.FailReason(URLError(.timedOut)), .timeout)
        XCTAssertEqual(TelemetryEvent.FailReason(URLError(.notConnectedToInternet)), .network)
        XCTAssertEqual(TelemetryEvent.FailReason(NSError(domain: "x", code: 1)), .other)
    }
}

struct FakeStreamer: ChatStreaming {
    var pieces: [String]
    var failure: Error?
    func stream(messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { c in
            for p in pieces { c.yield(p) }
            c.finish(throwing: failure)
        }
    }
}

@MainActor
final class AskModelTests: XCTestCase {
    private func waitIdle(_ m: AskModel) async {
        for _ in 0..<200 where m.isStreaming { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    func testFinishReportsReason() async {
        var got: [(Bool, TelemetryEvent.FailReason?)] = []
        let noKey = AskModel(kind: .ask, client: FakeStreamer(pieces: [], failure: LLMError.noAPIKey), initialMessages: [])
        noKey.onFinish = { got.append(($0, $1)) }
        noKey.start(); await waitIdle(noKey)
        let closed = AskModel(kind: .ask, client: FakeStreamer(pieces: ["半"], failure: URLError(.cancelled)), initialMessages: [])
        closed.onFinish = { got.append(($0, $1)) }
        closed.start(); await waitIdle(closed)
        let ok = AskModel(kind: .ask, client: FakeStreamer(pieces: ["好"]), initialMessages: [])
        ok.onFinish = { got.append(($0, $1)) }
        ok.start(); await waitIdle(ok)
        XCTAssertEqual(got.count, 2, "面板关掉（URLError.cancelled）不算一次结果")
        XCTAssertEqual(got[0].0, false); XCTAssertEqual(got[0].1, .noKey)
        XCTAssertEqual(got[1].0, true); XCTAssertNil(got[1].1)
    }

    func testStreamsAndAllowsFollowUp() async {
        let m = AskModel(kind: .ask, client: FakeStreamer(pieces: ["你", "好"]), initialMessages: [.init(role: "user", content: "q")])
        m.start()
        await waitIdle(m)
        XCTAssertEqual(m.lastAnswer, "你好")
        m.followUp = "再说一遍"
        m.sendFollowUp()
        await waitIdle(m)
        XCTAssertEqual(m.turns.map(\.role), ["assistant", "user", "assistant"])
        XCTAssertEqual(m.followUp, "")
        XCTAssertTrue(m.transcript.contains("问：再说一遍"))
    }

    func testErrorShownAndEmptyTurnRemoved() async {
        let m = AskModel(kind: .translate, client: FakeStreamer(pieces: [], failure: LLMError.quota), initialMessages: [])
        m.start()
        await waitIdle(m)
        XCTAssertEqual(m.errorText, LLMError.quota.errorDescription)
        XCTAssertTrue(m.turns.isEmpty)
    }

    func testArchiveCallsBackOnce() async {
        let m = AskModel(kind: .ask, client: FakeStreamer(pieces: ["ok"]), initialMessages: [])
        var saved: [String] = []
        m.onArchive = { saved.append($0) }
        m.start(); await waitIdle(m)
        m.archive()
        XCTAssertEqual(saved, ["答：ok"])
        XCTAssertTrue(m.archived)
    }

    func testPanelModelChooseAndHighlight() {
        let p = PanelModel(selection: "serendipity", sourceApp: nil, ranking: [.translate, .ask, .copy])
        var chosen: [Int] = []
        p.onChoose = { chosen.append($0) }
        p.choose(index: 1); p.choose(index: 7)
        XCTAssertEqual(chosen, [1])
        p.moveHighlight(-1)
        XCTAssertEqual(p.highlighted, 2)
        p.moveHighlight(1)
        p.chooseHighlighted()
        XCTAssertEqual(chosen, [1, 0])
        XCTAssertEqual(p.rows.first?.hint, "译成中文")
    }
}

final class ModelSetupTests: XCTestCase {
    func testOnlyAskOrModelOnlyTranslateNeedsKey() {
        XCTAssertTrue(ModelSetup.needed(for: .ask, hasKey: false, engine: .auto, local: .notEligible, freeEnabled: false))
        XCTAssertFalse(ModelSetup.needed(for: .ask, hasKey: false, engine: .auto, local: .notEligible, freeEnabled: true), "0.70.0：免费额度开着时不用配置")
        XCTAssertFalse(ModelSetup.needed(for: .ask, hasKey: true, engine: .auto))
        XCTAssertFalse(ModelSetup.needed(for: .translate, hasKey: false, engine: .auto), "自动会用系统翻译")
        XCTAssertFalse(ModelSetup.needed(for: .translate, hasKey: false, engine: .system))
        XCTAssertTrue(ModelSetup.needed(for: .translate, hasKey: false, engine: .model))
        XCTAssertFalse(ModelSetup.needed(for: .flomo, hasKey: false, engine: .model))
    }
}
