import SwiftUI
import AppKit

// 0.39.0（卡 39）：「网站面板」在底座上的全部注册。这个文件是唯一的接线处——模块不另造窗口、定时器、联网层、权限请求：
//   小窗      手机宽的网站小窗（能打字含中文输入法、可拖可缩、按网站记位置大小、Esc 收起）      → OverlayHost（B1 可交互小窗）
//   命令      打开某个网站（每站一条，可固定到常驻快捷方式、可绑键）、用默认浏览器打开          → CommandTable（B4）
//   口令      面板里打网站名（含拼音）出网站行，→ 展开「打开 / 用默认浏览器打开 / 固定」          → PanelProviderRegistry（B9）
//   列表      网站列表（只存本机）                                                            → UserListStore（B9，经 WebSiteManager）
//   数据源    站点图标：添加网站时请求一次                                                     → DataSourceClient（B8，经 WebSiteManager）
//   周期      收起 10 分钟后释放网页视图                                                       → TickScheduler（B8）订阅 web.release
//   通知      下载完成（用户刚动手的那一类）                                                   → NotificationGate（B6）
//   钩子      插件加载 / 卸载                                                                  → PluginHooks（B9）；设置里的网站列表 → SettingsBlockRegistry
// 没加载「网站面板」时：不读网站文件、不登记命令和口令、不建网页视图、不订阅调度、不联网。

@MainActor
public enum WebPanelModule {
    /// App 层接的：打开设置窗口、底部轻提示、交给默认浏览器
    public static var openSettings: () -> Void = {}
    public static var showMessage: (String) -> Void = { _ in }
    public static var openExternal: (URL) -> Void = { NSWorkspace.shared.open($0) }

    public static let openExternalID = "web.openExternal"
    public static let releaseTickID = "web.release"
    public static let providerID = "web.sites"
    /// 0.43.0：总入口「网站」——打开上次看的网站；一个都没加就打开「添加网站」
    public static let openCommandID = "web.open"
    public static let allProviderID = "web.all"
    public static let lastSiteKey = "web.lastSite"
    public static let tileSeededKey = "web.entryTileSeeded"
    /// 面板口令「网站」的写法（匹配数据）
    public static let panelKeywords = ["网站", "網站", "网站面板", "websites", "web panel", "sites"]

    /// 此刻登记在命令表里的网站命令 id（名单变了要先注销旧的）
    private static var registeredCommandIDs: [String] = []

    public static func install(manager: WebSiteManager = .shared, commands: CommandTable = .shared, providers: PanelProviderRegistry = .shared,
                               hooks: PluginHooks = .shared, scheduler: TickScheduler = .shared, overlay: OverlayHost = .shared,
                               permissions: OptionalPermissions = .shared, gate: NotificationGate = .shared, shortcuts: ShortcutCenter? = nil,
                               pinned: PinnedEntryStore = PinnedEntryStore(), defaults: UserDefaults = .standard) {
        manager.pool = WebSessionPool(isShown: { overlay.isShown("web." + $0) || (overlay.isShown(miniOverlayID) && MiniBrowserModel.shared.displays($0)) }, makeSession: { site in
            let s = WebSession(site: site)
            s.freeNavigation = site.id == MiniBrowserModel.siteID
            s.onOpenExternal = { openExternal($0) }
            s.onDownloadFinished = { url in downloadFinished(url, permissions: permissions, gate: gate) }
            return s
        })
        manager.onChange = { sync(manager: manager, commands: commands, overlay: overlay, shortcuts: shortcuts) }
        registerProvider(manager: manager, providers: providers)
        commands.register(CommandSpec(id: openExternalID, title: { L("用默认浏览器打开") }, symbol: "safari", plugin: .web, canPin: false, canBind: false) { call in
            if let site = manager.site(id: call.payload) { openInBrowser(site, manager: manager) }
        })
        commands.register(CommandSpec(id: openCommandID, title: { L("打开网站面板") }, symbol: "globe", plugin: .web,
                                      panelKeywords: ["打开网站面板", "网站面板", "web panel", "open web panel"], group: { L("网站面板") }) { call in
            openPanel(via: call.via, manager: manager, overlay: overlay, defaults: defaults)
        })
        registerAllProvider(manager: manager, providers: providers)
        // 0.47.0：小浏览器——空白页入口（命令 / 常驻格 / 口令「浏览器」）和「在小浏览器里打开」（网址、`w 关键词`）
        commands.register(CommandSpec(id: miniCommandID, title: { L("小浏览器") }, symbol: "globe", plugin: .web,
                                      panelKeywords: miniPanelKeywords, group: { L("网站面板") }) { call in
            openMini(via: call.via, manager: manager, overlay: overlay)
        })
        commands.register(CommandSpec(id: miniOpenCommandID, title: { L("在小浏览器里打开") }, symbol: "globe", plugin: .web, canPin: false, canBind: false) { call in
            openMini(query: call.payload, via: call.via, manager: manager, overlay: overlay)
        })
        registerMiniProvider(manager: manager, providers: providers)
        let load: @MainActor () -> Void = {
            manager.reload()
            sync(manager: manager, commands: commands, overlay: overlay, shortcuts: shortcuts)
            seedMiniTile(pinned: pinned, defaults: defaults)
            miniAvailable = true
        }
        let unload: @MainActor () -> Void = {
            miniAvailable = false
            overlay.hide(miniOverlayID); manager.pool.drop(MiniBrowserModel.siteID); MiniBrowserModel.shared.goBlank()
            for s in manager.sites { overlay.hide(s.overlayID); manager.pool.drop(s.id) }
            unregisterSites(commands)
            removeEntryTile(pinned: pinned, defaults: defaults)
            shortcuts?.bump()
        }
        hooks.register(PluginHook(plugin: .web, onStart: load, onLoad: load, onUnload: unload))
        scheduler.subscribe(TickSubscription(id: releaseTickID, plugins: [.web], visibleInterval: 60, hiddenInterval: 60,
                                             isActive: { manager.pool.hasPendingRelease },
                                             run: { now in manager.pool.releaseIdle(now: now); scheduler.poke() }))
    }

