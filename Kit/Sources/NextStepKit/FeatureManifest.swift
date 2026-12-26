import Foundation

// 0.29.0（卡 29）：新功能清单。一份纯数据，驱动全部新功能入口：
// 首页「这次更新」行与展开小页、场景提示、设置里的「新」标记、新装第一周的「试试」行。
// 规则（写进开发卡通用规矩）：每张卡新增的用户可见功能，必须在这里加一条；没有新功能就在卡里写「本版无新功能」。
// 单测检查：当前版本在清单里至少有一条。

/// 点「试试」做什么：不模拟键鼠，只拉起对应界面
public enum FeatureTry: Equatable, Sendable {
    /// 打开随手面板并把例句填进搜索框
    case panel(String)
    /// 跳到设置某一页；focus 是该页里某一行的标识（小工具 id 或 `SettingsFocus`），nil 只翻到那一页
    case setting(SettingsRootView.Page, focus: String?)
    /// 0.32.0：拉起面板，光标停在剪贴板那一行（没有刚复制的东西时提示先复制一点）
    case clipRow
    /// 0.32.0：打开粘贴列表
    case clipList
    /// 0.32.0：把「剪贴板」固定到常驻快捷方式
    case pinClip
    /// 0.33.0：打开文件架视图
    case shelf
    /// 0.37.0：放一次屏幕边缘柔光的预览（不模拟键鼠，只在鼠标所在屏亮一下）
    case glowPreview
    /// 没有可点的入口（只是告知）
    case none

    /// 0.30.0 全清单统一的按钮叫法：跳到设置的叫「去设置」，拉起面板试用的才叫「试试」，没有入口的不画按钮
    public var buttonLabel: String? {
        switch self {
        case .panel, .clipRow, .clipList, .shelf, .glowPreview: L("试试")
        case .pinClip: L("固定")
        case .setting: L("去设置")
        case .none: nil
        }
    }
}

/// 场景提示的触发场景：第一次发生时，在当场的界面里多一行提示
public enum TipTrigger: String, CaseIterable, Sendable {
    /// 访达里选中了 PDF，按住右键叫出面板
    case finderPDF
    /// 访达里选中了图片，按住右键叫出面板
    case finderImage
    /// 复制了一张图，随后打开面板
    case clipboardImage
    /// 按了系统截屏键（由「系统截图界面启动」推断，不读按键），下一次打开面板时提示
    case screenshotKey
    /// 0.32.0：不在输入框里按住右键叫出面板、剪贴板里有刚复制的东西
    case clipNoInput
}

/// 用户自己用过某类能力的标记（本机记录，不上传；用过的能力不再提示）
public enum UsageKey: String, CaseIterable, Sendable {
    case calc, fx, note, finderFile, screenshot, ocr, pdf, imageTool, timer, keepAwake, webShortcut, devtool, shortcutEdit, cloud, snippet, toolsWindow, clipList, health, quotes, systemSwitch, laterReminder, clipSend, clipMulti, shelfTemp, shelfFavorite
}

public struct NewMark: Hashable, Sendable {
    public let id: String
    public let page: SettingsRootView.Page
    public init(_ id: String, _ page: SettingsRootView.Page) { self.id = id; self.page = page }
}

public struct FeatureEntry: Identifiable, Sendable {
    /// 功能 id（稳定，遥测只记它）
    public let id: String
    /// 上线版本
    public let version: String
    /// 重要度 1～3，跨多个版本时按它取前 5 条
    public let importance: Int
    /// 用户视角的一句话（已按当前界面语言取好）
    public let text: String
    public let tryAction: FeatureTry
    public let trigger: TipTrigger?
    /// 场景提示只在这个小工具没加载时出现（加载了，面板里已经有对应的行）
    public let triggerPlugin: ToolPlugin?
    /// 设置里要打「新」标记的行
    public let marks: [NewMark]
    /// 自己用到这个功能时，也算「试过」
    public let usage: UsageKey?
    /// 0.32.0：只作场景提示用，不进「这次更新」列表和计数（提示的话和功能介绍不是同一句时用）
    public let tipOnly: Bool

