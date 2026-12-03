import Foundation

// 卡 17：计算稿纸。多行，每行即时出结果；`ans` 是上一个有结果的行，`a = 3` 定义变量；
// 「5 km 转 mi」「3 GB in MB」「30 c 转 f」这类单位换算用 Foundation 的 Measurement。纯逻辑，没有任何系统调用。
// 汇率不做（要联网，进不阻塞）。

public enum ScratchPad {
    public struct Line: Equatable, Sendable {
        /// 这一行右边显示的结果；空行、注释、算不出来的行是 nil
        public var result: String?
        public var value: Double?
        /// 0.23.0 A9：换算出来的单位（"km"）；没有单位是空串
        public var unit: String = ""
        /// 0.23.0 A9：这一行是「合计」行
        public var isTotal = false
        public init(result: String? = nil, value: Double? = nil, unit: String = "", isTotal: Bool = false) { self.result = result; self.value = value; self.unit = unit; self.isTotal = isTotal }
    }

    public static let maxLines = 200
    public static let maxLineLength = 200

    public static func evaluate(_ text: String) -> [Line] {
        var vars: [String: Double] = [:]
        var out: [Line] = []
        /// 0.23.0 A9：上一个空行 / 合计行之后的数值行（合计只加这一段）
        var block: [(Double, String)] = []
        for (i, raw) in text.components(separatedBy: "\n").enumerated() {
            if i >= maxLines { out.append(Line()); continue }
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { block = [] }
            guard !line.isEmpty, line.count <= maxLineLength, !line.hasPrefix("//"), !line.hasPrefix("#") else { out.append(Line()); continue }
            if totalRx.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil {
                // 合计 / sum / total：把上面这一段（到上一个空行或合计行）的结果加起来；有单位的只加同一种单位
                guard let unit = block.first?.1 else { out.append(Line()); continue }
                let sum = block.filter { $0.1 == unit }.reduce(0) { $0 + $1.0 }
                vars["ans"] = sum
                out.append(Line(result: Calculator.format(sum) + (unit.isEmpty ? "" : " " + unit), value: sum, unit: unit, isTotal: true))
                block = []
                continue
            }
            var name: String?
            var expr = line
            if let m = assign.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
               let r1 = Range(m.range(at: 1), in: line), let r2 = Range(m.range(at: 2), in: line) {
                let n = String(line[r1]).lowercased()
                if n != "ans", n != "pi", n != "e" { name = n; expr = String(line[r2]) }
            }
            if let (v, unit) = Units.convert(expr, variables: vars) ?? Calculator.value(of: expr, variables: vars).map({ ($0, "") }) {
                if let name { vars[name] = v }
                vars["ans"] = v
                block.append((v, unit))
                out.append(Line(result: Calculator.format(v) + (unit.isEmpty ? "" : " " + unit), value: v, unit: unit))
            } else {
                out.append(Line())
            }
        }
        return out
    }

