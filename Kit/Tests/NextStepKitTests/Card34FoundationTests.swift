import XCTest
import AppKit
@testable import NextStepKit

/// 0.34.0 卡 34：B2 菜单分节、B3 读数 / 「今天」一行 / 主图标圆点、B4 命令表的单测。
@MainActor
final class Card34FoundationTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Shanghai")!; return c
    }()
    private func at(_ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: h, minute: m))! }

    private func section(_ id: String, _ slot: MenuSlot, order: Int = 0, plugin: ToolPlugin? = nil, max: Int = 3, visible: Bool = true, n: Int = 2,
                         counter: (() -> Void)? = nil) -> MenuSection {
        MenuSection(id: id, slot: slot, order: order, plugin: plugin, maxLines: max, isVisible: { visible }, lines: {
            counter?()
            return (0..<n).map { MenuLine.info("\(id)-\($0)") }
        })
    }

    // MARK: B2 菜单分节

    func testSectionOrderIsFixedBySlotNotByRegistration() {
        let r = MenuSectionRegistry(plugins: { [] })
        r.register(section("sys", .system)); r.register(section("health", .health)); r.register(section("price", .readout, order: 1)); r.register(section("meeting", .readout, order: 0))
        XCTAssertEqual(r.registeredIDs, ["meeting", "price", "health", "sys"], "读数节 → 健康节 → 系统开关节；同一位置按 order")
        XCTAssertEqual(r.resolve().map(\.id), ["meeting", "price", "health", "sys"])
        XCTAssertEqual(MenuSlot.allCases.sorted(), [.readout, .health, .system])
    }

    func testLineCapsPerSectionAndTotalBudget() {
        let r = MenuSectionRegistry(plugins: { [] })
        r.register(section("a", .readout, max: 5, n: 9)); r.register(section("b", .health, max: 9, n: 9)); r.register(section("c", .system, max: 5, n: 9))
        let out = r.resolve()
        XCTAssertEqual(out[0].lines.count, 5, "价格这种最多 5 行")
        XCTAssertEqual(out[1].lines.count, 5, "再大的上限也夹到 5")
        XCTAssertEqual(out.map(\.lines.count).reduce(0, +), MenuSectionRegistry.totalLineBudget, "新增行合计 ≤ 12")
        XCTAssertEqual(MenuSectionRegistry.totalLineBudget, 12)
        let d = MenuSectionRegistry(plugins: { [] }); d.register(section("x", .health, n: 9))
        XCTAssertEqual(d.resolve()[0].lines.count, MenuSectionRegistry.defaultMaxLines, "默认每节 3 行")
    }

    func testUnloadedPluginSectionDoesNotAppearAndIsNotEvenAsked() {
        var asked = 0
        var loaded: Set<ToolPlugin> = []
        let r = MenuSectionRegistry(plugins: { loaded })
        r.register(section("health", .health, plugin: .health, counter: { asked += 1 }))
        XCTAssertTrue(r.resolve().isEmpty, "没加载的插件整节不出现")
        XCTAssertEqual(asked, 0, "没加载连行都不去取")
        loaded = [.health]
        XCTAssertEqual(r.resolve().map(\.id), ["health"])
        r.register(section("hidden", .readout, visible: false)); r.register(section("empty", .system, n: 0))
        XCTAssertEqual(r.resolve().map(\.id), ["health"], "不可见、没有行的节不出现")
    }

    func testHostInsertsAfterAnchorAndRefreshesWithoutLeftovers() throws {
        let r = MenuSectionRegistry(plugins: { [] })
        var showHealth = true
        r.register(MenuSection(id: "h", slot: .health, isVisible: { showHealth }, lines: { [.info("状态"), MenuLine(title: "动作") { }] }))
        let host = MenuSectionHost(registry: r)
        let menu = NSMenu(); menu.autoenablesItems = false
        let top = NSMenuItem(title: "上", action: nil, keyEquivalent: ""), anchor = NSMenuItem.separator(), bottom = NSMenuItem(title: "下", action: nil, keyEquivalent: "")
        for i in [top, anchor, bottom] { menu.addItem(i) }
        host.refresh(in: menu, after: anchor)
        XCTAssertEqual(menu.items.map(\.title), ["上", "", "", "状态", "动作", "下"], "锚点之后：分隔线 + 行；原有菜单项位置不变")
        XCTAssertFalse(menu.items[3].isEnabled, "info 行是灰的、点不了")
        XCTAssertTrue(menu.items[4].isEnabled)
        host.refresh(in: menu, after: anchor); host.refresh(in: menu, after: anchor)
        XCTAssertEqual(menu.items.count, 6, "反复展开不累积")
        showHealth = false
        host.refresh(in: menu, after: anchor)
        XCTAssertEqual(menu.items.map(\.title), ["上", "", "下"], "条件不满足：整节撤走")
    }

    func testMenuActionLineRunsItsClosure() throws {
        var ran = 0
        let r = MenuSectionRegistry(plugins: { [] })
        r.register(MenuSection(id: "h", slot: .health, lines: { [MenuLine(title: "go") { ran += 1 }] }))
        let menu = NSMenu(); let anchor = NSMenuItem.separator(); menu.addItem(anchor)
        MenuSectionHost(registry: r).refresh(in: menu, after: anchor)
        let item = try XCTUnwrap(menu.items.last)
        _ = item.target?.perform(item.action, with: item)
        XCTAssertEqual(ran, 1)
    }

    func testReservedSlotsAreEmptyThisCard() {
        let r = MenuSectionRegistry(plugins: { [.health] })
        r.register(HealthMenuSection.make(state: { .init(snapshot: HealthSnapshot(), manuallyPaused: false, now: self.at(10), calendar: self.cal) }, openSettings: {}))
        r.register(CommandTable().menuSection(plugins: { [] }))
        XCTAssertTrue(r.resolve().isEmpty, "一条都没开：没有任何一节；读数、系统开关两个空位本卡没有内容")
        XCTAssertEqual(r.registeredIDs, ["health", "commands"])
    }

    func testHealthSectionLinesAndCommandPath() {
        let table = CommandTable()
        var seen: [(String, CommandVia)] = []
        table.handle(["healthPause", "healthResume"]) { call in seen.append((call.action.kind, call.via)) }
        var snap = HealthSnapshot(); snap.waterEnabled = true; snap.cups = 3; snap.goal = 8; snap.nextDue = at(14, 20)
        let normal = HealthMenuSection.lines(.init(snapshot: snap, manuallyPaused: false, now: at(10), calendar: cal), commands: table, openSettings: {})
        XCTAssertEqual(normal.map(\.title), ["今天 3 / 8 杯 · 下一次 14:20", "暂停提醒 1 小时", "健康提醒设置…"])
        XCTAssertEqual(normal.map(\.role), [.info, .action, .action])
        normal[1].run?()
        let paused = HealthMenuSection.lines(.init(snapshot: snap, manuallyPaused: true, now: at(10), calendar: cal), commands: table, openSettings: {})
        XCTAssertEqual(paused[1].title, "恢复提醒")
        paused[1].run?()
        XCTAssertEqual(seen.map(\.0), ["healthPause", "healthResume"])
        XCTAssertEqual(Set(seen.map(\.1)), [.menu])
    }

    // MARK: B3 读数

    func testReadoutProjections() {
        var r = Readout(id: "x", title: "标题", value: "值", updatedAt: at(10), staleAfter: 60)
        XCTAssertEqual(r.menuText, "值"); XCTAssertEqual(r.searchTitle, "值"); XCTAssertEqual(r.barText, "值"); XCTAssertEqual(r.todaySegment, "值")
        r.badge = "已暂停"
        XCTAssertEqual(r.menuText, "已暂停 · 值", "菜单行带标记，首页 / 搜索 / 菜单栏旁不带")
        XCTAssertEqual(r.searchTitle, "值")
        r.value = ""
        XCTAssertEqual(r.menuText, "已暂停"); XCTAssertNil(r.todaySegment)
        r.badge = nil
        XCTAssertEqual(r.menuText, "标题")
        XCTAssertFalse(r.isStale(at: at(10).addingTimeInterval(60)))
        XCTAssertTrue(r.isStale(at: at(10).addingTimeInterval(61)))
        XCTAssertFalse(Readout(id: "y", title: "", value: "", updatedAt: at(10)).isStale(at: at(23)), "没设过期就不过期")
    }

    func testOneReadoutFeedsAllFourPlaces() {
        var snap = HealthSnapshot(); snap.waterEnabled = true; snap.cups = 3; snap.goal = 8; snap.nextDue = at(14, 20)
        let line = HealthText.line(snap, paused: false, now: at(10), calendar: cal)
        let r = try! XCTUnwrap(ReadoutProviders.health(snap, paused: false, now: at(10), calendar: cal))
        XCTAssertEqual(r.menuText, line)                                                        // 菜单行
        XCTAssertEqual(r.searchTitle, line)                                                     // 搜索结果行
        XCTAssertEqual(r.barText, line)                                                         // 菜单栏旁
        XCTAssertEqual(HealthHomeLine.make(snap, paused: false, showHomeLine: true, now: at(10), calendar: cal)?.text, line)   // 首页「今天」一行
        XCTAssertNil(ReadoutProviders.health(HealthSnapshot(), paused: false, now: at(10), calendar: cal), "一条都没开：没有读数")
    }

    func testTimerAndKeepAwakeTextHaveOneSource() {
        let t0 = at(10)
        var s = TimerSession(spec: TimerSpec(kind: .countdown, seconds: 1500), now: t0)
        XCTAssertEqual(s.display(at: t0.addingTimeInterval(65)), ReadoutProviders.timerText(s, now: t0.addingTimeInterval(65)))
        XCTAssertEqual(s.display(at: t0.addingTimeInterval(65)), "23:55")
        XCTAssertEqual(ReadoutProviders.timer(s, now: t0.addingTimeInterval(65), finished: false).barText, "23:55")
        s.pause(at: t0.addingTimeInterval(65))
        XCTAssertEqual(ReadoutProviders.timer(s, now: t0.addingTimeInterval(65), finished: false).barText, "23:55 ⏸")
        XCTAssertEqual(ReadoutProviders.timer(s, now: t0, finished: true).barText, L("时间到"))
        let e = KeepAwakeEngine(assertion: Card34ParityTests.FakeAssertion())
        XCTAssertNil(ReadoutProviders.keepAwake(e.state, now: t0))
        _ = e.start(.hours2, now: t0)
        XCTAssertEqual(e.display(now: t0), ReadoutProviders.keepAwake(e.state, now: t0)?.barText)
        XCTAssertEqual(e.display(now: t0.addingTimeInterval(30)), "1:59:30")
        _ = e.start(.indefinite, now: t0)
        XCTAssertEqual(ReadoutProviders.keepAwake(e.state, now: t0)?.barText, "∞")
    }

    func testReadoutCenterRespectsPlugins() {
        var loaded: Set<ToolPlugin> = []
        var asked = 0
        let c = ReadoutCenter(plugins: { loaded })
        c.register(ReadoutProvider(id: "h", plugin: .health) { now in asked += 1; return [Readout(id: "h", title: "h", value: "v", updatedAt: now)] })
        XCTAssertTrue(c.readouts(now: at(10)).isEmpty); XCTAssertEqual(asked, 0)
        loaded = [.health]
        XCTAssertEqual(c.readouts(now: at(10)).map(\.id), ["h"])
    }

    // MARK: 「今天」一行

    func testTodayLineOrderAndLimit() {
        func r(_ id: String, _ slot: Readout.TodaySlot?, _ v: String) -> Readout { Readout(id: id, title: id, value: v, updatedAt: at(10), today: slot) }
        let all = [r("count", .countdown, "元旦还有 62 天"), r("health", .health, "今天 3 / 8 杯"), r("meet", .nextMeeting, "11:00 产品评审"), r("other", nil, "不进今天")]
        let line = TodayLine.make(all, paused: false, hasWater: true, showHomeLine: true)
        XCTAssertEqual(line?.text, ["11:00 产品评审", "今天 3 / 8 杯", "元旦还有 62 天"].joined(separator: TodayLine.separator), "下一场会 → 健康进度 → 倒数日")
        XCTAssertEqual(TodayLine.maxSegments, 3)
        let many = (0..<6).map { r("m\($0)", .health, "段\($0)") }
        XCTAssertEqual(TodayLine.make(many, paused: false, hasWater: false, showHomeLine: true)?.text.components(separatedBy: TodayLine.separator).count, 3, "最多 3 段")
        XCTAssertNil(TodayLine.make(all, paused: false, hasWater: true, showHomeLine: false), "开关关着：没有这一行")
        XCTAssertNil(TodayLine.make([r("o", nil, "x")], paused: false, hasWater: true, showHomeLine: true))
    }

    func testTodayLineWithOnlyHealthIsIdenticalToHealthLine() {
        var snap = HealthSnapshot(); snap.sitEnabled = true; snap.sitRests = 2; snap.nextDue = at(11, 5); snap.resumeAt = at(15, 10)
        for paused in [false, true] {
            let line = HealthHomeLine.make(snap, paused: paused, showHomeLine: true, now: at(10), calendar: cal)
            XCTAssertEqual(line?.text, HealthText.line(snap, paused: paused, now: at(10), calendar: cal), "只有健康一段：一字不差")
            XCTAssertEqual(line?.paused, paused); XCTAssertEqual(line?.hasWater, false)
        }
    }

    // MARK: 主图标圆点

    func testStatusDotPriority() {
        let c = StatusDotCenter()
        XCTAssertNil(c.top(), "本卡没有任何来源：不新增可见行为")
        var due = false, muted = false
        c.register(.reminderDue) { due }
        c.register(.micMuted) { muted }
        XCTAssertNil(c.top())
        due = true
        XCTAssertEqual(c.top()?.kind, .reminderDue)
        muted = true
        XCTAssertEqual(c.top()?.kind, .micMuted, "麦克风已静音（红）优先于到点未处理的提醒")
        XCTAssertTrue(c.top()?.isRed == true)
        muted = false; due = false
        XCTAssertNil(c.top())
    }

    func testStatusDotIconLeavesBaseUntouchedWithoutDot() {
        let base = NSImage(systemSymbolName: "circle", accessibilityDescription: "x")
        XCTAssertTrue(StatusDotIcon.image(base, dot: nil) === base, "没有圆点：原图原样返回（模板图）")
        let withDot = StatusDotIcon.image(base, dot: StatusDot(kind: .reminderDue))
        XCTAssertFalse(withDot === base)
        XCTAssertEqual(withDot?.size, base?.size)
    }

    // MARK: B4 命令表

    private final class Counter { var calls: [(String, CommandVia)] = [] }

    func testOneRegistrationAppearsInFourPlacesAndRunsOneClosure() throws {
        let id = "test.card34.echo"
        let counter = Counter()
        CommandTable.shared.register(CommandSpec(id: id, title: { "回声" }, symbol: "waveform", plugin: nil, panelKeywords: ["Echo", "回声"], canPin: true, canBind: true, inMenu: true) { call in
            counter.calls.append((id, call.via))
        })
        defer { CommandTable.shared.unregister(id) }

        // ① 面板首页结果：口令整句匹配出一行，回车走命令表
        let entries = CommandTable.shared.panelEntries(plugins: [])
        XCTAssertTrue(entries.contains { $0.id == id })
        var src = PanelSearchSources(now: at(10)); src.commandEntries = entries
        let row = PanelSearch.run(query: "echo", sources: src).first { $0.command == .command(id: id) }
        XCTAssertEqual(row?.title, "回声")
        XCTAssertNil(PanelSearch.run(query: "ech", sources: src).first { $0.command == .command(id: id) }, "整句才出，不误触")
        // ② 常驻快捷方式格子：能固定、出现在「添加」页，也能从搜索结果行固定
        XCTAssertTrue(PinnedFeature.commands(ShortcutContext()).contains { $0.id == id })
        XCTAssertEqual(PinnedFeature.entry(for: try XCTUnwrap(PinnedFeature.command(id: id, ctx: ShortcutContext()))).value, id)
        XCTAssertEqual(PinnedFeature.candidate(for: try XCTUnwrap(row))?.value, id)
        XCTAssertEqual(PinnedFeature.symbol(for: id), "waveform")
        // ③ 快捷键：进注册表（设置里的录制器、总览、设置搜索）
        let cmd = try XCTUnwrap(ShortcutRegistry.commands(ShortcutContext()).first { $0.id == id })
        XCTAssertEqual(cmd.action, .command(id)); XCTAssertTrue(cmd.canBind)
        // ④ 菜单项
        XCTAssertTrue(CommandTable.shared.menuLines(plugins: []).contains { $0.title == "回声" })

        // 四处执行的是同一个闭包
        XCTAssertTrue(CommandTable.shared.run(commandID: id, via: .home))
        XCTAssertTrue(CommandTable.shared.run(cmd.action, via: .hotkey))
        XCTAssertTrue(CommandTable.shared.run(PinnedFeature.command(for: PinnedFeature.entry(for: cmd), ctx: ShortcutContext())!.action, via: .pinned))
        CommandTable.shared.menuLines(plugins: []).first { $0.title == "回声" }?.run?()
        XCTAssertEqual(counter.calls.map(\.1), [.home, .hotkey, .pinned, .menu])
        XCTAssertEqual(Set(counter.calls.map(\.0)), [id], "执行路径只有一个")
    }

    func testCanPinCanBindAndPluginFlagsAreHonored() {
        let t = CommandTable.shared
        t.register(CommandSpec(id: "test.card34.nopin", title: { "不能固定" }, symbol: "x", canPin: false, canBind: false) { _ in })
        t.register(CommandSpec(id: "test.card34.plugin", title: { "需要健康" }, symbol: "x", plugin: .health) { _ in })
        defer { t.unregister("test.card34.nopin"); t.unregister("test.card34.plugin") }
        XCTAssertFalse(PinnedFeature.commands(ShortcutContext()).contains { $0.id == "test.card34.nopin" })
        let cmds = ShortcutRegistry.commands(ShortcutContext())
        let nopin = cmds.first { $0.id == "test.card34.nopin" }
        XCTAssertNotNil(nopin)
        let board = ShortcutBoard(commands: cmds, store: ShortcutStore(defaults: UserDefaults(suiteName: "c34.\(UUID().uuidString)")!), panelEnabled: true, system: [])
        XCTAssertNil(board.spec("test.card34.nopin"))
        XCTAssertFalse(cmds.contains { $0.id == "test.card34.plugin" }, "没加载的插件：命令不出现")
        XCTAssertTrue(ShortcutRegistry.commands(ShortcutContext(plugins: [.health])).contains { $0.id == "test.card34.plugin" })
        XCTAssertFalse(t.panelEntries(plugins: []).contains { $0.id == "test.card34.plugin" })
    }

    func testMenuSectionOfCommandTableShowsInMenuCommandsInSystemSlot() {
        let t = CommandTable()
        t.register(CommandSpec(id: "a", title: { "甲" }, symbol: "x", inMenu: true) { _ in })
        t.register(CommandSpec(id: "b", title: { "乙" }, symbol: "x", inMenu: false) { _ in })
        let r = MenuSectionRegistry(plugins: { [] })
        r.register(t.menuSection(plugins: { [] }))
        let out = r.resolve()
        XCTAssertEqual(out.map(\.slot), [.system])
        XCTAssertEqual(out.first?.lines.map(\.title), ["甲"])
    }

    func testEveryActionKindHasOneHandlerInTheApp() throws {
        // 执行只有一条路径：ShortcutAction 的每一种（除 .command）都在 App 启动时登记了执行闭包
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sources = ["App/AppDelegate.swift", "Kit/Sources/NextStepKit/Foundation/MenuSections.swift"]
        var handled: [String] = []
        for f in sources {
            let text = try String(contentsOf: root.appendingPathComponent(f), encoding: .utf8)
            let rx = try NSRegularExpression(pattern: #"handle\(\[([^\]]*)\]"#)
            for m in rx.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)) {
                let inner = (text as NSString).substring(with: m.range(at: 1))
                handled += inner.split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"")) }
            }
        }
        let all: [ShortcutAction] = [.showPanel, .pasteList, .selectionActions, .screenshot, .recognizeClipboardImage, .newNote, .openNotes, .openSettings,
                                     .openToolsWindow(nil), .panelQuery(""), .timerStart, .timerStop, .keepAwakeToggle, .openPinned(""), .healthCup, .healthPause,
                                     .openShelf, .healthResume, .timerStartSpec(TimerSpec(kind: .pomodoro)), .timerControl(.stop), .keepAwakeStart(.hour1), .keepAwakeStop]
        XCTAssertEqual(Set(all.map(\.kind)).count, all.count, "每一种动作的 kind 不重复")
        for a in all { XCTAssertTrue(handled.contains(a.kind), "\(a.kind) 没有执行闭包") }
        XCTAssertEqual(handled.count, Set(handled).count, "同一种动作只有一个执行闭包")
    }
}
