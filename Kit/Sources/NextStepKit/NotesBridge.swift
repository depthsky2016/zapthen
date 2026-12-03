import Foundation
import AppKit
import ApplicationServices

// MARK: 在固定的一条线程上跑 AppleScript

/// NSAppleScript 不保证线程安全：所有脚本都排到同一条常驻线程上串行执行，不碰主线程（脚本可能等好几秒），
/// 也不在线程池里乱跳。
final class AppleScriptThread: @unchecked Sendable {
    static let shared = AppleScriptThread()
    private let cond = NSCondition()
    private var jobs: [@Sendable () -> Void] = []
    private var thread: Thread?

    func run<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { cont in
            enqueue { cont.resume(returning: work()) }
        }
    }

    private func enqueue(_ job: @escaping @Sendable () -> Void) {
        cond.lock()
        jobs.append(job)
        if thread == nil {
            let t = Thread { [unowned self] in self.loop() }
            t.name = "Zapthen.AppleScript"
            t.qualityOfService = .userInitiated
            thread = t
            t.start()
        }
        cond.signal()
        cond.unlock()
    }

    private func loop() {
        while true {
            cond.lock()
            while jobs.isEmpty { cond.wait() }
            let job = jobs.removeFirst()
            cond.unlock()
            job()
        }
    }
}

/// 调用 AppleScript 里的一个 handler，参数走 Apple 事件的参数列表，**用户文字不进脚本源码**，
/// 所以不存在引号 / 反斜杠逃逸问题（"; do shell script …" 这类写法在这里只是一段普通字符串）。
public enum AppleScriptRunner {
    public enum Failure: Error, Equatable, Sendable {
        case compile(String)
        /// number 是 AppleScript 错误号（-1743 = 未授权自动化，-600 = App 没在运行……）
        case run(number: Int, message: String)
    }

    /// handler 名在脚本里大小写随意，这里按 AppleScript 的规则转成小写发出去
    public static func call(source: String, handler: String, args: [String]) async -> Result<String, Failure> {
        await AppleScriptThread.shared.run { callNow(source: source, handler: handler, args: args) }
    }

    /// 只能在 AppleScriptThread 上调用
    static func callNow(source: String, handler: String, args: [String]) -> Result<String, Failure> {
        guard let script = NSAppleScript(source: source) else { return .failure(.compile("could not create script")) }
        var err: NSDictionary?
        guard script.compileAndReturnError(&err) else { return .failure(.compile(Self.message(err))) }
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(fourCC("ascr")), eventID: AEEventID(fourCC("psbr")),
                                           targetDescriptor: NSAppleEventDescriptor(processIdentifier: ProcessInfo.processInfo.processIdentifier),
                                           returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(string: handler.lowercased()), forKeyword: AEKeyword(fourCC("snam")))
        let list = NSAppleEventDescriptor.list()
        for (i, a) in args.enumerated() { list.insert(NSAppleEventDescriptor(string: a), at: i + 1) }
        event.setParam(list, forKeyword: AEKeyword(keyDirectObject))
        var runErr: NSDictionary?
        let result = script.executeAppleEvent(event, error: &runErr)
        if let runErr {
            return .failure(.run(number: (runErr[NSAppleScript.errorNumber] as? Int) ?? 0, message: Self.message(runErr)))
        }
        return .success(result.stringValue ?? "")
    }

    /// OpenScripting 的常量（kASAppleScriptSuite = 'ascr'，kASSubroutineEvent = 'psbr'，keyASSubroutineName = 'snam'）Swift 里没有导出
    private static func fourCC(_ s: String) -> FourCharCode { s.utf8.reduce(0) { ($0 << 8) | FourCharCode($1) } }

    private static func message(_ d: NSDictionary?) -> String {
        (d?[NSAppleScript.errorMessage] as? String) ?? "unknown error"
    }
}

// MARK: 备忘录：笔记内容

/// 把选中的文字排成备忘录的笔记正文（HTML）。纯函数，单测直接断言。
public enum NotesNote {
    /// 第一行作标题，太长就取前 N 个字符（原文整行仍保留在正文里）
    public static let titleLimit = 80

    public static func escapeHTML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    /// 标题是第一个非空行；每个其余行一个 `<div>`，空行用 `<div><br></div>`；来源另起一段
    public static func html(text: String, source: String?) -> String {
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        while let f = lines.first, f.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeFirst() }
        while let l = lines.last, l.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        guard let first = lines.first else { return "<div><br></div>" }
        let firstTrim = first.trimmingCharacters(in: .whitespaces)
        var out: [String] = []
        if firstTrim.count > titleLimit {
            out.append("<div><h1>\(escapeHTML(String(firstTrim.prefix(titleLimit))))…</h1></div>")
            out.append("<div>\(escapeHTML(firstTrim))</div>")
        } else {
            out.append("<div><h1>\(escapeHTML(firstTrim))</h1></div>")
        }
        for l in lines.dropFirst() {
            out.append(l.trimmingCharacters(in: .whitespaces).isEmpty ? "<div><br></div>" : "<div>\(escapeHTML(l))</div>")
        }
        if let source, !source.isEmpty { out.append("<div><br></div><div>\(escapeHTML(source))</div>") }
        return out.joined()
    }
}

// MARK: 备忘录：授权与写入

