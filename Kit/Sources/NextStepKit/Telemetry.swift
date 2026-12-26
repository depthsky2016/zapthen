import Foundation
import os
import ItemsCore

/// App 内匿名事件（2026-10-22 起）。参照实现是 Twinsub 的 Telemetry.swift：
/// 属性只来自下面的枚举、分桶函数和白名单，**没有自由字符串入口**，
/// 所以不可能带上选中的文字、网址、窗口标题、文件名。
/// 默认没有 sink：单测、DEBUG 构建、`--no-telemetry` 启动都不会发任何事件。
public enum TelemetryEvent: Equatable {
    /// 启动一次。`prevVersion` 非 nil = 升级后的第一次启动
    case appOpen(launch: LaunchKind, prevVersion: String?, barEnabled: Bool, accessibility: Bool, ownModel: Bool, engine: String, loginItem: Bool)
    /// 每个自然日一条：这台机器今天在跑 / 在用（DAU 口径）
    case activeDay(via: ActiveVia)
    case barShown(kind: ContentKind, latencyMs: Int, actionCount: Int)
    case barMiss(reason: String)
    /// 选了一个动作；`action` 是内置动作 id、扩展库预设 id 或 `custom`
    case actionChosen(action: String, from: Origin, rank: Int, kind: ContentKind)
    /// 动作的结果（flomo / 提醒事项 / 备忘录 / 翻译 / 问一下），失败原因只放枚举；摘录另带出处完整度分档（不含标题和网址）
    case actionResult(action: String, result: Outcome, reason: FailReason?, provenance: Provenance.Completeness? = nil, model: ModelKind? = nil)
    case permission(kind: String, granted: Bool)
    case settingChange(field: SettingField, value: String)
    case extensionAdded(id: String)
    case updateCheck(result: UpdateResult, to: String?, reason: UpdateFailReason? = nil)
    /// 上一次运行没有正常退出：崩溃信号，或没有走退出流程（强退 / 断电 / 被杀）
    case previousExit(kind: ExitKind, signal: String?)
    /// 剪贴板列表出现（卡 08）。只记从哪个入口打开，不含任何文字
    case clipPanelShown(via: ClipVia)
    /// 从列表里贴了一项：来源类别 + 名次分档 + 成败，不含文字
    case clipPasted(source: ClipSource, rank: Int, result: Outcome)
    /// 在选不中的字上按住，「复制这段字」的结果
    case copyUnselectable(result: UnselectableResult)
    /// 卡 11：复制到的网址被清洗 / 复制了标题和链接 / 摘录合并成一篇 / 按目标 App 改了格式。只有类别、目标分组、段数分档，不含网址和文字
    case clipTidy(kind: TidyKind, target: PasteGroup? = nil, segments: Int? = nil)

    /// 卡 09：入口面板出现（从哪个手势、有无刚复制的、页面来源、常用入口数分档）。不含任何文字、网址、路径、标题
    case entryShown(via: EntryVia, clip: Bool, page: EntryPageKind, pinned: Int)
    /// 入口面板里选了一项：区 + 名次分档
    case entryChosen(zone: EntryRow.Zone, rank: Int)
    /// 长按右键监听的状态：装好了 / 因系统反复判超时被自动关掉
    case rightPress(state: RightPressState, reason: RightPressReason? = nil, holdMs: Int? = nil)
    /// 卡 12：随手面板里选了一条搜索结果。输入只记长度分档，结果只记类别 + 名次分档 + 是否用了 ⌘ 数字；不含输入的字、App 名、bundle id
    case panelSearch(inputLength: Int, kind: SearchKind, rank: Int, commandDigit: Bool, via: EntryVia = .right)
    /// 卡 13：面板快捷键的登记结果（registered / failed / off）+ 组合键档位（default / custom，不记具体组合）。启动和设置变化时各记一次
    case hotkey(result: PanelHotkey.Registration, combo: String)
    /// 卡 12：常用 App 一排。面板出现时记「显示了没有」；点了其中一个时再记一条带第几个
    case panelAppRow(shown: Bool, clicked: Int? = nil)

    /// 卡 14：写进积累层一条（类别 + 有无网页出处），不含正文、网址、标题
    case itemWritten(kind: ItemKind, hasURL: Bool)
    /// 卡 14：快捷笔记存好了（回车 / ⌘回车 / ⌥回车 + 有无附件）
    case noteSaved(via: NoteVia, hasAttachment: Bool)
    /// 卡 14：本机 AI 接口被调用一次（工具名 + 结果类别），不含查询词和返回内容
    case mcpCall(tool: String, result: McpResult)
    /// 卡 14：设置里「让 AI 读取我的积累」开关的状态（启动时和切换时各记一次）
    case aiAccess(on: Bool)

    /// 卡 15：打开「剪贴板与笔记」窗口（从菜单栏 / 随手面板 / 设置）
    case libraryOpen(via: LibraryVia)
    /// 卡 15：窗口里做了一个动作（哪个标签 + 动作 + 批量数分档）。不含任何内容
    case libraryAction(tab: LibraryWindowTab, action: LibraryAction, batch: Int)
    /// 卡 15：剪贴板里的图片被记（或没记）的结果。不含图片内容、尺寸、文件名
    case clipImage(result: ClipImageResult)
    /// 卡 15：⌥空格唤起面板时有没有把刚复制的字预填进搜索框
    case hotkeyPrefill(prefilled: Bool)

