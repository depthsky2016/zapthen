import SwiftUI
import AppKit

// 2026-12-02「装上以来」页（方向 B「你的小条」，卡 `docs/tasks/2026-12-02-卡-装上以来-实装.md`）。
// - 顶上是用户点得最多的三个动作拼成的小条：直接用真实的 `BarView`（同一套胶囊、描边、阴影、第一格珊瑚），整体放大，不另画一个像的；
// - 小条下面那行色块代表被选中的字，只画选区底色和灰条，不画字；
// - 分享图和页面是同一份小条视图，图上只有次数、动作名和日期。
// 文案只说事实：不排名、不出现「连续」、不显示还差多少。

/// 页面和分享图要的东西：数据 + 动作名。动作名由 `ActionCatalog` 取（内置动作的名字，或用户自己给自定义动作起的名字）
public struct SinceContent {
    public var yearbook: Yearbook
    public var catalog: ActionCatalog
    public var calendar: Calendar
    public init(yearbook: Yearbook, catalog: ActionCatalog, calendar: Calendar = .current) {
        self.yearbook = yearbook; self.catalog = catalog; self.calendar = calendar
    }

    var barItems: [BarItem] {
        yearbook.topActions.map { a in
            let id = ActionID(rawValue: a.action)
            return BarItem(action: id, label: catalog.shortTitle(id), symbol: catalog.symbol(id))
        }
    }

    func number(_ v: Int) -> String {
        let f = NumberFormatter(); f.numberStyle = .decimal; f.locale = Locale(identifier: Localizer.effectiveLanguage)
        return f.string(from: NSNumber(value: v)) ?? "\(v)"
    }

    /// 「10 月 19 日」（中文按全局规则数字两边加空格）/「Oct 19」
    func monthDay(_ d: Date) -> String {
        let lang = Localizer.effectiveLanguage
        let f = DateFormatter(); f.locale = Locale(identifier: lang); f.calendar = calendar; f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate("MMMd")
        let s = f.string(from: d)
        guard lang.hasPrefix("zh") || lang == "ja" else { return s }
        // 中文「10月19日」→「10 月 19 日」：汉字和数字之间加半角空格
        return s.replacingOccurrences(of: #"(\d)(\p{Han})"#, with: "$1 $2", options: .regularExpression)
            .replacingOccurrences(of: #"(\p{Han})(\d)"#, with: "$1 $2", options: .regularExpression)
    }

    func clock(_ d: Date) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: d)
        return String(format: "%d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
}

// MARK: 小条（真实视图放大）

/// 把子视图按比例放大，同时把它占的位置也放大（`scaleEffect` 只改画面不改布局）
struct ScaledToFit: Layout {
    var scale: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let s = subviews.first else { return .zero }
        let z = s.sizeThatFits(.unspecified)
        return CGSize(width: z.width * scale, height: z.height * scale)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let s = subviews.first else { return }
        s.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: ProposedViewSize(s.sizeThatFits(.unspecified)))
    }
}

/// 放大的真实小条 + 每格下面的次数和动作名 + 一行被选中的字（色块）
struct SinceBarHero: View {
    let content: SinceContent
    var scale: CGFloat = 2.4

    /// 与 `BarView` 同一组尺寸：外圈阴影边距、左右内边距、格宽、格间距
    private var lead: CGFloat { (BarPlacement.shadowInset + ZSpace.s1) * scale }
    private var cell: CGFloat { BarMetrics.itemWidth * scale }
    private var gap: CGFloat { 1 * scale }

    var body: some View {
        VStack(spacing: 0) {
            ScaledToFit(scale: scale) {
                BarView(model: BarModel(items: content.barItems)).scaleEffect(scale).allowsHitTesting(false)
            }
            .accessibilityHidden(true)
            .padding(.top, -(BarPlacement.shadowInset * scale - ZSpace.s3))     // 阴影边距只留够阴影本身，不在卡片顶上空出一大块
            // 每格正下方：次数 + 动作名。和小条用同一组尺寸排，所以对得齐
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(content.yearbook.topActions.enumerated()), id: \.offset) { i, a in
                    VStack(spacing: 2) {
                        Text(content.number(a.count)).font(.system(size: ZSize.row, weight: .semibold).monospacedDigit()).foregroundStyle(ZapthenStyle.text1)
                        Text(content.barItems[i].label).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(width: cell + gap)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, lead)
            .frame(width: barWidth, alignment: .leading)
            .padding(.top, -BarPlacement.shadowInset * scale + ZSpace.s2)
            RedactedSelection(width: barWidth - lead * 2).padding(.top, ZSpace.s5)
        }
    }

