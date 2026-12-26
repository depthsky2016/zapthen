import Foundation

// 卡 18：随手面板里搜得到 Zapthen 自己的设置项（打「剪贴板历史」「快捷键」「缩写」回车，直接打开设置并跳到那一页）。
// 纯数据：标题走 L()，别名是搜索用的关键词（中文 / 英文 / 同义词）。

public struct ZapthenSettingsItem: Sendable {
    public let title: String
    public let aliases: [String]
    public let page: SettingsRootView.Page
    public let symbol: String
    /// 跳过去之后要定位到的那一行（小工具插件的 id）；nil 只翻到那一页
    public var focus: String? = nil
    /// 0.43.0：跳到工具详情页之后要定位到的那一组（`ToolLifecycle.anchorKey` 的后半）；nil = 详情页顶部
    public var anchor: String? = nil

    /// 搜索结果行右边的路径：「Zapthen 设置 · 页」；落在某个小工具上时再接它所属的分类（健康、图片…）。
    /// 页名和分类名相同时只写一次（0.32.0 修：以前固定接一个「小工具」，页名也叫「小工具」，结果成了「小工具 · 小工具」）
    public var pathText: String {
        var parts = [page.title]
        if let plugin = focus.flatMap(ToolPlugin.init(rawValue:)) {
            let cat = plugin.category.title
            if cat != page.title { parts.append(cat) }
        }
        return L("Zapthen 设置 · %@", parts.joined(separator: " · "))
    }
}

extension SettingsRootView.Page {
    public var title: String {
        switch self {
        case .general: L("通用")
        case .permissions: L("权限")
        case .shortcuts: L("快捷键")
        case .since: L("装上以来")
        case .selection: L("选中小条")
        case .panel: L("随手面板")
        case .clipboard: L("剪贴板")
        case .notes: L("笔记与片段")
        case .shelf: L("文件架")
        case .tools: L("小工具")
        case .health: L("健康提醒")
        case .ai: L("AI 与翻译")
        case .menubar: L("菜单栏")
        case .quotes: L("行情")
        case .web: L("网站面板")
        }
    }
}

