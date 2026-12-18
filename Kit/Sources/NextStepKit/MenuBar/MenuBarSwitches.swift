import AppKit
import ApplicationServices

// 0.70.9 菜单栏收纳的第二套引擎：macOS 27.4 起系统不再让第三方用 `MenuBarVisibilityAssertion`（要苹果私有权限），
// 改拨「系统设置 → 菜单栏」里每个 App 自己的「允许在菜单栏显示」开关，系统图标拨它们各自的开关。
// 调研与实测：docs/research/2026-12-18-macOS27.4-菜单栏收纳失效.md。数据格式参考 boringbar/chest（MIT）的公开笔记。
//
// 这些开关是持久的系统设置，App 没了也不会自己回来，所以：先把要动的记到自己的账上再写，退出时按账还原，
// 崩溃后下次启动按账还原。只动原本开着的，用户自己关掉的不碰。

/// 名单的改写规则。名单是「键、值、键、值…」交替的数组；只改 `isAllowed`，别的字段原样写回。纯逻辑，单测覆盖
public enum MenuBarSwitchList {
    public struct Plan {
        public var list: [Any]
        public var changed: Bool
        /// 由 Zapthen 关掉、还没还原的条目
        public var owned: Set<String>
        /// 名单里没有条目的 App：系统还没登记它，关不了
        public var missing: Set<String>
    }

    static func bundleID(_ location: Any) -> String? { ((location as? [String: Any])?["bundle"] as? [String: Any])?["_0"] as? String }

    /// 条目的身份：整个键按字典序写成文字，和系统写回时的字段顺序无关
    static func identity(_ key: Any) -> String? {
        guard let dict = key as? [String: Any], JSONSerialization.isValidJSONObject(dict),
              let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// 让 `hide` 里的 App 关着、其余由 Zapthen 关掉的都打开。
    /// `hide` 里的包名先按条目的键找；没有自己条目的（App 内的帮手进程）按条目列的图标来源找。含 Zapthen 自己的条目永远不关
    public static func plan(_ list: [Any], hide: Set<String>, owned: Set<String>, own: String) -> Plan {
        var out = list, changed = false, nowOwned = Set<String>(), missing = hide
        let pairs = stride(from: 0, to: list.count - 1, by: 2)
        let keys = Set(pairs.compactMap { bundleID(list[$0]) })
        for i in pairs {
            guard let id = identity(list[i]), var entry = list[i + 1] as? [String: Any], let allowed = entry["isAllowed"] as? Bool else { continue }
            let key = bundleID(list[i])
            var locations = entry["menuItemLocations"] as? [Any] ?? []
            let sources = Set(locations.compactMap(bundleID))
            let matched = hide.filter { $0 == key || (!keys.contains($0) && sources.contains($0)) }
            if !matched.isEmpty { missing.subtract(matched) }
            if !matched.isEmpty, key != own, !sources.contains(own) {
                // 条目只登记了旧构建的路径时，系统不认这个开关：补上包名（系统自己登记时写的就是这个）
                if let key, hide.contains(key), sources.isDisjoint(with: hide) {
                    locations.append(["bundle": ["_0": key]])
                    entry["menuItemLocations"] = locations
                    out[i + 1] = entry
                    changed = true
                }
                if allowed {
                    entry["isAllowed"] = false
                    out[i + 1] = entry
                    changed = true
                    nowOwned.insert(id)
                } else if owned.contains(id) {
                    nowOwned.insert(id)
                }
            } else if owned.contains(id), !allowed {
                entry["isAllowed"] = true
                out[i + 1] = entry
                changed = true
            }
        }
        return Plan(list: out, changed: changed, owned: nowOwned, missing: missing)
    }
}

/// 一个系统图标的开关：哪个偏好域、哪个键、写什么算藏
public struct MenuBarSystemSwitch: Equatable, Sendable {
    public var domain: String
    public var key: String
    public var currentHost: Bool
    public var isBool: Bool
    public var hiddenValue: Int