    /// 卡 17：用了一个开发者小工具（JSON / 时间戳 / 解码 / 编码 / 哈希…）。只记是哪一种，不含任何文字
    case devtoolAction(kind: DevToolKind)
    /// 0.20.0：用了一个小工具（哪一个、面板还是窗口、一句话还是表单）。只记工具 id，**不含任何数字与输入内容**
    case toolUse(tool: ToolID, via: ToolVia, mode: ToolMode)
    /// 0.20.0：在设置 / 开始卡里加载或卸载一个小工具（只记工具 id 与开关）
    case toolToggle(plugin: ToolPlugin, on: Bool)
    /// 0.20.0：汇率每日更新的结果与数据源（frankfurter / fawazahmed0 / none）。不含任何汇率数值
    case ratesFetch(result: ToolsFetchResult, source: String)
    /// 0.22.0：面板里认出了是哪个工具、但没能直接算出结果（需要展开到窗口补）。只记工具 id 和句式类别，**不含原文与任何数字**
    case toolParseMiss(tool: ToolID, shape: ToolParser.Shape)
    /// 0.22.0：用「截图」把屏幕上的一块放进了剪贴板（从哪个入口）。不含图片内容与尺寸
    case screenshotTaken(via: ScreenshotVia)
    /// 0.22.0：文字识别（来源 + 成功与否）。不含识别出的文字
    case ocrRun(source: OCRSource, result: Outcome)
    /// 0.23.0 A3：用了「最近算过」或「★ 常用」里的一条（从哪里）。不含任何内容与数值
    case toolHistoryUsed(source: ToolHistorySource)
    /// 0.28.0：改了一个快捷键（设置 / 清除 / 恢复默认）+ 撞了什么（无 / 注册表内 / 系统）。不记具体组合与是哪个功能
    case shortcutEdit(action: ShortcutEditAction, conflict: ShortcutConflictKind)
    /// 0.28.0：按了一个自定义快捷键（哪类功能：核心功能按名字，小工具 / 常驻快捷方式只记类别）。不含组合键、工具名、网址
    case shortcutUsed(command: String)
    /// 0.28.0：在小工具页 / 窗口里用了搜索、分类页签或「只看已开启」。只记用了哪一种、在哪里，不记搜索词
    case toolFilter(via: ToolFilterVia, surface: ToolFilterSurface)
    /// 0.29.0：「这次更新」——显示 / 展开 / 点了某条的「试试」（或自己用到了）/ 知道了。id 是新功能清单里的功能 id，不含任何输入
    case whatsNew(action: WhatsNewAction, id: String)
    /// 0.29.0：场景提示（显示 / 点了）。id 是新功能清单里的功能 id
    case tip(action: TipAction, id: String)
    /// 0.29.0：新装三步里做成了哪一步（小条 / 面板 / 粘贴列表）
    case onboardingStep(step: OnboardingStep)
    /// 0.30.0：固定 / 取消固定了一个常驻快捷方式（哪一类：App / 网址 / 快捷指令 / Zapthen 功能；从哪里：面板网格 / 结果行 / 设置）。不含名字、网址、功能名
    case pinChanged(action: PinAction, kind: PinnedEntry.Kind, via: PinVia)
    /// 0.31.0：打开了一条健康提醒规则（喝水 / 久坐）。不含间隔与时间
    case healthRuleEnabled(kind: ReminderKind)
    /// 0.31.0：对一条提醒的结果：喝了 / 我起来了、10 分钟后、今天不提醒、没响应、自然休息。不含时间与杯数
    /// 0.37.0：多一个 form（通知 / 柔光 / 遮罩），kind 多了 eye / offwork / lunch
    case healthNudge(kind: ReminderKind, action: HealthNudgeAction, form: HealthNudgeForm = .notify)
    /// 0.31.0：提醒因为什么暂停（手动 / 锁屏 / 夜间静默…，每种原因每天最多记一次）
    case healthPause(reason: PauseReason, holder: HealthHolder? = nil)
    /// 0.52.0（卡 54）：一段暂停结束了：原因 + 时长分档。和 health_pause 一一对应（同一原因每天只配第一段），用来看哪种暂停一直不结束
    case healthResume(reason: PauseReason, duration: DurationBucket)
    /// 0.52.0：前一天的汇总（每天第一次 tick 补报）：开着几条健康规则、实际提醒了几次、被暂停挡了多少时间。答「开了却一天 0 次提醒」的设备数
    /// 0.52.1（卡 55）：另带当天暂停次数分档（pauses）和暂停时长最长的原因（top_reason，只取信号目录里的名字，没有就 none）
    /// 0.53.1（卡 58）：另带前一天久坐计时到过的最大值分档（max_streak）。答「计时到底有没有攒起来」
    case healthDay(enabledRules: Int, nudges: Int, pausedShare: PausedShare, pauses: PauseCountBucket = .zero, topReason: PauseReason? = nil, maxStreak: StreakBucket = .under15)
    /// 0.52.1：一条健康提醒真的发出去了（通知 / 柔光 / 遮罩，与用户的响应 health_nudge 分开）。只记规则种类，不含时间与文案
    case healthFired(kinds: [ReminderKind])
    /// 0.54.0：一条提醒在舞台上的结局：怎么结束的、展开过几次、从到点到结束多久。不含文案
    case healthStage(outcome: HealthStageOutcome, rounds: HealthStageRounds, wait: HealthStageWait)
    /// 0.52.0：统一的工具调用事件，在命令表唯一执行路径上发：哪个小工具（插件 id，核心功能记 core）× 从哪个入口 × 用成没有。不含任何文字、名字、网址
    case toolInvoke(tool: String, entry: InvokeEntry, result: InvokeResult, reason: InvokeReason? = nil)
    /// 0.37.0：加了一个倒数日（preset = 内置的下一个假日 / 春节 / 年底 / 本周五；custom = 自己加的）。不含名字与日期
    case countdownAdd(source: CountdownSource)
    /// 0.37.0：点了「入会」（从面板 / 菜单 / 首页 / 通知任一处）。不含日程标题与链接
    case meetingJoin
    /// 0.37.0：发了一条会前提醒。不含日程标题
    case meetingNudge
    /// 0.38.0：行情——面板里查了一次价格（只记次数，不含代码、名称、价格）
    case quoteQuery
    /// 0.38.0：自选条数（分桶，不含代码）
    case quoteWatchlistSize(bucket: String)
    /// 0.38.0：到价提醒响了一次（只记次数）
    case quoteAlertFired
    /// 0.40.0：用了一个系统开关（只记类别：output / input / mic_mute / dark / hide_desktop / hidden_files / lock / screensaver / display_sleep / bluetooth / speedtest）。不含设备名、状态
    case systemToggle(kind: String)
    /// 0.60.0：菜单栏收纳收着时出了岔子：action = heal（从头重收一次）/ gave_up（重收两次还不对，图标全放出）；reason 见 `MenuBarTidyWatchdog.Trouble`；
    /// mode = notch（刘海屏一条细线）/ fill（无刘海屏撑满）；screen = 屏宽分档。不含图标名、App 名
    /// retoggle = 用户 3 秒内又点了一次收起 / 放出（多半是上一下没得到想要的结果），没有 reason
    case menuBarTidyTrouble(action: TidyTroubleAction, reason: MenuBarTidyWatchdog.Trouble? = nil, mode: TidyMode, screenWidth: Int)
    /// 0.40.0：某类读数第一次在一个运行里被看到（net / cpu / memory / world_clock / progress / day_name / bar）。不含城市、出生年、数值
    case readoutShown(kind: String)
    /// 0.40.0：点了一次测速（只记次数，不含速率）
    case speedtestRun
    /// 0.42.0：每日一点：某个内容源今天第一次出现在面板里（按天去重，每源每天最多一条）。只记源（words / poems），不含内容
    case dailyShown(source: String)
    /// 0.42.0：每日一点：在卡上做了一个动作（known / next / copy / save）。不含内容
    case dailyAction(action: String)
    /// 0.44.0（卡 46）：用了一次网络小工具查询（myip / ip / domain / dns / cert / ping / port / http / subnet / watch）。只记类别，**不含 IP、域名、网址**
    case netQuery(kind: String)
    /// 0.44.0：关注的域名个数的分档（0 / 1-3 / 4-10 / 10+）。**不含域名**
    case netWatch(bucket: String)
    /// 0.44.0（卡 45）：搜了但某类来源零结果（离开这一轮搜索时记一次）。只记来源类别（file / project / mail），不含输入和文件名
    case searchZero(source: String)
    /// 0.44.0：用户最后点了兜底行（记成笔记 / 记成待办 / 搜索引擎 / 问一下 / flomo）。只记哪一种
    case searchFallback(kind: String)
    /// 0.44.0：搜索来源的开关被改（只记来源类别和开 / 关）。0.48.0：state 另有四个取值 = 进入范围的方式（0.49.0：grid 点了首页网格里的「搜文件」/ command 口令「搜文件」/ prefix 打了前缀 / summary 从汇总行或同名文件的展开进入；0.48.0 的 button 已取消）
    case searchSource(source: String, state: String)
    /// 0.31.0：稍后提醒我：建好 / 到点 / 错过 / 取消。不含提醒内容与时间
    case laterReminder(action: LaterReminderAction)
    /// 0.32.0：把剪贴板里的东西发给别人（发到聊天 App / 系统共享 / 二维码 / 拖出 / 多条合并贴出）。只记方式和目标种类，不含内容、App 名
    case clipSend(method: ClipSendMethod, target: ClipSendTarget)
    /// 0.33.0：文件放进文件架（哪一格、从哪个入口）。不含文件名、路径、大小、条数
    case shelfAdd(area: ShelfArea, via: ShelfVia)
    /// 0.33.0：文件从文件架出去（哪一格、怎么出去的；多选跨两格记 mixed）。不含文件名、路径、大小、条数
    case shelfOut(area: ShelfAreaValue, method: ShelfOutMethod)
    /// 0.33.0：点了「清掉旧的」（临时里放满几天的移到废纸篓）。不带任何值
    case shelfClean
    /// 0.39.0：打开了网站面板里的一个网站（从哪里：固定的格子 / 面板里打名字 / 快捷键）。**不含域名、网址、标题、网站名**
    case webPanelOpen(via: WebOpenVia)
    /// 0.53.0（卡 56）：在线工具包。只记包 id（我们自己签发的包名）、版本、入口、错误类、目录成败与包数；用户填的设置值（月薪、上下班时间…）和包的输出一律不进
    case packOpen(id: String, version: String, via: PackOpenVia)
    case packShare(id: String)
    case packError(id: String, version: String, kind: String)
    case packCatalog(ok: Bool, count: Int)
    /// 卡 60：启动时延。phase = ready（进程拉起 → 面板快捷键可用）/ settled（主线程第一次连续空闲 500 ms）；ms 只发分档；slowest = 最慢的启动阶段（固定枚举）。不含任何内容
    case launchTiming(phase: LaunchPhase, ms: Int, launch: LaunchKind, slowest: LaunchStep)
    /// 卡 60：叫出面板时延（长按右键 / 快捷键 → 面板可输入）。cold = 启动后第一次；stage = 读选区 / 组装 / 上屏三段里最慢的。不含任何内容
    /// partial（2026-12-22）= 读前台 App 超过预算，面板先上屏、选中的文字和当前页后补
    case panelTiming(via: EntryVia, ms: Int, cold: Bool, stage: PanelStage, partial: Bool = false)
    /// 卡 60：打开小工具窗口的时延。first = 本次运行第一次打开（窗口要现建）
    case toolWindowTiming(first: Bool, ms: Int)
    /// 卡 60：运行满 1 / 6 / 24 小时各记一条内存占用分档（phys_footprint）
    case memoryFootprint(mb: Int, uptime: MemoryUptime)
    /// 0.39.0：添加了一个网站（从模板选 / 自己填）。**不含域名、网址、模板名**
    case webPanelAdd(from: WebAddFrom)
    /// 0.43.0：打开了某个小工具的设置详情页（从哪里：设置列表 / 结果行 / 工具小窗 / 面板口令 / 设置搜索）。**不含是哪个工具**
    case toolSettingsOpen(via: ToolSettingsVia)
    /// 0.43.0：一个浮层是怎么离开的（点外面 / 切 App / Esc / ×）。**不含是哪个浮层**
    case overlayDismiss(reason: OverlayDismissReason)
    /// 0.41.0：用了一次文本变换（繁简 / 拼音 / 密码，从小条、面板、粘贴列表任一处）。只记变换种类，**不含文字、拼音结果、密码**
    case textTransform(kind: TextTransformKind)
    /// 0.41.0：屏幕取色后复制了一种格式（默认 hex，结果卡里可换）。**不含颜色值**
    case colorPick(format: ColorFormat)
    /// 0.41.0：钉了一个东西在屏幕上（文字 / 图片）。**不含文字内容、图片**
    case pinScreen(kind: PinKind)
    /// 0.23.0 A3：把一次结果存成了常用（哪个工具、从面板还是窗口）。不含名字与数值
    case toolFavoriteSaved(tool: ToolID, via: ToolVia)
    /// 0.23.0：开始了一个计时（只记类型：倒计时 / 秒表 / 番茄钟），不含时长
    case timerStarted(kind: TimerKind)
    /// 0.23.0：用了随机工具（只记类型：数 / 硬币 / 骰子 / 抽签），不含范围、选项与结果
    case randomUsed(kind: RandomKind)
    /// 0.23.0：用了字数统计（面板还是窗口），不含文字与数量
    case wordCountUsed(via: ToolVia)
    /// 0.24.0：用了开发者工具（哪一类、面板还是窗口）。只记七类之一，不含文字与结果
    case devtoolUsed(type: DevToolType, via: ToolVia)
    /// 0.24.0：用了文件类工具（哪一种 + 文件数分档）。不含文件名、路径、内容
    case fileToolUsed(type: FileToolType, count: Int)
    /// 0.24.0：防休眠开 / 关（开时记时长档位）。不含时刻
    case keepAwakeToggled(on: Bool, duration: KeepAwakeDuration)
    /// 0.24.0：用了网页快开（是内置站点还是自己加的）。不含关键词、查询词与网址
    case webShortcutUsed(builtin: Bool)
    /// 0.21.0：新建了一条笔记（从哪个入口）。不含任何内容
    case noteCreate(via: NoteCreateVia)
    /// 0.21.0：在笔记里用了一种格式（快捷键 / 菜单 / 点待办 / 粘贴富文本），只记格式类型，不含正文
    case noteFormatUsed(kind: NoteFormat)
    /// 卡 17：二维码：生成 / 复制 / 存图；剪贴板图片里识别出来 / 复制 / 打开。不含内容
    case qr(op: QROp)
    /// 卡 17：结束进程：App 还是端口、是否强制、结果。不含 App 名和端口号
    case kill(target: KillTarget, force: Bool, result: Outcome)
    /// 卡 17：访达里的图片处理：哪一种 + 张数分档。不含文件名和路径
    case imageTool(op: ImageToolOp, count: Int)
    /// 卡 17：记成待办的结果
    case todoSaved(result: TodoResult)
    /// 卡 17：搜到并打开了一个书签：来自哪类浏览器。不含标题和网址
    case bookmarkSearch(source: BookmarkSource)
    /// 卡 18：首启「开始」卡的结果。不含任何文字
    case onboarding(result: OnboardingResult)
    /// 卡 18：片段缩写展开成功 / 失败，走辅助功能还是退格 + 粘贴。**不含缩写、片段内容、按键**
    case snippetExpand(via: ExpandVia, result: ExpandResult)
    /// 卡 18：打开了设置的哪一页
    case settingsPage(page: String)
    /// 卡 18：因为没装 / 没配好而没进小条的内置动作（每次弹出最多记一次）
    case actionUnready(action: String)
    /// 2026-11-18：某个 App 里小条连续自动弹出 `BarQuiet.threshold` 次没人点 → 停弹（auto）；提示里点了「继续弹出」（undo）；设置里放回（restore）。不含 App 名
    case barQuiet(change: BarQuietChange)
    /// 卡 19：同步文件夹一轮有结果（有实际写入 / 合并、首轮、或失败状态变了才记）。云盘类型是枚举，设备数分档；**不含路径、文件夹名、任何内容**
    case sync(ok: Bool, provider: SyncProvider, devices: Int)
    /// 卡 19：用户打开「存到云盘」的结果与入口（开始卡 / 窗口顶部提示 / 设置 / 恢复）。不含路径、文件夹名、内容
    case cloudSave(ok: Bool, provider: SyncProvider, trigger: CloudTrigger)
    /// 卡 19：新装 / 重装时「恢复」的结果
    case cloudRestore(ok: Bool)
    /// 2026-11-29：通用页「作者的其他作品」卡片。宿主固定 zapthen；target 是登记表里的产品键（只允许小写字母 / 数字 / 连字符，否则记 other），
    /// slot 是登记表里这个宿主的位置（top / bottom），primary 是不是主卡。不含网址、不含任何标识
    case familyImpression(target: String, slot: String, primary: Bool)
    case familyClick(target: String, slot: String, primary: Bool)
    /// 2026-12-02：设置里「装上以来」那一页出现在屏幕上（同一天只发一次，`SinceCenter.markShown`）。**不带任何数字**
    case tallyShownSince
    /// 2026-12-02：「装上以来」出图：存成图片 / 复制图片。不带任何数字和内容
    case yearbookShareSince(via: SinceShareVia)
    /// 2026-12-07 首胜读数：新装设备第一次出小条（「帮我演示」不算）。每台只一次；升级上来的老设备不发。
    /// `since` 是距第一次启动的时长分档（<1m / 1-10m / 10-60m / 1-24h / 1-3d / 3d+），不带任何内容
    case firstBar(sinceSeconds: Int)
    /// 2026-12-07 首胜读数：新装设备第一次叫出随手面板（演示面板不算）。`via` 长按右键 / 快捷键
    case firstPanel(sinceSeconds: Int, via: EntryVia)
    /// 2026-12-09：新装授权后的「试一下」小窗走到哪一步（shown / selected / acted / done / skipped）。不带任何内容
    case firstTry(stage: FirstTryStage)

