import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 0.43.0 卡 44：工具生命周期约定（入口 / 设置 / 收起）。全程 `presenter: .offscreen`，不上屏、不碰真实剪贴板和 作者 的设置。
@MainActor
final class Card44Tests: XCTestCase {
    override func setUp() { Localizer.languageOverride = "zh-Hans" }
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private func suite(_ tag: String = "c44") -> UserDefaults { UserDefaults(suiteName: "\(tag).\(UUID().uuidString)")! }

    private func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    // MARK: 一、外部点击判定（纯函数）

    func testOutsideClickJudge() {
        let frame = CGRect(x: 100, y: 100, width: 400, height: 300)
        func click(_ down: CGPoint, _ up: CGPoint, travel: CGFloat? = nil, composing: Bool = false) -> Bool {
            OutsideClick.shouldDismiss(ClickSample(down: down, up: up, travel: travel, composing: composing), protected: [frame])
        }
        XCTAssertTrue(click(pt(10, 10), pt(10, 10)), "在小窗外点一下：收起")
        XCTAssertTrue(click(pt(10, 10), pt(12, 11)), "松手时只挪了 2 pt：还算点击")
        XCTAssertFalse(click(pt(200, 200), pt(200, 200)), "点在小窗里：不收")
        XCTAssertFalse(click(pt(10, 10), pt(300, 300)), "外面按下、里面松手（拖进来）：不收")
        XCTAssertFalse(click(pt(10, 10), pt(30, 10)), "移动 20 pt 是拖动（从访达往小窗里拖图片）：不收")
        XCTAssertFalse(click(pt(10, 10), pt(10, 10), travel: 40), "拖出去又拖回原地也是拖动：不收")
        XCTAssertTrue(click(pt(10, 10), pt(14, 10)), "恰好 4 pt：不算拖动（超过 4 才算）")
        XCTAssertFalse(click(pt(10, 10), pt(15, 10)), "5 pt：算拖动")
        XCTAssertFalse(click(pt(10, 10), pt(10, 10), composing: true), "输入法组字中（点候选字在系统看来是点了外面）：不收")
        // 菜单栏图标不在护着的区域里 = 外面，点它也收
        let statusItem = CGRect(x: 1300, y: 880, width: 28, height: 22)
        XCTAssertTrue(OutsideClick.shouldDismiss(ClickSample(down: pt(1310, 890), up: pt(1310, 890)), protected: [frame]), "点 Zapthen 自己的菜单栏图标也算外面")
        XCTAssertFalse(statusItem.intersects(frame))
    }

    func testPanelKeepsItsTwoExceptions() {
        XCTAssertTrue(OutsideClick.panelClosesOnOutside(mode: .home, aiGenerating: false))
        XCTAssertTrue(OutsideClick.panelClosesOnOutside(mode: .list, aiGenerating: false))
        XCTAssertFalse(OutsideClick.panelClosesOnOutside(mode: .ask(.ask), aiGenerating: false, askStaysOpen: true), "对话模式只有 Esc / ✕ 才关")
        XCTAssertTrue(OutsideClick.panelClosesOnOutside(mode: .ask(.translate), aiGenerating: false, askStaysOpen: false), "没追问过的翻译：点外面可以关")
        XCTAssertFalse(OutsideClick.panelClosesOnOutside(mode: .ai, aiGenerating: true), "AI 生成中只有 Esc 能取消")
        XCTAssertTrue(OutsideClick.panelClosesOnOutside(mode: .ai, aiGenerating: false), "AI 生成完了：点外面可以关")
    }

