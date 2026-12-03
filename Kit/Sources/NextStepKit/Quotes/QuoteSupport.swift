import Foundation
import SwiftUI

// 0.38.0（卡 38）行情：设置、格式化、名称表。

// MARK: 设置

public enum QuoteColorScheme: String, CaseIterable, Sendable {
    /// 跟随系统地区：中国大陆、港、台红涨绿跌，其余绿涨红跌
    case auto
    case redUp
    case greenUp
}

public enum QuoteCryptoCurrency: String, CaseIterable, Sendable {
    /// USDT 近似美元
    case usdt
    /// 用汇率小工具的数据乘成人民币（标「约」）
    case cny
}

/// 行情的两个显示设置。键放 UserDefaults，测试传自己的 suite
public final class QuoteSettings: ObservableObject, @unchecked Sendable {
    public static let shared = QuoteSettings()
    public static let colorKey = "quotes.colorScheme", currencyKey = "quotes.cryptoCurrency"
    private let defaults: UserDefaults
    private let region: () -> String?

    public init(defaults: UserDefaults = .standard, region: @escaping () -> String? = { Locale.current.region?.identifier }) {
        self.defaults = defaults; self.region = region
    }

    public var colorScheme: QuoteColorScheme {
        get { defaults.string(forKey: Self.colorKey).flatMap(QuoteColorScheme.init(rawValue:)) ?? .auto }
        set { objectWillChange.send(); defaults.set(newValue.rawValue, forKey: Self.colorKey) }
    }
    public var cryptoCurrency: QuoteCryptoCurrency {
        get { defaults.string(forKey: Self.currencyKey).flatMap(QuoteCryptoCurrency.init(rawValue:)) ?? .usdt }
        set { objectWillChange.send(); defaults.set(newValue.rawValue, forKey: Self.currencyKey) }
    }

    /// 红涨绿跌？
    public var redUp: Bool {
        switch colorScheme {
        case .redUp: true
        case .greenUp: false
        case .auto: ["CN", "HK", "TW", "MO"].contains(region() ?? "")
        }
    }

    /// 涨跌配什么色（颜色之外一定还有 ▲▼ 和 +/-）
    public func color(_ tone: Readout.Tone) -> Color {
        switch tone {
        case .positive: redUp ? ZapthenStyle.marketRed : ZapthenStyle.marketGreen
        case .negative: redUp ? ZapthenStyle.marketGreen : ZapthenStyle.marketRed
        case .muted: ZapthenStyle.text3
        default: ZapthenStyle.text2
        }
    }
}

// MARK: 格式化

public enum QuoteFormat {
    private static func grouped(_ v: Double, decimals: Int) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US"); f.numberStyle = .decimal; f.usesGroupingSeparator = true
        f.minimumFractionDigits = decimals; f.maximumFractionDigits = decimals
        return f.string(from: NSNumber(value: v)) ?? String(v)
    }

    /// 价格：股票 2 位（不到 1 块钱 3 位），币按量级 2～6 位
    public static func price(_ v: Double, market: QuoteMarket) -> String {
        switch market {
        case .crypto:
            let a = abs(v)
            let d = a >= 100 ? 2 : (a >= 10 ? 3 : (a >= 0.1 ? 4 : (a >= 0.01 ? 5 : 6)))
            return grouped(v, decimals: d)
        default:
            return grouped(v, decimals: abs(v) < 1 ? 3 : 2)
        }
    }

    /// 用户自己设的价位：去掉多余的 0，最多 6 位小数
    public static func level(_ v: Double) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US"); f.numberStyle = .decimal; f.usesGroupingSeparator = true
        f.minimumFractionDigits = 0; f.maximumFractionDigits = 6
        return f.string(from: NSNumber(value: v)) ?? String(v)
    }

    /// 涨跌幅：`▲ +2.81%` / `▼ -1.44%` / `— 0.00%`
    public static func change(_ q: Quote) -> String {
        let p = q.pct ?? ((q.prevClose ?? 0) > 0 ? (q.price - q.prevClose!) / q.prevClose! * 100 : 0)
        switch q.direction {
        case .up: return "▲ +" + String(format: "%.2f", abs(p)) + "%"
        case .down: return "▼ -" + String(format: "%.2f", abs(p)) + "%"
        case .flat: return "— 0.00%"
        }
    }

    public static func tone(_ q: Quote) -> Readout.Tone {
        switch q.direction { case .up: .positive; case .down: .negative; case .flat: .neutral }
    }

    public static func trend(_ q: Quote) -> Readout.Trend {
        switch q.direction { case .up: .up; case .down: .down; case .flat: .flat }
    }

    public static func marketName(_ m: QuoteMarket) -> String {
        switch m {
        case .cn: L("A 股")
        case .hk: L("港股")
        case .us: L("美股")
        case .crypto: L("数字货币")
        }
    }

    /// 币的价格在人民币模式下：乘汇率，标「约」
    public static func cryptoCNY(_ usdt: Double, rate: Double) -> String { L("约 ¥%@", price(usdt * rate, market: .crypto)) }
}

// MARK: 名称表

