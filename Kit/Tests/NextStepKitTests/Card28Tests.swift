import XCTest
@testable import NextStepKit
@testable import ItemsCore

/// 0.28.0（卡 28）：快捷键注册表（登记、默认键、存取、清除、恢复默认、旧数据、内部 / 系统冲突）和小工具分类 + 搜索。纯逻辑。
@MainActor
final class Card28Tests: XCTestCase {
    private func suite() -> UserDefaults {
        let d = UserDefaults(suiteName: "card28-\(UUID().uuidString)")!
        return d
    }

    private let pin = PinnedEntry(id: "pin-1", kind: .url, name: "示例看板", value: "https://example.com/board")
    private let cmdSpace = HotKeySpec(keyCode: 49, modifiers: HotKeySpec.cmd)
    private let optShiftA = HotKeySpec(keyCode: 0, modifiers: HotKeySpec.option | HotKeySpec.shift)

    private func center(_ d: UserDefaults, plugins: Set<ToolPlugin> = [], pinned: [PinnedEntry] = [],
                        system: [SystemHotkey] = []) -> ShortcutCenter {
        ShortcutCenter(defaults: d, plugins: { plugins }, pinned: { pinned }, system: { system })
    }

    // MARK: 注册表

    func testRegistryCoversCoreToolsAndPinned() {
        let all = Set(ToolPlugin.allCases)
        let cmds = ShortcutRegistry.commands(ShortcutContext(plugins: all, pinned: [pin], panelEnabled: true, screenshotEnabled: true))
        let ids = Set(cmds.map(\.id))
        for id in [ShortcutID.panel, ShortcutID.call, ShortcutID.clip, ShortcutID.screenshot, ShortcutID.newNote, ShortcutID.openNotes,
                   ShortcutID.openTools, ShortcutID.openSettings, ShortcutID.ocr, ShortcutID.timerStart, ShortcutID.timerStop, ShortcutID.keepAwake,
                   ShortcutID.pinned("pin-1")] {
            XCTAssertTrue(ids.contains(id), id)
        }
        XCTAssertEqual(ids.count, cmds.count, "id 不重复")
        // 每个有快捷键的小工具都有命令；访达里选文件才用的没有
        for p in [ToolPlugin.fx, .mortgage, .tax, .json, .encoding, .hash, .uuid, .textCase, .radix, .qr, .kill, .webShortcut, .timestamp, .random] {
            XCTAssertTrue(cmds.contains { $0.owner == p }, p.rawValue)
        }
        for p in [ToolPlugin.image, .pdf, .pdfImage, .cutout, .rename] { XCTAssertFalse(cmds.contains { $0.owner == p }, "\(p.rawValue) 要先在访达里选文件，不提供快捷键") }
        // 命令都带页、组、做什么
        for c in cmds { XCTAssertFalse(c.title.isEmpty); XCTAssertFalse(c.group.isEmpty); XCTAssertFalse(c.recorderTitle.isEmpty) }
    }

    func testToolActionsFollowToolNature() {
        func action(_ p: ToolPlugin) -> ShortcutAction? {
            ShortcutRegistry.commands(ShortcutContext(plugins: [p])).first { $0.owner == p }?.action
        }
        XCTAssertEqual(action(.mortgage), .openToolsWindow(.mortgage), "有表单的日常工具：打开窗口并定位")
        XCTAssertEqual(action(.json), .panelQuery("json "), "前缀命令：叫出面板并打好关键词")
        XCTAssertEqual(action(.webShortcut), .panelQuery("bd "))
        XCTAssertEqual(action(.ocr), .recognizeClipboardImage)
        XCTAssertEqual(action(.keepAwake), .keepAwakeToggle)
        let timer = ShortcutRegistry.commands(ShortcutContext(plugins: [.timer])).filter { $0.owner == .timer }
        XCTAssertEqual(timer.map(\.action), [.timerStart, .timerStop])
    }

