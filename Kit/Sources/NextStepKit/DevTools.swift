import Foundation
import CryptoKit

// 卡 17（0.17.0）：选中就会处理。纯函数识别器 + 处理器，没有任何系统调用（时区、当前时间、UUID 都可注入），单测直接覆盖。
// 识别出来的处理动作排在小条第一位；识别不出来的（编码、哈希、UUID、大小写、进制）放在面板「开发者小工具」里。

/// 一种处理。rawValue 同时是遥测里的 kind（固定枚举，不含任何文字）。
public enum DevToolKind: String, CaseIterable, Sendable {
    case jsonFormat = "json_format", jsonMinify = "json_minify"
    case tsToDate = "ts_to_date", dateToTs = "date_to_ts"
    case base64Decode = "base64_decode", urlDecode = "url_decode", jwtDecode = "jwt_decode"
    case urlEncode = "url_encode", base64Encode = "base64_encode"
    case md5, sha256, uuid, upper, lower, radix
    /// 选中文字出二维码（结果是图片，不走 `DevToolRunner`）
    case qrCode = "qr_code"
    /// 0.23.0：字数统计（选中一段文字）
    case wordCount = "word_count"

    /// 「开发者小工具」里列出的处理（不依赖识别结果，任何文字都能用）
    public static let moreList: [DevToolKind] = [.wordCount, .qrCode, .urlEncode, .base64Encode, .md5, .sha256, .uuid, .upper, .lower, .radix]

    public var title: String {
        switch self {
        case .jsonFormat: L("格式化 JSON")
        case .jsonMinify: L("压缩 JSON")
        case .tsToDate: L("转成本地时间")
        case .dateToTs: L("转成时间戳")
        case .base64Decode: L("Base64 解码")
        case .urlDecode: L("URL 解码")
        case .jwtDecode: L("解析 JWT")
        case .urlEncode: L("URL 编码")
        case .base64Encode: L("Base64 编码")
        case .md5: "MD5"
        case .sha256: "SHA-256"
        case .uuid: L("生成 UUID")
        case .upper: L("转大写")
        case .lower: L("转小写")
        case .radix: L("进制转换")
        case .qrCode: L("生成二维码")
        case .wordCount: L("字数统计")
        }
    }

    /// 小条上用的短名
    public var shortTitle: String {
        switch self {
        case .jsonFormat: L("格式化")
        case .jsonMinify: L("压缩")
        case .tsToDate: L("转时间")
        case .dateToTs: L("转时间戳")
        case .base64Decode, .urlDecode: L("解码")
        case .jwtDecode: L("解析")
        case .qrCode: L("二维码")
        default: title
        }
    }

    public var symbol: String {
        switch self {
        case .jsonFormat: "curlybraces"
        case .jsonMinify: "arrow.down.right.and.arrow.up.left"
        case .tsToDate, .dateToTs: "clock"
        case .base64Decode, .urlDecode, .jwtDecode: "lock.open"
        case .urlEncode, .base64Encode: "lock"
        case .md5, .sha256: "number"
        case .uuid: "dice"
        case .upper, .lower: "textformat"
        case .radix: "number.square"
        case .qrCode: "qrcode"
        case .wordCount: "text.word.spacing"
        }
    }
}

public extension ActionID {
    static let toolPrefix = "tool:"
    /// 面板列表里的一行「开发者小工具…」，选中后把列表换成 `DevToolKind.moreList`
    static let toolsMore = ActionID(rawValue: "tool:more")

    static func tool(_ kind: DevToolKind) -> ActionID { ActionID(rawValue: toolPrefix + kind.rawValue) }

    var toolKind: DevToolKind? {
        guard rawValue.hasPrefix(Self.toolPrefix) else { return nil }
        return DevToolKind(rawValue: String(rawValue.dropFirst(Self.toolPrefix.count)))
    }
}

public struct DevToolOutput: Equatable, Sendable {
    /// 复制 / 替换用的正文
    public var primary: String
    /// 只显示、不复制的补充（时区、JWT 头、各进制）
    public var detail: String?
    /// 能不能替换原文（输入框里选中时才真的显示按钮）
    public var replaceable: Bool
    public init(primary: String, detail: String? = nil, replaceable: Bool = false) {
        self.primary = primary; self.detail = detail; self.replaceable = replaceable
    }
}

