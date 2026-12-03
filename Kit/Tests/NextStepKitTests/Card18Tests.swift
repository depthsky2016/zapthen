import XCTest
@testable import NextStepKit

/// 卡 18（0.18.0）第一段：设置重组的纯逻辑——旧键迁移、快捷键互查、搜索引擎、首启卡、动作可用性、系统日历草稿、稿纸有效数字
final class Card18Tests: XCTestCase {
    private func suite() -> UserDefaults { UserDefaults(suiteName: "zapthen.card18.\(UUID().uuidString)")! }

    // MARK: 旧 defaults 键全部读得到原值

    func testEveryOldDefaultsKeyStillReadsItsValue() {
        let d = suite()
        d.set(false, forKey: "barEnabled")
        d.set(["com.example.a"], forKey: "barExcludedApps")
        d.set(["com.example.b"], forKey: "barCopyFallbackApps")
        d.set(40, forKey: "hotkeyCode"); d.set(256, forKey: "hotkeyMods")
        d.set(true, forKey: "rightPress")
        d.set(0.4, forKey: "rightPressHold")
        d.set(true, forKey: "clipHistory")
        d.set(false, forKey: "linkClean")
        d.set(0, forKey: "clipHotkeyCode"); d.set(4096, forKey: "clipHotkeyMods")
        d.set(false, forKey: "panelHotkeyEnabled")
        d.set(11, forKey: "panelHotkeyCode"); d.set(2048, forKey: "panelHotkeyMods")
        d.set("markdown", forKey: "excerptFormat")
        d.set(Date().addingTimeInterval(600).timeIntervalSince1970, forKey: "barPausedUntil")
        let b = BarSettings(defaults: d)
        XCTAssertFalse(b.enabled)
        XCTAssertEqual(b.excluded, ["com.example.a"])
        XCTAssertEqual(b.copyFallbackApps, ["com.example.b"])
        XCTAssertEqual(b.hotkey, HotKeySpec(keyCode: 40, modifiers: 256))
        XCTAssertTrue(b.rightPressEnabled)
        XCTAssertEqual(b.rightPressHold, 0.4)
        XCTAssertTrue(b.clipHistoryEnabled)
        XCTAssertFalse(b.linkCleanEnabled)
        XCTAssertEqual(b.clipHotkey, HotKeySpec(keyCode: 0, modifiers: 4096))
        XCTAssertFalse(b.panelHotkeyEnabled)
        XCTAssertEqual(b.panelHotkey, HotKeySpec(keyCode: 11, modifiers: 2048))
        XCTAssertEqual(b.excerptFormat, .markdown)
        XCTAssertNotNil(b.pausedUntil)
        // 重组后的设置页用同一份数据起步：三个快捷键与开关沿用
        let set = b.hotkeySet
        XCTAssertEqual(set.call.keyCode, 40); XCTAssertEqual(set.clip.keyCode, 0); XCTAssertEqual(set.panel.keyCode, 11); XCTAssertFalse(set.panelEnabled)
        // 模型 / flomo 预演这几把键在重组后仍是同一个名字
        d.set("https://api.example.com/v1", forKey: "llmBaseURL"); d.set("m", forKey: "llmModel"); d.set(true, forKey: "flomoDry"); d.set("zh-Hans", forKey: "translateEngine")
        XCTAssertEqual(d.string(forKey: "llmBaseURL"), "https://api.example.com/v1")
        XCTAssertTrue(d.bool(forKey: "flomoDry"))
        XCTAssertEqual(TranslateEngine.defaultsKey, "translateEngine")
    }

    func testNewInstallDefaultsAreUnchanged() {
        let b = BarSettings(defaults: suite())
        XCTAssertTrue(b.enabled); XCTAssertFalse(b.rightPressEnabled); XCTAssertFalse(b.clipHistoryEnabled); XCTAssertTrue(b.panelHotkeyEnabled)
        XCTAssertFalse(b.snippetExpandEnabled, "缩写展开默认关")
        XCTAssertEqual(b.hotkey, .default); XCTAssertEqual(b.clipHotkey, .clipDefault); XCTAssertEqual(b.panelHotkey, .panelDefault)
    }

    // MARK: 三个快捷键互查

