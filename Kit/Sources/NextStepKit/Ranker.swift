import Foundation

/// 历史选择统计：某个上下文里每个动作被选了几次
public struct HistoryStats: Equatable, Sendable {
    /// 同来源 App × 同主类型
    public var contextual: [ActionID: Int]
    /// 只看主类型
    public var global: [ActionID: Int]

    public init(contextual: [ActionID: Int] = [:], global: [ActionID: Int] = [:]) {
        self.contextual = contextual
        self.global = global
    }

    public static let empty = HistoryStats()
}

public enum Ranker {
    /// 返回排好序的全部可用动作（分数高在前）。展示时再截前 maxVisible 个。
    ///
    /// - 智能排序开（默认）：config.order 里的位置折成基线分，再加内容类型、来源 App、历史频次；同分按 config.order 先后。
    /// - 智能排序关：严格按 config.order，只剔除对这段内容没意义的动作；分数只是名次的倒数，不再参与别的加分。
    /// - 隐藏的动作不出现。
    public static func rank(profile: ContentProfile, app: String?, history: HistoryStats = .empty,
                            config: ActionConfig = .default, editable: Bool = false, selection: String? = nil, hasSourceURL: Bool = false,
                            fromImage: Bool = false) -> [RankedAction] {
        let config = config.normalized()
        let order = config.order.map { ActionID(rawValue: $0) }
        let hidden = Set(config.hidden)
        let rewriteOK = editable && !profile.has(.url) && (selection.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).count >= RankingRules.rewriteMinLength } ?? true)
        let candidates = order.enumerated().filter { _, action in
            !hidden.contains(action.rawValue) && RankingRules.isEligible(action, profile: profile) && (action != .rewrite || rewriteOK)
        }
        guard config.smartRanking else {
            return candidates.enumerated().map { RankedAction(action: $1.element, score: Double(candidates.count - $0)) }
        }

        var result: [(position: Int, ranked: RankedAction)] = []
        let appBonus = appBonusTable(for: app)
        // 微信里选中的、或从图片（名片、截图）上识别出来的像自我介绍：「微信备注」这类预设加分（其余情况它和普通自定义动作一样按顺序排）
        let introBonus: Double = {
            guard let selection, fromImage || app.map(RankingRules.wechatIDs.contains) == true,
                  SelfIntroDetector.looksLikeIntro(selection) else { return 0 }
            return RankingRules.selfIntroBonus
        }()
        let ctxTotal = Double(history.contextual.values.reduce(0, +))
        let globalTotal = Double(history.global.values.reduce(0, +))

        for (position, action) in candidates {
            var score = RankingRules.baseline(atPosition: position)
            for kind in profile.kinds { score += RankingRules.kindBonus[kind]?[action] ?? 0 }
            score += appBonus[action] ?? 0
            if editable { score += RankingRules.editableBonus[action] ?? 0 }
            if introBonus > 0, let c = config.customAction(action), c.presetID == AIPresets.wechatRemarkID { score += introBonus }
            if ctxTotal > 0 {
                score += RankingRules.historyWeight * Double(history.contextual[action] ?? 0)
                    / (ctxTotal + RankingRules.historyPrior)
            }
            if globalTotal > 0 {
                score += RankingRules.historyWeight * RankingRules.globalHistoryFactor
                    * Double(history.global[action] ?? 0) / (globalTotal + RankingRules.historyPrior)
            }
            result.append((position, RankedAction(action: action, score: score)))
        }
        var sorted = result.sorted {
            $0.ranked.score != $1.ranked.score ? $0.ranked.score > $1.ranked.score : $0.position < $1.position
        }.map(\.ranked)
        // 摘录跟着复制走：有网址紧挨在复制前面，没有就紧挨在后面（输入框里选中时不插队，先是剪切 / 复制 / 粘贴；不靠加分凑，旧的存档顺序、同分的动作都不会把它们隔开）
        if !editable, let e = sorted.firstIndex(where: { $0.action == .excerpt }), sorted.contains(where: { $0.action == .copy }) {
            var excerpt = sorted.remove(at: e)
            let c = sorted.firstIndex { $0.action == .copy }!
            excerpt.score = sorted[c].score + (hasSourceURL ? RankingRules.excerptGapToCopy : -RankingRules.excerptGapToCopy)
            sorted.insert(excerpt, at: hasSourceURL ? c : c + 1)
        }
        return sorted
    }

    /// 小条上实际显示的顺序：智能排序开时，「复制」是最通用的下一步，排到小条之外时换进最后一格，
    /// 免得多点一次「…」（真实记录里 14 次选择有 3 次选了小条上看不到的动作，其中 2 次是复制）。
    /// 其余顺序不动；智能排序关（用户严格自定义）、复制被隐藏 / 已在小条里，原样返回。
    /// 来源有网址时，「摘录」同样要在小条上看得见：紧挨在「复制」前面（网页上选一段、点摘录是主线）。
    public static func barOrder(_ ranking: [ActionID], count: Int, smartRanking: Bool, excerptVisible: Bool = false) -> [ActionID] {
        guard smartRanking, count > 0 else { return ranking }
        var out = ranking
        if let i = out.firstIndex(of: .copy), i >= count {
            out.remove(at: i)
            out.insert(.copy, at: count - 1)
        }
        guard excerptVisible, count > 1, let e = out.firstIndex(of: .excerpt), e >= count else { return out }
        // 末尾两格留给「摘录 + 复制」（没有复制就只留最后一格给摘录），其余动作的先后不变
        let tail: [ActionID] = out.contains(.copy) ? [.excerpt, .copy] : [.excerpt]
        let rest = out.filter { !tail.contains($0) }
        let head = Array(rest.prefix(count - tail.count))
        return head + tail + rest.dropFirst(count - tail.count)
    }

    /// 0.69.0：可编辑框里「改写」排在小条之外时，在小条末尾多加一格给它——写东西时它要看得见，
    /// 但剪切 / 复制 / 粘贴和别的已上条的动作一个都不挤掉（中文短句多被认成短语、带日期还会让「加日程」占位，靠加分凑不稳）
    public static func withRewriteSlot(_ order: [ActionID], count: Int) -> (order: [ActionID], count: Int) {
        guard let i = order.firstIndex(of: .rewrite), i >= count else { return (order, count) }
        var out = order
        out.remove(at: i)
        out.insert(.rewrite, at: min(count, out.count))
        return (out, count + 1)
    }

    public static func appBonusTable(for app: String?) -> [ActionID: Double] {
        guard let app else { return [:] }
        for group in RankingRules.appGroups where group.ids.contains(app) { return group.bonus }
        if BrowserCatalog.isBrowser(app), let browser = RankingRules.appGroups.first(where: { $0.ids == RankingRules.browserIDs.sorted() }) { return browser.bonus }   // 卡 16：名单外的浏览器同待遇
        return [:]
    }
}
