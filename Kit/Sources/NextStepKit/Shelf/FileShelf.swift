import Foundation

// 0.33.0（卡 33）：文件架——「临时」和「常用」两格。纯逻辑，没有 AppKit，目录全部可注入，单测只碰临时目录。
// 真正要解决的两件事：
// ① 「这个文件现在不想决定放哪」——要能马上扔进去、过后找得回（临时：默认移进来，原处让出来；可撤销、可挪回原处）；
// ② 「这几个文件经常要发给别人」——要能一步拿到、一步发出（常用：复制一份进来，原文件不动；可改显示名）。
// 临时只存本机（不放「文稿」：文稿可能被 iCloud 同步）；常用跟随「存到云盘」：开着就放进云盘里 Zapthen 文件夹下的 `文件架/常用/`。
// 索引是本机的一个 JSON，记 id、所在格、显示名、原路径、放入时间、大小；文件架目录里的文件被用户在访达里直接增删时，以目录为准自动对账。
// 不自动删除：临时里放满几天（默认 7）的标「放了 N 天」，用户点「清掉旧的」才移到废纸篓（系统的移到废纸篓，不硬删）。

public enum ShelfArea: String, Codable, Sendable, CaseIterable {
    case temp, favorite
    public var title: String { self == .temp ? L("临时") : L("常用") }
    public var symbol: String { self == .temp ? "tray" : "star" }
}

public struct ShelfEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var area: ShelfArea
    /// 显示名：只存在索引里，不改文件本身；默认就是文件名
    public var displayName: String
    /// 文件在文件架目录里的真实名字
    public var fileName: String
    /// 放进来之前在哪（临时「挪回原处」用；对账时发现的、访达里直接放进去的文件没有）
    public var originalPath: String?
    public var addedAt: Date
    public var size: Int64
    /// 常用里超过云盘单文件上限的：只存本机，不进云盘
    public var localOnly: Bool

    public init(id: String = UUID().uuidString, area: ShelfArea, displayName: String, fileName: String, originalPath: String? = nil,
                addedAt: Date = Date(), size: Int64 = 0, localOnly: Bool = false) {
        self.id = id; self.area = area; self.displayName = displayName; self.fileName = fileName; self.originalPath = originalPath
        self.addedAt = addedAt; self.size = size; self.localOnly = localOnly
    }
}

/// 文件架的几个目录。`root` 是本机的 `~/Library/Application Support/Zapthen/文件架/`；`cloudRoot` 是「存到云盘」打开时云盘里的 Zapthen 文件夹
public struct ShelfLocations: Equatable, Sendable {
    public var root: URL
    /// 「存到云盘」打开且云盘文件夹还在时，云盘里的 Zapthen 文件夹（`<云盘>/Zapthen`）；否则 nil
    public var cloudRoot: URL?

    public init(root: URL, cloudRoot: URL? = nil) { self.root = root; self.cloudRoot = cloudRoot }

    public static let folderName = "文件架"
    public static let tempName = "临时"
    public static let favoriteName = "常用"

    public var tempDir: URL { root.appendingPathComponent(Self.tempName, isDirectory: true) }
    /// 常用的本机目录（云盘没开，或文件超过云盘上限时用）
    public var localFavoriteDir: URL { root.appendingPathComponent(Self.favoriteName, isDirectory: true) }
    /// 常用此刻放哪：跟随「存到云盘」
    public var favoriteDir: URL {
        cloudRoot.map { $0.appendingPathComponent(Self.folderName, isDirectory: true).appendingPathComponent(Self.favoriteName, isDirectory: true) } ?? localFavoriteDir
    }
    public var indexURL: URL { root.appendingPathComponent("index.json") }
    public var followsCloud: Bool { cloudRoot != nil }

    /// 正式位置：本机放 Application Support，云盘位置读「存到云盘」的两个设置键。`supportBase`（`~/Library/Application Support`）、`defaults` 供测试注入
    public static func standard(supportBase: URL? = nil, defaults: UserDefaults = .standard) -> ShelfLocations {
        let support = AppIdentity.supportDirectory(base: supportBase)
        var cloud: URL?
        // 键名与 SyncService.enabledKey / locationKey 相同（那两个常量在主线程隔离的类里，这里是纯逻辑，直接写字面量；单测对一次）
        if defaults.bool(forKey: "syncEnabled"), let path = defaults.string(forKey: "syncLocation") {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
                cloud = URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent(SyncEngine.folderName, isDirectory: true)
            }
        }
        return ShelfLocations(root: support.appendingPathComponent(folderName, isDirectory: true), cloudRoot: cloud)
    }
}