    func isHidden(_ value: Int?) -> Bool {
        guard let value else { return false }
        return isBool ? value == hiddenValue : value & 8 != 0      // 控制中心的取值是按位的，8 = 不在菜单栏显示
    }
}

extension MenuBarSystemItem {
    /// 推出等老式图标没有单独的开关，这套引擎藏不了
    public var systemSwitch: MenuBarSystemSwitch? {
        func controlCenter(_ key: String) -> MenuBarSystemSwitch { .init(domain: "com.apple.controlcenter", key: key, currentHost: true, isBool: false, hiddenValue: 8) }
        switch self {
        case .battery: return controlCenter("Battery")
        case .bluetooth: return controlCenter("Bluetooth")
        case .displays: return controlCenter("Display")
        case .keyboard: return controlCenter("KeyboardBrightness")
        case .volume: return controlCenter("Sound")
        case .wifi: return controlCenter("WiFi")
        case .screenMirroring: return controlCenter("ScreenMirroring")
        case .inputMenu: return .init(domain: "com.apple.TextInputMenu", key: "visible", currentHost: false, isBool: true, hiddenValue: 0)
        case .spotlight: return .init(domain: "com.apple.Spotlight", key: "MenuItemHidden", currentHost: true, isBool: true, hiddenValue: 1)
        case .legacyExtras: return nil
        }
    }
}

/// 对系统偏好的读写，测试时换成内存里的
public struct MenuBarSwitchIO {
    public var readList: () -> [Any]?
    public var writeList: ([Any]) -> Bool
    public var readSwitch: (MenuBarSystemSwitch) -> Int?
    public var writeSwitch: (MenuBarSystemSwitch, Int?) -> Void
    public init(readList: @escaping () -> [Any]?, writeList: @escaping ([Any]) -> Bool,
                readSwitch: @escaping (MenuBarSystemSwitch) -> Int?, writeSwitch: @escaping (MenuBarSystemSwitch, Int?) -> Void) {
        self.readList = readList; self.writeList = writeList; self.readSwitch = readSwitch; self.writeSwitch = writeSwitch
    }

    public static let listFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist")

    /// 必须经系统偏好服务写（绝对路径当域名），菜单栏才会马上跟着变；直接改文件要等菜单栏进程重启
    public static let live: MenuBarSwitchIO = {
        let domain = listFile.deletingPathExtension().path as CFString
        let key = "trackedApplications" as CFString
        let user = kCFPreferencesCurrentUser
        func host(_ s: MenuBarSystemSwitch) -> CFString { s.currentHost ? kCFPreferencesCurrentHost : kCFPreferencesAnyHost }
        return MenuBarSwitchIO(
            readList: {
                CFPreferencesSynchronize(domain, user, kCFPreferencesAnyHost)       // 系统随时会加条目，每次都读最新的
                guard let data = CFPreferencesCopyValue(key, domain, user, kCFPreferencesAnyHost) as? Data else { return nil }
                return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [Any]
            },
            writeList: { list in
                guard let data = try? PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0) else { return false }
                CFPreferencesSetValue(key, data as CFData, domain, user, kCFPreferencesAnyHost)
                return CFPreferencesSynchronize(domain, user, kCFPreferencesAnyHost)
            },
            readSwitch: { s in
                CFPreferencesSynchronize(s.domain as CFString, user, host(s))
                return (CFPreferencesCopyValue(s.key as CFString, s.domain as CFString, user, host(s)) as? NSNumber)?.intValue
            },
            writeSwitch: { s, value in
                let v: CFPropertyList? = value.map { v -> CFPropertyList in s.isBool ? (v != 0 ? kCFBooleanTrue : kCFBooleanFalse) : NSNumber(value: v) }
                CFPreferencesSetValue(s.key as CFString, v, s.domain as CFString, user, host(s))
                CFPreferencesSynchronize(s.domain as CFString, user, host(s))
            })
    }()
}

