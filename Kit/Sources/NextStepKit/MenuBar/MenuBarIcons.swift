import AppKit
import ApplicationServices

// 0.56.0 设置「菜单栏」页的图标列表：用辅助功能读当前菜单栏上的第三方图标，按细线分成「一直显示」「收起时藏起」。
// 进了 « 的图标辅助功能读不到，「收起时藏起」是放出时记下的名单。系统自己的项（MenuBarAgent）不列。

public struct MenuBarIcon: Equatable, Sendable, Identifiable, Codable {
    public var id: String      // 外层 App 的路径；同一个 App 的多个图标只列一次
    public var name: String
    public var x: CGFloat
}

public struct MenuBarIconList: Equatable, Sendable {
    public var shown: [MenuBarIcon] = []
    public var hidden: [MenuBarIcon] = []
}

public enum MenuBarIconSplit {
    /// 放出状态：细线左边的是收起时藏起的，右边的一直显示。读不到细线时全算一直显示
    public static func split(_ icons: [MenuBarIcon], dividerX: CGFloat?) -> MenuBarIconList {
        let sorted = icons.sorted { $0.x < $1.x }
        guard let dividerX else { return MenuBarIconList(shown: sorted) }
        return MenuBarIconList(shown: sorted.filter { $0.x >= dividerX }, hidden: sorted.filter { $0.x < dividerX })
    }

    /// 收起状态：菜单栏上读到的都是一直显示的，藏起的用放出时记下的名单（已回到外面的、已退出的不算）
    public static func merge(visible: [MenuBarIcon], remembered: [MenuBarIcon]) -> MenuBarIconList {
        let shownIDs = Set(visible.map(\.id))
        return MenuBarIconList(shown: visible.sorted { $0.x < $1.x }, hidden: remembered.filter { !shownIDs.contains($0.id) })
    }

    /// `/Applications/飞书.app/Contents/Frameworks/X Helper.app` → `/Applications/飞书.app`
    public static func outerApp(_ path: String) -> String {
        guard let r = path.range(of: ".app/") else { return path.hasSuffix("/") ? String(path.dropLast()) : path }
        return String(path[..<r.upperBound].dropLast())
    }
}

public enum MenuBarIconReader {
    public static let dividerID = "zapthen-tidy-divider"
    private static let timeout: Float = 0.25

    /// 读一遍。慢 App 最多拖 0.25 秒一个，不要在主线程调
    public static func read() -> (icons: [MenuBarIcon], dividerX: CGFloat?, trusted: Bool) {
        guard AXIsProcessTrusted() else { return ([], nil, false) }
        var byApp: [String: MenuBarIcon] = [:]
        var divider: CGFloat?
        for app in NSWorkspace.shared.runningApplications {
            guard !(app.bundleIdentifier ?? "").hasPrefix("com.apple."), let url = app.bundleURL ?? app.executableURL else { continue }     // 系统自己的项（时钟、输入法、推出）不列
            let element = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(element, timeout)
            guard let bar = value(element, "AXExtrasMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID() else { continue }
            let path = MenuBarIconSplit.outerApp(url.path)
            for item in (value(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
                guard let x = position(item) else { continue }
                let id = value(item, kAXIdentifierAttribute) as? String
                if id == dividerID { divider = x; continue }
                if id == "zapthen-tidy-filler" || id == "zapthen-tidy-chevron" { continue }     // 收纳自己的辅助项，不算图标
                if let old = byApp[path], old.x <= x { continue }      // 一个 App 多个图标时取最左的那个
                let name = path.hasSuffix(".app") ? FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: "") : (app.localizedName ?? url.lastPathComponent)
                byApp[path] = MenuBarIcon(id: path, name: name, x: x)
            }
        }
        return (Array(byApp.values), divider, true)
    }

    private static func value(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var out: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, key as CFString, &out) == .success ? out : nil
    }

