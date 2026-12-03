import Foundation

/// 卡 12：搜索框里的算式。自己写的递归下降解析器，只认数字、`+ - * / × ÷ % ^ ( )` 和小数点，
/// 不用 `NSExpression`（坏输入会直接崩进程）。解析失败、除零、结果不是有限数一律返回 nil，不抛、不崩。
public enum Calculator {
    public static let maxLength = 200
    static let maxDepth = 40

    /// 算式的结果文字；不是算式（没有任何运算符）返回 nil。
    public static func evaluate(_ input: String) -> String? {
        guard let v = value(of: input) else { return nil }
        return format(v)
    }

    public static func value(of input: String) -> Double? {
        let text = normalize(input)
        guard !text.isEmpty, text.count <= maxLength else { return nil }
        var p = Parser(Array(text))
        guard let v = p.parseExpression(depth: 0), p.atEnd, p.sawOperator, v.isFinite else { return nil }
        return v
    }

    /// 卡 17 计算稿纸：可以带变量（含 `ans`）和少量函数，单个变量或数字也算结果。解析失败返回 nil。
    public static func value(of input: String, variables: [String: Double]) -> Double? {
        let text = normalize(input)
        guard !text.isEmpty, text.count <= maxLength else { return nil }
        var p = Parser(Array(text))
        p.vars = variables
        p.extended = true
        guard let v = p.parseExpression(depth: 0), p.atEnd, v.isFinite else { return nil }
        return v
    }

