import AppKit
import NextStepKit

// 0.63.0 菜单栏收纳的新做法（macOS 27 起）：菜单栏上只有一个 « / »，收起 = 让系统只显示名单里的 App 图标，放出 = 撤销。
// 哪些图标收起由设置页的两组决定（存的是「收起时藏起」那组），不再有细线、撑开的空白、按住 ⌘ 拖过线。
// 和屏幕有没有刘海、接了几块屏都无关。系统开关的封装在 Kit 的 `MenuBarVisibilityAssertion`。
// 0.70.9：macOS 27.4 起系统拒绝第三方用那个开关，被拒就改走逐 App 的「允许在菜单栏显示」（Kit 的 `MenuBarSwitchEngine`）。
// 按「这个系统版本上有没有被拒」来选，不写死版本号：苹果放开了，换系统版本后会自己换回来。

@MainActor
final class MenuBarVisibilityController {
    private var item: NSStatusItem?
    private var assertion: MenuBarVisibilityAssertion?
    private var autoCollapse: DispatchWorkItem?
    private var refreshWork: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []
    private var lastToggle = Date.distantPast
    private var expandedAt = Date.distantPast
    private let switches = MenuBarSwitchEngine()
    private var usesSwitches = false
    /// 这次收起是用户自己点的：缺文件授权时才弹打开面板，自动收起不打扰
    private var userAsked = false
    private var isAsking = false
    /// 每次收放加一，晚回来的复查看到号变了就停
    private var generation = 0
    /// 收起前真正画在菜单栏上的、这次要藏的 App：复查时看它们走没走、回没回
    private var drawnBefore: Set<String> = []
    private var agentRestartedAt = Date.distantPast
    private static let refusedBuildKey = "menuBarTidyRefusedBuild"
    private static let osBuild: String = {
        var size = 0
        sysctlbyname("kern.osversion", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("kern.osversion", &buf, &size, nil, 0)
        return String(cString: buf)
    }()
    /// 状态变了告诉外面（旧控制器把它转给设置页和菜单标题）
    var onChange: (Bool) -> Void = { _ in }

    private(set) var isCollapsed = false { didSet { onChange(isCollapsed) } }
    var isActive: Bool { item != nil }

    func start() {
        guard item == nil else { return }
        // « 放在最右（见 `MenuBarTidy.toggleName`）。只在没有记录时写：用户自己拖过之后以用户的为准
        let positionKey = MenuBarTidy.positionKey(MenuBarTidy.toggleName)
        if UserDefaults.standard.object(forKey: positionKey) == nil { UserDefaults.standard.set(MenuBarTidy.togglePosition, forKey: positionKey) }
        let it = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        it.autosaveName = MenuBarTidy.toggleName
        it.button?.target = self
        it.button?.action = #selector(clicked)
        it.button?.sendAction(on: [.leftMouseUp])
        it.button?.setAccessibilityIdentifier(MenuBarIconReader.dividerID)
        item = it
        draw()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleReapply() }
            })
        }
        MenuBarTidyState.shared.useList { [weak self] in
            guard let self else { return }
            self.onChange(self.isCollapsed)      // 自己的主图标换了组：收着时马上跟着变
            self.scheduleReapply(after: 0.2)
        }
        MenuBarTidyState.shared.onGrant = { [weak self] in self?.askForAccess() }
        MenuBarListAccess.resume()
        // `ZAPTHEN_TIDY_SWITCHES=1`：在还没被系统拒绝的版本上强制走新引擎，排查时用
        if UserDefaults.standard.string(forKey: Self.refusedBuildKey) == Self.osBuild || ProcessInfo.processInfo.environment["ZAPTHEN_TIDY_SWITCHES"] != nil { useSwitches() }
        let collapsed = UserDefaults.standard.bool(forKey: MenuBarTidy.collapsedKey)
        if !(collapsed && usesSwitches), switches.needsRecovery {
            Log.info("menubar", "上次没来得及还原，现在还原 结果=\(switches.restore())")
            settleLater()
        }
        Log.info("menubar", "收纳已开（\(usesSwitches ? "逐 App 开关" : "系统开关")）")
        if collapsed {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.collapse() }
        }
    }

    func stop() {
        autoCollapse?.cancel()
        refreshWork?.cancel()
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers = []
        assertion?.invalidate()
        assertion = nil
        generation += 1
        if switches.needsRecovery { switches.restore(); settleLater() }
        MenuBarTidyState.shared.report(needsListAccess: false)
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
        isCollapsed = false
        UserDefaults.standard.set(false, forKey: MenuBarTidy.collapsedKey)
        MenuBarTidyState.shared.report(gaveUp: false)
        Log.info("menubar", "收纳已关")
    }

    /// 退出前把拨过的系统开关拨回去。「收着」这件事照样记着，下次启动再收
    func restoreForQuit() {
        generation += 1
        if switches.needsRecovery { switches.restore() }
    }

    func toggle() {
        userAsked = !isCollapsed
        MenuBarTidyState.shared.report(gaveUp: false)
        if Date().timeIntervalSince(lastToggle) < 3 {
            Telemetry.shared.track(.menuBarTidyTrouble(action: .retoggle, mode: mode, screenWidth: screenWidth))
            Log.info("menubar", "3 秒内又点了一次，这次去\(isCollapsed ? "放出" : "收起")")
        }
        lastToggle = Date()
        isCollapsed ? expand() : collapse()
    }

    private var mode: TelemetryEvent.TidyMode { usesSwitches ? .switches : .list }
    private var screenWidth: Int { Int((item?.button?.window?.screen ?? NSScreen.main)?.frame.width ?? 0) }

    /// 「收起时藏起」那组 App 的路径。不含 Zapthen 自己：系统开关按整个 App 管，会连 « 一起藏掉，自己的主图标由 `MenuBarTidyController.syncMain` 收
    private var hiddenPaths: Set<String> { Set(MenuBarTidyState.shared.hiddenList.map(\.id).filter { !$0.hasPrefix(MenuBarSystemItem.idPrefix) && $0 != MenuBarTidyState.ownPath }) }
    private var hiddenSystem: Set<MenuBarSystemItem> { Set(MenuBarTidyState.shared.hiddenList.compactMap { MenuBarSystemItem(id: $0.id) }) }

    private func allowedNow() -> [String] {
        let running = NSWorkspace.shared.runningApplications.compactMap { app -> MenuBarAllowList.RunningApp? in
            guard let id = app.bundleIdentifier, let url = app.bundleURL ?? app.executableURL else { return nil }
            return MenuBarAllowList.RunningApp(bundleID: id, appPath: MenuBarIconSplit.outerApp(url.path))
        }
        return MenuBarAllowList.allowed(running: running, hiddenPaths: hiddenPaths, hiddenBundleIDs: Set(hiddenSystem.compactMap(\.bundleID)), own: Bundle.main.bundleIdentifier ?? AppIdentity.bundleID)
    }

    private func collapse() {
        autoCollapse?.cancel()
        guard item != nil else { return }
        isCollapsed = true
        UserDefaults.standard.set(true, forKey: MenuBarTidy.collapsedKey)
        draw()
        apply()
    }

    /// 按此刻的名单让系统隐藏。先让新的一份生效，再撤销旧的，中间图标不会全闪出来一下
    private func apply() {
        guard isCollapsed else { return }
        if usesSwitches { return applySwitches() }
        let allowed = allowedNow()
        let system = hiddenSystem
        let hidden = hiddenPaths.count + system.count
        let next = MenuBarVisibilityAssertion()
        let previous = assertion
        assertion = next
        next.activate(allowedBundleIDs: allowed, hiddenSystemItems: system) { [weak self] ok in
            previous?.invalidate()
            guard let self, self.assertion === next else { return }
            if ok {
                Log.info("menubar", "收起（系统开关）放行=\(allowed.count) 藏起=\(hidden)")
            } else {
                Log.error("menubar", "系统拒绝了收纳开关（\(Self.osBuild)），改用逐 App 开关")
                Telemetry.shared.track(.menuBarTidyTrouble(action: .heal, reason: .native, mode: .list, screenWidth: self.screenWidth))
                UserDefaults.standard.set(Self.osBuild, forKey: Self.refusedBuildKey)
                self.assertion = nil
                self.useSwitches()
                self.apply()
            }
        }
    }

    private func useSwitches() {
        usesSwitches = true
        MenuBarTidyState.shared.useSwitches()
        MenuBarTidyState.shared.report(needsListAccess: !switches.hasAccess)
    }

    // MARK: 逐 App 开关

    /// 「收起时藏起」那组的包名：App 自己的，加上它包里正在画图标的帮手进程的。没在跑的也算，它启动时图标就不会冒出来
    private func hiddenBundleIDs() -> Set<String> {
        let paths = hiddenPaths
        var ids = Set(paths.compactMap { Bundle(path: $0)?.bundleIdentifier })
        for app in NSWorkspace.shared.runningApplications {
            guard let id = app.bundleIdentifier, let url = app.bundleURL ?? app.executableURL, paths.contains(MenuBarIconSplit.outerApp(url.path)) else { continue }
            ids.insert(id)
        }
        ids.remove(Bundle.main.bundleIdentifier ?? AppIdentity.bundleID)
        return ids
    }

    private func applySwitches() {
        generation += 1
        let now = generation, ids = hiddenBundleIDs(), system = hiddenSystem, paths = hiddenPaths
        let first = !switches.needsRecovery         // 已经收着、只是重算名单时，图标早就不在了，不拿来当对照
        Task { [weak self] in
            if first {
                let drawn = await Task.detached(priority: .userInitiated) { MenuBarAgentProbe.drawnApps() }.value
                guard let self, now == self.generation, self.isCollapsed else { return }
                self.drawnBefore = (drawn ?? []).intersection(paths)
            }
            guard let self, now == self.generation, self.isCollapsed else { return }
            self.switches.hide(apps: ids, system: system) { [weak self] outcome in
                guard let self, now == self.generation else { return }
                switch outcome {
                case .ok(let missing):
                    self.userAsked = false
                    MenuBarTidyState.shared.report(needsListAccess: false)
                    Log.info("menubar", "收起（逐 App 开关）App=\(ids.count) 系统=\(system.count) 系统没登记的=\(missing)")
                    self.verify(hidden: true, generation: now)
                case .noAccess:
                    Log.info("menubar", "还没有系统名单的访问权，图标全部放出")
                    MenuBarTidyState.shared.report(needsListAccess: true)
                    self.expand(autoCollapse: false)
                    if self.userAsked { self.userAsked = false; self.askForAccess() }
                case .failed:
                    self.giveUp()
                }
            }
        }
    }

    private func giveUp() {
        Log.error("menubar", "逐 App 开关没生效，图标全部放出")
        Telemetry.shared.track(.menuBarTidyTrouble(action: .gaveUp, reason: .native, mode: mode, screenWidth: screenWidth))
        MenuBarTidyState.shared.report(gaveUp: true)
        expand(autoCollapse: false)
    }

    /// 写进去不等于生效：1.5 秒后看菜单栏进程真正画着谁。原来在的一个都没走（或一个都没回来），说明它没理会，重启它一次
    private func verify(hidden: Bool, generation now: Int, afterRestart: Bool = false) {
        let watched = drawnBefore
        guard !watched.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + (afterRestart ? 4 : 1.5)) { [weak self] in
            Task { [weak self] in
                let drawn = await Task.detached(priority: .utility) { MenuBarAgentProbe.drawnApps() }.value
                guard let self, now == self.generation, let drawn else { return }
                let running = Set(NSWorkspace.shared.runningApplications.compactMap { ($0.bundleURL ?? $0.executableURL).map { MenuBarIconSplit.outerApp($0.path) } })
                let alive = watched.intersection(running)
                guard !alive.isEmpty else { return }
                let stuck = hidden ? alive.isSubset(of: drawn) : alive.isDisjoint(with: drawn)
                guard stuck else { return }
                if afterRestart { if hidden { self.giveUp() }; return }
                guard Date().timeIntervalSince(self.agentRestartedAt) > 60 else { return }
                self.agentRestartedAt = Date()
                Log.info("menubar", "菜单栏没跟着\(hidden ? "收起" : "放出")，重启菜单栏进程 \(MenuBarAgentProbe.restart())")
                Telemetry.shared.track(.menuBarTidyTrouble(action: .heal, reason: .native, mode: self.mode, screenWidth: self.screenWidth))
                self.verify(hidden: hidden, generation: now, afterRestart: true)
            }
        }
    }

    private func settleLater() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [switches] in switches.settle() }
    }

    /// 让用户在打开面板里选中系统名单那个文件：只给这一个文件的权限，选完马上生效，不用重启
    private func askForAccess() {
        guard !isAsking else { return }
        isAsking = true
        let panel = NSOpenPanel()
        panel.message = L("这个版本的 macOS 要你允许一次，Zapthen 才能收起图标。选中下面这个文件，再点「允许」。")
        panel.prompt = L("允许")
        panel.directoryURL = MenuBarSwitchIO.listFile.deletingLastPathComponent()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        let only = OnlyListFile()
        panel.delegate = only
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] response in
            withExtendedLifetime(only) {}
            guard let self else { return }
            self.isAsking = false
            guard response == .OK, let url = panel.url, MenuBarListAccess.save(url), self.switches.hasAccess else {
                Log.info("menubar", "没有拿到系统名单的访问权")
                return
            }
            Log.info("menubar", "已拿到系统名单的访问权")
            MenuBarTidyState.shared.report(needsListAccess: false)
            if !self.isCollapsed { self.collapse() }
        }
    }

    private final class OnlyListFile: NSObject, NSOpenSavePanelDelegate {
        func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
            url.hasDirectoryPath || url.lastPathComponent == MenuBarSwitchIO.listFile.lastPathComponent
        }
    }

    private func expand(autoCollapse auto: Bool = true) {
        guard item != nil else { return }
        isCollapsed = false
        expandedAt = Date()
        UserDefaults.standard.set(false, forKey: MenuBarTidy.collapsedKey)
        assertion?.invalidate()
        assertion = nil
        generation += 1
        draw()
        if usesSwitches, switches.needsRecovery {
            let result = switches.restore()
            if case .ok = result { verify(hidden: false, generation: generation) } else { Log.error("menubar", "还原开关没成功 \(result)") }
            settleLater()
        }
        Log.info("menubar", "放出")
        autoCollapse?.cancel()
        if auto { scheduleAutoCollapse(after: MenuBarTidy.autoSeconds()) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MenuBarTidyState.shared.refresh() }
    }

    private func scheduleAutoCollapse(after seconds: Int) {
        autoCollapse?.cancel()
        guard seconds > 0 else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isCollapsed, self.item != nil else { return }
                // 正在点图标的菜单 / 拖图标：等一下再收
                if NSEvent.pressedMouseButtons != 0 || NSEvent.modifierFlags.contains(.command) { self.scheduleAutoCollapse(after: 5) } else { self.collapse() }
            }
        }
        autoCollapse = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds), execute: work)
    }

    /// 名单是「允许谁」：收着的时候新启动的 App 不在名单里，图标出不来；设置页改了分组也要马上生效。合并成一次重算
    private func scheduleReapply(after delay: Double = 1.5) {
        guard isCollapsed else { return }
        refreshWork?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.apply() } }
        refreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func draw() {
        guard let button = item?.button else { return }
        let image = NSImage(systemSymbolName: isCollapsed ? "chevron.left.2" : "chevron.right.2", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        image?.isTemplate = true
        button.image = image
        let label = isCollapsed ? L("放出菜单栏图标") : L("收起菜单栏图标")
        button.toolTip = label
        button.setAccessibilityLabel(label)
    }

    @objc private func clicked() {
        // « 和 » 在同一个位置：只挡 0.4 秒内的连击
        guard isCollapsed || Date().timeIntervalSince(expandedAt) > 0.4 else { return }
        CommandTable.shared.run(commandID: MenuBarTidy.toggleCommandID, via: .menu)
    }
}
