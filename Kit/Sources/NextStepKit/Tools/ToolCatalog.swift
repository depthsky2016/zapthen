import Foundation

// 0.28.0（卡 28）：小工具的分类与搜索，唯一一份数据。
// 设置「小工具」页、「小工具」窗口、开始卡里「挑几个常用的小工具」三处都读这里：分类定义、归类、搜索匹配、各分类的数量，
// 不在界面里各写一份。纯逻辑，没有任何系统依赖，单测直接测。

/// 小工具的分类（0.25.0 起设置页的七个分组，0.28.0 起同时是分类页签）
public enum ToolCategory: CaseIterable, Hashable, Sendable {
    /// 0.36.0：新增 text / system / quotes 三类（设计第四节第 10 条），先占位，后面的模块卡往里放插件；没有插件的类不在分类页签里出现。
    /// 顺序：计算、日期时间、计时、图片、文件、文本、常驻、健康、系统、行情、开发者
    case calc, dateTime, timer, image, file, text, resident, health, system, quotes, network, fun, developer

    public var title: String {
        switch self {
        case .calc: L("计算")
        case .dateTime: L("日期时间")
        case .timer: L("计时")
        case .image: L("图片")
        case .file: L("文件")
        case .text: L("文本")
        case .resident: L("常驻")
        case .health: L("健康")
        case .system: L("系统")
        case .quotes: L("行情")
        case .network: L("网络")
        case .fun: L("趣味")
        case .developer: L("开发者")
        }
    }
}

extension ToolCategory {
    /// 分类页签里实际出现的类：至少有一个小工具的才算，空类（后面模块卡才会放插件的新类）不显示
    public static var populated: [ToolCategory] {
        allCases.filter { c in ToolPlugin.allCases.contains { $0.category == c } }
    }
}

extension ToolPlugin {
    /// 这个小工具属于哪一类
    public var category: ToolCategory {
        switch self {
        case .fx, .mortgage, .tax, .unit, .percent, .rmb, .random, .wordcount: return .calc
        case .date, .holiday, .timezone, .timestamp, .countdown, .nextMeeting, .timeProgress, .spark: return .dateTime
        case .timer: return .timer
        case .image, .qr, .ocr, .colorPick, .pinScreen: return .image
        case .chineseConvert, .pinyin, .password: return .text
        case .pdf, .pdfImage, .cutout, .rename: return .file
        case .keepAwake, .webShortcut, .web, .menuBarTidy: return .resident
        case .health: return .health
        case .quotes: return .quotes
        case .network: return .network
        case .packs: return .fun
        case .systemSwitch, .systemReadout: return .system
        default: return .developer
        }
    }

    public static func plugins(in category: ToolCategory) -> [ToolPlugin] { allCases.filter { $0.category == category } }

    /// 搜索用的示例句：有「小工具」窗口的取窗口里那几句，其余取「试试」那一句
    public var examples: [String] {
        if let t = tool { return t.examples }
        return tryQuery.map { [$0] } ?? []
    }
}

extension ToolID {
    /// 「小工具」窗口里的工具归类：开发者工具并成一项，自由计算归「计算」
    public var category: ToolCategory {
        switch self {
        case .dev: return .developer
        case .calc: return .calc
        default: return ToolPlugin(rawValue: rawValue)?.category ?? .calc
        }
    }
}

/// 能被分类、能被搜索的一个小工具（设置页里是 `ToolPlugin`，窗口里是 `ToolID`）
public protocol ToolListing {
    var title: String { get }
    var aliases: [String] { get }
    var examples: [String] { get }
    var category: ToolCategory { get }
}

extension ToolPlugin: ToolListing {}
extension ToolID: ToolListing {}

/// 各分类页签上的数字
public struct ToolCategoryCounts: Equatable, Sendable {
    public var all: Int
    public var byCategory: [ToolCategory: Int]
    public func count(_ category: ToolCategory?) -> Int { category.map { byCategory[$0] ?? 0 } ?? all }
}

/// 搜索框 + 分类页签 + 只看已开启：三个筛选条件合在一起。
/// 搜索按名字、别名、示例句匹配，拼音首字母、全拼、英文词首都认（和随手面板搜索同一套 `NameMatch`）。
public struct ToolFilter: Equatable, Sendable {
    public var query = ""
    /// nil = 全部
    public var category: ToolCategory?
    public var onlyEnabled = false

    public init(query: String = "", category: ToolCategory? = nil, onlyEnabled: Bool = false) {
        self.query = query; self.category = category; self.onlyEnabled = onlyEnabled
    }

    public var normalizedQuery: String { Pinyin.normalizeQuery(query.trimmingCharacters(in: .whitespacesAndNewlines)) }
    /// 有任何一个筛选条件在起作用
    public var isActive: Bool { !normalizedQuery.isEmpty || category != nil || onlyEnabled }
    public static let none = ToolFilter()

    /// 搜索是否命中（空搜索 = 全命中）
    public func matches(_ item: some ToolListing) -> Bool {
        let q = normalizedQuery
        guard !q.isEmpty else { return true }
        return NameMatch.best(query: q, names: [item.title] + item.aliases + item.examples) != nil
    }

    /// 筛选后的列表，保持传入的顺序
    public func apply<T: ToolListing>(_ items: [T], isEnabled: (T) -> Bool = { _ in true }) -> [T] {
        items.filter { item in
            (category == nil || item.category == category)
                && (!onlyEnabled || isEnabled(item))
                && matches(item)
        }
    }

    /// 页签上的数字：已经套上搜索和「只看已开启」，只是不按分类过滤，这样搜到什么、各类里有几个一眼就看得出
    public func counts<T: ToolListing>(_ items: [T], isEnabled: (T) -> Bool = { _ in true }) -> ToolCategoryCounts {
        var base = self
        base.category = nil
        let kept = base.apply(items, isEnabled: isEnabled)
        var by: [ToolCategory: Int] = [:]
        for item in kept { by[item.category, default: 0] += 1 }
        return ToolCategoryCounts(all: kept.count, byCategory: by)
    }
}