// MARK: - 识别

public enum DevToolDetector {
    /// 识别输入框里最长处理多长的文字
    public static let maxLength = 2_000_000

    /// 认出来的处理，按建议的先后排好（空 = 没认出来）。
    public static func recognize(_ raw: String) -> [DevToolKind] {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.utf8.count <= maxLength else { return [] }
        var out: [DevToolKind] = []
        if JSONTool.isWorthFormatting(t) {
            out += t.contains("\n") ? [.jsonMinify, .jsonFormat] : [.jsonFormat, .jsonMinify]
        }
        if TimeTool.timestamp(from: t) != nil { out.append(.tsToDate) }
        if TimeTool.parseDate(t) != nil, TimeTool.hasTimePart(t) { out.append(.dateToTs) }
        if JWTTool.decode(t) != nil { out.append(.jwtDecode) }
        else if Base64Tool.decode(t) != nil { out.append(.base64Decode) }
        if EncodingTool.looksPercentEncoded(t) { out.append(.urlDecode) }
        return out
    }
}

extension DevToolDetector {
    /// 把识别出来的处理排进动作列表：一般排最前；链接里的 `%XX` 解码排在第一个动作后面（打开链接仍是主线）。
    /// 二维码：链接排第 4 位（小条上看得见），其它短文字紧跟在「复制」后面。
    public static func inject(into ranking: [ActionID], text: String, enabled: Set<ToolPlugin> = Set(ToolPlugin.allCases)) -> [ActionID] {
        var out = ranking
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return out }
        let isURL = ContentClassifier.isURL(t)
        var front = 0
        for kind in recognize(t) where enabled.contains(kind.plugin) {
            let at = (kind == .urlDecode && isURL) ? min(1, out.count) : front
            out.insert(.tool(kind), at: min(at, out.count))
            if at == front { front += 1 }
        }
        // 0.23.0：选中一段较长的文字（20 字以上）时，「复制」后面多一个字数统计
        if enabled.contains(.wordcount), t.count >= 20, t.count <= WordCounter.maxLength, !isURL {
            if let c = out.firstIndex(of: .copy) { out.insert(.tool(.wordCount), at: c + 1) } else { out.append(.tool(.wordCount)) }
        }
        if enabled.contains(.qr), t.count <= QRCodeTool.maxTextLength, isURL || t.count <= 200 {
            if isURL { out.insert(.tool(.qrCode), at: min(3, out.count)) }
            else if let c = out.firstIndex(of: .copy) { out.insert(.tool(.qrCode), at: c + 1) }
            else { out.append(.tool(.qrCode)) }
        }
        return out
    }
}

// MARK: - JSON

public enum JSONTool {
    /// 对象，或有内容的数组（`[1]` 这种脚注不算）；必须真的能解析
    public static func isWorthFormatting(_ s: String) -> Bool {
        guard let f = s.first, f == "{" || f == "[", let d = s.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: d, options: []) else { return false }
        if let o = obj as? [String: Any] { return !o.isEmpty }
        if let a = obj as? [Any] { return a.count >= 2 || a.contains { $0 is [String: Any] || $0 is [Any] } }
        return false
    }

    static func isValidContainer(_ s: String) -> Bool {
        guard let f = s.first, f == "{" || f == "[", let d = s.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: d, options: []) else { return false }
        return obj is [String: Any] || obj is [Any]
    }

    /// 保持原来的键顺序和数字写法，只调整空白
    public static func format(_ input: String, indent: Int = 2) -> String? {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidContainer(s) else { return nil }
        let chars = Array(s)
        let pad: (Int) -> String = { String(repeating: " ", count: max($0, 0) * indent) }
        var out = "", depth = 0, inString = false, escaped = false, i = 0
        while i < chars.count {
            let c = chars[i]
            if inString {
                out.append(c)
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                i += 1; continue
            }
            switch c {
            case "\"": inString = true; out.append(c)
            case "{", "[":
                var j = i + 1
                while j < chars.count, chars[j].isWhitespace { j += 1 }
                if j < chars.count, (c == "{" && chars[j] == "}") || (c == "[" && chars[j] == "]") {
                    out.append(c); out.append(chars[j]); i = j
                } else {
                    depth += 1
                    out.append(c); out.append("\n"); out.append(pad(depth))
                }
            case "}", "]":
                depth -= 1
                out.append("\n"); out.append(pad(depth)); out.append(c)
            case ",": out.append(c); out.append("\n"); out.append(pad(depth))
            case ":": out.append(": ")
            default: if !c.isWhitespace { out.append(c) }
            }
            i += 1
        }
        return out
    }

    public static func minify(_ input: String) -> String? {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidContainer(s) else { return nil }
        var out = "", inString = false, escaped = false
        for c in s {
            if inString {
                out.append(c)
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                continue
            }
            if c == "\"" { inString = true; out.append(c) } else if !c.isWhitespace { out.append(c) }
        }
        return out
    }
}

