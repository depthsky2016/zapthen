import Foundation

// 0.20.0：小工具引擎的公共类型。纯逻辑，没有任何系统调用（时间、汇率、节假日都从 ToolContext 进来，单测可以随便换）。
// 一个工具 = 字段表单（fields）+ 计算（compute）+ 一句话解析（parse）。三者共用同一份「值」：[字段 id: 字符串]。
// 一句话解析出来的值就是表单的预填值，所以「输入式」和「选择式」是同一条路径。

public enum ToolID: String, CaseIterable, Sendable, Codable {
    case fx, date, mortgage, tax, holiday, unit, timezone, percent, rmb, timestamp, random, wordcount, dev, calc

    public var title: String {
        switch self {
        case .fx: L("汇率换算")
        case .date: L("日期计算")
        case .mortgage: L("房贷计算器")
        case .tax: L("个税计算器")
        case .holiday: L("节假日与农历")
        case .unit: L("单位换算")
        case .timezone: L("时区换算")
        case .percent: L("百分比与折扣")
        case .rmb: L("人民币大写")
        case .timestamp: L("时间戳转换")
        case .random: L("随机数与抽签")
        case .wordcount: L("字数统计")
        case .dev: L("开发者工具")
        case .calc: L("自由计算")
        }
    }

    public var symbol: String {
        switch self {
        case .fx: "dollarsign.arrow.circlepath"
        case .date: "calendar"
        case .mortgage: "house"
        case .tax: "yensign.circle"
        case .holiday: "party.popper"
        case .unit: "ruler"
        case .timezone: "globe"
        case .percent: "percent"
        case .rmb: "textformat.123"
        case .timestamp: "clock.arrow.2.circlepath"
        case .random: "dice"
        case .wordcount: "text.word.spacing"
        case .dev: "hammer"
        case .calc: "equal.square"
        }
    }

    /// 搜索别名（匹配数据，不是界面文案）：中文 / 英文 / 同义词，拼音首字母由 NameMatch 自己处理
    public var aliases: [String] {
        switch self {
        case .fx: ["汇率", "换汇", "外汇", "货币", "美元", "currency", "exchange rate", "fx", "usd"]
        case .date: ["日期", "倒数日", "倒数", "天数", "日子", "date", "countdown", "days"]
        case .mortgage: ["房贷", "按揭", "贷款", "月供", "公积金", "mortgage", "loan"]
        case .tax: ["个税", "税后", "工资", "薪资", "年终奖", "tax", "salary", "income tax"]
        case .holiday: ["节假日", "放假", "假期", "调休", "农历", "阴历", "holiday", "lunar"]
        case .unit: ["单位", "换算", "unit", "convert", "converter"]
        case .timezone: ["时区", "世界时钟", "时差", "timezone", "time zone", "world clock"]
        case .percent: ["百分比", "折扣", "打折", "涨跌幅", "percent", "percentage", "discount"]
        case .rmb: ["大写", "金额大写", "大写金额", "capital", "uppercase"]
        case .timestamp: ["时间戳", "timestamp", "unix"]
        case .random: ["随机数", "随机", "抽签", "抛硬币", "硬币", "骰子", "色子", "摇号", "选一个", "random", "dice", "coin flip", "pick one", "draw lots"]
        case .wordcount: ["字数统计", "字数", "数字数", "词数", "字符数", "行数", "word count", "wc", "character count"]
        case .dev: ["开发者", "开发者工具", "程序员", "编码", "解码", "base64", "md5", "sha256", "哈希", "uuid", "json", "大小写", "驼峰", "下划线", "进制", "二维码", "jwt", "developer", "dev tools", "hash", "encode", "decode", "camelcase", "snake_case", "qr code"]
        case .calc: ["计算器", "计算稿纸", "稿纸", "计算", "calc", "calculator", "scratchpad", "scratch pad"]
        }
    }

    /// 窗口左栏的默认顺序
    public static let defaultOrder: [ToolID] = [.fx, .date, .mortgage, .tax, .holiday, .unit, .timezone, .percent, .rmb, .timestamp, .random, .wordcount, .dev, .calc]
}

