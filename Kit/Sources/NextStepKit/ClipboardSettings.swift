import SwiftUI
import ItemsCore
import AppKit

/// 设置「剪贴板」页的数据：历史开关、条数、快捷键。片段的编辑、从 Shotbox 导入在 0.16.0 搬进了「剪贴板与笔记」窗口（`LibraryModel`）。
@MainActor
public final class ClipboardSettingsModel: ObservableObject {
    @Published public private(set) var clipCount = 0
    @Published public var note = ""
    @Published public var historyOn: Bool
    @Published public var linkCleanOn: Bool
    @Published public var clipHotkey: HotKeySpec
    /// 0.59.0：历史保留多久（1 天 / 7 天 / 30 天 / 永久），默认 30 天
    @Published public private(set) var retention: ClipRetention
    /// 卡 18：输入缩写自动展开（默认关）
    @Published public private(set) var snippetExpandOn: Bool
    /// 0.22.0：截图（把屏幕上框选的一块放进剪贴板），默认关
    @Published public private(set) var screenshotOn: Bool
    @Published public private(set) var screenshotHotkey: HotKeySpec?

    public let store: Store
    /// 0.33.0：「文件架」一组设置的数据
    public let shelf: ShelfSettingsModel
    private let bar: BarSettings
    /// 卡 15：设置里「打开」/「在剪贴板与笔记里管理」：由 App 层打开窗口（`tab` 指定落在哪个标签）
    public var onOpenLibrary: ((LibraryWindowTab) -> Void)?
    /// 历史开关变了（App 层据此启停记录器）
    public var onHistoryChanged: ((Bool) -> Void)?
    /// 缩写展开开关变了（App 层据此走输入监控引导、启停键盘监听）
    public var onSnippetExpandChanged: ((Bool) -> Void)?
    /// 截图开关 / 快捷键变了（App 层据此登记 / 注销全局快捷键、刷新菜单栏）
    public var onScreenshotChanged: (() -> Void)?

    public init(store: Store, vault: SecretVault = KeychainVault(), defaults: UserDefaults = .standard) {
        self.store = store
        self.shelf = ShelfSettingsModel(defaults: defaults)
        let bar = BarSettings(defaults: defaults)
        self.bar = bar
        historyOn = bar.clipHistoryEnabled
        linkCleanOn = bar.linkCleanEnabled
        clipHotkey = bar.clipHotkey
        retention = bar.clipRetention
        snippetExpandOn = bar.snippetExpandEnabled
        screenshotOn = bar.screenshotEnabled
        screenshotHotkey = bar.screenshotHotkey
        reload()
        // 卡 19：别的 Mac 的开关合并进来之后重读
        syncObserver = NotificationCenter.default.addObserver(forName: .zapthenSyncDidApply, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadFromDefaults() }
        }
    }

    private var syncObserver: NSObjectProtocol?
    deinit { if let o = syncObserver { NotificationCenter.default.removeObserver(o) } }

    private func reloadFromDefaults() {
        linkCleanOn = bar.linkCleanEnabled
        snippetExpandOn = bar.snippetExpandEnabled
        // 外部改过 UserDefaults（同步合并、手工改 plist）时保留期也跟着变；调短的立即清理一次。
        // 注：clipRetentionKey 目前不在 SyncSettings.defaultsKeys 白名单里（和 clipHistory 一样，
        // 各台 Mac 自己决定留多久），这段是兜底，未来若加入同步不用再改。
        let merged = bar.clipRetention
        if merged != retention {
            retention = merged
            try? store.pruneClips()
        }
        reload()
    }

    public func reload() {
        clipCount = (try? store.clipCount()) ?? 0
    }

    /// 0.59.0：改保留期。调短时立刻淘汰，不用等下一次复制；调长不会把已经删掉的找回来。
    public func setRetention(_ value: ClipRetention) {
        guard value != retention else { return }
        bar.clipRetention = value
        retention = value
        Telemetry.shared.track(.settingChange(field: .clipRetention, value: value.rawValue))
        try? store.pruneClips()
        reload()
    }

    public func setHistory(_ on: Bool) {
        bar.clipHistoryEnabled = on
        historyOn = on
        Telemetry.shared.track(.settingChange(field: .clipHistory, value: on ? "on" : "off"))
        onHistoryChanged?(on)
    }

    public func setSnippetExpand(_ on: Bool) {
        bar.snippetExpandEnabled = on
        snippetExpandOn = on
        Telemetry.shared.track(.settingChange(field: .snippetExpand, value: on ? "on" : "off"))
        onSnippetExpandChanged?(on)
    }

    public func setScreenshot(_ on: Bool) {
        bar.screenshotEnabled = on
        screenshotOn = on
        Telemetry.shared.track(.settingChange(field: .screenshot, value: on ? "on" : "off"))
        onScreenshotChanged?()
    }

    public func setScreenshotHotkey(_ spec: HotKeySpec?) {
        bar.screenshotHotkey = spec
        screenshotHotkey = spec
        onScreenshotChanged?()
    }

    /// 权限没拿到 / 监听装不上时，App 层把开关放回关
    public func revertSnippetExpand() {
        bar.snippetExpandEnabled = false
        snippetExpandOn = false
    }

    /// 复制网址时去掉跟踪参数（卡 11）。设置写进 UserDefaults，App 层的设置变化通知会启停清洗
    public func setLinkClean(_ on: Bool) {
        bar.linkCleanEnabled = on
        linkCleanOn = on
        Telemetry.shared.track(.settingChange(field: .linkClean, value: on ? "on" : "off"))
    }

    public func setClipHotkey(_ spec: HotKeySpec) { clipHotkey = spec; bar.clipHotkey = spec }

    public func clearHistory() {
        try? store.clearClips()
        reload()
        note = L("已清空")
    }
}

