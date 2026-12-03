import Foundation

// 0.42.0（卡 42）「每日一点」之二：轮换规则（纯逻辑，不碰界面、不碰定时器）。
// 规则（调研 5.3）：
//   · 换条只发生在「面板呼出」那一刻（`advance`），不靠定时器；距上次换条不足 3 分钟，再呼出保持同一条；
//   · 源之间用乱序袋：一轮每个源出一次，次序随机，上一条所在的源不连出（只有一个源时当然连出）；
//   · 源内也是乱序袋：袋空了重洗，袋内不重复，重洗后第一条不等于上一轮最后一条；
//   · 「我会了」的条目永久跳过；
//   · 候选源里没有任何可出的条目（内容全标了「我会了」）就不参选。
// 状态落在列表容器（UserListStore）里，只存本机。

/// 持久化的一行：key 区分种类。known = 我会了的条目；bag.<源> = 该源袋里剩下的条目（按出的顺序）；srcbag = 源袋；
/// current = 当前这一条（ids[0]）和换条时刻（at）；lastSource = 上一条所在的源（ids[0]）；last.<源> = 该源上一条（ids[0]）
public struct DailyRecord: Codable, Equatable, Sendable {
    public var key: String
    public var ids: [String]
    public var at: Double?
    public init(key: String, ids: [String] = [], at: Double? = nil) { self.key = key; self.ids = ids; self.at = at }
}

public struct DailyState: Equatable, Sendable {
    public var known: Set<String> = []
    public var bags: [DailySourceID: [String]] = [:]
    public var sourceBag: [DailySourceID] = []
    public var current: (id: String, source: DailySourceID, at: Date)?
    public var lastSource: DailySourceID?
    public var lastBySource: [DailySourceID: String] = [:]

    public init() {}

    public static func == (a: DailyState, b: DailyState) -> Bool {
        a.known == b.known && a.bags == b.bags && a.sourceBag == b.sourceBag && a.lastSource == b.lastSource && a.lastBySource == b.lastBySource
            && a.current?.id == b.current?.id && a.current?.source == b.current?.source && a.current?.at == b.current?.at
    }

    // MARK: 与持久化行互转

    public init(records: [DailyRecord]) {
        for r in records {
            switch r.key {
            case "known": known = Set(r.ids)
            case "srcbag": sourceBag = r.ids.compactMap(DailySourceID.init(rawValue:))
            case "lastSource": lastSource = r.ids.first.flatMap(DailySourceID.init(rawValue:))
            case "current":
                if let id = r.ids.first, let at = r.at, let src = r.ids.dropFirst().first.flatMap(DailySourceID.init(rawValue:)) { current = (id, src, Date(timeIntervalSince1970: at)) }
            default:
                if r.key.hasPrefix("bag."), let s = DailySourceID(rawValue: String(r.key.dropFirst(4))) { bags[s] = r.ids }
                else if r.key.hasPrefix("last."), let s = DailySourceID(rawValue: String(r.key.dropFirst(5))), let id = r.ids.first { lastBySource[s] = id }
            }
        }
    }

    public var records: [DailyRecord] {
        var out = [DailyRecord(key: "known", ids: known.sorted()), DailyRecord(key: "srcbag", ids: sourceBag.map(\.rawValue))]
        if let s = lastSource { out.append(DailyRecord(key: "lastSource", ids: [s.rawValue])) }
        if let c = current { out.append(DailyRecord(key: "current", ids: [c.id, c.source.rawValue], at: c.at.timeIntervalSince1970)) }
        for s in DailySourceID.allCases {
            if let b = bags[s] { out.append(DailyRecord(key: "bag." + s.rawValue, ids: b)) }
            if let l = lastBySource[s] { out.append(DailyRecord(key: "last." + s.rawValue, ids: [l])) }
        }
        return out
    }
}

public enum DailyRotation {
    /// 3 分钟内重新呼出面板保持同一条
    public static let stickiness: TimeInterval = 180

