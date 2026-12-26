import XCTest
@testable import NextStepKit
@testable import ItemsCore

private final class Capture29: TelemetrySink {
    var events: [(String, [String: Any])] = []
    func send(event: String, properties: [String: Any]) { events.append((event, properties)) }
    func flush() {}
}

/// 0.29.0（卡 29）：保留键（⌘Z 等）拒绝 / 启动清理，新功能清单，「这次更新」、场景提示、「新」标记、新装「试试」轮换，
/// 首页提示行预算，遥测白名单，新装三步。纯逻辑，时钟与 defaults 都注入。
@MainActor
final class Card29Tests: XCTestCase {
    private func suite() -> UserDefaults { UserDefaults(suiteName: "card29-\(UUID().uuidString)")! }
    private let day0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let cur = "0.29.0"

    private func center(_ d: UserDefaults, system: [SystemHotkey] = []) -> ShortcutCenter {
        ShortcutCenter(defaults: d, plugins: { [] }, pinned: { [] }, system: { system })
    }

    private func spec(_ code: UInt32, _ mods: UInt32) -> HotKeySpec { HotKeySpec(keyCode: code, modifiers: mods) }

    // MARK: A. 保留键

    func testReservedTableCoversEverySystemEditAndWindowKey() {
        let cmd = HotKeySpec.cmd, shift = HotKeySpec.shift
        // 键码 → 动作名（简体中文）
        let expected: [(UInt32, String)] = [(6, "撤销"), (7, "剪切"), (8, "复制"), (9, "粘贴"), (0, "全选"), (1, "保存"), (12, "退出"), (13, "关闭窗口"),
                                            (3, "查找"), (45, "新建"), (17, "新建标签页"), (35, "打印"), (31, "打开"), (4, "隐藏"), (46, "最小化"), (43, "打开设置"), (48, "切换 App")]
        Localizer.languageOverride = "zh-Hans"
        for (code, name) in expected {
            XCTAssertEqual(ReservedShortcuts.name(spec(code, cmd)), name, "⌘ + 键码 \(code)")
            XCTAssertNotNil(ReservedShortcuts.name(spec(code, cmd | shift)), "⌘⇧ + 键码 \(code)")
        }
        XCTAssertEqual(ReservedShortcuts.name(spec(6, cmd | shift)), "重做", "⌘⇧Z 是重做")
    }

    func testReservedLeavesSpaceAndOtherModifiersAlone() {
        XCTAssertNil(ReservedShortcuts.name(spec(49, HotKeySpec.cmd)), "⌘空格属系统冲突，可以保存")
        XCTAssertNil(ReservedShortcuts.name(spec(6, HotKeySpec.control | HotKeySpec.option)), "⌃⌥Z 没问题")
        XCTAssertNil(ReservedShortcuts.name(spec(6, HotKeySpec.cmd | HotKeySpec.option)), "⌘⌥Z 不在表里")
        XCTAssertNil(ReservedShortcuts.name(spec(6, HotKeySpec.cmd | HotKeySpec.control)))
        XCTAssertNil(ReservedShortcuts.name(spec(18, HotKeySpec.cmd)), "⌘1 不在表里")
        XCTAssertNil(ReservedShortcuts.name(spec(6, HotKeySpec.option)))
    }

    func testRecorderRejectsReservedAndNothingIsSaved() {
        Localizer.languageOverride = "zh-Hans"
        let d = suite(), c = center(d)
        let res = c.trySet(ShortcutID.call, spec(6, HotKeySpec.cmd))
        XCTAssertEqual(res, .rejected(.reserved("撤销")))
        XCTAssertEqual(ShortcutConflict.reserved("撤销").message, "这是各个 App 都在用的「撤销」，不能用作快捷键")
        XCTAssertNil(d.object(forKey: BarSettings.hotkeyCodeKey), "拒绝后不写任何键")
        XCTAssertEqual(c.spec(ShortcutID.call), HotKeySpec.default, "仍是默认键")
        XCTAssertEqual(c.trySet(ShortcutID.call, spec(6, HotKeySpec.cmd | HotKeySpec.shift)), .rejected(.reserved("重做")))
        // ⌘空格 照旧：撞系统的允许保存
        let sys = [SystemHotkey(id: 64, name: "系统搜索", spec: spec(49, HotKeySpec.cmd))]
        XCTAssertEqual(center(suite(), system: sys).trySet(ShortcutID.call, spec(49, HotKeySpec.cmd)), .saved(systemConflict: "系统搜索"))
    }

    func testBoardNeverRegistersAReservedKeyEvenIfStored() {
        let d = suite(), c = center(d)
        c.store.set(id: ShortcutID.call, spec(6, HotKeySpec.cmd))                // 老数据 / defaults write 写进来的
        XCTAssertNil(c.board().registrable()[ShortcutID.call], "命中保留表的不向系统登记")
        XCTAssertEqual(c.board().currentConflict(of: ShortcutID.call), .reserved(ReservedShortcuts.name(spec(6, HotKeySpec.cmd))!))
    }