    public enum SinceShareVia: String, Sendable { case save, copy }

    public enum CloudTrigger: String, Sendable { case onboarding, nudge, settings, restore }
    public enum OnboardingResult: String { case started, dismissed }
    public enum ExpandVia: String { case ax, fallback }
    public enum ExpandResult: String { case ok, failed, undone }
    public enum ToolVia: String, Sendable { case panel, window }
    public enum DevToolType: String, Sendable, CaseIterable { case json, encoding, hash, uuid, textCase = "case", radix, qr }
    public enum FileToolType: String, Sendable, CaseIterable {
        case pdfMerge = "pdf_merge", pdfSplit = "pdf_split", pdfCompress = "pdf_compress", imageToPDF = "image_to_pdf", pdfToImage = "pdf_to_image", cutout, rename, renameUndo = "rename_undo"
    }
    public enum KeepAwakeDuration: String, Sendable, CaseIterable { case indefinite, m30 = "30m", h1 = "1h", h2 = "2h", h4 = "4h", h8 = "8h" }
    public enum ToolMode: String, Sendable { case nl, form }
    public enum QROp: String { case gen, genCopy = "gen_copy", genSave = "gen_save", decode, decodeCopy = "decode_copy", decodeOpen = "decode_open" }
    public enum KillTarget: String { case app, port }
    public enum ImageToolOp: String, Sendable { case compress, jpeg, png, heic, webp, resize }
    public enum TodoResult: String { case saved, fallbackNote = "fallback_note", failed }
    public enum BookmarkSource: String, Sendable { case chromium, firefox, safari }
    public enum LibraryVia: String { case menubar, panel, settings, hotkey }
    public enum NoteCreateVia: String, Sendable { case button, cmdN = "cmd_n", panel, hotkey }
    public enum ScreenshotVia: String, Sendable { case pasteList = "paste_list", hotkey, panel, menubar }
    public enum OCRSource: String, Sendable { case screenshot, clipboard, finder, press }
    public enum WhatsNewAction: String, Sendable { case shown, opened, tried, dismissed }
    public enum TipAction: String, Sendable { case shown, acted }
    public enum PinAction: String, Sendable { case added, removed }
    public enum HealthNudgeAction: String, Sendable, CaseIterable { case done, snooze, skipToday = "skip_today", skip, missed, natural, auto }
    public enum HealthStageOutcome: String, Sendable, CaseIterable { case done, snooze, skipToday = "skip_today", auto, expired }
    public enum HealthStageRounds: String, Sendable, CaseIterable {
        case zero = "0", one = "1", two = "2", threePlus = "3+"
        public init(count: Int) { self = count <= 0 ? .zero : count == 1 ? .one : count == 2 ? .two : .threePlus }
    }
    public enum HealthStageWait: String, Sendable, CaseIterable {
        case under1m = "<1m", m1to5 = "1-5m", m5to15 = "5-15m", m15to60 = "15-60m", over60m = "60m+"
        public init(seconds: TimeInterval) {
            self = seconds < 60 ? .under1m : seconds < 300 ? .m1to5 : seconds < 900 ? .m5to15 : seconds < 3600 ? .m15to60 : .over60m
        }
    }
    /// 0.37.0：一条提醒用的形式：通知 / 屏幕边缘柔光 / 整屏遮罩
    public enum HealthNudgeForm: String, Sendable, CaseIterable { case notify, glow, overlay, pill }
    /// 0.52.0：断言持有者的类别（只记类别，不记是哪个 App）
    public enum HealthHolder: String, Sendable, CaseIterable { case knownRemote = "known_remote", ignored, other }
    public enum DurationBucket: String, Sendable, CaseIterable {
        case under5m = "<5m", m5to30 = "5-30m", m30to2h = "30m-2h", h2to8 = "2-8h", h8plus = "8h+"
        public init(seconds: TimeInterval) {
            switch seconds {
            case ..<300: self = .under5m
            case ..<1800: self = .m5to30
            case ..<7200: self = .m30to2h
            case ..<28800: self = .h2to8
            default: self = .h8plus
            }
        }
    }
    /// 0.52.1：一天里被信号挡住了几次
    public enum PauseCountBucket: String, Sendable, CaseIterable {
        case zero = "0", few = "1-5", some = "6-20", many = "21-50", lots = "50+"
        public init(count: Int) {
            switch count {
            case ...0: self = .zero
            case 1...5: self = .few
            case 6...20: self = .some
            case 21...50: self = .many
            default: self = .lots
            }
        }
    }
    /// 0.53.1：久坐计时到过的最大值
    public enum StreakBucket: String, Sendable, CaseIterable {
        case under15 = "<15m", m15to30 = "15-30m", m30to45 = "30-45m", over45 = "45m+"
        public init(seconds: Double) {
            switch seconds {
            case ..<900: self = .under15
            case ..<1800: self = .m15to30
            case ..<2700: self = .m30to45
            default: self = .over45
            }
        }
    }
    public enum PausedShare: String, Sendable, CaseIterable {
        case zero = "0", under25 = "<25%", mid = "25-75%", high = "75%+"
        public init(share: Double) {
            if share <= 0.0005 { self = .zero } else if share < 0.25 { self = .under25 } else if share < 0.75 { self = .mid } else { self = .high }
        }
    }
    /// 0.53.0：打开一个工具包的入口：面板口令 / 首页网格 / 快捷键 / 菜单 / 小工具窗口
    public enum PackOpenVia: String, Sendable, CaseIterable { case query, grid, hotkey, menu, window }
    static func packID(_ s: String) -> String { PackManifest.validID(s) ? s : "other" }
    static func packVersion(_ s: String) -> String { PackManifest.validVersion(s) ? s : "0" }
    public enum TidyTroubleAction: String, Sendable, CaseIterable { case heal, gaveUp = "gave_up", retoggle }
    public enum TidyMode: String, Sendable, CaseIterable { case notch, fill, list, switches }
    /// 屏宽分档（点）：只为区分小屏 / 常见 / 宽屏，不上报具体分辨率
    public static func screenBucket(_ width: Int) -> String { width < 1500 ? "<1500" : (width < 1800 ? "1500-1799" : (width < 2200 ? "1800-2199" : "2200+")) }
    public enum InvokeEntry: String, Sendable, CaseIterable { case panel, bar, hotkey, menu, home, pinned, phrase, window }
    public enum InvokeResult: String, Sendable, CaseIterable { case ok, fail, cancel, unready }
    public enum InvokeReason: String, Sendable, CaseIterable { case noHandler = "no_handler", notLoaded = "not_loaded", permission, network, timeout, other }
    public enum CountdownSource: String, Sendable, CaseIterable { case preset, custom }
    public enum LaterReminderAction: String, Sendable, CaseIterable { case created, fired, missed, cancelled }
    public enum ClipSendMethod: String, Sendable, CaseIterable { case chat, share, qr, drag, merge }
    public enum ClipSendTarget: String, Sendable, CaseIterable { case chat, system, none }
    /// 0.33.0：文件放进文件架的入口：拖进文件架窗口 / 拖到菜单栏主图标 / 访达里的「放进文件架」/ 面板里挪过去（临时 → 常用）
    public enum ShelfVia: String, Sendable, CaseIterable { case dragPanel = "drag_panel", dragMenubar = "drag_menubar", finder, panel }
    public enum ShelfAreaValue: String, Sendable, CaseIterable { case temp, favorite, mixed }
    public enum ShelfOutMethod: String, Sendable, CaseIterable {
        case sendChat = "send_chat", share, drag, reveal, copyPath = "copy_path", moveBack = "move_back"
    }
    public enum WebOpenVia: String, Sendable, CaseIterable { case pinned, panel, hotkey }
    public enum WebAddFrom: String, Sendable, CaseIterable { case template, custom }
    public enum ToolSettingsVia: String, Sendable, CaseIterable { case list, result, window, query, search }
    public enum PinVia: String, Sendable { case grid, result, settings, tip }
    public enum ShortcutEditAction: String, Sendable { case set, clear, reset }
    public enum ShortcutConflictKind: String, Sendable { case none, command, system, reserved }
    public enum ToolFilterVia: String, Sendable { case search, category, enabledOnly = "enabled_only" }
    public enum ToolFilterSurface: String, Sendable { case settings, window }
    public enum ToolHistorySource: String, Sendable { case panelRecent = "panel_recent", panelFavorite = "panel_favorite", windowMenu = "window_menu" }
    public enum TimerKind: String, Sendable, CaseIterable, Codable { case countdown, stopwatch, pomodoro }
    public enum RandomKind: String, Sendable, CaseIterable { case number, coin, dice, draw }
    public enum LibraryAction: String { case paste, copy, toNote = "to_note", toSnippet = "to_snippet", pin, delete, tag }
    public enum ClipImageResult: String { case saved, tooLarge = "too_large", skippedShotbox = "skipped_shotbox", skippedPrivate = "skipped_private", dedup }
    public enum McpResult: String { case ok, disabled, error }
    public enum EntryVia: String { case right, hotkey }
    public enum EntryPageKind: String { case none, web, recentPage = "recent_page", file }
    public enum RightPressState: String { case enabled, autoDisabled = "auto_disabled", holdChanged = "hold_changed" }
    public enum RightPressReason: String { case timeout }
    public enum TidyKind: String { case linkCleaned = "link_cleaned", titleLink = "title_link", merged, formatSwitch = "format_switch" }
    public enum ClipVia: String { case longpress, hotkey, bar }
    public enum ClipSource: String { case current, history, snippet, recentPage = "recent_page", tool }
    public enum UnselectableResult: String { case ok, noText = "no_text" }
    public enum LaunchKind: String { case first, normal, upgrade }
    public enum ActiveVia: String { case launch, heartbeat, use }
    public enum Origin: String { case bar, panel }
    public enum Outcome: String { case ok, fail }
    public enum FailReason: String, Sendable {
        case notConnected = "not_connected", denied, noKey = "no_key", network, unavailable, other
        /// AI 指令：没配模型 / 超时 / 接口出错 / 模型没给结果
        case noModel = "no_model", timeout, apiError = "api_error", emptyResult = "empty_result"
        /// 0.58.6：翻译时没认出语言 / 系统翻译语言包没装（用户装一次就好，不是故障）
        case noLanguagePack = "no_language_pack"
        /// 0.70.0：免费额度今天用完了
        case quota

