import Foundation
import Combine

/// 一行：排好序的一个动作
public struct PanelRow: Identifiable, Equatable {
    public var id: ActionID { action }
    public let action: ActionID
    public let title: String
    public let symbol: String
    public let hint: String
}

public enum PanelMode: Equatable {
    case list
    case ask(AskKind)
    case notice(String)
    /// AI 指令的结果（生成中 / 已复制 / 没配模型 / 失败）；状态在 `PanelModel.aiResult`
    case ai
    /// 剪贴板列表（粘贴 / 最近复制 / 常用片段）；数据在 `PanelModel.clips`
    case clips
    /// 入口面板（什么都没选时长按右键）；数据在 `PanelModel.entry`
    case entry
    /// 随手面板（卡 12）：搜索框 + 常用 App + 入口面板；数据在 `PanelModel.home`
    case home
    /// 卡 14：笔记小窗；数据在 `PanelModel.itemWindow`
    case item
    /// 卡 17：处理结果（开发者小工具 / 二维码 / 图片处理）；数据在 `PanelModel.toolResult`
    case tool
    /// 0.33.0：文件架（常用 + 临时）；数据在 `PanelModel.shelf`
    case shelf
}

/// 提示条里的一个按钮（卡 11「连同前面 N 段一起」）
public struct NoticeAction {
    public let label: String
    public let run: () -> Void
    /// 0.33.0：这是「撤销」：⌘Z 也触发它，按钮旁画一个 ⌘Z 键帽
    public let undoKey: Bool
    public init(label: String, undoKey: Bool = false, run: @escaping () -> Void) { self.label = label; self.undoKey = undoKey; self.run = run }
}

public enum AskKind: String, Equatable {
    case ask, translate
    public var title: String { self == .ask ? L("问一下") : L("翻译") }
}

@MainActor
public final class PanelModel: ObservableObject {
    @Published public var rows: [PanelRow]
    @Published public var highlighted = 0
    @Published public var mode: PanelMode = .list
    public let selection: String
    public let sourceApp: String?
    /// 用户选了第几行（从 0 开始）时调用，外部负责执行动作
    public var onChoose: ((Int) -> Void)?
    public var onClose: (() -> Void)?
    public var ask: AskModel?
    public var aiResult: AIResultModel?
    public var clips: ClipListModel?
    public var entry: EntryModel?
    public var home: PanelHomeModel?
    public var itemWindow: ItemWindowModel?
    public var toolResult: ToolResultModel?
    /// 0.33.0：文件架视图的数据
    public var shelf: ShelfViewModel?
    /// 0.32.0：bundle id → App 路径（粘贴列表里「发到 <聊天 App>」用真图标；App 层注入）
    public var appIconPath: (String) -> String? = { _ in nil }
    /// 提示模式下的按钮（没有就是纯提示）
    @Published public var noticeAction: NoticeAction?

    /// 智能排序开时第一行标「最可能」；关掉后顺序是用户定的，不再这样标
    public let smartRanking: Bool

    public init(selection: String, sourceApp: String?, ranking: [ActionID], selectionURL: String? = nil,
                catalog: ActionCatalog = .builtin, smartRanking: Bool = true) {
        self.selection = selection
        self.sourceApp = AppNames.display(sourceApp)
        self.smartRanking = smartRanking
        self.rows = ranking.prefix(RankingRules.maxVisible).map {
            PanelRow(action: $0, title: catalog.title($0), symbol: catalog.symbol($0),
                     hint: catalog.hint($0) ?? PanelModel.hint(for: $0, selection: selection, url: selectionURL))
        }
    }

    public func choose(index: Int) {
        guard rows.indices.contains(index) else { return }
        onChoose?(index)
    }

    /// 卡 17：把列表换成「开发者小工具」那几行
    public func showMoreTools(enabled: Set<ToolPlugin> = Set(ToolPlugin.allCases)) {
        rows = DevToolKind.moreList.filter { enabled.contains($0.plugin) }.map {
            PanelRow(action: .tool($0), title: $0.title, symbol: $0.symbol, hint: PanelModel.hint(for: .tool($0), selection: selection, url: nil))
        }
        highlighted = 0
    }

    /// 卡 17：在列表合适的位置放一行「开发者小工具…」（排在可见的最后一格之前）
    public static func withToolsRow(_ ranking: [ActionID], enabled: Set<ToolPlugin> = Set(ToolPlugin.allCases)) -> [ActionID] {
        var out = ranking
        guard DevToolKind.moreList.contains(where: { enabled.contains($0.plugin) }) else { return out }      // 一个开发者小工具都没加载：不出「开发者小工具…」这一行
        out.insert(.toolsMore, at: min(out.count, RankingRules.maxVisible - 1))
        return out
    }

    public func moveHighlight(_ delta: Int) {
        guard !rows.isEmpty else { return }
        highlighted = (highlighted + delta + rows.count) % rows.count
    }

