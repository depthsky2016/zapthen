import SwiftUI

// 0.55.0 菜单栏收纳的设置块（0.56.0 起放在「菜单栏」页）

struct MenuBarTidySettingsRows: View {
    @AppStorage(MenuBarTidy.autoSecondsKey) private var seconds = MenuBarTidy.defaultAutoSeconds
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        VStack(spacing: 0) {
            SettingsRow(L("放出后自动收起"), help: L("拖图标时会等你拖完。")) {
                Picker("", selection: $seconds) {
                    ForEach(MenuBarTidy.autoChoices, id: \.self) { Text(label($0)).tag($0) }
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
            .settingsFocus(ToolLifecycle.anchorKey(.menuBarTidy, "auto"))
        }
    }

    private func label(_ s: Int) -> String {
        if s == 0 { return L("不自动") }
        return s == 60 ? L("1 分钟") : L("%lld 秒", s)
    }
}
