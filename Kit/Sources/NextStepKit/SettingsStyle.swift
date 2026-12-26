import SwiftUI
import AppKit

/// 全 App 的强调色：珊瑚，与图标主选项、官网同一色。
/// 0.27.0（作者 2026-10-30「按 A 做」，推翻 10-20 的旧规则）：珊瑚只给「按下就会发生的动作」——光标、选中行的默认动作字、
/// 主按钮、链接、小条默认动作、侧栏当前页图标，每屏不超过 2 处；开关用墨蓝 `switchOn`；选中 / 高亮用中性灰底 `selFill`。
/// 令牌全表在 ZapthenTokens.swift，设计文档 docs/research/2026-10-30-视觉语言与质感.md。
enum ZapthenStyle {
    static let accent = dynamic(0xE0604B, 0xF18E7C)
    /// 浅 / 深两个 sRGB 十六进制值，随外观切换
    static func dynamic(_ light: UInt32, _ dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        func c(_ h: UInt32, _ a: CGFloat) -> NSColor {
            NSColor(srgbRed: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
        }
        return Color(nsColor: NSColor(name: nil) { ap in
            ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? c(dark, darkAlpha) : c(light, lightAlpha)
        })
    }
    /// 设置页的底：浅色 #F5F5F7、卡片白；深色 #1C1C1E、卡片比底亮一档
    static let pageBackground = windowBG
    static let cardFill = groupFill
    static let cardStroke = hairline
    static let cardRadius: CGFloat = ZRadius.group
    /// 小标签 / 取值胶囊：中性
    static let chipFill = hoverFill
    /// 设置窗口根 tint：开关、分段控件取墨蓝；珊瑚由各动作自己显式取
    static let controlTint = switchOn
    /// 品牌头卡：图标天空蓝的极淡底
    static let brandFill = LinearGradient(colors: [dynamic(0xE1ECF9, 0x1F3047), dynamic(0xF0F5FB, 0x1B2638)], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let brandStroke = dynamic(0xC4D8F0, 0x2C3F5A, lightAlpha: 0.9)
}

// MARK: 页面骨架

/// 一页设置：可滚动，顶部是页面大标题，内容纵向排成若干「分组卡片」。
struct SettingsScroll<Content: View>: View {
    var title: String? = nil
    var subtitle: String? = nil
    @ViewBuilder var content: Content
    @ObservedObject private var navigator = SettingsNavigator.shared
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: ZSpace.s5) {
                    if let title { PageTitle(title: title, subtitle: subtitle) }
                    content
                }
                .padding(.horizontal, ZSpace.s6).padding(.top, ZSpace.s6).padding(.bottom, ZSpace.s8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.scrollOwnsGroupSpacing, true)
            }
            .scrollIndicators(.automatic)
            // 设置搜索跳到收在「更多」里的项：「更多」先展开（MoreSection 自己听），这里等布局出来再滚到那一行，高亮一会儿
            .onReceive(navigator.$focusRow.compactMap { $0 }) { key in
                // 常驻快捷方式是一张可拖动的列表，里面的行外层滚不到：滚到整组
                let target = key.hasPrefix("shortcut.pinned.") ? SettingsFocus.pinnedGroup : key
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { withAnimation { proxy.scrollTo(target, anchor: .center) } }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { if navigator.focusRow == key { navigator.focusRow = nil } }
            }
        }
    }
}

/// 0.36.0：组间距由谁管。`SettingsScroll` 自己用 `spacing` 排组，设成 true；不在 `SettingsScroll` 里的组（离屏出图、嵌在别的容器里）
/// 默认 false，由 `SettingsGroup` 自己在下面留一段空，免得「上一组的说明文字」紧贴「下一组的标题」。
private struct ScrollOwnsGroupSpacingKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var scrollOwnsGroupSpacing: Bool {
        get { self[ScrollOwnsGroupSpacingKey.self] }
        set { self[ScrollOwnsGroupSpacingKey.self] = newValue }
    }
}

/// 页面大标题（系统设置那种：大字 + 一句灰色说明）。
struct PageTitle: View {
    let title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: ZSpace.s1) {
            Text(title).font(.system(size: ZSize.query, weight: .semibold)).foregroundStyle(ZapthenStyle.text1)
            if let subtitle { Text(subtitle).font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text2).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.horizontal, 2).padding(.bottom, 2)
    }
}

/// 一个分组：小标题 + 圆角卡片（行与行之间自动加缩进分隔线）+ 脚注。
struct SettingsGroup<Content: View, Accessory: View>: View {
    let title: String?
    let footer: String?
    let accessory: Accessory
    let content: Content
    @Environment(\.scrollOwnsGroupSpacing) private var scrollOwnsSpacing