    func testUnloadedToolsAndOffScreenshotDoNotAppear() {
        let cmds = ShortcutRegistry.commands(ShortcutContext(plugins: [.fx], pinned: [], panelEnabled: true, screenshotEnabled: false))
        XCTAssertFalse(cmds.contains { $0.owner == .mortgage }, "没加载的小工具不出现")
        XCTAssertFalse(cmds.contains { $0.id == ShortcutID.screenshot }, "没打开截图就没有截图快捷键")
        XCTAssertFalse(cmds.contains { $0.id == ShortcutID.ocr })
        XCTAssertTrue(cmds.contains { $0.owner == .fx })
    }

    func testDefaultsKeepTodayAndNewOnesAreUnbound() {
        let d = suite()
        let store = ShortcutStore(defaults: d)
        let cmds = ShortcutRegistry.commands(ShortcutContext(plugins: Set(ToolPlugin.allCases), pinned: [pin], panelEnabled: true, screenshotEnabled: true))
        func spec(_ id: String) -> HotKeySpec? { store.spec(cmds.first { $0.id == id }!) }
        XCTAssertEqual(spec(ShortcutID.panel), .panelDefault)
        XCTAssertEqual(spec(ShortcutID.call), .default)
        XCTAssertEqual(spec(ShortcutID.clip), .clipDefault)
        for c in cmds where ![ShortcutID.panel, ShortcutID.call, ShortcutID.clip].contains(c.id) { XCTAssertNil(store.spec(c), "新增的默认不占用任何组合键：\(c.id)") }
    }

    // MARK: 存取、清除、恢复默认、旧数据

    func testSetClearResetForNewCommand() {
        let d = suite()
        let store = ShortcutStore(defaults: d)
        let c = ShortcutRegistry.commands(ShortcutContext()).first { $0.id == ShortcutID.newNote }!
        store.set(id: c.id, optShiftA)
        XCTAssertEqual(store.spec(c), optShiftA)
        XCTAssertTrue(store.isCustom(c))
        // 各自一对新键，不碰旧键
        XCTAssertNotNil(d.object(forKey: "shortcut.newNote.code"))
        XCTAssertNil(d.object(forKey: BarSettings.hotkeyCodeKey))
        store.clear(id: c.id, default: c.defaultSpec)
        XCTAssertNil(store.spec(c))
        XCTAssertFalse(store.isCustom(c))
        store.set(id: c.id, optShiftA); store.reset(id: c.id)
        XCTAssertNil(store.spec(c))
    }

    func testClearAndResetForCommandsWithDefaults() {
        let d = suite()
        let store = ShortcutStore(defaults: d)
        let c = ShortcutRegistry.commands(ShortcutContext()).first { $0.id == ShortcutID.clip }!
        store.clear(id: c.id, default: c.defaultSpec)
        XCTAssertNil(store.spec(c), "清除后不再有快捷键，不会读回默认")
        store.set(id: c.id, optShiftA)
        XCTAssertEqual(store.spec(c), optShiftA, "再录一个就生效")
        store.clear(id: c.id, default: c.defaultSpec)
        store.reset(id: c.id)
        XCTAssertEqual(store.spec(c), .clipDefault, "恢复默认")
        XCTAssertFalse(store.isCustom(c))
    }

