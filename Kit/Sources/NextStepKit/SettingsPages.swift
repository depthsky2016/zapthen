import SwiftUI
import AppKit

// 卡 18：设置页重组新增的几块视图——首启「开始」卡、权限组、记到哪里、随手面板页。

// MARK: 首启「开始」卡

/// 0.29.0：「开始」卡改成「做一下就算」的三步——选中一段字看到小条、叫出随手面板、叫出粘贴列表。
/// 每一步要真的做成一次才打勾（「帮我演示」只拉起界面，不算）；三步做完才出「挑几个常用的小工具」。
struct OnboardingCard: View {
    let accessibility: PermissionStatus
    @Binding var right: Bool
    @Binding var clip: Bool
    var login: Binding<Bool>?
    /// 云盘里找到了之前存的数据：「找到你之前存的 N 条笔记、M 个片段」+ 恢复
    var restore: (notes: Int, snippets: Int, action: () -> Void)?
    /// 探测到 iCloud 云盘才有：「把笔记和片段存一份到 iCloud 云盘」，默认不勾（写用户的云盘要用户自己选）
    var cloud: Binding<Bool>?
    /// 0.20.0：可跳过的一步「挑几个常用的小工具」，默认全不选；不给就不显示
    var plugins: ToolPluginsModel?
    /// 0.29.0：三步的完成情况（单测与离屏渲染里换成自己的 defaults）
    var progress = OnboardingProgress()
    /// 0.29.0：「帮我演示」；缺辅助功能权限的那一步直接接权限引导
    var demo: (OnboardingStep) -> Void = { OnboardingDemo.shared.run($0) }
    let start: () -> Void
    let dismiss: () -> Void
    @State private var done: Set<OnboardingStep> = []
    @ObservedObject private var lang = LanguageStore.shared
    @ObservedObject private var center = ShortcutCenter.shared

    init(accessibility: PermissionStatus, right: Binding<Bool>, clip: Binding<Bool>, login: Binding<Bool>? = nil,
         restore: (notes: Int, snippets: Int, action: () -> Void)? = nil, cloud: Binding<Bool>? = nil, plugins: ToolPluginsModel? = nil,
         progress: OnboardingProgress = OnboardingProgress(), demo: ((OnboardingStep) -> Void)? = nil,
         start: @escaping () -> Void, dismiss: @escaping () -> Void) {
        self.accessibility = accessibility; self._right = right; self._clip = clip; self.login = login; self.restore = restore
        self.cloud = cloud; self.plugins = plugins; self.progress = progress; self.start = start; self.dismiss = dismiss
        if let demo { self.demo = demo }
        _done = State(initialValue: progress.done)
    }

    private func key(_ id: String, _ fallback: String) -> String { center.spec(id)?.display ?? fallback }

    private struct StepInfo { let step: OnboardingStep; let title: String; let symbol: String; let how: String }

    private var steps: [StepInfo] {
        let call = center.spec(ShortcutID.call)?.display
        let panelKey = center.spec(ShortcutID.panel)?.display ?? "⌥" + L("空格")
        let clipKey = center.spec(ShortcutID.clip)?.display
        return [
            StepInfo(step: .bar, title: L("选中一段字，看到小条"), symbol: "text.cursor",
                     how: call.map { L("在任何 App 里选中一句话，旁边会弹出小条；也可以按 %@ 对选中的字直接出动作列表。", $0) } ?? L("在任何 App 里选中一句话，旁边会弹出小条。")),
            StepInfo(step: .panel, title: L("叫出随手面板"), symbol: "magnifyingglass",
                     how: L("按住鼠标右键不放，或按 %@，面板里会先填好一句示例。", panelKey)),
            StepInfo(step: .clip, title: L("叫出粘贴列表"), symbol: "list.clipboard",
                     how: clipKey.map { L("先复制两样东西，再按 %@，点一下就贴回去。", $0) } ?? L("先复制两样东西，再在设置里给粘贴列表设一个快捷键。")),
        ]
    }

    private var allDone: Bool { done.count == OnboardingStep.allCases.count }

