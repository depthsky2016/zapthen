import AppKit
import SwiftUI
import NextStepKit
import ItemsCore

/// `Zapthen --window-selftest`（0.12.0 及以前叫 `--panel-selftest`）：走真实的 AppController → PanelController 路径，但面板放在屏幕外（-30000），
/// 只打印窗口服务器看到的窗口信息，1.5 秒后退出。数据库用临时文件，不动真实记录。
@MainActor
enum SelfTest {
    /// `--ask-selftest`：不弹任何界面，走真实的钥匙串取 key + defaults 取地址和模型 + 流式客户端，
    /// 对一个固定的短文本发起「问一下」，打印首字延迟。只打印数字，不打印 key。
    static func runAsk() {
        let defaults = UserDefaults.standard
        let base = defaults.string(forKey: "llmBaseURL") ?? LLMClient.defaultBaseURL
        let model = defaults.string(forKey: "llmModel") ?? LLMClient.defaultModel
        print("ask-selftest: base=\(base) model=\(model) key-in-keychain=\(Credentials.get(Credentials.llmAccount) != nil)")
        let client = LLMClient(baseURL: base, model: model, apiKey: { Credentials.get(Credentials.llmAccount) })
        Task {
            let t0 = Date()
            var first: TimeInterval?
            var chars = 0
            do {
                for try await piece in client.stream(messages: Prompts.askMessages(selection: "serendipity", app: nil)) {
                    if first == nil { first = Date().timeIntervalSince(t0) }
                    chars += piece.count
                }
                print(String(format: "ask-selftest: first-token=%.2fs total=%.2fs chars=%d", first ?? -1, Date().timeIntervalSince(t0), chars))
                exit(chars > 0 ? 0 : 2)
            } catch {
                print("ask-selftest: ERROR \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)")
                exit(1)
            }
        }
    }

    /// `--local-selftest`（0.69.0）：不弹界面，用 Mac 自带的本机模型跑一次「改写」和一次「接着改：更短」，
    /// 打印模型状态、首字 / 总耗时和结果字数（结果全文只在 ZAPTHEN_SELFTEST_PRINT=1 时打印）。
    static func runLocal() {
        let status = LocalModelStatus.current
        // ZAPTHEN_SELFTEST_ROUTE=free：强制走免费额度路由（公开版没有免费额度服务，仅保留形状）
        let forceFree = ProcessInfo.processInfo.environment["ZAPTHEN_SELFTEST_ROUTE"] == "free"
        let route = forceFree ? .free : ModelRoute.resolve(hasKey: Credentials.exists(Credentials.llmAccount), local: status)
        print("local-selftest: local-status=\(status.rawValue) route=\(route)")
        let client: ChatStreaming
        switch route {
        case .own:
            let d = UserDefaults.standard
            client = LLMClient(baseURL: d.string(forKey: "llmBaseURL") ?? LLMClient.defaultBaseURL, model: d.string(forKey: "llmModel") ?? LLMClient.defaultModel,
                               apiKey: { Credentials.get(Credentials.llmAccount) })
        case .local: client = LocalModelClient()
        case .free:
            let device = FreeQuota.deviceID
            client = LLMClient(baseURL: FreeQuota.baseURL, model: FreeQuota.model, apiKey: { device }, onResponse: { FreeQuota.record($0) })
        case .unavailable: exit(3)
        }
        let text = "我这边明天下午那个会可能去不了了，因为临时有个客户要见，看看能不能改到周五或者下周一，实在不行你们先开，我回头看纪要"
        let messages = AIRunner.messages(for: AIPresets.rewrite, text: text, app: "微信")
        let show = ProcessInfo.processInfo.environment["ZAPTHEN_SELFTEST_PRINT"] == "1"
        Task {
            let t0 = Date()
            let first = await AIRunner.run(messages: messages, post: nil, client: client, timeout: 60)
            let t1 = Date().timeIntervalSince(t0)
            guard case .success(let v1, _) = first else { print("local-selftest: rewrite FAIL \(first)"); exit(1) }
            print(String(format: "local-selftest: rewrite ok %.2fs chars=%d", t1, v1.count))
            if show { print("v1: \(v1)") }
            let t2 = Date()
            let second = await AIRunner.run(messages: AIRunner.refineMessages(messages, previous: v1, instruction: AIRunner.RefineAsk.shorter), post: nil, client: client, timeout: 60)
            guard case .success(let v2, _) = second else { print("local-selftest: refine FAIL \(second)"); exit(1) }
            print(String(format: "local-selftest: refine-shorter ok %.2fs chars=%d shorter=%@", Date().timeIntervalSince(t2), v2.count, v2.count < v1.count ? "yes" : "no"))
            if show { print("v2: \(v2)") }
            let t3 = Date()
            var ask = 0
            do {
                for try await p in client.stream(messages: Prompts.askMessages(selection: "什么是 CGNAT", app: nil)) { ask += p.count }
                print(String(format: "local-selftest: ask ok %.2fs chars=%d", Date().timeIntervalSince(t3), ask))
            if route == .free { print("local-selftest: free remaining=\(FreeQuota.remainingToday.map(String.init) ?? "nil") badge=\(FreeQuota.badge)") }
            } catch {
                print("local-selftest: ask FAIL \((error as? LocalizedError)?.errorDescription ?? "\(error)")"); exit(1)
            }
            exit(0)
        }
    }

