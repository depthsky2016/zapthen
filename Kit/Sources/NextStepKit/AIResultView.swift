import SwiftUI
import AppKit

/// AI 指令的一次运行：生成中 → 已复制（那一行）/ 没配模型 / 失败。结果面板在原位显示这几个状态。
@MainActor
public final class AIResultModel: ObservableObject {
    public enum State: Equatable {
        case generating
        case copied(text: String, note: String?)
        case noModel
        case failed(String)
    }

    @Published public private(set) var state: State = .generating
    @Published public var expanded = false
    /// 点结果再复制一次后短暂为 true（显示「已再次复制」）
    @Published public private(set) var recopied = false
    public let title: String
    public let symbol: String
    /// 用的是本机模型时显示「本机模型」（nil = 用户自己的模型，不标）
    @Published public var modelBadge: String?

    // MARK: 接着改（0.69.0）
    /// 跑一次整段对话（App 层注入：选好模型、整形）。设置了才显示「接着改」那一行
    public typealias Runner = @Sendable ([ChatMessage]) async -> AIOutcome
    private var runner: Runner?
    /// 到当前这一版为止的对话（第一次的提示词 + 每次的上一版和要求）
    private var history: [ChatMessage] = []
    @Published public var refineText = "" { didSet { if !refineText.isEmpty, oldValue.isEmpty { onRefineStart?() } } }
    /// 正在按要求重写（上一版仍显示，只是变灰）
    @Published public private(set) var refining = false
    /// 这次重写没成，上一版保留，下面一行小字说原因
    @Published public private(set) var refineError: String?
    /// 改过几次（遥测、标题旁的「第 n 版」）
    @Published public private(set) var revision = 0
    public var canRefine: Bool { runner != nil }
    /// 每次重写的结局（遥测用，不含文字）
    public var onRefineOutcome: ((AIOutcome) -> Void)?
    /// 正在重写时面板别自动关
    public var onRefineStart: (() -> Void)?

    /// 复制到剪贴板（App 层实现；测试里换成记录）
    public var copy: (String) -> Void = { _ in }
    /// 把运行结果交给遥测等外部（不含任何文字，只有结局）
    public var onOutcome: ((AIOutcome) -> Void)?
    public var onOpenSettings: (() -> Void)?
    /// 0.69.0：没打开 Apple 智能时，直接打开系统设置里那一页
    public var onOpenAppleIntelligence: (() -> Void)?
    public var onRetry: (() -> Void)?
    /// 来源是可编辑的输入框时由 App 层设置：把结果写回选区（不设置就不显示「替换」按钮）
    public var onReplace: ((String) -> Void)?
    /// 展开全文时通知面板别再自动关
    public var onExpand: (() -> Void)?
    private var task: Task<Void, Never>?

    public init(title: String, symbol: String) { self.title = title; self.symbol = symbol }

    /// 测试 / 离屏渲染直接指定状态
    public init(title: String, symbol: String, state: State) { self.title = title; self.symbol = symbol; self.state = state }

    public var isGenerating: Bool { state == .generating }

    public func start(_ run: @escaping @Sendable () async -> AIOutcome) {
        task?.cancel()
        state = .generating
        expanded = false
        task = Task { [weak self] in
            let outcome = await run()
            guard let self, !Task.isCancelled else { return }
            self.finish(outcome)
        }
    }

    func finish(_ outcome: AIOutcome) {
        switch outcome {
        case .cancelled: return
        case .success(let text, let note):
            copy(text)
            state = .copied(text: text, note: note)
        case .failure(.noModel): state = .noModel
        case .failure(let f): state = .failed(f.message)
        }
        onOutcome?(outcome)
    }

    /// 带「接着改」的启动：记住第一次的对话，之后每次改都在它后面接
    public func start(messages: [ChatMessage], runner: @escaping Runner) {
        self.runner = runner
        history = messages
        revision = 0
        refineError = nil
        start { await runner(messages) }
    }

