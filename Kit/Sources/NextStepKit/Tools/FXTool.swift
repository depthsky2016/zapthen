import Foundation

// 汇率换算。一句话：`100 美元`、`100 usd to cny`、`5000 日元多少人民币`、`$129`、`€200 in USD`。
// 汇率是参考汇率（各国央行 / 机构的中间价），不是银行买卖价；结果行写明数据日期，超过 3 天标「可能过时」。

enum FXTool {
    /// 常用币种，下拉按这个顺序
    static let codes = ["CNY", "USD", "EUR", "JPY", "GBP", "HKD", "KRW", "AUD", "CAD", "CHF", "SGD", "TWD", "THB", "MYR", "NZD", "INR", "RUB", "BRL", "MXN", "SEK", "NOK", "DKK", "PLN", "CZK", "HUF", "IDR", "PHP", "VND", "ZAR", "TRY", "AED", "SAR", "ILS", "EGP", "MOP", "KZT"]
    static let zeroDecimals: Set<String> = ["JPY", "KRW", "VND", "IDR", "HUF", "KZT"]

    /// 币种叫法（小写）→ 代码
    static let names: [String: String] = {
        var m: [String: String] = [:]
        func add(_ code: String, _ words: [String]) { for w in words { m[w] = code } }
        add("USD", ["美元", "美金", "美刀", "刀", "usd", "dollar", "dollars", "us dollar", "bucks"])
        add("CNY", ["人民币", "rmb", "cny", "cnh", "yuan", "renminbi", "块", "块钱"])
        add("EUR", ["欧元", "eur", "euro", "euros"])
        add("JPY", ["日元", "日币", "日圆", "円", "jpy", "yen"])
        add("GBP", ["英镑", "gbp"])
        add("HKD", ["港币", "港元", "hkd"])
        add("KRW", ["韩元", "韩币", "韩圆", "krw", "won"])
        add("AUD", ["澳元", "澳币", "aud"])
        add("CAD", ["加元", "加币", "cad"])
        add("CHF", ["瑞士法郎", "瑞郎", "chf"])
        add("SGD", ["新加坡元", "新币", "sgd"])
        add("TWD", ["新台币", "台币", "twd"])
        add("THB", ["泰铢", "泰币", "thb", "baht"])
        add("MYR", ["马币", "林吉特", "myr"])
        add("NZD", ["新西兰元", "纽元", "nzd"])
        add("INR", ["印度卢比", "卢比", "inr", "rupee", "rupees"])
        add("RUB", ["卢布", "俄罗斯卢布", "rub"])
        add("BRL", ["雷亚尔", "巴西雷亚尔", "brl"])
        add("MXN", ["墨西哥比索", "mxn"])
        add("SEK", ["瑞典克朗", "sek"])
        add("NOK", ["挪威克朗", "nok"])
        add("DKK", ["丹麦克朗", "dkk"])
        add("PLN", ["兹罗提", "pln"])
        add("CZK", ["捷克克朗", "czk"])
        add("HUF", ["福林", "huf"])
        add("IDR", ["印尼盾", "idr"])
        add("PHP", ["菲律宾比索", "php", "披索"])
        add("VND", ["越南盾", "vnd"])
        add("ZAR", ["南非兰特", "兰特", "zar"])
        add("TRY", ["里拉", "土耳其里拉"])
        add("AED", ["迪拉姆", "阿联酋迪拉姆", "aed"])
        add("SAR", ["沙特里亚尔", "里亚尔", "sar"])
        add("ILS", ["谢克尔", "ils"])
        add("EGP", ["埃及镑", "egp"])
        add("MOP", ["澳门元", "澳门币", "mop"])
        add("KZT", ["坚戈", "kzt"])
        return m
    }()

    /// 中文币种名（下拉里显示）
    static let zhName: [String: String] = [
        "CNY": "人民币", "USD": "美元", "EUR": "欧元", "JPY": "日元", "GBP": "英镑", "HKD": "港币", "KRW": "韩元", "AUD": "澳元", "CAD": "加元",
        "CHF": "瑞士法郎", "SGD": "新加坡元", "TWD": "新台币", "THB": "泰铢", "MYR": "马来西亚林吉特", "NZD": "新西兰元", "INR": "印度卢比", "RUB": "俄罗斯卢布",
        "BRL": "巴西雷亚尔", "MXN": "墨西哥比索", "SEK": "瑞典克朗", "NOK": "挪威克朗", "DKK": "丹麦克朗", "PLN": "波兰兹罗提", "CZK": "捷克克朗",
        "HUF": "匈牙利福林", "IDR": "印尼盾", "PHP": "菲律宾比索", "VND": "越南盾", "ZAR": "南非兰特", "TRY": "土耳其里拉", "AED": "阿联酋迪拉姆",
        "SAR": "沙特里亚尔", "ILS": "以色列谢克尔", "EGP": "埃及镑", "MOP": "澳门元", "KZT": "哈萨克坚戈",
    ]