    /// `--panel-selftest`（卡 12）：随手面板的搜索自检，**不起界面、不连真实数据库、不读写任何剪贴板**，跑完直接 exit。
    /// ① 注入假 App 表，跑「wx / weixin / bwl / notes / 蓝牙 / 12*3+4 / zzzz」七个查询，第一项必须与期望一致；
    /// ② 对本机真实目录建索引，App 数 ≥ 50、建索引 < 1 s、单次查询 < 20 ms。输出 JSON；运行前后通用剪贴板 changeCount（只读数字）必须相等。
    static func runSearch() {
        let general = NSPasteboard.general
        let before = general.changeCount
        var failures = 0
        func fake(_ id: String, _ names: [String]) -> AppEntry { AppEntry(path: "/Applications/\(id).app", bundleID: "com.example.\(id)", names: names) }
        let apps = [fake("wechat", ["微信", "WeChat"]), fake("notes", ["备忘录", "Notes"]), fake("calendar", ["日历", "Calendar"]),
                    fake("finder", ["访达", "Finder"]), fake("safari", ["Safari 浏览器", "Safari"]), fake("music", ["音乐", "Music"])]
        struct Case { let query: String; let kind: SearchKind; let title: String? }
        let cases = [
            Case(query: "wx", kind: .app, title: "微信"), Case(query: "weixin", kind: .app, title: "微信"),
            Case(query: "bwl", kind: .app, title: "备忘录"), Case(query: "notes", kind: .app, title: "备忘录"),
            Case(query: "蓝牙", kind: .settings, title: nil), Case(query: "12*3+4", kind: .calc, title: "40"),
            Case(query: "zzzz", kind: .fallback, title: nil),
        ]
        var report: [[String: Any]] = []
        let sources = PanelSearchSources(apps: apps)
        for c in cases {
            let rows = PanelSearch.run(query: c.query, sources: sources)
            let top = rows.isEmpty ? nil : rows[PanelSearch.topIndex(rows)]
            var ok = top?.kind == c.kind && (c.title == nil || top?.title == c.title)
            if c.kind == .settings { ok = ok && top?.command == .settings(id: "bluetooth") }
            // 兜底 5 行：记成笔记 / 记成待办（0.17.0 加）/ 搜索引擎 / 问一下 / 记到 flomo，与 PanelSearchTests 同口径
            if c.kind == .fallback { ok = ok && rows.count == 5 && rows.allSatisfy { $0.kind == .fallback } }
            if !ok { failures += 1 }
            report.append(["query": c.query, "ok": ok, "rows": rows.count, "top": ["kind": top?.kind.rawValue ?? "-", "title": top?.title ?? "-"]])
        }

        // ② 真实目录
        let t0 = Date()
        let real = AppIndexer.scan()
        let buildMs = Date().timeIntervalSince(t0) * 1000
        let real_sources = PanelSearchSources(apps: real)
        var worst = 0.0
        for q in ["wx", "safari", "备忘", "a", "xcode", "蓝牙", "terminal", "zzzz"] {
            let t = Date()
            _ = PanelSearch.run(query: q, sources: real_sources)
            worst = max(worst, Date().timeIntervalSince(t) * 1000)
        }
        // 真实索引下几个常见查询的第一项（只打印 App 显示名，供人眼核对；不进通过条件）
        var realTop: [String: String] = [:]
        for q in ["wx", "bwl", "notes", "safari", "rl", "xcode"] {
            let rows = PanelSearch.run(query: q, sources: real_sources)
            realTop[q] = rows.isEmpty ? "-" : rows[PanelSearch.topIndex(rows)].kind.rawValue + ":" + rows[PanelSearch.topIndex(rows)].title
        }
        let realOK = real.count >= 50 && buildMs < 1000 && worst < 20
        if !realOK { failures += 1 }
        let after = general.changeCount
        let untouched = before == after
        if !untouched { failures += 1 }
        let out: [String: Any] = [
            "panel-selftest": failures == 0 ? "PASS" : "FAIL", "pasteboardChangeCountUnchanged": untouched, "injected": report,
            "real": ["apps": real.count, "indexBuildMs": Int(buildMs), "worstQueryMs": Double(Int(worst * 100)) / 100, "ok": realOK, "top": realTop],
        ]
        if let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]), let text = String(data: data, encoding: .utf8) { print(text) }
        exit(failures == 0 ? 0 : 1)
    }

    /// `--underMouse-selftest`（卡 13）：只读自检，**不起界面、不登记任何全局快捷键、不连数据库、不读写剪贴板**，跑完直接 exit。
    /// ① 用注入的假元素（角色 + 属性）跑「鼠标下有没有字」的白名单判断，五个用例必须全部符合期望；
    /// ② 对真实桌面读一个点下的元素（默认主屏右下角往内 40pt，可用 `--point=x,y` 指定 Cocoa 坐标），打印角色与判定（需要本进程有辅助功能授权，没有就如实打印 trusted=false）。
    static func runUnderMouse() {
        struct Case { let name: String; let role: String?; let value: String?; let title: String?; let description: String?; let expect: PointTextPolicy.Decision }
        let cases = [
            Case(name: "桌面 AXScrollArea + description=桌面", role: "AXScrollArea", value: nil, title: nil, description: "桌面", expect: .nothing),
            Case(name: "AXGroup + title", role: "AXGroup", value: nil, title: "分组标题", description: nil, expect: .nothing),
            Case(name: "AXStaticText value", role: "AXStaticText", value: "一段示例文字", title: nil, description: nil, expect: .text("一段示例文字")),
            Case(name: "AXButton title", role: "AXButton", value: nil, title: "按钮名", description: nil, expect: .text("按钮名")),
            Case(name: "未知角色只有 description", role: "AXSomethingNew", value: nil, title: nil, description: "说明文字", expect: .nothing),
            Case(name: "AXList + title + description", role: "AXList", value: nil, title: "列表", description: "列表说明", expect: .nothing),
            Case(name: "AXWebArea 只认 value", role: "AXWebArea", value: "网页正文", title: "网页标题", description: nil, expect: .text("网页正文")),
            Case(name: "AXImage 只认 description", role: "AXImage", value: "忽略", title: "忽略", description: "图片说明", expect: .text("图片说明")),
        ]
        var failures = 0
        var report: [[String: Any]] = []
        for c in cases {
            let got = PointTextPolicy.decide(role: c.role, value: c.value, title: c.title, description: c.description)
            let ok = got == c.expect
            if !ok { failures += 1 }
            report.append(["case": c.name, "ok": ok, "got": "\(got)"])
        }
        var point: CGPoint?
        if let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--point=") }) {
            let parts = arg.dropFirst("--point=".count).split(separator: ",").compactMap { Double($0) }
            if parts.count == 2 { point = CGPoint(x: parts[0], y: parts[1]) }
        }
        if point == nil, let screen = NSScreen.screens.first { point = CGPoint(x: screen.frame.maxX - 40, y: screen.frame.minY + 40) }
        let real = point.map { SelectionReader.diagnose(cocoaPoint: $0) } ?? ["error": "no-screen"]
        let out: [String: Any] = ["underMouse-selftest": failures == 0 ? "PASS" : "FAIL", "cases": report, "real": real]
        if let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]), let text = String(data: data, encoding: .utf8) { print(text) }
        exit(failures == 0 ? 0 : 1)
    }

    /// `--home-selftest`（卡 12）：随手面板放在屏幕外（-30000）上屏，不读剪贴板、不连真实数据库、不合成任何输入。
    /// 打印：面板是不是 key 窗口、第一响应者是不是输入框的编辑器、NSApp 有没有被激活、前台 App 有没有变，1 秒后退出。
    static func runHome() {
        let frontBefore = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let controller = PanelController()
        controller.clampsToScreen = false
        let entry = EntryModel(EntryInputs(pinned: [PinnedEntry(kind: .url, name: "示例站点", value: "https://example.com")]))
        let chips = ["Notes", "Calendar", "Reminders"].map { AppChip(id: "com.apple.\($0)", name: $0, path: "/System/Applications/\($0).app") }
        let home = PanelHomeModel(entry: entry, chips: chips, sources: PanelSearchSources(apps: AppIndexer.scan()))
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = entry; model.home = home; model.mode = .home
        DispatchQueue.main.async { controller.show(model: model, near: NSPoint(x: -30000, y: -30000)) }       // 等主循环跑起来再上屏，和真实使用一致
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            var failures: [String] = []
            // key 状态只打印不判：后台隐藏启动的进程拿不到 key；真实使用里的 key 结果由 AppController 写进日志「随手面板 key=…」
            if controller.firstResponderName != "NSTextView" || !controller.firstResponderIsEditing { failures.append("第一响应者不是输入框的编辑器：\(controller.firstResponderName)") }
            if NSApp.isActive { failures.append("NSApp 被激活了") }
            if NSWorkspace.shared.frontmostApplication?.processIdentifier != frontBefore { failures.append("前台 App 变了") }
            home.query = "wx"
            let wins = (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? [])
                .filter { ($0[kCGWindowOwnerPID as String] as? Int32) == getpid() && ($0[kCGWindowLayer as String] as? Int) == 101 && ($0[kCGWindowIsOnscreen as String] as? Bool) == true }
            let h1 = (wins.first?[kCGWindowBounds as String] as? [String: Any])?["Height"] as? Double ?? 0
            print("home-selftest: key=\(controller.isKeyWindow) firstResponder=\(controller.firstResponderName) editing=\(controller.firstResponderIsEditing) NSApp.isActive=\(NSApp.isActive) windows=\(wins.count) height=\(h1)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                let wins2 = (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? [])
                    .filter { ($0[kCGWindowOwnerPID as String] as? Int32) == getpid() && ($0[kCGWindowLayer as String] as? Int) == 101 && ($0[kCGWindowIsOnscreen as String] as? Bool) == true }
                let h2 = (wins2.first?[kCGWindowBounds as String] as? [String: Any])?["Height"] as? Double ?? 0
                print("home-selftest: 输入后 query=\(home.query) results=\(home.results.count) height \(h1) -> \(h2)")
                if h1 == h2 { failures.append("输入后面板高度没有变化（\(h1)）") }
                print("home-selftest: \(failures.isEmpty ? "PASS" : "FAIL " + failures.joined(separator: "; "))")
                exit(failures.isEmpty ? 0 : 1)
            }
        }
    }

    /// `--perf-selftest`（2026-11-18「用起来卡、不轻盈」）：屏幕外量三件事，只打印数字不判对错——
    /// ① 随手面板呼出（同一个面板控制器连开 6 次，第一次是冷的）；② 打字时每敲一个字的同步搜索耗时与随后的重新量尺寸次数 / 耗时；③ 小条弹出。
    /// 用真实的 App 索引（本机扫描），没有剪贴板历史、笔记、书签（这三样要连数据库，留给 App 内日志）。不激活、不抢前台、不读写剪贴板。
    static func runPerf() {
        func ms(_ t: CFAbsoluteTime) -> Int { Int((CFAbsoluteTimeGetCurrent() - t) * 1000) }
        let apps = AppIndexer.scan()
        let controller = PanelController()
        controller.clampsToScreen = false
        var lines: [String] = ["perf-selftest: apps=\(apps.count)"]
        if !CommandLine.arguments.contains("--no-prewarm") {
            let t = PanelSearch.prewarm(apps: apps)
            lines.append("prewarm \(Int(t * 1000))ms")
        }
        // --db=<路径>：用一份数据库副本量面板呼出时现场取的那几样（剪贴板历史 2000 条、笔记 + 摘录各 200 条、近 7 天 App 使用），并把它们放进搜索
        var clips: [ClipItem] = [], notes: [ItemRecord] = []
        if let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--db=") }) {
          do {
            let store = try Store(path: String(arg.dropFirst(5)))
            for round in 0..<3 {
                var t = CFAbsoluteTimeGetCurrent()
                clips = (try? store.recentClips(limit: Store.clipFetchLimit)) ?? []
                let tClips = ms(t); t = CFAbsoluteTimeGetCurrent()
                notes = (((try? store.items.recent(kind: .note, limit: 200)) ?? []) + ((try? store.items.recent(kind: .excerpt, limit: 200)) ?? []))
                let tNotes = ms(t); t = CFAbsoluteTimeGetCurrent()
                let usage = (try? store.appUsage(since: Date().addingTimeInterval(-RecentAppRanker.window))) ?? []
                let tUsage = ms(t); t = CFAbsoluteTimeGetCurrent()
                _ = try? store.history(app: nil, primary: .sentence)
                let tHist = ms(t)
                lines.append("db round=\(round) clips=\(clips.count) \(tClips)ms notes=\(notes.count) \(tNotes)ms usage=\(usage.count) \(tUsage)ms history \(tHist)ms")
            }
          } catch { lines.append("db open failed: \(error)") }
        }
        // --idle=<秒> [--rehearse-every=<秒>]（2026-12-22 卡顿第二轮）：久置对照。先开两次面板（冷、热各一次）并打几个字，放 N 秒，再开一次并打字，
        // 看放过之后有多冷。带 --rehearse-every 时，放着的这段时间里每隔 M 秒在屏幕外预演一次（和 App 里的预演做同样的事）。
        // 同时起两个进程、一个带一个不带，就是同一台机器同一时刻的对照。
        if let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--idle=") }), let idle = TimeInterval(arg.dropFirst(7)), idle > 0 {
            let every = CommandLine.arguments.first(where: { $0.hasPrefix("--rehearse-every=") }).flatMap { TimeInterval($0.dropFirst(17)) }
            /// 占用 / 常驻 / 已压缩或换出（MB）：常驻掉下去、压缩涨上来，就是页面被系统收走了
            func memLine() -> String {
                var info = task_vm_info_data_t()
                var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
                let kr = withUnsafeMutablePointer(to: &info) {
                    $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
                }
                guard kr == KERN_SUCCESS else { return "?" }
                return "\(info.phys_footprint / 1_048_576)/\(info.resident_size / 1_048_576)/\(info.compressed / 1_048_576)MB"
            }
            func makeModel() -> (PanelModel, PanelHomeModel) {
                let entry = EntryModel(EntryInputs())
                let h = PanelHomeModel(entry: entry, chips: [], sources: PanelSearchSources(apps: apps, clips: clips, notes: notes))
                let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
                model.entry = entry; model.home = h; model.mode = .home
                return (model, h)
            }
            func showAndType(_ label: String) {
                let sup = ProcessClock.suppression()          // 先读：开面板这件事本身会把进程从「压着」里放出来
                let u0 = ProcessClock.usage()
                let t0 = CFAbsoluteTimeGetCurrent()
                let (model, h) = makeModel()
                let tBuild = ms(t0)
                let t1 = CFAbsoluteTimeGetCurrent()
                controller.show(model: model, near: NSPoint(x: -30000, y: -30000))
                let tShow = ms(t1)
                CATransaction.flush()
                let tDraw = ms(t1)
                let used = u0.flatMap { a in ProcessClock.usage().map { $0.since(a).summary } } ?? "?"
                var keys: [Int] = []
                for q in ["w", "we", "wei"] { let t = CFAbsoluteTimeGetCurrent(); h.query = q; keys.append(ms(t)) }
                lines.append("\(label) build=\(tBuild)ms show=\(tShow)ms show+draw=\(tDraw)ms total=\(ms(t0) - keys.reduce(0, +))ms keys=\(keys.map(String.init).joined(separator: "/"))ms mem=\(memLine()) 压着=\(sup) 这次[\(used)] laps[\(controller.lastShowLaps)]")
                controller.close(reason: "probe")
            }
            var rehearsals: [Int] = []
            func rehearse(sameWindow: Bool = true) {
                let t0 = CFAbsoluteTimeGetCurrent()
                let (model, h) = makeModel()
                controller.rehearse(model: model, sameWindow: sameWindow)
                PanelSearch.warmKeys(clips: clips, notes: notes)
                var s = h.sources
                s.toolContext = ToolContext(enabled: [])
                _ = PanelSearch.run(query: "a", sources: s)
                rehearsals.append(ms(t0))
            }
            let started = Date()
            // 每一步都排在主循环里（asyncAfter 的闭包本身不带主线程标记，所以包一层）
            func later(_ delay: TimeInterval, _ body: @escaping @MainActor () -> Void) {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { body() } }
            }
            @MainActor func tick() {
                let left = idle - Date().timeIntervalSince(started)
                guard left > 0 else {
                    showAndType("idle-probe after-\(Int(idle))s rehearse=\(every.map { "\(Int($0))s" } ?? "off")")
                    later(0.5) {
                        showAndType("idle-probe again")
                        if !rehearsals.isEmpty { lines.append("idle-probe rehearsals n=\(rehearsals.count) ms=\(rehearsals.map(String.init).joined(separator: ","))") }
                        lines.forEach { print($0) }; print("perf-selftest: DONE"); exit(0)
                    }
                    return
                }
                if every != nil { rehearse() }
                later(min(every ?? left, left)) { tick() }
            }
            // --phases：一个进程里依次放四段（每段 N 秒），段内做的事不同，段末各开一次面板：
            // ① 什么都不做 ② 每 N/4 秒画进位图的预演 ③ 每 N/4 秒在屏幕外真的上一次屏 ④ 再什么都不做（看有没有漂）。同一个进程顺序跑，互相不抢。
            // --sweep：隔 5 / 10 / 20 / 40 / 80 / 160 秒各预演一次（就是 App 里那个预演），每次记它自己花了多久、读回多少页——
            // 隔多久它就凉了，间隔该定多少，看这张表。最后隔 10 秒真开一次面板，确认预演保得住热。
            if CommandLine.arguments.contains("--sweep") {
                var gaps: [TimeInterval] = [5, 10, 20, 40, 80, 160, 10, 20, 40]
                @MainActor func step() {
                    guard !gaps.isEmpty else {
                        later(10) {
                            showAndType("sweep 隔10s真开一次")
                            lines.forEach { print($0) }; print("perf-selftest: DONE"); exit(0)
                        }
                        return
                    }
                    let gap = gaps.removeFirst()
                    later(gap) {
                        let u0 = ProcessClock.usage()
                        let t0 = CFAbsoluteTimeGetCurrent()
                        rehearse()
                        let used = u0.flatMap { a in ProcessClock.usage().map { $0.since(a).summary } } ?? "?"
                        lines.append("sweep 隔\(Int(gap))s 预演=\(ms(t0))ms [\(used)] mem=\(memLine())")
                        step()
                    }
                }
                later(0.3) {
                    showAndType("idle-probe first")
                    later(0.5) { showAndType("idle-probe warm"); later(0.5) { rehearse(); rehearse(); step() } }
                }
                return
            }
            if CommandLine.arguments.contains(where: { $0.hasPrefix("--phases") }) {
                enum Kind: String { case none = "不做", bitmap = "位图预演", onscreen = "面板自己的窗口预演", other = "另一个窗口预演", awake = "不让系统压着" }
                // --phases=nap：不做 / 不让系统压着（App Nap）交替四段，看久置后的慢是不是被系统压出来的
                // --phases=win：预演用另一个窗口 / 用面板自己的窗口，交替六段
                var plan: [Kind] = CommandLine.arguments.contains("--phases=nap") ? [.none, .awake, .none, .awake]
                    : CommandLine.arguments.contains("--phases=win") ? [.other, .onscreen, .other, .onscreen, .other, .onscreen]
                    : [.none, .bitmap, .onscreen, .none]
                var costs: [Int] = []
                var token: NSObjectProtocol?
                @MainActor func warmOnce(_ kind: Kind) {
                    let t0 = CFAbsoluteTimeGetCurrent()
                    switch kind {
                    case .none, .awake: return
                    case .bitmap:
                        let (model, _) = makeModel()
                        let host = NSHostingView(rootView: PanelRootView(model: model))
                        host.layoutSubtreeIfNeeded()
                        host.frame = NSRect(origin: .zero, size: host.fittingSize)
                        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) { host.cacheDisplay(in: host.bounds, to: rep) }
                    case .onscreen: rehearse(sameWindow: true); rehearsals.removeAll()
                    case .other: rehearse(sameWindow: false); rehearsals.removeAll()
                    }
                    costs.append(ms(t0))
                }
                @MainActor func runPhase() {
                    guard !plan.isEmpty else { lines.forEach { print($0) }; print("perf-selftest: DONE"); exit(0) }
                    let kind = plan.removeFirst()
                    costs = []
                    if let t = token { ProcessInfo.processInfo.endActivity(t); token = nil }
                    if kind == .awake { token = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep], reason: "perf probe") }
                    let step = idle / 4
                    for i in 1...3 { later(step * Double(i)) { warmOnce(kind) } }
                    later(idle) {
                        showAndType("phase \(kind.rawValue) 放\(Int(idle))s 期间耗时=\(costs.map(String.init).joined(separator: ","))ms →")
                        later(1) { runPhase() }
                    }
                }
                later(0.3) {
                    showAndType("idle-probe first")
                    later(0.5) { showAndType("idle-probe warm"); later(0.5) { runPhase() } }
                }
                return
            }
            later(0.3) {
                showAndType("idle-probe first")
                later(0.5) {
                    showAndType("idle-probe warm")
                    later(min(every ?? idle, idle)) { tick() }
                }
            }
            return
        }
        var steps: [() -> Void] = []
        var home: PanelHomeModel?
        // 每一步排在主循环里单独一拍，步与步之间留出时间让延迟的重新量尺寸、绘制真正跑完（和真实使用一致）
        func next() {
            guard !steps.isEmpty else { lines.forEach { print($0) }; print("perf-selftest: DONE"); exit(0) }
            let step = steps.removeFirst()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { step(); next() }
        }
        for i in 0..<6 {
            steps.append {
                if i > 0 { controller.close(reason: "probe") }
                let t0 = CFAbsoluteTimeGetCurrent()
                let entry = EntryModel(EntryInputs())
                let h = PanelHomeModel(entry: entry, chips: [], sources: PanelSearchSources(apps: apps, clips: clips, notes: notes))
                let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
                model.entry = entry; model.home = h; model.mode = .home
                let tBuild = ms(t0)
                let t1 = CFAbsoluteTimeGetCurrent()
                controller.show(model: model, near: NSPoint(x: -30000, y: -30000))
                let tShow = ms(t1)
                CATransaction.flush()
                lines.append("panel-show visible=\(controller.isVisible) build=\(tBuild)ms show=\(tShow)ms show+draw=\(ms(t1))ms")
                home = h
            }
        }
        for word in ["wei", "fanyi", "jisuan"] {
            for i in 1...word.count {
                let q = String(word.prefix(i))
                var t0 = CFAbsoluteTimeGetCurrent(), tSearch = 0
                steps.append {
                    controller.resetResizeStats()
                    t0 = CFAbsoluteTimeGetCurrent()
                    home?.query = q
                    tSearch = ms(t0)
                }
                steps.append {
                    lines.append("key q=\(q) search=\(tSearch)ms results=\(home?.results.count ?? -1) resizes=\(controller.resizeCount) resizeTotal=\(Int(controller.resizeSeconds * 1000))ms")
                }
            }
            steps.append { home?.query = "" }
        }
        let bar = BarController()
        bar.clampsToScreen = false
        for _ in 0..<5 {
            steps.append {
                let t0 = CFAbsoluteTimeGetCurrent()
                bar.show(model: BarModel(ranking: [.copy, .translate, .ask, .paste]), down: CGPoint(x: -30000, y: -30000), up: CGPoint(x: -30000, y: -30000))
                CATransaction.flush()
                lines.append("bar-show \(ms(t0))ms")
            }
            steps.append { bar.hide() }
        }
        DispatchQueue.main.async { next() }
    }

    /// `--signals-selftest`（卡 54）：只读。打印此刻全部「禁止显示器休眠」类断言的持有者（解析到的 App，不打印进程名以外的内容），
    /// 再用真读取器跑一次总线：默认设置下 `display_assertion` 是否成立；另外把本机在跑的 UURemoteServer（如果有）合成一条显示器断言，验证 Helper 进程归属 + 默认忽略名单。
    static func runSignals() {
        var failures = 0
        let holds = SystemSignalReaders.powerAssertionsForSelfTest()
        let display = holds.filter { PowerAssertionFilter.displayTypes.contains($0.type) }
        let bus = SystemSignalBus(readers: SystemSignalReaders.make())
        var s = AutoPauseSettings(); s.displayAssertion = true
        bus.poll(now: Date(), settings: s)
        let report: [[String: Any]] = display.map { ["pid": Int($0.pid), "type": $0.type, "bundle": $0.bundleID ?? "nil", "app": $0.appName ?? "nil", "started": $0.startedAt.map { "\($0)" } ?? "nil"] }
        var synth: [String: Any] = ["note": "未运行 UURemoteServer，跳过合成"]
        if let pid = Self.firstPID(named: "UURemoteServer") {
            let owner = AssertionOwner.resolve(pid: pid)
            let hold = PowerHold(pid: Int32(pid), bundleID: owner.bundleID, type: "PreventUserIdleDisplaySleep", name: "synthetic", appName: owner.name)
            let holds = PowerAssertionFilter.holdsDisplay([hold], ignoring: s.ignoredAssertionApps, ownPID: getpid())
            let withoutIgnore = PowerAssertionFilter.holdsDisplay([hold], ignoring: [AppIdentity.bundleID], ownPID: getpid())
            synth = ["pid": Int(pid), "resolvedBundle": owner.bundleID ?? "nil", "resolvedName": owner.name ?? "nil", "NSRunningApplicationBundle": NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "nil",
                     "holdsDisplay_defaultIgnore": holds, "holdsDisplay_withoutRemoteList": withoutIgnore]
            if holds || owner.bundleID != "com.netease.uuremote" { failures += 1 }
        }
        let active = bus.isActive(.displayAssertion, at: Date())
        let out: [String: Any] = ["signals-selftest": failures == 0 ? "PASS" : "FAIL", "displayAssertionActive": active, "displayAssertions": report, "syntheticUURemoteServer": synth, "defaultIgnoredCount": s.ignoredAssertionApps.count]
        if let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]), let text = String(data: data, encoding: .utf8) { print(text) }
        exit(failures == 0 ? 0 : 1)
    }

    private static func firstPID(named name: String) -> pid_t? {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep"); p.arguments = ["-x", name]
        let pipe = Pipe(); p.standardOutput = pipe
        guard (try? p.run()) != nil else { return nil }
        p.waitUntilExit()
        let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return text.split(separator: "\n").first.flatMap { pid_t($0) }
    }

    /// `--entry-selftest`（卡 09）：只跑入口面板的纯逻辑，不起界面、不连数据库、不读写任何剪贴板。
    /// 注入假剪贴板 / 假窗口 / 假「刚才看的那页」，跑五个场景，输出每个场景的分区与首项 JSON；
    /// 运行前后通用剪贴板的 changeCount（只读数字）必须相等。全部符合期望退出 0，否则 1。
    static func runEntry() {
        let general = NSPasteboard.general
        let before = general.changeCount
        let now = Date()
        var failures = 0
        var report: [[String: Any]] = []
        let actions: [ActionID] = [.translate, .ask, .flomo, .copy, .google]
        let pinned = [PinnedEntry(kind: .url, name: "示例站点", value: "https://example.com"),
                      PinnedEntry(kind: .shortcut, name: "示例指令", value: "示例指令")]
        let browsers = BrowserCatalog.all

        var tracker = RecentPageTracker()
        _ = tracker.record(app: "com.google.Chrome", windowTitle: nil, pageTitle: "示例文章 - Google Chrome", url: "https://example.com/post/1?utm_source=x",
                           excludedApps: [], at: now.addingTimeInterval(-300))

        struct Scenario {
            let name: String
            let clip: EntryInputs.Clipboard?
            let front: String?, document: String?, title: String?
            let recent: RecentPage?
            let pinned: [PinnedEntry]
            let sections: [String], firstZone: String?
        }
        let fresh = EntryInputs.Clipboard(text: "示例文字", changedAt: now.addingTimeInterval(-30))
        let stale = EntryInputs.Clipboard(text: "示例文字", changedAt: now.addingTimeInterval(-600))
        let scenarios = [
            Scenario(name: "copied+web", clip: fresh, front: "com.apple.Safari", document: "https://example.com/a?utm_source=x", title: "示例页面 - Safari",
                     recent: nil, pinned: [], sections: [L("刚复制的"), L("当前页面")], firstZone: "clip"),
            Scenario(name: "file-only", clip: stale, front: "com.apple.Preview", document: "file:///Users/example/Documents/report.pdf", title: "report.pdf",
                     recent: nil, pinned: [], sections: [L("当前文档")], firstZone: "file"),
            Scenario(name: "pinned-only", clip: nil, front: "com.apple.finder", document: nil, title: nil,
                     recent: nil, pinned: pinned, sections: [L("常用入口")], firstZone: "pinned"),
            Scenario(name: "recent-page-only", clip: nil, front: "com.tencent.xinWeChat", document: nil, title: nil,
                     recent: tracker.current(at: now), pinned: [], sections: [L("刚才看的那页")], firstZone: "recent_page"),
            Scenario(name: "empty", clip: stale, front: "com.apple.finder", document: nil, title: nil,
                     recent: nil, pinned: [], sections: [], firstZone: nil),
        ]
        for sc in scenarios {
            let page = EntryPageResolver.resolve(frontApp: sc.front, document: sc.document, windowTitle: sc.title, recent: sc.recent, now: now)
            let model = EntryModel(EntryInputs(clipboard: sc.clip, clipActions: actions, page: page, installedBrowsers: browsers, pinned: sc.pinned), now: now)
            let labels = model.sections.map(\.label)
            let first = model.rows.first
            let ok = labels == sc.sections && first?.zone.rawValue == sc.firstZone && (sc.sections.isEmpty == (model.emptyHint != nil))
            if !ok { failures += 1 }
            var item: [String: Any] = [
                "scenario": sc.name, "ok": ok, "sections": model.sections.map { ["label": $0.label, "rows": $0.rows.count] as [String: Any] },
            ]
            if let first { item["first"] = ["zone": first.zone.rawValue, "title": first.title] }
            if let hint = model.emptyHint { item["emptyHint"] = hint }
            report.append(item)
        }
        let after = general.changeCount
        let untouched = before == after
        if !untouched { failures += 1 }
        let out: [String: Any] = ["entry-selftest": failures == 0 ? "PASS" : "FAIL", "pasteboardChangeCountUnchanged": untouched, "scenarios": report]
        if let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]), let text = String(data: data, encoding: .utf8) { print(text) }
        exit(failures == 0 ? 0 : 1)
    }

    /// `--clip-selftest`：只在**私有命名剪贴板**上依次写入 普通文本 / 重复文本 / 隐藏标记文本 / 密钥形态文本 / 自有标记文本，
    /// 跑同一套记录器，打印汇总 JSON；数据库用临时文件。通用剪贴板只对一下 changeCount（不读内容、不写），前后必须相等。
    static func runClip() {
        let general = NSPasteboard.general
        let generalBefore = general.changeCount
        let name = NSPasteboard.Name("dev.local.zapthen.clipselftest.\(getpid())")
        let pb = NSPasteboard(name: name)
        let tmp = NSTemporaryDirectory() + "zapthen-clipselftest-\(getpid()).sqlite"
        try? FileManager.default.removeItem(atPath: tmp)
        guard let store = try? Store(path: tmp) else { print("clip-selftest: store FAILED"); exit(1) }
        let adapter = NSPasteboardAdapter(pb)
        let recorder = ClipRecorder(pasteboard: adapter, store: store, frontApp: { "com.example.selftest" }, excludedApps: { [] })
        recorder.baseline()
        func write(_ text: String, extra: String? = nil) {
            if let extra {
                pb.clearContents()
                pb.declareTypes([.string, NSPasteboard.PasteboardType(extra)], owner: nil)
                pb.setString(text, forType: .string)
                pb.setData(Data([1]), forType: NSPasteboard.PasteboardType(extra))
            } else {
                adapter.writeText(text, own: false)
            }
            recorder.poll()
        }
        write("Zapthen selftest: ordinary text")
        write("Zapthen selftest: ordinary text")
        write("Zapthen selftest: hidden text", extra: "org.nspasteboard.ConcealedType")
        write("sk-selftest0000000000000000000000fake")
        adapter.writeText("Zapthen selftest: ordinary text", own: true)
        recorder.poll()
        let s = recorder.stats
        let json = "{\"recorded\":\(s.recorded),\"deduped\":\(s.deduped),\"skipped_concealed\":\(s.skippedConcealed),\"skipped_sensitive\":\(s.skippedSensitive),\"skipped_own\":\(s.skippedOwn)}"
        print(json)
        let expected = "{\"recorded\":2,\"deduped\":1,\"skipped_concealed\":1,\"skipped_sensitive\":1,\"skipped_own\":1}"
        let generalAfter = general.changeCount
        let rows = (try? store.clipCount()) ?? -1
        print("clip-selftest: general changeCount \(generalBefore) -> \(generalAfter) rows-in-db=\(rows)")
        let ok = json == expected && generalBefore == generalAfter && rows == 1
        pb.releaseGlobally()
        try? FileManager.default.removeItem(atPath: tmp)
        exit(ok ? 0 : 1)
    }

    /// `--excerpt-selftest`：用「公众号文章」的例子（带 scene / click_id 的短链、带浏览器后缀的标题）跑一遍摘录，
    /// 先逐字打印纯文本结果，再只在**私有命名剪贴板**上写入并回读纯文本与 HTML 两种类型；通用剪贴板只对一下 changeCount，前后必须相等。
    static func runExcerpt() {
        let general = NSPasteboard.general
        let generalBefore = general.changeCount
        let pb = NSPasteboard(name: NSPasteboard.Name("dev.local.zapthen.excerptselftest.\(getpid())"))
        let adapter = NSPasteboardAdapter(pb)
        let body = "选中的那段原文……"
        let source = Provenance.Source(title: "文章标题 - Google Chrome",
                                       url: "https://mp.weixin.qq.com/s/zrW2so0jiam0uC8fKCs8kg?scene=1&click_id=3", app: "Google Chrome")
        let plain = Provenance.excerptPlain(text: body, source: source)
        let expected = "“选中的那段原文……”\n\n🔗 《文章标题》https://mp.weixin.qq.com/s/zrW2so0jiam0uC8fKCs8kg"
        print(plain)
        adapter.writeRich(text: plain, html: Provenance.excerptHTML(text: body, source: source))
        let types = Set((pb.types ?? []).map(\.rawValue))
        let backPlain = pb.string(forType: .string)
        let backHTML = pb.string(forType: .html) ?? ""
        let generalAfter = general.changeCount
        var failures: [String] = []
        if plain != expected { failures.append("纯文本与预期不一致") }
        if backPlain != plain { failures.append("私有剪贴板回读的纯文本不一致") }
        if !types.contains("public.utf8-plain-text") || !types.contains("public.html") { failures.append("缺少纯文本或 HTML 类型 \(types.sorted())") }
        if !backHTML.contains("<blockquote>选中的那段原文……</blockquote>") || !backHTML.contains("<a href=\"https://mp.weixin.qq.com/s/zrW2so0jiam0uC8fKCs8kg\">《文章标题》</a>") {
            failures.append("HTML 里没有引用块或可点的标题链接")
        }
        print("excerpt-selftest: types=\(types.sorted()) plain-roundtrip=\(backPlain == plain) html-has-link=\(backHTML.contains("<a href="))")
        pb.releaseGlobally()
        failures += card11Checks()
        let generalEnd = general.changeCount
        if generalBefore != generalAfter || generalBefore != generalEnd { failures.append("通用剪贴板 changeCount 变了") }
        print("excerpt-selftest: general changeCount \(generalBefore) -> \(generalEnd)")
        print("excerpt-selftest: \(failures.isEmpty ? "PASS" : "FAIL " + failures.joined(separator: "; "))")
        exit(failures.isEmpty ? 0 : 1)
    }

    /// 卡 11 三件事，各用一块私有命名剪贴板 + 临时数据库，不碰通用剪贴板、不碰真实记录
    private static func card11Checks() -> [String] {
        var failures: [String] = []
        func privatePB(_ tag: String) -> NSPasteboard { NSPasteboard(name: NSPasteboard.Name("dev.local.zapthen.card11.\(tag).\(getpid())")) }

        // 1. 复制到脏网址 → 改写成干净的、打自有标记，历史只记一条干净的
        let pb1 = privatePB("link")
        let a1 = NSPasteboardAdapter(pb1)
        let dbPath = NSTemporaryDirectory() + "zapthen-card11-selftest-\(getpid()).sqlite"
        defer { try? FileManager.default.removeItem(atPath: dbPath) }
        let dirty = "https://www.xiaohongshu.com/explore/66a1b2c3?xsec_token=ABx9kQ%3D&xsec_source=pc_share&xhsshare=CopyLink"
        let clean = "https://www.xiaohongshu.com/explore/66a1b2c3"
        if let store = try? Store(path: dbPath) {
            let recorder = ClipRecorder(pasteboard: a1, store: store, frontApp: { "com.apple.Safari" }, excludedApps: { [] })
            let tidier = LinkTidier(pasteboard: a1, frontApp: { "com.apple.Safari" }, excludedApps: { [] })
            pb1.clearContents()
            pb1.declareTypes([.string, .URL], owner: nil)
            pb1.setString(dirty, forType: .string)
            pb1.setString(dirty, forType: .URL)
            let outcome = tidier.check()
            if case .cleaned(let c)? = outcome { recorder.adopt(changeCount: c) }
            let recorded = recorder.poll()
            let clips = (try? store.recentClips()) ?? []
            let own = (pb1.types ?? []).contains(NSPasteboard.PasteboardType(ClipMarkers.own))
            print("excerpt-selftest: link outcome=\(String(describing: outcome)) plain=\(pb1.string(forType: .string) ?? "-") url=\(pb1.string(forType: .URL) ?? "-") own=\(own) history=\(clips.count) recorded=\(String(describing: recorded))")
            if pb1.string(forType: .string) != clean || pb1.string(forType: .URL) != clean || !own { failures.append("网址没清干净或没打标记") }
            if clips.map(\.text) != [clean] { failures.append("历史不是恰好一条干净网址 \(clips.map(\.text))") }
        } else { failures.append("临时数据库打不开") }
        pb1.releaseGlobally()

        // 2. 同一篇连续摘录两段 → 合并稿逐字一致
        var chain = ExcerptChain()
        let src = Provenance.Source(title: "文章标题 - Google Chrome", url: "https://mp.weixin.qq.com/s/zrW2so0jiam0uC8fKCs8kg?scene=1", app: "Google Chrome")
        let t0 = Date()
        _ = chain.add("第一段原文", source: src, at: t0)
        let offer = chain.add("第二段原文", source: src, at: t0.addingTimeInterval(120))
        let merged = chain.merged?.quote ?? ""
        let expectedMerged = "“第一段原文”\n\n“第二段原文”\n\n🔗 《文章标题》https://mp.weixin.qq.com/s/zrW2so0jiam0uC8fKCs8kg"
        print("excerpt-selftest: merge offer=\(offer)")
        print(merged)
        if offer != 1 || merged != expectedMerged { failures.append("合并稿与预期不一致") }

        // 3. 按目标 App 选格式：Safari 里摘录 → 切到 Obsidian 改成 Markdown → 切到备忘录改回带 HTML → 外部复制后不再改
        let pb3 = privatePB("format")
        let a3 = NSPasteboardAdapter(pb3)
        let formatter = ClipFormatter(pasteboard: a3, format: { .auto }, ownBundleID: "dev.local.zapthen")
        let clip = RichClip.excerpt(texts: ["选中的那段原文……"], source: src)
        formatter.write(clip, targetApp: "com.apple.Safari", own: false)
        let s0 = (pb3.string(forType: .string) == clip.quote, pb3.string(forType: .html) != nil)
        let g1 = formatter.frontAppChanged(to: "md.obsidian")
        let s1 = (pb3.string(forType: .string) == clip.markdown, pb3.string(forType: .html) == nil)
        let g2 = formatter.frontAppChanged(to: "com.tencent.xinWeChat")
        let s2 = (pb3.string(forType: .string) == clip.quote, pb3.string(forType: .html) == nil)
        let g3 = formatter.frontAppChanged(to: "com.apple.Notes")
        let s3 = (pb3.string(forType: .string) == clip.quote, pb3.string(forType: .html) != nil)
        pb3.clearContents(); pb3.setString("别处复制的", forType: .string)
        let g4 = formatter.frontAppChanged(to: "md.obsidian")
        let untouched = pb3.string(forType: .string) == "别处复制的"
        print("excerpt-selftest: format safari=quote+html:\(s0) obsidian=\(g1?.rawValue ?? "-") md-only:\(s1) wechat=\(g2?.rawValue ?? "-") quote-only:\(s2) notes=\(g3?.rawValue ?? "-") quote+html:\(s3) after-external=\(g4?.rawValue ?? "none") untouched=\(untouched)")
        if !(s0 == (true, true) && g1 == .markdown && s1 == (true, true) && g2 == .chat && s2 == (true, true) && g3 == .rich && s3 == (true, true) && g4 == nil && untouched) {
            failures.append("按目标改格式不对")
        }
        pb3.releaseGlobally()
        return failures
    }

    static func run() {
        let tmp = NSTemporaryDirectory() + "zapthen-selftest-\(getpid()).sqlite"
        guard let store = try? Store(path: tmp) else { print("selftest: store FAILED"); exit(1) }
        let controller = AppController(store: store)
        let offscreen = NSPoint(x: -30000, y: -30000)
        controller.clampsToScreen = false
        controller.handle(SelectRequest(text: "serendipity", app: "com.apple.Safari"), mouse: offscreen)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            let wins = (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? [])
                .filter { ($0[kCGWindowOwnerPID as String] as? Int32) == getpid() && ($0[kCGWindowLayer as String] as? Int) == 101 }
            print("selftest: panel windows=\(wins.count)")
            for w in wins {
                let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
                print("selftest: layer=101 w=\(b["Width"] ?? 0) h=\(b["Height"] ?? 0) onscreen=\(w[kCGWindowIsOnscreen as String] ?? false)")
            }
            print("selftest: NSApp.isActive=\(NSApp.isActive)")
            try? FileManager.default.removeItem(atPath: tmp)
            exit(0)
        }
    }

    /// `--bar-selftest [数据库路径]`：把一次「拖选」从状态机一路走到小条窗口，全部在屏幕外、不读真实选区、不合成输入。
    /// 打印状态机命令序列、小条窗口层级 / 尺寸 / 能否成 key、NSApp 前台是否变化，再把一次漏弹和一条 dry 探针写进库并汇总。
    /// 给了数据库路径就保留该文件（用来回读）；没给就用临时文件并在结束时删除。
    static func runBar() {
        let args = CommandLine.arguments
        let keep = args.drop { $0 != "--bar-selftest" }.dropFirst().first.flatMap { $0.hasPrefix("-") ? nil : $0 }
        let path = keep ?? NSTemporaryDirectory() + "zapthen-barselftest-\(getpid()).sqlite"
        try? FileManager.default.removeItem(atPath: path)
        guard let store = try? Store(path: path) else { print("bar-selftest: store FAILED"); exit(1) }
        let controller = AppController(store: store)
        controller.clampsToScreen = false
        let frontBefore = NSWorkspace.shared.frontmostApplication?.processIdentifier
        print("bar-selftest: at start isActive=\(NSApp.isActive) front=\(frontBefore ?? -1)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { print("bar-selftest: +10ms isActive=\(NSApp.isActive)") }
        var failures = 0
        func check(_ ok: Bool, _ what: String) { print("bar-selftest: \(ok ? "PASS" : "FAIL") \(what)"); if !ok { failures += 1 } }

        var d = SelectionDetector()
        let down = CGPoint(x: -30000, y: -30000), up = CGPoint(x: -29800, y: -30000)
        let t0 = Date()
        _ = d.handle(.mouseDown(clickCount: 1, point: down), frontApp: "com.apple.Safari", now: t0)
        _ = d.handle(.mouseDragged(point: up), frontApp: "com.apple.Safari", now: t0)
        let readCmds = d.handle(.mouseUp(clickCount: 1, point: up, shift: false), frontApp: "com.apple.Safari", now: t0)
        print("bar-selftest: after mouseUp -> \(readCmds)")
        check(readCmds.count == 1, "mouseUp 之后状态机要求读一次选区")
        if case .read(let token, _)? = readCmds.first {
            let shown = d.readFinished(token: token, result: .text("serendipity"), frontApp: "com.apple.Safari", now: t0)
            check(shown.count == 1, "读到字之后状态机要求显示小条")
            if case .show(let text, let dn, let upPoint, let app)? = shown.first {
                let ok = controller.showBar(SelectRequest(text: text, app: app, source: "bar"), down: dn, up: upPoint)
                check(ok, "AppController.showBar 入库并上屏")
                print("bar-selftest: after showBar isActive=\(NSApp.isActive)")
            }
        }
        try? store.logBar(event: "shown", app: "com.apple.Safari", latencyMs: 96)

        // 漏弹：Terminal 里拖选，AX 读不到两次，随后用户按快捷键
        _ = d.handle(.mouseDown(clickCount: 1, point: down), frontApp: "com.apple.Terminal", now: t0)
        _ = d.handle(.mouseDragged(point: up), frontApp: "com.apple.Terminal", now: t0)
        if case .read(let token, _)? = d.handle(.mouseUp(clickCount: 1, point: up, shift: false), frontApp: "com.apple.Terminal", now: t0).first {
            _ = d.readFinished(token: token, result: .empty(reason: "no-selection"), frontApp: "com.apple.Terminal", now: t0)
            _ = d.readFinished(token: token, result: .empty(reason: "no-selection"), frontApp: "com.apple.Terminal", now: t0)
        }
        if let miss = d.hotkeyPressed(now: t0.addingTimeInterval(1.1)) {
            try? store.logBar(event: "miss", app: miss.app, reason: miss.reason, latencyMs: miss.ageMs)
            check(miss.app == "com.apple.Terminal" && miss.reason == "no-selection", "漏弹被识别并入库（\(miss.app ?? "?") \(miss.reason)）")
        } else { check(false, "应当识别出一次漏弹") }
        try? store.logBar(event: "miss", app: "com.dry.probe", reason: "probe", dry: true)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            let wins = (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? [])
                .filter { ($0[kCGWindowOwnerPID as String] as? Int32) == getpid() && ($0[kCGWindowLayer as String] as? Int) == 101 }
            print("bar-selftest: windows(layer 101)=\(wins.count)")
            for w in wins {
                let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
                print("bar-selftest: layer=101 w=\(b["Width"] ?? 0) h=\(b["Height"] ?? 0) x=\(b["X"] ?? 0) y=\(b["Y"] ?? 0)")
            }
            check(controller.isBarVisible, "小条可见")
            check(wins.count == 1, "窗口服务器里恰有 1 个层级 101 的窗口（小条）")
            check(wins.first.flatMap { $0[kCGWindowIsOnscreen as String] as? Bool } == true, "小条在窗口服务器里是在屏状态")
            print("bar-selftest: front before=\(frontBefore ?? -1) now=\(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1) (\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?")) self=\(getpid()) isActive=\(NSApp.isActive)")
            check(!NSApp.isActive, "NSApp 没有被激活")
            check(NSWorkspace.shared.frontmostApplication?.processIdentifier == frontBefore, "前台 App 未变")
            // 点「…」展开成完整面板：小条消失、面板出现
            controller.barMore()
            check(!controller.isBarVisible, "展开后小条消失")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                // optionAll 会列出已 orderOut 但对象还在的窗口，只数仍在屏的
                let after = (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? [])
                    .filter { ($0[kCGWindowOwnerPID as String] as? Int32) == getpid() && ($0[kCGWindowLayer as String] as? Int) == 101
                        && ($0[kCGWindowIsOnscreen as String] as? Bool) == true }
                check(after.count == 1, "展开后只剩面板一个窗口")
                check(NSWorkspace.shared.frontmostApplication?.processIdentifier == frontBefore, "展开后前台 App 仍未变")
                let rows = (try? store.barSummary()) ?? []
                for r in rows { print("bar-selftest: summary app=\(r.app) shown=\(r.shown) misses=\(r.misses)") }
                check(rows.contains { $0.app == "com.apple.Terminal" && $0.misses == 1 }, "按 App 汇总能回读漏弹")
                check(!rows.contains { $0.app == "com.dry.probe" }, "dry 探针不进汇总")
                if keep == nil { try? FileManager.default.removeItem(atPath: path) } else { print("bar-selftest: db kept at \(path)") }
                print("bar-selftest: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
                exit(failures == 0 ? 0 : 1)
            }
        }
    }

    /// 内存里的假剪贴板：只给 `--library-selftest` 用，永远不碰 NSPasteboard
    final class MemoryClipPasteboard: ClipPasteboard {
        private(set) var changeCount = 0
        private var store: [String: Data] = [:]
        func typeNames() -> [String] { Array(store.keys) }
        func plainText() -> String? { store[ClipMarkers.plainText].flatMap { String(data: $0, encoding: .utf8) } }
        func writeText(_ text: String, own: Bool) {
            store = [ClipMarkers.plainText: Data(text.utf8)]
            if own { store[ClipMarkers.own] = Data([1]) }
            changeCount += 1
        }
        func data(forType type: String) -> Data? { store[type] }
        func writeImage(_ data: Data, type: String, own: Bool) {
            store = [type: data]
            if own { store[ClipMarkers.own] = Data([1]) }
            changeCount += 1
        }
        /// 带文字的图（浏览器「拷贝图片」会附上图片地址）
        func writeImage(_ data: Data, type: String, text: String?) {
            writeImage(data, type: type, own: false)
            if let text { store[ClipMarkers.plainText] = Data(text.utf8) }
        }
    }

    /// `--library-selftest`（卡 15）：剪贴板记图片与「剪贴板与笔记」窗口列表模型的自检。**只自检就退出：不起界面、不登记快捷键、
    /// 不读写通用剪贴板、不碰真实库和真实附件目录**——数据库与图片目录都在临时目录里（`--dir=<路径>` 指定，默认系统临时目录），
    /// 剪贴板是内存假件。注入 4 张图（普通 / 同一张 / 来源 Shotbox / 超过 20 MB）、1 张来自被排除 App 的图和 2 段文字，打印每条的判定 JSON，
    /// 再跑窗口列表模型的筛选（图片 / 来源 App / 搜索词）输出条数。运行前后通用剪贴板 changeCount、真实目录文件数必须不变。
    static func runLibrary() {
        let general = NSPasteboard.general
        let before = general.changeCount
        let fm = FileManager.default
        let realDir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(AppIdentity.supportDirName, isDirectory: true)
        func realFiles() -> Int {
            var n = 0
            for sub in ["clips", "attachments"] {
                guard let e = fm.enumerator(at: realDir.appendingPathComponent(sub), includingPropertiesForKeys: [.isRegularFileKey]) else { continue }
                for case let u as URL in e where (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { n += 1 }
            }
            return n
        }
        let realBefore = realFiles()
        var base = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        if let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--dir=") }) { base = URL(fileURLWithPath: String(arg.dropFirst(6)), isDirectory: true) }
        let dir = base.appendingPathComponent("zapthen-library-selftest-\(getpid())", isDirectory: true)
        try? fm.removeItem(at: dir)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        guard dir.path != realDir.path, let store = try? Store(path: dir.appendingPathComponent("selftest.sqlite").path) else { print("library-selftest: store FAILED"); exit(1) }
        store.excludedApps = { ["com.1password.1password"] }

        func block(_ w: Int, _ h: Int, _ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> Data {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSColor(deviceRed: r, green: g, blue: b, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: w, height: h).fill()
            NSGraphicsContext.restoreGraphicsState()
            return rep.representation(using: .png, properties: [:])!
        }
        /// 随机噪点 PNG（压不下去），超过 20 MB
        func noise(_ side: Int) -> Data {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            var x: UInt64 = 0x9E3779B97F4A7C15
            let p = rep.bitmapData!
            for i in 0..<(rep.bytesPerRow * side) { x = x &* 6364136223846793005 &+ 1442695040888963407; p[i] = UInt8(truncatingIfNeeded: x >> 33) }
            return rep.representation(using: .png, properties: [:])!
        }
        let a = block(400, 300, 0.9, 0.4, 0.3), b = block(300, 300, 0.2, 0.5, 0.9), big = noise(3200)

        let pb = MemoryClipPasteboard()
        var app: String? = "com.apple.Safari"
        var clock = Date()
        let recorder = ClipRecorder(pasteboard: pb, store: store, frontApp: { app }, excludedApps: { store.excludedApps() }, now: { clock })
        recorder.baseline()
        var judged: [[String: Any]] = []
        func step(_ name: String, _ from: String?, _ write: () -> Void) {
            app = from
            clock = clock.addingTimeInterval(1)
            write()
            let o = recorder.poll()
            judged.append(["case": name, "app": from ?? "-", "outcome": o.map { "\($0)" } ?? "nochange"])
        }
        step("图片 A（普通）", "com.apple.Safari") { pb.writeImage(a, type: "public.png", own: false) }
        step("图片 A 再复制一次（哈希相同）", "com.apple.Safari") { pb.writeImage(a, type: "public.png", own: false) }
        step("图片 B 来源 Shotbox", "fyi.jiang.shotbox") { pb.writeImage(b, type: "public.png", own: false) }
        step("图片 C 超过 20 MB", "com.apple.Safari") { pb.writeImage(big, type: "public.png", own: false) }
        step("图片 D 来自被排除的 App", "com.1password.1password") { pb.writeImage(b, type: "public.png", own: false) }
        step("图片 B 来自 Safari（带图片地址文字）", "com.apple.Safari") { pb.writeImage(b, type: "public.png", text: "https://example.com/b.png") }
        step("文字", "com.apple.Notes") { pb.writeText("Zapthen library selftest: ordinary text", own: false) }
        step("链接", "com.apple.Safari") { pb.writeText("https://example.com/library-selftest", own: false) }
        step("自己写回的图 A（自有标记）", "com.apple.Safari") { pb.writeImage(a, type: "public.png", own: true) }

        let images = ClipImageStore(root: store.items.baseDirectory)
        let s = recorder.stats
        let rows = (try? store.recentClips(limit: 50)) ?? []
        let suiteName = "zapthen.library.selftest.\(getpid())"
        let suite = UserDefaults(suiteName: suiteName)!
        let model = LibraryModel(store: store, vault: MemoryVault(), defaults: suite, tab: .clipboard)
        func count(_ f: (LibraryModel) -> Void) -> Int { f(model); return model.rows.count }
        let all = count { $0.typeFilter = .all; $0.appFilter = nil; $0.query = "" }
        let onlyImages = count { $0.typeFilter = .image }
        let onlyText = count { $0.typeFilter = .text }
        let onlyLinks = count { $0.typeFilter = .link }
        let safari = count { $0.typeFilter = .all; $0.appFilter = "com.apple.Safari" }
        let notes = count { $0.appFilter = nil; $0.query = "selftest" }
        let imagesFromSafari = count { $0.typeFilter = .image; $0.appFilter = "com.apple.Safari"; $0.query = "" }

        let outcomes = judged.map { $0["outcome"] as? String ?? "" }
        let expectedOutcomes = ["recordedImage", "dedupedImage", "skippedShotbox", "imageTooLarge", "skippedApp", "recordedImage", "recorded", "recorded", "skippedOwn"]
        var failures: [String] = []
        if outcomes != expectedOutcomes { failures.append("判定与预期不一致 \(outcomes)") }
        if images.fileCount() != 4 { failures.append("图片目录文件数应为 4（两张图 × 原图和缩略图），实际 \(images.fileCount())") }
        if all != 5 || onlyImages != 3 || onlyText != 1 || onlyLinks != 1 || safari != 4 || notes != 2 || imagesFromSafari != 3 {
            failures.append("窗口列表筛选条数不对 all=\(all) image=\(onlyImages) text=\(onlyText) link=\(onlyLinks) safari=\(safari) 搜索=\(notes) safari图=\(imagesFromSafari)")
        }
        let after = general.changeCount
        let realAfter = realFiles()
        if before != after { failures.append("通用剪贴板 changeCount 变了") }
        if realBefore != realAfter { failures.append("真实附件目录文件数变了") }
        let out: [String: Any] = [
            "library-selftest": failures.isEmpty ? "PASS" : "FAIL",
            "judged": judged,
            "stats": ["recorded": s.recorded, "images": s.images, "images_deduped": s.imagesDeduped, "images_too_large": s.imagesTooLarge,
                      "skipped_shotbox": s.skippedShotbox, "skipped_app": s.skippedApp, "skipped_own": s.skippedOwn],
            "db": ["clips_rows": rows.count, "image_rows": rows.filter { $0.image != nil }.count, "items": (try? store.items.total()) ?? -1,
                   "image_files": images.fileCount(), "image_bytes": (try? store.clipImageBytes()) ?? -1],
            "window_model": ["all": all, "image": onlyImages, "text": onlyText, "link": onlyLinks, "app_safari": safari, "query_selftest": notes, "image_and_safari": imagesFromSafari],
            "pasteboardChangeCountUnchanged": before == after,
            "realAttachmentFiles": ["before": realBefore, "after": realAfter],
            "failures": failures,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]), let text = String(data: data, encoding: .utf8) { print(text) }
        suite.removePersistentDomain(forName: suiteName)
        try? fm.removeItem(at: dir)
        exit(failures.isEmpty ? 0 : 1)
    }
}
