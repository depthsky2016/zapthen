import Foundation

// 0.53.0（卡 56）工具包清单：`pack.json` 的容错解码。
// 规矩：缺字段有默认、类型不对的字段当没写、未知字段忽略；只有 id / version 缺了或不合格式才整份作废（返回 nil）。
// 设计全文 docs/research/2026-11-03-在线工具包系统设计.md 第三节，字段表见 docs/packs.md。

/// 一段多语言文字：JSON 里可以是一个字符串（所有语言共用），也可以是 `{"zh-Hans": …, "en": …}`。
/// 取法：界面语言精确匹配 → 同语系（zh-Hant 缺了不回落到 zh-Hans，先看 en）→ en → zh-Hans → 任意一条。
public struct PackText: Equatable, Sendable {
    public var values: [String: String]
    public init(_ values: [String: String] = [:]) { self.values = values }
    public init(plain: String) { self.values = ["*": plain] }

    init?(json: Any?) {
        if let s = json as? String { self.values = ["*": String(s.prefix(400))]; return }
        guard let d = json as? [String: Any] else { return nil }
        var out: [String: String] = [:]
        for (k, v) in d { if let s = v as? String, !s.isEmpty { out[k] = String(s.prefix(400)) } }
        guard !out.isEmpty else { return nil }
        self.values = out
    }

    public var isEmpty: Bool { values.isEmpty }

    public func resolve(_ language: String) -> String {
        if let s = values["*"] { return s }
        if let s = values[language] { return s }
        let base = language.split(separator: "-").first.map(String.init) ?? language
        if base == "zh" {
            // 繁体缺了先看英文再回落简体；简体缺了看英文
            if let s = values[language == "zh-Hant" ? "zh-Hans" : "zh-Hant"], language != "zh-Hant" { _ = s }
        } else if let s = values.first(where: { $0.key == base || $0.key.hasPrefix(base + "-") })?.value { return s }
        return values["en"] ?? values["zh-Hans"] ?? values.values.sorted().first ?? ""
    }

    /// 八语里缺了哪些（`*` 视为全齐）
    public func missing(_ languages: [String]) -> [String] {
        values["*"] != nil ? [] : languages.filter { values[$0] == nil }
    }
}

public struct PackIcon: Equatable, Sendable {
    /// 64×64 画布上的 SVG path 数据（M L H V C Q Z，大小写都认；弧线不支持）
    public var path: String
    /// 底色分类：对应 `ZIconPalette.base` 的键，认不出用 calc
    public var tint: String
}

public struct PackTriggers: Equatable, Sendable {
    public var prefix: [String] = []
    public var keyword: [String] = []
    public var pinyin: [String] = []
    public var isEmpty: Bool { prefix.isEmpty && keyword.isEmpty && pinyin.isEmpty }
}

/// 设置 / 输入的一个字段，类型复用 `ToolField.Kind`
public struct PackField: Equatable, Sendable {
    public enum Kind: String, Sendable { case number, text, date, choice, multiline, time }
    public var id: String
    public var label: PackText
    public var kind: Kind
    public var suffix: PackText?
    public var placeholder: PackText?
    public var defaultValue: String
    public var choices: [(value: String, label: PackText)]
    public var required: Bool

    public static func == (a: PackField, b: PackField) -> Bool {
        a.id == b.id && a.label == b.label && a.kind == b.kind && a.suffix == b.suffix && a.placeholder == b.placeholder
            && a.defaultValue == b.defaultValue && a.required == b.required && a.choices.map(\.value) == b.choices.map(\.value)
    }

    init?(json: Any) {
        guard let d = json as? [String: Any], let id = d["id"] as? String, PackManifest.validField(id) else { return nil }
        self.id = id
        self.label = PackText(json: d["label"]) ?? PackText(plain: id)
        self.kind = (d["kind"] as? String).flatMap(Kind.init(rawValue:)) ?? .text
        self.suffix = PackText(json: d["suffix"])
        self.placeholder = PackText(json: d["placeholder"])
        if let s = d["default"] as? String { defaultValue = String(s.prefix(200)) }
        else if let n = d["default"] as? NSNumber { defaultValue = PackFormat.number(n.doubleValue) }
        else { defaultValue = "" }
        self.required = (d["required"] as? Bool) ?? false
        var cs: [(String, PackText)] = []
        for c in (d["choices"] as? [Any]) ?? [] {
            if let cd = c as? [String: Any], let v = cd["value"] as? String { cs.append((v, PackText(json: cd["label"]) ?? PackText(plain: v))) }
            else if let s = c as? String { cs.append((s, PackText(plain: s))) }
        }
        self.choices = cs
    }

    /// 转成表单控件用的 `ToolField`（时间字段用文字框，格式 HH:mm）
    public func toolField(language: String) -> ToolField {
        let k: ToolField.Kind
        switch kind {
        case .number: k = .number
        case .text, .time: k = .text
        case .date: k = .date
        case .multiline: k = .multiline
        case .choice: k = .choice(choices.map { ToolChoice($0.value, $0.label.resolve(language)) })
        }
        let ph = placeholder?.resolve(language) ?? (kind == .time ? "HH:mm" : nil)
        return ToolField(id, label.resolve(language), k, suffix: suffix?.resolve(language), placeholder: ph)
    }
}

