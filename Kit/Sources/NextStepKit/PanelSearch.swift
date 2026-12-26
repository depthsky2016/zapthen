import Foundation
import ItemsCore

// 卡 12（0.13.0）：随手面板打字后的统一结果。分组固定顺序：算式 / App / 系统设置 / 动作 / 剪贴板 / 常用入口 / 兜底，
// 每组最多 5 条；总分最高的一条默认高亮（同分取靠前的）。纯逻辑，没有任何系统调用。

public enum SearchKind: String, Sendable, CaseIterable {
    case calc, app, settings, action, library, note, clip, pinned, fallback
    /// 卡 17：关闭 / 强制退出 / 端口
    case process
    /// 0.20.0：小工具——一句话直接出的结果行 / 「打开 X」入口行
    case tool, toolOpen
    /// 卡 18：Zapthen 自己的设置项
    case zapthenSettings
    /// 卡 17：浏览器书签
    case bookmark
    /// 0.33.0：文件架里的文件
    case shelf
}

public enum SearchCommand: Equatable {
    case calc(result: String)
    /// 0.32.0：面板命令「发送剪贴板里的内容…」：回到首页并展开剪贴板那一行的发送选项（在 PanelHomeModel 里处理）
    case clipSendOpen
    /// 0.33.0：文件架里的一个文件（回车 = 展开「发送…」，→ 展开全部动作；在 PanelHomeModel 里处理）
    case shelfFile(id: String)
    /// 0.33.0：面板命令「文件架」：打开文件架视图
    case openShelf
    case app(path: String, usageKey: String)
    case settings(id: String)
    /// 卡 18：打开 Zapthen 设置的某一页（`SettingsRootView.Page.rawValue`）
    case zapthenSettings(page: String, focus: String? = nil)
    /// 入口面板里已有的行（动作 / 常用入口），执行方式和不打字时点它一样
    case entry(EntryRow)
    /// 卡 14：笔记 / 摘录（积累层里的条目），回车打开笔记小窗
    case note(id: String)
    case clip(id: Int64, text: String)
    /// 卡 17：结束一个 App（回车先在行内二次确认）
    case quitApp(pid: Int32, name: String, force: Bool)
    /// 卡 17：结束占用某端口的进程
    case killPort(pid: Int32, command: String, port: Int)
    /// 0.20.0：一句话直接算出的小工具结果（回车复制 answer，⌘回车贴到前台，→ / Tab 带着 values 展开到「小工具」窗口）
    case toolResult(tool: ToolID, answer: String, values: [String: String])
    /// 0.20.0：打开「小工具」窗口：tool 为 nil 是总入口（停在上次用的那个）；seed 非空时放进自由计算的第一行
    case openTool(tool: ToolID?, seed: String)
    /// 0.22.0：认出了是哪个工具但没算出来——「打开 X（已填…）」，带着已解析的值展开到窗口
    case openToolPrefilled(tool: ToolID, values: [String: String])
    /// 0.22.0：命令没有匹配时的一句说明（没有程序在用端口 3000…），回车不做任何事
    case notice(text: String)
    /// 0.24.0：防休眠——开（按选的时长）/ 关
    case keepAwakeStart(KeepAwakeChoice)
    case keepAwakeStop
    /// 0.24.0：网页快开——用默认浏览器打开这个网址（builtin 只用于遥测：是内置站点还是自己加的）
    case webOpen(url: String, builtin: Bool)
    /// 0.24.0：`二维码 文字`——打开二维码窗口（复制图片 / 存到下载）
    case devQR(text: String)
    /// 0.22.0：截图（框选屏幕一块放进剪贴板）
    case screenshot
    /// 0.22.0：识别剪贴板里那张图上的文字
    case recognizeClipboardText
    /// 0.23.0：开始一个计时（倒计时 / 秒表 / 番茄钟）
    case timerStart(TimerSpec)
    /// 0.23.0：对正在跑的计时：暂停 / 继续 / 停止
    case timerAction(TimerAction)
    /// 0.31.0：健康提醒——记一杯水 / 暂停提醒 1 小时 / 恢复提醒
    case healthCup, healthPause, healthResume
    /// 0.34.0：命令表里的一条新命令（按 id 执行）
    case command(id: String)
    /// 0.36.0：口令提供者给的结果行：回车执行命令表里的 `id`，`payload` 随行带给执行闭包
    case providerAction(id: String, payload: String)
    /// 0.31.0：稍后提醒我——建一条一次性提醒 / 取消一条待提醒的
    case laterCreate(text: String, due: Date)
    case laterCancel(id: String)
    /// 卡 17：用书签所属的浏览器打开
    case bookmark(url: String, browser: String, source: TelemetryEvent.BookmarkSource)
    /// 卡 17：把输入的字记成系统提醒事项里的待办
    case fallbackTodo(query: String)
    /// 卡 15：打开「剪贴板与笔记」窗口
    case openLibrary
    /// 0.21.0：新建一条笔记（打开笔记页、空白编辑区）
    case newNote
    /// 卡 14：把输入的字记成一条笔记
    case fallbackNote(query: String)
    case fallbackSearch(query: String)
    case fallbackAsk(query: String)
    case fallbackFlomo(query: String)
    /// 0.69.0：打的是一整句外文 /「翻译 …」：翻译这段
    case fallbackTranslate(query: String)
}

/// 0.22.0：结果行上回车的三种复制：纯数字 / 带单位 / 「算式 = 结果」
public enum ToolCopyVariant: String, Sendable { case plain, withUnit, equation }

public struct SearchRow: Identifiable, Equatable {
    public let id: Int
    public let kind: SearchKind
    public let command: SearchCommand
    public let title: String
    public let detail: String
    public let symbol: String
    /// App 行用真实图标：.app 路径
    public let iconPath: String?
    public let score: Double
    /// ⌘1–9 直选的数字（前 9 行有）
    public let digit: Int?
    /// 0.22.0：回车 / ⌥回车 / ⇧回车 复制什么（纯数字 / 带单位 / 算式 = 结果）；小工具结果行和算式行才有
    public var copyPlain: String? = nil
    /// 0.71.0：没有图标时画首字用的名字（网站搜索的行用网站名，不用整句标题）
    public var iconName: String? = nil
    public var copyWithUnit: String? = nil
    public var copyEquation: String? = nil
    /// 0.22.0：结果下面的附加行（其它常用币种、同类常用单位…）
    public var extraLines: [String] = []
    /// 0.36.0：这一行来自哪个口令提供者的哪个异步答案（`<提供者 id>#<序号>`）；占位行回填时靠它认位置。同步行和别的来源是 nil
    public var providerKey: String? = nil
    /// 0.38.0：提供者行带的右侧读数 / 展开图 / 展开动作（行情）；别的行都是空
    public var trailing: ProviderTrailing? = nil
    public var charts: [ProviderChart] = []
    public var actions: [ProviderAction] = []
    /// 0.44.0（卡 45）：排序学习的键（`<来源 id>|<命中键>`）、文件 / 文件夹的路径（有它的行展开的是统一文件动作）
    public var learn: String? = nil
    public var filePath: String? = nil

