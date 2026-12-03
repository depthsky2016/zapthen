import Foundation

// 0.37.0（卡 37）：会前提醒和倒数日当天这两种规则。都是用户设定类（用户自己定的时间或条件）：开会、专注时只出安静通知，不出柔光 / 遮罩；
// 属于各自的小工具（下一场会、倒数日），不依赖「健康提醒」是否加载。

extension ReminderKind {
    public static let meeting = ReminderKind(id: "meeting")
    public static let countdown = ReminderKind(id: "countdown")
}

extension ReminderNotice.Category {
    public static let meeting = ReminderNotice.Category(rawValue: "zapthen.meeting")
    public static let meetingJoin = ReminderNotice.Category(rawValue: "zapthen.meeting.join")
    public static let countdown = ReminderNotice.Category(rawValue: "zapthen.countdown")
}

enum MeetingNudgeRule {
    static let ok = ReminderKindSpec.Button(id: "ok", title: { L("知道了") }, result: .done)
    static let join = ReminderKindSpec.Button(id: "join", title: { L("入会") }, result: .done, commandID: "meeting.join")

    static let spec = ReminderKindSpec(
        kind: .meeting, priority: 8, symbol: "video", title: { L("会前提醒") }, timing: .beforeEvent, disturb: .userSet,
        category: .meeting, buttons: [ok],
        defaults: ReminderRule(kind: .meeting, enabled: true, intervalMinutes: 5, restMinutes: 0, goal: 0, dailyLimit: 60),
        notice: { d in (d.text.isEmpty ? L("马上开会") : d.text, L("%lld 分钟后开始", d.minutes)) },
        plugin: .nextMeeting, intervalRange: 1...30,
        noticeCategory: { $0.flag ? .meetingJoin : .meeting },
        extraCategories: [(.meetingJoin, [join, ok])])
}

enum CountdownDayRule {
    static let spec = ReminderKindSpec(
        kind: .countdown, priority: 7, symbol: "calendar.badge.clock", title: { L("倒数日") }, timing: .countdownDay, disturb: .userSet,
        category: .countdown, buttons: [MeetingNudgeRule.ok],
        defaults: ReminderRule(kind: .countdown, enabled: true, intervalMinutes: 60, restMinutes: 0, goal: 0, dailyLimit: 10),
        notice: { d in (L("今天是%@", d.text), L("倒数日")) },
        plugin: .countdown)
}
