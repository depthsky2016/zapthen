import EventKit
import NextStepKit

// 0.37.0（卡 37）：把系统日历接成 `AgendaSource`。只读：不写、不改、不存、不上传；标题只留在内存里给本机显示。
// 这里不请求授权——授权只走 `OptionalPermissions.use(.calendarRead)`（App/OptionalPermissionBackend.swift）；没有完整读取权限时返回空。

struct EventKitAgendaSource: AgendaSource {
    func events(from: Date, to: Date) -> [AgendaEvent] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        let store = EKEventStore()
        let predicate = store.predicateForEvents(withStart: from, end: to, calendars: nil)
        return store.events(matching: predicate).map { e in
            let others = (e.attendees ?? []).contains { !$0.isCurrentUser }
            let me = (e.attendees ?? []).first { $0.isCurrentUser }
            return AgendaEvent(id: e.eventIdentifier ?? UUID().uuidString, title: e.title ?? "", start: e.startDate, end: e.endDate, isAllDay: e.isAllDay,
                               hasOtherAttendees: others, linkSources: [e.location ?? "", e.notes ?? "", e.url?.absoluteString ?? ""],
                               declined: me?.participantStatus == .declined, cancelled: e.status == .canceled, attendeeCount: (e.attendees ?? []).count)
        }
    }
}