    var body: some View {
        VStack(alignment: .leading, spacing: ZSpace.s3) {
            HStack {
                Text(L("开始用 Zapthen")).font(.system(size: ZSize.row, weight: .semibold))
                Spacer()
                Button(action: dismiss) { Image(systemName: "xmark").font(.system(size: ZSize.label, weight: .semibold)).foregroundStyle(ZapthenStyle.text2) }
                    .buttonStyle(.plain).help(L("先不用，关掉这张卡"))
            }
            if let restore {
                HStack(spacing: ZSpace.s2) {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(ZapthenStyle.accent)
                    Text(L("找到你之前存的 %lld 条笔记、%lld 个片段", restore.notes, restore.snippets)).font(.system(size: ZSize.body, weight: .medium))
                    Spacer(minLength: 8)
                    Button(L("恢复数据"), action: restore.action).controlSize(.regular)
                }
            }
            HStack(spacing: ZSpace.s2) {
                Image(systemName: accessibility == .granted ? "checkmark.circle.fill" : "circle.dashed")
                    .foregroundStyle(accessibility == .granted ? Color.green : Color.secondary)
                Text(L("辅助功能")).font(.system(size: ZSize.body))
                Text(accessibility == .granted ? L("已开启") : L("还没授权：在下面「权限」里打开"))
                    .font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
            }
            Toggle(L("按住右键叫出随手面板"), isOn: $right).toggleStyle(.checkbox).font(.system(size: ZSize.body))
            Toggle(L("记下复制过的内容（粘贴列表要用）"), isOn: $clip).toggleStyle(.checkbox).font(.system(size: ZSize.body))
            if let login { Toggle(L("开机自动启动"), isOn: login).toggleStyle(.checkbox).font(.system(size: ZSize.body)) }
            if let cloud { Toggle(L("把笔记和片段存一份到 iCloud 云盘"), isOn: cloud).toggleStyle(.checkbox).font(.system(size: ZSize.body)) }
            Divider().opacity(0.5)
            Text(L("做三件事，就算入门了")).font(.system(size: ZSize.label, weight: .semibold)).tracking(0.3).foregroundStyle(ZapthenStyle.text2)
            ForEach(steps, id: \.step) { info in stepRow(info) }
            if allDone {
                if let plugins { OnboardingToolsPicker(plugins: plugins) }
                HStack {
                    Spacer()
                    Button(L("完成"), action: start).buttonStyle(.borderedProminent).controlSize(.large).tint(ZapthenStyle.accent)
                }
            } else {
                HStack {
                    Text(L("每一步做成一次就会打勾；「帮我演示」只是把界面拉出来看看。")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                    Spacer()
                    Button(L("先跳过"), action: start).controlSize(.regular)
                }
            }
        }
        .padding(ZSpace.s4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: ZapthenStyle.cardRadius + 2, style: .continuous).fill(ZapthenStyle.brandFill))
        .overlay(RoundedRectangle(cornerRadius: ZapthenStyle.cardRadius + 2, style: .continuous).strokeBorder(ZapthenStyle.brandStroke, lineWidth: 0.5))
        .onReceive(NotificationCenter.default.publisher(for: .zapthenFeatureProgress)) { _ in done = progress.done }
        .onAppear { done = progress.done }
    }

    private func stepRow(_ info: StepInfo) -> some View {
        let ok = done.contains(info.step)
        let needsPermission = info.step == .bar && accessibility != .granted
        return HStack(alignment: .top, spacing: ZSpace.s3) {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle")
                .font(.system(size: ZSize.row)).foregroundStyle(ok ? Color.green : ZapthenStyle.text3).padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(info.title).font(.system(size: ZSize.body, weight: .medium)).foregroundStyle(ok ? ZapthenStyle.text2 : ZapthenStyle.text1)
                Text(ok ? L("做到了") : info.how).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: ZSpace.s2)
            if !ok {
                Button(needsPermission ? L("先开权限") : L("帮我演示")) { demo(info.step) }.controlSize(.regular)
            }
        }
    }
}

// MARK: 权限组

struct PermissionsGroup: View {
    @ObservedObject var model: PermissionsModel
    @ObservedObject private var lang = LanguageStore.shared

    private var rows: [PermissionItem] { model.needed }
    private var allGranted: Bool { rows.allSatisfy { model.status($0) == .granted } }

