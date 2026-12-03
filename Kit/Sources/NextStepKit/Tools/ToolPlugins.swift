import Foundation
import Combine

// 0.20.0 追加：小工具是用户自己挑的「插件」，默认全部不加载。没加载的工具在面板里不以任何形式出现：
// 一句话不解析、结果行不出、「打开 X」入口不出、小条上不识别、不联网。核心（面板里的普通算式、自由计算）常驻，不在范围内。
// 加载入口：设置 → 扩展 →「小工具」一节，首次启动的开始卡里有一步可跳过的「挑几个常用的小工具」。

public enum ToolPlugin: String, CaseIterable, Sendable {
    // 日常小工具（面板一句话 + 「小工具」窗口）
    case fx, date, mortgage, tax, holiday, unit, timezone, percent, rmb, timestamp
    // 0.23.0：随机数与抽签、字数统计（面板一句话 + 窗口），计时器（菜单栏常驻）
    case random, wordcount, timer
    // 开发者小工具（卡 17）：选中文字时小条 / 面板里的处理动作与面板命令
    case json, encoding, hash, uuid, textCase, radix, qr, kill, image
    // 0.22.0：文字识别（截图后的小条 / 剪贴板里的图 / 访达选中的图）
    case ocr
    // 0.24.0：访达里选中文件就能用的工具（PDF 合并拆分压缩、图片与 PDF 互转、抠图、批量重命名）
    case pdf, pdfImage, cutout, rename
    // 0.24.0：常驻类（防休眠开关、网页快开）
    case keepAwake, webShortcut
    // 0.31.0：健康提醒（喝水、久坐）
    case health
    // 0.37.0：倒数日、下一场会（日期时间类）
    case countdown, nextMeeting
    // 0.38.0：行情（股票与数字货币涨跌：面板口令、自选、菜单价格、到价提醒）
    case quotes
    // 0.39.0：网站面板（常刷的网站做成手机宽小窗）
    case web
    // 0.40.0：系统包（系统开关、系统读数）、时间进度与今天的日子
    case systemSwitch, systemReadout, timeProgress
    // 0.41.0：文本（繁简、拼音、密码）与图片（取色、钉在屏幕上）小工具
    case chineseConvert, pinyin, password, colorPick, pinScreen
    // 0.42.0：每日一点（面板搜索框占位符里的一个单词 / 一句诗；一个插件下挂多个内容源）
    case spark
    // 0.44.0：网络小工具（我的 IP、查 IP、域名信息、DNS 对照、证书、ping / 端口 / http、子网、关注的域名）
    case network
    // 0.53.0：在线工具包（趣味与在线小工具）——一个总插件，下面的每个包有自己的开关；默认加载
    case packs
    // 0.55.0：菜单栏收纳（一条细线，线左边的图标一键收起）
    case menuBarTidy

    /// 对应「小工具」窗口里的哪个工具（开发者类没有）
    public var tool: ToolID? { ToolID(rawValue: rawValue) }
    public var isDaily: Bool { tool != nil }
    public static var daily: [ToolPlugin] { allCases.filter(\.isDaily) }
    /// 图片类：访达图片处理、二维码、文字识别
    public static let imageGroup: [ToolPlugin] = [.image, .qr, .ocr]
    /// 0.23.0：计时器（菜单栏常驻，没有「小工具」窗口里的表单）
    public static let timerGroup: [ToolPlugin] = [.timer]
    /// 0.24.0：并进「开发者工具」窗口 / 面板前缀命令的七种处理
    public static let developerOps: Set<ToolPlugin> = [.json, .encoding, .hash, .uuid, .textCase, .radix, .qr]
    /// 0.24.0：访达里选中文件就能用的
    public static let fileGroup: [ToolPlugin] = [.pdf, .pdfImage, .cutout, .rename]
    /// 0.24.0：常驻类
    public static let residentGroup: [ToolPlugin] = [.keepAwake, .webShortcut, .web, .menuBarTidy]
    /// 0.31.0：健康提醒
    public static let healthGroup: [ToolPlugin] = [.health]
    /// 0.37.0：倒数日、下一场会
    public static let scheduleGroup: [ToolPlugin] = [.countdown, .nextMeeting]
    /// 0.38.0：行情
    public static let quotesGroup: [ToolPlugin] = [.quotes]
    /// 0.40.0：系统开关、系统读数；时间进度（日期时间类）
    public static let systemGroup: [ToolPlugin] = [.systemSwitch, .systemReadout, .timeProgress]
    public static var developer: [ToolPlugin] { allCases.filter { !$0.isDaily && !scheduleGroup.contains($0) && !imageGroup.contains($0) && !timerGroup.contains($0) && !fileGroup.contains($0) && !residentGroup.contains($0) && !healthGroup.contains($0) && !quotesGroup.contains($0) && !textGroup.contains($0) && !screenGroup.contains($0) && !systemGroup.contains($0) && !sparkGroup.contains($0) && !networkGroup.contains($0) && !packsGroup.contains($0) } }
    /// 0.41.0：文本（繁简、拼音、密码）
    public static let textGroup: [ToolPlugin] = [.chineseConvert, .pinyin, .password]
    /// 0.41.0：图片类里新来的两个（取色、钉在屏幕上）
    public static let screenGroup: [ToolPlugin] = [.colorPick, .pinScreen]
    /// 0.42.0：每日一点（日期时间类）
    public static let sparkGroup: [ToolPlugin] = [.spark]
    /// 0.44.0：网络小工具
    public static let networkGroup: [ToolPlugin] = [.network]
    /// 0.53.0：在线工具包
    public static let packsGroup: [ToolPlugin] = [.packs]