    /// 附加行优先给这几个币种（排掉已经出现的）。0.23.0 A10：用户可以在设置里改，这是默认
    static let commonTargets = ["CNY", "USD", "EUR", "JPY", "HKD", "GBP"]
    /// 常用币种最多挑几个
    static let commonLimit = 6

    static func currency(_ token: String) -> String? {
        let t = token.trimmingCharacters(in: .whitespaces).lowercased()
        guard !t.isEmpty, t.count <= 12 else { return nil }
        return names[t]
    }

    static func defaults(_ ctx: ToolContext) -> [String: String] { ["amount": "100", "from": "USD", "to": "CNY"] }

    static func fields(_ v: [String: String], _ ctx: ToolContext) -> [ToolField] {
        let choices = codes.map { c in ToolChoice(c, ctx.isChinese ? "\(c) · \(zhName[c] ?? c)" : c) }
        return [
            ToolField("amount", L("金额"), .number),
            ToolField("from", L("从"), .choice(choices)),
            ToolField("to", L("换成"), .choice(choices)),
        ]
    }

    static func decimals(for code: String, value: Double) -> Int {
        if zeroDecimals.contains(code) { return 0 }
        return abs(value) < 1 && value != 0 ? 4 : 2
    }

    static func compute(_ v: [String: String], _ ctx: ToolContext) -> ToolOutput? {
        guard let amount = Num.parse(v["amount"]), amount.isFinite, abs(amount) < 1e15, let from = v["from"], let to = v["to"],
              let rate = ctx.rates.rate(from: from, to: to) else { return nil }
        let result = amount * rate
        let cal = ctx.calendar
        let rd = Fmt.parseYMD(ctx.rates.date, cal).map { Fmt.md($0, cal) } ?? ctx.rates.date
        let stale = ctx.rates.isStale(now: ctx.now, calendar: cal)
        let from2 = Fmt.grouped(amount, maxDecimals: 4)
        let answer = Fmt.money(result, decimals(for: to, value: result)) + " " + to
        var summary = "\(from2) \(from) = \(answer) · " + L("汇率 %@", rd)
        if stale { summary += " · " + L("可能过时") }
        let inverse = rate > 0 ? 1 / rate : 0
        var lines = [
            ToolOutput.Line(L("汇率"), "1 \(from) = \(Fmt.trimmed(Calculator.roundSignificant(rate, digits: 6), 6)) \(to)"),
            ToolOutput.Line(L("反过来"), "1 \(to) = \(Fmt.trimmed(Calculator.roundSignificant(inverse, digits: 6), 6)) \(from)"),
            ToolOutput.Line(L("数据日期"), ctx.rates.date + (stale ? "（" + L("可能过时") + "）" : "")),
        ]
        lines.append(ToolOutput.Line(L("数据来源"), ctx.rates.source == "bundled" ? L("内置快照") : ctx.rates.source))
        // 0.22.0：再附 3 个常用币种；回车复制纯数字，⇧回车复制「算式 = 结果」
        var alts: [ToolOutput.Alt] = []
        for code in ctx.fxCommon where code != from && code != to {
            guard let r = ctx.rates.rate(from: from, to: code) else { continue }
            let v = amount * r
            alts.append(.init(code, Fmt.money(v, decimals(for: code, value: v)) + " " + code))
        }
        return ToolOutput(answer: answer, summary: summary, lines: lines, notes: [L("参考汇率，不是银行实际成交价。")],
                          plain: String(format: "%.\(decimals(for: to, value: result))f", result), equation: "\(from2) \(from) = \(answer)", alternatives: alts)
    }

    // MARK: 一句话

    // 0.22.0：连接词后面可以再跟「多少」（换多少 / 合多少 / 兑多少 / 兑换多少）。以前「换」先匹配、「多少」留在右边，整句失败
    private static let connector = #"(?:(?:换成多少|转成多少|兑换成|折合成|折合|等于多少|是多少|换成|转换成|转成|转为|兑换|多少|等于|变成|转|换|兑|合|是|=>|->|→|=|\bto\b|\bin\b|\binto\b|\bas\b)(?:\s*多少)?)"#
    private static let symbols: [Character: String] = ["$": "USD", "€": "EUR", "£": "GBP", "￥": "CNY"]

