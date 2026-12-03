import SwiftUI
import ItemsCore
import AppKit
import Translation

/// 设置窗口里由 SettingsView 承担的几页（「选中文字」「随手面板」「小工具」另有各自的视图）
public enum SettingsSection: Hashable, Sendable { case general, ai, clipboard, notes, shelf }

/// 设置：通用 / AI 与翻译 / 剪贴板与笔记 三页；密钥只进钥匙串，界面上不回显。
public struct SettingsView: View {
    /// 开机自启由 App 层实现（SMAppService），设置页只负责显示和切换
    public struct LoginItemHook {
        public var isEnabled: () -> Bool
        public var set: (Bool) -> Bool
        public init(isEnabled: @escaping () -> Bool, set: @escaping (Bool) -> Bool) { self.isEnabled = isEnabled; self.set = set }
    }

    /// 自动更新由 App 层实现（Sparkle），设置页只负责显示和切换
    public struct UpdateHook {
        public var autoCheck: () -> Bool
        public var setAutoCheck: (Bool) -> Void
        public var lastCheck: () -> Date?
        public var checkNow: () -> Void
        public var version: String
        public init(autoCheck: @escaping () -> Bool, setAutoCheck: @escaping (Bool) -> Void,
                    lastCheck: @escaping () -> Date?, checkNow: @escaping () -> Void, version: String) {
            self.autoCheck = autoCheck; self.setAutoCheck = setAutoCheck; self.lastCheck = lastCheck
            self.checkNow = checkNow; self.version = version
        }
    }

    /// 「通用 → 更多 → 诊断」：弹出与漏弹记录、数据文件（App 层注入，原先在菜单栏里）
    public struct DiagnosticsHook {
        public var summary: () -> String
        public var revealData: () -> Void
        public init(summary: @escaping () -> String, revealData: @escaping () -> Void) { self.summary = summary; self.revealData = revealData }
    }

    /// 设置窗口根视图要用同一份「小条」设置（选中文字页、随手面板页都读它）
    var barSettings: BarSettings { bar }
    /// 各页「更多」是否默认展开（离屏出图用）
    var moreOpenFlag: Bool { moreOpen }

    /// 根视图在 make() 之后补进来的共享对象
    public struct Extras {
        public var permissions: PermissionsModel?
        public var ai: AIAccessModel?
        public var diagnostics: DiagnosticsHook?
        public var sync: SyncService?
        public var plugins: ToolPluginsModel?
        public init(permissions: PermissionsModel? = nil, ai: AIAccessModel? = nil, diagnostics: DiagnosticsHook? = nil, sync: SyncService? = nil, plugins: ToolPluginsModel? = nil) {
            self.permissions = permissions; self.ai = ai; self.diagnostics = diagnostics; self.sync = sync; self.plugins = plugins
        }
    }

    private let section: SettingsSection
    private var extras = Extras()
    @ObservedObject private var lang = LanguageStore.shared
    @StateObject private var family: FamilyCardModel
    @State private var apiKey = ""
    @State private var baseURL: String
    @State private var model: String
    @State private var hasKey: Bool
    /// 0.70.0：没填自己的模型时用 Zapthen 免费额度
    @State private var freeEnabled = FreeQuota.enabled
    @State private var excluded: [String]
    /// 2026-11-18：小条连着弹了很多次没人点、已停止自动弹出的 App（`BarQuiet`）
    @State private var quietApps: [String]
    @State private var showQuiet = false
    @State private var loginOn: Bool
    @State private var loginNote = ""
    @State private var autoCheck: Bool
    @State private var statsOn = Telemetry.shared.enabled
    @State private var translateEngine: TranslateEngine
    @StateObject private var pack: PackStatusMonitor
    @State private var savedModelNote = ""
    @State private var showOnboarding: Bool
    @State private var obRight = true
    @State private var obClip = true
    @State private var obLogin = true
    @State private var obCloud = false
    @State private var tipsOn: Bool
    @State private var showNotes = false
    @State private var showExcluded = false
    private let moreOpen: Bool
    /// 「随手面板」页里「别的 App 也在拦右键」的检测（测试 / 离屏渲染时注入，免得读真实事件监听）
    let rightTapConflicts: () -> [String]
    @State private var aiConfigOpen = false
    @State private var clearing: ItemKind?
    private let update: UpdateHook?
    private let defaults: UserDefaults
    private let bar: BarSettings
    private let login: LoginItemHook?
    private let clipboard: ClipboardSettingsModel?

