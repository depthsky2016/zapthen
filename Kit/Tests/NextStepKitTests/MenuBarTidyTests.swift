import XCTest
import AppKit
@testable import NextStepKit

final class MenuBarTidyTests: XCTestCase {
    private let notch: ClosedRange<CGFloat> = 663.5...848.5

    func testNotchWidthFillsRoomRightOfNotch() {
        // 2026-11-07 实测：细线右边缘 1294，+54（500）收好、+74（520）« 消失
        let w = MenuBarTidyLayout.collapsedWidth(itemMaxX: 1294, screenMinX: 0, screenWidth: 1512, notch: notch, menuEndX: 365, osMajor: 27)
        XCTAssertEqual(w, 1294 - 848.5 + 40, accuracy: 0.01)
        XCTAssertLessThan(w, 1294 - 848.5 + 55)
    }

    func testFrontAppMenusDoNotMatterWithNotch() {
        let finder = MenuBarTidyLayout.collapsedWidth(itemMaxX: 1294, screenMinX: 0, screenWidth: 1512, notch: notch, menuEndX: 365, osMajor: 27)
        let edge = MenuBarTidyLayout.collapsedWidth(itemMaxX: 1294, screenMinX: 0, screenWidth: 1512, notch: notch, menuEndX: 586, osMajor: 27)
        XCTAssertEqual(finder, edge)
    }

    func testDividerNextToNotchStillGetsAWidthThatPushes() {
        let w = MenuBarTidyLayout.collapsedWidth(itemMaxX: 880, screenMinX: 0, screenWidth: 1512, notch: notch, menuEndX: nil, osMajor: 27)
        XCTAssertGreaterThanOrEqual(w, 120, "实测 90 ～ 300 都能把左边挤进 «")
    }

    func testDividerAlreadyInOverflowFallsBackToWholeRoom() {
        let w = MenuBarTidyLayout.collapsedWidth(itemMaxX: 300, screenMinX: 0, screenWidth: 1512, notch: notch, menuEndX: 365, osMajor: 27)
        XCTAssertEqual(w, 1512 - 848.5, accuracy: 0.01)
    }

    func testNoNotchUsesSpaceAfterMenus() {
        let w = MenuBarTidyLayout.collapsedWidth(itemMaxX: 2300, screenMinX: 0, screenWidth: 2560, notch: nil, menuEndX: 400, osMajor: 27)
        XCTAssertEqual(w, 2300 - 400 + 40, accuracy: 0.01)
    }

    func testUnreadableMenusFallBackToEstimate() {
        let w = MenuBarTidyLayout.collapsedWidth(itemMaxX: 2300, screenMinX: 0, screenWidth: 2560, notch: nil, menuEndX: nil, osMajor: 27)
        XCTAssertEqual(w, 2300 - 2560 * 0.35 + 40, accuracy: 0.01)
    }

    func testSecondScreenUsesItsOwnOrigin() {
        let w = MenuBarTidyLayout.collapsedWidth(itemMaxX: 3700, screenMinX: 1512, screenWidth: 2560, notch: nil, menuEndX: 1512 + 380, osMajor: 27)
        XCTAssertEqual(w, 3700 - (1512 + 380) + 40, accuracy: 0.01)
    }

    func testClassifyMatchesMeasuredStates() {
        // 2026-11-07 实测：300 细线可见 + « 在左边；420～485 细线不可见 + « 在；600 细线不可见、« 不见
        XCTAssertEqual(MenuBarTidyLayout.classify(overflowShown: true, dividerVisible: true), .tooNarrow)
        XCTAssertEqual(MenuBarTidyLayout.classify(overflowShown: true, dividerVisible: false), .good)
        XCTAssertEqual(MenuBarTidyLayout.classify(overflowShown: false, dividerVisible: false), .tooWide)
    }

