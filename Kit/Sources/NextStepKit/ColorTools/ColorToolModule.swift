import SwiftUI
import AppKit

// 0.41.0（卡 41）：取色在底座上的全部注册。模块不另造窗口、定时器、联网层：
//   取色      一条命令「取色」，可固定到常驻快捷方式、可绑快捷键                                      → CommandTable（B4）
//   口令      面板打「取色」：第一行去取色，后面列出最近取过的 10 个颜色（回车复制 HEX，→ 展开其余格式）   → PanelProviderRegistry（B9）
//   结果      取到后出结果卡（HEX / RGB / HSL / CSS / Swift 都能点着复制），默认已复制 HEX               → 现有的工具结果卡 ToolResultModel
//   列表      最近取过的 10 个颜色，只存本机                                                           → UserListStore（B9）
// 取色用系统自带的放大镜取色器（NSColorSampler），不需要屏幕录制权限。没加载「屏幕取色」时：命令不出现、口令不解析、不读不写任何文件。

/// 取色器：真的用系统放大镜；单测换成假的（不能在单测里拉起放大镜，那要人手点）
@MainActor
public protocol ColorSampling: AnyObject {
    /// 用户点了屏幕上一点 → 那个点的颜色；按 Esc 取消 → nil
    func pick(_ completion: @escaping @MainActor (RGB8?) -> Void)
}

@MainActor
public final class SystemColorSampler: ColorSampling {
    private let sampler = NSColorSampler()
    public init() {}
    public func pick(_ completion: @escaping @MainActor (RGB8?) -> Void) {
        sampler.show { color in
            let rgb = color.flatMap { $0.usingColorSpace(.sRGB) }.map { RGB8(red: Double($0.redComponent), green: Double($0.greenComponent), blue: Double($0.blueComponent)) }
            MainActor.assumeIsolated { completion(rgb) }
        }
    }
}

@MainActor
public enum ColorToolModule {
    /// App 层接的：出结果卡、把文字写进剪贴板、底部轻提示
    public static var present: (ToolResultModel) -> Void = { _ in }
    public static var copyText: (String) -> Void = { _ in }
    public static var showMessage: (String) -> Void = { _ in }
    public static var track: (TelemetryEvent) -> Void = { Telemetry.shared.track($0) }
    public static var sampler: ColorSampling?
    public static var recent = RecentColorStore()
    /// 0.43.0：默认复制哪种格式从这里读（单测换成自己的 suite）
    public static var defaults = UserDefaults.standard

    public static let pickCommandID = "color.pick"
    public static let copyCommandID = "color.copy"
    public static let providerID = "color.panel"

    /// 面板口令「取色」的写法（匹配数据）：各语言常用叫法都认，整句等于其中一个
    public static let panelKeywords = ["取色", "取色器", "屏幕取色", "color picker", "pick color", "eyedropper", "colour picker", "カラーピッカー", "スポイト", "색상 추출", "스포이트", "farbe aufnehmen", "pipette", "cuentagotas"]

    public static func install(commands: CommandTable = .shared, providers: PanelProviderRegistry = .shared) {
        commands.register(CommandSpec(id: pickCommandID, title: { L("取色") }, symbol: "eyedropper", plugin: .colorPick, group: { L("屏幕取色") }) { _ in pick() })
        commands.register(CommandSpec(id: copyCommandID, title: { L("复制颜色") }, symbol: "eyedropper", plugin: .colorPick, canPin: false, canBind: false) { call in
            copy(payload: call.payload)
        })
        providers.register(PanelProvider(id: providerID, plugin: .colorPick, match: .keyword(panelKeywords), maxRows: RecentColorStore.limit + 1) { _, _ in
            MainActor.assumeIsolated { .rows(panelRows()) }
        })
    }

    // MARK: 面板口令

    /// 第一行去取色，后面是最近取过的颜色
    static func panelRows() -> [ProviderRow] {
        var rows = [ProviderRow(title: L("取色"), detail: L("在屏幕上点一下，拿到那个点的颜色"), symbol: "eyedropper", score: 990, commandID: pickCommandID)]
        let primary = ToolDefaults.colorFormat(defaults)
        for c in recent.list() {
            let actions = ColorFormat.allCases.filter { $0 != primary }.map {
                ProviderAction(title: L("复制 %@", $0.label), symbol: "doc.on.doc", commandID: copyCommandID, payload: payload($0, c))
            }
            rows.append(ProviderRow(title: c.string(.hex), detail: c.string(primary == .hex ? .rgb : primary), symbol: ColorSwatch.rowSymbol(c.hexDigits), score: 980,
                                    commandID: copyCommandID, payload: payload(primary, c), actions: actions))
        }
        return rows
    }