    func testHotkeyConflicts() {
        var s = HotkeySet()
        XCTAssertTrue(HotkeyName.allCases.allSatisfy { s.conflicts(of: $0).isEmpty })
        s.set(.panel, s.clip)
        XCTAssertEqual(s.conflicts(of: .panel), [.clip]); XCTAssertEqual(s.conflicts(of: .clip), [.panel]); XCTAssertTrue(s.conflicts(of: .call).isEmpty)
        s.panelEnabled = false
        XCTAssertTrue(s.conflicts(of: .clip).isEmpty, "随手面板关着时不参与冲突")
        s.set(.call, s.clip)
        XCTAssertEqual(s.conflicts(of: .call), [.clip])
        XCTAssertNotNil(s.note(for: .call)); XCTAssertNil(s.note(for: .panel))
    }

    func testSetHotkeyWritesTheRightKeys() {
        let d = suite(); let b = BarSettings(defaults: d)
        b.setHotkey(.clip, HotKeySpec(keyCode: 5, modifiers: 256)); b.setHotkey(.panel, HotKeySpec(keyCode: 6, modifiers: 256)); b.setHotkey(.call, HotKeySpec(keyCode: 7, modifiers: 256))
        XCTAssertEqual(d.integer(forKey: "clipHotkeyCode"), 5); XCTAssertEqual(d.integer(forKey: "panelHotkeyCode"), 6); XCTAssertEqual(d.integer(forKey: "hotkeyCode"), 7)
    }

    // MARK: 搜索用

    func testSearchEngineDefaultFollowsLanguageAndUserChoiceWins() {
        let d = suite()
        XCTAssertEqual(SearchEngine.current(d, language: "zh-Hans"), .bing)
        XCTAssertEqual(SearchEngine.current(d, language: "zh-Hant"), .bing)
        XCTAssertEqual(SearchEngine.current(d, language: "en"), .google)
        SearchEngine.set(.baidu, d)
        XCTAssertEqual(SearchEngine.current(d, language: "en"), .baidu)
        d.set("nonsense", forKey: SearchEngine.defaultsKey)
        XCTAssertEqual(SearchEngine.current(d, language: "ja"), .google)
    }

    func testSearchEngineURLs() {
        XCTAssertEqual(SearchEngine.google.url("a b+c")?.absoluteString, "https://www.google.com/search?q=a%20b%2Bc")
        XCTAssertEqual(SearchEngine.bing.url("x")?.host, "www.bing.com")
        XCTAssertEqual(SearchEngine.baidu.url("x")?.absoluteString, "https://www.baidu.com/s?wd=x")
        XCTAssertEqual(SearchEngine.duckduckgo.url("x")?.host, "duckduckgo.com")
        XCTAssertEqual(SearchEngine.kagi.url("x")?.host, "kagi.com")
    }

    func testKagiIsHiddenByDefaultAndGoogleActionIsCalledSearch() {
        XCTAssertTrue(ActionConfig.default.isHidden(.kagi))
        XCTAssertFalse(ActionConfig.default.isHidden(.google))
        XCTAssertEqual(ActionID.google.title, "搜索")
        XCTAssertTrue(BuiltinActionCards.presets.contains { $0.builtinAction == .kagi }, "Kagi 搜索在扩展库里有卡片")
        XCTAssertEqual(ActionID.todo.title, "记成待办")
    }

    // MARK: 首启卡

    func testOnboardingStateAndUpgradeMigration() {
        let fresh = suite()
        XCTAssertTrue(OnboardingState.shouldShow(fresh))
        XCTAssertEqual(OnboardingState.migrateIfNeeded(fresh), false)
        XCTAssertTrue(OnboardingState.shouldShow(fresh), "新装：迁移不动它")
        OnboardingState.finish(fresh)
        XCTAssertFalse(OnboardingState.shouldShow(fresh))
        OnboardingState.reset(fresh)
        XCTAssertTrue(OnboardingState.shouldShow(fresh), "defaults write onboardingDone -bool NO 放回来")
        let upgraded = suite()
        upgraded.set("0.17.0", forKey: Telemetry.lastVersionKey)
        XCTAssertEqual(OnboardingState.migrateIfNeeded(upgraded), true)
        XCTAssertFalse(OnboardingState.shouldShow(upgraded), "升级上来的老用户不弹开始卡")
        XCTAssertNil(OnboardingState.migrateIfNeeded(upgraded), "只判断一次")
        let touched = suite(); touched.set(true, forKey: "rightPress")
        XCTAssertEqual(OnboardingState.migrateIfNeeded(touched), true)
    }

    // MARK: 动作可用性