    // MARK: 命令

    static func unregisterSites(_ commands: CommandTable) {
        for id in registeredCommandIDs { commands.unregister(id) }
        registeredCommandIDs = []
    }

    /// 名单变了：重登记每个网站的命令；不在名单里的小窗收起
    static func sync(manager: WebSiteManager, commands: CommandTable, overlay: OverlayHost, shortcuts: ShortcutCenter?) {
        unregisterSites(commands)
        for site in manager.sites {
            let id = site.id
            commands.register(CommandSpec(id: site.commandID, title: { manager.site(id: id)?.name ?? "" }, symbol: "globe", plugin: .web,
                                          group: { L("网站面板") }) { call in
                open(id, via: call.via, manager: manager, overlay: overlay)
            })
            registeredCommandIDs.append(site.commandID)
        }
        (shortcuts ?? ShortcutCenter.shared).bump()
        manager.objectWillChange.send()
    }

    // MARK: 打开与收起

    static func openVia(_ via: CommandVia) -> TelemetryEvent.WebOpenVia {
        switch via {
        case .pinned: return .pinned
        case .hotkey: return .hotkey
        case .home, .entry, .menu: return .panel
        }
    }

    /// 打开一个网站的小窗。快捷键在小窗已经开着时是「收起」；其余入口把它带到最前
    public static func open(_ siteID: String, via: CommandVia, manager: WebSiteManager = .shared, overlay: OverlayHost = .shared,
                            track: ((TelemetryEvent) -> Void)? = nil, keepOpen: Bool = false, defaults: UserDefaults = .standard) {
        guard let site = manager.site(id: siteID) else { return }
        if via == .hotkey, overlay.isShown(site.overlayID) { hide(siteID, manager: manager, overlay: overlay); return }
        let session = manager.pool.open(site)
        if !overlay.isShown(site.overlayID) { session.keepsOpen = false }        // 收起后下次打开恢复成点外面收起
        defaults.set(siteID, forKey: lastSiteKey)
        var spec = OverlaySpec(id: site.overlayID, kind: .interactive, dismissal: session.keepsOpen ? .persistent : .transient) {
            WebPanelWindowView(session: session, manager: manager, siteID: siteID,
                               close: { hide(siteID, manager: manager, overlay: overlay, reason: .close) },
                               openInBrowser: { if let s = manager.site(id: siteID) { openInBrowser(s, manager: manager) } },
                               switchTo: { switchSite(from: siteID, to: $0, manager: manager, overlay: overlay) },
                               addSite: { ToolSettingsRoute.open(.web, via: .window, anchor: "add") },
                               toggleKeepOpen: { toggleKeepOpen(siteID, manager: manager, overlay: overlay) },
                               openSettings: { ToolSettingsRoute.open(.web, via: .window) })
        }
        spec.defaultSize = WebWindowSize.defaultSize(mobile: site.mobile)
        spec.minSize = WebWindowSize.minSize
        spec.maxSize = WebWindowSize.maxSize
        spec.onDismiss = { manager.pool.markHidden(siteID); session.keepsOpen = false }           // Esc / 点外面 / 切 App 收起
        spec.onKeyEquivalent = { event in
            guard let d = WebSiteSwitcher.digit(of: event), let target = WebSiteSwitcher.siteID(digit: d, in: manager.sites), target != siteID else { return false }
            switchSite(from: siteID, to: target, manager: manager, overlay: overlay)
            return true
        }
        overlay.show(spec)
        if keepOpen { setKeepOpen(siteID, true, manager: manager, overlay: overlay) }
        (track ?? { Telemetry.shared.track($0) })(.webPanelOpen(via: openVia(via)))
        TickScheduler.shared.poke()                                    // 有网页视图在了：释放订阅现在有活
    }

