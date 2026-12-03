import Foundation
import CryptoKit

// 0.24.0 H5 / A5：开发者工具并进小工具引擎。
// 以前它们只在「选中一段文字」时出现在小条上，不选中文字就用不了。现在：
//   ① 窗口里有「开发者工具」，带粘贴区：选一种处理，把文字贴进去，结果立刻出来；
//   ② 面板里支持前缀命令：`uuid`、`md5 文字`、`base64 文字`、`二维码 文字`、`json {…}`、`驼峰 user name`…；
//   ③ 结果走 0.22.0 的结果值模型（回车复制纯结果，⇧回车带说明），JSON 出错时写清第几行第几列和原因（A24）；
//   ④ 命名风格互转（A25）：camelCase / snake_case / kebab-case / PascalCase / CONSTANT_CASE。
// 每一种处理仍属于原来的小工具插件（JSON / 编码 / 哈希 / UUID / 大小写 / 进制 / 二维码）：没加载的那一种既不解析也不出现。

enum DevOp: String, CaseIterable, Sendable {
    case jsonFormat, jsonMinify, base64Encode, base64Decode, urlEncode, urlDecode, jwt
    case md5, sha1, sha256, sha512, uuid
    case upper, lower, camel, snake, kebab, pascal, constant
    case radix, qr

    var plugin: ToolPlugin {
        switch self {
        case .jsonFormat, .jsonMinify: .json
        case .base64Encode, .base64Decode, .urlEncode, .urlDecode, .jwt: .encoding
        case .md5, .sha1, .sha256, .sha512: .hash
        case .uuid: .uuid
        case .upper, .lower, .camel, .snake, .kebab, .pascal, .constant: .textCase
        case .radix: .radix
        case .qr: .qr
        }
    }

    var title: String {
        switch self {
        case .jsonFormat: L("格式化 JSON")
        case .jsonMinify: L("压缩 JSON")
        case .base64Encode: L("Base64 编码")
        case .base64Decode: L("Base64 解码")
        case .urlEncode: L("URL 编码")
        case .urlDecode: L("URL 解码")
        case .jwt: L("解析 JWT")
        case .md5: "MD5"
        case .sha1: "SHA-1"
        case .sha256: "SHA-256"
        case .sha512: "SHA-512"
        case .uuid: L("生成 UUID")
        case .upper: L("转大写")
        case .lower: L("转小写")
        case .camel: "camelCase"
        case .snake: "snake_case"
        case .kebab: "kebab-case"
        case .pascal: "PascalCase"
        case .constant: "CONSTANT_CASE"
        case .radix: L("进制转换")
        case .qr: L("生成二维码")
        }
    }

    var needsText: Bool { self != .uuid }

    /// 遥测里的「工具类型」：七个固定词，不含任何内容
    var telemetryType: String {
        switch plugin {
        case .json: "json"
        case .encoding: "encoding"
        case .hash: "hash"
        case .uuid: "uuid"
        case .textCase: "case"
        case .radix: "radix"
        default: "qr"
        }
    }
}

/// 一条 JSON 的错误位置（A24）
struct JSONProblem: Equatable {
    let line: Int
    let column: Int
    let reason: String
    var message: String { L("第 %1$@ 行第 %2$@ 列：%3$@", String(line), String(column), reason) }
}

/// 严格 JSON 检查：只为了说清楚错在哪，不生成任何值。位置按 Unicode 字符计，行列都从 1 数起。
enum JSONDiagnose {
    private struct Failure: Error { let at: Int; let reason: String }