    /// 作者 本机的真实情况：hotkeyCode=6、hotkeyMods=256（⌘Z）
    func testLaunchPurgeClearsOldReservedKeyAndLeavesANotice() {
        Localizer.languageOverride = "zh-Hans"
        let d = suite(), c = center(d)
        d.set(6, forKey: BarSettings.hotkeyCodeKey); d.set(256, forKey: BarSettings.hotkeyModsKey)
        d.set(UInt32(0), forKey: "shortcut.newNote.code"); d.set(Int(HotKeySpec.control | HotKeySpec.option), forKey: "shortcut.newNote.mods")      // 另一个正常的键不动
        let fixes = c.purgeReserved()
        XCTAssertEqual(fixes.count, 1)
        XCTAssertEqual(fixes[0].commandID, ShortcutID.call)
        XCTAssertEqual(fixes[0].display, "⌘Z")
        XCTAssertEqual(fixes[0].name, "撤销")
        XCTAssertNil(d.object(forKey: BarSettings.hotkeyCodeKey), "defaults 里该键已清")
        XCTAssertNil(d.object(forKey: BarSettings.hotkeyModsKey))
        XCTAssertNil(c.spec(ShortcutID.call), "清掉以后不再有这个键（不退回默认，免得又悄悄换了一个）")
        XCTAssertNil(c.board().registrable()[ShortcutID.call])
        XCTAssertNotNil(c.spec(ShortcutID.newNote), "别的键不受影响")
        XCTAssertEqual(fixes[0].notice, "之前设的 ⌘Z 会挡住「撤销」，已经停用，请重新录一个")
        XCTAssertEqual(ReservedFixStore(defaults: d).fix(for: ShortcutID.call), fixes[0])
        XCTAssertTrue(c.purgeReserved().isEmpty, "第二次启动什么也不再清")
        // 保留恢复默认的能力
        c.reset(ShortcutID.call)
        XCTAssertEqual(c.spec(ShortcutID.call), HotKeySpec.default)
        // 重新录一个合法键：提示消失
        XCTAssertEqual(c.trySet(ShortcutID.call, spec(45, HotKeySpec.control | HotKeySpec.shift)), .saved(systemConflict: nil))
        XCTAssertNil(ReservedFixStore(defaults: d).fix(for: ShortcutID.call))
    }

    func testPurgeAlsoCoversPanelAndToolShortcuts() {
        let d = suite()
        let c = ShortcutCenter(defaults: d, plugins: { [.json] }, pinned: { [] }, system: { [] })
        c.store.set(id: ShortcutID.panel, spec(8, HotKeySpec.cmd))
        c.store.set(id: ShortcutID.tool(.json), spec(9, HotKeySpec.cmd | HotKeySpec.shift))
        let fixes = c.purgeReserved()
        XCTAssertEqual(Set(fixes.map(\.commandID)), [ShortcutID.panel, ShortcutID.tool(.json)])
        XCTAssertNil(c.spec(ShortcutID.panel))
    }

    func testReservedFixIsTheFirstItemOfTheNewsPage() {
        Localizer.languageOverride = "zh-Hans"
        let d = suite()
        ShortcutCenter.shared = center(d)
        d.set(6, forKey: BarSettings.hotkeyCodeKey); d.set(256, forKey: BarSettings.hotkeyModsKey)
        ShortcutCenter.shared.purgeReserved()
        let state = WhatsNewState(defaults: d, current: cur, now: { self.day0 })
        state.bootstrap(lastVersion: "0.28.0", existingUser: true)
        let page = WhatsNewPageModel.make(state: state)
        XCTAssertEqual(page.items.first?.id, "reserved-fix")
        XCTAssertTrue(page.items.first?.isFix == true)
        XCTAssertEqual(page.items.first?.text, "已停用会挡住「撤销」的快捷键 ⌘Z，请重新设一个")
        XCTAssertEqual(state.pickBanner(BannerContext())?.text, "已停用会挡住「撤销」的快捷键 ⌘Z", "首页那一行先说这件事")
    }

    // MARK: B. 新功能清单

    func testVersionCompare() {
        XCTAssertTrue(AppVersion.less("0.9.0", "0.10.0"))
        XCTAssertTrue(AppVersion.less("0.28.0", "0.29.0"))
        XCTAssertFalse(AppVersion.less("0.29.0", "0.29.0"))
        XCTAssertEqual(AppVersion.compare("0.29", "0.29.0"), .orderedSame)
    }