    /// 放大后的小条整宽（含阴影边距）：格子 + 竖线 + 「…」+ 内边距
    private var barWidth: CGFloat {
        let n = CGFloat(content.yearbook.topActions.count)
        let inner = n * BarMetrics.itemWidth + (n + 1) * 1 + 0.5 + 24 + ZSpace.s1 * 2
        return (inner + BarPlacement.shadowInset * 2) * scale
    }
}

/// 一截被选中的文字：只画选区底色和几根灰条，不画字
struct RedactedSelection: View {
    let width: CGFloat
    var body: some View {
        HStack(spacing: 6) {
            ForEach([0.34, 0.22, 0.28, 0.16], id: \.self) { f in
                RoundedRectangle(cornerRadius: 3).fill(ZapthenStyle.text1.opacity(0.55)).frame(width: (width - 36) * f, height: 9)
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 3).fill(Color(nsColor: .selectedTextBackgroundColor)))
        .accessibilityHidden(true)
    }
}

/// 按月的柱子：只画有记录以来的月份（数据层已经截好）
struct SinceMonthBars: View {
    let months: [Yearbook.MonthFact]
    let number: (Int) -> String
    var height: CGFloat = 56

    var body: some View {
        let top = max(months.map(\.count).max() ?? 1, 1)
        HStack(alignment: .bottom, spacing: ZSpace.s2) {
            ForEach(Array(months.enumerated()), id: \.offset) { i, m in
                VStack(spacing: ZSpace.s1) {
                    Text(m.count > 0 ? number(m.count) : " ").font(.system(size: ZSize.label).monospacedDigit()).foregroundStyle(ZapthenStyle.text2)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    RoundedRectangle(cornerRadius: ZRadius.key).fill(ZapthenStyle.switchOn)
                        .frame(height: max(3, height * CGFloat(m.count) / CGFloat(top)))
                    // 跨年时 1 月那根写年份
                    Text(verbatim: m.month == 1 && i > 0 ? String(m.year) : "\(m.month)")
                        .font(.system(size: ZSize.label).monospacedDigit()).foregroundStyle(ZapthenStyle.text3)
                }
                .frame(maxWidth: 36)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: height + 36, alignment: .bottom)
    }
}

// MARK: 设置页

/// 设置里的「装上以来」一页。数据由 App 注入（`SinceCenter.load`），设置窗口打开这页时在后台现算。
public struct SinceSettingsPage: View {
    @ObservedObject var model: ActionsSettingsModel
    @ObservedObject private var center = SinceCenter.shared
    @ObservedObject private var lang = LanguageStore.shared
    @Environment(\.settingsPageVisible) private var visible
    @State private var note: String?

    public init(model: ActionsSettingsModel) { self.model = model }

    public var body: some View {
        SettingsScroll {
            if let y = center.yearbook, !y.isEmpty {
                SinceSettingsBody(content: SinceContent(yearbook: y, catalog: ActionCatalog(config: model.config)), note: note,
                                  save: { save(y) }, copy: { copy(y) })
            } else {
                PageTitle(title: L("装上以来"), subtitle: center.loading ? nil : L("用一阵之后这里会有数字"))
            }
        }
        .onAppear { if visible { appeared() } }
        .onChange(of: visible) { _, v in if v { appeared() } }
    }

    private func appeared() {
        center.reload()
        center.markShown()
    }

    private func png(_ y: Yearbook) -> Data? {
        SinceShareCard.png(content: SinceContent(yearbook: y, catalog: ActionCatalog(config: model.config)),
                           dark: NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
    }

    private func save(_ y: Yearbook) {
        guard let data = png(y), center.saveImage(data) else { return }
        note = L("已存到下载")
        Telemetry.shared.track(.yearbookShareSince(via: .save))
    }

    private func copy(_ y: Yearbook) {
        guard let data = png(y) else { return }
        center.copyImage(data)
        note = L("已复制")
        Telemetry.shared.track(.yearbookShareSince(via: .copy))
    }
}

/// 页面正文（不带数据加载，离屏出图直接用它）
struct SinceSettingsBody: View {
    let content: SinceContent
    var note: String? = nil
    var save: () -> Void = {}
    var copy: () -> Void = {}

