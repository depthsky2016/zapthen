import Foundation

// 0.31.0（卡 31）：健康提醒的用户可见短句：面板首页一行、菜单栏下拉里一节、面板「今天喝水」共用同一处，不在各处各写一份。
// 语气：只说数字，不责备，没达标不标红。

public enum HealthText {
    public static func hm(_ date: Date, calendar: Calendar) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: Localizer.effectiveLanguage); f.calendar = calendar; f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate("HHmm")
        return f.string(from: date)
    }

    /// 「今天 3 / 8 杯」
    public static func progress(_ h: HealthSnapshot) -> String { L("今天 %1$lld / %2$lld 杯", h.cups, h.goal) }

    /// 「下一次 14:20」；今天之后的写「明天 08:30」
    public static func next(_ h: HealthSnapshot, now: Date, calendar: Calendar) -> String? {
        guard let t = h.nextDue else { return nil }
        return L("下一次 %@", LaterReminderParser.whenText(t, now: now, calendar: calendar))
    }

    /// 首页那一行 / 「今天喝水」：「今天 3 / 8 杯 · 下一次 14:20」，满了写「今天喝够了」，暂停写「提醒已暂停到 15:10」
    public static func line(_ h: HealthSnapshot, paused: Bool, now: Date, calendar: Calendar) -> String {
        var parts: [String] = []
        if h.waterEnabled || h.cups > 0 {
            parts.append(h.waterFull ? L("今天喝够了") : progress(h))
        } else if h.sitEnabled {
            parts.append(L("今天休息 %lld 次", h.sitRests))
        }
        if paused {
            parts.append(h.resumeAt.map { L("提醒已暂停到 %@", hm($0, calendar: calendar)) } ?? L("提醒已暂停"))
        } else if let n = next(h, now: now, calendar: calendar) {
            parts.append(n)
        }
        return parts.joined(separator: " · ")
    }

    /// 为什么暂停（菜单里「已暂停：…」）：文字在信号目录里，每种信号自己声明
    public static func reason(_ r: PauseReason) -> String { SignalCatalog.label(r) }

    /// 0.52.0：带上持有者的暂停原因。「在看视频或演示」且知道是哪个 App 在阻止屏幕休眠时写明（本机真实 App 名，只在界面显示，不进遥测）
    public static func reason(_ h: HealthSnapshot) -> String? {
        guard let r = h.pausedReason else { return nil }
        if r == .displayAssertion, let name = h.pauseHolderName, !name.isEmpty { return L("已暂停：%@ 在阻止屏幕休眠", name) }
        return reason(r)
    }
}

/// 面板首页那一行（EntryInputs 带进来；没加载健康提醒、没开任何一条、首页行关掉时为 nil）
public struct HealthHomeLine: Equatable, Sendable {
    public var text: String
    public var paused: Bool
    /// 喝水那条开着（Enter 记一杯）；只开了久坐时 Enter 是暂停 / 恢复
    public var hasWater: Bool
    /// 0.37.0：「今天」一行里有没有健康那一段（没加载健康提醒、只有下一场会或倒数日时为 false）
    public var hasHealth = true
    /// 0.37.0：下一场会有入会链接（首页这一行可以展开「入会」）
    public var canJoin = false
    /// 0.37.0：没有别的动作可做时，回车执行的命令（打开对应的设置）
    public var fallbackCommand: String?
    /// 0.45.0：这一行左边的图标按内容取（喝水 drop.fill、久坐 figure.walk、护眼 eye），不再用日历
    public var glyph = "drop.fill"
    public init(text: String, paused: Bool, hasWater: Bool) { self.text = text; self.paused = paused; self.hasWater = hasWater }

    public static func make(_ h: HealthSnapshot, paused: Bool, showHomeLine: Bool, now: Date, calendar: Calendar) -> HealthHomeLine? {
        // 0.34.0：「今天」一行由读数拼出（本版只有健康一段，文字与 0.31 一字不差）
        guard let r = ReadoutProviders.health(h, paused: paused, now: now, calendar: calendar) else { return nil }
        var line = TodayLine.make([r], paused: paused, hasWater: h.waterEnabled, showHomeLine: showHomeLine)
        line?.glyph = HealthGlyph.symbol(h)
        return line
    }
}

/// 健康那一行的图标：只开一种提醒就用那一种；多种时用下一次要提醒的那一种
public enum HealthGlyph {
    public static func symbol(for kindID: String?) -> String {
        switch kindID {
        case "water": "drop.fill"
        case "sit": "figure.walk"
        case "eye": "eye"
        default: "heart.fill"
        }
    }

    public static func symbol(_ h: HealthSnapshot) -> String {
        let on = Set(h.kinds.filter { $0.value.enabled && $0.value.isHealth }.map(\.key)).union(h.waterEnabled ? ["water"] : []).union(h.sitEnabled ? ["sit"] : [])
        if on.count == 1, let only = on.first { return symbol(for: only) }
        if let next = h.nextKind?.id, on.contains(next) { return symbol(for: next) }
        return symbol(for: on.sorted().first)
    }
}