    /// 快捷改法：显示的字 → 发给模型的要求。当前结果是英文时「换成英文」换成「换成中文」
    public func quickRefines(for text: String) -> [(label: String, instruction: String)] {
        let english = ContentClassifier.classify(text).has(.english)
        let r = AIRunner.RefineAsk.self
        return [(L("更短"), r.shorter), (L("更正式"), r.formal), (L("更口语"), r.casual),
                english ? (L("换成中文"), r.toChinese) : (L("换成英文"), r.toEnglish)]
    }

    /// 按要求重写当前这一版：成功替换并再次复制；失败保留上一版
    public func refine(_ instruction: String) {
        let ask = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ask.isEmpty, !refining, let runner, case .copied(let previous, _) = state else { return }
        let messages = AIRunner.refineMessages(history, previous: previous, instruction: ask)
        refining = true
        refineError = nil
        refineText = ""
        onRefineStart?()
        task?.cancel()
        task = Task { [weak self] in
            let outcome = await runner(messages)
            guard let self, !Task.isCancelled else { return }
            self.refining = false
            switch outcome {
            case .cancelled: return
            case .success(let text, let note):
                self.history = messages
                self.revision += 1
                self.copy(text)
                self.expanded = self.expanded || text.count > 60
                self.state = .copied(text: text, note: note)
            case .failure(let f):
                self.refineError = f.message
            }
            self.onRefineOutcome?(outcome)
        }
    }

    public func cancel() {
        task?.cancel(); task = nil
        refining = false
    }

    public func copyAgain() {
        guard case .copied(let text, _) = state else { return }
        copy(text)
        recopied = true
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            self?.recopied = false
        }
    }

    public func toggleExpanded() {
        expanded.toggle()
        if expanded { onExpand?() }
    }
}

