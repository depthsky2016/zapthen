import AppKit
import UserNotifications
import NextStepKit

// 0.35.0（卡 35）底座 B6：通知出口。全 App 唯一调用系统通知 `UNUserNotificationCenter.add` 的地方。
// 所有通知先经过 Kit 的 `NotificationGate`（打扰策略：出 / 改成安静通知 / 不出），再由这里交给系统。
// 安静通知 = 不带声音 + 系统的「被动」级别（只进通知中心，不亮屏、不弹横幅）。
// `foundation_guard.sh`：别的文件里出现 `UNUserNotificationCenter.current().add` / `.add(UNNotificationRequest` 直接失败。

@MainActor
enum NotificationOutlet {
    static func install() {
        NotificationGate.shared.poster = { post($0) }
    }

    private static func post(_ n: OutgoingNotification) {
        let content = UNMutableNotificationContent()
        content.title = n.title
        content.body = n.body
        content.sound = (n.sound && !n.quiet) ? .default : nil            // 默认不出声；安静通知一律不出声
        if n.quiet { content.interruptionLevel = .passive }
        if let c = n.categoryID { content.categoryIdentifier = c }
        content.userInfo = n.userInfo
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: n.id, content: content, trigger: nil)) { error in
            if let error { Log.error("reminder", "通知没发出去 \(error.localizedDescription)") }
        }
        Log.info("reminder", "发出一条通知 类别=\(n.categoryID ?? "-") 打扰类别=\(n.disturb.rawValue) 形式=\(n.quiet ? "安静" : "常规")")
    }
}
