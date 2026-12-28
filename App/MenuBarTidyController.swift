import AppKit
import ApplicationServices
import NextStepKit

// 0.55.0 菜单栏收纳：宽度与设置在 Kit 的 MenuBarTidy，这里只管那条细线和收起放出。
// 退出、崩溃、卸载时细线消失，所有图标自动回到原位，不留任何状态在系统里。

/// Zapthen 自己的菜单栏项：收纳打开时固定在细线右边，不然新出现的项排在最左，一收就没了
enum ZapthenStatusItem {
    @MainActor static func make(_ name: String) -> NSStatusItem {
        let pin = ToolPluginStore().isEnabled(.menuBarTidy)
        if pin {
            MenuBarTidy.restoreMainPosition()
            MenuBarTidy.seedPosition(name)
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if pin { item.autosaveName = name }
        item.isVisible = true      // 上次收着时退出，系统会记住「不可见」；启动一律先显示，收起时再藏
        return item
    }
}

@MainActor
final class MenuBarTidyController: NSObject {
    private var divider: NSStatusItem?
    /// 填充段：细线撑到上限还不够时，在它右边再放一段空白（无刘海宽屏）。不需要时不在菜单栏上
    private var filler: NSStatusItem?
    /// 细线 + 填充段的总宽度，找宽度找的是它
    private var total: CGFloat = MenuBarTidyLayout.dividerWidth
    /// 无刘海屏的收法：细线取上限进隐藏区，填充段铺满空处，系统 « 不出现，自己在填充段右端画 «
    private var stealth = false
    /// 上次放出的时刻：放出动画从菜单栏另一头滑过来，用户常以为没反应、在原处再点一下，正好点在细线上又收回去（Air 18:11 / 18:19 日志）
    private var expandedAt = Date.distantPast
    private var autoCollapse: DispatchWorkItem?
    private var screenObserver: NSObjectProtocol?
    private var overflowObserver: NSObjectProtocol?
    private var activateObserver: NSObjectProtocol?
    /// 细线在菜单栏上时右边缘的位置。进了 « 就读不准，切换 App 重算宽度时用这个
    private var anchorMaxX: CGFloat?
    /// 原位是在哪一回合找宽度时量的：只信本回合量的，右边图标宽度会变
    private var anchorGeneration = -1
    /// 每次收起加一，旧的找宽度回合看到号变了就停
    private var collapseGeneration = 0
    private var isFitting = false
    /// 正在摆填充段和 «：这几秒里复查、屏幕变化通知都先不动，免得把摆位打断
    private var isPlacing = false
    private var recheckTimer: Timer?
    /// 收着时出岔子的记账：两次不对重收，重收两次还不对就全放出（规则在 Kit 的 `MenuBarTidyWatchdog`）
    private var watchdog = MenuBarTidyWatchdog()
    /// 屏幕变化通知合并成 1 秒后看一次：唤醒、插拔屏的瞬间读到的屏幕参数是过渡值（2026-11-16 13:50 唤醒瞬间把刘海屏读成无刘海屏）
    private var screenWork: DispatchWorkItem?
    /// 细线上次确实在哪块屏上。收起后它的窗口读不到屏幕，退回「当前主屏」会读成别的屏
    private var lastDisplayID: CGDirectDisplayID?
    private var lastScreenKey: String?
    /// 收起动作完成的时刻：撑开过程中窗口状态会抖，这之前不算用户点了 «
    private var settledAt = Date.distantFuture
    private static let arrangeLimit = 180
    /// 主图标（AppDelegate 建好后给）：打开收纳时把它移到细线右边
    var mainItem: () -> NSStatusItem? = { nil }

    /// 0.71.2：用户把 Zapthen 自己的图标放进「收起时藏起」时，收起就把主图标拿掉，只留 «；其余任何情况都显示。
    /// 前提是 « 在菜单栏上（`native.isActive`），否则没有地方点回来
    private func syncMain() {
        guard let main = mainItem() else { return }
        let visible = !(isCollapsed && native?.isActive == true && MenuBarTidyState.shared.hidesOwnIcon)
        guard main.isVisible != visible else { return }
        // 系统在项消失时会清掉它的位置记录：先记下再写回，放出后还在用户原来摆的地方
        let key = MenuBarTidy.positionKey(main.autosaveName ?? MenuBarTidy.mainName)
        let position = UserDefaults.standard.object(forKey: key)
        if visible { MenuBarTidy.restoreMainPosition() }      // 收着重启后记录会被系统再清一次，放出前补上
        main.isVisible = visible
        if !visible, let position {
            UserDefaults.standard.set(position, forKey: key)
            UserDefaults.standard.set(position, forKey: MenuBarTidy.mainPositionKey)      // 收着时退出，系统还会再清一次：另存一份给下次启动用
        }
        Log.info("menubar", "自己的图标=\(visible ? "显示" : "收起")")
    }

    private(set) var isCollapsed = false { didSet { report() } }
    /// 设置页按了「调整图标」：图标全放出来，自动收起暂停，点「完成」或 3 分钟后结束
    private var isArranging = false { didSet { report() } }
    var isActive: Bool { divider != nil || native != nil }

    /// 0.63.0：macOS 27 上换成系统开关那一套（`MenuBarVisibilityController`）。下面这个类原来的做法只留给没有那个开关的系统
    private var native: MenuBarVisibilityController?
    /// 现在用的是名单制（给加载提示用：不再说「拖到细线左边」）
    var usesList: Bool { native != nil }

