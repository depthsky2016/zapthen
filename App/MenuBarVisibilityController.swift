import AppKit
import NextStepKit

// 0.63.0 菜单栏收纳的新做法（macOS 27 起）：菜单栏上只有一个 « / »，收起 = 让系统只显示名单里的 App 图标，放出 = 撤销。
// 哪些图标收起由设置页的两组决定（存的是「收起时藏起」那组），不再有细线、撑开的空白、按住 ⌘ 拖过线。
// 和屏幕有没有刘海、接了几块屏都无关。系统开关的封装在 Kit 的 `MenuBarVisibilityAssertion`。

@MainActor
final class MenuBarVisibilityController {
    private var item: NSStatusItem?
    private var assertion: MenuBarVisibilityAssertion?
    private var autoCollapse: DispatchWorkItem?
    private var refreshWork: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []
    private var lastToggle = Date.distantPast
    private var expandedAt = Date.distantPast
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
        MenuBarTidyState.shared.useList { [weak self] in self?.scheduleReapply(after: 0.2) }
        Log.info("menubar", "收纳已开（系统开关）")
        if UserDefaults.standard.bool(forKey: MenuBarTidy.collapsedKey) {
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
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
        isCollapsed = false
        UserDefaults.standard.set(false, forKey: MenuBarTidy.collapsedKey)
        MenuBarTidyState.shared.report(gaveUp: false)
        Log.info("menubar", "收纳已关")
    }

    func toggle() {
        MenuBarTidyState.shared.report(gaveUp: false)
        if Date().timeIntervalSince(lastToggle) < 3 {
            Telemetry.shared.track(.menuBarTidyTrouble(action: .retoggle, mode: .list, screenWidth: screenWidth))
            Log.info("menubar", "3 秒内又点了一次，这次去\(isCollapsed ? "放出" : "收起")")
        }
        lastToggle = Date()
        isCollapsed ? expand() : collapse()
    }

    private var screenWidth: Int { Int((item?.button?.window?.screen ?? NSScreen.main)?.frame.width ?? 0) }

    /// 「收起时藏起」那组 App 的路径
    private var hiddenPaths: Set<String> { Set(MenuBarTidyState.shared.hiddenList.map(\.id).filter { !$0.hasPrefix(MenuBarSystemItem.idPrefix) }) }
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
                Log.error("menubar", "系统开关没生效，图标全部放出")
                Telemetry.shared.track(.menuBarTidyTrouble(action: .gaveUp, reason: .native, mode: .list, screenWidth: self.screenWidth))
                MenuBarTidyState.shared.report(gaveUp: true)
                self.expand(autoCollapse: false)
            }
        }
    }

    private func expand(autoCollapse auto: Bool = true) {
        guard item != nil else { return }
        isCollapsed = false
        expandedAt = Date()
        UserDefaults.standard.set(false, forKey: MenuBarTidy.collapsedKey)
        assertion?.invalidate()
        assertion = nil
        draw()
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
