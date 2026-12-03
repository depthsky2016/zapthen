import AppKit
import NextStepKit

// 0.40.0（卡 40）可选「菜单栏读数」那一个菜单栏项（默认关）。内容由 Kit 的 `BarComposer` 排好（合并计时器 / 防休眠、长度上限），这里只管画：
// 布局为 nil = 去掉这一项，计时器和防休眠恢复各自的图标。菜单只在结构变了（计时器 / 防休眠开始或结束）时重建，免得用户展开着菜单时被每秒重建打断。

@MainActor
final class BarReadoutItem: NSObject {
    private var item: NSStatusItem?
    private var signature = ""
    private var openSettings: () -> Void = {}

    func update(_ layout: BarLayout?, timer: TimerController, keepAwake: KeepAwakeController, openSettings: @escaping () -> Void) {
        self.openSettings = openSettings
        guard let layout else {
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil; signature = ""
            return
        }
        if item == nil {
            let it = ZapthenStatusItem.make(MenuBarTidy.readoutName)
            it.button?.imagePosition = .imageLeading
            it.button?.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            item = it
        }
        guard let it = item else { return }
        it.button?.image = NSImage(systemSymbolName: layout.symbol, accessibilityDescription: L("菜单栏读数"))
        it.button?.title = layout.text.isEmpty ? "" : " " + layout.text
        let sig = "\(timer.current != nil)-\(keepAwake.isOn)"
        guard sig != signature || it.menu == nil else { return }
        signature = sig
        let m = NSMenu()
        if let tm = timer.currentMenu() {
            let i = NSMenuItem(title: L("计时器"), action: nil, keyEquivalent: ""); i.submenu = tm; m.addItem(i)
        }
        if keepAwake.isOn {
            let i = NSMenuItem(title: L("防休眠"), action: nil, keyEquivalent: ""); i.submenu = KeepAwakeController.menu(target: keepAwake, on: true); m.addItem(i)
        }
        if !m.items.isEmpty { m.addItem(.separator()) }
        let set = NSMenuItem(title: L("菜单栏读数设置…"), action: #selector(openSettingsAction), keyEquivalent: ""); set.target = self; m.addItem(set)
        let off = NSMenuItem(title: L("关闭菜单栏读数"), action: #selector(turnOff), keyEquivalent: ""); off.target = self; m.addItem(off)
        it.menu = m
    }

    @objc private func openSettingsAction() { openSettings() }
    @objc private func turnOff() { SystemSettings.shared.barEnabled = false }
}