    /// 0.42.0：这一行是口令提供者给的（行情等）：底部提示按它的类型给，不套用笔记 / 搜索那一套（「记成笔记」「连同刚复制的」与它们无关）
    public var fromProvider: Bool {
        if providerKey != nil || trailing != nil || !actions.isEmpty || learn != nil || filePath != nil { return true }
        if case .providerAction = command { return true }
        return false
    }

    /// 0.45.0：标题是被遮住的密钥（笔记 / 剪贴板行）：图标换成锁，说明行换成「像是密钥，已遮住」
    var secretMasked: Bool { (kind == .note || kind == .clip) && detail.hasPrefix(L("像是密钥，已遮住")) }

    /// 0.22.0：「打开 X（已填…）」兜底行：两行显示，第二行写缺什么
    var isPrefilledOpen: Bool { if case .openToolPrefilled = command { true } else { false } }

    /// 卡 17：结束进程这类动作，回车先在行内二次确认
    public var needsConfirm: Bool {
        switch command { case .quitApp, .killPort, .laterCancel: true; default: false }
    }
}

extension SearchRow {
    /// 0.44.0：提供者的一行变成结果行（回填、原地替换、范围里的结果共用这一处）
    public init(provider r: ProviderRow, id: Int, digit: Int?, providerKey: String? = nil) {
        self.init(id: id, kind: .action, command: PanelSearch.providerCommand(r), title: r.title, detail: r.detail, symbol: r.symbol, iconPath: r.iconPath, score: r.score, digit: digit)
        copyPlain = r.copyPlain; extraLines = r.extraLines
        trailing = r.trailing; charts = r.charts; actions = r.actions
        learn = r.learn; filePath = r.filePath; self.providerKey = providerKey
    }
}

public struct PanelSearchSources {
    public var apps: [AppEntry]
    /// 同分时的加成（0...9），键是 `AppEntry.usageKey`
    public var appBonus: [String: Double]
    public var settings: [SystemSettingsItem]
    /// 入口面板里的动作行（刚复制 / 页面 / 文件）与常用入口行
    public var entryRows: [EntryRow]
    /// 剪贴板历史（历史关着时传空）
    public var clips: [ClipItem]
    /// 卡 14：笔记与摘录（新的在前，App 层取最近一批）
    public var notes: [ItemRecord]
    /// 卡 14：2 分钟内刚复制的文字（已一行化截短）；有的话「记一下」那行提示 ⌥回车会带上它
    public var freshClipPreview: String?
    public var now: Date
    /// 卡 17：正在运行的 App（「关闭 微信」要用）与端口查询（「端口 3000」；同步，App 层用 lsof）
    public var runningApps: [RunningAppRef]
    /// 2026-12-22：正在运行的 App 用到才取（只有打了「关闭 xx」才用得上，不必每次呼出面板都把全部进程问一遍）。`runningApps` 非空时以它为准
    public var runningAppsProvider: (() -> [RunningAppRef])? = nil
    public var ownBundleID: String?
    public var ownPID: Int32
    public var portLookup: (Int) -> [PortProcess]
    public var currentUID: UInt32
    /// 卡 17：各浏览器的书签（内存索引）
    public var bookmarks: [BookmarkEntry]
    /// 0.20.0：小工具的数据（汇率、节假日、语言）；nil 用内置快照
    public var toolContext: ToolContext?
    /// 0.22.0：设置里打开了「截图」
    public var screenshotEnabled = false
    /// 0.22.0：此刻剪贴板里有一张图（「识别文字」那一行据此写说明）
    public var clipboardHasImage = false
    /// 0.32.0：首页有刚复制的东西可以发送（「发送剪贴板里的内容…」这一行据此出现）
    public var clipSendAvailable = false
    /// 0.33.0：文件架里的文件（临时 + 常用）和「发送…」要列的聊天 App；文件架是空的就传空
    public var shelf: [ShelfFileRef] = []
    public var shelfChats: [ChatTarget] = []
    /// 0.23.0：此刻剪贴板里的文字（最多取前 20 万字符）；「字数」「字数统计」后面没写文字时统计它
    public var clipboardText: String? = nil
    /// 0.23.0：正在跑的计时（面板里打「计时」时列出暂停 / 停止）
    public var timerSession: TimerSession? = nil
    /// 0.24.0：防休眠此刻开着的状态（nil = 关着）
    public var keepAwakeState: KeepAwakeEngine.State? = nil
    /// 0.31.0：健康提醒此刻的状态（杯数、下一次、是否暂停）；健康提醒没加载时 App 层传 nil
    public var health: HealthSnapshot? = nil
    public var healthPaused = false
    /// 0.31.0：待到点的一次性提醒（按时间先后）
    public var laterPending: [LaterReminder] = []
    public var calendar: Calendar = .current
    /// 0.24.0：生效的网页快开（内置 + 自己加的；没加载「网页快开」时 App 层传空也没关系，这里自己再看一次开关）
    public var webShortcuts: [WebShortcut] = []
    /// 0.34.0：命令表里带面板口令的新命令（由 `CommandTable.panelEntries` 给出；打整句口令就出一行，回车走命令表的执行闭包）
    public var commandEntries: [PanelCommandEntry] = []
    /// 0.36.0：口令提供者注册表（新口令只许在这里注册；测试里换成自己的）
    public var providers: PanelProviderRegistry = .shared
    /// 0.44.0：搜索来源登记表（范围前缀、开关、排序学习；测试里换成自己的）
    public var searchSources: SearchSourceRegistry = .shared
    /// 0.71.0：备用搜索要出哪几行、什么时候出（App 层从 FallbackStore 取；默认 = 自带五件、结果少时才出）
    public var fallbacks: [FallbackItem] = FallbackStore.builtins
    public var fallbackPlacement: FallbackPlacement = .auto

    public init(apps: [AppEntry] = [], appBonus: [String: Double] = [:], settings: [SystemSettingsItem] = SystemSettingsCatalog.items,
                entryRows: [EntryRow] = [], clips: [ClipItem] = [], notes: [ItemRecord] = [], freshClipPreview: String? = nil, now: Date = Date(),
                runningApps: [RunningAppRef] = [], ownBundleID: String? = nil, ownPID: Int32 = 0,
                portLookup: @escaping (Int) -> [PortProcess] = { _ in [] }, currentUID: UInt32 = 0, bookmarks: [BookmarkEntry] = [], toolContext: ToolContext? = nil) {
        self.bookmarks = bookmarks; self.toolContext = toolContext
        self.runningApps = runningApps; self.ownBundleID = ownBundleID; self.ownPID = ownPID; self.portLookup = portLookup; self.currentUID = currentUID
        self.apps = apps; self.appBonus = appBonus; self.settings = settings; self.entryRows = entryRows; self.clips = clips; self.notes = notes
        self.freshClipPreview = freshClipPreview; self.now = now
    }
}

public enum PanelSearch {
    /// 2026-12-22：剪贴板历史 / 笔记折好的搜索键（进程里各一份，见 SearchKeys.swift）
    static let clipKeys = SearchKeyCache<Int64>()
    static let noteKeys = SearchKeyCache<String>()