    var body: some View {
        Group {
            if allGranted {
                SettingsGroup(L("权限")) {
                    SettingsRow(L("权限都已就绪"), symbol: "checkmark.shield") {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.green)
                    }
                }
            } else {
                SettingsGroup(L("权限"), footer: L("点「打开」，Zapthen 会带你去系统设置里开；开好后这里自动变绿。")) {
                    ForEach(rows, id: \.self) { item in
                        SettingsRow(item.title, symbol: item.symbol, detail: item.purpose) {
                            trailing(item)
                        }
                    }
                }
            }
        }
        .onAppear { if model.autoRefresh { model.refresh(items: model.needed) } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if model.autoRefresh { model.refresh(items: model.needed) }
        }
    }

    @ViewBuilder private func trailing(_ item: PermissionItem) -> some View {
        switch model.status(item) {
        case .granted:
            Label(L("已开启"), systemImage: "checkmark.circle.fill").font(.system(size: ZSize.meta)).foregroundStyle(Color.green)
        case .missing:
            HStack(spacing: ZSpace.s3) {
                Text(item == .notes ? L("未连接") : L("未授权")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                Button(item == .notes && model.notesConnecting ? L("正在连接…") : item.actionTitle) { model.open(item) }
                    .disabled(item == .notes && model.notesConnecting)
            }
        case .unknown:
            Text(L("检查中…")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text3)
        }
    }
}

// MARK: 记到哪里（选中之后页）

struct RecordTargetsGroup: View {
    /// 备忘录 / Day One / flomo 的状态全从这里读（后台刷新、值变了才发布）；body 和 init 里不碰系统
    @ObservedObject var permissions: PermissionsModel
    var onChanged: () -> Void = {}
    @State private var flomo = ""
    @State private var note = ""
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        SettingsGroup(L("记到哪里")) {
            VStack(spacing: 0) {
                FieldRow(label: "flomo Webhook", text: $flomo, prompt: permissions.system.flomoConfigured ? L("已保存，留空则不改") : L("还没填"), secure: true)
                    .onChange(of: flomo) { _, _ in note = "" }
                SaveRow(note: note, enabled: !flomo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, action: saveFlomo)
            }
            SettingsRow(L("备忘录"), symbol: "note.text", detail: notesDetail) {
                switch permissions.system.notes {
                case .connected: Label(L("已连接"), systemImage: "checkmark.circle.fill").font(.system(size: ZSize.meta)).foregroundStyle(Color.green)
                case .notConnected:
                    Button(permissions.notesConnecting ? L("正在连接…") : L("连接")) { permissions.connectNotes() }
                        .disabled(permissions.notesConnecting)
                case .denied: Button(L("去系统设置")) { permissions.openNotesSettings() }
                }
            }
            SettingsRow(L("Day One"), symbol: "book.closed", detail: permissions.system.dayOneInstalled ? nil : L("没有安装：「记到 Day One」不会出现在小条上")) {
                if permissions.system.dayOneInstalled { Label(L("已安装"), systemImage: "checkmark.circle.fill").font(.system(size: ZSize.meta)).foregroundStyle(Color.green) }
                else { Text(L("未安装")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2) }
            }
            SettingsRow(L("日程"), symbol: "calendar.badge.plus", detail: L("装了 Fantastical 就交给它解析；没装就直接写进系统日历。"))
        }
    }

    private var notesDetail: String? {
        switch permissions.system.notes {
        case .connected: nil
        case .notConnected: L("连接后「记到备忘录」才能直接写入；没连接时它不会出现在小条上。")
        case .denied: L("到 系统设置 → 隐私与安全性 → 自动化，打开 Zapthen 下的「备忘录」。")
        }
    }

    private func saveFlomo() {
        let f = flomo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !f.isEmpty else { return }
        let ok = Credentials.set(f, account: Credentials.flomoAccount)
        if ok { flomo = ""; ActionAvailability.invalidate(); permissions.refresh(); onChanged() }
        note = ok ? L("已保存") : L("写入钥匙串失败")
    }
}

// MARK: 随手面板页