        /// 把问 AI / 翻译抛出的错误归成遥测原因（只看错误类型，不带任何文字）
        public init(_ error: Error) {
            switch error {
            case let e as LLMError:
                switch e {
                case .noAPIKey: self = .noKey
                case .quota, .http: self = .apiError
                case .free(let code): self = code.hasPrefix("quota") ? .quota : .apiError
                }
            case let e as TranslationError:
                switch e { case .nothingAvailable: self = .noLanguagePack }
            case let e as URLError:
                self = e.code == .timedOut ? .timeout : .network
            case let e as NSError where e.domain == NSURLErrorDomain:
                // 系统翻译等通道抛的是 NSError 而不是 URLError，别把它们一律记成 other
                self = e.code == NSURLErrorTimedOut ? .timeout : .network
            default: self = .other
            }
        }
    }
    public enum SettingField: String { case bar, login, autoUpdate, language, translateEngine, clipHistory, clipRetention, rightPress, excerptFormat, linkClean, panelHotkey, snippetExpand, searchEngine, sync, screenshot, toolHistory, homeApps, homeClip, homePage, homeRecent, whatsNewTips, aiFree, fallbackPlacement, fallbackList, menuList, clipTags }
    public enum UpdateResult: String { case found, none, error }
    /// 0.59：Sparkle 更新检查失败的原因类别。只发枚举，不带错误文字、网址、域名或版本
    public enum BarQuietChange: String, Sendable { case auto, undo, restore }

    public enum UpdateFailReason: String, Sendable {
        case network, appcast, signature, permission, other

        public init(_ error: Error) {
            let e = error as NSError
            // 2026-11-18：Sparkle 取 appcast 失败时把网络错误包在自己的域里（underlying 才是 NSURLError），
            // 原来一律落成 appcast；外部设备 41% 的更新检查报错，分不清是网络还是 appcast 本身
            let underlying = e.userInfo[NSUnderlyingErrorKey] as? NSError
            if e.domain == NSURLErrorDomain || underlying?.domain == NSURLErrorDomain {
                self = .network
            } else if e.domain.contains("Sparkle") {
                let text = e.localizedDescription.lowercased()   // 只用于分类，不进遥测
                if text.contains("signature") || text.contains("edsa") || text.contains("sign") {
                    self = .signature
                } else if text.contains("permission") || text.contains("install") || text.contains("authorization") {
                    self = .permission
                } else {
                    self = .appcast
                }
            } else {
                self = .other
            }
        }
    }
    public enum ExitKind: String { case signal, unclean }

    public var name: String {
        switch self {
        case .appOpen: return "app_open"
        case .activeDay: return "active_day"
        case .barShown: return "bar_shown"
        case .barMiss: return "bar_miss"
        case .actionChosen: return "action_chosen"
        case .actionResult: return "action_result"
        case .permission: return "permission_result"
        case .settingChange: return "setting_change"
        case .extensionAdded: return "extension_added"
        case .updateCheck: return "update_check"
        case .previousExit: return "previous_exit"
        case .clipPanelShown: return "clip_panel_shown"
        case .clipPasted: return "clip_pasted"
        case .copyUnselectable: return "copy_unselectable"
        case .clipTidy: return "clip_tidy"
        case .entryShown: return "entry_shown"
        case .entryChosen: return "entry_chosen"
        case .rightPress: return "right_press"
        case .panelSearch: return "panel_search"
        case .panelAppRow: return "panel_app_row"
        case .hotkey: return "hotkey"
        case .itemWritten: return "item_written"
        case .noteSaved: return "note_saved"
        case .mcpCall: return "mcp_call"
        case .aiAccess: return "ai_access"
        case .libraryOpen: return "library_open"
        case .libraryAction: return "library_action"
        case .clipImage: return "clip_image"
        case .hotkeyPrefill: return "hotkey_prefill"
        case .devtoolAction: return "devtool_action"
        case .toolUse: return "tool_use"
        case .ratesFetch: return "rates_fetch"
        case .toolToggle: return "tool_toggle"
        case .toolParseMiss: return "tool_parse_miss"
        case .screenshotTaken: return "screenshot_taken"
        case .ocrRun: return "ocr_run"
        case .toolHistoryUsed: return "tool_history_used"
        case .shortcutEdit: return "shortcut_edit"
        case .shortcutUsed: return "shortcut_used"
        case .toolFilter: return "tool_filter"
        case .whatsNew: return "whats_new"
        case .tip: return "tip"
        case .onboardingStep: return "onboarding_step"
        case .pinChanged: return "pin_changed"
        case .healthRuleEnabled: return "health_rule_enabled"
        case .healthNudge: return "health_nudge"
        case .healthPause: return "health_pause"
        case .healthResume: return "health_resume"
        case .healthDay: return "health_day"
        case .healthFired: return "health_fired"
        case .healthStage: return "health_stage"
        case .toolInvoke: return "tool_invoke"
        case .countdownAdd: return "countdown_add"
        case .meetingJoin: return "meeting_join"
        case .meetingNudge: return "meeting_nudge"
        case .quoteQuery: return "quote_query"
        case .quoteWatchlistSize: return "quote_watchlist_size"
        case .quoteAlertFired: return "quote_alert_fired"
        case .systemToggle: return "system_toggle"
        case .menuBarTidyTrouble: return "menubar_tidy"
        case .readoutShown: return "readout_shown"
        case .speedtestRun: return "speedtest_run"
        case .dailyShown: return "daily_shown"
        case .dailyAction: return "daily_action"
        case .netQuery: return "net_query"
        case .netWatch: return "net_watch"
        case .searchZero: return "search_zero"
        case .searchFallback: return "search_fallback"
        case .searchSource: return "search_source"
        case .laterReminder: return "later_reminder"
        case .clipSend: return "clip_send"
        case .shelfAdd: return "shelf_add"
        case .shelfOut: return "shelf_out"
        case .shelfClean: return "shelf_clean"
        case .webPanelOpen: return "web_panel_open"
        case .packOpen: return "pack_open"
        case .packShare: return "pack_share"
        case .packError: return "pack_error"
        case .packCatalog: return "pack_catalog"
        case .launchTiming: return "launch_timing"
        case .panelTiming: return "panel_timing"
        case .toolWindowTiming: return "tool_window_timing"
        case .memoryFootprint: return "memory_footprint"
        case .webPanelAdd: return "web_panel_add"
        case .toolSettingsOpen: return "tool_settings_open"
        case .overlayDismiss: return "overlay_dismiss"
        case .textTransform: return "text_transform"
        case .colorPick: return "color_pick"
        case .pinScreen: return "pin_screen"
        case .toolFavoriteSaved: return "tool_favorite_saved"
        case .timerStarted: return "timer_started"
        case .randomUsed: return "random_used"
        case .wordCountUsed: return "word_count_used"
        case .devtoolUsed: return "devtool_used"
        case .fileToolUsed: return "file_tool_used"
        case .keepAwakeToggled: return "keep_awake_toggled"
        case .webShortcutUsed: return "web_shortcut_used"
        case .noteCreate: return "note_create"
        case .noteFormatUsed: return "note_format_used"
        case .qr: return "qr"
        case .kill: return "kill"
        case .imageTool: return "image_tool"
        case .todoSaved: return "todo_saved"
        case .bookmarkSearch: return "bookmark_search"
        case .onboarding: return "onboarding"
        case .snippetExpand: return "snippet_expand"
        case .settingsPage: return "settings_page"
        case .actionUnready: return "action_unready"
        case .barQuiet: return "bar_quiet"
        case .sync: return "sync"
        case .cloudSave: return "cloud_save"
        case .cloudRestore: return "cloud_restore"
        case .familyImpression: return "family_impression"
        case .familyClick: return "family_click"
        case .tallyShownSince: return "tally_shown_since"
        case .yearbookShareSince: return "yearbook_share_since"
        case .firstBar: return "first_bar"
        case .firstPanel: return "first_panel"
        case .firstTry: return "first_try"
        }
    }

