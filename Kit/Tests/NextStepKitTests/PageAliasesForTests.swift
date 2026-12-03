@testable import NextStepKit
import Foundation

// 0.25.0 把设置从 7 页并成 6 页（通用 / 选中文字 / 随手面板 / 剪贴板与笔记 / 小工具 / AI 与翻译）。
// 旧离屏渲染用例里的页名沿用这些别名（动作 → 选中文字，服务 → AI 与翻译，应用 → 随手面板，扩展 → 小工具），免得逐个改名。
extension SettingsRootView.Page {
    static var actions: SettingsRootView.Page { .selection }
    static var translate: SettingsRootView.Page { .ai }
    static var apps: SettingsRootView.Page { .panel }
    static var library: SettingsRootView.Page { .tools }
}

extension SettingsSection {
    static var translate: SettingsSection { .ai }
    static var apps: SettingsSection { .general }
}

extension SelectionSettingsPage {
    /// 旧用例里的 `ActionsSettingsContent(model:)`：现在「动作」页是「选中文字」页的一部分
    @MainActor static func preview(model: ActionsSettingsModel, moreOpen: Bool = false) -> SelectionSettingsPage {
        SelectionSettingsPage(model: model, permissions: PermissionsModel(system: SystemSnapshot(model.availability), autoRefresh: false),
                              bar: BarSettings(defaults: UserDefaults(suiteName: "zapthen.preview.\(UUID().uuidString)")!), moreOpen: moreOpen)
    }
}
