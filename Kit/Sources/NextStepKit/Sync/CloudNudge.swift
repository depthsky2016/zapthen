import SwiftUI

// 卡 19：积累到值得保护时，在「剪贴板与笔记」窗口顶部提一次（不弹窗、不打断）：
// 笔记 ≥ 10 条，或片段 ≥ 5 个，或给片段设过缩写。只提一次；点「不再提醒」永久不再出现；已经打开「存到云盘」的不提。

@MainActor
public final class CloudNudgeModel: ObservableObject {
    public static let shownKey = "cloudNudgeShown"
    public static let dismissedKey = "cloudNudgeDismissed"
    public static let noteThreshold = 10
    public static let snippetThreshold = 5

    @Published public private(set) var visible = false
    @Published public private(set) var text = ""
    @Published public private(set) var buttonTitle = ""

    private let store: Store
    private let sync: SyncService
    private let defaults: UserDefaults

    public init(store: Store, sync: SyncService, defaults: UserDefaults = .standard) {
        self.store = store; self.sync = sync; self.defaults = defaults
    }

    /// 纯判断：要不要提。notes / snippets 是条数，hasAbbr = 有片段设了缩写
    nonisolated public static func shouldNudge(notes: Int, snippets: Int, hasAbbr: Bool, enabled: Bool, shown: Bool, dismissed: Bool) -> Bool {
        guard !enabled, !shown, !dismissed else { return false }
        return notes >= noteThreshold || snippets >= snippetThreshold || hasAbbr
    }

    /// 窗口打开时调一次。第一次满足条件时显示，并记下「已提过」；之后（包括下次启动）不再出现
    public func refresh() {
        if visible { return }
        let notes = (try? store.items.counts()[.note]) ?? 0
        let list = (try? store.snippets()) ?? []
        guard Self.shouldNudge(notes: notes ?? 0, snippets: list.count, hasAbbr: list.contains { $0.abbr != nil }, enabled: sync.enabled,
                               shown: defaults.bool(forKey: Self.shownKey), dismissed: defaults.bool(forKey: Self.dismissedKey)) else { return }
        sync.refreshCandidates()
        let target = sync.iCloudLocation ?? sync.candidates.first
        let place = target?.provider.title ?? L("云盘")
        text = (notes ?? 0) >= Self.noteThreshold || list.isEmpty
            ? L("你已经记了 %lld 条笔记。存一份到 %@，换电脑不丢，手机上也能看", notes ?? 0, place)
            : L("你已经记了 %lld 个片段。存一份到 %@，换电脑不丢，手机上也能看", list.count, place)
        buttonTitle = target.map { L("存到 %@", $0.provider.title) } ?? L("选择文件夹…")
        visible = true
        // view-guard-ok: CloudNudgeModel 的方法，窗口打开时调一次，不在 body 里
        defaults.set(true, forKey: Self.shownKey)
    }

    public func accept() {
        if let target = sync.iCloudLocation ?? sync.candidates.first { sync.use(location: target.path, trigger: .nudge) }
        else if let p = SyncGroups.chooseFolder() { sync.use(location: p, trigger: .nudge) }
        else { return }
        visible = false
    }

    public func dismiss() {
        // view-guard-ok: 用户点了「不再提醒」
        defaults.set(true, forKey: Self.dismissedKey)
        visible = false
    }

    /// 离屏渲染用
    func setPreview(text: String, buttonTitle: String) { self.text = text; self.buttonTitle = buttonTitle; visible = true }
}

struct CloudNudgeRow: View {
    @ObservedObject var nudge: CloudNudgeModel
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        if nudge.visible {
            HStack(spacing: ZSpace.s3) {
                Image(systemName: "icloud.and.arrow.up").foregroundStyle(ZapthenStyle.accent)
                Text(nudge.text).font(.system(size: ZSize.meta)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button(nudge.buttonTitle) { nudge.accept() }.controlSize(.small)
                Button(L("不再提醒")) { nudge.dismiss() }.buttonStyle(.plain).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
            }
            .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s2)
            .frame(maxWidth: .infinity)
            .background(ZapthenStyle.brandFill)
            .overlay(alignment: .bottom) { Divider() }
        }
    }
}