    /// 每个事件允许出现的属性键。新事件必须先加这里再写 `properties`；单测断言 `Set(properties.keys) ⊆ allowedKeys[name]`。
    public static let allowedKeys: [String: Set<String>] = [
        "app_open": ["launch", "prev_version", "bar_enabled", "accessibility", "own_model", "engine", "login_item", "os_major", "ui_language"],
        "active_day": ["via"],
        "bar_shown": ["kind", "latency_bucket", "action_count"],
        "bar_miss": ["reason"],
        "action_chosen": ["action", "from", "rank", "kind"],
        "action_result": ["action", "result", "reason", "provenance", "model"],
        "permission_result": ["kind", "granted"],
        "setting_change": ["field", "value"],
        "extension_added": ["id"],
        "update_check": ["result", "to", "reason"],
        "previous_exit": ["kind", "signal"],
        "clip_panel_shown": ["via"],
        "clip_pasted": ["source", "rank", "result"],
        "copy_unselectable": ["result"],
        "clip_tidy": ["kind", "target", "segments"],
        "entry_shown": ["via", "clip", "page", "pinned"],
        "entry_chosen": ["zone", "rank"],
        "right_press": ["state", "reason", "hold_ms"],
        "panel_search": ["len", "kind", "rank", "cmd", "via"],
        "hotkey": ["result", "combo"],
        "panel_app_row": ["shown", "clicked"],
        "item_written": ["kind", "has_url"],
        "note_saved": ["via", "has_attachment"],
        "mcp_call": ["tool", "result"],
        "ai_access": ["state"],
        "library_open": ["via"],
        "library_action": ["tab", "action", "batch"],
        "clip_image": ["result"],
        "hotkey_prefill": ["prefilled"],
        "devtool_action": ["kind"],
        "tool_use": ["tool", "via", "mode"],
        "rates_fetch": ["result", "source"],
        "tool_toggle": ["tool", "state"],
        "tool_parse_miss": ["tool", "shape"],
        "screenshot_taken": ["via"],
        "ocr_run": ["source", "result"],
        "tool_history_used": ["source"],
        "tool_favorite_saved": ["tool", "via"],
        "shortcut_edit": ["action", "conflict"],
        "shortcut_used": ["command"],
        "tool_filter": ["via", "surface"],
        "whats_new": ["action", "id"],
        "tip": ["action", "id"],
        "onboarding_step": ["step"],
        "pin_changed": ["action", "kind", "via"],
        "health_rule_enabled": ["kind"],
        "health_nudge": ["kind", "action", "form"],
        "health_pause": ["reason", "holder"],
        "health_resume": ["reason", "duration"],
        "health_day": ["enabled_rules", "nudges", "paused_share", "pauses", "top_reason", "max_streak"],
        "health_fired": ["kinds"],
        "health_stage": ["outcome", "rounds", "wait"],
        "tool_invoke": ["tool", "entry", "result", "reason"],
        "menubar_tidy": ["action", "reason", "mode", "screen"],
        "countdown_add": ["source"],
        "meeting_join": [],
        "meeting_nudge": [],
        "quote_query": [],
        "quote_watchlist_size": ["bucket"],
        "quote_alert_fired": [],
        "system_toggle": ["kind"],
        "readout_shown": ["kind"],
        "speedtest_run": [],
        "daily_shown": ["source"],
        "daily_action": ["action"],
        "net_query": ["kind"],
        "net_watch": ["count_bucket"],
        "search_zero": ["source"],
        "search_fallback": ["kind"],
        "search_source": ["source", "state"],
        "later_reminder": ["action"],
        "clip_send": ["method", "target_kind"],
        "shelf_add": ["area", "via"],
        "shelf_out": ["area", "method"],
        "shelf_clean": [],
        "web_panel_open": ["via"],
        "pack_open": ["id", "ver", "via"],
        "pack_share": ["id"],
        "pack_error": ["id", "ver", "kind"],
        "pack_catalog": ["ok", "count"],
        "launch_timing": ["phase", "bucket", "launch", "slowest"],
        "panel_timing": ["via", "bucket", "cold", "stage", "partial"],
        "tool_window_timing": ["first", "bucket"],
        "memory_footprint": ["bucket", "uptime"],
        "tool_settings_open": ["via"],
        "overlay_dismiss": ["reason"],
        "web_panel_add": ["from"],
        "text_transform": ["kind"],
        "color_pick": ["format"],
        "pin_screen": ["kind"],
        "timer_started": ["kind"],
        "random_used": ["kind"],
        "word_count_used": ["via"],
        "devtool_used": ["type", "via"],
        "file_tool_used": ["type", "count"],
        "keep_awake_toggled": ["on", "duration"],
        "web_shortcut_used": ["builtin"],
        "note_create": ["via"],
        "note_format_used": ["kind"],
        "qr": ["op"],
        "kill": ["target", "force", "result"],
        "image_tool": ["op", "count"],
        "todo_saved": ["result"],
        "bookmark_search": ["source"],
        "onboarding": ["result"],
        "snippet_expand": ["via", "result"],
        "settings_page": ["page"],
        "action_unready": ["action"],
        "bar_quiet": ["change"],
        "sync": ["result", "provider", "devices"],
        "cloud_save": ["result", "provider", "trigger"],
        "cloud_restore": ["result"],
        "family_impression": ["host", "target", "slot", "primary"],
        "family_click": ["host", "target", "slot", "primary"],
        "tally_shown_since": [],
        "yearbook_share_since": ["via"],
        "first_bar": ["since"],
        "first_panel": ["since", "via"],
        "first_try": ["stage"],
    ]

