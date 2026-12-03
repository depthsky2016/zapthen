import Foundation

// 0.22.0 H1：小工具一句话的输入归一层。
// 以前每个工具各写一套整句正则，连接词按「先列先匹配」切分，「换多少 / 合多少 / 兑多少」这类说法整句失败；中文数字、千分位、口语壳也各管各的。
// 这里在 ToolParser 前面统一做四件事（纯字符串，没有任何系统调用）：
//   ① 剥口语壳（「帮我算一下」「大概」「吧」「谢谢」）
//   ② 千分位去逗号（1,234 → 1234）
//   ③ 连接词统一（「换多少 / 合多少 / 兑换多少 / 能换多少」→「换成」）
//   ④ 中文数字转阿拉伯数字（八折 → 8折，三天后 → 3天后，一万日元 → 1万日元，三百万 → 300万，八五折 → 8.5折）
// 解析顺序是「先试原句、不行再试归一后的句子」，所以「五一」「十一」这类节日名不会被误改。

public enum QueryNormalizer {
    public static func normalize(_ raw: String) -> String {
        var s = Norm.halfWidth(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        s = stripShell(s)
        s = thousands(s)
        s = unifyConnectors(s)
        s = chineseNumbers(s)
        return s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: ① 口语壳

    private static let leadingShell = try! NSRegularExpression(pattern: #"^(?:请问一下|请问|请你|请|麻烦你|麻烦|帮我|帮忙|给我|我想知道|我想问一下|我想问|我想算一下|我想算|告诉我|你知道)\s*(?:一下)?\s*(?:算一下|算算|算下|查一下|查查|查下|看一下|看看|换算一下|换算|转换一下|计算一下|算)?(?![器])\s*"#)
    private static let leadingVerb = try! NSRegularExpression(pattern: #"^(?:算一下|算算|算下|查一下|查查|查下|看一下|看看|换算一下|换算|转换一下|计算一下)\s*"#)
    private static let leadingHedge = try! NSRegularExpression(pattern: #"^(?:大概|大约|差不多|约莫|约)\s*"#)
    private static let trailingShell = try! NSRegularExpression(pattern: #"\s*(?:吧|呢|啊|呀|哦|啦|呗|嘛|吗|么|谢谢|谢了)?[。.!！~～,，]*\s*$"#)

    static func stripShell(_ text: String) -> String {
        var s = text
        func apply(_ re: NSRegularExpression) {
            let r = NSRange(s.startIndex..., in: s)
            if let m = re.firstMatch(in: s, range: r), m.range.length > 0, let rr = Range(m.range, in: s), rr.upperBound < s.endIndex { s.removeSubrange(rr) }
        }
        apply(leadingShell)
        apply(leadingVerb)
        apply(leadingHedge)
        // 句中的「大概 / 大约」也剥掉（「100欧元大概多少钱」）
        s = s.replacingOccurrences(of: #"(?<=[^\d.])(?:大概|大约|差不多)(?=\s*(?:多少|等于|能|是))"#, with: "", options: .regularExpression)
        let r = NSRange(s.startIndex..., in: s)
        if let m = trailingShell.firstMatch(in: s, range: r), m.range.length > 0, let rr = Range(m.range, in: s), rr.lowerBound > s.startIndex { s.removeSubrange(rr) }
        return s
    }

    // MARK: ② 千分位

    private static let groupedNumber = try! NSRegularExpression(pattern: #"(?<![\d,.])\d{1,3}(?:,\d{3})+(?:\.\d+)?(?![\d])"#)

    static func thousands(_ text: String) -> String {
        let ns = text as NSString
        var out = text
        for m in groupedNumber.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            guard let r = Range(m.range, in: out) else { continue }
            out.replaceSubrange(r, with: out[r].replacingOccurrences(of: ",", with: ""))
        }
        return out
    }

    // MARK: ③ 连接词

    /// 「换 / 兑 / 合 / 折合 / 转 / 换算 / 变成 / 相当于 + 多少」→「换成」。「多少」后面还有内容才改（尾巴上的「多少」留给各工具自己剥）
    private static let connectorMany = try! NSRegularExpression(pattern: #"(?:能|可以|可|要)?(?:兑换|换算|转换|折合|相当于|变成|换|兑|合|转)(?:成|为|到)?\s*(?:多少|几)(?:钱|块钱|块)?(?=\s*[^\s?？。.!！])"#)

    static func unifyConnectors(_ text: String) -> String {
        let ns = text as NSString
        var out = text
        for m in connectorMany.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            guard let r = Range(m.range, in: out) else { continue }
            out.replaceSubrange(r, with: " 换成 ")
        }
        return out
    }

    // MARK: ④ 中文数字

    private static let digitValue: [Character: Int] = ["零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
    // 「点」只在后面跟小数位时才算小数点（三点五）；「下午三点」「三点五十」里的点是钟点，不算
    private static let runRx = try! NSRegularExpression(pattern: #"[零〇一二两三四五六七八九十百千万亿]+(?:点[零〇一二两三四五六七八九]+(?![十分刻半])(?:万|亿)?)?"#)
    /// 数字后面跟这些字，说明它是个数量（单个数字也转：一个月、两周、三天、八折、五块）
    private static let measure: Set<Character> = ["天", "日", "周", "月", "年", "岁", "号", "折", "块", "元", "个", "倍", "斤", "两", "尺", "寸", "里", "亩", "米", "吨", "克", "升", "度", "点", "时", "分", "秒", "%", "％", "公", "平", "厘", "毫", "立", "磅", "盎", "小", "星", "美", "欧", "英", "日", "港", "韩", "人", "加", "澳", "新", "泰", "台"]

    static func chineseNumbers(_ text: String) -> String {
        let chars = Array(text)
        let ns = text as NSString
        var out = text
        for m in runRx.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            guard let r = Range(m.range, in: out) else { continue }
            let run = String(out[r])
            let after = out[r.upperBound...].first
            _ = chars
            // 「三百万三十年」：万 / 亿 后面跟一个不到一百、带「十」的小段，且后面是年月日这类量词，是两个数（300万 + 30年），不是 3000030
            if let w = run.lastIndex(where: { $0 == "万" || $0 == "亿" }), run.index(after: w) < run.endIndex {
                let rest = String(run[run.index(after: w)...])
                if rest.count >= 2, rest.contains("十"), !rest.contains("百"), !rest.contains("千"), let a = after, "年月天岁号期个".contains(a),
                   let head = convertRun(String(run[...w]), next: nil), let tail = convertRun(rest, next: after) {
                    out.replaceSubrange(r, with: head + tail)
                    continue
                }
            }
            guard let converted = convertRun(run, next: after) else { continue }
            out.replaceSubrange(r, with: converted)
        }
        return out
    }

    /// 一段连续的中文数字 → 阿拉伯数字写法；不该转的（词的一部分、不是数量）返回 nil
    static func convertRun(_ run: String, next: Character?) -> String? {
        let cs = Array(run)
        guard let first = cs.first, digitValue[first] != nil || first == "十" else { return nil }
        let hasUnit = cs.contains { "十百千万亿".contains($0) }
        let hasPoint = cs.contains("点")
        let followedByMeasure = next.map { measure.contains($0) } ?? false
        // 光是几个数字字（五一、三八、二零）：后面不是量词就不动
        if !hasUnit && !hasPoint && !followedByMeasure { return nil }
        // 一个孤零零的「十」不是数
        if run == "十" && !followedByMeasure { return nil }
        if hasPoint { return convertDecimal(cs) }
        // 八五折 / 九五折：两位数字 + 折 = x.y 折
        if !hasUnit, cs.count == 2, next == "折", let a = digitValue[cs[0]], let b = digitValue[cs[1]] { return "\(a).\(b)" }
        // 二零二六年：纯数字字连写按位拼
        if !hasUnit, cs.count >= 2 { return cs.compactMap { digitValue[$0] }.map(String.init).joined() }
        guard let v = parseInteger(cs) else { return nil }
        let hasWan = cs.contains("万"), hasYi = cs.contains("亿")
        if hasYi, v % 100_000_000 == 0 { return "\(v / 100_000_000)亿" }
        if (hasWan || hasYi), v % 10_000 == 0 { return "\(v / 10_000)万" }
        return String(v)
    }

    private static func convertDecimal(_ cs: [Character]) -> String? {
        // 三点五 / 一点五万
        guard let p = cs.firstIndex(of: "点") else { return nil }
        let intPart = Array(cs[..<p])
        var rest = Array(cs[(p + 1)...])
        var scale = ""
        if let l = rest.last, l == "万" || l == "亿" { scale = String(l); rest.removeLast() }
        guard !rest.isEmpty, rest.allSatisfy({ digitValue[$0] != nil }) else { return nil }
        let ip: Int
        if intPart.isEmpty { ip = 0 } else if let v = parseInteger(intPart) ?? (intPart.allSatisfy({ digitValue[$0] != nil }) ? intPart.compactMap({ digitValue[$0] }).reduce(0, { $0 * 10 + $1 }) : nil) { ip = v } else { return nil }
        return "\(ip)." + rest.compactMap { digitValue[$0] }.map(String.init).joined() + scale
    }

    /// 「三百五十」350、「一百零五」105、「两千三」2300（口语：末位数字是上一个单位的下一位）、「三万五」35000
    static func parseInteger(_ cs: [Character]) -> Int? {
        if cs.isEmpty { return nil }
        // 按 亿 / 万 切段
        func section(_ part: ArraySlice<Character>) -> Int? {
            if part.isEmpty { return 0 }
            var total = 0, cur = 0, lastUnit = 0, sawZeroAfterUnit = false, pendingDigit = false
            for c in part {
                if let d = digitValue[c] {
                    if d == 0 { if lastUnit > 0 { sawZeroAfterUnit = true }; pendingDigit = false; continue }
                    cur = d; pendingDigit = true
                } else if c == "十" || c == "百" || c == "千" {
                    let u = c == "十" ? 10 : (c == "百" ? 100 : 1000)
                    total += (cur == 0 ? (u == 10 ? 1 : 0) : cur) * u
                    if cur == 0 && u != 10 { return nil }
                    cur = 0; lastUnit = u; sawZeroAfterUnit = false; pendingDigit = false
                } else { return nil }
            }
            if pendingDigit || cur > 0 {
                // 口语省略：一百五 = 150，两千五 = 2500；中间有「零」就是个位（一百零五 = 105）
                if lastUnit >= 100 && !sawZeroAfterUnit { total += cur * (lastUnit / 10) } else { total += cur }
            }
            return total
        }
        var rest = ArraySlice(cs)
        var value = 0
        if let y = rest.lastIndex(of: "亿") {
            guard let a = section(rest[rest.startIndex..<y]) else { return nil }
            value += (rest[rest.startIndex..<y].isEmpty ? 1 : a) * 100_000_000
            rest = rest[(y + 1)...]
            // 三亿五：末尾单个数字 = 千万位
            if rest.count == 1, let d = digitValue[rest[rest.startIndex]], d > 0, !rest.contains("万") { value += d * 10_000_000; return value }
        }
        if let w = rest.lastIndex(of: "万") {
            guard let a = section(rest[rest.startIndex..<w]) else { return nil }
            value += (rest[rest.startIndex..<w].isEmpty ? 1 : a) * 10_000
            rest = rest[(w + 1)...]
            if rest.count == 1, let d = digitValue[rest[rest.startIndex]], d > 0 { value += d * 1_000; return value }
        }
        guard let tail = section(rest) else { return nil }
        return value + tail
    }
}

// MARK: - 共享槽位

/// 0.22.0 H1：几个工具共用的槽位抽取——「数字 + 量级词」「金额 + 币种」。
enum Slots {
    /// 开头的「12」「1.5万」「3k」→ (数值, 剩下的文字)
    static func leadingNumber(_ s: String) -> (value: Double, rest: String)? {
        guard let g = Rx.first(#"^\s*(\d[\d,]*(?:\.\d+)?|\.\d+)\s*(万|千|亿|k|w)?(?![a-z])\s*(.*)$"#, s), let numText = g[1], let n = Num.parse(numText) else { return nil }
        return (n * Num.scale(g[2]), (g[3] ?? "").trimmingCharacters(in: .whitespaces))
    }

    /// 「人民币100换美元」「美元 100」→ 改写成「100 人民币 换美元」（币种名在数字前面的说法）
    static func moveLeadingCurrency(_ s: String) -> String {
        guard let g = Rx.first(#"^\s*([^\d\s.$€£¥￥]{1,6}?)\s*(\d[\d,]*(?:\.\d+)?)\s*(万|千|亿|k|w)?\s*(.*)$"#, s), let name = g[1], let num = g[2],
              FXTool.currency(name) != nil else { return s }
        return num + (g[3] ?? "") + " " + name + " " + (g[4] ?? "")
    }
}
