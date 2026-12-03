import Foundation

// 0.26.0：随手面板首页上方的「常驻快捷方式」大图标网格。
// 内容 = 用户自己固定的（App / 网址 / 快捷指令）排在前面，剩下的位置用最近常用的 App 补满；一排 8 个，最多 2 排。
// 纯逻辑，单测直接数个数、查顺序、走方向键。

public struct HomeGridItem: Identifiable, Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        case pinned(PinnedEntry)
        case recentApp(AppChip)
    }
    public let source: Source
    public var id: String {
        switch source { case .pinned(let e): "p-" + e.id; case .recentApp(let c): "a-" + c.id }
    }
    public var isPinned: Bool { if case .pinned = source { true } else { false } }
    /// 完整名字（辅助功能 / 悬停提示用）
    public var name: String {
        switch source { case .pinned(let e): e.name; case .recentApp(let c): c.name }
    }
    /// 格子里显示的名字：格子够宽，尽量整名，放不下才按词截
    public var shortName: String { AppChipName.gridShort(name) }
    /// 取真图标用的 bundle id（App 类固定入口 / 最近常用的 App）；网址和快捷指令没有
    public var appBundleID: String? {
        switch source {
        case .pinned(let e): e.kind == .app ? e.value : nil
        case .recentApp(let c): c.id
        }
    }
    /// 0.39.0：固定的是网站面板里的网站时，格子用它的图标（取不到画首字母方块）
    public var siteID: String? { if case .pinned(let e) = source { e.siteID } else { nil } }
    /// 已经知道路径时（最近常用的 App）直接给
    public var appPath: String? { if case .recentApp(let c) = source { c.path } else { nil } }
    /// 没有 App / 网站真图标时：专属图标 → 网址的网站图标 → 名字首字
    var iconID: String { if case .pinned(let e) = source { e.iconID } else { "" } }
    var iconHost: String? { if case .pinned(let e) = source { e.iconHost } else { nil } }
    /// 没有真图标时的符号：网址 link，快捷指令 square.stack.3d.up，App 取不到图标时 macwindow
    public var symbol: String {
        switch source { case .pinned(let e): e.symbol; case .recentApp: "macwindow" }
    }
}

public enum GridDirection: Sendable { case up, down, left, right }

public enum HomeGrid {
    public static let columns = 8
    public static let maxRows = 2
    public static let limit = columns * maxRows      // 16

    /// 固定的在前（用户排的顺序），空位用最近常用的 App 补满（跳过已固定的 App），一共不超过 16 个。
    /// 没有任何固定的、最近常用的 App 又不足 3 个时整块不显示（格子太稀不像一个入口）。
    public static func build(pinned: [PinnedEntry], chips: [AppChip]) -> [HomeGridItem] {
        let fixed = pinned.filter(\.isValid).prefix(limit)
        let fixedApps = Set(fixed.filter { $0.kind == .app }.map(\.value))
        let fill = chips.filter { !fixedApps.contains($0.id) }
        if fixed.isEmpty, fill.count < RecentAppRanker.minimumToShow { return [] }
        let items = fixed.map { HomeGridItem(source: .pinned($0)) } + fill.map { HomeGridItem(source: .recentApp($0)) }
        return Array(items.prefix(limit))
    }

    /// 按每排 8 个切成行
    public static func rows(_ items: [HomeGridItem]) -> [[HomeGridItem]] {
        stride(from: 0, to: items.count, by: columns).map { Array(items[$0..<min($0 + columns, items.count)]) }
    }

    /// 方向键移动：返回新位置；nil = 走出了网格（向上走出第一排没有去处，向下走出最后一排 = 回列表，由调用方分辨）。
    /// 左右不换行、不循环；向下落到最后一排比上一排短的位置时，落在这一排最后一个。
    public static func move(from index: Int, _ dir: GridDirection, count: Int) -> Int? {
        guard count > 0, (0..<count).contains(index) else { return nil }
        switch dir {
        case .left: return index % columns == 0 ? index : index - 1
        case .right: return (index % columns == columns - 1 || index + 1 >= count) ? index : index + 1
        case .up: return index - columns >= 0 ? index - columns : nil
        case .down:
            let next = index + columns
            if next < count { return next }
            // 下面一排存在但比较短：落在最后一个；已经是最后一排：走出网格
            let lastRowStart = (count - 1) / columns * columns
            return index >= lastRowStart ? nil : count - 1
        }
    }
}
