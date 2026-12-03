import Foundation

// 0.31.0（卡 31）：面板里健康提醒与「提醒」列表的整句口令（匹配数据，不是界面文案；界面文案走 L()）。
// 只认整句，免得「喝水」「提醒」这类词在别处误触。

enum HealthCommands {
    static let cup: Set<String> = ["喝水", "记一杯", "喝了", "喝了一杯", "喝了杯水", "drink", "drink water", "log water"]
    static let todayWater: Set<String> = ["今天喝水", "今天喝了几杯", "喝水记录", "喝水统计", "water today", "today water"]
    static let pause: Set<String> = ["暂停提醒", "暂停提醒1小时", "暂停提醒 1 小时", "暂停提醒一小时", "pause reminders", "pause reminders 1 hour"]
    static let resume: Set<String> = ["恢复提醒", "继续提醒", "resume reminders"]
    static let laterList: Set<String> = ["提醒", "提醒列表", "稍后提醒", "我的提醒", "待提醒", "reminders", "reminder"]
}
