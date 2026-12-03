import Foundation

// 时间戳转换（沿用 0.17 的 TimeTool）：10 位秒 / 13 位毫秒 → 本地时间；日期时间 → 时间戳。
// 一句话：`1730000000`、`时间戳 2026-10-29 20:30`、`2026-10-29 20:30:00 转时间戳`、`现在时间戳`。

enum TimestampTool {
    static func defaults(_ ctx: ToolContext) -> [String: String] { ["input": String(Int(ctx.now.timeIntervalSince1970))] }

    static func fields(_ v: [String: String], _ ctx: ToolContext) -> [ToolField] {
        [ToolField("input", L("时间戳或日期时间"), .text, placeholder: "1730000000 / 2026-10-29 20:30:00")]
    }

    static func compute(_ v: [String: String], _ ctx: ToolContext) -> ToolOutput? {
        let t = (v["input"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let utc = TimeZone(identifier: "UTC")!
        if let ns = TimeTool.nanoseconds(from: t) {
            let d = Date(timeIntervalSince1970: Double(ns) / 1e9)
            let secs = ns / 1_000_000_000, frac = ns % 1_000_000_000
            // 小数部分按输入精度显示（毫秒 3 位 / 微秒 6 位 / 纳秒 9 位），末尾的 0 去掉；整秒不带小数
            let digits = t.count == 13 ? 3 : (t.count == 16 ? 6 : (t.count == 19 ? 9 : 0))
            var fracText = ""
            if digits > 0, frac > 0 {
                var f = String(format: "%09lld", frac).prefix(digits)
                while f.hasSuffix("0") { f = f.dropLast() }
                if !f.isEmpty { fracText = "." + f }
            }
            let local = TimeTool.format(d, timeZone: ctx.timeZone) + fracText
            let rel = RelativeDateTimeFormatter()
            rel.locale = ctx.locale
            rel.unitsStyle = .full
            var lines: [ToolOutput.Line] = [.init(L("本地时间"), local), .init(L("时区"), TimeTool.zoneLabel(ctx.timeZone, at: d)), .init("UTC", TimeTool.format(d, timeZone: utc) + fracText),
                                            .init(L("秒"), String(secs)), .init(L("毫秒"), String(ns / 1_000_000)), .init(L("相对现在"), rel.localizedString(for: d, relativeTo: ctx.now))]
            if digits >= 6 { lines.insert(.init(L("微秒"), String(ns / 1000)), at: 5) }
            if digits >= 9 { lines.insert(.init(L("纳秒"), String(ns)), at: 6) }
            return ToolOutput(answer: local, summary: t + " → " + local + " · " + TimeTool.zoneLabel(ctx.timeZone, at: d), lines: lines, plain: local, equation: t + " = " + local)
        }
        if let d = TimeTool.parseDate(t, timeZone: ctx.timeZone) {
            let secs = Int(d.timeIntervalSince1970)
            return ToolOutput(answer: String(secs), summary: t + " → " + String(secs) + " · " + L("毫秒") + " " + String(secs * 1000),
                              lines: [.init(L("秒"), String(secs)), .init(L("毫秒"), String(secs * 1000)), .init(L("时区"), TimeTool.zoneLabel(ctx.timeZone, at: d))], plain: String(secs), equation: t + " = " + String(secs))
        }
        return nil
    }

    static func parse(_ raw: String, _ ctx: ToolContext) -> [String: String]? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let n = Norm.text(s)
        guard n.count <= 50 else { return nil }
        // 纯数字：10 位 / 13 位、以 1 开头（2001～2033 年），不是随便一串数字
        if let g = Rx.full(#"(?:unix\s*)?(1\d{9}|1\d{12}|1\d{15}|1\d{18})\s*(?:转日期|转时间|转成日期|转成时间|转换|是什么时间|是几点|是什么时候|to date|to time)?"#, n), let ts = g[1], TimeTool.timestamp(from: ts) != nil { return ["input": ts] }
        if Rx.full(#"(?:现在|当前|此刻)(?:的)?时间戳|(?:current|now)\s*(?:unix\s*)?timestamp|timestamp now"#, n) != nil { return ["input": TimeTool.format(ctx.now, timeZone: ctx.timeZone)] }
        // 日期时间 → 时间戳：必须有「时间戳 / timestamp」字样
        if let g = Rx.full(#"(?:时间戳|timestamp|unix)\s*[:：]?\s*(\d{4}[-/.年]\d{1,2}[-/.月]\d{1,2}日?(?:[ t]\d{1,2}:\d{2}(?::\d{2})?)?)"#, n) ?? Rx.full(#"(\d{4}[-/.年]\d{1,2}[-/.月]\d{1,2}日?(?:[ t]\d{1,2}:\d{2}(?::\d{2})?)?)\s*(?:转成?|转换成?|换成|是|的)?\s*(?:unix\s*)?(?:时间戳|timestamp)"#, n),
           let dt = g[1] {
            let norm = dt.replacingOccurrences(of: "年", with: "-").replacingOccurrences(of: "月", with: "-").replacingOccurrences(of: "日", with: "").replacingOccurrences(of: "t", with: " ").replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ".", with: "-")
            // 补零成 yyyy-MM-dd[ HH:mm[:ss]]
            let parts = norm.split(separator: " ").map(String.init)
            let date = parts[0].split(separator: "-").map { $0.count == 1 ? "0" + $0 : String($0) }.joined(separator: "-")
            var time = parts.count > 1 ? parts[1] : ""
            if !time.isEmpty { time = time.split(separator: ":").map { $0.count == 1 ? "0" + $0 : String($0) }.joined(separator: ":") }
            let full = time.isEmpty ? date : date + " " + time
            guard TimeTool.parseDate(full, timeZone: ctx.timeZone) != nil else { return nil }
            return ["input": full]
        }
        return nil
    }
}