    /// 把这批剪贴板历史和笔记的搜索键先折好（预演时做）：用户敲第一个字时不用再等；顺带把已经不在列表里的旧键放掉
    public static func warmKeys(clips: [ClipItem], notes: [ItemRecord]) {
        clipKeys.withKeys { key in for c in clips where c.image == nil { _ = key(c.id, c.text) } }
        clipKeys.prune(keeping: Set(clips.map(\.id)), liveCount: clips.count)
        noteKeys.withKeys { key in for n in notes { _ = key(n.id, n.text) } }
        noteKeys.prune(keeping: Set(notes.map(\.id)), liveCount: notes.count)
    }

    /// 2026-11-18：启动后空闲时先把搜索跑一遍（拼音键、设置目录、口令表这些第一次用才建的东西），
    /// 屏幕外探针实测第一个字要 105ms、之后每个字 12ms；预热之后第一个字就和之后一样。只在主线程调，返回耗时（秒）
    @MainActor @discardableResult
    public static func prewarm(apps: [AppEntry], bookmarks: [BookmarkEntry] = []) -> TimeInterval {
        let t0 = CFAbsoluteTimeGetCurrent()
        var s = PanelSearchSources(apps: apps, bookmarks: bookmarks)
        s.toolContext = ToolContext(enabled: [])
        for q in ["a", "w", "zh"] { _ = run(query: q, sources: s) }
        return CFAbsoluteTimeGetCurrent() - t0
    }

    /// 卡 15：「打开剪贴板与笔记」这一行的搜索别名
    static let newNoteNames = ["新建笔记", "新笔记", "写笔记", "记笔记", "new note", "create note", "new notes"]
    static let screenshotNames = ["截图", "截屏", "屏幕截图", "截一张", "截个图", "screenshot", "screen capture", "capture screen"]
    static let ocrNames = ["识别文字", "文字识别", "提取文字", "图片转文字", "图转文", "ocr", "recognize text", "extract text"]
    static let libraryNames = ["打开剪贴板与笔记", "剪贴板与笔记", "剪贴板", "笔记", "摘录", "片段", "clipboard", "clipboard and notes", "clipboard history"]
    public static let perGroup = 5
    /// 整张结果列表最多显示几行（面板高度的上限）；兜底和算式不被挤掉
    public static let maxRows = 12
    /// 结果少于几条时追加兜底
    public static let fallbackThreshold = 3

    public static func run(query raw: String, sources s: PanelSearchSources) -> [SearchRow] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let q = Pinyin.normalizeQuery(trimmed)

        // 0.44.0：范围前缀（「f 合同」）——只搜这个来源，其余来源和兜底都不出
        let leadTrimmed = String(raw.drop { $0.isWhitespace })           // 0.48.0：只打了「f 」（后面还没字）也算进入范围，所以这里不去掉末尾空格
        if let sc = s.searchSources.scope(of: leadTrimmed) {
            let loaded = (s.toolContext ?? ToolContext(now: s.now, language: Localizer.effectiveLanguage)).enabled
            var rows: [SearchRow] = []
            for (i, hit) in s.providers.hits(for: leadTrimmed, loaded: loaded).enumerated() where hit.providerID == "src." + sc.source.id {
                switch hit.answer {
                case .rows(let list):
                    for r in list.prefix(hit.maxRows) { rows.append(SearchRow(provider: r, id: rows.count, digit: rows.count + 1 <= 9 ? rows.count + 1 : nil)) }
                default:
                    for r in hit.answer.fastRows.prefix(hit.maxRows) { rows.append(SearchRow(provider: r, id: rows.count, digit: rows.count + 1 <= 9 ? rows.count + 1 : nil)) }
                    if let a = hit.answer.asyncPart { rows.append(SearchRow(provider: a.placeholder, id: rows.count, digit: rows.count + 1 <= 9 ? rows.count + 1 : nil, providerKey: hit.key(i))) }
                }
            }
            return rows
        }

        struct Draft {
            var kind: SearchKind; var command: SearchCommand; var title: String; var detail: String; var symbol: String; var icon: String?; var score: Double
            var plain: String? = nil, withUnit: String? = nil, equation: String? = nil, extra: [String] = []
            var providerKey: String? = nil
            var trailing: ProviderTrailing? = nil, charts: [ProviderChart] = [], actions: [ProviderAction] = []
            var learn: String? = nil, filePath: String? = nil
            var iconName: String? = nil
        }
        var groups: [[Draft]] = []
        /// 同档里名字越短越接近输入（「rl」命中「日历」比「日历清单」更准）：最多 0.05，比常用度加成小
        func shorterBonus(_ q: String, _ name: String) -> Double {
            let n = max(Pinyin.keys(name).compact.count, 1)
            return 0.05 * Double(min(q.count, n)) / Double(n)
        }
        func sortedPrefix(_ items: [Draft]) -> [Draft] {
            Array(items.enumerated().sorted { $0.element.score != $1.element.score ? $0.element.score > $1.element.score : $0.offset < $1.offset }
                .map(\.element).prefix(perGroup))
        }

        // 算式
        let calcResult = Calculator.evaluate(trimmed)
        if let result = calcResult {
            let expr = Calculator.normalize(trimmed)
            groups.append([Draft(kind: .calc, command: .calc(result: result), title: result, detail: expr + " · " + L("回车复制 · ⌘↩ 开自由计算"), symbol: "equal.square", icon: nil, score: 1000,
                                 plain: result, withUnit: result, equation: expr + " = " + result)])
        }

