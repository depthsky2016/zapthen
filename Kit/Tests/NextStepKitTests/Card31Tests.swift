import XCTest
import SwiftUI
@testable import NextStepKit
@testable import ItemsCore

/// 0.31.0（卡 31）：提醒中心、稍后提醒我的解析与分工、面板口令、首页一行、快捷键注册、遥测白名单、存储。纯逻辑，临时目录，不碰系统通知。
@MainActor
final class Card31Tests: XCTestCase {
    private let cal = Card31EngineTests.cal
    private func d(_ h: Int, _ m: Int = 0, day: Int = 30) -> Date { cal.date(from: DateComponents(year: 2026, month: 10, day: day, hour: h, minute: m))! }
    private func at(_ h: Int, _ m: Int = 0, _ s: Int = 0, day: Int = 0) -> TimeInterval { Card31EngineTests.at(h, m, s, day: day) }

    private func tempStore() -> HealthStore {
        HealthStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("card31-\(UUID().uuidString)", isDirectory: true))
    }

    /// 假时钟 + 假空闲 + 假通知出口的提醒中心
    @MainActor private final class Rig {
        let center: ReminderCenter
        var clock: Date
        var idle: TimeInterval = 0
        var delivered: [ReminderNotice] = []
        var events: [TelemetryEvent] = []
        var healthLoaded = true, timerLoaded = true
        init(store: HealthStore, start: Date, cal: Calendar, healthLoaded: Bool = true, timerLoaded: Bool = true) {
            clock = start
            center = ReminderCenter(store: store, now: { start }, calendar: cal)
            self.healthLoaded = healthLoaded; self.timerLoaded = timerLoaded
            center.now = { [unowned self] in self.clock }
            center.idle = { [unowned self] in self.idle }
            center.isHealthLoaded = { [unowned self] in self.healthLoaded }
            center.isTimerLoaded = { [unowned self] in self.timerLoaded }
            center.deliver = { [unowned self] in self.delivered.append($0) }
            center.track = { [unowned self] in self.events.append($0) }
            center.isWorkday = { _ in true }
            center.refresh()
        }
        /// 每 15 秒一格推到 end
        func run(to end: Date) { while clock < end { clock = clock.addingTimeInterval(15); center.tick() } }
    }

    // MARK: 分工：计时器 vs 稍后提醒我

    func testTimerVsLaterSplit() {
        let now = d(10)
        let later = { LaterReminderParser.parse($0, now: now, calendar: self.cal) }
        // 带事情内容 → 一次性提醒
        XCTAssertEqual(later("30分钟后提醒我关火"), LaterDraft(text: "关火", due: now.addingTimeInterval(1800)))
        XCTAssertEqual(later("30 分钟后提醒我关火")?.text, "关火")
        XCTAssertEqual(later("下午 3 点提醒我开会"), LaterDraft(text: "开会", due: d(15)))
        XCTAssertEqual(later("明天 9 点提醒我交报告"), LaterDraft(text: "交报告", due: d(9, day: 31)))
        XCTAssertEqual(later("半小时后叫我吃药")?.due, now.addingTimeInterval(1800))
        XCTAssertEqual(later("remind me in 30 minutes to turn off the stove"), LaterDraft(text: "turn off the stove", due: now.addingTimeInterval(1800)))
        XCTAssertEqual(later("remind me to call mom at 3pm")?.due, d(15))
        // 不带内容 → 仍是计时器，行为不变
        for q in ["5分钟后提醒我", "5分钟后提醒我一下", "倒计时 5 分钟", "倒计时5分钟", "计时 25 分钟", "番茄钟", "秒表"] {
            XCTAssertNil(later(q), q)
        }
        XCTAssertEqual(TimerParser.parse("5分钟后提醒我"), TimerSpec(kind: .countdown, seconds: 300))
        XCTAssertEqual(TimerParser.parse("倒计时 5 分钟"), TimerSpec(kind: .countdown, seconds: 300))
        // 认不出时间就不建，不猜
        XCTAssertNil(later("提醒我关火"))
        XCTAssertNil(later("明天提醒我交报告"), "只有日期没有时刻，不猜")
        XCTAssertNil(later("关火"))
        XCTAssertNil(later("remind me to call mom"))
    }

    func testPanelRoutesContentToLaterAndContentlessToTimer() {
        func rows(_ q: String, timer: Bool = true) -> [SearchRow] {
            var src = PanelSearchSources(now: d(10), toolContext: ToolContext(now: d(10), timeZone: cal.timeZone, language: "zh-Hans", enabled: timer ? [.timer] : []))
            src.calendar = cal
            return PanelSearch.run(query: q, sources: src)
        }
        let a = rows("30分钟后提醒我关火")
        XCTAssertTrue(a.contains { if case .laterCreate(let t, _) = $0.command { t == "关火" } else { false } })
        XCTAssertFalse(a.contains { if case .timerStart = $0.command { true } else { false } }, "带内容的不再是计时器")
        let b = rows("5分钟后提醒我")
        XCTAssertTrue(b.contains { if case .timerStart(let s) = $0.command { s.seconds == 300 } else { false } })
        XCTAssertFalse(b.contains { if case .laterCreate = $0.command { true } else { false } })
        XCTAssertFalse(rows("30分钟后提醒我关火", timer: false).contains { if case .laterCreate = $0.command { true } else { false } }, "计时器没加载：一次性提醒也不出现")
    }

    func testLaterListFoldsBeyondFiveRows() {
        var src = PanelSearchSources(now: d(10), toolContext: ToolContext(now: d(10), timeZone: cal.timeZone, language: "zh-Hans", enabled: [.timer]))
        src.calendar = cal
        XCTAssertEqual(PanelSearch.run(query: "提醒", sources: src).first?.title, L("现在没有待提醒的事"))
        src.laterPending = (0..<7).map { LaterReminder(id: "r\($0)", text: "事\($0)", due: d(11).addingTimeInterval(Double($0) * 60), created: d(10)) }
        let rows = PanelSearch.run(query: "提醒", sources: src).filter { $0.kind == .action }
        XCTAssertEqual(rows.count, 6, "最多 5 条 + 一行「还有 N 条」，不超过面板 6 行")
        XCTAssertEqual(rows.prefix(5).compactMap { if case .laterCancel(let id) = $0.command { id } else { nil } }, ["r0", "r1", "r2", "r3", "r4"])
        XCTAssertEqual(rows.last?.title, L("还有 %lld 条", 2))
    }

    // MARK: 一次性提醒：多条并存、重启照样到点、错过补一条

    func testLaterRemindersPersistAcrossRestartAndMissedIsBackfilled() {
        let store = tempStore()
        let a = Rig(store: store, start: d(15, 10), cal: cal)
        let r1 = a.center.createLater(text: "关火", due: d(15, 30))
        a.center.createLater(text: "开会", due: d(16))
        XCTAssertEqual(a.center.pending.map(\.text), ["关火", "开会"], "多条并存，按时间排")
        XCTAssertTrue(a.events.contains(.laterReminder(action: .created)))
        // 15:10 退出，15:45 重启
        let b = Rig(store: store, start: d(15, 45), cal: cal)
        XCTAssertEqual(b.center.pending.count, 2, "写入存储，重启后还在")
        b.center.tick()
        XCTAssertEqual(b.delivered.count, 1)
        XCTAssertEqual(b.delivered[0].body, L("错过了：%1$@（%2$@）", "关火", "15:30"), "补一条「错过了：关火（15:30）」")
        XCTAssertEqual(b.center.pending.map(\.text), ["开会"])
        XCTAssertTrue(b.events.contains(.laterReminder(action: .missed)))
        // 16:00 准点响，正文就是那件事，有「知道了 / 10 分钟后」
        b.run(to: d(16, 1))
        XCTAssertEqual(b.delivered.last?.body, "开会")
        XCTAssertEqual(b.delivered.last?.category, .later)
        XCTAssertEqual(ReminderNotice.buttons(.later).map(\.title), [L("知道了"), L("10 分钟后")])
        XCTAssertTrue(b.center.pending.isEmpty)
        _ = r1
    }

    func testLaterSnoozeAndCancelAndTimerPluginGate() {
        let rig = Rig(store: tempStore(), start: d(9), cal: cal)
        let r = rig.center.createLater(text: "交报告", due: d(9, 5))
        rig.center.cancelLater(id: r.id)
        XCTAssertTrue(rig.center.pending.isEmpty)
        XCTAssertTrue(rig.events.contains(.laterReminder(action: .cancelled)))
        rig.center.createLater(text: "取快递", due: d(9, 5))
        rig.timerLoaded = false
        rig.run(to: d(9, 10))
        XCTAssertTrue(rig.delivered.isEmpty, "计时器没加载：不到点也不补，数据留着")
        XCTAssertEqual(rig.center.pending.count, 1)
        rig.timerLoaded = true
        rig.center.tick()
        XCTAssertEqual(rig.delivered.count, 1)
        rig.center.handleResponse(category: .later, actionID: "snooze", info: ["text": "取快递"])
        XCTAssertEqual(rig.center.pending.first?.text, "取快递")
        XCTAssertEqual(rig.center.pending.first?.due, d(9, 10).addingTimeInterval(600), "「10 分钟后」重新排一条")
        XCTAssertEqual(rig.events.filter { $0 == .laterReminder(action: .created) }.count, 2, "稍后不重复记 created")
    }

    // MARK: 健康提醒：开关、通知、按钮记账

    func testWaterNudgeButtonsRecordCupAndGateByPlugin() {
        let rig = Rig(store: tempStore(), start: d(9), cal: cal)
        rig.healthLoaded = false
        rig.center.setRuleEnabled(.water, true)
        rig.run(to: d(11))
        XCTAssertTrue(rig.delivered.isEmpty, "没加载「健康提醒」：什么都不发")
        rig.healthLoaded = true
        rig.run(to: d(13))
        let water = rig.delivered.filter { $0.category == .water }
        XCTAssertGreaterThanOrEqual(water.count, 1)
        XCTAssertFalse(water[0].sound, "默认不出声")
        XCTAssertEqual(ReminderNotice.buttons(.water).map(\.title), [L("喝了"), L("10 分钟后"), L("今天不提醒")])
        XCTAssertEqual(ReminderNotice.buttons(.sit).map(\.title), [L("我起来了"), L("10 分钟后"), L("今天不提醒")])
        rig.center.handleResponse(category: .water, actionID: "done", info: water[0].info)
        XCTAssertEqual(rig.center.snapshot.cups, 1)
        XCTAssertTrue(rig.events.contains(.healthNudge(kind: .water, action: .done)))
        XCTAssertTrue(rig.events.contains(.healthRuleEnabled(kind: .water)))
        rig.center.recordCup()
        XCTAssertEqual(rig.center.snapshot.cups, 2)
    }

    func testSoftSoundIsOnlySettingValueAndMergedHasFourButtons() {
        let rig = Rig(store: tempStore(), start: d(9), cal: cal)
        XCTAssertFalse(rig.center.settings.softSound, "默认不出声")
        rig.center.modify { $0.softSound = true }
        XCTAssertTrue(ReminderCenter.notice(for: Nudge(id: "n", kinds: [.water], sitMinutes: 45, cups: 1, goal: 8, at: d(9)), settings: rig.center.settings).sound)
        XCTAssertEqual(ReminderNotice.buttons(.merged).map(\.id), ["done", "drank", "snooze", "skip"])
        XCTAssertEqual(ReminderNotice.buttons(.retune, retuneMinutes: 90).first?.title, L("改成每 %lld 分钟", 90))
    }

    func testRetunePromptDeliveredOnceAndAnswerPersists() {
        let rig = Rig(store: tempStore(), start: d(9), cal: cal)
        rig.center.setRuleEnabled(.water, true)
        rig.run(to: d(10, 1))
        for _ in 0..<3 {
            let n = rig.delivered.last { $0.category == .water }!
            rig.center.handleResponse(category: .water, actionID: "snooze", info: n.info)
            rig.run(to: rig.clock.addingTimeInterval(660))
        }
        let prompts = rig.delivered.filter { $0.category == .retune }
        XCTAssertEqual(prompts.count, 1, "连续 3 次「10 分钟后」后问一次，只问一次")
        XCTAssertEqual(prompts[0].info["minutes"], "90")
        XCTAssertEqual(prompts[0].title, L("要不要改成每 %lld 分钟？", 90))
        rig.center.handleResponse(category: .retune, actionID: "yes", info: prompts[0].info)
        XCTAssertEqual(rig.center.settings.water.intervalMinutes, 90)
    }

    func testStorePersistsSettingsDaysAndSurvivesCorruptFile() throws {
        let store = tempStore()
        let a = Rig(store: store, start: d(9), cal: cal)
        a.center.modify { $0.water.goal = 6; $0.quietEnabled = false }
        a.center.setRuleEnabled(.sit, true)
        a.center.recordCup()
        let b = Rig(store: store, start: d(9, 1), cal: cal)
        XCTAssertEqual(b.center.settings.water.goal, 6)
        XCTAssertFalse(b.center.settings.quietEnabled)
        XCTAssertTrue(b.center.settings.sit.enabled)
        XCTAssertEqual(b.center.snapshot.cups, 1)
        try Data("not json".utf8).write(to: store.url)
        XCTAssertEqual(store.load(), HealthFile(), "文件坏了：用默认，不崩")
    }

    func testClearHistoryKeepsSettingsAndPendingLater() {
        let rig = Rig(store: tempStore(), start: d(9), cal: cal)
        rig.center.setRuleEnabled(.water, true)
        rig.center.recordCup()
        rig.center.createLater(text: "关火", due: d(10))
        rig.center.clearHistory()
        XCTAssertEqual(rig.center.snapshot.cups, 0)
        XCTAssertTrue(rig.center.settings.water.enabled)
        XCTAssertEqual(rig.center.pending.count, 1)
    }

    func testPauseOneHourAndResumeAndTelemetryOncePerDay() {
        let rig = Rig(store: tempStore(), start: d(9), cal: cal)
        rig.center.setRuleEnabled(.water, true)
        rig.center.pauseOneHour(); rig.center.pauseOneHour()
        XCTAssertTrue(rig.center.isManuallyPaused)
        XCTAssertEqual(rig.events.filter { $0 == .healthPause(reason: .manual) }.count, 1, "每种原因每天最多记一次")
        XCTAssertEqual(rig.center.snapshot.pausedReason, .manual)
        rig.center.resume()
        XCTAssertFalse(rig.center.isManuallyPaused)
        XCTAssertNil(rig.center.snapshot.pausedReason)
    }

    func testHealthDataNeverGoesToCloudMirror() throws {
        let kit = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/NextStepKit")
        let sync = try FileManager.default.contentsOfDirectory(at: kit.appendingPathComponent("Sync"), includingPropertiesForKeys: nil)
        for f in sync where f.pathExtension == "swift" {
            let text = try String(contentsOf: f, encoding: .utf8)
            XCTAssertFalse(text.contains("health.json") || text.contains("HealthStore") || text.contains("ReminderCenter"), "\(f.lastPathComponent) 不能碰健康数据")
        }
        XCTAssertEqual(HealthStore.fileName, "health.json")
    }

    // MARK: 文案与首页一行

    func testHomeLineTexts() {
        var s = HealthSnapshot()
        s.waterEnabled = true; s.cups = 3; s.goal = 8; s.nextDue = d(14, 20)
        let now = d(13, 50)
        XCTAssertEqual(HealthText.line(s, paused: false, now: now, calendar: cal), L("今天 %1$lld / %2$lld 杯", 3, 8) + " · " + L("下一次 %@", "14:20"))
        s.cups = 8; s.waterFull = true; s.nextDue = nil
        XCTAssertEqual(HealthText.line(s, paused: false, now: now, calendar: cal), L("今天喝够了"))
        s.resumeAt = d(15, 10)
        XCTAssertEqual(HealthText.line(s, paused: true, now: now, calendar: cal), L("今天喝够了") + " · " + L("提醒已暂停到 %@", "15:10"))
        var sit = HealthSnapshot(); sit.sitEnabled = true; sit.sitRests = 4
        XCTAssertTrue(HealthText.line(sit, paused: false, now: now, calendar: cal).hasPrefix(L("今天休息 %lld 次", 4)))
        XCTAssertNil(HealthHomeLine.make(HealthSnapshot(), paused: false, showHomeLine: true, now: now, calendar: cal), "一条都没开：没有这一行")
        s.waterEnabled = true
        XCTAssertNil(HealthHomeLine.make(s, paused: false, showHomeLine: false, now: now, calendar: cal), "首页行可关")
    }

    func testHomeLineFitsSixLineBudgetAndHasNoDigit() {
        let now = d(10)
        var inputs = EntryInputs(pinned: [])
        inputs.healthLine = HealthHomeLine(text: "今天 3 / 8 杯 · 下一次 14:20", paused: false, hasWater: true)
        inputs.toolFavorites = []
        let base = EntryModel(inputs, now: now)
        let line = base.lines.first { $0.title.hasPrefix("今天 3") }
        XCTAssertNotNil(line)
        XCTAssertNil(line?.digit, "没有数字键，免得手滑记一杯")
        XCTAssertEqual(line?.primary.command, .healthCup)
        XCTAssertEqual(line?.actions.last?.command, .healthPause)
        // 塞满：4 条眼前 + 提示行 + 6 条常用 → 仍不超过 6 行
        var full = inputs
        full.clipboard = .init(text: "示例文字", changedAt: now)
        full.clipActions = [.copy]
        full.page = EntryPage(target: .web(url: "https://example.com", title: "示例"), source: .current, app: nil)
        full.recentNotes = (0..<3).map { ItemRecord(id: "n\($0)", kind: .note, text: "示例笔记\($0)", created: now.addingTimeInterval(-Double($0))) }
        full.banner = HomeBanner(kind: .news, featureID: "health-reminders", text: "示例", tryAction: .none)
        let m = EntryModel(full, now: now)
        XCTAssertLessThanOrEqual(m.lines.count, HomeLayout.lineLimit)
        XCTAssertTrue(m.lines.contains { $0.title.hasPrefix("今天 3") }, "健康一行排在「常用」最前，被挤掉的是最后的笔记 / 最近算过")
        var onlySit = inputs
        onlySit.healthLine = HealthHomeLine(text: "今天休息 2 次", paused: true, hasWater: false)
        let s = EntryModel(onlySit, now: now).lines.first { $0.title.hasPrefix("今天休息") }
        XCTAssertEqual(s?.primary.command, .healthResume, "只开了久坐：Enter 是暂停 / 恢复，不记杯")
    }

    // MARK: 面板口令

    func testPanelHealthCommandsOnlyWhenLoaded() {
        func run(_ q: String, loaded: Bool, paused: Bool = false) -> [SearchRow] {
            var src = PanelSearchSources(now: d(10), toolContext: ToolContext(now: d(10), timeZone: cal.timeZone, language: "zh-Hans", enabled: loaded ? [.health] : []))
            src.calendar = cal
            if loaded { var h = HealthSnapshot(); h.waterEnabled = true; h.cups = 3; h.goal = 8; h.nextDue = d(14, 20); src.health = h; src.healthPaused = paused }
            return PanelSearch.run(query: q, sources: src)
        }
        func has(_ rows: [SearchRow], _ c: SearchCommand) -> Bool { rows.contains { $0.command == c } }
        XCTAssertTrue(has(run("喝水", loaded: true), .healthCup))
        XCTAssertTrue(has(run("记一杯", loaded: true), .healthCup))
        XCTAssertFalse(has(run("喝水", loaded: false), .healthCup), "没加载：面板里不出现任何痕迹")
        XCTAssertFalse(run("喝水", loaded: false).contains { $0.kind == .action }, "没加载：面板里没有任何动作行（设置搜索里仍能搜到「健康提醒」去加载）")
        let today = run("今天喝水", loaded: true).first { $0.command == .notice(text: "health") }
        XCTAssertEqual(today?.title, L("今天 %1$lld / %2$lld 杯", 3, 8) + " · " + L("下一次 %@", "14:20"))
        XCTAssertTrue(has(run("暂停提醒 1 小时", loaded: true), .healthPause))
        XCTAssertTrue(has(run("暂停提醒", loaded: true), .healthPause))
        XCTAssertTrue(has(run("恢复提醒", loaded: true, paused: true), .healthResume))
        XCTAssertFalse(has(run("恢复提醒", loaded: true, paused: false), .healthResume))
    }

    // MARK: 注册表、分类、设置搜索、新功能清单、遥测

    func testPluginCategoryRegistryAndSettingsSearch() {
        XCTAssertEqual(ToolPlugin.health.category, .health)
        XCTAssertEqual(ToolCategory.health.title, L("健康"))
        XCTAssertFalse(ToolPlugin.developer.contains(.health))
        XCTAssertNil(ToolPlugin.health.tool)
        // 未加载：注册表里没有它的命令（因此也固定不了）
        let off = ShortcutRegistry.commands(ShortcutContext(plugins: [], pinned: [], panelEnabled: true, screenshotEnabled: false))
        XCTAssertFalse(off.contains { $0.id == ShortcutID.healthCup || $0.id == ShortcutID.healthPause })
        let on = ShortcutRegistry.commands(ShortcutContext(plugins: [.health], pinned: [], panelEnabled: true, screenshotEnabled: false))
        let cup = on.first { $0.id == ShortcutID.healthCup }, pause = on.first { $0.id == ShortcutID.healthPause }
        XCTAssertEqual(cup?.action, .healthCup); XCTAssertEqual(pause?.action, .healthPause)
        XCTAssertNil(cup?.defaultSpec, "默认不占键"); XCTAssertNil(pause?.defaultSpec)
        XCTAssertTrue(PinnedFeature.isPinnable(cup!), "登记到注册表，自动能固定到常驻快捷方式")
        XCTAssertEqual(PinnedFeature.symbol(for: ShortcutID.healthCup), cup?.symbol)
        XCTAssertEqual(PinnedFeature.name(cup!), L("记一杯水"))
        // 设置搜索
        let filter = ToolFilter(query: "喝水")
        XCTAssertTrue(filter.matches(ToolPlugin.health))
        XCTAssertTrue(ToolFilter(query: "久坐").matches(ToolPlugin.health))
        XCTAssertFalse(ToolFilter(query: "久坐").matches(ToolPlugin.fx))
        XCTAssertTrue(ZapthenSettingsIndex.items.contains { $0.title == L("夜间静默") && $0.focus == ToolPlugin.health.rawValue })
        XCTAssertTrue(ToolFilter(category: .health).apply(ToolPlugin.allCases) == [.health])
    }

    func testFeatureManifestHasTheTwoNewEntries() {
        let mine = FeatureManifest.all.filter { $0.version == "0.31.0" }
        XCTAssertEqual(Set(mine.map(\.id)), ["health-reminders", "later-reminder"])
        XCTAssertEqual(mine.first { $0.id == "health-reminders" }?.tryAction, .setting(.health, focus: ToolPlugin.health.rawValue), "试试 = 去设置那一组")
        XCTAssertEqual(mine.first { $0.id == "later-reminder" }?.tryAction, .panel(L("30 分钟后提醒我关火")), "试试 = 拉起面板并打好示例")
        XCTAssertTrue(FeatureManifest.markedIDs.contains(ToolPlugin.health.rawValue))
        XCTAssertEqual(FeatureUse.key(for: .healthRuleEnabled(kind: .water)), .health)
        XCTAssertEqual(FeatureUse.key(for: .laterReminder(action: .created)), .laterReminder)
        XCTAssertNil(FeatureUse.key(for: .laterReminder(action: .fired)))
    }

    func testTelemetryWhitelistAndNoContent() {
        let events: [TelemetryEvent] = [.healthRuleEnabled(kind: .sit), .healthNudge(kind: .water, action: .skipToday), .healthPause(reason: .quietHours), .laterReminder(action: .missed)]
        XCTAssertEqual(events.map(\.name), ["health_rule_enabled", "health_nudge", "health_pause", "later_reminder"])
        for e in events { XCTAssertTrue(Set(e.properties.keys).isSubset(of: TelemetryEvent.allowedKeys[e.name]!), e.name) }
        XCTAssertEqual(TelemetryEvent.healthNudge(kind: .water, action: .skipToday).properties["action"] as? String, "skip_today")
        XCTAssertEqual(Set(TelemetryEvent.HealthNudgeAction.allCases.map(\.rawValue)), ["done", "snooze", "skip_today", "skip", "missed", "natural", "auto"])
        XCTAssertEqual(Set(TelemetryEvent.LaterReminderAction.allCases.map(\.rawValue)), ["created", "fired", "missed", "cancelled"])
        // 提醒内容、时间、间隔、杯数都不在任何一个事件里
        for e in events { for (_, v) in e.properties { XCTAssertFalse("\(v)".contains("关火")); XCTAssertNil(v as? Int) } }
    }
}