public struct SnippetDraft: Identifiable, Equatable {
    public var id: String?
    public var title = ""
    public var body = ""
    public var isSecret = false
    public var pinned = true
    public var hadSecretBody = false
    public var stableID = UUID()
    /// 卡 18：输入这串字符展开成正文；空 = 不用缩写
    public var abbr = ""
    public init() {}
    public init(_ r: SnippetRecord) {
        id = r.id; title = r.title; body = r.isSecret ? "" : r.body; isSecret = r.isSecret; pinned = r.pinned; hadSecretBody = r.isSecret
        abbr = r.abbr ?? ""
    }
}

struct ClipboardPage: View {
    /// 0.54.0：原来一页装 6 样东西，现在一样一页：剪贴板（历史、截图）/ 笔记与片段（笔记、片段、存到云盘）/ 文件架
    enum Part { case clipboard, notes, shelf }
    let part: Part
    @ObservedObject var model: ClipboardSettingsModel
    let bar: BarSettings
    var ai: AIAccessModel?
    var permissions: PermissionsModel?
    var sync: SyncService?
    var moreOpen = false
    @ObservedObject private var lang = LanguageStore.shared
    @State private var clearing: ItemKind?

    init(part: Part = .clipboard, model: ClipboardSettingsModel, bar: BarSettings, ai: AIAccessModel? = nil, permissions: PermissionsModel? = nil, sync: SyncService? = nil, moreOpen: Bool = false) {
        self.part = part; self.model = model; self.bar = bar; self.ai = ai; self.permissions = permissions; self.sync = sync; self.moreOpen = moreOpen
    }

    var body: some View {
        Group {
            switch part {
            case .clipboard:
                SettingsScroll(title: L("剪贴板"), subtitle: L("复制过的内容和截下的图。")) { clipboardGroups }
            case .notes:
                SettingsScroll(title: L("笔记与片段"), subtitle: L("记下的东西，和打几个字就能贴出来的片段。")) { notesGroups }
            case .shelf:
                SettingsScroll(title: L("文件架"), subtitle: L("不知道放哪的文件先放这里。")) { ShelfSettingsGroup(model: model.shelf) }
            }
        }
        .onAppear { model.reload(); ai?.reload() }
        .confirmationDialog(clearing.map { L("清空全部「%@」？删除后不能恢复。", $0 == .note ? L("笔记") : L("摘录")) } ?? "",
                            isPresented: Binding(get: { clearing != nil }, set: { if !$0 { clearing = nil } }), titleVisibility: .visible) {
            Button(L("清空"), role: .destructive) { if let k = clearing { ai?.clear(k) }; clearing = nil }
            Button(L("取消"), role: .cancel) { clearing = nil }
        }
    }