    func testLegacyKeysReadAsIsAndWriteBack() {
        let d = suite()
        // 旧版写下的四个键（粘贴列表 ⌃⌥B、手动呼出 ⌃⌥M、面板 ⌥⌘空格、截图 ⌥⇧A）
        d.set(11, forKey: BarSettings.clipHotkeyCodeKey); d.set(Int(HotKeySpec.control | HotKeySpec.option), forKey: BarSettings.clipHotkeyModsKey)
        d.set(46, forKey: BarSettings.hotkeyCodeKey); d.set(Int(HotKeySpec.control | HotKeySpec.option), forKey: BarSettings.hotkeyModsKey)
        d.set(49, forKey: BarSettings.panelHotkeyCodeKey); d.set(Int(HotKeySpec.option | HotKeySpec.cmd), forKey: BarSettings.panelHotkeyModsKey)
        d.set(0, forKey: BarSettings.screenshotHotkeyCodeKey); d.set(Int(HotKeySpec.option | HotKeySpec.shift), forKey: BarSettings.screenshotHotkeyModsKey)
        let store = ShortcutStore(defaults: d)
        let cmds = ShortcutRegistry.commands(ShortcutContext(screenshotEnabled: true))
        func spec(_ id: String) -> HotKeySpec? { store.spec(cmds.first { $0.id == id }!) }
        XCTAssertEqual(spec(ShortcutID.clip), HotKeySpec(keyCode: 11, modifiers: HotKeySpec.control | HotKeySpec.option))
        XCTAssertEqual(spec(ShortcutID.call)?.keyCode, 46)
        XCTAssertEqual(spec(ShortcutID.panel), HotKeySpec(keyCode: 49, modifiers: HotKeySpec.option | HotKeySpec.cmd))
        XCTAssertEqual(spec(ShortcutID.screenshot), optShiftA)
        // 写回也走旧键：旧代码（BarSettings）读得到
        store.set(id: ShortcutID.clip, HotKeySpec(keyCode: 5, modifiers: HotKeySpec.cmd))
        XCTAssertEqual(BarSettings(defaults: d).clipHotkey, HotKeySpec(keyCode: 5, modifiers: HotKeySpec.cmd))
    }

    func testRemovedPinnedForgetsItsKey() {
        let d = suite()
        let store = ShortcutStore(defaults: d)
        store.set(id: ShortcutID.pinned("pin-1"), optShiftA)
        store.forget(id: ShortcutID.pinned("pin-1"))
        XCTAssertNil(d.object(forKey: "shortcut.pinned.pin-1.code"))
    }

    // MARK: 冲突

    func testInternalConflictIsRejectedAndNotSaved() {
        let d = suite()
        let c = center(d)
        // 新建笔记想用 ⌥空格 = 随手面板的默认键
        let r = c.trySet(ShortcutID.newNote, .panelDefault)
        XCTAssertEqual(r, .rejected(.command(id: ShortcutID.panel, title: "随手面板")))
        XCTAssertEqual(ShortcutConflict.command(id: "x", title: "随手面板").message, "和「随手面板」撞了")
        XCTAssertNil(c.spec(ShortcutID.newNote), "撞了不保存")
        // 不撞的正常保存
        XCTAssertEqual(c.trySet(ShortcutID.newNote, optShiftA), .saved(systemConflict: nil))
        XCTAssertEqual(c.spec(ShortcutID.newNote), optShiftA)
        // 再让另一个用同一个键：被拒，提示叫出的是「新建笔记」
        XCTAssertEqual(c.trySet(ShortcutID.openNotes, optShiftA), .rejected(.command(id: ShortcutID.newNote, title: "新建笔记")))
    }

    func testRecordingTheSameKeyAgainOnTheSameCommandIsFine() {
        let c = center(suite())
        XCTAssertEqual(c.trySet(ShortcutID.clip, .clipDefault), .saved(systemConflict: nil), "自己和自己不算撞")
    }

    func testSystemConflictIsReportedButStillSaved() {
        let sys = [SystemHotkey(id: 64, name: "系统搜索", spec: cmdSpace)]
        let c = center(suite(), system: sys)
        XCTAssertEqual(c.trySet(ShortcutID.openSettings, cmdSpace), .saved(systemConflict: "系统搜索"), "有人故意要覆盖系统的，允许保存")
        XCTAssertEqual(c.spec(ShortcutID.openSettings), cmdSpace)
        let board = c.board()
        XCTAssertEqual(board.currentConflict(of: ShortcutID.openSettings), .system("系统搜索"))
        XCTAssertEqual(ShortcutConflict.system("系统搜索").message, "和系统的「系统搜索」撞了")
        XCTAssertTrue(ShortcutConflict.system("x").isSystem)
    }