/// 币的中文名 / 代号对照 + 常用股票名（只用来判断「打的这句话像不像在查价格」）
public struct QuoteCoin: Equatable, Sendable {
    public var code: String
    public var zh: [String]
    public var en: [String]
    public var symbol: String { code + "USDT" }
    public var ref: QuoteRef { QuoteRef(market: .crypto, code: symbol) }
}

public struct QuoteCatalog: Sendable {
    public static let shared = QuoteCatalog.bundled()
    public let coins: [QuoteCoin]
    public let stockNames: Set<String>

    public init(coins: [QuoteCoin], stockNames: [String]) {
        self.coins = coins; self.stockNames = Set(stockNames.map { Self.norm($0) })
    }

    static func norm(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces).lowercased() }

    public static func bundled() -> QuoteCatalog {
        guard let url = Bundle.module.url(forResource: "QuoteNames", withExtension: "json"), let d = try? Data(contentsOf: url),
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return QuoteCatalog(coins: [], stockNames: []) }
        let coins = (o["coins"] as? [[String: Any]] ?? []).compactMap { c -> QuoteCoin? in
            guard let code = c["code"] as? String else { return nil }
            return QuoteCoin(code: code, zh: c["zh"] as? [String] ?? [], en: c["en"] as? [String] ?? [])
        }
        return QuoteCatalog(coins: coins, stockNames: o["stocks"] as? [String] ?? [])
    }

    /// 币：代号、中文名、英文名完全一样（忽略大小写、空格、结尾的 usdt / 币 / 币种）
    /// 像普通英文词的代号 / 英文名：不带「行情」前缀单独打的时候不当成币（免得搜 App 时冒出一行币价）
    public static let ambiguous: Set<String> = ["op", "flow", "comp", "bat", "dash", "sand", "one", "gas", "near", "link", "rune", "cake", "sushi", "rose", "mina", "kava", "gala", "blur", "sei", "sui", "uni", "eos", "ont", "ens", "fet", "graph", "maker", "render", "stacks", "bonk", "pepe", "trump", "jupiter", "world", "gmx", "jito", "aave", "celo", "theta", "waves", "iota", "tezos", "neo", "zcash", "compound", "kusama", "oasis", "tether", "ripple", "stellar", "cosmos", "tron", "polkadot", "chainlink", "aptos", "optimism", "arbitrum", "avalanche", "solana"]
    /// `implicit` = 不带前缀单独打的：像英文词的不算
    public func coin(matching raw: String, implicit: Bool = false) -> QuoteCoin? {
        var q = Self.norm(raw).replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "/", with: "")
        for suffix in ["usdt", "币种"] where q.hasSuffix(suffix) && q.count > suffix.count { q.removeLast(suffix.count) }
        guard !q.isEmpty else { return nil }
        if implicit, Self.ambiguous.contains(q), !q.contains(where: { $0.unicodeScalars.contains { $0.value > 0x2E80 } }) { return nil }
        return coins.first { c in
            c.code.lowercased() == q || c.zh.contains { Self.norm($0) == q } || c.en.contains { Self.norm($0).replacingOccurrences(of: " ", with: "") == q }
        }
    }

    public func isKnownStockName(_ raw: String) -> Bool { stockNames.contains(Self.norm(raw)) }

    /// 一眼就是代码：6 位 A 股代码、5 位港股代码、带市场前缀的代码
    public static func looksLikeCode(_ raw: String) -> Bool {
        let q = norm(raw)
        if q.range(of: #"^(sh|sz|bj|hk)\d{5,6}$"#, options: .regularExpression) != nil { return true }
        if q.range(of: #"^us\.?[a-z]{1,5}(\.[a-z]{1,2})?$"#, options: .regularExpression) != nil, q.count >= 3 { return true }
        if q.range(of: #"^[0369]\d{5}$"#, options: .regularExpression) != nil { return true }
        if q.range(of: #"^(8|9)\d{5}$"#, options: .regularExpression) != nil { return true }
        if q.range(of: #"^0\d{4}$"#, options: .regularExpression) != nil { return true }
        return false
    }

    /// 输入的是代码时直接换成引用（不用搜索）：`600519` → sh600519，`00700` → hk00700
    public static func directRef(_ raw: String) -> QuoteRef? {
        let q = norm(raw)
        if q.range(of: #"^(sh|sz|bj)\d{6}$"#, options: .regularExpression) != nil { return QuoteRef(market: .cn, code: q) }
        if q.range(of: #"^hk\d{5}$"#, options: .regularExpression) != nil { return QuoteRef(market: .hk, code: q) }
        if q.range(of: #"^\d{6}$"#, options: .regularExpression) != nil {
            if q.hasPrefix("6") { return QuoteRef(market: .cn, code: "sh" + q) }
            if q.hasPrefix("0") || q.hasPrefix("3") { return QuoteRef(market: .cn, code: "sz" + q) }
            if q.hasPrefix("8") || q.hasPrefix("92") { return QuoteRef(market: .cn, code: "bj" + q) }
        }
        if q.range(of: #"^0\d{4}$"#, options: .regularExpression) != nil { return QuoteRef(market: .hk, code: "hk" + q) }
        return nil
    }
}
