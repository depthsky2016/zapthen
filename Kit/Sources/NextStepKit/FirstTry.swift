import Foundation

// 2026-12-09 卡「首日用到核心动作」：新装授权后直接来一次「选中 → 小条 → 点动作」。
// 12-09 读数：19 台新装里 17 台给了辅助功能，但只有 13 台见过小条、10 台点过动作；
// 授权后多数人落在设置页里四处点，没人告诉他「现在去选中一段字」。

/// 「试一下」小窗的各个阶段（遥测 `first_try.stage`）
public enum FirstTryStage: String, Sendable {
    /// 小窗出现
    case shown
    /// 在小窗里选中了示例词，小条弹出来了
    case selected
    /// 点了小条（或展开面板）上的一个动作
    case acted
    /// 点「完成」或「看看还能做什么」关掉
    case done
    /// 还没点动作就跳过 / 关掉
    case skipped
}

/// 「试一下」小窗要不要出现：只给新装（还没走完「开始」卡）、还没做成过小条、没关掉过它的人。
public enum FirstTryState {
    public static let doneKey = "firstTry.done"
    /// 示例词：英文单词，小条前几个是翻译 / 搜索 / 查词典 / 复制，点哪个都立刻有结果
    public static let sample = "serendipity"

    public static func shouldShow(_ defaults: UserDefaults = .standard) -> Bool {
        guard !defaults.bool(forKey: doneKey) else { return false }
        guard OnboardingState.shouldShow(defaults) else { return false }
        return !OnboardingProgress(defaults: defaults).done.contains(.bar)
    }

    public static func finish(_ defaults: UserDefaults = .standard) { defaults.set(true, forKey: doneKey) }
}
