import Foundation

// 0.40.0（卡 40）系统开关的纯逻辑：设备匹配、麦克风静音（含降级与恢复）、访达设置可还原切换、测速解析与状态。
// 全部只通过 `SystemPort` 碰系统，单测注入假的。

// MARK: 设备匹配（面板口令「耳机」「扬声器」「airpods」）

public enum AudioMatcher {
    static let headphoneWords: Set<String> = ["耳机", "耳麦", "蓝牙耳机", "headphone", "headphones", "headset", "earphone", "earphones", "earbuds", "耳塞"]
    static let speakerWords: Set<String> = ["扬声器", "喇叭", "音箱", "外放", "speaker", "speakers"]
    static let micWords: Set<String> = ["麦克风", "话筒", "输入", "mic", "microphone"]
    static let prefixes = ["切换到", "切到", "切换", "switch to"]

    /// 名字里带这些词的是耳机类
    static let headphoneNameHints = ["headphone", "耳机", "airpods", "buds", "headset", "beats", "earphone", "耳麦", "耳塞"]
    static let speakerNameHints = ["speaker", "扬声器", "喇叭"]

    public struct Match: Equatable, Sendable {
        public var device: AudioDevice
        public var asInput: Bool
    }

    static func clean(_ q: String) -> String {
        var s = q.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for p in prefixes where s.hasPrefix(p) { s = String(s.dropFirst(p.count)).trimmingCharacters(in: .whitespaces); break }
        return s
    }

    public static func isHeadphoneLike(_ d: AudioDevice) -> Bool {
        let n = d.name.lowercased()
        if speakerNameHints.contains(where: n.contains) { return false }
        return d.transport == .bluetooth || headphoneNameHints.contains(where: n.contains)
    }

    /// 这句话是不是在说某个音频设备（通称，或设备名里含它）。不联网、不碰系统，只看传进来的设备清单
    public static func matches(_ query: String, devices: [AudioDevice]) -> [Match] {
        let q = clean(query)
        guard !q.isEmpty, q.count <= 30 else { return [] }
        let outs = devices.filter(\.isOutput), ins = devices.filter(\.isInput)
        if headphoneWords.contains(q) { return outs.filter(isHeadphoneLike).map { Match(device: $0, asInput: false) } }
        if speakerWords.contains(q) { return outs.filter { !isHeadphoneLike($0) && $0.transport != .virtual }.map { Match(device: $0, asInput: false) } }
        if micWords.contains(q) { return ins.map { Match(device: $0, asInput: true) } }
        guard q.count >= 2 else { return [] }
        var out: [Match] = []
        for d in outs where d.name.lowercased().contains(q) { out.append(Match(device: d, asInput: false)) }
        for d in ins where d.name.lowercased().contains(q) && !d.isOutput { out.append(Match(device: d, asInput: true)) }
        return out
    }

    /// 快捷键「切输出 / 输入设备」：循环到下一台（虚拟设备跳过）
    public static func next(after current: UInt32?, in devices: [AudioDevice], input: Bool) -> AudioDevice? {
        let list = devices.filter { (input ? $0.isInput : $0.isOutput) && $0.transport != .virtual }
        guard !list.isEmpty else { return nil }
        guard let cur = current, let i = list.firstIndex(where: { $0.id == cur }) else { return list.first }
        return list[(i + 1) % list.count]
    }
}

// MARK: 麦克风静音

/// 静音默认输入设备。设备支持静音属性就用它；不支持就把输入音量降到 0，并把原来的音量记下来，取消静音时恢复。
/// 「已静音」只认 Zapthen 自己静音过的状态：用户自己把音量拉到 0 不算（不会因此出红点、也不会被当成在开会）。
public final class MicMuteEngine: @unchecked Sendable {
    public enum Mode: String, Codable, Sendable { case property, volume }
    struct Saved: Codable, Equatable { var mode: Mode; var volume: Float? }
    private let port: SystemPort
    private let defaults: UserDefaults
    private let key = "system.micMute.saved"
    private let lock = NSLock()

    public init(port: SystemPort, defaults: UserDefaults = .standard) { self.port = port; self.defaults = defaults }

    private func load() -> [String: Saved] {
        guard let d = defaults.data(forKey: key), let m = try? JSONDecoder().decode([String: Saved].self, from: d) else { return [:] }
        return m
    }
    private func save(_ m: [String: Saved]) {
        // view-guard-ok: 记住静音前的音量，由 mute()/unmute() 调用，不在视图 body 里
        defaults.set(try? JSONEncoder().encode(m), forKey: key)
    }

