import Foundation
import JavaScriptCore

// 0.53.0（卡 56）工具包运行时：一包一个 JSContext，跑在自己的串行队列上，主线程只拿结果。
// 碰不到文件 / 剪贴板 / 进程 / 网络；能力由清单 `capabilities` 声明，没声明的能力一碰就抛 JS 异常。
// 超时熔断（JavaScriptCore 公开接口没有执行时限，所以靠三层，设计 3.2）：
//   ① 发布脚本 pack.py test 单次 >20 ms 拒发；
//   ② 每次调用计时：>150 ms 记一次慢，连续 3 次，或单次 >2 s（调用方不再等），这个包当场停用 + 上报 + 设置页状态行；
//   ③ 超时调用所在的上下文丢弃，重新启用时重建（死循环的线程由「执行时限」尽力收掉，见 installTimeLimit）。
// 与设计的一处偏差：设计写「同一个 JSVirtualMachine」；一个 VM 同一时刻只让一个线程进，一包死循环会把所有包都挡在门外，所以一包一个 VM（内存每包约 1～2 MB）。

/// 一次调用能看到的外部世界的快照：在调用方线程取好再交给运行时，队列里不再回头问主线程
public struct PackCallContext: Sendable {
    public var now: Date
    public var timeZone: TimeZone
    public var language: String
    /// 本包的设置值（已用清单里的默认值补齐）
    public var settings: [String: String]
    public var holidays: HolidayTable
    public var rates: RateTable
    /// 共用的工作档案（已补齐默认值）；月薪 / 时薪都没填 = nil，由包自己出「先填一下月薪」
    public var workProfile: PackWorkProfile?
    /// 今天的会议（只有开始、结束、人数）；日历权限没给过 = nil。包永远不触发权限请求
    public var meetings: [PackMeeting]?

    public init(now: Date = Date(), timeZone: TimeZone = .current, language: String = "zh-Hans", settings: [String: String] = [:],
                holidays: HolidayTable = .bundled, rates: RateTable = .bundled, workProfile: PackWorkProfile? = nil, meetings: [PackMeeting]? = nil) {
        self.now = now; self.timeZone = timeZone; self.language = language; self.settings = settings
        self.holidays = holidays; self.rates = rates; self.workProfile = workProfile; self.meetings = meetings
    }

    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        c.firstWeekday = 2
        return c
    }
}

/// 包私有键值存储：单包 ≤64 KB（键 + 值的 UTF-8 字节数），原子写，换包 / 重装不串
public final class PackKV: @unchecked Sendable {
    public static let quota = 64 * 1024
    private let lock = NSLock()
    private let store: UserListStore<Entry>
    struct Entry: Codable, Sendable { var key: String; var value: String }

    public init(packID: String, directory: URL? = nil) {
        store = UserListStore<Entry>(name: "pack-\(packID)-store", directory: directory)
    }
    public func get(_ key: String) -> String? { lock.lock(); defer { lock.unlock() }; return store.load().first { $0.key == key }?.value }
    public var keys: [String] { lock.lock(); defer { lock.unlock() }; return store.load().map(\.key) }
    public var usedBytes: Int { lock.lock(); defer { lock.unlock() }; return Self.bytes(store.load()) }
    private static func bytes(_ items: [Entry]) -> Int { items.reduce(0) { $0 + $1.key.utf8.count + $1.value.utf8.count } }

    /// 超过额度返回 false，什么也不写
    @discardableResult
    public func set(_ key: String, _ value: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !key.isEmpty, key.utf8.count <= 128 else { return false }
        var items = store.load()
        items.removeAll { $0.key == key }
        items.append(Entry(key: key, value: value))
        guard Self.bytes(items) <= Self.quota else { return false }
        store.save(items)
        return true
    }
    public func remove(_ key: String) { lock.lock(); defer { lock.unlock() }; store.update { $0.removeAll { $0.key == key } } }
    public func clear() { lock.lock(); defer { lock.unlock() }; store.save([]) }
}

/// `fetch` 能力的后端：只读 GET，经 DataSourceClient。JS 里没有 await，所以 `ctx.fetch.get(url)` 返回已缓存的文字（没有就 null）并顺手让后端去取，下一次调用就有了
public protocol PackFetchPort: Sendable {
    func cached(_ url: String) -> String?
    func request(_ url: String)
}