    @MainActor
    func testOnlyConversationsStayOpen() async throws {
        let translate = AskModel(kind: .translate, client: FakeStreamer(pieces: ["你好"]), initialMessages: [])
        XCTAssertFalse(translate.staysOpen, "翻译刚弹出：点外面就关")
        translate.start()
        while translate.isStreaming { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(translate.lastAnswer, "你好")
        XCTAssertFalse(translate.staysOpen, "翻译出了结果、没追问：点外面就关")
        translate.followUp = "  "
        XCTAssertFalse(translate.staysOpen, "追问框里只有空格不算")
        translate.followUp = "换个说法"
        XCTAssertTrue(translate.staysOpen, "追问打到一半：不关，免得丢字")
        translate.sendFollowUp()
        XCTAssertTrue(translate.staysOpen, "追问过 = 对话")
        translate.cancel()

        XCTAssertTrue(AskModel(kind: .ask, client: FakeStreamer(pieces: ["x"]), initialMessages: []).staysOpen, "问一下照旧留着")
        let failed = AskModel(kind: .ask, client: FakeStreamer(pieces: [], failure: LLMError.noAPIKey), initialMessages: [])
        failed.start()
        while failed.isStreaming { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertFalse(failed.staysOpen, "对话出错：点外面可以关")
    }

    func testMonitorEmitsSampleOnMouseUpOnly() {
        var loc = pt(0, 0)
        var got: [ClickSample] = []
        let m = OutsideClickMonitor(location: { loc }, composing: { false }, onClick: { got.append($0) })
        m.handle(type: .leftMouseUp, button: 0)                                    // 没见过按下的松手（监听是在点击中途装上的）：忽略
        XCTAssertTrue(got.isEmpty)
        loc = pt(10, 10); m.handle(type: .leftMouseDown, button: 0)
        XCTAssertTrue(got.isEmpty, "按下时不判定，等松手")
        loc = pt(60, 10); m.handle(type: .leftMouseDragged, button: 0)
        loc = pt(10, 10); m.handle(type: .leftMouseUp, button: 0)
        XCTAssertEqual(got.count, 1)
        XCTAssertEqual(got[0].travel, 50, "拖出去又回原地：记下最远走到哪")
        XCTAssertFalse(OutsideClick.shouldDismiss(got[0], protected: []), "这是一次拖动")
        loc = pt(5, 5); m.handle(type: .rightMouseDown, button: 1); m.handle(type: .rightMouseUp, button: 1)
        XCTAssertEqual(got.count, 2, "右键、其他键也算")
        XCTAssertTrue(OutsideClick.shouldDismiss(got[1], protected: []))
    }

    func testComposingAtMouseDownIsRemembered() {
        var composing = true
        var got: [ClickSample] = []
        let m = OutsideClickMonitor(location: { .zero }, composing: { composing }, onClick: { got.append($0) })
        m.handle(type: .leftMouseDown, button: 0)
        composing = false                                                            // 点候选字后组字已提交
        m.handle(type: .leftMouseUp, button: 0)
        XCTAssertTrue(got[0].composing, "按下时在组字，松手时已经提交：整次点击仍算组字")
        XCTAssertFalse(OutsideClick.shouldDismiss(got[0], protected: []))
    }

    // MARK: 二、浮层底座：临时 / 常驻

    private var dismissed: [OverlayDismissReason] = []

    private func host() -> OverlayHost {
        let d = suite("c44.host")
        let h = OverlayHost(store: OverlayFrameStore(defaults: d), presenter: .offscreen,
                            screens: { [OverlayScreen(id: 0, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))] }, mouse: { .zero }, reduceMotion: { true })
        dismissed = []
        h.trackDismiss = { [unowned self] in dismissed.append($0) }
        return h
    }

    private func spec(_ id: String, _ d: OverlayDismissal, kind: OverlayKind = .interactive, onDismiss: (() -> Void)? = nil) -> OverlaySpec {
        var s = OverlaySpec(id: id, kind: kind, dismissal: d) { Text(id) }
        s.onDismiss = onDismiss
        return s
    }

    func testTransientDismissedByOutsideClickPersistentIsNot() throws {
        let h = host()
        var called = 0
        h.show(spec("t", .transient, onDismiss: { called += 1 }))
        h.show(spec("p", .persistent))
        let frame = try XCTUnwrap(h.windows("t").first).frame
        let outside = CGPoint(x: frame.maxX + 500, y: frame.maxY + 500)
        h.handleClick(ClickSample(down: outside, up: outside))
        XCTAssertFalse(h.isShown("t"), "临时：点外面收起")
        XCTAssertTrue(h.isShown("p"), "常驻：不动")
        XCTAssertEqual(called, 1, "onDismiss 回调一次（网站小窗据此记下收起时间）")
        XCTAssertEqual(dismissed, [.outside])
    }

    func testClickInsideOrDragDoesNotDismiss() throws {
        let h = host()
        h.show(spec("t", .transient))
        let f = try XCTUnwrap(h.windows("t").first).frame
        let inside = CGPoint(x: f.midX, y: f.midY)
        h.handleClick(ClickSample(down: inside, up: inside))
        XCTAssertTrue(h.isShown("t"))
        let out = CGPoint(x: f.maxX + 300, y: f.midY)
        h.handleClick(ClickSample(down: out, up: CGPoint(x: out.x + 40, y: out.y)))
        XCTAssertTrue(h.isShown("t"), "拖动不收")
        h.handleClick(ClickSample(down: out, up: out, composing: true))
        XCTAssertTrue(h.isShown("t"), "组字不收")
        XCTAssertTrue(dismissed.isEmpty)
    }

    func testEachTransientOverlayJudgedByItsOwnWindow() throws {
        let h = host()
        h.show(spec("a", .transient)); h.show(spec("b", .transient))
        // 两个小窗默认都在屏幕正中；挪开 b
        let b = try XCTUnwrap(h.windows("b").first)
        b.setFrameOrigin(CGPoint(x: 1000, y: 100))
        let inB = CGPoint(x: b.frame.midX, y: b.frame.midY)
        h.handleClick(ClickSample(down: inB, up: inB))
        XCTAssertTrue(h.isShown("b"))
        XCTAssertFalse(h.isShown("a"), "点在 b 里，对 a 来说是外面")
    }

    func testAppSwitchAndPanelSummonDismissOnlyTransient() {
        let h = host()
        h.show(spec("t1", .transient)); h.show(spec("t2", .transient)); h.show(spec("p", .persistent))
        XCTAssertEqual(h.dismissTransient(reason: .appSwitch), 2)
        XCTAssertEqual(h.shownIDs, ["p"])
        XCTAssertEqual(dismissed, [.appSwitch, .appSwitch])
        XCTAssertEqual(h.dismissTransient(reason: .outside), 0)
    }

    func testKeepOpenSwitchesDismissalForThisOpenOnly() {
        let h = host()
        h.show(spec("w", .transient))
        XCTAssertEqual(h.dismissal("w"), .transient)
        h.setDismissal("w", .persistent)
        XCTAssertEqual(h.dismissTransient(reason: .outside), 0, "别收起：这一次打开期间不被收")
        h.hide("w")
        h.show(spec("w", .transient))
        XCTAssertEqual(h.dismissal("w"), .transient, "收起后下次打开恢复成临时")
    }

    func testCloseButtonRecordsReasonAndNoReasonForCodeDrivenHide() {
        let h = host()
        h.show(spec("a", .transient)); h.show(spec("b", .transient))
        h.hide("a", reason: .close)
        h.hide("b")                                                                  // 代码收起（卸载插件、删网站）：不记
        XCTAssertEqual(dismissed, [.close])
    }

    func testDefaultCategoriesOfBuiltinOverlays() throws {
        // 网站小窗：临时；钉在屏幕上：常驻
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("c44-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let h = host()
        let d = suite()
        let manager = WebSiteManager(directory: dir, pinned: PinnedEntryStore(defaults: d), shortcuts: ShortcutStore(defaults: d), frames: OverlayFrameStore(defaults: d), overlay: { h },
                                     client: DataSourceClient(transport: NoTransport()))
        manager.track = { _ in }
        manager.pool = WebSessionPool(isShown: { h.isShown("web." + $0) }, makeSession: { WebSession(site: $0, initialURL: URL(string: "about:blank")) })
        let site = try manager.add(name: "示例", urlText: "example.com", mobile: true, from: .custom).get()
        WebPanelModule.open(site.id, via: .entry, manager: manager, overlay: h, track: { _ in }, defaults: d)
        XCTAssertEqual(h.dismissal(site.overlayID), .transient)
        // 图钉「别收起」
        WebPanelModule.toggleKeepOpen(site.id, manager: manager, overlay: h)
        XCTAssertEqual(h.dismissal(site.overlayID), .persistent)
        XCTAssertEqual(manager.pool.sessions[site.id]?.keepsOpen, true)
        WebPanelModule.toggleKeepOpen(site.id, manager: manager, overlay: h)
        XCTAssertEqual(h.dismissal(site.overlayID), .transient)
        WebPanelModule.toggleKeepOpen(site.id, manager: manager, overlay: h)
        WebPanelModule.hide(site.id, manager: manager, overlay: h)
        XCTAssertEqual(manager.pool.sessions[site.id]?.keepsOpen, false, "收起后图钉复位")
        WebPanelModule.open(site.id, via: .entry, manager: manager, overlay: h, track: { _ in }, defaults: d)
        XCTAssertEqual(h.dismissal(site.overlayID), .transient, "下次打开恢复临时")
        h.hideAll(); manager.pool.sessions.values.forEach { $0.release() }
    }

    func testEveryOverlaySpecInSourcesStatesDismissal() throws {
        // 编译器已经要求每个 OverlaySpec 写 dismissal；这里再钉住「钉在屏幕上」是常驻、休息小卡是临时
        let pinSrc = try String(contentsOfFile: Self.source("Pins/PinModule.swift"), encoding: .utf8)
        XCTAssertTrue(pinSrc.contains("OverlaySpec(id: id, kind: .interactive, dismissal: .persistent)"))
        let restSrc = try String(contentsOfFile: Self.source("Health/RestVisuals.swift"), encoding: .utf8)
        XCTAssertTrue(restSrc.contains("OverlaySpec(id: Self.cardID, kind: .passthrough, dismissal: request.kinds.isEmpty ? .transient : .persistent)"), "0.54.0：手动休息临时，护眼小卡常驻（点外面不算跳过）")
    }

    static func source(_ rel: String) -> String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/NextStepKit/\(rel)").path
    }

    // MARK: 三、入口

    func testEntryDeclarations() {
        XCTAssertEqual(Set(ToolLifecycle.entryPlugins), [.web, .timer, .pinScreen, .health, .menuBarTidy], "有自己窗口 / 总入口的工具")
        for p in ToolLifecycle.entryPlugins { XCTAssertFalse(p.entry!.symbol.isEmpty) }
        XCTAssertEqual(ToolPlugin.web.entry?.commandID, WebPanelModule.openCommandID)
        XCTAssertEqual(ToolPlugin.pinScreen.entry?.commandID, PinModule.commandID)
        XCTAssertEqual(ToolPlugin.health.entry?.commandID, ScheduleModule.statsID)
        XCTAssertEqual(ToolPlugin.timer.entry?.commandID, ShortcutID.timerStart)
    }

    func testEntryCommandsExistOncePluginsAreLoaded() {
        let table = CommandTable()
        let d = suite()
        let providers = PanelProviderRegistry()
        let mgr = WebSiteManager(directory: FileManager.default.temporaryDirectory.appendingPathComponent("c44e-\(UUID().uuidString)"), pinned: PinnedEntryStore(defaults: d),
                                 shortcuts: ShortcutStore(defaults: d), frames: OverlayFrameStore(defaults: d), client: DataSourceClient(transport: NoTransport()))
        WebPanelModule.install(manager: mgr, commands: table, providers: providers, hooks: PluginHooks(plugins: { [] }, center: NotificationCenter()), scheduler: TickScheduler(driver: NullDriver(), plugins: { [] }, now: { Date() }),
                               overlay: host(), permissions: OptionalPermissions(defaults: d), gate: NotificationGate(), shortcuts: nil, pinned: PinnedEntryStore(defaults: d), defaults: d)
        PinModule.install(commands: table)
        XCTAssertNotNil(table.spec(WebPanelModule.openCommandID))
        XCTAssertNotNil(table.spec(PinModule.commandID))
        let board = ShortcutRegistry.commands(ShortcutContext(plugins: [.timer, .web, .pinScreen]), table: table)
        XCTAssertTrue(board.contains { $0.id == ShortcutID.timerStart })
        XCTAssertTrue(board.contains { $0.id == WebPanelModule.openCommandID && $0.canPin })
    }

    func testWebPanelTargetSite() {
        let a = WebSite(name: "甲", urlString: "https://a.example.com", mobile: true), b = WebSite(name: "乙", urlString: "https://b.example.com", mobile: true)
        XCTAssertEqual(WebPanelModule.targetSiteID(sites: [a, b], last: b.id), b.id, "打开上次看的网站")
        XCTAssertEqual(WebPanelModule.targetSiteID(sites: [a, b], last: "已删掉的"), a.id, "上次的已被删：第一个")
        XCTAssertEqual(WebPanelModule.targetSiteID(sites: [a, b], last: nil), a.id)
        XCTAssertNil(WebPanelModule.targetSiteID(sites: [], last: "x"), "一个都没加：nil（去「添加网站」）")
    }

    func testDigitSwitchingFollowsListOrder() {
        let sites = (1...3).map { WebSite(name: "站\($0)", urlString: "https://s\($0).example.com", mobile: true) }
        XCTAssertEqual(WebSiteSwitcher.siteID(digit: 1, in: sites), sites[0].id)
        XCTAssertEqual(WebSiteSwitcher.siteID(digit: 3, in: sites), sites[2].id)
        XCTAssertNil(WebSiteSwitcher.siteID(digit: 4, in: sites))
        XCTAssertNil(WebSiteSwitcher.siteID(digit: 9, in: []))
    }

    func testEntryTileSeededOnceAndRespectsRemoval() {
        let d = suite()
        let pinned = PinnedEntryStore(defaults: d)
        pinned.add(PinnedEntry(kind: .app, name: "备忘录", value: "com.apple.Notes"))
        XCTAssertTrue(WebPanelModule.seedEntryTile(pinned: pinned, defaults: d), "第一次加载：末尾放一个")
        XCTAssertEqual(pinned.loadAll().map(\.name), ["备忘录", "网站"])
        XCTAssertEqual(pinned.loadAll().last?.value, WebPanelModule.openCommandID)
        XCTAssertFalse(WebPanelModule.seedEntryTile(pinned: pinned, defaults: d), "再加载一次：不重复放")
        XCTAssertEqual(pinned.loadAll().count, 2)
        // 用户把它移走了
        pinned.saveAll(pinned.loadAll().filter { $0.value != WebPanelModule.openCommandID })
        XCTAssertFalse(WebPanelModule.seedEntryTile(pinned: pinned, defaults: d), "用户移走后不再放回（比如重启后的 onStart）")
        XCTAssertEqual(pinned.loadAll().map(\.name), ["备忘录"])
        // 卸载插件：拿掉并让下次加载算第一次
        pinned.add(PinnedEntry(kind: .feature, name: "网站", value: WebPanelModule.openCommandID))
        WebPanelModule.removeEntryTile(pinned: pinned, defaults: d)
        XCTAssertEqual(pinned.loadAll().map(\.name), ["备忘录"])
        XCTAssertTrue(WebPanelModule.seedEntryTile(pinned: pinned, defaults: d), "重新加载 = 又一次第一次加载")
    }

    func testEntryTileAlsoSeededForAlreadyLoadedUserOnStart() {
        // 升级前就加载过网站面板的用户：启动时（onStart）也按「第一次」放一次——否则最想要入口的人反而没有
        let d = suite()
        let pinned = PinnedEntryStore(defaults: d)
        XCTAssertFalse(d.bool(forKey: WebPanelModule.tileSeededKey))
        XCTAssertTrue(WebPanelModule.seedEntryTile(pinned: pinned, defaults: d))
        XCTAssertTrue(d.bool(forKey: WebPanelModule.tileSeededKey))
    }

    func testEntryTileIsLocalOnlyAndNotSynced() {
        // 0.43 装机实测：「网站」格是普通可同步条目时，启动后的云盘同步把它当成别处删掉的收了回去
        let tile = PinnedEntry(kind: .feature, name: "网站", value: WebPanelModule.openCommandID)
        XCTAssertTrue(tile.isLocalOnly)
        XCTAssertFalse(PinnedEntry(kind: .feature, name: "剪贴板", value: ShortcutID.clip).isLocalOnly)
    }

    func testEntryTileRespectsFullPinnedList() {
        let d = suite()
        let pinned = PinnedEntryStore(defaults: d)
        for i in 0..<PinnedEntryStore.limit { pinned.add(PinnedEntry(kind: .url, name: "站\(i)", value: "https://e\(i).example.com")) }
        XCTAssertFalse(WebPanelModule.seedEntryTile(pinned: pinned, defaults: d), "常驻快捷方式满了：不挤别人，也不报错")
        XCTAssertEqual(pinned.loadAll().count, PinnedEntryStore.limit)
    }

    func testWebPanelTilePinnedNameAndSymbol() {
        let table = CommandTable.shared
        table.register(CommandSpec(id: WebPanelModule.openCommandID, title: { L("打开网站面板") }, symbol: "globe", plugin: .web) { _ in })
        defer { table.unregister(WebPanelModule.openCommandID) }
        XCTAssertEqual(PinnedFeature.liveName(WebPanelModule.openCommandID), "网站", "格子上叫「网站」，不叫「打开网站面板」")
        XCTAssertEqual(PinnedFeature.symbol(for: WebPanelModule.openCommandID), "globe")
    }

    // MARK: 四、设置声明

    func testSettingsDeclarationMatchesDesignTable() {
        let withSettings: Set<ToolPlugin> = [.health, .countdown, .nextMeeting, .quotes, .web, .systemSwitch, .systemReadout, .timeProgress, .spark, .fx, .webShortcut, .timer, .colorPick, .password, .pinyin, .network, .packs, .menuBarTidy]
        XCTAssertEqual(Set(ToolLifecycle.settingsPlugins), withSettings)
        for p in [ToolPlugin.date, .mortgage, .tax, .holiday, .unit, .timezone, .percent, .rmb, .timestamp, .json, .encoding, .hash, .uuid, .textCase, .radix, .wordcount, .random, .chineseConvert, .ocr, .pdf, .pdfImage, .cutout, .rename, .image, .qr, .kill, .keepAwake, .pinScreen] {
            XCTAssertFalse(p.hasSettings, "\(p) 没有设置")
        }
    }

    func testEveryDeclaredBlockIsRegisteredAndEveryRegisteredBlockIsDeclared() {
        let registered = Set(SettingsBlockRegistry.shared.registeredIDs)
        var declared: Set<String> = []
        for p in ToolLifecycle.settingsPlugins {
            let id = p.settingsBlock!
            if id == ToolLifecycle.shortcutsOnly {
                XCTAssertFalse(p.shortcutSpecs.isEmpty, "\(p)：设置只有快捷键，必须真有快捷键")
            } else {
                XCTAssertTrue(registered.contains(id), "\(p) 声明了 \(id)，但没登记")
                declared.insert(id)
            }
        }
        XCTAssertEqual(registered, declared, "登记了却没被任何工具声明的块：\(registered.subtracting(declared))")
        // 没有设置的工具，任何时候都取不到块
        for p in ToolPlugin.allCases where !p.hasSettings {
            for pl in [SettingsBlock.Placement.belowRow, .afterCategory] { XCTAssertTrue(SettingsBlockRegistry.shared.blocks(for: p, placement: pl, loaded: true).isEmpty, "\(p)") }
        }
        // 没加载的工具不出块
        XCTAssertTrue(SettingsBlockRegistry.shared.blocks(for: .fx, placement: .belowRow, loaded: false).isEmpty)
    }

    // 四处入口：每个有设置的工具四处都到得了，没设置的四处都不出

    private func providerRow(for p: ToolPlugin) -> SearchRow? {
        // 找一个属于这个工具的命令作结果行
        let table = CommandTable()
        table.register(CommandSpec(id: "t.\(p.rawValue)", title: { p.title }, symbol: p.symbol, plugin: p) { _ in })
        let row = SearchRow(id: 0, kind: .action, command: .providerAction(id: "t.\(p.rawValue)", payload: ""), title: p.title, detail: "", symbol: p.symbol, iconPath: nil, score: 900, digit: nil)
        return ToolLifecycle.settingsPlugin(for: row, loaded: [p], commands: table) == p ? row : nil
    }

    func testFourEntryPointsReachSettingsForEveryPluginThatHasThem() {
        let all = Set(ToolPlugin.allCases)
        let titles = Dictionary(uniqueKeysWithValues: ToolLifecycle.settingsPlugins.map { ($0, $0.title) })
        for p in ToolLifecycle.settingsPlugins {
            // 1. 设置 → 小工具：列表每行的「设置…」由 hasSettings 决定
            XCTAssertTrue(p.hasSettings)
            // 2. 结果行展开末尾的「设置…」
            XCTAssertNotNil(providerRow(for: p), "\(p)：结果行归属")
            // 3. 小窗齿轮 / 4. 口令：「X 设置」「设置 X」
            XCTAssertEqual(ToolSettingsPhrase.plugin(in: "\(titles[p]!) 设置", loaded: all), p, "\(p)：口令「X 设置」")
            XCTAssertEqual(ToolSettingsPhrase.plugin(in: "设置 \(titles[p]!)", loaded: all), p, "\(p)：口令「设置 X」")
            // 设置搜索：每个工具有一条指到它的设置项
            XCTAssertTrue(ZapthenSettingsIndex.items.contains { $0.focus == p.rawValue && $0.page == (p.ownSettingsPage ?? .tools) }, "\(p)：设置搜索")
        }
        for p in ToolPlugin.allCases where !p.hasSettings {
            XCTAssertNil(providerRow(for: p), "\(p)：没有设置，结果行不出「设置…」")
            XCTAssertNil(ToolSettingsPhrase.plugin(in: "\(p.title) 设置", loaded: all), "\(p)：口令不解析")
            XCTAssertFalse(ToolSettingsRoute.open(p, via: .list), "\(p)：直接打开也不行")
        }
    }

    func testSettingsPhraseOnlyForLoadedToolsAndHandlesLanguages() {
        XCTAssertNil(ToolSettingsPhrase.plugin(in: "行情 设置", loaded: []), "没加载：不出现")
        XCTAssertEqual(ToolSettingsPhrase.plugin(in: "行情 设置", loaded: [.quotes]), .quotes)
        XCTAssertEqual(ToolSettingsPhrase.plugin(in: "行情设置", loaded: [.quotes]), .quotes)
        XCTAssertEqual(ToolSettingsPhrase.plugin(in: "设置行情", loaded: [.quotes]), .quotes)
        XCTAssertEqual(ToolSettingsPhrase.plugin(in: "quotes settings", loaded: [.quotes]), .quotes)
        XCTAssertEqual(ToolSettingsPhrase.plugin(in: "settings stocks", loaded: [.quotes]), .quotes)
        XCTAssertEqual(ToolSettingsPhrase.plugin(in: "网站 设置", loaded: [.web]), .web)
        XCTAssertNil(ToolSettingsPhrase.plugin(in: "设置", loaded: Set(ToolPlugin.allCases)), "光一个「设置」不是某个工具的")
        XCTAssertNil(ToolSettingsPhrase.plugin(in: "密码 设置 16", loaded: [.password]))
        XCTAssertNil(ToolSettingsPhrase.plugin(in: "日期计算 设置", loaded: [.date]), "没有设置的工具不出")
    }

    func testSettingsProviderAndCommandRoundTrip() {
        let table = CommandTable(), providers = PanelProviderRegistry()
        var opened: [(String, String)] = []
        let saved = ToolSettingsRoute.openWindow
        ToolSettingsRoute.openWindow = { opened.append(("win", $0)) }
        defer { ToolSettingsRoute.openWindow = saved }
        ToolSettingsRoute.install(commands: table, providers: providers, loaded: { [.quotes] })
        guard case .rows(let rows)? = providers.hits(for: "行情 设置", loaded: []).first?.answer, let row = rows.first else { return XCTFail("没有口令行") }
        XCTAssertEqual(row.title, "行情 设置")
        XCTAssertEqual(row.commandID, ToolLifecycle.settingsCommandID)
        XCTAssertEqual(row.payload, "quotes")
        XCTAssertTrue(table.run(commandID: ToolLifecycle.settingsCommandID, via: .home, payload: row.payload))
        XCTAssertEqual(opened.map(\.1), ["quotes"])
        XCTAssertEqual(SettingsNavigator.shared.toolVia, .query, "口令进的详情页记 query")
        // 没加载的工具：命令不做事
        opened = []
        table.run(commandID: ToolLifecycle.settingsCommandID, via: .home, payload: "fx")
        XCTAssertTrue(opened.isEmpty)
        SettingsNavigator.shared.toolVia = .search
    }

    func testNavigatorSplitsPluginAndAnchor() {
        let nav = SettingsNavigator()
        nav.setFocus("health#water")
        XCTAssertEqual(nav.page, .health, "0.54.0：健康提醒有自己的一页")
        XCTAssertNil(nav.focusPlugin)
        XCTAssertEqual(nav.focusRow, ToolLifecycle.anchorKey(.health, "water"))
        nav.setFocus("network")
        XCTAssertEqual(nav.focusPlugin, .network)
        XCTAssertNil(nav.focusRow)
        nav.setFocus("more.linkClean")
        XCTAssertNil(nav.focusPlugin)
        XCTAssertEqual(nav.focusRow, "more.linkClean")
    }

    func testSettingsSearchHitsCarryAnchorsIntoDetailPage() {
        let items = ZapthenSettingsIndex.items
        func anchor(_ title: String) -> String? { items.first { $0.title == L(title) }?.anchor }
        XCTAssertEqual(anchor("喝水提醒"), "water")
        XCTAssertEqual(anchor("久坐提醒"), "sit")
        XCTAssertEqual(anchor("自动暂停"), "autopause")
        XCTAssertEqual(anchor("到价提醒"), "alert")
        XCTAssertEqual(anchor("添加网站"), "add")
        // 带定位的项，每个定位键都必须落在所属工具声明了块的详情页里
        for it in items where it.anchor != nil {
            let p = ToolPlugin(rawValue: it.focus ?? "")
            XCTAssertNotNil(p, it.title)
            XCTAssertTrue(p?.hasSettings == true, "\(it.title) 的定位落在没有设置的工具上")
        }
    }

    func testExpansionAddsSettingsOnlyForToolsThatHaveThem() {
        let model = PanelHomeModel(entry: EntryModel(EntryInputs()), chips: [], sources: PanelSearchSources())
        var plugin: ToolPlugin? = .quotes
        model.settingsPluginFor = { _ in plugin }
        let acts = [ProviderAction(title: "加入自选", commandID: "x")]
        var row = SearchRow(id: 0, kind: .action, command: .providerAction(id: "q", payload: "sh600519"), title: "茅台", detail: "", symbol: "chart", iconPath: nil, score: 970, digit: nil)
        row.actions = acts
        XCTAssertEqual(model.expansionActions(row).map(\.title), ["加入自选", "设置…"], "有设置：展开末尾统一一条「设置…」")
        XCTAssertEqual(model.expansionActions(row).last?.commandID, ToolLifecycle.settingsCommandID)
        XCTAssertEqual(model.expansionActions(row).last?.payload, "quotes")
        plugin = nil
        XCTAssertEqual(model.expansionActions(row).map(\.title), ["加入自选"], "没有设置：不出")
        // 普通行：打开 / 固定 / 设置…
        plugin = .spark
        let plain = SearchRow(id: 1, kind: .action, command: .command(id: "daily.word"), title: "单词", detail: "", symbol: "sparkles", iconPath: nil, score: 970, digit: nil)
        XCTAssertTrue(model.plainLines(plain).contains(.settings))
        XCTAssertEqual(model.plainLines(plain).first, .open)
        plugin = nil
        XCTAssertFalse(model.plainLines(plain).contains(.settings))
    }

    // MARK: 五、新增的三处默认值

    func testColorDefaultFormat() {
        let d = suite()
        XCTAssertEqual(ToolDefaults.colorFormat(d), .hex, "没设过：HEX")
        d.set("hsl", forKey: ToolDefaults.colorFormatKey)
        XCTAssertEqual(ToolDefaults.colorFormat(d), .hsl)
        d.set("乱写的", forKey: ToolDefaults.colorFormatKey)
        XCTAssertEqual(ToolDefaults.colorFormat(d), .hex, "值不对：回到 HEX")
        // 取色后默认复制这一种
        d.set("rgb", forKey: ToolDefaults.colorFormatKey)
        let saved = (ColorToolModule.defaults, ColorToolModule.copyText, ColorToolModule.present, ColorToolModule.track, ColorToolModule.recent)
        defer { (ColorToolModule.defaults, ColorToolModule.copyText, ColorToolModule.present, ColorToolModule.track, ColorToolModule.recent) = saved }
        var copied: [String] = [], formats: [ColorFormat] = []
        ColorToolModule.defaults = d
        ColorToolModule.copyText = { copied.append($0) }
        ColorToolModule.present = { _ in }
        ColorToolModule.track = { if case .colorPick(let f) = $0 { formats.append(f) } }
        ColorToolModule.recent = RecentColorStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("c44c-\(UUID().uuidString)"))
        let c = RGB8(r: 255, g: 128, b: 0)
        ColorToolModule.picked(c)
        XCTAssertEqual(copied, [c.string(.rgb)])
        XCTAssertEqual(formats, [.rgb])
        let rows = ColorToolModule.panelRows()
        XCTAssertEqual(rows[1].payload, ColorToolModule.payload(.rgb, c), "最近取过的颜色：回车复制默认格式")
        XCTAssertFalse(rows[1].actions.contains { $0.payload.hasPrefix("rgb|") }, "展开里列其余格式")
        XCTAssertTrue(rows[1].actions.contains { $0.payload.hasPrefix("hex|") })
    }

