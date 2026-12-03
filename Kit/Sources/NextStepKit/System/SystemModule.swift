import SwiftUI
import AppKit

// 0.40.0（卡 40）系统包与读数：在底座上注册的全部东西（这里没有自建窗口、定时器、联网层，也没有直接订系统通知）。
//   命令      CommandTable：11 类系统开关（可固定、可绑键、默认不占键）
//   口令      PanelProviderRegistry：「耳机」「扬声器」「airpods」「深色」「连 AirPods」「测速」「网速」「cpu」「内存」「年进度」「节气」「世界时钟」
//   菜单      MenuSectionRegistry：系统开关节（输出设备子菜单、麦克风静音、深色、藏桌面）、读数节
//   读数      ReadoutCenter：网速 / CPU / 内存 / 世界时钟 / 年月周人生进度 / 今天的日子（进「今天」一行、菜单、口令结果、菜单栏读数）
//   圆点      StatusDotCenter：麦克风已静音（红点，最高优先级）
//   信号      SystemSignalBus：音频设备变化事件；静音中也算「正在通话」（读取器在 App/SystemSignalReaders.swift 读 `MicMutedFlag`）
//   授权      OptionalPermissions.use：深色要自动化、蓝牙要蓝牙，用到才请求，拒绝灰显
//   调度      TickScheduler：`system.sample`（可见或菜单栏读数选中时才有活）、`bar.slow`
//   插件钩子  PluginHooks：systemSwitch / systemReadout / timeProgress

/// 「麦克风已静音」的线程安全副本：信号读取器在后台线程读它
public final class MicMutedFlag: @unchecked Sendable {
    public static let shared = MicMutedFlag()
    private let lock = NSLock()
    private var v = false
    public var value: Bool { get { lock.lock(); defer { lock.unlock() }; return v } set { lock.lock(); v = newValue; lock.unlock() } }
}

@MainActor
public final class SystemModule {
    public static let shared = SystemModule()

    public let settings: SystemSettings
    public let hub: SystemMeterHub
    public let runner: SpeedTestRunner
    let commands: CommandTable
    let registry: PanelProviderRegistry
    let menus: MenuSectionRegistry
    let scheduler: TickScheduler
    let hooks: PluginHooks
    let readouts: ReadoutCenter
    let permissions: OptionalPermissions
    let dots: StatusDotCenter
    let bus: SystemSignalBus
    let plugins: () -> Set<ToolPlugin>

    public private(set) var port: SystemPort?
    var mic: MicMuteEngine?
    var finder: FinderToggler?
    /// 设备清单缓存：面板每敲一个字都要匹配，不能每次都去问 CoreAudio；设备增减事件来了才刷新
    public private(set) var devices: [AudioDevice] = []
    public private(set) var bluetooth: [BluetoothDevice] = []
    var shown: Set<String> = []
    var eventToken: Int?
    let defaults: UserDefaults

    /// App 层接：弹一句话、设置里打开、主图标圆点刷新、菜单栏读数项刷新
    public var message: (String) -> Void = { _ in }
    public var openSettings: (String?) -> Void = { _ in }
    public var openPanel: (String) -> Void = { _ in }
    public var dotChanged: () -> Void = {}
    public var barChanged: (BarLayout?) -> Void = { _ in }
    public var track: (TelemetryEvent) -> Void = { Telemetry.shared.track($0) }
    /// 计时器 / 防休眠此刻的读数文字（App 层接）；合并进菜单栏读数
    public var timerText: () -> String? = { nil }
    public var keepAwakeText: () -> String? = { nil }
    public var now: () -> Date = { Date() }
    public var language: () -> String = { Localizer.effectiveLanguage }
    public var timeZone: () -> TimeZone = { .current }

    public init(settings: SystemSettings = .shared, hub: SystemMeterHub = .shared, runner: SpeedTestRunner = .shared, commands: CommandTable = .shared,
                registry: PanelProviderRegistry = .shared, menus: MenuSectionRegistry = .shared, scheduler: TickScheduler = .shared, hooks: PluginHooks = .shared,
                readouts: ReadoutCenter = .shared, permissions: OptionalPermissions = .shared, dots: StatusDotCenter = .shared, bus: SystemSignalBus = .shared,
                plugins: @escaping () -> Set<ToolPlugin> = { ToolPluginStore().enabled }, defaults: UserDefaults = .standard) {
        self.settings = settings; self.hub = hub; self.runner = runner; self.commands = commands; self.registry = registry; self.menus = menus
        self.scheduler = scheduler; self.hooks = hooks; self.readouts = readouts; self.permissions = permissions; self.dots = dots; self.bus = bus
        self.plugins = plugins; self.defaults = defaults
    }

    func loaded(_ p: ToolPlugin) -> Bool { plugins().contains(p) }

    // MARK: 装配