/// 引擎本体。所有读写排在一条串行队列上；账记在自己的偏好里
public final class MenuBarSwitchEngine: @unchecked Sendable {
    public enum Outcome: Equatable, Sendable {
        case ok(missing: Int)
        /// 读不到系统名单：用户还没在打开面板里选过那个文件
        case noAccess
        case failed
    }

    struct Saved: Codable, Equatable { var value: Int? }
    struct Journal: Codable, Equatable {
        /// 现在由 Zapthen 关着的条目
        var apps: Set<String> = []
        /// 刚还原、还没复查过的条目：菜单栏进程偶尔会把旧值写回来
        var settling: Set<String> = []
        var system: [String: Saved] = [:]
        var isEmpty: Bool { apps.isEmpty && settling.isEmpty && system.isEmpty }
    }

    static let journalKey = "menuBarTidySwitchJournal"
    private let io: MenuBarSwitchIO
    private let defaults: UserDefaults
    private let own: String
    private let queue = DispatchQueue(label: "zapthen.menubar.switches", qos: .userInitiated)

    public init(io: MenuBarSwitchIO = .live, defaults: UserDefaults = .standard, own: String = Bundle.main.bundleIdentifier ?? AppIdentity.bundleID) {
        self.io = io; self.defaults = defaults; self.own = own
    }

    public var hasAccess: Bool { queue.sync { io.readList() != nil } }
    /// 上次没来得及还原（崩溃、被强制退出）
    public var needsRecovery: Bool { queue.sync { !journal.isEmpty } }

    public func hide(apps: Set<String>, system: Set<MenuBarSystemItem>, completion: @escaping @MainActor (Outcome) -> Void) {
        queue.async { [self] in
            let outcome = applyNow(apps: apps, system: system)
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(outcome) } }
        }
    }

    /// 全部还原。退出时同步等它做完
    @discardableResult public func restore() -> Outcome { queue.sync { applyNow(apps: [], system: []) } }

    /// 还原后过一会儿复查：被写回成关的再打开一次。又收起来的不动
    public func settle() {
        queue.async { [self] in
            var j = journal
            guard !j.settling.isEmpty, let list = io.readList() else { return }
            let plan = MenuBarSwitchList.plan(list, hide: [], owned: j.settling.subtracting(j.apps), own: own)
            if plan.changed {
                Log.info("menubar", "还原后又被写回，已重新打开")
                guard io.writeList(plan.list) else { return }
            }
            j.settling = []
            journal = j
        }
    }

    private func applyNow(apps: Set<String>, system: Set<MenuBarSystemItem>) -> Outcome {
        var j = journal
        if apps.isEmpty, system.isEmpty, j.isEmpty { return .ok(missing: 0) }
        guard let list = io.readList() else {
            if apps.isEmpty { restoreSystem(keeping: [], &j); journal = j }       // 系统图标的开关不要文件授权，能还原的先还原
            return .noAccess
        }
        let before = j.apps.union(j.settling)
        let plan = MenuBarSwitchList.plan(list, hide: apps, owned: before, own: own)

        // 先记账再写：写到一半被杀，下次启动也知道该还原谁
        var pending = j
        pending.apps = before.union(plan.owned)
        for item in system {
            guard let s = item.systemSwitch, pending.system[item.id] == nil else { continue }
            let now = io.readSwitch(s)
            if !s.isHidden(now) { pending.system[item.id] = Saved(value: now) }
        }
        journal = pending
        defaults.synchronize()

        if plan.changed, !io.writeList(plan.list) { return .failed }
        for item in system where pending.system[item.id] != nil {
            if let s = item.systemSwitch, !s.isHidden(io.readSwitch(s)) { io.writeSwitch(s, s.hiddenValue) }
        }
        j = pending
        restoreSystem(keeping: Set(system.map(\.id)), &j)
        j.apps = plan.owned
        j.settling = before.subtracting(plan.owned)
        journal = j
        return .ok(missing: plan.missing.count)
    }

    private func restoreSystem(keeping: Set<String>, _ j: inout Journal) {
        for (id, saved) in j.system where !keeping.contains(id) {
            // 藏着的时候用户自己打开过就不动，尊重他的选择
            if let s = MenuBarSystemItem(id: id)?.systemSwitch, s.isHidden(io.readSwitch(s)) { io.writeSwitch(s, saved.value) }
            j.system[id] = nil
        }
    }

    private(set) var journal: Journal {
        get { defaults.data(forKey: Self.journalKey).flatMap { try? JSONDecoder().decode(Journal.self, from: $0) } ?? Journal() }
        set {
            if newValue.isEmpty { defaults.removeObject(forKey: Self.journalKey) }
            else if let data = try? JSONEncoder().encode(newValue) { defaults.set(data, forKey: Self.journalKey) }
        }
    }
}

