import Foundation

// 一句话 → 工具。只在有把握时出结果：每个工具的解析器都要求关键词或完整句式，
// 一串普通数字、普通词、算式都不会被认成工具（算式归 Calculator）。

public enum ToolParser {
    /// 解析顺序：越具体越靠前（大写 / 时间戳 / 房贷 / 个税 → 汇率 → 时区 → 节假日与农历 → 日期 → 百分比 → 单位）
    static let order: [ToolID] = [.wordcount, .dev, .random, .rmb, .timestamp, .mortgage, .tax, .fx, .timezone, .holiday, .date, .percent, .unit]

    public static func parse(_ raw: String, ctx: ToolContext) -> ToolMatch? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // 0.23.0：字数统计的文字可以很长（关键词后面整段），不受 80 字限制
        if ctx.isLoaded(.wordcount), text.count > 80, let values = WordCountTool.parse(text, ctx), let out = ToolEngine.compute(.wordcount, values: values, ctx: ctx) {
            return ToolMatch(tool: .wordcount, values: values, output: out)
        }
        // 0.24.0：开发者工具的前缀命令（`json {…}`、`md5 文字`）可以很长、可以多行
        if ctx.isLoaded(.dev), let values = DevTool.parse(text, ctx), let out = ToolEngine.compute(.dev, values: values, ctx: ctx) {
            return ToolMatch(tool: .dev, values: ToolEngine.normalized(.dev, values: values, ctx: ctx), output: out)
        }
        guard !text.isEmpty, text.count <= 80, !text.contains("\n") else { return nil }
        // 0.22.0：先试原句，不行再试归一后的句子（中文数字、口语壳、「换多少」这类连接词）。原句优先，「五一」「十一」这类节日名不会被误改
        let variants = variants(of: text)
        for tool in order where ctx.isLoaded(tool) {
            for v in variants {
                guard let values = parseValues(tool, v, ctx), let out = ToolEngine.compute(tool, values: values, ctx: ctx) else { continue }
                return ToolMatch(tool: tool, values: ToolEngine.normalized(tool, values: values, ctx: ctx), output: out)
            }
        }
        return nil
    }

    static func variants(of text: String) -> [String] {
        let n = QueryNormalizer.normalize(text)
        return n == text || n.isEmpty ? [text] : [text, n]
    }

    /// 0.22.0 H4：认出了是哪个工具（解析出了值），但没算出结果——面板给一行「打开 X（已填…）」，窗口里在出错的字段下写原因
    public struct Partial: Equatable, Sendable {
        public let tool: ToolID
        public let values: [String: String]
        /// 已填内容的简短描述（「30 年、商贷利率 3.5%」）
        public let filled: String
        /// 第一条出错原因（没有就是 nil）
        public let reason: String?
    }

    public static func partial(_ raw: String, ctx: ToolContext) -> Partial? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 80, !text.contains("\n") else { return nil }
        for tool in order where ctx.isLoaded(tool) {
            for v in variants(of: text) {
                guard let values = parseValues(tool, v, ctx), !values.isEmpty else { continue }
                let full = ToolEngine.normalized(tool, values: values, ctx: ctx)
                guard ToolEngine.compute(tool, values: values, ctx: ctx) == nil else { continue }
                let issues = ToolEngine.issues(tool, values: full, ctx: ctx)
                return Partial(tool: tool, values: values, filled: filledText(tool, values: values, full: full, ctx: ctx), reason: issues.sorted { $0.key < $1.key }.first?.value)
            }
        }
        return nil
    }

    /// 「已填」的描述：只列句子里写到的字段，按表单顺序；空值（没写清的）不列
    static func filledText(_ tool: ToolID, values: [String: String], full: [String: String], ctx: ToolContext) -> String {
        var parts: [String] = []
        for f in ToolEngine.fields(tool, values: full, ctx: ctx) {
            guard let v = values[f.id], !v.isEmpty else { continue }
            switch f.kind {
            case .choice(let cs): parts.append(cs.first { $0.value == v }?.label ?? v)
            default: parts.append((f.suffix == "%" ? "" : f.label + " ") + v + (f.suffix.map { $0 == "%" ? "%" : " " + $0 } ?? ""))
            }
        }
        return parts.joined(separator: "、")
    }

    /// 遥测用：这句话的「句式类别」，不含任何原文
    public enum Shape: String, Sendable { case bareNumber = "bare_number", numberWord = "number_word", keywordOnly = "keyword_only", keywordNumber = "keyword_number", sentence, other }

    public static func shape(of raw: String) -> Shape {
        let t = QueryNormalizer.normalize(raw)
        let hasDigit = t.contains { $0.isNumber }
        let letters = t.filter { $0.isLetter }.count
        if hasDigit && letters == 0 { return .bareNumber }
        if !hasDigit && letters > 0 { return letters <= 6 ? .keywordOnly : .sentence }
        if hasDigit && letters > 0 { return letters <= 12 ? .keywordNumber : .sentence }
        return .other
    }

    static func parseValues(_ tool: ToolID, _ text: String, _ ctx: ToolContext) -> [String: String]? {
        switch tool {
        case .fx: FXTool.parse(text, ctx)
        case .date: DateTool.parse(text, ctx)
        case .mortgage: MortgageTool.parse(text, ctx)
        case .tax: TaxTool.parse(text, ctx)
        case .holiday: HolidayTool.parse(text, ctx)
        case .unit: UnitTool.parse(text, ctx)
        case .timezone: TimeZoneTool.parse(text, ctx)
        case .percent: PercentTool.parse(text, ctx)
        case .rmb: RMBTool.parse(text, ctx)
        case .timestamp: TimestampTool.parse(text, ctx)
        case .random: RandomTool.parse(text, ctx)
        case .wordcount: WordCountTool.parse(text, ctx)
        case .dev: DevTool.parse(text, ctx)
        case .calc: nil
        }
    }

    /// 「小工具」「tools」这类总入口的别名
    static let hubNames = ["小工具", "工具", "工具箱", "tools", "toolbox", "widgets"]
}
