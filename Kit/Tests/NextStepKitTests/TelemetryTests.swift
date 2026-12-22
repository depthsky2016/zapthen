import XCTest
@testable import NextStepKit

private final class CaptureSink: TelemetrySink {
    var events: [(String, [String: Any])] = []
    var flushed = 0
    func send(event: String, properties: [String: Any]) { events.append((event, properties)) }
    func flush() { flushed += 1 }
}

final class TelemetryTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        let name = "telemetry-test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    private var everyEvent: [TelemetryEvent] {
        [
            .appOpen(launch: .upgrade, prevVersion: "0.8.1", barEnabled: true, accessibility: true, ownModel: false, engine: "auto", loginItem: false),
            .appOpen(launch: .first, prevVersion: nil, barEnabled: true, accessibility: false, ownModel: true, engine: "system", loginItem: true),
            .activeDay(via: .heartbeat),
            .barShown(kind: .english, latencyMs: 130, actionCount: 5),
            .barMiss(reason: "blank"),
            .actionChosen(action: "translate", from: .bar, rank: 1, kind: .english),
            .actionResult(action: "notes", result: .fail, reason: .notConnected),
            .permission(kind: "accessibility", granted: true),
            .settingChange(field: .language, value: "ja"),
            .extensionAdded(id: "perplexity"),
            .updateCheck(result: .found, to: "0.9.0"),
            .updateCheck(result: .error, to: nil, reason: .network),
            .previousExit(kind: .signal, signal: "SIGSEGV"),
            .clipPanelShown(via: .longpress),
            .clipPasted(source: .snippet, rank: 5, result: .ok),
            .copyUnselectable(result: .noText),
            .settingChange(field: .clipHistory, value: "on"),
            .settingChange(field: .rightPress, value: "off"),
            .actionResult(action: "excerpt", result: .ok, reason: nil, provenance: .urlOnly),
            .settingChange(field: .excerptFormat, value: "markdown"),
            .clipTidy(kind: .formatSwitch, target: .markdown),
            .clipTidy(kind: .merged, segments: 3),
            .settingChange(field: .linkClean, value: "on"),
            .entryShown(via: .right, clip: true, page: .web, pinned: 2),
            .entryChosen(zone: .pinned, rank: 4),
            .rightPress(state: .autoDisabled, reason: .timeout),
            .panelSearch(inputLength: 4, kind: .settings, rank: 2, commandDigit: true),
            .panelAppRow(shown: true, clicked: 3),
            .panelAppRow(shown: false),
            .entryShown(via: .hotkey, clip: false, page: .none, pinned: 0),
            .panelSearch(inputLength: 2, kind: .app, rank: 1, commandDigit: false, via: .hotkey),
            .hotkey(result: .failed, combo: "default"),
            .settingChange(field: .panelHotkey, value: "off"),
            .itemWritten(kind: .excerpt, hasURL: true),
            .noteSaved(via: .optEnter, hasAttachment: true),
            .mcpCall(tool: "search_items", result: .ok),
            .aiAccess(on: false),
            .libraryOpen(via: .menubar),
            .libraryAction(tab: .clipboard, action: .paste, batch: 1),
            .clipImage(result: .saved),
            .hotkeyPrefill(prefilled: true),
            .rightPress(state: .holdChanged, holdMs: 300),
            .devtoolAction(kind: .jsonFormat),
            .toolUse(tool: .fx, via: .panel, mode: .nl),
            .ratesFetch(result: .ok, source: "frankfurter"),
            .toolToggle(plugin: .fx, on: true),
            .noteCreate(via: .cmdN),
            .toolParseMiss(tool: .mortgage, shape: .keywordNumber),
            .screenshotTaken(via: .pasteList),
            .ocrRun(source: .finder, result: .ok),
            .shortcutEdit(action: .set, conflict: .system), .shortcutUsed(command: "newNote"), .toolFilter(via: .search, surface: .settings),
            .whatsNew(action: .shown, id: "list"), .tip(action: .acted, id: "finder-pdf"), .onboardingStep(step: .bar), .pinChanged(action: .added, kind: .feature, via: .grid), .pinChanged(action: .removed, kind: .app, via: .result),
            .toolHistoryUsed(source: .panelRecent), .toolFavoriteSaved(tool: .mortgage, via: .panel), .timerStarted(kind: .countdown), .randomUsed(kind: .number), .wordCountUsed(via: .window),
            .noteFormatUsed(kind: .pasteRich),
            .quoteQuery, .quoteWatchlistSize(bucket: "6-10"), .quoteAlertFired,
            .netQuery(kind: "dns"), .netWatch(bucket: "1-3"), .systemToggle(kind: "output"), .menuBarTidyTrouble(action: .heal, reason: .lineVisible, mode: .fill, screenWidth: 1440), .menuBarTidyTrouble(action: .retoggle, mode: .notch, screenWidth: 1512), .menuBarTidyTrouble(action: .gaveUp, reason: .native, mode: .list, screenWidth: 1440), .readoutShown(kind: "net"), .speedtestRun, .dailyShown(source: "words"), .dailyAction(action: "next"), .searchZero(source: "file"), .searchFallback(kind: "note"), .searchSource(source: "mail", state: "on"),
            .healthStage(outcome: .auto, rounds: .init(count: 2), wait: .init(seconds: 120)), .healthPause(reason: .displayAssertion, holder: .knownRemote), .healthResume(reason: .displayAssertion, duration: .h2to8), .healthDay(enabledRules: 2, nudges: 0, pausedShare: .high), .healthDay(enabledRules: 2, nudges: 1, pausedShare: .mid, pauses: .many, topReason: .call), .healthFired(kinds: [.sit, .water]),
            .toolInvoke(tool: "health", entry: .home, result: .ok), .toolInvoke(tool: "core", entry: .panel, result: .unready, reason: .noHandler),
            .healthRuleEnabled(kind: .water), .healthNudge(kind: .sit, action: .natural), .healthPause(reason: .quietHours), .laterReminder(action: .created),
            .countdownAdd(source: .custom), .meetingJoin, .meetingNudge, .healthNudge(kind: .eye, action: .skip, form: .glow),
            .clipSend(method: .chat, target: .chat), .clipSend(method: .merge, target: .none),
            .shelfAdd(area: .temp, via: .dragMenubar), .shelfOut(area: .favorite, method: .sendChat), .shelfClean,
            .webPanelOpen(via: .pinned), .webPanelAdd(from: .template), .toolSettingsOpen(via: .list), .overlayDismiss(reason: .outside),
            .textTransform(kind: .pinyinTone), .colorPick(format: .hsl), .pinScreen(kind: .image),
            .qr(op: .decodeOpen),
            .kill(target: .port, force: true, result: .ok),
            .imageTool(op: .webp, count: 3),
            .todoSaved(result: .fallbackNote),
            .bookmarkSearch(source: .chromium),
            .onboarding(result: .started),
            .snippetExpand(via: .ax, result: .ok),
            .settingsPage(page: "general"),
            .actionUnready(action: "flomo"),
            .sync(ok: true, provider: .dropbox, devices: 2),
            .cloudSave(ok: true, provider: .icloud, trigger: .nudge),
            .cloudRestore(ok: true),
            .familyClick(target: "filewise", slot: "top", primary: true), .familyImpression(target: "shotbox", slot: "top", primary: false),
            .devtoolUsed(type: .json, via: .window), .fileToolUsed(type: .cutout, count: 3), .keepAwakeToggled(on: true, duration: .h1), .webShortcutUsed(builtin: false),
            .packOpen(id: "salary-ticker", version: "1.0.0", via: .query), .packShare(id: "salary-ticker"), .packError(id: "salary-ticker", version: "1.0.0", kind: "timeout"), .packCatalog(ok: true, count: 2),
            .launchTiming(phase: .ready, ms: 900, launch: .normal, slowest: .toolsData), .panelTiming(via: .hotkey, ms: 210, cold: false, stage: .build), .panelTiming(via: .hotkey, ms: 90, cold: false, stage: .read, partial: true),
            .toolWindowTiming(first: true, ms: 320), .memoryFootprint(mb: 120, uptime: .h1),
            .barQuiet(change: .auto),
            .tallyShownSince, .yearbookShareSince(via: .save),   // 12-02 加的两条一直没样例，这里补上
            .firstBar(sinceSeconds: 30), .firstPanel(sinceSeconds: 7_200, via: .hotkey),
            .firstTry(stage: .acted),
        ]
    }

    func testEveryEventHasAllowedKeysAndNothingElse() {
        for e in everyEvent {
            let allowed = try! XCTUnwrap(TelemetryEvent.allowedKeys[e.name], e.name)
            XCTAssertTrue(Set(e.properties.keys).isSubset(of: allowed), "\(e.name): \(Set(e.properties.keys).subtracting(allowed))")
        }
        XCTAssertEqual(Set(everyEvent.map(\.name)), Set(TelemetryEvent.allowedKeys.keys), "每个事件都要有样例，allowedKeys 里不留死条目")
    }

    func testNoFreeTextCanReachProperties() {
        // 任何自由字符串都会被收成 other：选中文字、窗口标题、中文、空格、过长
        let junk = ["我选中的一段话", "hello world", "https://a.com/x?y=1", String(repeating: "a", count: 80), ""]
        for s in junk {
            let chosen = TelemetryEvent.actionChosen(action: s, from: .panel, rank: 3, kind: .url).properties
            XCTAssertEqual(chosen["action"] as? String, "other", s)
            XCTAssertEqual(TelemetryEvent.barMiss(reason: s).properties["reason"] as? String, "other", s)
            XCTAssertEqual(TelemetryEvent.extensionAdded(id: s).properties["id"] as? String, "other", s)
            XCTAssertEqual(TelemetryEvent.updateCheck(result: .found, to: s).properties["to"] as? String, "other", s)
            XCTAssertEqual(TelemetryEvent.settingChange(field: .bar, value: s).properties["value"] as? String, "other", s)
            XCTAssertEqual(TelemetryEvent.settingChange(field: .language, value: s).properties["value"] as? String, "other", s)
        }
        XCTAssertEqual(TelemetryEvent.settingChange(field: .language, value: "zh-Hant-TW").properties["value"] as? String, "zh-Hant")
        XCTAssertEqual(TelemetryEvent.settingChange(field: .language, value: "system").properties["value"] as? String, "system")
        XCTAssertEqual(TelemetryEvent.previousExit(kind: .signal, signal: "evil").properties["signal"] as? String, nil)
    }

    func testClipEventsCarryNoTextAndBucketRank() {
        XCTAssertEqual(TelemetryEvent.clipPasted(source: .current, rank: 0, result: .ok).properties["rank"] as? String, "0")
        XCTAssertEqual(TelemetryEvent.clipPasted(source: .history, rank: 1, result: .ok).properties["rank"] as? String, "1")
        XCTAssertEqual(TelemetryEvent.clipPasted(source: .history, rank: 3, result: .ok).properties["rank"] as? String, "2-3")
        XCTAssertEqual(TelemetryEvent.clipPasted(source: .history, rank: 9, result: .fail).properties["rank"] as? String, "4-9")
        XCTAssertEqual(TelemetryEvent.clipPasted(source: .snippet, rank: 14, result: .ok).properties["rank"] as? String, "10+")
        XCTAssertEqual(TelemetryEvent.clipPanelShown(via: .bar).properties as? [String: String], ["via": "bar"])
        XCTAssertEqual(TelemetryEvent.copyUnselectable(result: .noText).properties as? [String: String], ["result": "no_text"])
        XCTAssertEqual(TelemetryEvent.settingChange(field: .clipHistory, value: "whatever").properties["value"] as? String, "other")
        XCTAssertEqual(TelemetryEvent.settingChange(field: .rightPress, value: "on").properties["value"] as? String, "on")
        for name in ["clip_panel_shown", "clip_pasted", "copy_unselectable"] {
            let keys = try! XCTUnwrap(TelemetryEvent.allowedKeys[name])
            XCTAssertFalse(keys.contains { ["text", "content", "title", "body", "app", "snippet"].contains($0) }, "\(name) 的白名单里不能有文字类字段")
        }
    }

    /// 2026-11-01 作者 红线：不采集来源 App 名。任何事件的白名单里都不能再有 app 类键，样例事件也不能带出 App 标识。
    func testNoEventCarriesSourceAppName() {
        for (name, keys) in TelemetryEvent.allowedKeys {
            XCTAssertFalse(keys.contains { ["app", "app_name", "bundle_id", "source_app", "target_app"].contains($0) }, "\(name) 的白名单里不能有来源 App 字段")
        }
        for e in everyEvent {
            XCTAssertNil(e.properties["app"], e.name)
        }
    }

    func testNumbersAreBucketedOrClamped() {
        XCTAssertEqual(Telemetry.latencyBucket(40), "<100")
        XCTAssertEqual(Telemetry.latencyBucket(130), "100-199")
        XCTAssertEqual(Telemetry.latencyBucket(420), "200-499")
        XCTAssertEqual(Telemetry.latencyBucket(900), "500-999")
        XCTAssertEqual(Telemetry.latencyBucket(4000), "1000+")
        let p = TelemetryEvent.barShown(kind: .url, latencyMs: 123, actionCount: 99).properties
        XCTAssertEqual(p["latency_bucket"] as? String, "100-199")
        XCTAssertEqual(p["action_count"] as? Int, 12)
        XCTAssertNil(p["latency_ms"])
    }

    func testDefaultsOffNoSinkAndDisabledAndInternal() {
        let d = makeDefaults()
        let t = Telemetry(defaults: d)
        t.track(.activeDay(via: .launch))           // 没有 sink：什么都不会发，也不崩
        let sink = CaptureSink()
        t.sink = sink
        XCTAssertTrue(t.enabled, "默认开")
        t.track(.activeDay(via: .launch))
        XCTAssertEqual(sink.events.count, 1)
        XCTAssertNil(sink.events[0].1["internal"])
        d.set(true, forKey: Telemetry.internalKey)
        t.track(.activeDay(via: .use))
        XCTAssertEqual(sink.events[1].1["internal"] as? Bool, true)
        t.enabled = false
        t.track(.activeDay(via: .use))
        XCTAssertEqual(sink.events.count, 2, "关掉统计后一条都不发")
    }

    func testLaunchKindFirstNormalUpgrade() {
        let t = Telemetry(defaults: makeDefaults())
        XCTAssertEqual(t.launchKind(currentVersion: "0.8.2").kind, .first)
        XCTAssertEqual(t.launchKind(currentVersion: "0.8.2").kind, .normal)
        let up = t.launchKind(currentVersion: "0.9.0")
        XCTAssertEqual(up.kind, .upgrade)
        XCTAssertEqual(up.prevVersion, "0.8.2")
        XCTAssertEqual(t.launchKind(currentVersion: "0.9.0").kind, .normal)
    }

    /// 0.58.6 回归：App 先读 installId 建 sink、再判启动类型，首次启动也必须是 .first
    func testLaunchKindFirstEvenAfterInstallIdRead() {
        let d = makeDefaults()
        let t = Telemetry(defaults: d)
        _ = t.installId
        XCTAssertEqual(t.launchKind(currentVersion: "0.58.6").kind, .first)
        XCTAssertEqual(t.launchKind(currentVersion: "0.58.6").kind, .normal)
        let next = Telemetry(defaults: d)
        _ = next.installId
        XCTAssertEqual(next.launchKind(currentVersion: "0.58.6").kind, .normal, "下次启动 ID 已在，不再是首次")
    }

    /// 2026-12-07 首胜读数：新装设备各发一次 first_bar / first_panel，带距首启的分档；老设备（升级上来）永远不发
    func testFirstBarAndPanelOnlyForNewInstallsOnce() {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let d = makeDefaults()
        let t = Telemetry(defaults: d, clock: { now })
        let sink = CaptureSink()
        t.sink = sink
        XCTAssertEqual(t.launchKind(currentVersion: "0.71.0").kind, .first)
        now += 45
        XCTAssertTrue(t.markFirstBar())
        XCTAssertFalse(t.markFirstBar(), "第二次出小条不再发")
        now += 2 * 3600
        XCTAssertTrue(t.markFirstPanel(via: .right))
        XCTAssertFalse(t.markFirstPanel(via: .hotkey))
        let firsts = sink.events.filter { $0.0.hasPrefix("first_") }
        XCTAssertEqual(firsts.map(\.0), ["first_bar", "first_panel"])
        XCTAssertEqual(firsts[0].1["since"] as? String, "<1m")
        XCTAssertEqual(firsts[1].1["since"] as? String, "1-24h")
        XCTAssertEqual(firsts[1].1["via"] as? String, "right")

        // 升级上来的老设备：没有首启时间戳，永远不发
        let old = makeDefaults()
        old.set("abc", forKey: Telemetry.installIdKey)
        old.set("0.70.7", forKey: Telemetry.lastVersionKey)
        let t2 = Telemetry(defaults: old, clock: { now })
        let sink2 = CaptureSink()
        t2.sink = sink2
        XCTAssertEqual(t2.launchKind(currentVersion: "0.71.0").kind, .upgrade)
        XCTAssertFalse(t2.markFirstBar())
        XCTAssertFalse(t2.markFirstPanel(via: .hotkey))
        XCTAssertTrue(sink2.events.filter { $0.0.hasPrefix("first_") }.isEmpty)

        XCTAssertEqual(TelemetryEvent.sinceBucket(-5), "<1m")
        XCTAssertEqual(TelemetryEvent.sinceBucket(300), "1-10m")
        XCTAssertEqual(TelemetryEvent.sinceBucket(1800), "10-60m")
        XCTAssertEqual(TelemetryEvent.sinceBucket(100_000), "1-3d")
        XCTAssertEqual(TelemetryEvent.sinceBucket(400_000), "3d+")
    }

    func testActiveDayFiresOncePerDay() {
        var day = "2026-10-22"
        let t = Telemetry(defaults: makeDefaults(), today: { day })
        let sink = CaptureSink(); t.sink = sink
        t.markActive(via: .launch); t.markActive(via: .heartbeat); t.markActive(via: .use)
        XCTAssertEqual(sink.events.map(\.0), ["active_day"])
        day = "2026-10-23"
        t.markActive(via: .heartbeat)
        XCTAssertEqual(sink.events.count, 2)
        XCTAssertEqual(sink.events[1].1["via"] as? String, "heartbeat")
    }

    func testPostHogBodyShapeAndPrivacyFlags() throws {
        var requests: [URLRequest] = []
        let sink = PostHogSink(host: "https://stats.example.com", apiKey: "phc_test", appVersion: "0.9.0", buildKind: "release",
                               distinctId: "abc", transport: { requests.append($0) })
        sink.send(event: "active_day", properties: ["via": "launch"])
        sink.flushForTest()
        let req = try XCTUnwrap(requests.first)
        XCTAssertEqual(req.url?.absoluteString, "https://stats.example.com/batch/")
        XCTAssertEqual(req.httpMethod, "POST")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(req.httpBody)) as? [String: Any])
        XCTAssertEqual(Set(body.keys), ["api_key", "batch"])
        let ev = try XCTUnwrap((body["batch"] as? [[String: Any]])?.first)
        XCTAssertEqual(ev["event"] as? String, "active_day")
        XCTAssertEqual(ev["distinct_id"] as? String, "abc")
        let props = try XCTUnwrap(ev["properties"] as? [String: Any])
        XCTAssertEqual(props["$process_person_profile"] as? Bool, false)
        XCTAssertEqual(props["$geoip_disable"] as? Bool, true)
        XCTAssertEqual(props["site"] as? String, "zapthen_app")
        XCTAssertEqual(props["$lib"] as? String, "zapthen-macos")
        XCTAssertEqual(props["app_version"] as? String, "0.9.0")
        XCTAssertEqual(Set(props.keys), ["via", "$lib", "$lib_version", "site", "app_version", "app_build", "$process_person_profile", "$geoip_disable"])
    }

    func testPostHogBatchesTwentyEventsIntoOneRequest() {
        var count = 0
        let lock = NSLock()
        let sink = PostHogSink(host: "https://stats.example.com", apiKey: "k", appVersion: "1", buildKind: "release", distinctId: "x",
                               transport: { _ in lock.lock(); count += 1; lock.unlock() })
        for _ in 0..<19 { sink.send(event: "bar_shown", properties: [:]) }
        sink.flushForTest(drain: false)
        lock.lock(); XCTAssertEqual(count, 0, "不满 20 条且没到时间不发"); lock.unlock()
        sink.send(event: "bar_shown", properties: [:])
        sink.flushForTest(drain: false)
        lock.lock(); XCTAssertEqual(count, 1); lock.unlock()
    }

    func testExitMarkerCleanSignalAndUnclean() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-marker-\(UUID().uuidString)")
        let url = dir.appendingPathComponent("session.marker")
        XCTAssertEqual(ExitMarker.previous(at: url), .none)
        ExitMarker.arm(at: url, installHandlers: false)
        XCTAssertEqual(ExitMarker.previous(at: url), .unclean, "启动后还没退出 = 下次看到就是异常退出")
        ExitMarker.disarm()
        XCTAssertEqual(ExitMarker.previous(at: url), .clean)
        try Data("SIGSEGV\n".utf8).write(to: url)
        XCTAssertEqual(ExitMarker.previous(at: url), .signal("SIGSEGV"))
        try Data("garbage!".utf8).write(to: url)
        XCTAssertEqual(ExitMarker.previous(at: url), .unclean)
    }

    func testUpdateFailReasonIsEnumOnly() {
        XCTAssertEqual(TelemetryEvent.UpdateFailReason(
            NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet, userInfo: nil)), .network)
        XCTAssertEqual(TelemetryEvent.UpdateFailReason(
            NSError(domain: "SUSparkleErrorDomain", code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "EdDSA signature mismatch"])), .signature)
        XCTAssertEqual(TelemetryEvent.UpdateFailReason(
            NSError(domain: "SUSparkleErrorDomain", code: 2, userInfo: nil)), .appcast)
        XCTAssertEqual(TelemetryEvent.UpdateFailReason(NSError(domain: "x", code: 1)), .other)
        let e = TelemetryEvent.updateCheck(result: .error, to: nil, reason: .network)
        XCTAssertEqual(e.properties["reason"] as? String, "network")
        XCTAssertNil(e.properties["to"])
        XCTAssertTrue(TelemetryEvent.allowedKeys["update_check"]?.contains("reason") == true)
        XCTAssertNil(TelemetryEvent.updateCheck(result: .found, to: "0.9.0", reason: .network).properties["reason"])
    }

    func testFailReasonMapsBridgedURLErrors() {
        XCTAssertEqual(TelemetryEvent.FailReason(
            NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: nil)), .timeout)
        XCTAssertEqual(TelemetryEvent.FailReason(
            NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet, userInfo: nil)), .network)
        XCTAssertEqual(TelemetryEvent.FailReason(NSError(domain: "x", code: 1)), .other)
    }
}