    /// hasCredential：钥匙串里某个条目是否存在（测试 / 离屏渲染时注入，免得读真实钥匙串）
    public init(section: SettingsSection = .general, defaults: UserDefaults = .standard, login: LoginItemHook? = nil, update: UpdateHook? = nil,
                // view-guard-ok: 只在造设置窗口时读一次，不在 body 里重复
                hasCredential: (String) -> Bool = { Credentials.get($0) != nil },
                packReady: Bool? = nil,
                packStatus: @escaping () async -> Bool = SettingsView.systemPackInstalled,
                clipboard: ClipboardSettingsModel? = nil,
                rightTapConflicts: @escaping () -> [String] = RightTapConflict.liveNames,
                onboarding: Bool? = nil, advancedOpen: Bool = false,
                family: FamilyCardModel? = nil) {
        _family = StateObject(wrappedValue: family ?? FamilyCardModel.live())
        self.clipboard = clipboard
        self.rightTapConflicts = rightTapConflicts
        _pack = StateObject(wrappedValue: PackStatusMonitor(initial: packReady, check: packStatus))
        self.section = section
        self.defaults = defaults
        self.login = login
        self.update = update
        _autoCheck = State(initialValue: update?.autoCheck() ?? true)
        _translateEngine = State(initialValue: TranslateEngine.current(defaults))
        let bar = BarSettings(defaults: defaults)
        self.bar = bar
        _excluded = State(initialValue: bar.excluded)
        _quietApps = State(initialValue: BarQuiet(defaults: defaults).apps)
        _loginOn = State(initialValue: login?.isEnabled() ?? false)
        _baseURL = State(initialValue: defaults.string(forKey: "llmBaseURL") ?? LLMClient.defaultBaseURL)
        _model = State(initialValue: defaults.string(forKey: "llmModel") ?? LLMClient.defaultModel)
        _hasKey = State(initialValue: hasCredential(Credentials.llmAccount))
        _showOnboarding = State(initialValue: onboarding ?? OnboardingState.shouldShow(defaults))
        _tipsOn = State(initialValue: WhatsNewState(defaults: defaults, current: "").tipsEnabled)
        self.moreOpen = advancedOpen
    }

    /// 根视图把共享对象补进来（SettingsView 是值类型，在装进视图树之前复制一份带上）
    func with(_ extras: Extras) -> SettingsView { var c = self; c.extras = extras; return c }

    /// 卡 19：别的 Mac 的设置合并进来之后，把页面上缓存的值重读一遍（正在编辑、没保存的模型地址不动）
    private func reloadFromDefaults() {
        excluded = bar.excluded
        quietApps = BarQuiet(defaults: defaults).apps
        translateEngine = TranslateEngine.current(defaults)
        if !modelDirty {
            baseURL = defaults.string(forKey: "llmBaseURL") ?? LLMClient.defaultBaseURL
            model = defaults.string(forKey: "llmModel") ?? LLMClient.defaultModel
        }
    }

    /// 系统翻译的英语 ↔ 简体中文语言包是否都已下载
    public static func systemPackInstalled() async -> Bool {
        let en = Locale.Language(identifier: "en"), zh = Locale.Language(identifier: "zh-Hans")
        return await SystemTranslationChannel.packInstalled([(en, zh), (zh, en)])
    }