/// 0.25.0「随手面板」页：怎么叫出来（按住右键 + 快捷键）、首页显示什么、常驻快捷方式、书签来自哪里。用法示例不再列清单，放进「小工具」页每行的「试试」。
struct PanelSettingsPage: View {
    @ObservedObject var model: ActionsSettingsModel
    @ObservedObject var permissions: PermissionsModel
    let bar: BarSettings
    var addPinned: () -> Void = {}
    var editPinned: (PinnedEntry) -> Void = { _ in }
    var tryPanel: ((String) -> Void)?
    var rightTapConflicts: () -> [String] = RightTapConflict.liveNames
    @State private var rightPressOn: Bool
    @State private var holdSeconds: Double
    @State private var rightConflicts: [String] = []
    @State private var panelHotkeyOn: Bool
    @State private var home: HomeOptions
    @ObservedObject private var hotkeyStatus = PanelHotkeyStatus.shared
    @ObservedObject private var lang = LanguageStore.shared

    init(model: ActionsSettingsModel, permissions: PermissionsModel, bar: BarSettings, addPinned: @escaping () -> Void = {},
         editPinned: @escaping (PinnedEntry) -> Void = { _ in }, tryPanel: ((String) -> Void)? = nil, rightTapConflicts: @escaping () -> [String] = RightTapConflict.liveNames) {
        self.model = model; self.permissions = permissions; self.bar = bar; self.addPinned = addPinned; self.editPinned = editPinned
        self.tryPanel = tryPanel; self.rightTapConflicts = rightTapConflicts
        _rightPressOn = State(initialValue: bar.rightPressEnabled)
        _holdSeconds = State(initialValue: bar.rightPressHold)
        _panelHotkeyOn = State(initialValue: bar.panelHotkeyEnabled)
        _home = State(initialValue: bar.homeOptions)
    }

    static func holdLabel(_ v: Double) -> String { String(format: "%g", v) }

    private func homeRow(_ title: String, _ symbol: String, _ field: TelemetryEvent.SettingField, _ keyPath: WritableKeyPath<HomeOptions, Bool>) -> some View {
        SettingsRow(title, symbol: symbol) {
            Toggle("", isOn: Binding(get: { home[keyPath: keyPath] }, set: { v in
                home[keyPath: keyPath] = v
                bar.homeOptions = home
                Telemetry.shared.track(.settingChange(field: field, value: v ? "on" : "off"))
            })).labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
        }
    }