    func testManifestHasCurrentVersionAndIsWellFormed() {
        Localizer.languageOverride = "zh-Hans"
        let all = FeatureManifest.all
        XCTAssertTrue(all.contains { $0.version == "0.44.0" }, "当前版本在清单里至少有一条（没有新功能就在卡里写「本版无新功能」）")
        XCTAssertEqual(Set(all.map(\.id)).count, all.count, "功能 id 不重复")
        for e in all {
            XCTAssertFalse(e.text.isEmpty, e.id)
            XCTAssertTrue((1...3).contains(e.importance), e.id)
            XCTAssertFalse(AppVersion.less("0.71.0", e.version), "\(e.id) 的版本不能比当前还新")   // 0.42.0：每日一点卡的清单条目版本是 0.42.0（0.41.0 文本取色钉住、0.40.0 系统包、0.39.0 网站面板、0.38.0 行情）（project.yml 的版本号由 0.42 统一改）
            XCTAssertFalse(AppVersion.less(e.version, "0.17.0"), "\(e.id) 清单从 0.17.0 起")
            XCTAssertLessThanOrEqual(e.text.count, 32, "\(e.id) 一句话要放得进首页一行")
        }
        // 0.17～0.30 每个有用户可见功能的版本都有条目
        let versions = Set(all.map(\.version))
        for v in ["0.17.0", "0.18.0", "0.19.0", "0.20.0", "0.21.0", "0.22.0", "0.23.0", "0.24.0", "0.26.0", "0.27.0", "0.28.0", "0.29.0", "0.30.0", "0.31.0", "0.32.0", "0.33.0"] { XCTAssertTrue(versions.contains(v), v) }
    }

    func testManifestTextsExistInAllEightLanguages() {
        for lang in ["zh-Hans", "zh-Hant", "en", "ja", "ko", "de", "fr", "es"] {
            Localizer.languageOverride = lang
            for e in FeatureManifest.all {
                XCTAssertFalse(e.text.isEmpty, "\(lang) \(e.id)")
                XCTAssertLessThanOrEqual(e.text.count, lang.hasPrefix("zh") ? 36 : 64, "\(lang) \(e.id) 放不进首页一行：\(e.text)")
            }
            for t in TryTip.all { XCTAssertLessThanOrEqual(t.text.count, lang.hasPrefix("zh") ? 36 : 64, "\(lang) \(t.id)：\(t.text)") }
            if lang != "zh-Hans" {
                let zh = FeatureManifest.all.map(\.text)
                Localizer.languageOverride = "zh-Hans"
                let zhTexts = FeatureManifest.all.map(\.text)
                Localizer.languageOverride = lang
                for (t, z) in zip(zh, zhTexts) where lang != "zh-Hant" { XCTAssertNotEqual(t, z, "\(lang) 没翻译：\(z)") }
            }
        }
        Localizer.languageOverride = "zh-Hans"
    }

    func testEveryTryActionPointsAtARealPlace() {
        for e in FeatureManifest.all {
            if case .setting(let page, let focus) = e.tryAction, let focus {
                let plugin = ToolPlugin(rawValue: focus)
                let known: Set<String> = [SettingsFocus.pinnedGroup, SettingsFocus.shortcutsOverview, SettingsFocus.whatsNewTips, SettingsFocus.releaseNotes,
                                          SettingsFocus.fallbackGroup, SettingsFocus.menuGroup, SettingsFocus.clipTags]
                XCTAssertTrue(plugin != nil || known.contains(focus), "\(e.id) 跳转锚点 \(focus) 不认识")
                if let plugin { XCTAssertEqual(page, plugin.ownSettingsPage ?? .tools, e.id) }
            }
            for m in e.marks { XCTAssertTrue(ToolPlugin(rawValue: m.id) != nil || m.page == .general || m.page == .shortcuts || m.id == SettingsFocus.pinnedGroup || [SettingsFocus.fallbackGroup, SettingsFocus.menuGroup, SettingsFocus.clipTags].contains(m.id) || m.id == SettingsFocus.shelfGroup || m.id == SettingsFocus.searchSources, "\(e.id) 的标记 \(m.id)") }
        }
        for t in TipTrigger.allCases { XCTAssertTrue(FeatureManifest.all.contains { $0.trigger == t }, "场景 \(t) 至少接一个功能") }
        XCTAssertGreaterThanOrEqual(Set(FeatureManifest.all.compactMap(\.trigger)).count, 3, "场景提示至少接三个")
    }

    func testPendingMergesAcrossVersionsAndKeepsTopFive() {
        // 从 0.27 升上来：只有 0.28、0.29 的
        let a = FeatureManifest.pending(after: "0.27.0", upTo: cur)
        XCTAssertEqual(Set(a.map(\.id)), ["shortcuts", "tool-categories", "whats-new"])
        XCTAssertEqual(a.first?.id, "shortcuts", "重要度高的在前")
        // 从 0.16.0 跨多个版本：合并后取前 5，按重要度，再按版本新旧
        let b = FeatureManifest.pending(after: "0.16.0", upTo: cur)
        XCTAssertEqual(b.count, 5)
        XCTAssertEqual(b.map(\.importance), b.map(\.importance).sorted(by: >))
        XCTAssertEqual(b.filter { $0.importance == 3 }.map(\.version), b.filter { $0.importance == 3 }.map(\.version).sorted { AppVersion.less($1, $0) }, "同重要度新版本在前")
        XCTAssertGreaterThan(FeatureManifest.pendingCount(after: "0.16.0", upTo: cur), 5)
        XCTAssertTrue(FeatureManifest.pending(after: cur, upTo: cur).isEmpty)
        // 当前版本之后的条目不会提前出现
        XCTAssertTrue(FeatureManifest.pending(after: "0.16.0", upTo: "0.17.0").allSatisfy { $0.version == "0.17.0" })
    }