    private static func position(_ element: AXUIElement) -> CGFloat? {
        guard let v = value(element, kAXPositionAttribute), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero
        return AXValueGetValue(v as! AXValue, .cgPoint, &p) ? p.x : nil
    }
}

/// 菜单栏收纳的状态：App 里的控制器写，设置页读。设置页点的按钮经这里转给控制器
@MainActor
public final class MenuBarTidyState: ObservableObject {
    public static let shared = MenuBarTidyState()
    static let rememberedKey = "menuBarTidyHiddenIcons"

    @Published public private(set) var isCollapsed = false
    @Published public private(set) var isArranging = false
    /// 这块屏幕上重收两次都没收好，图标已全部放出；用户再点收起或屏幕变了就清掉
    @Published public private(set) var gaveUp = false
    /// » 和细线中间夹了别的图标，替用户重放一次也没对上：请用户按住 ⌘ 把 » 拖到细线旁边
    @Published public private(set) var needsArrange = false
    @Published public private(set) var icons = MenuBarIconList()
    /// 没有辅助功能权限，列不出图标
    @Published public private(set) var needsAccessibility = false
    /// 0.70.9：逐 App 开关那套引擎要用户在打开面板里选一次系统名单文件，还没选
    @Published public private(set) var needsListAccess = false
    /// 现在走的是逐 App 开关（推出等老式图标没有开关，不列出来）
    @Published public private(set) var switchMode = false
    /// 正在替用户挪的图标
    @Published public private(set) var movingID: String?
    @Published public private(set) var lastMoveFailure: MenuBarMoveResult?

    /// 图标间距：读写都是这台 Mac 的全局设置，用户选了才写
    @Published public private(set) var spacing: MenuBarSpacing
    /// 这次打开后改过间距，提示重新打开各 App
    @Published public private(set) var spacingChanged = false

    /// 0.63.0 名单制（系统开关）：两组图标只是一份名单，拖放只改名单、不去动菜单栏
    public private(set) var listMode = false
    private var onListChanged: () -> Void = {}
    public func useList(onChange: @escaping () -> Void) {
        listMode = true; onListChanged = onChange
        // 0.63.0 里「输入法」那一项其实是键盘亮度：当时拖进藏起组的人要藏的是输入法菜单，换成对的那一项（只做一次）
        if !defaults.bool(forKey: Self.inputMenuFixKey) {
            defaults.set(true, forKey: Self.inputMenuFixKey)
            var hidden = remembered
            if let i = hidden.firstIndex(where: { $0.id == MenuBarSystemItem.keyboard.id }), !hidden.contains(where: { $0.id == MenuBarSystemItem.inputMenu.id }) {
                hidden[i] = MenuBarIcon(id: MenuBarSystemItem.inputMenu.id, name: MenuBarSystemItem.inputMenu.title, x: hidden[i].x)
                remember(hidden)
            }
        }
        // 0.64.0：系统图标默认全在「收起时藏起」（作者：系统那些图标收起来就行，没什么用）。只放一次，用户拖出去的不再放回
        if !defaults.bool(forKey: Self.systemDefaultKey) {
            defaults.set(true, forKey: Self.systemDefaultKey)
            var hidden = remembered
            let have = Set(hidden.map(\.id))
            hidden += MenuBarSystemItem.allCases.filter { !have.contains($0.id) }.map { MenuBarIcon(id: $0.id, name: $0.title, x: 100_000 + CGFloat($0.rawValue)) }
            remember(hidden)
        }
        refresh()
    }
    public func useSwitches() { switchMode = true; refresh() }
    private func canHide(_ icon: MenuBarIcon) -> Bool {
        guard switchMode, let item = MenuBarSystemItem(id: icon.id) else { return true }
        return item.systemSwitch != nil
    }
    static let inputMenuFixKey = "menuBarTidyInputMenuFix"
    static let systemDefaultKey = "menuBarTidySystemDefaultHidden"
    /// 「收起时藏起」那组（旧做法里是上次放出时细线左边的图标，升级后原样沿用）
    public var hiddenList: [MenuBarIcon] { remembered }