        // 0.20.0 小工具：一句话直接出结果（汇率 / 日期 / 折扣 / 大写…）。算式归 Calculator，不重复出
        var shownTool: ToolID?
        if calcResult == nil {
            let ctx = s.toolContext ?? ToolContext(now: s.now, language: Localizer.effectiveLanguage)
            if let m = ToolParser.parse(trimmed, ctx: ctx) {
                shownTool = m.tool
                if m.tool == .dev {
                    // 0.24.0：开发者工具的结果是一大段文字（JSON、UUID 列表、哈希）：标题取一行，回车复制完整结果；二维码打开二维码窗口
                    if let qr = m.output.qrText {
                        groups.append([Draft(kind: .tool, command: .devQR(text: qr), title: L("生成二维码"), detail: ClipListModel.oneLine(qr, 40) + " · " + L("回车查看，可复制或存图"), symbol: "qrcode", icon: nil, score: 1000)])
                    } else {
                        groups.append([Draft(kind: .tool, command: .toolResult(tool: .dev, answer: m.output.answer, values: m.values), title: ClipListModel.oneLine(m.output.answer, 64),
                                             detail: m.output.summary + " · " + L("回车复制完整结果"), symbol: m.tool.symbol, icon: nil, score: 1000,
                                             plain: m.output.copyPlain, withUnit: m.output.copyWithUnit, equation: m.output.copyEquation)])
                    }
                } else {
                groups.append([Draft(kind: .tool, command: .toolResult(tool: m.tool, answer: m.output.answer, values: m.values), title: m.output.answer, detail: m.output.panelDetail, symbol: m.tool.symbol, icon: nil, score: 1000,
                                     plain: m.output.copyPlain, withUnit: m.output.copyWithUnit, equation: m.output.copyEquation,
                                     extra: m.output.alternatives.prefix(3).map(\.display))])
                }
            } else if let op = DevTool.bareOp(trimmed, ctx), let clip = s.clipboardText, !clip.isEmpty,
                      let out = ToolEngine.compute(.dev, values: ["op": op.rawValue, "text": clip], ctx: ctx) {
                // 0.24.0：只写了「md5」「驼峰」——处理剪贴板里的文字
                shownTool = .dev
                if let qr = out.qrText {
                    groups.append([Draft(kind: .tool, command: .devQR(text: qr), title: L("生成二维码"), detail: L("剪贴板里的文字") + " · " + L("回车查看，可复制或存图"), symbol: "qrcode", icon: nil, score: 1000)])
                } else {
                    groups.append([Draft(kind: .tool, command: .toolResult(tool: .dev, answer: out.answer, values: ["op": op.rawValue, "text": clip]), title: ClipListModel.oneLine(out.answer, 64),
                                         detail: L("剪贴板里的文字") + " · " + out.summary, symbol: ToolID.dev.symbol, icon: nil, score: 1000,
                                         plain: out.copyPlain, withUnit: out.copyWithUnit, equation: out.copyEquation)])
                }
            } else if ctx.isLoaded(.wordcount), WordCountTool.isBareKeyword(trimmed), let clip = s.clipboardText, !clip.isEmpty,
                      let out = ToolEngine.compute(.wordcount, values: ["text": clip], ctx: ctx) {
                // 0.23.0：只写了「字数」——统计剪贴板里的文字
                shownTool = .wordcount
                groups.append([Draft(kind: .tool, command: .toolResult(tool: .wordcount, answer: out.answer, values: ["text": clip]), title: out.answer, detail: L("剪贴板里的文字") + " · " + out.summary, symbol: ToolID.wordcount.symbol, icon: nil, score: 1000,
                                     plain: out.copyPlain, withUnit: out.copyWithUnit, equation: out.copyEquation, extra: out.alternatives.prefix(3).map(\.display))])
            } else if let p = ToolParser.partial(trimmed, ctx: ctx) {
                // 0.22.0 H4：认出是哪个工具但没算出来：给一行「打开 X（已填…）」，第二行写缺什么
                let filled = ClipListModel.oneLine(p.filled, 28)
                groups.append([Draft(kind: .toolOpen, command: .openToolPrefilled(tool: p.tool, values: p.values),
                                     title: filled.isEmpty ? L("打开%@", p.tool.title) : L("打开%1$@（已填 %2$@）", p.tool.title, filled),
                                     detail: p.reason ?? L("小工具"), symbol: p.tool.symbol, icon: nil, score: 950)])
            }
        }

        // 0.69.0：像问题 → 「问 AI」，像整句外文 → 「翻译」，排在 App / 剪贴板 / 笔记之前（算式、小工具、命令、App 名精确命中仍在它上面）
        // 放在小工具之后：「8pm new york to beijing」「word count …」这类认出了小工具的句子不再加这一行
        let toolHit = groups.contains { $0.contains { [.tool, .toolOpen].contains($0.kind) } }
        let intent: QueryIntent? = calcResult == nil && !toolHit ? QueryIntent.detect(trimmed) : nil
        switch intent {
        case .ask(let text)?:
            groups.append([Draft(kind: .fallback, command: .fallbackAsk(query: text), title: L("问 AI：%@", ClipListModel.oneLine(text, 40)),
                                 detail: L("回车问，答案就在这里"), symbol: "sparkles", icon: nil, score: QueryIntent.score)])
        case .translate(let text)?:
            groups.append([Draft(kind: .fallback, command: .fallbackTranslate(query: text), title: L("翻译：%@", ClipListModel.oneLine(text, 40)),
                                 detail: L("回车翻译，结果可复制"), symbol: "character.bubble", icon: nil, score: QueryIntent.score)])
        case nil: break
        }

        /// 0.71.0：备用搜索那几行，按用户排的顺序；第一行分最高，全空时回车就是它
        func fallbackDrafts() -> [Draft] {
            // 0.50.0：`w 关键词` 只有「在小浏览器里打开」认前缀，其余行用去掉前缀后的词
            let text = MiniBrowserQuery.strippingPrefix(trimmed)
            let shortQ = ClipListModel.oneLine(text, 18)
            let list = s.fallbacks.filter { !($0.kind == .ask && intent != nil) }       // 上面已经有「问 AI」/「翻译」那一行，这里不再重复「问一下」
            return list.enumerated().compactMap { i, f in
                let score = s.fallbackPlacement == .before ? NameMatch.contains - Double(i) * 0.01 : 1.2 - Double(i) * 0.1
                func draft(_ c: SearchCommand, _ title: String, _ detail: String, _ symbol: String) -> Draft { Draft(kind: .fallback, command: c, title: title, detail: detail, symbol: symbol, icon: nil, score: score) }
                switch f.kind {
                case .note: return draft(.fallbackNote(query: text), L("记成笔记：%@", shortQ), s.freshClipPreview.map { L("⌥↩ 带上「%@」", $0) } ?? L("⌥↩ 连同刚复制的"), "note.text")
                case .todo: return draft(.fallbackTodo(query: text), L("记成待办：%@", shortQ), L("提醒事项"), "checklist")
                case .search: return draft(.fallbackSearch(query: text), L("用搜索引擎搜「%@」", shortQ), "", "magnifyingglass")
                case .ask: return draft(.fallbackAsk(query: text), L("问一下「%@」", shortQ), "", "sparkles")
                case .flomo: return draft(.fallbackFlomo(query: text), L("记到 flomo"), ClipListModel.oneLine(text, 18), "square.and.pencil")
                case .site:
                    guard let u = f.url(text) else { return nil }
                    var d = draft(.providerAction(id: FallbackSearch.openCommandID, payload: u.absoluteString), f.rowTitle(shortQ), "", "safari")
                    d.iconName = f.displayName
                    return d
                }
            }
        }

