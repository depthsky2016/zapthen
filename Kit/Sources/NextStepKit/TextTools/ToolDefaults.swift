import SwiftUI

// 0.43.0（卡 44）：取色、密码、拼音三个小工具的「默认值」。有会改变默认输出的参数，才有设置（卡 44 设计第三节）：
//   取色  默认复制哪种格式（HEX / RGB / HSL / CSS / Swift），原来固定 HEX
//   密码  默认长度、带不带符号（面板口令里写的「密码 24 无符号」仍然优先）
//   拼音  面板打「拼音 你好」时，哪一种形式排第一、回车复制哪一种（带声调 / 无声调 / 首字母）
// 只存这台 Mac 的 UserDefaults，不同步、不上传；读不到或值不对就回到原来的默认。

public enum PinyinForm: String, CaseIterable, Sendable {
    case tone, plain, initials
    public var title: String {
        switch self {
        case .tone: L("带声调")
        case .plain: L("无声调")
        case .initials: L("首字母")
        }
    }
    /// 对应的文本变换
    public var kind: TextTransformKind {
        switch self {
        case .tone: .pinyinTone
        case .plain: .pinyinPlain
        case .initials: .pinyinInitials
        }
    }
}

public enum ToolDefaults {
    public static let colorFormatKey = "tool.color.defaultFormat"
    public static let passwordLengthKey = "tool.password.length"
    public static let passwordSymbolsKey = "tool.password.symbols"
    public static let pinyinFormKey = "tool.pinyin.form"

    public static func colorFormat(_ d: UserDefaults = .standard) -> ColorFormat {
        d.string(forKey: colorFormatKey).flatMap(ColorFormat.init(rawValue:)) ?? .hex
    }

    public static func password(_ d: UserDefaults = .standard) -> PasswordOptions {
        let length = d.object(forKey: passwordLengthKey) == nil ? PasswordOptions.defaultLength : d.integer(forKey: passwordLengthKey)
        let symbols = d.object(forKey: passwordSymbolsKey) == nil ? true : d.bool(forKey: passwordSymbolsKey)
        return PasswordOptions(length: length, symbols: symbols)
    }

    public static func pinyinForm(_ d: UserDefaults = .standard) -> PinyinForm {
        d.string(forKey: pinyinFormKey).flatMap(PinyinForm.init(rawValue:)) ?? .tone
    }
}

// MARK: 设置块（详情页里的行）

struct ColorDefaultRows: View {
    @AppStorage(ToolDefaults.colorFormatKey) private var raw = ColorFormat.hex.rawValue
    @ObservedObject private var lang = LanguageStore.shared
    var body: some View {
        SettingsRow(L("取到颜色后默认复制"), help: L("取色后马上复制这一种；结果卡里仍然可以点别的格式。")) {
            Picker("", selection: $raw) {
                ForEach(ColorFormat.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
            }
            .labelsHidden().pickerStyle(.menu).fixedSize()
        }
        .settingsFocus(ToolLifecycle.anchorKey(.colorPick, "format"))
    }
}

struct PasswordDefaultRows: View {
    @AppStorage(ToolDefaults.passwordLengthKey) private var length = PasswordOptions.defaultLength
    @AppStorage(ToolDefaults.passwordSymbolsKey) private var symbols = true
    @ObservedObject private var lang = LanguageStore.shared
    var body: some View {
        VStack(spacing: 0) {
            SettingsRow(L("默认长度"), help: L("面板里只打「密码」时用这个长度；打「密码 24」仍然按你写的。")) {
                Stepper(value: Binding(get: { length }, set: { length = min(max($0, PasswordOptions.lengthRange.lowerBound), PasswordOptions.lengthRange.upperBound) }),
                        in: PasswordOptions.lengthRange) { Text(L("%lld 位", length)).font(.system(size: ZSize.body)).monospacedDigit() }
                    .fixedSize()
            }
            SettingsRow(L("默认带符号")) {
                Toggle("", isOn: $symbols).labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
            }
        }
        .settingsFocus(ToolLifecycle.anchorKey(.password, "length"))
    }
}

struct PinyinDefaultRows: View {
    @AppStorage(ToolDefaults.pinyinFormKey) private var raw = PinyinForm.tone.rawValue
    @ObservedObject private var lang = LanguageStore.shared
    var body: some View {
        SettingsRow(L("默认形式"), help: L("面板里打「拼音 你好」时，这一种排在最前，回车直接复制它。")) {
            Picker("", selection: $raw) {
                ForEach(PinyinForm.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
            }
            .labelsHidden().pickerStyle(.segmented).frame(width: 220)
        }
        .settingsFocus(ToolLifecycle.anchorKey(.pinyin, "form"))
    }
}