public enum PackFailure: Error, Equatable, Sendable {
    case disabled
    case timeout
    case exception(String)
    case missingFunction
    case badResult
    case loadFailed(String)

    /// 遥测里的错误类（不含任何文字）
    public var kind: String {
        switch self {
        case .timeout: "timeout"
        case .exception, .badResult, .missingFunction: "exception"
        case .loadFailed: "load"
        case .disabled: "disabled"
        }
    }
}

public struct PackValue: @unchecked Sendable {
    public let raw: Any?
    public init(_ raw: Any?) { self.raw = raw }
}

public final class PackRuntime: @unchecked Sendable {
    public enum Fn: String, Sendable { case answer, render, readout, action }
    public enum State: Equatable, Sendable { case ok, disabled(String) }

    public struct Limits: Sendable {
        public var slow: TimeInterval = 0.150
        public var slowStreak = 3
        /// 调用方最多等多久；超过就当场停用
        public var hard: TimeInterval = 2.0
        /// 交给 JavaScriptCore 的「执行时限」：到点由引擎自己中止脚本，收回死循环的线程
        public var engineLimit: TimeInterval = 3.0
        public var exceptionStreak = 5
        public init() {}
    }

    public let manifest: PackManifest
    public let limits: Limits
    public private(set) var kv: PackKV
    private let source: String
    private let fetchPort: PackFetchPort?

    private let lock = NSLock()
    private var _state: State = .ok
    private var slowCount = 0
    private var exceptionCount = 0
    private var generation = 0
    private var queue: DispatchQueue
    private var engine = Engine()
    private let watchdog = DispatchQueue(label: "zapthen.pack.watchdog", qos: .utility)

    /// 停用时回调（任意线程）：参数是错误类（timeout / exception / load）
    public var onTrip: (@Sendable (PackRuntime, String) -> Void)?
    /// 计时回调（单测用）：毫秒
    public var onTiming: (@Sendable (Fn, Double) -> Void)?

    public init(manifest: PackManifest, source: String, kv: PackKV? = nil, fetch: PackFetchPort? = nil, limits: Limits = Limits()) {
        self.manifest = manifest; self.source = source; self.limits = limits; self.fetchPort = fetch
        self.kv = kv ?? PackKV(packID: manifest.id)
        self.queue = DispatchQueue(label: "zapthen.pack.\(manifest.id)", qos: .userInitiated)
    }

    public var state: State { lock.lock(); defer { lock.unlock() }; return _state }
    public var isEnabled: Bool { state == .ok }

    /// 重新启用（用户在设置里点「再试一次」，或包升级了）：丢掉旧上下文，换一条新队列
    public func reset() {
        lock.lock()
        _state = .ok; slowCount = 0; exceptionCount = 0; generation += 1
        queue = DispatchQueue(label: "zapthen.pack.\(manifest.id).\(generation)", qos: .userInitiated)
        engine = Engine()
        lock.unlock()
    }

    private func trip(_ kind: String) {
        lock.lock()
        guard _state == .ok else { lock.unlock(); return }
        _state = .disabled(kind)
        lock.unlock()
        onTrip?(self, kind)
    }