// MARK: - 时间

public enum TimeTool {
    static let minSeconds: TimeInterval = 946_684_800      // 2000-01-01
    static let maxSeconds: TimeInterval = 4_102_444_800    // 2100-01-01

    /// 10 位（秒）/ 13 位（毫秒）/ 16 位（微秒）/ 19 位（纳秒）纯数字，且落在 2000～2100 年。返回纳秒数（Int64，精度够到纳秒）
    public static func nanoseconds(from text: String) -> Int64? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let factors: [Int: Int64] = [10: 1_000_000_000, 13: 1_000_000, 16: 1_000, 19: 1]
        guard let factor = factors[t.count], t.allSatisfy({ $0 >= "0" && $0 <= "9" }), let n = Int64(t) else { return nil }
        let (ns, overflow) = n.multipliedReportingOverflow(by: factor)
        guard !overflow else { return nil }
        let seconds = Double(ns) / 1e9
        guard seconds >= minSeconds, seconds < maxSeconds else { return nil }
        return ns
    }

    public static func timestamp(from text: String) -> Date? {
        nanoseconds(from: text).map { Date(timeIntervalSince1970: Double($0) / 1e9) }
    }

    static let patterns = [
        "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy/MM/dd HH:mm:ss", "yyyy/MM/dd HH:mm", "yyyy.MM.dd HH:mm:ss",
        "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy年M月d日 HH:mm:ss", "yyyy年M月d日 HH:mm", "yyyy-MM-dd", "yyyy/MM/dd",
    ]

    public static func parseDate(_ text: String, timeZone: TimeZone = .current) -> Date? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 8, t.count <= 40, t.first?.isNumber == true else { return nil }
        let inRange: (Date) -> Date? = { $0.timeIntervalSince1970 >= 0 && $0.timeIntervalSince1970 < maxSeconds ? $0 : nil }
        let iso = ISO8601DateFormatter()
        for opts: ISO8601DateFormatter.Options in [[.withInternetDateTime], [.withInternetDateTime, .withFractionalSeconds]] {
            iso.formatOptions = opts
            if let d = iso.date(from: t) { return inRange(d) }
        }
        for p in patterns {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = timeZone; f.dateFormat = p
            f.isLenient = false
            if let d = f.date(from: t), f.string(from: d) == t { return inRange(d) }
        }
        return nil
    }

    /// 带时间部分才算「日期时间」（光是一个日期留给加日程）
    static func hasTimePart(_ t: String) -> Bool { t.contains(":") }

    public static func format(_ d: Date, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = timeZone; f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.string(from: d)
    }

    /// 「UTC+08:00 (Asia/Shanghai)」
    public static func zoneLabel(_ tz: TimeZone, at d: Date = Date()) -> String {
        let s = tz.secondsFromGMT(for: d)
        let sign = s < 0 ? "-" : "+"
        let a = abs(s)
        return String(format: "UTC%@%02d:%02d (%@)", sign, a / 3600, (a % 3600) / 60, tz.identifier)
    }
}

// MARK: - 编码

public enum Base64Tool {
    static func isHex(_ s: String) -> Bool { s.allSatisfy { $0.isHexDigit } }

