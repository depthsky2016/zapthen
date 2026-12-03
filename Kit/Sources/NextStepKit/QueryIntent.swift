import Foundation

// 0.69.0：⌥空格 打的字像问题 / 像一整句外文时，「问 AI」/「翻译」排第一行。
// 只看句式，宁可漏不要错：漏了还有兜底组里的「问一下」；错了会把用户要找的 App 挤下去。
// 场景见 docs/research/2026-11-27-0.69-AI三项-用户场景与交互链.md（C、D）。

public enum QueryIntent: Equatable, Sendable {
    case ask(String)
    case translate(String)

    /// 面板里这一行的分数：压过 App 名前缀 / 首字母命中（90 / 80），让给 App 名精确命中（100）和算式、命令、小工具（1000）
    public static let score: Double = 95

    public static func detect(_ raw: String, uiLanguage: String = Localizer.effectiveLanguage) -> QueryIntent? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 2, t.count <= 2000 else { return nil }
        if let rest = translatePrefix(t) { return rest.isEmpty ? nil : .translate(rest) }
        if ContentClassifier.isURL(t) { return nil }
        if looksForeignSentence(t, uiLanguage: uiLanguage) { return .translate(t) }
        if looksLikeQuestion(t) { return .ask(t) }
        return nil
    }

    /// 「翻译 xxx」「翻译：xxx」「translate xxx」
    static func translatePrefix(_ t: String) -> String? {
        for p in ["翻译：", "翻译:", "翻译 ", "translate "] where t.lowercased().hasPrefix(p) {
            return String(t.dropFirst(p.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    /// 出现在句中任何位置都算问句的词（「mac 怎么截长图」）
    static let zhAnywhere = ["怎么", "怎样", "如何", "为什么", "为啥", "什么是", "是什么", "什么叫", "啥意思", "什么意思", "能不能", "可不可以", "有没有", "是不是"]
    /// 只在开头才算的词（「多少」「哪个」夹在句中常是陈述）
    static let zhStarts = ["哪个", "哪些", "哪里", "哪儿", "是否", "要不要", "多少", "几点", "谁是"]
    static let zhEnds = ["吗", "呢", "么"]
    static let enStarts = ["what", "how", "why", "when", "where", "which", "who", "whom", "whose", "is", "are", "can", "could", "does", "do", "did", "should", "would", "will"]

    public static func looksLikeQuestion(_ t: String) -> Bool {
        if t.hasSuffix("？") || t.hasSuffix("?") { return t.count >= 3 }
        let p = ContentClassifier.classify(t)
        if p.has(.chinese) {
            guard t.count >= 4 else { return false }
            return zhAnywhere.contains { t.contains($0) } || zhStarts.contains { t.hasPrefix($0) } || zhEnds.contains { t.hasSuffix($0) }
        }
        let words = t.lowercased().split(whereSeparator: { $0.isWhitespace })
        guard words.count >= 3, let first = words.first else { return false }
        return enStarts.contains(String(first))
    }

    /// 一整句「外文」：相对界面语言而言。中日韩界面下拉丁字母为主且至少 4 个词（不是问句、不像待办 / 日程时才算）；
    /// 非日语界面里的假名、非韩语界面里的谚文。英文等拉丁语界面下英文句子不算外文（多半是要记、要搜，不是要翻）
    public static func looksForeignSentence(_ t: String, uiLanguage: String = Localizer.effectiveLanguage) -> Bool {
        var kana = 0, hangul = 0, cjk = 0
        for u in t.unicodeScalars {
            switch u.value {
            case 0x3040...0x30FF: kana += 1
            case 0xAC00...0xD7A3, 0x1100...0x11FF: hangul += 1
            case 0x4E00...0x9FFF: cjk += 1
            default: break
            }
        }
        if kana >= 2 { return !uiLanguage.hasPrefix("ja") }
        if hangul >= 2 { return !uiLanguage.hasPrefix("ko") }
        guard cjk == 0, ["zh", "ja", "ko"].contains(where: { uiLanguage.hasPrefix($0) }) else { return false }
        let p = ContentClassifier.classify(t)
        guard p.has(.english), !p.has(.todoLike), !p.has(.dateTime) else { return false }
        let words = t.split(whereSeparator: { $0.isWhitespace }).filter { $0.contains(where: \.isLetter) }
        // 英文问句留给「问 AI」：用户多半是想问，不是想翻
        return words.count >= 4 && !looksLikeQuestion(t)
    }
}