    /// 启动时调一次（在 `PluginHooks.start()` 之前）
    public func install(port: SystemPort, meters: SystemMetersPort) {
        guard self.port == nil else { return }
        self.port = port
        hub.port = meters
        mic = MicMuteEngine(port: port, defaults: defaults)
        finder = FinderToggler(port: port, defaults: defaults)
        settings.onSwitchesChanged = { [weak self] in self?.registerCommands(); self?.scheduler.poke() }
        settings.onReadoutsChanged = { [weak self] in self?.scheduler.poke(); self?.refreshBar() }
        settings.onBarChanged = { [weak self] in self?.scheduler.poke(); self?.refreshBar() }
        registerCommands()
        registerProviders()
        registerMenus()
        registerReadouts()
        registerTicks()
        registerHooks()
        dots.register(.micMuted) { MicMutedFlag.shared.value }
    }

    // MARK: 设备与静音状态

    func refreshDevices() {
        guard let port else { return }
        devices = port.audioDevices()
        refreshMicState()
    }

    /// 重读麦克风静音状态；变了就刷新红点和「开会」信号的副本
    public func refreshMicState() {
        let muted = loaded(.systemSwitch) && settings.isOn(.micMute) && (mic?.isMuted() ?? false)
        if MicMutedFlag.shared.value != muted {
            MicMutedFlag.shared.value = muted
            dotChanged()
        }
    }

    func device(uid: String) -> AudioDevice? { devices.first { $0.uid == uid } }

    // MARK: 命令

    static let micStateTickID = "mic.state"
    static let hiddenIDs = ["system.output.set", "system.input.set", "system.bluetooth.set", "system.bluetooth.allow", "system.authsettings"]

    func registerCommands() {
        for k in SystemToggleKind.allCases { commands.unregister(k.commandID) }
        for id in Self.hiddenIDs { commands.unregister(id) }
        func reg(_ kind: SystemToggleKind, keywords: [String] = [], canBind: Bool = true, run: @escaping @MainActor (CommandCall) -> Void) {
            guard settings.isOn(kind) else { return }
            commands.register(CommandSpec(id: kind.commandID, title: { kind.title }, symbol: kind.symbol, plugin: .systemSwitch, panelKeywords: keywords, canPin: true, canBind: canBind, run: run))
        }
        reg(.output) { [weak self] _ in self?.cycle(input: false) }
        reg(.input) { [weak self] _ in self?.cycle(input: true) }
        reg(.micMute, keywords: ["静音", "静音麦克风", "取消静音", "麦克风静音", "mute", "unmute", "mute mic", "mute microphone"]) { [weak self] _ in self?.toggleMic() }
        reg(.dark) { [weak self] _ in self?.toggleDark() }
        reg(.hideDesktop, keywords: ["藏桌面", "隐藏桌面", "显示桌面", "桌面图标", "hide desktop", "show desktop icons"]) { [weak self] _ in self?.toggleFinder(.hideDesktop) }
        reg(.hiddenFiles, keywords: ["隐藏文件", "显示隐藏文件", "hidden files", "show hidden files"]) { [weak self] _ in self?.toggleFinder(.hiddenFiles) }
        reg(.lock, keywords: ["锁屏", "锁定屏幕", "lock", "lock screen"]) { [weak self] _ in self?.simple(.lock) { $0.lockScreen() } }
        reg(.screensaver, keywords: ["屏保", "启动屏保", "screen saver", "screensaver"]) { [weak self] _ in self?.simple(.screensaver) { $0.startScreenSaver() } }
        reg(.displaySleep, keywords: ["关显示器", "关闭显示器", "息屏", "display sleep", "sleep display"]) { [weak self] _ in self?.simple(.displaySleep) { $0.sleepDisplay() } }
        reg(.bluetooth) { [weak self] _ in self?.toggleLastBluetooth() }
        reg(.speedtest) { [weak self] _ in self?.startSpeedTest() }
        let hidden = { (id: String, run: @escaping @MainActor (CommandCall) -> Void) in
            self.commands.register(CommandSpec(id: id, title: { id }, symbol: "switch.2", plugin: .systemSwitch, canPin: false, canBind: false, run: run))
        }
        hidden("system.output.set") { [weak self] c in self?.setDevice(uid: c.payload, input: false) }
        hidden("system.input.set") { [weak self] c in self?.setDevice(uid: c.payload, input: true) }
        hidden("system.bluetooth.set") { [weak self] c in
            let p = c.payload.components(separatedBy: "|")
            guard p.count == 2 else { return }
            self?.setBluetooth(address: p[1], connect: p[0] == "1")
        }
        hidden("system.bluetooth.allow") { [weak self] _ in
            // 第一次连蓝牙设备：这时才请求蓝牙授权；给了就重新叫出面板列设备，没给就说一声
            self?.permissions.use(.bluetooth) { granted in
                guard let self else { return }
                if granted { self.refreshBluetooth(); self.openPanel(L("连 ")) } else { self.message(L("连接蓝牙设备要先允许蓝牙")) }
            }
        }
        hidden("system.authsettings") { c in
            if let k = OptionalAuthKind(rawValue: c.payload), let u = URL(string: AuthTable.spec(k).settingsURL) { NSWorkspace.shared.open(u) }
        }
    }