    // MARK: 状态：新装 / 升级

    private func state(_ d: UserDefaults, at offset: TimeInterval = 0) -> WhatsNewState {
        WhatsNewState(defaults: d, current: cur, now: { self.day0.addingTimeInterval(offset) })
    }

    func testFreshInstallRecordsCurrentVersionAndShowsNoNews() {
        let d = suite(), s = state(d)
        s.bootstrap(lastVersion: nil, existingUser: false)
        XCTAssertTrue(s.isFresh)
        XCTAssertEqual(s.seenVersion, cur, "首次运行把已看过的版本记成当前版本")
        XCTAssertFalse(s.hasPending, "新装用户不显示「这次更新」")
        XCTAssertTrue(s.pendingEntries.isEmpty)
        XCTAssertTrue(s.pagesWithNew().isEmpty, "新装没有「新」标记")
    }

    func testUpgradeKeepsNewsUntilSeenOrThreeOpens() {
        let d = suite(), s = state(d)
        s.bootstrap(lastVersion: "0.27.0", existingUser: true)
        XCTAssertFalse(s.isFresh)
        XCTAssertEqual(s.baseVersion, "0.27.0")
        XCTAssertEqual(s.seenVersion, "0.27.0")
        XCTAssertTrue(s.hasPending)
        // 再启动一次（同一版本）不重置
        s.bootstrap(lastVersion: cur, existingUser: true)
        XCTAssertEqual(s.baseVersion, "0.27.0")
        XCTAssertTrue(s.hasPending)
        XCTAssertFalse(s.noteBannerOpen()); XCTAssertFalse(s.noteBannerOpen())
        XCTAssertTrue(s.hasPending, "前两次还在")
        XCTAssertTrue(s.noteBannerOpen(), "第 3 次打开面板后自动消失")
        XCTAssertFalse(s.hasPending)
        XCTAssertEqual(s.seenVersion, cur)
        // 看过之后「新」标记仍按 14 天走（升级前的版本还在）
        XCTAssertEqual(s.baseVersion, "0.27.0")
    }

    func testMarkSeenAndLegacyUserWithoutVersionRecord() {
        let d = suite(), s = state(d)
        s.bootstrap(lastVersion: nil, existingUser: true)            // 关了遥测的老用户：没有版本记录
        XCTAssertEqual(s.baseVersion, WhatsNewState.legacyFloor)
        XCTAssertTrue(s.hasPending)
        s.markSeen()
        XCTAssertFalse(s.hasPending)
    }

    func testSkippingSeveralVersionsMergesTheLists() {
        let d = suite(), s = state(d)
        s.bootstrap(lastVersion: "0.20.0", existingUser: true)
        XCTAssertEqual(s.pendingEntries.count, 5)
        XCTAssertTrue(s.pendingEntries.allSatisfy { AppVersion.less("0.20.0", $0.version) })
        XCTAssertGreaterThan(s.pendingTotal, 5)
        // 升级后又升级：上次没看过的并进来
        let d2 = suite(), s2 = WhatsNewState(defaults: d2, current: "0.29.0", now: { self.day0 })
        s2.bootstrap(lastVersion: "0.27.0", existingUser: true)
        let s3 = WhatsNewState(defaults: d2, current: "0.30.0", now: { self.day0 })
        s3.bootstrap(lastVersion: "0.29.0", existingUser: true)
        XCTAssertEqual(s3.seenVersion, "0.27.0", "没看过的不丢")
        XCTAssertEqual(s3.baseVersion, "0.29.0")
    }

    // MARK: 场景提示

    func testTipFiresOnceForFeatureAndAtMostOncePerDay() {
        let d = suite(), s = state(d)
        s.bootstrap(lastVersion: "0.20.0", existingUser: true)
        let none: Set<ToolPlugin> = []
        let pdf = s.tipCandidate(.finderPDF, enabledPlugins: none)
        XCTAssertEqual(pdf?.id, "finder-pdf")
        XCTAssertNil(s.tipCandidate(.finderPDF, enabledPlugins: [.pdf]), "小工具已加载，面板里本来就有那一行，不提示")
        s.recordTipShown("finder-pdf")
        XCTAssertNil(s.tipCandidate(.finderPDF, enabledPlugins: none), "每个功能只提一次")
        XCTAssertNil(s.tipCandidate(.clipboardImage, enabledPlugins: none), "全局每天最多一次")
        let nextDay = state(d, at: 86_400 + 60)
        XCTAssertEqual(nextDay.tipCandidate(.clipboardImage, enabledPlugins: none)?.id, "ocr", "第二天可以提另一个")
        XCTAssertNil(nextDay.tipCandidate(.finderPDF, enabledPlugins: none))
    }

