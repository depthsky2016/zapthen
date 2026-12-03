import XCTest
@testable import NextStepKit

final class LLMTests: XCTestCase {
    func testSSEParsing() {
        XCTAssertEqual(SSE.parse(line: #"data: {"choices":[{"delta":{"content":"你好"}}]}"#), .delta("你好"))
        XCTAssertEqual(SSE.parse(line: "data: [DONE]"), .done)
        XCTAssertEqual(SSE.parse(line: ": keep-alive"), .ignore)
        XCTAssertEqual(SSE.parse(line: ""), .ignore)
        XCTAssertEqual(SSE.parse(line: #"data: {"choices":[{"delta":{"role":"assistant"}}]}"#), .ignore)
        XCTAssertEqual(SSE.parse(line: #"data: {"choices":[{"delta":{"content":""}}]}"#), .ignore)
        XCTAssertEqual(SSE.parse(line: "data: not json"), .ignore)
    }

    func testQuotaErrorIsRecognised() {
        let body = Data(#"{"error":{"message":"用户额度不足","type":"new_api_error","code":"insufficient_user_quota"}}"#.utf8)
        XCTAssertEqual(LLMError.fromResponse(status: 403, body: body), .quota)
        XCTAssertTrue(LLMError.quota.errorDescription!.contains("额度"))
        let other = Data(#"{"error":{"message":"bad model"}}"#.utf8)
        XCTAssertEqual(LLMError.fromResponse(status: 400, body: other), .http(400, "bad model"))
    }

    func testRequestShape() throws {
        let c = LLMClient(apiKey: { "k" })
        let req = try c.makeRequest(messages: [.init(role: "user", content: "hi")], key: "secret-key")
        XCTAssertEqual(req.url?.absoluteString, "https://api.deepseek.com/v1/chat/completions")
        XCTAssertEqual(req.httpMethod, "POST")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer secret-key")
        let body = try JSONSerialization.jsonObject(with: req.httpBody!) as! [String: Any]
        XCTAssertEqual(body["stream"] as? Bool, true)
        XCTAssertEqual(body["model"] as? String, LLMClient.defaultModel)
        XCTAssertEqual((body["messages"] as? [[String: String]])?.first?["content"], "hi")
    }

    func testStreamWithoutKeyThrowsNoAPIKey() async {
        let c = LLMClient(apiKey: { nil })
        do {
            for try await _ in c.stream(messages: [.init(role: "user", content: "hi")]) {}
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error as? LLMError, .noAPIKey)
        }
    }

    func testPromptsPickTranslationDirection() {
        XCTAssertTrue(Prompts.translateSystem(for: "serendipity").contains("简体中文"))
        XCTAssertTrue(Prompts.translateSystem(for: "第一性原理").contains("英文"))
        XCTAssertEqual(Prompts.askMessages(selection: "x", app: "Xcode").count, 2)
    }

    func testDefaultsAreDeepSeek() {
        XCTAssertEqual(LLMClient.defaultBaseURL, "https://api.deepseek.com/v1")
        XCTAssertEqual(LLMClient.defaultModel, "deepseek-chat")
    }

    func testAuthJSONKeyExtraction() {
        let data = Data(#"{"acme":{"type":"api","key":"abc123"},"other":{"type":"api","key":"zzz"}}"#.utf8)
        XCTAssertEqual(Credentials.llmKey(fromAuthJSON: data, provider: "acme"), "abc123")
        XCTAssertEqual(Credentials.llmKey(fromAuthJSON: data, provider: "other"), "zzz")
        XCTAssertNil(Credentials.llmKey(fromAuthJSON: data), "默认 provider 是 deepseek")
        XCTAssertNil(Credentials.llmKey(fromAuthJSON: data, provider: "missing"))
        XCTAssertNil(Credentials.llmKey(fromAuthJSON: Data("nope".utf8)))
    }
}
