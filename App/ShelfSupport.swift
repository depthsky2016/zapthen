import AppKit
import SwiftUI
import NextStepKit

// 0.33.0（卡 33）：文件架的系统一侧。
// 存取、对账、撤销全在 Kit 的 `ShelfStore`（纯逻辑，单测覆盖）；这里只接系统：访达显示、剪贴板写文件、系统共享、菜单栏图标上的拖放、提示条。
// 发到聊天 App 与 0.32 一样只有三步（写剪贴板 → 带到前台 → 按「编辑 → 粘贴」菜单），绝不按回车；这个文件里不许出现按键事件。

@MainActor
final class ShelfCoordinator {
    private unowned let host: AppController
    let store: ShelfStore
    /// 刚放进来的那一批（⌘Z 撤销用）
    private var lastAdd: [ShelfAddResult] = []
    private var toastToken = 0
    private weak var viewModel: ShelfViewModel?
    private let sharePresenter = ClipSharePresenter()

    init(host: AppController) {
        self.host = host
        self.store = ShelfStore(locations: .standard())
    }

    var oldDays: Int { ShelfConfig.oldDays() }

    func refs(now: Date = Date()) -> [ShelfFileRef] { store.refs(now: now, oldDays: oldDays) }

    /// 面板每次出现前调：对账（以目录为准）并跟上「存到云盘」开关的变化
    func refresh() {
        store.update(locations: .standard())
    }

    var folderURL: URL { store.locations.root }

    func openFolderInFinder() {
        try? FileManager.default.createDirectory(at: store.locations.root, withIntermediateDirectories: true)
        NSWorkspace.shared.open(store.locations.root)
    }

    /// 设置里「清掉旧的」/ 文件架视图里的「清掉旧的」：把临时里放满的移到废纸篓
    @discardableResult
    func cleanOld() -> Int {
        let n = store.cleanOld(days: oldDays)
        if n > 0 {
            Telemetry.shared.markActive(via: .use)
            Telemetry.shared.track(.shelfClean)
            Log.info("shelf", "清掉旧的 \(n) 个")
        }
        reloadView()
        return n
    }

    // MARK: 放进来

    /// 把文件放进文件架。临时默认移进来（`copy` 为 true 或按住 ⌥ 时复制），常用一律复制。完成后给一条 3 秒提示，可撤销
    func add(_ urls: [URL], area: ShelfArea, copy: Bool, via: TelemetryEvent.ShelfVia) {
        refresh()
        let accepted = ShelfDrop.accept(urls, store: store)
        guard !accepted.isEmpty else { return }
        let results = store.add(accepted, area: area, copy: copy)
        let ok = results.filter { $0.status == .added }
        let failed = results.filter { $0.status == .failed }.count
        lastAdd = ok
        Log.info("shelf", "放入 格=\(area.rawValue) 入口=\(via.rawValue) 成功=\(ok.count) 失败=\(failed) 复制=\(ok.first.map { !$0.moved } ?? copy)")
        guard !ok.isEmpty else {
            if failed > 0 { host.showMessage(L("没能放进文件架")) }
            return
        }
        Telemetry.shared.markActive(via: .use)
        Telemetry.shared.track(.shelfAdd(area: area, via: via))
        var message = area == .temp ? (ok[0].moved ? L("已放进临时") : L("已复制一份到临时")) : L("已放进常用")
        if failed > 0 { message += " · " + L("%lld 个没放进去", failed) }
        reloadView()
        if let vm = viewModel, host.panel.isVisible {
            vm.showToast(message, canUndo: true)
            scheduleToastClear()
        } else {
            showUndoToast(message)
        }
    }

    /// 访达里选中的文件 → 放进文件架（面板里的「放进文件架 › 临时 / 常用」）
    func putFromFinder(_ paths: [String], area: ShelfArea, copy: Bool) {
        host.panel.close(reason: "action-opened")
        add(paths.map { URL(fileURLWithPath: $0) }, area: area, copy: copy, via: .finder)
    }