    /// 面板呼出一次。`pools` = 候选源 → 它的全部条目 id（规范顺序）。返回此刻应显示的条目；没有任何可出的 → nil（并清掉 current）。
    /// `force` = 不管 3 分钟，立刻换（「换一条」「我会了」之后）
    @discardableResult
    public static func advance(_ state: inout DailyState, pools: [DailySourceID: [String]], now: Date, force: Bool = false,
                               using rng: inout some RandomNumberGenerator) -> (id: String, source: DailySourceID)? {
        let live = pools.mapValues { $0.filter { !state.known.contains($0) } }.filter { !$0.value.isEmpty }
        guard !live.isEmpty else { state.current = nil; return nil }
        if !force, let c = state.current, let ids = live[c.source], ids.contains(c.id) {
            let age = now.timeIntervalSince(c.at)
            if age >= 0 && age < stickiness { return (c.id, c.source) }
        }
        let source = nextSource(&state, active: DailySourceID.allCases.filter { live[$0] != nil }, using: &rng)
        guard let id = draw(&state, from: source, ids: live[source]!, using: &rng) else { state.current = nil; return nil }
        state.current = (id, source, now)
        state.lastSource = source
        return (id, source)
    }

    /// 只从某一个源抽下一条（口令卡「单词」「诗词」上的「换一条」）：不动源袋。当前正显示的就是被换掉的那条时，新的这条同时成为当前
    @discardableResult
    public static func draw(source: DailySourceID, replacing id: String?, _ state: inout DailyState, ids: [String], now: Date,
                            using rng: inout some RandomNumberGenerator) -> String? {
        let live = ids.filter { !state.known.contains($0) }
        guard let new = draw(&state, from: source, ids: live, using: &rng) else { return nil }
        if let id, state.current?.id == id { state.current = (new, source, now); state.lastSource = source }
        return new
    }

    public static func markKnown(_ id: String, _ state: inout DailyState) {
        state.known.insert(id)
    }

    // MARK: 内部

    static func nextSource(_ state: inout DailyState, active: [DailySourceID], using rng: inout some RandomNumberGenerator) -> DailySourceID {
        var bag = state.sourceBag.filter(active.contains)
        if bag.isEmpty { bag = active.shuffled(using: &rng) }
        if active.count > 1, bag.first == state.lastSource {
            if let j = bag.firstIndex(where: { $0 != state.lastSource }) { bag.swapAt(0, j) }
            else {
                // 这一轮只剩上一条所在的源：开新的一轮，且它不排第一
                bag = active.shuffled(using: &rng)
                if bag.first == state.lastSource, let j = bag.firstIndex(where: { $0 != state.lastSource }) { bag.swapAt(0, j) }
            }
        }
        let s = bag.removeFirst()
        state.sourceBag = bag
        return s
    }

    static func draw(_ state: inout DailyState, from source: DailySourceID, ids: [String], using rng: inout some RandomNumberGenerator) -> String? {
        guard !ids.isEmpty else { return nil }
        let valid = Set(ids)
        var bag = (state.bags[source] ?? []).filter(valid.contains)
        if bag.isEmpty {
            bag = ids.shuffled(using: &rng)
            // 重洗后的第一条不等于上一条（只有一条可出时无法避免）
            if bag.count > 1, bag.first == state.lastBySource[source], let j = bag.indices.dropFirst().randomElement(using: &rng) { bag.swapAt(0, j) }
        }
        let id = bag.removeFirst()
        state.bags[source] = bag
        state.lastBySource[source] = id
        return id
    }
}

/// 可复现的随机数（单测用）
public struct DailySeededRNG: RandomNumberGenerator {
    private var s: UInt64
    public init(seed: UInt64) { s = seed }
    public mutating func next() -> UInt64 {
        s &+= 0x9E3779B97F4A7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

/// 轮换状态的存取：一个列表容器 `daily.json`，只存本机
public final class DailyStore: @unchecked Sendable {
    private let list: UserListStore<DailyRecord>
    public init(directory: URL? = nil) {
        list = UserListStore<DailyRecord>(name: "daily", directory: directory)
        DailyInstances.bump()
    }
    public func load() -> DailyState { DailyState(records: list.load()) }
    public func save(_ state: DailyState) { list.save(state.records) }
    public func clearKnown() {
        var s = load(); s.known = []; save(s)
    }
    public var fileURL: URL { list.fileURL }
}