    var body: some View {
        let y = content.yearbook
        VStack(alignment: .leading, spacing: ZSpace.s5) {
            HStack(alignment: .firstTextBaseline) {
                PageTitle(title: L("装上以来"))
                Spacer()
                if let start = y.recordsStart {
                    Text(L("自 %@ 开始记录", content.monthDay(start))).font(.system(size: ZSize.meta).monospacedDigit()).foregroundStyle(ZapthenStyle.text2)
                }
            }
            SettingsCard {
                SinceBarHero(content: content)
                    .padding(.vertical, ZSpace.s5)
                    .frame(maxWidth: .infinity)
            }
            if y.months.count >= 2 {
                SettingsGroup(L("每个月做完的步数")) {
                    SinceMonthBars(months: y.months, number: content.number)
                        .padding(.horizontal, ZSpace.s4).padding(.top, ZSpace.s3).padding(.bottom, ZSpace.s2)
                }
            }
            SettingsGroup {
                fact("text.cursor", .clipboard, L("选中后一步做完"), L("%@ 次", content.number(y.count(.steps))))
                fact("rectangle.on.rectangle", .tool(.text), L("小条弹出来"), L("%@ 次", content.number(y.count(.barShown))))
                if y.count(.clipsSaved) > 0 {
                    fact("doc.on.clipboard", .note, L("存进剪贴板历史"), L("%@ 条", content.number(y.count(.clipsSaved))))
                }
                if let b = y.busiestDay { fact("calendar", .tool(.dateTime), L("最忙的一天 %@", content.monthDay(b.day)), L("%@ 步", content.number(b.count))) }
                if let l = y.latestStep { fact("moon", .tool(.timer), L("最晚的一次 %@", content.monthDay(l)), content.clock(l)) }
                fact("sun.max", .tool(.health), L("用到它的日子"), L("%@ 天", content.number(y.activeDays)))
            }
            HStack(spacing: ZSpace.s3) {
                Button(L("存成图片"), action: save).buttonStyle(.borderedProminent).tint(ZapthenStyle.accent)
                Button(L("复制图片"), action: copy)
                if let note { Text(note).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2) }
                Spacer()
                Text(L("图上只有次数和动作名")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text3)
            }
            .padding(.horizontal, 2)
        }
    }

    private func fact(_ symbol: String, _ kind: RowKind, _ title: String, _ value: String) -> some View {
        HStack(spacing: ZSpace.s3) {
            TypeTile(kind: kind, symbol: symbol, size: 24)
            Text(title).font(.system(size: ZSize.body).monospacedDigit()).foregroundStyle(ZapthenStyle.text1)
            Spacer()
            Text(value).font(.system(size: ZSize.body).monospacedDigit()).foregroundStyle(ZapthenStyle.text2)
        }
        .padding(.horizontal, ZSpace.s4).frame(height: ZRow.settings + 4)
    }
}

// MARK: 分享图

/// 分享图：540×720 pt，2× 出 1080×1440。浅深各一版，跟随外观
public struct SinceShareCard: View {
    let content: SinceContent
    let dark: Bool
    /// 产品里用 App 图标；离屏单测里传资源目录里的那张
    var icon: NSImage? = nil
    public static let size = CGSize(width: 540, height: 720)

    static func hex(_ h: UInt32) -> Color { Color(red: Double((h >> 16) & 255) / 255, green: Double((h >> 8) & 255) / 255, blue: Double(h & 255) / 255) }