    public var title: String {
        if let t = tool { return t.title }
        switch self {
        case .json: return L("JSON 格式化与压缩")
        case .encoding: return L("编码与解码")
        case .hash: return L("哈希 MD5 / SHA-256")
        case .uuid: return L("生成 UUID")
        case .textCase: return L("大小写转换")
        case .radix: return L("进制转换")
        case .qr: return L("二维码")
        case .kill: return L("关掉卡住的程序")
        case .ocr: return L("文字识别")
        case .timer: return L("计时器与倒计时")
        case .pdf: return L("PDF 合并、拆分、压缩")
        case .pdfImage: return L("图片转 PDF、PDF 转图片")
        case .cutout: return L("抠图（去背景）")
        case .rename: return L("批量重命名")
        case .keepAwake: return L("防休眠")
        case .menuBarTidy: return L("收纳菜单栏图标")
        case .webShortcut: return L("网页快开")
        case .health: return L("健康提醒")
        case .countdown: return L("倒数日")
        case .nextMeeting: return L("下一场会")
        case .quotes: return L("行情")
        case .web: return L("网站面板")
        case .systemSwitch: return L("系统开关")
        case .systemReadout: return L("系统读数")
        case .timeProgress: return L("时间进度与今天的日子")
        case .chineseConvert: return L("繁简转换")
        case .pinyin: return L("汉字转拼音")
        case .password: return L("密码生成")
        case .colorPick: return L("屏幕取色")
        case .pinScreen: return L("钉在屏幕上")
        case .spark: return L("每日一点")
        case .network: return L("网络小工具")
        case .packs: return L("趣味与在线小工具")
        default: return L("访达图片处理")
        }
    }

