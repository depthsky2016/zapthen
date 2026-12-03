import Foundation
import CryptoKit
import ItemsCore

// 卡 19：同步引擎和本机数据之间的适配层——把本机的片段 / 常用入口 / 设置 / 自定义动作 / 笔记 / 摘录读成统一的"记录"，
// 也把从别的 Mac 来的记录写回本机。引擎（SyncEngine）只和这一层说话，不直接碰各张表。

public struct SyncEnvironment {
    public var store: Store
    public var defaults: UserDefaults
    public var vault: SecretVault
    public var actionStore: ActionConfigStore
    public var deviceID: String
    public var deviceName: String
    public var appVersion: String
    public var now: () -> Date
    /// 自己的日志加起来超过这个字节数就写快照、清旧文件
    public var rolloverBytes: Int

    public init(store: Store, defaults: UserDefaults = .standard, vault: SecretVault = KeychainVault(),
                actionStore: ActionConfigStore = ActionConfigStore(), deviceID: String, deviceName: String,
                appVersion: String = "", now: @escaping () -> Date = { Date() }, rolloverBytes: Int = 2_000_000) {
        self.store = store; self.defaults = defaults; self.vault = vault; self.actionStore = actionStore
        self.deviceID = deviceID; self.deviceName = deviceName; self.appVersion = appVersion; self.now = now
        self.rolloverBytes = rolloverBytes
    }
}

/// 本机一条记录现在的样子
struct LocalRec {
    var data: JSONValue
    var hash: String
    /// 记录自己带的"最后修改时间"（片段、笔记有；设置、入口没有）
    var rowUpdated: Double?
    /// 附件：日志里的文件名 → 本机文件
    var blobSources: [String: URL] = [:]

    init(data: JSONValue, rowUpdated: Double? = nil, blobSources: [String: URL] = [:]) {
        self.data = data; self.hash = data.digest; self.rowUpdated = rowUpdated; self.blobSources = blobSources
    }
}

enum ApplyOutcome: Equatable { case done, blocked }

/// 附件内容放在 `blobs/<sha256>.<ext>`，写过不再改
struct SyncBlobs {
    let dir: URL
    func url(_ name: String) -> URL { dir.appendingPathComponent(name) }
    func has(_ name: String) -> Bool { FileManager.default.fileExists(atPath: url(name).path) && !SyncPlaceholder.isDataless(url(name)) }

    /// 先写成 .partial 再改名，别的 Mac 读到的永远是完整文件
    func put(from src: URL, name: String) throws {
        let dst = url(name)
        guard !FileManager.default.fileExists(atPath: dst.path) else { return }
        let tmp = dir.appendingPathComponent(name + ".partial")
        try? FileManager.default.removeItem(at: tmp)
        try FileManager.default.copyItem(at: src, to: tmp)
        try FileManager.default.moveItem(at: tmp, to: dst)
    }
}

final class SyncLocal {
    let env: SyncEnvironment
    var store: Store { env.store }
    private var shaCache: [String: (size: Int, mtime: Double, sha: String)] = [:]
    let blobs: SyncBlobs
    private let entries: PinnedEntryStore

    init(env: SyncEnvironment, blobsDir: URL) {
        self.env = env
        self.blobs = SyncBlobs(dir: blobsDir)
        self.entries = PinnedEntryStore(defaults: env.defaults)
    }

    static func key(_ t: SyncTable, _ id: String) -> String { t.rawValue + "/" + id }

    /// 冲突副本只留在产生它的那台 Mac 上（标题里的"来自某某的版本"按本机语言写），不再往日志里发
    static let localOnlyKey = "syncLocal"

    // MARK: 读（本机 → 记录）

    /// 读库失败就抛出——绝不能把"没读到"当成"用户全删了"发出去
    func scanAll() throws -> [String: LocalRec] {
        var out: [String: LocalRec] = [:]
        for r in try store.snippetsIncludingDeleted() where !r.deleted { out[Self.key(.snippet, r.id)] = snippetRec(r) }
        for e in entries.loadAll() where !e.isLocalOnly { out[Self.key(.entry, e.id)] = entryRec(e) }
        for k in SyncSettings.defaultsKeys.keys { if let v = SyncSettings.read(k, defaults: env.defaults) { out[Self.key(.setting, k)] = LocalRec(data: .object(["v": v])) } }
        let cfg = env.actionStore.load()
        for (id, v) in actionPrefs(cfg) { out[Self.key(.setting, id)] = LocalRec(data: .object(["v": v])) }
        for c in cfg.custom { out[Self.key(.action, c.id)] = actionRec(c) }
        for it in try store.items.all(kinds: [.note, .excerpt]) where it.extra[Self.localOnlyKey] == nil {
            out[Self.key(it.kind == .note ? .note : .excerpt, it.id)] = itemRec(it)
        }
        return out
    }

