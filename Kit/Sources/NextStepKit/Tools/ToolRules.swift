import Foundation

// 0.23.0 H7：规则表带生效期。个税税率、年终奖政策、LPR、公积金利率、五险一金缴费基数上限，以前写死在各工具里，过期了也没人知道。
// 这里收成一份：每条规则有生效日、截止日（nil = 没有写明截止）、来源。结果下面写出「规则生效期」，过了截止日就加一句「规则可能已更新」。
// 日期都是 `yyyy-MM-dd` 字符串，按字典序比较即可；纯逻辑，没有系统调用。

struct ToolRule: Equatable, Sendable {
    let id: String
    let title: String
    /// 数值型规则（利率、封顶额）的当前值；税率表这类没有单个数值，nil
    let value: Double?
    let validFrom: String
    /// 最后一天（含）；nil = 没有写明截止
    let validUntil: String?
    let source: String

    func isExpired(on ymd: String) -> Bool { validUntil.map { ymd > $0 } ?? false }
    var span: String { validFrom + " ~ " + (validUntil ?? L("暂无截止日")) }
}

enum ToolRules {
    /// 5 年期以上 LPR：每月 20 日公布，下一次公布前有效
    static let lpr5y = ToolRule(id: "lpr5y", title: L("5 年期以上 LPR"), value: 3.5, validFrom: "2026-10-20", validUntil: "2026-11-19", source: L("全国银行间同业拆借中心每月 20 日公布"))
    /// 个人住房公积金贷款利率（5 年以上）
    static let fundRate5y = ToolRule(id: "fund5y", title: L("公积金贷款利率（5 年以上）"), value: 2.6, validFrom: "2025-05-08", validUntil: nil, source: L("中国人民银行"))
    /// 综合所得七级超额累进税率表（年）
    static let incomeTaxTable = ToolRule(id: "tax-annual", title: L("综合所得税率表"), value: nil, validFrom: "2019-01-01", validUntil: nil, source: L("个人所得税法"))
    /// 每月基本减除费用 5000 元
    static let taxThreshold = ToolRule(id: "tax-threshold", title: L("每月基本减除费用 5000 元"), value: 5000, validFrom: "2018-10-01", validUntil: nil, source: L("个人所得税法"))
    /// 年终奖单独计税的优惠政策：到 2027-12-31
    static let bonusSeparate = ToolRule(id: "tax-bonus", title: L("年终奖单独计税"), value: nil, validFrom: "2022-01-01", validUntil: "2027-12-31", source: L("财政部 税务总局公告 2023 年第 30 号"))
    /// 劳务报酬预扣预缴（居民个人）：每次收入减 800 / 20%，三级预扣率
    static let laborPrepay = ToolRule(id: "tax-labor", title: L("劳务报酬预扣率表"), value: nil, validFrom: "2019-01-01", validUntil: nil, source: L("国家税务总局公告 2018 年第 61 号"))
    /// 五险一金缴费基数上限（元/月，一线城市量级）：各地每年 7 月调整
    static let insuranceCap = ToolRule(id: "ins-cap", title: L("五险一金缴费基数上限"), value: 35_283, validFrom: "2025-07-01", validUntil: "2026-06-30", source: L("北京 2025 年度口径，各地每年 7 月调整"))
    /// 年度汇算：居民个人综合所得，次年 3 月 1 日至 6 月 30 日办理
    static let annualReconcile = ToolRule(id: "tax-reconcile", title: L("个税年度汇算"), value: nil, validFrom: "2019-01-01", validUntil: nil, source: L("个人所得税法实施条例"))

    static func ymd(_ ctx: ToolContext) -> String { Fmt.ymd(ctx.now, ctx.calendar) }

    /// 结果下面的两类说明：一行「规则生效期」，以及过期规则的「可能已更新」
    static func notes(_ rules: [ToolRule], ctx: ToolContext) -> [String] {
        let today = ymd(ctx)
        var out = [L("规则生效期：%@", rules.map { $0.title + " " + $0.span }.joined(separator: "；"))]
        let stale = rules.filter { $0.isExpired(on: today) }
        if !stale.isEmpty {
            out.append(L("规则可能已更新：%@ 的有效期已过，结果仅供参考，请以官方最新公布为准。", stale.map(\.title).joined(separator: "、")))
        }
        return out
    }
}
