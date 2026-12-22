import Foundation
import Darwin

// 卡 60（启动与按需加载架构 5.6）：启动、叫出面板、打开小工具窗口的时延分档，和启动时间线。
// 本机日志写精确毫秒（开发机诊断用）；遥测只发分档，属性全部是枚举 / 分档，不含任何内容（白名单见 `TelemetryEvent.allowedKeys`）。

public enum LatencyBucket {
    /// 启动（拉起 → 面板快捷键可用 / 主线程第一次连续空闲）
    public static func launch(ms: Int) -> String {
        switch ms {
        case ..<250: "<250"
        case ..<500: "250-499"
        case ..<1000: "500-999"
        case ..<2000: "1000-1999"
        case ..<4000: "2000-3999"
        default: "4000+"
        }
    }

    /// 叫出面板 / 打开小工具窗口
    public static func panel(ms: Int) -> String {
        switch ms {
        case ..<100: "<100"
        case ..<150: "100-149"
        case ..<250: "150-249"
        case ..<400: "250-399"
        case ..<700: "400-699"
        default: "700+"
        }
    }

    /// 内存（MB）
    public static func memory(mb: Int) -> String {
        switch mb {
        case ..<50: "<50"
        case ..<100: "50-99"
        case ..<200: "100-199"
        case ..<400: "200-399"
        default: "400+"
        }
    }
}

/// 启动时间线上的阶段（固定枚举：遥测 `slowest` 只会是这几个名字之一）
public enum LaunchStep: String, CaseIterable, Sendable {
    case prep                       // 更新器、遥测、旧数据迁移…打开数据库之前
    case store                      // 打开数据库 + 条目回填
    case controller                 // AppController / 选中监听建对象
    case toolsData = "tools_data"   // App 索引、模块装配、命令执行闭包、菜单分节
    case statusItem = "status_item" // 菜单栏图标
    case shortcuts                  // 保留键清理 + 面板 / 其余快捷键登记
    case other
}

public enum LaunchPhase: String, Sendable { case ready, settled }

/// 叫出面板三段里最慢的那段：读选区（含回到主线程）/ 组装首页 / 上屏
public enum PanelStage: String, Sendable { case read, build, render }

public enum MemoryUptime: String, CaseIterable, Sendable {
    case h1 = "1h", h6 = "6h", h24 = "24h"
    public var seconds: TimeInterval { switch self { case .h1: 3600; case .h6: 6 * 3600; case .h24: 24 * 3600 } }
}

public enum PanelTiming {
    /// 三段里最慢的；并列取靠前的（read > build > render）
    public static func slowest(read: TimeInterval, build: TimeInterval, render: TimeInterval) -> PanelStage {
        if read >= build && read >= render { return .read }
        return build >= render ? .build : .render
    }
}

/// 启动时间线：从 `applicationDidFinishLaunching` 入口开始，每个阶段结束时打一个点，得到「我们自己的代码」占了多久、哪一步最慢。
/// 纯值类型，时间由调用方传入，单测用假时钟。
public struct LaunchTimeline: Sendable {
    public let begin: Date
    public private(set) var last: Date
    public private(set) var steps: [(step: LaunchStep, ms: Int)] = []

    public init(begin: Date) { self.begin = begin; self.last = begin }

    public mutating func mark(_ step: LaunchStep, at now: Date) {
        steps.append((step, Int((now.timeIntervalSince(last) * 1000).rounded())))
        last = now
    }

    /// AppKit 就绪（入口）→ readyAt，我们自己的代码占的毫秒数
    public func ownCodeMs(readyAt: Date) -> Int { Int((readyAt.timeIntervalSince(begin) * 1000).rounded()) }

    /// 耗时最长的阶段。0.59 修口径：同步段全不足 1 ms 时记 `other`，并列时取靠后的那个。
    /// 原来用 `max { $0.ms < $1.ms }`，全 0 或并列时永远保留第一个打点 prep，
    /// 于是日报里 17/18 条 `slowest=prep` 只是假象，不是真的慢在 prep。
    public var slowest: LaunchStep {
        var best: (step: LaunchStep, ms: Int)?
        for s in steps where s.ms > 0 {
            if best == nil || s.ms >= best!.ms { best = s }
        }
        return best?.step ?? .other
    }

    public var summary: String { steps.map { "\($0.step.rawValue)=\($0.ms)ms" }.joined(separator: " ") }
}

