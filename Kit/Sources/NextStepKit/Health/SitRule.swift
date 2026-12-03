import Foundation

// 0.35.0：久坐这一种规则的全部声明。连续使用满一段时间提醒站起来；离开够久清零并记一次自然休息。
// 与喝水同时到点时合成一条：「站起来走走，顺便喝杯水」，久坐在前。

enum SitRule {
    static let spec = ReminderKindSpec(
        kind: .sit, priority: 3, symbol: "figure.stand", title: { L("久坐") }, timing: .activeStreak, disturb: .ambient,
        category: .sit,
        buttons: ReminderKindSpec.standardButtons { L("我起来了") },
        mergedDoneButton: .init(id: "done", title: { L("我起来了") }, result: .done),
        mergedLine: { L("站起来走一走") },
        defaults: ReminderRule(kind: .sit, enabled: false, intervalMinutes: 45, restMinutes: 5, goal: 0, dailyLimit: 10, forms: [.notify, .glow]),
        usesRest: true, hasSettingsGroup: true,
        settingsText: SettingsText(enableTitle: { L("久坐提醒") }, enableDetail: { L("连续用电脑一段时间，提醒站起来走走") }, intervalLabel: { L("连续用满") },
                                   shortcut: (ShortcutID.healthPause, { L("暂停提醒快捷键") }, .healthPause)),
        notice: { d in (L("已连续用电脑 %lld 分钟", d.minutes), L("站起来走一走")) })

    /// 久坐 + 喝水同时到点：一条通知，四个按钮（我起来了 / 喝了 / 10 分钟后 / 今天不提醒）
    static let mergeWithWater = ReminderMergeSpec(kinds: ["sit", "water"], category: .merged, body: { L("站起来走走，顺便喝杯水") })
}