    public var body: some View {
        Group {
            switch section {
            case .general:
                generalPage
                    .sheet(isPresented: $showNotes) { ReleaseNotesSheet(done: { showNotes = false }) }
                    .onReceive(SettingsNavigator.shared.$focusRow.compactMap { $0 }) { key in if key == SettingsFocus.releaseNotes { showNotes = true } }
            case .ai: aiPage
            case .clipboard: if let clipboard { ClipboardPage(part: .clipboard, model: clipboard, bar: bar, ai: extras.ai, permissions: extras.permissions, moreOpen: moreOpen) }
            case .notes: if let clipboard { ClipboardPage(part: .notes, model: clipboard, bar: bar, ai: extras.ai, permissions: extras.permissions, sync: extras.sync, moreOpen: moreOpen) }
            case .shelf: if let clipboard { ClipboardPage(part: .shelf, model: clipboard, bar: bar, ai: extras.ai, permissions: extras.permissions, moreOpen: moreOpen) }
            }
        }
        .onAppear { pack.start() }
        .onDisappear { pack.stop() }
        .onReceive(NotificationCenter.default.publisher(for: .zapthenSyncDidApply)) { _ in reloadFromDefaults() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await pack.refresh() }        // 从系统设置 / 下载窗口回来，马上重查
        }
    }

    private func toggle(_ b: Binding<Bool>) -> some View {
        Toggle("", isOn: b).labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
    }

    // MARK: 通用

    private var languageBinding: Binding<String> {
        Binding(get: { Localizer.preference }, set: {
            Localizer.setPreference($0)
            Telemetry.shared.track(.settingChange(field: .language, value: $0 == Localizer.followSystem ? "system" : $0))
        })
    }

    /// 官网与隐私页：按界面语言指向同语言的页面（2026-11-23 官网 8 种语言）。
    /// 简中在根路径；首页和支持页 8 种语言都有；隐私、条款、更新记录只有中英，其余语言指向英文版。
    static func sitePage(_ path: String, language: String = Localizer.effectiveLanguage) -> URL {
        let everyLanguage = path == "/" || path == "/support"
        let prefix: String
        switch language {
        case "zh-Hans": prefix = ""
        case "zh-Hant", "ja", "ko", "de", "fr", "es": prefix = everyLanguage ? "/" + language.lowercased() : "/en"
        default: prefix = "/en"
        }
        return URL(string: "https://zapthen.com" + prefix + path)!
    }

    /// 首启卡「开始」：把勾上的三项写进去，卡片收起
    /// 0.29.0：「按住右键」「记下复制过的内容」勾上就立即生效（粘贴列表那一步要用），不等「完成」
    private func applyRightPress(_ on: Bool) {
        guard bar.rightPressEnabled != on else { return }
        bar.rightPressEnabled = on
        if on { bar.rightPressAutoPaused = false }
        Telemetry.shared.track(.settingChange(field: .rightPress, value: on ? "on" : "off"))
    }

    private func applyClipHistory(_ on: Bool) {
        guard bar.clipHistoryEnabled != on else { return }
        if let clipboard { clipboard.setHistory(on) } else { bar.clipHistoryEnabled = on }
    }

    private func startOnboarding() {
        if obRight { applyRightPress(true) }
        if obClip { applyClipHistory(true) }
        if obLogin, let login {
            _ = login.set(true)
            loginOn = login.isEnabled()
            Telemetry.shared.track(.settingChange(field: .login, value: loginOn ? "on" : "off"))
        }
        if obCloud, let icloud = extras.sync?.iCloudLocation { extras.sync?.use(location: icloud.path, trigger: .onboarding) }
        OnboardingState.finish(defaults)
        showOnboarding = false
        Telemetry.shared.track(.onboarding(result: .started))
    }

    private func dismissOnboarding() {
        OnboardingState.finish(defaults)
        showOnboarding = false
        Telemetry.shared.track(.onboarding(result: .dismissed))
    }

    @ViewBuilder private var generalPage: some View {
        SettingsScroll(title: L("通用"), subtitle: L("让 Zapthen 在这台 Mac 上顺利运行。")) {
            if showOnboarding {
                OnboardingCard(accessibility: extras.permissions?.status(.accessibility) ?? .unknown,
                               right: $obRight, clip: $obClip, login: login == nil ? nil : $obLogin,
                               restore: extras.sync?.existingBackup.map { b in (b.notes, b.snippets, { extras.sync?.use(location: b.location.path, trigger: .restore); showOnboarding = false; OnboardingState.finish(defaults) }) },
                               cloud: extras.sync?.iCloudLocation == nil || extras.sync?.enabled == true ? nil : $obCloud,
                               plugins: extras.plugins, progress: OnboardingProgress(defaults: defaults),
                               start: startOnboarding, dismiss: dismissOnboarding)
                    .onAppear { if obRight { applyRightPress(true) }; if obClip { applyClipHistory(true) } }
                    .onChange(of: obRight) { _, v in applyRightPress(v) }
                    .onChange(of: obClip) { _, v in applyClipHistory(v) }
            }
            // 家族导流标准卡：登记表里 Zapthen 的位置为 top 时放第一屏（开始卡之下、第一个设置组之上）
            if family.pick?.position != "bottom" { FamilyCard(model: family) }
            SettingsGroup(L("启动与更新")) {
                if let login {
                    SettingsRow(L("开机自动启动"), symbol: "power",
                                detail: loginNote.isEmpty ? nil : loginNote) {
                        toggle($loginOn)
                            .onChange(of: loginOn) { _, v in
                                let ok = login.set(v)
                                Telemetry.shared.track(.settingChange(field: .login, value: v ? "on" : "off"))
                                loginNote = ok ? "" : L("系统没有接受，请在系统设置 → 通用 → 登录项里手动设置")
                                loginOn = login.isEnabled()
                            }
                    }
                }
                if let update {
                    SettingsRow(L("自动检查更新"), symbol: "arrow.triangle.2.circlepath",
                                detail: update.lastCheck().map { L("当前版本 %@　上次检查 %@", update.version, Self.fmt($0)) } ?? L("当前版本 %@　还没检查过", update.version)) {
                        HStack(spacing: ZSpace.s3) {
                            Button(L("检查更新…")) { update.checkNow() }
                            toggle($autoCheck)
                                .onChange(of: autoCheck) { _, v in update.setAutoCheck(v); Telemetry.shared.track(.settingChange(field: .autoUpdate, value: v ? "on" : "off")) }
                        }
                    }
                }
                ShortcutRecorderRow(id: ShortcutID.openSettings, title: L("打开设置快捷键"), detail: L("在任何 App 里按下，直接打开这个设置窗口。"))
                SettingsRow(L("提示我新功能"), symbol: "sparkles", detail: L("面板里的「这次更新」和用到时的一句提示。"), newID: SettingsFocus.whatsNewTips) {
                    toggle($tipsOn)
                        .onChange(of: tipsOn) { _, v in
                            WhatsNewState(defaults: defaults, current: update?.version ?? "").tipsEnabled = v
                            Telemetry.shared.track(.settingChange(field: .whatsNewTips, value: v ? "on" : "off"))
                        }
                }
                .settingsFocus(SettingsFocus.whatsNewTips)
                if BuildConfig.telemetryConfigured {
                    SettingsRow(L("匿名使用统计"), symbol: "chart.bar", detail: L("只统计功能有没有用到、成不成功。")) {
                        toggle($statsOn)
                            .onChange(of: statsOn) { _, v in
                                if !v { Telemetry.shared.flush() }       // 关之前已攒下的先发掉；关了之后一条都不再发
                                Telemetry.shared.enabled = v
                            }
                    }
                } else {
                    SettingsRow(L("匿名使用统计"), symbol: "chart.bar", detail: L("这个版本没有配置统计地址，不会发送任何统计。")) { EmptyView() }
                }
            }
            SettingsGroup {
                SettingsRow(L("界面语言"), symbol: "globe", detail: L("切换后立即生效，不用重启。")) {
                    Picker("", selection: languageBinding) {
                        Text(L("跟随系统")).tag(Localizer.followSystem)
                        Divider()
                        ForEach(Localizer.nativeNames, id: \.code) { Text($0.name).tag($0.code) }
                    }
                    .pickerStyle(.menu).labelsHidden().fixedSize()
                    .id(lang.revision)
                }
            }
            SettingsGroup {
                SettingsRow(L("这些 App 里不出现 Zapthen"), symbol: "eye.slash", detail: L("%lld 个 App", excluded.count)) {
                    Button(showExcluded ? L("收起") : L("调整")) { withAnimation(.easeOut(duration: 0.15)) { showExcluded.toggle() } }
                }
            }
            if showExcluded {
                AppListGroup(title: nil, footer: L("这些 App 里不弹小条，按住右键和缩写展开也不起作用。"),
                             apps: $excluded, emptyText: L("还没有 App：在所有 App 里选中文字都会弹出小条")) { bar.excluded = $0 }
            }
            if !quietApps.isEmpty || showQuiet {
                SettingsGroup {
                    SettingsRow(L("这些 App 里小条不自动弹出"), symbol: "speaker.zzz", detail: L("弹了很多次都没用上的，已经替你停了 · %lld 个", quietApps.count)) {
                        Button(showQuiet ? L("收起") : L("调整")) { withAnimation(.easeOut(duration: 0.15)) { showQuiet.toggle() } }
                    }
                }
                if showQuiet {
                    AppListGroup(title: nil, footer: L("只停选中后自动弹出的小条；快捷键、长按右键和面板照常。删掉一个就恢复自动弹出。"),
                                 apps: $quietApps, emptyText: L("没有了：所有 App 里都会自动弹出小条")) { new in
                        let q = BarQuiet(defaults: defaults)
                        for app in q.apps where !new.contains(app) { q.restore(app); Telemetry.shared.track(.barQuiet(change: .restore)) }
                        q.apps = new
                    }
                }
            }
            SettingsGroup(L("关于")) {
                LinkRow(symbol: "safari", title: L("官网"), value: "zapthen.com", url: Self.sitePage("/"))
                LinkRow(symbol: "hand.raised", title: L("隐私政策"), value: "zapthen.com/privacy", url: Self.sitePage("/privacy"))
                SettingsRow(L("网络小工具的数据来源"), symbol: "network", detail: L("都是公开服务，悬停问号看名单。"), help: L("出口 IP：Cloudflare、ipify；网络归属：RIPEstat、IANA 与各地区注册局的 RDAP；域名注册信息：注册局的 RDAP，没有 RDAP 的后缀用 WHOIS；公共 DNS：阿里、腾讯 DNSPod、Cloudflare、Google。查询只在你按回车后发出。")) { EmptyView() }
                LinkRow(symbol: "envelope", title: L("联系与反馈"), value: AppIdentity.contactEmail, url: URL(string: "mailto:" + AppIdentity.contactEmail)!)
                SettingsRow(L("更新内容"), symbol: "text.append", detail: L("每个版本新增了什么，随时翻看。"), newID: SettingsFocus.releaseNotes) {
                    Button(L("查看")) { showNotes = true }
                }
                .settingsFocus(SettingsFocus.releaseNotes)
            }
            if family.pick?.position == "bottom" { FamilyCard(model: family) }
            MoreSection(open: moreOpen, focusKeys: SettingsFocus.moreKeys(.general)) {
                SettingsGroup(L("诊断")) {
                    if let d = extras.diagnostics {
                        SettingsRow(L("弹出与漏弹记录"), symbol: "waveform.path.ecg", detail: d.summary())
                        SettingsRow(L("在访达中显示数据文件"), symbol: "folder") { Button(L("显示")) { d.revealData() } }
                    }
                    if let ai = extras.ai {
                        SettingsRow(L("选中后的动作"), symbol: "cursorarrow.rays", detail: L("每次选中后用过的动作，只存在这台 Mac 上。")) {
                            HStack(spacing: ZSpace.s3) {
                                Text(L("%lld 条", ai.count(.selection))).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                                Button(L("全部清空…")) { clearing = .selection }.disabled(ai.count(.selection) == 0)
                            }
                        }
                    }
                    SettingsRow(L("重新看一遍开始卡"), symbol: "sparkles.rectangle.stack") {
                        Button(L("重新看")) { OnboardingState.reset(defaults); showOnboarding = true }
                    }
                    .settingsFocus(SettingsFocus.onboarding)
                }
                .confirmationDialog(L("清空全部「%@」？删除后不能恢复。", L("选中后的动作")),
                                    isPresented: Binding(get: { clearing != nil }, set: { if !$0 { clearing = nil } }), titleVisibility: .visible) {
                    Button(L("清空"), role: .destructive) { if let k = clearing { extras.ai?.clear(k) }; clearing = nil }
                    Button(L("取消"), role: .cancel) { clearing = nil }
                }
            }
        }
    }

    // MARK: AI 与翻译（翻译、自己的模型、让 AI 读取）


    @ViewBuilder private var aiPage: some View {
        let status = TranslateEngine.status(engine: translateEngine, hasModelKey: hasKey, packReady: pack.ready, model: model)
        SettingsScroll(title: L("AI 与翻译"), subtitle: L("「问一下」和翻译用什么、让哪些 AI 读到你记下的东西")) {
            StatusBanner(text: status.text, ok: status.ok)
            SettingsGroup(L("翻译"), footer: L("自动：填了自己的模型就用它，没填就用系统翻译。系统翻译在本机完成，不联网、不要密钥，选中的文字不出本机。")) {
                SettingsRow(L("翻译用"), symbol: "character.bubble") {
                    Picker("", selection: $translateEngine) {
                        ForEach(TranslateEngine.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.menu).labelsHidden().fixedSize()
                    .id(lang.revision)          // 弹出菜单按钮会缓存已选项的旧文案，语言一变整个重建
                    .onChange(of: translateEngine) { _, v in
                        // view-guard-ok: 用户在选择器里改了引擎（事件回调）
                        defaults.set(v.rawValue, forKey: TranslateEngine.defaultsKey)
                        Telemetry.shared.track(.settingChange(field: .translateEngine, value: v.rawValue))
                    }
                }
                if pack.ready != true {
                    SettingsRow(L("系统翻译要先下载一次语言包（英语和简体中文）"), symbol: "arrow.down.circle") {
                        Button(L("下载语言包…")) { NotificationCenter.default.post(name: .nextStepOpenTranslationPack, object: nil) }
                    }
                }
            }
            SettingsGroup(L("问一下、改写和翻译用的模型（可选）"),
                          footer: L("OpenAI 兼容的 Chat Completions 接口，用于「问一下」「改写」、AI 指令和追问，也可以用来翻译。不填时用 Mac 自带的 Apple 模型（免费、不出这台 Mac），翻译用系统翻译。密钥只存进钥匙串。")) {
                SettingsRow(L("现在用的"), symbol: "cpu", detail: currentModelDetail) { EmptyView() }
                FieldRow(label: L("接口地址"), text: $baseURL, prompt: "https://api.example.com/v1", mono: true)
                    .onChange(of: baseURL) { _, _ in savedModelNote = "" }
                FieldRow(label: L("模型名"), text: $model, prompt: "model-name", mono: true)
                    .onChange(of: model) { _, _ in savedModelNote = "" }
                FieldRow(label: "API Key", text: $apiKey, prompt: hasKey ? L("已保存，留空则不改") : L("还没填"), secure: true)
                    .onChange(of: apiKey) { _, _ in savedModelNote = "" }
                SaveRow(note: savedModelNote, enabled: modelDirty, action: saveModel)
            }
            .settingsFocus(SettingsFocus.modelGroup)
            if let ai = extras.ai { AIAccessGroups(model: ai, configOpen: $aiConfigOpen) }
        }
    }

    /// 0.69.0：现在「问一下 / 改写」实际用哪个模型，一句话说清
    private var currentModelDetail: String {
        if hasKey { return L("你自己的模型：%@", model) }
        let local = LocalModelStatus.current
        if local == .available { return L("Mac 自带的 Apple 模型（没填自己的模型时自动用它）") }
        if freeEnabled {
            return FreeQuota.remainingToday.map { L("Zapthen 免费额度，今天还剩 %lld 次", Int64($0)) } ?? L("Zapthen 免费额度，每天 %lld 次", Int64(FreeQuota.dailyLimit))
        }
        switch local {
        case .available: return L("Mac 自带的 Apple 模型（没填自己的模型时自动用它）")
        case .notEnabled: return L("没有可用的模型：打开 系统设置 → Apple 智能与 Siri，或在下面填自己的模型")
        case .notReady: return L("Mac 自带的模型还在下载，好了会自动用上")
        case .notEligible: return L("这台 Mac 不支持自带模型，在下面填一个自己的模型")
        }
    }

    private var modelDirty: Bool {
        baseURL.trimmingCharacters(in: .whitespacesAndNewlines) != (defaults.string(forKey: "llmBaseURL") ?? LLMClient.defaultBaseURL)
            || model.trimmingCharacters(in: .whitespacesAndNewlines) != (defaults.string(forKey: "llmModel") ?? LLMClient.defaultModel)
            || !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func fmt(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: Localizer.effectiveLanguage); f.setLocalizedDateFormatFromTemplate("MMMdHHmm")
        return f.string(from: d)
    }

    private func saveModel() {
        // view-guard-ok: 保存按钮的动作
        defaults.set(baseURL.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "llmBaseURL")
        // view-guard-ok: 保存按钮的动作
        defaults.set(model.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "llmModel")
        var ok = true
        let k = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !k.isEmpty { ok = Credentials.set(k, account: Credentials.llmAccount); if ok { hasKey = true; apiKey = ""; ActionAvailability.invalidate() } }
        savedModelNote = ok ? L("已保存") : L("写入钥匙串失败")
    }
}