    func testBisectFindsNarrowGoodBandFromAnyStart() {
        // 模拟实测窗口：446 ～ 500 刚好
        func fit(_ w: CGFloat) -> MenuBarTidyLayout.Fit { w <= 445 ? .tooNarrow : (w <= 500 ? .good : .tooWide) }
        for start: CGFloat in [663, 543, 413, 60, 120] {
            var w = start, lo: CGFloat = 60, hi: CGFloat = 663.5, steps = 0
            while fit(w) != .good, steps < 20, let next = MenuBarTidyLayout.bisect(width: w, fit: fit(w), lo: lo, hi: hi) {
                (w, lo, hi) = next; steps += 1
            }
            XCTAssertEqual(fit(w), .good, "从 \(start) 开始")
            XCTAssertLessThanOrEqual(steps, 12)
        }
    }

    func testBisectStopsOnGood() {
        XCTAssertNil(MenuBarTidyLayout.bisect(width: 480, fit: .good, lo: 60, hi: 663))
    }

    func testBisectWidensUpperWhenStillNarrowAtTop() {
        let step = MenuBarTidyLayout.bisect(width: 663, fit: .tooNarrow, lo: 60, hi: 663)
        XCTAssertNotNil(step)
        XCTAssertGreaterThan(step!.next, 663)
    }

    func testOlderSystemPushesOffScreen() {
        let w = MenuBarTidyLayout.collapsedWidth(itemMaxX: 1241, screenMinX: 0, screenWidth: 1512, notch: notch, menuEndX: 365, osMajor: 26)
        XCTAssertGreaterThan(w, 1512)
    }

    func testWidensInTwoSteps() {
        XCTAssertEqual(MenuBarTidyLayout.steps(target: 300), [60, 300])
        XCTAssertEqual(MenuBarTidyLayout.steps(target: 50), [50])
    }

    func testOwnItemsStayRightOfDivider() {
        for n in [MenuBarTidy.mainName, MenuBarTidy.timerName, MenuBarTidy.keepAwakeName, MenuBarTidy.readoutName] {
            XCTAssertLessThan(MenuBarTidy.defaultPosition(n), MenuBarTidy.defaultPosition(MenuBarTidy.dividerName), n)
        }
    }

    func testSeedKeepsPositionTheUserDragged() throws {
        let d = try XCTUnwrap(UserDefaults(suiteName: "MenuBarTidyTests.\(UUID().uuidString)"))
        MenuBarTidy.seedPosition(MenuBarTidy.dividerName, defaults: d)
        XCTAssertEqual(d.double(forKey: MenuBarTidy.positionKey(MenuBarTidy.dividerName)), 200)
        d.set(333.0, forKey: MenuBarTidy.positionKey(MenuBarTidy.dividerName))
        MenuBarTidy.seedPosition(MenuBarTidy.dividerName, defaults: d)
        XCTAssertEqual(d.double(forKey: MenuBarTidy.positionKey(MenuBarTidy.dividerName)), 333)
    }

    func testAutoSecondsDefaultAndOff() throws {
        let d = try XCTUnwrap(UserDefaults(suiteName: "MenuBarTidyTests.\(UUID().uuidString)"))
        XCTAssertEqual(MenuBarTidy.autoSeconds(defaults: d), 30)
        d.set(0, forKey: MenuBarTidy.autoSecondsKey)
        XCTAssertEqual(MenuBarTidy.autoSeconds(defaults: d), 0)
    }

    func testPluginIsOffByDefaultAndHasEntryAndSettings() throws {
        let d = try XCTUnwrap(UserDefaults(suiteName: "MenuBarTidyTests.\(UUID().uuidString)"))
        XCTAssertFalse(ToolPluginStore(defaults: d).isEnabled(.menuBarTidy))
        XCTAssertEqual(ToolLifecycle.entry(.menuBarTidy)?.commandID, MenuBarTidy.toggleCommandID)
        XCTAssertEqual(ToolPlugin.menuBarTidy.category, .resident)
        XCTAssertTrue(ToolPlugin.menuBarTidy.hasSettings)
    }

