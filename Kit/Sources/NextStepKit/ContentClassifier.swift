import Foundation

/// 规则判断选中内容的类型，不训练模型。
public struct ContentProfile: Equatable, Sendable {
    public var kinds: Set<ContentKind>

    public init(kinds: Set<ContentKind>) { self.kinds = kinds }

    /// 历史频次按「来源 App × 主类型」归并，主类型按这个优先级取
    public var primary: ContentKind {
        for k in [ContentKind.url, .todoLike, .dateTime, .longParagraph, .shortPhrase, .sentence] where kinds.contains(k) {
            return k
        }
        return .sentence
    }

    public func has(_ kind: ContentKind) -> Bool { kinds.contains(kind) }
}

public enum ContentClassifier {
    /// 常见顶级域，用来认「没写 http 的网址」
    private static let tlds: Set<String> = [
        "com", "net", "org", "io", "cn", "ai", "dev", "app", "co", "me", "fyi", "edu", "gov",
        "top", "xyz", "cc", "tv", "us", "uk", "jp", "hk", "tw", "info", "biz", "so", "ly", "sh",
    ]

    private static let schemeURL = try! NSRegularExpression(pattern: #"^[a-zA-Z][a-zA-Z0-9+.-]*://\S+$"#)
    private static let bareDomain = try! NSRegularExpression(
        pattern: #"^(?:www\.)?[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)*\.([a-zA-Z]{2,})(?::\d+)?(?:[/?#]\S*)?$"#)

    private static let dateRegexes: [NSRegularExpression] = [
        #"(今天|明天|后天|大后天|昨天|前天|本周|这周|下周|下下周|下个月|月底|周末)"#,
        #"(周|星期|礼拜)[一二三四五六日天1-7]"#,
        #"\d{1,2}\s*月\s*\d{1,2}\s*[日号]?"#,
        #"\d{1,2}\s*[:：]\s*\d{2}"#,
        #"(上午|下午|晚上|早上|中午|凌晨)?\s*\d{1,2}\s*点(\s*\d{1,2}\s*分?|半)?"#,
        #"\d{4}\s*[-/.年]\s*\d{1,2}(\s*[-/.月]\s*\d{1,2})?"#,
        #"\b(tomorrow|tonight|next (week|month|monday|tuesday|wednesday|thursday|friday|saturday|sunday))\b"#,
    ].map { try! NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    private static let todoStart = try! NSRegularExpression(
        pattern: #"^\s*(?:[-*•□☐]\s*(?:\[\s?\]\s*)?|\[\s?\]\s*)?(记得|别忘了|不要忘|提醒我|需要|得|要|待办|记一下|跟进|确认一下|todo\b|to-?do\b|remember to\b|need to\b|don't forget\b|remind me\b|follow up\b)"#,
        options: [.caseInsensitive])
    /// 复选框开头本身就是待办：`- [ ] xxx`、`□ xxx`
    private static let todoCheckbox = try! NSRegularExpression(pattern: #"^\s*(?:[-*•]\s*)?(?:\[\s?\]|□|☐)"#)
    private static let todoAnywhere = try! NSRegularExpression(
        pattern: #"(记得|别忘了|不要忘记?|提醒我|务必|截止|deadline|due (on|by)|ASAP)"#, options: [.caseInsensitive])

    public static func classify(_ rawText: String) -> ContentProfile {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        var kinds = Set<ContentKind>()
        guard !text.isEmpty else { return ContentProfile(kinds: [.sentence]) }

        if isURL(text) {
            kinds.insert(.url)
            return ContentProfile(kinds: kinds)
        }

        // 语言
        var cjk = 0, latin = 0
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0x3040...0x30FF: cjk += 1
            case 0x41...0x5A, 0x61...0x7A: latin += 1
            default: break
            }
        }
        let letters = cjk + latin
        if letters > 0 {
            if Double(latin) / Double(letters) >= 0.7 { kinds.insert(.english) }
            if Double(cjk) / Double(letters) >= 0.3 { kinds.insert(.chinese) }
        }

        // 长度
        let length = text.count
        let newlines = text.reduce(0) { $1 == "\n" ? $0 + 1 : $0 }
        let words = text.split(whereSeparator: { $0.isWhitespace }).count
        if length >= 120 || (newlines >= 2 && length >= 60) {
            kinds.insert(.longParagraph)
        } else if length <= 24 && newlines == 0 && words <= 6 {
            kinds.insert(.shortPhrase)
        } else {
            kinds.insert(.sentence)
        }

        // 日期时间：只在较短的文字里认，长文里夹一个日期不算
        if length <= 80, hasDate(text) { kinds.insert(.dateTime) }

        // 待办句式
        if length <= 160, isTodoLike(text) { kinds.insert(.todoLike) }

        return ContentProfile(kinds: kinds)
    }

    public static func isURL(_ text: String) -> Bool {
        guard !text.contains(where: { $0.isWhitespace }) else { return false }
        let range = NSRange(text.startIndex..., in: text)
        if schemeURL.firstMatch(in: text, range: range) != nil { return true }
        if let m = bareDomain.firstMatch(in: text, range: range), m.numberOfRanges > 1,
           let r = Range(m.range(at: 1), in: text) {
            return tlds.contains(text[r].lowercased())
        }
        return false
    }

    static func hasDate(_ text: String) -> Bool {
        let range = NSRange(text.startIndex..., in: text)
        for re in dateRegexes where re.firstMatch(in: text, range: range) != nil { return true }
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
           detector.firstMatch(in: text, range: range) != nil {
            return true
        }
        return false
    }

    static func isTodoLike(_ text: String) -> Bool {
        let range = NSRange(text.startIndex..., in: text)
        return todoCheckbox.firstMatch(in: text, range: range) != nil
            || todoStart.firstMatch(in: text, range: range) != nil
            || todoAnywhere.firstMatch(in: text, range: range) != nil
    }
}