    // MARK: 调用

    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var result: Result<PackValue, PackFailure>?
        private var cont: CheckedContinuation<Result<PackValue, PackFailure>, Never>?
        let sem = DispatchSemaphore(value: 0)
        @discardableResult
        func finish(_ r: Result<PackValue, PackFailure>) -> Bool {
            lock.lock()
            if result != nil { lock.unlock(); return false }
            result = r
            let c = cont; cont = nil
            lock.unlock()
            c?.resume(returning: r)
            sem.signal()
            return true
        }
        func wait(_ c: CheckedContinuation<Result<PackValue, PackFailure>, Never>) {
            lock.lock()
            if let r = result { lock.unlock(); c.resume(returning: r); return }
            cont = c
            lock.unlock()
        }
        var current: Result<PackValue, PackFailure>? { lock.lock(); defer { lock.unlock() }; return result }
    }

    /// 异步调用：不阻塞调用线程。死循环 2 秒后返回 `.timeout` 并停用本包
    public func call(_ fn: Fn, args: [Any] = [], context: PackCallContext) async -> Result<PackValue, PackFailure> {
        let box = submit(fn, args: args, context: context)
        return await withCheckedContinuation { box.wait($0) }
    }

    /// 同步快路径：最多等 `wait` 秒；没等到返回 nil（调用方改走异步，函数仍在队列里跑）。面板打字时用，正常 1 毫秒内就回来
    public func callFast(_ fn: Fn, args: [Any] = [], context: PackCallContext, wait: TimeInterval = 0.05) -> Result<PackValue, PackFailure>? {
        let box = submit(fn, args: args, context: context)
        _ = box.sem.wait(timeout: .now() + wait)
        return box.current
    }

    private func submit(_ fn: Fn, args: [Any], context ctx: PackCallContext) -> Box {
        let box = Box()
        guard isEnabled else { box.finish(.failure(.disabled)); return box }
        guard let argsData = try? JSONSerialization.data(withJSONObject: args), let argsJSON = String(data: argsData, encoding: .utf8) else {
            box.finish(.failure(.badResult)); return box
        }
        lock.lock(); let q = queue; let gen = generation; let eng = engine; lock.unlock()
        q.async { [weak self] in
            guard let self else { return }
            let t0 = DispatchTime.now().uptimeNanoseconds
            let r = self.execute(fn, argsJSON: argsJSON, ctx: ctx, engine: eng)
            let ms = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
            self.onTiming?(fn, ms)
            // 上下文已被丢弃（超时 / reset 之后才跑完）：结果作废，不再记账
            guard self.currentGeneration == gen else { box.finish(r); return }
            self.account(ms: ms, result: r)
            box.finish(r)
        }
        watchdog.asyncAfter(deadline: .now() + limits.hard) { [weak self] in
            guard let self, self.currentGeneration == gen else { return }
            if box.finish(.failure(.timeout)) { self.trip("timeout") }
        }
        return box
    }

    private var currentGeneration: Int { lock.lock(); defer { lock.unlock() }; return generation }

    private func account(ms: Double, result: Result<PackValue, PackFailure>) {
        var tripKind: String?
        lock.lock()
        if ms > limits.slow * 1000 { slowCount += 1; if slowCount >= limits.slowStreak { tripKind = "timeout" } } else { slowCount = 0 }
        switch result {
        case .success: exceptionCount = 0
        case .failure(let f):
            switch f {
            case .loadFailed: tripKind = tripKind ?? "load"
            case .exception, .badResult, .missingFunction:
                exceptionCount += 1
                if exceptionCount >= limits.exceptionStreak { tripKind = tripKind ?? "exception" }
            default: break
            }
        }
        lock.unlock()
        if let k = tripKind { trip(k) }
    }

    // MARK: 队列里（只有 queue 这一条线程会碰下面这些）

    /// 一代上下文的全部状态：只有对应那条队列会碰；reset 换一个新的，旧的留给还没跑完的调用
    private final class Engine: @unchecked Sendable {
        var context: JSContext?
        var current = PackCallContext()
        var lastException: String?
    }

    private func execute(_ fn: Fn, argsJSON: String, ctx call: PackCallContext, engine: Engine) -> Result<PackValue, PackFailure> {
        if engine.context == nil, let e = buildContext(engine) { return .failure(.loadFailed(e)) }
        guard let context = engine.context else { return .failure(.loadFailed("no context")) }
        engine.current = call
        engine.lastException = nil
        var settings = call.settings
        for f in manifest.settings where settings[f.id] == nil { settings[f.id] = f.defaultValue }
        let base: [String: Any] = ["now": call.now.timeIntervalSince1970 * 1000, "timeZone": call.timeZone.identifier, "language": call.language,
                                   "settings": settings, "capabilities": Array(manifest.capabilities).sorted()]
        guard let bd = try? JSONSerialization.data(withJSONObject: base), let baseJSON = String(data: bd, encoding: .utf8),
              let callFn = context.objectForKeyedSubscript("__zp_call"), !callFn.isUndefined else { return .failure(.loadFailed("glue")) }
        let out = callFn.call(withArguments: [fn.rawValue, argsJSON, baseJSON])
        if let ex = context.exception {
            let msg = ex.toString() ?? "error"
            context.exception = nil
            if msg.contains("missing function") { return .failure(.missingFunction) }
            return .failure(.exception(String(msg.prefix(300))))
        }
        guard let s = out?.toString(), out?.isString == true, let d = s.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed]) else { return .failure(.badResult) }
        return .success(PackValue(obj is NSNull ? nil : obj))
    }

    /// 返回错误文字；nil = 成功
    private func buildContext(_ engine: Engine) -> String? {
        let vm = JSVirtualMachine()
        guard let ctx = JSContext(virtualMachine: vm) else { return "no vm" }
        ctx.exceptionHandler = { [weak engine] _, ex in engine?.lastException = ex?.toString() }
        installTimeLimit(ctx)
        installNatives(ctx, engine)
        ctx.evaluateScript(Self.glue)
        if let e = engine.lastException { return "glue: \(e)" }
        // 没有 `console`：包不能往任何地方打日志（遥测与日志都不收脚本输出）
        ctx.evaluateScript(source, withSourceURL: URL(string: "pack://\(manifest.id)/main.js"))
        if let e = engine.lastException { return String(e.prefix(200)) }
        ctx.exceptionHandler = { c, ex in c?.exception = ex }          // 不能设 nil（JSContext 会去调一个空块而崩溃）：恢复默认行为，异常留在 context.exception 里由 execute 取走
        engine.context = ctx
        return nil
    }

    /// `JSContextGroupSetExecutionTimeLimit` 是 JavaScriptCore 里没公开头文件的符号，用 dlsym 取：有就设上（死循环到点被引擎自己中止，线程收回来），没有也不影响熔断（只是线程会一直占着）
    private func installTimeLimit(_ ctx: JSContext) {
        typealias Terminate = @convention(c) (JSContextRef?, UnsafeMutableRawPointer?) -> Bool
        typealias SetLimit = @convention(c) (JSContextGroupRef?, Double, Terminate?, UnsafeMutableRawPointer?) -> Void
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "JSContextGroupSetExecutionTimeLimit") else { return }
        let set = unsafeBitCast(sym, to: SetLimit.self)
        let group = JSContextGetGroup(ctx.jsGlobalContextRef)
        set(group, limits.engineLimit, { _, _ in true }, nil)
    }

    private func installNatives(_ ctx: JSContext, _ engine: Engine) {
        let native = JSValue(newObjectIn: ctx)!
        func def(_ name: String, _ block: Any) { native.setObject(block, forKeyedSubscript: name as NSString) }

        def("local", { [unowned engine] (ms: Double) -> [String: Any] in
            let c = engine.current, cal = c.calendar
            let d = Date(timeIntervalSince1970: ms.isFinite ? ms / 1000 : c.now.timeIntervalSince1970)
            let p = cal.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: d)
            return ["year": p.year ?? 0, "month": p.month ?? 0, "day": p.day ?? 0, "hour": p.hour ?? 0, "minute": p.minute ?? 0, "second": p.second ?? 0,
                    "weekday": (p.weekday ?? 1) - 1, "dayStart": cal.startOfDay(for: d).timeIntervalSince1970 * 1000,
                    "daysInMonth": cal.range(of: .day, in: .month, for: d)?.count ?? 30, "offset": c.timeZone.secondsFromGMT(for: d) / 60]
        } as @convention(block) (Double) -> [String: Any])
        def("random", { (seed: String) -> Double in
            var h: UInt64 = 0xcbf29ce484222325
            for b in seed.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
            h = (h ^ (h >> 33)) &* 0xff51afd7ed558ccd; h = (h ^ (h >> 33)) &* 0xc4ceb9fe1a85ec53; h ^= h >> 33
            return Double(h >> 11) / Double(1 << 53)
        } as @convention(block) (String) -> Double)
        def("isWorkday", { [unowned engine] (ms: Double) -> Bool in
            let c = engine.current
            return c.holidays.isWorkday(Date(timeIntervalSince1970: ms / 1000), calendar: c.calendar)
        } as @convention(block) (Double) -> Bool)
        def("holiday", { [unowned engine] (ms: Double) -> Any in
            let c = engine.current, cal = c.calendar
            guard let d = c.holidays.days[Fmt.ymd(Date(timeIntervalSince1970: ms / 1000), cal)] else { return NSNull() }
            return ["name": d.name, "isOff": d.isOff] as [String: Any]
        } as @convention(block) (Double) -> Any)
        def("workProfile", { [unowned engine] () -> Any in engine.current.workProfile.map { $0.json as Any } ?? NSNull() } as @convention(block) () -> Any)
        def("meetingsToday", { [unowned engine] () -> Any in
            guard let list = engine.current.meetings else { return NSNull() }
            return list.map { ["start": $0.start.timeIntervalSince1970 * 1000, "end": $0.end.timeIntervalSince1970 * 1000, "attendees": $0.attendees] as [String: Any] } as Any
        } as @convention(block) () -> Any)
        def("rate", { [unowned engine] (code: String) -> Any in engine.current.rates.rates[code.uppercased()].map { $0 as Any } ?? NSNull() } as @convention(block) (String) -> Any)
        def("convert", { [unowned engine] (amount: Double, from: String, to: String) -> Any in
            engine.current.rates.rate(from: from, to: to).map { ($0 * amount) as Any } ?? NSNull()
        } as @convention(block) (Double, String, String) -> Any)
        def("storeGet", { [unowned self] (k: String) -> Any in self.kv.get(k).map { $0 as Any } ?? NSNull() } as @convention(block) (String) -> Any)
        def("storeSet", { [unowned self] (k: String, v: String) -> Bool in self.kv.set(k, v) } as @convention(block) (String, String) -> Bool)
        def("storeRemove", { [unowned self] (k: String) -> Void in self.kv.remove(k) } as @convention(block) (String) -> Void)
        def("storeKeys", { [unowned self] () -> [String] in self.kv.keys } as @convention(block) () -> [String])
        def("fetchGet", { [unowned self] (url: String) -> Any in
            guard self.allows(url: url), let port = self.fetchPort else { return NSNull() }
            let hit = port.cached(url)
            port.request(url)
            return hit.map { $0 as Any } ?? NSNull()
        } as @convention(block) (String) -> Any)
        ctx.setObject(native, forKeyedSubscript: "__zp_native" as NSString)
    }

    /// 只许 https，且域名在清单的 `fetch.allow` 里（精确匹配或其子域）
    func allows(url: String) -> Bool {
        guard let u = URL(string: url), u.scheme == "https", let host = u.host?.lowercased() else { return false }
        return manifest.fetchAllow.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// 把原生函数收进闭包再删掉全局入口；`ctx` 对象每次调用现造，没声明的能力换成一碰就抛的代理
    static let glue = """
    (function () {
      var N = __zp_native;
      delete globalThis.__zp_native;
      delete globalThis.console;
      function deny(cap) {
        function no() { throw new Error('capability "' + cap + '" not declared'); }
        return new Proxy({}, { get: no, has: no, ownKeys: no, getOwnPropertyDescriptor: no, set: no });
      }
      globalThis.__zp_call = function (name, argsJSON, baseJSON) {
        var f = globalThis[name];
        if (typeof f !== 'function') throw new Error('missing function ' + name);
        var base = JSON.parse(baseJSON), args = JSON.parse(argsJSON), has = {};
        base.capabilities.forEach(function (c) { has[c] = true; });
        var ctx = { now: base.now, timeZone: base.timeZone, language: base.language, settings: base.settings, local: N.local, random: N.random };
        ctx.calendar = has.calendar ? { isWorkday: N.isWorkday, holiday: N.holiday } : deny('calendar');
        ctx.workProfile = has.workProfile ? { get: N.workProfile } : deny('workProfile');
        ctx.meetings = has.meetings ? { today: N.meetingsToday } : deny('meetings');
        ctx.rates = has.rates ? { get: N.rate, convert: N.convert } : deny('rates');
        ctx.store = has.store ? { get: N.storeGet, set: N.storeSet, remove: N.storeRemove, keys: N.storeKeys } : deny('store');
        ctx.fetch = has.fetch ? { get: N.fetchGet } : deny('fetch');
        args.push(ctx);
        var r = f.apply(null, args);
        return JSON.stringify(r === undefined ? null : r);
      };
    })();
    """
}
