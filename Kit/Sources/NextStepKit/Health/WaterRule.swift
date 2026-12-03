import Foundation

// 0.35.0：喝水这一种规则的全部声明（计时方式、通知、按钮、打卡）。引擎、设置、通知都从注册表读它，不再认「喝水」两个字。
// 使用电脑期间固定间隔提醒，不补发、不堆积；满目标当天停提；点「喝了」记一杯。

enum WaterRule {
    static let spec = ReminderKindSpec(
        kind: .water, priority: 1, symbol: "drop", title: { L("喝水") }, timing: .interval, disturb: .ambient,
        category: .water,
        buttons: ReminderKindSpec.standardButtons { L("喝了") },
        mergedDoneButton: .init(id: "drank", title: { L("喝了") }, result: .done),
        mergedLine: { L("喝杯水") },
        defaults: ReminderRule(kind: .water, enabled: false, intervalMinutes: 60, restMinutes: 0, goal: 8, dailyLimit: 12),
        usesGoal: true, hasSettingsGroup: true,
        settingsText: SettingsText(enableTitle: { L("喝水提醒") }, enableDetail: { L("使用电脑期间，隔一段时间提醒一次") }, intervalLabel: { L("每隔") },
                                   shortcut: (ShortcutID.healthCup, { L("记一杯水快捷键") }, .healthCup)),
        isComplete: { rule, done in done >= rule.goal },
        notice: { d in (L("喝杯水"), L("今天 %1$lld / %2$lld 杯", d.done, d.goal)) })
}
