import Foundation

// 0.36.0（卡 36）底座 B9 之一：面板口令提供者 + 异步结果行。
// 以前：新口令 = `SearchCommand` 加 case → `PanelSearch.run` 加一段 if → `AppController.homeResultChosen` 加 case → 装配字段…… 6～8 处，其中 3 处是千行文件；
// 而且 `run` 是同步纯函数，行情「btc」「茅台」这种要联网的口令没地方放。
// 现在：新口令只许注册一个 `PanelProvider`（匹配条件 + 同步结果或异步结果），别处不用改：
//   - 同步结果：`.rows([...])`，和别的结果行一起出；
//   - 异步结果：`.pending(placeholder:, load:)`，先出一行占位（「正在取…」），`load` 回来后原地回填（不换行位置、不动高亮和光标）；
//     超时 / 失败 / 没数据时那一行变成「取不到，过会再试」；输入又变了，旧结果直接丢弃；
//   - 没加载的插件的提供者不出现；
//   - 回车走命令表：结果行带一个命令 id（和一段随行文字），执行闭包在 `CommandTable` 里登记。
// 新旧两条路怎么共存：`PanelSearch.run` 里现有的 if 链（算式、小工具、计时、健康、网页快开、防休眠……）原样保留不拆；
// 提供者的行在它们**之后**、总行数封顶**之前**接入，受 `maxRows` 约束（和别的组一样被从后往前砍，每组至少留一行）。
// 以后新口令只许走提供者，不许再往 `SearchCommand` 里加 case（`foundation_guard` 对 case 行数封顶），也不许往 `run` 的 if 链里加段。

/// 提供者给出的一行结果
public struct ProviderRow: Equatable, Sendable {
    public var title: String
    public var detail: String
    public var symbol: String
    public var score: Double
    /// 回车执行的命令（命令表里的 id）；nil = 只是一行说明，回车不做任何事
    public var commandID: String?
    /// 随行带给执行闭包的文字（比如代码 `sh600519`）
    public var payload: String
    public var copyPlain: String?
    public var extraLines: [String]
    /// 0.38.0（卡 38）：右侧读数（现价 + 涨跌 + 迷你走势线），行情这类「一行一个数」的结果用；nil = 普通结果行
    public var trailing: ProviderTrailing?
    /// 0.38.0：→ / Tab 展开时画的图（分时 / 日线…，最多两张，点标题或按键切换）
    public var charts: [ProviderChart]
    /// 0.38.0：→ / Tab 展开后的动作（加入 / 移出自选、设提醒…）；非空的行才能展开。回车仍走 `commandID`
    public var actions: [ProviderAction]
    /// 0.44.0（卡 45）：行左边用真图标（文件 / 文件夹的路径）；nil = 用 SF 符号
    public var iconPath: String?
    /// 0.44.0：排序学习的键（`<来源 id>|<命中键>`）；选了这一行就记一次。nil = 不参与学习
    public var learn: String?
    /// 0.44.0：这一行是一个本机文件 / 文件夹（路径）。有它的行展开的就是「统一文件动作」那一套（和文件架里的文件同一份）
    public var filePath: String?

    public init(title: String, detail: String = "", symbol: String = "sparkle", score: Double = 960, commandID: String? = nil, payload: String = "",
                copyPlain: String? = nil, extraLines: [String] = [], trailing: ProviderTrailing? = nil, charts: [ProviderChart] = [], actions: [ProviderAction] = [],
                iconPath: String? = nil, learn: String? = nil, filePath: String? = nil) {
        self.title = title; self.detail = detail; self.symbol = symbol; self.score = score
        self.commandID = commandID; self.payload = payload; self.copyPlain = copyPlain; self.extraLines = extraLines
        self.trailing = trailing; self.charts = charts; self.actions = actions
        self.iconPath = iconPath; self.learn = learn; self.filePath = filePath
    }

    /// 0.38.0：异步答案回来发现「这句话其实不是我的」（比如输入的是个 App 名，不是股票）：占位行直接消失，不显示「取不到」。load 返回 `[.noResult]`
    public static let noResult = ProviderRow(title: "", detail: "", symbol: "", score: -1)
    public var isNoResult: Bool { score < 0 && title.isEmpty }

    /// 占位行：标题是提供者认出来的对象，第二行写「正在取…」
    public static func placeholder(title: String, symbol: String = "sparkle", score: Double = 960) -> ProviderRow {
        ProviderRow(title: title, detail: L("正在取…"), symbol: symbol, score: score)
    }

    /// 失败行：和占位行同一位置，第二行换成「取不到，过会再试」
    public func failed() -> ProviderRow {
        ProviderRow(title: title, detail: L("取不到，过会再试"), symbol: symbol, score: score)
    }
}