    func testPasswordDefaults() {
        let d = suite()
        XCTAssertEqual(ToolDefaults.password(d), PasswordOptions(length: 16, symbols: true))
        d.set(24, forKey: ToolDefaults.passwordLengthKey)
        d.set(false, forKey: ToolDefaults.passwordSymbolsKey)
        let base = ToolDefaults.password(d)
        XCTAssertEqual(base, PasswordOptions(length: 24, symbols: false))
        XCTAssertEqual(PasswordOptions.parse("", base: base), base, "只打「密码」：用默认")
        XCTAssertEqual(PasswordOptions.parse("32", base: base), PasswordOptions(length: 32, symbols: false), "写了长度：按写的")
        XCTAssertEqual(PasswordOptions.parse("带符号", base: base), PasswordOptions(length: 24, symbols: true), "默认不带，这次要带")
        XCTAssertEqual(PasswordOptions.parse("12 无符号", base: PasswordOptions(length: 20, symbols: true)), PasswordOptions(length: 12, symbols: false))
        d.set(500, forKey: ToolDefaults.passwordLengthKey)
        XCTAssertEqual(ToolDefaults.password(d).length, 64, "长度夹在 4～64")
        d.set(1, forKey: ToolDefaults.passwordLengthKey)
        XCTAssertEqual(ToolDefaults.password(d).length, 4)
    }

