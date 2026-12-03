import Foundation

// 0.25.0：随手面板首页（不打字时）重排。规则见 docs/research/2026-10-30-设置与面板信息架构.md 第三节：
// 一个对象一行，回车执行最可能的动作，→ / Tab 展开全部动作；总行数 ≤ 6，分组标题 ≤ 2（此刻 / 最近；0.45.0 起改名，原「眼前 / 常用」）。
// 这里全是纯逻辑（没有 AppKit），单测直接数行数。

/// 设置 →「随手面板」→「首页显示」：每项一个开关，默认值保持原有行为（全开）
public struct HomeOptions: Equatable, Sendable {
    public var showApps = true
    public var showClip = true
    public var showPage = true
    public var showRecent = true
    public init(showApps: Bool = true, showClip: Bool = true, showPage: Bool = true, showRecent: Bool = true) {
        self.showApps = showApps; self.showClip = showClip; self.showPage = showPage; self.showRecent = showRecent
    }

    public static func load(_ defaults: UserDefaults = .standard) -> HomeOptions {
        func flag(_ key: String) -> Bool { defaults.object(forKey: key) == nil ? true : defaults.bool(forKey: key) }
        return HomeOptions(showApps: flag(BarSettings.homeShowAppsKey), showClip: flag(BarSettings.homeShowClipKey),
                           showPage: flag(BarSettings.homeShowPageKey), showRecent: flag(BarSettings.homeShowRecentKey))
    }
}

extension BarSettings {
    public var homeOptions: HomeOptions {
        get { HomeOptions.load(defaults) }
        nonmutating set {
            defaults.set(newValue.showApps, forKey: Self.homeShowAppsKey)
            defaults.set(newValue.showClip, forKey: Self.homeShowClipKey)
            defaults.set(newValue.showPage, forKey: Self.homeShowPageKey)
            defaults.set(newValue.showRecent, forKey: Self.homeShowRecentKey)
        }
    }
    public static let homeShowAppsKey = "homeShowApps"
    public static let homeShowClipKey = "homeShowClip"
    public static let homeShowPageKey = "homeShowPage"
    public static let homeShowRecentKey = "homeShowRecent"
}

/// 首页的一行 = 一个对象（刚复制的一段字、当前页面、一个常用入口……）
public struct HomeLine: Identifiable, Equatable {
    public enum Group: String, Sendable { case nearby, frequent }
    public let id: Int
    public let group: Group
    public let symbol: String
    /// 常用入口里的 App：App 层按这个 bundle id 取真图标（Kit 不碰 NSWorkspace）
    public let appBundleID: String?
    public let title: String
    /// 时间（「20 小时前」），不写域名；说明行 =「来源 · 时间」
    public let meta: String?
    public let thumbPath: String?
    /// 回车执行的是第一个；→ / Tab 展开的是全部
    public let actions: [EntryRow]
    /// 高亮时右侧显示的「↩ 动作名」
    public let actionName: String
    public let digit: Int?
    /// 0.45.0：这一行的身份——类型（决定图标底色）、来源（说明行第一段）、是否像密钥（标题已遮）
    public var kind: RowKind = .tool(.calc)
    public var source: String = ""
    public var secret = false
    /// 网页行图标右下角叠的来源浏览器 App 图标（bundle id）
    public var badgeAppID: String? = nil
    /// 0.46.0：网页行的站点主机名（取网站自己的图标用）；不是网页行为 nil
    public var siteHost: String? = nil
    public var primary: EntryRow { actions[0] }
    /// 默认动作之外还有几个动作（不算剪贴板展开后追加的「最近 9 条」「打开粘贴列表」）
    public var moreCount: Int { max(0, actions.filter { $0.id > -100 }.count - 1) }
    /// 说明行全文：来源 · 时间
    public var detailText: String { RowIdentity(kind: kind, source: source, secret: secret).detail(time: meta) }
    public var expandable: Bool { actions.count > 1 }
}

public enum HomeCursor: Equatable, Sendable {
    case line(Int)
    case action(line: Int, index: Int)
    public var lineID: Int { switch self { case .line(let i): i; case .action(let i, _): i } }
}

public enum HomeLayout {
    /// 首页最多几行（R5 预算）
    public static let lineLimit = 6
    /// 「此刻」最多几行，剩下的给「最近」
    public static let nearbyLimit = 4
    /// 刚复制的东西多久内算「眼前」
    public static let clipFreshness: TimeInterval = 600

