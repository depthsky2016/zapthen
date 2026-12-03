import Foundation
import AppKit

// 0.34.0（卡 34）底座 B3：状态读数。
// 以前同一份状态（健康进度、计时剩余、防休眠剩余）要在首页行、搜索结果行、菜单行、菜单栏图标旁各拼一次字符串。现在由各模块提供一个 `Readout`，
// 同一份读数喂四处：菜单行 `menuText`、面板首页「今天」一行 `todaySegment`、搜索结果行 `searchTitle`、菜单栏图标旁 `barText`。
// 另有：「今天」一行（最多 3 段，按优先级拼）和主图标圆点（只有一个，按优先级取最高一项）。

public struct Readout: Equatable, Identifiable, Sendable {
    /// 颜色语义（不是颜色本身，由界面按深浅色取）
    public enum Tone: String, Sendable { case neutral, positive, negative, warning, muted }
    public enum Trend: String, Sendable { case flat, up, down }
    /// 在「今天」一行里占哪一段（nil = 不进「今天」一行）。数字小的优先
    public enum TodaySlot: Int, Comparable, Sendable {
        case nextMeeting = 0, health = 1, countdown = 2
        /// 0.40.0：今天的日子 / 节气（一年只有约 40 天出现）、时间进度（今年已过 83%）。排在倒数日之后；「最多 3 段」的规则不变
        case dayName = 3, timeProgress = 4
        public static func < (a: TodaySlot, b: TodaySlot) -> Bool { a.rawValue < b.rawValue }
    }

    public let id: String
    public var title: String
    public var value: String
    /// 状态标记（比如暂停原因）：菜单行在值前面带上它，首页、搜索、菜单栏旁不带
    public var badge: String?
    public var tone: Tone
    public var trend: Trend
    public var updatedAt: Date
    /// 多久没更新算过期；nil = 不会过期
    public var staleAfter: TimeInterval?
    public var source: ToolPlugin?
    public var today: TodaySlot?
    /// 0.40.0：菜单栏读数用的短写法（菜单栏位置紧，「今年已过 83%」写成「今年 83%」）；nil = 直接用 value
    public var bar: String?
    /// 0.42.0：搜索框占位符用的写法（内容槽，如「serendipity　n. 意外发现美好事物的运气」）；nil = 直接用 value
    public var placeholder: String?

    public init(id: String, title: String, value: String, badge: String? = nil, tone: Tone = .neutral, trend: Trend = .flat, updatedAt: Date,
                staleAfter: TimeInterval? = nil, source: ToolPlugin? = nil, today: TodaySlot? = nil, bar: String? = nil, placeholder: String? = nil) {
        self.id = id; self.title = title; self.value = value; self.badge = badge; self.tone = tone; self.trend = trend
        self.updatedAt = updatedAt; self.staleAfter = staleAfter; self.source = source; self.today = today; self.bar = bar; self.placeholder = placeholder
    }

    public func isStale(at now: Date) -> Bool { staleAfter.map { now.timeIntervalSince(updatedAt) > $0 } ?? false }

    // MARK: 四处投影

    /// 菜单行：「标记 · 值」；没有值时只写标记；都没有写标题
    public var menuText: String {
        switch (badge, value.isEmpty) {
        case (let b?, false): return b + " · " + value
        case (let b?, true): return b
        case (nil, false): return value
        case (nil, true): return title
        }
    }
    /// 首页「今天」一行里的一段（没有内容不出）
    public var todaySegment: String? { value.isEmpty ? nil : value }
    /// 搜索结果行的标题
    public var searchTitle: String { value }
    /// 菜单栏图标旁的读数（调用方自己决定前面要不要空格）
    public var barText: String { bar ?? value }
    /// 0.42.0：搜索框空输入时的占位符：一行（换行折成空格，连续空白压成一个，全角空格保留作分隔）
    public var placeholderText: String {
        let raw = placeholder ?? value
        return raw.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}

// MARK: 提供者

/// 读数提供者：由模块登记，按插件有没有加载决定出不出
public struct ReadoutProvider {
    public let id: String
    public let plugin: ToolPlugin?
    public let make: @MainActor (Date) -> [Readout]
    public init(id: String, plugin: ToolPlugin? = nil, make: @escaping @MainActor (Date) -> [Readout]) { self.id = id; self.plugin = plugin; self.make = make }
}

@MainActor
public final class ReadoutCenter {
    public static let shared = ReadoutCenter()
    private var providers: [ReadoutProvider] = []
    private let plugins: () -> Set<ToolPlugin>
    public init(plugins: @escaping () -> Set<ToolPlugin> = { ToolPluginStore().enabled }) { self.plugins = plugins }