public struct ToolChoice: Equatable, Sendable {
    public let value: String
    public let label: String
    public init(_ value: String, _ label: String) { self.value = value; self.label = label }
}

public struct ToolField: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case number, text, date, choice([ToolChoice]), multiline, roll }
    public let id: String
    public let label: String
    public let kind: Kind
    public var suffix: String?
    public var placeholder: String?
    /// 只在别的字段取某些值时显示：[字段 id: 允许的值]
    public var visibleWhen: [String: [String]]?
    public init(_ id: String, _ label: String, _ kind: Kind, suffix: String? = nil, placeholder: String? = nil, visibleWhen: [String: [String]]? = nil) {
        self.id = id; self.label = label; self.kind = kind; self.suffix = suffix; self.placeholder = placeholder; self.visibleWhen = visibleWhen
    }
}

public struct ToolOutput: Equatable, Sendable {
    public struct Line: Equatable, Sendable {
        public let label: String
        public let value: String
        public init(_ label: String, _ value: String) { self.label = label; self.value = value }
    }
    public struct Table: Equatable, Sendable {
        public var header: [String]
        public var rows: [[String]]
        public init(header: [String], rows: [[String]]) { self.header = header; self.rows = rows }

        /// 0.22.0：整表复制成 TSV（制表符分列、换行分行），可以直接贴进表格软件。数字单元格去掉千分位，免得被当成文字
        public var tsv: String {
            func cell(_ c: String) -> String {
                let t = c.replacingOccurrences(of: ",", with: "")
                return t.range(of: #"^[+-]?\d+(\.\d+)?$"#, options: .regularExpression) != nil ? t : c.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
            }
            return ([header] + rows).map { $0.map(cell).joined(separator: "\t") }.joined(separator: "\n")
        }
    }
    /// 0.22.0：结果下面的附加行（汇率多附几个常用币种、单位多附两个常用目标…）
    public struct Alt: Equatable, Sendable {
        public let label: String
        public let answer: String
        public init(_ label: String, _ answer: String) { self.label = label; self.answer = answer }

        /// 0.24.0：附加行显示成「标签 数值」。三种情况不再加标签：① 标签是内部键（assume-…、loan）答案本身就是一句话；
        /// ② 答案里已经带着标签（币种代码「USD」、「省 40 元」）；③ 没有标签。词与数之间用不换行空格，行放不下只会在「 · 」处折行，不会拆开一个数。
        public var display: String {
            let raw: String
            if label.isEmpty || label.hasPrefix("assume-") || label == "loan" || answer.contains(label) { raw = answer } else { raw = label + " " + answer }
            return raw.replacingOccurrences(of: " ", with: "\u{00A0}")
        }
    }
    /// 主答案：面板结果行的标题，⌥回车复制的就是它（带单位）
    public var answer: String
    /// 面板结果行第二行：算式说明
    public var summary: String
    public var lines: [Line] = []
    public var table: Table?
    public var notes: [String] = []
    /// 0.22.0：回车复制的纯值（无千分位、无单位）；nil = 从 answer 推
    public var plain: String?
    /// 0.22.0：⇧回车复制的「算式 = 结果」；nil = 取 summary 的第一段
    public var equation: String?
    public var alternatives: [Alt] = []
    /// 0.24.0：结果是一张二维码时，要编进码里的文字（窗口里画出来，面板里回车打开二维码窗口）
    public var qrText: String?
    public init(answer: String, summary: String, lines: [Line] = [], table: Table? = nil, notes: [String] = [],
                plain: String? = nil, equation: String? = nil, alternatives: [Alt] = []) {
        self.answer = answer; self.summary = summary; self.lines = lines; self.table = table; self.notes = notes
        self.plain = plain; self.equation = equation; self.alternatives = alternatives
    }

