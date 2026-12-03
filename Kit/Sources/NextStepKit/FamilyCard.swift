import AppKit
import SwiftUI
import GatheonFamily

// 家族导流标准卡（Mac 版）。设计：_research/2026-11-29-家族导流系统设计-动态版.md
// 挑选、取表、轮换、链接都在共用的 GatheonFamily 包里（带单测）；这里只管：已装检测（按 Bundle ID）、图标缓存、遥测、界面。
// 文案不出现「推荐」「热门」「限时」，不加角标红点，不弹窗。

/// Mac 上按 Bundle ID 查是否已装
struct MacInstallChecker: FamilyInstallChecker {
    var defaults: UserDefaults = .standard

    /// 预览开关：作者本机几款全装着，卡会被「已装」整块过滤掉，自己看不到。
    /// `defaults write dev.local.zapthen FamilyPreviewIgnoreInstalled -bool YES` 后当作都没装；删掉这个键恢复。不做界面入口。
    static let previewKey = "FamilyPreviewIgnoreInstalled"

    func isInstalled(_ product: FamilyProduct) -> Bool {
        if defaults.bool(forKey: Self.previewKey) { return false }
        return product.bundleIds.contains { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
    }
}

@MainActor
public final class FamilyCardModel: ObservableObject {
    public static let hostKey = "zapthen"

    @Published public private(set) var pick: FamilyPick?

    private let loader: FamilyRegistryLoader
    private let stateStore: FamilyStateStore
    private let iconDirectory: URL
    private let installed: FamilyInstallChecker
    private let uiLanguage: () -> String
    private let region: () -> String?
    private let remoteEnabled: Bool
    private let track: (TelemetryEvent) -> Void
    private let openURL: (URL) -> Void

    init(loader: FamilyRegistryLoader, stateStore: FamilyStateStore, iconDirectory: URL, installed: FamilyInstallChecker = MacInstallChecker(),
         uiLanguage: @escaping () -> String = { Localizer.effectiveLanguage }, region: @escaping () -> String? = { Locale.current.region?.identifier },
         remoteEnabled: Bool = true, track: @escaping (TelemetryEvent) -> Void = { Telemetry.shared.track($0) },
         openURL: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        self.loader = loader; self.stateStore = stateStore; self.iconDirectory = iconDirectory; self.installed = installed
        self.uiLanguage = uiLanguage; self.region = region; self.remoteEnabled = remoteEnabled; self.track = track; self.openURL = openURL
        reload()
    }

    /// 线上用：缓存在 Application Support/Zapthen/family，兜底表随包
    public static func live() -> FamilyCardModel {
        let dir = AppIdentity.supportDirectory().appendingPathComponent("family", isDirectory: true)
        // 公开副本不联网取表，只读随包登记表
        return make(directory: dir, remoteEnabled: false)
    }

