import AppKit
import NextStepKit
import ItemsCore

/// 一次选中从进来到做完：分类 → 排序 → 入库 → 弹面板 → 记下选择 → 执行动作
@MainActor
final class AppController {
    let store: Store
    let panel = PanelController()
    private let bar = BarController()
    /// ranking：入库的完整排序；barOrder：小条上实际的先后（可能把「复制」换进最后一格），点的下标按它走、记录的名次仍按 ranking
    private var barContext: (request: SelectRequest, ranking: [ActionID], barOrder: [ActionID], id: Int64, config: ActionConfig)?
    /// 「动作」页的设置（顺序 / 显隐 / 自定义动作）。每次选中时现读，设置页改了立刻生效
    private let actionStore: ActionConfigStore
    private var currentConfig = ActionConfig.default
    /// 小条因为点了动作、点了「…」、被新的弹出替换而消失时回调，状态机据此复位
    var onBarGone: (() -> Void)?
    private var currentRecordID: Int64?
    private var currentRequest: SelectRequest?
    var onStatsChanged: (() -> Void)?
    /// 「复制这段字」小条是 App 层自己弹的：告诉选中检测的状态机，好让它在点别处 / 滚动 / 按键时一起收掉
    var onExternalBarShown: (() -> Void)?
    /// 剪贴板历史没开时，列表里点「记下复制过的文字」：由 AppDelegate 打开设置并启动记录器
    var onEnableClipHistory: (() -> Void)?
    let snippets: SnippetService
    /// 卡 15：「剪贴板与笔记」窗口（第一次打开时才建）
    private var libraryWindow: LibraryWindowController?
    private var toolsWindow: ToolsWindowController?
    let clipPasteboard: ClipPasteboard = NSPasteboardAdapter(.general)
    /// 0.33.0：文件架（临时 + 常用）：第一次用到时才建，建的时候按目录对账一次
    lazy var shelf = ShelfCoordinator(host: self)
    /// 卡 11：摘录 / 合并稿 / 标题链接写进剪贴板，并在前台切到别的 App 时按目标改格式（只改「还是我们写的那条」）
    private lazy var formatter = ClipFormatter(pasteboard: clipPasteboard, format: { BarSettings().excerptFormat },
                                               ownBundleID: Bundle.main.bundleIdentifier)
    /// 卡 11：同一出处连续摘录（10 分钟内）攒成一篇
    private var excerptChain = ExcerptChain()
    /// 卡 09：刚才看的那页（内存里最近 1 条，10 分钟有效，退出即清，不落盘）
    private var recentPages = RecentPageTracker()
    /// 卡 09：剪贴板最近一次变化的时间（入口面板的「刚复制」2 分钟新鲜度）
    private var clipClock = ClipboardClock()
    private var entryContext: (model: EntryModel, anchor: NSPoint, frontApp: String?, page: EntryPage?, clipText: String?, selectionText: String?, images: [String], files: [String])?
    /// 卡 13：当前随手面板是长按还是快捷键叫出来的（遥测 via）
    private var entryVia: TelemetryEvent.EntryVia = .right
    /// 卡 12：本机 App 索引（启动后异步建，面板打开时超过 10 分钟就后台刷新）
    let appIndex = AppIndex()
    private var appIndexWatcher: AppIndexWatcher?
    /// 没配模型时「去设置」：打开设置窗口并切到对应页
    var onOpenSettings: ((SettingsRootView.Page, String?) -> Void)?
    /// 0.30.0：固定在常驻快捷方式里的 Zapthen 功能：执行注册表里同一条命令（AppDelegate 接）
    /// 自检用：false 时面板不夹回屏幕内
    var clampsToScreen: Bool {
        get { panel.clampsToScreen }
        set { panel.clampsToScreen = newValue; bar.clampsToScreen = newValue }
    }

    init(store: Store, actionStore: ActionConfigStore = ActionConfigStore()) {
        self.store = store
        self.snippets = SnippetService(store: store)
        self.actionStore = actionStore
        panel.onCloseLogged = { [weak self] in
            Log.info("panel", "面板关闭 reason=\($0)")
            self?.panel.model?.home?.closeSearch()      // 0.44.0：取消还在跑的搜索查询、这一轮零结果的来源类别记一次
        }
    }

    private var flomoDry: Bool { UserDefaults.standard.bool(forKey: "flomoDry") }
    private var llmModel: String { UserDefaults.standard.string(forKey: "llmModel") ?? LLMClient.defaultModel }
    private var llmBaseURL: String { UserDefaults.standard.string(forKey: "llmBaseURL") ?? LLMClient.defaultBaseURL }

    /// 入口：URL scheme / 快捷键都走这里。dry=1 只入库，不弹面板。
    func handle(_ request: SelectRequest, mouse: NSPoint = NSEvent.mouseLocation) {
        hideBar()
        let config = actionStore.load().gatingTransforms(loaded: ToolPluginStore().enabled)
        guard let (id, ranking) = record(request, config: config, trackUnready: !request.dry) else { return }
        barFlow = false
        guard !request.dry else { return }
        panel.show(model: makeModel(request, ranking: ranking, id: id, config: config), near: mouse)
    }

    /// 分类 → 排序 → 入库。dry 探针也入库；返回 nil 表示入库失败。
    private func record(_ request: SelectRequest, config: ActionConfig, trackUnready: Bool = true) -> (Int64, [ActionID])? {
        let profile = ContentClassifier.classify(request.text)
        let history = (try? store.history(app: request.app, primary: profile.primary)) ?? .empty
        let ranked = usable(Ranker.rank(profile: profile, app: request.app, history: history, config: config, editable: request.editable,
                                        selection: request.text, hasSourceURL: hasSourceURL(request),
                                        fromImage: request.source.hasSuffix("-image")).map(\.action), track: trackUnready)
        let ranking = DevToolDetector.inject(into: ranked, text: request.text, enabled: ToolPluginStore().enabled)       // 卡 17：认出 JSON / 时间戳等，处理动作排前面
        let id = try? store.insert(request: request, profile: profile, ranking: ranking)
        onStatsChanged?()
        guard let id else { return nil }
        return (id, ranking)
    }

    /// 卡 18：没装 / 没配好的内置动作不进小条与「…」（设置页「选中之后」里标「未就绪」）。
    /// 0.59：这是「状态」不是「每次弹出的一次事件」——按本机日期 × 动作只报一条，dry 探针不计。
    /// 否则一台机器一天弹几百次小条就刷出几百条 flomo，2052 条里根本看不出有几台设备受影响。
    private func usable(_ ids: [ActionID], track: Bool = false) -> [ActionID] {
        let ready = ActionAvailability.live.filter(ids)
        // 2026-11-18：每个没就绪的都报（按天去重），原来只报第一个，flomo 排在前面时「问一下」没填模型永远报不上来
        if track, ready.count != ids.count {
            for id in ids where !ready.contains(id) { reportUnreadyOncePerDay(id.rawValue) }
        }
        return ready
    }

