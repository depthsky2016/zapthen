import AppKit
import CoreAudio
import IOKit.pwr_mgt
import Darwin
import ApplicationServices
import Intents
import NextStepKit

// 0.35.0（卡 35）：系统信号的真读取器（接进 `SystemSignalBus.readers`）。每个都只读状态、不要权限（前台全屏用已有的辅助功能授权，没有就判否；
// 专注用可选授权，没给就判否）。昂贵的读取只在提醒 tick（15 秒）里读一次，由总线缓存。

enum SystemSignalReaders {
    static func make() -> SignalReaders {
        var r = SignalReaders()
        r.ownPID = getpid()
        // 0.40.0：麦克风被 Zapthen 静音着也算「正在通话」：有的会议软件静音时会放开麦克风，不补这一条健康提醒会在会中弹出来
        r.micInUse = { micInUse() || MicMutedFlag.shared.value }
        r.mirrored = { anyMirrored() }
        r.frontFullscreen = { frontIsFullscreen() }
        r.assertions = { powerAssertions() }
        r.frontBundleID = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
        r.focusOn = { focusOn() }
        // 0.37.0：日历有会时安静——读日程缓存（每分钟刷新一次），不在这里碰 EventKit
        r.calendarBusy = { MainActor.assumeIsolated { CalendarAgendaService.shared.busy() } }
        return r
    }

    /// 默认输入设备的 kAudioDevicePropertyDeviceIsRunningSomewhere（任何 App 在录音都算，包括语音输入）
    private static func micInUse() -> Bool {
        var dev = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev) == noErr, dev != 0 else { return false }
        var running: UInt32 = 0
        var rsize = UInt32(MemoryLayout<UInt32>.size)
        var raddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(dev, &raddr, 0, nil, &rsize, &running) == noErr else { return false }
        return running != 0
    }

    /// 投屏 / 镜像：只覆盖镜像，不覆盖「扩展屏 + 投演示」（后者靠显示器休眠断言和全屏近似）
    private static func anyMirrored() -> Bool {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var n: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &n) == .success else { return false }
        return ids.prefix(Int(n)).contains { CGDisplayIsInMirrorSet($0) != 0 }
    }

    /// 前台 App 的聚焦窗口是不是全屏（AXFullScreen）。没有辅助功能授权就判否；前台是 Zapthen 自己也判否
    private static func frontIsFullscreen() -> Bool {
        guard AXIsProcessTrusted(), let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != getpid() else { return false }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var win: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &win) == .success, let win else { return false }
        var fs: CFTypeRef?
        guard AXUIElementCopyAttributeValue(win as! AXUIElement, "AXFullScreen" as CFString, &fs) == .success else { return false }
        return (fs as? Bool) == true
    }

    /// 全部电源断言（按类型过滤、排除自家、2 小时阈值，由 Kit 的 `PowerAssertionFilter` 做）
    static func powerAssertionsForSelfTest() -> [PowerHold] { powerAssertions() }
    private static func powerAssertions() -> [PowerHold] {
        var dict: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&dict) == kIOReturnSuccess, let byPID = dict?.takeRetainedValue() as? [Int: [[String: Any]]] else { return [] }
        var out: [PowerHold] = []
        for (pid, list) in byPID {
            let owner = AssertionOwner.resolve(pid: pid_t(pid))
            for a in list {
                let type = (a["AssertType"] as? String) ?? (a["AssertionTrueType"] as? String) ?? ""
                out.append(PowerHold(pid: Int32(pid), bundleID: owner.bundleID, type: type, name: (a["AssertName"] as? String) ?? "",
                                     appName: owner.name, startedAt: a["AssertStartWhen"] as? Date))
            }
        }
        return out
    }

    /// 专注：没授权就判否
    private static func focusOn() -> Bool {
        guard INFocusStatusCenter.default.authorizationStatus == .authorized else { return false }
        return INFocusStatusCenter.default.focusStatus.isFocused == true
    }
}

/// 0.52.0：断言持有进程 → 所属 App 的 bundle id 和名字。
/// 先问 `NSRunningApplication`；取不到（Helper、LoginItems、守护进程这类没有 App 身份的子进程）就用 `proc_pidpath` 拿可执行文件路径，
/// 向外找最外层的 `.app` 读它的 Info.plist，子进程都归到外层 App。结果按 App 路径缓存（读 Info.plist 是磁盘操作，tick 里每 15 秒都会走到这里）。
enum AssertionOwner {
    struct Owner { var bundleID: String?; var name: String? }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var byApp: [String: Owner] = [:]

    static func resolve(pid: pid_t) -> Owner {
        if let app = NSRunningApplication(processIdentifier: pid), let id = app.bundleIdentifier {
            return Owner(bundleID: id, name: app.localizedName)
        }
        guard let exec = executablePath(pid: pid) else { return Owner(bundleID: nil, name: nil) }
        guard let appPath = AppOwnerPath.outerApp(ofExecutable: exec) else {
            // 不在任何 App 里（命令行工具、系统守护进程）：只有名字，没有 bundle id，无法加进忽略名单
            return Owner(bundleID: nil, name: (exec as NSString).lastPathComponent)
        }
        lock.lock(); defer { lock.unlock() }
        if let hit = byApp[appPath] { return hit }
        let bundle = Bundle(path: appPath)
        let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? ((appPath as NSString).lastPathComponent as NSString).deletingPathExtension
        let owner = Owner(bundleID: bundle?.bundleIdentifier, name: name)
        byApp[appPath] = owner
        return owner
    }

    static func executablePath(pid: pid_t) -> String? {
        var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let n = proc_pidpath(pid, &buf, UInt32(buf.count))
        return n > 0 ? String(cString: buf) : nil
    }
}