    private func currentInput() -> AudioDevice? {
        guard let id = port.defaultDevice(input: true) else { return nil }
        return port.audioDevices().first { $0.id == id }
    }

    /// 默认输入设备此刻是不是被 Zapthen 静音着
    public func isMuted() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let dev = currentInput(), let s = load()[dev.uid] else { return false }
        switch s.mode {
        case .property: return port.micMute(dev.id) == true
        case .volume: return (port.micVolume(dev.id) ?? 1) <= 0.001
        }
    }

    /// 0.42.0：有没有 Zapthen 静音过、还没取消的记录（任何一台设备）。重启后红点要靠它接上；没有记录就不需要盯着
    public func hasRecord() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return !load().isEmpty
    }

    /// 当前默认输入设备能不能静音（属性或音量任一可用）
    public func canMute() -> Bool {
        guard let dev = currentInput() else { return false }
        return port.micMute(dev.id) != nil || port.micVolume(dev.id) != nil
    }

    /// 静音。返回是否成功；没有输入设备或两种方式都不支持返回 false
    @discardableResult
    public func mute() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let dev = currentInput() else { return false }
        var m = load()
        if port.micMute(dev.id) != nil {
            guard port.setMicMute(dev.id, true) else { return false }
            m[dev.uid] = Saved(mode: .property, volume: nil)
        } else if let v = port.micVolume(dev.id) {
            // 已经被我们降到 0 过：不覆盖记下的原值
            let keep = (m[dev.uid]?.mode == .volume ? m[dev.uid]?.volume : nil) ?? (v > 0.001 ? v : 0.75)
            guard port.setMicVolume(dev.id, 0) else { return false }
            m[dev.uid] = Saved(mode: .volume, volume: keep)
        } else { return false }
        save(m)
        return true
    }

    @discardableResult
    public func unmute() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let dev = currentInput() else { return false }
        var m = load()
        let s = m[dev.uid]
        var ok = true
        if s?.mode == .volume { ok = port.setMicVolume(dev.id, s?.volume ?? 0.75) }
        else if port.micMute(dev.id) != nil { ok = port.setMicMute(dev.id, false) }
        else { ok = false }
        if ok { m[dev.uid] = nil; save(m) }
        return ok
    }

    /// 切换：返回切换后的状态（nil = 做不到）
    public func toggle() -> Bool? {
        if isMuted() { return unmute() ? false : nil }
        return mute() ? true : nil
    }
}

// MARK: 访达设置（藏桌面、显示隐藏文件）：可还原

/// 两个访达设置。切到「开」前先把原值读出来存好，再切一次恢复原值（原来没设过就删掉这一项，回到系统默认）
public enum FinderToggle: String, CaseIterable, Sendable {
    case hideDesktop, hiddenFiles
    static let domain = "com.apple.finder"
    var key: String { self == .hideDesktop ? "CreateDesktop" : "AppleShowAllFiles" }
    /// 「开」（藏起桌面图标 / 显示隐藏文件）对应写进去的布尔值
    var activeValue: Bool { self == .hiddenFiles }
    public var toggleKind: SystemToggleKind { self == .hideDesktop ? .hideDesktop : .hiddenFiles }
}

public final class FinderToggler: @unchecked Sendable {
    private let port: SystemPort
    private let defaults: UserDefaults
    public init(port: SystemPort, defaults: UserDefaults = .standard) { self.port = port; self.defaults = defaults }

    private func originalKey(_ t: FinderToggle) -> String { "system.finder.original." + t.key }
    /// 存的原值：不存在 = 还没动过；"<absent>" = 原来没设过
    public func savedOriginal(_ t: FinderToggle) -> String? { defaults.string(forKey: originalKey(t)) }
    static let absent = "<absent>"

