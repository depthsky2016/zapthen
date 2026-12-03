import Foundation
import SwiftUI
import AppKit
import CoreServices
import ItemsCore

// 卡 19：同步服务——决定"什么时候同步"，把引擎的结果变成设置页能显示的状态。
// 触发：启动、本地有改动后 5 秒内（合并多次改动）、同步文件夹里别的 Mac 的文件变了（FSEvents）、每 10 分钟兜底。
// 同步默认关；关着时不建任何目录、不写任何文件、不开任何监听。

@MainActor
public final class SyncService: ObservableObject {
    public static let enabledKey = "syncEnabled"
    public static let locationKey = "syncLocation"
    static let lastSyncKey = "syncLastSync"
    static let mergeSnippetsKey = "syncMergeSnippets"
    static let mergeNotesKey = "syncMergeNotes"
    static let devicesKey = "syncOtherDevices"
    static let debounce: TimeInterval = 5
    static let fallbackInterval: TimeInterval = 600

    @Published public private(set) var enabled: Bool
    @Published public private(set) var locationPath: String?
    @Published public private(set) var lastSync: Date?
    @Published public private(set) var failure: SyncFailure?
    @Published public private(set) var otherDevices: Int
    @Published public private(set) var waiting = 0
    @Published public private(set) var running = false
    /// 最近一次从别的 Mac 合并进来的数量（首次打开同步时显示"已合并另一台 Mac 的 N 个片段、M 条笔记"）
    @Published public private(set) var lastMerge: (snippets: Int, notes: Int)?
    @Published public private(set) var candidates: [SyncLocation] = []
    /// 其他 Mac 的名字（有几台 Mac 时设置页显示「已和 某某 保持一致」）
    @Published public private(set) var otherDeviceNames: [String] = []
    /// 云盘里已经有的一份之前存的数据（新装 / 重装时开始卡显示「恢复」）；已经打开存到云盘后不再找
    @Published public private(set) var existingBackup: ExistingBackup?
    public let deviceName: String
    private var pendingTrigger: TelemetryEvent.CloudTrigger?
    static let isWriterKey = "syncIsWriter"

    private let store: Store
    private let defaults: UserDefaults
    private let vault: SecretVault
    private let actionStore: ActionConfigStore
    private let appVersion: String
    private let queue = DispatchQueue(label: "zapthen.sync", qos: .utility)
    private var engine: SyncEngine?
    private var observers: [NSObjectProtocol] = []
    private var debounceItem: DispatchWorkItem?
    private var periodic: Timer?
    private var stream: FSEventStreamRef?
    private var rerun = false
    private var started = false
    /// 跑过多少轮（单测用来确认没有自己吵醒自己的循环）
    private(set) var runCount = 0

    public init(store: Store, defaults: UserDefaults = .standard, vault: SecretVault = KeychainVault(),
                actionStore: ActionConfigStore = ActionConfigStore(), deviceName: String? = nil, appVersion: String = "") {
        self.store = store; self.defaults = defaults; self.vault = vault; self.actionStore = actionStore; self.appVersion = appVersion
        self.deviceName = deviceName ?? (Host.current().localizedName ?? "Mac")
        enabled = defaults.bool(forKey: Self.enabledKey)
        locationPath = defaults.string(forKey: Self.locationKey)
        let t = defaults.double(forKey: Self.lastSyncKey)
        lastSync = t > 0 ? Date(timeIntervalSince1970: t) : nil
        otherDevices = defaults.integer(forKey: Self.devicesKey)
        if defaults.object(forKey: Self.mergeNotesKey) != nil {
            lastMerge = (defaults.integer(forKey: Self.mergeSnippetsKey), defaults.integer(forKey: Self.mergeNotesKey))
        }
        candidates = SyncLocations.detect()
        existingBackup = enabled ? nil : SyncLocations.existingBackup(in: candidates)
    }

    deinit { MainActor.assumeIsolated { stopTriggers() } }

    public var provider: SyncProvider { locationPath.map(SyncLocations.provider(for:)) ?? .other }

    // MARK: 开关与位置

    public func refreshCandidates() {
        candidates = SyncLocations.detect()
        existingBackup = enabled ? nil : SyncLocations.existingBackup(in: candidates)
    }

    /// 探测到的 iCloud 云盘（开始卡「存一份到 iCloud 云盘」、窗口顶部提示用）；没有就是 nil
    public var iCloudLocation: SyncLocation? { candidates.first { $0.provider == .icloud } }

