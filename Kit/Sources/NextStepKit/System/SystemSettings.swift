import Foundation
import Combine

// 0.40.0（卡 40）系统包的设置。全部只存本机 UserDefaults（出生年、城市不进云盘、不进遥测）。

public enum TodayProgressChoice: String, CaseIterable, Sendable {
    case year, month, week, none
}

@MainActor
public final class SystemSettings: ObservableObject {
    public static let shared = SystemSettings()
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private func bump() { objectWillChange.send() }
    private func set(_ v: Any?, _ key: String) {
        // view-guard-ok: 设置项写入由设置页的 Binding set 调用，不在视图 body 里
        if let v { defaults.set(v, forKey: key) } else { defaults.removeObject(forKey: key) }
        bump()
    }

    // MARK: 系统开关（每项一个总开关，默认全开；关掉的项不出现在面板、菜单、快捷键里）

    public var disabledSwitches: Set<SystemToggleKind> {
        Set((defaults.stringArray(forKey: "system.disabledSwitches") ?? []).compactMap(SystemToggleKind.init(rawValue:)))
    }
    public func isOn(_ k: SystemToggleKind) -> Bool { !disabledSwitches.contains(k) }
    public func setOn(_ k: SystemToggleKind, _ on: Bool) {
        var s = disabledSwitches
        if on { s.remove(k) } else { s.insert(k) }
        set(s.map(\.rawValue).sorted(), "system.disabledSwitches")
        onSwitchesChanged()
    }
    /// 开关变了：模块据此重登记命令（关掉的命令从面板、快捷键、菜单里消失）
    public var onSwitchesChanged: () -> Void = {}

    // MARK: 读数

    /// 进菜单栏下拉的读数：net / cpu / memory / worldclock / progress
    public var menuReadouts: Set<String> { Set(defaults.stringArray(forKey: "system.menuReadouts") ?? []) }
    public func inMenu(_ id: String) -> Bool { menuReadouts.contains(id) }
    public func setInMenu(_ id: String, _ on: Bool) {
        var s = menuReadouts
        if on { s.insert(id) } else { s.remove(id) }
        set(s.sorted(), "system.menuReadouts")
        onReadoutsChanged()
    }
    public var onReadoutsChanged: () -> Void = {}

    public var worldClocks: [String] {
        get { Array((defaults.stringArray(forKey: "system.worldClocks") ?? []).prefix(WorldClock.maxCities)) }
        set { set(Array(newValue.prefix(WorldClock.maxCities)), "system.worldClocks"); onReadoutsChanged() }
    }

    /// 出生年：只存本机，只用来算人生进度；nil = 不用
    public var birthYear: Int? {
        get { let v = defaults.integer(forKey: "system.birthYear"); return v >= 1900 && v <= 2100 ? v : nil }
        set { set(newValue, "system.birthYear"); onReadoutsChanged() }
    }

    /// 「今天」一行里放哪一种时间进度；默认今年
    public var todayProgress: TodayProgressChoice {
        get { defaults.string(forKey: "system.todayProgress").flatMap(TodayProgressChoice.init(rawValue:)) ?? .year }
        set { set(newValue.rawValue, "system.todayProgress"); onReadoutsChanged() }
    }
    /// 今天是节日 / 节气时，「今天」一行里写出来；默认开
    public var showDayName: Bool {
        get { defaults.object(forKey: "system.showDayName") as? Bool ?? true }
        set { set(newValue, "system.showDayName"); onReadoutsChanged() }
    }

    // MARK: 菜单栏读数

    public var barEnabled: Bool {
        get { defaults.bool(forKey: "system.bar.enabled") }
        set { set(newValue, "system.bar.enabled"); onBarChanged() }
    }
    /// 选中的候选 id（`BarCandidate.id`）；默认网速
    public var barSelection: String {
        get { defaults.string(forKey: "system.bar.selection") ?? "net" }
        set { set(newValue, "system.bar.selection"); onBarChanged() }
    }
    public var onBarChanged: () -> Void = {}

    /// 访达会闪一下的提示是否已经说过（只说一次）
    public var finderHintShown: Bool {
        get { defaults.bool(forKey: "system.finderHintShown") }
        set { set(newValue, "system.finderHintShown") }
    }
}