    func testTipRespectsSwitchUsageAndUpgradeBase() {
        let d = suite(), s = state(d)
        s.bootstrap(lastVersion: "0.28.0", existingUser: true)
        XCTAssertNil(s.tipCandidate(.finderPDF, enabledPlugins: []), "0.24 的功能对从 0.28 升上来的人不算新")
        let d2 = suite(), s2 = state(d2)
        s2.bootstrap(lastVersion: "0.20.0", existingUser: true)
        s2.tipsEnabled = false
        XCTAssertNil(s2.tipCandidate(.finderPDF, enabledPlugins: []), "「提示我新功能」关了就不提")
        XCTAssertNil(s2.pickBanner(BannerContext(finderPDF: true)), "关了以后首页也不加任何提示行")
        s2.tipsEnabled = true
        s2.markUsed(.pdf)
        XCTAssertNil(s2.tipCandidate(.finderPDF, enabledPlugins: []), "已经用过就不提")
    }

    func testFreshInstallGetsTipsForAnyFeature() {
        let d = suite(), s = state(d)
        s.bootstrap(lastVersion: nil, existingUser: false)
        XCTAssertEqual(s.tipCandidate(.finderImage, enabledPlugins: [])?.id, "finder-image")
    }

    func testScreenshotKeyTriggerWindow() {
        let d = suite(), s = state(d)
        s.bootstrap(lastVersion: "0.20.0", existingUser: true)
        XCTAssertFalse(s.screenshotRecentlyPressed)
        s.noteScreenshotUI()
        XCTAssertTrue(s.screenshotRecentlyPressed)
        let b = s.pickBanner(BannerContext())
        XCTAssertEqual(b?.kind, .tip)
        XCTAssertEqual(b?.featureID, "screenshot")
        XCTAssertFalse(s.screenshotRecentlyPressed, "提示过一次就清掉")
        let later = state(suite(), at: 0)
        later.bootstrap(lastVersion: "0.20.0", existingUser: true)
        later.noteScreenshotUI()
        XCTAssertFalse(state(later.defaults, at: WhatsNewState.screenshotWindow + 5).screenshotRecentlyPressed, "过了十分钟不再算")
    }

    func testBannerPriorityTipThenNewsThenTry() {
        // 升级用户：场景提示 > 这次更新
        let d = suite(), s = state(d)
        s.bootstrap(lastVersion: "0.20.0", existingUser: true)
        XCTAssertEqual(s.pickBanner(BannerContext(finderPDF: true))?.kind, .tip)
        XCTAssertEqual(s.pickBanner(BannerContext(finderPDF: true))?.kind, .news, "今天提示过了，回到「这次更新」")
        // 新装：没有 news，有 try
        let f = state(suite()); f.bootstrap(lastVersion: nil, existingUser: false)
        XCTAssertEqual(f.pickBanner(BannerContext())?.kind, .tryIt)
        // 看过以后的升级用户：什么也不加
        let g = state(suite()); g.bootstrap(lastVersion: "0.28.0", existingUser: true); g.markSeen()
        XCTAssertNil(g.pickBanner(BannerContext()))
    }

    // MARK: 新装第一周「试试」

    func testTryRotationOnePerDayUsedAbilitiesSkippedAndExpires() {
        let d = suite()
        let s0 = state(d); s0.bootstrap(lastVersion: nil, existingUser: false)
        let day1 = s0.tryTip()
        XCTAssertEqual(day1?.id, "try-calc")
        XCTAssertEqual(state(d, at: 3600).tryTip()?.id, "try-calc", "同一天再开面板还是同一条（每天最多 1 条）")
        // 当天用掉了 → 当天不再出别的
        state(d).markUsed(.calc)
        XCTAssertNil(state(d, at: 7200).tryTip())
        // 第二天：下一条没用过的
        XCTAssertEqual(state(d, at: 86_400 + 60).tryTip()?.id, "try-fx")
        state(d).markUsed(.fx)
        XCTAssertEqual(state(d, at: 2 * 86_400 + 60).tryTip()?.id, "try-note")
        XCTAssertEqual(state(d, at: 3 * 86_400 + 60).tryTip()?.id, "try-finder")
        XCTAssertEqual(state(d, at: 4 * 86_400 + 60).tryTip()?.id, "try-shot")
        // 第一周之后不再出
        XCTAssertNil(state(d, at: 8 * 86_400).tryTip())
        // 关了提示 / 升级用户 都没有
        let off = state(suite()); off.bootstrap(lastVersion: nil, existingUser: false); off.tipsEnabled = false
        XCTAssertNil(off.tryTip())
        let up = state(suite()); up.bootstrap(lastVersion: "0.27.0", existingUser: true)
        XCTAssertNil(up.tryTip())
    }

    func testTryRowNeverAppearsOnceEverythingIsUsed() {
        let d = suite(), s = state(d)
        s.bootstrap(lastVersion: nil, existingUser: false)
        for k in [UsageKey.calc, .fx, .note, .finderFile, .screenshot] { s.markUsed(k) }
        XCTAssertNil(s.tryTip())
    }

    // MARK: 设置里的「新」标记

