import Foundation

// 卡 12（0.13.0）：本机 App 索引。只扫固定几个目录的一层与二层 `.app`，不进 `.app` 包内部；
// 名字取界面语言下的显示名、Info.plist 里的显示名 / 名称、文件名，每个名字都算全拼和首字母。

public struct AppEntry: Equatable, Sendable {
    public let path: String
    public let bundleID: String?
    /// 去重后的名字，第一个是界面语言下的显示名
    public let names: [String]

    public init(path: String, bundleID: String?, names: [String]) {
        self.path = path; self.bundleID = bundleID
        var seen = Set<String>(), out: [String] = []
        for n in names {
            let t = n.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty, seen.insert(t.lowercased()).inserted { out.append(t) }
        }
        self.names = out
    }

    public var displayName: String { names.first ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension }
    /// 次数统计与常用度的键：有 bundle id 用它，没有用路径
    public var usageKey: String { bundleID ?? path }
}

public enum AppIndexer {
    public static func defaultRoots(home: String = NSHomeDirectory()) -> [String] {
        ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities", home + "/Applications"]
    }

    /// 排除：构建产物、DerivedData、worktree、临时目录、旧版备份
    static let excludedFragments = ["/build/", "DerivedData", "_worktrees", "/private/tmp", ".app-backups"]
    public static func isExcluded(path: String) -> Bool {
        excludedFragments.contains { path.contains($0) }
    }

    /// 扫描。roots 下的一层 `.app` 和二层（子文件夹里的）`.app`；同一个 bundle id 只留先扫到的那个。
    public static func scan(roots: [String] = defaultRoots(), fm: FileManager = .default) -> [AppEntry] {
        var out: [AppEntry] = []
        var seen = Set<String>()
        func add(_ path: String) {
            guard !isExcluded(path: path), let e = entry(at: path, fm: fm) else { return }
            let key = e.bundleID ?? e.path
            if seen.insert(key).inserted { out.append(e) }
        }
        for root in roots where !isExcluded(path: root + "/") {
            guard let kids = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for name in kids.sorted() where !name.hasPrefix(".") {
                let p = root + "/" + name
                if name.hasSuffix(".app") { add(p); continue }
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue,
                      let inner = try? fm.contentsOfDirectory(atPath: p) else { continue }
                for sub in inner.sorted() where sub.hasSuffix(".app") && !sub.hasPrefix(".") { add(p + "/" + sub) }
            }
        }
        return out
    }

    static func entry(at path: String, fm: FileManager) -> AppEntry? {
        let plist = NSDictionary(contentsOfFile: path + "/Contents/Info.plist") as? [String: Any]
        guard let plist else { return nil }
        if (plist["LSBackgroundOnly"] as? Bool) == true || (plist["LSBackgroundOnly"] as? String) == "1" { return nil }
        let file = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let shown = fm.displayName(atPath: path)
        let display = shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown
        let names = [display, plist["CFBundleDisplayName"] as? String, plist["CFBundleName"] as? String, file].compactMap { $0 }
        return AppEntry(path: path, bundleID: plist["CFBundleIdentifier"] as? String, names: names)
    }
}

/// 内存里的一份索引：启动后异步建，面板打开时超过 10 分钟就后台刷新，不挡面板出现。
public final class AppIndex: @unchecked Sendable {
    public static let staleAfter: TimeInterval = 10 * 60
    private let lock = NSLock()
    private var _entries: [AppEntry] = []
    private var _builtAt: Date?
    private var building = false
    /// 建到一半又来了重建请求（刚装的 App 还在拷）：记下来，这一轮建完马上再建一轮，不丢
    private var queued: (roots: [String], completion: (@Sendable (Int, TimeInterval) -> Void)?)?

    public init() {}

    public var entries: [AppEntry] { lock.lock(); defer { lock.unlock() }; return _entries }
    public var builtAt: Date? { lock.lock(); defer { lock.unlock() }; return _builtAt }

    public func isStale(now: Date = Date()) -> Bool {
        guard let at = builtAt else { return true }
        return now.timeIntervalSince(at) > Self.staleAfter
    }

    /// 后台建；已经在建就排一轮（多次请求只排一轮），这一轮建完接着建。完成回调在后台线程。
    public func rebuild(roots: [String] = AppIndexer.defaultRoots(), completion: (@Sendable (_ count: Int, _ seconds: TimeInterval) -> Void)? = nil) {
        lock.lock()
        if building { queued = (roots, completion); lock.unlock(); return }
        building = true
        lock.unlock()
        DispatchQueue.global(qos: .utility).async { [self] in
            let t0 = Date()
            let found = AppIndexer.scan(roots: roots)
            lock.lock(); _entries = found; _builtAt = Date(); building = false
            let next = queued; queued = nil
            lock.unlock()
            completion?(found.count, Date().timeIntervalSince(t0))
            if let next { rebuild(roots: next.roots, completion: next.completion) }
        }
    }