    private func scheduleToastClear() {
        toastToken += 1
        let token = toastToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.toastToken == token else { return }
            self.viewModel?.clearToast()
        }
    }

    /// 没有文件架视图时的 3 秒提示：一句话 + 撤销按钮（⌘Z 也行）
    private func showUndoToast(_ message: String) {
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.mode = .notice(message)
        model.noticeAction = NoticeAction(label: L("撤销"), undoKey: true) { [weak self] in
            self?.undoLastAdd()
            self?.host.panel.close(reason: "undo")
        }
        host.panel.show(model: model, near: NSEvent.mouseLocation)
        host.panel.notice(message, closeAfter: 3)
    }

    /// 撤销刚才这一批：移进来的搬回原处，复制的副本移到废纸篓
    func undoLastAdd() {
        guard !lastAdd.isEmpty else { return }
        let n = store.undo(lastAdd)
        lastAdd = []
        Log.info("shelf", "撤销 \(n) 个")
        reloadView()
        viewModel?.showToast(n > 0 ? L("已撤销") : L("没能撤销"), canUndo: false)
        scheduleToastClear()
    }

    // MARK: 视图

    /// 打开文件架视图。`renaming` 非空时那一行直接进入改名
    func openView(renaming id: String? = nil) {
        refresh()
        let vm = ShelfViewModel(refs: refs(), chats: host.chatTargets(), renamingID: id)
        vm.onSend = { [weak self] route, refs in self?.send(route, refs) }
        vm.onAction = { [weak self] action, refs in self?.perform(action, refs, inView: true) }
        vm.onRename = { [weak self] id, name in
            guard let self else { return }
            self.store.rename(id: id, to: name)
            self.reloadView()
        }
        vm.onDrop = { [weak self] urls, area, copy in self?.add(urls, area: area, copy: copy, via: .dragPanel) }
        vm.onDragBegan = { [weak self] refs in self?.track(out: .drag, refs: refs) }
        vm.onDragEnded = { [weak self] performed in if performed { self?.host.panel.close(reason: "dragged-out") } }
        vm.onCleanOld = { [weak self] in
            guard let self else { return }
            let n = self.cleanOld()
            self.viewModel?.showToast(n > 0 ? L("已移到废纸篓") : L("没有放满的文件"), canUndo: false)
            self.scheduleToastClear()
        }
        vm.onOpenFolder = { [weak self] in self?.openFolderInFinder() }
        vm.onUndo = { [weak self] in self?.undoLastAdd() }
        viewModel = vm
        let pm = PanelModel(selection: "", sourceApp: nil, ranking: [])
        pm.shelf = vm
        pm.mode = .shelf
        pm.appIconPath = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.path }
        let mouse = NSEvent.mouseLocation
        if host.panel.isVisible {
            host.panel.show(model: pm, near: host.panel.anchorPoint)
        } else {
            host.panel.show(model: pm, near: mouse, topThirdOf: mouse)
        }
        Telemetry.shared.markActive(via: .use)
        Log.info("shelf", "文件架已显示 常用=\(vm.rows(in: .favorite).count) 临时=\(vm.rows(in: .temp).count)")
    }

    private func reloadView() {
        guard let vm = viewModel, host.panel.isVisible, host.panel.model?.shelf === vm else { return }
        vm.reload(refs())
    }

    // MARK: 出去

    private func track(out method: TelemetryEvent.ShelfOutMethod, refs: [ShelfFileRef]) {
        guard !refs.isEmpty else { return }
        Telemetry.shared.markActive(via: .use)
        Telemetry.shared.track(.shelfOut(area: .of(refs), method: method))
    }

    /// 选了「发送…」里的一条路。发到聊天 App：写文件进剪贴板 → 带到前台 → 按它的粘贴菜单；绝不按回车
    func send(_ route: SendRoute, _ refs: [ShelfFileRef]) {
        let urls = refs.map(\.url).filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { host.showMessage(L("没有可发送的内容")); return }
        let anchor = host.panel.isVisible ? host.panel.anchorPoint : NSEvent.mouseLocation
        host.panel.close(reason: "action-opened")
        let method = SendOptions.shelfMethod(route)
        switch route {
        case .chat(let bundleID):
            let pasteboard = host.clipPasteboard
            let env = ClipChatEnvironment(write: { pasteboard.writeFiles(urls, own: true); return true })
            Task { @MainActor [weak self] in
                let outcome = await ChatSender.send(to: bundleID, env: env)
                self?.track(out: method, refs: refs)
                Log.info("shelf", "发送 方式=聊天 个数=\(urls.count) 结果=\(outcome == .pasted ? "已贴入" : "只复制")")
                if outcome == .copiedOnly { self?.host.showMessage(ChatSender.copiedOnlyMessage) }
            }
        case .share:
            sharePresenter.onShared = { [weak self] in self?.track(out: method, refs: refs) }
            sharePresenter.present(items: urls, near: anchor)
        case .qr, .extra:
            break           // 文件不出二维码，也没有附加动作
        }
    }

    /// 动作列表里选了一项（不含发送）。`inView` = 在文件架视图里（提示显示在视图底部，视图不关）
    func perform(_ action: ShelfAction, _ refs: [ShelfFileRef], inView: Bool = false) {
        guard !refs.isEmpty else { return }
        func say(_ text: String) {
            if inView, let vm = viewModel { vm.showToast(text, canUndo: false); scheduleToastClear() } else { host.showMessage(text) }
        }
        switch action {
        case .send, .rename, .preview, .searchSettings, .scopeOnly: break              // 发送在 send() 里、改名在视图里、预览在面板里就地做、「设置…」（0.44.0）在面板里直接走命令 search.settings，不会走到这里
        case .open:
            // 0.44.0：统一文件动作之「打开」（文件架里的文件、文件搜索的文件同一处）
            host.panel.close(reason: "action-opened")
            for u in refs.map(\.url) { NSWorkspace.shared.open(u) }
        case .putOnShelf:
            // 搜索来源给的文件：复制一份进临时（原文件留在原处）
            add(refs.map(\.url), area: .temp, copy: true, via: .panel)
        case .reveal, .drag:
            // 「拖出」那一行回车 = 在访达中显示（拖动才是它的本意）
            host.panel.close(reason: "action-opened")
            NSWorkspace.shared.activateFileViewerSelecting(refs.map(\.url))
            track(out: .reveal, refs: refs)
        case .copyPath:
            host.clipPasteboard.writeText(refs.map(\.path).joined(separator: "\n"), own: false)
            track(out: .copyPath, refs: refs)
            say(L("已复制路径"))
        case .moveToFavorite:
            var n = 0
            for r in refs where store.moveToFavorite(id: r.id) { n += 1 }
            if n > 0 {
                Telemetry.shared.markActive(via: .use)
                Telemetry.shared.track(.shelfAdd(area: .favorite, via: .panel))
            }
            reloadView()
            say(n > 0 ? L("已挪到常用") : L("没能挪过去"))
        case .moveBack:
            guard let r = refs.first else { return }
            switch store.moveBack(id: r.id) {
            case .restored(let url):
                track(out: .moveBack, refs: refs)
                reloadView()
                if !inView { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                say(L("已挪回原处"))
            case .originalMissing: say(L("原来的文件夹已经不在了"))
            case .notTemp, .failed: say(L("没能挪回去"))
            }
        }
    }
}