    public func chooseHighlighted() { choose(index: highlighted) }

    /// 每个动作右侧的一句提示，让人不用点开就知道会发生什么
    static func hint(for action: ActionID, selection: String, url: String?) -> String {
        switch action {
        case .ask: L("解释它是什么")
        case .rewrite: L("改顺，可接着改、替换回去")
        case .translate:
            ContentClassifier.classify(selection).has(.chinese) && !ContentClassifier.classify(selection).has(.english) ? L("译成英文") : L("译成中文")
        case .flomo: L("带上来源")
        case .calendar: L("Fantastical 解析")
        case .todo:
            DateExtractor.extract(from: selection).map { L("提醒事项 · %@", DateExtractor.describe($0)) } ?? L("提醒事项")
        case .dayOne: L("新建一篇")
        case .google: L("在浏览器搜")
        case .kagi: L("在浏览器搜")
        case .openURL: L("用默认浏览器")
        case .copy: L("到剪贴板")
        case .cut: L("剪切选中的文字")
        case .paste: L("用剪贴板替换选中")
        case .lookup: L("系统词典")
        case .toolsMore: L("编码、哈希、UUID、进制…")
        default: action.toolKind != nil ? L("结果可复制") : L("自定义")
        }
    }
}

/// 「问一下」「翻译」的对话状态：流式输出，可追问
@MainActor
public final class AskModel: ObservableObject {
    public struct Turn: Identifiable, Equatable {
        public let id = UUID()
        public let role: String
        public var text: String
    }

    @Published public private(set) var turns: [Turn] = []
    @Published public private(set) var isStreaming = false
    @Published public private(set) var errorText: String?
    @Published public var followUp = ""
    @Published public private(set) var archived = false
    public let kind: AskKind
    /// 0.69.0：用的是本机模型时显示「本机模型」
    @Published public var modelBadge: String?

    private let client: ChatStreaming
    private var history: [ChatMessage]
    private var task: Task<Void, Never>?
    public var onArchive: ((String) -> Void)?
    /// 一轮回答结束（成功 / 失败；用户取消不回调），遥测用，参数不含任何文字。失败时带原因（没密钥 / 网络 / 接口出错…）
    public var onFinish: ((_ ok: Bool, _ reason: TelemetryEvent.FailReason?) -> Void)?

    public init(kind: AskKind, client: ChatStreaming, initialMessages: [ChatMessage]) {
        self.kind = kind
        self.client = client
        self.history = initialMessages
    }

    deinit { task?.cancel() }

    public func start() { stream() }

    public func sendFollowUp() {
        let text = followUp.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isStreaming else { return }
        followUp = ""
        history.append(.init(role: "user", content: text))
        turns.append(Turn(role: "user", text: text))
        stream()
    }

    public func cancel() { task?.cancel(); isStreaming = false }

    /// 要不要一直留在屏幕上（点外面不关、新的小条和快捷键也不顶掉它）。
    /// 「问一下」是对话，常要回源 App 复制东西，留着；翻译看一眼就走，追问过或追问框里打了字才算对话。
    /// 出错了没有可回头看的内容，不留。
    public var staysOpen: Bool {
        guard errorText == nil else { return false }
        return kind == .ask || turns.contains { $0.role == "user" }
            || !followUp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var lastAnswer: String { turns.last(where: { $0.role == "assistant" })?.text ?? "" }

    /// 整段对话，复制 / 存档用
    public var transcript: String {
        turns.map { ($0.role == "user" ? L("问：") : L("答：")) + $0.text }.joined(separator: "\n\n")
    }

    public func archive() {
        guard !turns.isEmpty else { return }
        onArchive?(transcript)
        archived = true
    }

    private func stream() {
        errorText = nil
        isStreaming = true
        turns.append(Turn(role: "assistant", text: ""))
        let messages = history
        task = Task { [weak self] in
            guard let self else { return }
            var answer = ""
            var cancelled = false
            var failReason: TelemetryEvent.FailReason?
            do {
                for try await piece in self.client.stream(messages: messages) {
                    answer += piece
                    self.turns[self.turns.count - 1].text = answer
                }
            } catch is CancellationError {
                cancelled = true
            } catch let e as URLError where e.code == .cancelled {
                cancelled = true                    // 面板关掉时 URLSession 抛的是 URLError.cancelled，不是 CancellationError
            } catch {
                self.errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                failReason = TelemetryEvent.FailReason(error)
            }
            self.isStreaming = false
            if !answer.isEmpty { self.history.append(.init(role: "assistant", content: answer)) }
            else if self.errorText != nil { self.turns.removeLast() }
            if !cancelled {
                let ok = self.errorText == nil && !answer.isEmpty
                self.onFinish?(ok, ok ? nil : (failReason ?? .emptyResult))
            }
        }
    }
}
