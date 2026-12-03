import Foundation

// 每个小工具的示例句：窗口里提示「在面板里直接打这句也能出结果」、设置「面板里能做的事」里的「试试」都用这一份。
// 中文界面给中文句式，其他语言给英文句式（解析器两种都认）；示例句里的数字都是示例，不含任何真实数据。

extension ToolID {
    /// 0.23.0：新增的句式（下周五、首付、劳务报酬、反推几折、满减）只认中文，英文界面不把它们列成示例
    private static func zhOnly(_ s: String) -> [String] { Localizer.effectiveLanguage.hasPrefix("zh") ? [s] : [] }

    public var examples: [String] {
        switch self {
        case .fx: [L("100 美元"), L("5000 日元多少人民币")]
        case .date: [L("到元旦几天"), L("今天+90天")] + Self.zhOnly(L("下周五是几号"))
        case .mortgage: [L("房贷 300万 30年 3.5%")] + Self.zhOnly(L("房价500万 首付3成 30年"))
        case .tax: [L("月薪 30000 到手"), L("年终奖 60000 个税")] + Self.zhOnly(L("劳务报酬 8000 个税"))
        case .holiday: [L("国庆放几天"), L("农历八月十五")]
        case .unit: [L("5 km 转 mi"), L("100 斤 kg")]
        case .timezone: [L("纽约现在几点"), L("下午3点 北京 转 旧金山")]
        case .percent: [L("200 打8折")] + Self.zhOnly(L("原价200 现价160 打几折")) + Self.zhOnly(L("满300减50 买800"))
        case .rmb: [L("大写 12345.67")]
        case .timestamp: ["1730000000", L("时间戳 2026-10-29 20:30")]
        case .random: [L("随机数 1-100"), L("抽签 火锅 烧烤 日料")]
        case .wordcount: [L("字数 把一段文字贴在后面")]
        case .dev: ["uuid", "md5 hello", "base64 hello", "snake hello world"]
        case .calc: ["12*3+4"]
        }
    }
}