    static func payload(_ f: ColorFormat, _ c: RGB8) -> String { "\(f.rawValue)|\(c.hexDigits)" }

    /// 命令「复制颜色」的随行文字：格式|六位十六进制
    static func copy(payload: String) {
        let parts = payload.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2, let f = ColorFormat(rawValue: parts[0]), let c = RGB8(hex: parts[1]) else { return }
        copyText(c.string(f))
        track(.colorPick(format: f))
        showMessage(L("已复制 %@", f.label))
    }

    // MARK: 取色

    /// 拉起系统放大镜。取到：记进最近、默认复制 HEX、出结果卡；按 Esc 取消：什么也不发生
    public static func pick() {
        let s = sampler ?? SystemColorSampler()
        sampler = s
        s.pick { rgb in
            guard let rgb else { return }
            picked(rgb)
        }
    }

    static func picked(_ rgb: RGB8) {
        recent.add(rgb)
        let f = ToolDefaults.colorFormat(defaults)
        copyText(rgb.string(f))
        track(.colorPick(format: f))
        present(card(for: rgb))
    }

    /// 结果卡：色块 + 五种格式（点哪行复制哪种）+ 再取一个
    public static func card(for rgb: RGB8) -> ToolResultModel {
        let result = ToolResultModel(title: L("取到的颜色"), symbol: "eyedropper", body: .color(ColorCard(rgb: rgb)), iconID: "tool.colorPick")
        result.flash = L("已复制 %@", ToolDefaults.colorFormat(defaults).label)
        result.onCopyFormat = { [weak result] f in
            copyText(rgb.string(f))
            track(.colorPick(format: f))
            result?.showFlash(L("已复制 %@", f.label))
        }
        result.buttons = [
            ToolResultModel.Button(id: "again", title: L("再取一个"), symbol: "eyedropper", primary: true) { pick() },
        ]
        return result
    }
}

/// 结果卡里的色块与格式行
public struct ColorCard: Equatable {
    public let rgb: RGB8
    public init(rgb: RGB8) { self.rgb = rgb }
}

public enum ColorSwatch {
    /// 面板结果行的特殊符号：`color:<六位十六进制>`，行视图据此画色块
    public static func rowSymbol(_ hex: String) -> String { "color:" + hex }
    public static func hex(inSymbol symbol: String) -> String? {
        guard symbol.hasPrefix("color:") else { return nil }
        let h = String(symbol.dropFirst(6))
        return RGB8(hex: h) != nil ? h : nil
    }
}

extension Color {
    init(rgb: RGB8) { self.init(.sRGB, red: Double(rgb.r) / 255, green: Double(rgb.g) / 255, blue: Double(rgb.b) / 255, opacity: 1) }
}

/// 面板行左边的色块（和别的行图标同尺寸）
struct ColorSwatchIcon: View {
    let hex: String
    var size: CGFloat = 28
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let s = size * 0.82
        RoundedRectangle(cornerRadius: ZRadius.tile(s), style: .continuous)
            .fill(RGB8(hex: hex).map { Color(rgb: $0) } ?? Color.gray)
            .overlay(RoundedRectangle(cornerRadius: ZRadius.tile(s), style: .continuous).strokeBorder(scheme == .dark ? Color.white.opacity(0.22) : Color.black.opacity(0.14), lineWidth: 0.75))
            .frame(width: s, height: s)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// 结果卡正文：大色块 + 五行格式
struct ColorCardView: View {
    let card: ColorCard
    let copy: (ColorFormat) -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VStack(alignment: .leading, spacing: ZSpace.s3) {
            RoundedRectangle(cornerRadius: ZRadius.control, style: .continuous)
                .fill(Color(rgb: card.rgb))
                .overlay(RoundedRectangle(cornerRadius: ZRadius.control, style: .continuous).strokeBorder(scheme == .dark ? Color.white.opacity(0.22) : Color.black.opacity(0.14), lineWidth: 0.75))
                .frame(height: 44)
            VStack(spacing: 0) {
                ForEach(card.rgb.allFormats, id: \.format) { item in
                    Button { copy(item.format) } label: {
                        HStack(spacing: ZSpace.s3) {
                            Text(item.format.label).font(.system(size: ZSize.label, weight: .medium)).foregroundStyle(ZapthenStyle.text2).frame(width: 40, alignment: .leading)
                            Text(item.value).font(.system(size: ZSize.meta, design: .monospaced)).foregroundStyle(ZapthenStyle.text1).lineLimit(2).truncationMode(.tail)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            Image(systemName: "doc.on.doc").font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3)
                        }
                        .padding(.vertical, ZSpace.s1)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L("复制 %@", item.format.label))
                }
            }
        }
        .padding(ZSpace.s4)
    }
}