    static func check(_ text: String) -> JSONProblem? {
        let s = Array(text.unicodeScalars)
        var i = 0
        func fail(_ reason: String, at: Int? = nil) -> Failure { Failure(at: at ?? i, reason: reason) }
        func skipWS() { while i < s.count, s[i] == " " || s[i] == "\n" || s[i] == "\t" || s[i] == "\r" { i += 1 } }
        func isDigit(_ c: Unicode.Scalar) -> Bool { c.value >= 48 && c.value <= 57 }
        func isHex(_ c: Unicode.Scalar) -> Bool { isDigit(c) || (c.value >= 65 && c.value <= 70) || (c.value >= 97 && c.value <= 102) }
        func isLetter(_ c: Unicode.Scalar) -> Bool { (c.value >= 65 && c.value <= 90) || (c.value >= 97 && c.value <= 122) }
        func shown(_ c: Unicode.Scalar) -> String { c == "\n" ? "\\n" : String(c) }

        func parseString() throws {
            let start = i
            i += 1
            while i < s.count {
                let c = s[i]
                if c == "\"" { i += 1; return }
                if c == "\n" || c == "\r" { throw fail(L("字符串里不能直接换行，换行要写成转义字符")) }
                if c.value < 0x20 { throw fail(L("字符串里不能直接放控制字符，要先转义")) }
                if c == "\\" {
                    i += 1
                    guard i < s.count else { break }
                    let e = s[i]
                    if "\"\\/bfnrt".unicodeScalars.contains(e) { i += 1; continue }
                    if e == "u" {
                        for k in 1...4 { guard i + k < s.count, isHex(s[i + k]) else { throw fail(L("转义 u 后面要跟 4 位十六进制数"), at: min(i + k, s.count - 1)) } }
                        i += 5; continue
                    }
                    throw fail(L("不合法的转义「%@」", "\\" + shown(e)))
                }
                i += 1
            }
            throw fail(L("字符串没有结束的双引号"), at: start)
        }

        func parseNumber() throws {
            if s[i] == "+" { throw fail(L("数字前面不能写加号")) }
            if s[i] == "-" { i += 1; guard i < s.count, isDigit(s[i]) else { throw fail(L("负号后面要有数字")) } }
            if s[i] == "0" {
                i += 1
                if i < s.count, isDigit(s[i]) { throw fail(L("数字不能以 0 开头")) }
            } else { while i < s.count, isDigit(s[i]) { i += 1 } }
            if i < s.count, s[i] == "." {
                i += 1
                guard i < s.count, isDigit(s[i]) else { throw fail(L("小数点后面要有数字")) }
                while i < s.count, isDigit(s[i]) { i += 1 }
            }
            if i < s.count, s[i] == "e" || s[i] == "E" {
                i += 1
                if i < s.count, s[i] == "+" || s[i] == "-" { i += 1 }
                guard i < s.count, isDigit(s[i]) else { throw fail(L("指数 e 后面要有数字")) }
                while i < s.count, isDigit(s[i]) { i += 1 }
            }
        }

        func parseValue(_ depth: Int) throws {
            guard depth < 512 else { throw fail(L("嵌套太深了")) }
            skipWS()
            guard i < s.count else { throw fail(L("JSON 在这里意外结束，缺少一个值")) }
            let c = s[i]
            switch c {
            case "{": try parseObject(depth)
            case "[": try parseArray(depth)
            case "\"": try parseString()
            case "-", "+", ".":
                if c == "." { throw fail(L("小数点前面要有数字")) }
                try parseNumber()
            case "'": throw fail(L("字符串要用英文双引号，不能用单引号"))
            case "/": throw fail(L("JSON 不支持注释"))
            case ",", "]", "}", ":": throw fail(L("这里缺少一个值"))
            default:
                if isDigit(c) { try parseNumber(); return }
                if isLetter(c) {
                    var j = i
                    while j < s.count, isLetter(s[j]) { j += 1 }
                    let word = String(String.UnicodeScalarView(s[i..<j]))
                    if ["true", "false", "null"].contains(word) { i = j; return }
                    throw fail(L("这里不是合法的值：JSON 里只有 true、false、null，要小写"))
                }
                throw fail(L("这里不该出现「%@」", shown(c)))
            }
        }

        func parseArray(_ depth: Int) throws {
            i += 1
            skipWS()
            if i < s.count, s[i] == "]" { i += 1; return }
            var lastComma: Int?
            while true {
                skipWS()
                if i < s.count, s[i] == "]", let comma = lastComma { throw fail(L("末尾多了一个逗号，去掉它"), at: comma) }
                try parseValue(depth + 1)
                skipWS()
                guard i < s.count else { throw fail(L("JSON 在这里意外结束，缺少右方括号")) }
                if s[i] == "," { lastComma = i; i += 1; continue }
                if s[i] == "]" { i += 1; return }
                if s[i] == "\"" || s[i] == "{" || s[i] == "[" || isDigit(s[i]) || s[i] == "-" || isLetter(s[i]) { throw fail(L("两项之间缺少逗号")) }
                throw fail(L("这里不该出现「%@」，数组里的项用逗号隔开，最后要有 ]", shown(s[i])))
            }
        }

        func parseObject(_ depth: Int) throws {
            i += 1
            skipWS()
            if i < s.count, s[i] == "}" { i += 1; return }
            var lastComma: Int?
            while true {
                skipWS()
                guard i < s.count else { throw fail(L("JSON 在这里意外结束，缺少右花括号")) }
                if s[i] == "}", let comma = lastComma { throw fail(L("末尾多了一个逗号，去掉它"), at: comma) }
                if s[i] == "'" { throw fail(L("键要用英文双引号，不能用单引号")) }
                if s[i] != "\"" {
                    if isLetter(s[i]) || isDigit(s[i]) { throw fail(L("键要用英文双引号包起来")) }
                    throw fail(L("这里应该是用双引号包起来的键，不该出现「%@」", shown(s[i])))
                }
                try parseString()
                skipWS()
                guard i < s.count else { throw fail(L("JSON 在这里意外结束，键后面缺少冒号")) }
                guard s[i] == ":" else { throw fail(L("键后面缺少冒号")) }
                i += 1
                try parseValue(depth + 1)
                skipWS()
                guard i < s.count else { throw fail(L("JSON 在这里意外结束，缺少右花括号")) }
                if s[i] == "," { lastComma = i; i += 1; continue }
                if s[i] == "}" { i += 1; return }
                if s[i] == "\"" { throw fail(L("两项之间缺少逗号")) }
                throw fail(L("这里不该出现「%@」，键值对之间用逗号隔开，最后要有 }", shown(s[i])))
            }
        }

        do {
            try parseValue(0)
            skipWS()
            if i < s.count { throw fail(L("JSON 已经结束了，后面还有多余的内容")) }
            return nil
        } catch let f as Failure {
            let at = min(f.at, s.count)
            var line = 1, lineStart = 0
            for k in 0..<at where s[k] == "\n" { line += 1; lineStart = k + 1 }
            return JSONProblem(line: line, column: at - lineStart + 1, reason: f.reason)
        } catch { return nil }
    }
}

