import SwiftUI

// 0.42.0（卡 42）设置 → 小工具 →「日期时间」类 →「每日一点」：一行开关 + 试试（小工具页统一画），开着时就地展开这一块：
// 勾选内容源（加载后默认只勾「每日一词」）、「我会了」记了几条 + 清空、一句来源与许可。

struct DailySettingsRows: View {
    @ObservedObject private var settings = DailySettings.shared
    @ObservedObject private var lang = LanguageStore.shared
    @State private var cleared = false
    private let module: DailyModule
    init(module: DailyModule = .shared) { self.module = module }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(DailySourceID.allCases, id: \.self) { s in
                SettingsRow(s.title, detail: L("%lld 条", module.entryCount(s))) {
                    Toggle("", isOn: Binding(get: { settings.isOn(s) }, set: { settings.setOn(s, $0) }))
                        .labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
                }
            }
            let known = module.knownCount
            SettingsRow(L("我会了"), detail: cleared ? L("已清空") : L("已记 %lld 条，这些不会再出现", known)) {
                Button(L("清空")) { module.clearKnown(); cleared = true }.disabled(known == 0)
            }
            if !module.hasContentForLanguage {
                SettingsRow(L("当前界面语言暂时没有内容"), detail: L("目前的内容是中文的，其它语言以后补。"))
            }
            SettingsRow(L("内容来源"), detail: L("词条为原创（CC0），诗词为公版古籍，全部离线随包。"), help: L("每日一词的词条、释义和例句是 Zapthen 原创编写（CC0）；诗词是公版古籍，作者都在 1900 年之前。全部离线，随 App 打包，不联网。")) {
                EmptyView()
            }
        }
        .padding(.leading, ZSpace.s4)
        .onChange(of: settings.enabledSources) { _, _ in cleared = false }
    }
}

extension SettingsBlockRegistry {
    /// 0.42.0：「每日一点」开着时就地展开内容源
    func registerDailyPack() {
        register(SettingsBlock(plugin: .spark) { DailySettingsRows() })
    }
}