    @ViewBuilder private var clipboardGroups: some View {
            SettingsGroup(L("剪贴板历史")) {
                SettingsRow(L("记下复制过的内容"), symbol: "clock.arrow.circlepath",
                            detail: L("密码、验证码、卡号不记；图片共 1 GB，其余不按条数删。")) {
                    Toggle("", isOn: Binding(get: { model.historyOn }, set: { model.setHistory($0) }))
                        .labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
                }
                SettingsRow(L("历史保留多久"), symbol: "calendar",
                            detail: model.retention == .forever
                                ? L("不按时间或条数删；图片共 1 GB，超过时从最旧的图删起。")
                                : L("到期自动删；改短会立刻清理，已经删掉的回不来。")) {
                    Picker("", selection: Binding(get: { model.retention }, set: { model.setRetention($0) })) {
                        ForEach(ClipRetention.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.menu).labelsHidden().fixedSize()
                    .id(lang.revision)   // 弹出菜单会缓存已选项的旧文案，语言一变整个重建
                }
                ShortcutRecorderRow(id: ShortcutID.clip, title: L("粘贴列表快捷键"), detail: L("在光标处贴最近复制的内容。"))
                SettingsRow(L("已记 %lld 条", model.clipCount), symbol: "tray.full",
                            detail: model.note.isEmpty ? nil : model.note) {
                    Button(L("打开")) { model.onOpenLibrary?(.clipboard) }
                }
                SettingsRow(L("标签"), symbol: "tag", detail: L("在剪贴板窗口里给记录分组；带标签的不会到期删掉。"), newID: SettingsFocus.clipTags) {
                    Button(L("去分组")) { model.onOpenLibrary?(.clipboard) }
                }
                .settingsFocus(SettingsFocus.clipTags)
            }
            SettingsGroup(L("截图")) {
                SettingsRow(L("把屏幕上的一块放进剪贴板"), symbol: "camera.viewfinder",
                            help: L("打开后，粘贴列表第一行出现「截一张贴进来」，随手面板和菜单栏也能截图。拖框选区，空格键切成整个窗口，Esc 取消。")) {
                    Toggle("", isOn: Binding(get: { model.screenshotOn }, set: { model.setScreenshot($0) }))
                        .labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
                }
                if model.screenshotOn {
                    ShortcutRecorderRow(id: ShortcutID.screenshot, title: L("截图快捷键"), detail: L("默认不占用任何组合键。想用就录一个，比如 ⌥⇧A。"))
                    if let permissions {
                        SettingsRow(PermissionItem.screenRecording.title, symbol: PermissionItem.screenRecording.symbol, detail: PermissionItem.screenRecording.purpose) {
                            if permissions.status(.screenRecording) == .granted {
                                Label(L("已开启"), systemImage: "checkmark.circle.fill").font(.system(size: ZSize.meta)).foregroundStyle(Color.green)
                            } else {
                                Button(PermissionItem.screenRecording.actionTitle) { permissions.open(.screenRecording) }
                            }
                        }
                    }
                }
            }
            MoreSection(open: moreOpen, focusKeys: SettingsFocus.moreKeys(.clipboard)) {
                SettingsGroup(L("链接")) {
                    SettingsRow(L("复制网址时去掉跟踪参数"), symbol: "link",
                                help: L("复制到的内容只有一个网址时，自动去掉 utm、微信 scene、小红书 xsec_token、B 站 spm 这类尾巴，网址照样打得开。")) {
                        Toggle("", isOn: Binding(get: { model.linkCleanOn }, set: { model.setLinkClean($0) }))
                            .labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
                    }
                    .settingsFocus(SettingsFocus.linkClean)
                }
            }
    }

    @ViewBuilder private var notesGroups: some View {
            if let ai {
                SettingsGroup(L("笔记"), footer: ai.note.isEmpty ? nil : ai.note) {
                    SettingsRow(L("笔记 %lld · 摘录 %lld", ai.count(.note), ai.count(.excerpt)), symbol: "note.text") {
                        HStack(spacing: ZSpace.s3) {
                            Button(L("打开")) { model.onOpenLibrary?(.notes) }
                            Menu(L("全部清空…")) {
                                Button(L("清空笔记…")) { clearing = .note }.disabled(ai.count(.note) == 0)
                                Button(L("清空摘录…")) { clearing = .excerpt }.disabled(ai.count(.excerpt) == 0)
                            }.fixedSize()
                        }
                    }
                    ShortcutRecorderRow(id: ShortcutID.newNote, title: L("新建笔记快捷键"), detail: L("在任何 App 里按下，直接打开一条空笔记。"))
                    ShortcutRecorderRow(id: ShortcutID.openNotes, title: L("打开笔记窗口快捷键"))
                    SettingsRow(L("每日导出 Markdown"), symbol: "folder",
                                help: L("每天把前一天记下的东西存成一份 Markdown 文件，保留 90 天，可以放进你自己的笔记软件。")) {
                        Button(L("打开文件夹")) { ai.openExportFolder() }
                    }
                }
            }
            SettingsGroup(L("片段")) {
                SettingsRow(L("管理片段"), symbol: "text.quote",
                            help: L("新建、修改、排序、标成密钥，都在「剪贴板与笔记」窗口的「片段」里。置顶的片段会出现在粘贴列表里。")) {
                    Button(L("打开")) { model.onOpenLibrary?(.snippets) }
                }
                SettingsRow(L("输入缩写自动展开"), symbol: "keyboard",
                            detail: L("打开后在本机读取按键来匹配缩写，不保存、不上传。"),
                            help: L("在任何输入框打缩写（如 ;dd）换成片段内容，⌘Z 回到缩写。密码框里不展开。打开后 Zapthen 会在本机读取按键来匹配缩写，不保存、不上传。")) {
                    Toggle("", isOn: Binding(get: { model.snippetExpandOn }, set: { model.setSnippetExpand($0) }))
                        .labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
                }
                if model.snippetExpandOn, let permissions {
                    SettingsRow(PermissionItem.inputMonitoring.title, symbol: PermissionItem.inputMonitoring.symbol, detail: PermissionItem.inputMonitoring.purpose) {
                        if permissions.status(.inputMonitoring) == .granted {
                            Label(L("已开启"), systemImage: "checkmark.circle.fill").font(.system(size: ZSize.meta)).foregroundStyle(Color.green)
                        } else {
                            Button(PermissionItem.inputMonitoring.actionTitle) { permissions.open(.inputMonitoring) }
                        }
                    }
                }
            }
            if let sync { SyncGroups(service: sync) }
    }
}
