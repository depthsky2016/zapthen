import SwiftUI

// 0.43.0：内置设置块的登记表从 ToolsSettingsPage.swift 搬到底座目录——设置页（列表 + 详情页）一个具体工具的设置视图也不认识，
// 它只按 `ToolPlugin.settingsBlock` 声明去 `SettingsBlockRegistry` 里取（foundation_guard 规则 16）。

extension SettingsBlockRegistry {
    /// 现有的三块：汇率的常用币种、网页快开的网站表、健康的三组设置。新插件在自己的文件里登记，不用改这里
    func registerBuiltins() {
        register(SettingsBlock(plugin: .fx) { FXCommonCurrenciesRow() })
        register(SettingsBlock(plugin: .webShortcut) { WebShortcutRows() })
        register(SettingsBlock(plugin: .menuBarTidy) { MenuBarTidySettingsRows() })
        register(SettingsBlock(plugin: .health, placement: .afterCategory) { HealthSettingsGroups() })
        // 0.37.0：日期时间类的两个新插件，各自一组
        register(SettingsBlock(plugin: .countdown, placement: .afterCategory) { CountdownSettingsGroup() })
        register(SettingsBlock(plugin: .nextMeeting, placement: .afterCategory) { MeetingSettingsGroup() })
        register(SettingsBlock(plugin: .quotes, placement: .afterCategory) { QuoteSettingsGroups() })
        // 0.39.0：网站面板——开着时就地展开网站列表
        register(SettingsBlock(plugin: .web) { WebPanelSettingsRows() })
        registerSystemPack()
        // 0.43.0：取色、密码、拼音有默认值（详情页里：默认值 + 用法示例）；繁简、钉在屏幕上没有设置
        register(SettingsBlock(plugin: .colorPick) { VStack(spacing: 0) { ColorDefaultRows(); ToolUsageRows(plugin: .colorPick) } })
        register(SettingsBlock(plugin: .password) { VStack(spacing: 0) { PasswordDefaultRows(); ToolUsageRows(plugin: .password) } })
        register(SettingsBlock(plugin: .pinyin) { VStack(spacing: 0) { PinyinDefaultRows(); ToolUsageRows(plugin: .pinyin) } })
        // 0.42.0：每日一点——开着时就地展开内容源
        registerDailyPack()
        // 0.44.0：网络小工具——关注的域名、公共 DNS、内网 IP 显示
        registerNetPack()
        // 0.53.0：趣味与在线小工具——工作档案、包列表、每包设置、取目录状态
        register(SettingsBlock(plugin: .packs, placement: .afterCategory) { PackSettingsGroups(module: PackModule.shared) })
    }
}
