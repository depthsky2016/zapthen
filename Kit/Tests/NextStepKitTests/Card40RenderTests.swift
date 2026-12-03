import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 0.40.0 卡 40 离屏出图：菜单系统开关节、输出设备子菜单、麦克风静音红点、面板口令结果（耳机、深色灰显待授权、测速进行中 / 完成）、
/// 读数行（网速、CPU、年进度、节气、世界时钟）、「今天」一行含时间进度、菜单栏读数（单项、合并计时器后）、设置（系统开关 / 读数 / 时间进度）。
/// 中英 × 深浅，零窗口上屏。系统菜单与菜单栏画不出来：样张是等比近似，图下方有注明。设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则只做非空断言。
/// 设备名、城市、出生年都是示例。
@MainActor
final class Card40RenderTests: XCTestCase {
    private var originals: (Bool, String, Set<String>, [String], Int?, TodayProgressChoice)!
    override func setUp() {
        let s = SystemSettings.shared
        originals = (s.barEnabled, s.barSelection, s.menuReadouts, s.worldClocks, s.birthYear, s.todayProgress)
        NewMarkCenter.shared.autoView = false
    }
    override func tearDown() {
        let s = SystemSettings.shared
        s.barEnabled = originals.0; s.barSelection = originals.1; s.worldClocks = originals.3; s.birthYear = originals.4; s.todayProgress = originals.5
        for id in ["net", "cpu", "memory", "worldclock", "progress"] { s.setInMenu(id, originals.2.contains(id)) }
        for k in SystemToggleKind.allCases { s.setOn(k, true) }
        Localizer.languageOverride = "zh-Hans"; NewMarkCenter.shared.autoView = true; NewMarkCenter.shared.state = nil
    }

    private let now = ISO8601DateFormatter().date(from: "2026-11-07T10:30:00+08:00")!       // 立冬

    private func eachLang(_ body: @MainActor (String, Bool) async throws -> Void) async rethrows {
        defer { Localizer.languageOverride = "zh-Hans" }
        for lang in RenderHarness.languages { Localizer.languageOverride = lang; for dark in [false, true] { try await body(lang, dark) } }
    }

    private func world() -> ModuleHarness {
        let h = ModuleHarness()
        h.clock.now = now
        h.module.language = { Localizer.effectiveLanguage }
        h.fake.devices = [
            AudioDevice(id: 1, uid: "spk", name: Localizer.effectiveLanguage == "zh-Hans" ? "示例扬声器" : "Sample Speakers", transport: .builtIn, isInput: false, isOutput: true),
            AudioDevice(id: 2, uid: "mic", name: Localizer.effectiveLanguage == "zh-Hans" ? "示例麦克风" : "Sample Microphone", transport: .builtIn, isInput: true, isOutput: false),
            AudioDevice(id: 3, uid: "buds", name: "Sample Buds", transport: .bluetooth, isInput: true, isOutput: true),
            AudioDevice(id: 4, uid: "disp", name: Localizer.effectiveLanguage == "zh-Hans" ? "示例显示器" : "Sample Display", transport: .other, isInput: false, isOutput: true)]
        h.fake.defaultOut = 1; h.fake.defaultIn = 2; h.fake.muteSupported[2] = false
        h.module.refreshDevices()
        return h
    }

    // MARK: 近似图的部件