    init(_ id: String, _ version: String, _ importance: Int, _ text: String, try tryAction: FeatureTry = .none, trigger: TipTrigger? = nil,
         triggerPlugin: ToolPlugin? = nil, marks: [NewMark] = [], usage: UsageKey? = nil, tipOnly: Bool = false) {
        self.id = id; self.version = version; self.importance = importance; self.text = text; self.tryAction = tryAction
        self.trigger = trigger; self.triggerPlugin = triggerPlugin; self.marks = marks; self.usage = usage; self.tipOnly = tipOnly
    }
}

/// 版本号比较（0.9.0 < 0.10.0）
public enum AppVersion {
    public static func parts(_ v: String) -> [Int] { v.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 } }

    public static func compare(_ a: String, _ b: String) -> ComparisonResult {
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l < r ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }

    public static func less(_ a: String, _ b: String) -> Bool { compare(a, b) == .orderedAscending }
}

public enum FeatureManifest {
    /// 0.17.0～当前版本的主要用户可见功能。文案每次现取（切换界面语言立即生效）。
    public static var all: [FeatureEntry] {
        [
            // —— 0.17.0
            .init("dev-selection", "0.17.0", 2, L("选中 JSON、时间戳、Base64，小条第一个就是格式化或解码"), try: .setting(.tools, focus: ToolPlugin.json.rawValue), marks: [NewMark(ToolPlugin.json.rawValue, .tools)], usage: .devtool),
            .init("kill-port", "0.17.0", 1, L("面板里打「端口 3000」，回车关掉占着端口的程序"), try: .panel(L("端口 3000")), marks: [NewMark(ToolPlugin.kill.rawValue, .tools)]),
            .init("finder-image", "0.17.0", 2, L("访达里选中图片，按住右键压缩、转格式、改尺寸"), try: .setting(.tools, focus: ToolPlugin.image.rawValue),
                  trigger: .finderImage, triggerPlugin: .image, marks: [NewMark(ToolPlugin.image.rawValue, .tools)], usage: .imageTool),
            // —— 0.18.0
            .init("snippet-abbr", "0.18.0", 1, L("片段可以设缩写，打出缩写自动换成内容"), try: .setting(.notes, focus: nil), usage: .snippet),
            // —— 0.19.0
            .init("cloud-save", "0.19.0", 2, L("笔记和片段可以存到云盘，换电脑一点就恢复"), try: .setting(.notes, focus: nil), usage: .cloud),
            // —— 0.20.0
            .init("sentences", "0.20.0", 3, L("面板里打一句话就出答案：100 美元、到元旦几天"), try: .panel(L("100 美元")), usage: .fx),
            .init("tools-window", "0.20.0", 2, L("小工具窗口里有汇率、房贷、个税、节假日"), try: .setting(.tools, focus: nil), usage: .toolsWindow),
            // —— 0.21.0
            .init("notes-markdown", "0.21.0", 3, L("笔记能直接写 Markdown，新建后马上能写"), try: .panel(L("新建笔记")), usage: .note),
            // —— 0.22.0
            .init("screenshot", "0.22.0", 3, L("Zapthen 截图直接放进剪贴板，快捷键可以自己设"), try: .setting(.clipboard, focus: nil),
                  trigger: .screenshotKey, marks: [], usage: .screenshot),
            .init("ocr", "0.22.0", 3, L("截图、复制的图、访达里的图都能识别出文字"), try: .setting(.tools, focus: ToolPlugin.ocr.rawValue),
                  trigger: .clipboardImage, triggerPlugin: .ocr, marks: [NewMark(ToolPlugin.ocr.rawValue, .tools)], usage: .ocr),
            // —— 0.23.0
            .init("tools-recent", "0.23.0", 1, L("面板里列出最近算过的结果，⌘D 存成常用"), try: .panel("")),
            .init("timer-random-count", "0.23.0", 2, L("计时器、抽签、字数统计，菜单栏和面板都能用"), try: .setting(.tools, focus: ToolPlugin.timer.rawValue),
                  marks: [NewMark(ToolPlugin.timer.rawValue, .tools), NewMark(ToolPlugin.random.rawValue, .tools), NewMark(ToolPlugin.wordcount.rawValue, .tools)], usage: .timer),
            // —— 0.24.0
            .init("finder-pdf", "0.24.0", 3, L("访达里选中 PDF，按住右键合并、拆分、压缩"), try: .setting(.tools, focus: ToolPlugin.pdf.rawValue),
                  trigger: .finderPDF, triggerPlugin: .pdf, marks: [NewMark(ToolPlugin.pdf.rawValue, .tools), NewMark(ToolPlugin.cutout.rawValue, .tools), NewMark(ToolPlugin.rename.rawValue, .tools)], usage: .pdf),
            .init("keep-awake", "0.24.0", 2, L("菜单栏里一个开关，让 Mac 不睡着"), try: .setting(.tools, focus: ToolPlugin.keepAwake.rawValue),
                  marks: [NewMark(ToolPlugin.keepAwake.rawValue, .tools)], usage: .keepAwake),
            .init("web-shortcut", "0.24.0", 2, L("面板里打「bd 北京天气」，直接在浏览器里搜"), try: .panel(L("bd 北京天气")),
                  marks: [NewMark(ToolPlugin.webShortcut.rawValue, .tools)], usage: .webShortcut),
            .init("dev-panel", "0.24.0", 1, L("面板里打 uuid、md5、base64，回车复制结果"), try: .panel("uuid"), usage: .devtool),
            // —— 0.26.0
            .init("pinned-grid", "0.26.0", 2, L("搜索框下的大图标，一键打开常用 App 和网址"), try: .setting(.panel, focus: SettingsFocus.pinnedGroup)),
            // —— 0.27.0
            .init("new-look", "0.27.0", 1, L("面板和小条换成系统毛玻璃，设置更清爽")),
            // —— 0.28.0
            .init("shortcuts", "0.28.0", 3, L("截图等每个功能都能自己设快捷键，撞了会提醒"), try: .setting(.shortcuts, focus: SettingsFocus.shortcutsOverview),
                  marks: [NewMark(SettingsFocus.shortcutsOverview, .shortcuts)], usage: .shortcutEdit),
            .init("tool-categories", "0.28.0", 2, L("小工具按类分好，打两个字就能搜到"), try: .setting(.tools, focus: nil)),
            // —— 0.29.0
            .init("whats-new", "0.29.0", 2, L("新功能会在用得上时提醒你，「通用」里可以关"), try: .setting(.general, focus: SettingsFocus.whatsNewTips),
                  marks: [NewMark(SettingsFocus.whatsNewTips, .general), NewMark(SettingsFocus.releaseNotes, .general)]),
            // —— 0.30.0
            .init("pinned-features", "0.30.0", 3, L("笔记、剪贴板、小工具也能放进常驻快捷方式"), try: .setting(.panel, focus: SettingsFocus.pinnedGroup),
                  marks: [NewMark(SettingsFocus.pinnedGroup, .panel)]),
            .init("pin-from-panel", "0.30.0", 3, L("面板上方的图标点一下就能固定"), try: .panel("")),
            // —— 0.31.0
            .init("health-reminders", "0.31.0", 3, L("喝水、久坐提醒，只在该提醒时来一条通知"), try: .setting(.health, focus: ToolPlugin.health.rawValue),
                  marks: [NewMark(ToolPlugin.health.rawValue, .tools)], usage: .health),
            .init("later-reminder", "0.31.0", 3, L("打「30 分钟后提醒我…」，到点就提醒你"), try: .panel(L("30 分钟后提醒我关火")), usage: .laterReminder),
            // —— 0.32.0
            .init("clip-send", "0.32.0", 3, L("复制的东西点一下就能发给别人"), try: .clipRow, usage: .clipSend),
            .init("clip-multi-drag", "0.32.0", 2, L("粘贴列表可以多选、直接拖出"), try: .clipList, usage: .clipMulti),
            // —— 0.33.0
            .init("shelf-temp", "0.33.0", 3, L("不知道放哪的文件先扔进文件架"), try: .shelf, marks: [NewMark(SettingsFocus.shelfGroup, .shelf)], usage: .shelfTemp),
            .init("shelf-favorite", "0.33.0", 3, L("名片、公司介绍放进常用，打名字就能发"), try: .panel(L("文件架")), usage: .shelfFavorite),
            // —— 0.35.0
            .init("auto-pause", "0.35.0", 3, L("开会、投屏、全屏看视频时，健康提醒自动安静"), try: .setting(.health, focus: ToolPlugin.health.rawValue)),
            // —— 0.37.0
            .init("eye-glow", "0.37.0", 3, L("盯屏久了屏幕边上亮一圈"), try: .glowPreview, marks: [NewMark(ToolPlugin.health.rawValue, .tools)], usage: .health),
            .init("today-line", "0.37.0", 3, L("下一场会和倒数日一眼看到"), try: .panel(""), marks: [NewMark(ToolPlugin.countdown.rawValue, .tools), NewMark(ToolPlugin.nextMeeting.rawValue, .tools)]),
            .init("offwork-holiday", "0.37.0", 2, L("周五和调休的下班提醒都对"), try: .setting(.health, focus: ToolPlugin.health.rawValue)),
            // —— 0.38.0
            .init("quotes-panel", "0.38.0", 3, L("面板里打代码直接看价格"), try: .panel("btc"),
                  marks: [NewMark(ToolPlugin.quotes.rawValue, .quotes)], usage: .quotes),
            .init("quotes-watchlist", "0.38.0", 3, L("关注的价格在菜单里瞄一眼，到价来通知"), try: .setting(.quotes, focus: nil)),
            // —— 0.39.0
            .init("web-panel", "0.39.0", 3, L("常用网站固定在面板上，点开就刷，登录一直在"), try: .setting(.web, focus: nil),
                  marks: [NewMark(ToolPlugin.web.rawValue, .web)]),
            // —— 0.40.0
            .init("system-switches", "0.40.0", 3, L("一个键切耳机、静音麦克风、藏桌面"), try: .panel(L("耳机")),
                  marks: [NewMark(ToolPlugin.systemSwitch.rawValue, .tools)], usage: .systemSwitch),
            .init("system-readouts", "0.40.0", 2, L("网速、时间进度一瞥就有"), try: .setting(.tools, focus: ToolPlugin.systemReadout.rawValue),
                  marks: [NewMark(ToolPlugin.systemReadout.rawValue, .tools), NewMark(ToolPlugin.timeProgress.rawValue, .tools)]),
            // —— 0.41.0
            .init("text-transform", "0.41.0", 3, L("选中一段话转繁体或拼音"), try: .panel(TextToolsModule.tryQuery(.chineseConvert) ?? ""),
                  marks: [NewMark(ToolPlugin.chineseConvert.rawValue, .tools), NewMark(ToolPlugin.pinyin.rawValue, .tools), NewMark(ToolPlugin.password.rawValue, .tools)]),
            .init("color-pick", "0.41.0", 3, L("按一个键取屏幕上的颜色"), try: .setting(.tools, focus: ToolPlugin.colorPick.rawValue),
                  marks: [NewMark(ToolPlugin.colorPick.rawValue, .tools)]),
            .init("pin-screen", "0.41.0", 3, L("刚复制的东西钉在屏幕角落"), try: .clipList,
                  marks: [NewMark(ToolPlugin.pinScreen.rawValue, .tools)]),
            // —— 0.42.0
            .init("daily-spark", "0.42.0", 2, L("打开面板顺便记一个单词"), try: .panel(""), marks: [NewMark(ToolPlugin.spark.rawValue, .tools)]),
            // —— 0.43.0
            .init("overlay-outside-dismiss", "0.43.0", 3, L("点一下小窗外面，它就收起"), try: .none),
            .init("web-entry", "0.43.0", 2, L("网站面板有了总入口"), try: .panel(L("网站")), marks: [NewMark(ToolPlugin.web.rawValue, .web)]),
            .init("tool-settings-detail", "0.43.0", 2, L("每个小工具都能就地改设置"), try: .setting(.tools, focus: nil)),
            // —— 0.44.0
            .init("net-tools", "0.44.0", 3, L("查自己的出口 IP 和一个域名的底细"), try: .panel("ip"), marks: [NewMark(ToolPlugin.network.rawValue, .tools)]),
            .init("net-watch", "0.44.0", 2, L("自己的域名和证书快到期时提醒"), try: .setting(.tools, focus: ToolPlugin.network.rawValue)),
            .init("file-search", "0.44.0", 3, L("搜索框直接找到本地文件"), try: .panel(L("报告")), marks: [NewMark(SettingsFocus.searchSources, .panel)]),
            // —— 0.56.0
            .init("settings-tabs", "0.56.0", 2, L("设置里多了菜单栏、行情、网站面板三页"), try: .setting(.menubar, focus: nil)),
            // —— 0.55.0
            .init("menubar-tidy", "0.55.0", 3, L("菜单栏图标太多时，一键收起不常用的"), try: .setting(.menubar, focus: nil), marks: [NewMark(ToolPlugin.menuBarTidy.rawValue, .menubar)]),
            // —— 0.53.0
            .init("health-stage", "0.54.0", 3, L("健康提醒改到屏幕上方"), try: .setting(.health, focus: nil), usage: .health),
            .init("packs-salary", "0.53.0", 3, L("打「赚了多少」看今天赚了多少钱"), try: .panel(L("赚了多少")), marks: [NewMark(ToolPlugin.packs.rawValue, .tools)]),
            // —— 0.71.0
            .init("fallback-search", "0.71.0", 3, L("搜不到时去哪搜，自己排：百度、淘宝、B 站都能加"), try: .setting(.panel, focus: SettingsFocus.fallbackGroup), marks: [NewMark(SettingsFocus.fallbackGroup, .panel)]),
            .init("menu-list", "0.71.0", 3, L("菜单栏下拉里放什么、怎么排，自己定"), try: .setting(.menubar, focus: SettingsFocus.menuGroup), marks: [NewMark(SettingsFocus.menuGroup, .menubar)]),
            .init("clip-tags", "0.71.0", 3, L("给剪贴板记录加标签分组，加了就一直留着"), try: .setting(.clipboard, focus: SettingsFocus.clipTags), marks: [NewMark(SettingsFocus.clipTags, .clipboard)]),
            // 场景提示（不进「这次更新」）：不在输入框里按住右键叫出面板时，告诉用户输入框里怎么直接贴；之后另一天再建议固定「剪贴板」
            .init("tip-paste-in-field", "0.32.0", 1, L("在输入框里按住右键可以直接贴"), try: .none, trigger: .clipNoInput, usage: .clipList, tipOnly: true),
            .init("tip-pin-clip", "0.32.0", 1, L("把「剪贴板」固定到常驻快捷方式，发东西更快"), try: .pinClip, trigger: .clipNoInput, usage: .clipSend, tipOnly: true),
        ]
    }