/// 命名风格互转（A25）
enum CaseStyle {
    /// 拆词：非字母数字当分隔；小写 / 数字后面接大写、连续大写后面接「大写 + 小写」处各断一次（userID → user, ID；HTTPServer → HTTP, Server）
    static func words(_ line: String) -> [String] {
        var out: [String] = []
        var cur = ""
        let cs = Array(line)
        func flush() { if !cur.isEmpty { out.append(cur); cur = "" } }
        for (k, c) in cs.enumerated() {
            guard c.isLetter || c.isNumber else { flush(); continue }
            if c.isUppercase, !cur.isEmpty {
                let prev = cs[k - 1]
                let nextLower = k + 1 < cs.count && cs[k + 1].isLowercase
                if prev.isLowercase || prev.isNumber || (prev.isUppercase && nextLower) { flush() }
            }
            cur.append(c)
        }
        flush()
        return out
    }

    static func capitalized(_ w: String) -> String { w.prefix(1).uppercased() + w.dropFirst().lowercased() }

    static func convert(_ op: DevOp, _ text: String) -> String {
        text.components(separatedBy: "\n").map { line in
            let ws = words(line)
            switch op {
            case .camel: return ws.enumerated().map { $0.offset == 0 ? $0.element.lowercased() : capitalized($0.element) }.joined()
            case .pascal: return ws.map(capitalized).joined()
            case .snake: return ws.map { $0.lowercased() }.joined(separator: "_")
            case .kebab: return ws.map { $0.lowercased() }.joined(separator: "-")
            case .constant: return ws.map { $0.uppercased() }.joined(separator: "_")
            case .upper: return line.uppercased()
            default: return line.lowercased()
            }
        }.joined(separator: "\n")
    }
}

enum DevTool {
    static let maxLength = 200_000

    // MARK: 表单

    static func loadedOps(_ ctx: ToolContext) -> [DevOp] { DevOp.allCases.filter { ctx.enabled.contains($0.plugin) } }

    static func defaults(_ ctx: ToolContext) -> [String: String] {
        ["op": (loadedOps(ctx).first ?? .jsonFormat).rawValue, "text": "", "count": "1", "upper": "0", "dash": "1", "seed": "0"]
    }

    static func fields(_ v: [String: String], _ ctx: ToolContext) -> [ToolField] {
        let ops = loadedOps(ctx)
        let others = ops.filter { $0 != .uuid }.map(\.rawValue)
        return [
            ToolField("op", L("做什么"), .choice(ops.map { ToolChoice($0.rawValue, $0.title) })),
            ToolField("text", L("文字"), .multiline, placeholder: L("把要处理的文字贴到这里"), visibleWhen: ["op": others]),
            ToolField("count", L("要几个"), .number, suffix: L("个（最多 100）"), visibleWhen: ["op": ["uuid"]]),
            ToolField("upper", L("字母"), .choice([ToolChoice("0", L("小写")), ToolChoice("1", L("大写"))]), visibleWhen: ["op": ["uuid"]]),
            ToolField("dash", L("横线"), .choice([ToolChoice("1", L("带横线")), ToolChoice("0", L("去掉横线"))]), visibleWhen: ["op": ["uuid"]]),
            ToolField("seed", "", .roll, visibleWhen: ["op": ["uuid"]]),
        ]
    }