        // 0.23.0：计时器（加载后才有）：一句话直接开始；搜「计时 / 秒表 / 番茄钟」列出几个快捷开始，正在跑时再列暂停 / 停止
        let timerCtx = s.toolContext ?? ToolContext(now: s.now, language: Localizer.effectiveLanguage)
        // 0.31.0：带事情内容的「30 分钟后提醒我关火」是一次性提醒，不是计时器；不带内容的「5分钟后提醒我」仍是计时器
        let laterDraft: LaterDraft? = (timerCtx.enabled.contains(.timer) && calcResult == nil) ? LaterReminderParser.parse(trimmed, now: s.now, calendar: s.calendar) : nil
        if timerCtx.enabled.contains(.timer) {
            var rows: [Draft] = []
            let go = L("回车开始 · 到点弹一条无声通知")
            if let d = laterDraft {
                rows.append(Draft(kind: .action, command: .laterCreate(text: d.text, due: d.due), title: L("%1$@ 提醒我：%2$@", LaterReminderParser.whenText(d.due, now: s.now, calendar: s.calendar), ClipListModel.oneLine(d.text, 28)),
                                  detail: L("回车设好 · 退出再打开也照样到点"), symbol: "bell", icon: nil, score: 970))
            } else if calcResult == nil, let spec = TimerParser.parse(trimmed) {
                rows.append(Draft(kind: .action, command: .timerStart(spec), title: spec.title, detail: go, symbol: "timer", icon: nil, score: 960))
            } else if let tier = NameMatch.best(query: q, names: [L("计时器与倒计时")] + ToolPlugin.timer.aliases), tier >= 70 {
                for (i, spec) in [TimerSpec(kind: .countdown, seconds: 300), TimerSpec(kind: .pomodoro, seconds: TimerSession.defaultFocus), TimerSpec(kind: .stopwatch)].enumerated() {
                    rows.append(Draft(kind: .action, command: .timerStart(spec), title: spec.title, detail: go, symbol: "timer", icon: nil, score: min(tier, 88) - Double(i) * 0.1))
                }
            }
            if let sess = s.timerSession, calcResult == nil, laterDraft == nil, TimerParser.parse(trimmed) != nil || NameMatch.best(query: q, names: [L("计时器与倒计时")] + ToolPlugin.timer.aliases).map({ $0 >= 70 }) == true {
                let left = sess.display(at: s.now)
                if sess.isPaused { rows.append(Draft(kind: .action, command: .timerAction(.resume), title: L("继续计时"), detail: left, symbol: "play.circle", icon: nil, score: 940)) }
                else { rows.append(Draft(kind: .action, command: .timerAction(.pause), title: L("暂停计时"), detail: left, symbol: "pause.circle", icon: nil, score: 939)) }
                rows.append(Draft(kind: .action, command: .timerAction(.stop), title: L("停止计时"), detail: left, symbol: "stop.circle", icon: nil, score: 938))
            }
            groups.append(Array(rows.prefix(5)))
        }

        // 0.31.0：「提醒」列出待到点的一次性提醒（超过 5 条折叠成一行），回车取消那一条
        if timerCtx.enabled.contains(.timer), calcResult == nil, HealthCommands.laterList.contains(trimmed.lowercased()) {
            var rows: [Draft] = []
            if s.laterPending.isEmpty {
                rows.append(Draft(kind: .action, command: .notice(text: "later"), title: L("现在没有待提醒的事"), detail: L("打「30 分钟后提醒我关火」试试"), symbol: "bell.slash", icon: nil, score: 955))
            } else {
                for (i, r) in s.laterPending.prefix(LaterReminderClock.listLimit).enumerated() {
                    rows.append(Draft(kind: .action, command: .laterCancel(id: r.id), title: ClipListModel.oneLine(r.text, 40),
                                      detail: LaterReminderParser.whenText(r.due, now: s.now, calendar: s.calendar) + " · " + L("回车取消（再确认一次）"), symbol: "bell", icon: nil, score: 955 - Double(i) * 0.1))
                }
                if s.laterPending.count > LaterReminderClock.listLimit {
                    rows.append(Draft(kind: .action, command: .notice(text: "later"), title: L("还有 %lld 条", s.laterPending.count - LaterReminderClock.listLimit), detail: "", symbol: "ellipsis", icon: nil, score: 954))
                }
            }
            groups.append(rows)
        }

        // 0.31.0：健康提醒（加载后才有）：「喝水」记一杯 · 「今天喝水」看数 · 「暂停提醒 1 小时」 · 「恢复提醒」
        if timerCtx.enabled.contains(.health), calcResult == nil, let h = s.health {
            let key = trimmed.lowercased()
            var rows: [Draft] = []
            if HealthCommands.cup.contains(key) {
                rows.append(Draft(kind: .action, command: .healthCup, title: L("记一杯水"), detail: HealthText.progress(h) + " · " + L("回车记上"), symbol: ToolPlugin.health.symbol, icon: nil, score: 968))
            } else if HealthCommands.todayWater.contains(key) {
                rows.append(Draft(kind: .action, command: .notice(text: "health"), title: ReadoutProviders.healthReadout(h, paused: s.healthPaused, now: s.now, calendar: s.calendar).searchTitle, detail: L("健康提醒"), symbol: ToolPlugin.health.symbol, icon: nil, score: 968))
            } else if HealthCommands.pause.contains(key) {
                rows.append(Draft(kind: .action, command: .healthPause, title: L("暂停提醒 1 小时"), detail: L("到点自动恢复"), symbol: "pause.circle", icon: nil, score: 968))
            } else if HealthCommands.resume.contains(key) {
                rows.append(s.healthPaused
                            ? Draft(kind: .action, command: .healthResume, title: L("恢复提醒"), detail: L("现在是暂停的"), symbol: "play.circle", icon: nil, score: 968)
                            : Draft(kind: .action, command: .notice(text: "health"), title: L("提醒没有暂停"), detail: L("健康提醒"), symbol: ToolPlugin.health.symbol, icon: nil, score: 968))
            }
            groups.append(rows)
        }

        // 0.34.0：命令表里带面板口令的新命令（整句匹配）
        if calcResult == nil, !s.commandEntries.isEmpty {
            let key = trimmed.lowercased()
            let rows = s.commandEntries.filter { $0.keywords.contains(key) }.enumerated().map { i, e in
                Draft(kind: .action, command: .command(id: e.id), title: e.title, detail: L("回车执行"), symbol: e.symbol, icon: nil, score: 967 - Double(i) * 0.1)
            }
            if !rows.isEmpty { groups.append(rows) }
        }

        // 0.24.0：网页快开——「bd 北京天气」直接在默认浏览器里搜（加载了「网页快开」才有）
        if timerCtx.enabled.contains(.webShortcut), calcResult == nil, let hit = WebShortcutCatalog.match(trimmed, in: s.webShortcuts), let url = WebShortcutCatalog.url(hit.shortcut, query: hit.query) {
            groups.append([Draft(kind: .action, command: .webOpen(url: url.absoluteString, builtin: WebShortcutCatalog.builtins.contains { $0.keyword == hit.shortcut.keyword && $0.template == hit.shortcut.template }),
                                 title: L("在%1$@搜索「%2$@」", hit.shortcut.displayName, ClipListModel.oneLine(hit.query, 24)), detail: (url.host ?? "") + " · " + L("回车在浏览器里打开"), symbol: "safari", icon: nil, score: 965)])
        }

