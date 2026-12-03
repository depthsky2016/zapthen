import Foundation
import SQLite3
import ItemsCore

// 卡 14：积累层的写入点。旧表（clips / selections）照旧，这里在原有写入点旁边同时写一条条目。
// 所有写入失败都只记日志、不影响原有流程。日志只写类别与有无，不写内容、标题、网址。

public struct PageRef: Equatable, Sendable {
    public var title: String?
    public var url: String?
    public init(title: String?, url: String?) { self.title = title; self.url = url }
}

extension Store {
    /// 剪贴板历史写了一条之后：同时记一条 clip 条目（同文只挪到最新）。返回条目 id；被隐私规则挡掉 / 失败返回 nil
    @discardableResult
    public func recordClipItem(text: String, app: String?, at date: Date = Date()) -> String? {
        guard ItemPolicy.allows(text: text, app: app, excluded: excludedApps()) else { return nil }
        do { return try items.upsertClip(text: text, app: app, appName: ItemPolicy.appName(app), at: date).id }
        catch { Log.error("items", "写剪贴板条目失败 \(error)"); return nil }
    }

    /// 卡 15：剪贴板图片写了一条之后：同时记一条 clip 条目（附件 = 原图，同一张图只挪到最新）。返回条目 id；失败返回 nil
    @discardableResult
    public func recordClipImageItem(_ image: ClipImage, text: String = "", app: String?, at date: Date = Date()) -> String? {
        guard ItemPolicy.allowsImage(app: app, excluded: excludedApps()) else { return nil }
        let ext = (image.path as NSString).pathExtension
        let attachment: ItemAttachment? = image.tooLarge ? nil
            : ItemAttachment(path: image.path, type: ClipImageType.fromExtension(ext)?.mime ?? "image/png", size: image.bytes, width: image.width, height: image.height)
        do {
            return try items.upsertClipImage(attachment: attachment, hash: image.hash, bytes: image.bytes, text: text, app: app,
                                             appName: ItemPolicy.appName(app), at: date).id
        } catch { Log.error("items", "写剪贴板图片条目失败 \(error)"); return nil }
    }

    /// 摘录：选中的文字 + 出处。被隐私规则挡掉 / 失败返回 nil
    @discardableResult
    public func recordExcerptItem(text: String, source: Provenance.Source, app: String?, at date: Date = Date()) -> String? {
        guard ItemPolicy.allows(text: text, app: app, excluded: excludedApps()) else { return nil }
        let r = ItemRecord(kind: .excerpt, text: text, app: app, appName: ItemPolicy.appName(app), url: source.url, title: source.title, created: date)
        do { try items.insert(r); return r.id }
        catch { Log.error("items", "写摘录条目失败 \(error)"); return nil }
    }

    /// 选中后用了某个动作的选区（dry 探针不进；摘录动作另有 excerpt 条目，不重复记）。已持锁
    func recordSelectionItemLocked(id: Int64, action: ActionID, rank: Int) {
        guard action != .excerpt else { return }
        var row: (text: String, app: String?, url: String?, ts: Double)?
        try? stepRows("SELECT text, app, url, ts FROM selections WHERE id = ? AND dry = 0", [.int(id)]) { s in
            func str(_ i: Int32) -> String? { sqlite3_column_text(s, i).map { String(cString: $0) } }
            row = (str(0) ?? "", str(1), str(2), sqlite3_column_double(s, 3))
        }
        guard let row, ItemPolicy.allows(text: row.text, app: row.app, excluded: excludedApps()) else { return }
        let r = ItemRecord(kind: .selection, text: row.text, app: row.app, appName: ItemPolicy.appName(row.app), url: row.url,
                           created: Date(timeIntervalSince1970: row.ts), extra: ["action": action.rawValue, "rank": String(rank)])
        do {
            try items.insert(r)
            Telemetry.shared.track(.itemWritten(kind: .selection, hasURL: row.url != nil))
        } catch { Log.error("items", "写选区条目失败 \(error)") }
    }

    /// 存一条笔记。app / 页面是「记的那一刻」的前台 App 与当前页（来自「不弹小条的 App」的不带出处）。附件存成文件、库里只留相对路径。
    @discardableResult
    public func saveNote(_ draft: NoteDraft, app: String?, page: PageRef?, now: Date = Date()) throws -> ItemRecord {
        let hidden = app.map { excludedApps().contains($0) } ?? false
        var attachments: [ItemAttachment] = []
        if let img = draft.image, let a = AttachmentStore(root: items.baseDirectory).save(img, now: now) { attachments = [a] }
        let url = hidden ? nil : (page?.url ?? draft.url)
        let r = ItemRecord(kind: .note, text: draft.text, attachments: attachments, app: hidden ? nil : app,
                           appName: hidden ? nil : ItemPolicy.appName(app), url: url, title: hidden ? nil : page?.title, created: now)
        try items.insert(r)
        return r
    }

    /// 删一条并清掉它的附件文件
    public func deleteItem(id: String) {
        if let it = try? items.item(id: id), it.kind == .clip { deleteClipItem(id: id); return }      // 卡 15：剪贴板条目连历史行和图片文件一起删
        let files = (try? items.delete(id: id)) ?? []
        AttachmentStore(root: items.baseDirectory).remove(files)
    }

    /// 整类清空并清掉附件文件
    public func clearItems(kind: ItemKind) {
        let files = (try? items.deleteAll(kind: kind)) ?? []
        AttachmentStore(root: items.baseDirectory).remove(files)
    }

    /// 启动时调用：首次升级把现有 clips、selections 回填成条目。返回 nil = 之前回填过
    public func backfillItemsIfNeeded() -> (clip: Int, selection: Int, skipped: Int)? {
        var cache: [String: String?] = [:]
        let name: (String) -> String? = { id in
            if let hit = cache[id] { return hit }
            let n = ItemPolicy.appName(id)
            cache[id] = n
            return n
        }
        let excluded = excludedApps()
        do { return try items.backfillLegacy(appName: name, allow: { ItemPolicy.allows(text: $0, app: $1, excluded: excluded) }) }
        catch { Log.error("items", "条目回填失败 \(error)"); return nil }
    }
}
