import AppKit
import SwiftUI
import Carbon.HIToolbox
import Sparkle
import os
import NextStepKit
import ItemsCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var controller: AppController!
    private var watcher: SelectionWatcher!
    private var statusItem: NSStatusItem!
    /// 0.28.0：除随手面板外，其余快捷键（手动呼出、粘贴列表、截图、新增的各项）统一按注册表登记：命令 id → (组合键, 句柄)
    private var shortcutKeys: [String: (spec: HotKeySpec, key: HotKey)] = [:]
    private var shortcutFailed: [String: HotKeySpec] = [:]
    private var shortcutCarbonIDs: [String: UInt32] = [:]
    /// 卡 13：⌥空格（可改）叫出随手面板。panelHotKeyApplied = 上次登记时的 (开关, 组合键)，没变就不重登
    private var panelHotKey: HotKey?
    private var panelHotKeyApplied: (enabled: Bool, spec: HotKeySpec, attempted: Bool)?
    private var panelHotKeyTracked: String?
    /// 0.22.0：截图快捷键（默认没有，用户自己录）
    private var clipRecorder: ClipRecorder?
    private var aiModel: AIAccessModel?
    private var itemsTimer: Timer?
    private var clipTimer: Timer?
    /// 卡 11：复制到网址时去跟踪参数（默认开）。和历史记录器共用一个 0.5 s 定时器，同一拍里先清再记
    private var linkTidier: LinkTidier?
    private var detectingURL = false
    /// 卡 19：同步文件夹（默认关；关着时不建目录、不写文件、不开监听）
    private var sync: SyncService?
    private var clipboardModel: ClipboardSettingsModel?
    /// 卡 18：片段缩写展开。开关关着 / 没有输入监控权限时两个都是 nil，进程里没有任何键盘监听
    private var expander: SnippetExpander?
    private var expandPerformer: SnippetExpandPerformer?
    private let settings = BarSettings()
    private let axItem = NSMenuItem(title: "", action: #selector(openAccessibilitySettings), keyEquivalent: "")
    private let barToggleItem = NSMenuItem(title: L("选中后自动弹出小条"), action: #selector(toggleBar), keyEquivalent: "")
    private let pauseItem = NSMenuItem(title: L("暂停小条 1 小时"), action: #selector(togglePause), keyEquivalent: "")
    private let popclipWarn = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let panelItem = NSMenuItem(title: "", action: #selector(openPanelFromMenu), keyEquivalent: "")
    private let clipListItem = NSMenuItem(title: "", action: #selector(openClipListFromMenu), keyEquivalent: "")
    private let toolsItem = NSMenuItem(title: "", action: #selector(openToolsFromMenu), keyEquivalent: "")
    private let newNoteItem = NSMenuItem(title: "", action: #selector(newNoteFromMenu), keyEquivalent: "")
    private let screenshotItem = NSMenuItem(title: "", action: #selector(screenshotFromMenu), keyEquivalent: "")
    private let keepAwakeItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    // 0.34.0：菜单栏下拉的分节（读数 / 健康 / 系统开关…）由 MenuSectionRegistry 注册，这里只留一个插入锚点
    private let sectionAnchor = NSMenuItem.separator()
    /// 0.37.0：读数节 / 健康节排到原有菜单项上面后，它们后面自带分隔线；这一条（原来分隔横幅和原有菜单项的）在有节时隐藏，免得两条线叠在一起
    private let topSeparator = NSMenuItem.separator()
    /// 0.71.0：能点的那几行由用户在设置 → 菜单栏 → 下拉菜单里排（MenuListHost）；系统开关也在那份名单里，不再单独成一节
    private lazy var menuSections = MenuSectionHost(excluding: [SystemModule.switchSectionID], reserved: { SystemModule.menuKinds.filter { SystemModule.shared.menuLine($0) != nil }.count })
    private lazy var menuList = MenuListHost(special: { [weak self] in self?.menuItem(for: $0) ?? .hidden }, open: { [weak self] in self?.controller.openPinned($0) })
    /// 长按右键因系统反复判超时被自动关掉时显示（卡 09）
    private let pressPausedItem = NSMenuItem(title: "", action: #selector(openSettings), keyEquivalent: "")
    private let menu = NSMenu()
    private let updateAvailableItem = NSMenuItem(title: "", action: #selector(updateNow), keyEquivalent: "")
    private let whatsNewItem = NSMenuItem(title: "", action: #selector(openWhatsNew), keyEquivalent: "")
    private let libraryItem = NSMenuItem(title: "", action: #selector(openLibrary), keyEquivalent: "")
    private let legacySecretsItem = NSMenuItem(title: L("导入旧版密钥…"), action: #selector(importLegacySecrets), keyEquivalent: "")
    private var legacyMigration: LegacyMigration!
    private var observers: [NSObjectProtocol] = []
    private var signalSubscriptions: [SystemSignalObserver.Subscription] = []
    /// 卡 60：启动时间线（入口 → 每个阶段结束打一个点）、本次启动的种类、内存遥测排期、设置变化路由
    private var timeline = LaunchTimeline(begin: Date())
    private var launchKind: TelemetryEvent.LaunchKind = .normal
    private var memorySchedule = MemoryFootprintSchedule()
    private var settingsRouter: SettingsChangeRouter?
    private var launchPlan: LaunchPlan?
    /// 2026-12-02 装上以来：每小时把记录折算进按月累计表（只存数字）
    private var tallyTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        timeline = LaunchTimeline(begin: Date())
        Self.installEditMenu()
        // 更新器必须在启动路径里创建（mac-release 第 8 条）：否则后台定时检查不会跑
        Updater.shared.onPendingChanged = { [weak self] in self?.refreshUpdateBadge() }
        Updater.shared.isBusy = { NSApp.windows.contains { $0.isVisible && $0.isKeyWindow } }    // Zapthen 有窗口在前台（设置、对话、小工具）时不静默重启
        SiteIconStore.shared.isEnabled = true      // 0.46.0：网页行显示网站自己的图标（从网站本身取一次，缓存 7 天）
        if CommandLine.arguments.contains("--updater-only") {       // 自检：只有更新器在跑，不碰权限、数据库、小条
            Log.info("launch", "--updater-only 版本 \(Updater.currentVersion)")
            Updater.shared.exit(afterSeconds: 25)
            return
        }
        // 左键按住（build 22～23）撤掉：开关值迁到「长按右键」。要在 Telemetry 刷新「上次版本」之前
        if let migrated = settings.migrateLegacyLongPress() { Log.info("launch", "长按开关迁移 → 长按右键=\(migrated ? "开" : "关")") }
        // 卡 18：升级上来的老用户不再弹「开始」卡（同样要在 Telemetry 刷新「上次版本」之前）
        if let existing = OnboardingState.migrateIfNeeded() { Log.info("launch", "开始卡 \(existing ? "老用户，已跳过" : "新装，首次打开设置时显示")") }
        // 0.29.0：新功能认知——新装把「已看过的版本」记成当前版本，升级记下升级前的版本（同样要在遥测刷新「上次版本」之前）
        Telemetry.shared.currentVersion = Updater.currentVersion
        let news = WhatsNewState.launch(current: Updater.currentVersion)
        NewMarkCenter.shared.configure(current: Updater.currentVersion)
        Log.info("launch", "新功能 \(news.isFresh ? "新装" : "升级前 \(news.baseVersion)") 已看过 \(news.seenVersion) 待看 \(news.pendingTotal) 条")
        startTelemetry()
        PressImageText.startKeepWarm { [settings] in settings.rightPressEnabled && settings.enabled }
        SystemProbe.shared.refreshInBackground()       // 预热：弹出路径和设置页读到的永远是缓存，第一次也不在主线程问系统
        PermissionGuide.productName = AppIdentity.productName
        // 自检（开发验证用）：`--open-settings=<页>`（general/selection/panel/clipboard/tools/ai）启动 2 秒后打开设置窗口到指定页，**不激活本 App**，
        // 这样不用合成鼠标键盘、也不抢前台就能复现「设置页一打开就卡」这类问题
        if let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--open-settings=") }) {
            let name = String(arg.dropFirst("--open-settings=".count))
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                if let page = SettingsRootView.Page(rawValue: name) { SettingsNavigator.shared.go(page) }
                self?.showSettings(activate: false)
            }
        }
        // 0.5.0 改名后第一次启动：先把旧数据带过来（必须在打开数据库之前）
        legacyMigration = LegacyMigration.production()
        Log.info("launch", "旧版数据迁移 \(legacyMigration.runFast().summary)")
        if let pending = RelaunchContinuation.takePending() { Log.info("launch", "授权后重启续接 \(pending.kind)") }
        timeline.mark(.prep, at: Date())
        do {
            let store = try Store(path: Store.defaultPath)
            // 卡 14：首次升级把现有 clips / selections 回填成条目（幂等）；日志只写数量
            if let r = store.backfillItemsIfNeeded() {
                Log.info("items", "条目回填 clip=\(r.clip) selection=\(r.selection) 跳过=\(r.skipped)")
            } else {
                Log.info("items", "条目回填 已完成过 条目=\((try? store.items.total()) ?? -1)")
            }
            timeline.mark(.store, at: Date())
            controller = AppController(store: store)
            watcher = SelectionWatcher(controller: controller, store: store, settings: settings)
            timeline.mark(.controller, at: Date())
        } catch {
            Log.error("launch", "打不开数据库 \(error)")
            NSApp.terminate(nil)
            return
        }
        controller.onStatsChanged = { [weak self] in self?.refreshStats() }
        controller.onStatusDotChanged = { [weak self] in self?.refreshStatusDot() }
        controller.onBarReadoutChanged = { [weak self] in self?.updateBarReadout($0) }
        controller.onOpenSettings = { [weak self] page, focus in SettingsNavigator.shared.open(page, focus: focus); self?.openSettings() }
        controller.onEnableClipHistory = { [weak self] in
            guard let self else { return }
            if let m = self.clipboardModel { m.setHistory(true) } else {
                self.settings.clipHistoryEnabled = true
                Telemetry.shared.track(.settingChange(field: .clipHistory, value: "on"))
            }
            self.applyClipHistory()
        }
        // 0.54.0：菜单栏图标、面板快捷键、选中手势先就位；模块装配放到下面的 LaunchPlan 里分片做
        setUpStatusItem()
        timeline.mark(.statusItem, at: Date())
        // 卡 60：设置变化路由的基线取在登记快捷键之前的这一刻——之后快捷键相关的键或命令表只要有变化，第一次通知就会重登记
        makeSettingsRouter()
        registerPanelHotKey()
        registerShortcuts()
        timeline.mark(.shortcuts, at: Date())
        reportLaunchReady()
        applyClipHistory()
        applySnippetExpand()
        watcher.start()
        // NSLog 的内容在 `log show` 里一律显示 <private>；这一行要能被直接读到，所以走 os.Logger 的 .public
        let clipState = settings.clipHistoryEnabled ? "开" : "关", pressState = settings.rightPressEnabled ? "开" : "关"
        let linkState = settings.linkCleanEnabled ? "开" : "关"
        let access = ["default", "ask", "allow", "deny"][min(max(NSPasteboard.general.accessBehavior.rawValue, 0), 3)]
        Logger(subsystem: AppIdentity.bundleID, category: "launch")
            .notice("启动 版本 \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?", privacy: .public) (build \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?", privacy: .public)) 剪贴板历史：\(clipState, privacy: .public) 链接清洗：\(linkState, privacy: .public) 剪贴板访问=\(access, privacy: .public) 长按右键：\(pressState, privacy: .public) 长按\(self.settings.rightPressHoldMs, privacy: .public)ms 粘贴列表快捷键：\(ShortcutCenter.shared.spec(ShortcutID.clip)?.display ?? "无", privacy: .public) 面板快捷键：\(ShortcutCenter.shared.spec(ShortcutID.panel)?.display ?? "无", privacy: .public) 登记=\(PanelHotkeyStatus.shared.result.rawValue, privacy: .public) 条目=\((try? self.controller.store.items.total()) ?? -1, privacy: .public) AI读取：\(self.controller.store.items.aiAccessEnabled ? "开" : "关", privacy: .public) 同步：\(UserDefaults.standard.bool(forKey: SyncService.enabledKey) ? "开" : "关", privacy: .public)")
        let plan = LaunchPlan()
        launchPlan = plan
        plan.add("app_index") { [weak self] in self?.controller.startAppIndex(); self?.controller.startPanelRehearsal() }
        plan.add(controller.toolsDataSteps())
        plan.add("items") { [weak self] in self?.startItemsMaintenance() }
        plan.add("commands") { [weak self] in self?.registerCommandHandlers(); self?.registerMenuSections() }
        plan.add("demo") { [weak self] in self?.wireOnboardingDemo() }
        plan.add("browser") { [weak self] in
            guard let self else { return }
            BrowserSupport.configure()                                   // 卡 16：浏览器识别取数 + 预热
            self.controller.refreshBookmarks()                           // 卡 17：书签索引（要等浏览器识别配好，否则认不出内核）
            self.controller.primeBrowserAccessibility(NSWorkspace.shared.frontmostApplication)
            Log.info("launch", "浏览器兼容 http处理程序=\(BrowserSupport.httpHandlerIDs().count)个")
        }
        plan.add("stats") { [weak self] in self?.refreshStats(); self?.refreshConflict(); self?.observe() }
        plan.add("sync") { [weak self] in
            guard let self else { return }
            let sync = SyncService(store: self.controller.store, appVersion: Updater.currentVersion)
            self.sync = sync
            self.controller.sync = sync
            sync.start()
        }
        plan.add("shortcuts_tools") { [weak self] in
            guard let self else { return }
            // 0.29.0：老数据里只有 ⌘（或 ⌘⇧）加撤销 / 复制这类键的，不登记、清掉并留一次性提示；日志只记被清掉的这一个
            for fix in ShortcutCenter.shared.purgeReserved() { Log.info("launch", "保留键 \(fix.display)（\(fix.name)）已清除 命令=\(ShortcutID.telemetryName(fix.commandID))") }
            self.registerShortcuts()                                     // 模块装配完，小工具自己的快捷键这时才有命令可绑
            self.updateBarReadout(SystemModule.shared.barLayout())
            self.refreshStatusDot()
        }
        plan.add("since") { [weak self] in self?.startSinceTally() }
        plan.add("finish") { [weak self] in
            self?.ensureAccessibility()
            self?.migrateSecretsInBackground()
            self?.showOnboardingIfNeeded()
        }
        plan.start { [weak self] in
            guard let self else { return }
            self.timeline.mark(.toolsData, at: Date())
            Log.info("launch", "启动分片 \(plan.summary)")
        }
    }

    /// 2026-12-02 装上以来：设置里那一页的取数、入口门槛、复制图片；按月累计表启动时补一次历史，之后每小时折算一次。
    /// 折算在后台队列做；失败只记日志（不影响启动和原有功能），下一轮再试。
    private func startSinceTally() {
        let store = controller.store
        let center = SinceCenter.shared
        center.load = { try? Yearbook.build(sources: store.yearbookSources(), now: Date(), calendar: .current) }
        center.stepCount = { store.completedStepCount() }
        center.copyImage = { [weak self] data in self?.controller.clipPasteboard.writeImage(data, type: ClipImageType.png.rawValue, own: true) }
        let sync: @Sendable () -> Void = {
            do { try store.syncMonthlyTally(health: HealthStore.live().load()) }
            catch { Log.error("tally", "按月累计折算失败 \(error)") }
        }
        DispatchQueue.global(qos: .utility).async(execute: sync)
        tallyTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in DispatchQueue.global(qos: .utility).async(execute: sync) }
        tallyTimer?.tolerance = 300
    }

    /// 0.29.0：开始卡「帮我演示」只拉起界面，不模拟键鼠
    private func wireOnboardingDemo() {
        let demo = OnboardingDemo.shared
        demo.bar = { [weak self] in self?.controller.demoBar(L("100 美元")) }
        demo.panel = { [weak self] in self?.controller.demoPanel(L("100 美元")) }
        demo.clipList = { [weak self] in self?.controller.demoClipList() }
        demo.accessibilityGranted = { SelectionReader.isTrusted }
        demo.ensureAccessibility = { [weak self] in self?.requestAccessibility() }
    }

    /// 新装且辅助功能已授权：自动打开设置，「通用」页顶部就是「开始」卡。`--no-onboarding-window` 用于自动化验证（不抢前台）。
    /// 2026-12-09：新装第一次先出「试一下」小窗（当场做成一次选中 → 小条 → 点动作），做完或跳过之后才回到原来的「开始」卡。
    private func showOnboardingIfNeeded() {
        if CommandLine.arguments.contains("--first-try") { showFirstTry(force: true); return }      // 本机验收：不管状态强制出小窗
        if CommandLine.arguments.contains("--first-try-selftest") { runFirstTrySelfTest(); return }
        guard OnboardingState.shouldShow(), SelectionReader.isTrusted, !CommandLine.arguments.contains("--no-onboarding-window") else { return }
        if FirstTryState.shouldShow() { showFirstTry(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            SettingsNavigator.shared.go(.general)
            self?.openSettings()
        }
    }

    // MARK: 2026-12-09「试一下」小窗

    private var firstTry: FirstTryWindowController?
    private var firstTryStages: Set<FirstTryStage> = []

    private func trackFirstTry(_ stage: FirstTryStage) {
        guard firstTryStages.insert(stage).inserted else { return }      // 同一次小窗每一步只记一次
        Telemetry.shared.track(.firstTry(stage: stage))
        Log.info("firsttry", "试一下 \(stage.rawValue)")
    }

    private func showFirstTry(force: Bool = false) {
        guard force || FirstTryState.shouldShow() else { return }
        if let w = firstTry, w.isVisible { w.show(); return }
        let w = FirstTryWindowController()
        firstTryStages = []
        w.onMouseDown = { [weak self] in self?.controller.hideBar() }
        w.onSelect = { [weak self] text, down, up in
            guard let self, self.controller.tryBar(text, down: down, up: up) else { return false }
            self.trackFirstTry(.selected)
            return true
        }
        controller.onTryAction = { [weak self, weak w] in
            FirstTryState.finish()
            self?.trackFirstTry(.acted)
            w?.markActed()
        }
        w.onFinish = { [weak self] in FirstTryState.finish(); self?.trackFirstTry(.done); self?.firstTryClosed() }
        w.onMore = { [weak self] in
            FirstTryState.finish(); self?.trackFirstTry(.done); self?.firstTryClosed()
            SettingsNavigator.shared.go(.general)
            self?.openSettings()
        }
        w.onSkip = { [weak self] in FirstTryState.finish(); self?.trackFirstTry(.skipped); self?.firstTryClosed() }
        firstTry = w
        w.show()
        trackFirstTry(.shown)
    }

    private func firstTryClosed() {
        controller.onTryAction = nil
        firstTry = nil
    }

    /// `--first-try-selftest`：程序里选中示例词，核对真小条弹出、动作排序、点动作后小窗变「做到了」。不点真实动作、不动剪贴板、不改状态键。
    private func runFirstTrySelfTest() {
        var failures = 0
        func check(_ ok: Bool, _ what: String) { print("first-try-selftest: \(ok ? "PASS" : "FAIL") \(what)"); if !ok { failures += 1 } }
        let w = FirstTryWindowController()
        var selected = false, acted = false
        w.onSelect = { [weak self] text, down, up in
            selected = self?.controller.tryBar(text, down: down, up: up) ?? false
            return selected
        }
        controller.onTryAction = { acted = true; w.markActed() }
        w.show()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self else { return }
            check(w.isVisible, "window visible")
            check(w.phase == .select, "phase=select")
            check(w.simulateSelectSample(), "select sample shows bar")
            check(selected && self.controller.isBarVisible, "bar visible")
            print("first-try-selftest: bar=\(self.controller.barActionNames)")
            check(!self.controller.barActionNames.isEmpty, "bar has actions")
            check(w.phase == .bar, "phase=bar")
            self.controller.onTryAction?()          // 等同于点了小条上的动作（真实点击走 trackChosen → onTryAction）
            check(acted && w.phase == .done, "action -> phase=done")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                self.controller.hideBar(); w.close()
                print(failures == 0 ? "first-try-selftest: ALL PASS" : "first-try-selftest: \(failures) FAILED")
                exit(failures == 0 ? 0 : 1)
            }
        }
    }

    // MARK: 积累层维护（卡 14）

    /// 每天第一次启动 / 零点后首次空闲：导出前一天的 Markdown；顺便取走 zapthen-mcp 写下的调用记录转成遥测。每 30 分钟看一次。
    private func startItemsMaintenance() {
        let store = controller.store
        let supportDir = store.items.baseDirectory
        let run = {
            DispatchQueue.global(qos: .utility).async {
                // 卡 19：打开「存到云盘」后，每日导出改写到云盘里的 Zapthen/每日/（只含笔记与摘录），不再两边各写一份
                let files: [URL]
                switch SyncService.dailyExportPlan() {
                case .local: files = ItemExporter(db: store.items).runDaily()
                case .cloud(let dir): files = ItemExporter(db: store.items, directory: dir, kinds: [.note, .excerpt]).runDaily()
                case .skip: files = []
                }
                if !files.isEmpty { Log.info("items", "每日导出 新写出 \(files.count) 个文件") }
                for call in McpCallLog.drain(directory: supportDir) {
                    Telemetry.shared.track(.mcpCall(tool: call.tool, result: TelemetryEvent.McpResult(rawValue: call.result) ?? .error))
                }
            }
        }
        Telemetry.shared.track(.aiAccess(on: store.items.aiAccessEnabled))
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { run() }
        itemsTimer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { _ in run() }
        itemsTimer?.tolerance = 120
    }

    // MARK: 匿名统计（Release 才发；DEBUG、单测、`--no-telemetry` 启动都不发；设置里可关）

    /// 统计服务的地址和写入 key 由构建时写进 Info.plist（ZapthenTelemetryHost / ZapthenTelemetryKey）。
    /// 自行构建默认两个都不设：不装 sink，一个统计请求都不发。
    private static var telemetryHost: String? { BuildConfig.httpsURL(BuildConfig.telemetryHostKey).map { $0.absoluteString.hasSuffix("/") ? String($0.absoluteString.dropLast()) : $0.absoluteString } }
    private static var telemetryKey: String? { BuildConfig.string(BuildConfig.telemetryKeyKey) }
    private var heartbeat: Timer?

    private func startTelemetry() {
        let t = Telemetry.shared
        PermissionGuide.track = { kind, granted in Telemetry.shared.track(.permission(kind: kind.rawValue, granted: granted)) }
        #if !DEBUG
        guard !CommandLine.arguments.contains("--no-telemetry"), t.enabled,
              let host = Self.telemetryHost, let apiKey = Self.telemetryKey else { return }      // 没配统计地址：什么都不发
        // 必须先判首次 / 升级，再读 installId 建 sink：installId 的 getter 会顺手生成 ID，先读它首次启动就永远判成 normal（0.58.5 及以前都是这样）
        let launch = t.launchKind(currentVersion: Updater.currentVersion)
        t.sink = PostHogSink(host: host, apiKey: apiKey, appVersion: Updater.currentVersion,
                             buildKind: "release", distinctId: t.installId)
        let markerURL = ExitMarker.defaultURL()
        switch ExitMarker.previous(at: markerURL) {
        case .signal(let name): t.track(.previousExit(kind: .signal, signal: name))
        case .unclean: t.track(.previousExit(kind: .unclean, signal: nil))
        case .clean, .none: break
        }
        ExitMarker.arm(at: markerURL)
        launchKind = launch.kind
        t.track(.appOpen(launch: launch.kind, prevVersion: launch.prevVersion, barEnabled: settings.enabled,
                         accessibility: SelectionReader.isTrusted, ownModel: Credentials.exists(Credentials.llmAccount),
                         engine: TranslateEngine.current().rawValue, loginItem: LoginItem.isEnabled))
        t.markActive(via: .launch)
        heartbeat = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            Telemetry.shared.markActive(via: .heartbeat)
            MainActor.assumeIsolated { self?.trackMemoryIfDue() }
        }
        #endif
    }

    // MARK: 启动与内存计时（卡 60）

    /// 面板快捷键登记完 = 用户第一次能叫出面板。本机日志写精确毫秒，遥测只发分档
    private func reportLaunchReady() {
        let readyAt = Date()
        let own = timeline.ownCodeMs(readyAt: readyAt)
        let sinceLaunch = ProcessClock.startTime().map { Int((readyAt.timeIntervalSince($0) * 1000).rounded()) } ?? own
        Log.info("launch", "启动计时 就绪=\(sinceLaunch)ms（拉起→面板快捷键可用） 自有代码=\(own)ms（AppKit 就绪→面板快捷键登记） 最慢=\(timeline.slowest.rawValue) \(timeline.summary)")
        Telemetry.shared.track(.launchTiming(phase: .ready, ms: sinceLaunch, launch: launchKind, slowest: timeline.slowest))
        watchForSettled(readyAt: readyAt)
    }

    /// 「主线程第一次连续空闲 500 ms」：每 0.5 秒排一拍，这一拍晚到不超过 80 ms，说明这半秒主线程没被占着。最多等 20 秒
    private func watchForSettled(readyAt: Date, attempt: Int = 0) {
        let scheduled = Date().addingTimeInterval(0.5)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            let late = Date().timeIntervalSince(scheduled)
            if late <= 0.08 || attempt >= 39 {
                let now = Date()
                let ms = ProcessClock.startTime().map { Int((now.timeIntervalSince($0) * 1000).rounded()) } ?? Int((now.timeIntervalSince(self.timeline.begin) * 1000).rounded())
                Log.info("launch", "启动计时 稳定=\(ms)ms（拉起→主线程第一次连续空闲 500ms）\(late <= 0.08 ? "" : " 等满 20 秒仍未空闲")")
                Telemetry.shared.track(.launchTiming(phase: .settled, ms: ms, launch: self.launchKind, slowest: self.timeline.slowest))
            } else {
                self.watchForSettled(readyAt: readyAt, attempt: attempt + 1)
            }
        }
    }

    /// 每小时的心跳顺带看一眼：运行满 1 / 6 / 24 小时各记一条内存占用分档（每档一次）
    private func trackMemoryIfDue() {
        let uptime = Date().timeIntervalSince(ProcessClock.startTime() ?? timeline.begin)
        guard let tier = memorySchedule.due(uptime: uptime), let mb = ProcessClock.footprintMB() else { return }
        Log.info("launch", "内存占用 \(mb)MB 运行满\(tier.rawValue)")
        Telemetry.shared.track(.memoryFootprint(mb: mb, uptime: tier))
    }

    func applicationWillTerminate(_ notification: Notification) {
        ExitMarker.disarm()
        controller.menuBarTidy.restoreForQuit()                // 0.70.9：收起时拨过的系统开关拨回去
        controller.keepAwakeController.releaseForQuit()        // 0.24.0：退出时一定放开防休眠的系统断言
        WebPanelModule.flushForQuit()                          // 0.39.0：网站的登录信息（cookie）落盘是异步的，退出前留一小段时间
        ReminderCenter.shared.saveOnExit()                     // 0.53.1（卡 58）：健康提醒的计时落盘，升级重启后接着计
        Telemetry.shared.flush()
    }

    /// 钥匙串里旧 service 的密钥搬到新 service。读旧条目可能弹系统授权框，所以放后台线程、不挡界面；
    /// `--no-keychain-migration` 用于自动化验证（不弹框），仍待迁移时菜单里出现「导入旧版密钥…」。
    private func migrateSecretsInBackground() {
        if CommandLine.arguments.contains("--no-keychain-migration") { Log.info("launch", "钥匙串迁移已跳过（--no-keychain-migration）"); return }
        guard !UserDefaults.standard.bool(forKey: LegacyMigration.secretsMarker) else { return }
        runSecretsMigration()
    }

    private func runSecretsMigration() {
        let m = legacyMigration!
        DispatchQueue.global(qos: .utility).async {
            let report = m.runSecrets()
            Log.info("launch", "钥匙串迁移 \(report.summary)")
            DispatchQueue.main.async { [weak self] in self?.refreshLegacySecretsItem() }
        }
    }

    @objc private func importLegacySecrets() { runSecretsMigration() }

    private func refreshLegacySecretsItem() {
        legacySecretsItem.isHidden = legacyMigration.pendingSecretAccounts().isEmpty
    }

    // zapthen://select（nextstep:// 兼容）?text=&app=&url=&dry=1   zapthen://close   zapthen://miss?app=&reason=&dry=1（漏弹探针，只写 dry 行）
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if AppIdentity.urlSchemes.contains(url.scheme ?? ""), url.host == "close" { controller.closePanel(); continue }
            if AppIdentity.urlSchemes.contains(url.scheme ?? ""), url.host == "miss" { probeMiss(url); continue }
            switch SelectionURL.parse(url) {
            case .success(let request): controller.handle(request)
            case .failure(let error): Log.info("app", "忽略无效链接 \(url.scheme ?? "")://\(url.host ?? "") (\(error))")
            }
        }
    }

    private func probeMiss(_ url: URL) {
        let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func v(_ n: String) -> String? { q.first { $0.name == n }?.value }
        try? controller.store.logBar(event: "miss", app: v("app"), reason: v("reason") ?? "probe", dry: v("dry") != "0")
        refreshStats()
    }

    private func hotKeyPressed() {
        watcher.hotkeyPressed()
        switch SelectionReader.read() {
        case .success(let r):
            controller.handle(SelectRequest(text: r.text, app: r.app, url: r.url, dry: false, source: "hotkey"))
        case .failure(let failure):
            if case .notTrusted = failure { SelectionReader.requestTrust(); controller.showMessage(failure.message); return }
            // 没选中文字，但剪贴板里有图片（名片、截图）：识别图上的文字，当作选中的文字走同一条路
            if ImageText.hasImage(), let image = ImageText.image() {
                let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
                Task { @MainActor [weak self] in
                    let reading = await ImageText.read(image)
                    let text = reading.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { self?.controller.showMessage(L("剪贴板里的图片没有识别出文字")); return }
                    var request = SelectRequest(text: String(text.prefix(4000)), app: app, url: nil, dry: false, source: "hotkey-image")
                    request.prominent = reading.prominent
                    self?.controller.handle(request)
                }
                return
            }
            controller.showMessage(failure.message)
        }
    }

    // MARK: 权限

    /// 没有辅助功能权限时小条完全不会工作：启动就走引导（拉起正确面板 + 引导窗），授权后重启续接
    private func ensureAccessibility() {
        guard !SelectionReader.isTrusted else { return }
        // 自动化验证用：不拉起引导窗与系统设置，避免抢 作者 的前台（日志里记一行，状态可查）
        if CommandLine.arguments.contains("--no-permission-guide") { Log.info("launch", "辅助功能未授权，引导窗已跳过（--no-permission-guide）"); return }
        Log.info("launch", "辅助功能未授权，拉起权限引导")
        requestAccessibility()
    }

    /// 要辅助功能的唯一入口（启动、菜单栏、设置权限行、开始卡「先开权限」都走这里）
    private func requestAccessibility() {
        PermissionGuideController.shared.ensure(.accessibility, reason: L("选中文字后在旁边弹出下一步小条"),
                                                onGranted: { [weak self] in self?.accessibilityGranted() }, onSkipped: {})
    }

    /// 2026-12-09：授权到手不再重启——本进程里 AX 一翻成真就重装选中监听与右键监听，紧接着出「试一下」小窗。
    /// 进程内值偶尔迟迟不翻（TCC 缓存）：最多等 3 秒，还不行才退回原来的「重启续接」。
    private func accessibilityGranted(attempt: Int = 0) {
        if SelectionReader.isTrusted {
            watcher.stop()
            watcher.start()
            controller.primeBrowserAccessibility(NSWorkspace.shared.frontmostApplication)
            Log.info("launch", "辅助功能已授权，不重启直接生效（等了 \(attempt * 250)ms）")
            if OnboardingState.shouldShow() { showFirstTry() }
            return
        }
        if attempt < 12 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.accessibilityGranted(attempt: attempt + 1) }
            return
        }
        Log.info("launch", "辅助功能已授权但本进程 3 秒内仍未生效，重启续接")
        RelaunchContinuation.write(kind: .accessibility, action: "barReady")
        if !RelaunchContinuation.relaunch(reason: "accessibility granted") {
            _ = RelaunchContinuation.takePending()
            Log.info("launch", "辅助功能已授权，请退出再打开一次 Zapthen")
        }
    }

    // MARK: 设置变化 / PopClip 并行检测

    private func observe() {
        let nc = NotificationCenter.default
        settingsRouter?.start()          // 卡 60：设置变化的唯一订阅点（Foundation/SettingsChangeRouter.swift）
        observers.append(nc.addObserver(forName: .zapthenLanguageDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.languageChanged() }
        })
        // 0.35.0：前台 App 的切换 / 启动 / 退出统一由 SystemSignalObserver 订阅系统，这里只订它
        let hub = SystemSignalObserver.shared
        hub.start()
        // 卡 11：前台切到别的 App 时，剪贴板里还是我们写的摘录 / 标题链接就按目标改格式
        signalSubscriptions.append(hub.onApp([.activated]) { [weak self] _, app in
            let id = app?.bundleIdentifier
            self?.controller.frontAppChanged(id); self?.controller.appActivated(id); self?.controller.primeBrowserAccessibility(app); self?.controller.recordActivation(app); self?.expander?.resetBuffer()
        })
        observers.append(nc.addObserver(forName: SnippetService.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let e = self?.expander, let svc = self?.controller.snippets { e.setEntries(svc.abbreviations()) } }
        })
        // 卡 09：浏览器 / 微信切走时，记下它前台窗口的页面，作为「刚才看的那页」（只在内存里）
        signalSubscriptions.append(hub.onApp([.deactivated]) { [weak self] _, app in
            guard let app else { return }
            self?.controller.appDeactivated(app)
        })
        // 0.29.0：系统截图界面启动 = 用户按了系统截屏键（只看哪个 App 启动，不读任何按键）；下一次打开面板时提示一次
        signalSubscriptions.append(hub.onApp([.launched]) { _, app in
            guard app?.bundleIdentifier == "com.apple.screencaptureui" else { return }
            WhatsNewState(current: Updater.currentVersion).noteScreenshotUI()
        })
        signalSubscriptions.append(hub.onApp([.launched, .terminated]) { [weak self] _, app in
            guard app?.bundleIdentifier == PopClipConflict.bundleID else { return }
            self?.refreshConflict()
        })
    }

    /// 卡 60：快捷键只在相关的设置变了（或命令表变了）才重登记；小条开关、剪贴板历史这些老逻辑照旧每次都跑
    private func makeSettingsRouter() {
        let router = SettingsChangeRouter()
        router.add(.init(name: "hotkeys", keys: ShortcutStore.registrationKeys, prefixes: ShortcutStore.registrationKeyPrefixes, extra: { CommandTable.shared.revision }))
        router.onChange = { [weak self] changed in self?.settingsChanged(hotkeys: changed.contains("hotkeys")) }
        settingsRouter = router
    }

    private func settingsChanged(hotkeys: Bool = true) {
        watcher.reloadSettings()
        if hotkeys {
            registerPanelHotKey()
            registerShortcuts()
        }
        applyClipHistory()
        applySnippetExpand()
        refreshConflict()
    }

    // MARK: 片段缩写展开（卡 18）

    /// 按开关装 / 卸键盘监听。开着但没有输入监控权限时不装（设置页的权限组会提示去开）
    private func applySnippetExpand() {
        guard settings.snippetExpandEnabled else {
            if expander != nil {
                expander?.stop()
                expander = nil; expandPerformer = nil
                Log.info("snippet", "缩写展开已关闭，键盘监听已卸掉")
            }
            return
        }
        if let e = expander, e.isRunning { return }
        guard CGPreflightListenEventAccess() else { Log.info("snippet", "缩写展开已开启，但还没有输入监控权限，未安装键盘监听"); return }
        let e = SnippetExpander()
        let service = controller.snippets
        let performer = SnippetExpandPerformer(service: service, ownPasteboard: controller.ownPasteboard,
                                               clipboardForPlaceholder: { [weak self] in self?.controller.clipboardTextForPlaceholder() },
                                               report: { via, result in
            Log.info("snippet", "缩写展开 via=\(via.rawValue) result=\(result.rawValue)")         // 只记走哪条路、成不成功
            Telemetry.shared.track(.snippetExpand(via: via, result: result))
        })
        e.setEntries(service.abbreviations())
        e.isSuppressed = { ExpansionGuard.isSuppressed(excluded: Set(BarSettings().excluded)) }
        e.onMatch = { [weak performer] hit in performer?.expand(hit) }
        e.onUndoKey = { [weak performer] in performer?.handleUndoKey() }
        if e.start() {
            expander = e; expandPerformer = performer
            Log.info("snippet", "缩写展开键盘监听已安装（只听不拦） 缩写数=\(service.abbreviations().count)")
        } else {
            Log.error("snippet", "缩写展开键盘监听没有装上（系统没有放行）")
        }
    }

    /// 设置里打开 / 关闭「输入缩写自动展开」。打开：没有输入监控权限就走引导窗，授权后装监听；装不上就重启续接；用户放弃则把开关放回关
    private func snippetExpandToggled(_ on: Bool) {
        guard on else { applySnippetExpand(); return }
        PermissionGuideController.shared.ensure(.inputMonitoring, reason: L("输入缩写自动展开片段"), onGranted: { [weak self] in
            guard let self else { return }
            self.applySnippetExpand()
            if self.expander == nil, self.settings.snippetExpandEnabled {
                RelaunchContinuation.write(kind: .inputMonitoring, action: "snippetReady")
                if !RelaunchContinuation.relaunch(reason: "input monitoring granted") { _ = RelaunchContinuation.takePending() }
            }
        }, onSkipped: { [weak self] in
            self?.clipboardModel?.revertSnippetExpand()
            Log.info("snippet", "输入监控没有授权，缩写展开开关已放回关")
        })
    }

    /// 0.28.0：按注册表向系统登记快捷键（Carbon，不要权限）。同一个组合键只让排在前面的一条登记；
    /// 命令被删 / 小工具卸载 / 键被改了，就撤掉旧的。随手面板另走 `registerPanelHotKey`（要记登记结果与遥测）。
    private func registerShortcuts() {
        let board = ShortcutCenter.shared.board()
        var wanted = board.registrable()
        wanted[ShortcutID.panel] = nil
        for (id, cur) in shortcutKeys where wanted[id] != cur.spec { shortcutKeys[id] = nil }
        shortcutFailed = shortcutFailed.filter { wanted[$0.key] == $0.value }
        for (id, spec) in wanted where shortcutKeys[id] == nil && shortcutFailed[id] != spec {
            guard let command = board.command(id) else { continue }
            let carbonID = shortcutCarbonID(id)
            let action = command.action
            let key = HotKey(keyCode: spec.keyCode, modifiers: spec.modifiers, id: carbonID) { [weak self] in
                DispatchQueue.main.async { self?.performShortcut(id: id, action: action) }
            }
            if let key {
                shortcutKeys[id] = (spec, key)
                Log.info("launch", "快捷键登记 \(id)=\(spec.display) 成功")
            } else {
                shortcutFailed[id] = spec
                Log.info("launch", "快捷键登记 \(id)=\(spec.display) 失败 status=\(HotKey.lastFailureStatus)")
            }
        }
    }

    /// 每个命令固定一个 Carbon id（1～4 是旧的四个，随手面板用 3）
    private func shortcutCarbonID(_ id: String) -> UInt32 {
        if let n = shortcutCarbonIDs[id] { return n }
        let n = UInt32(100 + shortcutCarbonIDs.count)
        shortcutCarbonIDs[id] = n
        return n
    }

    private func performShortcut(id: String, action: ShortcutAction) {
        Telemetry.shared.track(.shortcutUsed(command: id))
        CommandTable.shared.run(action, via: .hotkey)
    }

    /// 0.34.0：命令的执行闭包只在这里登记一次（原先 runShortcut 的 switch + AppController 里 homeResultChosen / entryChosen 各一份）。
    /// 按快捷键、点常驻快捷方式、面板首页结果、菜单项四处都走 `CommandTable.run`，执行同一个闭包；`via` 只决定个别入口的收尾（遥测来源、提示）
    private func registerCommandHandlers() {
        let table = CommandTable.shared
        let c = controller!
        table.handle(["showPanel"]) { [weak self] _ in self?.panelHotKeyPressed() }
        table.handle(["pasteList"]) { [weak self] _ in self?.clipHotKeyPressed() }
        table.handle(["selectionActions"]) { [weak self] _ in self?.hotKeyPressed() }
        table.handle(["screenshot"]) { call in c.takeScreenshot(via: call.via == .home ? .panel : .hotkey) }
        table.handle(["recognizeClipboardImage"]) { _ in c.recognizeClipboardImage() }
        table.handle(["newNote"]) { call in c.newNote(via: call.via == .home ? .panel : .hotkey) }
        table.handle(["openNotes"]) { _ in c.openLibrary(tab: .notes, via: .hotkey) }
        table.handle(["openSettings"]) { [weak self] _ in self?.openSettings() }
        table.handle(["openShelf"]) { _ in c.shelf.openView() }
        table.handle(["openToolsWindow"]) { call in if case .openToolsWindow(let tool) = call.action { c.openTools(tool) } }
        table.handle(["panelQuery"]) { call in if case .panelQuery(let query) = call.action { c.tryPanel(query) } }
        table.handle(["timerStart", "timerStartSpec"]) { call in
            guard ToolPluginStore().isEnabled(.timer) else { return }
            if case .timerStartSpec(let spec) = call.action { c.timerController.start(spec) } else { c.timerController.start(TimerSpec(kind: .pomodoro)) }
        }
        table.handle(["timerStop"]) { _ in c.timerController.stop() }
        table.handle(["timerControl"]) { call in if case .timerControl(let action) = call.action { c.timerController.perform(action) } }
        table.handle(["keepAwakeToggle"]) { _ in
            if c.keepAwakeController.isOn { c.keepAwakeController.stop() } else { c.keepAwakeController.start(.indefinite) }
        }
        table.handle(["keepAwakeStart"]) { call in if case .keepAwakeStart(let choice) = call.action { c.keepAwakeController.start(choice) } }
        table.handle(["keepAwakeStop"]) { _ in c.keepAwakeController.stop() }
        table.handle(["openPinned"]) { call in
            if case .openPinned(let entryID) = call.action, let entry = PinnedEntryStore().load().first(where: { $0.id == entryID }) { c.openPinned(entry) }
        }
        table.registerHealthCommands(message: { c.showMessage($0) })
    }

    /// 0.34.0：菜单栏下拉里除原有菜单项之外的分节，一律在这里注册（顺序由 MenuSlot 固定，不由注册先后决定）
    private func registerMenuSections() {
        let registry = MenuSectionRegistry.shared
        registry.register(HealthMenuSection.make(openSettings: { [weak self] in self?.openSettings() }))
        registry.register(CommandTable.shared.menuSection())
        // 0.36.0：菜单展开期间，各节的文字由统一调度每 2 秒刷新一次（只在菜单打开时有活；节和行数不变才原地更新）
        TickScheduler.shared.subscribe(TickSubscription(id: "menu.sections", visibleInterval: 2, hiddenInterval: .infinity, isActive: { [weak self] in self?.menuIsOpen ?? false },
                                                       run: { [weak self] _ in self?.menuSections.refreshOpen() }))
    }

    private var menuIsOpen = false

    /// 0.36.0：菜单栏下拉打开 / 关上 = 统一调度里的「可见」信号之一（另一个是随手面板）
    func menuWillOpen(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        menuIsOpen = true
        TickScheduler.shared.setVisible(true, source: "menu")
        TickScheduler.shared.poke()
    }

    func menuDidClose(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        menuIsOpen = false
        TickScheduler.shared.setVisible(false, source: "menu")
        TickScheduler.shared.poke()
    }

    /// 卡 13：随手面板的快捷键。只向系统登记一个组合键（Carbon），不读任何按键、不要权限。
    /// 不处理和别的 App 的冲突（作者 要用 Zapthen 替掉 uTools）；系统拒绝时只记日志，设置页给一句中性提示。
    private func registerPanelHotKey() {
        // 0.28.0：面板快捷键也可以「清除」；清除等于关掉。同一个键被注册表里排在前面的命令占着时由 registerShortcuts 让位（面板排第一）
        let stored = ShortcutCenter.shared.spec(ShortcutID.panel).flatMap { ReservedShortcuts.isReserved($0) ? nil : $0 }
        let enabled = settings.panelHotkeyEnabled && stored != nil, spec = stored ?? settings.panelHotkey
        let attempted = PanelHotkey.shouldRegister(enabled: enabled, spec: spec, others: [])
        if let applied = panelHotKeyApplied, applied.enabled == enabled, applied.spec == spec, applied.attempted == attempted { return }
        panelHotKey = nil
        var succeeded = false
        if attempted {
            HotKey.lastFailureStatus = noErr
            panelHotKey = HotKey(keyCode: spec.keyCode, modifiers: spec.modifiers, id: 3) { [weak self] in
                DispatchQueue.main.async { self?.panelHotKeyPressed() }
            }
            succeeded = panelHotKey != nil
        }
        let result = PanelHotkey.result(enabled: enabled, attempted: attempted, succeeded: succeeded)
        panelHotKeyApplied = (enabled, spec, attempted)
        PanelHotkeyStatus.shared.result = result
        let status = attempted ? HotKey.lastFailureStatus : noErr
        Log.info("launch", "快捷键登记 面板=\(spec.display) 结果=\(result == .registered ? "成功" : result == .failed ? "失败" : "已关闭") status=\(status)")
        let key = "\(result.rawValue)/\(PanelHotkey.comboBucket(spec))"
        if key != panelHotKeyTracked {
            panelHotKeyTracked = key
            Telemetry.shared.track(.hotkey(result: result, combo: PanelHotkey.comboBucket(spec)))
        }
    }

    private func panelHotKeyPressed() {
        switch PanelHotkey.pressAction(panelVisible: controller.panelIsVisible, homePanel: controller.homePanelVisible) {
        case .dismiss: controller.closeHomePanel(reason: "hotkey-toggle")
        case .show: controller.showEntryByHotkey()
        }
    }

    private func clipHotKeyPressed() {
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let point = SelectionReader.caretPoint() ?? NSEvent.mouseLocation
        controller.showClipList(via: .hotkey, near: point, targetApp: app)
    }

    /// 每 0.5 秒看一次通用剪贴板的变化（读 changeCount 不需要任何权限）；历史 / 去参数各自按开关决定要不要读内容
    private func applyClipHistory() {
        let general = NSPasteboardAdapter(.general)
        if settings.clipHistoryEnabled {
            if clipRecorder == nil {
                let recorder = ClipRecorder(pasteboard: general, store: controller.store,
                                            frontApp: { NSWorkspace.shared.frontmostApplication?.bundleIdentifier },
                                            excludedApps: { Set(BarSettings().excluded) })
                recorder.baseline()
                recorder.pageReader = { [weak self] app, done in self?.controller.readPageForClip(app: app, done: done) ?? done(nil) }
                clipRecorder = recorder
            }
        } else {
            clipRecorder = nil
        }
        if settings.linkCleanEnabled {
            if linkTidier == nil {
                linkTidier = LinkTidier(pasteboard: general, frontApp: { NSWorkspace.shared.frontmostApplication?.bundleIdentifier },
                                        excludedApps: { Set(BarSettings().excluded) })
            }
        } else {
            linkTidier = nil
        }
        // 定时器一直开着：除了历史 / 去参数，还要记剪贴板最近一次变化的时间（入口面板的「刚复制」）；读 changeCount 不需要任何权限
        guard clipTimer == nil else { return }
        clipTimer = Timer.scheduledTimer(withTimeInterval: ClipRecorder.pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickClipboard() }
        }
        clipTimer?.tolerance = 0.2
    }

    /// 一拍：先看是不是要清洗的网址，再交给历史记录器。
    /// 历史开着时记录器本来就要读内容，直接清；历史关着时先问系统「像不像网址」（只给结论、不读内容），像才读。
    private func tickClipboard() {
        controller.clipboardTick()
        if let tidier = linkTidier, tidier.hasPendingChange {
            if let recorder = clipRecorder {
                if case .cleaned(let change)? = tidier.check() { recorder.adopt(changeCount: change); linkCleaned() }
            } else if !detectingURL {
                detectingURL = true
                let pb = NSPasteboard.general
                let change = pb.changeCount
                Task { @MainActor [weak self] in
                    let found = (try? await pb.detectedPatterns(for: [\NSPasteboard.DetectedValues.probableWebURL])) ?? []
                    guard let self else { return }
                    self.detectingURL = false
                    guard pb.changeCount == change, let tidier = self.linkTidier else { return }      // 又变了：下一拍重来
                    if found.contains(\NSPasteboard.DetectedValues.probableWebURL) {
                        if case .cleaned? = tidier.check() { self.linkCleaned() }
                    } else {
                        tidier.skipCurrent()
                    }
                }
            }
        }
        clipRecorder?.poll()
    }

    private func linkCleaned() {
        Log.info("clip", "复制到的网址已去掉跟踪参数")
        Telemetry.shared.track(.clipTidy(kind: .linkCleaned))
    }

    private var conflict: Bool { settings.enabled && PopClipConflict.isRunning }

    private func refreshConflict() {
        popclipWarn.isHidden = !conflict
        refreshStats()
    }

    // MARK: 菜单栏

    private func setUpStatusItem() {
        statusItem = ZapthenStatusItem.make(MenuBarTidy.mainName)
        controller.menuBarTidy.mainItem = { [weak self] in self?.statusItem }
        let icon = NSImage(named: "MenuBarIcon") ?? NSImage(systemSymbolName: "arrow.turn.down.right", accessibilityDescription: "Zapthen")
        icon?.isTemplate = true
        icon?.accessibilityDescription = "Zapthen"
        statusItem.button?.image = icon
        statusItem.button?.imagePosition = .imageLeading
        baseIcon = icon
        refreshStatusDot()
        updateBarReadout(SystemModule.shared.barLayout())
        installShelfDrop()
        menu.delegate = self
        statusItem.menu = menu
        populateMenu()
        NotificationCenter.default.addObserver(forName: .nextStepOpenTranslationPack, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.openTranslationPack() }
        }
    }

    // MARK: 0.40.0 主图标圆点与菜单栏读数（菜单栏读数项在 BarReadoutItem.swift）

    private var baseIcon: NSImage?
    private let barReadout = BarReadoutItem()

    /// 主图标圆点：只有一个，按优先级取最高一项（麦克风已静音 = 红点）；没有圆点就还原成模板图
    func refreshStatusDot() {
        guard statusItem != nil, let base = baseIcon else { return }
        statusItem.button?.image = StatusDotIcon.image(base, dot: StatusDotCenter.shared.top())
    }

    func updateBarReadout(_ layout: BarLayout?) {
        guard statusItem != nil else { return }          // 主图标还没建：等 setUpStatusItem 里再放，菜单栏读数项排在主图标右边
        barReadout.update(layout, timer: controller.timerController, keepAwake: controller.keepAwakeController, openSettings: { [weak self] in
            SettingsNavigator.shared.open(.menubar, focus: ToolPlugin.menuBarTidy.rawValue + "#readout"); self?.openSettings()
        })
    }

    // MARK: 0.33.0 文件拖到菜单栏主图标 = 放进文件架的临时

    private let shelfDropHint = ShelfDropHint()

    /// 在主图标的按钮上盖一层透明的拖放接收层（不新增菜单栏图标，点击照常穿透到图标）
    private func installShelfDrop() {
        guard let button = statusItem.button else { return }
        let drop = ShelfDropView(frame: button.bounds)
        drop.autoresizingMask = [.width, .height]
        drop.accepts = { [weak self] urls in
            guard let shelf = self?.controller.shelf else { return false }
            return !ShelfDrop.accept(urls, store: shelf.store).isEmpty
        }
        drop.onHover = { [weak self] on in
            guard let self, let button = self.statusItem.button else { return }
            if on { self.shelfDropHint.show(below: button) } else { self.shelfDropHint.hide() }
            button.highlight(on)
        }
        drop.onDrop = { [weak self] urls, copy in self?.controller.shelf.add(urls, area: .temp, copy: copy, via: .dragMenubar) }
        button.addSubview(drop)
    }

    /// 菜单栏菜单的全部条目。可重复调用：界面语言切换后整个重建，文案立即换成新语言。
    private func populateMenu() {
        menu.removeAllItems()
        barToggleItem.title = L("选中后自动弹出小条")
        pauseItem.title = L("暂停小条 1 小时")
        legacySecretsItem.title = L("导入旧版密钥…")
        updateAvailableItem.target = self
        updateAvailableItem.isHidden = true
        menu.addItem(updateAvailableItem)
        whatsNewItem.target = self
        whatsNewItem.isHidden = true
        menu.addItem(whatsNewItem)
        pressPausedItem.target = self
        pressPausedItem.isHidden = true
        menu.addItem(pressPausedItem)
        popclipWarn.isEnabled = false
        popclipWarn.attributedTitle = NSAttributedString(string: L("⚠︎ 有别的 App 也在选中文字时弹小条，两者会同时出现"),
                                                         attributes: [.foregroundColor: NSColor.systemOrange, .font: NSFont.menuFont(ofSize: 0)])
        menu.addItem(popclipWarn)
        sectionAnchor.isHidden = true
        menu.addItem(sectionAnchor)           // 分节（读数 / 健康等）插在这个锚点后面，排在原有菜单项上面，见 registerMenuSections
        menu.addItem(topSeparator)
        // 中间能点的几行（面板、粘贴列表、系统开关、小条…）每次展开前由 menuList 插进来
        for item in [panelItem, clipListItem, newNoteItem, toolsItem, screenshotItem, barToggleItem, pauseItem] { item.target = self }
        axItem.target = self
        menu.addItem(axItem)
        libraryItem.title = L("剪贴板与笔记")
        libraryItem.target = self
        menu.addItem(libraryItem)
        let settingsItem = NSMenuItem(title: L("设置…"), action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        let pack = NSMenuItem(title: L("下载翻译语言包…"), action: #selector(openTranslationPack), keyEquivalent: "")
        pack.target = self
        menu.addItem(pack)
        if Updater.isConfigured {
            let check = NSMenuItem(title: L("检查更新…"), action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "")
            check.target = Updater.shared.controller
            menu.addItem(check)
        }
        legacySecretsItem.target = self
        legacySecretsItem.isHidden = true
        menu.addItem(legacySecretsItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: L("退出 Zapthen"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        refreshUpdateBadge()
        menuNeedsUpdate(menu)
    }

    /// 设置里切了界面语言：菜单、窗口标题立即换成新语言（小条、面板每次弹出时现取文案，设置窗口里的页面自己监听重画）
    private func languageChanged() {
        populateMenu()
        settingsWindow?.title = L("Zapthen 设置")
        packWindow?.title = L("Zapthen 翻译语言包")
        controller.retitleLibrary()
        controller.retitleTools()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshStats()
        refreshConflict()
        // 0.29.0：升级后到用户看过「这次更新」之前，菜单里多一项；图标本身不加红点
        whatsNewItem.title = L("这次更新了什么")
        whatsNewItem.isHidden = !WhatsNewState(current: Updater.currentVersion).hasPending
        pressPausedItem.title = L("⚠︎ 长按右键已暂停：Zapthen 响应太慢，点此到设置重新打开")
        pressPausedItem.isHidden = !settings.rightPressAutoPaused || settings.rightPressEnabled
        axItem.title = SelectionReader.isTrusted ? L("辅助功能：已授权") : L("辅助功能：未授权，点此打开设置")
        barToggleItem.state = settings.enabled ? .on : .off
        if let until = settings.pausedUntil, until > Date() {
            let f = DateFormatter(); f.locale = Locale(identifier: Localizer.effectiveLanguage); f.setLocalizedDateFormatFromTemplate("HHmm")
            pauseItem.title = L("已暂停到 %@，点此恢复", f.string(from: until))
        } else {
            pauseItem.title = L("暂停小条 1 小时")
        }
        let center = ShortcutCenter.shared
        panelItem.title = settings.panelHotkeyEnabled ? (center.spec(ShortcutID.panel).map { L("随手面板　%@", $0.display) } ?? L("随手面板")) : L("随手面板")
        clipListItem.title = center.spec(ShortcutID.clip).map { L("粘贴列表　%@", $0.display) } ?? L("粘贴列表")
        toolsItem.title = L("小工具")
        newNoteItem.title = L("新建笔记")
        // 0.22.0：截图只在设置里打开后才出现在菜单栏
        screenshotItem.title = center.spec(ShortcutID.screenshot).map { L("截图　%@", $0.display) } ?? L("截图")
        // 0.24.0：防休眠只在加载了「防休眠」小工具后才出现在菜单栏（开着时还有单独的杯子）
        let awake = ToolPluginStore().isEnabled(.keepAwake)
        if awake {
            keepAwakeItem.title = controller.keepAwakeController.isOn ? L("防休眠：开着") : L("防休眠")
            keepAwakeItem.submenu = KeepAwakeController.menu(target: controller.keepAwakeController, on: controller.keepAwakeController.isOn)
        }
        menuSections.refresh(in: menu, after: sectionAnchor, trailingSeparators: true)
        // 上面什么横幅都没有、或已经有分节自带的线时，不画这条
        topSeparator.isHidden = menuSections.hasInserted || [updateAvailableItem, whatsNewItem, pressPausedItem, popclipWarn].allSatisfy(\.isHidden)
        menuList.refresh(in: menu, after: topSeparator)
        refreshLegacySecretsItem()
    }

    /// 名单里有自己样子的几行：现成的菜单项（打勾、子菜单、已暂停到几点）和系统开关
    private func menuItem(for id: String) -> MenuListHost.Special {
        switch id {
        case ShortcutID.panel: return .item(panelItem)
        case ShortcutID.clip: return .item(clipListItem)
        case ShortcutID.newNote: return .item(newNoteItem)
        case ShortcutID.openTools: return .item(toolsItem)
        case ShortcutID.screenshot: return settings.screenshotEnabled ? .item(screenshotItem) : .hidden
        case ShortcutID.keepAwake: return ToolPluginStore().isEnabled(.keepAwake) ? .item(keepAwakeItem) : .hidden
        case MenuListStore.barToggle: return .item(barToggleItem)
        case MenuListStore.barPause: return .item(pauseItem)
        default:
            guard let k = SystemModule.menuKinds.first(where: { $0.commandID == id }) else { return .none }
            return SystemModule.shared.menuLine(k).map { .line($0) } ?? .hidden
        }
    }

    /// 「通用 → 高级 → 诊断」里那一行：累计弹出与漏弹（原先在菜单栏里）
    private func barSummaryText() -> String {
        let rows = (try? controller.store.barSummary()) ?? []
        let shown = rows.reduce(0) { $0 + $1.shown }, misses = rows.reduce(0) { $0 + $1.misses }
        return L("小条：累计弹出 %lld 次 · 漏弹 %lld 次", shown, misses)
    }

    private func refreshUpdateBadge() {
        if let v = Updater.shared.pendingVersion {
            updateAvailableItem.title = L("⬆︎ 有新版本 %@，点此更新", v)
            updateAvailableItem.isHidden = false
        } else {
            updateAvailableItem.isHidden = true
        }
        refreshStats()
    }

    @objc private func openWhatsNew() { controller.showWhatsNew() }
    @objc private func openLibrary() { controller.openLibrary(via: .menubar) }
    @objc private func openPanelFromMenu() { controller.showEntryByHotkey() }
    @objc private func openClipListFromMenu() { clipHotKeyPressed() }
    @objc private func openToolsFromMenu() { controller.openToolsFromMenu() }
    @objc private func newNoteFromMenu() { controller.newNote(via: .button) }
    @objc private func screenshotFromMenu() { controller.takeScreenshot(via: .menubar) }

    @objc private func updateNow() { Updater.shared.updateFromMenu() }

    private func refreshStats() {
        statusItem.button?.title = (conflict ? " ⚠︎" : "") + (Updater.shared.pendingVersion != nil ? " ⬆︎" : "")
    }

    @objc private func toggleBar() {
        settings.enabled.toggle()
        settingsChanged()
    }

    @objc private func togglePause() {
        if let until = settings.pausedUntil, until > Date() { settings.pausedUntil = nil }
        else { settings.pausedUntil = Date().addingTimeInterval(3600) }
        settingsChanged()
    }

    @objc private func openAccessibilitySettings() {
        // 2026-12-09：未授权时走统一引导（引导窗 + 授权后不重启直接生效 + 「试一下」）；已授权就只打开系统设置那一页
        guard SelectionReader.isTrusted else { requestAccessibility(); return }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    private var settingsWindow: NSWindow?
    private var permissionsModel: PermissionsModel?
    private var settingsPoller: SettingsStatusPoller?

    /// 让设置窗口的状态对象在后台重查一遍（权限 + 备忘录 / Day One / flomo）；只在后台查，主线程只收结果
    private func refreshSettingsStatus() {
        guard let p = permissionsModel else { return }
        p.refresh(items: p.needed)
    }
    private var packWindow: NSWindow?

    @objc private func openTranslationPack() {
        if packWindow == nil {
            let host = NSHostingController(rootView: TranslationPackView())
            let w = NSWindow(contentViewController: host)
            w.title = L("Zapthen 翻译语言包")
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            packWindow = w
        }
        packWindow?.center()
        NSApp.activate(ignoringOtherApps: true)
        packWindow?.makeKeyAndOrderFront(nil)
    }

    /// 用户点菜单主动打开，这里才激活本 App（小条和面板流程里从不激活）
    @objc private func openSettings() { showSettings(activate: true) }

    private func showSettings(activate: Bool) {
        if settingsWindow == nil {
            let updater = Updater.shared
            let clipboard = ClipboardSettingsModel(store: controller.store)
            clipboard.onHistoryChanged = { [weak self] _ in self?.applyClipHistory() }
            clipboard.onOpenLibrary = { [weak self] tab in self?.controller.openLibrary(tab: tab, via: .settings) }
            clipboard.onSnippetExpandChanged = { [weak self] on in self?.snippetExpandToggled(on) }
            clipboard.onScreenshotChanged = { [weak self] in self?.settingsChanged() }
            // 0.33.0：设置 →「文件架」一组：在访达中打开、清掉旧的、有几个已放满
            clipboard.shelf.onOpenFolder = { [weak self] in self?.controller.shelf.openFolderInFinder() }
            clipboard.shelf.onClean = { [weak self] in self?.controller.shelf.cleanOld() ?? 0 }
            clipboard.shelf.onRefresh = { [weak self] in
                guard let shelf = self?.controller.shelf else { return (false, 0) }
                shelf.refresh()
                return (shelf.store.locations.followsCloud, shelf.store.oldEntries(days: shelf.oldDays).count)
            }
            clipboardModel = clipboard
            let make: (SettingsSection) -> SettingsView = { section in SettingsView(
                section: section,
                login: .init(isEnabled: { LoginItem.isEnabled }, set: { LoginItem.set($0) }),
                update: Updater.isConfigured
                    ? SettingsView.UpdateHook(autoCheck: { updater.automaticallyChecks }, setAutoCheck: { updater.automaticallyChecks = $0 },
                                              lastCheck: { updater.updater.lastUpdateCheckDate }, checkNow: { updater.checkNow() },
                                              version: Updater.currentVersion)
                    : nil,
                clipboard: clipboard) }
            let ai = AIAccessModel(store: controller.store, helperPath: Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/zapthen-mcp").path)
            ai.copyToPasteboard = { text in
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(text, forType: .string)
            }
            ai.openExportFolder = { [weak self] in
                guard let store = self?.controller.store else { return }
                var dir = ItemExporter(db: store.items).directory
                if case .cloud(let cloudDir) = SyncService.dailyExportPlan() { dir = cloudDir }
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                NSWorkspace.shared.open(dir)
            }
            ai.onToggled = { on in
                Log.info("items", "AI 读取开关 → \(on ? "开" : "关")")
                Telemetry.shared.track(.aiAccess(on: on))
            }
            aiModel = ai
            let permissions = PermissionsModel(hook: permissionsHook())
            permissionsModel = permissions
            let diagnostics = SettingsView.DiagnosticsHook(summary: { [weak self] in self?.barSummaryText() ?? "" },
                                                           revealData: { [weak self] in self?.revealDatabase() })
            let host = NSHostingController(rootView: SettingsRootView(make: make, model: ActionsSettingsModel(availability: .live), ai: ai,
                                                                       permissions: permissions, diagnostics: diagnostics, sync: sync,
                                                                       tryPanel: { [weak self] q in self?.controller.tryPanel(q) }, plugins: .shared))
            let w = NSWindow(contentViewController: host)
            w.title = L("Zapthen 设置")
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            settingsWindow = w
            // 设置窗口可见时每 3 秒刷新一次系统状态；窗口关了就停（Poller 自己发现不可见也会停）
            settingsPoller = SettingsStatusPoller(isVisible: { [weak self] in self?.settingsWindow?.isVisible == true },
                                                  tick: { [weak self] in self?.refreshSettingsStatus() })
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.settingsPoller?.stop() }
            }
            NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if self?.settingsWindow?.isVisible == true { self?.refreshSettingsStatus() } }
            }
        }
        settingsPoller?.start()
        refreshSettingsStatus()
        if let w = settingsWindow {
            w.contentView?.layoutSubtreeIfNeeded()
            let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
            let v = screen.visibleFrame
            w.setFrameOrigin(NSPoint(x: v.midX - w.frame.width / 2, y: v.midY - w.frame.height / 2))
        }
        if activate { NSApp.activate(ignoringOtherApps: true) }
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// 菜单栏 App 没有主菜单时，窗口里的 ⌘C / ⌘V / ⌘X / ⌘A / ⌘Z 没人响应（设置里所有输入框都不能粘贴）。
    /// 装一个只含「编辑」的主菜单；accessory 模式下不显示，但快捷键在有窗口前台时生效。
    static func installEditMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem); appItem.submenu = NSMenu()
        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        NSApp.mainMenu = main
    }

    /// 设置 → 通用 → 权限：状态用活探针查，「打开」走统一的引导窗（授权后自动变绿）
    private func permissionsHook() -> PermissionsHook {
        PermissionsHook(
            status: { item in
                let granted: Bool
                switch item {
                case .accessibility: granted = PermissionCheck.live(.accessibility) ?? PermissionCheck.inProcess(.accessibility)
                case .inputMonitoring: granted = PermissionCheck.live(.inputMonitoring) ?? PermissionCheck.inProcess(.inputMonitoring)
                case .screenRecording: granted = PermissionCheck.live(.screenRecording) ?? PermissionCheck.inProcess(.screenRecording)
                case .reminders: granted = PermissionCheck.inProcess(.reminders)
                case .fullDisk: granted = PermissionCheck.inProcess(.fullDiskAccess)
                case .notes: granted = SystemProbe.shared.snapshot().notes == .connected      // 实际由 system 一并查；这里只读缓存
                }
                return granted ? .granted : .missing
            },
            open: { [weak self] item in
                let guide = PermissionGuideController.shared
                switch item {
                case .accessibility:
                    self?.requestAccessibility()
                case .inputMonitoring:
                    guide.ensure(.inputMonitoring, reason: L("输入缩写自动展开片段"), onGranted: {
                        self?.applySnippetExpand()
                        if self?.expander == nil, self?.settings.snippetExpandEnabled == true {
                            RelaunchContinuation.write(kind: .inputMonitoring, action: "snippetReady")
                            if !RelaunchContinuation.relaunch(reason: "input monitoring granted") { _ = RelaunchContinuation.takePending() }
                        }
                    }, onSkipped: {})
                case .screenRecording:
                    guide.ensure(.screenRecording, reason: L("把屏幕上框选的一块放进剪贴板"), onGranted: {}, onSkipped: {})
                case .reminders:
                    guide.ensure(.reminders, reason: L("把待办写进系统提醒事项"), onGranted: {}, onSkipped: {})
                case .fullDisk:
                    guide.ensure(.fullDiskAccess, reason: L("搜 Safari 书签"), onGranted: { self?.controller.refreshBookmarks() }, onSkipped: {})
                case .notes:
                    break       // 连接备忘录由 PermissionsModel.connectNotes 处理（后台，按钮显示「正在连接…」）
                }
            },
            system: { SystemProbe.shared.refresh() },
            connectNotes: { await NotesAutomation.connect() },
            openNotesSettings: {
                if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") { NSWorkspace.shared.open(u) }
            })
    }

    @objc private func revealDatabase() {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: Store.defaultPath)])
    }
}