    public var properties: [String: Any] {
        switch self {
        case .appOpen(let launch, let prev, let bar, let ax, let model, let engine, let login):
            var p: [String: Any] = [
                "launch": launch.rawValue, "bar_enabled": bar, "accessibility": ax, "own_model": model,
                "engine": Self.slug(engine), "login_item": login,
                "os_major": ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
                "ui_language": Self.langCode(Localizer.effectiveLanguage),
            ]
            if let prev { p["prev_version"] = Self.version(prev) }
            return p
        case .activeDay(let via): return ["via": via.rawValue]
        case .barShown(let kind, let ms, let n):
            return ["kind": kind.rawValue, "latency_bucket": Telemetry.latencyBucket(ms), "action_count": min(max(n, 0), 12)]
        case .barMiss(let reason): return ["reason": Self.slug(reason)]
        case .actionChosen(let action, let from, let rank, let kind):
            return ["action": Self.slug(action), "from": from.rawValue, "rank": min(max(rank, 0), 20), "kind": kind.rawValue]
        case .actionResult(let action, let result, let reason, let provenance, let model):
            var p: [String: Any] = ["action": Self.slug(action), "result": result.rawValue]
            if let reason { p["reason"] = reason.rawValue }
            if let provenance { p["provenance"] = provenance.rawValue }
            if let model { p["model"] = model.rawValue }
            return p
        case .permission(let kind, let granted): return ["kind": Self.slug(kind), "granted": granted]
        case .settingChange(let field, let value): return ["field": field.rawValue, "value": Self.settingValue(field, value)]
        case .extensionAdded(let id): return ["id": Self.slug(id)]
        case .updateCheck(let r, let to, let reason):
            var p: [String: Any] = ["result": r.rawValue]
            if let to { p["to"] = Self.version(to) }
            if r == .error, let reason { p["reason"] = reason.rawValue }
            return p
        case .previousExit(let kind, let signal):
            var p: [String: Any] = ["kind": kind.rawValue]
            if let signal, ExitMarker.signalNames.contains(signal) { p["signal"] = signal }
            return p
        case .clipPanelShown(let via): return ["via": via.rawValue]
        case .clipPasted(let source, let rank, let result): return ["source": source.rawValue, "rank": Self.rankBucket(rank), "result": result.rawValue]
        case .copyUnselectable(let result): return ["result": result.rawValue]
        case .clipTidy(let kind, let target, let segments):
            var p: [String: Any] = ["kind": kind.rawValue]
            if let target { p["target"] = target.rawValue }
            if let segments { p["segments"] = Self.rankBucket(segments) }
            return p
        case .entryShown(let via, let clip, let page, let pinned):
            return ["via": via.rawValue, "clip": clip, "page": page.rawValue, "pinned": Self.pinnedBucket(pinned)]
        case .entryChosen(let zone, let rank): return ["zone": zone.rawValue, "rank": Self.rankBucket(rank)]
        case .rightPress(let state, let reason, let holdMs):
            var p: [String: Any] = ["state": state.rawValue]
            if let reason { p["reason"] = reason.rawValue }
            if let holdMs { p["hold_ms"] = Self.holdBucket(holdMs) }
            return p
        case .panelSearch(let len, let kind, let rank, let cmd, let via):
            return ["len": Self.lengthBucket(len), "kind": kind.rawValue, "rank": Self.rankBucket(rank), "cmd": cmd, "via": via.rawValue]
        case .hotkey(let result, let combo):
            return ["result": result.rawValue, "combo": ["default", "custom"].contains(combo) ? combo : "other"]
        case .panelAppRow(let shown, let clicked):
            var p: [String: Any] = ["shown": shown]
            if let clicked { p["clicked"] = Self.rankBucket(clicked) }
            return p
        case .itemWritten(let kind, let hasURL): return ["kind": kind.rawValue, "has_url": hasURL]
        case .noteSaved(let via, let attachment): return ["via": via.rawValue, "has_attachment": attachment]
        case .mcpCall(let tool, let result): return ["tool": MCPServer.toolNames.contains(tool) ? tool : "other", "result": result.rawValue]
        case .aiAccess(let on): return ["state": on ? "on" : "off"]
        case .libraryOpen(let via): return ["via": via.rawValue]
        case .libraryAction(let tab, let action, let batch): return ["tab": tab.rawValue, "action": action.rawValue, "batch": Self.batchBucket(batch)]
        case .clipImage(let result): return ["result": result.rawValue]
        case .hotkeyPrefill(let prefilled): return ["prefilled": prefilled]
        case .devtoolAction(let kind): return ["kind": kind.rawValue]
        case .toolUse(let tool, let via, let mode): return ["tool": tool.rawValue, "via": via.rawValue, "mode": mode.rawValue]
        case .toolParseMiss(let tool, let shape): return ["tool": tool.rawValue, "shape": shape.rawValue]
        case .screenshotTaken(let via): return ["via": via.rawValue]
        case .ocrRun(let source, let result): return ["source": source.rawValue, "result": result.rawValue]
        case .toolHistoryUsed(let source): return ["source": source.rawValue]
        case .shortcutEdit(let action, let conflict): return ["action": action.rawValue, "conflict": conflict.rawValue]
        case .shortcutUsed(let command): return ["command": ShortcutID.telemetryName(command)]
        case .toolFilter(let via, let surface): return ["via": via.rawValue, "surface": surface.rawValue]
        case .whatsNew(let action, let id): return ["action": action.rawValue, "id": Self.featureID(id)]
        case .tip(let action, let id): return ["action": action.rawValue, "id": Self.featureID(id)]
        case .onboardingStep(let step): return ["step": step.rawValue]
        case .pinChanged(let action, let kind, let via): return ["action": action.rawValue, "kind": kind.rawValue, "via": via.rawValue]
        case .healthRuleEnabled(let kind): return ["kind": kind.rawValue]
        case .healthNudge(let kind, let action, let form): return ["kind": kind.rawValue, "action": action.rawValue, "form": form.rawValue]
        case .countdownAdd(let source): return ["source": source.rawValue]
        case .meetingJoin, .meetingNudge: return [:]
        case .quoteQuery, .quoteAlertFired, .speedtestRun: return [:]
        case .menuBarTidyTrouble(let action, let reason, let mode, let width):
            var p: [String: Any] = ["action": action.rawValue, "mode": mode.rawValue, "screen": TelemetryEvent.screenBucket(width)]
            if let reason { p["reason"] = reason.rawValue }
            return p
        case .systemToggle(let kind): return ["kind": SystemToggleKind.telemetryNames.contains(kind) ? kind : "other"]
        case .readoutShown(let kind): return ["kind": ReadoutKindNames.telemetry.contains(kind) ? kind : "other"]
        case .dailyShown(let source): return ["source": DailySourceID(rawValue: source) != nil ? source : "other"]
        case .netQuery(let kind): return ["kind": ["myip", "ip", "domain", "dns", "cert", "ping", "port", "http", "subnet", "watch"].contains(kind) ? kind : "other"]
        case .netWatch(let bucket): return ["count_bucket": ["0", "1-3", "4-10", "10+"].contains(bucket) ? bucket : "other"]
        case .searchZero(let source): return ["source": SearchSourceCategory(rawValue: source) != nil ? source : "other"]
        case .searchFallback(let kind): return ["kind": ["note", "todo", "search", "ask", "flomo", "site"].contains(kind) ? kind : "other"]
        case .searchSource(let source, let state): return ["source": SearchSourceCategory(rawValue: source) != nil ? source : "other", "state": ["on", "off", "grid", "command", "prefix", "summary"].contains(state) ? state : "off"]
        case .dailyAction(let action): return ["action": ["known", "next", "copy", "save"].contains(action) ? action : "other"]
        case .quoteWatchlistSize(let bucket): return ["bucket": ["0", "1-5", "6-10", "11-20", "20+"].contains(bucket) ? bucket : "other"]
        case .healthPause(let reason, let holder):
            var p: [String: Any] = ["reason": SignalCatalog.telemetryNames.contains(reason.rawValue) ? reason.rawValue : "other"]
            if let holder { p["holder"] = holder.rawValue }
            return p
        case .healthResume(let reason, let duration): return ["reason": SignalCatalog.telemetryNames.contains(reason.rawValue) ? reason.rawValue : "other", "duration": duration.rawValue]
        case .healthDay(let rules, let nudges, let share, let pauses, let top, let streak):
            return ["enabled_rules": min(max(rules, 0), 20), "nudges": min(max(nudges, 0), 99), "paused_share": share.rawValue, "pauses": pauses.rawValue,
                    "top_reason": top.map { SignalCatalog.telemetryNames.contains($0.rawValue) ? $0.rawValue : "other" } ?? "none", "max_streak": streak.rawValue]
        case .healthStage(let outcome, let rounds, let wait): return ["outcome": outcome.rawValue, "rounds": rounds.rawValue, "wait": wait.rawValue]
        case .healthFired(let kinds):
            let known = Set(ReminderKindRegistry.shared.kinds.map(\.rawValue))
            let names = Set(kinds.map { known.contains($0.rawValue) ? $0.rawValue : "other" }).sorted()
            return ["kinds": names.joined(separator: "+")]
        case .toolInvoke(let tool, let entry, let result, let reason):
            // tool 只放行插件 id 和 core，其余（含空串、任何自由文字）记 other
            var p: [String: Any] = ["tool": (tool == "core" || ToolPlugin(rawValue: tool) != nil) ? tool : "other", "entry": entry.rawValue, "result": result.rawValue]
            if let reason { p["reason"] = reason.rawValue }
            return p
        case .laterReminder(let action): return ["action": action.rawValue]
        case .clipSend(let method, let target): return ["method": method.rawValue, "target_kind": target.rawValue]
        case .shelfAdd(let area, let via): return ["area": area.rawValue, "via": via.rawValue]
        case .shelfOut(let area, let method): return ["area": area.rawValue, "method": method.rawValue]
        case .shelfClean: return [:]
        case .webPanelOpen(let via): return ["via": via.rawValue]
        case .packOpen(let id, let ver, let via): return ["id": Self.packID(id), "ver": Self.packVersion(ver), "via": via.rawValue]
        case .packShare(let id): return ["id": Self.packID(id)]
        case .packError(let id, let ver, let kind):
            return ["id": Self.packID(id), "ver": Self.packVersion(ver), "kind": ["timeout", "exception", "load", "signature", "hash", "index", "disabled"].contains(kind) ? kind : "other"]
        case .packCatalog(let ok, let count): return ["ok": ok, "count": min(max(count, 0), 99)]
        case .launchTiming(let phase, let ms, let launch, let slowest):
            return ["phase": phase.rawValue, "bucket": LatencyBucket.launch(ms: ms), "launch": launch.rawValue, "slowest": slowest.rawValue]
        case .panelTiming(let via, let ms, let cold, let stage, let partial):
            return ["via": via.rawValue, "bucket": LatencyBucket.panel(ms: ms), "cold": cold, "stage": stage.rawValue, "partial": partial]
        case .toolWindowTiming(let first, let ms): return ["first": first, "bucket": LatencyBucket.panel(ms: ms)]
        case .memoryFootprint(let mb, let uptime): return ["bucket": LatencyBucket.memory(mb: mb), "uptime": uptime.rawValue]
        case .webPanelAdd(let from): return ["from": from.rawValue]
        case .toolSettingsOpen(let via): return ["via": via.rawValue]
        case .overlayDismiss(let reason): return ["reason": reason.rawValue]
        case .textTransform(let kind): return ["kind": kind.rawValue]
        case .colorPick(let format): return ["format": format.rawValue]
        case .pinScreen(let kind): return ["kind": kind.rawValue]
        case .toolFavoriteSaved(let tool, let via): return ["tool": tool.rawValue, "via": via.rawValue]
        case .timerStarted(let kind): return ["kind": kind.rawValue]
        case .randomUsed(let kind): return ["kind": kind.rawValue]
        case .wordCountUsed(let via): return ["via": via.rawValue]
        case .devtoolUsed(let type, let via): return ["type": type.rawValue, "via": via.rawValue]
        case .fileToolUsed(let type, let count): return ["type": type.rawValue, "count": Self.batchBucket(count)]
        case .keepAwakeToggled(let on, let duration): return ["on": on, "duration": on ? duration.rawValue : "none"]
        case .webShortcutUsed(let builtin): return ["builtin": builtin]
        case .noteCreate(let via): return ["via": via.rawValue]
        case .noteFormatUsed(let kind): return ["kind": kind.rawValue]
        case .toolToggle(let plugin, let on): return ["tool": plugin.rawValue, "state": on ? "on" : "off"]
        case .ratesFetch(let result, let source): return ["result": result.rawValue, "source": ["frankfurter", "fawazahmed0", "none"].contains(source) ? source : "other"]
        case .qr(let op): return ["op": op.rawValue]
        case .kill(let target, let force, let result): return ["target": target.rawValue, "force": force, "result": result.rawValue]
        case .imageTool(let op, let count): return ["op": op.rawValue, "count": Self.batchBucket(count)]
        case .todoSaved(let result): return ["result": result.rawValue]
        case .bookmarkSearch(let source): return ["source": source.rawValue]
        case .onboarding(let result): return ["result": result.rawValue]
        case .snippetExpand(let via, let result): return ["via": via.rawValue, "result": result.rawValue]
        case .settingsPage(let page): return ["page": SettingsPageName.allowed.contains(page) ? page : "other"]
        case .actionUnready(let action): return ["action": ActionID(rawValue: action).isBuiltin ? action : "other"]
        case .barQuiet(let change): return ["change": change.rawValue]
        case .cloudSave(let ok, let provider, let trigger): return ["result": ok ? "ok" : "fail", "provider": provider.rawValue, "trigger": trigger.rawValue]
        case .cloudRestore(let ok): return ["result": ok ? "ok" : "fail"]
        case .familyImpression(let target, let slot, let primary), .familyClick(let target, let slot, let primary):
            return ["host": "zapthen", "target": Self.familyTarget(target), "slot": slot == "bottom" ? "bottom" : "top", "primary": primary]
        case .sync(let ok, let provider, let devices): return ["result": ok ? "ok" : "fail", "provider": provider.rawValue, "devices": Self.deviceBucket(devices)]
        case .tallyShownSince: return [:]
        case .yearbookShareSince(let via): return ["via": via.rawValue]
        case .firstBar(let s): return ["since": Self.sinceBucket(s)]
        case .firstPanel(let s, let via): return ["since": Self.sinceBucket(s), "via": via.rawValue]
        case .firstTry(let stage): return ["stage": stage.rawValue]
        }
    }