public enum ProcessClock {
    /// 本进程被拉起的时刻（内核的 `p_starttime`，不用外部工具）；读不到返回 nil
    public static func startTime() -> Date? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let t = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: TimeInterval(t.tv_sec) + TimeInterval(t.tv_usec) / 1_000_000)
    }

    /// 2026-12-22：本进程到此刻累计用了多少 CPU（纳秒）、执行了多少条指令、多少个时钟周期、从磁盘读回多少页、其中多少 CPU 时间在性能核上。
    /// 两次相减就知道一段活儿是「CPU 跑得慢」（指令数一样、周期一样、时间长 = 被放在能效核 / 降频），「多干了活」（指令数多），
    /// 还是「在等」（CPU 时间远小于墙钟 = 等磁盘读页、等别的进程）。只是本进程的计数器，不含任何内容
    public struct Usage: Sendable {
        public var cpuNanos: UInt64 = 0, pCoreNanos: UInt64 = 0, instructions: UInt64 = 0, cycles: UInt64 = 0, pageins: UInt64 = 0
        public func since(_ a: Usage) -> Usage {
            Usage(cpuNanos: cpuNanos &- a.cpuNanos, pCoreNanos: pCoreNanos &- a.pCoreNanos, instructions: instructions &- a.instructions, cycles: cycles &- a.cycles, pageins: pageins &- a.pageins)
        }
        /// 「CPU=12ms 性能核=90% 指令=38M 周期=21M 读页=0」
        public var summary: String {
            let cpuMs = Double(cpuNanos) / 1e6
            let share = cpuNanos > 0 ? Int((Double(pCoreNanos) / Double(cpuNanos) * 100).rounded()) : 0
            return "CPU=\(Int(cpuMs.rounded()))ms 性能核=\(share)% 指令=\(instructions / 1_000_000)M 周期=\(cycles / 1_000_000)M 读页=\(pageins)"
        }
    }
    public static func usage() -> Usage? {
        var info = rusage_info_v6()
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0) }
        }
        guard kr == 0 else { return nil }
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        func ns(_ t: UInt64) -> UInt64 { tb.denom == 0 ? t : t &* UInt64(tb.numer) / UInt64(tb.denom) }
        return Usage(cpuNanos: ns(info.ri_user_time &+ info.ri_system_time), pCoreNanos: ns(info.ri_user_ptime &+ info.ri_system_ptime),
                     instructions: info.ri_instructions, cycles: info.ri_cycles, pageins: info.ri_pageins)
    }

    /// 2026-12-22：系统此刻有没有把本进程「压着跑」（App Nap：没有可见窗口的后台 App 会被降 CPU 优先级、定时器被推迟）。
    /// 返回「压着/降CPU/推迟定时器」三个 0 或非 0 的数，读不到返回 "?"。只读自己这个进程的调度状态，不含任何内容；写进面板耗时那行日志，用来判断慢是不是被压出来的
    public static func suppression() -> String {
        var buf = [integer_t](repeating: 0, count: 16)
        var count = mach_msg_type_number_t(16)
        var getDefault: boolean_t = 0
        let kr = buf.withUnsafeMutableBufferPointer { p in
            task_policy_get(mach_task_self_, task_policy_flavor_t(3) /* TASK_SUPPRESSION_POLICY */, p.baseAddress, &count, &getDefault)
        }
        guard kr == KERN_SUCCESS else { return "?" }
        return "\(buf[0])/\(buf[1])/\(buf[2])"
    }

    /// 进程的物理内存占用（MB），和活动监视器「内存」列同一口径（`phys_footprint`）；读不到返回 nil
    public static func footprintMB() -> Int? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        guard kr == KERN_SUCCESS else { return nil }
        return Int(info.phys_footprint / 1_048_576)
    }
}

/// 内存遥测的排期：运行满 1 / 6 / 24 小时各记一条，每档只记一次
public struct MemoryFootprintSchedule: Sendable {
    public private(set) var sent: Set<MemoryUptime> = []
    public init() {}

    /// 到点了就返回该记的那一档（一次最多一档，最晚的优先：睡了一夜醒来只记 6h 或 24h，不补发更早的）
    public mutating func due(uptime: TimeInterval) -> MemoryUptime? {
        guard let tier = MemoryUptime.allCases.last(where: { uptime >= $0.seconds && !sent.contains($0) }) else { return nil }
        for t in MemoryUptime.allCases where t.seconds <= tier.seconds { sent.insert(t) }
        return tier
    }
}
