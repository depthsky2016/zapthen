import Foundation

/// 一个「下一步」动作的标识。内置动作是固定的几个字符串；自定义动作是 `custom:<uuid>`。
/// 新增内置动作：加一个 static let、放进 `builtins`，再到 RankingRules.swift 里给它权重。
public struct ActionID: Hashable, Codable, Sendable, RawRepresentable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public init(from decoder: Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }

    public static let ask = ActionID(rawValue: "ask")
    public static let translate = ActionID(rawValue: "translate")
    public static let flomo = ActionID(rawValue: "flomo")
    public static let calendar = ActionID(rawValue: "calendar")
    public static let todo = ActionID(rawValue: "todo")
    public static let dayOne = ActionID(rawValue: "dayOne")
    public static let google = ActionID(rawValue: "google")
    public static let kagi = ActionID(rawValue: "kagi")
    public static let openURL = ActionID(rawValue: "openURL")
    public static let copy = ActionID(rawValue: "copy")
    /// 常用的右键功能：剪切 / 粘贴作用在来源 App 里的选区（按它「编辑」菜单里的项，不合成按键）；词典查询交给系统词典
    public static let cut = ActionID(rawValue: "cut")
    public static let paste = ActionID(rawValue: "paste")
    public static let lookup = ActionID(rawValue: "lookup")
    /// 把选中的文字写成「备忘录」里的一条新笔记（Apple 事件，要先在设置里「连接备忘录」）
    public static let notes = ActionID(rawValue: "notes")
    /// 摘录：复制选中的文字，并带上出处（页面标题 + 清过跟踪参数的链接），纯文本和富文本各写一份
    public static let excerpt = ActionID(rawValue: "excerpt")
    /// 0.69.0：改写——只在可编辑框里选中一句话以上时出现；结果可接着改、替换回去
    public static let rewrite = ActionID(rawValue: "rewrite")

    /// 只出现在「可编辑框里的选中小条」上、紧挨「粘贴」的一格，打开剪贴板列表。不是排序动作，不进 `builtins`，也不进「动作」设置页。
    public static let pasteHistory = ActionID(rawValue: "pasteHistory")

    /// 全部内置动作（声明顺序即历史上的同分先后顺序）
    public static let builtins: [ActionID] = [.ask, .translate, .flomo, .calendar, .todo, .dayOne, .google, .kagi, .openURL, .copy, .cut, .paste, .lookup, .notes, .excerpt, .rewrite]
    public static var allCases: [ActionID] { builtins }

    public static let customPrefix = "custom:"
    public var isCustom: Bool { rawValue.hasPrefix(Self.customPrefix) }
    public var isBuiltin: Bool { Self.builtins.contains(self) }

    /// 同分时的默认先后顺序
    public var defaultOrder: Int { Self.builtins.firstIndex(of: self) ?? Self.builtins.count }

    /// 内置动作的名字；自定义动作的名字在 ActionCatalog 里查，这里只给兜底
    public var title: String {
        if let k = toolKind { return k.title }
        if self == .toolsMore { return L("开发者小工具…") }
        return switch rawValue {
        case "ask": L("问一下")
        case "translate": L("翻译")
        case "flomo": L("记到 flomo")
        case "calendar": L("加日程")
        case "todo": L("记成待办")
        case "dayOne": L("记到 Day One")
        case "google": L("搜索")
        case "kagi": L("Kagi 搜索")
        case "openURL": L("打开链接")
        case "copy": L("复制")
        case "cut": L("剪切")
        case "paste": L("粘贴")
        case "lookup": L("查词典")
        case "notes": L("记到备忘录")
        case "excerpt": L("摘录")
        case "rewrite": L("改写")
        case "pasteHistory": L("粘贴历史")
        default: L("自定义动作")
        }
    }

    /// 小条上用的短名
    public var shortTitle: String {
        if let k = toolKind { return k.shortTitle }
        return switch rawValue {
        case "flomo": "flomo"
        case "calendar": L("日程")
        case "todo": L("待办")
        case "dayOne": "Day One"
        case "google": L("搜索")
        case "kagi": "Kagi"
        case "openURL": L("打开")
        case "notes": L("备忘录")
        default: title
        }
    }

    public var symbol: String {
        if let k = toolKind { return k.symbol }
        if self == .toolsMore { return "wrench.and.screwdriver" }
        return switch rawValue {
        case "ask": "sparkles"
        case "translate": "character.bubble"
        case "flomo": "note.text"
        case "calendar": "calendar.badge.plus"
        case "todo": "checkmark.circle"
        case "dayOne": "book.closed"
        case "google": "magnifyingglass"
        case "kagi": "magnifyingglass.circle"
        case "openURL": "safari"
        case "copy": "doc.on.doc"
        case "cut": "scissors"
        case "paste": "doc.on.clipboard"
        case "lookup": "character.book.closed"
        case "notes": "square.and.pencil"
        case "excerpt": "quote.opening"
        case "rewrite": "wand.and.stars"
        case "pasteHistory": "clock.arrow.circlepath"
        default: "link"
        }
    }
}

/// 选中内容的类型。一段文字可以同时是好几种（英文 + 短语）。
public enum ContentKind: String, CaseIterable, Codable, Sendable {
    case url, dateTime, todoLike, english, chinese, shortPhrase, sentence, longParagraph
}

/// 一次选中：来源 + 文字
public struct SelectRequest: Equatable, Sendable {
    public var text: String
    public var app: String?
    public var url: String?
    public var dry: Bool
    public var source: String
    /// 选区所在的是可编辑的输入框（剪切、粘贴才有意义，排序时给它们加分）
    public var editable: Bool
    /// 文字是从图片上识别出来的时：字号明显大的几行（品牌 / 产品名、姓名），只给 AI 指令当线索，不进选中的文字
    public var prominent: [String] = []

    public init(text: String, app: String? = nil, url: String? = nil, dry: Bool = false, source: String = "popclip", editable: Bool = false) {
        self.editable = editable
        self.text = text
        self.app = app
        self.url = url
        self.dry = dry
        self.source = source
    }
}

/// 数据库里的一行
public struct SelectionRecord: Equatable, Sendable {
    public var id: Int64
    public var timestamp: Date
    public var text: String
    public var app: String?
    public var url: String?
    public var source: String
    public var dry: Bool
    public var kinds: [ContentKind]
    public var ranking: [ActionID]
    public var chosen: ActionID?
    public var chosenRank: Int?
}

public struct RankedAction: Equatable, Sendable {
    public var action: ActionID
    public var score: Double
}