/// 一组 App 的增删（存的是 bundle id，界面不露出）：可从正在运行的 App 里挑，也可在「应用程序」文件夹里选一个 App。每个 App 一行，带图标。
/// 0.36.0：原来的「或填 App 标识，回车添加」手填框去掉了（App 标识是开发者用语），换成「从应用程序里选…」。
struct AppListGroup: View {
    var title: String? = nil
    let footer: String
    @Binding var apps: [String]
    let emptyText: String
    let onChange: ([String]) -> Void
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        SettingsGroup(title, footer: footer) {
            if apps.isEmpty {
                Text(emptyText).font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text2)
                    .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s3).frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(apps, id: \.self) { id in
                HStack(spacing: ZSpace.s3) {
                    AppIconView(bundleID: id)
                    // 只显示可读的名字，不再露出 Bundle ID；没装的显示常见名字 +「未安装」
                    if AppNames.isInstalled(id) {
                        Text(AppNames.display(id) ?? id).font(.system(size: ZSize.body))
                    } else {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(AppNames.knownName(id) ?? id).font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text2)
                            Text(L("未安装")).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3)
                        }
                    }
                    Spacer(minLength: 8)
                    Button { apps.removeAll { $0 == id }; onChange(apps) } label: {
                        Image(systemName: "minus.circle.fill").font(.system(size: ZSize.row)).foregroundStyle(ZapthenStyle.text3)
                    }
                    .buttonStyle(.borderless)
                    .help(L("移除"))
                }
                .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s2)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: ZSpace.s3) {
                Menu(L("从正在运行的 App 里选…")) {
                    ForEach(running(), id: \.id) { app in
                        Button(app.name) { add(app.id) }
                    }
                }
                .fixedSize()
                Spacer(minLength: 8)
                Button(L("从应用程序里选…")) { chooseFromApplications() }
            }
            .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s2)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func running() -> [(id: String, name: String)] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil && !apps.contains($0.bundleIdentifier!) }
            .map { (id: $0.bundleIdentifier!, name: $0.localizedName ?? $0.bundleIdentifier!) }
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    /// 在「应用程序」文件夹里选一个 App（没在运行、也能加进名单）；读它的标识存起来，界面上只显示 App 的名字
    private func chooseFromApplications() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        add(id)
    }

    private func add(_ id: String) {
        let t = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !apps.contains(t) else { return }
        apps.append(t)
        onChange(apps)
    }
}

/// App 图标；装了就用它自己的，没装（只剩一个 bundle id）用通用图标
struct AppIconView: View {
    let bundleID: String
    var body: some View {
        if let icon = AppNames.icon(bundleID) {
            Image(nsImage: icon).resizable().frame(width: 28, height: 28)
        } else {
            RowIcon(id: "", size: 28, name: bundleID.split(separator: ".").last.map(String.init) ?? bundleID).opacity(0.45)
        }
    }
}