    /// 一句话说它能做什么（设置里每行的说明）
    public var summary: String {
        switch self {
        case .fx: return L("打「100 美元」直接换成人民币，汇率每天自动更新。")
        case .date: return L("算两个日期相隔几天、到某天还有几天、几天后是哪天，可只算工作日。")
        case .mortgage: return L("商贷、公积金、组合贷的月供、总利息和逐月明细。")
        case .tax: return L("月薪税后到手、年终奖怎么发更省，含五险一金与专项扣除。")
        case .holiday: return L("查放假和调休安排、某天的农历、农历日期对应哪天。")
        case .unit: return L("长度、重量、温度、面积、体积、速度，含斤、尺、亩这些中式单位。")
        case .timezone: return L("「纽约现在几点」「下午 3 点北京是旧金山几点」。")
        case .percent: return L("几折、百分之几、涨跌幅，一句话出结果。")
        case .rmb: return L("把金额写成「壹万贰仟…」的财务大写。")
        case .timestamp: return L("时间戳和日期时间互转；选中时间戳时小条上也会出现转换。")
        case .random: return L("随机数、抛硬币、骰子、抽签：打「抽签 火锅 烧烤 日料」直接出结果。")
        case .wordcount: return L("统计中文字数、英文词数、字符数、行数和段落数；选中文字或在面板里粘贴都行。")
        case .timer: return L("倒计时、计时器、秒表、番茄钟：开始后在菜单栏显示剩余时间，到点弹一条无声的通知。")
        case .pdf: return L("在访达里选中 PDF，按住右键合并成一个、拆成单页或压缩变小，结果存在原文件旁边。")
        case .pdfImage: return L("在访达里选中图片转成一个 PDF，或选中 PDF 把每一页存成图片。")
        case .cutout: return L("在访达里选中图片，一键去掉背景，存成透明底的 PNG；在本机完成，不上传。")
        case .rename: return L("在访达里选中多个文件，加序号、替换文字、加前后缀；改之前先预览，改完可以撤销。")
        case .menuBarTidy: return L("菜单栏多一条细线，线左边的图标一键收起，要用时再放出来。")
        case .keepAwake: return L("菜单栏上一个开关，Mac 不会因为没人动而睡着或熄屏，可选时长，到点自动关。")
        case .webShortcut: return L("打「关键词 空格 查询词」直接在浏览器里搜，比如「bd 北京天气」；内置几个常用站点，也可以自己加。")
        case .health: return L("喝水、久坐、护眼、下班提醒：只在该提醒的时候来一条通知或亮一圈柔光，点「喝了」就记一杯。默认不出声。")
        case .countdown: return L("记下重要的日子，首页一眼看到离放假、春节还有几天；到那天当天来一条安静的通知。")
        case .nextMeeting: return L("读取日历，菜单栏和首页一眼看到下一场会几点，带会议链接的一点就能入会；开会时健康提醒自动安静。")
        case .quotes: return L("打「btc」「茅台」「aapl」直接看价格；关注的放进自选，菜单里瞄一眼，到价来一条通知。")
        case .web: return L("常用网站固定在面板上，点开是一个手机宽的小窗，登录一次一直在，Esc 收起。")
        case .systemSwitch: return L("一个键切耳机、静音麦克风、藏桌面、切深色；也能锁屏、连蓝牙耳机、测网速。每一项都可以单独关掉。")
        case .systemReadout: return L("网速、处理器、内存和世界时钟一瞥就有；可以放进菜单栏下拉，或选一个放到菜单栏上。")
        case .timeProgress: return L("「今年已过 83%」「今天立冬」一眼看到，放在面板首页那一行里；人生进度要自己填出生年。")
        case .chineseConvert: return L("选中一段话转成繁体或简体；面板里打「繁 你好」也行。在本机完成，只转字形。")
        case .pinyin: return L("选中汉字转成拼音：带声调、不带声调、首字母；面板里打「拼音 你好」。多音字可能不准。")
        case .password: return L("面板里打「密码 16」直接出一个随机密码，回车复制；不会留在剪贴板历史里。")
        case .colorPick: return L("按一个键，在屏幕上点一下，就拿到那个点的颜色，复制成 HEX、RGB、HSL 等格式；不需要屏幕录制权限。")
        case .pinScreen: return L("把刚复制的文字或图片钉在屏幕角落，对照着看；可以拖动，Esc 或点 × 关掉，重启后不会留下。")
        case .spark: return L("每次打开面板，搜索框里顺便有一个单词或一句诗；打字就让开。打「单词」「诗词」看整张卡。")
        case .network: return L("打「ip」看出口在哪、走没走代理；打「域名 example.com」看注册商和到期日，还能对比解析、看证书、ping、测端口；关注的域名快到期时提醒你。")
        case .packs: return L("打「赚了多少」这类口令，直接看到今天赚了多少钱。新的趣味小工具会自动出现在这里，不用更新 App，每个都可以单独开关。")
        case .json: return L("选中 JSON 时，小条上出现格式化和压缩。")
        case .encoding: return L("选中 Base64、网址编码或 JWT 时出现解码，也能把文字编码。")
        case .hash: return L("把选中的文字算成 MD5 或 SHA-256。")
        case .uuid: return L("一键生成 UUID。")
        case .textCase: return L("把选中的文字转成全大写或全小写。")
        case .radix: return L("十进制、十六进制、二进制、八进制互转。")
        case .qr: return L("选中的文字或网址生成二维码；剪贴板图片里的二维码也能识别。")
        case .kill: return L("面板里打「关闭 微信」「端口 3000」，确认后结束它。")
        case .image: return L("在访达里选中图片后，按住右键压缩、转格式、改尺寸。")
        case .ocr: return L("把截图、剪贴板里的图、访达里选中的图变成文字，中英文、简繁体，在本机完成。")
        }
    }

