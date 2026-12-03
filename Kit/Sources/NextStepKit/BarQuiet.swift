import Foundation

/// 2026-11-18：小条在某个 App 里连着自动弹出很多次都没人点，就不再在那里自动弹（快捷键、长按右键、面板照常）。
///
/// 依据：外部 8 台里有一台 15 天弹了 1531 次只点了 5 次，另一台 622 次点了 14 次——对他们小条基本是打扰。
/// 只看「这台机器、这个 App」的连续未用次数，全在本机，不上报 App 名（2026-11-01 红线）。
/// 和「这些 App 里不出现 Zapthen」（`BarSettings.excluded`）不同：那个连快捷键、缩写展开、条目记录都关；这里只停自动弹出。
public struct BarQuiet {
    public static let appsKey = "barQuietApps"
    public static let streakKey = "barQuietStreaks"
    /// 同一个 App 里连续自动弹出、一次都没点小条，达到这个数就停弹
    public static let threshold = 100
    /// 计数表最多记多少个 App（超出时清掉还没攒到一半的）
    static let maxTracked = 200

    let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// 已停弹的 App（bundle id）
    public var apps: [String] {
        get { defaults.stringArray(forKey: Self.appsKey) ?? [] }
        nonmutating set { defaults.set(newValue, forKey: Self.appsKey) }
    }

    public func isQuiet(_ app: String?) -> Bool {
        guard let app, !app.isEmpty else { return false }
        return apps.contains(app)
    }

    private var streaks: [String: Int] {
        get { (defaults.dictionary(forKey: Self.streakKey) as? [String: Int]) ?? [:] }
        nonmutating set { defaults.set(newValue, forKey: Self.streakKey) }
    }

    func streak(_ app: String) -> Int { streaks[app] ?? 0 }

    /// 自动弹出了一次（用户没点之前先记上）。返回 true = 这一次刚好到线：调用方据此把这个 App 停弹并提示。
    @discardableResult
    public func noteShown(app: String?) -> Bool {
        guard let app, !app.isEmpty, !isQuiet(app) else { return false }
        var s = streaks
        let n = (s[app] ?? 0) + 1
        s[app] = n
        if s.count > Self.maxTracked { s = s.filter { $0.value >= Self.threshold / 2 || $0.key == app } }
        streaks = s
        guard n >= Self.threshold else { return false }
        quiet(app)
        return true
    }

    /// 在这个 App 里用了小条（点了动作或「…」）：计数清零
    public func notePicked(app: String?) {
        guard let app, !app.isEmpty else { return }
        var s = streaks
        guard s[app] != nil else { return }
        s[app] = nil
        streaks = s
    }

    func quiet(_ app: String) {
        var a = apps
        if !a.contains(app) { a.append(app) }
        apps = a
        var s = streaks
        s[app] = nil
        streaks = s
    }

    /// 撤销 / 在设置里放回：重新开始计数
    public func restore(_ app: String) {
        apps = apps.filter { $0 != app }
        notePicked(app: app)
    }
}
