import AppKit
import NextStepKit

// 0.24.0 防休眠：菜单栏上的杯子 + 剩余时间；状态机与时间计算在 Kit 的 KeepAwakeEngine（可注入断言，有单测）。
// 这里只管菜单栏图标、每秒刷新、遥测。没加载「防休眠」或没开的时候，菜单栏上什么都没有；退出 App 时一定放开系统断言。

@MainActor
final class KeepAwakeController: NSObject {
    private let engine = KeepAwakeEngine()
    private var item: NSStatusItem?
    /// 主菜单里的那一行：名字下面一排时长，点一下就开
    private(set) lazy var menuRow = KeepAwakeMenuItem { [weak self] what in
        switch what {
        case .start(let c): self?.start(c)
        case .stop: self?.stop()
        }
    }

    var state: KeepAwakeEngine.State? { engine.state }
    var isOn: Bool { engine.isOn }

    func start(_ choice: KeepAwakeChoice) {
        guard ToolPluginStore().isEnabled(.keepAwake) else { return }
        guard engine.start(choice) else { Log.error("keepawake", "申请系统电源断言失败"); return }
        Telemetry.shared.track(.keepAwakeToggled(on: true, duration: choice.telemetry))
        Log.info("keepawake", "防休眠已开 时长档=\(choice.telemetry.rawValue)")
        ensureItem()
        refresh()
        TickScheduler.shared.poke()          // 每秒刷新读数由统一调度（keepawake.tick）管，这里只通知「有活了」
    }

    func stop(track: Bool = true) {
        let was = engine.state
        engine.stop()
        menuRow.update(nil)
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
        TickScheduler.shared.poke()
        if merged { SystemModule.shared.refreshBar() }
        if track, let was {
            Telemetry.shared.track(.keepAwakeToggled(on: false, duration: was.choice.telemetry))
            Log.info("keepawake", "防休眠已关")
        }
    }

    /// 退出 App：只放开，不记遥测
    func releaseForQuit() { stop(track: false) }

    /// 统一调度每秒调一次（订阅 keepawake.tick，开着才有活）
    func scheduledTick() {
        if engine.tick() {
            Log.info("keepawake", "到点，防休眠已自动放开")
            menuRow.update(nil)
            Telemetry.shared.track(.keepAwakeToggled(on: false, duration: .indefinite))
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            TickScheduler.shared.poke()
            if merged { SystemModule.shared.refreshBar() }
            return
        }
        refresh()
    }

    /// 0.40.0：「菜单栏读数」打开时，防休眠的读数合进那一个项，这里不再单独出现图标
    private var merged: Bool { SystemModule.shared.barIsMerging }

    func readoutText(now: Date = Date()) -> String? { ReadoutProviders.keepAwake(engine.state, now: now)?.barText }

    /// 菜单栏读数打开 / 关闭后：该合并的去掉自己的图标，不合并的补回来
    func syncItem() {
        guard engine.state != nil else { return }
        if merged { if let item { NSStatusBar.system.removeStatusItem(item) }; item = nil } else { ensureItem(); refresh() }
    }

    private func ensureItem() {
        guard item == nil, !merged else { return }
        let it = ZapthenStatusItem.make(MenuBarTidy.keepAwakeName)
        it.button?.image = NSImage(systemSymbolName: "cup.and.saucer.fill", accessibilityDescription: L("防休眠"))
        it.button?.imagePosition = .imageLeading
        it.button?.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        item = it
    }

    private func refresh() {
        menuRow.update(engine.state)
        if merged { SystemModule.shared.refreshBar(); return }
        guard let it = item, let readout = ReadoutProviders.keepAwake(engine.state, now: Date()) else { return }
        it.button?.title = " " + readout.barText
        it.menu = Self.menu(target: self, on: true)
    }

    /// 菜单栏杯子和菜单栏读数里的「防休眠」子菜单共用
    static func menu(target: KeepAwakeController, on: Bool) -> NSMenu {
        let m = NSMenu()
        for c in KeepAwakeChoice.allCases {
            let it = NSMenuItem(title: L("开启 · %@", c.title), action: #selector(KeepAwakeController.chooseFromMenu(_:)), keyEquivalent: "")
            it.target = target
            it.representedObject = KeepAwakeChoiceBox(c)
            if on, target.state?.choice == c { it.state = .on }
            m.addItem(it)
        }
        if on {
            m.addItem(.separator())
            let off = NSMenuItem(title: L("关闭防休眠"), action: #selector(KeepAwakeController.stopFromMenu), keyEquivalent: "")
            off.target = target
            m.addItem(off)
        }
        return m
    }

    @objc func chooseFromMenu(_ sender: NSMenuItem) {
        if let box = sender.representedObject as? KeepAwakeChoiceBox { start(box.choice) }
    }
    @objc func stopFromMenu() { stop() }
}

final class KeepAwakeChoiceBox: NSObject {
    let choice: KeepAwakeChoice
    init(_ c: KeepAwakeChoice) { choice = c }
}