    /// 0.26.0：设置「小工具」页每行下面一行的用法句（访达里选文件类的写清怎么叫出来）；nil = 不需要
    public var usageLine: String? {
        switch self {
        case .image: return L("在访达里选中图片，按住右键")
        case .ocr: return L("在访达里选中图片，按住右键；也可以对截图或复制的图用")
        case .pdf: return L("在访达里选中 PDF，按住右键")
        case .pdfImage: return L("在访达里选中图片或 PDF，按住右键")
        case .cutout: return L("在访达里选中图片，按住右键")
        case .rename: return L("在访达里选中多个文件，按住右键")
        default: return nil
        }
    }

    public var symbol: String {
        if let t = tool { return t.symbol }
        switch self {
        case .json: return "curlybraces"
        case .encoding: return "lock.open"
        case .hash: return "number"
        case .uuid: return "dice"
        case .textCase: return "textformat"
        case .radix: return "number.square"
        case .qr: return "qrcode"
        case .kill: return "xmark.octagon"
        case .ocr: return "text.viewfinder"
        case .timer: return "timer"
        case .pdf: return "doc.on.doc"
        case .pdfImage: return "doc.richtext"
        case .cutout: return "person.crop.rectangle"
        case .rename: return "pencil.and.list.clipboard"
        case .keepAwake: return "cup.and.saucer"
        case .menuBarTidy: return "menubar.rectangle"
        case .webShortcut: return "safari"
        case .health: return "drop"
        case .countdown: return "calendar.badge.clock"
        case .nextMeeting: return "video"
        case .quotes: return "chart.line.uptrend.xyaxis"
        case .web: return "globe"
        case .systemSwitch: return "switch.2"
        case .systemReadout: return "gauge.with.dots.needle.33percent"
        case .timeProgress: return "hourglass"
        case .chineseConvert: return "character.textbox"
        case .pinyin: return "textformat.characters"
        case .password: return "key"
        case .colorPick: return "eyedropper"
        case .pinScreen: return "pin"
        case .spark: return "sparkles"
        case .network: return "network"
        case .packs: return "sparkles.rectangle.stack"
        default: return "photo.on.rectangle"
        }
    }