    /// 严格校验 + 解出来必须是可读 UTF-8。普通英文单词、纯十六进制（哈希）、带空格的句子都不算。
    public static func decode(_ input: String) -> String? {
        var t = input.trimmingCharacters(in: .whitespacesAndNewlines)
        t = t.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
        guard t.count >= 8, t.count % 4 == 0, !t.contains(" ") else { return nil }
        let std = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=")
        let url = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_=")
        guard Set(t).isSubset(of: std) || Set(t).isSubset(of: url) else { return nil }
        let body = t.replacingOccurrences(of: "=", with: "")
        guard t.hasSuffix("=") || !t.contains("="), !body.contains("="), t.count - body.count <= 2 else { return nil }
        // 全小写字母（普通单词）、纯十六进制（哈希）不算
        if body.allSatisfy({ $0 >= "a" && $0 <= "z" }) || isHex(body) { return nil }
        let fixed = t.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let data = Data(base64Encoded: fixed), !data.isEmpty, let s = String(data: data, encoding: .utf8) else { return nil }
        let bad = s.unicodeScalars.contains { sc in
            sc.value == 0xFFFD || (sc.value < 0x20 && sc != "\n" && sc != "\r" && sc != "\t") || sc.value == 0x7F
        }
        return bad ? nil : s
    }

    public static func encode(_ s: String) -> String { Data(s.utf8).base64EncodedString() }

    /// JWT 用：base64url、可以不带补位
    static func decodeURLSafe(_ seg: String) -> Data? {
        var s = seg.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard !s.isEmpty, s.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "+" || $0 == "/" }) else { return nil }
        while s.count % 4 != 0 { s += "=" }
        return Data(base64Encoded: s)
    }
}

public enum EncodingTool {
    /// 含 `%XX`，并且解码后确实不一样、仍是合法文字
    public static func looksPercentEncoded(_ t: String) -> Bool {
        guard t.range(of: "%[0-9A-Fa-f]{2}", options: .regularExpression) != nil, !t.contains(" "),
              let decoded = t.removingPercentEncoding else { return false }
        return decoded != t
    }

    static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    public static func urlEncode(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: unreserved) ?? s }
    public static func urlDecode(_ s: String) -> String? { s.removingPercentEncoding }

    public static func hex(_ d: some Sequence<UInt8>) -> String { d.map { String(format: "%02x", $0) }.joined() }
    public static func md5(_ s: String) -> String { hex(Insecure.MD5.hash(data: Data(s.utf8))) }
    public static func sha256(_ s: String) -> String { hex(SHA256.hash(data: Data(s.utf8))) }
}

// MARK: - JWT

public enum JWTTool {
    public struct Decoded: Equatable, Sendable {
        public var header: String
        public var payload: String
        /// exp / iat / nbf 转成本地时间的几行
        public var times: [String]
    }

    /// 只解头和载荷，不验签
    public static func decode(_ input: String, timeZone: TimeZone = .current, now: Date = Date()) -> Decoded? {
        let t = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.contains(" "), !t.contains("\n") else { return nil }
        let parts = t.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let hd = Base64Tool.decodeURLSafe(parts[0]), let pd = Base64Tool.decodeURLSafe(parts[1]),
              let hs = String(data: hd, encoding: .utf8), let ps = String(data: pd, encoding: .utf8),
              let h = (try? JSONSerialization.jsonObject(with: hd)) as? [String: Any], h["alg"] != nil || h["typ"] != nil,
              let p = (try? JSONSerialization.jsonObject(with: pd)) as? [String: Any] else { return nil }
        var times: [String] = []
        for key in ["iat", "nbf", "exp"] {
            guard let n = (p[key] as? NSNumber)?.doubleValue else { continue }
            let d = Date(timeIntervalSince1970: n)
            var line = "\(key)  \(TimeTool.format(d, timeZone: timeZone))"
            if key == "exp", d < now { line += "  " + L("已过期") }
            times.append(line)
        }
        return Decoded(header: JSONTool.format(hs) ?? hs, payload: JSONTool.format(ps) ?? ps, times: times)
    }
}

// MARK: - 处理

