import Foundation

// 0.44.0（卡 45）本机文件 / 最近项目 / 邮件的数据面：不自建索引，全部走系统 Spotlight 已有的索引（NSMetadataQuery）。
// 这个文件只有两样东西：「问什么」（FileIndexQuery）和「谁来答」（FileIndexBackend，真的是 SpotlightBackend，单测是假的）。
// 约束（foundation_guard 第 16 条）：这个目录里不许自开定时器、不许订阅 NSMetadataQueryDidUpdate、不许 enableUpdates ——
// 一次查询只在用户打字时发起，拿到结果（或到时间）就 stop，没有常驻的扫描和监听。

public struct FileIndexItem: Equatable, Sendable {
    public var path: String
    public var name: String
    public var isDirectory: Bool
    public var lastUsed: Date?
    public var modified: Date?
    /// 邮件：主题和发件人
    public var subject: String?
    public var sender: String?
    public init(path: String, name: String? = nil, isDirectory: Bool = false, lastUsed: Date? = nil, modified: Date? = nil, subject: String? = nil, sender: String? = nil) {
        self.path = path; self.name = name ?? (path as NSString).lastPathComponent; self.isDirectory = isDirectory
        self.lastUsed = lastUsed; self.modified = modified; self.subject = subject; self.sender = sender
    }
}

public enum FileIndexQuery: Equatable, Sendable {
    /// 文件名里有（多个词是「且」）
    case name(String)
    /// 全文里有
    case content(String)
    /// 最近打开过的文件夹
    case recentFolders(since: Date)
    /// 邮件主题 / 发件人里有
    case mail(String)
}

public protocol FileIndexBackend: Sendable {
    /// 在 scopes 里查，最多 cap 条；到 budget 秒还没查完就交出已有的；任务被取消就立刻停掉系统查询
    func search(_ query: FileIndexQuery, scopes: [String], budget: TimeInterval, cap: Int) async -> [FileIndexItem]
}

// MARK: - 排除规则

public enum FileSearchRules {
    /// 路径里出现这些名字的文件夹就不搜（构建产物、依赖、版本库）
    public static let excludedFolders: Set<String> = ["node_modules", "DerivedData", "build", ".build"]
    /// 这些是「包」：里面的东西属于它，不单独出现
    static let packageSuffixes = [".app", ".xcodeproj", ".xcworkspace", ".photoslibrary", ".framework", ".bundle", ".playground", ".imovielibrary"]

    /// 这个路径该不该排除：`~/Library`（iCloud 云盘除外）、隐藏文件和文件夹（含 `.git`）、node_modules、DerivedData、build、.build、包内部，以及用户自己加的文件夹名
    public static func isExcluded(_ path: String, home: String = NSHomeDirectory(), extra: [String] = []) -> Bool {
        // 0.44.0：iCloud 云盘（~/Library/Mobile Documents/com~apple~CloudDocs）在 Library 下面，但 作者 的文件多半放在那里，要搜；Library 里其余照旧不搜
        let cloud = cloudDrive(home: home)
        if !(path == cloud || path.hasPrefix(cloud + "/")), path == home + "/Library" || path.hasPrefix(home + "/Library/") { return true }
        let comps = path.split(separator: "/").map(String.init)
        for (i, c) in comps.enumerated() {
            if c.hasPrefix(".") { return true }
            if excludedFolders.contains(c) { return true }
            if extra.contains(c) { return true }
            // 包内部（最后一级是包本身，可以出现）
            if i < comps.count - 1, packageSuffixes.contains(where: { c.lowercased().hasSuffix($0) }) { return true }
        }
        return false
    }

    /// iCloud 云盘的本机目录
    public static func cloudDrive(home: String = NSHomeDirectory()) -> String { home + "/Library/Mobile Documents/com~apple~CloudDocs" }

    /// 要查的位置：用户目录下可见的文件夹（不含 Library 和 Applications，隐藏的不碰）。不用整个用户目录范围，免得 Spotlight 先把 Library 里几万条捞一遍
    public static func scopes(home: String = NSHomeDirectory(), fm: FileManager = .default) -> [String] {
        let kids = (try? fm.contentsOfDirectory(atPath: home)) ?? []
        let visible = kids.filter { !$0.hasPrefix(".") && $0 != "Library" && $0 != "Applications" }.sorted().compactMap { name -> String? in
            var isDir: ObjCBool = false
            let p = home + "/" + name
            return fm.fileExists(atPath: p, isDirectory: &isDir) && isDir.boolValue ? p : nil
        }
        var isDir: ObjCBool = false
        let cloud = cloudDrive(home: home)
        return visible + (fm.fileExists(atPath: cloud, isDirectory: &isDir) && isDir.boolValue ? [cloud] : [])        // 0.44.0：iCloud 云盘也在范围里
    }

    /// 结果行右边的小字：所在文件夹，用 ~ 代替用户目录
    public static func parentText(_ path: String, home: String = NSHomeDirectory()) -> String {
        let parent = (path as NSString).deletingLastPathComponent
        return parent.hasPrefix(home) ? "~" + parent.dropFirst(home.count) : parent
    }