    /// 设置搜索用的别名（匹配数据）
    public var aliases: [String] {
        if let t = tool { return t.aliases }
        switch self {
        case .json: return ["json", "格式化", "压缩", "format json"]
        case .encoding: return ["base64", "url 编码", "解码", "编码", "jwt", "decode", "encode"]
        case .hash: return ["md5", "sha256", "sha-256", "哈希", "hash"]
        case .uuid: return ["uuid", "guid"]
        case .textCase: return ["大写", "小写", "大小写", "uppercase", "lowercase"]
        case .radix: return ["进制", "十六进制", "二进制", "hex", "binary"]
        case .qr: return ["二维码", "qr", "qrcode"]
        case .kill: return ["关闭", "退出", "强制退出", "端口", "kill", "quit", "port"]
        case .ocr: return ["识别文字", "文字识别", "提取文字", "图片转文字", "图转文", "ocr", "recognize text", "extract text"]
        case .timer: return ["计时器", "倒计时", "计时", "秒表", "番茄钟", "番茄工作法", "定时提醒", "timer", "countdown", "stopwatch", "pomodoro"]
        case .pdf: return ["pdf", "pdf合并", "合并pdf", "pdf拆分", "拆分pdf", "pdf压缩", "压缩pdf", "合并", "拆分", "merge pdf", "split pdf", "compress pdf"]
        case .pdfImage: return ["图片转pdf", "pdf转图片", "jpg转pdf", "pdf转jpg", "图片转 pdf", "pdf 转图片", "image to pdf", "pdf to image", "pdf to jpg"]
        case .cutout: return ["抠图", "去背景", "去除背景", "透明背景", "透明图", "remove background", "cutout", "background remover"]
        case .rename: return ["批量重命名", "批量改名", "重命名", "改文件名", "加序号", "rename", "batch rename"]
        case .menuBarTidy: return ["收纳菜单栏", "菜单栏", "菜单栏图标", "隐藏图标", "收起图标", "刘海", "menu bar", "hide icons", "menubar"]
        case .keepAwake: return ["防休眠", "不休眠", "保持唤醒", "咖啡", "熄屏", "keep awake", "caffeinate", "coffee", "prevent sleep"]
        case .health: return ["健康提醒", "喝水", "喝水提醒", "久坐", "久坐提醒", "休息提醒", "站起来", "健康", "护眼", "护眼提醒", "柔光", "遮罩", "休息", "下班", "下班提醒", "午休", "午休提醒", "健康统计",
                              "water", "water reminder", "sit", "sedentary", "stand up", "break reminder", "health", "eye care", "eye break", "20-20-20", "glow", "off work", "lunch break", "rest"]
        case .countdown: return ["倒数日", "倒数", "纪念日", "还有几天", "放假", "春节", "离放假", "countdown", "days until", "holiday countdown"]
        case .nextMeeting: return ["下一场会", "下一个会", "会议", "日历", "入会", "会前提醒", "日历有会时安静", "next meeting", "calendar", "join meeting", "meeting"]
        case .quotes: return ["行情", "股票", "股价", "涨跌", "自选", "到价提醒", "比特币", "数字货币", "币价", "stock", "stocks", "quote", "quotes", "price", "crypto", "bitcoin", "watchlist", "price alert"]
        case .web: return ["网站面板", "网站", "小窗", "浏览器", "信息流", "刷网页", "登录数据", "拦截广告", "拦截跟踪", "web panel", "website", "websites", "browser", "mini browser", "feed", "block trackers", "login data"]
        // 面板口令（耳机、静音、深色、网速、节气…）本身会出结果行，这里不重复收录，免得设置搜索的命中排在口令结果前面
        case .systemSwitch: return ["系统开关", "一键开关", "开关", "快捷开关", "system switches", "switches", "toggles"]
        case .systemReadout: return ["系统读数", "读数", "菜单栏显示", "system readouts", "readouts"]
        case .timeProgress: return ["时间进度", "进度条", "今天的日子", "time progress", "progress bar"]
        case .spark: return ["每日一点", "每日一词", "背单词", "占位符", "我会了", "vocabulary"]
        case .network: return ["ip", "我的ip", "出口ip", "公网ip", "域名", "whois", "dns", "解析", "证书", "ping", "端口", "http", "子网", "cidr", "到期提醒", "域名到期", "网络", "代理", "my ip", "domain", "certificate", "ssl", "port", "subnet", "network", "domain expiry"]
        case .packs: return ["趣味", "在线小工具", "小工具包", "赚了多少", "时薪", "上班赚钱", "牛马", "fun tools", "online tools", "salary", "earned today"]
        case .webShortcut: return ["网页快开", "快速搜索", "自定义搜索", "搜索引擎", "关键词搜索", "web shortcut", "web shortcuts", "custom search"]
        case .chineseConvert: return ["繁简转换", "繁体", "簡體", "简体", "转繁体", "转简体", "简繁", "traditional chinese", "simplified chinese", "convert chinese", "chinese convert"]
        case .pinyin: return ["拼音", "汉字转拼音", "转拼音", "拼音首字母", "声调", "pinyin", "pinyin initials", "chinese to pinyin"]
        case .password: return ["密码", "生成密码", "随机密码", "密码生成器", "password", "password generator", "random password"]
        case .colorPick: return ["取色", "取色器", "屏幕取色", "颜色", "色值", "hex", "rgb", "color picker", "eyedropper", "pick color"]
        case .pinScreen: return ["钉住", "钉在屏幕上", "悬浮", "贴图", "置顶", "pin", "pin to screen", "float", "always on top"]
        default: return ["图片", "压缩图片", "转格式", "改尺寸", "image", "compress"]
        }
    }
}

extension DevToolKind {
    /// 这个处理动作属于哪个小工具插件
    public var plugin: ToolPlugin {
        switch self {
        case .jsonFormat, .jsonMinify: .json
        case .tsToDate, .dateToTs: .timestamp
        case .base64Decode, .urlDecode, .jwtDecode, .urlEncode, .base64Encode: .encoding
        case .md5, .sha256: .hash
        case .uuid: .uuid
        case .upper, .lower: .textCase
        case .radix: .radix
        case .qrCode: .qr
        case .wordCount: .wordcount
        }
    }
}