        // 0.24.0：防休眠（加载后才有）：「防休眠」列几个时长，「防休眠 2 小时」直接开；开着时多一行「关闭防休眠」
        if timerCtx.enabled.contains(.keepAwake) {
            var rows: [Draft] = []
            let names = [L("防休眠")] + ToolPlugin.keepAwake.aliases
            var rest: String?
            if let g = Rx.first(#"^(?:防休眠|不休眠|保持唤醒|咖啡|keep awake|keepawake|caffeinate|prevent sleep)\s*(.*)$"#, trimmed.lowercased()) { rest = g[1] ?? "" }
            let nameHit = rest != nil || ((q.count >= 2 || trimmed.unicodeScalars.contains(where: { $0.value > 0x2E80 })) && (NameMatch.best(query: q, names: names).map { $0 >= 70 } ?? false))
            if nameHit, calcResult == nil {
                if let rest, !rest.isEmpty, let choice = KeepAwakeChoice.parse(rest) {
                    rows.append(Draft(kind: .action, command: .keepAwakeStart(choice), title: L("开启防休眠 · %@", choice.title), detail: L("菜单栏有杯子和剩余时间，到点自动关"), symbol: "cup.and.saucer", icon: nil, score: 962))
                } else {
                    for (i, c) in [KeepAwakeChoice.hour1, .hours2, .hours8, .indefinite].enumerated() {
                        rows.append(Draft(kind: .action, command: .keepAwakeStart(c), title: L("开启防休眠 · %@", c.title), detail: L("菜单栏有杯子和剩余时间，到点自动关"), symbol: "cup.and.saucer", icon: nil, score: 900 - Double(i) * 0.1))
                    }
                }
                if s.keepAwakeState != nil { rows.insert(Draft(kind: .action, command: .keepAwakeStop, title: L("关闭防休眠"), detail: L("现在开着"), symbol: "cup.and.saucer.fill", icon: nil, score: 963), at: 0) }
            }
            groups.append(Array(rows.prefix(5)))
        }

        // 卡 17：关闭 / 强制退出 / 端口（「关掉卡住的程序」小工具加载后才有）
        let toolCtx = s.toolContext ?? ToolContext(now: s.now, language: Localizer.effectiveLanguage)
        if toolCtx.enabled.contains(.kill), let cmd = ProcessCommandParser.parse(trimmed) {
            var rows: [Draft] = []
            switch cmd {
            case .quitApp(let name, let force):
                let nq = Pinyin.normalizeQuery(name)
                var matched: [(RunningAppRef, Double)] = []
                let running = s.runningApps.isEmpty ? (s.runningAppsProvider?() ?? []) : s.runningApps
                for a in running where ProcessPolicy.isListable(a, ownBundleID: s.ownBundleID, ownPID: s.ownPID) {
                    if let tier = NameMatch.best(query: nq, names: a.names) { matched.append((a, tier)) }
                }
                if matched.isEmpty {
                    rows.append(Draft(kind: .process, command: .notice(text: name), title: L("没有找到名叫「%@」的运行中的 App", ClipListModel.oneLine(name, 18)),
                                      detail: L("只列普通 App"), symbol: "questionmark.circle", icon: nil, score: 900))
                }
                for (a, tier) in matched.sorted(by: { $0.1 > $1.1 }).prefix(3) {
                    rows.append(Draft(kind: .process, command: .quitApp(pid: a.pid, name: a.name, force: force),
                                      title: force ? L("强制退出 %@", a.name) : L("退出 %@", a.name),
                                      detail: L("回车后再确认一次"), symbol: force ? "xmark.octagon" : "xmark.circle", icon: nil, score: 900 + tier))
                }
            case .port(let port):
                let found = s.portLookup(port)
                if !found.contains(where: { ProcessPolicy.isKillable($0, uid: s.currentUID, ownPID: s.ownPID) }) {
                    rows.append(Draft(kind: .process, command: .notice(text: String(port)),
                                      title: found.isEmpty ? L("没有程序在用端口 %@", String(port)) : L("端口 %@ 被系统或其他账户的程序占用", String(port)),
                                      detail: found.isEmpty ? L("没有可以结束的") : L("这里不能结束它"), symbol: "network.slash", icon: nil, score: 900))
                }
                for p in found where ProcessPolicy.isKillable(p, uid: s.currentUID, ownPID: s.ownPID) {
                    rows.append(Draft(kind: .process, command: .killPort(pid: p.pid, command: p.command, port: port),
                                      title: L("结束占用端口 %@ 的 %@", String(port), p.command),
                                      detail: L("回车后再确认一次"), symbol: "network.slash", icon: nil, score: 900))
                }
            }
            groups.append(Array(rows.prefix(3)))
        }

        // 0.20.0 小工具入口：搜工具名（汇率 / 房贷 / 个税 / 日期 / 时区 / 大写 / 计算器 / 小工具，含拼音首字母）出「打开 X」
        if q.count >= 2 || trimmed.unicodeScalars.contains(where: { $0.value > 0x2E80 }) {
            var opens: [Draft] = []
            let ctxOpen = s.toolContext ?? ToolContext(now: s.now, language: Localizer.effectiveLanguage)
            for tool in ToolID.allCases where tool != shownTool && ctxOpen.isLoaded(tool) {
                guard let tier = NameMatch.best(query: q, names: [tool.title] + tool.aliases), tier >= NameMatch.pinyinPrefix else { continue }
                opens.append(Draft(kind: .toolOpen, command: .openTool(tool: tool, seed: ""), title: L("打开%@", tool.title), detail: L("小工具"), symbol: tool.symbol, icon: nil, score: min(tier, 85)))
            }
            if let tier = NameMatch.best(query: q, names: [L("小工具")] + ToolParser.hubNames), tier >= NameMatch.pinyinPrefix {
                opens.append(Draft(kind: .toolOpen, command: .openTool(tool: nil, seed: ""), title: L("打开小工具"), detail: L("窗口"), symbol: "wrench.and.screwdriver", icon: nil, score: min(tier, 85) - 0.5))
            }
            groups.append(sortedPrefix(opens).prefix(3).map { $0 })
        }

        // App：名字分档 + 常用度加成（加成最多 0.9，不会越档）
        var apps: [Draft] = []
        for a in s.apps {
            guard let tier = NameMatch.best(query: q, names: a.names) else { continue }
            let bonus = min(s.appBonus[a.usageKey] ?? 0, 9) / 10 + shorterBonus(q, a.displayName)
            apps.append(Draft(kind: .app, command: .app(path: a.path, usageKey: a.usageKey), title: a.displayName, detail: L("应用"), symbol: "app", icon: a.path, score: tier + bonus))
        }
        groups.append(sortedPrefix(apps))

        // 0.44.0：搜索来源（文件 / 最近项目 / 邮件…）紧跟在 App 后面：组顺序固定，组内和「最佳一条」由学习决定；慢的先占一行，回来原地回填
        let providerLoaded = (s.toolContext ?? ToolContext(now: s.now, language: Localizer.effectiveLanguage)).enabled
        let providerHits: [ProviderHit] = calcResult == nil ? s.providers.hits(for: trimmed, loaded: providerLoaded) : []
        func providerDraft(_ r: ProviderRow) -> Draft {
            Draft(kind: .action, command: providerCommand(r), title: r.title, detail: r.detail,
                  symbol: r.symbol, icon: r.iconPath, score: r.score, plain: r.copyPlain, extra: r.extraLines,
                  trailing: r.trailing, charts: r.charts, actions: r.actions, learn: r.learn, filePath: r.filePath)
        }
        // 0.48.0（卡 50）：有范围按钮的来源（文件）在普通搜索里只出一行汇总 / 同名的那一个，排在所有本地来源之后、兜底之前（下面单独接在后面）
        var summaryGroups: [[Draft]] = []
        for (i, hit) in providerHits.enumerated() where hit.providerID.hasPrefix("src.") {
            var list: [Draft] = hit.answer.fastRows.prefix(hit.maxRows).map(providerDraft)
            if let a = hit.answer.asyncPart { var d = providerDraft(a.placeholder); d.providerKey = hit.key(i); list.append(d) }
            if s.searchSources.source(String(hit.providerID.dropFirst(4)))?.scopeEntry != nil { summaryGroups.append(list) } else { groups.append(list) }
        }

        // 系统设置
        var settings: [Draft] = []
        for it in s.settings {
            guard let tier = NameMatch.best(query: q, names: it.searchNames) else { continue }
            settings.append(Draft(kind: .settings, command: .settings(id: it.id), title: it.displayName, detail: L("系统设置"), symbol: it.symbol, icon: nil, score: tier + shorterBonus(q, it.displayName)))
        }
        groups.append(sortedPrefix(settings))

        // 卡 18：Zapthen 自己的设置项（分数封顶 60，排在 App、系统设置、动作之后）
        var own: [Draft] = []
        // 0.41.0：这句话已经有口令提供者在答（「取色」直接去取色），它所属插件的设置项就不再排在前面抢回车
        let answeredPlugins: Set<String> = Set(providerHits.compactMap { $0.plugin?.rawValue })
        for it in ZapthenSettingsIndex.items {
            if let f = it.focus, answeredPlugins.contains(f) { continue }
            guard let tier = NameMatch.best(query: q, names: [it.title] + it.aliases), tier >= 70 else { continue }      // 只认前缀 / 词首 / 全拼前缀，免得「ai」「mark」这类短词把设置项塞满结果
            own.append(Draft(kind: .zapthenSettings, command: .zapthenSettings(page: it.page.rawValue, focus: it.focus.map { f in it.anchor.map { f + "#" + $0 } ?? f }), title: it.title,
                             detail: it.pathText, symbol: it.symbol, icon: nil, score: min(tier, 60)))
        }
        // 0.28.0：搜「快捷键」列出全部快捷键（每组最多 5 条的限制在这个词上放开，整张列表仍受 maxRows 限制）
        let listAllShortcuts = ["快捷键", "shortcut", "shortcuts", "hotkey", "hotkeys", "keyboardshortcut"].contains(q)
        groups.append(listAllShortcuts
                      ? Array(own.enumerated().sorted { $0.element.score != $1.element.score ? $0.element.score > $1.element.score : $0.offset < $1.offset }.map(\.element).prefix(Self.maxRows))
                      : sortedPrefix(own))

        // 动作 / 常用入口：按名字匹配入口面板里已有的行
        var actions: [Draft] = [], pinned: [Draft] = []
        for r in s.entryRows {
            guard let tier = NameMatch.best(query: q, names: [r.title]) else { continue }
            switch r.zone {
            case .pinned: pinned.append(Draft(kind: .pinned, command: .entry(r), title: r.title, detail: L("常驻快捷方式"), symbol: r.symbol, icon: nil, score: tier))
            default:
                if r.command == .clipMore { continue }
                actions.append(Draft(kind: .action, command: .entry(r), title: r.title, detail: r.detail.isEmpty ? L("动作") : r.detail, symbol: r.symbol, icon: nil, score: tier))
            }
        }
        groups.append(sortedPrefix(actions))

        // 0.33.0：文件架——显示名或文件名命中（「名片」「公司介绍」）直接出文件行；打「文件架」出一行打开文件架视图
        var shelfRows: [Draft] = []
        if ShelfSearch.isSearchable(trimmed, normalized: q) {
            shelfRows = ShelfSearch.match(query: q, in: s.shelf).map {
                Draft(kind: .shelf, command: .shelfFile(id: $0.ref.id), title: $0.ref.displayName, detail: $0.ref.searchDetail, symbol: "doc", icon: $0.ref.path, score: $0.score)
            }
        }
        if let tier = NameMatch.best(query: q, names: ShelfSearch.commandNames), tier >= 70 {
            shelfRows.append(Draft(kind: .action, command: .openShelf, title: L("文件架"), detail: L("临时 + 常用，拖进来就放好"), symbol: "tray.full", icon: nil, score: min(tier, 90)))
        }
        groups.append(shelfRows)

        // 0.32.0：搜「发送 / 发给别人 / send / share」命中一行「发送剪贴板里的内容…」
        if s.clipSendAvailable, let tier = NameMatch.best(query: q, names: ClipSendCommand.names), tier >= 70 {
            groups.append([Draft(kind: .action, command: .clipSendOpen, title: L("发送剪贴板里的内容…"), detail: L("发到聊天 App、系统共享、二维码"), symbol: "paperplane", icon: nil, score: min(tier, 90))])
        }

        // 0.21.0：搜「新建笔记 / 写笔记 / new note」命中一行「新建笔记」
        if let tier = NameMatch.best(query: q, names: Self.newNoteNames), tier >= 70 {
            groups.append([Draft(kind: .library, command: .newNote, title: L("新建笔记"), detail: L("笔记"), symbol: "square.and.pencil", icon: nil, score: min(tier, 88))])
        }

        // 0.22.0：截图 / 文字识别（设置里打开截图、加载了「文字识别」小工具才有）
        if s.screenshotEnabled, let tier = NameMatch.best(query: q, names: Self.screenshotNames), tier >= 70 {
            groups.append([Draft(kind: .action, command: .screenshot, title: L("截图"), detail: L("框选屏幕，图进剪贴板"), symbol: "camera.viewfinder", icon: nil, score: min(tier, 90))])
        }
        if toolCtx.enabled.contains(.ocr), let tier = NameMatch.best(query: q, names: Self.ocrNames), tier >= 70 {
            groups.append([Draft(kind: .action, command: .recognizeClipboardText, title: L("识别文字"),
                                 detail: s.clipboardHasImage ? L("识别剪贴板里那张图上的字") : L("剪贴板里还没有图片，先截一张或复制一张"), symbol: "text.viewfinder", icon: nil, score: min(tier, 90))])
        }

        // 卡 15：搜「剪贴板 / 笔记 / clipboard」命中一行「打开剪贴板与笔记」（分数封顶，不压过名字完全一致的 App）
        if let tier = NameMatch.best(query: q, names: Self.libraryNames) {
            groups.append([Draft(kind: .library, command: .openLibrary, title: L("打开剪贴板与笔记"), detail: L("窗口"), symbol: "rectangle.stack", icon: nil, score: min(tier, 85))])
        }

        // 0.71.0：备用搜索。用户选了「排在笔记和剪贴板前面」就插在这里（下面几组都是「内容里包含」的结果），否则照旧放最后
        let fallbacksFirst = s.fallbackPlacement == .before
        let fallbacks = fallbackDrafts()
        let fallbackIndex = groups.count
        if fallbacksFirst { groups.append(fallbacks) }

        // 卡 14：笔记 / 摘录——正文或网页标题包含输入；新的在前；在剪贴板历史之前
        let needle = trimmed.lowercased()
        let needleKey = SearchFold.key(trimmed)          // 2026-12-22：笔记和剪贴板按折好的键找子串，不再每敲一个字把每条现转一遍小写
        var notes: [Draft] = []
        let noteHits: [ItemRecord] = noteKeys.withKeys { key in
            var out: [ItemRecord] = []
            for n in s.notes where out.count < perGroup {
                // 标题很短，现折就行，不进缓存
                if SearchFold.contains(key(n.id, n.text), needleKey) || (n.title.map { SearchFold.contains(SearchFold.key($0), needleKey) } ?? false) { out.append(n) }
            }
            return out
        }
        for n in noteHits {
            let noteText = n.text.isEmpty ? (n.title ?? "") : n.text
            let noteSecret = SecretMask.looksSecret(noteText)
            notes.append(Draft(kind: .note, command: .note(id: n.id), title: noteSecret ? SecretMask.masked(noteText) : ClipListModel.oneLine(noteText, 60),
                               detail: noteSecret ? L("像是密钥，已遮住") + " · " + ClipListModel.detail(app: nil, at: n.created, now: s.now) : noteDetail(n, now: s.now), symbol: n.kind == .excerpt ? "quote.opening" : "note.text", icon: nil, score: NameMatch.contains))
        }
        groups.append(notes)

        // 卡 17：书签——名字（含拼音）或网址主机包含输入；每个浏览器同一网址只出一条
        var marks: [Draft] = []
        if trimmed.count >= 2 {
            var seenURL = Set<String>()
            for b in s.bookmarks where marks.count < perGroup {
                let tier = NameMatch.best(query: q, names: [b.title]) ?? (b.host.lowercased().contains(needle) ? NameMatch.contains - 5 : nil)
                guard let tier, seenURL.insert(b.url).inserted else { continue }
                marks.append(Draft(kind: .bookmark, command: .bookmark(url: b.url, browser: b.browserBundleID, source: b.source),
                                   title: b.title, detail: L("书签") + " · " + b.host, symbol: "bookmark", icon: nil, score: min(tier, fallbacksFirst ? NameMatch.contains : 85)))
            }
        }
        groups.append(marks.sorted { $0.score > $1.score })

        // 剪贴板历史：文字包含输入；命中敏感规则的不出现；按时间新的在前（score 同档，保持原序）
        var clips: [Draft] = []
        let clipHits: [ClipItem] = clipKeys.withKeys { key in
            var out: [ClipItem] = []
            for c in s.clips where out.count < perGroup {
                guard c.image == nil, SearchFold.contains(key(c.id, c.text), needleKey), ClipPrivacy.classify(c.text) == nil else { continue }
                out.append(c)
            }
            return out
        }
        for c in clipHits {
            let clipSecret = SecretMask.looksSecret(c.text)
            clips.append(Draft(kind: .clip, command: .clip(id: c.id, text: c.text), title: clipSecret ? SecretMask.masked(c.text) : ClipListModel.oneLine(c.text, 60),
                               detail: ClipListModel.detail(app: c.app, at: c.timestamp, now: s.now), symbol: "clock", icon: nil, score: NameMatch.contains))
        }
        groups.append(clips)
        groups.append(sortedPrefix(pinned))

        // 0.36.0：口令提供者（新口令只许走这里）：排在上面这些现有的段之后、总行数封顶之前，受 maxRows 约束；没加载的插件的提供者不出现
        if calcResult == nil {
            var rows: [Draft] = []
            let hits = providerHits.enumerated().filter { !$0.element.providerID.hasPrefix("src.") }
            for (i, hit) in hits {
                switch hit.answer {
                case .rows(let list):
                    for r in list.prefix(hit.maxRows) { rows.append(providerDraft(r)) }
                case .pending(let placeholder, _, _), .mixed(_, let placeholder, _, _):
                    var d = providerDraft(placeholder); d.providerKey = hit.key(i); rows.append(d)
                }
            }
            groups.append(Array(rows.prefix(max(perGroup, hits.map(\.element.maxRows).max() ?? perGroup))))
        }

        groups.append(contentsOf: summaryGroups)

        // 总行数封顶：从后面的组往前砍（算式和备用搜索不动）。备用搜索总是出现时给它留出位置
        let shown = groups.enumerated().reduce(0) { $0 + (fallbacksFirst && $1.offset == fallbackIndex ? 0 : $1.element.count) }
        let budget = s.fallbackPlacement == .auto ? maxRows : max(fallbackThreshold, maxRows - fallbacks.count)
        var total = shown
        var gi = groups.count - 1
        while total > budget, gi >= 1 {
            if !(fallbacksFirst && gi == fallbackIndex) { while total > budget, groups[gi].count > 1 { groups[gi].removeLast(); total -= 1 } }
            gi -= 1
        }

        // 备用搜索：默认结果少于 3 条时追加；全空时就是这几条
        if s.fallbackPlacement == .after || (s.fallbackPlacement == .auto && shown < fallbackThreshold) { groups.append(fallbacks) }

        var rows: [SearchRow] = []
        for d in groups.flatMap({ $0 }) {
            let n = rows.count + 1
            var row = SearchRow(id: rows.count, kind: d.kind, command: d.command, title: d.title, detail: d.detail, symbol: d.symbol,
                                iconPath: d.icon, score: d.score, digit: n <= 9 ? n : nil)
            row.copyPlain = d.plain; row.copyWithUnit = d.withUnit; row.copyEquation = d.equation; row.extraLines = d.extra
            row.providerKey = d.providerKey
            row.trailing = d.trailing; row.charts = d.charts; row.actions = d.actions
            row.learn = d.learn; row.filePath = d.filePath; row.iconName = d.iconName
            rows.append(row)
        }
        return rows
    }