    /// 首胜距第一次启动的时长分档：只回答「当场 / 当天 / 过几天」，不发精确值
    static func sinceBucket(_ seconds: Int) -> String {
        switch max(0, seconds) {
        case ..<60: return "<1m"
        case ..<600: return "1-10m"
        case ..<3600: return "10-60m"
        case ..<86_400: return "1-24h"
        case ..<259_200: return "1-3d"
        default: return "3d+"
        }
    }

    /// 长按时长只放行设置里的四档，其余记 other
    static func holdBucket(_ ms: Int) -> String { [250, 300, 400, 500].contains(ms) ? String(ms) : "other" }

    /// 批量操作的条数分档：1 / 2–5 / 6+
    static func batchBucket(_ n: Int) -> String { n <= 1 ? "1" : (n <= 5 ? "2-5" : "6+") }

    // MARK: 白名单与净化

    /// 小写字母、数字、`_` `-`，最长 40；其余一律记 other（动作 id、扩展预设 id、原因词都走这里）
    static func slug(_ s: String) -> String {
        guard !s.isEmpty, s.count <= 40, s.allSatisfy({ ($0 >= "a" && $0 <= "z") || ($0 >= "A" && $0 <= "Z") || ($0 >= "0" && $0 <= "9") || $0 == "_" || $0 == "-" }) else { return "other" }
        return s
    }

    /// 版本号：只放数字和点，最长 16
    static func version(_ s: String) -> String {
        guard !s.isEmpty, s.count <= 16, s.allSatisfy({ ($0 >= "0" && $0 <= "9") || $0 == "." }) else { return "other" }
        return s
    }

    /// 只放行 2～3 位小写字母的语言码，中文带 Hans / Hant，其余 other
    static func langCode(_ s: String) -> String {
        let parts = s.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard let base = parts.first, (2...3).contains(base.count), base.allSatisfy({ $0 >= "a" && $0 <= "z" }) else { return "other" }
        if base == "zh" { return parts.contains("Hant") ? "zh-Hant" : "zh-Hans" }
        return base
    }

    /// 登记表是远程下发的，键只放行安全字符
    static func familyTarget(_ k: String) -> String {
        k.range(of: "^[a-z0-9-]{1,32}$", options: .regularExpression) != nil ? k : "other"
    }

    /// 名次分档：0 = 当前剪贴板，1、2–3、4–9、10+（片段按在列表里的位置算）
    /// 其他 Mac 的数量分档
    static func deviceBucket(_ n: Int) -> String { n <= 0 ? "0" : (n == 1 ? "1" : (n <= 3 ? "2-3" : "4+")) }

    /// 常用入口个数分档
    static func pinnedBucket(_ n: Int) -> String {
        switch n {
        case ..<1: return "0"
        case 1...2: return "1-2"
        case 3...5: return "3-5"
        default: return "6-8"
        }
    }

    /// 搜索输入长度分档（只记长度，不记内容）
    static func lengthBucket(_ n: Int) -> String {
        switch n { case ..<1: return "0"; case 1: return "1"; case 2: return "2"; case 3...4: return "3-4"; default: return "5+" }
    }

    static func rankBucket(_ rank: Int) -> String {
        switch rank {
        case ..<1: return "0"
        case 1: return "1"
        case 2...3: return "2-3"
        case 4...9: return "4-9"
        default: return "10+"
        }
    }

    /// 功能 id 只放行新功能清单里的（含「试试」轮换条和 list / reserved-fix），其余记 other
    static func featureID(_ id: String) -> String {
        let known = Set(FeatureManifest.all.map(\.id)).union(TryTip.all.map(\.id)).union(["list", "reserved-fix"])
        return known.contains(id) ? id : "other"
    }

    /// 设置值只放行固定枚举：开关 on / off，语言走 langCode，翻译引擎走 slug
    static func settingValue(_ f: SettingField, _ v: String) -> String {
        switch f {
        case .bar, .login, .autoUpdate, .clipHistory, .rightPress, .linkClean, .panelHotkey, .snippetExpand, .sync, .screenshot, .toolHistory, .homeApps, .homeClip, .homePage, .homeRecent, .whatsNewTips, .aiFree: return ["on", "off"].contains(v) ? v : "other"
        case .language: return v == "system" ? v : langCode(v)
        case .excerptFormat: return ExcerptFormat(rawValue: v) != nil ? v : "other"
        case .translateEngine: return slug(v)
        case .searchEngine: return SearchEngine(rawValue: v) != nil ? v : "other"
        // 0.71.0：备用搜索 / 菜单栏下拉 / 剪贴板标签：只记「做了哪种改动」，不记名字、网址和条数
        case .fallbackPlacement: return FallbackPlacement(rawValue: v) != nil ? v : "other"
        case .fallbackList, .menuList, .clipTags: return ["added", "edited", "removed", "sorted", "on", "off", "reset"].contains(v) ? v : "other"
        /// 0.59.0：保留期只放行四个固定档位，不把用户设置里的任意字符串带进遥测
        case .clipRetention: return ClipRetention(rawValue: v) != nil ? v : "other"
        }
    }
}

public protocol TelemetrySink: AnyObject {
    func send(event: String, properties: [String: Any])
    /// 退出前尽量把没发出去的发掉
    func flush()
}

public final class Telemetry: @unchecked Sendable {
    public static let shared = Telemetry()
    public static let enabledKey = "analyticsEnabled"
    static let installIdKey = "telemetryInstallId"
    static let lastVersionKey = "telemetryLastVersion"
    static let lastActiveDayKey = "telemetryLastActiveDay"
    /// 首胜读数：只有在这一版或之后新装的设备才有这个时间戳（第一次启动时记下），老设备永远没有 → 不发 first_*
    static let firstLaunchAtKey = "telemetryFirstLaunchAt"
    static func firstSentKey(_ name: String) -> String { "telemetryFirstSent.\(name)" }
    /// 作者 自己的机器：`defaults write dev.local.zapthen telemetryInternal -bool YES`，事件带 `internal=true`，看板默认剔除
    static let internalKey = "telemetryInternal"

    private let lock = NSLock()
    private var _sink: TelemetrySink?
    private let defaults: UserDefaults
    private let today: () -> String
    private let clock: () -> Date
    /// tool_invoke 采样保护：同一 tool + entry + result 每分钟最多 `invokePerMinute` 条（连点、脚本循环不会把事件刷爆）
    public static let invokePerMinute = 5
    private var invokeStamps: [String: [Date]] = [:]

    public init(defaults: UserDefaults = .standard, today: @escaping () -> String = Telemetry.localDay, clock: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.today = today
        self.clock = clock
    }

    /// 限流：放行返回 true 并记一笔
    private func admitInvoke(_ event: TelemetryEvent) -> Bool {
        guard case .toolInvoke = event else { return true }
        let p = event.properties
        let key = "\(p["tool"] ?? "")|\(p["entry"] ?? "")|\(p["result"] ?? "")"
        let now = clock()
        lock.lock(); defer { lock.unlock() }
        var stamps = (invokeStamps[key] ?? []).filter { now.timeIntervalSince($0) < 60 }
        guard stamps.count < Self.invokePerMinute else { invokeStamps[key] = stamps; return false }
        stamps.append(now)
        invokeStamps[key] = stamps
        return true
    }

    /// 默认没有 sink：测试和 DEBUG 构建不会发任何事件。只有 Release 的 App 入口会装上 PostHog sink。
    public var sink: TelemetrySink? {
        get { lock.lock(); defer { lock.unlock() }; return _sink }
        set { lock.lock(); _sink = newValue; lock.unlock() }
    }

    public var enabled: Bool {
        get { defaults.object(forKey: Self.enabledKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Self.enabledKey) }
    }

    public var isInternal: Bool { defaults.bool(forKey: Self.internalKey) }

    /// App 版本（本机「用过什么」记账用）；App 入口设一次，单测不设就不记
    public var currentVersion: String?

    /// 2026-12-22：随手面板预演正在进行（主线程上同步的一小段）。这段时间里主线程上来的事件一律不记、也不记「用过哪些能力」：
    /// 预演没有人看，不能算成一次使用。真有事件撞上来会写一行日志，好知道是哪条。别的线程上的事件不受影响
    public static let rehearsing = OSAllocatedUnfairLock(initialState: false)

    public func track(_ event: TelemetryEvent) {
        if Thread.isMainThread, Self.rehearsing.withLock({ $0 }) { Log.info("telemetry", "预演期间不记 \(event.name)"); return }
        // 0.29.0：本机记账「用过哪些能力」，不管遥测开没开；自然用到本次更新的功能时补发一条 whats_new tried
        if let v = currentVersion { for extra in FeatureUse(defaults: defaults).observe(event, current: v) { track(extra) } }
        guard enabled, let sink, admitInvoke(event) else { return }
        var props = event.properties
        if isInternal { props["internal"] = true }
        sink.send(event: event.name, properties: props)
    }

    public func flush() { sink?.flush() }

    /// 本进程里 installId 是不是刚生成的（launchKind 用它判首次，不受调用先后影响）
    private var installIdMintedThisRun = false

    /// 本机随机 UUID，首次生成；不绑账号、不含任何设备信息
    public var installId: String {
        if let id = defaults.string(forKey: Self.installIdKey) { return id }
        let id = UUID().uuidString.lowercased()
        defaults.set(id, forKey: Self.installIdKey)
        installIdMintedThisRun = true
        return id
    }

    /// 启动时调用：判断首次 / 升级 / 普通，并记下当前版本
    public func launchKind(currentVersion: String) -> (kind: TelemetryEvent.LaunchKind, prevVersion: String?) {
        // 0.58.6：先读 installId 建 sink 时 ID 已在本进程生成，不能算「已装过」，否则首次启动永远判成 normal
        let hadInstall = defaults.string(forKey: Self.installIdKey) != nil && !installIdMintedThisRun
        let prev = defaults.string(forKey: Self.lastVersionKey)
        _ = installId
        defaults.set(currentVersion, forKey: Self.lastVersionKey)
        if !hadInstall && prev == nil {
            defaults.set(clock().timeIntervalSince1970, forKey: Self.firstLaunchAtKey)
            return (.first, nil)
        }
        if let prev, prev != currentVersion { return (.upgrade, prev) }
        return (.normal, nil)
    }

