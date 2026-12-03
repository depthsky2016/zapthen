import Foundation

// 0.38.0（卡 38）行情：数据模型。
// 只展示公开数据源的价格，不做任何投资建议；条目只存「市场 + 代码 + 备注名」，名字和价格都不落盘（名字只在本机缓存里，给离线时显示用）。

public enum QuoteMarket: String, Codable, Sendable, CaseIterable {
    /// A 股（含沪深指数、北交所）
    case cn
    case hk
    case us
    case crypto

    public var isStock: Bool { self != .crypto }

    public var timeZone: TimeZone {
        switch self {
        case .cn: TimeZone(identifier: "Asia/Shanghai")!
        case .hk: TimeZone(identifier: "Asia/Hong_Kong")!
        case .us: TimeZone(identifier: "America/New_York")!
        case .crypto: TimeZone(identifier: "UTC")!
        }
    }

    /// 报价币种（给结果行小标和提醒文案用）
    public var currency: String {
        switch self {
        case .cn: "CNY"
        case .hk: "HKD"
        case .us: "USD"
        case .crypto: "USDT"
        }
    }
}

/// 一个标的：市场 + 代码。代码的写法就是腾讯的写法（`sh600519`、`hk00700`、`usAAPL.OQ`），币是币安的交易对（`BTCUSDT`）
public struct QuoteRef: Hashable, Sendable {
    public let market: QuoteMarket
    public let code: String
    public init(market: QuoteMarket, code: String) { self.market = market; self.code = code }

    public var id: String { market.rawValue + ":" + code }

    /// 美股代码末尾的交易所后缀（`usAAPL.OQ` 的 `.OQ`）：行情请求不带它，分时 / K 线请求要带
    static let usExchanges: Set<String> = ["OQ", "N", "AM", "PS", "OB", "PK", "A"]

    /// 腾讯行情请求用的代码
    public var tencentQuoteCode: String {
        guard market == .us, let dot = code.lastIndex(of: ".") else { return code }
        let suffix = String(code[code.index(after: dot)...]).uppercased()
        return Self.usExchanges.contains(suffix) ? String(code[..<dot]) : code
    }

    /// 新浪行情请求用的代码
    public var sinaCode: String {
        switch market {
        case .cn, .hk: code
        case .us: "gb_" + String(tencentQuoteCode.dropFirst(2)).lowercased()
        case .crypto: code
        }
    }

    /// 界面上的短代码：`600519`、`00700`、`AAPL`、`BTC`
    public var shortCode: String {
        switch market {
        case .cn: String(code.dropFirst(2))
        case .hk: String(code.dropFirst(2))
        case .us: String(tencentQuoteCode.dropFirst(2))
        case .crypto: code.hasSuffix("USDT") ? String(code.dropLast(4)) : code
        }
    }

    /// 币安交易对 / Gate 交易对
    public var binanceSymbol: String { code }
    public var gatePair: String { code.hasSuffix("USDT") ? String(code.dropLast(4)) + "_USDT" : code }

    /// 命令载荷里传递用（`cn|sh600519`）
    public var payload: String { market.rawValue + "|" + code }
    public init?(payload: String) {
        let p = payload.split(separator: "|", maxSplits: 1).map(String.init)
        guard p.count == 2, let m = QuoteMarket(rawValue: p[0]), !p[1].isEmpty else { return nil }
        self.init(market: m, code: p[1])
    }
}

/// 一个报价（来自哪个源、什么时候成交的都带着）
public struct Quote: Equatable, Sendable {
    public var ref: QuoteRef
    public var name: String
    public var price: Double
    public var prevClose: Double?
    public var change: Double?
    public var pct: Double?
    /// 最后成交时间（休市判定以它为准）；源没给就是 nil
    public var time: Date?
    /// 停牌 / 退市等不交易的状态
    public var halted: Bool
    public var source: String

    public init(ref: QuoteRef, name: String, price: Double, prevClose: Double? = nil, change: Double? = nil, pct: Double? = nil, time: Date? = nil, halted: Bool = false, source: String) {
        self.ref = ref; self.name = name; self.price = price; self.prevClose = prevClose; self.change = change; self.pct = pct
        self.time = time; self.halted = halted; self.source = source
    }

    public enum Direction: Sendable { case up, down, flat }
    /// 涨跌方向：涨跌幅四舍五入到两位后为 0 就是平
    public var direction: Direction {
        let p = pct ?? ((prevClose ?? 0) > 0 ? (price - prevClose!) / prevClose! * 100 : 0)
        let r = (p * 100).rounded() / 100
        return r > 0 ? .up : (r < 0 ? .down : .flat)
    }
}

/// 自选里的一条：只存市场 + 代码 + 备注名（+ 要不要进下拉菜单）
public struct WatchItem: Codable, Equatable, Sendable, Identifiable {
    public var market: String
    public var code: String
    public var note: String?
    /// 进菜单栏下拉（最多 5 个）；缺省 = 不进
    public var inMenu: Bool?

    public init(ref: QuoteRef, note: String? = nil, inMenu: Bool? = nil) { market = ref.market.rawValue; code = ref.code; self.note = note; self.inMenu = inMenu }
    public var id: String { market + ":" + code }
    public var ref: QuoteRef? { QuoteMarket(rawValue: market).map { QuoteRef(market: $0, code: code) } }
}

/// 一条到价提醒：到这个价格穿越一次就响，响完要重新打开
public struct AlertRule: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var market: String
    public var code: String
    public var level: Double
    /// "up" 涨到 / "down" 跌到 / "either"
    public var direction: String
    public var armed: Bool
    public init(id: String = UUID().uuidString, ref: QuoteRef, level: Double, direction: String, armed: Bool = true) {
        self.id = id; market = ref.market.rawValue; code = ref.code; self.level = level; self.direction = direction; self.armed = armed
    }
    public var ref: QuoteRef? { QuoteMarket(rawValue: market).map { QuoteRef(market: $0, code: code) } }
    public var triggerDirection: ThresholdTrigger.Direction {
        switch direction { case "up": .up; case "down": .down; default: .either }
    }
}

/// 本机缓存的名字（离线时设置里也显示得出名字；同时是面板「认得出是股票」的依据）
public struct KnownName: Codable, Equatable, Sendable {
    public var market: String
    public var code: String
    public var name: String
    public init(ref: QuoteRef, name: String) { market = ref.market.rawValue; code = ref.code; self.name = name }
    public var id: String { market + ":" + code }
}

/// 面板里「我认得它」的搜索命中
public struct QuoteHit: Equatable, Sendable {
    public var ref: QuoteRef
    public var name: String
    public var pinyin: String
    public var kind: String
    public init(ref: QuoteRef, name: String, pinyin: String = "", kind: String = "") { self.ref = ref; self.name = name; self.pinyin = pinyin; self.kind = kind }
}

/// 休市判定的三种结论
public enum MarketPhase: String, Sendable { case open, closed, halted }