    init(_ title: String? = nil, footer: String? = nil, @ViewBuilder accessory: () -> Accessory, @ViewBuilder content: () -> Content) {
        self.title = title; self.footer = footer; self.accessory = accessory(); self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ZSpace.s2) {
            if title != nil || Accessory.self != EmptyView.self {
                HStack(alignment: .firstTextBaseline) {
                    if let title { Text(title).font(.system(size: ZSize.label, weight: .semibold)).tracking(0.3).foregroundStyle(ZapthenStyle.text2) }
                    Spacer(minLength: 8)
                    accessory
                }
                .padding(.horizontal, ZSpace.s2)
            }
            SettingsCard { content }
            if let footer {
                Text(footer).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, ZSpace.s2)
            }
        }
        .padding(.bottom, scrollOwnsSpacing ? 0 : ZSpace.s5)
    }
}

extension SettingsGroup where Accessory == EmptyView {
    init(_ title: String? = nil, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, footer: footer, accessory: { EmptyView() }, content: content)
    }
}

/// 圆角卡片：子视图之间自动插分隔线。
struct SettingsCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { subviews in
                ForEach(subviews.indices, id: \.self) { i in
                    subviews[i]
                    if i < subviews.count - 1 { Rectangle().fill(ZapthenStyle.hairline).frame(height: 0.5).padding(.leading, ZSpace.s4) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: ZapthenStyle.cardRadius, style: .continuous).fill(ZapthenStyle.cardFill))
        .overlay(RoundedRectangle(cornerRadius: ZapthenStyle.cardRadius, style: .continuous).strokeBorder(ZapthenStyle.cardStroke, lineWidth: 0.5))
        .clipShape(RoundedRectangle(cornerRadius: ZapthenStyle.cardRadius, style: .continuous))
    }
}

// MARK: 行

/// 设置行：标题（+ 一句说明）+ 右侧控件。0.27.0：设置行不再配图标块（symbol 参数保留以免改 157 处调用，不显示）；只有对象行（App、站点、常驻入口）用真图标 / RowIcon。
struct SettingsRow<Trailing: View>: View {
    let symbol: String?
    let title: String
    let detail: String?
    /// 0.25.0（R4）：说明文字最多一行；更长的解释收进标题后面的「?」，悬停才显示
    let help: String?
    /// 关着的工具：标题降为 text2
    var dimmed = false
    /// 0.29.0：这一行是升级后才有的，标题后面挂一个小「新」字（看过或 14 天后消失）
    var newID: String?
    let trailing: Trailing

    init(_ title: String, symbol: String? = nil, detail: String? = nil, help: String? = nil, dimmed: Bool = false, newID: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title; self.symbol = symbol; self.detail = detail; self.help = help; self.dimmed = dimmed; self.newID = newID; self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: ZSpace.s3) {
            VStack(alignment: .leading, spacing: 2) {
                if let newID {
                    HStack(spacing: ZSpace.s2) {
                        Text(title).font(.system(size: ZSize.body)).foregroundStyle(dimmed ? ZapthenStyle.text2 : ZapthenStyle.text1)
                        NewBadge(id: newID)
                    }
                } else {
                    Text(title).font(.system(size: ZSize.body)).foregroundStyle(dimmed ? ZapthenStyle.text2 : ZapthenStyle.text1)
                }
                if let detail {
                    Text(detail).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: ZSpace.s2)
            trailing
        }
        .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s2)
        .frame(minHeight: detail == nil ? ZRow.settings : ZRow.settingsWithDetail)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        // 长解释不再画「?」：悬停整行时出现
        .help(help ?? "")
    }
}

extension SettingsRow where Trailing == EmptyView {
    init(_ title: String, symbol: String? = nil, detail: String? = nil, help: String? = nil) {
        self.init(title, symbol: symbol, detail: detail, help: help, trailing: { EmptyView() })
    }
}

/// 「标签 + 输入框」一行：标签定宽，输入框占满剩下的宽度、左对齐。
struct FieldRow: View {
    let label: String
    @Binding var text: String
    var prompt: String = ""
    var secure = false
    var mono = false