    func testNewMarksNeutralViewedOrExpireAfterFourteenDays() {
        let d = suite(), s = state(d)
        s.bootstrap(lastVersion: "0.27.0", existingUser: true)
        XCTAssertTrue(s.showsNew(SettingsFocus.shortcutsOverview))
        XCTAssertTrue(s.showsNew(SettingsFocus.whatsNewTips))
        XCTAssertFalse(s.showsNew(ToolPlugin.pdf.rawValue), "0.24 的行对从 0.27 升上来的人不算新")
        XCTAssertEqual(s.pagesWithNew(), [.general, .shortcuts], "侧栏「通用」「快捷键」有小圆点")
        s.markViewed(SettingsFocus.shortcutsOverview)
        XCTAssertFalse(s.showsNew(SettingsFocus.shortcutsOverview), "看过就消失")
        XCTAssertTrue(s.showsNew(SettingsFocus.whatsNewTips))
        s.markViewed(SettingsFocus.whatsNewTips); s.markViewed(SettingsFocus.releaseNotes)
        XCTAssertTrue(s.pagesWithNew().isEmpty, "这一页的「新」都看过了，圆点也消失")
        // 14 天后不论有没有看过都消失
        let d2 = suite(), a = state(d2)
        a.bootstrap(lastVersion: "0.27.0", existingUser: true)
        XCTAssertTrue(state(d2, at: 13 * 86_400).showsNew(SettingsFocus.shortcutsOverview))
        XCTAssertFalse(state(d2, at: 15 * 86_400).showsNew(SettingsFocus.shortcutsOverview))
        XCTAssertTrue(state(d2, at: 15 * 86_400).pagesWithNew().isEmpty)
    }

    func testBigJumpMarksToolsRowsAndTheToolsPage() {
        let d = suite(), s = state(d)
        s.bootstrap(lastVersion: "0.20.0", existingUser: true)
        XCTAssertTrue(s.showsNew(ToolPlugin.pdf.rawValue))
        XCTAssertTrue(s.showsNew(ToolPlugin.keepAwake.rawValue))
        XCTAssertTrue(s.pagesWithNew().contains(.tools))
    }

    // MARK: 用到了：本机记账 + 自然试用

    func testNaturalUseIsRecordedLocallyAndCountsAsTried() {
        let d = suite()
        let s = state(d); s.bootstrap(lastVersion: "0.20.0", existingUser: true)
        let t = Telemetry(defaults: d)
        t.currentVersion = cur
        let sink = Capture29(); t.sink = sink
        t.track(.noteCreate(via: .panel))
        XCTAssertTrue(s.isUsed(.note), "用过就记在本机")
        XCTAssertTrue(s.hasTried("notes-markdown"))
        let tried = sink.events.filter { $0.0 == "whats_new" }
        XCTAssertEqual(tried.count, 1)
        XCTAssertEqual(tried[0].1["action"] as? String, "tried")
        XCTAssertEqual(tried[0].1["id"] as? String, "notes-markdown")
        t.track(.noteCreate(via: .panel))
        XCTAssertEqual(sink.events.filter { $0.0 == "whats_new" }.count, 1, "同一个功能只算一次")
        // 遥测关了，本机记账照样走
        let d2 = suite(); let t2 = Telemetry(defaults: d2); t2.currentVersion = cur; t2.enabled = false
        t2.track(.screenshotTaken(via: .hotkey))
        XCTAssertTrue(state(d2).isUsed(.screenshot))
    }

    func testNewInstallUseDoesNotEmitWhatsNewTried() {
        let d = suite()
        let s = state(d); s.bootstrap(lastVersion: nil, existingUser: false)
        let t = Telemetry(defaults: d); t.currentVersion = cur
        let sink = Capture29(); t.sink = sink
        t.track(.noteCreate(via: .panel))
        XCTAssertTrue(sink.events.filter { $0.0 == "whats_new" }.isEmpty)
        XCTAssertTrue(s.isUsed(.note), "但新装的「试试」要知道他用过了")
    }

    // MARK: 遥测

    func testTelemetryEventsAreWhitelistedAndCarryOnlyIds() {
        let events: [TelemetryEvent] = [.whatsNew(action: .shown, id: "list"), .whatsNew(action: .tried, id: "ocr"), .whatsNew(action: .dismissed, id: "reserved-fix"),
                                        .tip(action: .acted, id: "finder-pdf"), .tip(action: .shown, id: "try-calc"), .onboardingStep(step: .clip),
                                        .settingChange(field: .whatsNewTips, value: "off"), .shortcutEdit(action: .set, conflict: .reserved)]
        for e in events {
            let allowed = TelemetryEvent.allowedKeys[e.name]
            XCTAssertNotNil(allowed, e.name)
            XCTAssertTrue(Set(e.properties.keys).isSubset(of: allowed ?? []), "\(e.name) \(e.properties)")
        }
        XCTAssertEqual(TelemetryEvent.whatsNew(action: .tried, id: "ocr").properties["id"] as? String, "ocr")
        XCTAssertEqual(TelemetryEvent.whatsNew(action: .tried, id: "用户的文件名.pdf").properties["id"] as? String, "other", "不在清单里的 id 一律记 other")
        XCTAssertEqual(TelemetryEvent.tip(action: .shown, id: "/Users/x/a.pdf").properties["id"] as? String, "other")
        XCTAssertEqual(TelemetryEvent.onboardingStep(step: .bar).properties["step"] as? String, "bar")
        XCTAssertEqual(TelemetryEvent.shortcutEdit(action: .set, conflict: .reserved).properties["conflict"] as? String, "reserved", "只记撞的是保留键，不记具体组合")
    }

