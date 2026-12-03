import EventKit
import NextStepKit

enum CalendarError: LocalizedError {
    case denied, noCalendar
    var errorDescription: String? {
        switch self {
        case .denied: L("没有「日历」权限：系统设置 → 隐私与安全性 → 日历 → 打开 Zapthen")
        case .noCalendar: L("找不到默认的日历")
        }
    }
}

/// 写进系统日历（EventKit，只写权限）。没装 Fantastical 时「加日程」走这里；识别出的时间设为开始时间，默认一小时。
enum CalendarCreator {
    static func add(_ draft: CalendarDraft) async throws {
        let store = EKEventStore()
        guard try await store.requestWriteOnlyAccessToEvents() else { throw CalendarError.denied }
        guard let cal = store.defaultCalendarForNewEvents else { throw CalendarError.noCalendar }
        let event = EKEvent(eventStore: store)
        event.calendar = cal
        event.title = draft.title
        event.notes = draft.notes
        event.isAllDay = draft.allDay
        event.startDate = draft.start
        event.endDate = draft.end
        if let u = draft.url, let url = URL(string: u) { event.url = url }
        try store.save(event, span: .thisEvent, commit: true)
    }
}
