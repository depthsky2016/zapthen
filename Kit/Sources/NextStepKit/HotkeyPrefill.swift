import Foundation

/// 卡 15：⌥空格唤起面板时，把「刚复制的一小段字」预填进搜索框并全选，直接回车就搜它、打字就覆盖。
/// 长按右键唤起时不预填（那条路径的剪贴板在「刚复制的」一区里）。纯逻辑：时钟和剪贴板内容都由调用方传入。
public enum HotkeyPrefill {
    /// 多新算「刚复制」
    public static let window: TimeInterval = 5
    /// 最多多少字
    public static let maxLength = 200

    /// 要预填的文字；不满足条件返回 nil。`hidden` = 剪贴板带隐藏标记。多行文字压成一行（搜索框是单行）
    public static func text(clip: String?, hidden: Bool, changedAt: Date?, now: Date) -> String? {
        guard !hidden, let clip, let at = changedAt, now >= at, now.timeIntervalSince(at) <= window else { return nil }
        let t = clip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= maxLength, ClipPrivacy.classify(t) == nil else { return nil }
        return t.split(whereSeparator: { $0.isNewline }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}