/// 「备忘录」自动化：授权状态 + 新建笔记。
///
/// 要点（调研 docs/research/2026-10-22-选中后下一步动作全景与扩展补齐.md 第四节）：
/// - 只在设置页由用户点「连接」时才允许系统弹授权框；划词的小条 / 面板上从不触发弹框。
/// - 脚本不写 activate / show；备忘录没在运行就先用 NSWorkspace 后台拉起（不激活、隐藏），再发事件。
/// - 只新建笔记，不读取已有的笔记。
public enum NotesAutomation {
    public static let bundleID = "com.apple.Notes"
    static let defaultsKey = "notesAutomationState"

    public enum State: String, Equatable, Sendable {
        /// 已允许
        case connected
        /// 还没问过用户 / 状态不明（备忘录没在运行，系统没法回答）
        case notConnected
        /// 用户拒绝了（只能去系统设置里打开）
        case denied
    }

    public enum WriteResult: Equatable, Sendable {
        case saved
        case notConnected
        case denied
        case failed(String)
    }

    private static let script = """
    on zapthenCreateNote(theBody)
        with timeout of 20 seconds
            tell application id "com.apple.Notes"
                set newNote to make new note with properties {body:theBody}
                return id of newNote
            end tell
        end timeout
    end zapthenCreateNote
    """

    // MARK: 状态

    static func running() -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    }

    /// 系统的回答：0 = 已允许，-1743 = 已拒绝，-1744 = 还没问过，-600 = 备忘录没在运行（问不了）
    static func permissionStatus(askUser: Bool) -> OSStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        guard let desc = target.aeDesc else { return OSStatus(procNotFound) }
        return AEDeterminePermissionToAutomateTarget(desc, AEEventClass(typeWildCard), AEEventID(typeWildCard), askUser)
    }

    static func state(from status: OSStatus) -> State? {
        switch status {
        case 0: .connected
        case -1743: .denied
        case -1744: .notConnected
        default: nil          // 问不了：沿用上次记下的
        }
    }

    /// 系统此刻的回答；问不了（备忘录没在运行）返回 nil。**纯读取，不写 defaults**。
    /// 跨进程，备忘录忙的时候可能等很久：只能在后台线程调用，绝不能放进视图的 body / init。
    static func liveState() -> State? {
        running() != nil ? state(from: permissionStatus(askUser: false)) : nil
    }

    /// 上次记下的授权状态（不问系统）；没记过就是「没连接」
    public static func cachedState(defaults: UserDefaults = .standard) -> State {
        defaults.string(forKey: defaultsKey).flatMap(State.init(rawValue:)) ?? .notConnected
    }

    /// 当前状态 = 系统的回答，问不了就沿用记下的。**纯读取，不写 defaults**；同样只能在后台线程调用。
    public static func currentState(defaults: UserDefaults = .standard) -> State {
        liveState() ?? cachedState(defaults: defaults)
    }

    /// 记下状态。**只在值变了才写**（返回是否写了）：每次写 UserDefaults 都会广播 didChangeNotification，
    /// 设置页的观察者会跟着重算，反复写就是 0.19.0 卡死的死循环的一半。
    @discardableResult
    static func record(_ s: State, defaults: UserDefaults = .standard) -> Bool {
        guard defaults.string(forKey: defaultsKey) != s.rawValue else { return false }
        defaults.set(s.rawValue, forKey: defaultsKey)
        return true
    }

    /// 读当前状态并记下（只在变化时写）。后台刷新用。
    @discardableResult
    public static func refreshAndRecord(defaults: UserDefaults = .standard) -> State {
        let s = currentState(defaults: defaults)
        record(s, defaults: defaults)
        return s
    }

    /// 备忘录没在运行就在后台拉起来：不激活、隐藏、不进「最近使用」。返回是否已在运行。
    static func ensureRunning(timeout: TimeInterval = 10) async -> Bool {
        if running() != nil { return true }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return false }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = false
        cfg.hides = true
        cfg.addsToRecentItems = false
        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: cfg)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let app = running(), app.isFinishedLaunching { return true }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        return running() != nil
    }

    /// 设置页「连接备忘录」：用户主动点了才调用。必要时后台拉起备忘录，再让系统弹出授权框（等用户回答）。
    /// 全程不占主线程：拉起和等待是 async；会一直阻塞到用户回答的那一句系统调用放在独立的全局队列上，不占协作线程池。
    public static func connect(defaults: UserDefaults = .standard) async -> State {
        guard await ensureRunning() else { return cachedState(defaults: defaults) }
        let status: OSStatus = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async { cont.resume(returning: permissionStatus(askUser: true)) }
        }
        let s = state(from: status) ?? .notConnected
        record(s, defaults: defaults)
        return s
    }

    // MARK: 写入

    /// 把选中文字写成一条新笔记。没连接 / 被拒绝时**不发事件**（免得系统在划词面板上方弹框）。
    public static func save(text: String, source: String?, defaults: UserDefaults = .standard) async -> WriteResult {
        guard await ensureRunning() else { return .failed(L("没能启动备忘录")) }
        switch state(from: permissionStatus(askUser: false)) {
        case .connected?: record(.connected, defaults: defaults)
        case .denied?: record(.denied, defaults: defaults); return .denied
        case .notConnected?: record(.notConnected, defaults: defaults); return .notConnected
        case nil: return .failed(L("系统没有回应备忘录的授权状态"))
        }
        let body = NotesNote.html(text: text, source: source)
        switch await AppleScriptRunner.call(source: script, handler: "zapthenCreateNote", args: [body]) {
        case .success: return .saved
        case .failure(.run(let number, let message)):
            if number == -1743 { record(.denied, defaults: defaults); return .denied }
            return .failed("\(message) (\(number))")
        case .failure(.compile(let message)): return .failed(message)
        }
    }
}
