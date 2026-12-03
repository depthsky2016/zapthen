import Foundation
import AppKit

// 0.42.0（卡 42）「每日一点」之一：内容包。
// 两个离线内容包随 App 打包（Resources/DailyWords.json、DailyPoems.json，合计远小于 1 MB），不联网、不现场生成。
// 每个包头带 id / version / locales / license / source，每一条也带 license / source；scripts/verify_daily_pack.py 在上架前机检。
//   每日一词：英文常用词 + 美式音标 + 中文释义 + 例句和翻译。原创编写，CC0-1.0。
//   诗词：名句 + 作者 + 出处 + 朝代。公版古籍（作者均卒于 1900 年之前），通行选本手工录入。
// 内容跟界面语言走：包里的 `locales` 写明给哪些界面语言用；界面语言不在其中，这一源这次就不参选（不拿填充物凑数）。

/// 「每日一点」相关对象的构造次数。单测用它断言：插件没加载时，内容槽相关对象（内容包、轮换引擎、存储）一个都没构造
public enum DailyInstances {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var n = 0
    public static var count: Int { lock.lock(); defer { lock.unlock() }; return n }
    static func bump() { lock.lock(); n += 1; lock.unlock() }
    public static func reset() { lock.lock(); n = 0; lock.unlock() }
}

public enum DailySourceID: String, CaseIterable, Sendable {
    case words, poems

    var resource: String { self == .words ? "DailyWords" : "DailyPoems" }
    public var title: String { self == .words ? L("每日一词") : L("诗词") }
    public var symbol: String { self == .words ? "character.book.closed" : "text.quote" }
    /// 加载后默认勾选的源：只有「每日一词」
    public static let defaults: Set<DailySourceID> = [.words]
}

/// 一条内容。单词和诗词共用一个形状，各自用到的字段不同
public struct DailyEntry: Equatable, Sendable, Identifiable {
    public let id: String
    public let source: DailySourceID
    /// 单词 / 诗句全文
    public let primary: String
    // 单词
    public let ipa: String?
    public let pos: String?
    public let meaning: String?
    public let example: String?
    public let exampleZh: String?
    // 诗词
    public let author: String?
    public let title: String?
    public let dynasty: String?
    // 来源
    public let license: String
    public let sourceNote: String

    /// 出处：「李白《静夜思》」；佚名的只写《诗经·关雎》
    public var credit: String? {
        guard source == .poems, let title else { return nil }
        let t = "《\(title)》"
        guard let author, !author.isEmpty, author != "佚名" else { return t }
        return author + t
    }

    /// 搜索框占位符用的一行：「serendipity　n. 意外发现美好事物的运气」/「春眠不觉晓，处处闻啼鸟。　孟浩然《春晓》」
    public var placeholderLine: String {
        switch source {
        case .words: return primary + "\u{3000}" + [pos, meaning].compactMap { $0 }.joined(separator: " ")
        case .poems: return primary + (credit.map { "\u{3000}" + $0 } ?? "")
        }
    }

    /// 口令卡的结果行：标题 / 说明
    public var cardTitle: String {
        switch source {
        case .words: return primary + (ipa.map { "\u{3000}/" + $0 + "/" } ?? "")
        case .poems: return primary
        }
    }
    public var cardDetail: String {
        switch source {
        case .words: return [pos, meaning].compactMap { $0 }.joined(separator: " ")
        case .poems: return [dynasty, credit].compactMap { $0 }.joined(separator: " · ")
        }
    }
    /// → 展开后的正文：单词是例句和翻译；诗词是全句（结果行一行放不下时才重复写出来）
    public var bodyLines: [String] {
        switch source {
        case .words: return [example, exampleZh].compactMap { $0 }
        case .poems: return primary.count > 22 ? [primary] : []
        }
    }
    /// 复制 / 收藏进笔记用的整段文字
    public var copyText: String {
        switch source {
        case .words:
            return [primary + (ipa.map { " /" + $0 + "/" } ?? "") + " " + cardDetail, example, exampleZh].compactMap { $0 }.joined(separator: "\n")
        case .poems: return primary + (credit.map { "\n—— " + $0 } ?? "")
        }
    }
}