    /// 线上与集成测试共用的创建路径（缓存目录、联网开关可传）。
    /// 0.70.1 的坑：取表原来只挂在卡片视图的 .task 上，而图标没下到时卡片是空视图，.task 永远不跑，
    /// 图标也就永远下不到，卡对所有人都不出现。取表改由模型自己发起，不依赖卡片先显示出来。
    static func make(directory dir: URL, remoteEnabled: Bool, installed: FamilyInstallChecker = MacInstallChecker(),
                     stateStore: FamilyStateStore = DefaultsFamilyStateStore(key: "zapthen.family.state.v1")) -> FamilyCardModel {
        let bundled = Bundle.module.url(forResource: "family-v1", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
        let model = FamilyCardModel(loader: FamilyRegistryLoader(directory: dir, bundled: bundled), stateStore: stateStore,
                                    iconDirectory: dir.appendingPathComponent("icons", isDirectory: true), installed: installed, remoteEnabled: remoteEnabled)
        Task { @MainActor in await model.refreshRemote() }
        return model
    }

    // MARK: 挑选

    func reload() {
        guard let registry = loader.current() else { pick = nil; return }
        let dir = iconDirectory
        let ctx = FamilyContext(host: Self.hostKey, uiLanguage: uiLanguage(), region: region(),
                                iconReady: { FileManager.default.fileExists(atPath: dir.appendingPathComponent("\($0).png").path) })
        pick = FamilyPicker.pick(registry: registry, context: ctx, installed: installed, state: stateStore.load())
    }

    /// 通用页出现一次：主卡未点次数 +1，并记一次展示
    func noteAppeared() {
        guard let p = pick else { return }
        var st = stateStore.load()
        FamilyPicker.recordImpression(of: p, state: &st)
        stateStore.save(st)
        track(.familyImpression(target: p.primary.key, slot: p.position, primary: true))
    }

    func noteExpanded() {
        guard let p = pick else { return }
        for e in p.others { track(.familyImpression(target: e.key, slot: p.position, primary: false)) }
    }

    func open(_ entry: FamilyEntry) {
        guard let p = pick else { return }
        var st = stateStore.load()
        FamilyPicker.recordClick(key: entry.key, state: &st)
        stateStore.save(st)
        track(.familyClick(target: entry.key, slot: p.position, primary: entry.isPrimary))
        openURL(entry.link)
    }

    func dismiss(_ entry: FamilyEntry) {
        var st = stateStore.load()
        FamilyPicker.dismiss(key: entry.key, state: &st)
        stateStore.save(st)
        reload()
    }

    func icon(_ key: String) -> NSImage? { NSImage(contentsOf: iconDirectory.appendingPathComponent("\(key).png")) }

    // MARK: 取表（每天至多一次）与图标

    func refreshRemote() async {
        guard remoteEnabled else { return }
        if await loader.refreshIfNeeded(), let registry = loader.current() { await downloadIcons(registry) }
        else if let registry = loader.current() { await downloadIcons(registry, onlyMissing: true) }
        reload()
    }

    private func downloadIcons(_ registry: FamilyRegistry, onlyMissing: Bool = false) async {
        guard let host = registry.hosts[Self.hostKey] else { return }
        try? FileManager.default.createDirectory(at: iconDirectory, withIntermediateDirectories: true)
        for c in host.candidates {
            guard let p = registry.products[c.key], let url = URL(string: p.icon), url.scheme == "https", url.host == "gatheon.com" else { continue }
            let file = iconDirectory.appendingPathComponent("\(c.key).png")
            if onlyMissing && FileManager.default.fileExists(atPath: file.path) { continue }
            if let data = try? await FamilyRegistryLoader.urlSessionFetch(url), NSImage(data: data) != nil { try? data.write(to: file, options: .atomic) }
        }
    }
}

/// 标准卡：主卡一行（图标、名字、一句话、外链箭头）+「全部作品」展开其余；右键「不再显示」。
struct FamilyCard: View {
    @ObservedObject var model: FamilyCardModel
    @ObservedObject private var lang = LanguageStore.shared
    @State private var expanded = false

    var body: some View {
        Group {
            if let pick = model.pick {
                SettingsGroup(L("作者的其他作品")) {
                    FamilyEntryRow(entry: pick.primary, model: model)
                    if !pick.others.isEmpty {
                        Button {
                            withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() }
                            if expanded { model.noteExpanded() }
                        } label: {
                            SettingsRow(L("全部作品")) {
                                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                    .font(.system(size: ZSize.label, weight: .semibold)).foregroundStyle(ZapthenStyle.text3)
                            }
                        }
                        .buttonStyle(.plain)
                        if expanded { ForEach(pick.others, id: \.key) { FamilyEntryRow(entry: $0, model: model) } }
                    }
                }
            }
        }
        .onAppear { model.noteAppeared() }
        .task { await model.refreshRemote() }
        .onChange(of: lang.revision) { _, _ in model.reload() }
    }
}

struct FamilyEntryRow: View {
    let entry: FamilyEntry
    let model: FamilyCardModel

    var body: some View {
        Button { model.open(entry) } label: {
            HStack(spacing: ZSpace.s3) {
                icon
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name).font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text1)
                    Text(entry.cardLine).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: ZSpace.s2)
                Image(systemName: "arrow.up.right").font(.system(size: ZSize.label, weight: .semibold)).foregroundStyle(ZapthenStyle.text3)
            }
            .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s2)
            .frame(minHeight: ZRow.settingsWithDetail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { Button(L("不再显示")) { model.dismiss(entry) } }
        .accessibilityElement(children: .combine)
        .accessibilityHint(L("在浏览器中打开"))
    }

    @ViewBuilder private var icon: some View {
        let side: CGFloat = 32
        if let img = model.icon(entry.key) {
            Image(nsImage: img).resizable().interpolation(.high).frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: ZRadius.tile(side), style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: ZRadius.tile(side), style: .continuous).strokeBorder(ZapthenStyle.hairline, lineWidth: 0.5))
        }
    }
}
