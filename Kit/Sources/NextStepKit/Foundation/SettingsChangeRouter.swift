import Foundation

// 卡 60：设置变化只有一个订阅点。
// 以前 `AppDelegate` 订 `UserDefaults.didChangeNotification`，任何一次写入（遥测、索引、工具包缓存、窗口位置…）都把全部快捷键重登记一遍，
// 每次又是两轮命令表重建。现在订阅点收口到这里：每条「路」声明自己关心哪些键，通知来了只比较这些键的前后值，
// 没变的路不跑。需要「每次都跑」的老逻辑（小条开关、剪贴板历史…）登记成 `alwaysRun`，行为与改前一致。
// 命令表自己也会变（装包、卸载小工具时登记 / 撤销命令，不一定伴随一次设置写入），所以每条路可以再带一个「额外指纹」。

@MainActor
public final class SettingsChangeRouter {
    public struct Route {
        public let name: String
        /// 关心的键（精确匹配）
        public let keys: Set<String>
        /// 关心的键前缀（`shortcut.` 这类按命令 id 展开的键）
        public let prefixes: [String]
        /// 不在设置里、但也会让这条路过期的东西（命令表修订号）；默认没有
        public let extra: () -> Int
        public init(name: String, keys: Set<String> = [], prefixes: [String] = [], extra: @escaping () -> Int = { 0 }) {
            self.name = name; self.keys = keys; self.prefixes = prefixes; self.extra = extra
        }
    }

    private struct Tracked {
        let route: Route
        var last: [String: NSObject]
        var lastExtra: Int
    }

    private let defaults: UserDefaults
    private let domain: String
    private var tracked: [Tracked] = []
    private var observer: NSObjectProtocol?
    /// 一次通知里哪些路变了（含 `alwaysRun`）；顺序 = 登记顺序
    public var onChange: (_ changed: [String]) -> Void = { _ in }
    /// 每次通知都算「变了」的路名（老逻辑原样每次跑）
    public static let alwaysRun = "always"
    /// 单测用：每条路被判定「变了」的次数
    public private(set) var fired: [String: Int] = [:]
    public private(set) var evaluations = 0

    /// - Parameter domain: 读哪个持久域做快照。生产里是 App 的 bundle id；单测传自己 suite 的名字
    public init(defaults: UserDefaults = .standard, domain: String = Bundle.main.bundleIdentifier ?? "") {
        self.defaults = defaults; self.domain = domain
    }

    /// 登记一条路，并立刻记下当前的快照作为基线（之后只有相对基线变了才算）
    public func add(_ route: Route) {
        let snap = snapshot()
        tracked.append(Tracked(route: route, last: Self.filter(snap, route), lastExtra: route.extra()))
    }

    /// 订阅系统通知。**整个产品里唯一订 `UserDefaults.didChangeNotification` 的地方**（守卫规则 24）。
    /// 先跳回主队列的下一拍再比较，和改前一样：不在 `set` 的调用栈里跑处理。
    public func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.evaluate() }
        }
    }

    public func stop() {
        if let o = observer { NotificationCenter.default.removeObserver(o) }
        observer = nil
    }

    /// 比较并分发。返回变了的路名（`always` 永远在最前）
    @discardableResult
    public func evaluate() -> [String] {
        evaluations += 1
        var changed: [String] = [Self.alwaysRun]
        let snap = snapshot()
        for i in tracked.indices {
            let now = Self.filter(snap, tracked[i].route)
            let extra = tracked[i].route.extra()
            if !Self.equal(now, tracked[i].last) || extra != tracked[i].lastExtra {
                tracked[i].last = now; tracked[i].lastExtra = extra
                changed.append(tracked[i].route.name)
            }
        }
        for name in changed { fired[name, default: 0] += 1 }
        onChange(changed)
        return changed
    }

    // MARK: 内部

    /// 只读 App 自己的持久域（几百个键，几十微秒），不读系统全局域
    private func snapshot() -> [String: NSObject] {
        guard let d = defaults.persistentDomain(forName: domain) else { return [:] }
        var out: [String: NSObject] = [:]
        out.reserveCapacity(d.count)
        for (k, v) in d { if let o = v as? NSObject { out[k] = o } }
        return out
    }

    private static func filter(_ snap: [String: NSObject], _ route: Route) -> [String: NSObject] {
        var out: [String: NSObject] = [:]
        for (k, v) in snap where route.keys.contains(k) || route.prefixes.contains(where: { k.hasPrefix($0) }) { out[k] = v }
        return out
    }

    private static func equal(_ a: [String: NSObject], _ b: [String: NSObject]) -> Bool {
        guard a.count == b.count else { return false }
        for (k, v) in a { guard let w = b[k], v.isEqual(w) else { return false } }
        return true
    }
}