/// 0.25.0 全量重映射：每一项落在「设置与面板信息架构」第四节表里的那一页。别名只放用户会打的词（前缀才命中），
/// 每个快捷键都带「快捷键」「shortcut」，所以搜「快捷键」能列出全部。
public enum ZapthenSettingsIndex {
    public static var items: [ZapthenSettingsItem] {
        [
            // ——通用
            .init(title: L("开机自动启动"), aliases: ["自启", "登录项", "开机启动", "关开机启动", "开机自启", "login item", "launch at login", "startup"], page: .general, symbol: "power"),
            .init(title: L("权限"), aliases: ["辅助功能", "输入监控", "提醒事项", "完全磁盘访问", "权限都已就绪", "permissions", "accessibility"], page: .permissions, symbol: "checkmark.shield"),
            .init(title: L("界面语言"), aliases: ["语言", "改语言", "切换语言", "language"], page: .general, symbol: "globe"),
            .init(title: L("把笔记和片段存到云盘"), aliases: ["存到云盘", "云盘", "同步", "备份", "恢复", "换电脑", "icloud", "dropbox", "onedrive", "坚果云", "obsidian", "backup", "sync", "cloud"], page: .notes, symbol: "arrow.triangle.2.circlepath"),
            .init(title: L("匿名使用统计"), aliases: ["统计", "telemetry", "analytics"], page: .general, symbol: "chart.bar"),
            .init(title: L("重新看一遍开始卡"), aliases: ["开始卡", "新手引导", "重新看", "onboarding", "welcome"], page: .general, symbol: "sparkles.rectangle.stack", focus: SettingsFocus.onboarding),
            .init(title: L("提示我新功能"), aliases: ["新功能", "这次更新", "新标记", "提示", "whats new", "new features", "tips"], page: .general, symbol: "sparkles", focus: SettingsFocus.whatsNewTips),
            .init(title: L("更新内容"), aliases: ["更新日志", "版本说明", "更新说明", "新增了什么", "release notes", "changelog", "what's new"], page: .general, symbol: "text.append", focus: SettingsFocus.releaseNotes),
            .init(title: L("自动检查更新"), aliases: ["更新", "检查更新", "版本", "update", "updates"], page: .general, symbol: "arrow.triangle.2.circlepath"),
            .init(title: L("这些 App 里不出现 Zapthen"), aliases: ["哪些 App 不出现", "不出现", "排除 App", "不弹小条的 App", "密码管理", "excluded apps", "exclude apps"], page: .general, symbol: "nosign"),

            // ——选中文字
            .init(title: L("选中后在旁边出现小条"), aliases: ["小条", "关小条", "关闭小条", "划词", "选中文字", "bar", "selection bar", "selected text"], page: .selection, symbol: "text.cursor"),
            .init(title: L("对选中文字直接出动作列表"), aliases: ["快捷键", "选中文字快捷键", "动作列表快捷键", "hotkey", "shortcut", "shortcuts", "keyboard shortcut"], page: .selection, symbol: "keyboard", focus: ShortcutID.focus(ShortcutID.call)),
            .init(title: L("暂停 1 小时"), aliases: ["暂停小条", "暂停", "pause"], page: .selection, symbol: "pause.circle"),
            .init(title: L("小条上的动作"), aliases: ["动作", "动作排序", "隐藏动作", "添加动作", "添加更多动作", "更多动作", "动作库", "扩展", "自定义动作", "actions", "add action"], page: .selection, symbol: "bolt"),
            .init(title: L("搜索用"), aliases: ["默认搜索引擎", "搜索引擎", "必应", "百度", "search engine", "bing", "google"], page: .selection, symbol: "magnifyingglass", focus: SettingsFocus.recordTab),
            .init(title: "flomo Webhook", aliases: ["flomo", "加 flomo", "浮墨", "webhook", "记到哪里", "记到备忘录", "Day One"], page: .selection, symbol: "note.text", focus: SettingsFocus.recordTab),
            .init(title: L("摘录格式"), aliases: ["摘录", "引号 + 链接", "markdown 链接", "excerpt format", "excerpt"], page: .selection, symbol: "quote.opening", focus: SettingsFocus.recordTab),
            .init(title: L("读不到选中文字时改用拷贝"), aliases: ["拷贝", "读不到选中", "读不到选中改用拷贝", "取词", "copy fallback", "copy"], page: .selection, symbol: "doc.on.doc", focus: SettingsFocus.copyFallback),

            // ——随手面板
            .init(title: L("按住右键叫出随手面板"), aliases: ["长按右键", "右键", "按住右键", "按住多久", "按住右键时长", "右键时长", "right click", "hold right click"], page: .panel, symbol: "computermouse"),
            .init(title: L("面板快捷键"), aliases: ["快捷键", "改面板快捷键", "随手面板快捷键", "呼出快捷键", "hotkey", "shortcut", "shortcuts", "keyboard shortcut"], page: .panel, symbol: "command", focus: ShortcutID.focus(ShortcutID.panel)),
            .init(title: L("首页显示"), aliases: ["面板首页", "首页", "常用 App 一排", "补满空位", "最近常用的 App", "刚复制的", "当前页面", "最近笔记与算过", "home", "home screen"], page: .panel, symbol: "rectangle.grid.1x2"),
            .init(title: L("常驻快捷方式"), aliases: ["常用入口", "固定入口", "固定", "快捷方式", "大图标", "pinned", "shortcuts grid", "随手面板", "面板", "panel"], page: .panel, symbol: "pin"),
            .init(title: L("搜索范围"), aliases: ["文件", "本机文件", "文件搜索", "搜文件", "搜索来源", "search scope", "file search", "files"], page: .panel, symbol: "doc.text.magnifyingglass", focus: SettingsFocus.searchSources),
            .init(title: L("备用搜索"), aliases: ["网站搜索", "添加网站搜索", "搜索网站", "搜不到时", "搜索排序", "默认搜索", "fallback", "fallback search", "web search", "search engines"], page: .panel, symbol: "magnifyingglass", focus: SettingsFocus.fallbackGroup),
            .init(title: L("不搜这些位置"), aliases: ["排除", "排除文件夹", "不搜", "exclude", "excluded folders"], page: .panel, symbol: "eye.slash", focus: "search.exclude"),
            .init(title: L("书签来自"), aliases: ["书签", "bookmarks", "safari 书签"], page: .panel, symbol: "bookmark"),

            // ——剪贴板与笔记
            .init(title: L("记下复制过的内容"), aliases: ["剪贴板历史", "剪贴板", "历史", "clipboard history", "clipboard"], page: .clipboard, symbol: "clock.arrow.circlepath"),
            .init(title: L("剪贴板标签"), aliases: ["标签", "分组", "剪贴板分组", "给剪贴板分组", "收藏剪贴板", "tag", "tags", "clipboard tags", "pinboard"], page: .clipboard, symbol: "tag", focus: SettingsFocus.clipTags),
            .init(title: L("粘贴列表快捷键"), aliases: ["快捷键", "粘贴列表", "改粘贴列表快捷键", "剪贴板快捷键", "hotkey", "shortcut", "shortcuts", "keyboard shortcut"], page: .clipboard, symbol: "list.clipboard", focus: ShortcutID.focus(ShortcutID.clip)),
            .init(title: L("输入缩写自动展开"), aliases: ["缩写", "片段缩写展开", "片段", "展开", "abbreviation", "snippet", "snippets", "expand"], page: .notes, symbol: "text.quote"),
            .init(title: L("文件架"), aliases: ["临时", "常用", "暂存", "文件暂存", "临时文件", "常用文件", "放满几天", "shelf", "file shelf", "temp files", "favorites"], page: .shelf, symbol: "tray.full", focus: SettingsFocus.shelfGroup),
            .init(title: L("清掉旧的"), aliases: ["清掉旧文件", "清理临时", "废纸篓", "放满", "clean up", "clean old"], page: .shelf, symbol: "trash", focus: SettingsFocus.shelfGroup),
            .init(title: L("打开文件架快捷键"), aliases: ["快捷键", "文件架快捷键", "hotkey", "shortcut", "shortcuts", "keyboard shortcut", "文件架", "shelf"], page: .shelf, symbol: "tray.full", focus: ShortcutID.focus(ShortcutID.shelf)),
            .init(title: L("截图"), aliases: ["截屏", "开截图", "屏幕截图", "截一张", "屏幕录制", "screenshot", "screen capture"], page: .clipboard, symbol: "camera.viewfinder"),
            .init(title: L("截图快捷键"), aliases: ["快捷键", "截图快捷键", "hotkey", "shortcut", "shortcuts", "keyboard shortcut"], page: .clipboard, symbol: "keyboard", focus: ShortcutID.focus(ShortcutID.screenshot)),
            .init(title: L("新建笔记"), aliases: ["写笔记", "记笔记", "笔记", "new note", "note", "notes"], page: .notes, symbol: "square.and.pencil"),
            .init(title: L("每日导出 Markdown"), aliases: ["导出", "每日导出", "markdown", "export"], page: .notes, symbol: "folder"),
            .init(title: L("复制网址时去掉跟踪参数"), aliases: ["跟踪参数", "复制网址去跟踪参数", "去跟踪参数", "utm", "链接清洗", "tracking"], page: .clipboard, symbol: "link", focus: SettingsFocus.linkClean),

            // ——小工具
            .init(title: L("小工具"), aliases: ["小工具", "插件", "扩展小工具", "tools", "plugins", "toolbox"], page: .tools, symbol: "wrench.and.screwdriver"),
            .init(title: L("记下算过的结果"), aliases: ["历史与常用", "最近算过", "常用", "收藏", "算过的结果", "清空历史", "清空算过的历史", "history", "favorites", "recent"], page: .tools, symbol: "clock.arrow.circlepath"),
            .init(title: L("汇率常用币种"), aliases: ["常用币种", "币种", "加汇率币种", "附加币种", "favorite currencies", "currencies"], page: .tools, symbol: "dollarsign.circle", focus: ToolPlugin.fx.rawValue),
            .init(title: L("喝水提醒"), aliases: ["喝水", "水杯", "每天目标", "喝水目标", "water reminder", "water goal", "hydration"], page: .health, symbol: "drop", focus: ToolPlugin.health.rawValue, anchor: "water"),
            .init(title: L("久坐提醒"), aliases: ["久坐", "站起来", "休息提醒", "离开多久算休息", "sit reminder", "stand up", "break"], page: .health, symbol: "figure.stand", focus: ToolPlugin.health.rawValue, anchor: "sit"),
            .init(title: L("护眼提醒"), aliases: ["护眼", "看远处", "20-20-20", "盯屏", "眼睛", "eye care", "eye break", "look away"], page: .health, symbol: "eye", focus: ToolPlugin.health.rawValue, anchor: "eye"),
            .init(title: L("柔光"), aliases: ["屏幕边缘", "亮一圈", "提醒形式", "glow", "screen glow", "reminder style"], page: .health, symbol: "sun.max", focus: ToolPlugin.health.rawValue, anchor: "eye"),
            .init(title: L("遮罩"), aliases: ["休息遮罩", "整屏", "模糊", "scrim", "overlay", "break screen"], page: .health, symbol: "rectangle.dashed", focus: ToolPlugin.health.rawValue, anchor: "eye"),
            .init(title: L("下班 / 午休"), aliases: ["下班", "下班提醒", "午休", "午休提醒", "调休", "off work", "lunch break", "end of day"], page: .health, symbol: "moon.stars", focus: ToolPlugin.health.rawValue, anchor: "offwork"),
            .init(title: L("现在休息一下"), aliases: ["休息", "休息一下", "休息 10 分钟", "rest", "take a break"], page: .health, symbol: "cup.and.saucer", focus: ToolPlugin.health.rawValue),
            .init(title: L("自动暂停"), aliases: ["开会", "开会不提醒", "通话", "投屏", "全屏", "专注", "会议", "看视频", "演示", "会议 App", "忽略防休眠", "auto pause", "meeting", "screen sharing", "presentation", "focus"], page: .health, symbol: "pause.circle", focus: ToolPlugin.health.rawValue, anchor: "autopause"),
            .init(title: L("夜间静默"), aliases: ["静默", "夜间不提醒", "提醒时段", "只在工作日", "quiet hours", "do not disturb reminders"], page: .health, symbol: "moon", focus: ToolPlugin.health.rawValue, anchor: "general"),
            .init(title: L("清除健康记录"), aliases: ["清除喝水记录", "清空健康", "clear health data"], page: .health, symbol: "trash", focus: ToolPlugin.health.rawValue, anchor: "general"),
            .init(title: L("自选行情"), aliases: ["自选", "自选股", "股票", "股价", "行情", "币价", "涨跌", "进下拉", "watchlist", "stocks", "quotes", "crypto"], page: .quotes, symbol: "chart.line.uptrend.xyaxis", focus: ToolPlugin.quotes.rawValue, anchor: "watch"),
            .init(title: L("到价提醒"), aliases: ["到价", "价格提醒", "涨到", "跌到", "目标价", "price alert", "alert"], page: .quotes, symbol: "bell", focus: ToolPlugin.quotes.rawValue, anchor: "alert"),
            .init(title: L("涨跌颜色"), aliases: ["红涨绿跌", "绿涨红跌", "涨跌色", "币的计价", "人民币", "价格颜色", "price colors", "red up", "green up"], page: .quotes, symbol: "paintpalette", focus: ToolPlugin.quotes.rawValue, anchor: "display"),
            .init(title: L("添加网站"), aliases: ["加网站", "网站模板", "网站面板加网站", "add website", "add site", "website templates"], page: .web, symbol: "globe", focus: ToolPlugin.web.rawValue, anchor: "add"),
            .init(title: L("清除登录数据"), aliases: ["网站登录", "退出登录", "清除网站登录", "清除 cookie", "clear login data", "sign out of site", "clear cookies"], page: .web, symbol: "trash", focus: ToolPlugin.web.rawValue),
            .init(title: L("图标间距"), aliases: ["菜单栏间距", "图标太宽", "图标靠紧", "icon spacing", "menu bar spacing"], page: .menubar, symbol: "arrow.left.and.right", focus: ToolPlugin.menuBarTidy.rawValue, anchor: "spacing"),
            .init(title: L("下拉菜单"), aliases: ["菜单栏下拉", "菜单栏菜单", "菜单里放什么", "自定义菜单", "添加到下拉菜单", "menu bar menu", "dropdown", "customize menu"], page: .menubar, symbol: "filemenu.and.selection", focus: SettingsFocus.menuGroup),
            .init(title: L("菜单栏读数"), aliases: ["菜单栏显示", "菜单栏网速", "合并计时器", "menu bar readout", "menu bar speed"], page: .menubar, symbol: "menubar.rectangle", focus: ToolPlugin.menuBarTidy.rawValue, anchor: "readout"),
            .init(title: L("每日一点的内容源"), aliases: ["每日一词", "背单词", "我会了", "清空我会了", "占位符", "clear known words"], page: .tools, symbol: "sparkles", focus: ToolPlugin.spark.rawValue),
            .init(title: L("关注的域名"), aliases: ["域名到期", "证书到期", "到期提醒", "关注域名", "域名提醒", "watch domain", "domain expiry", "certificate expiry"], page: .tools, symbol: "bell", focus: ToolPlugin.network.rawValue),
            .init(title: L("人生进度"), aliases: ["出生年", "出生年份", "birth year", "life progress"], page: .tools, symbol: "hourglass", focus: ToolPlugin.timeProgress.rawValue),
            .init(title: L("网页快开站点"), aliases: ["加站点", "网页快开加站点", "添加站点", "自定义站点", "web shortcut sites"], page: .tools, symbol: "safari", focus: ToolPlugin.webShortcut.rawValue),

            // ——AI 与翻译
            .init(title: L("翻译用"), aliases: ["翻译", "翻译用什么", "模型", "api key", "translation", "model"], page: .ai, symbol: "character.bubble"),
            .init(title: L("允许本机 AI 读取"), aliases: ["mcp", "claude", "ai 读取", "AI 读取笔记", "读取笔记", "接入", "ai access"], page: .ai, symbol: "sparkles"),
        ] + ToolPlugin.allCases.map { .init(title: $0.title, aliases: $0.aliases, page: $0.ownSettingsPage ?? .tools, symbol: $0.symbol, focus: $0.rawValue) } + shortcutItems
    }

