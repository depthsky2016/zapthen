import Foundation
import CryptoKit
import ItemsCore

// 卡 19（改向后）：「存到云盘」的主产物——所选文件夹下 `Zapthen/` 里人能直接读的文件：
//   笔记/<日期 标题前几个字>.md   一条一个，开头带时间与出处，附件放 笔记/附件/、md 里用相对路径引用
//   摘录/<yyyy-MM-dd>.md          按天一个，每段带出处标题与链接
//   片段.md、常用入口.md           密钥片段只有名称
// Obsidian 可以直接把 Zapthen/ 当库打开，手机「文件」App 里也能看。
// 只读不回写：在这些文件里改了字不会回到 Zapthen（以后再做双向）。每次都从本机数据整份重新生成，内容没变的文件不重写；
// 只删除 manifest 里记着的、Zapthen 自己写过的文件，用户自己放进去的文件不碰。密钥片段的正文、剪贴板历史、选中记录永远不写。

struct CloudMirror {
    let root: URL                    // 所选文件夹/Zapthen
    let store: Store
    let defaults: UserDefaults
    let now: () -> Date
    var calendar: Calendar = .current

    var manifestURL: URL { root.appendingPathComponent(SyncEngine.dataFolderName).appendingPathComponent("mirror-manifest.json") }

    struct Plan {
        var texts: [String: String] = [:]          // 相对路径 → 内容
        var copies: [String: URL] = [:]            // 相对路径 → 要复制的本机附件
    }

    // MARK: 跑一轮

