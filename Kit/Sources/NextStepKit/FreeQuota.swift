import Foundation

// 公开版没有内置的免费 AI 额度服务：「问一下 / 改写 / AI 指令」只用 Mac 自带的 Apple 模型，
// 或者你在 设置 → AI 与翻译 里填的 OpenAI 兼容接口（接口地址、模型名、API Key）。
// 没有可用模型时，界面会提示去设置里填。这个类型只保留接口形状，让其余代码照常编译，所有成员都是空操作。

public enum FreeQuota {
    public static let baseURL = ""
    public static let model = ""
    public static let dailyLimit = 0
    public static let enabledKey = "aiFreeEnabled"

    /// 公开版恒为 false：路由里永远不会选到「免费额度」
    public static var enabled: Bool {
        get { false }
        set { _ = newValue }
    }

    public static var deviceID: String { "" }
    public static var remainingToday: Int? { nil }
    public static func record(_ response: HTTPURLResponse) {}
    static func today(_ now: Date = Date()) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let c = cal.dateComponents([.year, .month, .day], from: now)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    public static var badge: String { "" }
    public static func message(for code: String) -> String { L("模型没有给出结果，换个说法或再试一次") }
    public static let codes: Set<String> = []
}
