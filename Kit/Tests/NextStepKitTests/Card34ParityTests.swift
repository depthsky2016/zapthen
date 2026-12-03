import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 0.34.0 卡 34「底座一」零差异验证。
/// 迁移前的逻辑原样抄在 `Legacy` 里（出处：origin/master 96d2ac5a3 的 AppDelegate.refreshHealthSection / TimerController.refresh /
/// KeepAwakeController.refresh / ShelfDropHint.show），迁移后的界面走新底座出图，两边逐像素对比，差异必须为 0。
/// 设置 NEXTSTEP_RENDER_DIR 时，两边的图分别写到 `<dir>/对比/before|after/<语言>/`，卡里引用。
@MainActor
final class Card34ParityTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    // MARK: 固定世界

    private static let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }()
    private let cal = Card34ParityTests.cal
    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: 10, minute: 0))! }
    private func at(_ h: Int, _ m: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: h, minute: m))! }

    struct HealthCase {
        var name: String
        var snap: HealthSnapshot
        var manualPaused: Bool
    }

    private func healthCases() -> [HealthCase] {
        var normal = HealthSnapshot(); normal.waterEnabled = true; normal.cups = 3; normal.goal = 8; normal.nextDue = at(14, 20)
        var manual = normal; manual.resumeAt = at(15, 10)
        var locked = normal; locked.pausedReason = .locked
        var sit = HealthSnapshot(); sit.sitEnabled = true; sit.sitRests = 2; sit.nextDue = at(11, 5)
        var full = normal; full.cups = 8; full.waterFull = true; full.nextDue = nil
        var both = normal; both.sitEnabled = true
        return [HealthCase(name: "A喝水进行中", snap: normal, manualPaused: false), HealthCase(name: "B手动暂停", snap: manual, manualPaused: true),
                HealthCase(name: "C锁屏自动暂停", snap: locked, manualPaused: false), HealthCase(name: "D只开久坐", snap: sit, manualPaused: false),
                HealthCase(name: "E喝够了", snap: full, manualPaused: false), HealthCase(name: "F两条都开", snap: both, manualPaused: false)]
    }

    // MARK: 迁移前的逻辑（原样抄录，作为对照的标尺）

    enum Legacy {
        /// AppDelegate.refreshHealthSection 里算标题的那几行 + populateMenu 里的行结构
        static func healthMenuRows(_ snap: HealthSnapshot, manualPaused: Bool, now: Date, calendar: Calendar) -> [MenuSectionMock.Row] {
            let show = snap.anyEnabled
            guard show else { return [] }
            var title = HealthText.line(snap, paused: manualPaused, now: now, calendar: calendar)
            if !manualPaused, let r = snap.pausedReason { title = HealthText.reason(r) + (title.isEmpty ? "" : " · " + title) }
            return [MenuSectionMock.Row(title: "", enabled: false, separator: true),
                    MenuSectionMock.Row(title: title.isEmpty ? L("健康提醒") : title, enabled: false),
                    MenuSectionMock.Row(title: manualPaused ? L("恢复提醒") : L("暂停提醒 1 小时"), enabled: true),
                    MenuSectionMock.Row(title: L("健康提醒设置…"), enabled: true)]
        }
        /// HealthHomeLine.make（0.33）
        static func homeLine(_ h: HealthSnapshot, paused: Bool, showHomeLine: Bool, now: Date, calendar: Calendar) -> HealthHomeLine? {
            guard showHomeLine, h.anyEnabled else { return nil }
            var line = HealthHomeLine(text: HealthText.line(h, paused: paused, now: now, calendar: calendar), paused: paused, hasWater: h.waterEnabled)
            line.glyph = HealthGlyph.symbol(h)          // 0.45.0：图标按内容取
            return line
        }
        /// TimerController.refresh + TimerSession.display（0.33）
        static func timerBarText(_ s: TimerSession, now: Date, finished: Bool) -> String {
            let display = s.isStopwatch ? TimerFormat.clock(Int(s.elapsed(at: now))) : TimerFormat.clock(s.remaining(at: now) ?? 0)
            return finished ? " " + L("时间到") : " " + display + (s.isPaused ? " ⏸" : "")
        }
        /// KeepAwakeController.refresh + KeepAwakeEngine.display（0.33）
        static func keepAwakeBarText(_ engine: KeepAwakeEngine, now: Date) -> String? {
            guard let s = engine.state else { return nil }
            guard let until = s.until else { return " ∞" }
            let left = max(0, Int(until.timeIntervalSince(now).rounded(.up)))
            return " " + (left >= 3600 ? String(format: "%d:%02d:%02d", left / 3600, left % 3600 / 60, left % 60) : String(format: "%d:%02d", left / 60, left % 60))
        }
    }

    // MARK: 迁移前 / 迁移后各出一份

    enum Source { case legacy, foundation }

    struct Shot { var name: String; var lang: String; var dark: Bool; var png: Data }

    private func menuHealthShots(_ source: Source) throws -> [Shot] {
        var out: [Shot] = []
        try RenderHarness.eachVariant { lang, dark in
            for c in healthCases() {
                let rows: [MenuSectionMock.Row]
                switch source {
                case .legacy: rows = Legacy.healthMenuRows(c.snap, manualPaused: c.manualPaused, now: now, calendar: cal)
                case .foundation: rows = Self.foundationHealthRows(c.snap, manualPaused: c.manualPaused, now: now, calendar: cal)
                }
                out.append(Shot(name: "菜单-健康节-\(c.name)", lang: lang, dark: dark, png: try RenderHarness.png(MenuSectionMock(rows: rows).padding(12), dark: dark)))
            }
        }
        return out
    }

    private func homeHealthShots(_ source: Source) throws -> [Shot] {
        var out: [Shot] = []
        try RenderHarness.eachVariant { lang, dark in
            for c in healthCases() where ["A喝水进行中", "B手动暂停", "D只开久坐"].contains(c.name) {
                let line: HealthHomeLine?
                switch source {
                case .legacy: line = Legacy.homeLine(c.snap, paused: c.manualPaused, showHomeLine: true, now: now, calendar: cal)
                case .foundation: line = Self.foundationHomeLine(c.snap, manualPaused: c.manualPaused, now: now, calendar: cal)
                }
                let zh = lang == "zh-Hans"
                var inputs = EntryInputs(clipboard: .init(text: zh ? "下周三下午三点和示例公司的产品评审会" : "Product review with Example Co. next Wednesday at 3 pm", changedAt: now.addingTimeInterval(-40)),
                                         clipActions: [.translate, .copy], pinned: [])
                inputs.healthLine = line
                var src = PanelSearchSources(now: now, toolContext: ToolContext(now: now, timeZone: cal.timeZone, language: lang, enabled: [.timer, .health]))
                src.calendar = cal; src.health = c.snap; src.healthPaused = c.manualPaused
                let home = PanelHomeModel(entry: EntryModel(inputs, now: now), chips: [], sources: src)
                home.scheduler = { _, _ in }
                home.pinService = PinService(store: PinnedEntryStore(defaults: UserDefaults(suiteName: "c34.\(UUID().uuidString)")!))
                let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
                model.entry = home.entry; model.home = home; model.mode = .home
                let view = PanelRootView(model: model).padding(36).background(Card27RenderTests.Desktop(dark: dark).blur(radius: 9))
                out.append(Shot(name: "首页-今天一行-\(c.name)", lang: lang, dark: dark, png: try RenderHarness.png(view, dark: dark)))
            }
        }
        return out
    }

    private func statusReadoutShots(_ source: Source) throws -> [Shot] {
        var out: [Shot] = []
        let t0 = now
        var countdown = TimerSession(spec: TimerSpec(kind: .countdown, seconds: 1500), now: t0)
        var paused = TimerSession(spec: TimerSpec(kind: .pomodoro), now: t0); paused.pause(at: t0.addingTimeInterval(125))
        let stopwatch = TimerSession(spec: TimerSpec(kind: .stopwatch), now: t0)
        countdown.notified = false
        let later = t0.addingTimeInterval(65)
        var texts: [(String, String)] = []
        func engine(_ choice: KeepAwakeChoice, secondsIn: TimeInterval) -> (KeepAwakeEngine, Date) {
            let e = KeepAwakeEngine(assertion: FakeAssertion()); _ = e.start(choice, now: t0); return (e, t0.addingTimeInterval(secondsIn))
        }
        let (k1, k1now) = engine(.hours2, secondsIn: 30), (k2, k2now) = engine(.indefinite, secondsIn: 30), (k3, k3now) = engine(.minutes30, secondsIn: 1755)
        switch source {
        case .legacy:
            texts = [("计时-倒计时", Legacy.timerBarText(countdown, now: later, finished: false)), ("计时-番茄暂停", Legacy.timerBarText(paused, now: later, finished: false)),
                     ("计时-秒表", Legacy.timerBarText(stopwatch, now: later, finished: false)), ("计时-时间到", Legacy.timerBarText(countdown, now: later, finished: true)),
                     ("防休眠-2小时", Legacy.keepAwakeBarText(k1, now: k1now) ?? ""), ("防休眠-一直", Legacy.keepAwakeBarText(k2, now: k2now) ?? ""),
                     ("防休眠-快到点", Legacy.keepAwakeBarText(k3, now: k3now) ?? "")]
        case .foundation:
            texts = Self.foundationStatusTexts(countdown: countdown, paused: paused, stopwatch: stopwatch, later: later, keepAwake: [(k1, k1now), (k2, k2now), (k3, k3now)])
        }
        try RenderHarness.eachVariant { lang, dark in
            for (name, text) in texts {
                let symbol = name.hasPrefix("计时") ? "timer" : "cup.and.saucer.fill"
                out.append(Shot(name: "菜单栏读数-\(name)", lang: lang, dark: dark, png: try RenderHarness.png(StatusReadoutMock(symbol: symbol, text: text), dark: dark)))
            }
        }
        return out
    }

    private func shelfHintShots(_ source: Source) throws -> [Shot] {
        var out: [Shot] = []
        try RenderHarness.eachVariant { lang, dark in
            let hint: AnyView
            switch source {
            case .legacy: hint = AnyView(ShelfDropHintView())
            case .foundation: hint = Self.foundationShelfHint()
            }
            let bar = VStack(alignment: .trailing, spacing: 0) {
                HStack(spacing: 14) {
                    Image(systemName: "arrow.turn.down.right").font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(dark ? Color.white.opacity(0.22) : Color.black.opacity(0.14)))
                    Text("10:42").font(.system(size: 13, weight: .medium).monospacedDigit())
                }
                .foregroundStyle(dark ? Color.white : Color.black)
                .padding(.horizontal, 14).frame(height: 28).frame(width: 420, alignment: .trailing)
                .background(Rectangle().fill(.regularMaterial))
                hint.padding(.top, -PanelMetrics.shadowInset + 4).padding(.trailing, 40)
            }
            out.append(Shot(name: "文件架-拖放提示", lang: lang, dark: dark, png: try RenderHarness.png(bar.padding(20).background(Card27RenderTests.Desktop(dark: dark).blur(radius: 9)), dark: dark)))
        }
        return out
    }

    private func allShots(_ source: Source) throws -> [Shot] {
        try menuHealthShots(source) + homeHealthShots(source) + statusReadoutShots(source) + shelfHintShots(source)
    }

    private func write(_ shots: [Shot], side: String) throws {
        guard ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] != nil else { return }
        for s in shots {
            let dir = RenderHarness.outDir.appendingPathComponent("对比/\(side)/\(s.lang)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try s.png.write(to: dir.appendingPathComponent("\(s.name)-\(s.dark ? "dark" : "light").png"))
        }
    }

    // MARK: 测试

    func testParityBeforeVsAfterPixelIdentical() throws {
        let before = try allShots(.legacy)
        let after = try allShots(.foundation)
        try write(before, side: "before")
        try write(after, side: "after")
        XCTAssertEqual(before.count, after.count)
        XCTAssertGreaterThanOrEqual(before.count, 60, "对比张数")
        for (b, a) in zip(before, after) {
            XCTAssertEqual(b.name + b.lang, a.name + a.lang)
            XCTAssertGreaterThan(b.png.count, 800, "\(b.lang)/\(b.name) 过小，疑似空白")
            let d = RenderHarness.pixelDiff(b.png, a.png)
            XCTAssertTrue(d.isIdentical, "\(b.lang)/\(b.name)-\(b.dark ? "dark" : "light") 像素差异 \(d.differing)/\(d.total)")
        }
    }

    /// 防休眠断言的假实现（不碰系统电源）
    final class FakeAssertion: PowerAssertion {
        private(set) var isHeld = false
        func acquire(reason: String) -> Bool { isHeld = true; return true }
        func release() { isHeld = false }
    }
}