struct AIResultView: View {
    @ObservedObject var model: AIResultModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: ZSpace.s3) {
            switch model.state {
            case .generating: generating
            case .copied(let text, let note): copied(text, note)
            case .noModel: noModel
            case .failed(let why): failed(why)
            }
        }
        .padding(ZSpace.s4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func titleRow(status: String, symbol: String, color: Color, trailing: AnyView? = nil) -> some View {
        HStack(spacing: ZSpace.s2) {
            Image(systemName: symbol).font(.system(size: ZSize.row, weight: .semibold)).foregroundStyle(color)
            Text(status).font(.system(size: ZSize.body, weight: .semibold))
            Text(model.revision > 0 ? L("%@ · 改过 %lld 次", model.title, Int64(model.revision)) : model.title)
                .font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text3).lineLimit(1)
            Spacer(minLength: 4)
            if let badge = model.modelBadge { badgeView(badge) }
            if let trailing { trailing }
        }
    }

    private func badgeView(_ text: String) -> some View {
        Text(text).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2)
            .padding(.horizontal, ZSpace.s2).frame(height: 18)
            .overlay(Capsule().stroke(ZapthenStyle.text3.opacity(0.5), lineWidth: 0.5))
            .help(L("用的是 Mac 自带的 Apple 模型：免费、不出这台 Mac，答得浅时可以在 设置 → AI 与翻译 换成自己的模型"))
    }

    private var generating: some View {
        HStack(spacing: ZSpace.s3) {
            ProgressView().controlSize(.small)
            Text(L("正在生成…")).font(.system(size: ZSize.body, weight: .semibold))
            Text(model.title).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text3).lineLimit(1)
            Spacer(minLength: 4)
            Text(L("Esc 取消")).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2)
        }
    }

    private func copied(_ text: String, _ note: String?) -> some View {
        VStack(alignment: .leading, spacing: ZSpace.s2) {
            titleRow(status: model.recopied ? L("已再次复制") : L("已复制"), symbol: "checkmark.circle.fill", color: .green.opacity(0.85))
            Button(action: model.copyAgain) {
                Text(text)
                    .font(.system(size: ZSize.body))
                    .lineSpacing(2)
                    .lineLimit(model.expanded ? nil : 2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: model.expanded)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, ZSpace.s3).padding(.vertical, ZSpace.s2)
                    .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(Color(nsColor: .quaternarySystemFill)))
                    .contentShape(Rectangle())
                    .opacity(model.refining ? 0.45 : 1)
            }
            .buttonStyle(.plain)
            .disabled(model.refining)
            .help(L("点一下再复制"))
            if let note {
                Label(note, systemImage: "scissors").font(.system(size: ZSize.label)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: ZSpace.s3) {
                Text(L("点结果可再复制")).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2)
                Spacer(minLength: 4)
                if let replace = model.onReplace {
                    Button(action: { replace(text) }) {
                        Label(L("替换选中文字"), systemImage: "arrow.left.arrow.right")
                            .font(.system(size: ZSize.label, weight: .medium)).foregroundStyle(ZapthenStyle.onAccent)
                            .padding(.horizontal, ZSpace.s3).frame(height: 24).background(Capsule().fill(ZapthenStyle.accent))
                    }
                    .buttonStyle(.plain)
                }
                if text.count > 24 || text.contains("\n") {
                    Button(model.expanded ? L("收起") : L("展开全文"), action: model.toggleExpanded)
                        .buttonStyle(.plain).font(.system(size: ZSize.label, weight: .medium)).foregroundStyle(ZapthenStyle.accent)
                }
            }
            if model.canRefine { refineRow(text) }
        }
    }

    /// 接着改：四个快捷改法 + 自由输入，回车重写
    private func refineRow(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: ZSpace.s2) {
            Divider().opacity(0.5)
            HStack(spacing: ZSpace.s2) {
                ForEach(model.quickRefines(for: text), id: \.label) { q in
                    Button(action: { model.refine(q.instruction) }) {
                        Text(q.label).font(.system(size: ZSize.label, weight: .medium))
                            .padding(.horizontal, ZSpace.s3).frame(height: 22)
                            .background(Capsule().fill(ZapthenStyle.chipFill))
                    }
                    .buttonStyle(.plain)
                    .disabled(model.refining)
                }
                Spacer(minLength: 0)
                if model.refining {
                    ProgressView().controlSize(.small).scaleEffect(0.7)
                    Text(L("正在改…")).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2)
                }
            }
            TextField(L("想怎么改，比如「去掉第一句」，回车"), text: $model.refineText)
                .textFieldStyle(.plain)
                .font(.system(size: ZSize.meta))
                .onSubmit { model.refine(model.refineText) }
                .disabled(model.refining)
                .padding(.horizontal, ZSpace.s3).padding(.vertical, ZSpace.s2)
                .background(RoundedRectangle(cornerRadius: ZRadius.control, style: .continuous).fill(Color(nsColor: .quaternarySystemFill)))
            if let err = model.refineError {
                Label(err, systemImage: "exclamationmark.triangle").font(.system(size: ZSize.label)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var noModel: some View {
        VStack(alignment: .leading, spacing: ZSpace.s2) {
            titleRow(status: L("还没配置模型"), symbol: "exclamationmark.circle.fill", color: .orange)
            Text(AIFailure.noModel.message).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: ZSpace.s2) {
                Spacer(minLength: 0)
                if LocalModelStatus.current == .notEnabled {
                    Button(action: { model.onOpenAppleIntelligence?() }) {
                        Text(L("打开 Apple 智能设置")).font(.system(size: ZSize.meta, weight: .medium))
                            .padding(.horizontal, ZSpace.s3).frame(height: 26).background(Capsule().fill(ZapthenStyle.chipFill))
                    }
                    .buttonStyle(.plain)
                }
                Button(action: { model.onOpenSettings?() }) {
                    Text(L("填自己的模型")).font(.system(size: ZSize.meta, weight: .medium)).foregroundStyle(ZapthenStyle.onAccent)
                        .padding(.horizontal, ZSpace.s3).frame(height: 26).background(Capsule().fill(ZapthenStyle.accent))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func failed(_ why: String) -> some View {
        VStack(alignment: .leading, spacing: ZSpace.s2) {
            titleRow(status: L("没生成出来"), symbol: "exclamationmark.triangle.fill", color: .orange)
            Text(why).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer(minLength: 0)
                Button(action: { model.onRetry?() }) {
                    Text(L("重试")).font(.system(size: ZSize.meta, weight: .medium))
                        .padding(.horizontal, ZSpace.s3).frame(height: 26).background(Capsule().fill(ZapthenStyle.chipFill))
                }
                .buttonStyle(.plain)
            }
        }
    }
}