    /// 全角、中文符号、千分位空格归一到 ASCII
    static func normalize(_ s: String) -> String {
        var out = ""
        for ch in s {
            switch ch {
            case "×", "✕", "＊": out.append("*")
            case "÷", "／": out.append("/")
            case "＋": out.append("+")
            case "－", "−", "–": out.append("-")
            case "（": out.append("(")
            case "）": out.append(")")
            case "％": out.append("%")
            case "＾": out.append("^")
            case "。", "．": out.append(".")
            case " ", "\t", "\u{3000}": continue
            case ",", "，": out.append(",")
            default:
                if let a = ch.asciiDigitFromFullWidth { out.append(a) } else { out.append(ch) }
            }
        }
        // 0.22.0：千分位 1,234,567 → 1234567（只认三位一组，免得把「3,4」之类吃掉）
        return out.replacingOccurrences(of: #"(?<=\d),(?=\d{3}(?!\d))"#, with: "", options: .regularExpression)
    }

    /// 最多 12 位有效数字，去掉多余的 0；很大或很小用科学计数
    /// 保留 digits 位有效数字（单位换算的结果用，免得 3.10686 英里写成 3.106856…）
    public static func roundSignificant(_ v: Double, digits: Int) -> Double {
        guard v.isFinite, v != 0 else { return v }
        return Double(String(format: "%.\(max(digits, 1) - 1)e", v)) ?? v
    }

    public static func format(_ v: Double) -> String {
        if v == v.rounded(), abs(v) < 1e15 { return String(format: "%.0f", v == 0 ? 0 : v) }
        var s = String(format: "%.12g", v)
        if s.contains("e") { return s }
        if s.contains(".") { while s.hasSuffix("0") { s.removeLast() }; if s.hasSuffix(".") { s.removeLast() } }
        return s
    }

    private struct Parser {
        let c: [Character]
        var i = 0
        var sawOperator = false
        /// 刚解析完的操作数是不是单独的「N%」（不含括号、乘除）：`200-10%` 里的 `10%` 按「200 的 10%」算
        var pctLiteral = false
        /// 稿纸模式：变量表（键小写）与函数
        var vars: [String: Double] = [:]
        var extended = false
        init(_ c: [Character]) { self.c = c }
        var atEnd: Bool { i >= c.count }

        mutating func parseExpression(depth: Int) -> Double? {
            guard depth <= Calculator.maxDepth, var left = parseTerm(depth: depth) else { return nil }
            var leftPct = pctLiteral
            while i < c.count, c[i] == "+" || c[i] == "-" {
                let op = c[i]; i += 1
                guard var right = parseTerm(depth: depth) else { return nil }
                sawOperator = true
                // 0.22.0 E1：加减一个百分数 = 加减「左边的这个百分比」：200-10% = 180，200+10% = 220；10%+5% 仍是 15%
                if pctLiteral && !leftPct { right = left * right }
                left = op == "+" ? left + right : left - right
                leftPct = false
            }
            pctLiteral = false
            return left
        }

        mutating func parseTerm(depth: Int) -> Double? {
            pctLiteral = false
            guard var left = parseUnary(depth: depth) else { return nil }
            var single = pctLiteral
            defer { pctLiteral = single }
            while i < c.count, c[i] == "*" || c[i] == "/" || c[i] == "%" {
                single = false
                let op = c[i]
                // `%` 后面没有操作数时是百分号（50% = 0.5），有操作数时是取余
                if op == "%", !(i + 1 < c.count && (c[i + 1].isNumber && c[i + 1].isASCII || c[i + 1] == "(" || c[i + 1] == ".")) { break }
                i += 1
                guard let right = parseUnary(depth: depth) else { return nil }
                sawOperator = true
                switch op {
                case "*": left *= right
                case "/": guard right != 0 else { return nil }; left /= right
                default: guard right != 0 else { return nil }; left = left.truncatingRemainder(dividingBy: right)
                }
            }
            return left
        }

        /// 乘方右结合，指数可以带负号（2^-1）；一元负号作用在整个乘方上：-2^2 = -4
        mutating func parsePower(depth: Int) -> Double? {
            guard let base = parsePostfix(depth: depth) else { return nil }
            if i < c.count, c[i] == "^" {
                i += 1
                guard depth < Calculator.maxDepth, let exp = parseUnary(depth: depth + 1) else { return nil }
                sawOperator = true
                pctLiteral = false
                let r = pow(base, exp)
                return r.isFinite ? r : nil
            }
            return base
        }

        mutating func parseUnary(depth: Int) -> Double? {
            if i < c.count, c[i] == "-" || c[i] == "+" {
                let neg = c[i] == "-"; i += 1
                guard depth < Calculator.maxDepth, let v = parseUnary(depth: depth + 1) else { return nil }
                return neg ? -v : v
            }
            return parsePower(depth: depth)
        }

        mutating func parsePostfix(depth: Int) -> Double? {
            guard var v = parsePrimary(depth: depth) else { return nil }
            // 百分号：后面不是操作数才算
            while i < c.count, c[i] == "%", !(i + 1 < c.count && (c[i + 1].isNumber && c[i + 1].isASCII || c[i + 1] == "(" || c[i + 1] == ".")) {
                i += 1; v /= 100; sawOperator = true; pctLiteral = true
            }
            return v
        }

        mutating func parsePrimary(depth: Int) -> Double? {
            guard i < c.count else { return nil }
            if c[i] == "(" {
                i += 1
                guard let v = parseExpression(depth: depth + 1), i < c.count, c[i] == ")" else { return nil }
                i += 1
                pctLiteral = false
                return v
            }
            if extended, c[i].isLetter || c[i] == "_" {
                let s0 = i
                while i < c.count, c[i].isLetter || c[i].isNumber || c[i] == "_" { i += 1 }
                let name = String(c[s0..<i]).lowercased()
                if i < c.count, c[i] == "(" {
                    i += 1
                    guard let arg = parseExpression(depth: depth + 1), i < c.count, c[i] == ")" else { return nil }
                    i += 1
                    sawOperator = true
                    let r: Double?
                    switch name {
                    case "sqrt": r = arg >= 0 ? arg.squareRoot() : nil
                    case "abs": r = abs(arg)
                    case "round": r = arg.rounded()
                    case "floor": r = arg.rounded(.down)
                    case "ceil": r = arg.rounded(.up)
                    case "ln": r = arg > 0 ? log(arg) : nil
                    case "log": r = arg > 0 ? log10(arg) : nil
                    case "sin": r = sin(arg)
                    case "cos": r = cos(arg)
                    case "tan": r = tan(arg)
                    default: r = nil
                    }
                    return r
                }
                if let v = vars[name] { return v }
                switch name { case "pi": return Double.pi; case "e": return M_E; default: return nil }
            }
            let start = i
            var dots = 0
            while i < c.count, (c[i].isASCII && c[i].isNumber) || c[i] == "." {
                if c[i] == "." { dots += 1 }
                i += 1
            }
            guard i > start, dots <= 1, var v = Double(String(c[start..<i])) else { return nil }
            // 0.22.0：3万、2.5亿、10k（不改变「是不是算式」的判断）
            if i < c.count {
                switch c[i] {
                case "万": v *= 10_000; i += 1
                case "亿": v *= 100_000_000; i += 1
                case "千": v *= 1_000; i += 1
                case "k", "K", "w", "W":
                    if !(i + 1 < c.count && (c[i + 1].isLetter || c[i + 1].isNumber)) { v *= (c[i] == "k" || c[i] == "K") ? 1_000 : 10_000; i += 1 }
                default: break
                }
            }
            return v
        }
    }
}

private extension Character {
    /// 全角数字 ０-９ → ASCII
    var asciiDigitFromFullWidth: Character? {
        guard let s = unicodeScalars.first, unicodeScalars.count == 1, (0xFF10...0xFF19).contains(s.value) else { return nil }
        return Character(UnicodeScalar(s.value - 0xFF10 + 0x30)!)
    }
}
