import Foundation

// 0.24.0 批量重命名（访达里选中多个文件 → 面板）。四种改法：加序号、替换文字、加前缀、加后缀。
//   ① 改之前先预览：每个文件「原名 → 新名」，撞名的自动加序号，不合法的名字标出原因；
//   ② 改完可撤销：每一批改名的「原路径 → 新路径」写进本机的记录文件，重启 App 之后仍能撤；
//   ③ 不覆盖任何文件：新名字和已有文件重名就自动加「 2」「 3」；
//   ④ 两步走（先挪到临时名，再改成新名），所以 A↔B 互换、只改大小写这类也不会撞。
// 纯 FileManager，没有任何网络与系统弹窗；测试一律在临时目录里跑。

public struct RenameRule: Equatable, Codable, Sendable {
    public enum Mode: String, Codable, CaseIterable, Sendable { case sequence, replace, prefix, suffix }
    public var mode: Mode = .sequence
    /// 加序号：新名字的主体；空 = 保留原名，后面加序号
    public var base = ""
    public var start = 1
    /// 序号补零到几位（1 = 不补）
    public var digits = 2
    public var separator = "-"
    /// 替换文字
    public var find = ""
    public var replacement = ""
    public var prefix = ""
    public var suffix = ""
    public init() {}
}

public struct RenameItem: Equatable, Sendable, Identifiable {
    public enum Status: Equatable, Sendable {
        case ok
        /// 新名字和原名一样，不动
        case unchanged
        /// 名字不合法（空、含「/」或「:」、太长），不改
        case invalid(String)
    }
    public var id: String { source.path }
    public let source: URL
    public let newName: String
    public let status: Status
    /// 撞名后自动加了序号
    public let adjusted: Bool
    public var willRename: Bool { status == .ok }
    public var oldName: String { source.lastPathComponent }
}

public struct RenameMove: Codable, Equatable, Sendable { public let from: String; public let to: String }

public struct RenameResult: Equatable, Sendable {
    public var renamed = 0
    public var failed = 0
    public var moves: [RenameMove] = []
}

public enum BatchRename {
    public static let maxFiles = 500

    // MARK: 预览

