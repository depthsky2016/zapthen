import Foundation

// 0.44.0（卡 46）底座补充：面板里「原地命令」。
// 结果行 / 展开动作回车后，面板默认会关掉再执行命令。有些动作不该关面板：网络小工具里「按回车确认才联网」（确认之后结果还要出在同一块面板里）、
// 展开里的「下一步」（把输入换成另一句话继续查）。这类命令在这里登记一个处理函数：
//   处理函数在主线程执行，返回 nil = 输入不变、面板按现有输入重新出一遍结果（模块自己的状态已经变了）；返回字符串 = 把输入换成它。
// 登记的 id 走命令表之外的这一条路，面板不关；没登记的命令仍然是原来的「先关面板再执行」。

@MainActor
public final class PanelInPlace {
    public static let shared = PanelInPlace()
    public typealias Handler = @MainActor (_ payload: String) -> String?
    private var handlers: [String: Handler] = [:]
    public init() {}

    public func register(_ id: String, _ handler: @escaping Handler) { handlers[id] = handler }
    public func handles(_ id: String) -> Bool { handlers[id] != nil }
    /// 执行一个原地命令；不认识的 id 返回 nil（调用方应先问 `handles`）
    public func run(_ id: String, payload: String) -> String? { handlers[id]?(payload) }
}
