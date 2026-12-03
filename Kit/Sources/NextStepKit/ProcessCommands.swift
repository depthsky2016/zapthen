import Foundation

// 卡 17：关掉卡住的程序。随手面板里打「关闭 微信」「退出 xx」「强制退出 xx」「kill xx」「端口 3000」。
// 本文件只放纯逻辑：命令解析、哪些程序能列出来、lsof 输出解析。真正结束进程在 App 层（回车后行内二次确认才执行）。

public enum KillCommand: Equatable, Sendable {
    case quitApp(name: String, force: Bool)
    case port(Int)
}

public enum ProcessCommandParser {
    /// 前缀（长的在前）。force = 强制
    static let appPrefixes: [(String, Bool)] = [
        ("强制退出", true), ("强制关闭", true), ("强制结束", true), ("强退", true), ("force quit", true), ("force-quit", true), ("kill", true),
        ("关闭", false), ("退出", false), ("结束", false), ("quit", false), ("close", false),
    ]
    static let portPrefixes = ["结束端口", "关闭端口", "释放端口", "端口", "port", "kill port"]

    public static func parse(_ query: String) -> KillCommand? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, q.count <= 60 else { return nil }
        let lower = q.lowercased()
        for p in portPrefixes where lower.hasPrefix(p) {
            let rest = lower.dropFirst(p.count).trimmingCharacters(in: CharacterSet(charactersIn: " :：#"))
            if let n = port(rest) { return .port(n) }
        }
        for (p, force) in appPrefixes where lower.hasPrefix(p) {
            // 英文前缀后面必须隔一个空格（免得「closer」「killer」被认成命令）
            if p.first?.isASCII == true, !q.dropFirst(p.count).hasPrefix(" ") { continue }
            let rest = q.dropFirst(p.count).trimmingCharacters(in: .whitespaces)
            guard !rest.isEmpty else { return nil }
            // 「kill 3000」「kill :3000」按端口算
            if p == "kill", let n = port(rest.trimmingCharacters(in: CharacterSet(charactersIn: ":："))) { return .port(n) }
            return .quitApp(name: rest, force: force)
        }
        return nil
    }

    static func port(_ s: String) -> Int? {
        guard !s.isEmpty, s.count <= 5, s.allSatisfy({ $0 >= "0" && $0 <= "9" }), let n = Int(s), (1...65535).contains(n) else { return nil }
        return n
    }
}

/// 一个正在运行的 App（App 层从 NSWorkspace 读好传进来）
public struct RunningAppRef: Equatable, Sendable {
    public var pid: Int32
    public var bundleID: String?
    public var name: String
    /// 能在 Dock 里出现的普通 App
    public var isRegular: Bool
    /// 其它名字（文件名、英文名），搜索时一起匹配
    public var otherNames: [String]
    public init(pid: Int32, bundleID: String?, name: String, isRegular: Bool = true, otherNames: [String] = []) {
        self.pid = pid; self.bundleID = bundleID; self.name = name; self.isRegular = isRegular; self.otherNames = otherNames
    }
    public var names: [String] { [name] + otherNames }
}

public enum ProcessPolicy {
    /// 系统自己的进程：结束了会掉线或黑屏，不列
    static let protectedBundles: Set<String> = [
        "com.apple.finder", "com.apple.dock", "com.apple.loginwindow", "com.apple.systemuiserver", "com.apple.WindowManager",
        "com.apple.controlcenter", "com.apple.notificationcenterui", "com.apple.Spotlight", "com.apple.universalaccessd",
        "com.apple.coreservices.uiagent", "com.apple.CoreLocationAgent", "com.apple.talagent",
    ]
    static let protectedCommands: Set<String> = [
        "launchd", "kernel_task", "WindowServer", "loginwindow", "Dock", "Finder", "SystemUIServer", "mDNSResponder", "configd",
        "coreaudiod", "bluetoothd", "opendirectoryd", "securityd", "trustd", "cfprefsd", "distnoted", "UserEventAgent", "launchservicesd",
    ]

    /// 面板里能列出来的 App：普通 App、不是系统自己的、不是 Zapthen 自己
    public static func isListable(_ app: RunningAppRef, ownBundleID: String?, ownPID: Int32) -> Bool {
        guard app.isRegular, app.pid > 1, app.pid != ownPID else { return false }
        if let id = app.bundleID {
            if id == ownBundleID || protectedBundles.contains(id) { return false }
        }
        return true
    }

    public static func isKillable(_ p: PortProcess, uid: UInt32, ownPID: Int32) -> Bool {
        p.pid > 1 && p.pid != ownPID && p.uid == uid && !protectedCommands.contains(p.command)
    }
}

/// `lsof -nP -iTCP:<port> -sTCP:LISTEN -F pcu` 里解析出的一个进程
public struct PortProcess: Equatable, Sendable {
    public var pid: Int32
    public var command: String
    public var uid: UInt32
    public init(pid: Int32, command: String, uid: UInt32) { self.pid = pid; self.command = command; self.uid = uid }
}

public enum LsofParser {
    /// `-F` 输出：每个进程一组，`p<pid>`、`c<命令>`、`u<uid>`（同一进程只记一次）
    public static func parse(_ output: String) -> [PortProcess] {
        var result: [PortProcess] = []
        var pid: Int32?, cmd: String?, uid: UInt32?
        func flush() {
            if let pid, let cmd, let uid, !result.contains(where: { $0.pid == pid }) { result.append(PortProcess(pid: pid, command: cmd, uid: uid)) }
            pid = nil; cmd = nil; uid = nil
        }
        for line in output.split(whereSeparator: \.isNewline) {
            guard let tag = line.first else { continue }
            let value = String(line.dropFirst())
            switch tag {
            case "p": flush(); pid = Int32(value)
            case "c": cmd = value
            case "u": uid = UInt32(value)
            default: break
            }
        }
        flush()
        return result
    }
}