    /// 按规则算出每个文件的新名字。顺序：按 Finder 的习惯排（数字按大小，不是逐字符），序号就按这个顺序给。
    /// `exists` 可以注入（单测不碰磁盘）：判断「目录里已经有这个名字」。
    public static func plan(_ urls: [URL], rule: RenameRule, exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> [RenameItem] {
        let sorted = urls.prefix(maxFiles).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        // 批里这些名字（按目录分开）马上会被腾出来或保持不变，不算「已有文件」
        let batchNames = Set(sorted.map { key($0.deletingLastPathComponent(), $0.lastPathComponent) })
        var taken = Set<String>()
        var proposals: [(URL, String, RenameItem.Status)] = []
        var n = rule.start
        for u in sorted {
            let (newStem, ext) = proposedParts(for: u, rule: rule, index: n)
            let name = ext.isEmpty ? newStem : newStem + "." + ext
            n += 1
            let status = validate(stem: newStem, name: name)
            if case .invalid = status { proposals.append((u, name, status)) }
            else if name == u.lastPathComponent { proposals.append((u, name, .unchanged)); taken.insert(key(u.deletingLastPathComponent(), name)) }
            else { proposals.append((u, name, .ok)) }
        }
        var out: [RenameItem] = []
        for (u, name, status) in proposals {
            guard status == .ok else { out.append(RenameItem(source: u, newName: name, status: status, adjusted: false)); continue }
            let dir = u.deletingLastPathComponent()
            var candidate = name
            var adjusted = false
            var k = 2
            while taken.contains(key(dir, candidate)) || (exists(dir.appendingPathComponent(candidate)) && !batchNames.contains(key(dir, candidate))) {
                candidate = numbered(name, k); k += 1; adjusted = true
            }
            taken.insert(key(dir, candidate))
            out.append(RenameItem(source: u, newName: candidate, status: candidate == u.lastPathComponent ? .unchanged : .ok, adjusted: adjusted))
        }
        // 按原来的选中顺序之外不重排：预览列表与序号顺序一致
        return out
    }

    /// 访达默认不区分大小写：用小写做撞名判断
    private static func key(_ dir: URL, _ name: String) -> String { dir.path + "\u{0}" + name.lowercased() }

    static func numbered(_ name: String, _ k: Int) -> String {
        let (stem, ext) = split(name)
        return ext.isEmpty ? "\(stem) \(k)" : "\(stem) \(k).\(ext)"
    }

    /// 「报告.final.pdf」→（"报告.final", "pdf"）；「.gitignore」没有扩展名
    static func split(_ name: String) -> (String, String) {
        let ns = name as NSString
        let ext = ns.pathExtension
        guard !ext.isEmpty, ns.deletingPathExtension.isEmpty == false else { return (name, "") }
        return (ns.deletingPathExtension, ext)
    }

    static func proposedParts(for u: URL, rule: RenameRule, index: Int) -> (stem: String, ext: String) {
        let (stem, ext) = split(u.lastPathComponent)
        let newStem: String
        switch rule.mode {
        case .sequence:
            let num = String(index)
            let padded = String(repeating: "0", count: max(0, rule.digits - num.count)) + num
            newStem = (rule.base.isEmpty ? stem : rule.base) + rule.separator + padded
        case .replace:
            newStem = rule.find.isEmpty ? stem : stem.replacingOccurrences(of: rule.find, with: rule.replacement)
        case .prefix: newStem = rule.prefix + stem
        case .suffix: newStem = stem + rule.suffix
        }
        return (newStem, ext)
    }

    static func validate(stem: String, name: String) -> RenameItem.Status {
        if stem.trimmingCharacters(in: .whitespaces).isEmpty { return .invalid(L("名字不能是空的")) }
        if name == "." || name == ".." { return .invalid(L("名字不能是点")) }
        if name.contains("/") || name.contains(":") { return .invalid(L("名字里不能有 / 或 :")) }
        if name.utf8.count > 255 { return .invalid(L("名字太长了")) }
        return .ok
    }

    // MARK: 执行

    /// 把预览里要改的真的改掉。先全部挪到临时名，再改成新名：中途任何一个失败，那一个退回原名，其它照常。
    /// 成功的 `原路径 → 新路径` 返回给调用方写进撤销记录。
    public static func apply(_ items: [RenameItem], fileManager fm: FileManager = .default) -> RenameResult {
        var result = RenameResult()
        struct Staged { let item: RenameItem; let temp: URL }
        var staged: [Staged] = []
        let tag = UUID().uuidString.prefix(8)
        for (i, item) in items.enumerated() where item.willRename {
            let temp = item.source.deletingLastPathComponent().appendingPathComponent(".zapthen-rename-\(tag)-\(i)")
            do { try fm.moveItem(at: item.source, to: temp); staged.append(Staged(item: item, temp: temp)) } catch { result.failed += 1 }
        }
        for s in staged {
            let dest = s.item.source.deletingLastPathComponent().appendingPathComponent(s.item.newName)
            do {
                try fm.moveItem(at: s.temp, to: dest)
                result.renamed += 1
                result.moves.append(RenameMove(from: s.item.source.path, to: dest.path))
            } catch {
                // 退回原名；原名被占了就留在临时名之外找个不撞的名字
                if (try? fm.moveItem(at: s.temp, to: s.item.source)) == nil {
                    let alt = ImageTools.outputURL(for: s.item.source, suffix: "", ext: s.item.source.pathExtension, exists: { fm.fileExists(atPath: $0.path) })
                    try? fm.moveItem(at: s.temp, to: alt)
                }
                result.failed += 1
            }
        }
        return result
    }

    /// 撤销一批：把 `新路径` 改回 `原路径`。新路径已经没了、或原路径已被别的文件占了的跳过。返回 (撤回几个, 跳过几个)
    public static func undo(_ moves: [RenameMove], fileManager fm: FileManager = .default) -> (restored: Int, skipped: Int) {
        var restored = 0, skipped = 0
        var staged: [(RenameMove, URL)] = []
        let tag = UUID().uuidString.prefix(8)
        let sources = Set(moves.map { $0.to.lowercased() })
        for (i, m) in moves.enumerated().reversed() {
            let to = URL(fileURLWithPath: m.to), from = URL(fileURLWithPath: m.from)
            let occupied = fm.fileExists(atPath: from.path) && !sources.contains(from.path.lowercased())
            guard fm.fileExists(atPath: to.path), !occupied else { skipped += 1; continue }
            let temp = to.deletingLastPathComponent().appendingPathComponent(".zapthen-undo-\(tag)-\(i)")
            if (try? fm.moveItem(at: to, to: temp)) != nil { staged.append((m, temp)) } else { skipped += 1 }
        }
        for (m, temp) in staged {
            let from = URL(fileURLWithPath: m.from)
            if (try? fm.moveItem(at: temp, to: from)) != nil { restored += 1 }
            else { try? fm.moveItem(at: temp, to: URL(fileURLWithPath: m.to)); skipped += 1 }
        }
        return (restored, skipped)
    }
}

/// 撤销记录：每一批改名一条，存在本机的一个 JSON 文件里，重启 App 之后还在。只留最近 10 批。
public struct RenameJournal {
    public struct Batch: Codable, Equatable, Sendable {
        public let id: String
        public let date: Date
        public let moves: [RenameMove]
    }
    public static let keep = 10
    private let file: URL
    private let fm: FileManager

