import Foundation
import ItemsCore

// 卡 19：同步引擎。一次 `syncOnce()` 做四件事：
//   1. 读别的 Mac 的日志（按文件记下读到的字节偏移，只读没读过的行），按版本从旧到新排好，逐条合并进本机；
//   2. 把本机和"上次同步时的样子"（sync_state）比，新改的、新建的、删掉的，各写一行进自己的日志；
//   3. 日志太大就写一份快照、清掉旧文件；
//   4. 报告这一轮的结果。
// 每台 Mac 只写自己的目录，所以云盘客户端不会产生冲突副本。格式全文：docs/sync-format.md。

public extension Notification.Name {
    /// 从别的 Mac 合并了东西进本机（设置页、动作页据此重读）
    static let zapthenSyncDidApply = Notification.Name("zapthenSyncDidApply")
}

public final class SyncEngine {
    /// 所选文件夹下的目录：人能读的笔记 / 摘录 / 片段在这里，合并用的数据放在里面的隐藏目录 `.zapthen/`
    public static let folderName = "Zapthen"
    public static let dataFolderName = ".zapthen"
    /// 一台 Mac 超过这么久没动静就不再算「活着」（决定哪台 Mac 负责写人能读的文件）
    static let activeWindow: TimeInterval = 14 * 86_400
    /// 墓碑保留多久（再久的离线 Mac 回来，也不会让早已删掉的东西复活）
    static let tombstoneLifetime: TimeInterval = 180 * 86_400
    /// 附件迟迟不到，超过这个时间就先不带附件把那条合并进来
    static let blobWait: TimeInterval = 48 * 3600

    public let env: SyncEnvironment
    public let location: URL
    public var root: URL { location.appendingPathComponent(Self.folderName, isDirectory: true) }
    public var dataRoot: URL { root.appendingPathComponent(Self.dataFolderName, isDirectory: true) }
    public static func dataRoot(of location: URL) -> URL {
        location.appendingPathComponent(folderName, isDirectory: true).appendingPathComponent(dataFolderName, isDirectory: true)
    }
    var myDir: URL { dataRoot.appendingPathComponent("devices", isDirectory: true).appendingPathComponent(env.deviceID, isDirectory: true) }
    private var activeIDs: Set<String> = []
    private var counts: (notes: Int, snippets: Int, excerpts: Int) = (0, 0, 0)
    private var mirrorChecked = false
    private var local: SyncLocal
    private var state: [String: SyncStateRow] = [:]
    private var deviceNames: [String: String] = [:]
    /// 卡 53：别的 Mac 名片上的 App 版本（判断它能不能看到某种记录；它看不到的东西，它发来的删除只能是回声）
    private var deviceApps: [String: String] = [:]
    private var report = SyncReport()
    private var lastSyncU: Double = 0

    public init(env: SyncEnvironment, location: URL) {
        self.env = env
        self.location = location
        self.local = SyncLocal(env: env, blobsDir: Self.dataRoot(of: location).appendingPathComponent("blobs", isDirectory: true))
    }

    // MARK: 一轮

    @discardableResult
    public func syncOnce() -> SyncReport {
        report = SyncReport()
        activeIDs = []
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: location.path, isDirectory: &isDir), isDir.boolValue else { return fail(.folderMissing) }
        do {
            try fm.createDirectory(at: myDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: local.blobs.dir, withIntermediateDirectories: true)
        } catch { return fail(.notWritable) }
        guard fm.isWritableFile(atPath: myDir.path) else { return fail(.notWritable) }

        // 卡 53：这台 Mac 上一轮同步的时间。常用入口 / 设置 / 动作没有自己的修改时间，清过同步状态（重新选文件夹）后拿它当本机版本，
        // 否则本机版本算成 0，云盘里任何一条旧记录都能把本机现有的覆盖掉；全新的 Mac 没有这个值，照旧采用云盘里的
        lastSyncU = env.store.items.meta("sync.last").flatMap(Double.init) ?? 0
        state = Dictionary(env.store.syncStateRows().map { (SyncLocal.key(SyncTable(rawValue: $0.table) ?? .setting, $0.id), $0) }, uniquingKeysWith: { _, b in b })
        report.firstRun = state.isEmpty && env.store.syncFileOffsets().isEmpty