    /// 0.28.0：每个快捷键都能按「功能名 + 快捷键」搜到，搜「快捷键」列出全部
    static let shortcutWords = ["快捷键", "shortcut", "shortcuts", "hotkey", "keyboard shortcut"]

    public static var shortcutItems: [ZapthenSettingsItem] {
        var out: [ZapthenSettingsItem] = [
            .init(title: L("全部快捷键"), aliases: shortcutWords + ["快捷键总览", "所有快捷键", "all shortcuts"], page: .shortcuts, symbol: "keyboard", focus: SettingsFocus.shortcutsOverview),
            .init(title: L("新建笔记快捷键"), aliases: shortcutWords + ["新建笔记", "写笔记", "new note"], page: .notes, symbol: "square.and.pencil", focus: ShortcutID.focus(ShortcutID.newNote)),
            .init(title: L("打开笔记窗口快捷键"), aliases: shortcutWords + ["打开笔记", "笔记窗口", "open notes"], page: .notes, symbol: "note.text", focus: ShortcutID.focus(ShortcutID.openNotes)),
            .init(title: L("打开小工具窗口快捷键"), aliases: shortcutWords + ["小工具窗口", "打开小工具", "tools window"], page: .tools, symbol: "wrench.and.screwdriver", focus: ShortcutID.focus(ShortcutID.openTools)),
            .init(title: L("打开设置快捷键"), aliases: shortcutWords + ["打开设置", "设置窗口", "open settings", "preferences"], page: .general, symbol: "gearshape", focus: ShortcutID.focus(ShortcutID.openSettings)),
        ]
        for p in ToolPlugin.allCases {
            let specs = p.shortcutSpecs
            for s in specs {
                let generic = specs.count == 1 && s.id == ShortcutID.tool(p)
                out.append(.init(title: generic ? L("%@ 的快捷键", p.title) : s.recorderTitle, aliases: shortcutWords + p.aliases + [s.title], page: p.ownSettingsPage ?? .tools, symbol: p.symbol, focus: p.rawValue))
            }
        }
        for e in PinnedEntryStore().load() {
            out.append(.init(title: L("%@ 的快捷键", e.name), aliases: shortcutWords + [e.name], page: .panel, symbol: e.symbol, focus: ShortcutID.focus(ShortcutID.pinned(e.id))))
        }
        return out
    }
}