    /// 2026-11-10 无刘海屏实测（1800 宽，探针）：700 太窄、800～850 刚好、900 起细线被顶到右边且没有 «
    func testPushedRightMeansTooWide() {
        XCTAssertEqual(MenuBarTidyLayout.classify(overflowShown: false, dividerVisible: true, pushedRight: true), .tooWide)
        XCTAssertEqual(MenuBarTidyLayout.classify(overflowShown: false, dividerVisible: true, pushedRight: false), .tooNarrow)
        XCTAssertEqual(MenuBarTidyLayout.classify(overflowShown: true, dividerVisible: true, pushedRight: true), .tooNarrow)
        XCTAssertTrue(MenuBarTidyLayout.pushedRight(maxX: 1236, anchor: 1194))
        XCTAssertFalse(MenuBarTidyLayout.pushedRight(maxX: 1194, anchor: 1194))
        XCTAssertFalse(MenuBarTidyLayout.pushedRight(maxX: 1536, anchor: nil))
    }

    func testBisectRecoversFromStuckUpperBound() {
        // 卡死现场：宽度 1346，上界 1350。按实测模型（原位 1194，左端顶在 326，菜单尽头 403）应能收敛回刚好
        func fit(_ w: CGFloat) -> MenuBarTidyLayout.Fit {
            if w <= 791 { return .tooNarrow }
            return w <= 868 ? .good : .tooWide
        }
        var w: CGFloat = 1346, lo: CGFloat = 60, hi: CGFloat = 1350, steps = 0
        while fit(w) != .good, steps < 14, let next = MenuBarTidyLayout.bisect(width: w, fit: fit(w), lo: lo, hi: hi) {
            w = next.next; lo = next.lo; hi = next.hi; steps += 1
        }
        XCTAssertEqual(fit(w), .good)
        XCTAssertLessThanOrEqual(steps, 6)
    }

    /// 2026-11-10 探针（1800 宽）：单项上限 884；Air 1440 宽是 704
    func testItemCap() {
        XCTAssertEqual(MenuBarTidyLayout.itemCap(screenWidth: 1800), 884)
        XCTAssertEqual(MenuBarTidyLayout.itemCap(screenWidth: 1440), 704)
    }

    /// 2026-11-11 探针：落点 0 是进了隐藏区（数太大）；紧挨 = 左边缘在左项右端 6 点内
    func testLandingAndPositionSearch() {
        XCTAssertEqual(MenuBarTidyLayout.landing(leftMaxX: 1530, itemMinX: 1530), .adjacent)
        XCTAssertEqual(MenuBarTidyLayout.landing(leftMaxX: 1530, itemMinX: 0), .tooFarLeft)
        XCTAssertEqual(MenuBarTidyLayout.landing(leftMaxX: 1530, itemMinX: 1500), .tooFarLeft)
        XCTAssertEqual(MenuBarTidyLayout.landing(leftMaxX: 1530, itemMinX: 1567), .tooFarRight)
        // 实测形状：数 ≤ 201 落到微信右边，≥ 210 落到细线左边或隐藏区，中间某一段紧挨细线
        func land(_ v: Double) -> MenuBarTidyLayout.Landing { v <= 204.3 ? .tooFarRight : (v >= 206.1 ? .tooFarLeft : .adjacent) }
        var v = 200 - MenuBarTidy.helperStep, lo = v - MenuBarTidyLayout.positionSearchSpan, hi = v + MenuBarTidyLayout.positionSearchSpan, tries = 0
        while let step = MenuBarTidyLayout.nextPosition(value: v, landing: land(v), lo: lo, hi: hi), tries < 16 { v = step.next; lo = step.lo; hi = step.hi; tries += 1 }
        XCTAssertEqual(land(v), .adjacent)
        XCTAssertLessThanOrEqual(tries, 12)
        XCTAssertLessThan(MenuBarTidy.helperPosition(divider: 200, chevron: true), MenuBarTidy.helperPosition(divider: 200, chevron: false))
    }