/// 0.38.0：结果行右侧的读数。`tone` 的 positive / negative 在行情里是「涨 / 跌」，涨跌用什么颜色由行情设置决定（红涨绿跌或相反），颜色之外一定还有 `▲▼` 和 `+/-`
public struct ProviderTrailing: Equatable, Sendable {
    public var value: String
    public var sub: String
    public var tone: Readout.Tone
    /// 迷你走势线的点（空 = 不画）
    public var spark: [Double]
    /// 小标：「延迟」「休市」「停牌」…
    public var badges: [String]
    public init(value: String, sub: String = "", tone: Readout.Tone = .neutral, spark: [Double] = [], badges: [String] = []) {
        self.value = value; self.sub = sub; self.tone = tone; self.spark = spark; self.badges = badges
    }
}

public struct ProviderChart: Equatable, Sendable {
    public var title: String
    public var points: [Double]
    public init(title: String, points: [Double]) { self.title = title; self.points = points }
}

public struct ProviderAction: Equatable, Sendable {
    public var title: String
    public var symbol: String
    /// 命令表里的命令 id；nil = 展开块里的本地动作（比如切换分时 / 日线）
    public var commandID: String?
    public var payload: String
    public init(title: String, symbol: String = "arrow.up.right", commandID: String? = nil, payload: String = "") {
        self.title = title; self.symbol = symbol; self.commandID = commandID; self.payload = payload
    }
    /// 展开块里「切换图」这个本地动作的标记
    public static let toggleChart = "__chart__"
    /// 0.39.0：展开块里「固定到常驻快捷方式 / 取消固定」这个本地动作的标记（这一行本身得是命令行，也就是有命令 id、没有随行文字）
    public static let togglePin = "__pin__"
}

public enum ProviderAnswer {
    case rows([ProviderRow])
    /// 异步：先出 `placeholder`；`load` 返回结果行（nil 或空 = 失败）；`timeout` 秒内没回来算失败
    case pending(placeholder: ProviderRow, timeout: TimeInterval, load: @Sendable () async -> [ProviderRow]?)
    /// 0.44.0（卡 45 快慢分层）：同步行第一帧就出；同时给一行占位，`load` 回来后原地回填（搜索来源用）
    case mixed(fast: [ProviderRow], placeholder: ProviderRow, timeout: TimeInterval, load: @Sendable () async -> [ProviderRow]?)

    /// 同步部分（`.pending` 没有）
    public var fastRows: [ProviderRow] {
        switch self { case .rows(let r): r; case .pending: []; case .mixed(let f, _, _, _): f }
    }
    /// 异步部分：占位行、超时、加载闭包（`.rows` 没有）
    public var asyncPart: (placeholder: ProviderRow, timeout: TimeInterval, load: @Sendable () async -> [ProviderRow]?)? {
        switch self {
        case .rows: nil
        case .pending(let p, let t, let l): (p, t, l)
        case .mixed(_, let p, let t, let l): (p, t, l)
        }
    }
}

/// 匹配条件
public enum PanelMatch {
    /// 前缀：`行情 btc`、`q btc`；`rest` = 前缀后面的部分
    case prefix([String])
    /// 关键词：整句等于其中一个（小写比较）；`rest` = 整句
    case keyword([String])
    /// 拼音：输入是这些名字的拼音首字母 / 全拼 / 词首（和面板搜 App 同一套）
    case pinyin([String])
    /// 自己判断：返回 nil = 不匹配，否则是 `rest`
    case custom(@Sendable (String) -> String?)

    func rest(_ raw: String) -> String? {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return nil }
        let lower = q.lowercased()
        switch self {
        case .prefix(let ps):
            for p in ps.map({ $0.lowercased() }) where lower.hasPrefix(p) {
                let rest = String(q.dropFirst(p.count))
                let cjk = p.unicodeScalars.contains { $0.value > 0x2E80 }
                if rest.isEmpty || rest.first!.isWhitespace || cjk { return rest.trimmingCharacters(in: .whitespaces) }
            }
            return nil
        case .keyword(let ks): return ks.contains { $0.lowercased() == lower } ? q : nil
        case .pinyin(let names): return NameMatch.best(query: Pinyin.normalizeQuery(q), names: names) != nil ? q : nil
        case .custom(let f): return f(q)
        }
    }
}

public struct PanelProvider {
    public let id: String
    /// 所属插件：没加载就不出现
    public let plugin: ToolPlugin?
    public let match: PanelMatch
    /// 认出来之后给答案。`rest` 是匹配条件剥掉前缀后的部分，`query` 是整句输入
    public let answer: @Sendable (_ rest: String, _ query: String) -> ProviderAnswer?
    /// 0.38.0：这个提供者最多出几行（默认每组 5 行；行情的「自选」整张列表要更多，总行数仍受 `maxRows` 封顶）
    public let maxRows: Int