    func testInternalConflictBeatsSystemAndPanelOffFreesItsKey() {
        let d = suite()
        let sys = [SystemHotkey(id: 1, name: "某系统键", spec: .panelDefault)]
        let c = center(d, system: sys)
        XCTAssertEqual(c.board().conflict(of: ShortcutID.newNote, using: .panelDefault), .command(id: ShortcutID.panel, title: "随手面板"), "注册表内的先报")
        BarSettings(defaults: d).panelHotkeyEnabled = false
        XCTAssertEqual(c.board().conflict(of: ShortcutID.newNote, using: .panelDefault), .system("某系统键"), "面板关着，它的键不算占用")
    }

    func testOldDataThatAlreadyCollidesIsFlaggedAndOnlyFirstRegisters() {
        let d = suite()
        // 老数据：粘贴列表被改成了和手动呼出一样的键
        ShortcutStore(defaults: d).set(id: ShortcutID.clip, .default)
        let board = center(d).board()
        XCTAssertEqual(board.currentConflict(of: ShortcutID.clip), .command(id: ShortcutID.call, title: "对选中文字直接出动作列表"))
        let reg = board.registrable()
        XCTAssertNotNil(reg[ShortcutID.call]); XCTAssertNil(reg[ShortcutID.clip], "同一个键只让排在前面的登记")
    }

    func testRegistrableSkipsInvalidAndEmpty() {
        let d = suite()
        ShortcutStore(defaults: d).set(id: ShortcutID.newNote, HotKeySpec(keyCode: 0, modifiers: HotKeySpec.shift))      // 只带 ⇧：会吃掉正常打字
        let reg = center(d).board().registrable()
        XCTAssertNil(reg[ShortcutID.newNote])
        XCTAssertNil(reg[ShortcutID.openNotes])
    }

    func testPinnedAndToolCommandsParticipateInConflicts() {
        let c = center(suite(), plugins: [.fx], pinned: [pin])
        XCTAssertEqual(c.trySet(ShortcutID.pinned("pin-1"), optShiftA), .saved(systemConflict: nil))
        XCTAssertEqual(c.trySet(ShortcutID.tool(.fx), optShiftA), .rejected(.command(id: "pinned.pin-1", title: "示例看板")))
        XCTAssertEqual(c.board().command(ShortcutID.pinned("pin-1"))?.action, .openPinned("pin-1"))
    }

    func testCenterClearAndReset() {
        let c = center(suite())
        c.clear(ShortcutID.panel)
        XCTAssertNil(c.spec(ShortcutID.panel))
        c.reset(ShortcutID.panel)
        XCTAssertEqual(c.spec(ShortcutID.panel), .panelDefault)
        XCTAssertNil(c.spec(ShortcutID.screenshot), "截图默认没有键")
    }

    // MARK: 系统快捷键读取

    func testSystemHotkeysParse() {
        let dict: [String: Any] = [
            "64": ["enabled": true, "value": ["parameters": [32, 49, 1_048_576], "type": "standard"]],       // ⌘空格
            "60": ["enabled": 1, "value": ["parameters": [32, 49, 262_144], "type": "standard"]],            // ⌃空格
            "28": ["enabled": true, "value": ["parameters": [51, 20, 1_179_648], "type": "standard"]],        // ⇧⌘3
            "61": ["enabled": false, "value": ["parameters": [32, 49, 786_432], "type": "standard"]],         // 关着的不算
            "98": ["enabled": true, "value": ["parameters": [65535, 65535, 0], "type": "standard"]],          // 没有键码
            "x": ["enabled": true],
        ]
        let list = SystemHotkeys.parse(dict)
        XCTAssertEqual(list.map(\.id), [28, 60, 64])
        XCTAssertEqual(list.first { $0.id == 64 }?.spec, cmdSpace)
        XCTAssertEqual(list.first { $0.id == 64 }?.name, "系统搜索")
        XCTAssertEqual(list.first { $0.id == 60 }?.spec, HotKeySpec(keyCode: 49, modifiers: HotKeySpec.control))
        XCTAssertEqual(list.first { $0.id == 28 }?.spec, HotKeySpec(keyCode: 20, modifiers: HotKeySpec.shift | HotKeySpec.cmd))
        XCTAssertEqual(SystemHotkeys.name(99_999), "系统快捷键")
    }