    /// 旧版按种子试出来的名字和「记下的位置」（Air 上记成 206 / 212，比细线 200 还大，重建会落到细线左边）启动时清掉；细线和用户拖过的位置不动
    func testDropStaleStateKeepsDividerAndMain() throws {
        let d = try XCTUnwrap(UserDefaults(suiteName: "MenuBarTidyTests.\(UUID().uuidString)"))
        d.set(200.0, forKey: MenuBarTidy.positionKey(MenuBarTidy.dividerName))
        d.set(120.0, forKey: MenuBarTidy.positionKey(MenuBarTidy.mainName))
        d.set(206.0, forKey: MenuBarTidy.positionKey(MenuBarTidy.fillerName) + ".1")
        d.set(212.0, forKey: "menuBarTidySavedPosition zapthen.tidy.chevron.13")
        d.set("zapthen.tidy.filler.1", forKey: "menuBarTidyChevronName")
        d.set(1689.0, forKey: "menuBarTidyGoodBase")
        MenuBarTidy.dropStaleState(d)
        XCTAssertEqual(d.double(forKey: MenuBarTidy.positionKey(MenuBarTidy.dividerName)), 200)
        XCTAssertEqual(d.double(forKey: MenuBarTidy.positionKey(MenuBarTidy.mainName)), 120)
        XCTAssertNil(d.object(forKey: MenuBarTidy.positionKey(MenuBarTidy.fillerName) + ".1"))
        XCTAssertNil(d.object(forKey: "menuBarTidySavedPosition zapthen.tidy.chevron.13"))
        XCTAssertNil(d.object(forKey: "menuBarTidyChevronName"))
        XCTAssertNil(d.object(forKey: "menuBarTidyGoodBase"))
    }

    func testStealthStepByWhatTheSystemDid() {
        // 填充段放得下：系统 « 不在，自己的 « 留着
        XCTAssertEqual(MenuBarTidyLayout.stealthStep(overflowShown: false, fillerVisible: true, chevronShown: true), .keep)
        // 填充段也进了隐藏区：系统 « 紧贴图标，自己的收掉
        XCTAssertEqual(MenuBarTidyLayout.stealthStep(overflowShown: true, fillerVisible: false, chevronShown: true), .hideChevron)
        XCTAssertEqual(MenuBarTidyLayout.stealthStep(overflowShown: true, fillerVisible: false, chevronShown: false), .keep)
        // 收掉后系统 « 也没了：换回自己的
        XCTAssertEqual(MenuBarTidyLayout.stealthStep(overflowShown: false, fillerVisible: true, chevronShown: false), .showChevron)
        // 超宽屏 « 在空白左边：不动
        XCTAssertEqual(MenuBarTidyLayout.stealthStep(overflowShown: true, fillerVisible: true, chevronShown: true), .keep)
    }

    // MARK: 0.60.0 看门狗

    func testWatchdogHealsOnSecondStrikeThenGivesUp() {
        var w = MenuBarTidyWatchdog()
        let t = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(w.note(.lineVisible, at: t), .ignore, "第一次不对先再看一次")
        XCTAssertEqual(w.note(.lineVisible, at: t), .heal)
        XCTAssertEqual(w.note(.width, at: t), .ignore)
        XCTAssertEqual(w.note(.width, at: t), .heal)
        XCTAssertEqual(w.note(.lineVisible, at: t), .ignore)
        XCTAssertEqual(w.note(.lineVisible, at: t), .giveUp, "重收两次还不对就全放出，不再循环")
    }

    func testWatchdogModeMismatchHealsAtOnce() {
        var w = MenuBarTidyWatchdog()
        XCTAssertEqual(w.note(.mode, at: Date()), .heal)
    }

    func testWatchdogHealthyClearsStrikesAndForgetsOldHeals() {
        var w = MenuBarTidyWatchdog()
        let t = Date(timeIntervalSince1970: 1_000)
        _ = w.note(.lineVisible, at: t)
        w.healthy(at: t)
        XCTAssertEqual(w.note(.lineVisible, at: t), .ignore, "中间正常过一次，连续次数清零")
        XCTAssertEqual(w.note(.lineVisible, at: t), .heal)
        w.healthy(at: t.addingTimeInterval(60))
        XCTAssertEqual(w.heals, 1, "刚重收过，一分钟内还记着")
        w.healthy(at: t.addingTimeInterval(MenuBarTidyWatchdog.forgetAfter + 1))
        XCTAssertEqual(w.heals, 0)
    }

