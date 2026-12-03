import SwiftUI

// 0.41.0（卡 41）：设置「小工具」页里，文本类、图片类这五样开着时就地展开的「用法示例」。
// 写清怎么叫出来：面板口令、小条、粘贴列表；能直接试的给一个按钮（取色、钉住）。口令类的「试试」是那一行自带的按钮（填好例句，不模拟键盘）。

public struct ToolUsageLine: Equatable {
    public let title: String
    public let detail: String
    public let symbol: String
    /// 行尾的按钮（直接去做那件事）；nil = 只是说明
    public let actionTitle: String?
    public enum Action: Equatable { case pickColor, pinClipboard }
    public let action: Action?
}

public enum ToolUsage {
    @MainActor
    public static func lines(for plugin: ToolPlugin) -> [ToolUsageLine] {
        func line(_ title: String, _ detail: String, _ symbol: String, _ actionTitle: String? = nil, _ action: ToolUsageLine.Action? = nil) -> ToolUsageLine {
            ToolUsageLine(title: title, detail: detail, symbol: symbol, actionTitle: actionTitle, action: action)
        }
        let panel = line(L("在面板里"), L("打「%@」，回车复制结果。", TextToolsModule.tryQuery(plugin) ?? ""), "magnifyingglass")
        let bar = line(L("选中文字时"), L("到「选中文字」页的「添加更多动作…」里添加，小条上就有这个按钮。"), "text.cursor")
        let clip = line(L("粘贴列表里"), L("按 → 展开，选「转繁体」「转拼音」这类，转好直接贴回去。"), "doc.on.clipboard")
        switch plugin {
        case .chineseConvert, .pinyin: return [panel, bar, clip]
        case .password:
            return [panel, line(L("更长或不带符号"), L("打「%@」。", cjk ? "密码 24 无符号" : "password 24 plain"), "key")]
        case .colorPick:
            return [line(L("在面板里"), L("打「%@」，点一下屏幕上的颜色，结果可复制成 HEX、RGB 等。", L("取色")), "magnifyingglass", L("现在取色"), .pickColor),
                    line(L("最近取过的颜色"), L("面板的「取色」下面列出最近取过的 10 个，回车复制 HEX，→ 展开其他格式。"), "clock")]
        case .pinScreen:
            return [line(L("钉住剪贴板里最近一条"), L("文字或图片都行；也可以在面板里打「%@」。", L("钉住")), "pin", L("现在钉住"), .pinClipboard),
                    line(L("粘贴列表里"), L("按 → 展开，选「钉在屏幕上」，这一条就钉住。"), "doc.on.clipboard"),
                    line(L("钉住的小窗"), L("拖动换位置，Esc 或点 × 关掉；重启后不会留下。"), "rectangle.on.rectangle")]
        default: return []
        }
    }

    private static var cjk: Bool { ["zh-Hans", "zh-Hant", "ja", "ko"].contains(Localizer.effectiveLanguage) }
}

struct ToolUsageRows: View {
    let plugin: ToolPlugin
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(ToolUsage.lines(for: plugin).enumerated()), id: \.offset) { _, u in
                SettingsRow(u.title, symbol: u.symbol, detail: u.detail) {
                    if let t = u.actionTitle, let a = u.action {
                        Button(t) { run(a) }
                    }
                }
                .padding(.leading, ZSpace.s4)
            }
        }
    }

    @MainActor private func run(_ a: ToolUsageLine.Action) {
        switch a {
        case .pickColor: ColorToolModule.pick()
        case .pinClipboard: PinModule.pinLatest()
        }
    }
}