    public func register(_ p: ReadoutProvider) {
        providers.removeAll { $0.id == p.id }
        providers.append(p)
    }
    public func unregister(_ id: String) { providers.removeAll { $0.id == id } }

    /// 此刻全部读数（插件没加载的提供者不被调用）
    public func readouts(now: Date) -> [Readout] {
        let loaded = plugins()
        return providers.filter { $0.plugin.map(loaded.contains) ?? true }.flatMap { $0.make(now) }
    }
}

// MARK: 读数提供者（健康、计时器、防休眠，原先各自拼字符串的三处）

public enum ReadoutProviders {
    /// 健康进度：值就是 `HealthText.line`（首页行 / 搜索行 / 菜单行共用的那句）；暂停原因放在 badge 里。一条都没开 → nil
    public static func health(_ h: HealthSnapshot, paused: Bool, now: Date, calendar: Calendar) -> Readout? {
        h.anyEnabled ? healthReadout(h, paused: paused, now: now, calendar: calendar) : nil
    }

    /// 不管开没开都给出读数（面板里打「今天喝水」时用）
    public static func healthReadout(_ h: HealthSnapshot, paused: Bool, now: Date, calendar: Calendar) -> Readout {
        let badge: String? = (!paused ? HealthText.reason(h) : nil)
        return Readout(id: "health", title: L("健康提醒"), value: HealthText.line(h, paused: paused, now: now, calendar: calendar), badge: badge,
                       tone: paused || h.pausedReason != nil ? .muted : .neutral, updatedAt: now, source: .health, today: .health)
    }

    /// 计时器读数：倒计时 / 秒表 / 番茄钟的时钟字样；暂停加 ⏸；时间到写「时间到」
    public static func timerText(_ s: TimerSession, now: Date) -> String {
        s.isStopwatch ? TimerFormat.clock(Int(s.elapsed(at: now))) : TimerFormat.clock(s.remaining(at: now) ?? 0)
    }

    public static func timer(_ s: TimerSession, now: Date, finished: Bool) -> Readout {
        let value = finished ? L("时间到") : timerText(s, now: now) + (s.isPaused ? " ⏸" : "")
        return Readout(id: "timer", title: L("计时器"), value: value, tone: s.isPaused ? .muted : (finished ? .warning : .neutral), updatedAt: now, source: .timer)
    }

    /// 防休眠剩余：「1:59:30」/「∞」；没开 → nil
    public static func keepAwakeText(_ state: KeepAwakeEngine.State?, now: Date) -> String? {
        guard let s = state else { return nil }
        guard let until = s.until else { return "∞" }
        let left = max(0, Int(until.timeIntervalSince(now).rounded(.up)))
        return left >= 3600 ? String(format: "%d:%02d:%02d", left / 3600, left % 3600 / 60, left % 60) : String(format: "%d:%02d", left / 60, left % 60)
    }

