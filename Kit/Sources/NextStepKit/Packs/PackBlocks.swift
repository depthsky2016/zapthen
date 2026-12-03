import Foundation

// 0.53.0（卡 56）界面块词表：包只能给数据，字号 / 颜色 / 间距全由原生定。
// 词表：hero / row / progress / list / note / button(copy|tap|reroll|open-settings) / tap / divider；颜色只收语义色。

public enum PackTone: String, Sendable {
    case neutral, positive, negative, accent, muted

    init(_ s: Any?) {
        switch (s as? String)?.lowercased() {
        case "positive": self = .positive
        case "negative": self = .negative
        case "accent": self = .accent
        case "muted", "quiet": self = .muted
        default: self = .neutral
        }
    }
}

public struct PackBlock: Equatable, Sendable {
    public enum Kind: String, Sendable { case hero, row, progress, list, note, button, tap, divider }
    public enum ButtonAction: String, Sendable { case copy, tap, reroll, openSettings = "open-settings", call }

    public var kind: Kind
    /// hero：大数字；row：值；note：正文；button / tap：按钮文字
    public var text: String = ""
    /// row：标签；progress：左侧说明
    public var label: String = ""
    /// hero：单位；
    public var unit: String = ""
    /// hero：下面的说明；progress：右侧说明（默认百分比）
    public var caption: String = ""
    /// progress：0...1
    public var fraction: Double = 0
    public var items: [String] = []
    public var action: ButtonAction = .copy
    /// button(copy)：要复制的文字；tap：点一下飘出的字
    public var payload: String = ""
    public var tone: PackTone = .neutral
    /// button / tap：有名字 = 点下去调包里的 `action(name, values, ctx)`（有状态的动作：开始 / 结束计时…），返回新的块
    public var name: String = ""
    /// 金额类内容（今日已赚、时薪、月累计…）：分享图默认打码，只有用户在包设置里打开「分享图显示金额」才露出。打码做在渲染层，所有包共用；实时卡本身不受影响
    public var sensitive: Bool = false

    /// 一次渲染最多收多少块、每段文字最多多长（防包出怪）
    public static let maxBlocks = 40
    public static let maxText = 500

    init?(json d: [String: Any]) {
        guard let k = (d["type"] as? String).flatMap(Kind.init(rawValue:)) else { return nil }
        kind = k
        func s(_ key: String) -> String {
            if let v = d[key] as? String { return String(v.prefix(Self.maxText)) }
            if let n = d[key] as? NSNumber { return PackFormat.number(n.doubleValue) }
            return ""
        }
        text = s("text"); label = s("label"); unit = s("unit"); caption = s("caption"); payload = s("payload")
        if text.isEmpty { text = s("value") }
        tone = PackTone(d["tone"])
        sensitive = (d["sensitive"] as? Bool) ?? false
        if let f = (d["value"] as? NSNumber)?.doubleValue ?? (d["fraction"] as? NSNumber)?.doubleValue, k == .progress { fraction = min(max(f.isFinite ? f : 0, 0), 1) }
        if k == .progress { text = "" }
        items = ((d["items"] as? [Any]) ?? []).compactMap { $0 as? String }.prefix(20).map { String($0.prefix(Self.maxText)) }
        if k == .button || k == .tap {
            name = String((d["name"] as? String ?? "").prefix(40))
            if k == .tap { action = .tap } else { action = (d["action"] as? String).flatMap(ButtonAction.init(rawValue:)) ?? .copy }
            if !name.isEmpty, action != .openSettings, action != .reroll { action = .call }
        }
    }

    /// 打码：`sensitive` 块的 `text`（hero / row 的数）里每个数字换成「•」，货币符号、小数点、千分位留着，看得出是一笔钱但不知道多少（¥86.21 → ¥••.••）；
    /// `list` 的条目同样处理；说明文字（caption / label）不动
    public func masked() -> PackBlock {
        guard sensitive else { return self }
        var b = self
        func mask(_ s: String) -> String { String(s.map { $0.isNumber ? "\u{2022}" : $0 }) }
        b.text = mask(text); b.items = items.map(mask)
        if kind == .hero || kind == .row { b.caption = caption }
        return b
    }

    public static func decode(_ any: Any?) -> [PackBlock] {
        ((any as? [Any]) ?? []).prefix(maxBlocks).compactMap { ($0 as? [String: Any]).flatMap(PackBlock.init(json:)) }
    }
}

/// `render` 的返回：一个可选标题 + 块
public struct PackRender: Equatable, Sendable {
    public var title: String
    public var blocks: [PackBlock]
    public init(title: String = "", blocks: [PackBlock]) { self.title = title; self.blocks = blocks }

    init?(json: Any?) {
        guard let d = json as? [String: Any] else { return nil }
        self.title = (d["title"] as? String).map { String($0.prefix(80)) } ?? ""
        self.blocks = PackBlock.decode(d["blocks"])
    }
}

/// `answer` 的返回行：0～3 行
public struct PackAnswerRow: Equatable, Sendable {
    public var title: String
    public var detail: String
    public var copy: String
    /// 回车打开实时卡 / 表单（默认 true）
    public var opens: Bool

    public static func decode(_ any: Any?) -> [PackAnswerRow] {
        ((any as? [Any]) ?? []).prefix(3).compactMap { item in
            guard let d = item as? [String: Any], let t = d["title"] as? String, !t.isEmpty else { return nil }
            return PackAnswerRow(title: String(t.prefix(160)), detail: String((d["detail"] as? String ?? "").prefix(200)),
                                 copy: String((d["copy"] as? String ?? "").prefix(400)), opens: (d["opens"] as? Bool) ?? true)
        }
    }
}

/// `readout` 的返回
public struct PackReadoutValue: Equatable, Sendable {
    public var title: String
    public var value: String
    public var tone: PackTone

    init?(json: Any?) {
        guard let d = json as? [String: Any], let v = d["value"] as? String, !v.isEmpty else { return nil }
        title = String((d["title"] as? String ?? "").prefix(60)); value = String(v.prefix(80)); tone = PackTone(d["tone"])
    }
}