    /// App 启动时调一次：已经打开的话安排第一轮
    public func start() {
        guard !started else { return }
        started = true
        guard enabled, locationPath != nil else { return }
        installTriggers()
        schedule(after: 2)
    }

    /// 选定位置并打开同步。换了位置就忘掉"上次同步时的样子"，按首次处理（本机原有的和云盘里已有的合起来）。
    public func use(location path: String, trigger: TelemetryEvent.CloudTrigger = .settings) {
        pendingTrigger = trigger
        let changed = path != locationPath
        if changed { store.resetSyncState() }
        locationPath = path
        defaults.set(path, forKey: Self.locationKey)
        failure = nil
        lastMerge = nil
        for k in [Self.mergeSnippetsKey, Self.mergeNotesKey] { defaults.removeObject(forKey: k) }
        engine = nil
        existingBackup = nil
        setEnabled(true)
    }

    public func setEnabled(_ on: Bool) {
        guard on == false || locationPath != nil else { return }
        enabled = on
        defaults.set(on, forKey: Self.enabledKey)
        Telemetry.shared.track(.settingChange(field: .sync, value: on ? "on" : "off"))
        if on { installTriggers(); schedule(after: 0.5) } else { stopTriggers(); failure = nil }
    }

    /// 在访达里打开云盘里的 Zapthen 文件夹
    public func revealFolder() {
        guard let path = locationPath else { return }
        let url = URL(fileURLWithPath: path).appendingPathComponent(SyncEngine.folderName, isDirectory: true)
        NSWorkspace.shared.open(FileManager.default.fileExists(atPath: url.path) ? url : URL(fileURLWithPath: path))
    }

    public func syncNow() { guard enabled else { return }; schedule(after: 0) }

    // MARK: 触发