    func read(_ t: SyncTable, _ id: String) -> LocalRec? {
        switch t {
        case .snippet: return ((try? store.snippetsIncludingDeleted()) ?? []).first { $0.id == id && !$0.deleted }.map(snippetRec)
        case .entry: return entries.loadAll().first { $0.id == id && !$0.isLocalOnly }.map(entryRec)
        case .setting:
            if SyncSettings.defaultsKeys[id] != nil { return SyncSettings.read(id, defaults: env.defaults).map { LocalRec(data: .object(["v": $0])) } }
            return actionPrefs(env.actionStore.load())[id].map { LocalRec(data: .object(["v": $0])) }
        case .action: return env.actionStore.load().custom.first { $0.id == id }.map(actionRec)
        case .note, .excerpt:
            guard let it = try? store.items.item(id: id), it.kind == (t == .note ? .note : .excerpt), it.extra[Self.localOnlyKey] == nil else { return nil }
            return itemRec(it)
        }
    }

    private func snippetRec(_ r: SnippetRecord) -> LocalRec {
        var o: [String: JSONValue] = ["title": .string(r.title), "secret": .bool(r.isSecret), "pinned": .bool(r.pinned), "order": .number(Double(r.order))]
        if !r.isSecret {                         // 密钥片段：只有名称，没有正文、没有缩写
            o["body"] = .string(r.body)
            if let a = r.abbr { o["abbr"] = .string(a) }
        }
        return LocalRec(data: .object(o), rowUpdated: r.updated)
    }

    /// 卡 53：要哪个版本起的 Zapthen 才显示得了这条记录（nil = 一开始就有，谁都能显示）。
    /// 比它老的 Mac 收到这条存不进去，它发来的删除只能是回声。新加记录种类时在这里补一行
    static func minAppVersion(_ t: SyncTable, data: JSONValue) -> String? {
        switch t {
        case .entry: return data["kind"]?.stringValue == PinnedEntry.Kind.feature.rawValue ? "0.30.0" : nil
        default: return nil
        }
    }