    func testOnboardingStepsNeedRealCompletionAndFireOnce() {
        let d = suite()
        let t = Telemetry.shared
        let before = t.sink
        let sink = Capture29(); t.sink = sink
        defer { t.sink = before }
        let p = OnboardingProgress(defaults: d)
        XCTAssertTrue(p.done.isEmpty)
        XCTAssertTrue(p.mark(.bar))
        XCTAssertFalse(p.mark(.bar), "重复做不重复记")
        XCTAssertFalse(p.allDone)
        p.mark(.panel); p.mark(.clip)
        XCTAssertTrue(p.allDone)
        XCTAssertEqual(sink.events.filter { $0.0 == "onboarding_step" }.map { $0.1["step"] as? String }, ["bar", "panel", "clip"])
        p.reset()
        XCTAssertTrue(p.done.isEmpty)
    }

    // MARK: 首页提示行

    private func inputs(banner: HomeBanner?, many: Bool) -> EntryInputs {
        var i = EntryInputs(clipboard: .init(text: "下周三下午三点和示例公司的产品评审会", changedAt: day0.addingTimeInterval(-5)),
                            clipActions: [.translate, .ask, .flomo],
                            selection: many ? "示例选中文字" : nil, selectionActions: [.translate],
                            page: many ? EntryPage(target: .web(url: "https://example.com/post", title: "示例文章"), source: .current, app: "com.apple.Safari") : nil,
                            installedBrowsers: BrowserCatalog.all,
                            recentNotes: many ? (0..<3).map { ItemRecord(id: "n\($0)", kind: .note, text: "示例笔记 \($0)", created: day0.addingTimeInterval(-Double($0) * 3600)) } : [])
        if many { i.toolRecents = (0..<4).map { ToolShortcut(id: "t\($0)", tool: .mortgage, values: [:], title: "房贷 300 万 30 年 \($0)", answer: "13,471", plain: "13471", isFavorite: false) } }
        i.banner = banner
        return i
    }

    private let news = HomeBanner(kind: .news, featureID: "shortcuts", text: "截图等每个功能都能自己设快捷键", tryAction: .none)
    private let tryIt = HomeBanner(kind: .tryIt, featureID: "try-calc", text: "打一个算式", tryAction: .panel("12*3+4"))

    func testBannerLineStaysInsideSixLinesTwoHeadersAndSkipsDigits() {
        Localizer.languageOverride = "zh-Hans"
        for banner in [nil, news, tryIt] as [HomeBanner?] {
            for many in [true, false] {
                let m = EntryModel(inputs(banner: banner, many: many), now: day0)
                XCTAssertLessThanOrEqual(m.lines.count, HomeLayout.lineLimit, "行数 \(String(describing: banner?.kind)) \(many)")
                XCTAssertLessThanOrEqual(HomeLayout.headers(m.lines).count, 2)
                XCTAssertEqual(m.lines.map(\.id), Array(m.lines.indices))
                let digits = m.lines.filter { $0.primary.zone != .banner }.compactMap(\.digit)
                XCTAssertEqual(digits, Array(1...max(1, digits.count)).prefix(digits.count).map { $0 }, "数字键只给真正的行")
                XCTAssertEqual(m.lines.filter { $0.primary.zone == .banner }.count, banner == nil ? 0 : 1, "同一次最多一行提示")
            }
        }
        let top = EntryModel(inputs(banner: news, many: true), now: day0)
        XCTAssertEqual(top.lines.first?.primary.zone, .banner, "这次更新排在眼前最上面")
        XCTAssertEqual(top.lines.first?.title, "新：截图等每个功能都能自己设快捷键")
        XCTAssertNil(top.lines.first?.digit)
        XCTAssertEqual(top.lines.count, 6)
        let bottom = EntryModel(inputs(banner: tryIt, many: true), now: day0)
        XCTAssertEqual(bottom.lines.last?.primary.zone, .banner, "试试排在最后")
        XCTAssertEqual(bottom.lines.last?.title, "试试：打一个算式")
        XCTAssertEqual(bottom.lines.count, 6)
        XCTAssertFalse(top.rows.contains { $0.zone == .banner }, "提示行不进搜索与数字直选的 rows")
    }

    func testChoosingTheBannerGoesToOnBannerNotOnChoose() {
        let m = EntryModel(inputs(banner: news, many: false), now: day0)
        var gotBanner: HomeBanner?
        var gotRow = false
        m.onBanner = { gotBanner = $0 }
        m.onChoose = { _, _ in gotRow = true }
        m.homeChoose(.line(0))
        XCTAssertEqual(gotBanner?.kind, .news)
        XCTAssertFalse(gotRow)
    }

