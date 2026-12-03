import Foundation

// 0.37.0（卡 37）：下班 / 午休这两种固定钟点的规则。到点提醒一次，可以只在工作日（跟随法定节假日与调休：周五对，调休上班的周六也对，法定假日不提醒）。
// 默认关；文案只陈述事实，不说教。通知形式（柔光和遮罩留给护眼和久坐）。

extension ReminderKind {
    public static let offwork = ReminderKind(id: "offwork")
    public static let lunch = ReminderKind(id: "lunch")
}

extension ReminderNotice.Category {
    public static let offwork = ReminderNotice.Category(rawValue: "zapthen.offwork")
    public static let lunch = ReminderNotice.Category(rawValue: "zapthen.lunch")
}

enum OffworkRule {
    static let offwork = ReminderKindSpec(
        kind: .offwork, priority: 5, symbol: "moon.stars", title: { L("下班") }, timing: .clock, disturb: .ambient,
        category: .offwork,
        buttons: ReminderKindSpec.standardButtons { L("知道了") },
        mergedDoneButton: .init(id: "offworkDone", title: { L("知道了") }, result: .done),
        mergedLine: { L("到下班时间了") },
        defaults: ReminderRule(kind: .offwork, enabled: false, intervalMinutes: 60, restMinutes: 0, goal: 0, dailyLimit: 3, forms: [.notify], clockMinute: 18 * 60, workdaysOnly: true),
        notice: { _ in (L("到下班时间了"), L("今天先到这里。")) })

    static let lunch = ReminderKindSpec(
        kind: .lunch, priority: 4, symbol: "fork.knife", title: { L("午休") }, timing: .clock, disturb: .ambient,
        category: .lunch,
        buttons: ReminderKindSpec.standardButtons { L("知道了") },
        mergedDoneButton: .init(id: "lunchDone", title: { L("知道了") }, result: .done),
        mergedLine: { L("到午休时间了") },
        defaults: ReminderRule(kind: .lunch, enabled: false, intervalMinutes: 60, restMinutes: 0, goal: 0, dailyLimit: 3, forms: [.notify], clockMinute: 12 * 60, workdaysOnly: true),
        notice: { _ in (L("到午休时间了"), L("该吃饭了。")) })
}