    func testAvailabilityFiltersUnreadyActionsAndExplainsWhy() {
        let a = ActionAvailability(dayOneInstalled: { false }, flomoConfigured: { false }, notesState: { .notConnected })
        XCTAssertEqual(a.reason(for: .dayOne), .appMissing("Day One"))
        XCTAssertEqual(a.reason(for: .flomo), .noWebhook)
        XCTAssertEqual(a.reason(for: .notes), .notesNotConnected)
        XCTAssertNil(a.reason(for: .calendar), "没装 Fantastical 也能写系统日历，所以随时可用")
        XCTAssertNil(a.reason(for: .todo)); XCTAssertNil(a.reason(for: .copy))
        XCTAssertEqual(a.filter([.copy, .flomo, .dayOne, .notes, .calendar, .ask]), [.copy, .calendar, .ask])
        let denied = ActionAvailability(dayOneInstalled: { true }, flomoConfigured: { true }, notesState: { .denied })
        XCTAssertEqual(denied.reason(for: .notes), .notesDenied)
        XCTAssertEqual(ActionAvailability.allReady.filter(ActionID.builtins), ActionID.builtins)
        XCTAssertTrue(UnreadyReason.noWebhook.text.hasPrefix("未就绪"))
    }

    @MainActor func testSettingsModelListsUnreadyActions() {
        let cfg = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-c18-\(UUID().uuidString)/actions.json")
        let model = ActionsSettingsModel(store: ActionConfigStore(url: cfg), defaults: suite(),
                                         availability: ActionAvailability(dayOneInstalled: { false }, flomoConfigured: { true }, notesState: { .connected }))
        XCTAssertEqual(Set(model.unready.keys), [.dayOne])
    }

    // MARK: 权限组

    @MainActor func testPermissionsNeededFollowsEnabledFeatures() {
        var cfg = ActionConfig.default
        XCTAssertEqual(PermissionsModel.needed(config: cfg, expandOn: false), [.accessibility, .reminders, .notes, .fullDisk])
        cfg.hidden += ["todo", "notes"]
        XCTAssertEqual(PermissionsModel.needed(config: cfg, expandOn: true), [.accessibility, .fullDisk, .inputMonitoring])
        let m = PermissionsModel(initial: [.accessibility: .granted, .reminders: .missing], autoRefresh: false)
        XCTAssertTrue(m.hasMissing(in: [.accessibility, .reminders])); XCTAssertFalse(m.hasMissing(in: [.accessibility]))
        XCTAssertEqual(m.status(.notes), .unknown)
    }

    @MainActor func testPermissionsRefreshUsesHookOffMainAndMergesStates() async {
        // 备忘录一项由 system 快照推出（不再单独问 status），所以快照里给「没连接」
        let hook = PermissionsHook(status: { $0 == .accessibility ? .granted : .missing }, open: { _ in }, system: { SystemSnapshot(notes: .notConnected) })
        let m = PermissionsModel(hook: hook, autoRefresh: false)
        m.refresh(items: [.accessibility, .notes])
        for _ in 0..<50 where m.status(.accessibility) == .unknown { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(m.status(.accessibility), .granted); XCTAssertEqual(m.status(.notes), .missing)
    }

    // MARK: 系统日历草稿

    func testCalendarDraftWithDateAndTime() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let now = cal.date(from: DateComponents(year: 2026, month: 10, day: 29, hour: 9))!
        let d = CalendarDraftBuilder.make(text: "明天下午 3:00 和王总开会", app: "微信", url: "https://example.com/a?utm_source=x", now: now, calendar: cal)
        XCTAssertTrue(d.dateRecognized); XCTAssertFalse(d.allDay)
        XCTAssertEqual(cal.dateComponents([.month, .day, .hour, .minute], from: d.start), DateComponents(month: 10, day: 30, hour: 15, minute: 0))
        XCTAssertEqual(d.end.timeIntervalSince(d.start), 3600)
        XCTAssertEqual(d.title, "明天下午 3:00 和王总开会")
        XCTAssertEqual(d.url, "https://example.com/a")
        XCTAssertTrue(d.notes?.contains("微信") == true)
    }