    // MARK: 面板里的「这次更新」小页

    func testNewsPageNavigationTryAndDismiss() {
        Localizer.languageOverride = "zh-Hans"
        let d = suite()
        let st = state(d); st.bootstrap(lastVersion: "0.27.0", existingUser: true)
        let model = EntryModel(inputs(banner: news, many: false), now: day0)
        let home = PanelHomeModel(entry: model)
        home.news = st
        var opened: (SettingsRootView.Page, String?)?
        home.onOpenSetting = { opened = ($0, $1) }
        // 回车在「这次更新」那一行 → 展开小页
        XCTAssertTrue(home.handle(HomeKey(keyCode: 36)))
        let page = try! XCTUnwrap(home.newsPage)
        XCTAssertEqual(page.items.map(\.id), ["shortcuts", "whats-new", "tool-categories"], "重要度同级时新版本在前")
        XCTAssertEqual(page.rows.count, 5, "三条 + 查看全部 + 知道了")
        // ↓ 到第一条以外，↩ 试试 = 跳设置那一行
        XCTAssertTrue(home.handle(HomeKey(keyCode: 36)))
        XCTAssertEqual(opened?.0, .shortcuts)
        XCTAssertEqual(opened?.1, SettingsFocus.shortcutsOverview)
        XCTAssertTrue(st.hasTried("shortcuts"))
        // 走到「知道了」回车
        for _ in 0..<4 { _ = home.handle(HomeKey(keyCode: 125)) }
        XCTAssertEqual(page.current, .ok)
        _ = home.handle(HomeKey(keyCode: 36))
        XCTAssertNil(home.newsPage)
        XCTAssertFalse(st.hasPending, "知道了以后不再出现")
    }

    func testNewsPageEscDismissesAndTypingYieldsToSearch() {
        let d = suite()
        let st = state(d); st.bootstrap(lastVersion: "0.27.0", existingUser: true)
        let home = PanelHomeModel(entry: EntryModel(inputs(banner: news, many: false), now: day0))
        home.news = st
        home.openNews()
        XCTAssertNotNil(home.newsPage)
        home.query = "a"
        XCTAssertNil(home.newsPage, "开始打字，小页让位给搜索结果")
        XCTAssertTrue(st.hasPending, "没点知道了就还在")
        home.query = ""
        home.openNews()
        XCTAssertTrue(home.handle(HomeKey(keyCode: 53)))
        XCTAssertNil(home.newsPage)
        XCTAssertFalse(st.hasPending, "Esc 等于知道了")
    }

    func testPanelTryFillsTheSearchBoxAndTipActsLikeTry() {
        let st = state(suite()); st.bootstrap(lastVersion: "0.20.0", existingUser: true)
        let b = HomeBanner(kind: .tip, featureID: "ocr", text: "x", tryAction: .setting(.tools, focus: "ocr"))
        let home = PanelHomeModel(entry: EntryModel(inputs(banner: b, many: false), now: day0))
        home.news = st
        var opened: (SettingsRootView.Page, String?)?
        home.onOpenSetting = { opened = ($0, $1) }
        home.bannerChosen(b)
        XCTAssertEqual(opened?.0, .tools); XCTAssertEqual(opened?.1, "ocr")
        XCTAssertTrue(st.hasTried("ocr"))
        home.bannerChosen(HomeBanner(kind: .tryIt, featureID: "try-calc", text: "x", tryAction: .panel("12*3+4")))
        XCTAssertEqual(home.query, "12*3+4", "面板例句填进搜索框，不模拟键鼠")
    }

    // MARK: 内置更新说明

    func testReleaseNotesBundledAndLanguageSelected() {
        let zh = ReleaseNotes.all(language: "zh-Hans"), en = ReleaseNotes.all(language: "en")
        XCTAssertFalse(zh.isEmpty)
        XCTAssertEqual(zh.map(\.version), en.map(\.version))
        XCTAssertEqual(zh.first?.version, "0.70.0", "最新一版在最前")
        XCTAssertTrue(zh.contains { $0.version == "0.28.0" })
        let zhText = zh.first { $0.version == "0.28.0" }!.items.joined()
        let enText = en.first { $0.version == "0.28.0" }!.items.joined()
        XCTAssertTrue(zhText.contains("快捷键"))
        XCTAssertFalse(enText.unicodeScalars.contains { $0.value > 0x4E00 && $0.value < 0x9FFF }, "英文界面读英文说明")
        XCTAssertEqual(ReleaseNotes.all(language: "ja").first?.items, en.first?.items, "非中文界面读英文")
    }

    func testSettingsSearchFindsTheNewSettings() {
        let titles = ZapthenSettingsIndex.items
        XCTAssertTrue(titles.contains { $0.focus == SettingsFocus.whatsNewTips && $0.page == .general })
        XCTAssertTrue(titles.contains { $0.focus == SettingsFocus.releaseNotes && $0.page == .general })
    }
}