    /// 0.24.0：面板结果行第二行用的说明。从 summary 里去掉两类重复：和标题数字一样的「月供 13,471.34」、已经在附加行里带标签出现的「总利息 …」
    public var panelDetail: String {
        let parts = summary.components(separatedBy: " · ")
        guard parts.count > 2 else { return summary }
        let token = Self.numberToken(in: answer)
        let labels = alternatives.map(\.label).filter { $0.count >= 2 && !$0.hasPrefix("assume-") && $0 != "loan" }
        func isPlain(_ p: String) -> Bool { !p.contains("=") && !p.contains("→") }
        let kept = parts.filter { p in
            guard isPlain(p) else { return true }
            if let token, p.contains(token) { return false }
            if labels.contains(where: { p.hasPrefix($0) }) { return false }
            return true
        }
        return kept.isEmpty ? summary : kept.joined(separator: " · ")
    }

    static func numberToken(in s: String) -> String? {
        guard let g = Rx.first(#"\d[\d,]*(?:\.\d+)?"#, s), let t = g[0], t.count >= 3 else { return nil }
        return t
    }

    /// 0.24.0：多行或很长的结果（JSON、UUID 列表、哈希）：窗口里不用大字号，改用等宽可滚动的文本框
    public var isLongText: Bool { answer.contains("\n") || answer.count > 40 }

    public var copyPlain: String { plain ?? Self.plainValue(of: answer) }
    public var copyWithUnit: String { answer }
    public var copyEquation: String {
        if let equation { return equation }
        return summary.components(separatedBy: " · ").first ?? summary
    }

    /// 「13,471.34 元/月」→「13471.34」；「160」→「160」。只在「一个数字 + 短单位」时才剥，日期、时间、文字原样返回
    public static func plainValue(of answer: String) -> String {
        let t = answer.trimmingCharacters(in: .whitespaces)
        guard let g = Rx.full(#"([+\-−]?\d[\d,]*(?:\.\d+)?)\s*(?:[^\d\s:\-]{1,8})?"#, t), let n = g[1] else { return answer }
        return n.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "−", with: "-")
    }
}

public struct ToolMatch: Equatable, Sendable {
    public let tool: ToolID
    public let values: [String: String]
    public let output: ToolOutput
}

public struct ToolContext: Sendable {
    public var now: Date
    public var timeZone: TimeZone
    public var rates: RateTable
    public var holidays: HolidayTable
    /// 界面语言（`zh-Hans` / `en` …）：星期、城市名、币种名按它显示
    public var language: String
    /// 已加载的小工具；没加载的一句话不解析、入口不出现。纯逻辑默认全开（单测方便），线上用 `live()` 读用户的选择
    public var enabled: Set<ToolPlugin>
    /// 0.23.0 A10：汇率附加行优先给哪几个币种
    public var fxCommon: [String]
    public init(now: Date = Date(), timeZone: TimeZone = .current, rates: RateTable = .bundled, holidays: HolidayTable = .bundled, language: String = "zh-Hans",
                enabled: Set<ToolPlugin> = Set(ToolPlugin.allCases), fxCommon: [String] = ["CNY", "USD", "EUR", "JPY", "HKD", "GBP"]) {
        self.now = now; self.timeZone = timeZone; self.rates = rates; self.holidays = holidays; self.language = language; self.enabled = enabled; self.fxCommon = fxCommon
    }
    /// 这个工具加载了吗（自由计算是核心，永远算加载）
    public func isLoaded(_ t: ToolID) -> Bool {
        if t == .dev { return !enabled.isDisjoint(with: ToolPlugin.developerOps) }       // 开发者工具：七种处理里有一种加载了就算
        return ToolPlugin(rawValue: t.rawValue).map(enabled.contains) ?? true
    }
    public var isChinese: Bool { language.hasPrefix("zh") }
    public var locale: Locale { Locale(identifier: language) }
    public var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        c.firstWeekday = 2
        return c
    }
    public var today: Date { calendar.startOfDay(for: now) }