public enum ShelfConfig {
    /// 云盘同步的单文件大小上限：超过的常用只存本机并标注。现有「存到云盘」只同步笔记和片段（没有文件上限规则），这里定 100 MB
    public static let maxSyncBytes: Int64 = 100 * 1024 * 1024
    /// 临时里放满几天算「放了 N 天」
    public static let defaultOldDays = 7
    public static let oldDaysKey = "shelfOldDays"
    public static let oldDaysRange = 1...90
    public static let displayNameLimit = 60

    public static func oldDays(_ defaults: UserDefaults = .standard) -> Int {
        let v = defaults.integer(forKey: oldDaysKey)
        return oldDaysRange.contains(v) ? v : defaultOldDays
    }
}

/// 一次放入的结果（每个文件一条）
public struct ShelfAddResult: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case added
        /// 已经在文件架目录里（拖自己的东西回来），不重复放
        case skippedInsideShelf
        /// 文件不存在 / 读不了 / 放不进去
        case failed
    }
    public var status: Status
    public var entry: ShelfEntry?
    /// 是移进来的（原位置已经让出）；复制的为 false
    public var moved: Bool
}

public enum ShelfMoveBackOutcome: Equatable, Sendable {
    case restored(URL)
    /// 没记下原位置（访达里直接放进去的），或原来的文件夹已经不在了
    case originalMissing
    case notTemp
    case failed
}

/// 文件架的存取。主线程外也能用的纯文件操作；所有目录从 `locations` 来。
public final class ShelfStore {
    public private(set) var locations: ShelfLocations
    public private(set) var entries: [ShelfEntry] = []
    private let fm: FileManager
    /// 移到废纸篓（系统的）。测试里换成记录器，不碰真实废纸篓
    private let trash: (URL) throws -> Void
    private let maxSyncBytes: Int64
    /// 上一次对账时常用放在哪（云盘开关变了，要把文件搬过去）
    private var lastFavoritePath: String?

    public init(locations: ShelfLocations, fileManager: FileManager = .default, maxSyncBytes: Int64 = ShelfConfig.maxSyncBytes,
                trash: @escaping (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) {
        self.locations = locations; self.fm = fileManager; self.maxSyncBytes = maxSyncBytes; self.trash = trash
        loadIndex()
        reconcile()         // 启动时以目录为准对账一次；「存到云盘」开关变了也在这里把常用搬到新位置
    }

    // MARK: 路径

    public func url(of e: ShelfEntry) -> URL {
        switch e.area {
        case .temp: return locations.tempDir.appendingPathComponent(e.fileName)
        case .favorite: return (e.localOnly ? locations.localFavoriteDir : locations.favoriteDir).appendingPathComponent(e.fileName)
        }
    }

    public func entry(id: String) -> ShelfEntry? { entries.first { $0.id == id } }

    public func list(_ area: ShelfArea) -> [ShelfEntry] {
        entries.filter { $0.area == area }.sorted { $0.addedAt != $1.addedAt ? $0.addedAt > $1.addedAt : $0.displayName < $1.displayName }
    }

    /// 这个路径是不是已经在文件架的目录里
    public func isInsideShelf(_ url: URL) -> Bool {
        let p = url.standardizedFileURL.resolvingSymlinksInPath().path
        for dir in [locations.tempDir, locations.localFavoriteDir, locations.favoriteDir] {
            let d = dir.standardizedFileURL.resolvingSymlinksInPath().path
            if p == d || p.hasPrefix(d + "/") { return true }
        }
        return false
    }

    // MARK: 放进来

    /// 放进文件架。临时：`copy == false` 移进来（原位置让出），true 复制；常用：一律复制，原文件不动。
    @discardableResult
    public func add(_ urls: [URL], area: ShelfArea, copy: Bool = false, now: Date = Date()) -> [ShelfAddResult] {
        reconcile()
        var out: [ShelfAddResult] = []
        for src in urls {
            if isInsideShelf(src) { out.append(.init(status: .skippedInsideShelf, entry: nil, moved: false)); continue }
            guard fm.fileExists(atPath: src.path) else { out.append(.init(status: .failed, entry: nil, moved: false)); continue }
            let size = Self.size(of: src, fm: fm)
            let localOnly = area == .favorite && locations.followsCloud && size > maxSyncBytes
            let dir = directory(area: area, localOnly: localOnly)
            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let name = Self.uniqueName(src.lastPathComponent, in: dir, fm: fm, taken: Set(entries.filter { $0.area == area }.map(\.fileName)))
                let dst = dir.appendingPathComponent(name)
                let moves = area == .temp && !copy
                if moves { try fm.moveItem(at: src, to: dst) } else { try fm.copyItem(at: src, to: dst) }
                let e = ShelfEntry(area: area, displayName: name, fileName: name, originalPath: src.path, addedAt: now, size: size, localOnly: localOnly)
                entries.append(e)
                out.append(.init(status: .added, entry: e, moved: moves))
            } catch {
                out.append(.init(status: .failed, entry: nil, moved: false))
            }
        }
        saveIndex()
        return out
    }

