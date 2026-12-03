import SwiftUI
import AppKit

// 0.29.0（卡 29）：新功能认知的界面。
// - WhatsNewPageModel / WhatsNewPageView：面板首页「这次更新」展开的小页（3～5 条，每条一个「试试」，底部「查看全部更新内容」「知道了」）
// - NewBadge / NewMarkCenter：设置里的「新」标记（中性色，看过或 14 天后消失）
// - ReleaseNotes / ReleaseNotesSheet：「关于 → 更新内容」，App 内置各版本说明，不联网

// MARK: 更新说明（内置）

public struct ReleaseNoteVersion: Identifiable, Equatable, Sendable {
    public let version: String
    public let items: [String]
    public var id: String { version }
}

public enum ReleaseNotes {
    private struct Entry: Decodable { let zh: [String]; let en: [String] }

    /// 内置的各版本更新说明（新的在前）；中文界面读中文，其余语言读英文。资源由 scripts/gen_release_notes.py 从 release-notes 生成
    public static func all(language: String = Localizer.effectiveLanguage) -> [ReleaseNoteVersion] {
        guard let url = Bundle.module.url(forResource: "ReleaseNotes", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let dict = try? JSONDecoder().decode([String: Entry].self, from: data) else { return [] }
        let zh = language.hasPrefix("zh")
        return dict.keys.sorted { AppVersion.less($1, $0) }.map { v in
            let e = dict[v]!
            return ReleaseNoteVersion(version: v, items: zh || e.en.isEmpty ? e.zh : e.en)
        }
    }
}

struct ReleaseNotesSheet: View {
    let done: () -> Void
    var versions: [ReleaseNoteVersion] = ReleaseNotes.all()
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L("更新内容")).font(.system(size: ZSize.query - 4, weight: .semibold)).foregroundStyle(ZapthenStyle.text1)
                Spacer()
                Button(L("关闭"), action: done).keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, ZSpace.s6).padding(.vertical, ZSpace.s4)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: ZSpace.s5) {
                    ForEach(versions) { v in
                        VStack(alignment: .leading, spacing: ZSpace.s2) {
                            Text(v.version).font(.system(size: ZSize.row, weight: .semibold).monospacedDigit()).foregroundStyle(ZapthenStyle.text1)
                            ForEach(Array(v.items.enumerated()), id: \.offset) { _, t in
                                HStack(alignment: .firstTextBaseline, spacing: ZSpace.s2) {
                                    Text("·").foregroundStyle(ZapthenStyle.text3)
                                    Text(t).font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text1).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, ZSpace.s6).padding(.vertical, ZSpace.s5)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: 560, height: 540)
        .background(ZapthenStyle.pageBackground)
    }
}

// MARK: 「新」标记

/// 设置里「新」标记的状态来源。App 启动时配置一次；单测与离屏渲染里换成自己的 defaults
@MainActor
public final class NewMarkCenter: ObservableObject {
    public static let shared = NewMarkCenter()
    @Published public private(set) var revision = 0
    public var state: WhatsNewState? { didSet { revision += 1 } }
    /// 停留满 1 秒自动记为「看过」；离屏出图和单测里关掉，免得延迟任务改了别的场景的状态
    public var autoView = true
    private var observer: NSObjectProtocol?

    public init() {
        observer = NotificationCenter.default.addObserver(forName: .zapthenFeatureProgress, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.revision += 1 }
        }
    }

    public func configure(defaults: UserDefaults = .standard, current: String) { state = WhatsNewState(defaults: defaults, current: current) }
    public func shows(_ id: String) -> Bool { state?.showsNew(id) ?? false }
    public func pagesWithNew() -> Set<SettingsRootView.Page> { state?.pagesWithNew() ?? [] }
    func viewed(_ id: String) { state?.markViewed(id); revision += 1 }
}

private struct SettingsPageVisibleKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
    /// 这一页此刻是不是用户正在看的那一页（六页常驻、只切透明度，没看的页里的「新」不算看过）
    var settingsPageVisible: Bool {
        get { self[SettingsPageVisibleKey.self] }
        set { self[SettingsPageVisibleKey.self] = newValue }
    }
}

private struct BadgeFrameKey: PreferenceKey {
    static let defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) { value = nextValue() }
}

/// 设置行标题后面的小「新」字：中性色，不用珊瑚。滚到可见并停留超过 1 秒就算看过
struct NewBadge: View {
    let id: String
    @ObservedObject private var center = NewMarkCenter.shared
    @ObservedObject private var lang = LanguageStore.shared
    @Environment(\.settingsPageVisible) private var pageVisible
    @State private var frame: CGRect = .zero
    @State private var pending: DispatchWorkItem?

    var body: some View {
        if center.shows(id) {
            Text(L("新")).font(.system(size: ZSize.label, weight: .medium)).foregroundStyle(ZapthenStyle.text2)
                .padding(.horizontal, ZSpace.s2).padding(.vertical, 1)
                .background(Capsule().fill(ZapthenStyle.chipFill))
                .background(GeometryReader { g in Color.clear.preference(key: BadgeFrameKey.self, value: g.frame(in: .global)) })
                .onPreferenceChange(BadgeFrameKey.self) { frame = $0; evaluate() }
                .onChange(of: pageVisible) { _, _ in evaluate() }
                .onDisappear { pending?.cancel(); pending = nil }
                .accessibilityLabel(L("新"))
        }
    }

    private var visibleNow: Bool {
        pageVisible && frame != .zero && frame.midY > 70 && frame.midY < SettingsRootView.size.height - 8
    }

    private func evaluate() {
        pending?.cancel(); pending = nil
        guard visibleNow, center.autoView else { return }
        let id = id
        let work = DispatchWorkItem { MainActor.assumeIsolated { NewMarkCenter.shared.viewed(id) } }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }
}

