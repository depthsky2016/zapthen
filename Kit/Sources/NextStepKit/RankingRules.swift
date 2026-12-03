import Foundation

/// 排序规则和权重集中在这一个文件。每周按真实记录调这里就行，Ranker 本身不含数字。
///
/// 分数 = 基础分 + Σ 内容类型加分 + 来源 App 加分 + 历史频次加分
public enum RankingRules {
    // MARK: 基础分（没有任何线索时的先后）
    public static let base: [ActionID: Double] = [
        .ask: 30, .translate: 20, .flomo: 30, .calendar: 10, .todo: 10,
        .dayOne: 15, .google: 20, .kagi: 15, .openURL: 0, .copy: 15,
        .cut: 5, .paste: 5, .lookup: 5, .notes: 10, .excerpt: 14, .rewrite: 1,
    ]

    /// 用户排序折成基线分的「台阶」：就是上面 base 的取值从高到低排开。
    /// 动作在用户顺序里排第 i 位，基线分就是第 i 个台阶；排在台阶之外（第 10 位以后，多半是新加的自定义动作）为 0。
    /// 默认顺序下每个内置动作拿到的基线分和 base 完全一样；拖动之后，名次换的是台阶，不是分数本身，
    /// 所以内容类型加分（最多 +100）、来源 App 加分、历史频次仍然能压过你的顺序。
    public static let baselineSlots: [Double] = base.values.sorted(by: >)

    public static func baseline(atPosition i: Int) -> Double {
        i >= 0 && i < baselineSlots.count ? baselineSlots[i] : 0
    }

    // MARK: 内容类型加分
    public static let kindBonus: [ContentKind: [ActionID: Double]] = [
        .url: [.openURL: 100, .copy: 15, .flomo: 15, .dayOne: 10, .google: -10, .kagi: -10, .translate: -20],
        .dateTime: [.calendar: 80, .todo: 30],
        .todoLike: [.todo: 80, .calendar: 25, .flomo: 5],
        .english: [.translate: 50, .ask: 10, .lookup: 20],
        .chinese: [.ask: 15, .flomo: 10, .translate: -10],
        .shortPhrase: [.google: 25, .translate: 20, .ask: 20, .kagi: 10, .lookup: 15],
        .sentence: [.ask: 20, .flomo: 15, .rewrite: 10],
        .longParagraph: [.rewrite: 10, .ask: 40, .flomo: 30, .translate: 15, .dayOne: 15, .google: -15, .kagi: -15],
    ]

    /// 选区在可编辑输入框里：剪切、复制、粘贴是最常用的下一步（和 PopClip 一样），压过「问一下」
    /// 0.69.0：「改写」只在这里出现（不可编辑时不进候选），加分让它进小条但不抢剪切 / 复制 / 粘贴：一句话时与复制同分、排在后面
    public static let editableBonus: [ActionID: Double] = [.cut: 90, .copy: 60, .paste: 70, .rewrite: 65]
    /// 「改写」最少要选中几个字（一个词改不出什么）
    public static let rewriteMinLength = 6

    /// 浏览器的 bundle id：来源是它们时，「摘录」按「有网址」排（地址在点动作时才读）
    public static let browserIDs: Set<String> = ["com.apple.Safari", "com.google.Chrome", "com.microsoft.edgemac", "company.thebrowser.Browser",
                                                  "org.mozilla.firefox", "com.brave.Browser", "com.vivaldi.Vivaldi"]

    // MARK: 来源 App 加分（按 bundle id 精确匹配，同一组共用一份加分）
    public static let appGroups: [(ids: [String], bonus: [ActionID: Double])] = [
        // 浏览器：读东西、查东西、存下来
        (browserIDs.sorted(),
         [.google: 10, .kagi: 10, .translate: 10, .flomo: 10, .dayOne: 5]),
        // 邮件：多半是要跟进的事和约的时间
        (["com.apple.mail", "com.microsoft.Outlook", "com.readdle.smartemail-Mac"],
         [.todo: 25, .calendar: 20]),
        // 聊天：同上
        (["com.apple.MobileSMS", "com.tencent.xinWeChat", "com.electron.lark", "com.bytedance.macos.feishu",
          "com.tinyspeck.slackmacgap", "ru.keepcoder.Telegram"],
         [.todo: 20, .calendar: 20]),
        // 开发环境：问一下、查一下
        (["com.apple.dt.Xcode", "com.apple.Terminal", "com.googlecode.iterm2", "com.microsoft.VSCode",
          "com.todesktop.230313mzl4w4u92", "dev.warp.Warp-Stable", "com.mitchellh.ghostty"],
         [.ask: 30, .google: 10, .copy: 5]),
        // 阅读：翻译、问、摘录
        (["com.apple.iBooksX", "com.apple.Preview", "com.amazon.Kindle", "com.readdle.PDFExpert-Mac"],
         [.translate: 20, .ask: 15, .dayOne: 15, .flomo: 15]),
        // 笔记：本来就在记，待办优先
        (["com.apple.Notes", "md.obsidian", "com.culturedcode.ThingsMac"],
         [.todo: 10]),
    ]

    /// 微信：来源 App 是它、选中内容像自我介绍时，「微信备注」加这么多分（压过「问一下」等，排到最前）
    public static let wechatIDs: Set<String> = ["com.tencent.xinWeChat"]
    public static let selfIntroBonus: Double = 90

    // MARK: 历史频次
    /// 「同一来源 App × 同一主类型」里某个动作被选的占比，乘这个系数
    public static let historyWeight: Double = 80
    /// 平滑：样本少时占比向 0 收缩，避免选一次就翻盘
    public static let historyPrior: Double = 3
    /// 只按主类型（不分 App）的全局占比，权重打折
    public static let globalHistoryFactor: Double = 0.4

    // MARK: 摘录
    /// 摘录相对「复制」的位置（智能排序开时）：来源有网址就排在复制前面，没有就排在复制后面。
    /// 不用加分去凑，而是直接跟着复制的分数走，所以用户存过的旧顺序、内容类型、来源 App 怎么变，这条关系都成立。
    public static let excerptGapToCopy: Double = 0.5

    // MARK: 展示
    /// 面板最多列几个（数字键 1～9）
    public static let maxVisible = 15

    /// 某个动作在这段内容上是否有意义。不符合的不进列表。
    public static func isEligible(_ action: ActionID, profile: ContentProfile) -> Bool {
        switch action {
        case .openURL: profile.has(.url)
        default: true
        }
    }
}