    func testCalendarDraftDateOnlyIsAllDayAndNoDateGoesToNextHour() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let now = cal.date(from: DateComponents(year: 2026, month: 10, day: 29, hour: 9, minute: 20))!
        let day = CalendarDraftBuilder.make(text: "周五团建", app: nil, url: nil, now: now, calendar: cal)
        XCTAssertTrue(day.dateRecognized); XCTAssertTrue(day.allDay); XCTAssertEqual(day.start, day.end)
        let none = CalendarDraftBuilder.make(text: "和老张吃饭", app: nil, url: nil, now: now, calendar: cal)
        XCTAssertFalse(none.dateRecognized); XCTAssertFalse(none.allDay)
        XCTAssertEqual(cal.dateComponents([.hour, .minute], from: none.start), DateComponents(hour: 10, minute: 0))
        XCTAssertNil(none.url)
    }

    // MARK: 稿纸单位换算最多 6 位有效数字

    func testUnitConversionKeepsSixSignificantDigits() {
        let (v, u) = try! XCTUnwrap(Units.convert("5 km 转 mi"))
        XCTAssertEqual(u, "mi"); XCTAssertEqual(Calculator.format(v), "3.10686")
        let (y, _) = try! XCTUnwrap(Units.convert("1 mi 转 m"))
        XCTAssertEqual(Calculator.format(y), "1609.34")
        let (z, _) = try! XCTUnwrap(Units.convert("1 inch 转 mm"))
        XCTAssertEqual(Calculator.format(z), "25.4")
        XCTAssertEqual(ScratchPad.evaluate("100 lb 转 kg").first?.result, "45.3592 kg")
        XCTAssertEqual(Calculator.roundSignificant(0, digits: 6), 0)
        XCTAssertEqual(Calculator.roundSignificant(123456789, digits: 6), 123457000)
    }

    // MARK: 遥测只放行固定取值

    func testNewTelemetryEventsAreClosedVocabularies() {
        XCTAssertEqual(TelemetryEvent.settingsPage(page: "我的页").properties["page"] as? String, "other")
        XCTAssertEqual(TelemetryEvent.settingsPage(page: "selection").properties["page"] as? String, "selection")
        XCTAssertEqual(TelemetryEvent.actionUnready(action: "custom:1234").properties["action"] as? String, "other")
        XCTAssertEqual(TelemetryEvent.actionUnready(action: "flomo").properties["action"] as? String, "flomo")
        XCTAssertEqual(Set(TelemetryEvent.snippetExpand(via: .fallback, result: .undone).properties.keys), ["via", "result"])
        XCTAssertEqual(TelemetryEvent.settingChange(field: .searchEngine, value: "书本").properties["value"] as? String, "other")
        XCTAssertEqual(TelemetryEvent.settingChange(field: .snippetExpand, value: "on").properties["value"] as? String, "on")
        XCTAssertEqual(SettingsRootView.Page.selection.rawValue, "selection")
        XCTAssertTrue(Set(SettingsRootView.Page.allCases.map(\.rawValue)).isSubset(of: SettingsPageName.allowed))
    }

    // MARK: 面板里搜得到设置项

    func testPanelSearchFindsZapthenSettings() {
        func rows(_ q: String) -> [SearchRow] { PanelSearch.run(query: q, sources: PanelSearchSources(apps: [], settings: [])) }
        func page(_ q: String) -> String? {
            for r in rows(q) { if case .zapthenSettings(let p, _) = r.command { return p } }
            return nil
        }
        XCTAssertEqual(page("剪贴板历史"), "clipboard")
        let hotkeyPages = Set(rows("快捷键").compactMap { r -> String? in if case .zapthenSettings(let p, _) = r.command { return p }; return nil })
        XCTAssertTrue(hotkeyPages.isSubset(of: ["selection", "panel", "clipboard", "notes", "shelf", "general", "shortcuts", "tools", "health"]) && hotkeyPages.count >= 2, "0.25.0：快捷键回到各自功能那一页，搜「快捷键」列出全部")
        XCTAssertEqual(page("缩写"), "notes")
        XCTAssertEqual(page("开机"), "general")
        XCTAssertEqual(page("search engine"), "selection")
        XCTAssertEqual(page("flomo"), "selection")
        XCTAssertNil(page("zzzz"))
        XCTAssertTrue(rows("zzzz").allSatisfy { $0.kind == .fallback })
        let hit = rows("缩写").first { $0.kind == .zapthenSettings }
        XCTAssertEqual(hit?.detail, "Zapthen 设置 · 笔记与片段")
        XCTAssertEqual(SettingsRootView.Page.clipboard.rawValue, "clipboard", "回车时 App 层按 rawValue 还原页")
    }
}