    /// 点分版本号比大小；认不出（如单测里的 "sandbox"）返回 nil
    static func isVersion(_ a: String, olderThan b: String) -> Bool? {
        func parts(_ s: String) -> [Int]? {
            let p = s.split(separator: ".").map { Int($0) }
            return p.isEmpty || p.contains(nil) ? nil : p.compactMap { $0 }
        }
        guard let x = parts(a), let y = parts(b) else { return nil }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l < r }
        }
        return false
    }

    private func entryRec(_ e: PinnedEntry) -> LocalRec {
        LocalRec(data: .object(["kind": .string(e.kind.rawValue), "name": .string(e.name), "value": .string(e.value)]))
    }

    private func actionPrefs(_ cfg: ActionConfig) -> [String: JSONValue] {
        let d = ActionConfig.default.normalized()
        var out: [String: JSONValue] = [:]
        if cfg.order != d.order { out["actions.order"] = .array(cfg.order.map(JSONValue.string)) }
        if cfg.hidden != d.hidden { out["actions.hidden"] = .array(cfg.hidden.map(JSONValue.string)) }
        if cfg.smartRanking != d.smartRanking { out["actions.smartRanking"] = .bool(cfg.smartRanking) }
        if cfg.barCount != d.barCount { out["actions.barCount"] = .number(Double(cfg.barCount)) }
        return out
    }

    private func actionRec(_ c: CustomAction) -> LocalRec {
        var c = c
        c.params = c.params.map { p in
            var p = p
            if SyncSettings.isSecretParamName(p.name) { p.value = "" }
            return p
        }
        return LocalRec(data: JSONValue.of(c) ?? .null)
    }

    private func itemRec(_ it: ItemRecord) -> LocalRec {
        var o: [String: JSONValue] = ["created": .number(it.created.timeIntervalSince1970),
                                      "tags": .array(it.tags.map(JSONValue.string)),
                                      "extra": .object(it.extra.mapValues(JSONValue.string))]
        if let v = it.title { o["title"] = .string(v) }
        if let v = it.url { o["url"] = .string(v) }
        if let v = it.app { o["app"] = .string(v) }
        if let v = it.appName { o["appName"] = .string(v) }
        var atts: [JSONValue] = []
        var sources: [String: URL] = [:]
        var text = it.text
        for a in it.attachments {
            let url = env.store.items.baseDirectory.appendingPathComponent(a.path)
            guard let sha = sha256(of: url) else { continue }
            let name = sha + "." + Self.cleanExt(url.pathExtension)
            var ao: [String: JSONValue] = ["n": .string(name), "type": .string(a.type), "size": .number(Double(a.size))]
            if let w = a.width { ao["w"] = .number(Double(w)) }
            if let h = a.height { ao["h"] = .number(Double(h)) }
            atts.append(.object(ao))
            sources[name] = url
            // 0.21.0：正文里 `![](attachments/…)` 的本机路径换成与设备无关的 `blob:<文件名>`，别的 Mac 收到后再换成它自己的路径
            text = text.replacingOccurrences(of: "](" + a.path + ")", with: "](blob:" + name + ")")
        }
        o["text"] = .string(text)
        o["att"] = .array(atts)
        return LocalRec(data: .object(o), rowUpdated: it.updated.timeIntervalSince1970, blobSources: sources)
    }

    static func cleanExt(_ e: String) -> String {
        let s = e.lowercased().filter { $0.isLetter || $0.isNumber }
        return s.isEmpty ? "bin" : String(s.prefix(8))
    }

    private func sha256(of url: URL) -> String? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        guard let size = (attrs?[.size] as? NSNumber)?.intValue, let m = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 else { return nil }
        if let c = shaCache[url.path], c.size == size, c.mtime == m { return c.sha }
        guard let data = try? Data(contentsOf: url) else { return nil }
        let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        shaCache[url.path] = (size, m, sha)
        return sha
    }

    // MARK: 写（记录 → 本机）

    /// 把别的 Mac 的一条 upsert 写进本机。附件还没到时返回 .blocked，什么都不动。
    func applyUpsert(table: SyncTable, id: String, data: JSONValue, version: SyncVersion, allowMissingBlobs: Bool = false) -> ApplyOutcome {
        switch table {
        case .snippet: applySnippet(id: id, data: data, version: version)
        case .entry: applyEntry(id: id, data: data)
        case .setting: applySetting(id: id, data: data)
        case .action: applyAction(id: id, data: data)
        case .note, .excerpt: return applyItem(table: table, id: id, data: data, version: version, allowMissingBlobs: allowMissingBlobs)
        }
        return .done
    }

    func applyDelete(table: SyncTable, id: String, version: SyncVersion) {
        switch table {
        case .snippet:
            if let old = ((try? store.snippetsIncludingDeleted()) ?? []).first(where: { $0.id == id }), !old.deleted {
                env.vault.delete(SnippetService.vaultAccount(id))
                var r = old; r.deleted = true; r.body = ""; r.abbr = nil; r.updated = version.u
                try? store.putSnippetRaw(r)
                NotificationCenter.default.post(name: SnippetService.didChange, object: nil)
            }
        case .entry:
            entries.saveAll(entries.loadAll().filter { $0.id != id })
        case .setting:
            if SyncSettings.defaultsKeys[id] != nil { SyncSettings.reset(id, defaults: env.defaults) }
            else { mutateConfig { cfg in Self.resetPref(&cfg, id) } }
        case .action:
            mutateConfig { $0.custom.removeAll { $0.id == id } }
        case .note, .excerpt:
            if let it = try? store.items.item(id: id), it.kind == (table == .note ? .note : .excerpt) { store.deleteItem(id: id) }
        }
    }

    private func applySnippet(id: String, data: JSONValue, version: SyncVersion) {
        guard let title = data["title"]?.stringValue else { return }
        let secret = data["secret"]?.boolValue ?? false
        let existing = ((try? store.snippetsIncludingDeleted()) ?? []).first { $0.id == id }
        var abbr = secret ? nil : data["abbr"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        if let a = abbr {
            // 缩写撞了：id 小的留着，大的这一条去掉缩写（两台 Mac 算出同一个结果）
            let clash = ((try? store.snippets()) ?? []).first { $0.id != id && $0.abbr == a }
            if let clash {
                if id < clash.id {
                    var c = clash; c.abbr = nil
                    try? store.putSnippetRaw(c)           // 本机的改动，下一轮会当作新改的发出去
                } else { abbr = nil }
            }
        }
        let wasSecret = existing?.isSecret ?? false
        if wasSecret && !secret { env.vault.delete(SnippetService.vaultAccount(id)) }
        if !wasSecret && secret, let old = existing, !old.deleted, !old.body.isEmpty, env.vault.get(SnippetService.vaultAccount(id)) == nil {
            env.vault.set(old.body, account: SnippetService.vaultAccount(id))        // 本机原来的明文正文搬进钥匙串，不丢
        }
        let rec = SnippetRecord(id: id, title: title, body: secret ? "" : (data["body"]?.stringValue ?? ""), isSecret: secret,
                                pinned: data["pinned"]?.boolValue ?? true, order: Int(data["order"]?.numberValue ?? 0),
                                abbr: abbr, updated: version.u, deleted: false)
        try? store.putSnippetRaw(rec)
        NotificationCenter.default.post(name: SnippetService.didChange, object: nil)
    }

    private func applyEntry(id: String, data: JSONValue) {
        guard let kind = data["kind"]?.stringValue.flatMap(PinnedEntry.Kind.init(rawValue:)),
              let name = data["name"]?.stringValue, let value = data["value"]?.stringValue else { return }
        let e = PinnedEntry(id: id, kind: kind, name: name, value: value)
        guard e.isValid else { return }
        var list = entries.loadAll()
        if let i = list.firstIndex(where: { $0.id == id }) { list[i] = e } else { list.append(e) }
        entries.saveAll(list)
    }

    private func applySetting(id: String, data: JSONValue) {
        guard SyncSettings.isSyncable(id), let v = data["v"] else { return }
        if SyncSettings.defaultsKeys[id] != nil { SyncSettings.write(id, v, defaults: env.defaults); return }
        mutateConfig { cfg in
            switch id {
            case "actions.order": if let a = v.stringArray { cfg.order = a }
            case "actions.hidden": if let a = v.stringArray { cfg.hidden = a }
            case "actions.smartRanking": if let b = v.boolValue { cfg.smartRanking = b }
            case "actions.barCount": if let n = v.numberValue { cfg.barCount = Int(n) }
            default: break
            }
        }
    }

    private func applyAction(id: String, data: JSONValue) {
        guard var remote = data.decoded(CustomAction.self), remote.id == id, id.hasPrefix(ActionID.customPrefix) else { return }
        mutateConfig { cfg in
            if let i = cfg.custom.firstIndex(where: { $0.id == id }) {
                // 密钥类参数的值不在日志里，沿用本机原来填的
                let old = cfg.custom[i]
                remote.params = remote.params.map { p in
                    var p = p
                    if SyncSettings.isSecretParamName(p.name), p.value.isEmpty, let o = old.params.first(where: { $0.name == p.name }) { p.value = o.value }
                    return p
                }
                cfg.custom[i] = remote
            } else { cfg.custom.append(remote) }
        }
    }

    private func mutateConfig(_ f: (inout ActionConfig) -> Void) {
        var cfg = env.actionStore.load()
        f(&cfg)
        env.actionStore.save(cfg)
    }

    private static func resetPref(_ cfg: inout ActionConfig, _ id: String) {
        let d = ActionConfig.default.normalized()
        switch id {
        case "actions.order": cfg.order = d.order
        case "actions.hidden": cfg.hidden = d.hidden
        case "actions.smartRanking": cfg.smartRanking = d.smartRanking
        case "actions.barCount": cfg.barCount = d.barCount
        default: break
        }
    }

    private func applyItem(table: SyncTable, id: String, data: JSONValue, version: SyncVersion, allowMissingBlobs: Bool = false) -> ApplyOutcome {
        let kind: ItemKind = table == .note ? .note : .excerpt
        if let old = try? store.items.item(id: id), old.kind != kind { return .done }       // 同 id 已经是别的类型，不碰
        let atts = data["att"]?.arrayValue ?? []
        let old = (try? store.items.item(id: id))?.attachments ?? []
        var reuse: [String: ItemAttachment] = [:]               // 本机已有的附件：文件名（哈希.扩展名）→ 附件
        for a in old {
            let url = store.items.baseDirectory.appendingPathComponent(a.path)
            if let sha = sha256(of: url) { reuse[sha + "." + Self.cleanExt(url.pathExtension)] = a }
        }
        // 先确认所有需要的附件都到了，没到就整条先不动
        if !allowMissingBlobs { for a in atts { if let n = a["n"]?.stringValue, reuse[n] == nil, !blobs.has(n) { return .blocked } } }

        let created = Date(timeIntervalSince1970: data["created"]?.numberValue ?? version.u)
        var newAtts: [ItemAttachment] = []
        var pathByBlob: [String: String] = [:]
        for a in atts {
            guard let n = a["n"]?.stringValue else { continue }
            if let have = reuse[n] { newAtts.append(have); pathByBlob[n] = have.path; continue }
            guard let copied = copyBlobIn(name: n, type: a["type"]?.stringValue ?? "application/octet-stream",
                                          w: a["w"]?.numberValue.map(Int.init), h: a["h"]?.numberValue.map(Int.init), created: created) else {
                if allowMissingBlobs { continue }
                return .blocked
            }
            newAtts.append(copied)
            pathByBlob[n] = copied.path
        }
        var bodyText = data["text"]?.stringValue ?? ""
        for (n, path) in pathByBlob { bodyText = bodyText.replacingOccurrences(of: "](blob:" + n + ")", with: "](" + path + ")") }
        let rec = ItemRecord(id: id, kind: kind, text: bodyText, attachments: newAtts,
                             app: data["app"]?.stringValue, appName: data["appName"]?.stringValue, url: data["url"]?.stringValue,
                             title: data["title"]?.stringValue, created: created, updated: Date(timeIntervalSince1970: version.u),
                             tags: data["tags"]?.stringArray ?? [],
                             extra: (data["extra"]?.objectValue ?? [:]).compactMapValues(\.stringValue))
        try? store.items.put(rec)
        let kept = Set(newAtts.map(\.path))
        AttachmentStore(root: store.items.baseDirectory).remove(old.filter { !kept.contains($0.path) })
        return .done
    }

    private func copyBlobIn(name: String, type: String, w: Int?, h: Int?, created: Date) -> ItemAttachment? {
        let ext = (name as NSString).pathExtension
        let c = Calendar.current.dateComponents([.year, .month], from: created)
        let rel = String(format: "attachments/%04d-%02d", c.year ?? 1970, c.month ?? 1)
        let dir = store.items.baseDirectory.appendingPathComponent(rel, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let file = UUID().uuidString.lowercased() + "." + ext
            let dst = dir.appendingPathComponent(file)
            try FileManager.default.copyItem(at: blobs.url(name), to: dst)
            let size = (try? FileManager.default.attributesOfItem(atPath: dst.path)[.size] as? NSNumber)??.intValue ?? 0
            return ItemAttachment(path: rel + "/" + file, type: type, size: size, width: w, height: h)
        } catch { return nil }
    }

    /// 笔记冲突：把落败的那一版另存成一条新笔记。id 由"哪条笔记 + 落败版本"算出，两台 Mac 算出同一个 id，不会各存一份。
    /// 返回 true = 新建了；false = 已经有了或附件还没到。
    @discardableResult
    func writeConflictCopy(of noteID: String, table: SyncTable, loser: JSONValue, loserVersion: SyncVersion, loserDeviceName: String) -> Bool {
        let copyID = "conflict-" + String(SHA256.hash(data: Data((noteID + "|" + loserVersion.text).utf8)).map { String(format: "%02x", $0) }.joined().prefix(24))
        if (try? store.items.item(id: copyID)) != nil { return false }
        guard var o = loser.objectValue else { return false }
        let label = L("（来自 %@ 的版本）", loserDeviceName)
        o["text"] = .string(label + "\n\n" + (loser["text"]?.stringValue ?? ""))
        var extra = o["extra"]?.objectValue ?? [:]
        extra[Self.localOnlyKey] = .string("1")
        o["extra"] = .object(extra)
        let ver = SyncVersion(u: loserVersion.u, d: loserVersion.d)
        return applyItem(table: table, id: copyID, data: .object(o), version: ver) == .done
    }

    /// 发出前把这条记录带的附件放进 blobs/
    func publishBlobs(_ rec: LocalRec) throws {
        for (name, src) in rec.blobSources { try blobs.put(from: src, name: name) }
    }
}