/// 一个内容包（已解码）
public final class DailyPack: @unchecked Sendable {
    public let source: DailySourceID
    public let version: Int
    public let locales: [String]
    public let license: String
    public let sourceNote: String
    public let entries: [DailyEntry]
    private let index: [String: Int]

    private struct Doc: Decodable {
        struct Item: Decodable {
            var id: String
            var w: String?, ipa: String?, pos: String?, zh: String?, en: String?, enzh: String?
            var text: String?, author: String?, title: String?, dynasty: String?
            var license: String?, source: String?
        }
        var id: String
        var version: Int
        var locales: [String]
        var license: String
        var source: String
        var items: [Item]
    }

    /// 解码失败 / 没有任何有效条目 → nil
    public init?(source: DailySourceID, data: Data) {
        guard let doc = try? JSONDecoder().decode(Doc.self, from: data), doc.id == source.rawValue else { return nil }
        var list: [DailyEntry] = []
        for it in doc.items {
            let lic = it.license ?? doc.license, src = it.source ?? doc.source
            switch source {
            case .words:
                guard let w = it.w, !w.isEmpty, let zh = it.zh, !zh.isEmpty else { continue }
                list.append(DailyEntry(id: it.id, source: .words, primary: w, ipa: it.ipa, pos: it.pos, meaning: zh, example: it.en, exampleZh: it.enzh,
                                       author: nil, title: nil, dynasty: nil, license: lic, sourceNote: src))
            case .poems:
                guard let t = it.text, !t.isEmpty else { continue }
                list.append(DailyEntry(id: it.id, source: .poems, primary: t, ipa: nil, pos: nil, meaning: nil, example: nil, exampleZh: nil,
                                       author: it.author, title: it.title, dynasty: it.dynasty, license: lic, sourceNote: src))
            }
        }
        guard !list.isEmpty else { return nil }
        self.source = source; self.version = doc.version; self.locales = doc.locales; self.license = doc.license; self.sourceNote = doc.source
        self.entries = list
        self.index = Dictionary(list.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        DailyInstances.bump()
    }

    /// 随 App 打包的那一份
    public static func bundled(_ source: DailySourceID) -> DailyPack? {
        guard let url = Bundle.module.url(forResource: source.resource, withExtension: "json"), let data = try? Data(contentsOf: url) else { return nil }
        return DailyPack(source: source, data: data)
    }

    public func entry(_ id: String) -> DailyEntry? { index[id].map { entries[$0] } }

    /// 这个包给不给这种界面语言用
    public func supports(language: String) -> Bool {
        locales.contains(language) || locales.contains { $0.hasPrefix("zh") } && language.hasPrefix("zh") && locales.contains { language.hasPrefix($0) }
    }
}

/// 把一行文字截到不超过 maxWidth（超出以「…」结尾）。搜索框占位符和离屏核对共用，保证「一行、不溢出」
public enum DailyFit {
    /// 搜索框里能用的宽度：面板 640 − 左右各 20 − 放大镜约 20 − 间距 12 − 输入框内边距，再留一点余量
    public static let placeholderWidth: CGFloat = 540

    public static func width(_ s: String, font: NSFont) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: font]).width
    }

    public static func fit(_ s: String, font: NSFont, maxWidth: CGFloat) -> String {
        guard width(s, font: font) > maxWidth else { return s }
        let chars = Array(s)
        var lo = 0, hi = chars.count
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if width(String(chars[0..<mid]) + "…", font: font) <= maxWidth { lo = mid } else { hi = mid - 1 }
        }
        return String(chars[0..<lo]).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// 搜索框占位符：折成一行再截断
    public static func placeholder(_ s: String) -> String {
        let one = s.components(separatedBy: .newlines).joined(separator: " ")
        return fit(one, font: .systemFont(ofSize: PanelMetrics.searchFontSize), maxWidth: placeholderWidth)
    }
}
