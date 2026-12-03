import Foundation
import ObjectiveC

// 0.63.0 菜单栏收纳换机制：不再把自己的菜单栏项撑宽去挤别家图标，改用系统自己的开关——
// 给系统一份「允许显示图标的 App 名单」，名单外的第三方图标由系统隐藏，撤销就全部回来。
// 调研与三次实测见 docs/research/2026-11-16-菜单栏收纳-同类产品做法与系统可见性开关.md。
// 这是系统的私有框架（macOS 27 才有），随时可能变：所有调用都先查类和方法在不在，不在就报「不可用」，由调用方退回旧做法。
// 进程退出、崩溃时系统自动撤销，图标全部回来，不留任何状态在系统里。

/// 哪些 App 的图标在收起时还显示。纯逻辑，单测覆盖
public enum MenuBarAllowList {
    public struct RunningApp: Equatable, Sendable {
        public var bundleID: String
        /// 外层 App 的路径（同 `MenuBarIcon.id`）：帮手进程算在它所属的 App 上
        public var appPath: String
        public init(bundleID: String, appPath: String) { self.bundleID = bundleID; self.appPath = appPath }
    }

    /// 允许名单 = 正在运行的 App 里不属于「收起时藏起」那组的，加上自己。名单制：不在跑的 App 不用列，它启动时会重算一次
    /// `hiddenBundleIDs`：按包名藏的系统图标（输入法菜单）
    public static func allowed(running: [RunningApp], hiddenPaths: Set<String>, hiddenBundleIDs: Set<String> = [], own: String) -> [String] {
        var out: [String] = [own]
        var seen: Set<String> = [own]
        for app in running where !hiddenPaths.contains(app.appPath) && !hiddenBundleIDs.contains(app.bundleID) && !app.bundleID.isEmpty && seen.insert(app.bundleID).inserted {
            out.append(app.bundleID)
        }
        return out
    }
}

/// 系统自己的菜单栏图标。0～8 是框架枚举里的编号（2026-11-16 读出：0 battery、1 bluetooth、2 clock、3 displays、4 keyboard、
/// 5 volume、6 wifi、7 screenMirroring、8 primaryBentoBox 即控制中心）。时钟和控制中心不让藏；其余的可以放进「收起时藏起」。
/// 输入法菜单不在这个枚举里，它按包名管（二分实测：只有 com.apple.TextInputMenuAgent 能放行它），这里给它一个枚举外的编号。
/// 0.63.0 把 4 号 keyboard 标成了「输入法」，是错的（Air 上藏了它输入法图标照样在），它是键盘亮度
public enum MenuBarSystemItem: Int, CaseIterable, Sendable {
    case battery = 0, bluetooth = 1, displays = 3, keyboard = 4, volume = 5, wifi = 6, screenMirroring = 7
    case inputMenu = 1000, spotlight = 1001, legacyExtras = 1002

    /// 按包名藏的那几样：从放行名单里去掉这个包名。输入法菜单二分实测过；聚焦和 SystemUIServer（推出等老式图标）按同样的道理做，未单独实测
    public var bundleID: String? {
        switch self {
        case .inputMenu: "com.apple.TextInputMenuAgent"
        case .spotlight: "com.apple.Spotlight"
        case .legacyExtras: "com.apple.systemuiserver"
        default: nil
        }
    }

    public static let idPrefix = "system:"
    public var id: String { Self.idPrefix + String(describing: self) }
    public init?(id: String) {
        guard let match = Self.allCases.first(where: { $0.id == id }) else { return nil }
        self = match
    }

    public var title: String {
        switch self {
        case .battery: L("电池")
        case .bluetooth: L("蓝牙")
        case .displays: L("显示器")
        case .keyboard: L("键盘亮度")
        case .inputMenu: L("输入法")
        case .spotlight: L("聚焦搜索")
        case .legacyExtras: L("推出")
        case .volume: L("声音")
        case .wifi: "Wi-Fi"
        case .screenMirroring: L("屏幕镜像")
        }
    }