    var body: some View {
        SettingsScroll(title: L("随手面板"), subtitle: L("按住右键或按快捷键叫出来。")) {
            SettingsGroup(L("怎么叫出来")) {
                SettingsRow(L("按住右键叫出随手面板"), symbol: "computermouse",
                            detail: rightConflicts.isEmpty ? nil : L("如果按住右键没有反应，可能有别的 App 也在用这个按键，关掉它的同类功能后再试。"),
                            help: L("输入框里是粘贴列表，选不中的字上是「复制这段字」，其他地方是随手面板。短按照常是右键菜单。触摸板：两指按下去不松开。")) {
                    Toggle("", isOn: $rightPressOn).labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
                        .onChange(of: rightPressOn) { _, v in
                            bar.rightPressEnabled = v
                            if v { bar.rightPressAutoPaused = false }
                            Telemetry.shared.track(.settingChange(field: .rightPress, value: v ? "on" : "off"))
                            rightConflicts = rightTapConflicts()
                        }
                }
                .onAppear { rightConflicts = rightTapConflicts() }
                if rightPressOn {
                    SettingsRow(L("按住多久"), symbol: "timer", help: L("按住右键超过这个时间才出现面板。短按右键菜单被吞掉就调长一点，嫌慢就调短一点。")) {
                        Picker("", selection: $holdSeconds) {
                            ForEach(RightPressMachine.holdChoices, id: \.self) { Text(L("%@ 秒", Self.holdLabel($0))).tag($0) }
                        }
                        .pickerStyle(.menu).labelsHidden().fixedSize()
                        .id(lang.revision)          // 弹出菜单按钮会缓存已选项的旧文案（「0.3 秒」），语言一变整个重建
                        .onChange(of: holdSeconds) { _, v in
                            bar.rightPressHold = v
                            Telemetry.shared.track(.rightPress(state: .holdChanged, holdMs: bar.rightPressHoldMs))
                        }
                    }
                }
                ShortcutRecorderRow(id: ShortcutID.panel, title: L("面板快捷键"),
                                    detail: PanelHotkey.note(result: hotkeyStatus.result),
                                    help: L("在任何 App 里按下，屏幕上方出现面板，直接打字搜 App、动作；再按一次收起。"),
                                    enabled: Binding(get: { panelHotkeyOn }, set: { v in
                                        panelHotkeyOn = v
                                        bar.panelHotkeyEnabled = v
                                        ShortcutCenter.shared.bump()
                                        Telemetry.shared.track(.settingChange(field: .panelHotkey, value: v ? "on" : "off"))
                                    }))
            }
            SettingsGroup(L("首页显示")) {
                homeRow(L("用最近常用的 App 补满空位"), "dock.rectangle", .homeApps, \.showApps)
                homeRow(L("刚复制的"), "doc.on.clipboard", .homeClip, \.showClip)
                homeRow(L("当前页面"), "globe", .homePage, \.showPage)
                homeRow(L("最近笔记与算过"), "clock.arrow.circlepath", .homeRecent, \.showRecent)
            }
            SettingsGroup(L("常驻快捷方式"), footer: L("固定的排在前面，空位用最近常用的 App 补满。最多 16 个，拖动调整顺序，点一行可以改名字和设快捷键。在面板上方的图标上点一下「固定」也行。"), accessory: { NewBadge(id: SettingsFocus.pinnedGroup) }) {
                if !model.pinned.isEmpty {
                    List {
                        ForEach(Array(model.pinned.enumerated()), id: \.element.id) { index, entry in
                            PinnedRow(entry: entry, last: index == model.pinned.count - 1, remove: { model.removePinned(entry.id) }, edit: { editPinned(entry) })
                                .frame(height: ActionsSettingsContent.rowHeight)
                                .listRowInsets(EdgeInsets())
                                .listRowSeparator(.hidden)
                                .listRowBackground(Color.clear)
                        }
                        .onMove { model.movePinned(from: $0, to: $1) }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .scrollDisabled(true)
                    .environment(\.defaultMinListRowHeight, ActionsSettingsContent.rowHeight)
                    .frame(height: CGFloat(model.pinned.count) * ActionsSettingsContent.rowHeight)
                    .padding(.horizontal, -ZSpace.s2)
                }
                if model.canAddPinned {
                    AddRow(symbol: "plus", title: L("添加常驻快捷方式"), subtitle: L("App、网址、快捷指令或 Zapthen 的功能"), action: addPinned)
                }
            }
            .id(SettingsFocus.pinnedGroup)
            FallbackSearchGroup(model: model)
            SearchSourcesGroup()
            SettingsGroup(L("书签来自")) {
                SettingsRow(L("Chrome、Edge、Firefox 等浏览器"), symbol: "globe", detail: L("装了就直接搜得到。")) {
                    Label(L("可用"), systemImage: "checkmark.circle.fill").font(.system(size: ZSize.meta)).foregroundStyle(Color.green)
                }
                SettingsRow("Safari", symbol: "safari", detail: permissions.status(.fullDisk) == .granted ? nil : L("需要「完全磁盘访问」才读得到 Safari 的书签；不开也不影响别的功能。")) {
                    if permissions.status(.fullDisk) == .granted {
                        Label(L("可用"), systemImage: "checkmark.circle.fill").font(.system(size: ZSize.meta)).foregroundStyle(Color.green)
                    } else {
                        Button(L("打开")) { permissions.open(.fullDisk) }
                    }
                }
            }
            if let tryPanel {
                HStack {
                    Spacer()
                    Button(L("打开面板试试")) { tryPanel("") }.controlSize(.large)
                    Spacer()
                }
            }
        }
        .task { permissions.refresh(items: [.fullDisk]) }
        .onReceive(NotificationCenter.default.publisher(for: .zapthenSyncDidApply)) { _ in
            rightPressOn = bar.rightPressEnabled
            panelHotkeyOn = bar.panelHotkeyEnabled
            home = bar.homeOptions
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            if bar.rightPressEnabled != rightPressOn { rightPressOn = bar.rightPressEnabled }   // 开始卡里勾了「按住右键」
        }
    }
}
