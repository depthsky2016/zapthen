import AppKit
import SwiftUI

// 菜单栏下拉里的「防休眠」：名字下面直接一排时长，点一下就开，再点亮着的那档就关，不用再展开一层。

extension KeepAwakeChoice {
    /// 一排按钮上的短字；完整说法（`title`）给悬停提示和旁白
    var shortTitle: String {
        guard let s = seconds else { return "∞" }
        // 中日韩的「1 小时」本来就短（中文的「30 分钟」去掉最后一个字）；其余语言「1 Stunde」一排放不下，用通用的 h / m
        let lang = Localizer.effectiveLanguage
        if lang.hasPrefix("zh"), s < 3600 { return String(title.dropLast()) }
        if ["zh", "ja", "ko"].contains(where: lang.hasPrefix) { return title }
        return s < 3600 ? "\(Int(s / 60))m" : "\(Int(s / 3600))h"
    }
}

/// 点一档该做什么：亮着的那档 = 关掉，其余 = 换成这一档重新计时
public enum KeepAwakePick: Equatable, Sendable {
    case start(KeepAwakeChoice), stop
    public init(_ picked: KeepAwakeChoice, current: KeepAwakeChoice?) { self = picked == current ? .stop : .start(picked) }
}

@MainActor
final class KeepAwakeRowModel: ObservableObject {
    @Published var current: KeepAwakeChoice?
    @Published var remaining: String?
}

/// 菜单里的那一项。菜单开着时由统一调度每秒调 `update`，剩余时间跟着走
@MainActor
public final class KeepAwakeMenuItem: NSMenuItem {
    private let model = KeepAwakeRowModel()

    public init(pick: @escaping @MainActor (KeepAwakePick) -> Void) {
        super.init(title: "", action: nil, keyEquivalent: "")
        let host = FirstMouseHost(rootView: KeepAwakeMenuContent(model: model) { [weak self] c in
            let what = KeepAwakePick(c, current: self?.model.current)
            self?.menu?.cancelTracking()        // 和点别的菜单项一样，点完就收起
            pick(what)
        })
        host.autoresizingMask = .width
        host.frame.size = host.fittingSize
        view = host
    }
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    public func update(_ state: KeepAwakeEngine.State?, now: Date = Date()) {
        if title != L("防休眠") { title = L("防休眠") }
        let left = ReadoutProviders.keepAwakeText(state, now: now)
        if model.current != state?.choice { model.current = state?.choice }
        if model.remaining != left { model.remaining = left }
    }

    private final class FirstMouseHost: NSHostingView<KeepAwakeMenuContent> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
}

struct KeepAwakeMenuContent: View {
    @ObservedObject var model: KeepAwakeRowModel
    var pick: (KeepAwakeChoice) -> Void
    var body: some View { KeepAwakeRow(current: model.current, remaining: model.remaining, pick: pick) }
}

struct KeepAwakeRow: View {
    var current: KeepAwakeChoice?
    /// 开着时的剩余时间（「3:42:10」）；一直开着不写时间
    var remaining: String?
    var pick: (KeepAwakeChoice) -> Void
    @State private var hovered: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: ZSpace.inset) {
            HStack(spacing: ZSpace.s2) {
                Text(L("防休眠"))
                Spacer(minLength: 12)
                if current != nil, let remaining, remaining != "∞" {
                    Text(remaining).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .font(.system(size: ZSize.body))
            HStack(spacing: ZSpace.s1) {
                ForEach(Array(KeepAwakeChoice.allCases.enumerated()), id: \.offset) { i, c in
                    let on = c == current
                    Button { pick(c) } label: {
                        Text(c.shortTitle)
                            .font(.system(size: c == .indefinite ? ZSize.row : ZSize.label, weight: on ? .semibold : .medium)).monospacedDigit().lineLimit(1).fixedSize()
                            .foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                            .frame(maxWidth: .infinity).frame(height: 24)
                            .background(Capsule().fill(on ? AnyShapeStyle(Color(nsColor: .controlAccentColor)) : AnyShapeStyle(Color.primary.opacity(hovered == i ? 0.16 : 0.08))))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .onHover { hovered = $0 ? i : (hovered == i ? nil : hovered) }
                    .help(on ? L("关闭防休眠") : c.title)
                    .accessibilityLabel(c.title)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .padding(.leading, ZSpace.s6).padding(.trailing, ZSpace.s3).padding(.vertical, ZSpace.s1)
        .frame(minWidth: 330, maxWidth: .infinity)
    }
}