    private struct Draft {
        var group: HomeLine.Group
        var symbol: String
        var appBundleID: String? = nil
        var title: String
        var meta: String? = nil
        var thumb: String? = nil
        var actions: [EntryRow]
        var actionName: String
        var kind: RowKind = .tool(.calc)
        var source: String = ""
        var secret = false
        var badgeAppID: String? = nil
        var siteHost: String? = nil

        /// 正文像密钥就遮住并换成锁图标和「像是密钥，已遮住」；回车 / 复制仍拿 actions 里的原文
        init(group: HomeLine.Group, symbol: String, appBundleID: String? = nil, title: String, meta: String? = nil, thumb: String? = nil,
             actions: [EntryRow], actionName: String, kind: RowKind, source: String? = nil, badgeAppID: String? = nil, siteHost: String? = nil, rawText: String? = nil) {
            let id = RowIdentity.make(kind, text: rawText, source: source)
            self.group = group; self.symbol = id.symbol(default: symbol); self.appBundleID = id.secret ? nil : appBundleID
            self.title = id.secret ? SecretMask.masked(rawText ?? title) : title
            self.meta = meta; self.thumb = id.secret ? nil : thumb
            self.actions = actions; self.actionName = actionName
            self.kind = kind; self.source = id.source; self.secret = id.secret; self.badgeAppID = badgeAppID; self.siteHost = siteHost
        }
    }