        let incoming = readRemotes()
        applyIncoming(incoming)

        do { try emitLocalChanges() } catch let e as SyncEmitError {
            return fail(e == .notWritable ? .notWritable : .other)
        } catch { return fail(.other) }

        rolloverIfNeeded()
        do { try writeDeviceCard() } catch { return fail(.notWritable) }
        let writer = ([env.deviceID] + Array(activeIDs)).min() == env.deviceID
        report.isWriter = writer
        if writer { report.mirrorWritten = CloudMirror(root: root, store: env.store, defaults: env.defaults, now: env.now).run(force: !mirrorChecked || report.appliedOps + report.wroteOps > 0); mirrorChecked = true }
        try? env.store.items.setMeta("sync.last", String(env.now().timeIntervalSince1970))
        if report.appliedOps > 0 { NotificationCenter.default.post(name: .zapthenSyncDidApply, object: nil) }
        return report
    }

    private func fail(_ f: SyncFailure) -> SyncReport {
        report.ok = false; report.failure = f
        return report
    }

    private func writeDeviceCard() throws {
        let card = SyncDeviceCard(id: env.deviceID, name: env.deviceName, app: env.appVersion, format: SyncOp.currentFormat,
                                  notes: counts.notes, snippets: counts.snippets, excerpts: counts.excerpts)
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys, .prettyPrinted]
        let data = try enc.encode(card)
        let url = myDir.appendingPathComponent("device.json")
        if let old = try? Data(contentsOf: url), old == data { return }         // 没变就不写，免得每轮都惊动别的 Mac
        try data.write(to: url, options: .atomic)
    }

    // MARK: 读别的 Mac

    private struct Incoming { var op: SyncOp; var dev: String; var file: String; var start: Int64 }

    private func readRemotes() -> [Incoming] {
        let fm = FileManager.default
        let devicesDir = dataRoot.appendingPathComponent("devices", isDirectory: true)
        guard let devs = try? fm.contentsOfDirectory(at: devicesDir, includingPropertiesForKeys: [.isDirectoryKey], options: []) else { return [] }
        let offsets = env.store.syncFileOffsets()
        var out: [Incoming] = []
        var fileEnds: [String: Int64] = [:]           // "dev/file" → 读完这轮后的偏移
        var fileStarts: [String: Int64] = [:]
        for dir in devs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let dev = dir.lastPathComponent
            guard dev != env.deviceID, (try? dir.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
            report.otherDevices += 1
            if let d = try? Data(contentsOf: dir.appendingPathComponent("device.json")), let card = try? JSONDecoder().decode(SyncDeviceCard.self, from: d) {
                deviceNames[dev] = card.name
                deviceApps[dev] = card.app
                report.otherDeviceNames.append(card.name)
            }
            // 最近 14 天动过的才算活着（负责写人能读的文件的那台，从活着的里面挑）
            let newest = ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
                .compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max()
            if newest.map({ env.now().timeIntervalSince($0) < Self.activeWindow }) ?? true { activeIDs.insert(dev) }
            let names = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
            var present = Set<String>()
            for name in names {
                if let real = SyncPlaceholder.realName(ofStub: name) {                 // 旧式 iCloud 占位：触发下载，下一轮再读
                    present.insert(real)
                    if Self.isLogName(real) { SyncPlaceholder.startDownload(dir.appendingPathComponent(real)); report.waiting += 1 }
                    continue
                }
                guard Self.isLogName(name) else { continue }
                present.insert(name)
                let url = dir.appendingPathComponent(name)
                if SyncPlaceholder.isDataless(url) { SyncPlaceholder.startDownload(url); report.waiting += 1; continue }
                let fk = dev + "/" + name
                let start = offsets[fk] ?? 0
                let (ops, end) = readFile(url, from: start)
                for item in ops { out.append(Incoming(op: item.op, dev: dev, file: name, start: item.start)) }
                fileEnds[fk] = end
                fileStarts[fk] = start
            }
            env.store.dropSyncFileOffsets(device: dev, keeping: present)
        }
        // 偏移要等合并完才写进库（中途崩了下一轮重读，合并是幂等的）
        pendingEnds = fileEnds
        pendingStarts = fileStarts
        return out
    }

    private var pendingEnds: [String: Int64] = [:]
    private var pendingStarts: [String: Int64] = [:]

    static func isLogName(_ n: String) -> Bool {
        (n.hasPrefix("ops-") || n.hasPrefix("snapshot-")) && n.hasSuffix(".jsonl")
    }

    /// 从 offset 读到最后一个完整的换行；返回解析出的行和新的偏移
    private func readFile(_ url: URL, from offset: Int64) -> ([(op: SyncOp, start: Int64)], Int64) {
        guard let h = try? FileHandle(forReadingFrom: url) else { return ([], offset) }
        defer { try? h.close() }
        let size = Int64((try? h.seekToEnd()) ?? 0)
        var from = offset
        if from > size { from = 0 }                      // 文件被快照换掉了，从头读（合并是幂等的）
        guard size > from, (try? h.seek(toOffset: UInt64(from))) != nil, let data = try? h.readToEnd(), !data.isEmpty else { return ([], from) }
        guard let lastNL = data.lastIndex(of: 0x0A) else { return ([], from) }       // 最后一行还没写完整
        let complete = data[data.startIndex...lastNL]
        var ops: [(SyncOp, Int64)] = []
        var lineStart = complete.startIndex
        let dec = JSONDecoder()
        while lineStart < complete.endIndex {
            let nl = complete[lineStart...].firstIndex(of: 0x0A) ?? complete.endIndex
            let line = complete[lineStart..<nl]
            let startOffset = from + Int64(lineStart - data.startIndex)
            if !line.isEmpty {
                if let op = try? dec.decode(SyncOp.self, from: Data(line)), op.v <= SyncOp.currentFormat { ops.append((op, startOffset)) }
                else { report.skippedLines += 1 }
            }
            lineStart = nl == complete.endIndex ? nl : complete.index(after: nl)
        }
        return (ops, from + Int64(complete.count))
    }

    // MARK: 合并进本机

    private func applyIncoming(_ incoming: [Incoming]) {
        let sorted = incoming.enumerated().sorted { a, b in
            let va = a.element.op.version, vb = b.element.op.version
            return va != vb ? va < vb : a.offset < b.offset
        }.map(\.element)
        var blocked = Set<String>()
        var rollback: [String: Int64] = [:]
        for inc in sorted {
            let fk = inc.dev + "/" + inc.file
            if blocked.contains(fk) { continue }
            let waited = blockedSince(fk)
            let allow = waited.map { env.now().timeIntervalSince1970 - $0 > Self.blobWait } ?? false
            if apply(inc.op, from: inc.dev, allowMissingBlobs: allow) == .blocked {
                blocked.insert(fk)
                rollback[fk] = min(rollback[fk] ?? inc.start, inc.start)
                if waited == nil { setBlockedSince(fk, env.now().timeIntervalSince1970) }
                report.waiting += 1
            }
        }
        let known = env.store.syncFileOffsets()
        for (fk, end) in pendingEnds {
            if !blocked.contains(fk), blockedSince(fk) != nil { setBlockedSince(fk, nil) }
            let off = rollback[fk] ?? end
            guard off != pendingStarts[fk] || known[fk] == nil else { continue }
            let parts = fk.split(separator: "/", maxSplits: 1).map(String.init)
            if parts.count == 2 { env.store.setSyncFileOffset(device: parts[0], file: parts[1], offset: off) }
        }
    }

    private func blockedSince(_ fk: String) -> Double? {
        guard let v = env.store.items.meta("sync.blocked." + fk), let d = Double(v), d > 0 else { return nil }
        return d
    }

    private func setBlockedSince(_ fk: String, _ t: Double?) { try? env.store.items.setMeta("sync.blocked." + fk, t.map { String($0) } ?? "0") }

    private func putState(_ table: SyncTable, _ id: String, hash: String, version: SyncVersion, base: String?, deleted: Bool) {
        let row = SyncStateRow(table: table.rawValue, id: id, hash: hash, version: version, base: base, deleted: deleted)
        state[SyncLocal.key(table, id)] = row
        env.store.putSyncState(row)
    }

    /// 本机这条记录现在算哪个版本：没改过就是上次同步的版本；改过没发出去的，按它自己的修改时间（没有的按现在）
    private func effectiveVersion(st: SyncStateRow?, rec: LocalRec?, pending: Bool) -> SyncVersion? {
        guard pending else { return st?.version }
        guard let st else { return SyncVersion(u: rec?.rowUpdated ?? lastSyncU, d: env.deviceID) }
        if let ru = rec?.rowUpdated, ru > st.version.u { return SyncVersion(u: ru, d: env.deviceID) }
        return SyncVersion(u: max(env.now().timeIntervalSince1970, st.version.u + 0.001), d: env.deviceID)
    }

    private func apply(_ op: SyncOp, from dev: String, allowMissingBlobs: Bool) -> ApplyOutcome {
        guard let table = op.table else { return .done }
        if table == .setting && !SyncSettings.isSyncable(op.id) { return .done }          // 白名单之外的键，别人写了也不认
        let key = SyncLocal.key(table, op.id)
        let st = state[key]
        let rv = op.version
        if let st, st.version == rv { return .done }
        let lrec = local.read(table, op.id)
        let pending: Bool = st.map { $0.deleted ? lrec != nil : lrec?.hash != $0.hash } ?? (lrec != nil)
        let localVer = effectiveVersion(st: st, rec: lrec, pending: pending)

        switch op.op {
        case .delete:
            // 卡 53：发删除的那台 Mac 的版本根本显示不了这条（如 0.27.0 不认识 0.30.0 才有的「Zapthen 功能」格），
            // 它的删除只可能是「存不进去 → 当成用户删了」的回声，不是用户操作：不删，本机状态也不动
            if let l = lrec, let need = SyncLocal.minAppVersion(table, data: l.data), let app = deviceApps[dev],
               let older = SyncLocal.isVersion(app, olderThan: need), older {
                report.ignoredDeletes += 1
                Log.info("sync", "ignore echo delete t=\(table.rawValue) id=\(op.id.prefix(6)) from=\(dev.prefix(6)) app=\(app) need=\(need)")
                return .done
            }
            guard lrec != nil else {
                putState(table, op.id, hash: "", version: max(rv, st?.version ?? rv), base: op.b, deleted: true)
                return .done
            }
            if localVer == nil || rv > localVer! {
                local.applyDelete(table: table, id: op.id, version: rv)
                if table == .entry { Log.info("pinned", "apply remote delete id=\(op.id.prefix(6)) from=\(dev.prefix(6)) app=\(deviceApps[dev] ?? "?")") }
                putState(table, op.id, hash: "", version: rv, base: op.b, deleted: true)
                report.appliedOps += 1
            }
            return .done

        case .upsert:
            guard let data = op.data, data != .null else { return .done }
            let rh = data.digest
            if let l = lrec, l.hash == rh {                                          // 两边内容一样，只对一下版本
                putState(table, op.id, hash: rh, version: max(rv, st?.version ?? rv), base: op.b, deleted: false)
                return .done
            }
            var wasNew = false
            if lrec == nil {
                if let st, !st.deleted { return .done }                              // 本机刚删了这条还没发出去：保持删除
                if let st, rv <= st.version { return .done }                         // 墓碑比这条新
                wasNew = st == nil
            } else {
                let concurrent = pending || st == nil || op.b != st!.version.text
                if concurrent && table == .note, let l = lrec {
                    return resolveNoteConflict(op: op, data: data, dev: dev, local: l, localVer: localVer, allowMissingBlobs: allowMissingBlobs)
                }
                if let lv = localVer, rv <= lv { return .done }                      // 本机的更新，保留
            }
            if local.applyUpsert(table: table, id: op.id, data: data, version: rv, allowMissingBlobs: allowMissingBlobs) == .blocked { return .blocked }
            // 卡 53：写完读不回来（种类不认识、只存本机的格子……）就不记成「已同步」，否则下一轮扫描发现本机没有，会当成用户删了发一条删除出去
            guard let after = local.read(table, op.id) else {
                Log.info("sync", "skip unstorable upsert t=\(table.rawValue) id=\(op.id.prefix(6)) from=\(dev.prefix(6))")
                return .done
            }
            putState(table, op.id, hash: after.hash, version: rv, base: op.b, deleted: false)
            report.appliedOps += 1
            if wasNew {
                if table == .snippet { report.mergedSnippets += 1 }
                if table == .note || table == .excerpt { report.mergedNotes += 1 }
            }
            return .done
        }
    }

    /// 笔记两边在上次同步之后都改过：后改的留在原位，先改的那一版另存成一条新笔记，谁的字都不丢
    private func resolveNoteConflict(op: SyncOp, data: JSONValue, dev: String, local l: LocalRec, localVer: SyncVersion?, allowMissingBlobs: Bool) -> ApplyOutcome {
        let rv = op.version
        let remoteWins = localVer.map { rv > $0 } ?? true
        if remoteWins {
            try? local.publishBlobs(l)                                               // 本机这一版带的附件先留一份，另存时要用
            let lv = localVer ?? SyncVersion(u: l.rowUpdated ?? 0, d: env.deviceID)
            if local.writeConflictCopy(of: op.id, table: .note, loser: l.data, loserVersion: lv, loserDeviceName: env.deviceName) { report.conflictCopies += 1 }
            if local.applyUpsert(table: .note, id: op.id, data: data, version: rv, allowMissingBlobs: allowMissingBlobs) == .blocked { return .blocked }
            putState(.note, op.id, hash: local.read(.note, op.id)?.hash ?? data.digest, version: rv, base: op.b, deleted: false)
            report.appliedOps += 1
        } else {
            let name = deviceNames[dev] ?? String(dev.prefix(8))
            if local.writeConflictCopy(of: op.id, table: .note, loser: data, loserVersion: rv, loserDeviceName: name) { report.conflictCopies += 1 }
            else if !allowMissingBlobs, let atts = data["att"]?.arrayValue, atts.contains(where: { a in a["n"]?.stringValue.map { !local.blobs.has($0) } ?? false }) { return .blocked }
        }
        return .done
    }

    // MARK: 写自己的日志

    enum SyncEmitError: Error { case notWritable, other }

    private func emitLocalChanges() throws {
        let scan: [String: LocalRec]
        do { scan = try local.scanAll() } catch { throw SyncEmitError.other }
        let now = env.now().timeIntervalSince1970
        counts = (scan.keys.filter { $0.hasPrefix("note/") }.count, scan.keys.filter { $0.hasPrefix("snippet/") }.count, scan.keys.filter { $0.hasPrefix("excerpt/") }.count)
        var ops: [SyncOp] = []
        var states: [(SyncTable, String, SyncStateRow)] = []
        for (k, rec) in scan.sorted(by: { $0.key < $1.key }) {
            let st = state[k]
            if let st, !st.deleted, st.hash == rec.hash { continue }
            guard let (table, id) = Self.split(k) else { continue }
            let u: Double
            if let st { u = (rec.rowUpdated ?? 0) > st.version.u ? rec.rowUpdated! : max(now, st.version.u + 0.001) }
            else { u = rec.rowUpdated ?? now }
            let ver = SyncVersion(u: u, d: env.deviceID)
            do { try local.publishBlobs(rec) } catch { throw SyncEmitError.notWritable }
            ops.append(SyncOp(t: table, id: id, op: .upsert, version: ver, base: st?.version.text, data: rec.data))
            states.append((table, id, SyncStateRow(table: table.rawValue, id: id, hash: rec.hash, version: ver, base: st?.version.text, deleted: false)))
        }
        for (k, st) in state.sorted(by: { $0.key < $1.key }) where !st.deleted && scan[k] == nil {
            guard let (table, id) = Self.split(k) else { continue }
            let ver = SyncVersion(u: max(now, st.version.u + 0.001), d: env.deviceID)
            ops.append(SyncOp(t: table, id: id, op: .delete, version: ver, base: st.version.text, data: nil))
            states.append((table, id, SyncStateRow(table: table.rawValue, id: id, hash: "", version: ver, base: st.version.text, deleted: true)))
        }
        if ops.contains(where: { $0.t == SyncTable.entry.rawValue }) {
            let ups = ops.filter { $0.t == SyncTable.entry.rawValue && $0.op == .upsert }.map { String($0.id.prefix(6)) }
            let dels = ops.filter { $0.t == SyncTable.entry.rawValue && $0.op == .delete }.map { String($0.id.prefix(6)) }
            Log.info("pinned", "emit entries upsert=\(ups) delete=\(dels)")
        }
        guard !ops.isEmpty else { return }
        var payload = Data()
        for op in ops { if let l = op.line() { payload.append(l) } }
        try append(payload, to: currentLogURL())
        for (table, id, row) in states { putState(table, id, hash: row.hash, version: row.version, base: row.base, deleted: row.deleted) }
        report.wroteOps = ops.count
    }

    static func split(_ k: String) -> (SyncTable, String)? {
        guard let i = k.firstIndex(of: "/"), let t = SyncTable(rawValue: String(k[..<i])) else { return nil }
        return (t, String(k[k.index(after: i)...]))
    }

    private func currentLogURL() -> URL {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: env.now())
        return myDir.appendingPathComponent(String(format: "ops-%04d-%02d.jsonl", c.year ?? 1970, c.month ?? 1))
    }

    private func append(_ data: Data, to url: URL) throws {
        let fm = FileManager.default
        do {
            if !fm.fileExists(atPath: url.path) { guard fm.createFile(atPath: url.path, contents: nil) else { throw SyncEmitError.notWritable } }
            let h = try FileHandle(forUpdating: url)
            defer { try? h.close() }
            let size = try h.seekToEnd()
            var out = data
            if size > 0 {                                             // 上次写到一半崩了：先补一个换行，别和这次的第一行粘在一起
                try h.seek(toOffset: size - 1)
                if let last = try h.read(upToCount: 1), last.first != 0x0A { out.insert(0x0A, at: 0) }
                try h.seekToEnd()
            }
            try h.write(contentsOf: out)
            try h.synchronize()
        } catch { throw SyncEmitError.notWritable }
    }

    // MARK: 快照

    private func rolloverIfNeeded() {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: myDir.path) else { return }
        let logs = names.filter(Self.isLogName)
        let total = logs.reduce(0) { $0 + (((try? fm.attributesOfItem(atPath: myDir.appendingPathComponent($1).path)[.size]) as? NSNumber)?.intValue ?? 0) }
        guard total > env.rolloverBytes, let scan = try? local.scanAll() else { return }
        let now = env.now().timeIntervalSince1970
        var payload = Data()
        for (k, st) in state.sorted(by: { $0.key < $1.key }) {
            guard let (table, id) = Self.split(k) else { continue }
            if st.deleted {
                guard now - st.version.u < Self.tombstoneLifetime else { continue }
                if let l = SyncOp(t: table, id: id, op: .delete, version: st.version, base: st.base, data: nil).line() { payload.append(l) }
            } else if let rec = scan[k], rec.hash == st.hash {
                if let l = SyncOp(t: table, id: id, op: .upsert, version: st.version, base: st.base, data: rec.data).line() { payload.append(l) }
            }
        }
        let name = String(format: "snapshot-%d.jsonl", Int(now))
        let tmp = myDir.appendingPathComponent(name + ".partial")
        let dst = myDir.appendingPathComponent(name)
        do {
            try payload.write(to: tmp, options: .atomic)
            try? fm.removeItem(at: dst)
            try fm.moveItem(at: tmp, to: dst)
        } catch { try? fm.removeItem(at: tmp); return }
        for old in logs where old != name { try? fm.removeItem(at: myDir.appendingPathComponent(old)) }
        for (k, st) in state where st.deleted && now - st.version.u >= Self.tombstoneLifetime {
            if let (t, id) = Self.split(k) { env.store.deleteSyncState(table: t.rawValue, id: id); state[k] = nil }
        }
    }
}