    public static func hide(_ siteID: String, manager: WebSiteManager = .shared, overlay: OverlayHost = .shared, reason: OverlayDismissReason? = nil) {
        guard let site = manager.site(id: siteID) else { return }
        overlay.hide(site.overlayID, reason: reason)
        manager.pool.markHidden(siteID)
        manager.pool.sessions[siteID]?.keepsOpen = false
        TickScheduler.shared.poke()
    }

    // MARK: 总入口、切换、别收起（0.43.0）

    /// 总入口：打开上次看的网站；上次的已被删或没有记录就打开第一个；一个网站都没加，打开设置详情页的「添加网站」
    public static func openPanel(via: CommandVia, manager: WebSiteManager = .shared, overlay: OverlayHost = .shared, defaults: UserDefaults = .standard) {
        if let id = targetSiteID(sites: manager.sites, last: defaults.string(forKey: lastSiteKey)) {
            open(id, via: via, manager: manager, overlay: overlay, defaults: defaults)
        } else {
            ToolSettingsRoute.open(.web, via: .window, anchor: "add")
        }
    }

    /// 纯函数：总入口该打开哪个网站
    public static func targetSiteID(sites: [WebSite], last: String?) -> String? {
        if let last, sites.contains(where: { $0.id == last }) { return last }
        return sites.first?.id
    }

    /// 切到另一个网站：收起当前这个，打开目标；「别收起」的状态带过去
    static func switchSite(from: String, to: String, manager: WebSiteManager, overlay: OverlayHost) {
        guard from != to, manager.site(id: to) != nil else { return }
        let keep = manager.pool.sessions[from]?.keepsOpen ?? false
        hide(from, manager: manager, overlay: overlay)
        open(to, via: .entry, manager: manager, overlay: overlay, keepOpen: keep)
    }

    static func toggleKeepOpen(_ siteID: String, manager: WebSiteManager, overlay: OverlayHost) {
        let on = !(manager.pool.sessions[siteID]?.keepsOpen ?? false)
        setKeepOpen(siteID, on, manager: manager, overlay: overlay)
    }

    public static func setKeepOpen(_ siteID: String, _ on: Bool, manager: WebSiteManager, overlay: OverlayHost) {
        guard let site = manager.site(id: siteID) else { return }
        manager.pool.sessions[siteID]?.keepsOpen = on
        overlay.setDismissal(site.overlayID, on ? .persistent : .transient)
    }

    // MARK: 常驻快捷方式里的「网站」格

    /// 第一次加载插件时在常驻快捷方式末尾放一个「网站」格；只放一次（用户移走后不再放回）。返回这次有没有放
    @discardableResult
    public static func seedEntryTile(pinned: PinnedEntryStore = PinnedEntryStore(), defaults: UserDefaults = .standard) -> Bool {
        guard !defaults.bool(forKey: tileSeededKey) else { return false }
        defaults.set(true, forKey: tileSeededKey)
        let all = pinned.loadAll()
        guard !all.contains(where: { $0.kind == .feature && $0.value == openCommandID }) else { return false }
        return pinned.add(PinnedEntry(kind: .feature, name: L("网站"), value: openCommandID))
    }

    /// 卸载插件时拿掉这一格，并让下次加载算「第一次」
    public static func removeEntryTile(pinned: PinnedEntryStore = PinnedEntryStore(), defaults: UserDefaults = .standard) {
        let all = pinned.loadAll()
        let kept = all.filter { !($0.kind == .feature && ($0.value == openCommandID || $0.value == miniCommandID)) }
        if kept.count != all.count { pinned.saveAll(kept) }
        defaults.removeObject(forKey: tileSeededKey)
        defaults.removeObject(forKey: miniTileSeededKey)
    }

    /// 用默认浏览器打开：优先当前这一页，没有就是首页
    static func openInBrowser(_ site: WebSite, manager: WebSiteManager) {
        if let u = manager.pool.sessions[site.id]?.currentURL ?? site.url { openExternal(u) }
    }

    // MARK: 面板口令