    /// 撤销刚才这一次放入：移进来的搬回原处（原处被占了就用不冲突的名字），复制进来的把那份副本移到废纸篓。返回撤销了几个
    @discardableResult
    public func undo(_ results: [ShelfAddResult]) -> Int {
        var n = 0
        for r in results where r.status == .added {
            guard let e = r.entry, entry(id: e.id) != nil else { continue }
            if r.moved {
                if case .restored = moveBack(id: e.id) { n += 1 }
            } else if remove(id: e.id, toTrash: true) { n += 1 }
        }
        return n
    }

    // MARK: 临时的两个去处

    /// 挪回原处。原来的文件夹还在才行；原处已经有同名文件就换一个不冲突的名字
    @discardableResult
    public func moveBack(id: String) -> ShelfMoveBackOutcome {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return .failed }
        let e = entries[i]
        guard e.area == .temp else { return .notTemp }
        guard let original = e.originalPath else { return .originalMissing }
        let parent = URL(fileURLWithPath: original).deletingLastPathComponent()
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: parent.path, isDirectory: &isDir), isDir.boolValue else { return .originalMissing }
        let name = Self.uniqueName(URL(fileURLWithPath: original).lastPathComponent, in: parent, fm: fm, taken: [])
        let dst = parent.appendingPathComponent(name)
        do {
            try fm.moveItem(at: url(of: e), to: dst)
            entries.remove(at: i)
            saveIndex()
            return .restored(dst)
        } catch { return .failed }
    }

    /// 临时 → 常用：文件搬进常用目录（跟随云盘），超过云盘上限的留在本机
    @discardableResult
    public func moveToFavorite(id: String) -> Bool {
        guard let i = entries.firstIndex(where: { $0.id == id }), entries[i].area == .temp else { return false }
        var e = entries[i]
        let src = url(of: e)
        let localOnly = locations.followsCloud && e.size > maxSyncBytes
        let dir = directory(area: .favorite, localOnly: localOnly)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let name = Self.uniqueName(e.fileName, in: dir, fm: fm, taken: Set(entries.filter { $0.area == .favorite }.map(\.fileName)))
            try fm.moveItem(at: src, to: dir.appendingPathComponent(name))
            e.area = .favorite; e.fileName = name; e.localOnly = localOnly
            if e.displayName == entries[i].fileName { e.displayName = name }
            entries[i] = e
            saveIndex()
            return true
        } catch { return false }
    }

    // MARK: 改名、移除、清理

    /// 只改显示名（不动文件）。空的恢复成文件名；超长截断
    @discardableResult
    public func rename(id: String, to raw: String) -> Bool {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return false }
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        entries[i].displayName = t.isEmpty ? entries[i].fileName : String(t.prefix(ShelfConfig.displayNameLimit))
        saveIndex()
        return true
    }

    /// 从文件架拿走：文件移到废纸篓（`toTrash`）。用于撤销复制和「清掉旧的」
    @discardableResult
    public func remove(id: String, toTrash: Bool) -> Bool {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return false }
        let u = url(of: entries[i])
        if toTrash, fm.fileExists(atPath: u.path) {
            do { try trash(u) } catch { return false }
        }
        entries.remove(at: i)
        saveIndex()
        return true
    }

    public static func ageDays(_ e: ShelfEntry, now: Date) -> Int { max(0, Int(now.timeIntervalSince(e.addedAt) / 86_400)) }

    /// 临时里放满 `days` 天的
    public func oldEntries(now: Date = Date(), days: Int = ShelfConfig.defaultOldDays) -> [ShelfEntry] {
        entries.filter { $0.area == .temp && now.timeIntervalSince($0.addedAt) >= TimeInterval(days) * 86_400 }
    }

    /// 「清掉旧的」：把临时里放满几天的移到废纸篓（系统的移到废纸篓，不硬删）。返回清掉几个
    @discardableResult
    public func cleanOld(now: Date = Date(), days: Int = ShelfConfig.defaultOldDays) -> Int {
        reconcile()
        var n = 0
        for e in oldEntries(now: now, days: days) where remove(id: e.id, toTrash: true) { n += 1 }
        return n
    }

    // MARK: 对账（以目录为准）

    /// 目录里没有的条目去掉，目录里多出来的文件补一条；云盘开关变了，常用搬到新位置。返回有没有变化
    @discardableResult
    public func reconcile(now: Date = Date()) -> Bool {
        var changed = false
        relocateFavoritesIfNeeded(&changed)
        // 1) 条目对应的文件没了（用户在访达里删了）→ 去掉条目
        let before = entries.count
        entries.removeAll { !fm.fileExists(atPath: url(of: $0).path) }
        if entries.count != before { changed = true }
        // 2) 重复条目（同格同文件名）只留第一条
        var seen = Set<String>()
        let deduped = entries.filter { seen.insert($0.area.rawValue + "/" + ($0.localOnly ? "L" : "C") + "/" + $0.fileName).inserted }
        if deduped.count != entries.count { entries = deduped; changed = true }
        // 3) 目录里多出来的文件（用户在访达里直接放进去的）→ 补一条，显示名 = 文件名
        func scan(_ dir: URL, area: ShelfArea, localOnly: Bool) {
            guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return }
            let known = Set(entries.filter { $0.area == area && $0.localOnly == localOnly }.map(\.fileName))
            for name in names.sorted() where !name.hasPrefix(".") && !known.contains(name) {
                let u = dir.appendingPathComponent(name)
                let date = (try? u.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey]))
                let added = [date?.creationDate, date?.contentModificationDate].compactMap { $0 }.max() ?? now
                entries.append(ShelfEntry(area: area, displayName: name, fileName: name, originalPath: nil, addedAt: min(added, now),
                                          size: Self.size(of: u, fm: fm), localOnly: localOnly))
                changed = true
            }
        }
        scan(locations.tempDir, area: .temp, localOnly: false)
        scan(locations.favoriteDir, area: .favorite, localOnly: false)
        if locations.followsCloud { scan(locations.localFavoriteDir, area: .favorite, localOnly: true) }
        if changed { saveIndex() }
        lastFavoritePath = locations.favoriteDir.path
        return changed
    }

    /// 换位置（设置里开 / 关了「存到云盘」）：之后的新位置立即生效，并对账
    public func update(locations new: ShelfLocations) {
        locations = new
        reconcile()
    }

    /// 「存到云盘」开关变了：常用的文件从旧位置搬到新位置（旧目录里剩下的原样不动，只搬索引里认得的）
    private func relocateFavoritesIfNeeded(_ changed: inout Bool) {
        guard let last = lastFavoritePath ?? indexFavoritePath, last != locations.favoriteDir.path else { return }
        let oldDir = URL(fileURLWithPath: last, isDirectory: true)
        for i in entries.indices where entries[i].area == .favorite && !entries[i].localOnly {
            let src = oldDir.appendingPathComponent(entries[i].fileName)
            guard fm.fileExists(atPath: src.path), !fm.fileExists(atPath: url(of: entries[i]).path) else { continue }
            let toLocalOnly = locations.followsCloud && entries[i].size > maxSyncBytes
            let dir = directory(area: .favorite, localOnly: toLocalOnly)
            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let name = Self.uniqueName(entries[i].fileName, in: dir, fm: fm, taken: [])
                try fm.moveItem(at: src, to: dir.appendingPathComponent(name))
                entries[i].fileName = name; entries[i].localOnly = toLocalOnly
                changed = true
            } catch { continue }
        }
        // 云盘关了，原来「只存本机」的和普通本机常用合并（都在本机常用目录里了）
        if !locations.followsCloud { for i in entries.indices where entries[i].localOnly { entries[i].localOnly = false; changed = true } }
        if changed { lastFavoritePath = locations.favoriteDir.path }
    }

    private func directory(area: ShelfArea, localOnly: Bool) -> URL {
        switch area {
        case .temp: return locations.tempDir
        case .favorite: return localOnly ? locations.localFavoriteDir : locations.favoriteDir
        }
    }

    // MARK: 索引

    private struct IndexFile: Codable {
        var version = 1
        var favoritePath: String?
        var entries: [ShelfEntry]
    }
    private var indexFavoritePath: String?

    private func loadIndex() {
        guard let data = try? Data(contentsOf: locations.indexURL) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let f = try? dec.decode(IndexFile.self, from: data) else { return }
        entries = f.entries
        indexFavoritePath = f.favoritePath
    }

    private func saveIndex() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? fm.createDirectory(at: locations.root, withIntermediateDirectories: true)
        let f = IndexFile(favoritePath: locations.favoriteDir.path, entries: entries)
        if let data = try? enc.encode(f) { try? data.write(to: locations.indexURL, options: .atomic) }
        indexFavoritePath = locations.favoriteDir.path
    }

    // MARK: 工具

    /// 不冲突的文件名：`名片.png` 已有 → `名片 2.png`、`名片 3.png`（访达的叫法）。`taken` 是索引里已占用但可能还没落盘的名字
    public static func uniqueName(_ name: String, in dir: URL, fm: FileManager = .default, taken: Set<String>) -> String {
        func free(_ n: String) -> Bool { !taken.contains(n) && !fm.fileExists(atPath: dir.appendingPathComponent(n).path) }
        if free(name) { return name }
        let ns = name as NSString
        let ext = ns.pathExtension
        let base = ext.isEmpty ? name : ns.deletingPathExtension
        var k = 2
        while true {
            let candidate = ext.isEmpty ? "\(base) \(k)" : "\(base) \(k).\(ext)"
            if free(candidate) { return candidate }
            k += 1
        }
    }

    /// 文件大小；文件夹累加里面所有文件（最多数 20000 项，免得超大文件夹拖慢）
    public static func size(of url: URL, fm: FileManager = .default) -> Int64 {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue { return ((try? fm.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0 }
        var total: Int64 = 0, count = 0
        if let en = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) {
            for case let u as URL in en {
                count += 1
                if count > 20_000 { break }
                if let v = try? u.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), v.isRegularFile == true { total += Int64(v.fileSize ?? 0) }
            }
        }
        return total
    }
}

// MARK: - 文字

public enum ShelfText {
    /// 「1.2 MB」这种大小
    public static func sizeText(_ bytes: Int64) -> String {
        let f = ByteCountFormatter()
        f.allowedUnits = [.useKB, .useMB, .useGB]
        f.countStyle = .file
        return f.string(fromByteCount: bytes)
    }

    /// 文件行右边的小字：「放了 7 天」（只对临时、满了天数的）；否则写「刚放入 / N 天前」
    public static func ageText(_ e: ShelfEntry, now: Date, oldDays: Int) -> String {
        if e.area == .temp, now.timeIntervalSince(e.addedAt) >= TimeInterval(oldDays) * 86_400 {
            return L("放了 %lld 天", ShelfStore.ageDays(e, now: now))
        }
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: Localizer.effectiveLanguage)
        f.unitsStyle = .short
        return now.timeIntervalSince(e.addedAt) < 45 ? L("刚刚") : f.localizedString(for: e.addedAt, relativeTo: now)
    }
}
