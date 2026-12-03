import AppKit
import ItemsCore
import NextStepKit

/// `--sync-selftest`（卡 19）：同步文件夹自检。**不起界面、不碰真实数据库、不碰真实钥匙串、不碰任何真实云盘目录、不读写通用剪贴板**，
/// 全程在系统临时目录里模拟两台 Mac（各有自己的库、UserDefaults 套件、内存钥匙串、actions.json），跑完清掉临时目录并直接 exit。
/// 用 `open -g -j --stdout <文件> -a Zapthen --args --sync-selftest` 启动，或直接执行二进制加这个参数（该分支不起界面）。
/// 输出 JSON；全部通过退出码 0，否则 1。运行前后 `NSPasteboard.general.changeCount` 必须不变。
extension SelfTest {
    static func runSync() {
        let pbBefore = NSPasteboard.general.changeCount
        var checks: [[String: Any]] = []
        func check(_ name: String, _ ok: Bool, _ detail: String = "") { checks.append(["name": name, "ok": ok, "detail": detail]) }

        let base = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-sync-selftest-\(UUID().uuidString)", isDirectory: true)
        let cloud = base.appendingPathComponent("cloud", isDirectory: true)
        var summary: [String: Any] = [:]
        do {
            try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
            let a = try SyncSandbox(name: "Mac-A", deviceID: "aaaaaaaa-0000-0000-0000-00000000000a", base: base)
            let b = try SyncSandbox(name: "Mac-B", deviceID: "bbbbbbbb-0000-0000-0000-00000000000b", base: base)
            defer { a.cleanup(); b.cleanup() }
            check("sandbox-outside-real-data", !a.store.path.hasPrefix(Store.defaultPath) && a.store.path != Store.defaultPath && b.store.path != Store.defaultPath, a.store.path)
            func snippet(_ m: SyncSandbox, _ id: String) -> SnippetRecord? { ((try? m.store.snippets()) ?? []).first { $0.id == id } }
            let png = Data((0..<256).map { UInt8($0) })

            // 1. A 建片段 / 密钥片段 / 笔记 + 附件 / 摘录 / 常用入口 / 设置
            a.addSnippet(id: "s1", title: "日期", body: "{date}", abbr: ";dd")
            a.addSnippet(id: "k1", title: "示例口令", body: "SELFTEST-SECRET-BODY", secret: true, order: 1)
            var n1 = a.addNote(id: "n1", text: "示例笔记", image: png)
            n1.app = "com.example.browser"; n1.appName = "示例浏览器"; n1.url = "https://example.com/page"; n1.title = "示例页面"
            try a.store.items.put(n1)
            a.advance(); a.addNote(id: "x1", text: "示例摘录", kind: .excerpt)
            _ = PinnedEntryStore(defaults: a.defaults).add(PinnedEntry(id: "e1", kind: .url, name: "示例入口", value: "https://example.com"))
            a.defaults.set("kagi", forKey: "searchEngine")
            a.defaults.set(45, forKey: BarSettings.hotkeyCodeKey)            // 快捷键：不该出现在日志里
            let ra = a.engine(location: cloud).syncOnce()
            check("A-first-sync-ok", ra.ok && ra.firstRun && ra.wroteOps >= 6, "wrote=\(ra.wroteOps)")

            // 2. B 合并
            let rb = b.engine(location: cloud).syncOnce()
            check("B-merged-snippets", rb.ok && rb.mergedSnippets == 2 && rb.mergedNotes == 2, "snip=\(rb.mergedSnippets) notes=\(rb.mergedNotes)")
            check("B-snippet-abbr", snippet(b, "s1")?.abbr == ";dd" && snippet(b, "s1")?.body == "{date}")
            check("B-secret-name-only", snippet(b, "k1")?.title == "示例口令" && snippet(b, "k1")?.body == "" && b.vault.get(SnippetService.vaultAccount("k1")) == nil)
            let attPath = b.note("n1")?.attachments.first.map { b.store.items.baseDirectory.appendingPathComponent($0.path) }
            check("B-attachment-bytes", attPath.flatMap { try? Data(contentsOf: $0) } == png)
            check("B-entry-and-setting", PinnedEntryStore(defaults: b.defaults).load().map(\.name) == ["示例入口"] && b.defaults.string(forKey: "searchEngine") == "kagi")
            check("B-hotkey-not-synced", b.defaults.object(forKey: BarSettings.hotkeyCodeKey) == nil)
            let logs = ((try? FileManager.default.contentsOfDirectory(atPath: cloud.appendingPathComponent("Zapthen/.zapthen/devices/\(a.deviceID)").path)) ?? [])
                .filter { $0.hasSuffix(".jsonl") }
                .compactMap { try? String(contentsOf: cloud.appendingPathComponent("Zapthen/.zapthen/devices/\(a.deviceID)/\($0)"), encoding: .utf8) }.joined()
            check("log-has-no-secret-or-hotkey", !logs.contains("SELFTEST-SECRET-BODY") && !logs.contains("hotkeyCode") && logs.contains("searchEngine"))

            // 3. B 改、删 → A 合并
            b.advance(60); b.clock = max(b.clock, a.clock.addingTimeInterval(60))
            b.editSnippetBody(id: "s1", body: "B 改过")
            b.store.deleteItem(id: "x1")
            _ = b.engine(location: cloud).syncOnce()
            _ = a.engine(location: cloud).syncOnce()
            check("A-sees-B-edit", snippet(a, "s1")?.body == "B 改过")
            check("A-sees-B-delete", a.note("x1") == nil)

            // 4. 笔记双改
            a.clock = b.clock.addingTimeInterval(30); a.editNote(id: "n1", text: "A 改的笔记")
            b.clock = a.clock.addingTimeInterval(10); b.editNote(id: "n1", text: "B 改的笔记")
            for _ in 0..<2 { _ = a.engine(location: cloud).syncOnce(); _ = b.engine(location: cloud).syncOnce() }
            let copiesA = a.notes().filter { $0.id.hasPrefix("conflict-") }, copiesB = b.notes().filter { $0.id.hasPrefix("conflict-") }
            check("note-converges-to-later-edit", a.note("n1")?.text == "B 改的笔记" && b.note("n1")?.text == "B 改的笔记")
            check("note-loser-kept-as-copy", copiesA.count == 1 && copiesB.count == 1 && copiesA[0].text.contains("A 改的笔记") && copiesB[0].text.contains("A 改的笔记"),
                  "A=\(copiesA.count) B=\(copiesB.count)")
            let again = a.engine(location: cloud).syncOnce()
            check("idempotent-resync", again.ok && again.wroteOps == 0 && again.appliedOps == 0, "wrote=\(again.wroteOps) applied=\(again.appliedOps)")

            // 5. 人能读的文件（由 A 这台负责写）：笔记 md 带出处、附件相对路径可解析、密钥片段没有正文
            let zap = cloud.appendingPathComponent("Zapthen")
            func readText(_ rel: String) -> String? { try? String(contentsOf: zap.appendingPathComponent(rel), encoding: .utf8) }
            func list(_ rel: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: zap.appendingPathComponent(rel).path)) ?? []).sorted() }
            check("writer-is-smallest-uuid", again.isWriter && !(b.engine(location: cloud).syncOnce().isWriter))
            let noteFile = list("笔记").first { $0.hasSuffix(".md") && !$0.contains("来自") }
            let md = noteFile.flatMap { readText("笔记/" + $0) } ?? ""
            check("note-md-has-provenance", md.hasPrefix("---\n时间: ") && md.contains("来源: 示例浏览器") && md.contains("链接: ") && md.contains("页面: 示例页面"), noteFile ?? "无文件")
            if let r = md.range(of: #"!\[\]\((附件/[^)]+)\)"#, options: .regularExpression) {
                let rel = String(md[r].dropFirst(4).dropLast(1))
                check("attachment-relative-path-resolves", (try? Data(contentsOf: zap.appendingPathComponent("笔记").appendingPathComponent(rel))) == png, rel)
            } else { check("attachment-relative-path-resolves", false, "md 里没有附件引用") }
            let sn = readText("片段.md") ?? ""
            check("snippets-md-secret-name-only", sn.contains("示例口令") && !sn.contains("SELFTEST-SECRET-BODY") && sn.contains("B 改过"))
            check("excerpt-day-file-absent-after-delete", list("摘录").isEmpty, "\(list("摘录"))")
            check("hidden-data-dir", FileManager.default.fileExists(atPath: zap.appendingPathComponent(".zapthen/devices").path) && !list("").contains("devices"))

            // 6. 从已有的 .zapthen 恢复到空库（模拟换电脑 / 重装）
            let backup = SyncLocations.existingBackup(in: [SyncLocation(path: cloud.path, provider: .other)])
            check("existing-backup-found", (backup?.snippets ?? 0) == 2 && (backup?.notes ?? 0) >= 1, "\(backup?.notes ?? -1) 笔记 \(backup?.snippets ?? -1) 片段")
            let c = try SyncSandbox(name: "Mac-C", deviceID: "cccccccc-0000-0000-0000-00000000000c", base: base)
            defer { c.cleanup() }
            check("restore-target-empty", ((try? c.store.snippets()) ?? []).isEmpty && c.notes().isEmpty)
            let rc = c.engine(location: cloud).syncOnce()
            check("restore-counts", rc.ok && rc.mergedSnippets == 2 && rc.mergedNotes >= 1, "snip=\(rc.mergedSnippets) notes=\(rc.mergedNotes)")
            check("restore-content", snippet(c, "s1")?.body == "B 改过" && snippet(c, "k1")?.body == "" && c.vault.get(SnippetService.vaultAccount("k1")) == nil
                  && c.note("n1")?.text == "B 改的笔记" && c.note("n1")?.attachments.first != nil && c.defaults.string(forKey: "searchEngine") == "kagi")

            summary = ["snippetsA": (try? a.store.snippets().count) ?? -1, "snippetsB": (try? b.store.snippets().count) ?? -1,
                       "notesA": a.notes().count, "notesB": b.notes().count, "conflictCopies": copiesA.count + copiesB.count,
                       "devicesSeenByA": again.otherDevices, "readableNoteFiles": list("笔记").filter { $0.hasSuffix(".md") }.count]
        } catch {
            check("setup", false, "\(error)")
        }
        try? FileManager.default.removeItem(at: base)
        check("temp-dir-removed", !FileManager.default.fileExists(atPath: base.path))
        let pbAfter = NSPasteboard.general.changeCount
        check("pasteboard-unchanged", pbBefore == pbAfter, "\(pbBefore)→\(pbAfter)")
        let failed = checks.filter { ($0["ok"] as? Bool) != true }
        let out: [String: Any] = ["sync-selftest": failed.isEmpty ? "PASS" : "FAIL", "total": checks.count, "failed": failed.map { $0["name"] ?? "" },
                                  "summary": summary, "checks": checks]
        if let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]), let text = String(data: data, encoding: .utf8) { print(text) }
        fflush(stdout)
        exit(failed.isEmpty ? 0 : 1)
    }
}