    private func reportUnreadyOncePerDay(_ action: String) {
        let d = UserDefaults.standard
        let day = Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970)
        if d.integer(forKey: "telemetryUnreadyDay") != day {
            d.set(day, forKey: "telemetryUnreadyDay")
            d.set([String](), forKey: "telemetryUnreadyActions")
        }
        var seen = d.stringArray(forKey: "telemetryUnreadyActions") ?? []
        guard !seen.contains(action) else { return }
        seen.append(action)
        d.set(seen, forKey: "telemetryUnreadyActions")
        Telemetry.shared.track(.actionUnready(action: action))
    }

    /// 来源有没有网址：已经读到页面地址，或者来源是浏览器（点动作时还会再去读一次标题和地址）。决定「摘录」排在「复制」前还是后。
    private func hasSourceURL(_ request: SelectRequest) -> Bool {
        Provenance.cleanURL(request.url) != nil || BrowserCatalog.isBrowser(request.app)
    }

    /// 出处里的标题和网址：点动作那一刻在后台线程现读前台窗口，不拖慢小条弹出
    private func pageInfo(for request: SelectRequest) async -> (title: String?, url: String?) {
        let app = request.app
        // 0.32.0：面板里自己打的字、来源 App 不明的，不读当时前台的窗口（读到的只会是碰巧在前台的任意页面，比如浏览器的新标签页）
        guard Provenance.readsPage(source: request.source, app: app) else {
            Log.info("provenance", "出处 app=\(app ?? "?") 来源=\(request.source) 不读前台窗口")
            return (nil, request.url)
        }
        let started = Date()
        let info: (title: String?, url: String?, source: String) = await withCheckedContinuation { c in
            DispatchQueue.global(qos: .userInitiated).async { c.resume(returning: SelectionReader.pageInfo(bundleID: app)) }
        }
        let url = request.url ?? info.url
        // 只记有无与来源，不记标题和网址本身
        Log.info("provenance", "出处 app=\(app ?? "?") 标题=\(info.title == nil ? "无" : "有") 链接=\(url == nil ? "无" : "有") 来源=\(request.url != nil ? "选中时" : info.source) 耗时=\(Int(Date().timeIntervalSince(started) * 1000))ms")
        return (info.title, url)
    }

    private func makeModel(_ request: SelectRequest, ranking: [ActionID], id: Int64, config: ActionConfig) -> PanelModel {
        currentRecordID = id
        currentRequest = request
        currentConfig = config
        let model = PanelModel(selection: request.text, sourceApp: request.app, ranking: request.text.isEmpty ? ranking : PanelModel.withToolsRow(ranking, enabled: ToolPluginStore().enabled), selectionURL: request.url,
                               catalog: ActionCatalog(config: config), smartRanking: config.smartRanking)
        model.onChoose = { [weak self, weak model] index in
            guard let self, let model else { return }
            self.choose(index: index, in: model)
        }
        return model
    }

    func closePanel() { panel.close(reason: "url-close"); hideBar() }

    // MARK: 选中小条

    /// 小条是否能弹：对话进行中不打断（没追问过的翻译不算对话，新的小条直接顶掉它）
    var barAllowed: Bool {
        if panel.isVisible, case .ask? = panel.model?.mode, panel.model?.ask?.staysOpen == true { return false }
        return true
    }

    /// 显示小条。返回 false 表示这次没弹（对话进行中 / 入库失败）。
    @discardableResult
    func showBar(_ request: SelectRequest, down: CGPoint, up: CGPoint, since: Date? = nil) -> Bool {
        let config = actionStore.load().gatingTransforms(loaded: ToolPluginStore().enabled)
        guard barAllowed else { return false }
        // 2026-11-18：这个 App 里小条连着弹了很多次都没人点 → 不再自动弹（只管选中后自动弹出这一路，快捷键 / 长按右键 / 面板照常）
        if request.source == "bar", let app = request.app {
            let quiet = BarQuiet()
            if quiet.isQuiet(app) { return false }
            if quiet.noteShown(app: app) { announceQuiet(app); return false }
        }
        guard let (id, ranking) = record(request, config: config) else { return false }
        panel.close(reason: "bar-shown")
        let (order, barCount) = Ranker.withRewriteSlot(Ranker.barOrder(ranking, count: config.barCount, smartRanking: config.smartRanking, excerptVisible: hasSourceURL(request)),
                                                       count: config.barCount)
        let model = BarModel(ranking: order, count: barCount, catalog: ActionCatalog(config: config))
        var barActions = order
        // 可编辑框里：「粘贴」旁边加「粘贴历史」，打开同一张列表，选中项替换选区
        if request.editable, let i = model.items.firstIndex(where: { $0.action == .paste }) {
            model.items.insert(BarItem(action: .pasteHistory, label: L("粘贴历史"), symbol: ActionID.pasteHistory.symbol), at: i + 1)
            barActions.insert(.pasteHistory, at: i + 1)
        }
        barContext = (request, ranking, barActions, id, config)
        model.onChoose = { [weak self] index in self?.barChose(index) }
        model.onMore = { [weak self] in self?.barMore() }
        bar.show(model: model, down: down, up: up)
        // 小条上有「翻译」就先叫醒系统翻译服务：它闲久了会退出，刚醒那一下会把装好的语言包报成没装（11-18 首次选中必失败）
        if barActions.contains(.translate) && TranslateEngine.current() != .model { SystemTranslationChannel.warmUp() }
        // 0.29.0：开始卡「帮我演示」弹出的小条（source == demo）不算做成一次，也不进统计
        if request.source != "demo" {
            Telemetry.shared.markActive(via: .use)
            Telemetry.shared.track(.barShown(kind: ContentClassifier.classify(request.text).primary,
                                             latencyMs: since.map { Int(Date().timeIntervalSince($0) * 1000) } ?? 0, actionCount: order.count))
            OnboardingProgress().mark(.bar)
            Telemetry.shared.markFirstBar()
        }
        return true
    }

    /// 停弹的那一次：不出小条，出一条带「继续弹出」的提示（8 秒），之后在这个 App 里就安静了
    private func announceQuiet(_ app: String) {
        Telemetry.shared.track(.barQuiet(change: .auto))
        Log.info("bar", "小条在 \(app) 连续 \(BarQuiet.threshold) 次没用上，停止自动弹出")
        let name = AppNames.display(app) ?? app
        barFlow = true
        barAnchor = NSEvent.mouseLocation
        notice(L("小条在「%@」里弹了 %lld 次都没用上，这里以后不自动弹了。要用时按快捷键或长按右键", name, BarQuiet.threshold), closeAfter: 8,
               action: NoticeAction(label: L("继续弹出")) { [weak self] in
                   BarQuiet().restore(app)
                   Telemetry.shared.track(.barQuiet(change: .undo))
                   self?.panel.close(reason: "quiet-undo")
               })
    }

    func hideBar() {
        guard bar.isVisible else { return }
        bar.hide()
        barContext = nil
    }

    var isBarVisible: Bool { bar.isVisible }
    func barDistance(from p: CGPoint) -> Double { bar.distance(from: p) }

    /// 点小条上的某个动作：记下选择，面板只在需要时出现（对话），其余直接执行、用提示条回馈
    func barChose(_ index: Int) {
        guard let ctx = barContext, ctx.barOrder.indices.contains(index) else { return }
        let anchor = bar.contentOrigin
        let action = ctx.barOrder[index]
        bar.hide()
        barContext = nil
        onBarGone?()
        if action == .pasteHistory {
            try? store.markChosen(id: ctx.id, action: action, rank: index + 1)
            showClipList(via: .bar, near: anchor, targetApp: ctx.request.app)
            return
        }
        let model = makeModel(ctx.request, ranking: ctx.ranking, id: ctx.id, config: ctx.config)
        let rank = (ctx.ranking.firstIndex(of: action) ?? index) + 1
        try? store.markChosen(id: ctx.id, action: action, rank: rank)
        trackChosen(action, from: .bar, rank: rank, request: ctx.request, config: ctx.config)
        BarQuiet().notePicked(app: ctx.request.app)
        onStatsChanged?()
        barAnchor = anchor
        barFlow = true
        if action == .ask || action == .translate {
            perform(action, request: ctx.request, recordID: ctx.id, model: model)    // 先把模式切成对话，再上屏，免得闪一下列表
            panel.show(model: model, near: anchor)
        } else {
            perform(action, request: ctx.request, recordID: ctx.id, model: model)
        }
    }

    /// 点「…」：展开完整面板，贴着小条下沿
    func barMore() {
        guard let ctx = barContext else { return }
        BarQuiet().notePicked(app: ctx.request.app)
        let anchor = bar.contentOrigin
        bar.hide()
        barContext = nil
        onBarGone?()
        barFlow = false
        panel.show(model: makeModel(ctx.request, ranking: ctx.ranking, id: ctx.id, config: ctx.config), near: anchor)
    }

    // MARK: 0.32.0 剪贴板发送、拖出、合并贴出

    private lazy var sharePresenter = ClipSharePresenter()

    /// 最近在前台出现过、且本机已安装的聊天 App（最多 3 个；名单见 ChatApps.json，名字从 App 包读）
    func chatTargets(now: Date = Date()) -> [ChatTarget] {
        chatTargets(events: (try? store.appUsage(since: now.addingTimeInterval(-RecentAppRanker.window))) ?? [], now: now)
    }

    func chatTargets(events: [AppUsageEvent], now: Date) -> [ChatTarget] {
        ChatAppCatalog.targets(events: events, now: now, isInstalled: { AppNames.isInstalled($0) }, displayName: { AppNames.display($0) })
    }

    private func clipItems(ids: [Int64]) -> [ClipItem] {
        // 0.59.0：历史不再按条数删，按 id 精确取，别再用「最近 N 条」窗口把早期记录漏掉
        return (try? store.clips(ids: ids)) ?? []
    }

    /// 这次要发的文字（密钥片段、隐藏的内容取不到）
    private func payloadTexts(_ p: ClipPayload) -> [String] {
        switch p {
        case .current(let kind):
            return kind == .image ? [] : (currentClipboardPreview().text.map { [$0] } ?? [])
        case .history(let ids, _):
            return clipItems(ids: ids).filter { $0.image == nil }.map(\.text)
        case .snippet(let id):
            guard let rec = snippets.list().first(where: { $0.id == id }), !rec.isSecret, let body = snippets.body(of: rec) else { return [] }
            return [body]
        }
    }

    /// 这次要发的图片文件（历史里留着的原图；此刻剪贴板里的图取历史里最新那张）
    private func payloadImageURLs(_ p: ClipPayload) -> [URL] {
        let imageStore = ClipImageStore(root: store.items.baseDirectory)
        func url(_ c: ClipItem) -> URL? { c.image.flatMap { $0.tooLarge ? nil : imageStore.url($0.path) } }
        switch p {
        case .current(let kind):
            guard kind == .image, let latest = (try? store.recentClips(limit: 1))?.first, let u = url(latest) else { return [] }
            return [u]
        case .history(let ids, _): return clipItems(ids: ids).compactMap(url)
        case .snippet: return []
        }
    }

    /// 拖出：图片拖出的是图片文件，文字拖出的是文字
    func dragItems(for p: ClipPayload) -> [ClipDragItem] {
        p.kind == .image ? payloadImageURLs(p).map { .file($0) } : payloadTexts(p).map { .text($0) }
    }

    /// 选了「发送…」里的一条路。发到聊天 App 只做「写剪贴板 → 带到前台 → 按它的粘贴菜单」，绝不按回车
    private func clipSendChosen(_ route: SendRoute, payload: ClipPayload, targetApp: String? = nil) {
        let anchor = panel.isVisible ? panel.anchorPoint : NSEvent.mouseLocation
        barAnchor = anchor
        barFlow = true
        panel.close(reason: "action-opened")
        if case .extra(let id) = route { clipExtraChosen(id, payload: payload, targetApp: targetApp); return }       // 0.41.0：换格式、钉在屏幕上各记各的遥测
        let (method, target) = SendOptions.telemetry(route)
        switch route {
        case .chat(let bundleID):
            let env = ClipChatEnvironment(write: { [weak self] in self?.writeForChat(payload, targetApp: bundleID) ?? false })
            Task { @MainActor [weak self] in
                let outcome = await ChatSender.send(to: bundleID, env: env)
                Telemetry.shared.markActive(via: .use)
                Telemetry.shared.track(.clipSend(method: method, target: target))
                Log.info("clip", "发送 方式=聊天 结果=\(outcome == .pasted ? "已贴入" : "只复制")")
                if outcome == .copiedOnly { self?.showMessage(ChatSender.copiedOnlyMessage) }
            }
        case .share:
            var items: [Any] = []
            if payload.kind == .image {
                items = payloadImageURLs(payload)
                if items.isEmpty, let type = ClipImageType.preferred(in: clipPasteboard.typeNames()), let d = clipPasteboard.data(forType: type.rawValue), let img = NSImage(data: d) { items = [img] }
            } else {
                items = payloadTexts(payload)
            }
            guard !items.isEmpty else { showMessage(L("没有可发送的内容")); return }
            sharePresenter.onShared = {
                Telemetry.shared.markActive(via: .use)
                Telemetry.shared.track(.clipSend(method: method, target: target))
            }
            sharePresenter.present(items: items, near: anchor)
        case .qr:
            guard let text = payloadTexts(payload).first else { return }
            Telemetry.shared.markActive(via: .use)
            Telemetry.shared.track(.clipSend(method: method, target: target))
            showQR(text: text)
        case .extra:
            break           // 上面已经分流给 clipExtraChosen
        }
    }

    /// 0.41.0：「→ 展开」里的附加动作。换格式：转好后直接贴回原来的输入框（不在输入框里就复制）；钉在屏幕上：文字或图片钉在角落
    private func clipExtraChosen(_ id: String, payload: ClipPayload, targetApp: String?) {
        Telemetry.shared.markActive(via: .use)
        if id == PinModule.sendID {
            if payload.kind == .image {
                guard let url = payloadImageURLs(payload).first, let data = try? Data(contentsOf: url) else { showMessage(L("没有可发送的内容")); return }
                PinModule.pin(.image(data))
            } else {
                guard let text = payloadTexts(payload).first else { showMessage(L("没有可发送的内容")); return }
                PinModule.pin(.text(text))
            }
            return
        }
        guard id.hasPrefix(TextTransformSpec.sendPrefix), payload.kind != .image, let text = payloadTexts(payload).first else { showMessage(L("没有可发送的内容")); return }
        let specID = String(id.dropFirst(TextTransformSpec.sendPrefix.count))
        guard let r = TextToolsModule.run(specID, text: text, loaded: ToolPluginStore().enabled) else { showMessage(L("这段内容没法这样处理")); return }
        Telemetry.shared.track(.textTransform(kind: r.spec.kind))
        if let targetApp {
            pasteIntoTarget(r.output.text, targetApp: targetApp, source: .history, rank: 0)
        } else {
            clipPasteboard.writeText(r.output.text, own: false)
            showMessage(L("已转换并复制"))
        }
    }

    /// 0.41.0：命令「钉在屏幕上」要钉的东西：剪贴板里最近一条。文字先过隐私判断（密码、验证码、隐藏标记的不钉），没有文字再看图片
    private func latestPinContent() -> PinContent? {
        if let t = currentClipboardPreview().text { return .text(t) }
        if let type = ClipImageType.preferred(in: clipPasteboard.typeNames()), let d = clipPasteboard.data(forType: type.rawValue), !d.isEmpty { return .image(d) }
        return nil
    }

    /// 发到聊天 App 之前把内容放进剪贴板（带自有标记，不进历史）。此刻剪贴板里的就是要发的，不动它
    private func writeForChat(_ payload: ClipPayload, targetApp: String) -> Bool {
        if case .current = payload { return payload.kind == .image || currentClipboardPreview().text != nil }
        if payload.kind == .image {
            guard let url = payloadImageURLs(payload).first, let data = try? Data(contentsOf: url),
                  let type = ClipImageType.fromExtension(url.pathExtension) else { return false }
            clipPasteboard.writeImage(data, type: type.rawValue, own: true)
            return true
        }
        let texts = payloadTexts(payload)
        guard !texts.isEmpty else { return false }
        let text = texts.count > 1 ? ClipMerge.join(texts) : texts[0]
        if let clip = RichClip.parse(text) { formatter.write(clip, targetApp: targetApp, own: true) } else { clipPasteboard.writeText(text, own: true) }
        return true
    }

    /// 多条文字合并贴出：按复制先后用换行连成一段，贴进输入框
    private func mergePaste(_ text: String, targetApp: String?) {
        Telemetry.shared.markActive(via: .use)
        Telemetry.shared.track(.clipSend(method: .merge, target: .none))
        pasteIntoTarget(text, targetApp: targetApp, source: .history, rank: 0)
    }

    // MARK: 剪贴板列表与「复制这段字」（卡 08）

    /// 打开剪贴板列表：「粘贴」→ 最近 9 条（历史没开时换成一行开关）→ 片段（置顶在前）。
    /// targetApp 是要贴进去的那个 App（bundle id），选中后按它的「编辑 → 粘贴」菜单项。
    func showClipList(via: TelemetryEvent.ClipVia, near point: NSPoint, targetApp: String?) {
        hideBar()
        let settings = BarSettings()
        let enabled = settings.clipHistoryEnabled
        let clips = enabled ? ((try? store.recentClips(limit: ClipListModel.maxHistory)) ?? []) : []
        let pinned = snippets.list()
        let current = currentClipboardPreview()
        let list = ClipListModel(historyEnabled: enabled, currentPreview: current.text, currentHidden: current.hidden, clips: clips, snippets: pinned,
                                 recentPage: recentPages.current(at: Date()), imageRoot: store.items.baseDirectory,
                                 screenshotEnabled: settings.screenshotEnabled,
                                 pasteTargetName: AppNames.display(targetApp), chats: chatTargets(), qrEnabled: ToolPluginStore().isEnabled(.qr),
                                 sendExtras: ClipSendExtras.options(loaded: ToolPluginStore().enabled))
        // 完整正文只留在这里，不进视图模型（密钥片段的正文要到选中那一刻才从钥匙串取）
        let texts = Dictionary(uniqueKeysWithValues: list.rows.compactMap { row -> (Int, ClipItem)? in
            if case .history(let id) = row.kind, let c = clips.first(where: { $0.id == id }) { return (row.id, c) }
            return nil
        })
        list.onChoose = { [weak self] row, index in self?.clipChosen(row, index: index, clips: texts, pinned: pinned, via: via, targetApp: targetApp) }
        list.onQR = { [weak self] action, text in self?.qrAction(action, text, closesPanel: true) }
        list.onSend = { [weak self] route, payload in self?.clipSendChosen(route, payload: payload, targetApp: targetApp) }
        list.onMerge = { [weak self] text in self?.mergePaste(text, targetApp: targetApp) }
        list.onDragBegan = { _ in Telemetry.shared.track(.clipSend(method: .drag, target: .none)) }
        list.onDragEnded = { [weak self] performed in if performed { self?.panel.close(reason: "dragged-out") } }
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.appIconPath = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.path }
        model.clips = list
        model.mode = .clips
        barFlow = false
        barAnchor = point
        panel.show(model: model, near: point)
        Log.info("clip", "剪贴板列表已显示 via=\(via.rawValue) 历史=\(enabled ? "开" : "关") 历史条数=\(clips.count) 片段=\(pinned.count) 目标=\(targetApp ?? "?")")
        Telemetry.shared.markActive(via: .use)
        Telemetry.shared.track(.clipPanelShown(via: via))
        if demoClipNext { demoClipNext = false } else { OnboardingProgress().mark(.clip) }
    }

    private func currentClipboardPreview() -> (text: String?, hidden: Bool) {
        let types = clipPasteboard.typeNames()
        if ClipPrivacy.isConcealed(types: types) { return (nil, true) }
        guard let t = clipPasteboard.plainText(), !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return (nil, false) }
        return ClipPrivacy.classify(t) != nil ? (nil, true) : (t, false)
    }

    /// 卡 18：片段里的 {clipboard}：当前剪贴板的纯文本；命中隐藏标记 / 敏感形态（密码、验证码、卡号、密钥）时取不到
    func clipboardTextForPlaceholder() -> String? { currentClipboardPreview().text }
    var ownPasteboard: ClipPasteboard { clipPasteboard }

    /// 卡 15：此刻剪贴板里是一张图，并且历史刚把它记下了（最新一条是图片、记录时间不早于剪贴板变化）：给「刚复制的」一区显示缩略图
    private func currentClipboardImage(changedAt: Date?, now: Date) -> EntryInputs.Clipboard.Image? {
        guard let at = changedAt, QuickNote.isFresh(changedAt: at, now: now), ClipImageType.preferred(in: clipPasteboard.typeNames()) != nil,
              let latest = (try? store.recentClips(limit: 1))?.first, let img = latest.image, !img.tooLarge,
              latest.timestamp >= at.addingTimeInterval(-2) else { return nil }
        return .init(thumbPath: img.thumb.map { store.items.baseDirectory.appendingPathComponent($0).path }, size: img.sizeText,
                     filePath: store.items.baseDirectory.appendingPathComponent(img.path).path)
    }

    private func clipChosen(_ row: ClipRow, index: Int, clips: [Int: ClipItem], pinned: [SnippetRecord],
                            via: TelemetryEvent.ClipVia, targetApp: String?) {
        switch row.kind {
        case .screenshot:
            panel.close(reason: "action-opened")
            takeScreenshot(via: .pasteList, pasteInto: targetApp)
        case .enableHistory:
            panel.close(reason: "action-opened")
            onEnableClipHistory?()
            showMessage(L("已开始记录复制过的文字"))
        case .current:
            pasteIntoTarget(nil, targetApp: targetApp, source: .current, rank: 0)
        case .recentPage:
            guard let page = recentPages.current(at: Date()), let clip = RichClip.pageLink(title: page.title, url: page.url) else {
                panel.close(reason: "action-opened")
                showMessage(L("这一页已经过期了"))
                return
            }
            pasteIntoTarget(nil, clip: clip, targetApp: targetApp, source: .recentPage, rank: index)
        case .history(let id):
            guard let clip = clips[row.id] else { return }
            try? store.markClipUsed(id: id)
            if let image = clip.image {
                pasteImageIntoTarget(image, targetApp: targetApp, rank: index)
            } else {
                pasteIntoTarget(clip.text, targetApp: targetApp, source: .history, rank: index)
            }
        case .snippet(let id, _):
            guard let rec = pinned.first(where: { $0.id == id }) else { return }
            guard let body = snippets.body(of: rec) else {
                panel.close(reason: "action-opened")
                showMessage(L("钥匙串里没有这条密钥的正文"))
                Telemetry.shared.track(.clipPasted(source: .snippet, rank: index, result: .fail))
                return
            }
            pasteIntoTarget(body, targetApp: targetApp, source: .snippet, rank: index)
        }
    }

    /// text 为 nil = 直接贴当前剪贴板；否则先写进剪贴板（带自有标记，记录器不会当成新复制），再按目标 App 的「编辑 → 粘贴」。
    /// 贴完不还原旧剪贴板（与常见剪贴板工具一致）。
    /// 历史里的摘录 / 标题链接（能从纯文本认回来的）按目标 App 选格式写（卡 11），其余原样贴纯文本。
    private func pasteIntoTarget(_ text: String?, clip pageClip: RichClip? = nil, targetApp: String?, source: TelemetryEvent.ClipSource, rank: Int) {
        panel.close(reason: "action-opened")
        if let pageClip {
            formatter.write(pageClip, targetApp: targetApp, own: true)        // 自己写的：不进剪贴板历史
        } else if let text {
            if let clip = RichClip.parse(text) { formatter.write(clip, targetApp: targetApp, own: true) }
            else { clipPasteboard.writeText(text, own: true) }
        }
        let result = SelectionReader.performEdit(.paste, bundleID: targetApp)
        switch result {
        case .done: break
        case .disabled: showMessage(text == nil && pageClip == nil ? L("这里不能粘贴（只读内容）") : L("这里不能粘贴，已放进剪贴板"))
        case .notFound: showMessage(text == nil && pageClip == nil ? L("没有找到这个 App 的「编辑」菜单") : L("没有找到这个 App 的「编辑」菜单，内容已放进剪贴板"))
        }
        Telemetry.shared.track(.clipPasted(source: source, rank: rank, result: result == .done ? .ok : .fail))
    }

    /// 卡 15：历史里的图片：把原图写回剪贴板（带自有标记，记录器只挪到最上面、不再记一次），再按目标 App 的「编辑 → 粘贴」
    private func pasteImageIntoTarget(_ image: ClipImage, targetApp: String?, rank: Int) {
        panel.close(reason: "action-opened")
        guard !image.tooLarge, let type = ClipImageType.fromExtension((image.path as NSString).pathExtension),
              let data = ClipImageStore(root: store.items.baseDirectory).read(image.path) else {
            showMessage(image.tooLarge ? L("这张图太大，没有保存") : L("找不到这张图的文件"))
            Telemetry.shared.track(.clipPasted(source: .history, rank: rank, result: .fail))
            return
        }
        clipPasteboard.writeImage(data, type: type.rawValue, own: true)
        let result = SelectionReader.performEdit(.paste, bundleID: targetApp)
        switch result {
        case .done: break
        case .disabled: showMessage(L("这里不能粘贴，已放进剪贴板"))
        case .notFound: showMessage(L("没有找到这个 App 的「编辑」菜单，内容已放进剪贴板"))
        }
        Telemetry.shared.track(.clipPasted(source: .history, rank: rank, result: result == .done ? .ok : .fail))
    }

    /// 在选不中的字上按住：按下点出一格带文字的小条「复制这段字」
    func showCopyTextBar(_ text: String, at point: NSPoint) {
        guard barAllowed else { Log.info("gesture", "复制这段字没弹：问一下对话进行中"); return }
        hideBar()
        panel.close(reason: "bar-shown")
        let model = BarModel(items: [BarItem(action: .copy, label: L("复制这段字"), symbol: "doc.on.doc")])
        model.showsLabels = true
        model.onChoose = { [weak self] _ in self?.copyTextChosen(text) }
        bar.show(model: model, down: point, up: point)
        onExternalBarShown?()
        Log.info("gesture", "复制这段字小条已显示（\(text.count)字）")
    }

    /// 在链接上长按右键（卡 11）：单格小条「复制标题和链接」（拿不到链接文字时是「复制链接」）
    func showLinkBar(url: String, title: String?, at point: NSPoint) {
        guard barAllowed else { Log.info("gesture", "复制标题和链接没弹：问一下对话进行中"); return }
        guard let clip = RichClip.titledLink(title: title, url: url) else { return }
        hideBar()
        panel.close(reason: "bar-shown")
        let hasTitle = clip.quote.hasPrefix("《")
        let model = BarModel(items: [BarItem(action: .copy, label: hasTitle ? L("复制标题和链接") : L("复制链接"), symbol: "link")])
        model.showsLabels = true
        model.onChoose = { [weak self] _ in self?.linkChosen(clip, hasTitle: hasTitle) }
        bar.show(model: model, down: point, up: point)
        onExternalBarShown?()
        Log.info("gesture", "复制标题和链接小条已显示 标题=\(hasTitle ? "有" : "无")")
    }

    private func linkChosen(_ clip: RichClip, hasTitle: Bool) {
        let anchor = bar.contentOrigin
        bar.hide()
        onBarGone?()
        formatter.write(clip, targetApp: NSWorkspace.shared.frontmostApplication?.bundleIdentifier, own: false)
        Telemetry.shared.markActive(via: .use)
        Telemetry.shared.track(.clipTidy(kind: .titleLink))
        barAnchor = anchor
        barFlow = true
        notice(hasTitle ? L("已复制标题和链接") : L("已复制链接"))
    }

    /// 前台 App 换了（AppDelegate 转来）：剪贴板还是我们写的摘录 / 标题链接时，按新目标改格式
    func frontAppChanged(_ bundleID: String?) {
        guard let group = formatter.frontAppChanged(to: bundleID) else { return }
        Log.info("clip", "按目标改格式 app=\(bundleID ?? "?") → \(group.rawValue)")
        Telemetry.shared.track(.clipTidy(kind: .formatSwitch, target: group))
    }

    private func copyTextChosen(_ text: String) {
        let anchor = bar.contentOrigin
        bar.hide()
        onBarGone?()
        clipPasteboard.writeText(text, own: false)
        Telemetry.shared.markActive(via: .use)
        Telemetry.shared.track(.copyUnselectable(result: .ok))
        barAnchor = anchor
        barFlow = true
        notice(L("已复制 %lld 字", text.count))
    }

    private var barAnchor = NSPoint.zero
    /// 当前这次选择是从小条直接执行的（没有列表面板，反馈要自己建提示面板）
    private var barFlow = false

    /// 面板还没出现（小条直接执行动作）时，先建一个提示面板再显示文字
    private func notice(_ text: String, closeAfter seconds: Double = 1.4, action: NoticeAction? = nil) {
        if panel.model == nil || !panel.isVisible {
            guard barFlow else { return }          // 列表面板被用户关掉后，不再凭空弹提示
            let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
            model.mode = .notice(text)
            model.noticeAction = action
            panel.show(model: model, near: barAnchor == .zero ? NSEvent.mouseLocation : barAnchor)
        }
        panel.model?.noticeAction = action
        panel.notice(text, closeAfter: seconds)
    }

    func showMessage(_ text: String, mouse: NSPoint = NSEvent.mouseLocation, closeAfter: TimeInterval = 4.5) {
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.mode = .notice(text)
        panel.show(model: model, near: mouse)
        panel.notice(text, closeAfter: closeAfter)
    }

    // MARK: 刚才看的那页与入口面板（卡 09）

    /// 一个 App 切走了（AppDelegate 转来）：浏览器 / 微信切走时，后台读它前台窗口的标题和链接，记成「刚才看的那页」。
    /// 只在内存里，最近 1 条；无痕窗口、敏感内容、「不弹小条的 App」都不记。日志只写结论，不写标题和网址。
    func appDeactivated(_ app: NSRunningApplication) {
        let id = app.bundleIdentifier
        guard RecentPageTracker.isSource(id), app.processIdentifier != getpid() else { return }
        let excluded = Set(BarSettings().excluded)
        if let id, excluded.contains(id) { return }
        DispatchQueue.global(qos: .utility).async {
            let snap = SelectionReader.pageSnapshot(of: app)
            Task { @MainActor [weak self] in
                guard let self else { return }
                let verdict = self.recentPages.record(app: id, windowTitle: snap.windowTitle, pageTitle: snap.title, url: snap.url,
                                                      excludedApps: excluded, at: Date())
                Log.info("recentpage", "离开 \(id ?? "?") → \(verdict) 来源=\(snap.source)")
            }
        }
    }

    /// 微信到前台：提前让它的网页进程暴露辅助功能树，之后切走时才读得到文章地址
    func appActivated(_ bundleID: String?) {
        guard bundleID == RecentPageTracker.wechatID else { return }
        DispatchQueue.global(qos: .utility).async { SelectionReader.primeWebAccessibility(for: bundleID) }
    }

    /// 卡 16：浏览器（Chromium 内核）到前台时提前打开它的辅助功能接口，网页树有时间建好，用户第一次选字就读得到。
    /// 卡 59：浏览器会自己关掉它，所以每次切到前台都重开，前台期间每 5 分钟再开一次（`webAXTick`）。
    /// 不在「不弹小条的 App」名单里、不是编辑器才开（策略见 `AccessibilityPolicy`）。AX 调用放后台。
    func primeBrowserAccessibility(_ app: NSRunningApplication?) {
        guard let app, app.processIdentifier != getpid() else { return }
        DispatchQueue.global(qos: .utility).async { BrowserSupport.foregrounded(app) }
    }

    /// 0.5 s 一拍：记下剪贴板最近一次变化的时间；顺带给前台浏览器 / 微信的网页辅助功能做 5 分钟一次的重开（到点才写，其余拍只查一下时间）
    func clipboardTick() {
        clipClock.observe(changeCount: NSPasteboard.general.changeCount, at: Date())
        BrowserSupport.tick(front: NSWorkspace.shared.frontmostApplication)
    }

    /// 随手面板此刻是否显示着（快捷键「再按一次收起」用）
    var homePanelVisible: Bool { panel.isHomeVisible }
    var panelIsVisible: Bool { panel.isVisible }

    func closeHomePanel(reason: String) { panel.close(reason: reason) }

    /// 卡 13：快捷键叫出随手面板——出在鼠标所在屏幕上方三分之一、水平居中；前台 App 正选着字时，③ 最前面多一区「选中的文字」。
    /// 前台 App 在「不弹小条的 App」名单里（密码管理器等）时不读它的选区。
    /// 设置里「小工具」每行的「试试」/「随手面板」页底的「打开面板试试」：打开随手面板并预填示例
    private var pendingPrefill: String?
    /// 卡 60：本次运行叫出过几次面板（0 = 启动后第一次，遥测 `panel_timing.cold`）
    private var entryShownCount = 0
    func tryPanel(_ query: String) { pendingPrefill = query; showEntryByHotkey() }

    // MARK: 0.29.0 新功能引导

    /// 开始卡「帮我演示」拉起的界面不算做成一次
    private var demoPanelNext = false
    private var demoClipNext = false
    /// 菜单栏「这次更新了什么」：叫出面板并直接展开小页
    private var openNewsNext = false

    func demoPanel(_ query: String) { demoPanelNext = true; tryPanel(query) }

    func demoClipList() {
        demoClipNext = true
        showClipList(via: .hotkey, near: NSEvent.mouseLocation, targetApp: nil)
    }

    func demoBar(_ text: String) {
        let p = NSEvent.mouseLocation
        showBar(SelectRequest(text: text, app: nil, dry: true, source: "demo"), down: p, up: p)
    }

    /// 2026-12-09「试一下」小窗：用户在小窗里真的选中了示例词 → 出真小条（不是演示：算做成一次，点了动作回调 `onTryAction`）。
    /// 全局监听收不到本 App 自己窗口里的鼠标事件，所以由小窗自己报选区。不入库（dry）。
    @discardableResult
    func tryBar(_ text: String, down: CGPoint, up: CGPoint) -> Bool {
        showBar(SelectRequest(text: text, app: nil, dry: true, source: "try"), down: down, up: up)
    }

    /// 「试一下」小窗里出的小条（或由它展开的面板）上点了一个动作
    var onTryAction: (() -> Void)?

    /// 小条上现在排着哪些动作（自检用）
    var barActionNames: [String] { barContext?.barOrder.map(\.rawValue) ?? [] }

    func showWhatsNew() {
        openNewsNext = true
        showEntryByHotkey()
    }

    /// 跳到设置某一页并定位到某一行（面板里「试试」、「这次更新」小页用）。窗口刚建出来时视图还没订阅，定位晚一拍再给
    func openSettingsFocusing(_ page: SettingsRootView.Page, focus: String?) {
        panel.close(reason: "action-opened")
        onOpenSettings?(page, focus)
    }

    func showEntryByHotkey() {
        guard barAllowed else { Log.info("entry", "快捷键没出面板：问一下对话进行中"); return }
        let mouse = NSEvent.mouseLocation
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let readSelection = front.map { !Set(BarSettings().excluded).contains($0) } ?? true
        loadEntry(at: mouse, frontApp: front, via: .hotkey, readSelection: readSelection)
    }

    /// 什么都没选时长按右键：后台读窗口信息，主线程出入口面板
    /// finderFiles：手势那边已经读好的访达选中文件（nil = 这里再读一次，快捷键叫出时用）
    func showEntry(at point: NSPoint, frontApp: String?, finderFiles: [String]? = nil, route: PressRoute = .entryPanel) {
        loadEntry(at: point, frontApp: frontApp, via: .right, readSelection: false, presetFiles: finderFiles, route: route)
    }

    /// 2026-12-22：这一刻才知道、要去问前台 App 的东西（辅助功能读取：一般十几毫秒，慢的时候几百毫秒到两秒多）
    private struct EntryMoment {
        var frontApp: String?
        var document: String?
        var title: String?
        var selection: String?
        var imagePaths: [String] = []
        var filePaths: [String] = []
        var inField = false
    }

    /// show：正常呼出；replace：同一次呼出里把先上屏的那份换成补全后的；rehearse：屏幕外预演，不上屏、不留任何副作用
    private enum EntryPresent { case show, showEarly, replace, rehearse }

    /// 读前台 App 最多挡面板多久：超过就先上屏，读完再补。
    /// 12-22 遥测：读一般 10～34ms，但 700ms 以上的呼出里有 42% 慢在这一段（Chromium 内核的 App 重开辅助功能要轮询到 2.5 秒）。
    static let entryReadBudget: TimeInterval = 0.06
    /// 每次呼出加一：读完回来对不上，说明用户又叫了一次，丢弃
    private var entryTicket = 0
    /// 最近读完的是哪一次呼出
    private var entryReadDone = 0
    /// 最近一次呼出是什么时候开始读前台 App 的（读还没回来的那几十毫秒里不插进预演）
    private var entryLoadStarted: Date?
    /// 读还没回来就先上屏的那一次
    private var entryEarly: (ticket: Int, model: PanelModel)?
    /// 这次呼出首页那一行提示：补全时沿用，不重新挑（挑一次会记一次曝光）
    private var entryBanner: HomeBanner?
    /// 先上屏的那一次，「面板出现」那条遥测等读完再记（那时才知道有没有当前页）；传 nil = 按先上屏时看到的记
    private var pendingEntryShown: ((TelemetryEvent.EntryPageKind?) -> Void)?
    /// 上一次走完整条面板路径是什么时候（预演或真实呼出都算；日志里的「距上次」，也用来判断这次预演的读数该不该算进步调）
    private var lastWarmAt: Date?
    /// 预演的步调（间隔随「凉没凉」自动调）
    private var rehearsalPace = PanelRehearsal.Pace()
    /// 排查用：`--rehearse-every=<秒>` 把间隔钉死
    private var rehearsalFixedEvery: TimeInterval?

    private func loadEntry(at point: NSPoint, frontApp: String?, via: TelemetryEvent.EntryVia, readSelection: Bool, presetFiles: [String]? = nil, route: PressRoute? = nil) {
        guard barAllowed else { return }
        let started = Date()
        entryLoadStarted = started
        entryTicket += 1
        let ticket = entryTicket
        entryEarly = nil
        pendingEntryShown?(nil); pendingEntryShown = nil        // 上一次还没读完就又叫了一次：那一次按先上屏时看到的记
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var selected: String?
            if readSelection, case .success(let r) = SelectionReader.read(), r.text.count <= 20_000 { selected = r.text }
            let doc = SelectionReader.frontDocument()
            var document = doc.document
            var title = doc.title
            if document == nil, BrowserCatalog.isBrowser(doc.app), let front = NSWorkspace.shared.frontmostApplication {
                let snap = SelectionReader.pageSnapshot(of: front)       // 浏览器多半不给 AXDocument：从网页区读
                document = snap.url
                title = snap.title ?? title
            }
            // 卡 17 / 0.24.0 / 0.26.0：访达里选中的文件。前台是访达就读（只读辅助功能，不碰 Apple 事件）；没加载文件类小工具时
            // 也要读，才能在面板里提示「这类文件可以用的小工具 › 去加载」。读到的路径只在这次面板里用，日志只记个数和种类
            var selectedFiles: [String] = presetFiles ?? []
            if presetFiles == nil, doc.app == PressRouter.finderID, !SelectionReader.focusedIsEditableText(front: NSWorkspace.shared.frontmostApplication) {
                selectedFiles = SelectionReader.finderSelection(limit: FileOps.maxSelection).map(\.path)
            }
            let images = selectedFiles.filter { ImageTools.isImage(URL(fileURLWithPath: $0)) }
            let files = selectedFiles
            // 0.32.0：光标在不在输入框里——长按时用手势那边已经算好的路线，快捷键叫出时现读焦点，折算成同一套路线；两边共用 PressRouter 的结果
            let pressRoute = route ?? (via == .hotkey
                ? PressRouter.routeForHotkey(frontApp: doc.app ?? frontApp, focusEditable: SelectionReader.focusedIsEditableText(front: NSWorkspace.shared.frontmostApplication), fileCount: files.count)
                : .entryPanel)
            let inField = PressRouter.allowsPaste(pressRoute)
            let moment = EntryMoment(frontApp: frontApp ?? doc.app, document: document, title: title, selection: selected, imagePaths: images, filePaths: files, inField: inField)
            Task { @MainActor [weak self] in
                self?.entryReadFinished(ticket: ticket, moment: moment, at: point, started: started, via: via)
            }
        }
        // 读超过预算还没回来：先把面板亮出来（没有选中的文字、当前页这几样），读完再补
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.entryReadBudget) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.entryTicket == ticket, self.entryReadDone != ticket else { return }
                var partial = EntryMoment(frontApp: frontApp)
                partial.filePaths = presetFiles ?? []
                partial.imagePaths = partial.filePaths.filter { ImageTools.isImage(URL(fileURLWithPath: $0)) }
                partial.inField = route.map { PressRouter.allowsPaste($0) } ?? false
                self.presentEntry(at: point, moment: partial, started: started, via: via, mode: .showEarly)
                if self.panel.isHomeVisible, let shown = self.panel.model { self.entryEarly = (ticket, shown) }
            }
        }
    }

    /// 读前台 App 回来了。还没上屏 → 正常上屏；已经先上屏 → 用户没动过、读到的东西又确实会改变内容，才原位换成补全后的那份
    private func entryReadFinished(ticket: Int, moment: EntryMoment, at point: NSPoint, started: Date, via: TelemetryEvent.EntryVia) {
        guard entryTicket == ticket else { return }
        entryReadDone = ticket
        guard let early = entryEarly, early.ticket == ticket else {
            presentEntry(at: point, moment: moment, started: started, via: via, mode: .show)
            return
        }
        entryEarly = nil
        let now = Date()
        let untouched = panel.isHomeVisible && panel.model === early.model && !panel.interactedSinceShow && early.model.home?.touched == false
        let page = EntryPageResolver.resolve(frontApp: moment.frontApp, document: moment.document, windowTitle: moment.title, recent: recentPages.current(at: now), now: now)
        let adds = moment.selection != nil || !moment.filePaths.isEmpty || !moment.imagePaths.isEmpty
            || moment.inField != (entryContext?.model.clipSend?.inField ?? false) || page != entryContext?.page
        Log.info("entry", "随手面板补全 读=\(Int(now.timeIntervalSince(started) * 1000))ms 用户动过=\(untouched ? "否" : "是") 有新内容=\(adds ? "是" : "否")")
        if untouched, adds {
            presentEntry(at: point, moment: moment, started: started, via: via, mode: .replace)
        }
        // 没换成（用户已经在用，或读到的东西不改变内容）：遥测里的「有没有当前页」按读到的记，不因为先上屏就少算
        if let flush = pendingEntryShown {
            pendingEntryShown = nil
            let kind: TelemetryEvent.EntryPageKind? = adds ? page.map { p in
                if case .file = p.target { return .file }
                return p.source == .recent ? .recentPage : .web
            } : nil
            flush(kind)
        }
    }

    // MARK: 预演（2026-12-22 卡顿第二轮，说明见 PanelRehearsal）

    private static func lastSummon() -> Date? {
        let t = UserDefaults.standard.double(forKey: PanelRehearsal.lastSummonKey)
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }

    private func rehearsalConditions() -> PanelRehearsal.Conditions {
        let state = SystemSignalBus.shared.state
        // 只读「距上次输入多少秒」，不监听任何按键内容（和健康提醒、识别保温用的是同一个读法）
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        return .init(overlayVisible: panel.isVisible || bar.isVisible, appActive: NSApp.isActive, asleep: state.asleep,
                     locked: state.locked || state.screensaver, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, idleSeconds: idle)
    }

    /// 登记周期预演（只有一个订阅，走统一调度：睡眠暂停、唤醒补一次、面板开着不跑）。步调变了就再登记一次（同一个 id = 替换）
    func startPanelRehearsal() {
        guard !CommandLine.arguments.contains("--no-rehearse") else { return }
        // 排查用：`--rehearse-every=<秒>` 把间隔钉死（几秒一次连跑，看内存涨不涨）
        rehearsalFixedEvery = CommandLine.arguments.first { $0.hasPrefix("--rehearse-every=") }.flatMap { TimeInterval($0.dropFirst(17)) }.map { max(1, $0) }
        // 没有「上次呼出」的记录（刚装、刚升级到这一版）：从现在起算。头 3 天先预演着，这 3 天里一次面板都没叫过就停
        if Self.lastSummon() == nil { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: PanelRehearsal.lastSummonKey) }
        scheduleRehearsal()
    }

    private func scheduleRehearsal() {
        let every = rehearsalFixedEvery ?? rehearsalPace.interval
        // 排查用：`--rehearse-anyway` 人不在电脑前、近几天没叫过面板也照做（量真实进程里预演一次要多久时用）
        let anyway = CommandLine.arguments.contains("--rehearse-anyway")
        TickScheduler.shared.subscribe(TickSubscription(
            id: "panel.rehearse", visibleInterval: .infinity, hiddenInterval: every, pauseOnSleep: true, catchUpOnWake: true,
            isActive: { anyway || PanelRehearsal.hasRecentSummon(last: Self.lastSummon(), now: Date()) },
            shouldRun: { [weak self] now in
                guard let self else { return false }
                var c = self.rehearsalConditions()
                if anyway { c.idleSeconds = 0 }
                guard PanelRehearsal.shouldRun(c) else { return false }
                // 用户刚按下快捷键、正在读前台 App：让路，别挡住这一次真的呼出
                if self.entryReadDone != self.entryTicket, let s = self.entryLoadStarted, now.timeIntervalSince(s) < 3 { return false }
                // 刚走过这条路（刚关面板、刚预演过）就不用再走
                return self.lastWarmAt.map { now.timeIntervalSince($0) >= every * 0.8 } ?? true
            },
            run: { [weak self] _ in self?.rehearsePanel() }))
    }

    /// 在屏幕外把随手面板完整做一遍。返回 false = 这次没做（面板开着）
    @discardableResult
    func rehearsePanel() -> Bool {
        guard !panel.isVisible else { return false }
        let moment = EntryMoment(frontApp: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        // 预演没有人看：这一小段里主线程上来的统计一律不记（presentEntry 里该跳过的都跳过了，这是兜底）
        Telemetry.rehearsing.withLock { $0 = true }
        defer { Telemetry.rehearsing.withLock { $0 = false } }
        presentEntry(at: NSEvent.mouseLocation, moment: moment, started: Date(), via: .hotkey, mode: .rehearse)
        return true
    }

    private func presentEntry(at point: NSPoint, moment: EntryMoment, started: Date, via: TelemetryEvent.EntryVia, mode: EntryPresent) {
        // 预演（dry）：整条组装照走，凡是会留下痕迹的（遥测、曝光计数、换「每日一点」、读日历、对账文件架、改当前面板的上下文）都跳过
        let dry = mode == .rehearse
        guard dry || barAllowed else { return }
        let frontApp = moment.frontApp, document = moment.document, title = moment.title, selection = moment.selection
        let imagePaths = moment.imagePaths, filePaths = moment.filePaths, inField = moment.inField
        let now = Date()
        let usageStart = ProcessClock.usage()          // 2026-12-22：这一次用了多少 CPU、从磁盘读回多少页（判断慢是不是因为页面被系统收走了）
        let presentStart = now          // 卡 60：叫出面板分三段计时：读（started → 这里）/ 组装（这里 → panel.show）/ 上屏（panel.show 本身）
        var lap = BuildLap()            // 2026-11-18：组装再细分，日志只写超过 5ms 的段，找「卡」的真凶
        if !dry { clipClock.observe(changeCount: NSPasteboard.general.changeCount, at: now) }       // 补上最近 0.5 s 内的变化
        let page = EntryPageResolver.resolve(frontApp: frontApp, document: document, windowTitle: title, recent: recentPages.current(at: now), now: now)
        // 预演不碰系统剪贴板的内容（系统设成「每次询问」的人会被弹窗打扰，也不该在没人叫的时候读）：用上一次呼出时已经在内存里的那份
        let clip: (text: String?, hidden: Bool) = dry ? (entryContext?.clipText, false) : currentClipboardPreview()
        let config = actionStore.load().gatingTransforms(loaded: ToolPluginStore().enabled)
        var actions: [ActionID] = []
        if let text = clip.text {
            let profile = ContentClassifier.classify(text)
            let history = (try? store.history(app: nil, primary: profile.primary)) ?? .empty
            actions = DevToolDetector.inject(into: usable(Ranker.rank(profile: profile, app: nil, history: history, config: config, selection: text).map(\.action)), text: text, enabled: ToolPluginStore().enabled)
        }
        var selectionActions: [ActionID] = []
        if let selection {
            let profile = ContentClassifier.classify(selection)
            let history = (try? store.history(app: frontApp, primary: profile.primary)) ?? .empty
            selectionActions = DevToolDetector.inject(into: usable(Ranker.rank(profile: profile, app: frontApp, history: history, config: config, selection: selection).map(\.action)), text: selection, enabled: ToolPluginStore().enabled)
        }
        lap.mark("剪贴板与排序")
        let browsers = BrowserCatalog.all.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleID) != nil }
        let clipImage = !dry && clip.text == nil && !clip.hidden ? currentClipboardImage(changedAt: clipClock.changedAt, now: now) : nil
        var inputs = EntryInputs(clipboard: .init(text: clip.text, hidden: clip.hidden, changedAt: clipClock.changedAt, image: clipImage), clipActions: actions,
                                 selection: selection, selectionActions: selectionActions, page: page, installedBrowsers: browsers, pinned: PinnedFeature.visible(PinnedEntryStore().load(), ctx: ShortcutCenter.shared.context()), catalog: ActionCatalog(config: config),
                                 recentNotes: (try? store.items.recent(kind: .note, limit: EntryModel.recentNoteLimit)) ?? [], imagePaths: imagePaths)
        inputs.ocrEnabled = ToolPluginStore().isEnabled(.ocr)
        inputs.imageToolsEnabled = ToolPluginStore().isEnabled(.image)
        inputs.filePaths = filePaths
        let homeOptions = HomeOptions.load()
        inputs.home = homeOptions
        inputs.fileTools = ToolPluginStore().enabled.intersection(Set(ToolPlugin.fileGroup))
        lap.mark("入口输入")
        // 近 7 天 App 使用记录：常用 App、聊天目标都用它，原来一次呼出查三遍
        let usage = (try? store.appUsage(since: now.addingTimeInterval(-RecentAppRanker.window))) ?? []
        lap.mark("查App使用记录")
        let chats = chatTargets(events: usage, now: now)
        lap.mark("聊天目标")
        // 0.32.0：剪贴板那一行的「发送…」材料（最近 9 条、最近用过的聊天 App、是不是在输入框里）
        let recentRaw = BarSettings().clipHistoryEnabled ? ((try? store.recentClips(limit: ClipSendConfig.recentLimit + 1)) ?? []) : []
        inputs.clipSend = ClipSendConfig(inField: inField, chats: chats, qrEnabled: ToolPluginStore().isEnabled(.qr),
                                         recent: RecentClipItem.recent(from: recentRaw, currentText: clip.text, currentIsImage: clipImage != nil, now: now),
                                         extras: ClipSendExtras.options(loaded: ToolPluginStore().enabled))
        // 0.31.0：健康提醒加载并开了任一条，首页多一行「今天 3 / 8 杯 · 下一次 14:20」（占 6 行预算里的一行）
        lap.mark("发送材料")
        let reminders = ReminderCenter.shared
        if !dry { reminders.refresh() }
        // 0.37.0：升级成「今天」一行：下一场会（2 小时内）· 健康进度 · 最近的倒数日，最多三段，来自读数中心（哪个插件加载了就有哪一段）
        if !dry { CalendarAgendaService.shared.refreshIfStale() }
        inputs.healthLine = ScheduleModule.todayLine(now: now)
        lap.mark("今天一行")
        // 0.29.0：首页多一行——场景提示 > 这次更新 > 新装第一周的试试；同一次最多一行，占 6 行预算
        let news = WhatsNewState(current: Updater.currentVersion)
        let isDemoPanel = !dry && (demoPanelNext || pendingPrefill != nil)
        switch mode {
        case .show, .showEarly:
            demoPanelNext = false
            entryBanner = news.pickBanner(BannerContext(finderPDF: filePaths.contains { $0.lowercased().hasSuffix(".pdf") },
                                                        finderImage: !imagePaths.isEmpty, clipboardImage: clipImage != nil,
                                                        enabledPlugins: ToolPluginStore().enabled,
                                                        clipNoInput: via == .right && !inField && homeOptions.showClip && (clip.text != nil || clipImage != nil)
                                                            && (clipClock.changedAt.map { now.timeIntervalSince($0) <= EntryModel.freshness } ?? false),
                                                        clipPinned: PinnedEntryStore().loadAll().contains { $0.kind == .feature && $0.value == ShortcutID.clip }))
            inputs.banner = entryBanner
        case .replace: inputs.banner = entryBanner        // 沿用先上屏那份挑好的，不重复记曝光
        case .rehearse: break                              // 挑提示会记一次曝光，预演不挑
        }
        let toolCtx = ToolContext.live()
        let historyStore = ToolHistoryStore()
        inputs.toolFavorites = historyStore.favoriteShortcuts(ctx: toolCtx)
        inputs.toolRecents = historyStore.isEnabled ? historyStore.recentShortcuts(ctx: toolCtx) : []
        lap.mark("横幅与小工具收藏")
        let model = EntryModel(inputs, now: now)
        lap.mark("入口模型")
        model.onChoose = { [weak self] row, index in self?.entryChosen(row, index: index) }
        model.resolveDrag = { [weak self] payload in self?.dragItems(for: payload) ?? [] }
        model.onDragBegan = { _ in Telemetry.shared.track(.clipSend(method: .drag, target: .none)) }
        model.onDragEnded = { [weak self] performed in if performed { self?.panel.close(reason: "dragged-out") } }
        if !dry {
            entryContext = (model, point, frontApp, page, clip.text, selection, imagePaths, filePaths)
            entryVia = via
        }

        // 卡 12：常用 App 一排 + 搜索的数据源（App 索引、使用次数、入口行、剪贴板历史）
        let events = usage
        let own = Bundle.main.bundleIdentifier ?? "dev.local.zapthen"
        let exclude = Set([own] + (frontApp.map { [$0] } ?? []))
        let chips = RecentAppRanker.top(events: events, now: now, exclude: exclude,
                                        isAvailable: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil })
            .compactMap(chip(forBundle:))
        lap.mark("常用App")
        let history = BarSettings().clipHistoryEnabled ? ((try? store.recentClips(limit: Store.clipFetchLimit)) ?? []) : []
        lap.mark("查剪贴板历史")
        if !dry { appIndex.refreshIfStale(now: now) }
        // 卡 14：笔记与摘录（新的在前）进搜索；取最近各 200 条，够用且不拖慢面板
        let noteItems = (((try? store.items.recent(kind: .note, limit: 200)) ?? []) + ((try? store.items.recent(kind: .excerpt, limit: 200)) ?? []))
            .sorted { $0.created > $1.created }
        lap.mark("笔记")
        var sources = PanelSearchSources(apps: appIndex.entries, appBonus: RecentAppRanker.bonuses(events: events, now: now),
                                         entryRows: model.rows, clips: history, notes: noteItems,
                                         freshClipPreview: (!clip.hidden && QuickNote.isFresh(changedAt: clipClock.changedAt, now: now)) ? clip.text.map { QuickNote.preview($0) } : nil,
                                         now: now, ownBundleID: Bundle.main.bundleIdentifier, ownPID: getpid(),
                                         portLookup: { Self.lookupPort($0) }, currentUID: getuid(), bookmarks: BookmarkIndex.shared.entries,
                                         toolContext: ToolContext.live())
        sources.runningAppsProvider = { Self.runningAppRefs() }
        sources.screenshotEnabled = BarSettings().screenshotEnabled
        sources.clipboardHasImage = dry ? false : ImageText.hasImage()
        sources.timerSession = timerController.current
        if ToolPluginStore().isEnabled(.health) { sources.health = reminders.snapshot; sources.healthPaused = reminders.isManuallyPaused }
        sources.laterPending = reminders.pending
        sources.calendar = reminders.calendar
        sources.keepAwakeState = keepAwakeController.state
        sources.webShortcuts = WebShortcutStore().active
        sources.fallbacks = FallbackStore.shared.shown
        sources.fallbackPlacement = FallbackStore.shared.placement
        sources.commandEntries = CommandTable.shared.panelEntries(plugins: ToolPluginStore().enabled)
        sources.clipboardText = clip.hidden ? nil : clip.text.map { String($0.prefix(200_000)) }
        sources.clipSendAvailable = model.lines.contains { $0.actions.first?.zone == .clip }
        // 0.33.0：文件架里的文件进搜索（显示名、文件名都能搜），行内「发送…」要列的聊天 App
        lap.mark("搜索来源")
        if !dry { shelf.refresh() }
        sources.shelf = shelf.refs(now: now)
        sources.shelfChats = chats
        lap.mark("文件架")
        // 0.44.0：文件夹访问 / 完全磁盘访问的最新状态给搜索来源看（读缓存与一次 opendir，不弹窗）
        if !dry {
            OptionalPermissions.shared.refresh([.files]) { _, s in SearchAccess.filesGranted = (s == .granted) }
            if SearchSourceRegistry.shared.isEnabled("mail") { SearchAccess.fullDiskGranted = PermissionCheck.inProcess(.fullDiskAccess) }
        }
        lap.mark("权限状态")
        let home = PanelHomeModel(entry: model, chips: homeOptions.showApps ? chips : [], sources: sources)
        home.onSearchZero = { Telemetry.shared.track(.searchZero(source: $0)) }
        home.onScopeEnter = { Telemetry.shared.track(.searchSource(source: $0, state: $1)) }
        home.tryHint = ToolReach.placeholderTry(enabled: ToolPluginStore().enabled, uses: ToolUseLedger().counts(), pick: Int.random(in: 0..<10_000))
        home.onSearchFallback = { Telemetry.shared.track(.searchFallback(kind: $0)) }
        home.appIconPath = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.path }
        home.onChooseResult = { [weak self, weak home] row, rank, viaCmd in self?.homeResultChosen(row, rank: rank, viaCommandDigit: viaCmd, query: home?.trimmedQuery ?? "") }
        home.onChooseChip = { [weak self] chip, rank in self?.homeChipChosen(chip, rank: rank) }
        home.isPinnedVisible = { PinnedFeature.isAvailable($0, ctx: ShortcutCenter.shared.context()) }
        home.onQuickNote = { [weak self] query, via in self?.quickNote(query: query, via: via) }
        home.onOpenMini = { query in
            guard WebPanelModule.miniAvailable else { return false }
            WebPanelModule.openMini(query: query, via: .home)
            return true
        }
        home.onOpenClipList = { [weak self] in self?.panel.close(reason: "action-opened"); self?.demoClipList() }
        home.onOpenShelf = { [weak self] in self?.shelf.openView() }
        home.onGlowPreview = { ScheduleModule.previewGlow() }
        home.onShelfSend = { [weak self] route, refs in self?.shelf.send(route, refs) }
        home.onShelfDragBegan = { [weak self] refs in
            Telemetry.shared.markActive(via: .use)
            Telemetry.shared.track(.shelfOut(area: .of(refs), method: .drag))
            _ = self
        }
        home.onShelfAction = { [weak self] action, refs in
            // 改名在文件架视图里做（面板里没有输入位置）：打开视图并让那一行直接进入改名
            if action == .rename, let r = refs.first { self?.shelf.openView(renaming: r.id) } else { self?.shelf.perform(action, refs) }
        }
        home.onOpenCalcPad = { [weak self] seed in self?.openTools(.calc, seed: seed) }
        home.onPasteTool = { [weak self, weak home] row, rank in self?.toolRowPaste(row, rank: rank, query: home?.trimmedQuery ?? "") }
        home.onExpandTool = { [weak self] row, rank in self?.toolRowExpand(row, rank: rank) }
        home.onCopyVariant = { [weak self, weak home] row, variant in self?.toolRowCopy(row, variant: variant, query: home?.trimmedQuery ?? "") }
        home.onSaveFavorite = { [weak self] row, rank in self?.toolRowSaveFavorite(row, rank: rank) }
        home.news = news
        // 0.42.0：每日一点——这次呼出换条（3 分钟内保持同一条），搜索框空输入时显示它；插件没加载时是 nil，占位符不变
        if !dry {
            home.dailyPlaceholder = DailyModule.shared.placeholder(now: now)
            NetModule.shared.panelWillShow()          // 0.44.0：网络小工具上一次的「回车确认」作废（带目标的查询每次呼出都要重新按回车）
        }
        home.onLocalProviderAction = { DailyModule.shared.localAction($0) }
        home.onOpenSetting = { [weak self] page, focus in self?.openSettingsFocusing(page, focus: focus) }
        home.onShowAllNotes = { [weak self] in self?.openSettingsFocusing(.general, focus: SettingsFocus.releaseNotes) }
        lap.mark("首页模型")
        // 卡 15：⌥空格唤起时，5 秒内刚复制的一小段字预填进搜索框并全选（长按右键唤起不预填）
        var prefilled = false
        if mode == .replace {
            // 补全：先上屏那份搜索框里有什么（只可能是预填的，用户动过就不会走到这里）原样带过来
            if let q = panel.model?.home?.query, !q.isEmpty { home.prefill(q); prefilled = true }
        } else if !dry, via == .hotkey {
            if let tried = pendingPrefill {              // 设置 → 随手面板 →「试试」：把示例打进搜索框
                pendingPrefill = nil
                home.prefill(tried)
                prefilled = true
            } else if let pre = HotkeyPrefill.text(clip: clip.text, hidden: clip.hidden, changedAt: clipClock.changedAt, now: now) {
                home.prefill(pre)
                prefilled = true
            }
            Telemetry.shared.track(.hotkeyPrefill(prefilled: prefilled))
        }

        let panelModel = PanelModel(selection: "", sourceApp: nil, ranking: [])
        panelModel.entry = model
        panelModel.appIconPath = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.path }
        panelModel.home = home
        panelModel.mode = .home
        if dry {
            // 预演：用面板自己的窗口在屏幕之外全透明地上一下屏就丢掉，再把搜索走一遍（剪贴板 / 笔记的搜索键折好，不带任何小工具、不问任何来源）。日志只有段名和毫秒
            let beforeShow = Date()
            let r = panel.rehearse(model: panelModel)
            lap.mark("建界面与上屏")
            PanelSearch.warmKeys(clips: history, notes: noteItems)
            var dryRun = sources
            dryRun.toolContext = ToolContext(enabled: [])
            _ = PanelSearch.run(query: "a", sources: dryRun)
            lap.mark("搜索")
            let gap = lastWarmAt.map { now.timeIntervalSince($0) }
            let used = usageStart.flatMap { a in ProcessClock.usage().map { $0.since(a) } }
            let before = rehearsalPace.interval
            // 离上次隔得和计划差不多，这次的读数才算进步调（人离开了一阵、刚睡醒，这时凉是应该的）
            if rehearsalFixedEvery == nil, let gap, rehearsalPace.counts(gap: gap) { rehearsalPace.record(pageins: used?.pageins) }
            lastWarmAt = Date()
            let buildMs = Int(beforeShow.timeIntervalSince(presentStart) * 1000)
            Log.info("entry", "随手面板预演 共=\(Int(Date().timeIntervalSince(presentStart) * 1000))ms 组装=\(buildMs)ms 建界面=\(r.map { Int($0.layout * 1000) } ?? -1)ms 上屏=\(r.map { Int($0.draw * 1000) } ?? -1)ms 距上次=\(gap.map { "\(Int($0))s" } ?? "首次") 下次隔=\(Int(rehearsalFixedEvery ?? rehearsalPace.interval))s \(used?.summary ?? "用量=?") 剪贴板历史=\(history.count) 使用记录=\(usage.count) 在世模型=\(PanelHomeModel.liveCount) 内存=\(ProcessClock.footprintMB() ?? -1)MB 慢段=\(lap.slow(over: 0.005))")
            if rehearsalPace.interval != before { scheduleRehearsal() }
            return
        }
        hideBar()
        barFlow = false
        barAnchor = point
        if mode == .replace {
            // 原位换内容：不重新计时、不重复记「面板出现」那几条遥测
            guard panel.replace(model: panelModel) else { return }
            Log.info("entry", "随手面板已补全 选中=\(model.hasSelection ? "有" : "无") 页面=\(model.pageKind.rawValue) 文件=\(filePaths.count)")
            pendingEntryShown?(model.pageKind); pendingEntryShown = nil
            return
        }
        let beforeShow = Date()
        panel.show(model: panelModel, near: point, topThirdOf: via == .hotkey ? point : nil)
        let shownAt = Date()
        UserDefaults.standard.set(shownAt.timeIntervalSince1970, forKey: PanelRehearsal.lastSummonKey)
        let sinceWarm = lastWarmAt.map { "\(Int(shownAt.timeIntervalSince($0)))s" } ?? "无"
        lastWarmAt = shownAt
        let usedLine = usageStart.flatMap { a in ProcessClock.usage().map { $0.since(a).summary } } ?? "用量=?"
        // 书签、小工具数据只是给下一次用的缓存：放到上屏之后再刷新，不挡这一次（这次用的是已有的缓存）
        DispatchQueue.main.async { [weak self] in self?.refreshBookmarks(); self?.refreshToolsData() }
        // 剪贴板 / 笔记的搜索键：后台先折好，用户敲第一个字时多半已经好了（预演做过的这里几乎是空转）
        DispatchQueue.global(qos: .userInitiated).async { PanelSearch.warmKeys(clips: history, notes: noteItems) }
        let readT = presentStart.timeIntervalSince(started), buildT = beforeShow.timeIntervalSince(presentStart), renderT = shownAt.timeIntervalSince(beforeShow)
        let totalMs = Int(shownAt.timeIntervalSince(started) * 1000)
        let cold = entryShownCount == 0
        entryShownCount += 1
        Log.info("entry", "随手面板已显示 来源=\(via == .hotkey ? "快捷键" : "长按") 预填=\(prefilled ? "有" : "无") 选中=\(model.hasSelection ? "有" : "无") 刚复制=\(model.hasClip ? "有" : "无") 页面=\(model.pageKind.rawValue) 文件=\(filePaths.count) 类型=\(FinderFileKind.of(filePaths).rawValue) 常用入口=\(model.pinnedCount) 常用App=\(chips.count) App索引=\(appIndex.entries.count) 耗时=\(totalMs)ms 读=\(Int(readT * 1000))ms 组装=\(Int(buildT * 1000))ms 上屏=\(Int(renderT * 1000))ms 启动后第一次=\(cold ? "是" : "否") 先上屏=\(mode == .showEarly ? "是" : "否") 距上次走这条路=\(sinceWarm) \(usedLine) 上屏细分[\(panel.lastShowLaps)] 慢段=\(lap.slow(over: 0.005))")
        if !isDemoPanel {
            Telemetry.shared.track(.panelTiming(via: via, ms: totalMs, cold: cold, stage: PanelTiming.slowest(read: readT, build: buildT, render: renderT), partial: mode == .showEarly))
        }
        Telemetry.shared.markActive(via: .use)
        if mode == .showEarly {
            let hasClip = model.hasClip, pinned = model.pinnedCount, seen = model.pageKind
            pendingEntryShown = { kind in Telemetry.shared.track(.entryShown(via: via, clip: hasClip, page: kind ?? seen, pinned: pinned)) }
        } else {
            Telemetry.shared.track(.entryShown(via: via, clip: model.hasClip, page: model.pageKind, pinned: model.pinnedCount))
        }
        Telemetry.shared.track(.panelAppRow(shown: home.showsAppRow))
        if !isDemoPanel { OnboardingProgress().mark(.panel); Telemetry.shared.markFirstPanel(via: via) }
        if let b = inputs.banner {
            switch b.kind {
            case .news:
                Telemetry.shared.track(.whatsNew(action: .shown, id: "list"))
                if news.noteBannerOpen() { Telemetry.shared.track(.whatsNew(action: .dismissed, id: "list")) }
            case .tip, .tryIt: Telemetry.shared.track(.tip(action: .shown, id: b.featureID))
            }
        }
        if openNewsNext { openNewsNext = false; home.openNews() }
        // 键盘有没有真的落进输入框，只有真实使用才知道：把结果写进日志（不含任何内容）
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.panel.isVisible else { return }
            Log.info("entry", "随手面板 key=\(self.panel.isKeyWindow) 焦点=\(self.panel.firstResponderName) 编辑中=\(self.panel.firstResponderIsEditing)")
        }
    }

    // MARK: 随手面板：App 索引、常用 App、搜索结果（卡 12）

    /// 启动后异步建一次 App 索引；日志只写数量与耗时
    func startAppIndex() {
        appIndex.rebuild { [weak self] count, seconds in
            Log.info("appindex", "App 索引已建 \(count) 个 耗时=\(Int(seconds * 1000))ms")
            // 索引建好后过 2 秒在主线程把搜索预热一次：不然第一次呼出面板打的第一个字要多等约 100ms
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let t = PanelSearch.prewarm(apps: self.appIndex.entries, bookmarks: BookmarkIndex.shared.entries)
                    Log.info("appindex", "搜索预热 耗时=\(Int(t * 1000))ms")
                    // 启动后先在屏幕外把面板做一遍：第一次呼出不再是全冷的（12-22 遥测：启动后第一次呼出，外部用户 32% ≥250ms，本机 100%）
                    if !CommandLine.arguments.contains("--no-rehearse"), !self.panel.isVisible, !NSApp.isActive { self.rehearsePanel() }
                }
            }
        }
        // 装了新 App 当场进索引：盯应用目录的变化，变了就后台重建（之前要等 10 分钟过期再开一次面板才搜得到）
        if appIndexWatcher == nil {
            let index = appIndex
            let w = AppIndexWatcher(settle: 10) {
                index.rebuild { count, seconds in Log.info("appindex", "应用目录有变 重建 \(count) 个 耗时=\(Int(seconds * 1000))ms") }
            }
            w.start()
            appIndexWatcher = w
        }
    }

    /// 前台切到某个 App（AppDelegate 转来）：只记 bundle id 与时间，排除后台类 App 和 Zapthen 自己
    func recordActivation(_ app: NSRunningApplication?) {
        guard let app, app.activationPolicy == .regular, let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier else { return }
        try? store.logAppUsage(bundle: id, kind: .front)
    }

    private func chip(forBundle id: String) -> AppChip? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let shown = FileManager.default.displayName(atPath: url.path)
        return AppChip(id: id, name: shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown, path: url.path)
    }

    /// 0.44.0：「最近项目」回车：用装着的代码编辑器打开这个文件夹（Xcode 工程用 Xcode）；一个都没装就在访达里打开
    func openProjectInEditor(_ path: String) {
        let url = URL(fileURLWithPath: path)
        let fm = FileManager.default
        let hasXcode = ((try? fm.contentsOfDirectory(atPath: path)) ?? []).contains { $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".xcworkspace") } || fm.fileExists(atPath: path + "/Package.swift")
        let editors = (hasXcode ? ["com.apple.dt.Xcode"] : []) + ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "dev.zed.Zed", "com.sublimetext.4", "com.apple.dt.Xcode"]
        for id in editors {
            if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, e in
                    if let e { Log.error("search", "用编辑器打开项目失败 \(e.localizedDescription)") }
                }
                return
            }
        }
        NSWorkspace.shared.open(url)
    }

    private func openApp(at url: URL) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true             // 用户要打开的 App 到前台是对的；Zapthen 自己不激活
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
            if let error { Log.error("panel", "打开 App 失败 \(error.localizedDescription)") }
        }
    }

    private func homeChipChosen(_ chip: AppChip, rank: Int) {
        Telemetry.shared.markActive(via: .use)
        Telemetry.shared.track(.panelAppRow(shown: true, clicked: rank))
        try? store.logAppUsage(bundle: chip.id, kind: .panelOpen)
        panel.close(reason: "action-opened")
        openApp(at: URL(fileURLWithPath: chip.path))
    }

    private func homeResultChosen(_ row: SearchRow, rank: Int, viaCommandDigit: Bool, query: String) {
        guard let ctx = entryContext else { return }
        Telemetry.shared.markActive(via: .use)
        Telemetry.shared.track(.panelSearch(inputLength: query.count, kind: row.kind, rank: rank, commandDigit: viaCommandDigit, via: entryVia))
        let anchor = panel.isVisible ? panel.anchorPoint : ctx.anchor
        barAnchor = anchor
        barFlow = true
        switch row.command {
        case .calc(let result):
            clipPasteboard.writeText(result, own: false)
            panel.close(reason: "action-opened")
        case .app(let path, let key):
            try? store.logAppUsage(bundle: key, kind: .panelOpen)
            panel.close(reason: "action-opened")
            openApp(at: URL(fileURLWithPath: path))
        case .zapthenSettings(let page, let focus):
            panel.close(reason: "action-opened")
            if let p = SettingsRootView.Page(rawValue: page) { onOpenSettings?(p, focus) }
        case .openShelf:
            CommandTable.shared.run(.openShelf, via: .home)
        case .command(let id):
            panel.close(reason: "action-opened")
            CommandTable.shared.run(commandID: id, via: .home)
        case .providerAction(let id, let payload):
            panel.close(reason: "action-opened")
            CommandTable.shared.run(commandID: id, via: .home, payload: payload)
        case .shelfFile:
            break           // 0.33.0：文件架里的文件在 PanelHomeModel 里展开「发送…」，不会走到这里
        case .settings(let id):
            guard let item = SystemSettingsCatalog.byID(id), NSWorkspace.shared.urlForApplication(toOpen: item.url) != nil else {
                panel.close(reason: "action-opened")
                showMessage(L("打不开系统设置"))
                return
            }
            panel.close(reason: "action-opened")
            NSWorkspace.shared.open(item.url)
        case .entry(let entryRow):
            entryChosen(entryRow, index: rank - 1, track: false)
        case .note(let id):
            openNote(id: id, anchor: anchor)
        case .openLibrary:
            panel.close(reason: "action-opened")
            openLibrary(via: .panel)
        case .newNote:
            panel.close(reason: "action-opened")
            CommandTable.shared.run(.newNote, via: .home)
        case .quitApp(let pid, let name, let force):
            quitApp(pid: pid, name: name, force: force)
        case .killPort(let pid, let command, let port):
            killPort(pid: pid, command: command, port: port)
        case .toolResult(let tool, let answer, let values):
            // 0.22.0 H2：回车复制纯数字（无千分位、无单位）；⌥回车带单位、⇧回车带算式见 toolRowCopy
            clipPasteboard.writeText(row.copyPlain ?? answer, own: false)
            panel.close(reason: "action-opened")
            ToolHistoryStore().record(tool, values: values)
            Telemetry.shared.track(.toolUse(tool: tool, via: .panel, mode: .nl))
            trackToolSpecific(tool, values: values, via: .panel)
        case .openTool(let tool, let seed):
            panel.close(reason: "action-opened")
            openTools(tool, seed: seed)
        case .openToolPrefilled(let tool, let values):
            panel.close(reason: "action-opened")
            Telemetry.shared.track(.toolParseMiss(tool: tool, shape: ToolParser.shape(of: query)))
            openTools(tool, values: values)
        case .keepAwakeStart(let choice):
            panel.close(reason: "action-opened")
            CommandTable.shared.run(.keepAwakeStart(choice), via: .home)
        case .keepAwakeStop:
            panel.close(reason: "action-opened")
            CommandTable.shared.run(.keepAwakeStop, via: .home)
        case .webOpen(let url, let builtin):
            panel.close(reason: "action-opened")
            Telemetry.shared.track(.webShortcutUsed(builtin: builtin))
            if let u = URL(string: url), u.scheme == "http" || u.scheme == "https" { NSWorkspace.shared.open(u) }
        case .devQR(let text):
            panel.close(reason: "action-opened")
            Telemetry.shared.track(.devtoolUsed(type: .qr, via: .panel))
            showQR(text: text)
        case .timerStart(let spec):
            panel.close(reason: "action-opened")
            CommandTable.shared.run(.timerStartSpec(spec), via: .home)
        case .timerAction(let action):
            panel.close(reason: "action-opened")
            CommandTable.shared.run(.timerControl(action), via: .home)
        case .healthCup:
            panel.close(reason: "action-opened")
            CommandTable.shared.run(.healthCup, via: .home)      // 「今天 N / M 杯」的提示由命令的执行闭包按入口给
        case .healthPause:
            panel.close(reason: "action-opened")
            CommandTable.shared.run(.healthPause, via: .home)
        case .healthResume:
            panel.close(reason: "action-opened")
            CommandTable.shared.run(.healthResume, via: .home)
        case .laterCreate(let text, let due):
            panel.close(reason: "action-opened")
            let r = ReminderCenter.shared.createLater(text: text, due: due)
            showMessage(L("好的，%1$@ 提醒你：%2$@", LaterReminderParser.whenText(r.due, now: Date(), calendar: ReminderCenter.shared.calendar), String(r.text.prefix(24))))
        case .laterCancel(let id):
            ReminderCenter.shared.cancelLater(id: id)
            panel.close(reason: "action-opened")
        case .notice:
            break           // 只是一句说明，回车不做任何事
        case .clipSendOpen:
            break           // 0.32.0：在 PanelHomeModel 里处理（回到首页并展开剪贴板那一行的发送选项）
        case .screenshot:
            panel.close(reason: "action-opened")
            CommandTable.shared.run(.screenshot, via: .home)
        case .recognizeClipboardText:
            panel.close(reason: "action-opened")
            CommandTable.shared.run(.recognizeClipboardImage, via: .home)
        case .bookmark(let url, let browser, let source):
            openBookmark(url: url, browser: browser, source: source)
        case .fallbackTodo(let q):
            var pageURL: String?
            if let p = ctx.page, case .web(let u, _) = p.target { pageURL = u }
            saveTodo(text: q, appBundleID: ctx.frontApp, url: pageURL)
        case .fallbackNote(let q):
            quickNote(query: q, via: .enter)
        case .clip(let id, let text):
            try? store.markClipUsed(id: id)
            pasteIntoTarget(text, targetApp: ctx.frontApp, source: .history, rank: rank)
        case .fallbackSearch(let q):
            open(SearchEngine.current().url(q), missing: L("打不开浏览器"))
        case .fallbackAsk(let q):
            runClipAction(.ask, text: q, anchor: anchor, more: false)
        case .fallbackTranslate(let q):
            runClipAction(.translate, text: q, anchor: anchor, more: false)
        case .fallbackFlomo(let q):
            runClipAction(.flomo, text: q, anchor: anchor, more: false)
        }
    }

    private func entryChosen(_ row: EntryRow, index: Int, track: Bool = true) {
        guard let ctx = entryContext else { return }
        if track { Telemetry.shared.track(.entryChosen(zone: row.zone, rank: index + 1)) }
        let anchor = panel.isVisible ? panel.anchorPoint : ctx.anchor
        barAnchor = anchor
        barFlow = true
        switch row.command {
        case .selectionAction(let action):
            guard let text = ctx.selectionText else { return }
            runClipAction(action, text: text, anchor: anchor, more: false)
        case .selectionMore:
            guard let text = ctx.selectionText else { return }
            runClipAction(nil, text: text, anchor: anchor, more: true)
        case .clipAction(let action):
            guard let text = ctx.clipText else { return }
            runClipAction(action, text: text, anchor: anchor, more: false)
        case .clipMore:
            guard let text = ctx.clipText else { return }
            runClipAction(nil, text: text, anchor: anchor, more: true)
        case .pageFlomo, .pageNotes, .pageMarkdownLink, .pageOpenIn:
            guard let page = ctx.page, case .web(let url, let title) = page.target else { return }
            webAction(row.command, url: url, title: title)
        case .fileCopyPath, .fileReveal, .fileFlomo, .fileNotes:
            guard let page = ctx.page, case .file(let path) = page.target else { return }
            fileAction(row.command, path: path)
        case .pinned(let entry):
            panel.close(reason: "action-opened")
            openPinned(entry)
        case .openNote(let id):
            openNote(id: id, anchor: anchor)
        case .pasteClipImage:
            pasteIntoTarget(nil, targetApp: ctx.frontApp, source: .current, rank: index)
        case .imageTool(let op):
            runImageTool(op, paths: ctx.images)
        case .imageResizeCustom:
            askCustomResize(paths: ctx.images)
        case .fileTool(let op):
            runFileTool(op, paths: ctx.files)
        case .fileToolsHint(let plugin):
            panel.close(reason: "action-opened")
            onOpenSettings?(.tools, plugin.rawValue)
        case .toolFavorite(let sc):
            panel.close(reason: "action-opened")
            Telemetry.shared.track(.toolHistoryUsed(source: .panelFavorite))
            openTools(sc.tool, values: sc.values)
        case .toolRecent(let sc):
            clipPasteboard.writeText(sc.plain, own: false)
            panel.close(reason: "action-opened")
            Telemetry.shared.track(.toolHistoryUsed(source: .panelRecent))
            ToolHistoryStore().record(sc.tool, values: sc.values)
        case .banner:
            break           // 0.29.0：首页提示行由 EntryModel.onBanner 处理，不会走到这里
        case .clipSend:
            break           // 0.32.0：「发送…」在 EntryModel 里展开选项，不会走到这里
        case .shelfPut:
            break           // 0.33.0：「放进文件架…」在 EntryModel 里展开二级选项，不会走到这里
        case .shelfPutTo(let area):
            // 临时：移进来（按住 ⌥ 复制）；常用：复制一份。键盘回车按住 ⌥ 由 EntryModel 记下，鼠标点击读此刻的修饰键
            let copy = area == .temp && (ctx.model.shelfCopyHeld || NSEvent.modifierFlags.contains(.option))
            shelf.putFromFinder(ctx.files, area: area, copy: copy)
        case .clipSendTo(let route, let payload):
            clipSendChosen(route, payload: payload, targetApp: ctx.model.clipSend?.inField == true ? ctx.frontApp : nil)
        case .clipCopy(let payload):
            panel.close(reason: "action-opened")
            guard let text = payloadTexts(payload).first else { return }
            clipPasteboard.writeText(text, own: true)
            showMessage(L("已复制"))
        case .clipDrag(let payload):
            // 回车 = 在访达中显示这个文件（拖动才是它的本意：按住这一行拖到对话里）
            panel.close(reason: "action-opened")
            let urls = payloadImageURLs(payload)
            if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
        case .clipRecent(let id, _):
            // 只有输入框里回车会走到这里（别处回车是展开它的「发送…」）：把那一条贴进去
            guard let c = clipItems(ids: [id]).first else { return }
            try? store.markClipUsed(id: id)
            if let image = c.image { pasteImageIntoTarget(image, targetApp: ctx.frontApp, rank: index) }
            else { pasteIntoTarget(c.text, targetApp: ctx.frontApp, source: .history, rank: index) }
        case .clipOpenList:
            panel.close(reason: "action-opened")
            showClipList(via: .hotkey, near: anchor, targetApp: ctx.frontApp)
        case .healthCup:
            panel.close(reason: "action-opened")
            CommandTable.shared.run(.healthCup, via: .entry)
        case .healthPause:
            panel.close(reason: "action-opened")
            CommandTable.shared.run(.healthPause, via: .entry)
        case .healthResume:
            panel.close(reason: "action-opened")
            CommandTable.shared.run(.healthResume, via: .entry)
        case .runCommand(let id):
            panel.close(reason: "action-opened")
            CommandTable.shared.run(commandID: id, via: .entry)
        case .imageText:
            panel.close(reason: "action-opened")
            let imgs = ctx.images.prefix(ImageTools.maxSelection).compactMap { path -> (name: String, image: CGImage)? in
                ImageText.image(at: URL(fileURLWithPath: path)).map { ((path as NSString).lastPathComponent, $0) }
            }
            recognizeImages(Array(imgs), source: .finder, anchor: anchor)
        }
    }

    // MARK: 剪贴板与笔记窗口（卡 15）

    /// 打开（或带到前面）「剪贴板与笔记」窗口。第一次打开时建窗口和模型，把贴到前台、复制、访达、Shotbox 这些副作用接上
    /// 卡 19：存到云盘（AppDelegate 建好后塞进来；窗口顶部的提示用它）
    var sync: SyncService?

    func openLibrary(tab: LibraryWindowTab? = nil, via: TelemetryEvent.LibraryVia) {
        if libraryWindow == nil {
            let model = LibraryModel(store: store)
            if let sync { model.nudge = CloudNudgeModel(store: store, sync: sync) }
            let controller = LibraryWindowController(model: model)
            model.onPaste = { [weak self, weak controller] content in
                guard let self, let controller else { return }
                self.libraryPaste(content, target: controller.targetApp, controller: controller)
            }
            model.onCopy = { [weak self] content in self?.writeLibraryContent(content) }
            model.onReveal = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
            model.onOpenLink = { NSWorkspace.shared.open($0) }
            model.onQR = { [weak self] action, text in self?.qrAction(action, text, closesPanel: false) }
            model.shotboxAvailable = { Self.shotboxURL() != nil }
            model.onOpenInShotbox = { url in
                guard let app = Self.shotboxURL() else { return }
                NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
            }
            libraryWindow = controller
        }
        libraryWindow?.show(tab: tab)
        libraryWindow?.model.nudge?.refresh()
        Telemetry.shared.markActive(via: .use)
        Telemetry.shared.track(.libraryOpen(via: via))
        Log.info("library", "剪贴板与笔记窗口已打开 来源=\(via.rawValue) 标签=\(libraryWindow?.model.tab.rawValue ?? "?") 贴回目标=\(libraryWindow?.targetApp == nil ? "无" : "有")")
    }

    func retitleLibrary() { libraryWindow?.retitle() }

    /// 0.21.0：打开笔记页并新建一条空笔记（面板「新建笔记」、菜单栏）
    func newNote(via: TelemetryEvent.NoteCreateVia) {
        openLibrary(tab: .notes, via: .panel)
        libraryWindow?.model.newNote(via: via)
    }

    private static let shotboxBundleID = "fyi.jiang.shotbox"
    private static func shotboxURL() -> URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: shotboxBundleID) }

    /// 把窗口里选中的内容写进剪贴板（带自有标记：记录器只把对应那条挪到最上面，不当成新复制）
    private func writeLibraryContent(_ content: LibraryContent) {
        switch content {
        case .text(let t): clipPasteboard.writeText(t, own: true)
        case .markdown(let md): writeMarkdown(md)
        case .image(let url, let type):
            guard let data = try? Data(contentsOf: url) else { return }
            clipPasteboard.writeImage(data, type: type.rawValue, own: true)
        }
    }

    /// 笔记：同时写纯 Markdown 和 HTML，带自有标记（不进剪贴板历史）；贴进微信 / 飞书 / 邮件保留格式
    private func writeMarkdown(_ md: String) {
        clipPasteboard.write([(ClipMarkers.plainText, md), (ClipMarkers.html, MarkdownHTML.fragment(md))], own: true, extraMarkers: [])
    }

    /// 贴到前台：关窗 → 写剪贴板 → 把打开窗口前的那个 App 带回前台 → 按它「编辑 → 粘贴」菜单（不合成按键）。
    /// 找不到目标 App 或没有辅助功能权限时，内容已经在剪贴板里，给一句提示。
    private func libraryPaste(_ content: LibraryContent, target: String?, controller: LibraryWindowController) {
        controller.hide()
        writeLibraryContent(content)
        guard let target, let app = NSRunningApplication.runningApplications(withBundleIdentifier: target).first else {
            showMessage(L("已复制。窗口打开前没有可贴的 App，请手动粘贴"))
            return
        }
        app.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            let result = SelectionReader.performEdit(.paste, bundleID: target)
            Log.info("library", "贴到前台 结果=\(result == .done ? "成功" : result == .disabled ? "不可用" : "没找到菜单")")
            switch result {
            case .done: break
            case .disabled: self?.showMessage(L("这里不能粘贴，已放进剪贴板"))
            case .notFound: self?.showMessage(L("没有找到这个 App 的「编辑」菜单，内容已放进剪贴板"))
            }
        }
    }

    // MARK: 积累层与快捷笔记（卡 14）

    /// 记一下：⌘回车 / 回车选了「记一下」= 只记输入的字；⌥回车 = 连同 2 分钟内刚复制的文字 / 链接 / 图片。
    /// 出处是记的那一刻的前台 App 与当前页（来自「不弹小条的 App」的不带）。记完面板变成 1.5 秒的「已记下」提示。
    private func quickNote(query: String, via: NoteVia) {
        guard let ctx = entryContext else { return }
        let withClip = via == .optEnter
        let draft = QuickNote.compose(query: query, clip: withClip ? readRecentClipboard() : .none, withClip: withClip)
        guard let draft else { return }
        var page: PageRef?
        if let p = ctx.page, case .web(let url, let title) = p.target { page = PageRef(title: title, url: url) }
        barAnchor = panel.isVisible ? panel.anchorPoint : ctx.anchor
        barFlow = true
        do {
            let record = try store.saveNote(draft, app: ctx.frontApp, page: page)
            Log.info("items", "笔记已记下 方式=\(via.rawValue) 附件=\(record.attachments.count) 出处App=\(record.app == nil ? "无" : "有") 网页=\(record.url == nil ? "无" : "有") 刚复制过大=\(draft.imageTooLarge ? "是" : "否")")
            Telemetry.shared.markActive(via: .use)
            Telemetry.shared.track(.noteSaved(via: via, hasAttachment: !record.attachments.isEmpty))
            Telemetry.shared.track(.itemWritten(kind: .note, hasURL: record.url != nil))
            notice(draft.imageTooLarge ? L("已记下（图片超过 20 MB，没带上）") : L("已记下"), closeAfter: 1.5)
        } catch {
            Log.error("items", "笔记没存上 \(error)")
            notice(L("没记上，请再试一次"), closeAfter: 2.5)
        }
    }

    /// 剪贴板里 2 分钟内的东西：文字优先，其次图片（存成 PNG）。隐藏标记 / 密码类内容当没有。读通用剪贴板只发生在用户按 ⌥回车这一刻。
    private func readRecentClipboard() -> RecentClipboard {
        let now = Date()
        clipClock.observe(changeCount: NSPasteboard.general.changeCount, at: now)
        guard QuickNote.isFresh(changedAt: clipClock.changedAt, now: now) else { return .none }
        let pb = NSPasteboard.general
        if ClipPrivacy.isConcealed(types: clipPasteboard.typeNames()) { return .none }
        if let t = clipPasteboard.plainText(), !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .text(t) }
        if let png = pb.data(forType: .png) { return .image(png) }
        if let tiff = pb.data(forType: .tiff), let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) { return .image(png) }
        return .none
    }

    /// 打开笔记小窗（笔记 / 摘录）：可编辑、复制、删除，失焦即存
    private func openNote(id: String, anchor: NSPoint) {
        guard let item = try? store.items.item(id: id) else { return }
        let w = ItemWindowModel(item: item)
        let attachments = AttachmentStore(root: store.items.baseDirectory)
        w.attachmentURL = { attachments.url(for: $0) }
        w.onSave = { [weak self] id, text in
            _ = try? self?.store.items.updateText(id: id, text: text)
            Log.info("items", "笔记已修改 字数=\(text.count)")
        }
        w.onDelete = { [weak self] id in
            self?.store.deleteItem(id: id)
            Log.info("items", "笔记已删除")
            self?.panel.close(reason: "note-deleted")
        }
        w.onCopy = { [weak self] text in if item.kind == .note { self?.writeMarkdown(text) } else { self?.clipPasteboard.writeText(text, own: true) } }
        w.onOpenAttachment = { NSWorkspace.shared.open(attachments.url(for: $0)) }
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.itemWindow = w
        model.mode = .item
        barFlow = false
        panel.show(model: model, near: anchor)
        Log.info("items", "笔记小窗已打开 类别=\(item.kind.rawValue) 附件=\(item.attachments.count)")
    }

    /// 剪贴板条目的网页出处：来源是浏览器 / 微信时后台读它前台窗口的标题和链接，超时 300 ms 就只记 App。
    /// 无痕窗口、敏感内容、「不弹小条的 App」不记（复用「刚才看的那页」的同一套判断）。
    func readPageForClip(app: String?, done: @escaping @Sendable (PageRef?) -> Void) {
        guard let app, RecentPageTracker.isSource(app), let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier == app, front.processIdentifier != getpid() else { done(nil); return }
        let once = OnceCallback(done)
        let excluded = Set(BarSettings().excluded)
        DispatchQueue.global(qos: .utility).async {
            let snap = SelectionReader.pageSnapshot(of: front)
            var tracker = RecentPageTracker()
            let verdict = tracker.record(app: app, windowTitle: snap.windowTitle, pageTitle: snap.title, url: snap.url, excludedApps: excluded, at: Date())
            once.fire(verdict == .recorded ? tracker.latest.map { PageRef(title: $0.title, url: $0.url) } : nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { once.fire(nil) }
    }

    /// 刚复制的东西上的动作：和选中文字走同一套（入库、记选择、执行）；「更多动作」展开完整列表
    private func runClipAction(_ action: ActionID?, text: String, anchor: NSPoint, more: Bool) {
        let config = actionStore.load().gatingTransforms(loaded: ToolPluginStore().enabled)
        let request = SelectRequest(text: text, app: nil, url: nil, dry: false, source: "entry")
        guard let (id, ranking) = record(request, config: config) else { return }
        let model = makeModel(request, ranking: ranking, id: id, config: config)
        if more {
            panel.show(model: model, near: anchor)
            return
        }
        guard let action else { return }
        let rank = (ranking.firstIndex(of: action) ?? 0) + 1
        try? store.markChosen(id: id, action: action, rank: rank)
        trackChosen(action, from: .panel, rank: rank, request: request, config: config)
        onStatsChanged?()
        if action == .ask || action == .translate {
            perform(action, request: request, recordID: id, model: model)
            panel.show(model: model, near: anchor)
        } else {
            perform(action, request: request, recordID: id, model: model)
        }
    }

    private func webAction(_ cmd: EntryRow.Command, url: String, title: String?) {
        let label = title ?? URL(string: url)?.host ?? url
        switch cmd {
        case .pageFlomo:
            let dry = flomoDry
            notice(dry ? L("flomo（dry-run，未发送）…") : L("正在记到 flomo…"), closeAfter: 30)
            Task { [weak self] in
                let result = await FlomoClient(dry: dry).send(text: label, app: nil, url: url, title: nil)
                switch result {
                case .sent: self?.trackResult(.flomo, ok: true); self?.notice(L("已记到 flomo"))
                case .dryRun: self?.notice(L("dry-run：已构造 flomo 内容，没有发送"))
                case .failed(let why, let reason): self?.trackResult(.flomo, ok: false, reason: reason); self?.notice(reason == .notConnected ? why : L("flomo 失败：%@", why), closeAfter: reason == .notConnected ? 6 : 4)
                }
            }
        case .pageNotes:
            notice(L("正在写入备忘录…"), closeAfter: 30)
            Task { [weak self] in
                guard let self else { return }
                switch await NotesAutomation.save(text: label, source: "🔗 " + url) {
                case .saved: self.trackResult(.notes, ok: true); self.notice(L("已存入备忘录"))
                case .notConnected: self.trackResult(.notes, ok: false, reason: .notConnected); self.notice(L("还没连接备忘录：到 Zapthen 设置 → 动作 →「记到哪里」，点备忘录那一行的「连接」"), closeAfter: 6)
                case .denied: self.trackResult(.notes, ok: false, reason: .denied); self.notice(L("备忘录的自动化权限被关掉了：到 系统设置 → 隐私与安全性 → 自动化，打开 Zapthen 下的「备忘录」"), closeAfter: 7)
                case .failed(let why): self.trackResult(.notes, ok: false, reason: .unavailable); self.notice(L("写入备忘录失败：%@", why), closeAfter: 5)
                }
            }
        case .pageMarkdownLink:
            guard let clip = RichClip.pageLink(title: title, url: url) else { return }
            clipPasteboard.writeText(clip.markdown, own: false)
            notice(L("已复制 Markdown 链接"))
        case .pageOpenIn(let bundleID):
            panel.close(reason: "action-opened")
            guard let target = URL(string: url), let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.open([target], withApplicationAt: appURL, configuration: config)
        default: break
        }
    }

    private func fileAction(_ cmd: EntryRow.Command, path: String) {
        let name = (path as NSString).lastPathComponent
        switch cmd {
        case .fileCopyPath:
            clipPasteboard.writeText(path, own: false)
            notice(L("已复制路径"))
        case .fileReveal:
            panel.close(reason: "action-opened")
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        case .fileFlomo:
            let dry = flomoDry
            notice(dry ? L("flomo（dry-run，未发送）…") : L("正在记到 flomo…"), closeAfter: 30)
            Task { [weak self] in
                let result = await FlomoClient(dry: dry).send(text: name + "\n" + path, app: nil, url: nil)
                switch result {
                case .sent: self?.trackResult(.flomo, ok: true); self?.notice(L("已记到 flomo"))
                case .dryRun: self?.notice(L("dry-run：已构造 flomo 内容，没有发送"))
                case .failed(let why, let reason): self?.trackResult(.flomo, ok: false, reason: reason); self?.notice(reason == .notConnected ? why : L("flomo 失败：%@", why), closeAfter: reason == .notConnected ? 6 : 4)
                }
            }
        case .fileNotes:
            notice(L("正在写入备忘录…"), closeAfter: 30)
            Task { [weak self] in
                guard let self else { return }
                switch await NotesAutomation.save(text: name, source: path) {
                case .saved: self.trackResult(.notes, ok: true); self.notice(L("已存入备忘录"))
                case .notConnected: self.trackResult(.notes, ok: false, reason: .notConnected); self.notice(L("还没连接备忘录：到 Zapthen 设置 → 动作 →「记到哪里」，点备忘录那一行的「连接」"), closeAfter: 6)
                case .denied: self.trackResult(.notes, ok: false, reason: .denied); self.notice(L("备忘录的自动化权限被关掉了：到 系统设置 → 隐私与安全性 → 自动化，打开 Zapthen 下的「备忘录」"), closeAfter: 7)
                case .failed(let why): self.trackResult(.notes, ok: false, reason: .unavailable); self.notice(L("写入备忘录失败：%@", why), closeAfter: 5)
                }
            }
        default: break
        }
    }

    func openPinned(_ entry: PinnedEntry) {
        switch entry.kind {
        case .app:
            guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: entry.value) else { showMessage(L("没有找到这个 App")); return }
            NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
        case .url, .shortcut:
            guard let url = entry.openURL, NSWorkspace.shared.urlForApplication(toOpen: url) != nil else { showMessage(L("打不开这个链接")); return }
            NSWorkspace.shared.open(url)
        case .feature:
            // 0.30.0：Zapthen 自己的功能 = 注册表里的同一条命令（和按它的快捷键一样）
            guard let command = PinnedFeature.command(for: entry, ctx: ShortcutCenter.shared.context()) else { showMessage(L("这个功能还没加载")); return }
            CommandTable.shared.run(command.action, via: .pinned)
        }
    }

    // MARK: 卡 17：开发者小工具、二维码、计算稿纸、结束进程

    private func toolAnchor() -> NSPoint { panel.isVisible ? panel.anchorPoint : (barAnchor == .zero ? NSEvent.mouseLocation : barAnchor) }

    private func presentTool(_ result: ToolResultModel) {
        let anchor = toolAnchor()
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.toolResult = result
        model.mode = .tool
        panel.show(model: model, near: anchor)
        panel.scheduleClose(after: 120)
    }

    private func runTool(_ kind: DevToolKind, request: SelectRequest) {
        Telemetry.shared.track(.devtoolAction(kind: kind))
        if kind == .qrCode { showQR(text: request.text); return }
        guard let out = DevToolRunner.run(kind, text: request.text) else {
            notice(L("这段内容没法这样处理"), closeAfter: 2.5)
            return
        }
        let result = ToolResultModel(title: kind.title, symbol: kind.symbol, body: .text(out.primary, detail: out.detail))
        var buttons = [ToolResultModel.Button(id: "copy", title: L("复制"), symbol: "doc.on.doc", primary: true) { [weak self, weak result] in
            self?.clipPasteboard.writeText(out.primary, own: false)
            result?.showFlash(L("已复制"))
        }]
        if request.editable && out.replaceable {
            buttons.append(ToolResultModel.Button(id: "replace", title: L("替换"), symbol: "arrow.left.arrow.right") { [weak self] in
                self?.replaceSelection(with: out.primary, app: request.app)
            })
        }
        result.buttons = buttons
        presentTool(result)
    }

    /// 替换选区：结果先写进剪贴板（自有标记，不进历史），再按来源 App 的「编辑 → 粘贴」菜单项。不合成按键。
    private func replaceSelection(with text: String, app: String?) {
        panel.close(reason: "action-opened")
        clipPasteboard.writeText(text, own: true)
        switch SelectionReader.performEdit(.paste, bundleID: app) {
        case .done: break
        case .disabled: showMessage(L("这里不能粘贴，已放进剪贴板"))
        case .notFound: showMessage(L("没有找到这个 App 的「编辑」菜单，内容已放进剪贴板"))
        }
    }

    private func showQR(text: String) {
        guard let png = QRCodeTool.generate(text) else { notice(L("文字太长，生成不了二维码"), closeAfter: 3); return }
        Telemetry.shared.track(.qr(op: .gen))
        let result = ToolResultModel(title: L("生成二维码"), symbol: "qrcode", body: .image(png, caption: QuickNote.preview(text, limit: 40)), iconID: "tool.qr")
        result.buttons = [
            ToolResultModel.Button(id: "copy", title: L("复制图片"), symbol: "doc.on.doc", primary: true) { [weak self, weak result] in
                self?.clipPasteboard.writeImage(png, type: ClipImageType.png.rawValue, own: false)
                Telemetry.shared.track(.qr(op: .genCopy))
                result?.showFlash(L("已复制"))
            },
            ToolResultModel.Button(id: "save", title: L("存到下载"), symbol: "arrow.down.circle") { [weak result] in
                let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
                let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSHomeDirectory() + "/Downloads")
                let url = dir.appendingPathComponent("Zapthen-QR-\(f.string(from: Date())).png")
                do {
                    try png.write(to: url, options: .withoutOverwriting)
                    Telemetry.shared.track(.qr(op: .genSave))
                    result?.showFlash(L("已存到下载"))
                } catch { result?.showFlash(L("没存上，请再试一次")) }
            },
        ]
        presentTool(result)
    }

    /// 粘贴列表 / 剪贴板窗口里图片上识别出的二维码：found 记一次，copy 复制内容，open 用默认浏览器打开（只放行 http / https）
    private func qrAction(_ action: QRAction, _ text: String, closesPanel: Bool) {
        switch action {
        case .found: Telemetry.shared.track(.qr(op: .decode))
        case .copy:
            clipPasteboard.writeText(text, own: false)
            Telemetry.shared.track(.qr(op: .decodeCopy))
            if closesPanel { panel.close(reason: "action-opened"); showMessage(L("已复制")) }
        case .open:
            guard let url = QRCodeTool.openableURL(text) else { return }
            Telemetry.shared.track(.qr(op: .decodeOpen))
            if closesPanel { panel.close(reason: "action-opened") }
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: 截图与文字识别（0.22.0）

    private var screenshotRunning = false
    /// 最近一次截图的 PNG（小条上「记成笔记 / 存成文件 / 识别文字」用）；小条消失后清掉
    private var lastShotPNG: Data?
    private var shotBarToken = 0

    /// 把屏幕上框选的一块放进剪贴板（系统自带的交互截图）。设置里没打开截图就什么也不做。
    /// pasteInto：从粘贴列表来的，截完直接贴回刚才的输入框（目标 App 的 bundle id）。
    func takeScreenshot(via: TelemetryEvent.ScreenshotVia, pasteInto targetApp: String? = nil) {
        guard BarSettings().screenshotEnabled, !screenshotRunning else { return }
        hideBar()
        // 屏幕录制权限走统一的引导（拉起正确面板、引导窗、授权后自动继续）；系统的截图进程认 Zapthen 这个「责任进程」的授权
        PermissionGuideController.shared.ensure(.screenRecording, reason: L("把屏幕上框选的一块放进剪贴板"), onGranted: { [weak self] in
            self?.runCapture(via: via, targetApp: targetApp)
        }, onSkipped: {})
    }

    private func runCapture(via: TelemetryEvent.ScreenshotVia, targetApp: String?) {
        screenshotRunning = true
        let before = NSPasteboard.general.changeCount
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ScreenshotCapture.executable)
        p.arguments = ScreenshotCapture.arguments
        p.terminationHandler = { [weak self] proc in
            let status = proc.terminationStatus
            DispatchQueue.main.async {
                guard let self else { return }
                self.screenshotRunning = false
                let outcome = ScreenshotCapture.outcome(exitStatus: status, changeCountBefore: before, changeCountAfter: NSPasteboard.general.changeCount)
                self.screenshotFinished(outcome, via: via, targetApp: targetApp)
            }
        }
        do { try p.run(); Log.info("screenshot", "截图已开始 入口=\(via.rawValue)") } catch {
            screenshotRunning = false
            Log.error("screenshot", "截图进程没起来 \(error.localizedDescription)")
            showMessage(L("没能开始截图，请再试一次"))
        }
    }

    private func screenshotFinished(_ outcome: ScreenshotCapture.Outcome, via: TelemetryEvent.ScreenshotVia, targetApp: String?) {
        switch outcome {
        case .cancelled: Log.info("screenshot", "截图取消（没有框选）")
        case .failed: Log.error("screenshot", "截图进程异常退出"); showMessage(L("截图没成功，请再试一次"))
        case .captured:
            Log.info("screenshot", "截图完成 入口=\(via.rawValue)")
            Telemetry.shared.markActive(via: .use)
            Telemetry.shared.track(.screenshotTaken(via: via))
            lastShotPNG = Self.pasteboardPNG()
            let point = NSEvent.mouseLocation
            if let targetApp {
                // 从粘贴列表来的：图已在剪贴板里，直接贴回原来的输入框
                switch SelectionReader.performEdit(.paste, bundleID: targetApp) {
                case .done: break
                case .disabled: showMessage(L("这里不能粘贴，图已放进剪贴板"))
                case .notFound: showMessage(L("没有找到这个 App 的「编辑」菜单，图已放进剪贴板"))
                }
            }
            showScreenshotBar(at: point)
        }
    }

    /// 通用剪贴板里的图 → PNG 数据（截图刚写进去）
    nonisolated static func pasteboardPNG(_ pb: NSPasteboard = .general) -> Data? {
        if let d = pb.data(forType: .png) { return d }
        if let t = pb.data(forType: .tiff), let rep = NSBitmapImageRep(data: t) { return rep.representation(using: .png, properties: [:]) }
        return nil
    }

    /// 截完鼠标旁边的小条：识别文字 / 记成笔记 / 存成文件。不点 8 秒后自己消失，图已经在剪贴板里
    private func showScreenshotBar(at point: NSPoint) {
        guard lastShotPNG != nil else { return }
        let actions = ScreenshotBarAction.available(ocrLoaded: ToolPluginStore().isEnabled(.ocr))
        let model = BarModel(items: actions.map { BarItem(action: ActionID(rawValue: $0.rawValue), label: $0.label, symbol: $0.symbol) })
        model.showsLabels = true
        model.onChoose = { [weak self] i in
            guard let self, actions.indices.contains(i) else { return }
            self.screenshotBarChosen(actions[i], anchor: point)
        }
        panel.close(reason: "bar-shown")
        bar.show(model: model, down: point, up: point)
        onExternalBarShown?()
        shotBarToken += 1
        let token = shotBarToken
        DispatchQueue.main.asyncAfter(deadline: .now() + ScreenshotBarAction.lifetime) { [weak self] in
            guard let self, self.shotBarToken == token, self.lastShotPNG != nil else { return }
            self.bar.hide(); self.onBarGone?(); self.lastShotPNG = nil
        }
    }

    private func screenshotBarChosen(_ action: ScreenshotBarAction, anchor: NSPoint) {
        guard let png = lastShotPNG else { return }
        bar.hide()
        onBarGone?()
        shotBarToken += 1
        lastShotPNG = nil
        barAnchor = anchor
        barFlow = true
        Telemetry.shared.markActive(via: .use)
        switch action {
        case .recognizeText:
            if let src = CGImageSourceCreateWithData(png as CFData, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                recognizeImages([(L("截图"), img)], source: .screenshot, anchor: anchor)
            } else { notice(L("没读到这张截图"), closeAfter: 2.5) }
        case .saveNote:
            let f = DateFormatter(); f.locale = Locale(identifier: Localizer.effectiveLanguage); f.setLocalizedDateFormatFromTemplate("MdHmm")
            do {
                _ = try store.saveNote(NoteDraft(text: L("截图") + " " + f.string(from: Date()), image: png), app: nil, page: nil)
                Telemetry.shared.track(.itemWritten(kind: .note, hasURL: false))
                notice(L("已记成笔记"), closeAfter: 1.5)
            } catch { notice(L("没记上，请再试一次"), closeAfter: 2.5) }
        case .saveFile:
            let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSHomeDirectory() + "/Downloads")
            let url = ScreenshotCapture.fileURL(in: dir, now: Date())
            do { try png.write(to: url, options: .withoutOverwriting); notice(L("已存到下载"), closeAfter: 2) } catch { notice(L("没存上，请再试一次"), closeAfter: 2.5) }
        }
    }

    /// 面板里打「识别文字」：识别剪贴板里那张图
    func recognizeClipboardImage() {
        guard let img = ImageText.image() else { showMessage(L("剪贴板里没有图片，先截一张或复制一张")); return }
        let anchor = NSEvent.mouseLocation
        barAnchor = anchor
        barFlow = true
        recognizeImages([(L("剪贴板里的图"), img)], source: .clipboard, anchor: anchor)
    }

    /// 本机 Vision 识别（中英、简繁，不联网），结果面板：复制 / 记成笔记。遥测只记来源和成功与否
    func recognizeImages(_ images: [(name: String, image: CGImage)], source: TelemetryEvent.OCRSource, anchor: NSPoint) {
        guard !images.isEmpty else { notice(L("没读到图片"), closeAfter: 2.5); return }
        barAnchor = anchor
        barFlow = true
        notice(L("正在识别文字…"), closeAfter: 30)
        Task { @MainActor [weak self] in
            var parts: [(name: String, text: String)] = []
            var allOK = true
            for item in images {
                let r = await ImageText.recognizeResult(item.image)
                if !r.ok { allOK = false }
                parts.append((item.name, r.text.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
            guard let self else { return }
            let text = ImageText.combine(parts)
            Telemetry.shared.track(.ocrRun(source: source, result: allOK ? .ok : .fail))
            Log.info("ocr", "文字识别 来源=\(source.rawValue) 图=\(images.count) 结果=\(allOK ? (text.isEmpty ? "没有文字" : "有文字") : "失败")")
            guard !text.isEmpty else { self.notice(allOK ? L("这张图上没有识别出文字") : L("识别失败，请再试一次"), closeAfter: 3); return }
            let result = ToolResultModel(title: L("识别出的文字"), symbol: "text.viewfinder", body: .text(text, detail: nil), iconID: "tool.ocr")
            result.buttons = [
                ToolResultModel.Button(id: "copy", title: L("复制"), symbol: "doc.on.doc", primary: true) { [weak self, weak result] in
                    self?.clipPasteboard.writeText(text, own: false)
                    result?.showFlash(L("已复制"))
                },
                ToolResultModel.Button(id: "note", title: L("记成笔记"), symbol: "note.text") { [weak self, weak result] in
                    do { _ = try self?.store.saveNote(NoteDraft(text: text), app: nil, page: nil); Telemetry.shared.track(.itemWritten(kind: .note, hasURL: false)); result?.showFlash(L("已记成笔记")) }
                    catch { result?.showFlash(L("没记上，请再试一次")) }
                },
            ]
            self.presentTool(result)
        }
    }

    // MARK: 小工具（0.20.0）

    /// 汇率与节假日：启动时挂上缓存目录，之后每次出面板 / 开窗口检查一次，距上次成功不到 20 小时就不拉。全在后台，失败不提示。
    /// 0.54.0：工具与模块的装配分成一步一步（`LaunchPlan`），每步之间让出主线程。顺序不变：注册都在 hooks.start() 之前
    func toolsDataSteps() -> [LaunchPlan.Step] {
        var out: [LaunchPlan.Step] = []
        func add(_ name: String, _ run: @escaping @MainActor () -> Void) { out.append((name, run)) }
        let hooks = PluginHooks.shared
        let search = SearchModule.shared
        add("tools_data") { [self] in
        ToolsDataService.shared.attach(directory: store.items.baseDirectory.appendingPathComponent("ToolsData", isDirectory: true))
        refreshToolsData()
        }
        add("mod_schedule") { [self] in
        // 0.37.0：健康与日程模块（护眼 / 休息 / 下班 / 倒数日 / 下一场会）在底座上的注册；要在 hooks.start() 之前
        CalendarAgendaService.shared.source = EventKitAgendaSource()
        ScheduleModule.openSettings = { [weak self] in self?.onOpenSettings?(.tools, nil) }
        ScheduleModule.showMessage = { [weak self] in self?.showMessage($0) }
        ScheduleModule.install()
        }
        add("mod_web") { [self] in
        // 0.39.0：网站面板在底座上的注册（小窗、命令、口令、释放订阅、下载通知）；要在 hooks.start() 之前
        WebPanelModule.openSettings = { [weak self] in self?.onOpenSettings?(.tools, nil) }
        // 0.43.0：工具生命周期约定——四处入口（列表、结果行、小窗齿轮、口令 / 设置搜索）都从这里进同一个设置详情页
        ToolSettingsRoute.openWindow = { [weak self] focus in self?.onOpenSettings?(.tools, focus) }
        ToolSettingsRoute.install()
        FallbackSearch.install(openSettings: { [weak self] in self?.onOpenSettings?(.panel, SettingsFocus.fallbackGroup) })
        WebPanelModule.showMessage = { [weak self] in self?.showMessage($0) }
        WebPanelModule.install()
        }
        add("mod_text") { [self] in
        // 0.41.0：文本变换（繁简 / 拼音 / 密码）、取色、钉在屏幕上在底座上的注册；要在 hooks.start() 之前
        TextToolsModule.writeText = { [weak self] text, secret in self?.clipPasteboard.writeText(text, own: secret) }
        TextToolsModule.showMessage = { [weak self] in self?.showMessage($0) }
        TextToolsModule.install()
        ColorToolModule.present = { [weak self] in self?.presentTool($0) }
        ColorToolModule.copyText = { [weak self] in self?.clipPasteboard.writeText($0, own: false) }
        ColorToolModule.showMessage = { [weak self] in self?.showMessage($0) }
        ColorToolModule.install()
        PinModule.latestClip = { [weak self] in self?.latestPinContent() }
        PinModule.showMessage = { [weak self] in self?.showMessage($0) }
        PinModule.install()
        }
        add("mod_hooks") { [self] in
        // 0.36.0：插件加载 / 卸载各自注册钩子（原先是这里对 .zapthenToolPluginsDidChange 手写的 if 链）；加载状态变了之后调度器自动重新排计划
        // 刚加载了「汇率换算」等：马上拉一次；关掉就什么也不发生（refreshIfDue 自己看开关）
        for p in StandardTicks.dataPlugins { hooks.register(PluginHook(plugin: p, onLoad: { [weak self] in self?.refreshToolsData() })) }
        // 0.23.0：把「计时器」卸载了：菜单栏上的读数也一起消失
        hooks.register(PluginHook(plugin: .timer, onLoad: { ReminderCenter.shared.refresh() }, onUnload: { [weak self] in self?.timerController.stop(); ReminderCenter.shared.refresh() }))
        // 0.24.0：把「防休眠」卸载了：马上放开，菜单栏上的杯子也消失
        hooks.register(PluginHook(plugin: .keepAwake, onUnload: { [weak self] in self?.keepAwakeController.stop() }))
        // 0.31.0：健康提醒加载 / 卸载：菜单栏下拉里那一节、首页那一行随之出现或消失
        hooks.register(PluginHook(plugin: .health, onLoad: { ReminderCenter.shared.refresh() }, onUnload: { ReminderCenter.shared.refresh() }))
        }
        add("mod_menubar") { [self] in
        // 0.55.0：菜单栏收纳（要在 hooks.start() 之前登记）
        CommandTable.shared.register(CommandSpec(id: MenuBarTidy.toggleCommandID, title: { [weak self] in (self?.menuBarTidy.isCollapsed ?? false) ? L("放出菜单栏图标") : L("收起菜单栏图标") }, symbol: "menubar.rectangle", plugin: .menuBarTidy,
                                                 panelKeywords: MenuBarTidy.panelKeywords, inMenu: true) { [weak self] _ in self?.menuBarTidy.toggle() })
        PluginHooks.shared.register(PluginHook(plugin: .menuBarTidy, onStart: { [weak self] in self?.menuBarTidy.start() },
                                               onLoad: { [weak self] in
                                                   self?.menuBarTidy.start()
                                                   self?.showMessage(self?.menuBarTidy.usesList == true ? L("在设置的「菜单栏」页选要收起的图标，点菜单栏上的 » 收起") : L("按住 ⌘ 把图标拖到细线左边，点细线就能收起"))
                                               }, onUnload: { [weak self] in self?.menuBarTidy.stop() }))
        }
        add("mod_quotes") { [self] in
        // 0.38.0：行情——面板口令、命令、菜单价格节、轮询订阅、插件钩子都在 QuoteModule 里注册（要在 hooks.start() 之前）
        QuoteModule.shared.install(message: { [weak self] in self?.showMessage($0) }, openPanel: { [weak self] in self?.tryPanel($0) })
        }
        add("mod_system") { [self] in
        // 0.40.0：系统包与读数——开关命令、面板口令、菜单节、读数、麦克风红点、菜单栏读数都在 SystemModule 里注册（要在 hooks.start() 之前）
        let system = SystemModule.shared
        system.message = { [weak self] in self?.showMessage($0) }
        system.openSettings = { [weak self] focus in self?.onOpenSettings?(.tools, focus) }
        system.openPanel = { [weak self] in self?.tryPanel($0) }
        system.dotChanged = { [weak self] in self?.onStatusDotChanged?() }
        system.timerText = { [weak self] in self?.timerController.readoutText() }
        system.keepAwakeText = { [weak self] in self?.keepAwakeController.readoutText() }
        system.barChanged = { [weak self] layout in
            self?.timerController.syncItem()
            self?.keepAwakeController.syncItem()
            self?.onBarReadoutChanged?(layout)
        }
        system.install(port: SystemLive(), meters: MetersLive())
        }
        add("mod_daily") { [self] in
        // 0.42.0：每日一点——口令、命令、读数、插件钩子都在 DailyModule 里注册（要在 hooks.start() 之前）；内容槽在插件加载后才构造
        let daily = DailyModule.shared
        daily.message = { [weak self] in self?.showMessage($0) }
        daily.copyText = { [weak self] in self?.clipPasteboard.writeText($0, own: false) }
        daily.saveNote = { [weak self] text in
            guard let self, (try? self.store.saveNote(NoteDraft(text: text), app: nil, page: nil)) != nil else { return false }
            Telemetry.shared.track(.itemWritten(kind: .note, hasURL: false))
            return true
        }
        daily.install()
        }
        add("mod_net") { [self] in
        // 0.44.0：网络小工具——口令、原地命令、命令、关注域名的每日订阅、设置块都在 NetModule 里登记（要在 hooks.start() 之前）
        NetModule.shared.install(message: { [weak self] in self?.showMessage($0) }, openPanel: { [weak self] in self?.tryPanel($0) },
                                 copyText: { [weak self] in self?.clipPasteboard.writeText($0, own: false) })
        }
        add("mod_search") { [self] in
        // 0.44.0：搜索来源（本机文件 / 最近项目 / 邮件）——口令、范围前缀、命令、设置块都在 SearchModule 里登记；来源只在打字时被问，没有常驻扫描
        search.showMessage = { [weak self] in self?.showMessage($0) }
        search.openProject = { [weak self] in self?.openProjectInEditor($0) }
        search.authorizeFiles = { done in
            OptionalPermissions.shared.use(.files) { ok in SearchAccess.filesGranted = ok; done(ok) }
        }
        search.requestFullDisk = {
            PermissionGuideController.shared.ensure(.fullDiskAccess, reason: L("搜系统邮件的主题和发件人"), onGranted: { SearchAccess.fullDiskGranted = true }, onSkipped: {})
        }
        search.openPanel = { [weak self] in self?.tryPanel($0) }        // 0.49.0：口令 / 绑键 / 菜单执行「搜文件」时，面板没开就叫出来并进入文件范围
        }
        add("mod_packs") { [self] in
        // 0.53.0（卡 56）：在线工具包（趣味与在线小工具）——口令、命令、实时卡、读数、取目录、设置块都在 PackModule 里登记（要在 hooks.start() 之前）
        let packs = PackModule.shared
        packs.message = { [weak self] in self?.showMessage($0) }
        packs.copyText = { [weak self] in self?.clipPasteboard.writeText($0, own: false) }
        packs.copyImage = { [weak self] in self?.clipPasteboard.writeImage($0, type: ClipImageType.png.rawValue, own: false) }
        packs.saveImage = { data, name in
            guard let dir = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first else { return nil }
            let url = dir.appendingPathComponent(name)
            return (try? data.write(to: url, options: .atomic)) != nil ? url : nil
        }
        packs.openToolsWindow = { [weak self] id in
            self?.openTools(nil)
            self?.toolsWindow?.model.selectPack(id)
        }
        packs.install(library: PackLibrary(seedDirectory: Bundle.main.resourceURL?.appendingPathComponent("Packs", isDirectory: true),
                                           appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"))
        search.install()
        SearchModule.seedFilesTile()                                      // 0.49.0：首页网格默认放一格「搜文件」（只放一次，用户移走后不再放回）
        OptionalPermissions.shared.refresh([.files]) { _, s in SearchAccess.filesGranted = (s == .granted) }
        }
        add("hooks_start") { [self] in
        hooks.start()
        }
        add("ticks") { [self] in
        // 0.36.0：计时器 / 防休眠 / 提醒 / 汇率节假日的周期性工作都是统一调度里的订阅，不再各开一个 Timer
        StandardTicks.install(on: .shared, reminders: ReminderCenter.shared, hooks: .init(
            timerActive: { [weak self] in self?.timerController.current != nil },
            timerTick: { [weak self] in self?.timerController.tick() },
            keepAwakeActive: { [weak self] in self?.keepAwakeController.isOn ?? false },
            keepAwakeTick: { [weak self] in self?.keepAwakeController.scheduledTick() },
            reminderTick: { [weak self] in self?.reminderController.tick() },
            refreshData: { [weak self] in self?.refreshToolsData() }))
        timerController.restore()
        }
        add("reminders") { [self] in
        reminderController.start()
        // 0.37.0：日历读取的授权状态（只读，不弹窗）——启动时读一次，给了就马上读一遍日程、让日程订阅排上计划
        OptionalPermissions.shared.refresh([.calendarRead]) { _, s in
            if s == .granted { CalendarAgendaService.shared.refresh() }
            TickScheduler.shared.poke()
        }
        }
        return out
    }

    /// 0.40.0：主图标圆点（麦克风已静音）、菜单栏读数项：由 AppDelegate 接
    var onStatusDotChanged: (() -> Void)?
    var onBarReadoutChanged: ((BarLayout?) -> Void)?

    /// 0.31.0：健康提醒与一次性提醒（15 秒一次的 tick、通知、睡眠 / 锁屏信号）
    let reminderController = ReminderController()

    /// 0.23.0：计时器（菜单栏读数 + 无声通知）
    let timerController = TimerController()

    func refreshToolsData() {
        // 只有对应的小工具加载了才联网（汇率要「汇率换算」，节假日要「节假日与农历」或「日期计算」）；一个都没加载就一个请求不发
        ToolsDataService.shared.refreshIfDue(enabled: ToolPluginStore().enabled, onRates: { result, source in
            Task { @MainActor in
                Telemetry.shared.track(.ratesFetch(result: result, source: source))
                Log.info("tools", "汇率更新 \(result.rawValue) 来源=\(source)")
            }
        })
    }

    /// 0.22.0 H6：打开小工具窗口之前的前台 App（⌘回车把答案贴回去）
    private var toolsReturnApp: String?

    /// ⌘回车：答案写进剪贴板、关窗、回到刚才的 App，用它「编辑 → 粘贴」菜单项贴进去
    private func toolsPasteBack(_ text: String) {
        let target = toolsReturnApp
        toolsWindow?.hide()
        if let id = target, let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first { app.activate() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.pasteIntoTarget(text, targetApp: target, source: .tool, rank: 0)
        }
    }

    func openToolsFromMenu() { openTools(nil) }
    func retitleTools() { toolsWindow?.retitle() }

    /// 打开「小工具」窗口。tool = nil 停在上次用的那个；values 是面板里一句话解析出来的预填值；seed 放进自由计算的第一行
    func openTools(_ tool: ToolID?, values: [String: String]? = nil, seed: String? = nil) {
        let openStarted = Date()
        let firstOpen = toolsWindow == nil
        if toolsWindow == nil {
            let pad = CalcPadModel()
            pad.onCopy = { [weak self] r in self?.clipPasteboard.writeText(r, own: false) }
            let model = ToolsWindowModel(calc: pad, plugins: .shared, context: { ToolContext.live() })
            model.onAddTools = { [weak self] in
                self?.onOpenSettings?(.tools, nil)
            }
            model.onCopy = { [weak self] r in self?.clipPasteboard.writeText(r, own: false) }
            model.onUse = { [weak self, weak model] tool, mode in
                Telemetry.shared.track(.toolUse(tool: tool, via: .window, mode: mode))
                if let model, model.selected == tool { self?.trackToolSpecific(tool, values: model.current, via: .window) }
            }
            model.onPasteBack = { [weak self] text in self?.toolsPasteBack(text) }
            model.onQR = { [weak self] text in self?.showQR(text: text) }
            model.onHistoryUsed = { Telemetry.shared.track(.toolHistoryUsed(source: .windowMenu)) }
            model.onFavoriteSaved = { tool in Telemetry.shared.track(.toolFavoriteSaved(tool: tool, via: .window)) }
            model.onClose = { [weak self] in self?.toolsWindow?.hide() }
            model.onFilterUsed = { Telemetry.shared.track(.toolFilter(via: $0, surface: .window)) }
            toolsWindow = ToolsWindowController(model: model)
        }
        guard let w = toolsWindow else { return }
        let front = NSWorkspace.shared.frontmostApplication
        toolsReturnApp = front?.bundleIdentifier == Bundle.main.bundleIdentifier ? toolsReturnApp : front?.bundleIdentifier
        if let tool { w.model.open(tool, values: values, seed: seed) } else { w.model.reopen() }
        w.show()
        refreshToolsData()
        Telemetry.shared.markActive(via: .use)
        let openMs = Int(Date().timeIntervalSince(openStarted) * 1000)
        Telemetry.shared.track(.toolWindowTiming(first: firstOpen, ms: openMs))
        Log.info("tools", "小工具窗口已打开 工具=\(w.model.selected.rawValue) 预填=\(values == nil ? "无" : "有") 耗时=\(openMs)ms 本次运行第一次=\(firstOpen ? "是" : "否")")
    }

    /// 小工具结果行上 ⌘回车：把答案贴到前台 App 的输入框
    private func toolRowPaste(_ row: SearchRow, rank: Int, query: String) {
        guard let ctx = entryContext, case .toolResult(let tool, let answer, let values) = row.command else { return }
        ToolHistoryStore().record(tool, values: values)
        Telemetry.shared.markActive(via: .use)
        Telemetry.shared.track(.panelSearch(inputLength: query.count, kind: row.kind, rank: rank, commandDigit: false, via: entryVia))
        Telemetry.shared.track(.toolUse(tool: tool, via: .panel, mode: .nl))
        trackToolSpecific(tool, values: values, via: .panel)
        pasteIntoTarget(row.copyPlain ?? answer, targetApp: ctx.frontApp, source: .tool, rank: rank)
    }

    /// 0.22.0 H2：结果行上 ⌥回车（带单位）/ ⇧回车（算式 = 结果）
    private func toolRowCopy(_ row: SearchRow, variant: ToolCopyVariant, query: String) {
        let text: String?
        switch variant {
        case .plain: text = row.copyPlain
        case .withUnit: text = row.copyWithUnit
        case .equation: text = row.copyEquation
        }
        guard let text else { return }
        Telemetry.shared.markActive(via: .use)
        clipPasteboard.writeText(text, own: false)
        panel.close(reason: "action-opened")
        if case .toolResult(let tool, _, let values) = row.command {
            ToolHistoryStore().record(tool, values: values)
            Telemetry.shared.track(.toolUse(tool: tool, via: .panel, mode: .nl))
            trackToolSpecific(tool, values: values, via: .panel)
        }
    }

    /// 0.23.0：随机 / 字数统计各记一条只含类型的事件（不含范围、选项、文字与结果）
    private func trackToolSpecific(_ tool: ToolID, values: [String: String], via: TelemetryEvent.ToolVia) {
        switch tool {
        case .random: Telemetry.shared.track(.randomUsed(kind: TelemetryEvent.RandomKind(rawValue: values["kind"] ?? "number") ?? .number))
        case .wordcount: Telemetry.shared.track(.wordCountUsed(via: via))
        case .dev: if let t = DevToolTelemetry.type(of: values) { Telemetry.shared.track(.devtoolUsed(type: t, via: via)) }
        default: break
        }
    }

    /// 0.23.0 A3：结果行上 ⌘D——存成「★ 常用」（名字自动取，窗口里可以改）
    private func toolRowSaveFavorite(_ row: SearchRow, rank: Int) {
        guard case .toolResult(let tool, _, let values) = row.command else { return }
        let ctx = ToolContext.live()
        let name = ToolEngine.compute(tool, values: values, ctx: ctx).map { ToolHistoryStore.defaultName(tool, $0) }
        let ok = ToolHistoryStore().addFavorite(tool, values: values, name: name)
        Telemetry.shared.markActive(via: .use)
        if ok { Telemetry.shared.track(.toolFavoriteSaved(tool: tool, via: .panel)) }
        panel.close(reason: "action-opened")
        showMessage(ok ? L("已存为常用，下次打开面板就在最上面") : L("常用最多存 %@ 个，先在窗口里删掉几个", String(ToolHistoryStore.favoriteLimit)))
    }

    /// 小工具结果行上 → / Tab：带着解析出的值展开到「小工具」窗口
    private func toolRowExpand(_ row: SearchRow, rank: Int) {
        guard case .toolResult(let tool, _, let values) = row.command else { return }
        Telemetry.shared.markActive(via: .use)
        panel.close(reason: "action-opened")
        openTools(tool, values: values)
    }

    nonisolated static func runningAppRefs() -> [RunningAppRef] {
        NSWorkspace.shared.runningApplications.compactMap { a in
            guard let name = a.localizedName, !a.isTerminated else { return nil }
            let file = a.bundleURL.map { ($0.lastPathComponent as NSString).deletingPathExtension }
            return RunningAppRef(pid: a.processIdentifier, bundleID: a.bundleIdentifier, name: name, isRegular: a.activationPolicy == .regular,
                                 otherNames: [file].compactMap { $0 }.filter { $0 != name })
        }
    }

    /// `lsof -nP -iTCP:<port> -sTCP:LISTEN -F pcu`：谁在监听这个端口。最多等 1.5 秒
    nonisolated static func lookupPort(_ port: Int) -> [PortProcess] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        p.arguments = ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN", "-F", "pcu"]
        let out = Pipe()
        p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        do { try p.run() } catch { return [] }
        if done.wait(timeout: .now() + 1.5) == .timedOut { p.terminate(); return [] }
        return LsofParser.parse(String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
    }

    private func quitApp(pid: Int32, name: String, force: Bool) {
        panel.close(reason: "action-opened")
        // 进程号可能已被别的 App 用掉：名字对不上就不动手
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated, app.localizedName == name else {
            Telemetry.shared.track(.kill(target: .app, force: force, result: .fail))
            showMessage(L("%@ 已经不在运行了", name))
            return
        }
        let ok = force ? app.forceTerminate() : app.terminate()
        Telemetry.shared.markActive(via: .use)
        Telemetry.shared.track(.kill(target: .app, force: force, result: ok ? .ok : .fail))
        Log.info("kill", "结束 App 强制=\(force ? "是" : "否") 结果=\(ok ? "已发出" : "失败")")
        showMessage(ok ? (force ? L("已强制退出 %@", name) : L("已请求 %@ 退出", name)) : L("没能结束 %@", name))
    }

    private func killPort(pid: Int32, command: String, port: Int) {
        panel.close(reason: "action-opened")
        let current = Self.lookupPort(port)
        guard current.contains(where: { $0.pid == pid && ProcessPolicy.isKillable($0, uid: getuid(), ownPID: getpid()) }) else {
            Telemetry.shared.track(.kill(target: .port, force: false, result: .fail))
            showMessage(L("端口 %@ 上的进程已经变了，没有结束任何东西", String(port)))
            return
        }
        let ok = Darwin.kill(pid, SIGTERM) == 0
        Telemetry.shared.markActive(via: .use)
        Telemetry.shared.track(.kill(target: .port, force: false, result: ok ? .ok : .fail))
        Log.info("kill", "结束端口进程 结果=\(ok ? "已发出" : "失败")")
        showMessage(ok ? L("已结束占用端口 %@ 的 %@", String(port), command) : L("没能结束 %@", command))
    }

    // MARK: 卡 17：访达图片、待办、书签

    private func runImageTool(_ op: ImageOperation, paths: [String]) {
        let urls = paths.map { URL(fileURLWithPath: $0) }
        guard !urls.isEmpty else { return }
        notice(L("正在处理 %lld 张图片…", urls.count), closeAfter: 120)
        Telemetry.shared.markActive(via: .use)
        Telemetry.shared.track(.imageTool(op: op.telemetry, count: urls.count))
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = ImageTools.run(urls, op: op)
            await MainActor.run {
                guard let self else { return }
                Log.info("image", "图片处理 张数=\(urls.count) 输出=\(result.outputs.count) 跳过=\(result.skipped) 失败=\(result.failed)")
                let outputs = result.outputs
                self.notice(ImageTools.summary(result), closeAfter: outputs.isEmpty ? 4 : 8,
                            action: outputs.isEmpty ? nil : NoticeAction(label: L("在访达中显示")) { NSWorkspace.shared.activateFileViewerSelecting(outputs) })
            }
        }
    }

    // MARK: 0.24.0 访达里选中的文件：PDF / 抠图 / 批量重命名

    let keepAwakeController = KeepAwakeController()
    let menuBarTidy = MenuBarTidyController()
    private let renameWindow = RenameWindowController()

    private func renameJournal() -> RenameJournal {
        RenameJournal(directory: store.items.baseDirectory.appendingPathComponent("FileTools", isDirectory: true))
    }

    private func runFileTool(_ op: FileOperation, paths: [String]) {
        let urls = paths.map { URL(fileURLWithPath: $0) }
        guard !urls.isEmpty else { return }
        switch op {
        case .rename:
            panel.close(reason: "action-opened")
            let model = BatchRenameModel(urls: urls, journal: renameJournal())
            model.onRenamed = { n in Telemetry.shared.track(.fileToolUsed(type: .rename, count: n)) }
            model.onUndone = { Telemetry.shared.track(.fileToolUsed(type: .renameUndo, count: 1)) }
            Telemetry.shared.markActive(via: .use)
            renameWindow.show(model: model)
            return
        case .pdfSplitRanges:
            askPDFRanges(urls)
            return
        default: break
        }
        execFileTool(op, urls: urls, ranges: nil)
    }

    private func execFileTool(_ op: FileOperation, urls: [URL], ranges: String?) {
        notice(L("正在处理…"), closeAfter: 120)
        Telemetry.shared.markActive(via: .use)
        Telemetry.shared.track(.fileToolUsed(type: op.telemetry, count: urls.count))
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = FileOps.run(op, urls: urls, ranges: ranges)
            await MainActor.run {
                guard let self else { return }
                Log.info("filetool", "文件处理 类型=\(op.telemetry.rawValue) 个数=\(urls.count) 输出=\(result.outputs.count) 失败=\(result.failed)")
                let outs = result.outputs
                self.notice(FileOps.summary(op, result), closeAfter: outs.isEmpty ? 5 : 9,
                            action: outs.isEmpty ? nil : NoticeAction(label: L("在访达中显示")) { NSWorkspace.shared.activateFileViewerSelecting(outs) })
            }
        }
    }

    private func askPDFRanges(_ urls: [URL]) {
        let pages = urls.first.map { PDFTools.pageCount($0) } ?? 0
        let result = ToolResultModel(title: L("拆分哪几页"), symbol: "scissors", body: .rangeInput(pageHint: pages > 0 ? L("这个 PDF 共 %lld 页。每个范围存成一个文件，比如 1-3, 5 存成两个。", pages) : L("每个范围存成一个文件。")))
        let go: (String) -> Void = { [weak self, weak result] text in
            guard let self else { return }
            guard pages > 0, PDFTools.parseRanges(text, pageCount: pages) != nil else { result?.showFlash(L("页码写法不对")); return }
            self.execFileTool(.pdfSplitRanges, urls: urls, ranges: text)
        }
        result.onRange = go
        result.buttons = [ToolResultModel.Button(id: "go", title: L("拆分"), symbol: "scissors", primary: true) { [weak result] in go(result?.rangeText ?? "") }]
        presentTool(result)
    }

    private func askCustomResize(paths: [String]) {
        let result = ToolResultModel(title: L("改尺寸"), symbol: "arrow.up.left.and.arrow.down.right", body: .resizeInput)
        let go: (Int) -> Void = { [weak self, weak result] edge in
            guard (16...20_000).contains(edge) else { result?.showFlash(L("填 16 到 20000 之间的数")); return }
            self?.runImageTool(.resize(longEdge: edge), paths: paths)
        }
        result.onResize = go
        result.buttons = [ToolResultModel.Button(id: "go", title: L("改尺寸"), symbol: "checkmark", primary: true) { [weak result] in go(Int(result?.resizeText ?? "") ?? 0) }]
        presentTool(result)
    }

    /// 记成待办：写进系统提醒事项默认列表（出处网址进 URL 字段，App 与时间进备注）。
    /// 权限走引导窗；没有权限或点「这次先不用」就改记成一条笔记（`- [ ] …`，笔记小窗里能勾）并提示一行。
    private func saveTodo(text: String, appBundleID: String?, url: String?) {
        let draft = ReminderDraftBuilder.make(text: text, app: AppNames.display(appBundleID), url: url)
        notice(L("正在加到提醒事项…"), closeAfter: 60)
        let fallback: () -> Void = { [weak self] in
            guard let self else { return }
            var page: PageRef?
            if let u = draft.url { page = PageRef(title: nil, url: u) }
            let note = NoteDraft(text: "- [ ] " + text.trimmingCharacters(in: .whitespacesAndNewlines))
            let saved = (try? self.store.saveNote(note, app: appBundleID, page: page)) != nil
            Telemetry.shared.track(.todoSaved(result: saved ? .fallbackNote : .failed))
            self.trackResult(.todo, ok: false, reason: .denied)
            self.barFlow = true
            self.notice(saved ? L("没有提醒事项权限，已记成笔记") : L("没记上，请再试一次"), closeAfter: 4)
        }
        PermissionGuideController.shared.ensure(.reminders, reason: L("把待办写进系统提醒事项"), onGranted: { [weak self] in
            Task { @MainActor in
                do {
                    try await ReminderCreator.add(draft)
                    Telemetry.shared.markActive(via: .use)
                    Telemetry.shared.track(.todoSaved(result: .saved))
                    self?.trackResult(.todo, ok: true)
                    self?.barFlow = true
                    self?.notice(draft.due.map { L("已加到提醒事项，截止 %@", DateExtractor.describe($0)) } ?? L("已加到提醒事项"), closeAfter: 2)
                } catch ReminderError.denied {
                    fallback()
                } catch {
                    Telemetry.shared.track(.todoSaved(result: .failed))
                    self?.trackResult(.todo, ok: false, reason: .other)
                    self?.barFlow = true
                    self?.notice((error as? LocalizedError)?.errorDescription ?? error.localizedDescription, closeAfter: 6)
                }
            }
        }, onSkipped: { fallback() })
    }

    /// 加日程（没装 Fantastical）：写进系统日历。没权限就走引导窗；拒绝了给一句说明，不留半条
    private func saveCalendarEvent(text: String, appBundleID: String?, url: String?) {
        let draft = CalendarDraftBuilder.make(text: text, app: AppNames.display(appBundleID), url: url)
        notice(L("正在加到日历…"), closeAfter: 60)
        let denied: () -> Void = { [weak self] in
            self?.trackResult(.calendar, ok: false, reason: .denied)
            self?.barFlow = true
            self?.notice(L("没有日历权限，没能加日程。到 设置 → 通用 → 权限 里可以打开"), closeAfter: 5)
        }
        PermissionGuideController.shared.ensure(.calendar, reason: L("把日程写进系统日历"), onGranted: { [weak self] in
            Task { @MainActor in
                do {
                    try await CalendarCreator.add(draft)
                    Telemetry.shared.markActive(via: .use)
                    self?.trackResult(.calendar, ok: true)
                    self?.barFlow = true
                    let when = draft.dateRecognized ? DateFormatter.localizedString(from: draft.start, dateStyle: .medium, timeStyle: draft.allDay ? .none : .short) : nil
                    self?.notice(when.map { L("已加到日历，%@", $0) } ?? L("已加到日历（没认出时间，放在下一个整点）"), closeAfter: 3)
                } catch CalendarError.denied {
                    denied()
                } catch {
                    self?.trackResult(.calendar, ok: false, reason: .other)
                    self?.barFlow = true
                    self?.notice((error as? LocalizedError)?.errorDescription ?? error.localizedDescription, closeAfter: 6)
                }
            }
        }, onSkipped: { denied() })
    }

    /// 书签索引：面板出现时（和启动时）看一眼文件有没有变，变了才在后台重读
    func refreshBookmarks() {
        let browsers: [BookmarkBrowser] = BrowserCatalog.all.compactMap { b in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: b.bundleID) else { return nil }
            return BookmarkBrowser(bundleID: b.bundleID, name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""),
                                   executable: Bundle(url: url)?.infoDictionary?["CFBundleExecutable"] as? String, engine: BrowserSupport.engine(of: b.bundleID))
        } + BrowserSupport.httpHandlerIDs().subtracting(BrowserCatalog.all.map(\.bundleID)).compactMap { id in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
            return BookmarkBrowser(bundleID: id, name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""),
                                   executable: Bundle(url: url)?.infoDictionary?["CFBundleExecutable"] as? String, engine: BrowserSupport.engine(of: id))
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support")
        let safari = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Safari/Bookmarks.plist")
        BookmarkIndex.shared.refresh(browsers: browsers, appSupport: support, safariPlist: safari) { n in
            Log.info("bookmarks", "书签索引 条数=\(n)")
        }
    }

    private func openBookmark(url: String, browser: String, source: TelemetryEvent.BookmarkSource) {
        panel.close(reason: "action-opened")
        guard let u = QRCodeTool.openableURL(url) else { return }
        Telemetry.shared.markActive(via: .use)
        Telemetry.shared.track(.bookmarkSearch(source: source))
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser) {
            NSWorkspace.shared.open([u], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                if let error { Log.error("bookmarks", "用浏览器打开书签失败 \(error.localizedDescription)") }
            }
        } else {
            NSWorkspace.shared.open(u)
        }
    }

    // MARK: 做出选择

    private func choose(index: Int, in model: PanelModel) {
        guard model.rows.indices.contains(index), let id = currentRecordID, let req = currentRequest else { return }
        let action = model.rows[index].action
        if action == .toolsMore { model.showMoreTools(enabled: ToolPluginStore().enabled); return }          // 卡 17：列表换成开发者小工具
        try? store.markChosen(id: id, action: action, rank: index + 1)
        trackChosen(action, from: .panel, rank: index + 1, request: req, config: currentConfig)
        onStatsChanged?()
        perform(action, request: req, recordID: id, model: model)
    }

    // MARK: 遥测（只发动作名和结果枚举，不含任何选中的内容）

    /// 内置动作用自己的 id，扩展库来的用预设 id，自己写的 URL 模板一律记 custom
    private func telemetryName(_ action: ActionID, config: ActionConfig) -> String {
        if action.toolKind != nil || action == .toolsMore { return "devtool" }
        if ActionID.builtins.contains(action) { return action.rawValue }
        guard let custom = config.customAction(action) else { return "custom" }
        return custom.presetID ?? (custom.isAI ? "custom-ai" : "custom")
    }

    private func trackChosen(_ action: ActionID, from: TelemetryEvent.Origin, rank: Int, request: SelectRequest, config: ActionConfig) {
        if request.source == "try" { onTryAction?() }
        Telemetry.shared.markActive(via: .use)
        Telemetry.shared.track(.actionChosen(action: telemetryName(action, config: config), from: from, rank: rank,
                                             kind: ContentClassifier.classify(request.text).primary))
    }

    private func trackResult(_ action: ActionID, ok: Bool, reason: TelemetryEvent.FailReason? = nil, provenance: Provenance.Completeness? = nil, model: ModelKind? = nil) {
        Telemetry.shared.track(.actionResult(action: action.rawValue, result: ok ? .ok : .fail, reason: ok ? nil : (reason ?? .other), provenance: provenance, model: model))
    }

    private func trackAIResult(_ name: String, _ outcome: AIOutcome, model: ModelKind? = nil) {
        switch outcome {
        case .success: Telemetry.shared.track(.actionResult(action: name, result: .ok, reason: nil, model: model))
        case .failure(let f): Telemetry.shared.track(.actionResult(action: name, result: .fail, reason: f.telemetryReason, model: model))
        case .cancelled: break
        }
    }

    private func perform(_ action: ActionID, request: SelectRequest, recordID: Int64, model: PanelModel) {
        let text = request.text
        switch action {
        case .ask, .translate:
            // 0.58.6：没填模型密钥时「问一下」（以及只用模型翻译）不再弹报错，直接打开设置里填模型的那一组
            if ModelSetup.needed(for: action, hasKey: Credentials.exists(Credentials.llmAccount), engine: TranslateEngine.current()) {
                trackResult(action, ok: false, reason: .noKey)
                Log.info("ask", "没有模型密钥，打开设置 → AI 与翻译")
                openSettingsFocusing(.ai, focus: SettingsFocus.modelGroup)
                return
            }
            startAsk(kind: action == .ask ? .ask : .translate, request: request, recordID: recordID, model: model)
        case .flomo:
            let dry = flomoDry
            notice(dry ? L("flomo（dry-run，未发送）…") : L("正在记到 flomo…"), closeAfter: 30)
            Task { [weak self] in
                let page = await self?.pageInfo(for: request) ?? (title: nil, url: request.url)
                let result = await FlomoClient(dry: dry).send(text: text, app: AppNames.display(request.app), url: page.url, title: page.title)
                switch result {
                case .sent: self?.trackResult(.flomo, ok: true); self?.notice(L("已记到 flomo"))
                case .dryRun: self?.notice(L("dry-run：已构造 flomo 内容，没有发送"))
                case .failed(let why, let reason): self?.trackResult(.flomo, ok: false, reason: reason); self?.notice(reason == .notConnected ? why : L("flomo 失败：%@", why), closeAfter: reason == .notConnected ? 6 : 4)
                }
            }
        case .calendar:
            let fantastical = ActionLinks.fantastical(sentence: text, notes: ActionLinks.sourceLine(app: AppNames.display(request.app), url: request.url))
            if let fantastical, NSWorkspace.shared.urlForApplication(toOpen: fantastical) != nil {
                open(fantastical, missing: L("没有找到 Fantastical"))
            } else {
                Task { [weak self] in
                    let page = await self?.pageInfo(for: request) ?? (title: nil, url: request.url)
                    self?.saveCalendarEvent(text: text, appBundleID: request.app, url: page.url)
                }
            }
        case .todo:
            Task { [weak self] in
                let page = await self?.pageInfo(for: request) ?? (title: nil, url: request.url)
                self?.saveTodo(text: text, appBundleID: request.app, url: page.url)
            }
        case .dayOne:
            let entry = text + (ActionLinks.sourceLine(app: AppNames.display(request.app), url: request.url).map { "\n\n" + $0 } ?? "")
            open(ActionLinks.dayOne(entry: entry), missing: L("没有找到 Day One"))
        case .google: open(SearchEngine.current().url(text), missing: L("打不开浏览器"))
        case .kagi: open(ActionLinks.kagi(text), missing: L("打不开浏览器"))
        case .openURL: open(ActionLinks.openable(text), missing: L("打不开这个链接"))
        case .copy:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            notice(L("已复制"))
        case .cut: editCommand(.cut, request: request, done: L("已剪切"), unavailable: L("这里不能剪切（只读内容）"))
        case .paste: editCommand(.paste, request: request, done: L("已粘贴"), unavailable: L("这里不能粘贴（只读内容）"))
        case .lookup:
            let word = text.trimmingCharacters(in: .whitespacesAndNewlines)
            var allowed = CharacterSet.alphanumerics; allowed.insert(charactersIn: "-._~")
            open(URL(string: "dict://" + (word.prefix(200).addingPercentEncoding(withAllowedCharacters: allowed) ?? "")), missing: L("没有找到「词典」"))
        case .notes: saveToNotes(request)
        case .excerpt: excerpt(request)
        case .rewrite: runAI(AIPresets.rewrite, request: request)
        default:
            if let kind = action.toolKind { runTool(kind, request: request) } else { performCustom(action, request: request) }
        }
    }

    /// 摘录：选中的文字 + 出处（页面标题 + 清过参数的链接），纯文本和 HTML 两份写进剪贴板。
    /// 不打「自己写的」标记，剪贴板历史（开着时）把它当一条新复制记下来。
    private func excerpt(_ request: SelectRequest) {
        Task { [weak self] in
            guard let self else { return }
            let page = await self.pageInfo(for: request)
            let source = Provenance.Source(title: page.title, url: page.url, app: AppNames.display(request.app))
            let previous = self.excerptChain.add(request.text, source: source, at: Date())
            if self.store.recordExcerptItem(text: request.text, source: source, app: request.app) != nil {
                Telemetry.shared.track(.itemWritten(kind: .excerpt, hasURL: source.url != nil))
            }
            self.formatter.write(.excerpt(texts: [request.text], source: source),
                                 targetApp: NSWorkspace.shared.frontmostApplication?.bundleIdentifier, own: false)
            self.trackResult(.excerpt, ok: true, provenance: source.completeness)
            if source.completeness == .none {
                self.notice(L("已复制（没找到出处）"))
            } else if previous > 0 {
                // 第二次起：提示里多一个按钮，不点就是单段摘录；停 4 秒给人看见
                self.notice(L("已摘录，带上了出处"), closeAfter: 4,
                            action: NoticeAction(label: L("连同前面 %lld 段一起", previous)) { [weak self] in self?.mergeExcerpts() })
            } else {
                self.notice(L("已摘录，带上了出处"))
            }
        }
    }

    /// 「连同前面 N 段一起」：把这一串摘录写成一个出处 + 多段引文
    private func mergeExcerpts() {
        guard let merged = excerptChain.merged else { return }
        let count = excerptChain.segments.count
        formatter.write(merged, targetApp: NSWorkspace.shared.frontmostApplication?.bundleIdentifier, own: false)
        Log.info("clip", "摘录合并 \(count) 段")
        Telemetry.shared.track(.clipTidy(kind: .merged, segments: count))
        notice(L("已合成一篇：%lld 段 + 出处", count))
    }

    /// 记到备忘录：直接写一条新笔记，不切前台。没连接 / 被拒绝要说清楚去哪里开；其余失败回落到「备忘录（快捷指令版）」预设
    private func saveToNotes(_ request: SelectRequest) {
        notice(L("正在写入备忘录…"), closeAfter: 30)
        Task { [weak self] in
            guard let self else { return }
            let page = await self.pageInfo(for: request)
            let source = Provenance.Source(title: page.title, url: page.url, app: AppNames.display(request.app)).plainLine
            let result = await NotesAutomation.save(text: request.text, source: source)
            switch result {
            case .saved: self.trackResult(.notes, ok: true); self.notice(L("已存入备忘录"))
            case .notConnected: self.trackResult(.notes, ok: false, reason: .notConnected); self.notice(L("还没连接备忘录：到 Zapthen 设置 → 动作 →「记到哪里」，点备忘录那一行的「连接」"), closeAfter: 6)
            case .denied: self.trackResult(.notes, ok: false, reason: .denied); self.notice(L("备忘录的自动化权限被关掉了：到 系统设置 → 隐私与安全性 → 自动化，打开 Zapthen 下的「备忘录」"), closeAfter: 7)
            case .failed(let why): self.trackResult(.notes, ok: false, reason: .unavailable); self.notesFallback(request, reason: why)
            }
        }
    }

    private func notesFallback(_ request: SelectRequest, reason: String) {
        Log.error("action", "写入备忘录失败 \(reason)")
        guard let shortcut = currentConfig.custom.first(where: { $0.presetID == "shortcuts-notes" }), shortcut.validationError == nil,
              let url = URLTemplate.expand(shortcut.urlTemplate, text: request.text, pageURL: request.url, params: shortcut.paramValues),
              NSWorkspace.shared.urlForApplication(toOpen: url) != nil else {
            notice(L("写入备忘录失败：%@。可以到设置的「选中文字」页添加「%@」作备用", reason, L("快捷指令存备忘录")), closeAfter: 7)
            return
        }
        notice(L("直接写入备忘录失败（%@），已改用快捷指令", reason), closeAfter: 3)
        NSWorkspace.shared.open(url)
    }

    /// 自定义动作：把选中文字填进 URL 模板再打开；模板失效（被手改坏）就提示，不静默
    private func performCustom(_ action: ActionID, request: SelectRequest) {
        guard let custom = currentConfig.customAction(action) else { notice(L("这个自定义动作已被删除"), closeAfter: 3); return }
        if custom.isTransform { runTransform(custom, request: request); return }          // 0.41.0：转繁体 / 转拼音…（文本变换注册表里的变换）
        if custom.isAI {
            guard custom.validationError == nil else { notice(L("「%@」的提示词无效，请到设置 → 动作里修改", custom.name), closeAfter: 4); return }
            runAI(custom, request: request)
            return
        }
        guard custom.validationError == nil,
              let url = URLTemplate.expand(custom.urlTemplate, text: request.text, pageURL: request.url, params: custom.paramValues) else {
            notice(L("「%@」的 URL 模板无效，请到设置 → 动作里修改", custom.name), closeAfter: 4)
            return
        }
        open(url, missing: L("没有能打开这个链接的 App"))
    }

    /// 0.41.0：文本变换类动作：把选中文字交给注册表里的变换，结果出在结果卡里（复制 / 输入框里选中时可替换）
    private func runTransform(_ custom: CustomAction, request: SelectRequest) {
        guard let id = custom.transform, let r = TextToolsModule.run(id, text: request.text, loaded: ToolPluginStore().enabled) else {
            notice(L("这段内容没法这样处理"), closeAfter: 2.5)
            return
        }
        Telemetry.shared.track(.textTransform(kind: r.spec.kind))
        let out = r.output
        let result = ToolResultModel(title: r.spec.title, symbol: r.spec.symbol, body: .text(out.text, detail: out.note))
        var buttons = [ToolResultModel.Button(id: "copy", title: L("复制"), symbol: "doc.on.doc", primary: true) { [weak self, weak result] in
            self?.clipPasteboard.writeText(out.text, own: false)
            result?.showFlash(L("已复制"))
        }]
        if request.editable {
            buttons.append(ToolResultModel.Button(id: "replace", title: L("替换"), symbol: "arrow.left.arrow.right") { [weak self] in
                self?.replaceSelection(with: out.text, app: request.app)
            })
        }
        result.buttons = buttons
        presentTool(result)
    }

    /// 这次用哪个模型：自己的 → Mac 自带的本机模型（0.69.0）→ Zapthen 免费额度（0.70.0）
    private func chatClient() -> (client: ChatStreaming, route: ModelRoute) {
        let route = ModelRoute.resolve(hasKey: Credentials.exists(Credentials.llmAccount))
        switch route {
        case .own: return (LLMClient(baseURL: llmBaseURL, model: llmModel, apiKey: { Credentials.get(Credentials.llmAccount) }), route)
        case .free:
            let device = FreeQuota.deviceID
            return (LLMClient(baseURL: FreeQuota.baseURL, model: FreeQuota.model, apiKey: { device }, onResponse: { FreeQuota.record($0) }), route)
        case .local, .unavailable: return (LocalModelClient(), route)       // 本机也用不了时它会抛「不可用」，结果卡显示对应的出口
        }
    }

    /// 结果卡 / 问答窗角上标用的是哪个模型（自己的模型不标）
    private func modelBadge(_ route: ModelRoute) -> String? {
        switch route {
        case .local: L(LocalModelText.badge)
        case .free: FreeQuota.badge
        default: nil
        }
    }

    private func openAppleIntelligenceSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension") { NSWorkspace.shared.open(url) }
    }

    /// AI 指令 / 改写：生成中 → 已复制 / 没配模型 / 失败，都在面板里原位显示。非流式，结果自动复制；0.69.0 起可以接着改。
    private func runAI(_ custom: CustomAction, request: SelectRequest) {
        let name = custom.presetID ?? "custom-ai"
        let (client, route) = chatClient()
        let text = request.text, app = AppNames.display(request.app), fromImage = request.source.hasSuffix("-image"), prominent = request.prominent
        let (input, clipped) = AIRunner.clipInput(text, client: client)
        let messages = AIRunner.messages(for: custom, text: input, app: app, fromImage: fromImage, prominent: prominent)
        let post = custom.post
        let note: String? = clipped ? L("这段太长，只处理了前面 %lld 字", Int64(input.count)) : nil
        let runner: AIResultModel.Runner = { msgs in
            let o = await AIRunner.run(messages: msgs, post: post, client: client)
            return note.map { o.addingNote($0) } ?? o
        }
        let result = AIResultModel(title: custom.name, symbol: custom.symbol)
        result.modelBadge = modelBadge(route)
        result.copy = { value in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(value, forType: .string)
        }
        result.onOutcome = { [weak self, weak result] outcome in
            self?.trackAIResult(name, outcome, model: route.kind)
            if route == .free { result?.modelBadge = FreeQuota.badge }       // 次数是响应头带回来的，跑完再刷一次
            // 结果下面有「接着改」：给人留时间读完再决定，不 20 秒就收
            if case .success = outcome { self?.panel.scheduleClose(after: 45) } else { self?.panel.scheduleClose(after: 30) }
        }
        result.onRefineStart = { [weak self] in self?.panel.scheduleClose(after: nil) }
        result.onRefineOutcome = { [weak self, weak result] outcome in
            self?.trackAIResult(name + "-refine", outcome, model: route.kind)
            if route == .free { result?.modelBadge = FreeQuota.badge }
            self?.panel.scheduleClose(after: nil)
        }
        result.onExpand = { [weak self] in self?.panel.scheduleClose(after: nil) }
        result.onOpenSettings = { [weak self] in self?.onOpenSettings?(.ai, nil) }
        result.onOpenAppleIntelligence = { [weak self] in self?.openAppleIntelligenceSettings() }
        result.onRetry = { [weak result] in result?.start(messages: messages, runner: runner) }
        if request.editable { result.onReplace = { [weak self] t in self?.replaceSelection(with: t, app: request.app) } }
        let anchor = panel.isVisible ? panel.anchorPoint : (barAnchor == .zero ? NSEvent.mouseLocation : barAnchor)
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.aiResult = result
        model.mode = .ai
        panel.show(model: model, near: anchor)
        result.start(messages: messages, runner: runner)
    }

    /// 剪切 / 粘贴：对来源 App 的选区按它「编辑」菜单里的项。小条和面板都不抢焦点，所以选区还在。
    private func editCommand(_ cmd: SelectionReader.EditCommand, request: SelectRequest, done: String, unavailable: String) {
        panel.close(reason: "action-opened")
        let result = SelectionReader.performEdit(cmd, bundleID: request.app)
        let message: String? = switch result {
        case .done: barFlow ? done : nil               // 完整面板里成功就静默：效果已经在文字里
        case .disabled: unavailable
        case .notFound: L("没有找到这个 App 的「编辑」菜单")
        }
        guard let message else { return }
        if barFlow { notice(message, closeAfter: result == .done ? 1.2 : 2.5) } else { showMessage(message) }
    }

    private func open(_ url: URL?, missing: String) {
        guard let url, NSWorkspace.shared.urlForApplication(toOpen: url) != nil else {
            notice(missing, closeAfter: 3)
            return
        }
        NSWorkspace.shared.open(url)
        panel.close(reason: "action-opened")
    }

    /// 翻译：系统翻译（本机离线、免 key）与用户自己的模型按设置串起来；「问一下」仍只走模型
    private func translator(llm: LLMClient) -> ChatStreaming {
        RoutedTranslator(channels: {
            let hasKey = Credentials.get(Credentials.llmAccount) != nil
            return RoutedTranslator.order(engine: TranslateEngine.current(),
                                          system: SystemTranslationChannel(),
                                          model: ModelTranslationChannel(client: llm, hasKey: { hasKey }),
                                          hasOwnModel: hasKey)
        })
    }

    private func startAsk(kind: AskKind, request: SelectRequest, recordID: Int64, model: PanelModel) {
        let messages = kind == .ask
            ? Prompts.askMessages(selection: request.text, app: AppNames.display(request.app))
            : Prompts.translateMessages(selection: request.text)
        let llm = LLMClient(baseURL: llmBaseURL, model: llmModel, apiKey: { Credentials.get(Credentials.llmAccount) })
        // 0.69.0：问一下没填 key 时用本机模型；翻译仍是系统翻译 → 自己的模型
        let (chat, route) = chatClient()
        let client: ChatStreaming = kind == .translate ? translator(llm: llm) : chat
        let ask = AskModel(kind: kind, client: client, initialMessages: messages)
        if kind == .ask { ask.modelBadge = modelBadge(route) }
        ask.onArchive = { [weak self] transcript in
            _ = try? self?.store.archive(selectionID: recordID, kind: kind.rawValue, transcript: transcript)
        }
        ask.onFinish = { [weak self, weak ask] ok, reason in
            self?.trackResult(kind == .ask ? .ask : .translate, ok: ok, reason: reason, model: kind == .ask ? route.kind : nil)
            if kind == .ask, route == .free { ask?.modelBadge = FreeQuota.badge }
        }
        model.ask = ask
        model.mode = .ask(kind)
        ask.start()
    }
}


/// 只触发一次的回调（页面读取成功和 300 ms 超时谁先到谁算，另一个丢弃）
final class OnceCallback<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var done: ((T?) -> Void)?
    init(_ done: @escaping (T?) -> Void) { self.done = done }
    func fire(_ value: T?) {
        lock.lock(); let d = done; done = nil; lock.unlock()
        d?(value)
    }
}