    public var body: some View {
        let y = content.yearbook
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: ZSpace.s2) {
                Image(nsImage: icon ?? NSImage(named: "AppIcon") ?? NSApplication.shared.applicationIconImage).resizable().frame(width: 28, height: 28)
                Text(verbatim: AppIdentity.productName).font(.system(size: ZSize.body, weight: .semibold)).foregroundStyle(ZapthenStyle.text1)
                Spacer()
                if let start = y.recordsStart {
                    Text(L("自 %@ 开始记录", content.monthDay(start))).font(.system(size: ZSize.meta).monospacedDigit()).foregroundStyle(ZapthenStyle.text2)
                }
            }
            Spacer(minLength: ZSpace.s6)
            Text(L("装上以来，选中文字之后")).font(.system(size: ZSize.result)).foregroundStyle(ZapthenStyle.text2)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(L("点了")).font(.system(size: ZSize.result)).foregroundStyle(ZapthenStyle.text1)
                Text(content.number(y.count(.steps))).font(.system(size: 72, weight: .semibold).monospacedDigit()).foregroundStyle(ZapthenStyle.text1)
                Text(L("下")).font(.system(size: ZSize.result)).foregroundStyle(ZapthenStyle.text1)
            }
            Spacer(minLength: ZSpace.s6)
            SinceBarHero(content: content, scale: 2.2).frame(maxWidth: .infinity)
            Spacer(minLength: ZSpace.s6)
            HStack {
                Text(L("小条弹出 %@ 次 · 剪贴板存下 %@ 条", content.number(y.count(.barShown)), content.number(y.count(.clipsSaved))))
                    .font(.system(size: ZSize.meta).monospacedDigit()).foregroundStyle(ZapthenStyle.text2)
                Spacer()
                Text(verbatim: "zapthen.com").font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text3)
            }
        }
        .padding(36)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(LinearGradient(colors: dark ? [Self.hex(0x1A2232), Self.hex(0x2B2A33), Self.hex(0x3A2E2A)]
                                                 : [Self.hex(0xC9D9EA), Self.hex(0xE4E3EA), Self.hex(0xF1E3D3)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        .environment(\.colorScheme, dark ? .dark : .light)
        .environment(\.drawsMaterialOffscreen, true)
    }

    /// 离屏画成 2× PNG（ImageRenderer，不开窗口）。和页面、离屏单测是同一份视图
    @MainActor
    public static func png(content: SinceContent, dark: Bool) -> Data? {
        let r = ImageRenderer(content: SinceShareCard(content: content, dark: dark))
        r.scale = 2
        guard let cg = r.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }
}

// MARK: 数据与动作

/// App 注入取数和存图、复制图的办法；页面只管显示
@MainActor
public final class SinceCenter: ObservableObject {
    public static let shared = SinceCenter()

    /// 现算一份（在后台线程调）。App 用真实 Store 和健康记账装上；没装上时页面显示空状态
    public nonisolated(unsafe) var load: (@Sendable () -> Yearbook?)?
    /// 入口门槛用的数：选中后一步做完多少次（便宜，主线程可调）
    public var stepCount: () -> Int = { 0 }
    /// 复制图片：App 走自己的剪贴板写入（不进自己的剪贴板历史）
    public var copyImage: (Data) -> Void = { data in
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(data, forType: .png)
    }
    public var defaults: UserDefaults = .standard

    @Published public private(set) var yearbook: Yearbook?
    @Published public private(set) var loading = false
    @Published public private(set) var entryVisible = false

    public init() {}

    /// 设置窗口打开时刷新入口：不到 20 次不显示
    public func refreshEntry() { entryVisible = Yearbook.entryVisible(steps: stepCount()) }

    public func reload() {
        guard let load, !loading else { return }
        loading = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let y = load()
            DispatchQueue.main.async {
                self?.yearbook = y
                self?.loading = false
                if let y { self?.entryVisible = Yearbook.entryVisible(steps: y.count(.steps)) }
            }
        }
    }

    static let shownDayKey = "tallyShownSinceDay"

    /// `tally_shown_since`：这一页出现在屏幕上，同一天只发一次
    public func markShown(today: String = Telemetry.localDay()) {
        guard defaults.string(forKey: Self.shownDayKey) != today else { return }
        defaults.set(today, forKey: Self.shownDayKey)
        Telemetry.shared.track(.tallyShownSince)
    }

    /// 存到「下载」，文件名只带日期，并在访达里选中
    public func saveImage(_ data: Data, now: Date = Date()) -> Bool {
        guard let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return false }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        let url = dir.appendingPathComponent("Zapthen-\(f.string(from: now)).png")
        do { try data.write(to: url, options: .atomic) } catch { return false }
        NSWorkspace.shared.activateFileViewerSelecting([url])
        return true
    }

    /// 测试用：直接放一份数据
    func set(_ y: Yearbook?) { yearbook = y; entryVisible = y.map { Yearbook.entryVisible(steps: $0.count(.steps)) } ?? false }
}
