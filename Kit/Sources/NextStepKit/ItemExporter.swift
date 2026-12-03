import Foundation
import ItemsCore

// 卡 14：每日 Markdown 导出。每天第一次启动或零点后首次空闲时，把前一天的条目写成
// `~/Library/Application Support/Zapthen/export/YYYY-MM-DD.md`（按类型分节，每条带时间、出处链接、App，附件写相对路径）。
// 幂等：当天已经跑过不再跑，已有的日期文件不覆盖；保留 90 天。不写 ~/Documents（会触发系统的文件夹访问授权框）。
public struct ItemExporter {
    public static let keepDays = 90
    /// 漏跑时最多往回补几天
    public static let lookbackDays = 7

    let db: ItemsDB
    public let directory: URL
    let calendar: Calendar
    /// 写进导出文件的条目类型；写到云盘时只放笔记与摘录（剪贴板历史、选中记录不出本机）
    let kinds: Set<ItemKind>

    public init(db: ItemsDB, directory: URL? = nil, calendar: Calendar = .current, kinds: Set<ItemKind> = Set(ItemKind.allCases)) {
        self.db = db
        self.directory = directory ?? db.baseDirectory.appendingPathComponent("export", isDirectory: true)
        self.calendar = calendar
        self.kinds = kinds
    }

    func dayString(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = calendar.timeZone; f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    public func fileURL(for day: Date) -> URL { directory.appendingPathComponent(dayString(day) + ".md") }

    /// 导出某一天（当天没有条目就不写文件）。返回写出的文件
    @discardableResult
    public func export(day: Date) throws -> URL? {
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start)!
        let items = try db.between(start, end).filter { kinds.contains($0.kind) }
        guard !items.isEmpty else { return nil }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = fileURL(for: day)
        try markdown(day: start, items: items).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// 每天跑一次：补导出前几天缺的文件、清掉 90 天前的。返回这次新写出的文件
    @discardableResult
    public func runDaily(now: Date = Date()) -> [URL] {
        let today = dayString(now)
        guard db.meta(ItemsDB.MetaKey.exportLastRun) != today else { return [] }
        var written: [URL] = []
        for back in 1...Self.lookbackDays {
            guard let day = calendar.date(byAdding: .day, value: -back, to: now) else { continue }
            if FileManager.default.fileExists(atPath: fileURL(for: day).path) { continue }
            if let url = try? export(day: day) { written.append(url) }
        }
        prune(now: now)
        try? db.setMeta(ItemsDB.MetaKey.exportLastRun, today)
        return written
    }

    func prune(now: Date) {
        guard let cutoff = calendar.date(byAdding: .day, value: -Self.keepDays, to: calendar.startOfDay(for: now)) else { return }
        let cutoffName = dayString(cutoff)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for n in names where n.count == 13 && n.hasSuffix(".md") && String(n.prefix(10)) < cutoffName {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(n))
        }
    }

    // MARK: 格式

    func markdown(day: Date, items: [ItemRecord]) -> String {
        let timeFmt = DateFormatter()
        timeFmt.locale = Locale(identifier: "en_US_POSIX"); timeFmt.timeZone = calendar.timeZone; timeFmt.dateFormat = "HH:mm"
        var out = "# Zapthen · \(dayString(day))\n"
        let order: [(ItemKind, String)] = [(.note, L("笔记")), (.excerpt, L("摘录")), (.clip, L("复制过的文字")), (.selection, L("选中后的动作"))]
        for (kind, label) in order {
            let group = items.filter { $0.kind == kind }
            guard !group.isEmpty else { continue }
            out += "\n## \(label) (\(group.count))\n"
            for it in group {
                var head = "- **\(timeFmt.string(from: it.created))**"
                if let app = it.appName ?? it.app { head += " · \(app)" }
                if let url = it.url {
                    let title = (it.title?.isEmpty == false ? it.title! : (it.site ?? url))
                        .replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
                    head += " · [\(title)](\(url.replacingOccurrences(of: ")", with: "%29")))"
                } else if let title = it.title, !title.isEmpty {
                    head += " · \(title)"
                }
                if kind == .selection, let action = it.extra["action"] { head += " · \(action)" }
                out += head + "\n"
                for line in it.text.split(separator: "\n", omittingEmptySubsequences: false) {
                    out += line.isEmpty ? "  >\n" : "  > \(line)\n"
                }
                for a in it.attachments { out += "  ![](../\(a.path))\n" }
                if !it.tags.isEmpty { out += "  " + it.tags.map { "#" + $0.replacingOccurrences(of: " ", with: "_") }.joined(separator: " ") + "\n" }
            }
        }
        return out
    }
}