    /// 笔记 / 摘录那一行右侧的小字：类别 · 出自哪个网页或 App · 多久前
    static func noteDetail(_ n: ItemRecord, now: Date, withKind: Bool = true) -> String {
        let kind: String? = withKind ? (n.kind == .excerpt ? L("摘录") : L("笔记")) : nil
        let source = n.site ?? n.appName.flatMap { $0.isEmpty ? nil : $0 }
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: Localizer.effectiveLanguage)
        f.unitsStyle = .short
        let ago = now.timeIntervalSince(n.created) < 45 ? L("刚刚") : f.localizedString(for: n.created, relativeTo: now)
        return [kind, source, ago].compactMap { $0 }.joined(separator: " · ")
    }

    /// 提供者的一行回车做什么：有命令 id 就走命令表（带随行文字的是 `.providerAction`，没有随行文字的是命令行 `.command`：可固定、可绑键），没有就只是一句说明
    static func providerCommand(_ r: ProviderRow) -> SearchCommand {
        r.commandID.map { r.payload.isEmpty ? .command(id: $0) : .providerAction(id: $0, payload: r.payload) } ?? .notice(text: r.title)
    }

    /// 默认高亮的行：总分最高，同分取靠前的
    public static func topIndex(_ rows: [SearchRow]) -> Int {
        var best = 0
        for (i, r) in rows.enumerated() where r.score > rows[best].score { best = i }
        return best
    }
}
