import XCTest
import SwiftUI
import ItemsCore
@testable import NextStepKit

// 0.56.0 设置分页重排：有自己一页的工具，所有路都到那一页；菜单栏页的图标分组。
@MainActor
final class SettingsPagesTests: XCTestCase {
    func testOwnPages() {
        XCTAssertEqual(ToolPlugin.menuBarTidy.ownSettingsPage, .menubar)
        XCTAssertEqual(ToolPlugin.quotes.ownSettingsPage, .quotes)
        XCTAssertEqual(ToolPlugin.web.ownSettingsPage, .web)
        XCTAssertEqual(ToolPlugin.health.ownSettingsPage, .health)
        XCTAssertNil(ToolPlugin.timer.ownSettingsPage)
    }

    func testNavigatorRoutesToOwnPage() {
        let n = SettingsNavigator()
        n.go(.tools, focus: .quotes)
        XCTAssertEqual(n.page, .quotes); XCTAssertNil(n.focusPlugin)
        n.open(.tools, focus: "quotes#alert")
        XCTAssertEqual(n.page, .quotes); XCTAssertNil(n.focusPlugin)
        XCTAssertEqual(n.focusRow, ToolLifecycle.anchorKey(.quotes, "alert"))
        n.open(.tools, focus: "web#add")
        XCTAssertEqual(n.page, .web)
        XCTAssertEqual(n.focusRow, ToolLifecycle.anchorKey(.web, "add"))
        n.open(.tools, focus: "web")
        XCTAssertEqual(n.page, .web)
        n.open(.tools, focus: "timer")
        XCTAssertEqual(n.page, .tools); XCTAssertEqual(n.focusPlugin, .timer)
    }

    func testEverySidebarPageHasIcon() {
        for p in SettingsRootView.Page.allCases { XCTAssertTrue(ZIcon.has("sidebar." + p.rawValue), p.rawValue) }
    }

    func testSplitByDivider() {
        let a = MenuBarIcon(id: "/a.app", name: "A", x: 100), b = MenuBarIcon(id: "/b.app", name: "B", x: 300)
        let list = MenuBarIconSplit.split([b, a], dividerX: 200)
        XCTAssertEqual(list.hidden, [a]); XCTAssertEqual(list.shown, [b])
        XCTAssertEqual(MenuBarIconSplit.split([b, a], dividerX: nil).shown, [a, b])
    }

    func testCollapsedUsesRememberedButNotWhatCameBack() {
        let a = MenuBarIcon(id: "/a.app", name: "A", x: 100), b = MenuBarIcon(id: "/b.app", name: "B", x: 300)
        let list = MenuBarIconSplit.merge(visible: [b], remembered: [a, b])
        XCTAssertEqual(list.shown, [b]); XCTAssertEqual(list.hidden, [a])
    }

    func testOuterApp() {
        XCTAssertEqual(MenuBarIconSplit.outerApp("/Applications/Lark.app/Contents/Frameworks/Lark Helper.app/"), "/Applications/Lark.app")
        XCTAssertEqual(MenuBarIconSplit.outerApp("/Applications/Stash.app/"), "/Applications/Stash.app")
    }

    func testStateRemembersHiddenAcrossCollapse() async {
        let defaults = UserDefaults(suiteName: "tidy.\(UUID())")!
        let a = MenuBarIcon(id: "/a.app", name: "A", x: 100), b = MenuBarIcon(id: "/b.app", name: "B", x: 300)
        let state = MenuBarTidyState(defaults: defaults, reader: { ([a, b], 200, true) })
        state.refresh()
        for _ in 0..<50 where state.icons.hidden.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(state.icons.hidden, [a])

        let collapsed = MenuBarTidyState(defaults: defaults, collapsed: true, reader: { ([b], nil, true) })
        collapsed.refresh()
        for _ in 0..<50 where collapsed.icons.shown.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(collapsed.icons.shown, [b]); XCTAssertEqual(collapsed.icons.hidden, [a])
    }