    /// 「建议固定剪贴板」那条场景提示的 id（已固定时跳过）
    public static let pinClipTipID = "tip-pin-clip"

    /// 清单里登记过「新」标记的设置行 id（设置页只给这些行挂标记视图，其余行不多画任何东西）
    public static let markedIDs: Set<String> = Set(all.filter { !$0.tipOnly }.flatMap { $0.marks.map(\.id) })

    /// 上次看过的版本之后、当前版本之内的全部条目：先按重要度、再按版本新旧，取前 limit 条
    public static func pending(after seen: String, upTo current: String, limit: Int = 5, entries: [FeatureEntry]? = nil) -> [FeatureEntry] {
        let list = (entries ?? all).filter { !$0.tipOnly && AppVersion.less(seen, $0.version) && !AppVersion.less(current, $0.version) }
        return Array(list.sorted {
            if $0.importance != $1.importance { return $0.importance > $1.importance }
            return AppVersion.less($1.version, $0.version)
        }.prefix(limit))
    }

    /// 同上，不截断
    public static func pendingCount(after seen: String, upTo current: String) -> Int {
        all.filter { !$0.tipOnly && AppVersion.less(seen, $0.version) && !AppVersion.less(current, $0.version) }.count
    }

    public static func entry(_ id: String) -> FeatureEntry? { all.first { $0.id == id } }
}

/// 新装第一周「试试」轮换里的一条（核心能力，不是版本功能）
public struct TryTip: Identifiable, Sendable {
    public let id: String
    public let text: String
    public let tryAction: FeatureTry
    public let usage: UsageKey

    /// 按「没用过」轮换的顺序：算式、汇率、记成笔记、访达文件、截图
    public static var all: [TryTip] {
        [
            TryTip(id: "try-calc", text: L("打一个算式，比如 12*3+4，直接出结果"), tryAction: .panel("12*3+4"), usage: .calc),
            TryTip(id: "try-fx", text: L("打「100 美元」，直接换成人民币"), tryAction: .panel(L("100 美元")), usage: .fx),
            TryTip(id: "try-note", text: L("面板里打一句话，按 ⌘回车就记成笔记"), tryAction: .panel(L("买牛奶")), usage: .note),
            TryTip(id: "try-finder", text: L("访达里选中文件，按住右键，看看能做什么"), tryAction: .setting(.tools, focus: nil), usage: .finderFile),
            TryTip(id: "try-shot", text: L("框选屏幕上的一块，图直接进剪贴板"), tryAction: .setting(.clipboard, focus: nil), usage: .screenshot),
        ]
    }
}
