import Foundation

// 0.40.0（卡 40）系统读数：网速 / CPU / 内存。
// 采样只在两种情况下发生：①随手面板或菜单栏下拉可见；②「菜单栏读数」选中了其中一项。其余时间调度订阅 `isActive == false`，不排计划、零采样。
// 采样走统一调度（订阅 `system.sample`），端口 `SystemMetersPort` 在 App 层（getifaddrs / host_statistics），单测注入假的。

public enum MeterKind: String, CaseIterable, Sendable { case net, cpu, memory }

public enum MeterFormat {
    /// 字节每秒：<1 KB 写 B/s，其余 KB / MB / GB（1024 进制，和活动监视器一致）
    public static func rate(_ bytesPerSecond: Double) -> String {
        let v = max(0, bytesPerSecond)
        if v < 1024 { return String(format: "%.0f B/s", v) }
        if v < 1024 * 1024 { let k = v / 1024; return k >= 100 ? String(format: "%.0f KB/s", k) : String(format: "%.1f KB/s", k) }
        if v < 1024 * 1024 * 1024 { return String(format: "%.1f MB/s", v / 1024 / 1024) }
        return String(format: "%.2f GB/s", v / 1024 / 1024 / 1024)
    }
    /// 菜单栏旁的紧凑写法：「1.2M」「85K」「0」
    public static func compact(_ bytesPerSecond: Double) -> String {
        let v = max(0, bytesPerSecond)
        if v < 1024 { return "0" }
        if v < 1024 * 1024 { return String(format: "%.0fK", v / 1024) }
        if v < 1024 * 1024 * 1024 { return String(format: "%.1fM", v / 1024 / 1024) }
        return String(format: "%.1fG", v / 1024 / 1024 / 1024)
    }
    public static func gigabytes(_ bytes: UInt64) -> String { String(format: "%.1f", Double(bytes) / 1_073_741_824) }
}

/// 网卡过滤：只算物理网卡（en 开头），不重复算 VPN / 代理的隧道（utun）、回环（lo）、AirDrop（awdl / llw）、网桥…
public enum NetInterfacePolicy {
    public static func counts(_ name: String) -> Bool { name.hasPrefix("en") }
}

@MainActor
public final class SystemMeterHub: ObservableObject {
    public static let shared = SystemMeterHub()
    public static let tickID = "system.sample"
    /// 两次采样隔太久（睡眠、没人看）就不算速率，免得把一小时的流量平均成一个数
    static let maxGap: TimeInterval = 10

    public var port: SystemMetersPort?
    /// 采样总次数（单测断言「不可见时零采样」）
    public private(set) var sampleCount = 0
    public private(set) var netSpeed: (down: Double, up: Double)?
    public private(set) var cpu: Double?
    public private(set) var memory: MemoryInfo?
    private var lastNet: (c: NetCounters, at: Date)?
    private var lastCPU: (t: CPUTicks, at: Date)?
    public init() {}

    /// 清掉上一次的基线（重新开始看的时候，第一次采样只做基线）
    public func resetBaseline() { lastNet = nil; lastCPU = nil; netSpeed = nil; cpu = nil }

    /// 采一次。`kinds` 是这一刻要的几项
    public func sample(now: Date, kinds: Set<MeterKind>) {
        guard let port, !kinds.isEmpty else { return }
        sampleCount += 1
        if kinds.contains(.net), let c = port.netCounters() {
            if let last = lastNet, c.rx >= last.c.rx, c.tx >= last.c.tx {
                let dt = now.timeIntervalSince(last.at)
                if dt > 0, dt <= Self.maxGap { netSpeed = (Double(c.rx - last.c.rx) / dt, Double(c.tx - last.c.tx) / dt) } else { netSpeed = nil }
            } else { netSpeed = nil }
            lastNet = (c, now)
        }
        if kinds.contains(.cpu), let t = port.cpuTicks() {
            if let last = lastCPU, now.timeIntervalSince(last.at) <= Self.maxGap, t.total > last.t.total, t.busy >= last.t.busy {
                cpu = min(1, Double(t.busy - last.t.busy) / Double(t.total - last.t.total))
            } else { cpu = nil }
            lastCPU = (t, now)
        }
        if kinds.contains(.memory) { memory = port.memory() }
    }

    // MARK: 读数

    public func netReadout(now: Date) -> Readout {
        let v = netSpeed.map { "↓ \(MeterFormat.rate($0.down))  ↑ \(MeterFormat.rate($0.up))" } ?? "…"
        let bar = netSpeed.map { "↓\(MeterFormat.compact($0.down)) ↑\(MeterFormat.compact($0.up))" } ?? "↓… ↑…"
        return Readout(id: "net", title: L("网速"), value: v, updatedAt: now, staleAfter: 15, source: .systemReadout, bar: bar)
    }
    public func cpuReadout(now: Date) -> Readout {
        let p = cpu.map { Int(($0 * 100).rounded()) }
        let v = p.map { L("CPU %lld%%", $0) } ?? "CPU …"
        return Readout(id: "cpu", title: L("处理器"), value: v, tone: (p ?? 0) >= 90 ? .warning : .neutral, updatedAt: now, staleAfter: 15, source: .systemReadout, bar: v)
    }
    public func memoryReadout(now: Date) -> Readout {
        guard let m = memory else { return Readout(id: "memory", title: L("内存"), value: L("内存") + " …", updatedAt: now, staleAfter: 15, source: .systemReadout, bar: L("内存") + " …") }
        let p = Int((m.fraction * 100).rounded())
        return Readout(id: "memory", title: L("内存"), value: L("内存 %@ / %@ GB", MeterFormat.gigabytes(m.usedBytes), MeterFormat.gigabytes(m.totalBytes)),
                       tone: p >= 90 ? .warning : .neutral, updatedAt: now, staleAfter: 15, source: .systemReadout, bar: L("内存 %lld%%", p))
    }
}