    public init(directory: URL, fileManager: FileManager = .default) {
        self.file = directory.appendingPathComponent("rename-journal.json")
        self.fm = fileManager
    }

    public func load() -> [Batch] {
        guard let d = try? Data(contentsOf: file) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([Batch].self, from: d)) ?? []
    }

    private func save(_ batches: [Batch]) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        try? fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? enc.encode(batches) { try? d.write(to: file, options: .atomic) }
    }

    @discardableResult
    public func record(_ moves: [RenameMove], at date: Date = Date()) -> Batch? {
        guard !moves.isEmpty else { return nil }
        let b = Batch(id: UUID().uuidString, date: date, moves: moves)
        save(Array((load() + [b]).suffix(Self.keep)))
        return b
    }

    public var latest: Batch? { load().last }

    /// 撤销最近一批并把它从记录里划掉
    public func undoLatest() -> (restored: Int, skipped: Int)? {
        var all = load()
        guard let b = all.popLast() else { return nil }
        let r = BatchRename.undo(b.moves, fileManager: fm)
        save(all)
        return r
    }
}

/// 预览窗口的状态：规则一改，预览立刻变
@MainActor
public final class BatchRenameModel: ObservableObject {
    @Published public var rule = RenameRule()
    @Published public private(set) var message: String?
    @Published public private(set) var canUndo: Bool
    /// 已经改过名：原路径不在了，预览收起，只留结果与「撤销」
    @Published public private(set) var applied = false
    public let urls: [URL]
    private let journal: RenameJournal
    public var onRenamed: ((Int) -> Void)?
    public var onUndone: (() -> Void)?
    public var onClose: (() -> Void)?

    public init(urls: [URL], journal: RenameJournal) {
        self.urls = Array(urls.prefix(BatchRename.maxFiles))
        self.journal = journal
        self.canUndo = journal.latest != nil
    }

    public var items: [RenameItem] { BatchRename.plan(urls, rule: rule) }
    public var changeCount: Int { items.filter(\.willRename).count }

    public func apply() {
        let plan = items
        let r = BatchRename.apply(plan)
        journal.record(r.moves)
        canUndo = journal.latest != nil
        message = r.failed == 0 ? L("已改名 %lld 个，可以撤销", r.renamed) : L("已改名 %1$lld 个，%2$lld 个没改成", r.renamed, r.failed)
        applied = r.renamed > 0
        if r.renamed > 0 { onRenamed?(r.renamed) }
    }

    public func undo() {
        guard let r = journal.undoLatest() else { message = L("没有可以撤销的改名"); return }
        canUndo = journal.latest != nil
        message = r.skipped == 0 ? L("已撤销，%lld 个文件改回原名", r.restored) : L("已撤销 %1$lld 个，%2$lld 个因为文件已被移动或占用而跳过", r.restored, r.skipped)
        applied = false
        onUndone?()
    }
}
