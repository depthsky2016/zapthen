import Foundation

// 0.40.0（卡 40）可选「菜单栏读数」（设计第七节第 1 条）。默认关；打开后菜单栏多一个读数项，内容是用户从读数里选的一个。
// 计时器、防休眠正在跑时，它们的读数合进这一项，原来各自的菜单栏图标不再单独出现；关掉这个功能就恢复原样。
// 合并规则和显示长度上限是纯函数 `BarComposer`，单测锁住（含 8 种界面语言下最长文案不超限）。

public enum ReadoutKindNames {
    /// 遥测 `readout_shown{kind}` 的取值域
    public static let telemetry: Set<String> = ["net", "cpu", "memory", "world_clock", "progress", "day_name", "bar"]
}

/// 菜单栏读数里能选的内容
public struct BarCandidate: Equatable, Identifiable, Sendable {
    public let id: String
    public let plugin: ToolPlugin
    public let title: () -> String
    public static func == (a: BarCandidate, b: BarCandidate) -> Bool { a.id == b.id }

    /// 候选清单：系统读数、时间读数，加上别的插件已有的价格、倒数日、下一场会。只列已加载插件的
    public static func all(loaded: Set<ToolPlugin>) -> [BarCandidate] {
        let list: [BarCandidate] = [
            .init(id: "net", plugin: .systemReadout, title: { L("网速") }),
            .init(id: "cpu", plugin: .systemReadout, title: { L("处理器") }),
            .init(id: "memory", plugin: .systemReadout, title: { L("内存") }),
            .init(id: "worldclock", plugin: .systemReadout, title: { L("世界时钟") }),
            .init(id: "progress.year", plugin: .timeProgress, title: { L("年进度") }),
            .init(id: "progress.month", plugin: .timeProgress, title: { L("月进度") }),
            .init(id: "progress.week", plugin: .timeProgress, title: { L("周进度") }),
            .init(id: "progress.life", plugin: .timeProgress, title: { L("人生进度") }),
            .init(id: "quote", plugin: .quotes, title: { L("自选价格（第一个）") }),
            .init(id: "countdown", plugin: .countdown, title: { L("倒数日") }),
            .init(id: "meeting", plugin: .nextMeeting, title: { L("下一场会") }),
        ]
        // 0.53.0：有读数的在线工具包（候选 id = 读数 id = pack.<包 id>）
        let packs = loaded.contains(.packs) ? PackBarCandidates.all.map { c in BarCandidate(id: c.id, plugin: .packs, title: { c.title }) } : []
        return list.filter { loaded.contains($0.plugin) } + packs
    }

    /// 候选对应的读数 id 前缀（价格读数的 id 是 `quote.<代码>`，取第一个）
    public func pick(from readouts: [Readout]) -> Readout? {
        switch id {
        case "quote": return readouts.first { $0.id.hasPrefix("quote.") }
        case "net", "cpu", "memory", "countdown", "meeting": return readouts.first { $0.id == id }
        case "worldclock": return readouts.first { $0.id == "worldclock" }
        default: return readouts.first { $0.id == id }
        }
    }

    /// 这一项要不要让系统读数采样
    public var meter: MeterKind? {
        switch id { case "net": .net; case "cpu": .cpu; case "memory": .memory; default: nil }
    }
}

public struct BarLayout: Equatable, Sendable {
    public var text: String
    public var symbol: String
    /// 计时器的读数已合进来：它自己的菜单栏图标不再出现
    public var mergesTimer: Bool
    public var mergesKeepAwake: Bool
}

public enum BarComposer {
    /// 整个读数项最多占多少列（中日韩宽字符算 2 列）。刘海屏上菜单栏位置紧，超了先丢选中的读数，再截断
    public static let maxColumns = 24
    /// 选中的那一项自己最多占多少列
    public static let maxSelectedColumns = 12

    public static func columns(_ s: String) -> Int {
        s.unicodeScalars.reduce(0) { $0 + ($1.value >= 0x1100 && ($1.value <= 0x115F || ($1.value >= 0x2E80 && $1.value <= 0xA4CF) || ($1.value >= 0xAC00 && $1.value <= 0xD7A3) || ($1.value >= 0xF900 && $1.value <= 0xFAFF) || ($1.value >= 0xFE30 && $1.value <= 0xFE6F) || ($1.value >= 0xFF00 && $1.value <= 0xFF60) || ($1.value >= 0xFFE0 && $1.value <= 0xFFE6)) ? 2 : 1) }
    }

    /// 按列数截断，超出的用「…」代替
    public static func clip(_ s: String, columns limit: Int) -> String {
        guard columns(s) > limit else { return s }
        var out = "", used = 0
        for ch in s {
            let w = columns(String(ch))
            if used + w > limit - 1 { break }
            out.append(ch); used += w
        }
        return out + "…"
    }

    /// 合并规则：
    /// 1. 没打开 → nil，计时器和防休眠保持各自的图标；
    /// 2. 打开 → 图标跟着第一段（计时器 > 防休眠 > 选中的读数自己的图标），文字依次放计时器、防休眠、选中的那一项，用「 · 」隔开；
    ///    防休眠排在计时器后面时带一个小杯子标记，免得分不清是哪一个；
    /// 3. 选中的那一项先按 `maxSelectedColumns` 截断；总长超过 `maxColumns` 就先丢选中的，再不行把整行截断。
    public static func layout(enabled: Bool, timer: String?, keepAwake: String?, selected: String?, selectedSymbol: String = "gauge.with.dots.needle.33percent") -> BarLayout? {
        guard enabled else { return nil }
        var parts: [String] = []
        if let timer { parts.append(timer) }
        if let keepAwake { parts.append(timer == nil ? keepAwake : keepAwakeTag + keepAwake) }
        let tail = selected.map { clip($0, columns: maxSelectedColumns) }
        let sep = " · "
        var text = (parts + (tail.map { [$0] } ?? [])).joined(separator: sep)
        if columns(text) > maxColumns { text = parts.joined(separator: sep) }
        if text.isEmpty { text = tail ?? "" }
        text = clip(text, columns: maxColumns)
        let symbol = timer != nil ? "timer" : (keepAwake != nil ? "cup.and.saucer.fill" : selectedSymbol)
        return BarLayout(text: text, symbol: symbol, mergesTimer: timer != nil, mergesKeepAwake: keepAwake != nil)
    }

    /// 防休眠接在计时器后面时的小标记
    public static let keepAwakeTag = "☕︎ "
}