    static func parse(_ raw: String, _ ctx: ToolContext) -> [String: String]? {
        var s = Norm.text(raw)
        guard s.count <= 60 else { return nil }
        s = s.replacingOccurrences(of: #"(?:多少钱|是多少|多少|几钱|怎么换|\?|？)+$"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        var symbolCode: String?
        if let f = s.first, let c = symbols[f] { symbolCode = c; s.removeFirst() }
        else if s.hasPrefix("¥") { symbolCode = ctx.isChinese ? "CNY" : "JPY"; s.removeFirst() }
        s = Slots.moveLeadingCurrency(s)
        // 「能 / 可以 / 大概」夹在数字币种和连接词之间（100美元能换多少人民币）
        s = s.replacingOccurrences(of: #"(?:能够|能|可以|可|大概|大约|约)(?=\s*(?:换|兑|合|转|折|等于|是|变))"#, with: "", options: .regularExpression)
        guard let g = Rx.first(#"^\s*(\d[\d,]*(?:\.\d+)?|\.\d+)\s*(万|千|k|w|亿)?\s*(.*)$"#, s), let numText = g[1] else { return nil }
        guard let n = Num.parse(numText) else { return nil }
        let amount = n * Num.scale(g[2])
        let rest = (g[3] ?? "").trimmingCharacters(in: .whitespaces)
        // 把剩下的字按第一个连接词切成「从」和「到」
        var fromText = rest, toText = ""
        if let re = try? NSRegularExpression(pattern: #"\s*"# + connector + #"\s*"#), !rest.isEmpty {
            // 连接词不能出现在币种名里面（「兑」「合」「是」等单字）：先整体试一次，是币种名就不切
            if currency(rest) == nil, let m = re.firstMatch(in: rest, range: NSRange(location: 0, length: (rest as NSString).length)) {
                // 取最靠前、且切完两边都能认出来（或右边为空）的那一处
                let ns = rest as NSString
                fromText = ns.substring(to: m.range.location)
                toText = ns.substring(from: m.range.location + m.range.length)
                if currency(fromText) == nil && symbolCode == nil && !fromText.isEmpty { return nil }
            }
        }
        let from: String
        if let sc = symbolCode, fromText.trimmingCharacters(in: .whitespaces).isEmpty { from = sc }
        else if let c = currency(fromText) { from = c }
        else { return nil }
        var to: String
        let tt = toText.trimmingCharacters(in: .whitespaces)
        if tt.isEmpty { to = from == "CNY" ? "USD" : "CNY" }
        else if let c = currency(tt) { to = c }
        else { return nil }
        if to == from { return nil }
        guard ctx.rates.rates[from] != nil, ctx.rates.rates[to] != nil else { return nil }
        return ["amount": Fmt.trimmed(amount, 6), "from": from, "to": to]
    }
}

/// 0.23.0 A10：汇率附加行里优先给哪几个币种。存在 UserDefaults 的 `fxCommonCurrencies`，没设过就是默认的 CNY / USD / EUR / JPY / HKD / GBP
public struct FXCommonStore {
    public static let key = "fxCommonCurrencies"
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public var codes: [String] {
        guard let saved = defaults.stringArray(forKey: Self.key) else { return FXTool.commonTargets }
        let ok = saved.filter { FXTool.codes.contains($0) }
        return ok.isEmpty ? FXTool.commonTargets : Array(ok.prefix(FXTool.commonLimit))
    }
    public var isCustom: Bool { defaults.stringArray(forKey: Self.key) != nil }

    public func set(_ codes: [String]) {
        var seen = Set<String>()
        let ok = codes.filter { FXTool.codes.contains($0) && seen.insert($0).inserted }
        defaults.set(Array(ok.prefix(FXTool.commonLimit)), forKey: Self.key)
    }
    public func reset() { defaults.removeObject(forKey: Self.key) }
    public func toggle(_ code: String) {
        var cur = codes
        if let i = cur.firstIndex(of: code) { if cur.count > 1 { cur.remove(at: i) } } else if cur.count < FXTool.commonLimit { cur.append(code) }
        set(cur)
    }
    public static var allCodes: [String] { FXTool.codes }
    public static func label(_ code: String, chinese: Bool) -> String { chinese ? "\(code) · \(FXTool.zhName[code] ?? code)" : code }
}
