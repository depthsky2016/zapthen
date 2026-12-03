import Foundation

/// 标记一个本地化键：原样返回，只让 scripts/l10n_check.py 把它收进键表（卡片数据在 static 里，不能提前 L()，否则切语言不跟着变）。
@inline(__always) func LKey(_ s: String) -> String { s }

/// 内置动作在扩展库里的展示卡：记到备忘录 / flomo / Day One 在「笔记与收藏」，加待办 / 加日程在「任务与日程」。
/// 只在 App 里与远程预设合并（`ExtensionCatalog.withBuiltinActions`），不进 `BuiltinExtensions` 的 JSON，所以线上 `extensions.json` 仍是纯 URL 预设。
/// `id` 约定为 `builtin:<ActionID>`；卡片的「添加」不新建自定义动作，只是把内置动作从隐藏里放回来（见 ActionsSettingsModel）。
public enum BuiltinActionCards {
    public static let presets: [ExtensionPreset] = [
        card(.notes, category: LKey("笔记与收藏"), summary: LKey("选中的文字存成备忘录里的一条新笔记"),
             note: LKey("首次使用会弹一次系统授权，也可添加后点卡片上的「连接」先授权"),
             keywords: ["Notes", "Apple Notes", "memo", "note", "笔记", "备忘", "记事"], featured: true),
        card(.flomo, category: LKey("笔记与收藏"), summary: LKey("选中的文字发到 flomo，存成一条笔记"),
             note: LKey("要先在 设置 → 选中文字 里填 flomo 的 Webhook"),
             keywords: ["flomo", "浮墨", "笔记", "note", "memo"]),
        card(.dayOne, category: LKey("笔记与收藏"), summary: LKey("选中的文字新建成 Day One 里的一篇日记，带上来源"),
             note: LKey("需要先安装 Day One"),
             keywords: ["Day One", "dayone", "日记", "journal", "diary"]),
        card(.todo, category: LKey("任务与日程"), summary: LKey("加进系统「提醒事项」，认得出时间就设成截止"),
             keywords: ["Reminders", "提醒事项", "待办", "todo", "task", "提醒"]),
        card(.calendar, category: LKey("任务与日程"), summary: LKey("交给 Fantastical 解析时间；没装就直接写进系统日历"),
             note: LKey("装了 Fantastical 会优先用它"),
             keywords: ["Calendar", "日历", "日程", "event", "会议", "schedule"]),
        card(.kagi, category: LKey("搜索引擎"), summary: LKey("选中的文字用 Kagi 搜索"),
             note: LKey("需要有 Kagi 账号"),
             keywords: ["Kagi", "search", "搜索"]),
    ]

    private static func card(_ action: ActionID, category: String, summary: String, note: String? = nil,
                             keywords: [String], featured: Bool = false) -> ExtensionPreset {
        ExtensionPreset(id: "builtin:" + action.rawValue, name: titleKey(action), symbol: action.symbol, urlTemplate: "",
                        category: category, summary: summary, note: note, keywords: keywords, featured: featured, builtinAction: action)
    }

    /// 卡片名用「中文键」（显示时经 L），和 ActionID.title 的键一致
    private static func titleKey(_ a: ActionID) -> String {
        switch a {
        case .notes: LKey("记到备忘录")
        case .flomo: LKey("记到 flomo")
        case .dayOne: LKey("记到 Day One")
        case .todo: LKey("记成待办")
        case .kagi: LKey("Kagi 搜索")
        case .calendar: LKey("加日程")
        default: a.rawValue
        }
    }
}