/// 打开面板里选过的那个文件：存成书签，下次启动接着用
public enum MenuBarListAccess {
    static let bookmarkKey = "menuBarTidyListBookmark"

    @discardableResult public static func save(_ url: URL, defaults: UserDefaults = .standard) -> Bool {
        guard url.standardizedFileURL.path == MenuBarSwitchIO.listFile.standardizedFileURL.path else { return false }
        if let data = (try? url.bookmarkData(options: .withSecurityScope)) ?? (try? url.bookmarkData()) { defaults.set(data, forKey: bookmarkKey) }
        return true
    }

    /// 启动时调一次，访问权一直留到退出
    public static func resume(defaults: UserDefaults = .standard) {
        guard let data = defaults.data(forKey: bookmarkKey) else { return }
        var stale = false
        guard let url = (try? URL(resolvingBookmarkData: data, options: .withSecurityScope, bookmarkDataIsStale: &stale))
                ?? (try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)) else { return }
        _ = url.startAccessingSecurityScopedResource()
    }
}

/// 系统的菜单栏进程：它此刻真正画着哪些 App 的图标。App 自己报的位置在图标被关掉后不会变，不能用来判断
public enum MenuBarAgentProbe {
    static let bundleID = "com.apple.MenuBarAgent"

    /// 画着图标的 App（外层路径）。没有辅助功能权限或读不到时返回 nil。每个元素最多等 0.25 秒，不要在主线程调
    public static func drawnApps() -> Set<String>? {
        guard AXIsProcessTrusted(), let agent = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return nil }
        let root = AXUIElementCreateApplication(agent.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.25)
        let windows = children(root, kAXWindowsAttribute)
        guard !windows.isEmpty else { return nil }
        var out = Set<String>()
        for slot in windows.flatMap({ children($0, kAXChildrenAttribute) }) {
            for item in children(slot, kAXChildrenAttribute) {
                var pid: pid_t = 0
                guard AXUIElementGetPid(item, &pid) == .success, pid != agent.processIdentifier,
                      let app = NSRunningApplication(processIdentifier: pid), let url = app.bundleURL ?? app.executableURL else { continue }
                out.insert(MenuBarIconSplit.outerApp(url.path))
            }
        }
        return out
    }

    /// 菜单栏进程偶尔会停止理会开关的变化（2026-12-18 本机实测），重启它就恢复，菜单栏闪一下。系统会马上把它拉起来
    @discardableResult public static func restart() -> Bool {
        guard let agent = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first, agent.processIdentifier > 1 else { return false }
        return kill(agent.processIdentifier, SIGTERM) == 0
    }

    private static func children(_ e: AXUIElement, _ key: String) -> [AXUIElement] {
        var out: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, key as CFString, &out) == .success else { return [] }
        return (out as? [AXUIElement]) ?? []
    }
}