    /// 返回这一轮新写 / 改写的文件数。force = false 且内容整体没变就什么都不做
    @discardableResult
    func run(force: Bool) -> Int {
        guard let plan = try? makePlan() else { return 0 }
        var h = SHA256()
        for k in plan.texts.keys.sorted() { h.update(data: Data((k + "\n" + plan.texts[k]!).utf8)) }
        for k in plan.copies.keys.sorted() { h.update(data: Data(k.utf8)) }
        let digest = h.finalize().map { String(format: "%02x", $0) }.joined()
        if !force, store.items.meta("sync.mirror.digest") == digest { return 0 }
        let fm = FileManager.default
        var written = 0
        for (rel, text) in plan.texts {
            let url = root.appendingPathComponent(rel)
            let data = Data(text.utf8)
            if let old = try? Data(contentsOf: url), old == data { continue }
            do {
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
                written += 1
            } catch { return written }
        }
        for (rel, src) in plan.copies {
            let url = root.appendingPathComponent(rel)
            if fm.fileExists(atPath: url.path) { continue }
            do {
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: src, to: url)
                written += 1
            } catch { continue }
        }
        // 上一次写过、这一次不再需要的（笔记删了、改了标题换了文件名）：只删 manifest 里记着的
        let desired = Set(plan.texts.keys).union(plan.copies.keys)
        for rel in previousManifest() where !desired.contains(rel) { try? fm.removeItem(at: root.appendingPathComponent(rel)) }
        saveManifest(desired.sorted())
        try? store.items.setMeta("sync.mirror.digest", digest)
        return written
    }

    private func previousManifest() -> [String] {
        guard let d = try? Data(contentsOf: manifestURL), let m = try? JSONDecoder().decode([String: [String]].self, from: d) else { return [] }
        return m["files"] ?? []
    }

    private func saveManifest(_ files: [String]) {
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys, .prettyPrinted]
        guard let d = try? enc.encode(["files": files]) else { return }
        if let old = try? Data(contentsOf: manifestURL), old == d { return }
        try? FileManager.default.createDirectory(at: manifestURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: manifestURL, options: .atomic)
    }

    // MARK: 生成内容（纯函数，单测直接调）

    func makePlan() throws -> Plan {
        var plan = Plan()
        let items = try store.items.all(kinds: [.note, .excerpt])
        let base = store.items.baseDirectory
        let notes = items.filter { $0.kind == .note }.sorted { $0.created != $1.created ? $0.created < $1.created : $0.id < $1.id }
        var taken = Set<String>()
        for n in notes {
            var name = Self.noteFileName(date: n.created, text: n.text, calendar: calendar)
            if taken.contains(name) { name += " " + String(n.id.filter { $0.isLetter || $0.isNumber }.prefix(4)).lowercased() }
            taken.insert(name)
            var body = ""
            var refs: [String] = []
            var note = n
            for a in n.attachments {
                let src = base.appendingPathComponent(a.path)
                guard let data = try? Data(contentsOf: src) else { continue }
                let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined().prefix(16)
                let file = sha + "." + SyncLocal.cleanExt(src.pathExtension)
                plan.copies["笔记/附件/" + file] = src
                if note.text.contains("](" + a.path + ")") {
                    // 0.21.0：正文里已经用 `![](attachments/…)` 引用了这张图：改成云盘里的相对路径，不再在末尾重复列一遍
                    note.text = note.text.replacingOccurrences(of: "](" + a.path + ")", with: "](附件/\(file))")
                } else {
                    refs.append(a.type.hasPrefix("image/") ? "![](附件/\(file))" : "[\(file)](附件/\(file))")
                }
            }
            body = Self.noteMarkdown(note, attachmentRefs: refs, calendar: calendar)
            plan.texts["笔记/" + name + ".md"] = body
        }
        // 摘录：按天
        let excerpts = items.filter { $0.kind == .excerpt }.sorted { $0.created != $1.created ? $0.created < $1.created : $0.id < $1.id }
        var byDay: [String: [ItemRecord]] = [:]
        for e in excerpts { byDay[Self.dayString(e.created, calendar), default: []].append(e) }
        for (day, list) in byDay { plan.texts["摘录/\(day).md"] = Self.excerptMarkdown(day: day, items: list, calendar: calendar) }
        plan.texts["片段.md"] = Self.snippetsMarkdown((try? store.snippets()) ?? [])
        plan.texts["常用入口.md"] = Self.entriesMarkdown(PinnedEntryStore(defaults: defaults).loadAll().filter { !$0.isLocalOnly })
        return plan
    }

    static func dayString(_ d: Date, _ cal: Calendar) -> String { stamp(d, "yyyy-MM-dd", cal) }

    static func stamp(_ d: Date, _ format: String, _ cal: Calendar) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = cal.timeZone; f.dateFormat = format
        return f.string(from: d)
    }

    /// 文件名 = 日期 + 正文第一行的前 12 个字（去掉文件名里不能用的字符和 Markdown 记号）
    static func noteFileName(date: Date, text: String, calendar: Calendar) -> String {
        let first = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
        var t = first
        for lead in ["- [ ] ", "- [x] ", "- ", "* ", "> ", "#"] { while t.hasPrefix(lead) { t = String(t.dropFirst(lead.count)).trimmingCharacters(in: .whitespaces) } }
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|#^[]\u{0}").union(.controlCharacters)
        t = String(t.unicodeScalars.filter { !bad.contains($0) }.map(Character.init)).trimmingCharacters(in: .whitespaces)
        t = String(t.prefix(12)).trimmingCharacters(in: .whitespaces)
        if t.isEmpty { t = "笔记" }
        return dayString(date, calendar) + " " + t
    }

    static func yaml(_ s: String) -> String {
        let special = CharacterSet(charactersIn: ":#\"'[]{}&*!|>%@`,\n")
        if s.unicodeScalars.contains(where: { special.contains($0) }) || s.hasPrefix(" ") || s.hasSuffix(" ") || s.hasPrefix("-") || s.hasPrefix("?"),
           let d = try? JSONEncoder().encode(s), let q = String(data: d, encoding: .utf8) { return q.replacingOccurrences(of: "\\/", with: "/") }
        return s
    }

    static func noteMarkdown(_ n: ItemRecord, attachmentRefs: [String], calendar: Calendar) -> String {
        var head = ["时间: " + stamp(n.created, "yyyy-MM-dd HH:mm", calendar)]
        if let app = n.appName ?? n.app, !app.isEmpty { head.append("来源: " + yaml(app)) }
        if let t = n.title, !t.isEmpty { head.append("页面: " + yaml(t)) }
        if let u = n.url, !u.isEmpty { head.append("链接: " + yaml(u)) }
        if !n.tags.isEmpty { head.append("标签: [" + n.tags.map(yaml).joined(separator: ", ") + "]") }
        var out = "---\n" + head.joined(separator: "\n") + "\n---\n\n" + n.text
        if !out.hasSuffix("\n") { out += "\n" }
        if !attachmentRefs.isEmpty { out += "\n" + attachmentRefs.joined(separator: "\n") + "\n" }
        return out
    }

    static func excerptMarkdown(day: String, items: [ItemRecord], calendar: Calendar) -> String {
        var out = "# \(day) 摘录\n"
        for e in items {
            let site = e.site
            let title = (e.title?.isEmpty == false ? e.title! : (site ?? "摘录")).replacingOccurrences(of: "\n", with: " ")
            out += "\n## \(stamp(e.created, "HH:mm", calendar)) · \(title)\n"
            for line in e.text.split(separator: "\n", omittingEmptySubsequences: false) { out += line.isEmpty ? ">\n" : "> \(line)\n" }
            var src: [String] = []
            if let u = e.url, !u.isEmpty { src.append("[\(title.replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")"))](\(u.replacingOccurrences(of: ")", with: "%29")))") }
            if let app = e.appName ?? e.app, !app.isEmpty { src.append(app) }
            if !src.isEmpty { out += "\n来源：" + src.joined(separator: " · ") + "\n" }
        }
        return out
    }

    static func snippetsMarkdown(_ list: [SnippetRecord]) -> String {
        var out = "# 片段\n\n> 由 Zapthen 生成。在这里改字不会同步回 Zapthen；密钥片段只列名称，正文只保存在各台 Mac 的钥匙串里。\n"
        for s in list {
            out += "\n## \(s.title.replacingOccurrences(of: "\n", with: " "))\n"
            if s.isSecret { out += "\n（密钥，正文不在这里）\n"; continue }
            if let a = s.abbr, !a.isEmpty { out += "\n缩写：`\(a)`\n" }
            let fence = s.body.contains("```") ? "````" : "```"
            out += "\n\(fence)\n\(s.body)\n\(fence)\n"
        }
        return out
    }

    static func entriesMarkdown(_ list: [PinnedEntry]) -> String {
        var out = "# 常用入口\n\n> 由 Zapthen 生成。在这里改字不会同步回 Zapthen。\n\n"
        for e in list {
            switch e.kind {
            case .url: out += "- [\(e.name)](\(e.value))\n"
            case .app: out += "- \(e.name)（App：\(e.value)）\n"
            case .shortcut: out += "- \(e.name)（快捷指令）\n"
            case .feature: out += "- \(e.name)（Zapthen 功能）\n"
            }
        }
        return out
    }
}