    public var onToggle: () -> Void = {}
    public var onArrange: (Bool) -> Void = { _ in }
    public var onGrant: () -> Void = {}
    private let defaults: UserDefaults
    private let reader: @Sendable () -> (icons: [MenuBarIcon], dividerX: CGFloat?, trusted: Bool)
    private let mover: @Sendable (String, Bool) -> MenuBarMoveResult
    private let spacingStore: MenuBarSpacingStore
    private var live: Task<Void, Never>?
    private var reading = false

    public init(defaults: UserDefaults = .standard, icons: MenuBarIconList? = nil, collapsed: Bool = false,
                reader: @escaping @Sendable () -> (icons: [MenuBarIcon], dividerX: CGFloat?, trusted: Bool) = { MenuBarIconReader.read() },
                mover: @escaping @Sendable (String, Bool) -> MenuBarMoveResult = { MenuBarIconMover.move(appPath: $0, toHidden: $1) },
                spacingStore: MenuBarSpacingStore = .live) {
        self.defaults = defaults; self.reader = reader; self.mover = mover; self.spacingStore = spacingStore; isCollapsed = collapsed
        spacing = spacingStore.current
        if let icons { self.icons = icons }
    }

    /// 控制器报状态
    public func report(collapsed: Bool, arranging: Bool) {
        isCollapsed = collapsed
        if isArranging != arranging { isArranging = arranging; followDrags(arranging) }
    }