    // MARK: 计算

    static func hex(_ d: some Sequence<UInt8>) -> String { d.map { String(format: "%02x", $0) }.joined() }

    /// 种子 → v4 UUID（和随机工具同一个 SplitMix64，所以同一个 seed 永远得到同一串，单测可复现）
    static func uuids(seed: UInt64, count: Int, upper: Bool, dash: Bool) -> [String] {
        var rng = RandomTool.Rng(state: seed)
        return (0..<count).map { _ in
            var bytes = [UInt8](repeating: 0, count: 16)
            for half in 0..<2 {
                var x = rng.next()
                for k in 0..<8 { bytes[half * 8 + k] = UInt8(x & 0xFF); x >>= 8 }
            }
            bytes[6] = (bytes[6] & 0x0F) | 0x40
            bytes[8] = (bytes[8] & 0x3F) | 0x80
            let h = hex(bytes)
            let parts = [0..<8, 8..<12, 12..<16, 16..<20, 20..<32].map { r -> String in
                let a = h.index(h.startIndex, offsetBy: r.lowerBound), b = h.index(h.startIndex, offsetBy: r.upperBound)
                return String(h[a..<b])
            }
            let s = parts.joined(separator: dash ? "-" : "")
            return upper ? s.uppercased() : s
        }
    }

