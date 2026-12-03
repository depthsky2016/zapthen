import Foundation

// 0.38.0（卡 38）行情：四个源的响应解析（纯函数，单测用录下来的真实响应固件，不联网）。
// 腾讯：GBK，`v_<代码>="a~b~c…"`，字段 1 名称、3 现价、4 昨收、30 时间、31 涨跌额、32 涨跌幅、40 状态（非空 = 停牌 / 退市）。
// 新浪：GBK，`var hq_str_<代码>="…"`，A 股 / 港股 / 美股字段位置各不相同，要带 Referer。
// 币安 Vision：JSON 数组，字符串数字。Gate：JSON 数组，`currency_pair` 带下划线。

public enum QuoteParse {
    // MARK: 工具

    static func num(_ s: String?) -> Double? {
        guard let s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty, let d = Double(s), d.isFinite else { return nil }
        return d
    }

    static func date(_ s: String, format: String, zone: TimeZone) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = zone; f.dateFormat = format
        return f.date(from: s.trimmingCharacters(in: .whitespaces))
    }

    /// `v_xxx="…";` / `var hq_str_xxx="…";` 逐行拆成 (键, 字段数组)
    static func assignments(_ text: String, prefix: String) -> [(key: String, fields: [String])] {
        var out: [(String, [String])] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            guard let r = raw.range(of: prefix), let eq = raw[r.upperBound...].firstIndex(of: "=") else { continue }
            let key = String(raw[r.upperBound..<eq])
            var body = raw[raw.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if body.hasSuffix(";") { body.removeLast() }
            if body.hasPrefix("\"") { body.removeFirst() }
            if body.hasSuffix("\"") { body.removeLast() }
            out.append((key, [body]))
        }
        return out
    }

    // MARK: 腾讯行情（键 = 请求用的代码，美股不带交易所后缀）

    public static func tencent(_ text: String) -> [String: Quote] {
        var out: [String: Quote] = [:]
        for (key, body) in assignments(text, prefix: "v_") {
            let f = body[0].components(separatedBy: "~")
            guard f.count > 33, !key.isEmpty else { continue }
            let market: QuoteMarket = key.hasPrefix("hk") ? .hk : (key.hasPrefix("us") ? .us : .cn)
            guard let price = num(f[3]), price > 0 else { continue }
            let prev = num(f[4])
            let time: Date?
            switch market {
            case .cn: time = date(f[30], format: "yyyyMMddHHmmss", zone: market.timeZone)
            case .hk: time = date(f[30], format: "yyyy/MM/dd HH:mm:ss", zone: market.timeZone)
            default: time = date(f[30], format: "yyyy-MM-dd HH:mm:ss", zone: market.timeZone)
            }
            let flag = market == .cn && f.count > 40 ? f[40].trimmingCharacters(in: .whitespaces) : ""
            let ref = QuoteRef(market: market, code: key)
            out[key] = Quote(ref: ref, name: f[1], price: price, prevClose: prev, change: num(f[31]), pct: num(f[32]), time: time, halted: !flag.isEmpty, source: "tencent")
        }
        return out
    }

    // MARK: 新浪行情（键 = 新浪的代码；`mapping` 把它换回腾讯代码）

    public static func sina(_ text: String, mapping: [String: String]) -> [String: Quote] {
        var out: [String: Quote] = [:]
        for (key, body) in assignments(text, prefix: "hq_str_") {
            guard let code = mapping[key] else { continue }
            let f = body[0].components(separatedBy: ",")
            let market: QuoteMarket = key.hasPrefix("hk") ? .hk : (key.hasPrefix("gb_") ? .us : .cn)
            let ref = QuoteRef(market: market, code: code)
            var price: Double?, prev: Double?, time: Date?, name = ""
            switch market {
            case .cn:
                guard f.count > 31 else { continue }
                name = f[0]; price = num(f[3]); prev = num(f[2])
                time = date(f[30] + " " + f[31], format: "yyyy-MM-dd HH:mm:ss", zone: market.timeZone)
            case .hk:
                guard f.count > 18 else { continue }
                name = f[1]; price = num(f[6]); prev = num(f[3])
                time = date(f[17] + " " + f[18], format: "yyyy/MM/dd HH:mm", zone: market.timeZone)
            default:
                guard f.count > 4 else { continue }
                name = f[0]; price = num(f[1])
                // 新浪美股给的是北京时间；昨收 = 现价 - 涨跌额
                time = date(f[3], format: "yyyy-MM-dd HH:mm:ss", zone: TimeZone(identifier: "Asia/Shanghai")!)
                if let p = price, let c = num(f[4]) { prev = p - c }
            }
            guard let p = price, p > 0 else { continue }       // 全 0 = 停牌 / 无数据
            var change: Double?, pct: Double?
            if let pv = prev, pv > 0 { change = p - pv; pct = (p - pv) / pv * 100 }
            out[code] = Quote(ref: ref, name: name, price: p, prevClose: prev, change: change, pct: pct, time: time, halted: false, source: "sina")
        }
        return out
    }

    // MARK: 币

    /// 币安 `ticker/24hr`（键 = 交易对，如 `BTCUSDT`）
    public static func binance24h(_ data: Data) -> [String: Quote] {
        guard let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return [:] }
        var out: [String: Quote] = [:]
        for o in arr {
            guard let symbol = o["symbol"] as? String, let price = num(o["lastPrice"] as? String), price > 0 else { continue }
            let time = (o["closeTime"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
            out[symbol] = Quote(ref: QuoteRef(market: .crypto, code: symbol), name: symbol.hasSuffix("USDT") ? String(symbol.dropLast(4)) : symbol, price: price,
                                prevClose: num(o["openPrice"] as? String), change: num(o["priceChange"] as? String), pct: num(o["priceChangePercent"] as? String), time: time, source: "binance")
        }
        return out
    }

    /// Gate `spot/tickers`（键 = 币安写法的交易对 `BTCUSDT`）；没有成交时间，用取到的时间
    public static func gate(_ data: Data, now: Date) -> [String: Quote] {
        guard let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return [:] }
        var out: [String: Quote] = [:]
        for o in arr {
            guard let pair = o["currency_pair"] as? String, let price = num(o["last"] as? String), price > 0 else { continue }
            let symbol = pair.replacingOccurrences(of: "_", with: "")
            let pct = num(o["change_percentage"] as? String)
            let prev = pct.map { price / (1 + $0 / 100) }
            out[symbol] = Quote(ref: QuoteRef(market: .crypto, code: symbol), name: symbol.hasSuffix("USDT") ? String(symbol.dropLast(4)) : symbol, price: price,
                                prevClose: prev, change: prev.map { price - $0 }, pct: pct, time: now, source: "gate")
        }
        return out
    }

    /// 币安 `ticker/price` 全量：只取 USDT 交易对的名字（核对「这个交易对确实存在」）
    public static func binanceListing(_ data: Data) -> [String]? {
        guard let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]], !arr.isEmpty else { return nil }
        return arr.compactMap { $0["symbol"] as? String }.filter { $0.hasSuffix("USDT") }
    }

    // MARK: 腾讯搜代码

    /// `v_hint="sh~600519~贵州~gzmt~GP-A^us~aapl.oq~…"`
    public static func smartbox(_ text: String) -> [QuoteHit] {
        guard let a = text.range(of: "v_hint=\""), let b = text.range(of: "\"", range: a.upperBound..<text.endIndex) else { return [] }
        let raw = String(text[a.upperBound..<b.lowerBound])
        guard raw != "N", !raw.isEmpty else { return [] }
        let json = "\"" + raw.replacingOccurrences(of: "\\/", with: "/") + "\""
        let decoded = (try? JSONSerialization.jsonObject(with: Data(json.utf8), options: [.fragmentsAllowed])) as? String ?? raw
        var hits: [QuoteHit] = []
        for part in decoded.components(separatedBy: "^") {
            let f = part.components(separatedBy: "~")
            guard f.count >= 5 else { continue }
            let kind = f[4]
            guard ["GP", "ZS", "ETF", "LOF"].contains(where: { kind.hasPrefix($0) }) else { continue }
            let ref: QuoteRef
            switch f[0] {
            case "sh", "sz", "bj": ref = QuoteRef(market: .cn, code: f[0] + f[1])
            case "hk": ref = QuoteRef(market: .hk, code: "hk" + (f[1].allSatisfy(\.isNumber) ? f[1] : f[1].uppercased()))
            case "us": ref = QuoteRef(market: .us, code: "us" + f[1].uppercased())
            default: continue
            }
            hits.append(QuoteHit(ref: ref, name: f[2], pinyin: f[3], kind: kind))
        }
        return hits
    }

    /// 命中排序：名字或代码完全一样 > 名字以输入开头 > 拼音首字母一样 > 其余；同档里 A 股个股 / 港股 / 美股个股在指数和基金之前。稳定
    public static func rank(_ hits: [QuoteHit], query: String) -> [QuoteHit] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        func score(_ h: QuoteHit) -> Int {
            let name = h.name.lowercased(), short = h.ref.shortCode.lowercased()
            var s = 0
            if name == q || short == q { s += 100 } else if name.hasPrefix(q) || h.pinyin.lowercased() == q { s += 60 } else if name.contains(q) || h.pinyin.lowercased().hasPrefix(q) { s += 30 }
            if h.kind.hasPrefix("GP") { s += 10 }
            return s
        }
        return hits.enumerated().sorted { score($0.element) != score($1.element) ? score($0.element) > score($1.element) : $0.offset < $1.offset }.map(\.element)
    }

    /// 这个命中和输入够像吗（搜索接口是模糊的；不像的不出行，免得别的话也冒出一行股票）
    public static func plausible(_ h: QuoteHit, query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return false }
        let name = h.name.lowercased()
        return name.contains(q) || h.ref.shortCode.lowercased() == q || h.pinyin.lowercased().hasPrefix(q) || h.ref.code.lowercased() == q
    }

    // MARK: 走势线

    /// 腾讯分时：`["0930 1363.00 1534 …", …]`，取价格；最多 `limit` 个点（均匀抽稀）
    public static func tencentMinute(_ data: Data, code: String, limit: Int = 48) -> [Double] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let d = root["data"] as? [String: Any],
              let item = d[code] as? [String: Any], let inner = item["data"] as? [String: Any], let rows = inner["data"] as? [String] else { return [] }
        return downsample(rows.compactMap { num($0.split(separator: " ").dropFirst().first.map(String.init)) }, limit)
    }

    /// 腾讯日 K：`[["2026-09-10","开","收","高","低","量"], …]`，取收盘价
    public static func tencentKline(_ data: Data, code: String, limit: Int = 30) -> [Double] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let d = root["data"] as? [String: Any], let item = d[code] as? [String: Any] else { return [] }
        let rows = (item["qfqday"] ?? item["day"]) as? [[Any]] ?? []
        return Array(rows.compactMap { ($0.count > 2 ? $0[2] as? String : nil).flatMap(num) }.suffix(limit))
    }

    /// 币安 K 线：收盘价在第 5 位
    public static func binanceKlines(_ data: Data) -> [Double] {
        guard let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[Any]] else { return [] }
        return rows.compactMap { $0.count > 4 ? num($0[4] as? String) : nil }
    }

    /// Gate K 线：收盘价在第 3 位
    public static func gateCandles(_ data: Data) -> [Double] {
        guard let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[Any]] else { return [] }
        return rows.compactMap { $0.count > 2 ? num($0[2] as? String) : nil }
    }

    static func downsample(_ v: [Double], _ limit: Int) -> [Double] {
        guard v.count > limit, limit > 1 else { return v }
        return (0..<limit).map { v[Int((Double($0) * Double(v.count - 1) / Double(limit - 1)).rounded())] }
    }
}