    func testWatchdogResetOnUserAction() {
        var w = MenuBarTidyWatchdog()
        for _ in 0..<4 { _ = w.note(.lineVisible, at: Date()) }
        w.reset()
        XCTAssertEqual(w, MenuBarTidyWatchdog())
    }

    @MainActor func testOptionalPermissionDoesNotLightTheSidebarDot() {
        let m = PermissionsModel(initial: [.accessibility: .granted, .reminders: .granted, .notes: .granted, .fullDisk: .missing], system: SystemSnapshot(), autoRefresh: false)
        XCTAssertFalse(m.hasMissing(), "完全磁盘访问可开可不开，不该让红点常亮")
        let n = PermissionsModel(initial: [.accessibility: .missing, .fullDisk: .missing], system: SystemSnapshot(), autoRefresh: false)
        XCTAssertTrue(n.hasMissing())
    }

    func testLogTailKeepsOnlyMenubarAndCaps() {
        let tail = LogTail()
        tail.add("panel", "x", error: false)
        for i in 0..<(LogTail.limit + 5) { tail.add("menubar", "行 \(i)", error: i == 0) }
        XCTAssertTrue(tail.recent("panel").isEmpty)
        XCTAssertEqual(tail.recent("menubar").count, LogTail.limit)
        XCTAssertTrue(tail.recent("menubar").last?.hasSuffix("行 \(LogTail.limit + 4)") == true)
    }

    // MARK: 0.63.0 名单制

    func testAllowListKeepsEverythingExceptHiddenApps() {
        let running = [
            MenuBarAllowList.RunningApp(bundleID: "com.a.app", appPath: "/Applications/A.app"),
            MenuBarAllowList.RunningApp(bundleID: "com.a.app.helper", appPath: "/Applications/A.app"),
            MenuBarAllowList.RunningApp(bundleID: "com.b.app", appPath: "/Applications/B.app"),
            MenuBarAllowList.RunningApp(bundleID: "com.b.app", appPath: "/Applications/B.app"),
            MenuBarAllowList.RunningApp(bundleID: "", appPath: "/usr/bin/x"),
        ]
        let allowed = MenuBarAllowList.allowed(running: running, hiddenPaths: ["/Applications/A.app"], own: "dev.local.zapthen")
        XCTAssertEqual(allowed, ["dev.local.zapthen", "com.b.app"], "藏起的 App 连同它的帮手进程都不放行；自己永远放行；不重复")
    }

    func testAllowListAlwaysContainsOwnEvenIfListedHidden() {
        let running = [MenuBarAllowList.RunningApp(bundleID: "dev.local.zapthen", appPath: "/Applications/Zapthen.app")]
        XCTAssertEqual(MenuBarAllowList.allowed(running: running, hiddenPaths: ["/Applications/Zapthen.app"], own: "dev.local.zapthen"), ["dev.local.zapthen"])
    }

    func testSystemItemsAllowedExceptHidden() {
        let numbers = MenuBarSystemItem.allowedNumbers(hidden: [.wifi, .bluetooth])
        XCTAssertFalse(numbers.contains(6)); XCTAssertFalse(numbers.contains(1))
        XCTAssertTrue(numbers.contains(2), "时钟"); XCTAssertTrue(numbers.contains(8), "控制中心"); XCTAssertTrue(numbers.contains(40), "以后新增的系统图标默认放行")
        XCTAssertEqual(MenuBarSystemItem(id: "system:wifi"), .wifi)
        XCTAssertNil(MenuBarSystemItem(id: "system:clock"), "时钟不在可藏的名单里")
    }