// MARK: 迁移后的取法（走新底座）

extension Card34ParityTests {
    /// 健康菜单节：注册表里的一节 → 解析 → 每节一条分隔线 + 若干行
    static func foundationHealthRows(_ snap: HealthSnapshot, manualPaused: Bool, now: Date, calendar: Calendar) -> [MenuSectionMock.Row] {
        let registry = MenuSectionRegistry(plugins: { [.health] })
        registry.register(HealthMenuSection.make(state: { .init(snapshot: snap, manuallyPaused: manualPaused, now: now, calendar: calendar) }, openSettings: {}))
        var rows: [MenuSectionMock.Row] = []
        for section in registry.resolve() {
            rows.append(MenuSectionMock.Row(title: "", enabled: false, separator: true))
            rows += section.lines.map { MenuSectionMock.Row(title: $0.title, enabled: $0.role == .action) }
        }
        return rows
    }
    /// 首页那一行：读数 →「今天」一行
    static func foundationHomeLine(_ snap: HealthSnapshot, manualPaused: Bool, now: Date, calendar: Calendar) -> HealthHomeLine? {
        HealthHomeLine.make(snap, paused: manualPaused, showHomeLine: true, now: now, calendar: calendar)
    }
    static func foundationStatusTexts(countdown: TimerSession, paused: TimerSession, stopwatch: TimerSession, later: Date, keepAwake: [(KeepAwakeEngine, Date)]) -> [(String, String)] {
        func t(_ s: TimerSession, finished: Bool = false) -> String { " " + ReadoutProviders.timer(s, now: later, finished: finished).barText }
        func k(_ i: Int) -> String { ReadoutProviders.keepAwake(keepAwake[i].0.state, now: keepAwake[i].1).map { " " + $0.barText } ?? "" }
        return [("计时-倒计时", t(countdown)), ("计时-番茄暂停", t(paused)), ("计时-秒表", t(stopwatch)), ("计时-时间到", t(countdown, finished: true)),
                ("防休眠-2小时", k(0)), ("防休眠-一直", k(1)), ("防休眠-快到点", k(2))]
    }
    /// 拖放提示：浮层层放进窗口的那份根视图
    static func foundationShelfHint() -> AnyView { AnyView(OverlayChrome(kind: .passthrough, content: AnyView(ShelfDropHintView()))) }
}