    /// 线上用：数据取自 ToolsDataService 的缓存，语言取当前界面语言
    public static func live() -> ToolContext {
        ToolContext(now: Date(), timeZone: .current, rates: ToolsDataService.shared.rates, holidays: ToolsDataService.shared.holidays, language: Localizer.effectiveLanguage,
                    enabled: ToolPluginStore().enabled, fxCommon: FXCommonStore().codes)
    }
}

// MARK: - 引擎入口

public enum ToolEngine {
    public static func fields(_ tool: ToolID, values v: [String: String], ctx: ToolContext) -> [ToolField] {
        switch tool {
        case .fx: FXTool.fields(v, ctx)
        case .date: DateTool.fields(v, ctx)
        case .mortgage: MortgageTool.fields(v, ctx)
        case .tax: TaxTool.fields(v, ctx)
        case .holiday: HolidayTool.fields(v, ctx)
        case .unit: UnitTool.fields(v, ctx)
        case .timezone: TimeZoneTool.fields(v, ctx)
        case .percent: PercentTool.fields(v, ctx)
        case .rmb: RMBTool.fields(v, ctx)
        case .timestamp: TimestampTool.fields(v, ctx)
        case .random: RandomTool.fields(v, ctx)
        case .wordcount: WordCountTool.fields(v, ctx)
        case .dev: DevTool.fields(v, ctx)
        case .calc: []
        }
    }

    public static func defaults(_ tool: ToolID, ctx: ToolContext) -> [String: String] {
        switch tool {
        case .fx: FXTool.defaults(ctx)
        case .date: DateTool.defaults(ctx)
        case .mortgage: MortgageTool.defaults(ctx)
        case .tax: TaxTool.defaults(ctx)
        case .holiday: HolidayTool.defaults(ctx)
        case .unit: UnitTool.defaults(ctx)
        case .timezone: TimeZoneTool.defaults(ctx)
        case .percent: PercentTool.defaults(ctx)
        case .rmb: RMBTool.defaults(ctx)
        case .timestamp: TimestampTool.defaults(ctx)
        case .random: RandomTool.defaults(ctx)
        case .wordcount: WordCountTool.defaults(ctx)
        case .dev: DevTool.defaults(ctx)
        case .calc: [:]
        }
    }

    public static func compute(_ tool: ToolID, values v: [String: String], ctx: ToolContext) -> ToolOutput? {
        let full = normalized(tool, values: v, ctx: ctx)
        switch tool {
        case .fx: return FXTool.compute(full, ctx)
        case .date: return DateTool.compute(full, ctx)
        case .mortgage: return MortgageTool.compute(full, ctx)
        case .tax: return TaxTool.compute(full, ctx)
        case .holiday: return HolidayTool.compute(full, ctx)
        case .unit: return UnitTool.compute(full, ctx)
        case .timezone: return TimeZoneTool.compute(full, ctx)
        case .percent: return PercentTool.compute(full, ctx)
        case .rmb: return RMBTool.compute(full, ctx)
        case .timestamp: return TimestampTool.compute(full, ctx)
        case .random: return RandomTool.compute(full, ctx)
        case .wordcount: return WordCountTool.compute(full, ctx)
        case .dev: return DevTool.compute(full, ctx)
        case .calc: return nil
        }
    }

    /// 补上缺的默认值；下拉选项不在当前可选范围里的换成第一项（切了类别之后单位要跟着换）
    public static func normalized(_ tool: ToolID, values v: [String: String], ctx: ToolContext) -> [String: String] {
        var out = defaults(tool, ctx: ctx)
        for (k, x) in v { out[k] = x }
        for f in fields(tool, values: out, ctx: ctx) {
            if case .choice(let cs) = f.kind, !cs.contains(where: { $0.value == out[f.id] }) { out[f.id] = cs.first?.value }
        }
        return out
    }

    public static func isVisible(_ f: ToolField, values: [String: String]) -> Bool {
        guard let w = f.visibleWhen else { return true }
        return w.allSatisfy { k, allowed in allowed.contains(values[k] ?? "") }
    }
}

// MARK: - 小帮手

enum Fmt {
    /// 1,234.50（千分位，固定小数位）
    static func money(_ v: Double, _ decimals: Int = 2) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US")
        f.numberStyle = .decimal
        f.usesGroupingSeparator = true
        f.minimumFractionDigits = decimals
        f.maximumFractionDigits = decimals
        return f.string(from: NSNumber(value: v)) ?? String(format: "%.\(decimals)f", v)
    }