    /// sections 是 EntryModel 按旧规则排好的分区（行里带命令）；这里按「一个对象一行」重新折叠
    static func build(sections: [EntrySection], inputs: EntryInputs, options: HomeOptions, now: Date) -> [HomeLine] {
        let bannerDraft: Draft? = inputs.banner.map {
            Draft(group: $0.kind == .tryIt ? .frequent : .nearby, symbol: $0.symbol, title: $0.title,
                  actions: [EntryRow(id: -1, zone: .banner, command: .banner($0), title: $0.title, detail: "", symbol: $0.symbol, digit: nil)], actionName: $0.actionName,
                  kind: .tool(.calc), source: $0.kind == .tryIt ? L("试试") : L("提示"))
        }
        var nearby: [Draft] = []
        var favorites: [Draft] = [], notes: [Draft] = [], recents: [Draft] = []
        var seenTool = Set<String>()          // ★ 常用与最近算过是同一条结果时只留一行（★ 优先，分区里 ★ 在前）
        for s in sections {
            guard let first = s.rows.first else { continue }
            switch first.zone {
            case .selection:
                nearby.append(Draft(group: .nearby, symbol: "text.cursor", title: s.preview ?? "", actions: s.rows, actionName: first.title, kind: .selection, rawText: s.preview))
            case .image:
                if case .fileToolsHint = first.command {
                    nearby.append(Draft(group: .nearby, symbol: "puzzlepiece.extension", title: first.title, meta: s.preview, actions: s.rows, actionName: first.detail, kind: .tool(.file), source: L("访达里选中的")))
                } else {
                    nearby.append(Draft(group: .nearby, symbol: "doc.on.doc", title: s.preview ?? s.label, actions: s.rows, actionName: first.title, kind: .file, source: L("访达里选中的")))
                }
            case .clip:
                guard options.showClip else { continue }
                let isImage = first.command == .pasteClipImage
                let ago = inputs.clipboard?.changedAt.map { agoText($0, now: now) }
                // 0.32.0：展开后在动作下面接「最近 9 条」和「打开粘贴列表」（只在首页展开里出现，不进搜索用的 rows）
                let acts = s.rows + (inputs.clipSend.map(clipExtras) ?? [])
                nearby.append(Draft(group: .nearby, symbol: isImage ? "photo" : "doc.on.clipboard", title: s.preview ?? s.label, meta: ago,
                                    thumb: s.thumbPath, actions: acts, actionName: first.title, kind: .clipboard, rawText: isImage ? nil : (inputs.clipboard?.text ?? s.preview)))
            case .page, .recentPage:
                guard options.showPage else { continue }
                let browserID = inputs.page?.app
                let browserName = browserID.flatMap { id in inputs.installedBrowsers.first { $0.bundleID == id }?.name ?? BrowserCatalog.all.first { $0.bundleID == id }?.name }
                nearby.append(Draft(group: .nearby, symbol: "globe", title: s.preview ?? s.label, actions: s.rows, actionName: first.title, kind: .web,
                                    source: RowIdentity.webSource(browserName: browserName, recent: first.zone == .recentPage), badgeAppID: browserID,
                                    siteHost: inputs.page.flatMap { p -> String? in if case .web(let u, _) = p.target { return SiteIconStore.host(of: u) } else { return nil } }))
            case .file:
                guard options.showPage else { continue }
                nearby.append(Draft(group: .nearby, symbol: "doc", title: s.preview ?? s.label, actions: s.rows, actionName: first.title, kind: .file))
            case .note:
                guard options.showRecent else { continue }
                for (r, note) in zip(s.rows, inputs.recentNotes.filter { $0.kind == .note }) {
                    notes.append(Draft(group: .frequent, symbol: note.kind == .excerpt ? "quote.opening" : "note.text", title: r.title, meta: agoText(note.created, now: now), actions: [r], actionName: L("打开"),
                                       kind: .note, source: RowIdentity.noteSource(excerpt: note.kind == .excerpt), rawText: note.text.isEmpty ? r.title : note.text))
                }
            case .toolFavorite:
                for r in s.rows {
                    if case .toolFavorite(let sc) = r.command, !seenTool.insert(sc.dedupeKey).inserted { continue }
                    favorites.append(Draft(group: .frequent, symbol: "star.fill", title: joined(r), actions: [r], actionName: L("打开"), kind: .favorite))
                }
            case .toolRecent:
                guard options.showRecent else { continue }
                for r in s.rows {
                    if case .toolRecent(let sc) = r.command, !seenTool.insert(sc.dedupeKey).inserted { continue }
                    recents.append(Draft(group: .frequent, symbol: r.symbol, title: joined(r), actions: [r], actionName: L("复制"), kind: .calc))
                }
            case .banner, .health:
                continue
            case .pinned:
                continue            // 0.26.0：常用入口并进首页上方的「常驻快捷方式」网格，不再占列表行
            }
        }
        // 0.29.0：提示行占 6 行预算里的一行——这次更新 / 场景提示排在「眼前」最上面，试试排在最后
        let topBanner = bannerDraft.flatMap { $0.group == .nearby ? $0 : nil }
        let bottomBanner = bannerDraft.flatMap { $0.group == .frequent ? $0 : nil }
        let nearbyKept = Array(nearby.prefix(nearbyLimit - (topBanner == nil ? 0 : 1)))
        // 常用：★ 常用、最近笔记、最近算过依次补，一共不超过 lineLimit 行
        var left = max(0, lineLimit - nearbyKept.count - (topBanner == nil ? 0 : 1) - (bottomBanner == nil ? 0 : 1))
        func take(_ list: ArraySlice<Draft>) -> [Draft] {
            let got = Array(list.prefix(left))
            left -= got.count
            return got
        }
        // 0.31.0：健康提醒一行排在「常用」最前（占预算里的一行，挤掉的是最后的「最近算过」）；没有数字键，免得手滑记一杯
        var healthDrafts: [Draft] = []
        if let h = inputs.healthLine, left > 0 {
            left -= 1
            var acts: [EntryRow] = []
            if h.hasHealth {
                if h.hasWater { acts.append(EntryRow(id: -2, zone: .health, command: .healthCup, title: L("记一杯水"), detail: "", symbol: ToolPlugin.health.symbol, digit: nil)) }
                acts.append(EntryRow(id: -3, zone: .health, command: h.paused ? .healthResume : .healthPause, title: h.paused ? L("恢复提醒") : L("暂停提醒 1 小时"), detail: "", symbol: h.paused ? "play.circle" : "pause.circle", digit: nil))
            }
            if h.canJoin { acts.append(EntryRow(id: -4, zone: .health, command: .runCommand("meeting.join"), title: L("入会"), detail: "", symbol: "video", digit: nil)) }
            if acts.isEmpty, let fb = h.fallbackCommand { acts.append(EntryRow(id: -5, zone: .health, command: .runCommand(fb), title: L("打开设置"), detail: "", symbol: "gearshape", digit: nil)) }
            healthDrafts = acts.isEmpty ? [] : [Draft(group: .frequent, symbol: h.hasHealth ? h.glyph : TodayLine.symbol, title: h.text, actions: acts, actionName: acts[0].title,
                                                      kind: .health, source: h.hasHealth ? RowIdentity.healthSource(glyph: h.glyph) : L("今天"))]
        }
        let commonOrdered = healthDrafts + take(favorites[...]) + take(notes[...]) + take(recents[...])
        var out: [HomeLine] = []
        var digitCount = 0          // 提示行不占数字键
        for d in (topBanner.map { [$0] } ?? []) + nearbyKept + commonOrdered + (bottomBanner.map { [$0] } ?? []) {
            let id = out.count
            let isBanner = d.actions.first?.zone == .banner
            let noDigit = isBanner || d.actions.first?.zone == .health
            if !noDigit { digitCount += 1 }
            out.append(HomeLine(id: id, group: d.group, symbol: d.symbol, appBundleID: d.appBundleID, title: d.title, meta: d.meta, thumbPath: d.thumb,
                                actions: d.actions, actionName: d.actionName, digit: !noDigit && digitCount <= 9 ? digitCount : nil,
                                kind: d.kind, source: d.source, secret: d.secret, badgeAppID: d.badgeAppID, siteHost: d.siteHost))
        }
        return out
    }