    @MainActor func testListModeSystemItemOnlyEditsTheList() {
        let suite = UserDefaults(suiteName: "zapthen.tidy.list.\(UUID().uuidString)")!
        let wifi = MenuBarIcon(id: MenuBarSystemItem.wifi.id, name: "Wi-Fi", x: 10), b = MenuBarIcon(id: "/Applications/B.app", name: "B", x: 20)
        let moverCalled = TidyMoverFlag()
        let state = MenuBarTidyState(defaults: suite, icons: MenuBarIconList(shown: [wifi, b]), reader: { ([], nil, true) },
                                     mover: { _, _ in moverCalled.set(); return .moved })
        suite.set(true, forKey: MenuBarTidyState.systemDefaultKey)
        var changes = 0
        state.useList { changes += 1 }
        state.move(id: wifi.id, toHidden: true)
        XCTAssertEqual(state.hiddenList.map(\.id), [wifi.id])
        XCTAssertEqual(state.icons.shown.map(\.id), [b.id])
        state.move(id: wifi.id, toHidden: false)
        XCTAssertTrue(state.hiddenList.isEmpty)
        XCTAssertEqual(changes, 2, "每次改分组都通知控制器重算名单")
        XCTAssertFalse(moverCalled.value, "Wi-Fi 这类系统图标挪不了，只改名单")
    }

    @MainActor func testListModeHidingAnAppOnlyEditsTheListToo() {
        let suite = UserDefaults(suiteName: "zapthen.tidy.list.\(UUID().uuidString)")!
        let a = MenuBarIcon(id: "/Applications/A.app", name: "A", x: 10)
        let moverCalled = TidyMoverFlag()
        let state = MenuBarTidyState(defaults: suite, icons: MenuBarIconList(shown: [a]), reader: { ([], nil, true) },
                                     mover: { _, _ in moverCalled.set(); return .moved })
        suite.set(true, forKey: MenuBarTidyState.systemDefaultKey)
        var changes = 0
        state.useList { changes += 1 }
        state.move(id: a.id, toHidden: true)
        XCTAssertEqual(state.hiddenList.map(\.id), [a.id])
        XCTAssertEqual(changes, 1)
        XCTAssertFalse(moverCalled.value, "模拟拖动在 macOS 27.2 上不起作用，名单制不再尝试")
    }

    @MainActor func testOwnIconCanBeHiddenInListModeOnly() {
        let suite = UserDefaults(suiteName: "zapthen.tidy.own.\(UUID().uuidString)")!
        suite.set(true, forKey: MenuBarTidyState.systemDefaultKey)
        let own = MenuBarIcon(id: MenuBarTidyState.ownPath, name: "Zapthen", x: 10)
        let state = MenuBarTidyState(defaults: suite, icons: MenuBarIconList(shown: [own]), reader: { ([], nil, true) }, mover: { _, _ in .moved })
        XCTAssertFalse(state.canMove(own), "旧做法里固定在细线右边")
        state.move(id: own.id, toHidden: true)
        XCTAssertFalse(state.hidesOwnIcon)
        var changes = 0
        state.useList { changes += 1 }
        XCTAssertTrue(state.canMove(own))
        state.move(id: own.id, toHidden: true)
        XCTAssertTrue(state.hidesOwnIcon)
        XCTAssertEqual(state.icons.hidden.map(\.id), [own.id])
        state.move(id: own.id, toHidden: false)
        XCTAssertFalse(state.hidesOwnIcon)
        XCTAssertEqual(state.icons.shown.map(\.id), [own.id])
        XCTAssertEqual(changes, 2)
    }

    func testMainPositionSurvivesQuitWhileHidden() {
        let d = UserDefaults(suiteName: "zapthen.tidy.pos.\(UUID().uuidString)")!
        let key = MenuBarTidy.positionKey(MenuBarTidy.mainName)
        MenuBarTidy.restoreMainPosition(d)
        XCTAssertNil(d.object(forKey: key))
        d.set(333.0, forKey: MenuBarTidy.mainPositionKey)
        MenuBarTidy.restoreMainPosition(d)
        XCTAssertEqual(d.double(forKey: key), 333)
        d.set(50.0, forKey: key)
        MenuBarTidy.restoreMainPosition(d)
        XCTAssertEqual(d.double(forKey: key), 50, "系统还记着时以系统的为准")
    }