    private static let totalRx = try! NSRegularExpression(pattern: #"^(?:合计|总计|总和|共计|小计|sum|total|subtotal)\s*[:：=]?\s*$"#, options: [.caseInsensitive])
    private static let assign = try! NSRegularExpression(pattern: #"^([\p{L}_][\p{L}\p{N}_]*)\s*=\s*(.+)$"#)

    /// 0.23.0 A9：「复制全部结果」——有结果的行，一行一个结果（纯数字加单位，不带「=」），可以直接贴进表格
    public static func allResults(_ lines: [Line]) -> String { lines.compactMap(\.result).joined(separator: "\n") }

    /// 光标所在那一行（UTF-16 位置）的行号
    public static func lineIndex(in text: String, utf16Location loc: Int) -> Int {
        let ns = text as NSString
        let upto = ns.substring(to: max(0, min(loc, ns.length)))
        return upto.reduce(0) { $1 == "\n" ? $0 + 1 : $0 }
    }
}

// MARK: - 单位

public enum Units {
    struct Def { let names: [String]; let unit: Dimension; let display: String }

    static let table: [Def] = [
        // 长度
        Def(names: ["m", "meter", "meters", "metre", "米"], unit: UnitLength.meters, display: "m"),
        Def(names: ["km", "kilometer", "kilometers", "公里", "千米"], unit: UnitLength.kilometers, display: "km"),
        Def(names: ["cm", "centimeter", "centimeters", "厘米"], unit: UnitLength.centimeters, display: "cm"),
        Def(names: ["mm", "millimeter", "millimeters", "毫米"], unit: UnitLength.millimeters, display: "mm"),
        Def(names: ["mi", "mile", "miles", "英里"], unit: UnitLength.miles, display: "mi"),
        Def(names: ["ft", "foot", "feet", "英尺"], unit: UnitLength.feet, display: "ft"),
        Def(names: ["inch", "inches", "in", "英寸"], unit: UnitLength.inches, display: "in"),
        Def(names: ["yd", "yard", "yards", "码"], unit: UnitLength.yards, display: "yd"),
        // 重量
        Def(names: ["kg", "kilogram", "kilograms", "千克", "公斤"], unit: UnitMass.kilograms, display: "kg"),
        Def(names: ["g", "gram", "grams", "克"], unit: UnitMass.grams, display: "g"),
        Def(names: ["mg", "milligram", "毫克"], unit: UnitMass.milligrams, display: "mg"),
        Def(names: ["lb", "lbs", "pound", "pounds", "磅"], unit: UnitMass.pounds, display: "lb"),
        Def(names: ["oz", "ounce", "ounces", "盎司"], unit: UnitMass.ounces, display: "oz"),
        Def(names: ["ton", "tons", "吨"], unit: UnitMass.metricTons, display: "t"),
        Def(names: ["斤"], unit: UnitMass(symbol: "斤", converter: UnitConverterLinear(coefficient: 0.5)), display: "斤"),
        Def(names: ["两"], unit: UnitMass(symbol: "两", converter: UnitConverterLinear(coefficient: 0.05)), display: "两"),
        // 温度
        Def(names: ["c", "°c", "℃", "celsius", "摄氏度", "摄氏"], unit: UnitTemperature.celsius, display: "°C"),
        Def(names: ["f", "°f", "℉", "fahrenheit", "华氏度", "华氏"], unit: UnitTemperature.fahrenheit, display: "°F"),
        Def(names: ["k", "kelvin", "开尔文"], unit: UnitTemperature.kelvin, display: "K"),
        // 数据大小（kb/mb/gb/tb 按十进制，和访达一致；kib/mib/gib/tib 按 1024）
        Def(names: ["bit", "bits", "比特"], unit: UnitInformationStorage.bits, display: "bit"),
        Def(names: ["b", "byte", "bytes", "字节"], unit: UnitInformationStorage.bytes, display: "B"),
        Def(names: ["kb", "kilobyte", "kilobytes"], unit: UnitInformationStorage.kilobytes, display: "KB"),
        Def(names: ["mb", "megabyte", "megabytes"], unit: UnitInformationStorage.megabytes, display: "MB"),
        Def(names: ["gb", "gigabyte", "gigabytes"], unit: UnitInformationStorage.gigabytes, display: "GB"),
        Def(names: ["tb", "terabyte", "terabytes"], unit: UnitInformationStorage.terabytes, display: "TB"),
        Def(names: ["kib"], unit: UnitInformationStorage.kibibytes, display: "KiB"),
        Def(names: ["mib"], unit: UnitInformationStorage.mebibytes, display: "MiB"),
        Def(names: ["gib"], unit: UnitInformationStorage.gibibytes, display: "GiB"),
        Def(names: ["tib"], unit: UnitInformationStorage.tebibytes, display: "TiB"),
        // 时间
        Def(names: ["ms", "millisecond", "milliseconds", "毫秒"], unit: UnitDuration.milliseconds, display: "ms"),
        Def(names: ["s", "sec", "second", "seconds", "秒"], unit: UnitDuration.seconds, display: "s"),
        Def(names: ["min", "minute", "minutes", "分钟", "分"], unit: UnitDuration.minutes, display: "min"),
        Def(names: ["h", "hr", "hour", "hours", "小时"], unit: UnitDuration.hours, display: "h"),
        Def(names: ["d", "day", "days", "天", "日"], unit: UnitDuration(symbol: "d", converter: UnitConverterLinear(coefficient: 86_400)), display: "d"),
        Def(names: ["w", "week", "weeks", "周", "星期"], unit: UnitDuration(symbol: "w", converter: UnitConverterLinear(coefficient: 604_800)), display: "w"),
        // 0.20.0 补：中式长度、面积、体积、速度
        Def(names: ["尺"], unit: UnitLength(symbol: "尺", converter: UnitConverterLinear(coefficient: 1.0 / 3)), display: "尺"),
        Def(names: ["寸"], unit: UnitLength(symbol: "寸", converter: UnitConverterLinear(coefficient: 1.0 / 30)), display: "寸"),
        Def(names: ["里"], unit: UnitLength(symbol: "里", converter: UnitConverterLinear(coefficient: 500)), display: "里"),
        Def(names: ["nmi", "海里"], unit: UnitLength.nauticalMiles, display: "nmi"),
        Def(names: ["m2", "sqm", "㎡", "平方米", "平米", "平方公尺"], unit: UnitArea.squareMeters, display: "m²"),
        Def(names: ["km2", "平方公里", "平方千米"], unit: UnitArea.squareKilometers, display: "km²"),
        Def(names: ["ha", "hectare", "hectares", "公顷"], unit: UnitArea.hectares, display: "ha"),
        Def(names: ["亩"], unit: UnitArea(symbol: "亩", converter: UnitConverterLinear(coefficient: 2000.0 / 3)), display: "亩"),
        Def(names: ["sqft", "ft2", "平方英尺"], unit: UnitArea.squareFeet, display: "ft²"),
        Def(names: ["acre", "acres", "英亩"], unit: UnitArea.acres, display: "acre"),
        Def(names: ["l", "liter", "liters", "litre", "litres", "升"], unit: UnitVolume.liters, display: "L"),
        Def(names: ["ml", "毫升"], unit: UnitVolume.milliliters, display: "mL"),
        Def(names: ["gal", "gallon", "gallons", "加仑"], unit: UnitVolume.gallons, display: "gal"),
        Def(names: ["m3", "立方米"], unit: UnitVolume.cubicMeters, display: "m³"),
        Def(names: ["m/s", "米每秒", "米/秒"], unit: UnitSpeed.metersPerSecond, display: "m/s"),
        Def(names: ["km/h", "kmh", "kph", "公里每小时", "千米每小时", "公里/小时", "千米/小时"], unit: UnitSpeed(symbol: "km/h", converter: UnitConverterLinear(coefficient: 1.0 / 3.6)), display: "km/h"),
        Def(names: ["mph", "英里每小时", "英里/小时"], unit: UnitSpeed(symbol: "mph", converter: UnitConverterLinear(coefficient: 0.44704)), display: "mph"),
        Def(names: ["knot", "knots", "节"], unit: UnitSpeed(symbol: "kn", converter: UnitConverterLinear(coefficient: 1852.0 / 3600)), display: "kn"),
    ]

    /// 哪一类单位（系统自带的单位是私有子类，不能比类型）
    static func category(_ u: Dimension) -> Int {
        if u is UnitLength { return 0 }
        if u is UnitMass { return 1 }
        if u is UnitTemperature { return 2 }
        if u is UnitInformationStorage { return 3 }
        if u is UnitDuration { return 4 }
        if u is UnitArea { return 5 }
        if u is UnitVolume { return 6 }
        if u is UnitSpeed { return 7 }
        return -1
    }

    static func find(_ name: String) -> Def? {
        let n = name.trimmingCharacters(in: .whitespaces).lowercased()
        guard !n.isEmpty, n.count <= 12 else { return nil }
        return table.first { $0.names.contains(n) }
    }

    /// 连接词，长的在前（「转换成」先于「转」）
    static let keywords = [" in ", " to ", " as ", "换算成", "换算为", "折算成", "转换成", "换成", "转成", "转为", "折合", "等于", "=>", "->", "→", "转", "到"]

    /// 「5 km 转 mi」→ (3.10686, "mi")。单位不认识、不是同一类（长度转重量）、左边不是数字或算式都返回 nil。
    public static func convert(_ line: String, variables: [String: Double] = [:]) -> (Double, String)? {
        guard let p = parse(line, variables: variables) else { return nil }
        let out = Measurement<Dimension>(value: p.value, unit: p.from.unit).converted(to: p.to.unit).value
        guard out.isFinite else { return nil }
        return (Calculator.roundSignificant(abs(out) < 1e-9 ? 0 : out, digits: 6), p.to.display)
    }

    struct Parsed { let value: Double; let from: Def; let to: Def }

    static func parse(_ line: String, variables: [String: Double] = [:]) -> Parsed? {
        for kw in keywords {
            guard let r = line.range(of: kw, options: .caseInsensitive) else { continue }
            let left = String(line[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            let right = String(line[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            guard !left.isEmpty, let to = find(right) else { continue }
            let chars = Array(left)
            for i in 1..<max(chars.count, 1) {
                let suffix = String(chars[i...]).trimmingCharacters(in: .whitespaces)
                guard let from = find(suffix), category(from.unit) == category(to.unit),
                      let v = Calculator.value(of: String(chars[..<i]), variables: variables) else { continue }
                return Parsed(value: v, from: from, to: to)
            }
        }
        return nil
    }

    /// 类别的名字与单位（小工具窗口的下拉用）
    static let categoryIDs = [0, 1, 2, 3, 4, 5, 6, 7]
    static func defs(inCategory c: Int) -> [Def] { table.filter { category($0.unit) == c } }
}

// MARK: - 稿纸的内容存取

public struct CalcPadStore {
    public static let key = "calcPadText"
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    public func load() -> String { defaults.string(forKey: Self.key) ?? "" }
    public func save(_ text: String) { defaults.set(String(text.prefix(20_000)), forKey: Self.key) }
}