    /// 用户自己加的排除（文件夹名，逗号 / 顿号 / 换行分隔）
    public static let extraKey = "fileSearch.extraExcluded"
    public static func parseExtra(_ text: String) -> [String] {
        text.split(whereSeparator: { ",，、\n;；".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

// MARK: - 真的：Spotlight

public final class SpotlightBackend: FileIndexBackend {
    public init() {}

    public func search(_ query: FileIndexQuery, scopes: [String], budget: TimeInterval, cap: Int) async -> [FileIndexItem] {
        let run = SpotlightRun(query: query, scopes: scopes, budget: budget, cap: cap)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<[FileIndexItem], Never>) in run.start(cont) }
        } onCancel: { run.cancel() }
    }

    static func predicate(_ q: FileIndexQuery) -> NSPredicate {
        func words(_ t: String) -> [String] { t.split(whereSeparator: { $0.isWhitespace }).map(String.init) }
        // NSMetadataQuery 不收只有一个子条件的「且 / 或」（会抛异常把整个 App 带走）：一个就直接用它
        func all(_ ps: [NSPredicate]) -> NSPredicate { ps.count == 1 ? ps[0] : NSCompoundPredicate(andPredicateWithSubpredicates: ps) }
        func any(_ ps: [NSPredicate]) -> NSPredicate { ps.count == 1 ? ps[0] : NSCompoundPredicate(orPredicateWithSubpredicates: ps) }
        func isShortLatin(_ w: String) -> Bool { w.count < 3 && w.unicodeScalars.allSatisfy { $0.value < 0x2E80 } }
        switch q {
        case .name(let t):
            return all(words(t).map { w in
                if isShortLatin(w) {
                    // 一两个英文字母：只认词首（开头，或空格 / 下划线 / 横线 / 点 后面），免得整个硬盘里带这两个字母的都来
                    return any([
                        NSPredicate(format: "kMDItemFSName BEGINSWITH[cd] %@", w),
                        NSPredicate(format: "kMDItemFSName CONTAINS[cd] %@", " " + w),
                        NSPredicate(format: "kMDItemFSName CONTAINS[cd] %@", "_" + w),
                        NSPredicate(format: "kMDItemFSName CONTAINS[cd] %@", "-" + w),
                        NSPredicate(format: "kMDItemFSName CONTAINS[cd] %@", "." + w),
                    ])
                }
                return NSPredicate(format: "kMDItemFSName CONTAINS[cd] %@", w)
            })
        case .content(let t):
            return all(words(t).map { NSPredicate(format: "kMDItemTextContent CONTAINS[cd] %@", $0) })
        case .recentFolders(let since):
            return NSPredicate(format: "kMDItemContentType == 'public.folder' AND kMDItemLastUsedDate >= %@", since as NSDate)
        case .mail(let t):
            let each = words(t).map { w in
                any([
                    NSPredicate(format: "kMDItemSubject CONTAINS[cd] %@", w),
                    NSPredicate(format: "kMDItemDisplayName CONTAINS[cd] %@", w),
                    NSPredicate(format: "kMDItemAuthors CONTAINS[cd] %@", w),
                ])
            }
            return all([NSPredicate(format: "kMDItemContentType == 'com.apple.mail.emlx'")] + each)
        }
    }
}

/// 一次 Spotlight 查询：在主线程跑（NSMetadataQuery 需要主运行循环），一次性——结果够了、查完了、到时间了、被取消了，谁先到谁收尾，然后 stop，不留监听
final class SpotlightRun: @unchecked Sendable {
    private let query: FileIndexQuery, scopes: [String], budget: TimeInterval, cap: Int
    private let lock = NSLock()
    private var cont: CheckedContinuation<[FileIndexItem], Never>?
    private var cancelled = false, done = false
    private var mq: NSMetadataQuery?
    private var observers: [NSObjectProtocol] = []

    init(query: FileIndexQuery, scopes: [String], budget: TimeInterval, cap: Int) {
        self.query = query; self.scopes = scopes; self.budget = budget; self.cap = cap
    }

    func start(_ c: CheckedContinuation<[FileIndexItem], Never>) {
        lock.lock()
        if cancelled || scopes.isEmpty { done = true; lock.unlock(); c.resume(returning: []); return }
        cont = c
        lock.unlock()
        DispatchQueue.main.async { [self] in begin() }
    }

    func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
        DispatchQueue.main.async { [self] in finish() }
    }

    private func begin() {
        lock.lock(); let stop = done || cancelled; lock.unlock()
        if stop { finish(); return }
        let q = NSMetadataQuery()
        q.predicate = SpotlightBackend.predicate(query)
        q.searchScopes = scopes
        mq = q
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: .NSMetadataQueryGatheringProgress, object: q, queue: .main) { [weak self] _ in
            guard let self, let q = self.mq, q.resultCount >= self.cap else { return }
            self.finish()
        })
        observers.append(nc.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: q, queue: .main) { [weak self] _ in self?.finish() })
        q.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.05, budget)) { [weak self] in self?.finish() }
    }

    /// 收尾（主线程）。只有第一次生效
    private func finish() {
        lock.lock()
        if done { lock.unlock(); return }
        done = true
        let c = cont; cont = nil
        let wasCancelled = cancelled
        lock.unlock()
        var items: [FileIndexItem] = []
        if let q = mq {
            q.disableUpdates()
            q.stop()
            if !wasCancelled {
                for i in 0..<min(q.resultCount, cap) {
                    guard let m = q.result(at: i) as? NSMetadataItem, let path = m.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
                    let type = m.value(forAttribute: NSMetadataItemContentTypeKey) as? String
                    items.append(FileIndexItem(path: path, name: m.value(forAttribute: NSMetadataItemFSNameKey) as? String,
                                               isDirectory: type == "public.folder",
                                               lastUsed: m.value(forAttribute: NSMetadataItemLastUsedDateKey) as? Date,
                                               modified: m.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date,
                                               subject: m.value(forAttribute: "kMDItemSubject") as? String,
                                               sender: (m.value(forAttribute: NSMetadataItemAuthorsKey) as? [String])?.first))
                }
            }
        }
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
        mq = nil
        c?.resume(returning: items)
    }
}