    public init(id: String, plugin: ToolPlugin? = nil, match: PanelMatch, maxRows: Int = PanelSearch.perGroup, answer: @escaping @Sendable (_ rest: String, _ query: String) -> ProviderAnswer?) {
        self.id = id; self.plugin = plugin; self.match = match; self.maxRows = maxRows; self.answer = answer
    }
}

/// 某个提供者对当前输入的答案
public struct ProviderHit {
    public let providerID: String
    public let answer: ProviderAnswer
    /// 0.38.0：这个提供者的行数上限
    public let maxRows: Int
    /// 0.41.0：这个提供者所属的插件（面板里同一句话也匹配到这个插件的设置项时，设置项让位给提供者的行）
    public let plugin: ToolPlugin?
    /// 结果行里用来认「这一行是哪个提供者的哪一个异步答案」
    func key(_ index: Int) -> String { "\(providerID)#\(index)" }
}

public final class PanelProviderRegistry: @unchecked Sendable {
    public static let shared = PanelProviderRegistry()
    private let lock = NSLock()
    private var providers: [PanelProvider] = []
    public init() {}

    /// 登记（同一个 id 再登记 = 替换）。模块在自己的文件里登记一次，别处不用改
    public func register(_ p: PanelProvider) {
        lock.lock(); defer { lock.unlock() }
        providers.removeAll { $0.id == p.id }
        providers.append(p)
    }
    public func unregister(_ id: String) { lock.lock(); providers.removeAll { $0.id == id }; lock.unlock() }
    /// 0.38.0：结果行的 `providerKey`（`<提供者 id>#<序号>`）对应提供者的行数上限
    public func maxRows(forKey key: String) -> Int {
        let id = key.split(separator: "#").first.map(String.init) ?? key
        lock.lock(); defer { lock.unlock() }
        return providers.first { $0.id == id }?.maxRows ?? PanelSearch.perGroup
    }
    public var ids: [String] { lock.lock(); defer { lock.unlock() }; return providers.map(\.id) }

    /// 对这句输入，已加载插件的提供者给出的答案（按登记顺序）
    public func hits(for query: String, loaded: Set<ToolPlugin>) -> [ProviderHit] {
        lock.lock(); let list = providers; lock.unlock()
        return list.compactMap { p in
            if let plugin = p.plugin, !loaded.contains(plugin) { return nil }
            guard let rest = p.match.rest(query), let a = p.answer(rest, query) else { return nil }
            return ProviderHit(providerID: p.id, answer: a, maxRows: p.maxRows, plugin: p.plugin)
        }
    }

    /// 异步结果的统一等法：`load` 和超时赛跑，谁先到算谁；失败 / 空 / 超时都返回 nil。超时之后 `load` 会被取消，晚到的结果不再有人收。
    /// 0.44.0：外层任务被取消（输入又变了、面板关了）时，`load` 一并取消——搜索来源据此停掉旧查询
    public static func resolve(_ load: @escaping @Sendable () async -> [ProviderRow]?, timeout: TimeInterval) async -> [ProviderRow]? {
        let once = OnceBox()
        let tasks = TaskBox()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<[ProviderRow]?, Never>) in
                once.set(cont)
                let work = Task { _ = once.finish(await load()) }
                let timer = Task {
                    try? await Task.sleep(nanoseconds: UInt64(max(0, timeout) * 1_000_000_000))
                    if once.finish(nil) { work.cancel() }
                }
                tasks.set(work, timer)
            }
        } onCancel: {
            tasks.cancel()
            once.finish(nil)
        }
    }

    private final class TaskBox: @unchecked Sendable {
        private let lock = NSLock()
        private var work: Task<Void, Never>?, timer: Task<Void, Never>?
        private var cancelled = false
        func set(_ w: Task<Void, Never>, _ t: Task<Void, Never>) {
            lock.lock()
            if cancelled { lock.unlock(); w.cancel(); t.cancel(); return }
            work = w; timer = t
            lock.unlock()
        }
        func cancel() {
            lock.lock(); cancelled = true; let w = work, t = timer; lock.unlock()
            w?.cancel(); t?.cancel()
        }
    }

    private final class OnceBox: @unchecked Sendable {
        private let lock = NSLock()
        private var cont: CheckedContinuation<[ProviderRow]?, Never>?
        private var done = false
        func set(_ c: CheckedContinuation<[ProviderRow]?, Never>) {
            lock.lock()
            if done { lock.unlock(); c.resume(returning: nil); return }          // 外层已经被取消：直接收掉，不让回调悬着
            cont = c
            lock.unlock()
        }
        /// 只有第一次生效；返回这次是不是第一次
        @discardableResult
        func finish(_ rows: [ProviderRow]?) -> Bool {
            lock.lock()
            if done { lock.unlock(); return false }
            done = true
            let c = cont; cont = nil
            lock.unlock()
            c?.resume(returning: (rows?.isEmpty ?? true) ? nil : rows)
            return true
        }
    }
}