    /// 0.32.0：剪贴板那一行展开后多出来的行：最近 9 条 + 「打开粘贴列表」。id 用负数，不占数字键
    static func clipExtras(_ cs: ClipSendConfig) -> [EntryRow] {
        var out: [EntryRow] = []
        for (k, r) in cs.recent.prefix(ClipSendConfig.recentLimit).enumerated() {
            out.append(EntryRow(id: -100 - k, zone: .clip, command: .clipRecent(id: r.id, isImage: r.isImage), title: r.title, detail: r.detail,
                                symbol: r.isImage ? "photo" : "clock", digit: nil))
        }
        out.append(EntryRow(id: -200, zone: .clip, command: .clipOpenList, title: L("打开粘贴列表"), detail: "", symbol: "list.clipboard", digit: nil))
        return out
    }

    private static func joined(_ r: EntryRow) -> String { r.detail.isEmpty ? r.title : r.title + " = " + r.detail }

    /// 只写多久前；45 秒内写「刚刚」
    static func agoText(_ date: Date, now: Date) -> String {
        if now.timeIntervalSince(date) < 45 { return L("刚刚") }
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: Localizer.effectiveLanguage)
        f.unitsStyle = .short
        return f.localizedString(for: date, relativeTo: now)
    }

    /// 一行行的分组标题（按出现顺序，相邻同组只出一个）
    public static func headers(_ lines: [HomeLine]) -> [(lineID: Int, label: String)] {
        var out: [(Int, String)] = []
        var last: HomeLine.Group?
        for l in lines where l.group != last {
            out.append((l.id, l.group == .nearby ? L("此刻") : L("最近")))
            last = l.group
        }
        return out
    }
}

// MARK: - 常用 App 一排：名字缩短

public enum AppChipName {
    /// 开头厂商词（只在代码里用，界面不显示）
    static let vendorWords: Set<String> = ["microsoft", "google", "adobe", "apple", "jetbrains", "tencent", "alibaba", "baidu", "netease"]
    /// 一格放得下的宽度（CJK 一个字算 1，拉丁字母约 0.55）
    static let maxUnits: Double = 4.6
    /// 只剩一个词时放宽到 6.4：视图里标签可以缩到 72%（`minimumScaleFactor`），整个词放得下就不截
    static let singleWordMaxUnits: Double = 6.4

    static func units(_ s: String) -> Double {
        s.unicodeScalars.reduce(0) { $0 + ($1.value > 0x2E7F ? 1.0 : ($1 == " " ? 0.3 : 0.55)) }
    }

    /// 先去掉开头的厂商词，还放不下就按词截（不截半个词）；单个词本身就放不下才加省略号
    public static func short(_ name: String) -> String { short(name, maxUnits: maxUnits, singleWordMaxUnits: singleWordMaxUnits) }

    /// 0.26.0 大格子（约 77pt 宽、11.5pt 字）能放的宽度
    public static func gridShort(_ name: String) -> String { short(name, maxUnits: 7.0, singleWordMaxUnits: 8.4) }

    static func short(_ name: String, maxUnits: Double, singleWordMaxUnits: Double) -> String {
        var words = name.split(separator: " ").map(String.init)
        if words.count > 1, let f = words.first, vendorWords.contains(f.lowercased()) { words.removeFirst() }
        var out = words.joined(separator: " ")
        if units(out) <= maxUnits { return out }
        while words.count > 1 {
            words.removeLast()
            out = words.joined(separator: " ")
            if units(out) <= maxUnits { return out }
        }
        // 只剩一个词：整个词放得下（标签缩一点）就不截；实在太长才按字截，加省略号
        let word = words.first ?? name
        if units(word) <= singleWordMaxUnits { return word }
        var chars = Array(word)
        while chars.count > 1, units(String(chars) + "…") > singleWordMaxUnits { chars.removeLast() }
        return String(chars) + "…"
    }
}