    static func registerProvider(manager: WebSiteManager, providers: PanelProviderRegistry) {
        let snapshot = manager.snapshot
        providers.register(PanelProvider(id: providerID, plugin: .web, match: .custom { q in WebSiteMatch.sites(for: q, in: snapshot.sites).isEmpty ? nil : q }) { rest, _ in
            MainActor.assumeIsolated {
                let rows = WebSiteMatch.sites(for: rest, in: snapshot.sites).prefix(5).map { siteRow($0, manager: manager, score: 975) }
                return .rows(Array(rows))
            }
        })
    }

    /// 口令「网站」：先是总入口，再列出全部网站（每站一行，回车打开，→ 展开同上）
    static func registerAllProvider(manager: WebSiteManager, providers: PanelProviderRegistry) {
        let snapshot = manager.snapshot
        providers.register(PanelProvider(id: allProviderID, plugin: .web, match: .keyword(panelKeywords), maxRows: WebSiteManager.maxSites + 1) { _, _ in
            MainActor.assumeIsolated {
                var rows = [ProviderRow(title: L("打开网站面板"), detail: L("打开上次看的网站"), symbol: "globe", score: 990, commandID: openCommandID)]
                rows += snapshot.sites.map { siteRow($0, manager: manager, score: 975) }
                return .rows(rows)
            }
        })
    }

    static func siteRow(_ s: WebSite, manager: WebSiteManager, score: Double) -> ProviderRow {
        let pinned = manager.isPinned(s.id)
        // → / Tab 展开：打开 / 用默认浏览器打开 / 固定到常驻快捷方式（已固定的写「取消固定」）。回车仍是打开
        return ProviderRow(title: s.name, detail: L("网站"), symbol: WebSiteMatch.rowSymbol(s.id), score: score, commandID: s.commandID, actions: [
            ProviderAction(title: L("打开"), symbol: "arrow.up.right", commandID: s.commandID),
            ProviderAction(title: L("用默认浏览器打开"), symbol: "safari", commandID: openExternalID, payload: s.id),
            ProviderAction(title: pinned ? L("取消固定") : L("固定到常驻快捷方式"), symbol: pinned ? "pin.slash" : "pin", payload: ProviderAction.togglePin),
        ])
    }

    // MARK: 下载完成

    /// 下载存进「下载」文件夹后来一条通知（用户刚动手的那一类，照旧出）。第一次用到时才请求通知授权
    static func downloadFinished(_ url: URL, permissions: OptionalPermissions, gate: NotificationGate) {
        permissions.use(.notifications) { granted in
            guard granted else { return }
            gate.send(OutgoingNotification(id: "web.download." + UUID().uuidString, title: L("下载完成"), body: url.lastPathComponent, disturb: .userAction))
        }
    }

    // MARK: 退出

    /// 退出 App 前：给每个打开过的网站存储一段落盘时间（cookie 落盘是异步的）。`applicationWillTerminate` 里调
    @discardableResult
    public static func flushForQuit(manager: WebSiteManager = .shared) -> Bool { manager.pool.flushForQuit() }
}

// MARK: - 面板口令的匹配

public enum WebSiteSwitcher {
    /// ⌘ + 数字键 1～9 → 数字；其余 nil（必须只按了 ⌘）
    @MainActor
    public static func digit(of event: NSEvent) -> Int? {
        guard event.type == .keyDown, event.modifierFlags.intersection([.command, .option, .control, .shift]) == [.command],
              let ch = event.charactersIgnoringModifiers, ch.count == 1, let n = Int(ch), (1...9).contains(n) else { return nil }
        return n
    }

    /// 第 n 个网站（从 1 数，和切换器里列的顺序一致）
    public static func siteID(digit n: Int, in sites: [WebSite]) -> String? {
        sites.indices.contains(n - 1) ? sites[n - 1].id : nil
    }
}

public enum WebSiteMatch {
    /// 这句输入对应哪些网站：名字或拼音（整词 / 前缀 / 首字母）命中；只认拼音前缀以上的档，不做「包含」，免得打两个字母就满屏网站
    public static func sites(for query: String, in sites: [WebSite]) -> [WebSite] {
        let q = Pinyin.normalizeQuery(query)
        guard !q.isEmpty else { return [] }
        return sites.compactMap { s -> (WebSite, Double)? in
            guard let score = NameMatch.best(query: q, names: [s.name]), score >= NameMatch.pinyinPrefix else { return nil }
            return (s, score)
        }.sorted { $0.1 > $1.1 }.map(\.0)
    }

    /// 结果行图标用的特殊符号：`site:<网站 id>`，行视图据此画站点图标（取不到画首字母方块）
    public static func rowSymbol(_ siteID: String) -> String { "site:" + siteID }
    public static func siteID(inSymbol symbol: String) -> String? { symbol.hasPrefix("site:") ? String(symbol.dropFirst(5)) : nil }
}