    @MainActor func testKeyboardRelabelMigratesToInputMenuOnce() {
        let suite = UserDefaults(suiteName: "zapthen.tidy.list.\(UUID().uuidString)")!
        let old = [MenuBarIcon(id: MenuBarSystemItem.keyboard.id, name: "输入法", x: 1)]
        suite.set(try! JSONEncoder().encode(old), forKey: MenuBarTidyState.rememberedKey)
        let state = MenuBarTidyState(defaults: suite, reader: { ([], nil, true) }, mover: { _, _ in .moved })
        suite.set(true, forKey: MenuBarTidyState.systemDefaultKey)
        state.useList {}
        XCTAssertEqual(state.hiddenList.map(\.id), [MenuBarSystemItem.inputMenu.id], "0.63.0 里拖进去的「输入法」换成真正的输入法菜单")
        XCTAssertEqual(MenuBarSystemItem.inputMenu.bundleID, "com.apple.TextInputMenuAgent")
        XCTAssertFalse(MenuBarSystemItem.allowedNumbers(hidden: [.inputMenu]).contains(1000))
        XCTAssertEqual(MenuBarSystemItem.allowedNumbers(hidden: [.inputMenu]).count, 64, "输入法按包名藏，不占系统编号")
    }

    @MainActor func testSystemItemsHiddenByDefaultOnceAndUserChoiceSticks() async throws {
        let suite = UserDefaults(suiteName: "zapthen.tidy.list.\(UUID().uuidString)")!
        let app = MenuBarIcon(id: "/Applications/A.app", name: "A", x: 1)
        suite.set(try! JSONEncoder().encode([app]), forKey: MenuBarTidyState.rememberedKey)
        let state = MenuBarTidyState(defaults: suite, reader: { ([], nil, true) }, mover: { _, _ in .moved })
        state.useList {}
        let ids = Set(state.hiddenList.map(\.id))
        XCTAssertTrue(ids.contains(app.id), "原来藏起的 App 还在")
        for item in MenuBarSystemItem.allCases { XCTAssertTrue(ids.contains(item.id), "\(item) 默认收起") }
        // 两组图标是异步读出来的，等它到了再拖
        for _ in 0..<50 where state.icons.hidden.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        state.move(id: MenuBarSystemItem.battery.id, toHidden: false)
        let again = MenuBarTidyState(defaults: suite, reader: { ([], nil, true) }, mover: { _, _ in .moved })
        again.useList {}
        XCTAssertFalse(again.hiddenList.contains { $0.id == MenuBarSystemItem.battery.id }, "用户拖出去的不再放回")
        XCTAssertEqual(MenuBarSystemItem.spotlight.bundleID, "com.apple.Spotlight")
        XCTAssertEqual(MenuBarSystemItem.legacyExtras.bundleID, "com.apple.systemuiserver")
        XCTAssertLessThan(MenuBarTidy.togglePosition, MenuBarTidy.defaultPosition(MenuBarTidy.mainName), "« 比别的图标都靠右")
    }

    func testAllowListDropsHiddenBundleIDs() {
        let running = [MenuBarAllowList.RunningApp(bundleID: "com.apple.TextInputMenuAgent", appPath: "/System/Library/CoreServices/TextInputMenuAgent.app"),
                       MenuBarAllowList.RunningApp(bundleID: "com.b.app", appPath: "/Applications/B.app")]
        XCTAssertEqual(MenuBarAllowList.allowed(running: running, hiddenPaths: [], hiddenBundleIDs: ["com.apple.TextInputMenuAgent"], own: "z"), ["z", "com.b.app"])
    }
}

private final class TidyMoverFlag: @unchecked Sendable {
    private let lock = NSLock(); private var flag = false
    func set() { lock.lock(); flag = true; lock.unlock() }
    var value: Bool { lock.lock(); defer { lock.unlock() }; return flag }
}