    public func refreshIfStale(now: Date = Date()) { if isStale(now: now) { rebuild() } }

    /// 测试 / 自检：同步注入
    public func set(_ entries: [AppEntry], at date: Date = Date()) {
        lock.lock(); _entries = entries; _builtAt = date; lock.unlock()
    }
}

/// 装、删、更新 App 当场重建索引：盯 `/Applications` 和 `~/Applications`（系统目录只随系统更新变，更新必重启，不盯）。
/// 用系统的目录变化通知（FSEvents，目录级、1 秒合并一批），没有轮询；App 包内部的读写（缓存、自更新临时文件）一律不理，
/// 只认两种变化：目录里多了 / 少了东西，或某个 App 的 `Contents/` 直属内容变了（Info.plist 落地，大 App 拷到一半时靠它补上）。
public final class AppIndexWatcher: @unchecked Sendable {
    public static func defaultRoots(home: String = NSHomeDirectory()) -> [String] { ["/Applications", home + "/Applications"] }

    /// 这条变化要不要重建。path 是内容有变的那个目录。
    public static func isRelevant(eventPath: String) -> Bool {
        let p = eventPath.hasSuffix("/") ? eventPath : eventPath + "/"
        guard let r = p.range(of: ".app/") else { return true }
        let rest = p[r.upperBound...]
        return rest.isEmpty || rest == "Contents/"
    }

    private let roots: [String]
    private let latency: TimeInterval
    private let settle: TimeInterval
    private let maxWait: TimeInterval
    private let onChange: @Sendable () -> Void
    private let queue = DispatchQueue(label: "appindex.watch", qos: .utility)
    private var stream: FSEventStreamRef?
    // 下面三个只在 `queue` 上读写
    private var pending: DispatchWorkItem?
    private var firstPendingAt: Date?
    /// 统计：一共通知了几次（单测看合并有没有生效）
    public private(set) var fireCount = 0

    /// - Parameters:
    ///   - settle: 目录安静这么久才通知（2026-12-22：一次 App 更新会连着改好几下目录，本机 4.7 小时重建了 51 次、成串出现，
    ///     每次整扫 700 多个 App 要 1.3～11 秒；合并成等它停下来再扫一次）。0 = 不合并，来一次通知一次。
    ///   - maxWait: 目录一直在变也最多等这么久，免得永远不通知
    public init(roots: [String] = AppIndexWatcher.defaultRoots(), latency: TimeInterval = 1.0, settle: TimeInterval = 0, maxWait: TimeInterval = 60,
                onChange: @escaping @Sendable () -> Void) {
        self.roots = roots; self.latency = latency; self.settle = settle; self.maxWait = maxWait; self.onChange = onChange
    }

    /// 来了一条相关的变化（在 `queue` 上调）
    func noteChange(now: Date = Date()) {
        guard settle > 0 else { fireCount += 1; onChange(); return }
        let first = firstPendingAt ?? now
        firstPendingAt = first
        pending?.cancel()
        let delay = max(0, min(settle, maxWait - now.timeIntervalSince(first)))
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pending = nil; self.firstPendingAt = nil
            self.fireCount += 1
            self.onChange()
        }
        pending = item
        queue.asyncAfter(deadline: .now() + delay, execute: item)
    }

    deinit { stop() }

    public func start() {
        guard stream == nil else { return }
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let cb: FSEventStreamCallback = { _, info, _, paths, _, _ in
            guard let info, let list = unsafeBitCast(paths, to: NSArray.self) as? [String] else { return }
            guard list.contains(where: { AppIndexWatcher.isRelevant(eventPath: $0) }) else { return }
            Unmanaged<AppIndexWatcher>.fromOpaque(info).takeUnretainedValue().noteChange()
        }
        guard let s = FSEventStreamCreate(nil, cb, &ctx, roots as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency,
                                          FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)) else { return }
        FSEventStreamSetDispatchQueue(s, queue)
        FSEventStreamStart(s)
        stream = s
    }

    public func stop() {
        guard let s = stream else { return }
        FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s); stream = nil
        queue.async { [pending] in pending?.cancel() }
    }
}