    private struct MenuMock: View {
        let lines: [MenuLine]
        let caption: String
        var width: CGFloat = 300
        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                        HStack(spacing: 6) {
                            Text(l.checked ? "✓" : " ").font(.system(size: 12)).frame(width: 12)
                            Text(l.title).font(.system(size: 13)).foregroundStyle(l.role == .info || l.dimmed ? ZapthenStyle.text3 : ZapthenStyle.text1)
                            Spacer(minLength: 0)
                            if !l.submenu.isEmpty { Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(ZapthenStyle.text3) }
                        }
                        .padding(.horizontal, 10).frame(height: 24)
                    }
                    Rectangle().fill(ZapthenStyle.hairline).frame(height: 1).padding(.vertical, 4)
                    Text(L("设置…")).font(.system(size: 13)).padding(.horizontal, 28).frame(height: 24, alignment: .leading)
                }
                .padding(.vertical, 6).frame(width: width)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.regularMaterial))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(ZapthenStyle.hairline, lineWidth: 0.5))
                Text(caption).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3)
            }
            .padding(16)
        }
    }

    private struct BarMock: View {
        let icon: NSImage?
        let items: [(symbol: String, text: String)]
        let caption: String
        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 14) {
                    Spacer(minLength: 0)
                    ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                        HStack(spacing: 4) {
                            Image(systemName: it.symbol).font(.system(size: 13))
                            if !it.text.isEmpty { Text(it.text).font(.system(size: 13).monospacedDigit()) }
                        }
                    }
                    if let icon { Image(nsImage: icon).resizable().frame(width: 18, height: 18) }
                }
                .padding(.horizontal, 12).frame(width: 420, height: 28)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.regularMaterial))
                Text(caption).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3)
            }
            .padding(16)
        }
    }

    private func panel(_ query: String, providers: PanelProviderRegistry, line: HealthHomeLine? = nil) -> some View {
        var inputs = EntryInputs()
        inputs.healthLine = line
        var src = PanelSearchSources(now: now, toolContext: ToolContext(now: now, timeZone: TimeZone(identifier: "Asia/Shanghai")!, language: Localizer.effectiveLanguage, enabled: Set(ToolPlugin.allCases)))
        src.providers = providers
        let home = PanelHomeModel(entry: EntryModel(inputs, now: now), chips: [], sources: src)
        home.scheduler = { _, _ in }
        home.pinService = PinService(store: PinnedEntryStore(defaults: UserDefaults(suiteName: "c40r.\(UUID().uuidString)")!))
        if !query.isEmpty { home.query = query }
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = home.entry; model.home = home; model.mode = .home
        return PanelRootView(model: model).padding(16)
    }

    private func rowsRegistry(_ rows: [ProviderRow]) -> PanelProviderRegistry {
        let r = PanelProviderRegistry()
        r.register(PanelProvider(id: "c40", plugin: nil, match: .custom { $0 }, maxRows: 6) { _, _ in .rows(rows) })
        return r
    }

    private func cap(_ lang: String, _ zh: String, _ en: String) -> String { lang == "zh-Hans" ? zh : en }

    // MARK: 菜单、红点、菜单栏

    func testRenderMenusDotAndBar() async throws {
        try await eachLang { lang, dark in
            let h = world()
            @MainActor func shot(_ name: String, _ v: some View) throws { try RenderHarness.onDesktop(v, dark: dark, lang: lang, name: name, pad: 12) }
            // 菜单：系统开关节（输出设备子菜单、麦克风静音、深色、藏桌面）
            let lines = h.module.switchLines()
            try shot("01-菜单-系统开关节", MenuMock(lines: lines, caption: cap(lang, "近似图：真实菜单由系统绘制，系统开关节排在健康节之后", "Approximation: the real menu is drawn by macOS; the system section sits after the health section")))
            // 输出设备子菜单
            if let sub = lines.first?.submenu {
                try shot("02-菜单-输出设备子菜单", MenuMock(lines: sub, caption: cap(lang, "近似图：当前在用的设备打勾；示例设备名", "Approximation: the device in use is checked; sample device names"), width: 240))
            }
            // 菜单：读数节（网速、CPU、内存、世界时钟）+ 时间读数
            h.module.settings.setInMenu("net", true); h.module.settings.setInMenu("cpu", true); h.module.settings.setInMenu("memory", true); h.module.settings.setInMenu("worldclock", true); h.module.settings.setInMenu("progress", true)
            h.module.settings.worldClocks = ["America/New_York", "Europe/London"]
            h.fake.net = NetCounters(rx: 0, tx: 0); h.module.hub.sample(now: now, kinds: [.net, .cpu, .memory])
            h.fake.net = NetCounters(rx: 2_516_582, tx: 174_080); h.fake.cpu = CPUTicks(busy: 230, total: 1000)
            h.module.hub.sample(now: now.addingTimeInterval(2), kinds: [.net, .cpu, .memory])
            let readoutLines = (h.menus.resolve().filter { $0.id == "system-readouts" || $0.id == "time-readouts" }).flatMap(\.lines)
            XCTAssertEqual(readoutLines.count, 5)
            try shot("03-菜单-读数节", MenuMock(lines: readoutLines, caption: cap(lang, "近似图：读数节排在菜单最上面；只在菜单打开时每 2 秒刷新", "Approximation: readouts sit at the top of the menu and refresh every 2 s while it is open")))
            // 主图标红点（麦克风已静音）与没有红点
            let base = NSImage(systemSymbolName: "arrow.turn.down.right", accessibilityDescription: nil)!
            let dot = StatusDotIcon.image(base, dot: StatusDot(kind: .micMuted))
            try shot("04-麦克风静音红点", BarMock(icon: dot, items: [], caption: cap(lang, "近似图：主图标右上角红点 = 麦克风已被 Zapthen 静音", "Approximation: red dot on the main icon = microphone muted by Zapthen")))
            try shot("04b-无红点对照", BarMock(icon: base, items: [], caption: cap(lang, "对照：没有静音时的主图标", "For comparison: the main icon when not muted")))
            // 菜单栏读数：单项、合并计时器后
            let single = BarComposer.layout(enabled: true, timer: nil, keepAwake: nil, selected: h.module.hub.netReadout(now: now).barText, selectedSymbol: "arrow.up.arrow.down")!
            try shot("05-菜单栏读数-单项", BarMock(icon: base, items: [(single.symbol, single.text)], caption: cap(lang, "近似图：菜单栏读数（默认关），这里选的是网速", "Approximation: menu bar readout (off by default), showing network speed")))
            let merged = BarComposer.layout(enabled: true, timer: "24:10", keepAwake: "1:58:00", selected: TimeProgress.barText(.year, percent: 85))!
            try shot("06-菜单栏读数-合并计时器", BarMock(icon: base, items: [(merged.symbol, merged.text)], caption: cap(lang, "近似图：计时器和防休眠合进这一项，放不下时先丢选中的读数", "Approximation: timer and keep-awake merge into this item; the chosen readout is dropped first when space runs out")))
            let merged2 = BarComposer.layout(enabled: true, timer: "24:10", keepAwake: nil, selected: TimeProgress.barText(.year, percent: 85))!
            try shot("06b-菜单栏读数-计时器加进度", BarMock(icon: base, items: [(merged2.symbol, merged2.text)], caption: cap(lang, "近似图：计时器加一个进度读数", "Approximation: timer plus a progress readout")))
        }
    }

    // MARK: 面板

    func testRenderPanelResults() async throws {
        try await eachLang { lang, dark in
            let h = world()
            @MainActor func shot(_ name: String, _ v: some View) throws { try RenderHarness.onDesktop(v, dark: dark, lang: lang, name: name, pad: 12) }
            // 「耳机」
            try shot("10-面板-耳机", panel(L("耳机"), providers: h.registry))
            // 「深色」：待授权（回车才请求）与被拒后灰显
            try shot("11-面板-深色-待授权", panel(L("深色"), providers: h.registry))
            h.permissions.refresh([.automation]) { _, _ in }
            h.backend.status[.automation] = .denied
            h.permissions.refresh([.automation]) { _, _ in }
            await h.settle()
            try shot("11b-面板-深色-灰显", panel(L("深色"), providers: h.registry))
            // 「测速」：待开始、进行中、完成
            try shot("12-面板-测速-待开始", panel(L("测速"), providers: h.registry))
            h.commands.run(commandID: "system.speedtest", via: .home)
            h.clock.advance(14)
            try shot("12b-面板-测速-进行中", panel(L("测速"), providers: h.registry))
            h.fake.speedCompletion?(Data(#"{"dl_throughput": 312500000, "ul_throughput": 41200000}"#.utf8)); await h.settle()
            try shot("12c-面板-测速-完成", panel(L("测速"), providers: h.registry))
            // 「连 AirPods」没授权时
            try shot("13-面板-连蓝牙-待允许", panel(L("连 ") + "Sample", providers: h.registry))
        }
    }

    func testRenderReadoutRowsAndTodayLine() async throws {
        try await eachLang { lang, dark in
            let h = world()
            @MainActor func shot(_ name: String, _ v: some View) throws { try RenderHarness.onDesktop(v, dark: dark, lang: lang, name: name, pad: 12) }
            h.module.settings.worldClocks = ["America/New_York", "Europe/London"]
            h.module.settings.birthYear = 1990
            h.fake.net = NetCounters(rx: 0, tx: 0); h.module.hub.sample(now: now, kinds: [.net, .cpu, .memory])
            h.fake.net = NetCounters(rx: 2_516_582, tx: 174_080); h.fake.cpu = CPUTicks(busy: 230, total: 1000)
            h.module.hub.sample(now: now.addingTimeInterval(2), kinds: [.net, .cpu, .memory])
            let t = now
            func row(_ r: Readout, _ sym: String) -> ProviderRow { ProviderRow(title: r.value, detail: r.title, symbol: sym, score: 970, copyPlain: r.value) }
            try shot("20-读数-网速", panel(L("网速"), providers: rowsRegistry([row(h.module.hub.netReadout(now: t), "arrow.up.arrow.down")])))
            try shot("21-读数-CPU", panel("cpu", providers: rowsRegistry([row(h.module.hub.cpuReadout(now: t), "cpu")])))
            try shot("22-读数-内存", panel(L("内存"), providers: rowsRegistry([row(h.module.hub.memoryReadout(now: t), "memorychip")])))
            let progress = h.module.progressReadouts(now: t).map { row($0, "hourglass") }
            XCTAssertEqual(progress.count, 4)
            try shot("23-读数-年进度", panel(L("年进度"), providers: rowsRegistry(progress)))
            let day = row(h.module.dayNameReadout(now: t)!, "calendar")
            try shot("24-读数-节气", panel(L("节气"), providers: rowsRegistry([day])))
            try shot("25-读数-世界时钟", panel(L("世界时钟"), providers: rowsRegistry([row(h.module.worldClockReadout(now: t)!, "clock")])))
            // 「今天」一行：倒数日 + 今天的日子 + 时间进度（三段）
            let countdown = Readout(id: "countdown", title: L("倒数日"), value: lang == "zh-Hans" ? "示例假期还有 12 天" : "Sample holiday in 12 days", updatedAt: t, today: .countdown)
            var line = TodayLine.make([countdown] + h.readouts.readouts(now: t), paused: false, hasWater: false, showHomeLine: true)
            line?.hasHealth = false; line?.fallbackCommand = ScheduleModule.fallbackCommand(for: [.countdown, .dayName, .timeProgress])
            XCTAssertEqual(line?.text.components(separatedBy: TodayLine.separator).count, 3)
            try shot("30-今天一行-含时间进度", panel("", providers: PanelProviderRegistry(), line: line))
            // 平常的一天：只有时间进度
            var plain = TodayLine.make(h.module.progressReadouts(now: ISO8601DateFormatter().date(from: "2026-10-30T10:30:00+08:00")!), paused: false, hasWater: false, showHomeLine: true)
            plain?.hasHealth = false; plain?.fallbackCommand = ScheduleModule.fallbackCommand(for: [.timeProgress])
            try shot("31-今天一行-平常的一天", panel("", providers: PanelProviderRegistry(), line: plain))
        }
    }

    // MARK: 设置

    func testRenderSettings() async throws {
        let auth = FakeAuthBackend(); auth.status[.automation] = .denied
        let saved = (OptionalPermissions.shared.backend)
        OptionalPermissions.shared.backend = auth
        OptionalPermissions.shared.refresh([.automation]) { _, _ in }
        for _ in 0..<8 { await Task.yield() }
        defer { OptionalPermissions.shared.backend = saved }
        try await eachLang { lang, dark in
            let s = SystemSettings.shared
            s.setOn(.lock, false); s.setOn(.screensaver, true)
            s.setInMenu("net", true); s.setInMenu("cpu", false); s.worldClocks = ["America/New_York", "Asia/Tokyo"]
            s.barEnabled = true; s.barSelection = "net"; s.birthYear = 1990; s.todayProgress = .year
            func page<V: View>(_ v: V, h: CGFloat) -> some View {
                SettingsScroll(title: L("小工具"), subtitle: L("在面板里打一句话就能算、能做。")) { v }
                    .environment(\.zapthenTryPanel, { _ in })
                    .frame(width: 594, height: h).background(ZapthenStyle.pageBackground).tint(ZapthenStyle.controlTint)
            }
            try RenderHarness.capture(page(SystemSwitchGroups(expanded: [.micMute]), h: 880), dark: dark, lang: lang, name: "40-设置-系统开关")
            try RenderHarness.capture(page(SystemReadoutGroups(), h: 560), dark: dark, lang: lang, name: "41-设置-读数与菜单栏读数")
            try RenderHarness.capture(page(TimeProgressGroups(), h: 460), dark: dark, lang: lang, name: "42-设置-时间进度")
        }
    }
}