/// 哪些小工具已加载。存在 UserDefaults 的 `toolPlugins`（id 数组），默认空。跑单元测试时（XCTest 注入的环境变量）默认全开，
/// 免得老测试被新开关挡住；要测开关本身的测试用自己的 suite，并把 `testOverride` 置 nil。
extension ToolPlugin {
    /// 在设置侧栏有自己一页的工具（其余都在「小工具」页里）。标准见 docs/research/2026-11-07-设置分页重排-哪些功能值得一页.md
    public var ownSettingsPage: SettingsRootView.Page? {
        switch self {
        case .health: return .health
        case .menuBarTidy: return .menubar
        case .quotes: return .quotes
        case .web: return .web
        default: return nil
        }
    }
}

public struct ToolPluginStore {
    public static let key = "toolPlugins"
    /// 0.53.0：「趣味与在线小工具」默认加载，所以存的是「被关掉了」
    public static let packsOffKey = "toolPluginPacksOff"
    nonisolated(unsafe) public static var testOverride: Set<ToolPlugin>? = {
        (ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || NSClassFromString("XCTestCase") != nil) ? Set(ToolPlugin.allCases) : nil
    }()
    private let defaults: UserDefaults
    private let isStandard: Bool
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults; self.isStandard = defaults === UserDefaults.standard }

    public var enabled: Set<ToolPlugin> {
        if isStandard, let o = Self.testOverride { return o }
        var set = Set((defaults.stringArray(forKey: Self.key) ?? []).compactMap(ToolPlugin.init(rawValue:)))
        // 0.53.0：在线工具包默认加载（用户在设置里关掉才算关）
        if !defaults.bool(forKey: Self.packsOffKey) { set.insert(.packs) }
        return set
    }
    public func isEnabled(_ p: ToolPlugin) -> Bool { enabled.contains(p) }

    public func set(_ p: ToolPlugin, _ on: Bool) {
        if p == .packs { defaults.set(!on, forKey: Self.packsOffKey); return }
        var cur = Set((defaults.stringArray(forKey: Self.key) ?? []).compactMap(ToolPlugin.init(rawValue:)))
        if on { cur.insert(p) } else { cur.remove(p) }
        defaults.set(cur.map(\.rawValue).sorted(), forKey: Self.key)
    }
}

extension Notification.Name {
    /// 小工具的加载状态变了（设置里切换）：面板、窗口、联网更新据此刷新
    public static let zapthenToolPluginsDidChange = Notification.Name("dev.local.zapthen.toolPluginsDidChange")
}

/// 设置、开始卡、小工具窗口共用的加载状态。toggle 写 defaults、发通知、记遥测。
@MainActor
public final class ToolPluginsModel: ObservableObject {
    public static let shared = ToolPluginsModel()
    @Published public private(set) var enabled: Set<ToolPlugin>
    private let store: ToolPluginStore
    /// 切换后回调（遥测）：App 层挂 `Telemetry`
    public var onToggle: ((ToolPlugin, Bool) -> Void)?

    public init(store: ToolPluginStore = ToolPluginStore()) {
        self.store = store
        self.enabled = store.enabled
    }

    public func isEnabled(_ p: ToolPlugin) -> Bool { enabled.contains(p) }

    public func set(_ p: ToolPlugin, _ on: Bool) {
        guard enabled.contains(p) != on else { return }
        store.set(p, on)
        if on { enabled.insert(p) } else { enabled.remove(p) }
        Telemetry.shared.track(.toolToggle(plugin: p, on: on))
        onToggle?(p, on)
        NotificationCenter.default.post(name: .zapthenToolPluginsDidChange, object: nil)
    }

    public func binding(_ p: ToolPlugin) -> (get: () -> Bool, set: (Bool) -> Void) {
        ({ [weak self] in self?.enabled.contains(p) ?? false }, { [weak self] on in self?.set(p, on) })
    }

    /// 窗口 / 面板读：已加载的日常工具
    public var enabledTools: Set<ToolID> {
        var out = Set(enabled.compactMap(\.tool))
        if !enabled.isDisjoint(with: ToolPlugin.developerOps) { out.insert(.dev) }
        return out
    }
}