    static func parse(_ raw: String?) -> Bool? {
        switch raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "1", "true", "yes": return true
        case "0", "false", "no": return false
        default: return nil
        }
    }

    /// 现在是不是「开」着（桌面图标藏着 / 隐藏文件显示着）。没设过按系统默认：桌面图标显示、隐藏文件不显示
    public func isActive(_ t: FinderToggle) -> Bool {
        let cur = Self.parse(port.readDefault(domain: FinderToggle.domain, key: t.key))
        switch t {
        case .hideDesktop: return cur == false
        case .hiddenFiles: return cur == true
        }
    }

    /// 切换一次并重启访达（访达会闪一下）。返回切换后是不是「开」
    @discardableResult
    public func toggle(_ t: FinderToggle) -> Bool {
        if isActive(t) {
            let saved = savedOriginal(t)
            switch saved.flatMap({ $0 == Self.absent ? nil : Self.parse($0) }) {
            case .some(let v) where v != t.activeValue: port.writeBool(domain: FinderToggle.domain, key: t.key, v)
            default: port.deleteDefault(domain: FinderToggle.domain, key: t.key)         // 原来没设过，或原值本身就是「开」：回到系统默认
            }
            // view-guard-ok: 还原后清掉记下的原值，由 toggle() 调用
            defaults.removeObject(forKey: originalKey(t))
            port.restartFinder()
            return false
        }
        let raw = port.readDefault(domain: FinderToggle.domain, key: t.key)
        // view-guard-ok: 切到「开」前先记下原值，由 toggle() 调用
        defaults.set(raw.map { Self.parse($0).map { $0 ? "1" : "0" } ?? $0 } ?? Self.absent, forKey: originalKey(t))
        port.writeBool(domain: FinderToggle.domain, key: t.key, t.activeValue)
        port.restartFinder()
        return true
    }
}

// MARK: 测速

public enum SpeedTestParser {
    /// 解析 `networkQuality -c` 的 JSON：`dl_throughput` / `ul_throughput` 单位是比特每秒
    public static func parse(_ data: Data, at: Date) -> SpeedResult? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        func num(_ k: String) -> Double? { (obj[k] as? NSNumber)?.doubleValue }
        let dl = num("dl_throughput"), ul = num("ul_throughput")
        guard dl != nil || ul != nil else { return nil }
        return SpeedResult(downMbps: (dl ?? 0) / 1_000_000, upMbps: (ul ?? 0) / 1_000_000, at: at)
    }

    /// 速率文字：1000 以上写 Gbps，其余按量级保留位数
    public static func mbps(_ v: Double) -> String {
        if v >= 1000 { return String(format: "%.1f Gbps", v / 1000) }
        if v >= 100 { return String(format: "%.0f Mbps", v) }
        return String(format: "%.1f Mbps", v)
    }
    public static func line(_ r: SpeedResult) -> String { "↓ \(mbps(r.downMbps))  ↑ \(mbps(r.upMbps))" }
}

/// 测速状态：只在用户点时跑，一次一个，60 秒超时
@MainActor
public final class SpeedTestRunner: ObservableObject {
    public enum State: Equatable, Sendable {
        case idle
        case running(since: Date)
        case done(SpeedResult)
        case failed(since: Date)
    }
    public static let shared = SpeedTestRunner()
    public static let timeout: TimeInterval = 60
    @Published public private(set) var state: State = .idle
    public private(set) var runCount = 0
    private let now: () -> Date
    public init(now: @escaping () -> Date = Date.init) { self.now = now }

    public var isRunning: Bool { if case .running = state { return true }; return false }
    public var lastResult: SpeedResult? { if case .done(let r) = state { return r }; return nil }
    public var runningSince: Date? { if case .running(let t) = state { return t }; return nil }

    /// 开始一次测速。已经在跑就什么都不做（返回 false）
    @discardableResult
    public func start(port: SystemPort, onFinish: @escaping @MainActor (SpeedResult?) -> Void = { _ in }) -> Bool {
        guard !isRunning else { return false }
        runCount += 1
        state = .running(since: now())
        port.runNetworkQuality(timeout: Self.timeout) { [weak self] data in
            Task { @MainActor in
                guard let self else { return }
                let t = self.now()
                if let data, let r = SpeedTestParser.parse(data, at: t) { self.state = .done(r); onFinish(r) }
                else { self.state = .failed(since: t); onFinish(nil) }
            }
        }
        return true
    }

    /// 给面板 / 菜单行的文字（进度 / 结果 / 失败）
    public func text(at t: Date) -> String? {
        switch state {
        case .idle: return nil
        case .running(let since): return L("测速中… %lld 秒", Int(max(0, t.timeIntervalSince(since))))
        case .done(let r): return SpeedTestParser.line(r)
        case .failed: return L("测速没有完成，过会再试")
        }
    }
}