    /// 不带前缀的十六进制（含 a–f 才算，免得 123 被当成十六进制）
    static func radixValue(_ t: String) -> Int? {
        if let n = Radix.parse(t) { return n }
        let u = t.lowercased().replacingOccurrences(of: "_", with: "")
        if u.range(of: #"^[0-9a-f]+$"#, options: .regularExpression) != nil, u.range(of: "[a-f]", options: .regularExpression) != nil { return Int(u, radix: 16) }
        return nil
    }

    static func op(_ v: [String: String], _ ctx: ToolContext) -> DevOp? {
        guard let o = DevOp(rawValue: v["op"] ?? ""), ctx.enabled.contains(o.plugin) else { return nil }
        return o
    }

    static func input(_ v: [String: String]) -> String { (v["text"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    static func compute(_ v: [String: String], _ ctx: ToolContext) -> ToolOutput? {
        guard let o = op(v, ctx) else { return nil }
        if o == .uuid {
            guard let n = RandomTool.intValue(v["count"]), (1...100).contains(n) else { return nil }
            let seed = UInt64(v["seed"] ?? "") ?? 0
            let list = uuids(seed: seed != 0 ? seed : UInt64(max(0, ctx.now.timeIntervalSince1970 * 1000)) &* 0x2545_F491_4F6C_DD1D &+ 1, count: n, upper: v["upper"] == "1", dash: v["dash"] != "0")
            let all = list.joined(separator: "\n")
            return ToolOutput(answer: all, summary: n == 1 ? o.title : L("%@ · 共 %@ 个", o.title, String(n)), plain: all, equation: all)
        }
        let raw = input(v)
        guard !raw.isEmpty, raw.utf8.count <= maxLength else { return nil }
        func done(_ result: String, lines: [ToolOutput.Line] = [], notes: [String] = [], qr: String? = nil) -> ToolOutput {
            var out = ToolOutput(answer: result, summary: o.title, lines: lines, notes: notes, plain: result, equation: result)
            out.qrText = qr
            return out
        }
        switch o {
        case .jsonFormat, .jsonMinify:
            if JSONDiagnose.check(raw) != nil { return nil }
            if let r = o == .jsonFormat ? JSONTool.format(raw) : JSONTool.minify(raw) { return done(r) }
            return done(raw)         // 合法但不是对象 / 数组（123、"abc"、true）：原样
        case .base64Encode: return done(Base64Tool.encode(raw))
        case .base64Decode:
            guard let r = base64Text(raw) else { return nil }
            return done(r)
        case .urlEncode: return done(EncodingTool.urlEncode(raw))
        case .urlDecode:
            guard let r = EncodingTool.urlDecode(raw) else { return nil }
            return done(r)
        case .jwt:
            guard let j = JWTTool.decode(raw, timeZone: ctx.timeZone, now: ctx.now) else { return nil }
            var lines: [ToolOutput.Line] = [.init("Header", j.header)]
            for t in j.times { let p = t.components(separatedBy: "  "); lines.append(.init(p[0], p.dropFirst().joined(separator: "  "))) }
            return done(j.payload, lines: lines, notes: [L("只解开内容，不验证签名。")])
        case .md5: return done(hex(Insecure.MD5.hash(data: Data(raw.utf8))))
        case .sha1: return done(hex(Insecure.SHA1.hash(data: Data(raw.utf8))))
        case .sha256: return done(hex(SHA256.hash(data: Data(raw.utf8))))
        case .sha512: return done(hex(SHA512.hash(data: Data(raw.utf8))))
        case .upper, .lower, .camel, .snake, .kebab, .pascal, .constant: return done(CaseStyle.convert(o, raw))
        case .radix:
            guard let n = radixValue(raw) else { return nil }
            let d = Radix.describe(n)
            let lines = d.components(separatedBy: "\n").map { l -> ToolOutput.Line in
                let p = l.components(separatedBy: "  "); return .init(p[0], p.dropFirst().joined(separator: "  "))
            }
            var out = done(d, lines: lines)
            out.plain = String(n)
            return out
        case .qr:
            guard raw.count <= QRCodeTool.maxTextLength else { return nil }
            return done(L("二维码"), qr: raw)
        case .uuid: return nil
        }
    }

    /// Base64 解码：宽松一点——允许没补 `=`、URL 安全字符、中间有换行；解出来必须是可读文字
    static func base64Text(_ raw: String) -> String? {
        var t = raw.replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: " ", with: "")
        t = t.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t += "=" }
        guard !t.isEmpty, let d = Data(base64Encoded: t), let s = String(data: d, encoding: .utf8) else { return nil }
        let bad = s.unicodeScalars.contains { $0.value == 0xFFFD || ($0.value < 0x20 && $0 != "\n" && $0 != "\r" && $0 != "\t") }
        return bad ? nil : s
    }

    // MARK: 出错原因

    static func issues(_ v: [String: String], _ ctx: ToolContext) -> [String: String] {
        guard let o = op(v, ctx) else { return ["op": L("这一项没有加载，先在设置的「小工具」页里加载对应的小工具")] }
        if o == .uuid {
            return ["count": L("个数要是 1～100 的整数")]
        }
        let raw = input(v)
        if raw.isEmpty { return ["text": L("先把要处理的文字贴进来")] }
        if raw.utf8.count > maxLength { return ["text": L("文字太长了，最多 20 万字节")] }
        switch o {
        case .jsonFormat, .jsonMinify: return ["text": JSONDiagnose.check(raw)?.message ?? L("不是合法的 JSON")]
        case .base64Decode: return ["text": L("不是合法的 Base64，或者解出来不是文字")]
        case .urlDecode: return ["text": L("里面的百分号编码写得不对，解不出来")]
        case .jwt: return ["text": L("不是 JWT：应该是三段内容用英文句点连起来")]
        case .radix: return ["text": L("写成十进制整数，或带 0x / 0b / 0o 前缀；十六进制里有 A～F 时可以不带前缀")]
        case .qr: return ["text": L("文字太长，二维码最多放 %@ 个字符", String(QRCodeTool.maxTextLength))]
        default: return ["text": L("没法处理这段文字")]
        }
    }

    // MARK: 面板前缀命令

    /// 关键词 → 处理。正则整行匹配「关键词 + 分隔 + 文字」；英文关键词后面必须是空格 / 冒号 / 行尾
    private static let table: [(pattern: String, op: DevOp)] = [
        (#"uuid|guid|生成uuid|生成guid"#, .uuid),
        (#"md5"#, .md5), (#"sha-?1"#, .sha1), (#"sha-?256"#, .sha256), (#"sha-?512"#, .sha512),
        (#"base64\s*(?:解码|decode|decoded?|d)|解码\s*base64|base64解码"#, .base64Decode),
        (#"base64\s*(?:编码|encode|e)?|编码\s*base64"#, .base64Encode),
        (#"url\s*(?:解码|decode|decoded?)|urldecode|url-decode|解码\s*url"#, .urlDecode),
        (#"url\s*(?:编码|encode|encoded?)|urlencode|url-encode|编码\s*url"#, .urlEncode),
        (#"json\s*(?:压缩|minify|min|mini)|压缩\s*json"#, .jsonMinify),
        (#"json\s*(?:格式化|format|pretty)?|格式化\s*json"#, .jsonFormat),
        (#"jwt\s*(?:解析|解码|decode)?|解析\s*jwt"#, .jwt),
        (#"驼峰|小驼峰|camel(?:case)?|camel-case"#, .camel), (#"下划线|蛇形|snake(?:_?case)?"#, .snake), (#"短横线|连字符|kebab(?:-?case)?"#, .kebab),
        (#"帕斯卡|大驼峰|pascal(?:case)?"#, .pascal), (#"常量|大写下划线|constant(?:_?case)?|screaming(?:_?snake)?"#, .constant),
        (#"转大写|全大写|upper(?:case)?"#, .upper), (#"转小写|全小写|lower(?:case)?"#, .lower),
        (#"进制转换|进制|radix|hex|十六进制"#, .radix),
        (#"二维码|qr\s*code|qrcode|qr"#, .qr),
    ]

    /// 英文结尾的关键词后面要断开（空格 / 冒号 / 行尾）；中文结尾的关键词后面可以直接接英文（「二维码https://…」），但不能直接接中文（免得「常量命名规范」被当成命令）
    private static let compiled: [(NSRegularExpression, DevOp)] = table.compactMap { t in
        let boundary = #"(?:(?<=[\x00-\x7F])(?=[\s:：]|$)|(?<![\x00-\x7F])(?=[\x00-\x7F]|：|$))"#
        return (try? NSRegularExpression(pattern: "^\\s*(?:" + t.pattern + ")" + boundary, options: [.caseInsensitive])).map { ($0, t.op) }
    }

    /// 返回 (处理, 关键词后面的文字)；不是前缀命令返回 nil
    static func prefix(_ raw: String) -> (op: DevOp, rest: String)? {
        for (re, op) in compiled {
            let ns = raw as NSString
            guard let m = re.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)), m.range.length > 0 else { continue }
            let rest = ns.substring(from: m.range.upperBound).trimmingCharacters(in: CharacterSet(charactersIn: ":：").union(.whitespacesAndNewlines))
            return (op, rest)
        }
        return nil
    }

    /// 面板解析：「uuid」「md5 hello」「驼峰 user name」。没写文字的（`md5`）返回空 text，面板据此用剪贴板
    static func parse(_ raw: String, _ ctx: ToolContext) -> [String: String]? {
        guard let (o, rest) = prefix(raw), ctx.enabled.contains(o.plugin), raw.utf8.count <= maxLength else { return nil }
        // 「uppercase 1000」是人民币大写的问法，不是把数字转大写
        if (o == .upper || o == .lower), Num.parse(rest) != nil { return nil }
        let seed = String(UInt64(max(0, ctx.now.timeIntervalSince1970 * 1000)) % 1_000_000_007 + 1)
        var v: [String: String] = ["op": o.rawValue, "text": rest]
        if o == .uuid {
            var count = 1, upper = false, dash = true
            for tok in rest.split(whereSeparator: { $0 == " " || $0 == "," || $0 == "，" }).map({ $0.lowercased() }) {
                if let n = Int(tok) { count = n }
                else if ["大写", "upper", "uppercase"].contains(tok) { upper = true }
                else if ["无横线", "去横线", "去掉横线", "nodash", "no-dash", "compact"].contains(tok) { dash = false }
                else if ["个", "条"].contains(tok) { continue }
                else { return nil }
            }
            guard (1...100).contains(count) else { return nil }
            v = ["op": "uuid", "text": "", "count": String(count), "upper": upper ? "1" : "0", "dash": dash ? "1" : "0", "seed": seed]
        }
        return v
    }

    /// 只写了关键词（`md5`、`驼峰`）：面板统计 / 处理剪贴板里的文字
    static func bareOp(_ raw: String, _ ctx: ToolContext) -> DevOp? {
        guard let (o, rest) = prefix(raw), rest.isEmpty, o.needsText, ctx.enabled.contains(o.plugin) else { return nil }
        return o
    }
}

/// App 层记遥测用：这次用的是七类里的哪一类（只返回固定枚举，不碰文字）
public enum DevToolTelemetry {
    public static func type(of values: [String: String]) -> TelemetryEvent.DevToolType? {
        DevOp(rawValue: values["op"] ?? "").flatMap { TelemetryEvent.DevToolType(rawValue: $0.telemetryType) }
    }
}