    /// 一键复制的收纳记录：版本、系统、各屏宽度与有无刘海、最近的收纳日志。不含图标名、App 名
    public static func diagnostics() -> String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let screens = NSScreen.screens.map { "\(Int($0.frame.width))x\(Int($0.frame.height))\(($0.auxiliaryTopRightArea?.width ?? 0) > 0 ? " notch" : "")" }.joined(separator: ", ")
        let d = UserDefaults.standard
        let head = "Zapthen \(v) (\(b)) · macOS \(ProcessInfo.processInfo.operatingSystemVersionString) · screens: \(screens) · collapsed=\(d.bool(forKey: MenuBarTidy.collapsedKey)) auto=\(MenuBarTidy.autoSeconds())"
        return ([head] + LogTail.shared.recent("menubar")).joined(separator: "\n")
    }

    public func report(needsArrange: Bool) { if self.needsArrange != needsArrange { self.needsArrange = needsArrange } }

    public func report(gaveUp: Bool) { if self.gaveUp != gaveUp { self.gaveUp = gaveUp } }

    public func report(needsListAccess: Bool) { if self.needsListAccess != needsListAccess { self.needsListAccess = needsListAccess } }

    public func setSpacing(_ choice: MenuBarSpacing) {
        guard choice != spacing else { return }
        spacingStore.apply(choice)
        spacing = choice
        spacingChanged = true
        Log.info("menubar", "图标间距=\(choice.rawValue)")
    }

    public func toggle() { onToggle() }
    public func arrange(_ on: Bool) { onArrange(on) }

    /// 0.71.2：名单制里 Zapthen 自己的图标也能收（收起后只留 «）；旧做法（细线）里它固定在细线右边，不能挪
    public func canMove(_ icon: MenuBarIcon) -> Bool { listMode || icon.id != Self.ownPath }
    public static let ownPath = MenuBarIconSplit.outerApp(Bundle.main.bundlePath)
    /// Zapthen 自己的图标在「收起时藏起」那组
    public var hidesOwnIcon: Bool { listMode && remembered.contains { $0.id == Self.ownPath } }

    /// 设置页里把一个图标拖到另一组。图标要在菜单栏上才拖得动，收着时先放出
    public func move(id: String, toHidden: Bool) {
        guard movingID == nil, listMode || id != Self.ownPath, (toHidden ? icons.shown : icons.hidden).contains(where: { $0.id == id }) else { return }
        if listMode {
            var hidden = remembered
            if toHidden, let icon = icons.shown.first(where: { $0.id == id }) { hidden.append(icon) } else { hidden.removeAll { $0.id == id } }
            remember(hidden)
            lastMoveFailure = nil
            let ids = Set(hidden.map(\.id))
            let moved = toHidden ? [] : icons.hidden.filter { $0.id == id }
            icons = MenuBarIconList(shown: (icons.shown + moved).filter { !ids.contains($0.id) }, hidden: hidden.filter(canHide))
            // 只改名单，不替用户在菜单栏上挪图标：0.64.0 试过在这里模拟一次 ⌘ 拖动把它排到 » 左边，
            // 2026-11-16 在 macOS 27.2 上实测快拖、慢拖、先按下 ⌘ 键再拖、放出状态下拖，图标都纹丝不动，这条路不通。
            // 藏起的图标排在 » 右边时点开会把右半边撑宽，只能在设置页写明、由用户自己按住 ⌘ 拖一次
            Telemetry.shared.track(.toolInvoke(tool: ToolPlugin.menuBarTidy.rawValue, entry: .window, result: .ok))
            onListChanged()
            return
        }
        movingID = id
        lastMoveFailure = nil
        // 一律先进调整状态：图标全放出、菜单栏上只留细线（收起用的填充段和 « 拿掉），等系统排好再拖
        let wait = !isArranging
        if wait { onArrange(true) }
        let mover = mover
        Task { [weak self] in
            if wait { try? await Task.sleep(for: .milliseconds(700)) }
            let result = await Task.detached(priority: .userInitiated) { mover(id, toHidden) }.value
            self?.finishMove(result)
        }
    }

    private func finishMove(_ result: MenuBarMoveResult) {
        movingID = nil
        lastMoveFailure = result == .moved ? nil : result
        Log.info("menubar", "挪图标 结果=\(result)")
        Telemetry.shared.track(.toolInvoke(tool: ToolPlugin.menuBarTidy.rawValue, entry: .window, result: result == .moved ? .ok : .fail))
        refresh()
    }

    public func refresh() {
        guard !reading else { return }
        reading = true
        let read = reader
        Task.detached(priority: .utility) { [weak self] in
            let r = read()
            await self?.apply(r.icons, dividerX: r.dividerX, trusted: r.trusted)
        }
    }

    private func apply(_ read: [MenuBarIcon], dividerX: CGFloat?, trusted: Bool) {
        reading = false
        needsAccessibility = !trusted
        guard trusted else { return }
        if listMode {
            // 藏起的那组以名单为准（收着时它们读不到）；读到的其余图标都算一直显示
            let hidden = remembered
            let ids = Set(hidden.map(\.id))
            // 系统图标读不到在不在菜单栏上，可藏的几样固定列在后面
            let system = MenuBarSystemItem.allCases.map { MenuBarIcon(id: $0.id, name: $0.title, x: 100_000 + CGFloat($0.rawValue)) }
            icons = MenuBarIconList(shown: (read + system).filter { !ids.contains($0.id) && canHide($0) }.sorted { $0.x < $1.x }, hidden: hidden.filter(canHide))
            return
        }
        if isCollapsed {
            icons = MenuBarIconSplit.merge(visible: read, remembered: remembered)
        } else {
            let list = MenuBarIconSplit.split(read, dividerX: dividerX)
            icons = list
            if dividerX != nil { remember(list.hidden) }
        }
    }

    private var remembered: [MenuBarIcon] {
        guard let data = defaults.data(forKey: Self.rememberedKey) else { return [] }
        return (try? JSONDecoder().decode([MenuBarIcon].self, from: data)) ?? []
    }

    private func remember(_ list: [MenuBarIcon]) {
        if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: Self.rememberedKey) }
    }

    /// 调整图标时跟着拖动刷新列表，看得到拖过去了没有
    private func followDrags(_ on: Bool) {
        live?.cancel()
        live = nil
        guard on else { return }
        live = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}