    func testLiveSystemReadDoesNotCrash() {
        _ = SystemHotkeys.live()
    }

    // MARK: 设置搜索

    func testEveryShortcutIsSearchableByFunctionNameAndByShortcutWord() {
        let items = ZapthenSettingsIndex.items
        // 每条核心命令的录制器都有一条设置项，落在正确的页，并且能跳到那一行
        let expected: [(String, SettingsRootView.Page, String)] = [
            ("面板快捷键", .panel, ShortcutID.panel), ("粘贴列表快捷键", .clipboard, ShortcutID.clip), ("截图快捷键", .clipboard, ShortcutID.screenshot),
            ("新建笔记快捷键", .notes, ShortcutID.newNote), ("打开笔记窗口快捷键", .notes, ShortcutID.openNotes),
            ("打开小工具窗口快捷键", .tools, ShortcutID.openTools), ("打开设置快捷键", .general, ShortcutID.openSettings),
        ]
        for (title, page, id) in expected {
            let it = items.first { $0.title == title }
            XCTAssertEqual(it?.page, page, title)
            XCTAssertEqual(it?.focus, ShortcutID.focus(id), title)
            XCTAssertTrue(it?.aliases.contains("快捷键") ?? false, title)
        }
        XCTAssertTrue(items.contains { $0.title == "对选中文字直接出动作列表" && $0.page == .selection && $0.focus == ShortcutID.focus(ShortcutID.call) })
        XCTAssertTrue(items.contains { $0.title == "全部快捷键" && $0.page == .shortcuts && $0.focus == SettingsFocus.shortcutsOverview })
        // 每个有快捷键的小工具都有「xx 的快捷键」，跳到工具那一行
        for p in ToolPlugin.allCases where !p.shortcutSpecs.isEmpty {
            XCTAssertTrue(items.contains { $0.page == (p.ownSettingsPage ?? .tools) && $0.focus == p.rawValue && $0.aliases.contains("快捷键") }, p.rawValue)
        }
        // 搜「快捷键」列出全部，不被每组 5 条截断
        let rows = PanelSearch.run(query: "快捷键", sources: PanelSearchSources(apps: [], settings: []))
        let titles = rows.filter { $0.kind == .zapthenSettings }.map(\.title)
        XCTAssertGreaterThanOrEqual(titles.count, 10, "搜「快捷键」列出全部")
        XCTAssertTrue(titles.contains("新建笔记快捷键") || titles.contains("面板快捷键"))
        // 功能名搜得到
        let note = PanelSearch.run(query: "新建笔记快捷键", sources: PanelSearchSources(apps: [], settings: []))
        XCTAssertTrue(note.contains { $0.title == "新建笔记快捷键" })
        let fx = PanelSearch.run(query: "汇率", sources: PanelSearchSources(apps: [], settings: []))
        XCTAssertTrue(fx.contains { $0.title == "汇率换算 的快捷键" || $0.title == "汇率换算" })
    }

    func testPinnedShortcutIsSearchable() {
        let d = UserDefaults.standard
        let saved = d.data(forKey: PinnedEntryStore.key)
        defer { if let saved { d.set(saved, forKey: PinnedEntryStore.key) } else { d.removeObject(forKey: PinnedEntryStore.key) } }
        PinnedEntryStore().save([pin])
        let it = ZapthenSettingsIndex.shortcutItems.first { $0.title == "示例看板 的快捷键" }
        XCTAssertEqual(it?.page, .panel)
        XCTAssertEqual(it?.focus, "shortcut.pinned.pin-1")
    }

    // MARK: 遥测