    public var symbol: String {
        switch self {
        case .battery: "battery.75percent"
        case .bluetooth: "dot.radiowaves.left.and.right"
        case .displays: "display"
        case .keyboard: "light.max"
        case .inputMenu: "keyboard"
        case .spotlight: "magnifyingglass"
        case .legacyExtras: "eject"
        case .volume: "speaker.wave.2"
        case .wifi: "wifi"
        case .screenMirroring: "rectangle.on.rectangle"
        }
    }

    /// 放行的系统图标编号：0～63 里去掉要藏的。不认识的编号系统自己忽略，以后系统多了新图标默认也是放行
    public static func allowedNumbers(hidden: Set<MenuBarSystemItem>) -> [Int] {
        let drop = Set(hidden.map(\.rawValue))
        return (0..<64).filter { !drop.contains($0) }
    }
}

/// 系统开关的一层薄封装。一个实例 = 一次「只显示名单里的」；`invalidate` 或实例释放后恢复
public final class MenuBarVisibilityAssertion: @unchecked Sendable {
    private static let frameworkPath = "/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore"
    private static let initSelector = NSSelectorFromString("initWithAllowedSystemItems:allowedBundleIdentifiers:")
    private static let activateSelector = NSSelectorFromString("activateWithConfiguration:completionHandler:")
    private static let invalidateSelector = NSSelectorFromString("invalidate")

    private static let classes: (config: NSObject.Type, assertion: NSObject.Type)? = {
        guard dlopen(frameworkPath, RTLD_NOW) != nil,
              let config = NSClassFromString("MBAssessmentModeConfiguration") as? NSObject.Type,
              let assertion = NSClassFromString("MBAssessmentModeAssertion") as? NSObject.Type,
              config.instancesRespond(to: initSelector), assertion.instancesRespond(to: activateSelector),
              assertion.instancesRespond(to: invalidateSelector) else { return nil }
        return (config, assertion)
    }()

    /// 这台 Mac 上有没有这个开关（macOS 27 起）。用环境变量 `ZAPTHEN_TIDY_LEGACY=1` 可以强制当作没有，排查时用
    public static var isAvailable: Bool {
        ProcessInfo.processInfo.environment["ZAPTHEN_TIDY_LEGACY"] == nil && classes != nil
    }

    private var handle: NSObject?

    public init() {}

    deinit { invalidate() }

    /// 让系统只显示这些 App 的图标。`completion(ok)` 在主线程回来；系统回了错误或这台 Mac 没有这个开关时 ok = false
    public func activate(allowedBundleIDs: [String], hiddenSystemItems: Set<MenuBarSystemItem> = [], completion: @escaping @MainActor (Bool) -> Void) {
        let systemItems = MenuBarSystemItem.allowedNumbers(hidden: hiddenSystemItems).map { NSNumber(value: $0) } as NSArray
        guard handle == nil, let classes = Self.classes else {
            return DispatchQueue.main.async { MainActor.assumeIsolated { completion(false) } }
        }
        typealias InitFn = @convention(c) (AnyObject, Selector, AnyObject?, AnyObject?) -> AnyObject?
        typealias ActivateFn = @convention(c) (AnyObject, Selector, AnyObject, Any) -> Void
        guard let allocated = classes.config.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue(),
              let initImp = class_getMethodImplementation(classes.config, Self.initSelector),
              let config = unsafeBitCast(initImp, to: InitFn.self)(allocated, Self.initSelector, systemItems, allowedBundleIDs as NSArray),
              let activateImp = class_getMethodImplementation(classes.assertion, Self.activateSelector) else {
            return DispatchQueue.main.async { MainActor.assumeIsolated { completion(false) } }
        }
        let assertion = classes.assertion.init()
        handle = assertion
        // 回调的参数类型没有文档。实测成功时第一个是空（没有错误）。只看它空不空，不去读里面的东西
        let done: @convention(block) (UnsafeRawPointer?, UnsafeRawPointer?) -> Void = { error, _ in
            let ok = error == nil
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(ok) } }
        }
        unsafeBitCast(activateImp, to: ActivateFn.self)(assertion, Self.activateSelector, config, done)
    }

    public func invalidate() {
        guard let handle else { return }
        self.handle = nil
        _ = handle.perform(Self.invalidateSelector)
    }
}