    private func installTriggers() {
        stopTriggers()
        guard let path = locationPath else { return }
        let nc = NotificationCenter.default
        for name in [SnippetService.didChange, Notification.Name.zapthenItemsDidChange, .zapthenActionConfigDidChange] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.localChanged() }
            })
        }
        // UserDefaults 里任何键变了都会发通知（包括同步自己记的"上次同步时间"）：只有白名单里的设置真的变了才算
        settingsFingerprint = currentFingerprint()
        observers.append(nc.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = self.currentFingerprint()
                if now != self.settingsFingerprint { self.settingsFingerprint = now; self.localChanged() }
            }
        })
        periodic = Timer.scheduledTimer(withTimeInterval: Self.fallbackInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.schedule(after: 0) }
        }
        periodic?.tolerance = 60
        installFSEvents(root: SyncEngine.dataRoot(of: URL(fileURLWithPath: path)).path)
    }

    private var settingsFingerprint = ""

    /// 白名单设置 + 常用入口的当前样子（拼成一个字符串比较）
    private func currentFingerprint() -> String {
        var parts: [String] = []
        for k in SyncSettings.defaultsKeys.keys.sorted() { parts.append(k + "=" + (SyncSettings.read(k, defaults: defaults).map { String(decoding: $0.canonical, as: UTF8.self) } ?? "")) }
        parts.append(defaults.data(forKey: PinnedEntryStore.key).map { $0.base64EncodedString() } ?? "")
        return parts.joined(separator: "\n")
    }

    private func stopTriggers() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        debounceItem?.cancel(); debounceItem = nil
        periodic?.invalidate(); periodic = nil
        if let s = stream { FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s); stream = nil }
    }

    private func localChanged() {
        if running { rerun = true; return }
        schedule(after: Self.debounce)
    }

    private func schedule(after delay: TimeInterval) {
        guard enabled else { return }
        debounceItem?.cancel()
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.runNow() } }
        debounceItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func installFSEvents(root: String) {
        // 同步文件夹里别的 Mac 的文件变了就来一轮；自己目录里的变化（自己写的）不算
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        // 只盯 .zapthen/ 里别的 Mac 的文件；自己写的（自己的 devices 目录、人能读的文件）不算
        let own = "/devices/" + DeviceIdentity.current(defaults) + "/"
        let cb: FSEventStreamCallback = { _, info, count, paths, _, _ in
            guard let info else { return }
            let service = Unmanaged<SyncService>.fromOpaque(info).takeUnretainedValue()
            let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            let others = list.prefix(count).contains { !$0.contains(service.ownMarker) }
            if others { DispatchQueue.main.async { MainActor.assumeIsolated { service.remoteChanged() } } }
        }
        ownMarker = own
        guard let s = FSEventStreamCreate(nil, cb, &ctx, [root] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 2.0,
                                          FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)) else { return }
        FSEventStreamSetDispatchQueue(s, DispatchQueue.main)
        FSEventStreamStart(s)
        stream = s
    }

    nonisolated(unsafe) private var ownMarker = ""

    private func remoteChanged() { if !running { schedule(after: 1) } }

    // MARK: 跑一轮

    private func runNow() {
        guard enabled, !running, let path = locationPath else { return }
        running = true
        runCount += 1
        rerun = false
        let eng = engine ?? SyncEngine(env: SyncEnvironment(store: store, defaults: defaults, vault: vault, actionStore: actionStore,
                                                           deviceID: DeviceIdentity.current(defaults), deviceName: deviceName, appVersion: appVersion),
                                       location: URL(fileURLWithPath: path))
        engine = eng
        let provider = self.provider
        queue.async { [weak self] in
            let report = eng.syncOnce()
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.finish(report, provider: provider) } }
        }
    }

    private func finish(_ r: SyncReport, provider: SyncProvider) {
        running = false
        let previousFailure = failure
        failure = r.ok ? nil : r.failure
        otherDevices = r.otherDevices
        otherDeviceNames = r.otherDeviceNames
        waiting = r.waiting
        if r.ok { defaults.set(r.isWriter, forKey: Self.isWriterKey) }
        defaults.set(r.otherDevices, forKey: Self.devicesKey)
        if r.ok {
            lastSync = Date()
            defaults.set(lastSync!.timeIntervalSince1970, forKey: Self.lastSyncKey)
            if r.mergedSnippets + r.mergedNotes > 0 {
                lastMerge = (r.mergedSnippets, r.mergedNotes)
                defaults.set(r.mergedSnippets, forKey: Self.mergeSnippetsKey)
                defaults.set(r.mergedNotes, forKey: Self.mergeNotesKey)
            }
        }
        // 遥测：有实际动作、首轮、或失败状态变了才记一条，10 分钟一次的空转不记
        if r.firstRun || r.wroteOps + r.appliedOps > 0 || (!r.ok && previousFailure != r.failure) {
            Log.info("sync", "同步 结果=\(r.ok ? "ok" : (r.failure?.rawValue ?? "fail")) 写=\(r.wroteOps) 合并=\(r.appliedOps) 其他Mac=\(r.otherDevices) 等待=\(r.waiting) 副本=\(r.conflictCopies)")
            Telemetry.shared.track(.sync(ok: r.ok, provider: provider, devices: r.otherDevices))
        }
        // 用户刚打开「存到云盘」后的第一轮：记入口与结果（恢复另记一条）
        if let t = pendingTrigger {
            pendingTrigger = nil
            Telemetry.shared.track(.cloudSave(ok: r.ok, provider: provider, trigger: t))
            if t == .restore { Telemetry.shared.track(.cloudRestore(ok: r.ok)) }
        }
        if rerun { rerun = false; schedule(after: Self.debounce) }
    }

    // MARK: 每日导出改写到云盘

    /// 每日 Markdown 导出写到哪里：没打开「存到云盘」= 照旧写本机；打开了且这台是负责写文件的那台 = 写到云盘里 `Zapthen/每日/`（只含笔记与摘录，
    /// 剪贴板与选中记录不出本机）；打开了但不是那台 = 不写（那一台会写，免得两份）。
    public enum DailyExportPlan: Equatable { case local, cloud(URL), skip }
    nonisolated public static func dailyExportPlan(defaults: UserDefaults = .standard) -> DailyExportPlan {
        guard defaults.bool(forKey: enabledKey), let path = defaults.string(forKey: locationKey) else { return .local }
        guard defaults.object(forKey: isWriterKey) as? Bool ?? true else { return .skip }
        return .cloud(URL(fileURLWithPath: path).appendingPathComponent(SyncEngine.folderName).appendingPathComponent("每日", isDirectory: true))
    }

    // MARK: 给离屏渲染用

    /// 只改显示状态，不装触发、不跑引擎
    func setPreview(enabled: Bool, location: String?, lastSync: Date?, failure: SyncFailure?, devices: Int, merge: (Int, Int)?, candidates: [SyncLocation],
                    names: [String] = [], backup: ExistingBackup? = nil) {
        self.enabled = enabled; self.locationPath = location; self.lastSync = lastSync; self.failure = failure
        self.otherDevices = devices; self.lastMerge = merge.map { ($0.0, $0.1) }; self.candidates = candidates
        self.otherDeviceNames = names; self.existingBackup = backup
    }
}