    public static func keepAwake(_ state: KeepAwakeEngine.State?, now: Date) -> Readout? {
        keepAwakeText(state, now: now).map { Readout(id: "keepAwake", title: L("防休眠"), value: $0, updatedAt: now, source: .keepAwake) }
    }
}

// MARK: 「今天」一行

public enum TodayLine {
    /// 最多 3 段
    public static let maxSegments = 3
    /// 段与段之间。留一段宽空白（两个全角空格），不画任何符号：每一段里面（下一场会的「10:30 · 标题」、健康的「今天 3 / 8 杯 · 下一次 14:20」）已经用了「 · 」，
    /// 段界靠间距而不是竖线分出来（0.42.0：原来的「 | 」像开发者界面）
    public static let separator = "\u{2003}\u{2003}"
    /// 「今天」一行左边的图标：中性的日历（原来借用健康的水滴，三段共用一个水滴）
    public static let symbol = "calendar"

    /// 把读数里属于「今天」的几段按优先级（下一场会 → 健康进度 → 倒数日）拼起来；没有任何一段 → nil。
    /// `showHomeLine` 是「首页显示『今天』」开关（设置键沿用 0.31 的「首页显示健康进度」，不改名）。
    /// paused / hasWater 是健康那一段的动作语义（Enter 记一杯 / 暂停 / 恢复），随这一行带给首页
    public static func make(_ readouts: [Readout], paused: Bool, hasWater: Bool, showHomeLine: Bool) -> HealthHomeLine? {
        guard showHomeLine else { return nil }
        let segs = readouts.compactMap { r -> (Readout.TodaySlot, String)? in
            guard let slot = r.today, let t = r.todaySegment else { return nil }
            return (slot, t)
        }.sorted { $0.0 < $1.0 }.prefix(maxSegments).map(\.1)
        guard !segs.isEmpty else { return nil }
        return HealthHomeLine(text: segs.joined(separator: separator), paused: paused, hasWater: hasWater)
    }
}

// MARK: 主图标圆点

public struct StatusDot: Equatable, Sendable {
    public enum Kind: Int, Comparable, Sendable {
        /// 麦克风已静音（红点，0.40 起有）
        case micMuted = 0
        /// 到点未处理的提醒
        case reminderDue = 1
        public static func < (a: Kind, b: Kind) -> Bool { a.rawValue < b.rawValue }
    }
    public let kind: Kind
    public var isRed: Bool { kind == .micMuted }
}

/// 主图标圆点：只有一个，按优先级取最高一项。不新增菜单栏图标
@MainActor
public final class StatusDotCenter {
    public static let shared = StatusDotCenter()
    private var sources: [StatusDot.Kind: @MainActor () -> Bool] = [:]
    public init() {}
    public func register(_ kind: StatusDot.Kind, isActive: @escaping @MainActor () -> Bool) { sources[kind] = isActive }
    public func unregister(_ kind: StatusDot.Kind) { sources[kind] = nil }
    public func top() -> StatusDot? {
        for kind in sources.keys.sorted() where sources[kind]?() == true { return StatusDot(kind: kind) }
        return nil
    }
}

public enum StatusDotIcon {
    /// 没有圆点：原图（模板图）原样返回；有圆点：右上角叠一个小圆点，非模板图
    @MainActor
    public static func image(_ base: NSImage?, dot: StatusDot?) -> NSImage? {
        guard let base, let dot else { return base }
        let size = base.size
        let out = NSImage(size: size, flipped: false) { rect in
            base.draw(in: rect)
            // 0.40.0：模板图画成非模板图后颜色会丢（深色菜单栏上黑字不可见）：按画的当下的外观，用 labelColor 给图形重新上色，再叠圆点
            NSColor.labelColor.setFill()
            rect.fill(using: .sourceAtop)
            let d: CGFloat = max(5, size.height * 0.3)
            (dot.isRed ? NSColor.systemRed : NSColor.systemOrange).setFill()
            NSBezierPath(ovalIn: CGRect(x: rect.maxX - d, y: rect.maxY - d, width: d, height: d)).fill()
            return true
        }
        out.isTemplate = false
        out.accessibilityDescription = base.accessibilityDescription
        return out
    }
}
