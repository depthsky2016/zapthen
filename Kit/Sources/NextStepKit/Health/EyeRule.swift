import Foundation

// 0.37.0（卡 37）：护眼这一种规则的全部声明。连续使用满一段时间，盯屏够久了，让眼角察觉就行：屏幕四边亮一圈柔光 + 角落一张「看远处」的小卡，手上的事不被打断。
// 计时沿用久坐的「连续使用」：空闲够久清零。形式在设置里可选：通知 / 柔光 / 遮罩（可多选）；默认只有柔光。默认关。
// 同时到点的合并顺序是 久坐 > 护眼 > 喝水（优先级 3 / 2 / 1）。

extension ReminderKind {
    public static let eye = ReminderKind(id: "eye")
}

extension ReminderNotice.Category {
    public static let eye = ReminderNotice.Category(rawValue: "zapthen.eye")
}

enum EyeRule {
    static let spec = ReminderKindSpec(
        kind: .eye, priority: 2, symbol: "eye", title: { L("护眼") }, timing: .activeStreak, disturb: .ambient,
        category: .eye,
        buttons: ReminderKindSpec.standardButtons { L("看了") },
        mergedDoneButton: .init(id: "eyeDone", title: { L("看了") }, result: .done),
        mergedLine: { L("看看远处") },
        defaults: ReminderRule(kind: .eye, enabled: false, intervalMinutes: 20, restMinutes: 2, goal: 0, dailyLimit: 24, forms: [.glow], breakSeconds: 20),
        usesRest: true, hasSettingsGroup: true,
        settingsText: SettingsText(enableTitle: { L("护眼提醒") }, enableDetail: { L("盯屏一段时间，屏幕边上亮一圈，提醒看看远处") }, intervalLabel: { L("连续用满") }),
        notice: { d in (L("看看远处"), L("看远处 %lld 秒", d.minutes)) },
        countsNaturalRest: false, formChoices: [.notify, .glow, .scrim], usesBreakSeconds: true)
}
