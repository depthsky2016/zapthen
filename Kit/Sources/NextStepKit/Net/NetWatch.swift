import Foundation

// 0.44.0（卡 46）网络小工具：关注的域名。只存本机（UserListStore，net-watch.json）。
//   每天检查一次（统一调度的订阅 net.watch，没关注的域名 / 插件没加载 = 没有活 = 零请求），检查两项：域名到期、证书到期；
//   到期前 30 / 7 / 1 天各一条安静通知（用户设定类：开会时只进通知中心）。「我的域名」口令只读上次检查的结果，不联网。

public struct WatchedDomain: Codable, Equatable, Sendable, Identifiable {
    public var name: String
    public var addedAt: Date
    /// 上次检查到的域名到期日 / 证书到期日（没查到 = nil，保留上次的值）
    public var expires: Date?
    public var certExpires: Date?
    public var checkedAt: Date?
    /// 已经发过的提醒档位（30 / 7 / 1），域名和证书各一份；续期之后（剩余天数又大于 30）自动清空
    public var domainFired: [Int]?
    public var certFired: [Int]?
    public var id: String { name }
    public init(name: String, addedAt: Date, expires: Date? = nil, certExpires: Date? = nil, checkedAt: Date? = nil, domainFired: [Int]? = nil, certFired: [Int]? = nil) {
        self.name = name; self.addedAt = addedAt; self.expires = expires; self.certExpires = certExpires; self.checkedAt = checkedAt; self.domainFired = domainFired; self.certFired = certFired
    }

    /// 排序用：域名和证书里更近的那个剩余天数；都没查到 = nil
    public func nearestDays(now: Date, calendar: Calendar = .current) -> Int? {
        [expires, certExpires].compactMap { $0 }.map { NetDates.daysLeft(until: $0, now: now, calendar: calendar) }.min()
    }
}

public enum WatchRules {
    public static let thresholds = [30, 7, 1]
    /// 距上次检查不到这么久就不再检查（每天一次）
    public static let interval: TimeInterval = 20 * 3600

    /// 剩 `daysLeft` 天、已发过 `fired` 档：这次要不要发、发哪一档，以及发完之后的已发档位。
    /// 一次跨过多档只发最紧的那一档（并把跨过的都记上）；剩余天数又大于 30（续期了）就清空重来。
    public static func due(daysLeft: Int, fired: [Int]) -> (notify: Int?, fired: [Int]) {
        if daysLeft > (thresholds.max() ?? 30) { return (nil, []) }
        let crossed = thresholds.filter { daysLeft <= $0 }
        let fresh = crossed.filter { !fired.contains($0) }
        guard let tightest = fresh.min() else { return (nil, fired) }
        return (tightest, Array(Set(fired).union(crossed)).sorted(by: >))
    }

    /// 零请求条件：插件没加载、或者没有关注的域名
    public static func hasWork(loaded: Bool, watched: [WatchedDomain]) -> Bool { loaded && !watched.isEmpty }

    public static func isDue(_ w: WatchedDomain, now: Date) -> Bool {
        guard let c = w.checkedAt else { return true }
        return now.timeIntervalSince(c) >= interval
    }
}

public enum WatchKind: String, Sendable { case domain, cert }

public struct WatchNotice: Equatable, Sendable {
    public var domain: String
    public var kind: WatchKind
    public var threshold: Int
    public var daysLeft: Int
}

/// 检查器：问后端、更新记录、算出该发的提醒。时钟和后端可注入
public struct NetWatcher: Sendable {
    public let backend: NetBackend
    public init(backend: NetBackend) { self.backend = backend }

    /// 查一个域名的两个到期日；某一项这次没查到就保留上次的值
    public func refresh(_ w: WatchedDomain, now: Date) async -> WatchedDomain {
        var out = w
        async let lookup = backend.domain(w.name)
        async let cert = backend.certificate(host: w.name, port: 443)
        if case .found(let info) = await lookup, let e = info.expires { out.expires = e }
        if case .ok(let c) = await cert { out.certExpires = c.notAfter }
        out.checkedAt = now
        return out
    }

    /// 按剩余天数算出这次该发的提醒，并把已发档位记进记录
    public func notices(for w: inout WatchedDomain, now: Date, calendar: Calendar = .current) -> [WatchNotice] {
        var list: [WatchNotice] = []
        if let e = w.expires {
            let d = NetDates.daysLeft(until: e, now: now, calendar: calendar)
            let r = WatchRules.due(daysLeft: d, fired: w.domainFired ?? [])
            w.domainFired = r.fired
            if let t = r.notify { list.append(WatchNotice(domain: w.name, kind: .domain, threshold: t, daysLeft: d)) }
        }
        if let e = w.certExpires {
            let d = NetDates.daysLeft(until: e, now: now, calendar: calendar)
            let r = WatchRules.due(daysLeft: d, fired: w.certFired ?? [])
            w.certFired = r.fired
            if let t = r.notify { list.append(WatchNotice(domain: w.name, kind: .cert, threshold: t, daysLeft: d)) }
        }
        return list
    }
}
