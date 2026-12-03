import Foundation

// 0.23.0 字数统计。中文字数（汉字）、英文词数（英文单词和数字串各算一个词）、字符数（含空格 / 不含空格）、行数、段落数。
// 「字数」= 汉字 + 英文词，和常见的文字处理软件的「字数」一个口径；标点不算。段落 = 非空行（中文写作里换行就是分段），行数 = 全部行（空行也算）。

enum WordCounter {
    struct Stats: Equatable {
        var han = 0, words = 0, chars = 0, charsNoSpace = 0, lines = 0, paragraphs = 0
        var total: Int { han + words }
    }

    /// 超过这个长度不算（窗口里每敲一个字都要重算）
    static let maxLength = 1_000_000

    private static let wordRx = try! NSRegularExpression(pattern: #"[A-Za-z]+(?:['’\-][A-Za-z]+)*|\d+(?:[.,]\d+)*"#)

    static func count(_ text: String) -> Stats {
        var s = Stats()
        for scalar in text.unicodeScalars {
            let v = scalar.value
            // CJK 统一表意文字 + 扩展 A + 兼容表意文字
            if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0xF900...0xFAFF).contains(v) || (0x20000...0x2FA1F).contains(v) { s.han += 1 }
        }
        let ns = text as NSString
        s.words = wordRx.numberOfMatches(in: text, range: NSRange(location: 0, length: ns.length))
        var allLines = text.components(separatedBy: .newlines)
        if allLines.last?.isEmpty == true { allLines.removeLast() }
        s.lines = text.isEmpty ? 0 : allLines.count
        s.paragraphs = allLines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        for ch in text where !ch.isNewline {
            s.chars += 1
            if !ch.isWhitespace { s.charsNoSpace += 1 }
        }
        return s
    }
}

enum WordCountTool {
    static func defaults(_ ctx: ToolContext) -> [String: String] { ["text": ""] }

    static func fields(_ v: [String: String], _ ctx: ToolContext) -> [ToolField] {
        [ToolField("text", L("要统计的文字"), .multiline, placeholder: L("把文字粘贴到这里，或者在面板里打「字数 …」"))]
    }

    static func compute(_ v: [String: String], _ ctx: ToolContext) -> ToolOutput? {
        let text = v["text"] ?? ""
        guard !text.isEmpty, text.count <= WordCounter.maxLength else { return nil }
        let s = WordCounter.count(text)
        func n(_ x: Int) -> String { Fmt.grouped(Double(x), maxDecimals: 0) }
        let answer = L("%@ 字", n(s.total))
        let summary = L("中文 %1$@ · 英文词 %2$@ · 字符 %3$@（不含空格 %4$@）· %5$@ 行 · %6$@ 段", n(s.han), n(s.words), n(s.chars), n(s.charsNoSpace), n(s.lines), n(s.paragraphs))
        let lines: [ToolOutput.Line] = [
            .init(L("字数"), n(s.total)), .init(L("中文字数"), n(s.han)), .init(L("英文词数"), n(s.words)),
            .init(L("字符数（含空格）"), n(s.chars)), .init(L("字符数（不含空格）"), n(s.charsNoSpace)), .init(L("行数"), n(s.lines)), .init(L("段落数"), n(s.paragraphs)),
        ]
        return ToolOutput(answer: answer, summary: summary, lines: lines, notes: [L("字数 = 汉字 + 英文单词（数字串算一个词），标点不算；段落按换行分，空行不算。")],
                          plain: String(s.total), equation: summary,
                          alternatives: [.init(L("字符"), L("字符 %@", n(s.chars))), .init("", L("%1$@ 行 · %2$@ 段", n(s.lines), n(s.paragraphs)))])
    }

    static let keywordRx = #"^\s*(?:字数统计|统计字数|数字数|数一下字数|算字数|看字数|字数|词数统计|word\s*count|wordcount|wc|count words)(?:\s*[:：]\s*|\s+|$)"#

    /// 「字数 一段文字」→ text；关键词后面没有文字返回空串（面板据此取剪贴板）；不是这个问法返回 nil
    static func parse(_ raw: String, _ ctx: ToolContext) -> [String: String]? {
        guard let g = Rx.first(keywordRx, raw.lowercased()), let whole = g[0] else { return nil }
        let rest = String(raw.dropFirst(whole.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        // 「字数统计」这种后面没有内容的，交给面板取剪贴板；这里没有文字就不是一条结果
        return rest.isEmpty ? nil : ["text": rest]
    }

    /// 只写了关键词（「字数」「字数统计」）：用剪贴板里的文字
    static func isBareKeyword(_ raw: String) -> Bool {
        guard let g = Rx.first(keywordRx, raw.lowercased()), let whole = g[0] else { return false }
        return raw.dropFirst(whole.count).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
