import XCTest
@testable import NextStepKit

/// 卡 60：启动与面板的三个乘数（`L()` 没缓存、命令表反复从零重建、任何设置写入都重登记全部快捷键）+ 计时遥测。
/// 每处修法都对照「改前的行为」：`Localizer.uncachedLookup` 与 `ShortcutRegistry.commandsUncached` 是改前实现原样保留的对照版本。
@MainActor
final class Card60Tests: XCTestCase {
    private var registered: [String] = []

    override func setUp() {
        super.setUp()
        Localizer.languageOverride = "zh-Hans"
        Localizer.preferenceDefaults = .standard
    }

    override func tearDown() {
        for id in registered { CommandTable.shared.unregister(id) }
        registered = []
        Localizer.languageOverride = "zh-Hans"
        Localizer.preferenceDefaults = .standard
        super.tearDown()
    }

    private func suite() -> UserDefaults { UserDefaults(suiteName: "card60-\(UUID().uuidString)")! }

    private func register(_ id: String, plugin: ToolPlugin? = nil, title: @escaping () -> String) {
        CommandTable.shared.register(CommandSpec(id: id, title: title, symbol: "star", plugin: plugin) { _ in })
        registered.append(id)
    }

    // MARK: A. L() 缓存：八语逐键一致、切语言立即生效

    func testCachedLookupEqualsUncachedForEveryKeyInEveryLanguage() {
        let keys = LaunchBudgetTests.catalogKeys()
        XCTAssertGreaterThan(keys.count, 2000)
        var checked = 0
        for lang in Localizer.supported {
            Localizer.languageOverride = lang
            for pass in 0..<2 {      // 第一遍填缓存，第二遍全部命中
                for key in keys {
                    let want = Localizer.uncachedLookup(key, language: lang)
                    XCTAssertEqual(Localizer.lookup(key), want, "\(lang) pass\(pass) \(key)")
                    checked += 1
                }
            }
            // 目录里没有的键：原样返回键（缺键时也要和改前一致，并且缓存里也是它）
            for missing in ["没有这个键 \(UUID().uuidString)", "", "   "] {
                XCTAssertEqual(Localizer.lookup(missing), Localizer.uncachedLookup(missing, language: lang))
                XCTAssertEqual(Localizer.lookup(missing), Localizer.uncachedLookup(missing, language: lang))
            }
        }
        XCTAssertEqual(checked, keys.count * 2 * Localizer.supported.count)
    }

    func testFormattedLookupEqualsBeforeInEveryLanguage() {
        let keys = LaunchBudgetTests.catalogKeysWithPlaceholders()
        XCTAssertFalse(keys.isEmpty)
        var formatted = 0
        func callL(_ key: String, _ a: [CVarArg]) -> String? {
            switch a.count {
            case 1: return L(key, a[0])
            case 2: return L(key, a[0], a[1])
            case 3: return L(key, a[0], a[1], a[2])
            default: return nil
            }
        }
        defer { XCTAssertGreaterThan(formatted, 100, "带占位符的键至少要核对一百多条") }
        for lang in Localizer.supported {
            Localizer.languageOverride = lang
            for key in keys {
                let n = key.components(separatedBy: "%lld").count - 1, a = key.components(separatedBy: "%@").count - 1
                guard n + a > 0, !key.contains("%1$"), !key.contains("%2$") else { continue }
                // 参数顺序按键里出现的占位符顺序给
                var args: [CVarArg] = []
                var rest = Substring(key)
                while let r = rest.range(of: "%") {
                    let tail = rest[r.upperBound...]
                    if tail.hasPrefix("lld") { args.append(1234); rest = tail.dropFirst(3) }
                    else if tail.hasPrefix("@") { args.append("样例"); rest = tail.dropFirst(1) }
                    else { rest = tail }
                }
                guard args.count == n + a else { continue }
                let before = String(format: Localizer.uncachedLookup(key, language: lang), locale: Locale(identifier: lang), arguments: args)
                guard let now = callL(key, args) else { continue }
                XCTAssertEqual(now, before, "\(lang) \(key)")
                XCTAssertEqual(callL(key, args), before, "\(lang) 命中缓存后 \(key)")
                formatted += 1
            }
        }
    }