public enum DevToolRunner {
    /// 跑一种处理；这段文字没法这样处理返回 nil
    public static func run(_ kind: DevToolKind, text raw: String, timeZone: TimeZone = .current, now: Date = Date(),
                           uuid: () -> UUID = UUID.init) -> DevToolOutput? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .jsonFormat: return JSONTool.format(t).map { DevToolOutput(primary: $0, replaceable: true) }
        case .jsonMinify: return JSONTool.minify(t).map { DevToolOutput(primary: $0, replaceable: true) }
        case .tsToDate:
            guard let d = TimeTool.timestamp(from: t) else { return nil }
            let utc = TimeTool.format(d, timeZone: TimeZone(identifier: "UTC")!)
            return DevToolOutput(primary: TimeTool.format(d, timeZone: timeZone), detail: TimeTool.zoneLabel(timeZone, at: d) + "\nUTC  " + utc, replaceable: true)
        case .dateToTs:
            guard let d = TimeTool.parseDate(t, timeZone: timeZone) else { return nil }
            let s = Int(d.timeIntervalSince1970)
            return DevToolOutput(primary: String(s), detail: L("毫秒") + "  " + String(s * 1000) + "\n" + TimeTool.zoneLabel(timeZone, at: d), replaceable: true)
        case .base64Decode: return Base64Tool.decode(t).map { DevToolOutput(primary: $0, replaceable: true) }
        case .urlDecode: return EncodingTool.urlDecode(t).map { DevToolOutput(primary: $0, replaceable: true) }
        case .jwtDecode:
            guard let j = JWTTool.decode(t, timeZone: timeZone, now: now) else { return nil }
            return DevToolOutput(primary: j.payload, detail: "Header\n" + j.header + (j.times.isEmpty ? "" : "\n\n" + j.times.joined(separator: "\n")))
        case .urlEncode: return t.isEmpty ? nil : DevToolOutput(primary: EncodingTool.urlEncode(raw), replaceable: true)
        case .base64Encode: return t.isEmpty ? nil : DevToolOutput(primary: Base64Tool.encode(raw), replaceable: true)
        case .md5: return t.isEmpty ? nil : DevToolOutput(primary: EncodingTool.md5(raw))
        case .sha256: return t.isEmpty ? nil : DevToolOutput(primary: EncodingTool.sha256(raw))
        case .uuid: return DevToolOutput(primary: uuid().uuidString.lowercased())
        case .upper: return t.isEmpty ? nil : DevToolOutput(primary: raw.uppercased(), replaceable: true)
        case .lower: return t.isEmpty ? nil : DevToolOutput(primary: raw.lowercased(), replaceable: true)
        case .radix:
            guard let n = Radix.parse(t) else { return nil }
            return DevToolOutput(primary: Radix.describe(n))
        case .qrCode: return nil
        case .wordCount:
            guard !t.isEmpty, t.count <= WordCounter.maxLength else { return nil }
            let st = WordCounter.count(raw)
            func n(_ x: Int) -> String { Fmt.grouped(Double(x), maxDecimals: 0) }
            return DevToolOutput(primary: L("%@ 字", n(st.total)),
                                 detail: L("中文 %1$@ · 英文词 %2$@\n字符 %3$@（不含空格 %4$@）\n%5$@ 行 · %6$@ 段", n(st.han), n(st.words), n(st.chars), n(st.charsNoSpace), n(st.lines), n(st.paragraphs)))
        }
    }
}

public enum Radix {
    /// 十进制整数，或带 0x / 0b / 0o 前缀；允许负号和下划线分隔
    public static func parse(_ s: String) -> Int? {
        var t = s.lowercased().replacingOccurrences(of: "_", with: "")
        var neg = false
        if t.hasPrefix("-") { neg = true; t.removeFirst() }
        guard !t.isEmpty else { return nil }
        let value: Int?
        if t.hasPrefix("0x") { value = Int(t.dropFirst(2), radix: 16) }
        else if t.hasPrefix("0b") { value = Int(t.dropFirst(2), radix: 2) }
        else if t.hasPrefix("0o") { value = Int(t.dropFirst(2), radix: 8) }
        else { value = t.allSatisfy({ $0 >= "0" && $0 <= "9" }) ? Int(t) : nil }
        guard let v = value else { return nil }
        return neg ? -v : v
    }

    public static func describe(_ n: Int) -> String {
        let sign = n < 0 ? "-" : ""
        let a = n.magnitude
        return "DEC  \(n)\nHEX  \(sign)0x\(String(a, radix: 16, uppercase: true))\nBIN  \(sign)0b\(String(a, radix: 2))\nOCT  \(sign)0o\(String(a, radix: 8))"
    }
}