    /// 去掉多余的 0；最多 maxDecimals 位
    static func trimmed(_ v: Double, _ maxDecimals: Int = 4) -> String {
        var s = String(format: "%.\(maxDecimals)f", v)
        if s.contains(".") { while s.hasSuffix("0") { s.removeLast() }; if s.hasSuffix(".") { s.removeLast() } }
        return s == "-0" ? "0" : s
    }

    /// 0.24.0：金额较大时用「万」——10 万以上写成 184.97 万，否则 9,876.54 元
    static func moneyShort(_ v: Double) -> String {
        abs(v) >= 100_000 ? L("%@ 万", grouped(v / 10_000, maxDecimals: 2)) : money(v) + " " + L("元")
    }

    static func grouped(_ v: Double, maxDecimals: Int = 2) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US")
        f.numberStyle = .decimal
        f.usesGroupingSeparator = true
        f.minimumFractionDigits = 0
        f.maximumFractionDigits = maxDecimals
        return f.string(from: NSNumber(value: v)) ?? trimmed(v, maxDecimals)
    }

    static func ymd(_ d: Date, _ cal: Calendar) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func md(_ d: Date, _ cal: Calendar) -> String {
        let c = cal.dateComponents([.month, .day], from: d)
        return String(format: "%02d-%02d", c.month ?? 0, c.day ?? 0)
    }

    static func weekday(_ d: Date, _ ctx: ToolContext) -> String {
        let f = DateFormatter()
        f.locale = ctx.locale
        f.timeZone = ctx.timeZone
        f.setLocalizedDateFormatFromTemplate("EEE")
        return f.string(from: d)
    }

    static func parseYMD(_ s: String, _ cal: Calendar) -> Date? {
        let p = s.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        var c = DateComponents()
        c.year = p[0]; c.month = p[1]; c.day = p[2]
        guard let d = cal.date(from: c), cal.dateComponents([.year, .month, .day], from: d) == c.normalizedYMD else { return nil }
        return d
    }
}

private extension DateComponents {
    var normalizedYMD: DateComponents { var c = DateComponents(); c.year = year; c.month = month; c.day = day; return c }
}

enum Num {
    /// 「1,234.5」「３００」→ 数字；不是纯数字返回 nil。允许前后空白。
    static func parse(_ s: String?) -> Double? {
        guard var t = s?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
        t = Norm.halfWidth(t).replacingOccurrences(of: ",", with: "")
        guard t.range(of: #"^[+-]?\d+(\.\d+)?$|^[+-]?\.\d+$"#, options: .regularExpression) != nil else { return nil }
        return Double(t)
    }

    /// 数字后面的量级词：万 / 亿 / 千 / k / w
    static func scale(_ s: String?) -> Double {
        switch (s ?? "").lowercased() {
        case "万", "w": 10_000
        case "亿": 100_000_000
        case "千", "k": 1_000
        default: 1
        }
    }
}

enum Norm {
    /// 全角转半角、转小写、多余空白压成一个空格
    static func text(_ s: String) -> String {
        halfWidth(s).lowercased().replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func halfWidth(_ s: String) -> String {
        var out = ""
        for u in s.unicodeScalars {
            switch u.value {
            case 0xFF01...0xFF5E where u.value != 0xFF04 && u.value != 0xFFE5: out.unicodeScalars.append(UnicodeScalar(u.value - 0xFEE0)!)
            case 0x3000: out.append(" ")
            case 0xFF04: out.append("$")
            default: out.unicodeScalars.append(u)
            }
        }
        return out
    }
}

enum Rx {
    /// 整串匹配并返回各捕获组（没参与匹配的组是 nil）；不匹配返回 nil
    static func full(_ pattern: String, _ text: String) -> [String?]? {
        guard let re = try? NSRegularExpression(pattern: "^(?:" + pattern + ")$", options: [.caseInsensitive]) else { return nil }
        return groups(re, text)
    }

    static func first(_ pattern: String, _ text: String) -> [String?]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        return groups(re, text)
    }

    private static func groups(_ re: NSRegularExpression, _ text: String) -> [String?]? {
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            let r = m.range(at: i)
            return r.location == NSNotFound ? nil : ns.substring(with: r)
        }
    }
}