    /// 缓存按语言分表：设置里切语言，下一次 L() 立刻是新语言（经偏好 + setPreference，不经 languageOverride）；切回来也对
    func testSwitchingInterfaceLanguageGivesNewLanguageImmediately() {
        Localizer.languageOverride = nil
        let d = suite()
        Localizer.preferenceDefaults = d
        // 找几个各语言译文都不同的键
        let probe = LaunchBudgetTests.catalogKeys().filter { k in Set(Localizer.supported.map { Localizer.uncachedLookup(k, language: $0) }).count >= 6 }.prefix(25)
        XCTAssertGreaterThan(probe.count, 5)
        let sequence = ["en", "ja", "zh-Hans", "de", "zh-Hant", "fr", "ko", "es", "en", "zh-Hans"]
        for lang in sequence {
            Localizer.setPreference(lang)
            XCTAssertEqual(Localizer.effectiveLanguage, lang)
            for k in probe { XCTAssertEqual(L(k), Localizer.uncachedLookup(k, language: lang), "\(lang) \(k)") }
        }
        // 跟随系统：等于系统语言折算出的那一种
        Localizer.setPreference(Localizer.followSystem)
        let sys = Localizer.systemLanguage
        XCTAssertEqual(Localizer.effectiveLanguage, sys)
        for k in probe { XCTAssertEqual(L(k), Localizer.uncachedLookup(k, language: sys)) }
        // languageOverride 优先于偏好，且清掉后回到偏好
        Localizer.setPreference("ja")
        Localizer.languageOverride = "de"
        for k in probe { XCTAssertEqual(L(k), Localizer.uncachedLookup(k, language: "de")) }
        Localizer.languageOverride = nil
        for k in probe { XCTAssertEqual(L(k), Localizer.uncachedLookup(k, language: "ja")) }
    }

    func testCacheFillsOncePerKeyAndIsBounded() {
        Localizer.languageOverride = "en"
        let table = LocalizerCache.shared.table(for: "en")
        let before = table.cachedCount
        let key = "缓存测试键 \(UUID().uuidString)"
        _ = L(key); _ = L(key); _ = L(key)
        XCTAssertEqual(table.cachedCount, before + 1)
        XCTAssertLessThanOrEqual(table.cachedCount, LocalizerTable.capacity)
        XCTAssertTrue(LocalizerCache.shared.table(for: "en") === table, "同一种语言始终是同一张表")
        XCTAssertFalse(LocalizerCache.shared.table(for: "ja") === table)
    }

