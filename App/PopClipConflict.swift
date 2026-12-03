import AppKit

/// PopClip 和 Zapthen 小条同时开会出现两条小条。这里只检测并在菜单栏提示一行，不替 作者 退出或改 PopClip 的配置。
enum PopClipConflict {
    static let bundleID = "com.pilotmoon.popclip"

    static var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }
}