    func tell(_ kind: SystemToggleKind) { track(.systemToggle(kind: kind.rawValue)) }

    /// 循环到下一台设备（快捷键）
    func cycle(input: Bool) {
        guard let port else { return }
        refreshDevices()
        guard let next = AudioMatcher.next(after: port.defaultDevice(input: input), in: devices, input: input) else { message(L("没有找到可用的设备")); return }
        setDevice(uid: next.uid, input: input)
    }

    func setDevice(uid: String, input: Bool) {
        guard let port, let d = device(uid: uid) ?? port.audioDevices().first(where: { $0.uid == uid }) else { return }
        if port.setDefaultDevice(d.id, input: input) {
            message(input ? L("输入设备：%@", d.name) : L("输出设备：%@", d.name))
            tell(input ? .input : .output)
            refreshDevices()
        } else { message(L("没能切换，设备可能已经断开")) }
    }

    func toggleMic() {
        guard let mic else { return }
        guard mic.canMute() else { message(L("这个麦克风不支持静音")); return }
        guard let muted = mic.toggle() else { message(L("没能切换麦克风静音")); return }
        message(muted ? L("麦克风已静音") : L("麦克风已取消静音"))
        tell(.micMute)
        refreshMicState()
        scheduler.poke()            // 0.42.0：静音着才需要盯状态（mic.state 订阅），取消后停
    }

    func toggleDark() {
        guard let port else { return }
        permissions.use(.automation) { [weak self] granted in
            guard let self else { return }
            guard granted else { self.message(L("切换深色模式要先允许控制系统事件")); return }
            let target = !port.isDark()
            port.setDark(target) { ok in
                Task { @MainActor in
                    self.message(ok ? (target ? L("已切到深色模式") : L("已切到浅色模式")) : L("没能切换深色模式"))
                    if ok { self.tell(.dark) }
                }
            }
        }
    }

    func toggleFinder(_ t: FinderToggle) {
        guard let finder else { return }
        let run = { [weak self] in
            guard let self else { return }
            let on = finder.toggle(t)
            self.tell(t.toggleKind)
            self.message(t == .hideDesktop ? (on ? L("桌面图标已隐藏，再按一次恢复") : L("桌面图标已恢复")) : (on ? L("隐藏文件已显示，再按一次恢复") : L("隐藏文件已恢复隐藏")))
        }
        if !settings.finderHintShown {
            // 访达要重启一下，第一次先说一声
            settings.finderHintShown = true
            message(L("访达会闪一下"))
            Task { @MainActor in try? await Task.sleep(nanoseconds: 800_000_000); run() }
        } else { run() }
    }

    func simple(_ kind: SystemToggleKind, _ act: (SystemPort) -> Void) {
        guard let port else { return }
        tell(kind)
        act(port)
    }

    // MARK: 蓝牙

    func refreshBluetooth() {
        guard permissions.state(.bluetooth) == .granted, let port else { bluetooth = []; return }
        bluetooth = port.pairedBluetooth()
    }

    func setBluetooth(address: String, connect: Bool) {
        guard let port else { return }
        permissions.use(.bluetooth) { [weak self] granted in
            guard let self else { return }
            guard granted else { self.message(L("连接蓝牙设备要先允许蓝牙")); return }
            self.refreshBluetooth()
            let name = self.bluetooth.first { $0.address == address }?.name ?? ""
            port.setBluetooth(address, connected: connect) { ok in
                Task { @MainActor in
                    self.refreshBluetooth()
                    self.message(ok ? (connect ? L("已连接 %@", name) : L("已断开 %@", name)) : L("没能连上，确认设备在身边并已开机"))
                    if ok { self.tell(.bluetooth); self.defaults.set(address, forKey: "system.bluetooth.last") }
                }
            }
        }
    }

    /// 快捷键：对上次连过的那台设备反复「连 / 断」；还没有就叫出面板打好「连 」
    func toggleLastBluetooth() {
        guard let last = defaults.string(forKey: "system.bluetooth.last") else { openPanel(L("连 ")); return }
        permissions.use(.bluetooth) { [weak self] granted in
            guard let self else { return }
            guard granted else { self.message(L("连接蓝牙设备要先允许蓝牙")); return }
            self.refreshBluetooth()
            guard let d = self.bluetooth.first(where: { $0.address == last }) else { self.openPanel(L("连 ")); return }
            self.setBluetooth(address: last, connect: !d.isConnected)
        }
    }

    // MARK: 测速

    func startSpeedTest() {
        guard let port else { return }
        if runner.isRunning { message(L("测速正在进行")); return }
        track(.speedtestRun)
        message(L("开始测速，约 20 秒"))
        runner.start(port: port) { [weak self] r in
            guard let self else { return }
            self.message(r.map { SpeedTestParser.line($0) } ?? L("测速没有完成，过会再试"))
        }
    }
}