    func testConcurrentLookupsAgreeWithUncached() {
        let keys = Array(LaunchBudgetTests.catalogKeys().prefix(200))
        Localizer.languageOverride = "fr"
        let want = keys.map { Localizer.uncachedLookup($0, language: "fr") }
        let bad = NSLock()
        var mismatches = 0
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            for (i, k) in keys.enumerated() where Localizer.lookup(k) != want[i] { bad.lock(); mismatches += 1; bad.unlock() }
        }
        XCTAssertEqual(mismatches, 0)
    }

    // MARK: B. 命令表：只建一次，输入一变就是另一份，动态标题不冻结

    private var contexts: [ShortcutContext] {
        let cup = PinnedEntry(id: "p-cup", kind: .feature, name: "x", value: ShortcutID.healthCup)
        let app = PinnedEntry(id: "p-app", kind: .app, name: "计算器", value: "com.apple.calculator")
        let url = PinnedEntry(id: "p-url", kind: .url, name: "示例站点", value: "https://example.com")
        return [
            ShortcutContext(plugins: [], pinned: [], panelEnabled: true, screenshotEnabled: false),
            ShortcutContext(plugins: [], pinned: [], panelEnabled: true, screenshotEnabled: true),
            ShortcutContext(plugins: [.fx, .health, .timer], pinned: [cup, app, url], panelEnabled: true, screenshotEnabled: false),
            ShortcutContext(plugins: Set(ToolPlugin.allCases), pinned: [], panelEnabled: true, screenshotEnabled: true),
            ShortcutContext(plugins: Set(ToolPlugin.allCases), pinned: [cup, app, url], panelEnabled: false, screenshotEnabled: true),
        ]
    }

    func testCommandsWithCacheEqualCommandsBuiltFromScratch() {
        register("card60.probe.a", plugin: nil) { L("搜文件") }
        register("card60.probe.b", plugin: .fx) { L("取色") }
        for lang in ["zh-Hans", "en", "ja"] {
            Localizer.languageOverride = lang
            for ctx in contexts {
                for _ in 0..<2 {    // 冷 + 热
                    XCTAssertEqual(ShortcutRegistry.commands(ctx), ShortcutRegistry.commandsUncached(ctx), "\(lang) plugins=\(ctx.plugins.count) pinned=\(ctx.pinned.count)")
                }
            }
        }
    }

    func testSkeletonRebuildsOnlyWhenAnInputChanges() {
        let derived = ShortcutRegistry.skeletons
        derived.removeAll()
        let base = ShortcutContext(plugins: [.fx], pinned: [], panelEnabled: true, screenshotEnabled: false)
        let start = derived.builds
        for _ in 0..<12 { _ = ShortcutRegistry.commands(base) }                 // 启动时重建约 12 次
        XCTAssertEqual(derived.builds - start, 1, "同样的输入只建一次")
        _ = ShortcutRegistry.commands(ShortcutContext(plugins: [.fx, .timer], pinned: [], panelEnabled: true, screenshotEnabled: false))
        XCTAssertEqual(derived.builds - start, 2, "多加载一个小工具 → 新的一份")
        _ = ShortcutRegistry.commands(ShortcutContext(plugins: [.fx], pinned: [], panelEnabled: true, screenshotEnabled: true))
        XCTAssertEqual(derived.builds - start, 3, "截图开关变了 → 新的一份")
        Localizer.languageOverride = "en"
        _ = ShortcutRegistry.commands(base)
        XCTAssertEqual(derived.builds - start, 4, "界面语言变了 → 新的一份")
        Localizer.languageOverride = "zh-Hans"
        _ = ShortcutRegistry.commands(base)
        XCTAssertEqual(derived.builds - start, 4, "切回去命中老的一份")
        // 常驻列表、面板开关不影响骨架（它们不在骨架里）
        _ = ShortcutRegistry.commands(ShortcutContext(plugins: [.fx], pinned: [PinnedEntry(id: "z", kind: .app, name: "计算器", value: "com.apple.calculator")], panelEnabled: false, screenshotEnabled: false))
        XCTAssertEqual(derived.builds - start, 4)
    }

    /// 命令表里的命令标题闭包会读会变的东西（网站名、包名）：不进缓存，改了立刻看得到；登记 / 撤销也立刻生效
    func testRegisteredCommandTitlesStayLiveAndRegistrationTakesEffectAtOnce() {
        var name = "旧名字"
        register("card60.live", plugin: nil) { name }
        let ctx = ShortcutContext(plugins: [], pinned: [], panelEnabled: true, screenshotEnabled: false)
        XCTAssertEqual(ShortcutRegistry.commands(ctx).first { $0.id == "card60.live" }?.title, "旧名字")
        name = "新名字"
        XCTAssertEqual(ShortcutRegistry.commands(ctx).first { $0.id == "card60.live" }?.title, "新名字", "标题闭包每次现求值")
        let rev = CommandTable.shared.revision
        CommandTable.shared.unregister("card60.live")
        XCTAssertNil(ShortcutRegistry.commands(ctx).first { $0.id == "card60.live" })
        XCTAssertEqual(CommandTable.shared.revision, rev + 1, "撤销命令修订号加一")
        register("card60.live", plugin: nil) { name }
        XCTAssertEqual(CommandTable.shared.revision, rev + 2, "登记命令修订号加一")
        XCTAssertNotNil(ShortcutRegistry.commands(ctx).first { $0.id == "card60.live" })
    }

    func testPinnedParseNamesEqualPerEntryLookupAndBuildTheTableOnce() {
        var titleCalls = 0
        register("card60.count", plugin: nil) { titleCalls += 1; return "计数命令" }
        let d = suite(), store = PinnedEntryStore(defaults: d)
        let ids = [ShortcutID.newNote, ShortcutID.openNotes, ShortcutID.clip, ShortcutID.shelf, ShortcutID.openTools, ShortcutID.openSettings, ShortcutID.ocr, ShortcutID.keepAwake, ShortcutID.healthCup, "card60.count"]
        store.saveAll(ids.enumerated().map { PinnedEntry(id: "p\($0.offset)", kind: .feature, name: "存下来的旧名字", value: $0.element) }
                      + [PinnedEntry(id: "app", kind: .app, name: "计算器", value: "com.apple.calculator")])
        for lang in ["zh-Hans", "en", "ja"] {
            Localizer.languageOverride = lang
            titleCalls = 0
            let list = store.load()
            XCTAssertEqual(titleCalls, 1, "解析一遍常驻列表只建一次命令表（改前每条 Zapthen 功能各建一遍）")
            XCTAssertEqual(list.count, ids.count + 1)
            for e in list where e.kind == .feature {
                XCTAssertEqual(e.name, PinnedFeature.liveName(e.value) ?? "存下来的旧名字", "\(lang) \(e.value)")
            }
            XCTAssertEqual(list.last?.name, "计算器", "App 条目不改名")
        }
    }

    func testShortcutCenterSpecOnlyReadsThePinnedListForPinnedIds() {
        var reads = 0
        let d = suite()
        let c = ShortcutCenter(defaults: d, plugins: { [] }, pinned: { reads += 1; return [PinnedEntry(id: "p1", kind: .app, name: "计算器", value: "com.apple.calculator")] }, system: { [] })
        XCTAssertEqual(c.spec(ShortcutID.panel), .panelDefault)
        XCTAssertEqual(c.spec(ShortcutID.clip), .clipDefault)
        XCTAssertEqual(reads, 0)
        c.store.set(id: ShortcutID.pinned("p1"), HotKeySpec(keyCode: 12, modifiers: HotKeySpec.option))
        XCTAssertEqual(c.spec(ShortcutID.pinned("p1")), HotKeySpec(keyCode: 12, modifiers: HotKeySpec.option))
        XCTAssertEqual(reads, 1)
    }

    func testShortcutCenterSpecEqualsTheFullTableLookup() {
        register("card60.tablecmd", plugin: nil) { "表里的命令" }
        let d = suite()
        let list = [PinnedEntry(id: "p1", kind: .feature, name: "x", value: ShortcutID.openNotes), PinnedEntry(id: "p2", kind: .app, name: "计算器", value: "com.apple.calculator")]
        let c = ShortcutCenter(defaults: d, plugins: { [.fx] }, pinned: { list }, system: { [] })
        let key = HotKeySpec(keyCode: 12, modifiers: HotKeySpec.option)
        for id in [ShortcutID.panel, ShortcutID.clip, ShortcutID.call, ShortcutID.newNote, ShortcutID.healthCup, ShortcutID.tool(.fx), "card60.tablecmd", ShortcutID.pinned("p1"), ShortcutID.pinned("p2")] {
            c.store.set(id: id, key)
        }
        c.store.clear(id: ShortcutID.clip, default: .clipDefault)
        // 改前：建出全部命令（含常驻）再按 id 找，找不到 = nil
        func before(_ id: String) -> HotKeySpec? {
            let all = ShortcutRegistry.commandsUncached(ShortcutContext(plugins: Set(ToolPlugin.allCases), pinned: list, panelEnabled: true, screenshotEnabled: true))
            return all.first { $0.id == id }.flatMap { c.store.spec($0) }
        }
        for id in [ShortcutID.panel, ShortcutID.clip, ShortcutID.call, ShortcutID.screenshot, ShortcutID.newNote, ShortcutID.healthCup, ShortcutID.tool(.fx), ShortcutID.tool(.unit),
                   "card60.tablecmd", ShortcutID.pinned("p1"), ShortcutID.pinned("p2"), ShortcutID.pinned("没有这条"), "不存在的命令"] {
            XCTAssertEqual(c.spec(id), before(id), id)
        }
        XCTAssertEqual(c.spec(ShortcutID.panel), key)
        XCTAssertNil(c.spec(ShortcutID.clip), "清除过 → nil")
        XCTAssertNil(c.spec(ShortcutID.pinned("没有这条")), "不存在的常驻条目，即使存过键也读不到")
    }

    func testBoardRegistrableEqualsTheOneBuiltFromScratch() {
        let d = suite()
        let store = PinnedEntryStore(defaults: d)
        store.saveAll([PinnedEntry(id: "p1", kind: .feature, name: "x", value: ShortcutID.newNote)])
        let c = ShortcutCenter(defaults: d, plugins: { [.fx, .timer, .health] }, pinned: { store.load() }, system: { [] })
        c.store.set(id: ShortcutID.newNote, HotKeySpec(keyCode: 45, modifiers: HotKeySpec.option))
        c.store.set(id: ShortcutID.pinned("p1"), HotKeySpec(keyCode: 46, modifiers: HotKeySpec.option))
        let ctx = c.context()
        let cached = ShortcutBoard(commands: ShortcutRegistry.commands(ctx), store: c.store, panelEnabled: ctx.panelEnabled, system: [])
        let scratch = ShortcutBoard(commands: ShortcutRegistry.commandsUncached(ctx), store: c.store, panelEnabled: ctx.panelEnabled, system: [])
        XCTAssertEqual(cached.registrable(), scratch.registrable())
        XCTAssertEqual(c.board().registrable(), scratch.registrable())
        XCTAssertEqual(cached.commands, scratch.commands)
        XCTAssertNotNil(cached.registrable()[ShortcutID.newNote])
    }

    // MARK: Derived

    func testDerivedBuildsOnceEvictsOldestAndHonoursKeys() {
        let d = Derived<Int, String>(capacity: 2)
        XCTAssertEqual(d.value(for: 1) { "a" }, "a")
        XCTAssertEqual(d.value(for: 1) { "不该再建" }, "a")
        XCTAssertEqual(d.builds, 1)
        _ = d.value(for: 2) { "b" }
        _ = d.value(for: 1) { "不该再建" }           // 1 变成最近用的
        _ = d.value(for: 3) { "c" }                  // 容量 2：丢掉最久没用的 2
        XCTAssertEqual(d.count, 2)
        XCTAssertEqual(d.value(for: 2) { "b2" }, "b2", "被挤掉的重新建")
        XCTAssertEqual(d.builds, 4)
    }

    // MARK: C. 设置变化路由：只有相关的键变了才重登记

    private func router(_ d: UserDefaults, domain: String) -> SettingsChangeRouter {
        let r = SettingsChangeRouter(defaults: d, domain: domain)
        r.add(.init(name: "hotkeys", keys: ShortcutStore.registrationKeys, prefixes: ShortcutStore.registrationKeyPrefixes, extra: { CommandTable.shared.revision }))
        return r
    }

    private func suiteWithDomain() -> (UserDefaults, String) {
        let name = "card60-router-\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    func testUnrelatedWritesDoNotReRegisterShortcuts() {
        let (d, domain) = suiteWithDomain()
        let r = router(d, domain: domain)
        // 遥测、索引、工具包缓存、窗口位置…这类写入
        d.set("2026-11-03", forKey: Telemetry.lastActiveDayKey)
        d.set(Date(), forKey: "packCatalogFetchedAt")
        d.set(["a": 1], forKey: "someIndexState")
        for _ in 0..<5 { XCTAssertEqual(r.evaluate(), [SettingsChangeRouter.alwaysRun]) }
        XCTAssertNil(r.fired["hotkeys"])
        XCTAssertEqual(r.fired[SettingsChangeRouter.alwaysRun], 5, "老逻辑（小条开关、剪贴板历史…）每次通知照旧都跑")
    }

    func testShortcutRelatedChangesReRegisterExactlyOnce() {
        let (d, domain) = suiteWithDomain()
        let r = router(d, domain: domain)
        let store = ShortcutStore(defaults: d)
        func step(_ what: String, _ change: () -> Void) {
            change()
            XCTAssertTrue(r.evaluate().contains("hotkeys"), what)
            XCTAssertFalse(r.evaluate().contains("hotkeys"), "\(what)：同一个变化只算一次")
        }
        step("录了一个新键") { store.set(id: ShortcutID.newNote, HotKeySpec(keyCode: 45, modifiers: HotKeySpec.option)) }
        step("改了面板键") { store.set(id: ShortcutID.panel, HotKeySpec(keyCode: 35, modifiers: HotKeySpec.option)) }
        step("清除有默认键的命令") { store.clear(id: ShortcutID.clip, default: .clipDefault) }
        step("恢复默认") { store.reset(id: ShortcutID.clip) }
        step("关面板快捷键") { BarSettings(defaults: d).panelHotkeyEnabled = false }
        step("打开截图") { BarSettings(defaults: d).screenshotEnabled = true }
        step("加载一个小工具") { ToolPluginStore(defaults: d).set(.fx, true) }
        step("关掉在线工具包") { ToolPluginStore(defaults: d).set(.packs, false) }
        step("固定了一个条目") { PinnedEntryStore(defaults: d).saveAll([PinnedEntry(id: "p1", kind: .feature, name: "笔记", value: ShortcutID.openNotes)]) }
        step("固定的条目被移走") { PinnedEntryStore(defaults: d).saveAll([]) }
    }

    func testRewritingTheSameValueIsNotAChange() {
        let (d, domain) = suiteWithDomain()
        let r = router(d, domain: domain)
        d.set(true, forKey: BarSettings.screenshotEnabledKey)
        XCTAssertTrue(r.evaluate().contains("hotkeys"))
        d.set(true, forKey: BarSettings.screenshotEnabledKey)
        XCTAssertFalse(r.evaluate().contains("hotkeys"))
        d.removeObject(forKey: BarSettings.screenshotEnabledKey)
        XCTAssertTrue(r.evaluate().contains("hotkeys"), "键被删掉也是变化")
    }

    func testCommandTableChangeReRegistersEvenWithoutAnySettingsWrite() {
        let (d, domain) = suiteWithDomain()
        let r = router(d, domain: domain)
        XCTAssertFalse(r.evaluate().contains("hotkeys"))
        register("card60.late", plugin: nil) { "晚到的命令" }          // 装包 / 卸载小工具时登记 / 撤销命令，不一定伴随设置写入
        XCTAssertTrue(r.evaluate().contains("hotkeys"))
        XCTAssertFalse(r.evaluate().contains("hotkeys"))
    }

    /// 真实的标准 defaults（AppDelegate 用的就是它）：快照要能立刻看到本进程刚写的值
    func testStandardDefaultsSnapshotSeesInProcessWritesImmediately() {
        let domain = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
        let key = "shortcut.card60.\(UUID().uuidString).code"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let r = SettingsChangeRouter(defaults: .standard, domain: domain)
        r.add(.init(name: "hotkeys", keys: [], prefixes: ShortcutStore.registrationKeyPrefixes))
        UserDefaults.standard.set(7, forKey: key)
        XCTAssertTrue(r.evaluate().contains("hotkeys"))
        UserDefaults.standard.set("无关的值", forKey: "card60.unrelated.\(UUID().uuidString)")
        XCTAssertFalse(r.evaluate().contains("hotkeys"))
        UserDefaults.standard.removeObject(forKey: "card60.unrelated")
    }

    /// 完整性：任何命令的任何存储键，都在「相关键」里；少一个键 = 少一类改动不重登记
    func testEveryShortcutStorageKeyIsCovered() {
        let pinned = [PinnedEntry(id: "abc-123", kind: .feature, name: "x", value: ShortcutID.openNotes), PinnedEntry(id: "u-1", kind: .url, name: "示例站点", value: "https://example.com")]
        let all = ShortcutRegistry.commands(ShortcutContext(plugins: Set(ToolPlugin.allCases), pinned: pinned, panelEnabled: true, screenshotEnabled: true))
        XCTAssertGreaterThan(all.count, 30)
        func covered(_ k: String) -> Bool { ShortcutStore.registrationKeys.contains(k) || ShortcutStore.registrationKeyPrefixes.contains { k.hasPrefix($0) } }
        for c in all {
            let k = ShortcutStore.keys(c.id)
            XCTAssertTrue(covered(k.code), "\(c.id) \(k.code)")
            XCTAssertTrue(covered(k.mods), "\(c.id) \(k.mods)")
            XCTAssertTrue(covered(ShortcutStore.clearedKey(c.id)), "\(c.id) cleared")
        }
        // 向系统登记时读的其余设置：面板开关、截图开关、加载了哪些小工具、常驻列表
        for k in [BarSettings.panelHotkeyEnabledKey, BarSettings.screenshotEnabledKey, ToolPluginStore.key, ToolPluginStore.packsOffKey, PinnedEntryStore.key] {
            XCTAssertTrue(covered(k), k)
        }
        // 不相关的键不在里面
        for k in ["telemetryLastActiveDay", "uiLanguage", "barEnabled", "clipHistory", "snippetExpand"] { XCTAssertFalse(covered(k), k) }
    }

    // MARK: D. 计时遥测

    func testLatencyBucketsHaveTheDesignBoundaries() {
        XCTAssertEqual([0, 249, 250, 499, 500, 999, 1000, 1999, 2000, 3999, 4000, 90000].map(LatencyBucket.launch(ms:)),
                       ["<250", "<250", "250-499", "250-499", "500-999", "500-999", "1000-1999", "1000-1999", "2000-3999", "2000-3999", "4000+", "4000+"])
        XCTAssertEqual([0, 99, 100, 149, 150, 249, 250, 399, 400, 699, 700, 5000].map(LatencyBucket.panel(ms:)),
                       ["<100", "<100", "100-149", "100-149", "150-249", "150-249", "250-399", "250-399", "400-699", "400-699", "700+", "700+"])
        XCTAssertEqual([0, 49, 50, 99, 100, 199, 200, 399, 400, 4000].map(LatencyBucket.memory(mb:)),
                       ["<50", "<50", "50-99", "50-99", "100-199", "100-199", "200-399", "200-399", "400+", "400+"])
    }

    func testTimingEventsAreWhitelistedAndCarryOnlyEnumsAndBuckets() {
        XCTAssertEqual(TelemetryEvent.allowedKeys["launch_timing"], ["phase", "bucket", "launch", "slowest"])
        XCTAssertEqual(TelemetryEvent.allowedKeys["panel_timing"], ["via", "bucket", "cold", "stage", "partial"])
        XCTAssertEqual(TelemetryEvent.allowedKeys["tool_window_timing"], ["first", "bucket"])
        XCTAssertEqual(TelemetryEvent.allowedKeys["memory_footprint"], ["bucket", "uptime"])
        for name in ["launch_timing", "panel_timing", "tool_window_timing", "memory_footprint"] {
            let keys = try! XCTUnwrap(TelemetryEvent.allowedKeys[name])
            XCTAssertFalse(keys.contains { ["text", "content", "title", "body", "app", "name", "path", "url", "ms", "mb"].contains($0) }, "\(name) 只发分档，不带原始数字和文字类键")
        }
        var events: [TelemetryEvent] = []
        for phase in [LaunchPhase.ready, .settled] { for k in [TelemetryEvent.LaunchKind.first, .normal, .upgrade] { for s in LaunchStep.allCases { events.append(.launchTiming(phase: phase, ms: 1234, launch: k, slowest: s)) } } }
        for via in [TelemetryEvent.EntryVia.hotkey, .right] { for cold in [true, false] { for st in [PanelStage.read, .build, .render] { events.append(.panelTiming(via: via, ms: 305, cold: cold, stage: st)) } } }
        events += [.toolWindowTiming(first: true, ms: 800), .toolWindowTiming(first: false, ms: 40)]
        for u in MemoryUptime.allCases { events.append(.memoryFootprint(mb: 150, uptime: u)) }
        let expected: [String: Set<String>] = [
            "phase": ["ready", "settled"], "launch": ["first", "normal", "upgrade"], "slowest": Set(LaunchStep.allCases.map(\.rawValue)),
            "via": ["hotkey", "right"], "stage": ["read", "build", "render"], "uptime": ["1h", "6h", "24h"],
            "bucket": ["<250", "250-499", "500-999", "1000-1999", "2000-3999", "4000+", "<100", "100-149", "150-249", "250-399", "400-699", "700+", "<50", "50-99", "100-199", "200-399", "400+"],
        ]
        for e in events {
            XCTAssertTrue(Set(e.properties.keys).isSubset(of: TelemetryEvent.allowedKeys[e.name] ?? []), e.name)
            for (k, v) in e.properties {
                if let allowed = expected[k] { XCTAssertTrue(allowed.contains(v as? String ?? "?"), "\(e.name).\(k)=\(v)") }
                else { XCTAssertTrue(v is Bool, "\(e.name).\(k) 只能是枚举 / 分档 / 布尔") }
            }
        }
        XCTAssertEqual(TelemetryEvent.launchTiming(phase: .ready, ms: 1300, launch: .normal, slowest: .toolsData).properties as? [String: String],
                       ["phase": "ready", "bucket": "1000-1999", "launch": "normal", "slowest": "tools_data"])
        XCTAssertEqual(TelemetryEvent.panelTiming(via: .hotkey, ms: 460, cold: false, stage: .build).properties["bucket"] as? String, "400-699")
    }

    func testLaunchTimelineAttributesTimeToTheSlowestStep() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var tl = LaunchTimeline(begin: t0)
        tl.mark(.prep, at: t0.addingTimeInterval(0.040))
        tl.mark(.store, at: t0.addingTimeInterval(0.090))
        tl.mark(.controller, at: t0.addingTimeInterval(0.110))
        tl.mark(.toolsData, at: t0.addingTimeInterval(0.310))
        tl.mark(.statusItem, at: t0.addingTimeInterval(0.330))
        tl.mark(.shortcuts, at: t0.addingTimeInterval(0.380))
        XCTAssertEqual(tl.steps.map(\.ms), [40, 50, 20, 200, 20, 50])
        XCTAssertEqual(tl.slowest, .toolsData)
        XCTAssertEqual(tl.ownCodeMs(readyAt: t0.addingTimeInterval(0.380)), 380)
        XCTAssertEqual(tl.summary, "prep=40ms store=50ms controller=20ms tools_data=200ms status_item=20ms shortcuts=50ms")
        XCTAssertEqual(LaunchTimeline(begin: t0).slowest, .other)
    }

    func testLaunchTimelineDoesNotBlamePrepForZeroOrTiedSteps() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var zero = LaunchTimeline(begin: t0)
        zero.mark(.prep, at: t0)
        zero.mark(.store, at: t0)
        zero.mark(.controller, at: t0)
        XCTAssertEqual(zero.slowest, .other, "同步段全是 0 ms 时不该说慢在 prep")
        var tied = LaunchTimeline(begin: t0)
        tied.mark(.prep, at: t0.addingTimeInterval(0.020))
        tied.mark(.store, at: t0.addingTimeInterval(0.040))
        tied.mark(.controller, at: t0.addingTimeInterval(0.060))
        XCTAssertEqual(tied.steps.map(\.ms), [20, 20, 20])
        XCTAssertEqual(tied.slowest, .controller, "并列取靠后的，别让 prep 白拿")
    }

    func testPanelStagePicksTheSlowestSegment() {
        XCTAssertEqual(PanelTiming.slowest(read: 0.30, build: 0.10, render: 0.05), .read)
        XCTAssertEqual(PanelTiming.slowest(read: 0.05, build: 0.20, render: 0.10), .build)
        XCTAssertEqual(PanelTiming.slowest(read: 0.05, build: 0.10, render: 0.20), .render)
        XCTAssertEqual(PanelTiming.slowest(read: 0.1, build: 0.1, render: 0.1), .read, "并列取靠前的")
    }

    func testMemoryScheduleSendsEachTierOnceAndSkipsStaleOnes() {
        var s = MemoryFootprintSchedule()
        XCTAssertNil(s.due(uptime: 3599))
        XCTAssertEqual(s.due(uptime: 3600), .h1)
        XCTAssertNil(s.due(uptime: 7200))
        XCTAssertEqual(s.due(uptime: 6 * 3600 + 5), .h6)
        XCTAssertNil(s.due(uptime: 10 * 3600))
        XCTAssertEqual(s.due(uptime: 25 * 3600), .h24)
        XCTAssertNil(s.due(uptime: 100 * 3600))
        var sleeper = MemoryFootprintSchedule()          // 睡了一夜醒来第一拍已经 25 小时：只记 24h，不补发 1h / 6h
        XCTAssertEqual(sleeper.due(uptime: 25 * 3600), .h24)
        XCTAssertNil(sleeper.due(uptime: 26 * 3600))
    }

    func testProcessClockReadsTheKernelStartTimeAndFootprint() throws {
        let start = try XCTUnwrap(ProcessClock.startTime())
        let age = Date().timeIntervalSince(start)
        XCTAssertGreaterThanOrEqual(age, 0)
        XCTAssertLessThan(age, 24 * 3600)
        XCTAssertGreaterThan(try XCTUnwrap(ProcessClock.footprintMB()), 0)
    }
}
