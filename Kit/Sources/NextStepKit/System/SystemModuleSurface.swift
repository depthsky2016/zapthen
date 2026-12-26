import SwiftUI
import AppKit

// 0.40.0（卡 40）：系统包的面板口令、菜单节、读数、调度订阅、插件钩子。

extension SystemModule {
    // MARK: 面板口令

    func registerProviders() {
        // 「耳机」「扬声器」「airpods」「麦克风」：通称或设备名
        registry.register(PanelProvider(id: "system.audio", plugin: .systemSwitch, match: .custom { [weak self] q in
            MainActor.assumeIsolated { self?.audioMatches(q).isEmpty == false ? q : nil }
        }) { [weak self] rest, _ in
            MainActor.assumeIsolated {
                guard let self else { return nil }
                let current = self.port.map { ($0.defaultDevice(input: false), $0.defaultDevice(input: true)) } ?? (nil, nil)
                let rows = self.audioMatches(rest).prefix(4).map { m -> ProviderRow in
                    let isCurrent = m.device.id == (m.asInput ? current.1 : current.0)
                    return ProviderRow(title: m.asInput ? L("输入切到 %@", m.device.name) : L("输出切到 %@", m.device.name),
                                       detail: isCurrent ? L("正在使用") : (m.asInput ? L("输入设备") : L("输出设备")), symbol: m.asInput ? "mic" : "hifispeaker", score: 970,
                                       commandID: isCurrent ? nil : (m.asInput ? "system.input.set" : "system.output.set"), payload: m.device.uid)
                }
                return rows.isEmpty ? nil : .rows(Array(rows))
            }
        })
        // 「深色」：没有自动化授权时这一项灰显（说明 + 回车去系统设置）
        registry.register(PanelProvider(id: "system.dark", plugin: .systemSwitch, match: .keyword(["深色", "深色模式", "暗色", "暗黑模式", "浅色", "浅色模式", "dark", "dark mode", "light mode", "appearance"])) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, self.settings.isOn(.dark), let port = self.port else { return nil }
                let dark = port.isDark()
                let title = dark ? L("切到浅色模式") : L("切到深色模式")
                if self.permissions.state(.automation) == .denied || self.permissions.state(.automation) == .unsupported {
                    return .rows([ProviderRow(title: title, detail: AuthTable.spec(.automation).degradedText(), symbol: "circle.lefthalf.filled", score: 970, commandID: "system.authsettings", payload: OptionalAuthKind.automation.rawValue)])
                }
                return .rows([ProviderRow(title: title, detail: L("第一次会请求控制系统事件的授权"), symbol: "circle.lefthalf.filled", score: 970, commandID: SystemToggleKind.dark.commandID)])
            }
        })
        // 「连 AirPods」「断开 xxx」：只在打了前缀才碰蓝牙；没授权先给一行说明，授权也是用到才请求
        registry.register(PanelProvider(id: "system.bluetooth", plugin: .systemSwitch, match: .prefix(["连接", "断开", "connect", "disconnect", "连"])) { [weak self] rest, query in
            MainActor.assumeIsolated {
                guard let self, self.settings.isOn(.bluetooth) else { return nil }
                let disconnect = query.lowercased().hasPrefix("断开") || query.lowercased().hasPrefix("disconnect")
                switch self.permissions.state(.bluetooth) {
                case .granted:
                    self.refreshBluetooth()
                    let q = rest.lowercased()
                    let list = self.bluetooth.filter { q.isEmpty || $0.name.lowercased().contains(q) }
                    let rows = list.prefix(4).map { d -> ProviderRow in
                        let connect = disconnect ? false : !d.isConnected
                        return ProviderRow(title: connect ? L("连接 %@", d.name) : L("断开 %@", d.name), detail: d.isConnected ? L("已连接") : L("蓝牙设备"), symbol: "dot.radiowaves.left.and.right", score: 970,
                                           commandID: "system.bluetooth.set", payload: (connect ? "1|" : "0|") + d.address)
                    }
                    guard !rows.isEmpty else { return q.isEmpty ? .rows([ProviderRow(title: L("没有已配对的蓝牙设备"), detail: L("先在系统设置里配对"), symbol: "dot.radiowaves.left.and.right", score: 970)]) : nil }
                    return .rows(Array(rows))
                case .denied, .unsupported:
                    return .rows([ProviderRow(title: L("连接蓝牙设备"), detail: AuthTable.spec(.bluetooth).degradedText(), symbol: "dot.radiowaves.left.and.right", score: 970, commandID: "system.authsettings", payload: OptionalAuthKind.bluetooth.rawValue)])
                case .notDetermined:
                    guard !rest.isEmpty || query.count >= 2 else { return nil }
                    return .rows([ProviderRow(title: L("连接蓝牙设备"), detail: L("回车允许蓝牙，之后就能连了"), symbol: "dot.radiowaves.left.and.right", score: 970, commandID: "system.bluetooth.allow")])
                }
            }
        })
        // 「测速」：不联网，只显示状态；回车才开始
        registry.register(PanelProvider(id: "system.speedtest", plugin: .systemSwitch, match: .keyword(["测速", "测网速", "网速测试", "测一下网速", "speed test", "speedtest"])) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, self.settings.isOn(.speedtest) else { return nil }
                let id = SystemToggleKind.speedtest.commandID
                switch self.runner.state {
                case .running:
                    let runner = self.runner
                    return .pending(placeholder: ProviderRow(title: L("测速中…"), detail: L("%lld 秒", Int(max(0, self.now().timeIntervalSince(runner.runningSince ?? self.now())))), symbol: "speedometer", score: 970), timeout: 66) {
                        await Self.waitForSpeedTest(runner)
                    }
                case .done(let r):
                    return .rows([ProviderRow(title: SpeedTestParser.line(r), detail: L("上次测速 · 回车重测"), symbol: "speedometer", score: 970, commandID: id)])
                case .failed:
                    return .rows([ProviderRow(title: L("测速没有完成，过会再试"), detail: L("回车重测"), symbol: "speedometer", score: 970, commandID: id)])
                case .idle:
                    return .rows([ProviderRow(title: L("测网速"), detail: L("回车开始，约 20 秒，会用一点流量"), symbol: "speedometer", score: 970, commandID: id)])
                }
            }
        })
        registerReadoutProviders()
    }

    func audioMatches(_ q: String) -> [AudioMatcher.Match] {
        guard loaded(.systemSwitch), settings.isOn(.output) || settings.isOn(.input) else { return [] }
        return AudioMatcher.matches(q, devices: devices).filter { $0.asInput ? settings.isOn(.input) : settings.isOn(.output) }
    }

    /// 等测速跑完（每秒看一次状态，最多 66 秒）；面板里的占位行回来后原地换成结果
    nonisolated static func waitForSpeedTest(_ runner: SpeedTestRunner) async -> [ProviderRow]? {
        for _ in 0..<66 {
            let done = await MainActor.run { () -> [ProviderRow]? in
                switch runner.state {
                case .done(let r): return [ProviderRow(title: SpeedTestParser.line(r), detail: L("刚测完 · 回车重测"), symbol: "speedometer", score: 970, commandID: SystemToggleKind.speedtest.commandID)]
                case .failed: return [ProviderRow(title: L("测速没有完成，过会再试"), detail: L("回车重测"), symbol: "speedometer", score: 970, commandID: SystemToggleKind.speedtest.commandID)]
                default: return nil
                }
            }
            if let done { return done }
            if Task.isCancelled { return nil }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        return nil
    }

    // MARK: 菜单

    func registerMenus() {
        // 系统开关节：输出设备子菜单、麦克风静音、深色、藏桌面（+ 测速进度 / 结果）
        menus.register(MenuSection(id: "system-switches", slot: .system, order: 0, plugin: .systemSwitch, maxLines: MenuSectionRegistry.hardMaxLines, lines: { [weak self] in
            self?.switchLines() ?? []
        }))
        // 测速的进度 / 结果：单独一节，不随开关名单走
        menus.register(MenuSection(id: "system-speedtest", slot: .system, order: 1, plugin: .systemSwitch, maxLines: 1, lines: { [weak self] in
            guard let self, self.settings.isOn(.speedtest), let t = self.runner.text(at: self.now()) else { return [] }
            return [.info(t)]
        }))
        // 读数节：网速 / CPU / 内存（至多 3 行）、世界时钟（一行）
        menus.register(MenuSection(id: "system-readouts", slot: .readout, order: 20, plugin: .systemReadout, maxLines: 3,
                                   isVisible: { [weak self] in !(self?.meterMenuLines().isEmpty ?? true) },
                                   lines: { [weak self] in self?.meterMenuLines() ?? [] }))
        menus.register(MenuSection(id: "time-readouts", slot: .readout, order: 30, plugin: .timeProgress, maxLines: 2,
                                   isVisible: { [weak self] in !(self?.timeMenuLines().isEmpty ?? true) },
                                   lines: { [weak self] in self?.timeMenuLines() ?? [] }))
    }

    /// 菜单里有自己样子的几个系统开关（子菜单、跟着状态变的字）
    nonisolated public static let menuKinds: [SystemToggleKind] = [.output, .micMute, .dark, .hideDesktop]
    nonisolated public static let switchSectionID = "system-switches"

    func switchLines() -> [MenuLine] { Self.menuKinds.compactMap(menuLine) }

    /// 0.71.0：某一个系统开关在菜单里的那一行；此刻不该出现（没加载、关掉了、没有设备）返回 nil
    public func menuLine(_ kind: SystemToggleKind) -> MenuLine? {
        guard let port, loaded(.systemSwitch), settings.isOn(kind) else { return nil }
        switch kind {
        case .output:
            refreshDevices()
            guard !devices.filter(\.isOutput).isEmpty else { return nil }
            let cur = port.defaultDevice(input: false)
            let subs = devices.filter(\.isOutput).map { d in MenuLine(title: d.name, checked: d.id == cur) { [weak self] in self?.setDevice(uid: d.uid, input: false) } }
            shownOnce("menu")
            return MenuLine(title: L("输出设备"), symbol: "hifispeaker", submenu: subs)
        case .micMute:
            guard let mic, mic.canMute() else { return nil }
            let muted = mic.isMuted()
            return MenuLine(title: muted ? L("取消麦克风静音") : L("麦克风静音"), symbol: muted ? "mic" : "mic.slash") { [weak self] in self?.toggleMic() }
        case .dark:
            let denied = permissions.state(.automation) == .denied
            let t = port.isDark() ? L("切到浅色模式") : L("切到深色模式")
            return denied ? MenuLine(title: t, symbol: "circle.lefthalf.filled", dimmed: true) { [weak self] in self?.commands.run(commandID: "system.authsettings", via: .menu, payload: OptionalAuthKind.automation.rawValue) }
                          : MenuLine(title: t, symbol: "circle.lefthalf.filled") { [weak self] in self?.toggleDark() }
        case .hideDesktop:
            guard let finder else { return nil }
            return MenuLine(title: finder.isActive(.hideDesktop) ? L("显示桌面图标") : L("隐藏桌面图标"), symbol: "menubar.dock.rectangle") { [weak self] in self?.toggleFinder(.hideDesktop) }
        default: return nil
        }
    }

    /// 菜单里的读数：只有设置里勾了「进下拉」的。点一下用面板打开同一个读数的口令（不用灰色只读行，免得读数看着像不可用）
    func meterMenuLines() -> [MenuLine] {
        let t = now()
        func line(_ text: String, _ query: String) -> MenuLine { MenuLine(title: text) { [weak self] in self?.openPanel(query) } }
        var out: [MenuLine] = []
        if settings.inMenu("net") { out.append(line(hub.netReadout(now: t).menuText, L("网速"))) }
        if settings.inMenu("cpu") { out.append(line(hub.cpuReadout(now: t).menuText, "cpu")) }
        if settings.inMenu("memory") { out.append(line(hub.memoryReadout(now: t).menuText, L("内存"))) }
        if settings.inMenu("worldclock"), let w = WorldClock.text(zoneIDs: settings.worldClocks, now: t, language: language()) { out.append(line(w, L("世界时钟"))) }
        if !out.isEmpty { shownOnce("menu_readouts") }
        return Array(out.prefix(3))
    }

    func timeMenuLines() -> [MenuLine] {
        guard settings.inMenu("progress") else { return [] }
        var out: [MenuLine] = []
        let t = now()
        if let text = DayNames.text(DayNames.names(on: t, tz: timeZone(), language: language())) { out.append(MenuLine(title: text) { [weak self] in self?.openPanel(L("节气")) }) }
        if let r = progressReadouts(now: t).first(where: { $0.id == "progress." + (progressKind().rawValue) }) { out.append(MenuLine(title: r.menuText) { [weak self] in self?.openPanel(L("年进度")) }) }
        return out
    }

    // MARK: 一次性遥测

    func shownOnce(_ key: String) {
        guard shown.insert(key).inserted else { return }
        let kind: String
        switch key {
        case "net", "cpu", "memory", "world_clock", "progress", "day_name", "bar": kind = key
        case "menu_readouts": kind = "net"
        default: return
        }
        track(.readoutShown(kind: kind))
    }

    // MARK: 调度

    func registerTicks() {
        let scheduler = self.scheduler
        scheduler.subscribe(TickSubscription(id: SystemMeterHub.tickID, plugins: [.systemReadout], visibleInterval: 2, hiddenInterval: 2, pauseOnSleep: true, catchUpOnWake: false,
                                             isActive: { [weak self] in !(self?.wantedMeters(visible: scheduler.isVisible).isEmpty ?? true) },
                                             run: { [weak self] t in
            guard let self else { return }
            self.hub.sample(now: t, kinds: self.wantedMeters(visible: scheduler.isVisible))
            if self.barMeter != nil { self.refreshBar() }
        }))
        // 菜单栏读数里不是实时量的（时间进度、世界时钟、倒数日、价格…）：半分钟刷新一次
        registerMicStateTick()
        scheduler.subscribe(TickSubscription(id: "bar.slow", plugins: [.systemReadout], visibleInterval: 30, hiddenInterval: 30, pauseOnSleep: true, catchUpOnWake: true,
                                             isActive: { [weak self] in guard let self else { return false }; return self.settings.barEnabled && self.barMeter == nil },
                                             run: { [weak self] _ in self?.refreshBar() }))
    }

    /// 0.42.0：麦克风静音状态的盯一眼。只有「Zapthen 静音过、还没取消」时才有活（平时零唤醒）：
    /// 退出时静音着，重启后第一次读设备可能还没枚举好、或在别处被改回，红点都靠这一拍追上，不依赖用户再按一次
    func registerMicStateTick() {
        scheduler.subscribe(TickSubscription(id: Self.micStateTickID, plugins: [.systemSwitch], visibleInterval: 30, hiddenInterval: 30, pauseOnSleep: true, catchUpOnWake: true,
                                             isActive: { [weak self] in guard let self else { return false }; return self.settings.isOn(.micMute) && (self.mic?.hasRecord() ?? false) },
                                             run: { [weak self] _ in self?.refreshMicState() }))
    }

    /// 这一刻要采哪几项：菜单栏读数选中的（任何时候）+ 可见时菜单里勾了的
    func wantedMeters(visible: Bool) -> Set<MeterKind> {
        var s: Set<MeterKind> = []
        if settings.barEnabled, let m = barMeter { s.insert(m) }
        if visible {
            if settings.inMenu("net") { s.insert(.net) }
            if settings.inMenu("cpu") { s.insert(.cpu) }
            if settings.inMenu("memory") { s.insert(.memory) }
        }
        return s
    }

    var barMeter: MeterKind? { settings.barEnabled ? BarCandidate.all(loaded: plugins()).first { $0.id == settings.barSelection }?.meter : nil }

    // MARK: 插件钩子

    func registerHooks() {
        let startSwitch: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            self.refreshDevices()
            self.scheduler.poke()          // 0.42.0：重启后若麦克风仍被 Zapthen 静音着，mic.state 订阅从这里开始盯
            self.permissions.refresh([.automation, .bluetooth]) { _, _ in }
            if self.eventToken == nil {
                self.eventToken = self.bus.subscribe { [weak self] e in
                    guard e == .audioDevicesChanged else { return }
                    Task { @MainActor in self?.refreshDevices() }
                }
            }
            self.registerCommands()
        }
        hooks.register(PluginHook(plugin: .systemSwitch, onStart: startSwitch, onLoad: startSwitch, onUnload: { [weak self] in
            guard let self else { return }
            // 卸载时若麦克风还被我们静音着，先放开：卸载后没有红点，不能让它悄悄一直静音
            if self.mic?.isMuted() == true { self.mic?.unmute() }
            MicMutedFlag.shared.value = false
            self.dotChanged()
            self.scheduler.poke()
        }))
        hooks.register(PluginHook(plugin: .systemReadout, onStart: { [weak self] in self?.refreshBar() }, onLoad: { [weak self] in self?.scheduler.poke() },
                                  onUnload: { [weak self] in
            self?.hub.resetBaseline()
            self?.barChanged(nil)
            self?.scheduler.poke()
        }))
        hooks.register(PluginHook(plugin: .timeProgress, onLoad: { [weak self] in self?.scheduler.poke() }))
    }
}