public enum PackFormat {
    /// 数字写成最短的十进制（整数不带小数点）
    static func number(_ v: Double) -> String {
        v == v.rounded() && abs(v) < 1e15 ? String(Int64(v)) : String(v)
    }
}

public struct PackManifest: Equatable, Sendable {
    /// 当前 App 认的运行时接口版本
    public static let supportedAPI = 1
    public static let knownCapabilities: Set<String> = ["calendar", "workProfile", "meetings", "rates", "store", "fetch"]
    public static let knownSurfaces: Set<String> = ["row", "form", "live", "readout", "share"]

    public var id: String
    public var version: String
    public var api: Int
    public var minApp: String
    public var title: PackText
    public var subtitle: PackText
    public var aliases: [PackText]
    public var icon: PackIcon?
    public var category: String
    public var triggers: PackTriggers
    public var settings: [PackField]
    public var inputs: [PackField]
    public var surfaces: Set<String>
    public var capabilities: Set<String>
    public var fetchAllow: [String]
    /// 实时卡刷新间隔（秒，最短 1）；0 = 没有实时卡
    public var refresh: Double
    public var defaultOn: Bool

    public static func validID(_ s: String) -> Bool { s.range(of: #"^[a-z0-9][a-z0-9-]{0,31}$"#, options: .regularExpression) != nil }
    static func validField(_ s: String) -> Bool { s.range(of: #"^[A-Za-z][A-Za-z0-9_]{0,31}$"#, options: .regularExpression) != nil }
    public static func validVersion(_ s: String) -> Bool { s.range(of: #"^\d{1,4}(\.\d{1,4}){0,2}$"#, options: .regularExpression) != nil }

    /// 解码；id / version 不合格返回 nil
    public init?(data: Data) {
        guard let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        self.init(json: d)
    }

    init?(json d: [String: Any]) {
        guard let id = d["id"] as? String, Self.validID(id), let version = d["version"] as? String, Self.validVersion(version) else { return nil }
        self.id = id
        self.version = version
        self.api = (d["api"] as? Int) ?? 1
        self.minApp = ((d["minApp"] as? String).flatMap { Self.validVersion($0) ? $0 : nil }) ?? "0"
        self.title = PackText(json: d["title"]) ?? PackText(plain: id)
        self.subtitle = PackText(json: d["subtitle"]) ?? PackText()
        self.aliases = ((d["aliases"] as? [Any]) ?? []).compactMap { PackText(json: $0) }
        if let i = d["icon"] as? [String: Any], let p = i["path"] as? String, !p.isEmpty, p.count <= 2000 {
            self.icon = PackIcon(path: p, tint: (i["tint"] as? String) ?? "calc")
        }
        self.category = (d["category"] as? String) ?? "fun"
        var t = PackTriggers()
        if let td = d["triggers"] as? [String: Any] {
            func list(_ k: String) -> [String] { ((td[k] as? [Any]) ?? []).compactMap { $0 as? String }.filter { !$0.isEmpty && $0.count <= 40 } }
            t.prefix = list("prefix"); t.keyword = list("keyword"); t.pinyin = list("pinyin")
        }
        self.triggers = t
        self.settings = ((d["settings"] as? [Any]) ?? []).compactMap { PackField(json: $0) }
        self.inputs = ((d["inputs"] as? [Any]) ?? []).compactMap { PackField(json: $0) }
        let surf = ((d["surfaces"] as? [Any]) ?? []).compactMap { $0 as? String }
        self.surfaces = Set(surf).intersection(Self.knownSurfaces)
        self.capabilities = Set(((d["capabilities"] as? [Any]) ?? []).compactMap { $0 as? String })
        self.fetchAllow = (((d["fetch"] as? [String: Any])?["allow"] as? [Any]) ?? []).compactMap { $0 as? String }.map { $0.lowercased() }
        let r = (d["refresh"] as? NSNumber)?.doubleValue ?? 0
        self.refresh = r <= 0 ? 0 : max(1, r)
        self.defaultOn = (d["defaultOn"] as? Bool) ?? false
    }

    /// 本包要求的能力里有 App 不认识的 → 不加载（比悄悄少一块功能好）
    public var unknownCapabilities: [String] { capabilities.subtracting(Self.knownCapabilities).sorted() }
    public var hasLive: Bool { surfaces.contains("live") && refresh >= 1 }
    public var hasReadout: Bool { surfaces.contains("readout") }
    public var hasRow: Bool { surfaces.contains("row") && !triggers.isEmpty }
    public var hasForm: Bool { surfaces.contains("form") || !inputs.isEmpty || !settings.isEmpty }

    public func name(_ language: String) -> String { title.resolve(language) }
}

/// 版本比较：按点分数字逐段比（缺的段按 0）
public enum PackVersion {
    public static func parts(_ s: String) -> [Int] { s.split(separator: ".").map { Int($0) ?? 0 } }
    public static func compare(_ a: String, _ b: String) -> ComparisonResult {
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l < r ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }
    public static func isNewer(_ a: String, than b: String) -> Bool { compare(a, b) == .orderedDescending }
}