// MARK: 面板里的「这次更新」小页

@MainActor
public final class WhatsNewPageModel: ObservableObject {
    public struct Item: Identifiable, Equatable {
        public let id: String
        public let text: String
        public let tryAction: FeatureTry
        /// 用户可见的修正（启动时清掉的保留键），排第一条
        public var isFix = false
    }
    public enum Row: Equatable { case item(Int), allNotes, ok }

    public let items: [Item]
    /// 本次更新一共多少条（页上只放前 5 条）
    public let total: Int
    @Published public var cursor = 0

    public init(items: [Item], total: Int) { self.items = items; self.total = total }

    public var rows: [Row] { items.indices.map(Row.item) + [.allNotes, .ok] }
    public var current: Row { rows[min(cursor, rows.count - 1)] }
    public func move(_ delta: Int) { cursor = (cursor + delta + rows.count) % rows.count }

    /// 从清单与本机状态造出小页：先放启动时清掉的保留键（用户可见的修正），再放按重要度取的前 5 条
    public static func make(state: WhatsNewState) -> WhatsNewPageModel {
        var items: [Item] = []
        for fix in ReservedFixStore(defaults: state.defaults).all() {
            let page = ShortcutCenter.shared.command(fix.commandID)?.page ?? .general
            items.append(Item(id: "reserved-fix", text: L("已停用会挡住「%@」的快捷键 %@，请重新设一个", fix.name, fix.display),
                              tryAction: .setting(page, focus: ShortcutID.focus(fix.commandID)), isFix: true))
        }
        let entries = state.pendingEntries
        items += entries.prefix(max(0, 5 - items.count)).map { Item(id: $0.id, text: $0.text, tryAction: $0.tryAction) }
        return WhatsNewPageModel(items: items, total: state.pendingTotal + items.filter(\.isFix).count)
    }
}

struct WhatsNewPageView: View {
    @ObservedObject var model: WhatsNewPageModel
    var tryItem: (WhatsNewPageModel.Item) -> Void = { _ in }
    var allNotes: () -> Void = {}
    var ok: () -> Void = {}
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        VStack(spacing: 1) {
            HStack {
                Text(L("这次更新")).font(.system(size: ZSize.label, weight: .semibold)).tracking(0.3).foregroundStyle(ZapthenStyle.text2)
                Spacer()
                Text(L("Esc 关闭")).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3)
            }
            .padding(.horizontal, ZSpace.s3).padding(.top, ZSpace.s1).padding(.bottom, ZSpace.s1)
            ForEach(Array(model.items.enumerated()), id: \.offset) { i, item in
                let on = model.cursor == i
                HStack(spacing: ZSpace.s3) {
                    RowIcon(id: item.isFix ? "searchrow.settings" : "action.ask", size: 28)
                    Text(item.text).font(.system(size: ZSize.row)).foregroundStyle(ZapthenStyle.text1).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: ZSpace.s2)
                    if let label = item.tryAction.buttonLabel {
                        Button { tryItem(item) } label: {
                            Text(label).font(.system(size: ZSize.meta, weight: .medium)).foregroundStyle(ZapthenStyle.accent)
                        }
                        .buttonStyle(.plain)
                        if on { Keycap(text: "↩") }
                    }
                }
                .padding(.horizontal, ZSpace.s3).padding(.vertical, ZSpace.s2)
                .frame(minHeight: ZRow.panel)
                .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(on ? ZapthenStyle.selFill : Color.clear))
                .contentShape(Rectangle())
                .onTapGesture { model.cursor = i; tryItem(item) }
            }
            footerRow(L("查看全部更新内容"), symbol: "text.append", actionName: L("打开"), on: model.current == .allNotes, action: allNotes, index: model.items.count)
            footerRow(L("知道了"), symbol: "checkmark", actionName: L("好"), on: model.current == .ok, action: ok, index: model.items.count + 1)
        }
        .padding(ZSpace.inset)
    }

    private func footerRow(_ title: String, symbol: String, actionName: String, on: Bool, action: @escaping () -> Void, index: Int) -> some View {
        HStack(spacing: ZSpace.s3) {
            Image(systemName: symbol).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2).frame(width: 28)
            Text(title).font(.system(size: ZSize.row)).foregroundStyle(ZapthenStyle.text1)
            Spacer()
            if on { Text(actionName).font(.system(size: ZSize.meta, weight: .medium)).foregroundStyle(ZapthenStyle.accent); Keycap(text: "↩") }
        }
        .padding(.horizontal, ZSpace.s3)
        .frame(height: ZRow.panel - 4)
        .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(on ? ZapthenStyle.selFill : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture { model.cursor = index; action() }
    }
}

// MARK: 「帮我演示」的挂钩

/// 开始卡「帮我演示」：App 层把真正拉起界面的动作挂进来。不模拟键鼠；演示出来的不算「做成一次」
@MainActor
public final class OnboardingDemo {
    public static let shared = OnboardingDemo()
    /// 拉起小条（示例文字，不入库）
    public var bar: (() -> Void)?
    /// 拉起随手面板并填好示例
    public var panel: (() -> Void)?
    /// 拉起粘贴列表
    public var clipList: (() -> Void)?
    /// 缺辅助功能权限时走权限引导
    public var ensureAccessibility: (() -> Void)?
    /// 辅助功能现在有没有
    public var accessibilityGranted: () -> Bool = { true }

    public func run(_ step: OnboardingStep) {
        switch step {
        case .bar: if accessibilityGranted() { bar?() } else { ensureAccessibility?() }
        case .panel: panel?()
        case .clip: clipList?()
        }
    }
}