    func testPinyinDefaultFormRanksFirstInPanel() {
        let registry = TextTransformRegistry(), providers = PanelProviderRegistry()
        let key = ToolDefaults.pinyinFormKey
        let saved = UserDefaults.standard.object(forKey: key)
        defer { if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) } }
        TextToolsModule.install(registry: registry, providers: providers, commands: CommandTable())
        func firstKind(_ form: PinyinForm?) -> [String] {
            if let form { UserDefaults.standard.set(form.rawValue, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
            let rows = providers.hits(for: "拼音 你好", loaded: [.pinyin]).flatMap { h -> [ProviderRow] in if case .rows(let r) = h.answer { return r } else { return [] } }
            return rows.sorted { $0.score > $1.score }.map(\.title)
        }
        XCTAssertEqual(firstKind(nil).first, "nǐ hǎo", "没设过：带声调排第一（和以前一样）")
        XCTAssertEqual(firstKind(.plain).first, "ni hao")
        XCTAssertEqual(firstKind(.initials).first, "nh")
        XCTAssertEqual(firstKind(.tone).count, 3, "三种形式都还在")
    }

    // MARK: 六、遥测

    func testNewTelemetryEventsAreWhitelistedAndCategoryOnly() {
        let events: [TelemetryEvent] = TelemetryEvent.ToolSettingsVia.allCases.map { .toolSettingsOpen(via: $0) } + OverlayDismissReason.allCases.map { .overlayDismiss(reason: $0) }
        for e in events {
            let allowed = TelemetryEvent.allowedKeys[e.name]
            XCTAssertNotNil(allowed, e.name)
            XCTAssertTrue(Set(e.properties.keys).isSubset(of: allowed!), e.name)
        }
        XCTAssertEqual(TelemetryEvent.allowedKeys["tool_settings_open"], ["via"])
        XCTAssertEqual(TelemetryEvent.allowedKeys["overlay_dismiss"], ["reason"])
        XCTAssertEqual(Set(TelemetryEvent.ToolSettingsVia.allCases.map(\.rawValue)), ["list", "result", "window", "query", "search"])
        XCTAssertEqual(Set(OverlayDismissReason.allCases.map(\.rawValue)), ["outside", "app_switch", "esc", "close"])
    }

    // MARK: 七、文案八语齐全

    func testNewStringsHaveAllEightLanguages() throws {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("scripts/l10n_data.py").path), "读 monorepo 的 scripts/l10n_data.py，公开仓库不带，跳过")
        let data = try String(contentsOfFile: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/l10n_data.py").path, encoding: .utf8)
        for k in ["设置…", "别收起：这次打开期间，点外面也不收起", "切换网站", "添加网站", "这个小工具的设置", "打开网站面板", "取到颜色后默认复制", "默认形式", "默认带符号"] {
            XCTAssertTrue(data.contains("\"\(k)\""), "l10n_data.py 缺 \(k)")
        }
    }
}

private final class NullDriver: TickDriver {
    func arm(at date: Date, fire: @escaping @MainActor () -> Void) {}
    func disarm() {}
}

private final class NoTransport: DataTransport, @unchecked Sendable {
    func send(_ request: URLRequest) async throws -> DataResponse { throw URLError(.notConnectedToInternet) }
}