    func testTelemetryEventsAreWhitelistedAndCarryNoContent() {
        let events: [TelemetryEvent] = [
            .shortcutEdit(action: .set, conflict: .system), .shortcutUsed(command: "tool.fx"), .shortcutUsed(command: "pinned.abc"), .shortcutUsed(command: "newNote"),
            .toolFilter(via: .category, surface: .window),
        ]
        for e in events { XCTAssertTrue(Set(e.properties.keys).isSubset(of: TelemetryEvent.allowedKeys[e.name]!), e.name) }
        XCTAssertEqual(TelemetryEvent.shortcutEdit(action: .clear, conflict: .none).properties as? [String: String], ["action": "clear", "conflict": "none"])
        XCTAssertEqual(TelemetryEvent.shortcutUsed(command: "tool.mortgage").properties["command"] as? String, "tool", "不带工具名")
        XCTAssertEqual(TelemetryEvent.shortcutUsed(command: "pinned.8F3A").properties["command"] as? String, "pinned", "不带条目 id")
        XCTAssertEqual(TelemetryEvent.shortcutUsed(command: "timer.start").properties["command"] as? String, "timer_start")
        XCTAssertEqual(TelemetryEvent.toolFilter(via: .enabledOnly, surface: .settings).properties as? [String: String], ["via": "enabled_only", "surface": "settings"])
    }

    // MARK: 小工具分类

    func testEveryPluginIsInExactlyOneCategoryAndWindowToolsMapToo() {
        let grouped = ToolCategory.allCases.flatMap { ToolPlugin.plugins(in: $0) }
        XCTAssertEqual(Set(grouped), Set(ToolPlugin.allCases))
        XCTAssertEqual(grouped.count, ToolPlugin.allCases.count)
        XCTAssertEqual(ToolPlugin.fx.category, .calc)
        XCTAssertEqual(ToolPlugin.holiday.category, .dateTime)
        XCTAssertEqual(ToolPlugin.timer.category, .timer)
        XCTAssertEqual(ToolPlugin.ocr.category, .image)
        XCTAssertEqual(ToolPlugin.rename.category, .file)
        XCTAssertEqual(ToolPlugin.webShortcut.category, .resident)
        XCTAssertEqual(ToolPlugin.json.category, .developer)
        XCTAssertEqual(ToolID.dev.category, .developer)
        XCTAssertEqual(ToolID.calc.category, .calc)
        for t in ToolID.allCases where t != .dev && t != .calc { XCTAssertEqual(t.category, ToolPlugin(rawValue: t.rawValue)?.category, t.rawValue) }
        XCTAssertEqual(ToolCategory.populated.map(\.title), ["计算", "日期时间", "计时", "图片", "文件", "文本", "常驻", "健康", "系统", "行情", "网络", "趣味", "开发者"], "页签顺序和名字（0.36.0：新增的文本 / 系统 / 行情三类还没有插件，空类不显示，所以页签用 populated；0.38.0 行情、0.40.0 系统、0.41.0 文本各有了第一批插件，页签里各多一个）")
    }

    private let all = ToolPlugin.allCases
    private func names(_ q: String, enabled: Set<ToolPlugin> = []) -> [ToolPlugin] {
        ToolFilter(query: q).apply(all, isEnabled: { enabled.contains($0) })
    }

    func testSearchChinesePinyinInitialsEnglishAndExampleSentences() {
        XCTAssertTrue(names("汇率").contains(.fx), "中文名 / 别名")
        XCTAssertTrue(names("hl").contains(.fx), "拼音首字母：汇率 = hl")
        XCTAssertLessThanOrEqual(names("hl").count, 3, "首字母不把列表塞满")
        XCTAssertTrue(names("fangdai").contains(.mortgage), "全拼")
        XCTAssertTrue(names("mortgage").contains(.mortgage), "英文")
        XCTAssertTrue(names("MORTGAGE").contains(.mortgage), "不分大小写")
        XCTAssertTrue(names("md5").contains(.hash), "英文别名")
        XCTAssertTrue(names("到元旦几天").contains(.date), "示例句")
        XCTAssertTrue(names("100 美元").contains(.fx), "示例句里的数字也认")
        XCTAssertTrue(names("倒计时").contains(.timer), "试试那一句")
        XCTAssertEqual(names("   "), all, "空搜索 = 全部")
        XCTAssertTrue(names("zzzzqq").isEmpty)
    }

