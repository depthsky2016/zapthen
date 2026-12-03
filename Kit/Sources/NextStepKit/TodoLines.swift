import Foundation

// 卡 17：笔记里的待办行。`- [ ] 买牛奶` 在笔记小窗里显示成可勾选的一行，勾上就把正文里那一行改成 `- [x] 买牛奶` 并保存。纯文本，不另存数据。

public struct TodoLine: Identifiable, Equatable, Sendable {
    /// 行号（从 0 起），同时是 id
    public let id: Int
    public let text: String
    public let done: Bool
}

public enum TodoLines {
    private static let pattern = try! NSRegularExpression(pattern: #"^(\s*[-*+]\s+)\[( |x|X)\](\s?)(.*)$"#)

    private static func match(_ line: String) -> NSTextCheckingResult? {
        pattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line))
    }

    public static func parse(_ text: String) -> [TodoLine] {
        text.components(separatedBy: "\n").enumerated().compactMap { i, line in
            guard let m = match(line), let mark = Range(m.range(at: 2), in: line), let body = Range(m.range(at: 4), in: line) else { return nil }
            return TodoLine(id: i, text: String(line[body]), done: line[mark] != " ")
        }
    }

    /// 把第 line 行的 `[ ]` 与 `[x]` 互换；不是待办行原样返回
    public static func toggle(_ text: String, line index: Int) -> String {
        var lines = text.components(separatedBy: "\n")
        guard lines.indices.contains(index), let m = match(lines[index]), let r = Range(m.range(at: 2), in: lines[index]) else { return text }
        lines[index].replaceSubrange(r, with: lines[index][r] == " " ? "x" : " ")
        return lines.joined(separator: "\n")
    }
}
