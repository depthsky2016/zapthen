import Foundation

// 0.40.0（卡 40）系统包：Kit 里没有任何系统调用。每一样要碰系统的事（音频设备、访达设置、外观、锁屏、蓝牙、测速、网速 / CPU / 内存读数）
// 都是一个「端口」（协议），真实现在 App/SystemLive.swift，单测一律注入假的 —— 单测和探针永远不会真的改 作者 的设备。

/// 11 类系统开关。rawValue 同时是遥测 `system_toggle{kind}` 的取值
public enum SystemToggleKind: String, CaseIterable, Sendable {
    case output, input
    case micMute = "mic_mute"
    case dark
    case hideDesktop = "hide_desktop"
    case hiddenFiles = "hidden_files"
    case lock, screensaver
    case displaySleep = "display_sleep"
    case bluetooth, speedtest

    public static var telemetryNames: Set<String> { Set(allCases.map(\.rawValue)) }

    public var title: String {
        switch self {
        case .output: L("切换输出设备")
        case .input: L("切换输入设备")
        case .micMute: L("麦克风静音")
        case .dark: L("深色模式")
        case .hideDesktop: L("隐藏桌面图标")
        case .hiddenFiles: L("显示隐藏文件")
        case .lock: L("锁定屏幕")
        case .screensaver: L("启动屏保")
        case .displaySleep: L("关闭显示器")
        case .bluetooth: L("连接蓝牙设备")
        case .speedtest: L("测网速")
        }
    }
    public var symbol: String {
        switch self {
        case .output: "hifispeaker"
        case .input: "mic.badge.plus"
        case .micMute: "mic.slash"
        case .dark: "circle.lefthalf.filled"
        case .hideDesktop: "menubar.dock.rectangle"
        case .hiddenFiles: "eye"
        case .lock: "lock"
        case .screensaver: "sparkles.tv"
        case .displaySleep: "display"
        case .bluetooth: "dot.radiowaves.left.and.right"
        case .speedtest: "speedometer"
        }
    }
    /// 设置里「试试」填进面板的那一句
    public var tryQuery: String {
        switch self {
        case .output: L("耳机")
        case .input: L("麦克风")
        case .micMute: L("静音")
        case .dark: L("深色")
        case .hideDesktop: L("藏桌面")
        case .hiddenFiles: L("隐藏文件")
        case .lock: L("锁屏")
        case .screensaver: L("屏保")
        case .displaySleep: L("关显示器")
        case .bluetooth: L("连 AirPods")
        case .speedtest: L("测速")
        }
    }
    /// 命令表里的命令 id
    public var commandID: String { "system." + rawValue }
    /// 用到哪一项可选授权（nil = 零权限）
    public var authKind: OptionalAuthKind? {
        switch self {
        case .dark: .automation
        case .bluetooth: .bluetooth
        default: nil
        }
    }
}

public struct AudioDevice: Equatable, Sendable, Identifiable {
    public enum Transport: String, Sendable { case builtIn, bluetooth, usb, airplay, virtual, other }
    public var id: UInt32
    public var uid: String
    public var name: String
    public var transport: Transport
    public var isInput: Bool
    public var isOutput: Bool
    public init(id: UInt32, uid: String, name: String, transport: Transport = .other, isInput: Bool = false, isOutput: Bool = true) {
        self.id = id; self.uid = uid; self.name = name; self.transport = transport; self.isInput = isInput; self.isOutput = isOutput
    }
}

public struct BluetoothDevice: Equatable, Sendable, Identifiable {
    public var address: String
    public var name: String
    public var isConnected: Bool
    public var id: String { address }
    public init(address: String, name: String, isConnected: Bool) { self.address = address; self.name = name; self.isConnected = isConnected }
}

/// 一次测速的结果（比特每秒换成 Mbps）
public struct SpeedResult: Equatable, Sendable {
    public var downMbps: Double
    public var upMbps: Double
    public var at: Date
    public init(downMbps: Double, upMbps: Double, at: Date) { self.downMbps = downMbps; self.upMbps = upMbps; self.at = at }
}

/// 全部网卡累计字节（只算物理网卡，不重复算 VPN 隧道）
public struct NetCounters: Equatable, Sendable {
    public var rx: UInt64
    public var tx: UInt64
    public init(rx: UInt64, tx: UInt64) { self.rx = rx; self.tx = tx }
}
/// CPU 各状态累计 tick（全部核加总）
public struct CPUTicks: Equatable, Sendable {
    public var busy: UInt64
    public var total: UInt64
    public init(busy: UInt64, total: UInt64) { self.busy = busy; self.total = total }
}
public struct MemoryInfo: Equatable, Sendable {
    public var usedBytes: UInt64
    public var totalBytes: UInt64
    public init(usedBytes: UInt64, totalBytes: UInt64) { self.usedBytes = usedBytes; self.totalBytes = totalBytes }
    public var fraction: Double { totalBytes == 0 ? 0 : min(1, Double(usedBytes) / Double(totalBytes)) }
}

/// 系统读数的取数端口
public protocol SystemMetersPort: AnyObject {
    func netCounters() -> NetCounters?
    func cpuTicks() -> CPUTicks?
    func memory() -> MemoryInfo?
}

/// 全部系统开关的端口。真实现 `App/SystemLive.swift`；单测用 `FakeSystem`
public protocol SystemPort: AnyObject {
    // 音频（CoreAudio，零权限）
    func audioDevices() -> [AudioDevice]
    func defaultDevice(input: Bool) -> UInt32?
    @discardableResult func setDefaultDevice(_ id: UInt32, input: Bool) -> Bool
    /// 输入设备的静音属性；nil = 这台设备不支持
    func micMute(_ device: UInt32) -> Bool?
    @discardableResult func setMicMute(_ device: UInt32, _ muted: Bool) -> Bool
    /// 输入音量 0…1；nil = 不支持
    func micVolume(_ device: UInt32) -> Float?
    @discardableResult func setMicVolume(_ device: UInt32, _ volume: Float) -> Bool
    // 外观（经「系统事件」，要自动化授权，由调用方先过 OptionalPermissions）
    func isDark() -> Bool
    func setDark(_ dark: Bool, done: @escaping (Bool) -> Void)
    // 访达设置（defaults + 重启访达）
    func readDefault(domain: String, key: String) -> String?
    func writeBool(domain: String, key: String, _ value: Bool)
    func deleteDefault(domain: String, key: String)
    func restartFinder()
    // 锁屏 / 屏保 / 显示器休眠
    func lockScreen()
    func startScreenSaver()
    func sleepDisplay()
    // 蓝牙（要蓝牙授权）
    func pairedBluetooth() -> [BluetoothDevice]
    func setBluetooth(_ address: String, connected: Bool, done: @escaping (Bool) -> Void)
    // 测速：`networkQuality -c`；返回原始 JSON，超时返回 nil
    func runNetworkQuality(timeout: TimeInterval, done: @escaping (Data?) -> Void)
}