    func start() {
        guard divider == nil, native == nil else { return }
        if MenuBarVisibilityAssertion.isAvailable {
            MenuBarTidy.dropStaleState()
            let n = MenuBarVisibilityController()
            n.onChange = { [weak self] collapsed in self?.isCollapsed = collapsed }
            native = n
            MenuBarTidyState.shared.onToggle = { [weak self] in self?.toggle() }
            MenuBarTidyState.shared.onArrange = { _ in }
            n.start()
            return
        }
        MenuBarTidy.seedPosition(MenuBarTidy.dividerName)
        MenuBarTidy.dropStaleState(keep: UserDefaults.standard.string(forKey: Self.fillerNameKey))
        pinMain()
        let it = NSStatusBar.system.statusItem(withLength: MenuBarTidyLayout.dividerWidth)
        it.autosaveName = MenuBarTidy.dividerName
        it.button?.target = self
        it.button?.action = #selector(dividerClicked)
        it.button?.sendAction(on: [.leftMouseUp])
        it.button?.toolTip = L("点一下收起细线左边的图标")
        it.button?.setAccessibilityLabel(L("收纳菜单栏图标"))     // 收起时不画图，读屏和自动化仍要认得出
        it.button?.setAccessibilityIdentifier(MenuBarIconReader.dividerID)
        divider = it
        drawDivider()
        if fillMode { filler = makeFiller() }
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenChanged() }
        }
        // 细线在 « 里看不见；用户点开 « 时它变成可见。这时放出，免得它带着全部宽度占满隐藏行
        overflowObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated { self?.overflowOpened(window) }
        }
        // 前台 App 换了，菜单长短跟着变，图标能排的地方也变：收着时重算宽度，菜单短的 App 在前台时不漏图标
        activateObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleRecheck() }
        }
        // 菜单栏上图标增减也会让宽度不再刚好（« 不见了不会有任何通知），收着时每 30 秒复查一次，读两项 AX，开销可忽略
        recheckTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.recheck() }
        }
        MenuBarTidyState.shared.onToggle = { [weak self] in self?.toggle() }
        MenuBarTidyState.shared.onArrange = { [weak self] on in self?.arrange(on) }
        Log.info("menubar", "收纳已开")
        if UserDefaults.standard.bool(forKey: MenuBarTidy.collapsedKey) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.collapse() }
        }
    }

    /// 卸载小工具：细线拿走，图标全部回来
    func stop() {
        if let native { native.stop(); self.native = nil; isCollapsed = false; return }
        autoCollapse?.cancel()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        if let activateObserver { NSWorkspace.shared.notificationCenter.removeObserver(activateObserver) }
        activateObserver = nil
        recheckTimer?.invalidate()
        recheckTimer = nil
        screenWork?.cancel()
        screenWork = nil
        watchdog.reset()
        MenuBarTidyState.shared.report(gaveUp: false)
        MenuBarTidyState.shared.report(needsArrange: false)
        screenObserver = nil
        if let overflowObserver { NotificationCenter.default.removeObserver(overflowObserver) }
        overflowObserver = nil
        stealth = false
        removeFiller()
        if let divider { NSStatusBar.system.removeStatusItem(divider) }
        divider = nil
        isCollapsed = false
        isArranging = false
        UserDefaults.standard.set(false, forKey: MenuBarTidy.collapsedKey)
        Log.info("menubar", "收纳已关")
    }

    /// 用户自己点的收起 / 放出（细线、«、菜单、口令、快捷键、设置页都走这里）：岔子的记账从头算
    func toggle() {
        if let native { return native.toggle() }
        userActed()
        // 3 秒内又点一次：多半是上一下没得到想要的结果。只记次数，用来看哪种屏上收放不顺手
        if let divider, Date().timeIntervalSince(lastToggle) < 3 {
            Telemetry.shared.track(.menuBarTidyTrouble(action: .retoggle, mode: fillMode ? .fill : .notch, screenWidth: Int(screenFrame(divider).width)))
            Log.info("menubar", "3 秒内又点了一次，这次去\(isCollapsed ? "放出" : "收起")")
        }
        lastToggle = Date()
        isCollapsed ? expand() : collapse()
    }
    private var lastToggle = Date.distantPast

    func restoreForQuit() { native?.restoreForQuit() }

    private func userActed() {
        watchdog.reset()
        MenuBarTidyState.shared.report(gaveUp: false)
    }

    private func arrange(_ on: Bool) {
        guard isActive else { return }
        userActed()
        if on {
            isArranging = true
            expand()
            scheduleAutoCollapse(after: Self.arrangeLimit)
        } else {
            collapse()
        }
    }

    private func report() {
        MenuBarTidyState.shared.report(collapsed: isCollapsed, arranging: isArranging)
        syncMain()
    }

    private func overflowOpened(_ window: NSWindow?) {
        // 填充段进出隐藏区（右边图标增减、前台菜单变长变短）：马上重看该用哪个 «，不等 30 秒复查
        if stealth, isCollapsed, let window, window === filler?.button?.window, Date() > settledAt {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.recheckStealth() }
            return
        }
        guard isCollapsed, let window, window === divider?.button?.window, window.occlusionState.contains(.visible), Date() > settledAt else { return }
        // 细线露出来不一定是用户点了 «：右边图标变宽（网速表）、屏幕唤醒都会让它露出来。
        // 只认系统自己的 « 状态：展开了才放出，没展开说明宽度不再刚好，重新找宽度
        confirmOverflowOpen(tries: 3)
    }

    private func confirmOverflowOpen(tries: Int) {
        guard isCollapsed, !isFitting else { return }
        if overflowExpanded() {
            Log.info("menubar", "点开 «，放出")
            expand()
        } else if tries > 1 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.confirmOverflowOpen(tries: tries - 1) }
        } else {
            Log.info("menubar", "细线露出但 « 没点开，重找宽度")
            recheck()
        }
    }

    /// 系统的 « 是否处于展开状态（用户点开了隐藏行）
    private func overflowExpanded() -> Bool {
        guard let bar = extrasBar() else { return false }
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(bar, kAXChildrenAttribute as CFString, &children) == .success else { return false }
        return ((children as? [AXUIElement]) ?? []).contains { item in
            var id: CFTypeRef?
            AXUIElementCopyAttributeValue(item, kAXIdentifierAttribute as CFString, &id)
            return (id as? String) == "menu-bar-overflow-indicator-expanded"
        }
    }

    private func collapse() {
        autoCollapse?.cancel()
        guard let divider else { return }
        isArranging = false
        isCollapsed = true
        isPlacing = false
        isFitting = false
        settledAt = .distantFuture
        UserDefaults.standard.set(true, forKey: MenuBarTidy.collapsedKey)
        collapseGeneration += 1
        lastScreenKey = screenKey(divider)
        if !fillMode { drawDivider() }       // 撑满收法里细线等撑开那一刻再换样子，不提前消失
        // 无刘海屏只有撑满这一种收法：空处常常超过屏宽一半，不存在「刚好」的宽度（2026-11-10 探针），不再退回找宽度
        if fillMode {
            let generation = collapseGeneration
            return ensureFiller(divider, generation: generation) { [weak self] in
                guard let self, generation == self.collapseGeneration, self.isCollapsed else { return }
                self.applyStealth(divider)
            }
        }
        removeFiller()
        let target = rememberedWidth(upper: maxCollapsedWidth(divider)) ?? collapsedWidth(divider)
        var delay = closeOverflowRow() ? 0.25 : 0.0     // 隐藏行开着时撑开，细线的全部宽度会露在隐藏行里
        for width in MenuBarTidyLayout.steps(target: target) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.isCollapsed else { return }
                self.setTotal(width)
            }
            delay += 0.15
        }
        Log.info("menubar", "收起 宽度=\(Int(target))")
        startFit(after: delay + 0.4, upper: maxCollapsedWidth(divider))
    }

    private static let fillerNameKey = "menuBarTidyFillerItemName"
    private static let fillerIdleLength: CGFloat = 18
    /// 这次运行里已经替用户重放过一次填充段：只放一次，放不对就请用户自己拖，不再按位置数一遍遍试
    private var reseeded = false

    /// 建填充段。0.62.0：它和细线一样是常驻的一项——放出时是一个看得见、拖得动的 »，收起时撑开。
    /// 名字存下来下次启动接着用，系统按名字记着它被摆在哪，和任何别的菜单栏图标一样；
    /// `fresh` = 换个新名字放到细线右边紧挨着（第一次建、或发现中间夹了别的图标时用一次）。
    /// 以前每次收起都拆了重建、按位置数二分找落点，Air 上大半失败（2026-11-16 记录），这套整个删了
    private func makeFiller(fresh: Bool = false) -> NSStatusItem {
        let d = UserDefaults.standard
        var name = d.string(forKey: Self.fillerNameKey)
        if fresh || name == nil || d.object(forKey: MenuBarTidy.positionKey(name ?? "")) == nil {
            let dividerValue = (d.object(forKey: MenuBarTidy.positionKey(MenuBarTidy.dividerName)) as? Double) ?? MenuBarTidy.defaultPosition(MenuBarTidy.dividerName)
            let made = "\(MenuBarTidy.fillerName).\(Int(Date().timeIntervalSince1970))"
            d.set(dividerValue - MenuBarTidy.helperStep, forKey: MenuBarTidy.positionKey(made))
            d.set(made, forKey: Self.fillerNameKey)
            name = made
        }
        let item = NSStatusBar.system.statusItem(withLength: Self.fillerIdleLength)
        item.autosaveName = name
        guard let button = item.button else { return item }
        button.target = self
        button.action = #selector(fillerClicked)
        button.sendAction(on: [.leftMouseUp])
        (button.cell as? NSButtonCell)?.highlightsBy = []      // 撑开时是一整段空白，按下不要整段变色
        button.setAccessibilityIdentifier("zapthen-tidy-filler")
        styleFillerIdle(item)
        return item
    }

    /// 放出时的样子：一个小 »，点它收起，按住 ⌘ 能拖
    private func styleFillerIdle(_ item: NSStatusItem) {
        if item.length > Self.fillerIdleLength + 1 {
            // 正从几百点宽缩回来：系统会把这个过程做成动画，箭头画在正中会跟着从左边滑过来。先不画，缩完再亮出 »
            setGlyph(nil, on: item)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self, weak item] in
                guard let self, let item, item === self.filler, !self.isCollapsed else { return }
                self.setGlyph("chevron.right.2", on: item)
            }
        } else {
            setGlyph("chevron.right.2", on: item)
        }
        item.button?.toolTip = L("点一下收起细线左边的图标")
        item.button?.setAccessibilityLabel(L("收纳菜单栏图标"))
        item.length = Self.fillerIdleLength
    }

    /// 两段是不是挨着（中间没有别家图标）。哪段在右都行：收起时两段都是空白，« 画在各自右端，露在外面的总是靠右那段
    private func fillerAdjacent(_ divider: NSStatusItem) -> Bool? {
        guard let d = divider.button?.window?.frame, let f = filler?.button?.window?.frame else { return nil }
        guard f.minX > 0, d.minX > 0 else { return false }
        // 两项之间系统自己留的间距随「图标间距」设置变（本机实测 8 点）；夹进一个图标至少多出十几点
        return abs(f.minX - d.maxX) <= 12 || abs(d.minX - f.maxX) <= 12
    }

    /// 收起前看一眼 » 是不是挨着细线（只在两段都还是细的、看得见时看，这时位置读得准）。挨着就什么都不动。
    /// 不挨着：这次运行里替用户重放一次；还不行就照收，同时在设置页请用户把 » 拖到细线旁边
    private func ensureFiller(_ divider: NSStatusItem, generation: Int, then done: @escaping () -> Void) {
        let existed = filler != nil
        if filler == nil { filler = makeFiller() }
        guard divider.length <= MenuBarTidyLayout.dividerWidth + 1, divider.button?.window?.occlusionState.contains(.visible) == true else { return done() }
        // » 本来就在、也挨着细线：当场收，不等。等的那 0.3 秒是给刚建出来的项落位用的
        if existed, fillerAdjacent(divider) == true { MenuBarTidyState.shared.report(needsArrange: false); return done() }
        isPlacing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, generation == self.collapseGeneration, self.isCollapsed else { return }
            if self.fillerAdjacent(divider) != false { MenuBarTidyState.shared.report(needsArrange: false); return done() }
            guard !self.reseeded else {
                Log.error("menubar", "» 没挨着细线，中间夹了别的图标，照收并请用户拖一次")
                MenuBarTidyState.shared.report(needsArrange: true)
                return done()
            }
            self.reseeded = true
            Log.info("menubar", "» 没挨着细线，重放一次")
            self.removeFiller()
            self.filler = self.makeFiller(fresh: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, generation == self.collapseGeneration, self.isCollapsed else { return }
                let ok = self.fillerAdjacent(divider) != false
                if !ok { Log.error("menubar", "重放后 » 还是没挨着细线，照收并请用户拖一次") }
                MenuBarTidyState.shared.report(needsArrange: !ok)
                done()
            }
        }
    }

    /// 整项拿走：只在关掉收纳、换成只有刘海屏、重放时用。放出时不拆
    private func removeFiller() {
        guard let item = filler else { return }
        NSStatusBar.system.removeStatusItem(item)
        filler = nil
    }

    /// 收纳的两项上画的小箭头。放出时的 » 就是整项，画在正中；收起时这一项有几百点宽，« 要紧贴右边的图标，
    /// 所以用一张和这一项一样宽的透明图、只在右端画 «，不缩放（按钮的图只能居中，`imageTrailing` 在没有标题时也是居中，build 101 连拍实测）。
    /// 🔴 顺序：先把这一项变宽，再换这张图。反过来的话宽图会先被塞进 18 点宽的按钮里（build 100 连拍：» 先消失、图标后消失、« 最后才出现）
    private func setGlyph(_ symbol: String?, on item: NSStatusItem?, rightEdgeOf length: CGFloat? = nil) {
        guard let button = item?.button else { return }
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        guard let symbol, let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold)) else { button.image = nil; return }
        guard let length else { glyph.isTemplate = true; button.image = glyph; return }
        let strip = NSImage(size: NSSize(width: max(24, length - 8), height: 16), flipped: false) { rect in
            let size = glyph.size
            glyph.draw(in: NSRect(x: rect.maxX - size.width - 2, y: (rect.height - size.height) / 2, width: size.width, height: size.height))
            return true
        }
        strip.isTemplate = true
        button.image = strip
    }

    /// 点击一进来先记一行：光标在这一段的哪儿、系统给的事件是什么样。只有数字，没有任何内容。
    /// 0.62.0 build 99 曾按「事件位置在右端 40 点内」筛点击，真鼠标点 « 一律被筛掉、连日志都没有（2026-11-16 17:4x 作者：点不开）——
    /// 菜单栏项的点击由系统的菜单栏进程转交，事件里的位置不可信。点不开比误触严重得多，所以撑开的整段都认，不再按位置筛
    private func logClick(_ what: String, _ button: NSStatusBarButton?) {
        let frame = button?.window?.frame ?? .zero
        let event = NSApp.currentEvent
        let same = event?.window === button?.window
        Log.info("menubar", "点了\(what) 收着=\(isCollapsed) 撑满=\(stealth) 光标x=\(Int(NSEvent.mouseLocation.x)) 段=\(Int(frame.minX))-\(Int(frame.maxX)) 事件类型=\(event?.type.rawValue ?? 0) 同窗=\(same) 事件x=\(Int(event?.locationInWindow.x ?? -1))")
    }

    @objc private func fillerClicked() {
        logClick("filler", filler?.button)
        if isCollapsed {
            guard stealth else { return }
        } else {
            // « 和 » 在同一个位置，放出后马上再点是想收回去：只挡 0.4 秒内的连击
            guard Date().timeIntervalSince(expandedAt) > 0.4 else { return Log.info("menubar", "刚放出 0.4 秒内又点了 »，当作同一下，不收") }
        }
        CommandTable.shared.run(commandID: MenuBarTidy.toggleCommandID, via: .menu)
    }

    /// 放出：一步到位。无刘海屏上图标会从菜单栏左边滑回来，那是系统对「从隐藏区回来的项」的动画，
    /// 起点是它们藏着时的位置；先缩填充、分步、逐帧缩都试过（2026-11-10 逐帧录屏），改不了方向，只会多出停顿
    private func expand(autoCollapse auto: Bool = true) {
        guard divider != nil else { return }
        collapseGeneration += 1          // 停掉还在路上的找宽度、摆位
        isCollapsed = false
        isPlacing = false
        isFitting = false
        stealth = false
        expandedAt = Date()
        UserDefaults.standard.set(false, forKey: MenuBarTidy.collapsedKey)
        setTotal(MenuBarTidyLayout.dividerWidth)
        drawDivider()
        Log.info("menubar", "放出")
        autoCollapse?.cancel()
        if !isArranging, auto { scheduleAutoCollapse(after: MenuBarTidy.autoSeconds()) }
        // 记下这次藏起的是哪些：进了 « 就读不到了
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MenuBarTidyState.shared.refresh() }
    }

    private func scheduleAutoCollapse(after seconds: Int) {
        autoCollapse?.cancel()
        guard seconds > 0 else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isCollapsed else { return }
                // 正在拖图标：等拖完
                if NSEvent.pressedMouseButtons != 0 || NSEvent.modifierFlags.contains(.command) { self.scheduleAutoCollapse(after: 5) } else { self.collapse() }
            }
        }
        autoCollapse = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds), execute: work)
    }

    /// 屏幕参数通知很频繁（网速表、Dock、App 切换都会发），以前一律先缩到 12 再收起，图标就闪出来一下。
    /// 现在不放出：屏幕没真变只复查；真变了（换屏、分辨率、刘海）从当前宽度重新找
    private func screenChanged() {
        guard screenWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.screenWork = nil
                self?.reapply()
            }
        }
        screenWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    private func reapply() {
        guard let divider else { return }
        // 正在摆位 / 找宽度：这次变化不能丢（以前直接忽略，过渡值就被当成了最终的屏幕），等它做完再看
        if isCollapsed, isPlacing || isFitting { return screenChanged() }
        let key = screenKey(divider)
        guard key != lastScreenKey else { return recheck() }
        lastScreenKey = key
        // 屏幕真的变了：以前因为收不好而全放出的，在新屏上再试一次
        watchdog.reset()
        if MenuBarTidyState.shared.gaveUp {
            MenuBarTidyState.shared.report(gaveUp: false)
            if !isCollapsed, !isArranging { Log.info("menubar", "屏幕变了，再收一次"); return collapse() }
        }
        guard isCollapsed else { return }
        // 无刘海屏：从头收一遍，让填充段和 « 重新对一次位置（以前直接撑满，辅助项位置数过期时落到细线左边，细线就一直露着，2026-11-16 13:50）
        if fillMode { Log.info("menubar", "屏幕变了，按新屏从头重收"); return recollapse() }
        stealth = false
        removeFiller()
        Log.info("menubar", "屏幕变了，重找宽度")
        startFit(after: 0.3, upper: maxCollapsedWidth(divider))
    }

    /// 细线所在的屏幕。收起后窗口读不到屏幕时用上次确实在的那块，不退回「有键盘焦点的那块」
    private func tidyScreen(_ item: NSStatusItem) -> NSScreen? {
        if let screen = item.button?.window?.screen {
            lastDisplayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            return screen
        }
        if let id = lastDisplayID, let screen = NSScreen.screens.first(where: { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == id }) { return screen }
        return NSScreen.main
    }

    /// 所有屏幕的样子。只看细线当下所在的那块不够：接着两块屏时它随焦点在两块之间换，屏幕没变也会被当成变了
    private func screenKey(_ item: NSStatusItem) -> String {
        NSScreen.screens.map { "\($0.frame) \($0.auxiliaryTopRightArea ?? .zero)" }.sorted().joined(separator: "|")
    }

    /// 该用撑满收法：只要有一块屏没有刘海。撑满在刘海屏上也成立（填充段放不下，系统自己出 «），一条细线在无刘海屏上不成立
    private var fillMode: Bool {
        NSScreen.screens.contains { ($0.auxiliaryTopRightArea?.width ?? 0) <= 0 }
    }

    /// 撑满时每一段的宽度：按最窄的那块屏算。每块屏各排各的菜单栏，超过哪块屏宽度的一半，那块屏上就整项不排、图标全回来
    /// （Air 接 1504 宽外屏时按外屏算出 736，自带的 1440 屏上限是 704，细线就露着，2026-11-16 记录）
    private var fillCap: CGFloat {
        MenuBarTidyLayout.itemCap(screenWidth: NSScreen.screens.map(\.frame.width).min() ?? 1440)
    }

    private func collapsedWidth(_ item: NSStatusItem) -> CGFloat {
        let screen = tidyScreen(item)
        let frame = screen?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        var notch: ClosedRange<CGFloat>?
        if let l = screen?.auxiliaryTopLeftArea, let r = screen?.auxiliaryTopRightArea, l.maxX < r.minX { notch = l.maxX...r.minX }
        let itemMaxX = item.button?.window?.frame.maxX ?? 0
        if item.length <= MenuBarTidyLayout.dividerWidth + 1, itemMaxX > frame.minX, itemMaxX <= frame.maxX { anchorMaxX = itemMaxX }
        return MenuBarTidyLayout.collapsedWidth(itemMaxX: anchorMaxX ?? itemMaxX, screenMinX: frame.minX, screenWidth: frame.width, notch: notch,
                                                menuEndX: frontMenuEndX(in: frame), osMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
    }

    /// 收着时复查一次：菜单栏上图标增减可能让宽度不再刚好，不对才重新找。无刘海屏只看系统给了哪种结果
    private func recheck() {
        guard isCollapsed, !isFitting, !isPlacing, let divider else { return }
        // 每次复查都重看收法和屏幕对不对得上：撑满只属于无刘海屏，一条细线只属于刘海屏。判错一次不会一直错下去
        if stealth != fillMode {
            Log.error("menubar", "收法和屏幕对不上 在用撑满=\(stealth) 该用撑满=\(fillMode)")
            _ = trouble(.mode)
            return
        }
        if stealth { return recheckStealth() }
        guard total > MenuBarTidyLayout.dividerWidth + 1, let fit = currentFit() else { return }
        guard fit != .good else { return watchdog.healthy(at: Date()) }
        Log.info("menubar", "复查不对 \(fit) 宽度=\(Int(total))")
        startFit(after: 0, upper: maxCollapsedWidth(divider))
    }

    /// 记一次岔子，按看门狗的结论办。返回 true = 已经接手（重收或全放出），调用方不用再做别的
    private func trouble(_ kind: MenuBarTidyWatchdog.Trouble) -> Bool {
        guard isCollapsed, let divider else { return false }
        let verdict = watchdog.note(kind, at: Date())
        guard verdict != .ignore else { return false }
        let mode: TelemetryEvent.TidyMode = stealth ? .fill : .notch
        let width = Int(screenFrame(divider).width)
        if verdict == .heal {
            Log.error("menubar", "收得不对（\(kind.rawValue)），从头重收一次")
            Telemetry.shared.track(.menuBarTidyTrouble(action: .heal, reason: kind, mode: mode, screenWidth: width))
            recollapse()
        } else {
            Log.error("menubar", "重收两次还不对（\(kind.rawValue)），图标全部放出，等用户再点或屏幕变化")
            Telemetry.shared.track(.menuBarTidyTrouble(action: .gaveUp, reason: kind, mode: mode, screenWidth: width))
            UserDefaults.standard.removeObject(forKey: MenuBarTidy.goodWidthKey)
            MenuBarTidyState.shared.report(gaveUp: true)
            expand(autoCollapse: false)
        }
        return true
    }

    /// 从头重收：先缩回一条细线（辅助项全拿走），等系统排好，再按此刻的屏幕走一遍收起。图标会露出来约半秒
    private func recollapse() {
        guard isCollapsed, divider != nil else { return }
        collapseGeneration += 1
        let generation = collapseGeneration
        isFitting = false
        isPlacing = true                 // 这半秒里复查、屏幕通知都先等
        settledAt = .distantFuture
        UserDefaults.standard.removeObject(forKey: MenuBarTidy.goodWidthKey)
        setTotal(MenuBarTidyLayout.dividerWidth)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, generation == self.collapseGeneration, self.isCollapsed else { return }
            self.collapse()
        }
    }

    private func scheduleRecheck() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.recheck() }
    }

    private func startFit(after delay: Double, upper: CGFloat) {
        collapseGeneration += 1
        let generation = collapseGeneration
        isFitting = true
        isPlacing = false
        settledAt = .distantFuture      // 找宽度时细线会在菜单栏上进进出出，不算用户点开 «
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.fitStep(attempt: 0, lo: MenuBarTidyLayout.firstStepWidth, hi: upper, generation: generation)
        }
    }

    private func fitStep(attempt: Int, lo: CGFloat, hi: CGFloat, generation: Int) {
        guard generation == collapseGeneration else { return }
        guard isCollapsed, let divider else { return endFit(nil) }
        if needsAnchor(divider, generation: generation) { return measureAnchor(divider, attempt: attempt, lo: lo, hi: hi, generation: generation) }
        guard let fit = currentFit(fresh: true) else { return endFit(nil) }
        let width = total
        guard fit != .good else { return endFit(width) }
        guard attempt < 14, let step = MenuBarTidyLayout.bisect(width: width, fit: fit, lo: lo, hi: hi) else {
            Log.error("menubar", "找不到刚好的宽度 \(fit) 宽度=\(Int(width)) 区间=\(Int(lo))-\(Int(hi)) 原位=\(Int(anchorMaxX ?? -1)) 右端=\(Int(divider.button?.window?.frame.maxX ?? -1))")
            UserDefaults.standard.removeObject(forKey: MenuBarTidy.goodWidthKey)
            endFit(nil)
            _ = trouble(.width)
            return
        }
        setTotal(step.next)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.fitStep(attempt: attempt + 1, lo: step.lo, hi: step.hi, generation: generation)
        }
    }

    /// 细线可见又没有 «：可能太窄，也可能太宽被顶到右边。这时没有图标在 « 里，缩回细线量一次原位不会让图标闪出来
    private func needsAnchor(_ divider: NSStatusItem, generation: Int) -> Bool {
        guard filler == nil, anchorGeneration != generation, divider.length > MenuBarTidyLayout.dividerWidth + 1,
              let window = divider.button?.window, window.occlusionState.contains(.visible) else { return false }
        if let bar = extrasBar(), overflowX(in: bar) != nil { return false }
        return true
    }

    private func measureAnchor(_ divider: NSStatusItem, attempt: Int, lo: CGFloat, hi: CGFloat, generation: Int) {
        let width = total
        anchorGeneration = generation
        anchorMaxX = nil
        divider.length = MenuBarTidyLayout.dividerWidth
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, generation == self.collapseGeneration, self.isCollapsed else { return }
            if let window = divider.button?.window, window.occlusionState.contains(.visible) { self.anchorMaxX = window.frame.maxX }
            self.setTotal(width)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.fitStep(attempt: attempt, lo: lo, hi: hi, generation: generation)
            }
        }
    }

    private func endFit(_ good: CGFloat?) {
        isFitting = false
        settledAt = Date().addingTimeInterval(1)
        if let good, good >= MenuBarTidyLayout.firstStepWidth {
            UserDefaults.standard.set(Double(good), forKey: MenuBarTidy.goodWidthKey)
            Log.info("menubar", "宽度刚好 \(Int(good))")
            watchdog.healthy(at: Date())
        }
    }

    /// 没有辅助功能权限读不到 «，返回 nil：用估算宽度，不校。
    /// `fresh` = 本回合刚量过原位，可以判「被顶到右边」；复查时原位可能过期，不用它
    private func currentFit(fresh: Bool = false) -> MenuBarTidyLayout.Fit? {
        guard let bar = extrasBar(), let window = divider?.button?.window else { return nil }
        let pushed = fresh && filler == nil && anchorGeneration == collapseGeneration && MenuBarTidyLayout.pushedRight(maxX: window.frame.maxX, anchor: anchorMaxX)
        return MenuBarTidyLayout.classify(overflowShown: overflowX(in: bar) != nil, dividerVisible: window.occlusionState.contains(.visible), pushedRight: pushed)
    }

    private func rememberedWidth(upper: CGFloat) -> CGFloat? {
        let w = CGFloat(UserDefaults.standard.double(forKey: MenuBarTidy.goodWidthKey))
        return w >= MenuBarTidyLayout.firstStepWidth && w <= upper ? w : nil
    }

    /// 找宽度的上界：刘海屏是刘海右边；无刘海屏两段合起来最多到屏宽的九成
    private func maxCollapsedWidth(_ item: NSStatusItem) -> CGFloat {
        let screen = tidyScreen(item)
        let frame = screen?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        if let r = screen?.auxiliaryTopRightArea, r.width > 0 { return r.width }
        return frame.width * 0.9
    }

    private func hasNotch(_ item: NSStatusItem) -> Bool {
        (tidyScreen(item)?.auxiliaryTopRightArea?.width ?? 0) > 0
    }

    private func screenFrame(_ item: NSStatusItem) -> CGRect {
        tidyScreen(item)?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    }

    /// 刘海屏的收法和放出：只有一条细线，不超过单项上限（超了系统不排位）。填充段和 « 只属于无刘海屏的撑满收法
    private func setTotal(_ width: CGFloat) {
        guard let divider else { return }
        if stealth { stealth = false }
        if fillMode, let filler { styleFillerIdle(filler) } else { removeFiller() }
        let length = min(width, MenuBarTidyLayout.itemCap(screenWidth: screenFrame(divider).width))
        total = length
        divider.length = length
    }

    /// 无刘海屏的收法：细线和填充段都撑到单项上限，两段合起来接近屏宽，无论前台 App 菜单多长都盖得住空处，不读前台菜单、不找宽度。
    /// 系统只会给两种结果：空处放得下靠右那一段 → 它留在菜单栏上，右端画的 « 紧贴图标；放不下 → 两段都进隐藏区，系统自己的 « 紧贴图标。
    /// 两种都有一个 « 可点，之间不用我们做任何切换（0.60 及以前有一个独立的 « 小图标，每切一次 App 就拆了重建，重建后常落进隐藏区）
    private func applyStealth(_ divider: NSStatusItem) {
        collapseGeneration += 1          // 停掉在跑的找宽度
        let generation = collapseGeneration
        isFitting = false
        isPlacing = true
        settledAt = .distantFuture
        _ = closeOverflowRow()
        let made = filler == nil
        if made { filler = makeFiller() }
        stealth = true
        let apply: () -> Void = { [weak self] in
            guard let self, generation == self.collapseGeneration else { return }      // 换了回合：新回合自己管 isPlacing
            self.isPlacing = false
            guard self.isCollapsed, let filler = self.filler else { return }
            let cap = self.fillCap
            // 先变宽、再换箭头，同一拍里做完：两段一起撑开，露在外面的那段右端就是 «
            filler.length = cap
            divider.length = cap
            self.total = cap * 2
            self.setGlyph("chevron.left.2", on: filler, rightEdgeOf: cap)
            self.setGlyph("chevron.left.2", on: divider, rightEdgeOf: cap)
            filler.button?.toolTip = L("点一下放出收起的图标")
            Log.info("menubar", "收起（撑满）细线=\(Int(cap)) 填充=\(Int(cap)) 屏=\(NSScreen.screens.map { Int($0.frame.width) })")
            self.scheduleStealthCheck()
        }
        if made { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: apply) } else { apply() }
    }

    private func scheduleStealthCheck() {
        let generation = collapseGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self, generation == self.collapseGeneration, self.stealth else { return }
            self.settledAt = Date().addingTimeInterval(1)
            self.recheckStealth()
        }
    }

    /// 只看结果对不对，不做任何切换。对 = 至少一段进了隐藏区，并且菜单栏上有一个 « 可点
    private func recheckStealth() {
        guard stealth, isCollapsed, !isPlacing, let divider, let filler, extrasBar() != nil else { return }
        if overflowExpanded() { Log.info("menubar", "点开 «，放出"); return expand() }
        let overflow = extrasBar().flatMap(overflowX) != nil
        let fillerVisible = filler.button?.window?.occlusionState.contains(.visible) ?? false
        let dividerVisible = divider.button?.window?.occlusionState.contains(.visible) ?? false
        if dividerVisible, fillerVisible {
            Log.error("menubar", "撑满后两段都还看得见 系统«=\(overflow)")
            if !trouble(.lineVisible) { scheduleStealthCheck() }
            return
        }
        if !overflow, !dividerVisible, !fillerVisible {
            Log.error("menubar", "收着但没有 « 可点")
            if !trouble(.noChevron) { scheduleStealthCheck() }
            return
        }
        watchdog.healthy(at: Date())
    }

    private func extrasBar() -> AXUIElement? {
        guard AXIsProcessTrusted(), let agent = NSWorkspace.shared.runningApplications.first(where: { $0.executableURL?.lastPathComponent == "MenuBarAgent" }) else { return nil }
        var bar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(agent.processIdentifier), "AXExtrasMenuBar" as CFString, &bar) == .success, let bar,
              CFGetTypeID(bar) == AXUIElementGetTypeID() else { return nil }
        return (bar as! AXUIElement)
    }

    /// 系统 « 的横坐标；没有 « 返回 nil
    private func overflowX(in bar: AXUIElement) -> CGFloat? {
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(bar, kAXChildrenAttribute as CFString, &children) == .success else { return nil }
        for item in (children as? [AXUIElement]) ?? [] {
            var id: CFTypeRef?
            AXUIElementCopyAttributeValue(item, kAXIdentifierAttribute as CFString, &id)
            guard (id as? String)?.hasPrefix("menu-bar-overflow-indicator") == true else { continue }
            var p: CFTypeRef?
            var pt = CGPoint.zero
            guard AXUIElementCopyAttributeValue(item, kAXPositionAttribute as CFString, &p) == .success, let p, CFGetTypeID(p) == AXValueGetTypeID(),
                  AXValueGetValue(p as! AXValue, .cgPoint, &pt) else { return nil }
            return pt.x
        }
        return nil
    }

    /// 前台 App 菜单在这块屏上的右端；没有辅助功能权限或读不到时返回 nil
    private func frontMenuEndX(in screen: CGRect) -> CGFloat? {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication else { return nil }
        var bar: CFTypeRef?
        var kids: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(app.processIdentifier), kAXMenuBarAttribute as CFString, &bar) == .success, let bar,
              CFGetTypeID(bar) == AXUIElementGetTypeID(), AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &kids) == .success else { return nil }
        var end: CGFloat?
        for item in (kids as? [AXUIElement]) ?? [] {
            var p: CFTypeRef?
            var z: CFTypeRef?
            var pt = CGPoint.zero
            var sz = CGSize.zero
            guard AXUIElementCopyAttributeValue(item, kAXPositionAttribute as CFString, &p) == .success, let p, CFGetTypeID(p) == AXValueGetTypeID(),
                  AXUIElementCopyAttributeValue(item, kAXSizeAttribute as CFString, &z) == .success, let z, CFGetTypeID(z) == AXValueGetTypeID(),
                  AXValueGetValue(p as! AXValue, .cgPoint, &pt), AXValueGetValue(z as! AXValue, .cgSize, &sz), sz.width > 0,
                  pt.x >= screen.minX, pt.x < screen.maxX else { continue }
            end = max(end ?? 0, pt.x + sz.width)
        }
        return end
    }

    /// 系统的隐藏行开着就关上。没有辅助功能权限时读不到，返回 false，不影响收起
    private func closeOverflowRow() -> Bool { pressOverflow("menu-bar-overflow-indicator-expanded") }

    private func pressOverflow(_ targetID: String) -> Bool {
        guard AXIsProcessTrusted(), let agent = NSWorkspace.shared.runningApplications.first(where: { $0.executableURL?.lastPathComponent == "MenuBarAgent" }) else { return false }
        var bar: CFTypeRef?
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(agent.processIdentifier), "AXExtrasMenuBar" as CFString, &bar) == .success, let bar,
              CFGetTypeID(bar) == AXUIElementGetTypeID(), AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &children) == .success else { return false }
        for item in (children as? [AXUIElement]) ?? [] {
            var id: CFTypeRef?
            AXUIElementCopyAttributeValue(item, kAXIdentifierAttribute as CFString, &id)
            if (id as? String) == targetID { return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success }
        }
        return false
    }

    private func pinMain() {
        guard let main = mainItem() else { return }
        MenuBarTidy.seedPosition(MenuBarTidy.mainName)
        main.autosaveName = MenuBarTidy.mainName
    }

    /// 放出时是一条细线；收起时它在 « 里，什么都不画
    private func drawDivider() {
        guard let button = divider?.button else { return }
        guard !isCollapsed else { setGlyph(stealth ? "chevron.left.2" : nil, on: divider, rightEdgeOf: stealth ? divider?.length : nil); return }
        button.imagePosition = .imageOnly
        let image = NSImage(size: NSSize(width: 4, height: 16), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: NSRect(x: 1.25, y: 0, width: 1.5, height: rect.height), xRadius: 0.75, yRadius: 0.75).fill()
            return true
        }
        image.isTemplate = true
        button.image = image
    }

    @objc private func dividerClicked() {
        logClick("divider", divider?.button)
        guard Date().timeIntervalSince(expandedAt) > 1.5 else { return Log.info("menubar", "刚放出 1.5 秒内又点了细线，当作同一下，不收") }
        CommandTable.shared.run(commandID: MenuBarTidy.toggleCommandID, via: .menu)
    }
}