    func testCategoryOnlyEnabledAndCounts() {
        let on: Set<ToolPlugin> = [.fx, .mortgage, .date]
        let isOn: (ToolPlugin) -> Bool = { on.contains($0) }
        var f = ToolFilter()
        XCTAssertFalse(f.isActive)
        f.category = .calc
        XCTAssertEqual(Set(f.apply(all, isEnabled: isOn)), Set(ToolPlugin.plugins(in: .calc)))
        f.onlyEnabled = true
        XCTAssertEqual(Set(f.apply(all, isEnabled: isOn)), [.fx, .mortgage], "分类 + 只看已开启")
        XCTAssertTrue(f.isActive)
        // 页签数字：不按分类过滤，但套上搜索和「只看已开启」
        let counts = ToolFilter(onlyEnabled: true).counts(all, isEnabled: isOn)
        XCTAssertEqual(counts.all, 3)
        XCTAssertEqual(counts.count(.calc), 2); XCTAssertEqual(counts.count(.dateTime), 1); XCTAssertEqual(counts.count(.developer), 0)
        let plain = ToolFilter().counts(all)
        XCTAssertEqual(plain.all, ToolPlugin.allCases.count)
        XCTAssertEqual(ToolCategory.allCases.reduce(0) { $0 + plain.count($1) }, plain.all, "各分类数量相加 = 全部")
        XCTAssertEqual(plain.count(.calc), ToolPlugin.plugins(in: .calc).count)
        // 搜索也影响数字
        XCTAssertEqual(ToolFilter(query: "hl").counts(all).all, names("hl").count)
        // 选中的分类和筛选结果一致
        for c in ToolCategory.allCases { XCTAssertEqual(ToolFilter(category: c).apply(all).count, plain.count(c)) }
    }

    func testEmptyResultsAndClearing() {
        let f = ToolFilter(query: "zzzzqq", category: .calc, onlyEnabled: true)
        XCTAssertTrue(f.apply(all, isEnabled: { _ in true }).isEmpty)
        XCTAssertEqual(ToolFilter.none, ToolFilter())
        XCTAssertFalse(ToolFilter.none.isActive)
    }

    func testWindowUsesTheSameCategoriesAndSearch() {
        let d = suite()
        let plugins = ToolPluginsModel(store: ToolPluginStore(defaults: d))
        for p in [ToolPlugin.fx, .mortgage, .date, .json] { plugins.set(p, true) }
        let model = ToolsWindowModel(store: ToolsPrefsStore(defaults: d), calc: CalcPadModel(), plugins: plugins, history: ToolHistoryStore(defaults: d), context: { ToolContext.live() })
        XCTAssertEqual(model.visibleOrder.last, .calc)
        XCTAssertEqual(model.availableCategories, [.calc, .dateTime, .developer], "窗口只列有工具的分类")
        XCTAssertTrue(model.showsCategoryTabs)
        XCTAssertEqual(model.categoryCounts.all, model.visibleOrder.count)
        model.category = .dateTime
        XCTAssertEqual(model.filteredOrder, [.date])
        model.category = nil
        model.filter = "hl"
        XCTAssertEqual(model.filteredOrder, [.fx], "同一个搜索逻辑：拼音首字母")
        model.filter = "房贷"
        XCTAssertEqual(model.filteredOrder, [.mortgage])
        model.filter = "到元旦"
        XCTAssertEqual(model.filteredOrder, [.date], "示例句")
        XCTAssertEqual(model.categoryCounts.count(.dateTime), 1, "页签数字跟着搜索走")
        XCTAssertEqual(model.categoryCounts.count(.calc), 0)
        model.filter = ""
        model.category = .developer
        XCTAssertEqual(model.filteredOrder, [.dev])
    }

    func testWindowWithOnlyFreeCalcHasNoTabs() {
        let d = suite()
        let model = ToolsWindowModel(store: ToolsPrefsStore(defaults: d), calc: CalcPadModel(), plugins: ToolPluginsModel(store: ToolPluginStore(defaults: d)),
                                     history: ToolHistoryStore(defaults: d), context: { ToolContext.live() })
        XCTAssertFalse(model.showsCategoryTabs)
    }
}