    /// 首胜：新装设备第一次出小条 / 叫出随手面板，各发一次。返回这次有没有发（老设备、已发过都返回 false）。
    /// 关了统计也照样记「已发过」，免得重新打开统计后把很久以后的一次当成第一次。
    @discardableResult
    public func markFirstBar() -> Bool {
        guard let since = claimFirst("first_bar") else { return false }
        track(.firstBar(sinceSeconds: since))
        return true
    }

    @discardableResult
    public func markFirstPanel(via: TelemetryEvent.EntryVia) -> Bool {
        guard let since = claimFirst("first_panel") else { return false }
        track(.firstPanel(sinceSeconds: since, via: via))
        return true
    }

    /// 能发就记下「已发」并返回距第一次启动的秒数；没有首启时间戳（老设备）或已发过返回 nil
    private func claimFirst(_ name: String) -> Int? {
        lock.lock(); defer { lock.unlock() }
        let key = Self.firstSentKey(name)
        guard !defaults.bool(forKey: key), let at = defaults.object(forKey: Self.firstLaunchAtKey) as? Double else { return nil }
        defaults.set(true, forKey: key)
        return Int(clock().timeIntervalSince1970 - at)
    }

    /// 每个自然日只发一条 `active_day`；启动、每小时心跳、第一次使用都会调，当天已发过就直接返回
    public func markActive(via: TelemetryEvent.ActiveVia) {
        let day = today()
        guard defaults.string(forKey: Self.lastActiveDayKey) != day else { return }
        defaults.set(day, forKey: Self.lastActiveDayKey)
        track(.activeDay(via: via))
    }

    public static func localDay() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    public static func latencyBucket(_ ms: Int) -> String {
        switch ms {
        case ..<100: return "<100"
        case 100..<200: return "100-199"
        case 200..<500: return "200-499"
        case 500..<1000: return "500-999"
        default: return "1000+"
        }
    }
}

/// 直接打 PostHog 的 /batch/ 接口（不引 SDK）。distinct_id 是本机随机 UUID，不绑账号；
/// `$process_person_profile=false`，不建人员档案；关闭 GeoIP（`$geoip_disable`）。
/// 事件先攒在内存里，20 秒或满 20 条打一包；退出时 `flush()` 同步补发（最多等 2 秒）。
public final class PostHogSink: TelemetrySink, @unchecked Sendable {
    private let host: String
    private let apiKey: String
    private let appVersion: String
    private let buildKind: String
    private let distinctId: String
    /// 0.53.1（卡 58）：发一包，结果（成功 = 收到 2xx）通过回调告知；失败的包留在内存里，下一次打包时重发
    private let transport: (URLRequest, @escaping (Bool) -> Void) -> Void
    private let queue = DispatchQueue(label: "dev.local.zapthen.telemetry")
    private struct Item { let seq: Int; let body: [String: Any] }
    private var pending: [Item] = []
    private var nextSeq = 0
    /// 发送失败（无响应、非 2xx）的事件，下一次打包时排在新事件前面重发；最多留 `retainLimit` 条，超出丢最旧的
    private var unsent: [Item] = []
    public static let retainLimit = 200
    private var timer: DispatchSourceTimer?

    public init(host: String, apiKey: String, appVersion: String, buildKind: String, distinctId: String,
                transport: ((URLRequest) -> Void)? = nil, resultTransport: ((URLRequest, @escaping (Bool) -> Void) -> Void)? = nil) {
        self.host = host
        self.apiKey = apiKey
        self.appVersion = appVersion
        self.buildKind = buildKind
        self.distinctId = distinctId
        if let resultTransport {
            self.transport = resultTransport
        } else if let transport {
            self.transport = { req, done in transport(req); done(true) }       // 旧写法的注入（单测）：当作发成功了
        } else {
            self.transport = { req, done in
                URLSession.shared.dataTask(with: req) { _, resp, error in
                    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                    done(error == nil && (200..<300).contains(code))
                }.resume()
            }
        }
    }

    public func send(event: String, properties: [String: Any]) {
        var props = properties
        props["$lib"] = "zapthen-macos"
        props["$lib_version"] = appVersion
        props["site"] = "zapthen_app"
        props["app_version"] = appVersion
        props["app_build"] = buildKind
        props["$process_person_profile"] = false
        props["$geoip_disable"] = true
        let item: [String: Any] = [
            "event": event,
            "distinct_id": distinctId,
            "properties": props,
            "timestamp": ISO8601DateFormatter().string(from: Date()),
        ]
        queue.async { [self] in
            nextSeq += 1
            pending.append(Item(seq: nextSeq, body: item))
            if pending.count >= 20 { drain() } else { armTimer() }
        }
    }

    public func flush() {
        let done = DispatchSemaphore(value: 0)
        queue.async { [self] in
            drain(waitFor: done)
        }
        _ = done.wait(timeout: .now() + 2)
    }

    /// 单测用：失败后留着等重发的条数
    var unsentCountForTest: Int { queue.sync { unsent.count } }

    /// 单测用：等队列处理完已经 send 的事件；drain 为 true 时立刻打包（走注入的 transport，不碰网络）
    func flushForTest(drain: Bool = true) {
        queue.sync { if drain { self.drain() } }
    }

    private func armTimer() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 20)
        t.setEventHandler { [weak self] in self?.drain() }
        timer = t
        t.resume()
    }

    private func drain(waitFor done: DispatchSemaphore? = nil) {
        timer?.cancel()
        timer = nil
        guard !pending.isEmpty || !unsent.isEmpty else { done?.signal(); return }
        let items = unsent + pending
        pending = []
        unsent = []
        guard let req = Self.request(host: host, apiKey: apiKey, batch: items.map(\.body)) else { done?.signal(); return }
        if let done {
            URLSession.shared.dataTask(with: req) { _, _, _ in done.signal() }.resume()
        } else {
            transport(req) { [weak self] ok in
                guard !ok, let self else { return }
                self.queue.async { self.unsent = Array((items + self.unsent).sorted { $0.seq < $1.seq }.suffix(Self.retainLimit)) }
            }
        }
    }

    /// 单测直接看请求体：只有 api_key 和 batch
    static func request(host: String, apiKey: String, batch: [[String: Any]]) -> URLRequest? {
        guard let url = URL(string: host + "/batch/"),
              let data = try? JSONSerialization.data(withJSONObject: ["api_key": apiKey, "batch": batch] as [String: Any]) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = data
        return req
    }
}

/// 崩溃与异常退出标记。启动时落一个 8 字节标记文件 `running`，正常退出改写成 `clean`，
/// 崩溃信号处理器只做一次 `pwrite`（预开 fd、不分配内存）改写成信号名，再恢复默认处理并重新抛出，
/// 系统自己的崩溃报告照常生成。下次启动读标记：`clean` 无事；信号名 → `previous_exit{signal}`；
/// 仍是 `running` → `previous_exit{unclean}`（强退 / 断电 / 被杀 / 没走退出流程）。
public enum ExitMarker {
    public enum Previous: Equatable { case none, clean, signal(String), unclean }

    public static let signalNames: Set<String> = ["SIGABRT", "SIGSEGV", "SIGBUS", "SIGILL", "SIGTRAP", "SIGFPE"]
    private static let width = 8
    nonisolated(unsafe) private static var fd: Int32 = -1

    public static func defaultURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("Zapthen", isDirectory: true).appendingPathComponent("session.marker")
    }

    public static func previous(at url: URL) -> Previous {
        guard let data = try? Data(contentsOf: url), !data.isEmpty,
              let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) else { return .none }
        if text == "clean" { return .clean }
        if text == "running" { return .unclean }
        return signalNames.contains(text) ? .signal(text) : .unclean
    }

    private static func padded(_ s: String) -> [UInt8] {
        var b = Array(s.utf8.prefix(width - 1)); while b.count < width { b.append(0x0A) }; return b
    }

    /// 启动后调用一次：写下 running，打开 fd，装上崩溃信号处理器
    public static func arm(at url: URL, installHandlers: Bool = true) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let f = open(url.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        guard f >= 0 else { return }
        fd = f
        let bytes = padded("running")
        _ = bytes.withUnsafeBytes { pwrite(f, $0.baseAddress, width, 0) }
        guard installHandlers else { return }
        for (sig, _) in signals { signal(sig, handler) }
    }

    /// 正常退出前调用
    public static func disarm() {
        guard fd >= 0 else { return }
        let bytes = padded("clean")
        _ = bytes.withUnsafeBytes { pwrite(fd, $0.baseAddress, width, 0) }
    }

    private static let signals: [(Int32, String)] = [
        (SIGABRT, "SIGABRT"), (SIGSEGV, "SIGSEGV"), (SIGBUS, "SIGBUS"), (SIGILL, "SIGILL"), (SIGTRAP, "SIGTRAP"), (SIGFPE, "SIGFPE"),
    ]

    /// 信号处理器内只允许 async-signal-safe 调用：这里只有 pwrite / signal / raise，没有分配内存也没有 Swift 容器
    private static let handler: @convention(c) (Int32) -> Void = { sig in
        let name: StaticString
        switch sig {
        case SIGABRT: name = "SIGABRT\n"
        case SIGSEGV: name = "SIGSEGV\n"
        case SIGBUS: name = "SIGBUS\n\n"
        case SIGILL: name = "SIGILL\n\n"
        case SIGTRAP: name = "SIGTRAP\n"
        default: name = "SIGFPE\n\n"
        }
        if ExitMarker.fd >= 0 { _ = pwrite(ExitMarker.fd, name.utf8Start, width, 0) }
        signal(sig, SIG_DFL)
        raise(sig)
    }
}


/// 设置页名（遥测 `settings_page` 的固定取值）
public enum SettingsPageName {
    public static let allowed: Set<String> = ["general", "permissions", "shortcuts", "since", "selection", "panel", "clipboard", "notes", "shelf", "tools", "health", "ai", "menubar", "quotes", "web"]
}
