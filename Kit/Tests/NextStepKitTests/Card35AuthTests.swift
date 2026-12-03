import XCTest
@testable import NextStepKit

/// 0.35.0（卡 35）B7：可选授权。授权总表是数据，单测断言「每项只在第一次用到时请求一次」。全程假的后端，不弹任何授权框。
@MainActor
final class Card35AuthTests: XCTestCase {
    private final class FakeBackend: AuthBackend {
        var status: [OptionalAuthKind: AuthState] = [:]
        var afterRequest: AuthState = .granted
        var requests: [OptionalAuthKind] = []
        func fetchStatus(_ kind: OptionalAuthKind, _ done: @escaping (AuthState) -> Void) { done(status[kind] ?? .notDetermined) }
        func request(_ kind: OptionalAuthKind, _ done: @escaping (AuthState) -> Void) { requests.append(kind); status[kind] = afterRequest; done(afterRequest) }
    }
    private func fresh() -> (OptionalPermissions, FakeBackend, UserDefaults) {
        let suite = "card35-auth-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        let b = FakeBackend()
        let p = OptionalPermissions(defaults: d, backend: b)
        p.track = { _ in }
        return (p, b, d)
    }
    private func settle() async { for _ in 0..<5 { await Task.yield() } }

    func testTableCoversTheSixKindsAndEachHasDegradedText() {
        XCTAssertEqual(AuthTable.all.map(\.kind), [.notifications, .calendarRead, .bluetooth, .automation, .files, .focus])   // 0.44.0：+ 文件夹访问（本机文件搜索）
        for s in AuthTable.all {
            XCTAssertFalse(s.firstUse.isEmpty); XCTAssertFalse(s.statusTitle().isEmpty); XCTAssertFalse(s.degradedText().isEmpty)
            XCTAssertTrue(s.settingsURL.hasPrefix("x-apple.systempreferences:"), s.kind.rawValue)
        }
        XCTAssertEqual(AuthTable.spec(.notifications).statusTitle(), L("通知被关掉了"), "通知那一行的文字和 0.31 一字不差")
        XCTAssertEqual(AuthTable.spec(.notifications).degradedText(), L("提醒是通过通知来的，先在系统设置里打开 Zapthen 的通知。"))
    }

    func testEachKindIsRequestedOnlyOnTheFirstUse() async {
        for kind in OptionalAuthKind.allCases {
            for result in [AuthState.granted, .denied] {
                let (p, b, _) = fresh()
                b.afterRequest = result
                var answers: [Bool] = []
                for _ in 0..<3 { p.use(kind) { answers.append($0) }; await settle() }
                XCTAssertEqual(b.requests, [kind], "\(kind.rawValue) 第一次用到请求一次，之后不再请求（结果 \(result)）")
                XCTAssertEqual(answers, [Bool](repeating: result == .granted, count: 3))
                XCTAssertEqual(p.hasAsked(kind), true)
            }
        }
    }

    func testAlreadyGrantedDeniedOrUnsupportedNeverPrompts() async {
        let (p, b, _) = fresh()
        b.status = [.notifications: .granted, .calendarRead: .denied, .bluetooth: .unsupported]
        var r: [OptionalAuthKind: Bool] = [:]
        for k in [OptionalAuthKind.notifications, .calendarRead, .bluetooth] { p.use(k) { r[k] = $0 }; await settle() }
        XCTAssertTrue(b.requests.isEmpty, "已给 / 拒绝 / 不支持：都不再弹")
        XCTAssertEqual(r, [.notifications: true, .calendarRead: false, .bluetooth: false])
        // 重启后（同一份存储、新实例）不会再请求
        let (p1, b1, d1) = fresh()
        p1.use(.focus); await settle()
        let p2 = OptionalPermissions(defaults: d1, backend: b1); b1.status[.focus] = .notDetermined
        p2.use(.focus); await settle()
        XCTAssertEqual(b1.requests, [.focus])
        // 没有后端（单测 / 沙箱）：当作没给，不崩
        var none: Bool?
        OptionalPermissions(defaults: UserDefaults(suiteName: "card35-none-\(UUID().uuidString)")!).use(.automation) { none = $0 }
        XCTAssertEqual(none, false)
    }

    func testStatusRowOnlyWhenDeniedOrUnsupported() async {
        let (p, b, _) = fresh()
        XCTAssertNil(p.statusRow(.calendarRead), "没问过：不画")
        b.status[.calendarRead] = .denied
        p.refresh([.calendarRead]); await settle()
        let row = p.statusRow(.calendarRead)
        XCTAssertEqual(row?.title, L("日历没有开"))
        XCTAssertEqual(row?.detail, AuthTable.spec(.calendarRead).degradedText())
        XCTAssertNil(p.statusRow(.calendarRead, state: .granted))
        XCTAssertEqual(p.statusRow(.bluetooth, state: .unsupported)?.detail, L("这台 Mac 不支持这一项。"))
    }

    func testUsageStringsAreInInfoPlistProjectAndAllEightLanguages() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let plist = try String(contentsOf: root.appendingPathComponent("App/Info.plist"), encoding: .utf8)
        let yml = try String(contentsOf: root.appendingPathComponent("project.yml"), encoding: .utf8)
        let cat = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("App/Resources/InfoPlist.xcstrings"))) as! [String: Any]
        let strings = cat["strings"] as! [String: Any]
        for key in AuthTable.all.compactMap(\.usageKey) {
            XCTAssertTrue(plist.contains("<key>\(key)</key>"), "Info.plist 缺 \(key)")
            XCTAssertTrue(yml.contains("\(key):"), "project.yml 缺 \(key)（xcodegen 会按它重写 Info.plist）")
            let locs = ((strings[key] as? [String: Any])?["localizations"] as? [String: Any]) ?? [:]
            XCTAssertEqual(Set(locs.keys), ["zh-Hans", "zh-Hant", "en", "ja", "ko", "de", "fr", "es"], "\(key) 8 语齐全")
        }
    }
}
