import Foundation

/// 各动作要打开的链接和要发的内容，纯函数，方便单测。
public enum ActionLinks {
    private static func make(_ base: String, _ items: [URLQueryItem]) -> URL? {
        var c = URLComponents(string: base)
        c?.queryItems = items
        // URLComponents 不会把 + 编码，这里补上，避免被接收方当成空格
        if let q = c?.percentEncodedQuery { c?.percentEncodedQuery = q.replacingOccurrences(of: "+", with: "%2B") }
        return c?.url
    }

    public static func google(_ query: String) -> URL? { make("https://www.google.com/search", [.init(name: "q", value: query)]) }
    public static func kagi(_ query: String) -> URL? { make("https://kagi.com/search", [.init(name: "q", value: query)]) }

    /// Fantastical 的自然语言解析：sentence 交给它解析，不加 add=1，让用户在它的窗口里确认
    public static func fantastical(sentence: String, notes: String?) -> URL? {
        var items: [URLQueryItem] = [.init(name: "sentence", value: oneLine(sentence, limit: 200))]
        if let notes, !notes.isEmpty { items.append(.init(name: "notes", value: notes)) }
        return make("x-fantastical3://parse", items)
    }

    public static func dayOne(entry: String) -> URL? { make("dayone://post", [.init(name: "entry", value: entry)]) }

    /// 选中的是网址：没写协议就补 https
    public static func openable(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.range(of: #"^[a-zA-Z][a-zA-Z0-9+.-]*://"#, options: .regularExpression) != nil { return URL(string: t) }
        return URL(string: "https://" + t)
    }

    /// 日程 / 待办的标题：取第一行，压缩空白，截断
    public static func oneLine(_ text: String, limit: Int) -> String {
        let first = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        let squashed = first.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return squashed.count > limit ? String(squashed.prefix(limit)) : squashed
    }

    /// 来源说明，放进备注或 flomo 正文末尾
    public static func sourceLine(app: String?, url: String?) -> String? {
        var parts: [String] = []
        if let url, !url.isEmpty { parts.append(url) }
        if let app, !app.isEmpty { parts.append(L("来自 %@", app)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: flomo

    public static let flomoTag = "#zapthen"

    /// flomo 会把裸尖括号当 HTML 连中间文字一起吞掉，且照样返回成功，所以换成全角
    public static func flomoSanitize(_ text: String) -> String {
        text.replacingOccurrences(of: "<", with: "＜").replacingOccurrences(of: ">", with: "＞")
    }

    /// 出处和「摘录」同一种拼法：🔗《标题》清过参数的网址（标题、网址、App 任意缺省）
    public static func flomoContent(text: String, app: String?, url: String?, title: String? = nil) -> String {
        var body = flomoSanitize(text.trimmingCharacters(in: .whitespacesAndNewlines))
        if let src = Provenance.Source(title: title, url: url, app: app).plainLine { body += "\n\n" + flomoSanitize(src) }
        return body + "\n\n" + flomoTag
    }
}