    func testMoveRunsMoverAndRefreshes() async {
        let defaults = UserDefaults(suiteName: "tidy.\(UUID())")!
        let a = MenuBarIcon(id: "/a.app", name: "A", x: 100)
        let state = MenuBarTidyState(defaults: defaults, icons: MenuBarIconList(shown: [a]), reader: { ([a], 50, true) }, mover: { id, hidden in
            XCTAssertEqual(id, "/a.app"); XCTAssertTrue(hidden); return .failed
        })
        var arranged: [Bool] = []
        state.onArrange = { arranged.append($0) }
        state.move(id: "/a.app", toHidden: true)
        XCTAssertEqual(arranged, [true], "挪之前先进调整状态：菜单栏上只留细线")
        XCTAssertEqual(state.movingID, "/a.app")
        for _ in 0..<300 where state.movingID != nil { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(state.movingID)
        XCTAssertEqual(state.lastMoveFailure, .failed)
    }

    func testMoveIgnoresSameGroup() {
        let a = MenuBarIcon(id: "/a.app", name: "A", x: 100)
        let state = MenuBarTidyState(defaults: UserDefaults(suiteName: "tidy.\(UUID())")!, icons: MenuBarIconList(shown: [a]), reader: { ([], nil, true) }, mover: { _, _ in .moved })
        state.move(id: "/a.app", toHidden: false)
        XCTAssertNil(state.movingID)
    }

    func testSpacingWritesOnlyWhenChosenAndRestores() {
        final class Box: @unchecked Sendable { var v: [String: Int] = [:]; var writes = 0 }
        let box = Box()
        let store = MenuBarSpacingStore(read: { box.v[$0] }, write: { k, val in box.writes += 1; box.v[k] = val })
        let state = MenuBarTidyState(defaults: UserDefaults(suiteName: "tidy.\(UUID())")!, reader: { ([], nil, true) }, mover: { _, _ in .moved }, spacingStore: store)
        XCTAssertEqual(state.spacing, .system); XCTAssertEqual(box.writes, 0, "打开页面不写系统设置")
        state.setSpacing(.tight)
        XCTAssertEqual(box.v, [MenuBarSpacing.spacingKey: 6, MenuBarSpacing.paddingKey: 4]); XCTAssertTrue(state.spacingChanged)
        XCTAssertEqual(store.current, .tight)
        state.setSpacing(.system)
        XCTAssertTrue(box.v.isEmpty, "系统默认 = 删掉两个键")
        XCTAssertEqual(MenuBarSpacing.from(spacing: 7, padding: 7), .system, "别的工具写的值不认作我们的档位")
    }

    func testMoverSidesAndDropPoint() {
        let d = CGRect(x: 100, y: 0, width: 14, height: 24)
        XCTAssertTrue(MenuBarIconMover.wrongSide(CGRect(x: 200, y: 0, width: 30, height: 24), d, toHidden: true))
        XCTAssertFalse(MenuBarIconMover.wrongSide(CGRect(x: 40, y: 0, width: 30, height: 24), d, toHidden: true))
        XCTAssertTrue(MenuBarIconMover.wrongSide(CGRect(x: 40, y: 0, width: 30, height: 24), d, toHidden: false))
        XCTAssertLessThan(MenuBarIconMover.dropX(d, toHidden: true, attempt: 1), d.minX)
        XCTAssertGreaterThan(MenuBarIconMover.dropX(d, toHidden: false, attempt: 1), d.maxX)
    }

    func testRenderNewPages() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-s56-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        let saved = Localizer.languageOverride
        defer { Localizer.languageOverride = saved }
        let sample = MenuBarIconList(
            shown: [MenuBarIcon(id: "/System/Applications/Calendar.app", name: "Calendar", x: 1), MenuBarIcon(id: "/System/Applications/Notes.app", name: "Notes", x: 2)],
            hidden: [MenuBarIcon(id: "/System/Applications/Music.app", name: "Music", x: 0), MenuBarIcon(id: "/System/Applications/Maps.app", name: "Maps", x: 0),
                     MenuBarIcon(id: "/System/Applications/Photos.app", name: "Photos", x: 0), MenuBarIcon(id: "/System/Applications/Mail.app", name: "Mail", x: 0)])
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let suite = UserDefaults(suiteName: "zapthen.s56.\(UUID().uuidString)")!
            suite.set(true, forKey: OnboardingState.doneKey)
            let toolStore = ToolPluginStore(defaults: suite)
            let plugins = ToolPluginsModel(store: toolStore)
            for p in [ToolPlugin.menuBarTidy, .quotes, .web, .health, .systemReadout, .fx] { plugins.set(p, true) }
            let clip = ClipboardSettingsModel(store: store, vault: MemoryVault(), defaults: suite)
            func root(_ page: SettingsRootView.Page) -> SettingsRootView {
                SettingsRootView(make: { SettingsView(section: $0, defaults: suite, login: nil, update: nil, hasCredential: { _ in true }, packReady: true,
                                                      packStatus: { true }, clipboard: clip, rightTapConflicts: { [] }, onboarding: false) },
                                 model: ActionsSettingsModel(store: ActionConfigStore(url: dir.appendingPathComponent("\(lang)-actions.json")), defaults: suite),
                                 library: ExtensionLibraryModel(store: ExtensionCatalogStore(cacheURL: dir.appendingPathComponent("\(lang)-ext.json"), fetch: { _ in throw URLError(.notConnectedToInternet) })),
                                 ai: AIAccessModel(store: store, helperPath: "/Applications/Zapthen.app/Contents/Helpers/zapthen-mcp"), page: page,
                                 permissions: PermissionsModel(initial: [:], autoRefresh: false), tryPanel: { _ in }, plugins: plugins)
            }
            for dark in [false, true] {
                for page in [SettingsRootView.Page.menubar, .quotes, .web, .tools] {
                    try RenderHarness.capture(root(page), dark: dark, lang: lang, name: "root-" + page.rawValue, subdir: "设置分页")
                }
                let live = sample.shown.map { MenuBarIcon(id: $0.id, name: $0.name, x: 300) } + sample.hidden
                let state = MenuBarTidyState(defaults: suite, icons: sample, reader: { (live, 200, true) })
                try RenderHarness.capture(MenuBarSettingsPage(plugins: plugins, state: state).frame(width: 594, height: 680).background(ZapthenStyle.pageBackground),
                                          dark: dark, lang: lang, name: "menubar-sample", subdir: "设置分页")
            }
        }
    }
}
