import Foundation
import SQLite3

// 卡 17：书签搜索。随手面板里搜名字，搜到各浏览器里的书签，回车用它所属的浏览器打开。
// Chromium 系读每个 profile 的 `Bookmarks`（JSON）；Firefox 系把 `places.sqlite` 复制到临时目录再只读查（浏览器开着时库是锁着的）；
// Safari 读 `~/Library/Safari/Bookmarks.plist`，没有完全磁盘访问权限就读不到，静默跳过。
// 只在内存里建索引，文件变了才重读；书签内容不进日志、不落盘、不上传。浏览历史不做。

public struct BookmarkEntry: Equatable, Sendable {
    public var title: String
    public var url: String
    public var source: TelemetryEvent.BookmarkSource
    /// 这条书签所属浏览器的 Bundle ID（回车用它打开）
    public var browserBundleID: String
    public init(title: String, url: String, source: TelemetryEvent.BookmarkSource, browserBundleID: String) {
        self.title = title; self.url = url; self.source = source; self.browserBundleID = browserBundleID
    }
    public var host: String { URL(string: url)?.host ?? "" }
}

public enum BookmarkParsers {
    public static let maxPerBrowser = 20_000

    /// 只收 http / https
    static func usable(_ url: String) -> Bool {
        let l = url.lowercased()
        return l.hasPrefix("http://") || l.hasPrefix("https://")
    }

    // MARK: Chromium

