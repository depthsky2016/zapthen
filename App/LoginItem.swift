import ServiceManagement
import NextStepKit

/// 开机自启（SMAppService，主 App 自己注册，用户在系统设置 → 登录项里能看到、能关）
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    @discardableResult
    static func set(_ on: Bool) -> Bool {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return true
        } catch {
            Log.error("app", "开机自启设置失败 \(error)")
            return false
        }
    }
}
