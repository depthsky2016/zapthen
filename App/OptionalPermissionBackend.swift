import AppKit
import UserNotifications
import EventKit
import CoreBluetooth
import Intents
import NextStepKit

// 0.35.0（卡 35）底座 B7：可选授权的系统端。全 App 唯一向系统请求「通知 / 日历读取 / 蓝牙 / 自动化 / 专注状态」这五项授权的地方。
// 状态读取只读、不弹窗；请求只在 `OptionalPermissions.use` 判定「第一次用到」时才会走到这里。本版没有功能会用到日历 / 蓝牙 / 自动化，只有通知和（用户打开「专注时安静」时的）专注会真的请求。

final class OptionalPermissionBackend: AuthBackend {
    func fetchStatus(_ kind: OptionalAuthKind, _ done: @escaping (AuthState) -> Void) {
        switch kind {
        case .notifications:
            UNUserNotificationCenter.current().getNotificationSettings { s in
                switch s.authorizationStatus {
                case .authorized, .provisional, .ephemeral: done(.granted)
                case .denied: done(.denied)
                default: done(.notDetermined)
                }
            }
        case .calendarRead:
            switch EKEventStore.authorizationStatus(for: .event) {
            case .fullAccess: done(.granted)
            case .denied, .restricted, .writeOnly: done(.denied)      // 只写不够读：当作没给读取
            default: done(.notDetermined)
            }
        case .bluetooth:
            switch CBManager.authorization {
            case .allowedAlways: done(.granted)
            case .denied, .restricted: done(.denied)
            default: done(.notDetermined)
            }
        case .automation:
            done(Self.automationStatus(ask: false))
        case .files:
            // 0.44.0：文稿 / 下载 / 桌面没有「只读状态」的接口，碰一下就可能弹窗；所以没请求过就不碰，请求过之后系统已有决定，再碰不会弹
            let asked = UserDefaults.standard.stringArray(forKey: "optionalAuth.askedKinds")?.contains(OptionalAuthKind.files.rawValue) == true
            guard asked else { done(.notDetermined); return }
            done(Self.filesStatus())
        case .focus:
            switch INFocusStatusCenter.default.authorizationStatus {
            case .authorized: done(.granted)
            case .denied, .restricted: done(.denied)
            default: done(.notDetermined)
            }
        }
    }

    func request(_ kind: OptionalAuthKind, _ done: @escaping (AuthState) -> Void) {
        switch kind {
        case .notifications:
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { ok, _ in done(ok ? .granted : .denied) }
        case .calendarRead:
            Task { done((try? await EKEventStore().requestFullAccessToEvents()) == true ? .granted : .denied) }
        case .bluetooth:
            // 蓝牙授权是创建中心管理器时系统弹的（0.40.0 起「连蓝牙设备」第一次用到才走到这里）；只创建不扫描，状态一出来就收掉
            BluetoothAuthRequest.run(done)
        case .automation:
            done(Self.automationStatus(ask: true))
        case .files:
            // 依次碰文稿、下载、桌面（各弹一次系统窗；阻塞到用户回应，所以放后台线程）
            DispatchQueue.global(qos: .userInitiated).async {
                let s = Self.filesStatus()
                DispatchQueue.main.async { done(s) }
            }
        case .focus:
            INFocusStatusCenter.default.requestAuthorization { s in done(s == .authorized ? .granted : .denied) }
        }
    }

    /// 文稿 / 下载 / 桌面：至少一个能打开就算给了（用户可能只允许了其中几个）；`opendir` 只开不读，不遍历
    private static func filesStatus() -> AuthState {
        let home = NSHomeDirectory()
        var ok = false
        for d in ["Documents", "Downloads", "Desktop"] {
            if let h = opendir(home + "/" + d) { closedir(h); ok = true }
        }
        return ok ? .granted : .denied
    }

    /// 自动化（控制「系统事件」）：AEDeterminePermissionToAutomateTarget
    private static func automationStatus(ask: Bool) -> AuthState {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.systemevents")
        guard let desc = target.aeDesc else { return .unsupported }
        let wildcard = FourCharCode(0x2A2A2A2A)
        let r = AEDeterminePermissionToAutomateTarget(desc, AEEventClass(wildcard), AEEventID(wildcard), ask)
        switch r {
        case noErr: return .granted
        case OSStatus(errAEEventNotPermitted): return .denied
        default: return .notDetermined      // -1744 需询问 / -600 目标没在运行
        }
    }
}


/// 向系统申请蓝牙授权：创建一个中心管理器（系统在这时弹授权窗），状态不再是「未决定」就回调并释放；不扫描、不连任何设备
final class BluetoothAuthRequest: NSObject, CBCentralManagerDelegate {
    private var manager: CBCentralManager?
    private var finish: ((AuthState) -> Void)?
    private static var current: BluetoothAuthRequest?

    static func run(_ done: @escaping (AuthState) -> Void) {
        let r = BluetoothAuthRequest()
        r.finish = done
        current = r
        DispatchQueue.main.async {
            r.manager = CBCentralManager(delegate: r, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
            // 兜底：60 秒内用户没回应就按「未决定」收掉，不让回调悬着
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) { r.complete(.notDetermined) }
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch CBManager.authorization {
        case .allowedAlways: complete(.granted)
        case .denied, .restricted: complete(.denied)
        default: break
        }
    }

    private func complete(_ s: AuthState) {
        guard let f = finish else { return }
        finish = nil; manager = nil
        if BluetoothAuthRequest.current === self { BluetoothAuthRequest.current = nil }
        f(s)
    }
}
