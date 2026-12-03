import Foundation
import os

/// 诊断日志：一律走 os.Logger（subsystem = Bundle ID）并标 `.public`，
/// 真机测完用 `/usr/bin/log show --last 1h --predicate 'subsystem == "dev.local.zapthen"' --info` 直接能读。
/// （0.10.0 build 22 真机事故：NSLog 没有 subsystem、内容在 `log show` 里一律是 <private>，按住 / 导入出了问题却「零日志」。）
/// 🔴 只许写事件、原因、App、长度、有无，**绝不写选中的文字、剪贴板内容、标题、网址、密钥**。
public enum Log {
    public static func info(_ category: String, _ message: String) {
        Logger(subsystem: AppIdentity.bundleID, category: category).log("\(message, privacy: .public)")
        LogTail.shared.add(category, message, error: false)
    }

    public static func error(_ category: String, _ message: String) {
        Logger(subsystem: AppIdentity.bundleID, category: category).error("\(message, privacy: .public)")
        LogTail.shared.add(category, message, error: true)
    }
}

/// 0.60.0：个别类别的最近几百行留一份在内存里，设置页能一键复制出来（另一台 Mac 上出的问题，系统日志取不到、几小时就被回收）。
/// 只留在内存，退出即无；内容和系统日志是同一份，受同一条隐私规矩约束
public final class LogTail: @unchecked Sendable {
    public static let shared = LogTail()
    /// 留哪些类别
    static let kept: Set<String> = ["menubar"]
    static let limit = 400
    private let lock = NSLock()
    private var lines: [String: [String]] = [:]
    private let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MM-dd HH:mm:ss.SSS"
        return f
    }()

    func add(_ category: String, _ message: String, error: Bool, at now: Date = Date()) {
        guard Self.kept.contains(category) else { return }
        lock.lock(); defer { lock.unlock() }
        var list = lines[category] ?? []
        list.append("\(stamp.string(from: now)) \(error ? "E" : "·") \(message)")
        if list.count > Self.limit { list.removeFirst(list.count - Self.limit) }
        lines[category] = list
    }

    public func recent(_ category: String) -> [String] {
        lock.lock(); defer { lock.unlock() }
        return lines[category] ?? []
    }
}