    public static func chromium(json: Data, browserBundleID: String) -> [BookmarkEntry] {
        guard let root = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any], let roots = root["roots"] as? [String: Any] else { return [] }
        var out: [BookmarkEntry] = []
        func walk(_ node: [String: Any]) {
            guard out.count < maxPerBrowser else { return }
            if (node["type"] as? String) == "url", let url = node["url"] as? String, usable(url) {
                let name = (node["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                out.append(BookmarkEntry(title: name.isEmpty ? url : name, url: url, source: .chromium, browserBundleID: browserBundleID))
            }
            for child in (node["children"] as? [[String: Any]]) ?? [] { walk(child) }
        }
        for key in roots.keys.sorted() { if let n = roots[key] as? [String: Any] { walk(n) } }
        return out
    }

    // MARK: Safari

    public static func safari(plist: Data, browserBundleID: String = "com.apple.Safari") -> [BookmarkEntry] {
        guard let root = (try? PropertyListSerialization.propertyList(from: plist, options: [], format: nil)) as? [String: Any] else { return [] }
        var out: [BookmarkEntry] = []
        func walk(_ node: [String: Any]) {
            guard out.count < maxPerBrowser else { return }
            if (node["Title"] as? String) == "com.apple.ReadingList" { return }          // 阅读列表不算书签
            if (node["WebBookmarkType"] as? String) == "WebBookmarkTypeLeaf", let url = node["URLString"] as? String, usable(url) {
                let title = ((node["URIDictionary"] as? [String: Any])?["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                out.append(BookmarkEntry(title: title.isEmpty ? url : title, url: url, source: .safari, browserBundleID: browserBundleID))
            }
            for child in (node["Children"] as? [[String: Any]]) ?? [] { walk(child) }
        }
        walk(root)
        return out
    }

    // MARK: Firefox 系

    /// 复制 `places.sqlite`（连同 -wal）到临时目录，只读打开查完就删。读不出来返回空。
    public static func firefox(database: URL, browserBundleID: String, fm: FileManager = .default) -> [BookmarkEntry] {
        let tmp = fm.temporaryDirectory.appendingPathComponent("zapthen-places-\(UUID().uuidString)", isDirectory: true)
        do { try fm.createDirectory(at: tmp, withIntermediateDirectories: true) } catch { return [] }
        defer { try? fm.removeItem(at: tmp) }
        let copy = tmp.appendingPathComponent("places.sqlite")
        do {
            try fm.copyItem(at: database, to: copy)
            let wal = URL(fileURLWithPath: database.path + "-wal")
            if fm.fileExists(atPath: wal.path) { try? fm.copyItem(at: wal, to: URL(fileURLWithPath: copy.path + "-wal")) }
        } catch { return [] }
        return query(copy: copy, browserBundleID: browserBundleID)
    }

    static func query(copy: URL, browserBundleID: String) -> [BookmarkEntry] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(copy.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else { sqlite3_close(db); return [] }
        defer { sqlite3_close(db) }
        let sql = "SELECT b.title, p.url FROM moz_bookmarks b JOIN moz_places p ON b.fk = p.id WHERE b.type = 1 AND p.url LIKE 'http%' LIMIT \(maxPerBrowser)"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        var out: [BookmarkEntry] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let u = sqlite3_column_text(stmt, 1) else { continue }
            let url = String(cString: u)
            guard usable(url) else { continue }
            let title = sqlite3_column_text(stmt, 0).map { String(cString: $0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
            out.append(BookmarkEntry(title: title.isEmpty ? url : title, url: url, source: .firefox, browserBundleID: browserBundleID))
        }
        return out
    }
}

/// 一个已装浏览器的信息（App 层从系统读出来传进来）
public struct BookmarkBrowser: Equatable, Sendable {
    public var bundleID: String
    public var name: String
    public var executable: String?
    public var engine: WebEngine
    public init(bundleID: String, name: String, executable: String? = nil, engine: WebEngine) {
        self.bundleID = bundleID; self.name = name; self.executable = executable; self.engine = engine
    }
}

public enum BookmarkLocator {
    /// 常见 Chromium 浏览器的用户数据目录（相对 Application Support）
    static let chromiumDirs: [String: [String]] = [
        "com.google.Chrome": ["Google/Chrome"], "com.microsoft.edgemac": ["Microsoft Edge"], "com.brave.Browser": ["BraveSoftware/Brave-Browser"],
        "com.vivaldi.Vivaldi": ["Vivaldi"], "company.thebrowser.Browser": ["Arc/User Data"], "org.chromium.Chromium": ["Chromium"],
        "com.operasoftware.Opera": ["com.operasoftware.Opera"],
    ]
    static let geckoDirs: [String: [String]] = [
        "org.mozilla.firefox": ["Firefox"], "org.mozilla.firefoxdeveloperedition": ["Firefox"], "net.waterfox.waterfox": ["Waterfox"],
        "app.zen-browser.zen": ["zen"], "io.gitlab.librewolf-community.librewolf": ["LibreWolf"],
    ]

    /// 候选目录名：已知表 + 浏览器显示名 / 可执行文件名（Chromium 套壳浏览器多半用产品名建目录）
    static func candidates(_ b: BookmarkBrowser, known: [String: [String]]) -> [String] {
        var c = known[b.bundleID] ?? []
        for n in [b.name, b.executable].compactMap({ $0 }) where !n.isEmpty { c += [n, n + "/User Data"] }
        return c
    }

    /// 一个 Chromium 浏览器所有 profile 的 `Bookmarks` 文件
    public static func chromiumFiles(for b: BookmarkBrowser, appSupport: URL, fm: FileManager = .default) -> [URL] {
        for cand in candidates(b, known: chromiumDirs) {
            let dir = appSupport.appendingPathComponent(cand, isDirectory: true)
            guard let kids = try? fm.contentsOfDirectory(atPath: dir.path) else { continue }
            let files = kids.sorted().filter { $0 == "Default" || $0.hasPrefix("Profile ") }
                .map { dir.appendingPathComponent($0).appendingPathComponent("Bookmarks") }.filter { fm.fileExists(atPath: $0.path) }
            if !files.isEmpty { return files }
        }
        return []
    }

    public static func firefoxFiles(for b: BookmarkBrowser, appSupport: URL, fm: FileManager = .default) -> [URL] {
        for cand in candidates(b, known: geckoDirs) {
            let dir = appSupport.appendingPathComponent(cand, isDirectory: true).appendingPathComponent("Profiles", isDirectory: true)
            guard let kids = try? fm.contentsOfDirectory(atPath: dir.path) else { continue }
            let files = kids.sorted().map { dir.appendingPathComponent($0).appendingPathComponent("places.sqlite") }.filter { fm.fileExists(atPath: $0.path) }
            if !files.isEmpty { return files }
        }
        return []
    }
}

/// 内存里的书签索引。`refresh` 按文件修改时间判断要不要重读；读取在后台队列，结果在锁里换。
public final class BookmarkIndex: @unchecked Sendable {
    public static let shared = BookmarkIndex()
    private let lock = NSLock()
    private var _entries: [BookmarkEntry] = []
    private var stamps: [String: Date] = [:]
    private var loading = false
    private let queue = DispatchQueue(label: "dev.local.zapthen.bookmarks", qos: .utility)

    public init() {}

    public var entries: [BookmarkEntry] { lock.lock(); defer { lock.unlock() }; return _entries }

    /// 文件列表（含来源类别 + 浏览器）有变化才重读。`done` 在后台线程回调（可空）。
    public func refresh(browsers: [BookmarkBrowser], appSupport: URL, safariPlist: URL, done: (@Sendable (Int) -> Void)? = nil) {
        lock.lock()
        if loading { lock.unlock(); return }
        loading = true
        lock.unlock()
        queue.async { [self] in
            defer { lock.lock(); loading = false; lock.unlock() }
            struct Job { var url: URL; var kind: TelemetryEvent.BookmarkSource; var bundle: String }
            var jobs: [Job] = []
            for b in browsers {
                switch b.engine {
                case .chromium: jobs += BookmarkLocator.chromiumFiles(for: b, appSupport: appSupport).map { Job(url: $0, kind: .chromium, bundle: b.bundleID) }
                case .gecko: jobs += BookmarkLocator.firefoxFiles(for: b, appSupport: appSupport).map { Job(url: $0, kind: .firefox, bundle: b.bundleID) }
                default: break
                }
            }
            if FileManager.default.isReadableFile(atPath: safariPlist.path) { jobs.append(Job(url: safariPlist, kind: .safari, bundle: "com.apple.Safari")) }
            var newStamps: [String: Date] = [:]
            for j in jobs {
                let m = (try? FileManager.default.attributesOfItem(atPath: j.url.path)[.modificationDate] as? Date) ?? .distantPast
                // Firefox 的写入先进 -wal：把 wal 的时间也算进去
                var stamp = m
                if j.kind == .firefox, let w = (try? FileManager.default.attributesOfItem(atPath: j.url.path + "-wal")[.modificationDate] as? Date), w > stamp { stamp = w }
                newStamps[j.url.path] = stamp
            }
            lock.lock(); let unchanged = (newStamps == stamps); lock.unlock()
            if unchanged { done?(entries.count); return }
            var all: [BookmarkEntry] = []
            var seen = Set<String>()
            for j in jobs {
                let list: [BookmarkEntry]
                switch j.kind {
                case .chromium: list = (try? Data(contentsOf: j.url)).map { BookmarkParsers.chromium(json: $0, browserBundleID: j.bundle) } ?? []
                case .firefox: list = BookmarkParsers.firefox(database: j.url, browserBundleID: j.bundle)
                case .safari: list = (try? Data(contentsOf: j.url)).map { BookmarkParsers.safari(plist: $0) } ?? []
                }
                for e in list where seen.insert(e.browserBundleID + "\u{1}" + e.url + "\u{1}" + e.title).inserted { all.append(e) }
            }
            lock.lock(); _entries = all; stamps = newStamps; lock.unlock()
            done?(all.count)
        }
    }

    /// 单测 / 自检用：直接换内容
    public func replace(_ entries: [BookmarkEntry]) { lock.lock(); _entries = entries; stamps = [:]; lock.unlock() }
}
