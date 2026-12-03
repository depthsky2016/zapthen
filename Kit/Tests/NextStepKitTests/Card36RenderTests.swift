import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 0.36.0 卡 36「底座三」零差异验证的出图部分：汇率结果行、节假日结果行、健康菜单节、计时器 / 防休眠读数、小工具设置页的展开块。
/// 这份测试只用 0.35 就有的接口，所以能在迁移前（origin/master 2fcb23f6a）和迁移后各跑一次；
/// 设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。逐像素对比由 `scripts/pixel_compare.py` 做。
@MainActor
final class Card36RenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private static let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }()
    private var now: Date { Self.cal.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: 10, minute: 0))! }

    private func panel(_ query: String, lang: String) -> PanelRootView {
        let ctx = ToolContext(now: now, timeZone: Self.cal.timeZone, rates: .bundled, holidays: .bundled, language: lang, enabled: Set(ToolPlugin.allCases))
        let src = PanelSearchSources(now: now, toolContext: ctx)
        let home = PanelHomeModel(entry: EntryModel(EntryInputs(), now: now), chips: [], sources: src)
        home.scheduler = { _, _ in }
        home.pinService = PinService(store: PinnedEntryStore(defaults: UserDefaults(suiteName: "c36.\(UUID().uuidString)")!))
        home.query = query
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = home.entry; model.home = home; model.mode = .home
        return PanelRootView(model: model)
    }

    private func plugins(_ loaded: [ToolPlugin]) -> ToolPluginsModel {
        let m = ToolPluginsModel(store: ToolPluginStore(defaults: UserDefaults(suiteName: "c36p.\(UUID().uuidString)")!))
        for p in loaded { m.set(p, true) }
        return m
    }

    private func settings(_ loaded: [ToolPlugin], filter: ToolFilter) -> some View {
        ToolsSettingsPage(plugins: plugins(loaded), tryPanel: { _ in }, filter: filter, expanded: [])
            .frame(width: 594, height: 2500).background(ZapthenStyle.pageBackground).tint(ZapthenStyle.controlTint)
    }

    /// 全部要对比的图。名字固定，迁移前后一一对应
    private func shots() throws -> [(String, String, Bool, Data)] {
        var out: [(String, String, Bool, Data)] = []
        let cal = Self.cal
        func at(_ h: Int, _ m: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: h, minute: m))! }
        var normal = HealthSnapshot(); normal.waterEnabled = true; normal.cups = 3; normal.goal = 8; normal.nextDue = at(14, 20)
        var locked = normal; locked.pausedReason = .locked
        let t0 = now
        let countdown = TimerSession(spec: TimerSpec(kind: .countdown, seconds: 1500), now: t0)
        let engine = KeepAwakeEngine(assertion: Card34ParityTests.FakeAssertion()); _ = engine.start(.hours2, now: t0)
        let texts = Card34ParityTests.foundationStatusTexts(countdown: countdown, paused: countdown, stopwatch: countdown, later: t0.addingTimeInterval(65), keepAwake: [(engine, t0.addingTimeInterval(30)), (engine, t0.addingTimeInterval(30)), (engine, t0.addingTimeInterval(30))])
        defer { Localizer.languageOverride = "zh-Hans" }
        for (lang, dark) in [("zh-Hans", false), ("zh-Hans", true), ("en", false), ("en", true)] {
            Localizer.languageOverride = lang
            func add(_ name: String, _ view: some View) throws { out.append((name, lang, dark, try RenderHarness.png(view, dark: dark))) }
            let zh = lang == "zh-Hans"
            try add("结果行-汇率", panel(zh ? "100 美元" : "100 USD", lang: lang).padding(16))
            try add("结果行-汇率-多币种", panel(zh ? "5000 日元多少人民币" : "5000 JPY to CNY", lang: lang).padding(16))
            try add("结果行-节假日", panel(zh ? "国庆放几天" : "national day holiday", lang: lang).padding(16))
            try add("结果行-节假日-春节", panel(zh ? "春节放假" : "spring festival holiday", lang: lang).padding(16))
            try add("菜单-健康节-喝水进行中", MenuSectionMock(rows: Card34ParityTests.foundationHealthRows(normal, manualPaused: false, now: now, calendar: cal)).padding(12))
            try add("菜单-健康节-锁屏暂停", MenuSectionMock(rows: Card34ParityTests.foundationHealthRows(locked, manualPaused: false, now: now, calendar: cal)).padding(12))
            for (name, text) in texts { try add("读数-\(name)", StatusReadoutMock(symbol: name.hasPrefix("计时") ? "timer" : "cup.and.saucer.fill", text: text)) }
            try add("设置-小工具-汇率与网页快开展开", settings([.fx, .webShortcut, .timer, .keepAwake], filter: ToolFilter()))
            try add("设置-小工具-健康展开", settings([.health], filter: ToolFilter(category: .health)))
            try add("设置-小工具-全未加载", settings([], filter: ToolFilter()))
        }
        return out
    }

    func testRenderParitySet() throws {
        let shots = try shots()
        XCTAssertGreaterThanOrEqual(shots.count, 60)
        for s in shots { XCTAssertGreaterThan(s.3.count, 800, "\(s.1)/\(s.0) 过小，疑似空白") }
        guard ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] != nil else { return }
        for s in shots {
            let dir = RenderHarness.outDir.appendingPathComponent(s.1, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try s.3.write(to: dir.appendingPathComponent("\(s.0)-\(s.2 ? "dark" : "light").png"))
        }
    }

    /// 卡 36 G1：设置分组之间的间距。同一组内容放进不归 `SettingsScroll` 管间距的容器里（离屏出图常见）：
    /// before = 0.35 的版式（`scrollOwnsGroupSpacing = true` 等于原来「间距全靠外层」），after = 现在 `SettingsGroup` 自己留空。
    /// 在真正的设置页里（`SettingsScroll` 管间距）两者一样，上面的 `testRenderParitySet` 已逐像素证明。
    func testRenderGroupSpacingBeforeAfter() throws {
        let center = ReminderCenter(store: HealthStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("c36g-\(UUID().uuidString)")),
                                    now: { self.now }, calendar: Self.cal, bus: SystemSignalBus(), gate: NotificationGate())
        func page<V: View>(_ v: V) -> some View { VStack(alignment: .leading, spacing: 0) { v }.frame(width: 640).padding(.vertical, 12).background(ZapthenStyle.pageBackground) }
        defer { Localizer.languageOverride = "zh-Hans" }
        for lang in RenderHarness.languages {
            Localizer.languageOverride = lang
            for dark in [false, true] {
                let before = try RenderHarness.png(page(AutoPauseGroups(center: center).environment(\.scrollOwnsGroupSpacing, true)), dark: dark)
                let after = try RenderHarness.png(page(AutoPauseGroups(center: center)), dark: dark)
                XCTAssertGreaterThan(after.count, 2_500)
                XCTAssertFalse(RenderHarness.pixelDiff(before, after).isIdentical, "不在设置页里的分组：间距修好了，应该和原来不同")
                guard ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] != nil else { continue }
                for (side, data) in [("before", before), ("after", after)] {
                    let dir = RenderHarness.outDir.appendingPathComponent("\(side)/\(lang)", isDirectory: true)
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    try data.write(to: dir.appendingPathComponent("设置-自动暂停分组间距-\(dark ? "dark" : "light").png"))
                }
            }
        }
    }
}