// MARK: - 菜单栏主图标上的拖放

/// 盖在菜单栏主图标上的透明层：把文件拖到图标上，松手放进临时（按住 ⌥ 复制）。鼠标点击照常穿透到图标本身（打开菜单），不新增菜单栏图标。
final class ShelfDropView: NSView {
    var onDrop: (([URL], Bool) -> Void)?
    var onHover: ((Bool) -> Void)?
    var accepts: (([URL]) -> Bool)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// 点击穿透：不抢图标的点击
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func urls(_ info: NSDraggingInfo) -> [URL] {
        (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let list = urls(sender)
        guard !list.isEmpty, accepts?(list) ?? true else { return [] }
        onHover?(true)
        return NSEvent.modifierFlags.contains(.option) ? .copy : .generic
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        NSEvent.modifierFlags.contains(.option) ? .copy : .generic
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { onHover?(false) }
    override func draggingEnded(_ sender: NSDraggingInfo) { onHover?(false) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let list = urls(sender)
        guard !list.isEmpty else { return false }
        onHover?(false)
        onDrop?(list, NSEvent.modifierFlags.contains(.option))
        return true
    }
}

/// 拖着文件悬在菜单栏主图标上时，图标下面浮出的一小条提示（不抢焦点、不挡鼠标）。
/// 0.34.0：不再自己 new 一个 NSPanel，改在底座浮层层里登记一个穿透浮层（形态、层级、位置算式与 0.33 一致，不做淡入淡出）。
@MainActor
final class ShelfDropHint {
    func show(below button: NSStatusBarButton) {
        guard !OverlayHost.shared.isShown(ShelfDropHintOverlay.id), let window = button.window else { return }
        OverlayHost.shared.show(ShelfDropHintOverlay.spec(below: window.frame))
    }

    func hide() { OverlayHost.shared.hide(ShelfDropHintOverlay.id) }
}
