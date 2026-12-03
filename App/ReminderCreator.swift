import EventKit
import NextStepKit

enum ReminderError: LocalizedError {
    case denied, noList
    var errorDescription: String? {
        switch self {
        case .denied: L("没有「提醒事项」权限：系统设置 → 隐私与安全性 → 提醒事项 → 打开 Zapthen")
        case .noList: L("找不到默认的提醒事项列表")
        }
    }
}

/// 写进系统「提醒事项」（EventKit）。识别出的时间写成截止时间；带具体时间的再加一个到点提醒。
enum ReminderCreator {
    static func add(_ draft: ReminderDraft) async throws {
        let store = EKEventStore()
        guard try await store.requestFullAccessToReminders() else { throw ReminderError.denied }
        guard let list = store.defaultCalendarForNewReminders() else { throw ReminderError.noList }
        let reminder = EKReminder(eventStore: store)
        reminder.calendar = list
        reminder.title = draft.title
        reminder.notes = draft.notes
        if let u = draft.url, let url = URL(string: u) { reminder.url = url }          // 出处网址进「URL」字段
        if let due = draft.due {
            reminder.dueDateComponents = due
            if due.hour != nil, let date = (due.calendar ?? Calendar.current).date(from: due) {
                reminder.addAlarm(EKAlarm(absoluteDate: date))
            }
        }
        try store.save(reminder, commit: true)
    }
}