    var body: some View {
        HStack(spacing: ZSpace.s3) {
            Text(label).font(.system(size: ZSize.body)).frame(width: 104, alignment: .leading).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Group {
                if secure { SecureField("", text: $text, prompt: Text(prompt)) }
                else { TextField("", text: $text, prompt: Text(prompt)) }
            }
            .textFieldStyle(.plain)
            .font(mono ? .system(size: ZSize.body, design: .monospaced) : .system(size: ZSize.body))
            .multilineTextAlignment(.leading)
            .autocorrectionDisabled()
        }
        .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s2)
        .frame(minHeight: ZRow.settings)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 保存行：提示在左，「保存」在右（有改动才能点，主色）。
struct SaveRow: View {
    let note: String
    let enabled: Bool
    let action: () -> Void
    @ObservedObject private var lang = LanguageStore.shared
    var body: some View {
        let saved = note == L("已保存")
        HStack {
            if !note.isEmpty {
                Label(note, systemImage: saved ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: ZSize.meta)).foregroundStyle(saved ? Color.green : Color.orange)
            }
            Spacer()
            Button(L("保存"), action: action).buttonStyle(.borderedProminent).controlSize(.regular).tint(ZapthenStyle.accent).disabled(!enabled)
        }
        .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 点一下跳走的行（官网、隐私、邮件）
struct LinkRow: View {
    let symbol: String
    let title: String
    let value: String
    let url: URL
    var body: some View {
        Button { NSWorkspace.shared.open(url) } label: {
            SettingsRow(title, symbol: symbol) {
                HStack(spacing: ZSpace.s1) {
                    Text(value).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                    Image(systemName: "arrow.up.right").font(.system(size: ZSize.label, weight: .semibold)).foregroundStyle(ZapthenStyle.text3)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: 状态、品牌、页签

/// 一句话状态：绿 = 能用，橙 = 还差一步。带底色的圆角条，比一行彩色字更像「状态」。
struct StatusBanner: View {
    let text: String
    let ok: Bool
    var body: some View {
        let color: Color = ok ? .green : .orange
        HStack(alignment: .firstTextBaseline, spacing: ZSpace.s2) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(color)
            Text(text).font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text1).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: ZapthenStyle.cardRadius, style: .continuous).fill(color.opacity(0.13)))
        .overlay(RoundedRectangle(cornerRadius: ZapthenStyle.cardRadius, style: .continuous).strokeBorder(color.opacity(0.22), lineWidth: 0.5))
        .accessibilityElement(children: .combine)
    }
}

/// 通用页顶部的品牌卡：图标、名字、一句话、版本。
struct BrandHeader: View {
    let version: String?
    @ObservedObject private var lang = LanguageStore.shared
    var body: some View {
        HStack(spacing: ZSpace.s4) {
            Image(nsImage: NSImage(named: "AppIcon") ?? NSApplication.shared.applicationIconImage)
                .resizable().frame(width: 60, height: 60)
            VStack(alignment: .leading, spacing: ZSpace.s1) {
                Text(AppIdentity.productName).font(.system(size: ZSize.result, weight: .semibold)).foregroundStyle(ZapthenStyle.text1)
                Text(L("选中文字，点一下完成下一步")).font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text2)
            }
            Spacer(minLength: 0)
            if let version {
                Text(version).font(.system(size: ZSize.label, weight: .medium).monospacedDigit()).foregroundStyle(ZapthenStyle.text2)
                    .padding(.horizontal, ZSpace.s2).padding(.vertical, ZSpace.s1)
                    .background(Capsule().fill(Color(nsColor: .quaternarySystemFill)))
            }
        }
        .padding(.horizontal, ZSpace.s5).padding(.vertical, ZSpace.s4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: ZapthenStyle.cardRadius + 2, style: .continuous)
                .fill(ZapthenStyle.brandFill)
        )
        .overlay(RoundedRectangle(cornerRadius: ZapthenStyle.cardRadius + 2, style: .continuous).strokeBorder(ZapthenStyle.brandStroke, lineWidth: 0.5))
    }
}

/// 设置窗口左侧栏里的一项：彩色专属图标方块 + 文字（像系统设置），选中页底用中性灰。0.47.0：六页都用 `sidebar.*` 专属图标，不再用细线符号。
/// 0.54.0：一页内容超过一屏时拆成页内分栏（规则见 docs/research/2026-11-05-提醒体系-设置分页-启动分期.md 第二节）
struct SettingsTabs<T: Hashable>: View {
    @Binding var selection: T
    let tabs: [(T, String)]
    var body: some View {
        Picker("", selection: $selection) {
            ForEach(tabs, id: \.0) { Text($0.1).tag($0.0) }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
    }
}

struct SidebarItem: View {
    let iconID: String
    let title: String
    let selected: Bool
    var badge: String? = nil
    var dot = false
    /// 0.29.0：这一页里有没看过的「新」行：中性色小圆点
    var newDot = false
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: ZSpace.s2) {
                ZIcon(id: iconID, size: 22).frame(width: 20)
                Text(title).font(.system(size: ZSize.body, weight: selected ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: ZSpace.s1)
                if dot { Circle().fill(ZapthenStyle.accent).frame(width: 7, height: 7).accessibilityLabel(L("有权限没开")) }
                else if newDot { Circle().fill(ZapthenStyle.text2).frame(width: 6, height: 6).accessibilityLabel(L("有新内容")) }
                if let badge {
                    Text(badge).font(.system(size: ZSize.label, weight: .semibold).monospacedDigit()).foregroundStyle(ZapthenStyle.text2)
                        .padding(.horizontal, ZSpace.s2).padding(.vertical, 2).background(Capsule().fill(ZapthenStyle.chipFill))
                }
            }
            .padding(.horizontal, ZSpace.s2 + 2).frame(height: ZRow.sidebar)
            .foregroundStyle(ZapthenStyle.text1)
            .background(RoundedRectangle(cornerRadius: ZRadius.control + 2, style: .continuous)
                .fill(selected ? ZapthenStyle.selFill : (hovering ? ZapthenStyle.hoverFill : Color.clear)))
            .contentShape(RoundedRectangle(cornerRadius: ZRadius.control + 2, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}


/// 设置页里可以被「跳到」的行（收在「更多」里的项）的标识
public enum SettingsFocus {
    public static let copyFallback = "more.copyFallback"
    /// 0.54.0：「选中小条」页的第二栏（记到哪里、摘录、搜索）
    public static let recordTab = "selection.record"
    public static let linkClean = "more.linkClean"
    public static let onboarding = "more.onboarding"
    /// 0.28.0：通用页的「全部快捷键」总览
    public static let shortcutsOverview = "shortcut.overview"
    public static let pinnedGroup = "pinned.group"
    /// 0.71.0：「随手面板」页的「备用搜索」一组、「菜单栏」页的「下拉菜单」一组
    public static let fallbackGroup = "panel.fallback"
    public static let menuGroup = "menubar.menu"
    /// 0.71.0：「剪贴板」页的「标签」一行
    public static let clipTags = "clipboard.tags"
    /// 0.33.0：「剪贴板与笔记」页的「文件架」一组
    public static let shelfGroup = "shelf.group"
    /// 0.58.6：「AI 与翻译」页填模型的那一组（没配密钥点「问一下」时直接跳到这里）
    public static let modelGroup = "ai.model"
    /// 各页「更多」里收着的行：设置搜索 / 面板里搜到它们时，那一页的「更多」自动展开（页面与 `MoreSection` 共用这一份）
    public static func moreKeys(_ page: SettingsRootView.Page) -> Set<String> {
        switch page {
        case .general: [onboarding]
        case .selection: [copyFallback]
        case .clipboard: [linkClean]
        default: []
        }
    }
    /// 0.29.0：通用页「提示我新功能」开关、「关于 → 更新内容」
    public static let whatsNewTips = "whatsnew.tips"
    public static let releaseNotes = "whatsnew.notes"
}

/// 让一行能被设置搜索定位：给它 id，被定位时淡底高亮
struct SettingsFocusable: ViewModifier {
    let key: String
    @ObservedObject private var navigator = SettingsNavigator.shared
    func body(content: Content) -> some View {
        content.id(key)
            .background(RoundedRectangle(cornerRadius: ZRadius.control + 2, style: .continuous).fill(navigator.focusRow == key ? ZapthenStyle.selFill : Color.clear))
    }
}

extension View {
    func settingsFocus(_ key: String) -> some View { modifier(SettingsFocusable(key: key)) }
}

/// 页底统一的「更多」：不常用的项收在这里，默认折叠（R4）。focusKeys：被设置搜索定位到其中一项时自动展开
struct MoreSection<Content: View>: View {
    @State private var open: Bool
    let focusKeys: Set<String>
    @ViewBuilder var content: Content
    @ObservedObject private var lang = LanguageStore.shared
    @ObservedObject private var navigator = SettingsNavigator.shared

    /// 被定位到的行在这个「更多」里吗
    static func wants(focus: String?, keys: Set<String>) -> Bool { focus.map(keys.contains) ?? false }

    init(open: Bool = false, focusKeys: Set<String> = [], @ViewBuilder content: () -> Content) {
        _open = State(initialValue: open || Self.wants(focus: SettingsNavigator.shared.focusRow, keys: focusKeys))
        self.focusKeys = focusKeys
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ZSpace.s5) {
            Button { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } } label: {
                HStack(spacing: ZSpace.s1) {
                    Image(systemName: "chevron.right").font(.system(size: ZSize.label, weight: .semibold)).rotationEffect(.degrees(open ? 90 : 0))
                    Text(L("更多")).font(.system(size: ZSize.label, weight: .semibold)).tracking(0.3)
                    Spacer()
                }
                .foregroundStyle(ZapthenStyle.text2).padding(.horizontal, ZSpace.s2).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open { content }
        }
        .onReceive(navigator.$focusRow.compactMap { $0 }) { key in
            if Self.wants(focus: key, keys: focusKeys), !open { withAnimation(.easeOut(duration: 0.15)) { open = true } }
        }
    }
}
