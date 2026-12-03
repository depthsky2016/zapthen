import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit
@testable import ItemsCore

/// 0.31.0 卡 31 离屏出图：设置「健康」分组（未加载 / 加载并开两条）、通知样张（喝水、久坐、合并、稍后提醒我、错过了、改成每 N 分钟）、
/// 面板首页那一行、面板「提醒」列表（含折叠）、面板「喝水」结果行、菜单栏下拉那一节。中英 × 深浅，零窗口上屏。
/// 系统通知和系统菜单画不出来：样张是等比近似，图下方有注明。设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。
@MainActor
final class Card31RenderTests: XCTestCase {
    private let now = Card31EngineTests.cal.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: 13, minute: 50))!
    private let cal = Card31EngineTests.cal

    override func setUp() { NewMarkCenter.shared.autoView = false }
    override func tearDown() {
        Localizer.languageOverride = "zh-Hans"
        NewMarkCenter.shared.autoView = true
        NewMarkCenter.shared.state = nil
    }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card31-render-\(ProcessInfo.processInfo.processIdentifier)")
    }

    private func capture<V: View>(_ view: V, dark: Bool, lang: String, name: String) throws {
        try RenderHarness.capture(view, dark: dark, lang: lang, name: name)
    }

    private func onDesktop<V: View>(_ view: V, dark: Bool, lang: String, name: String, pad: CGFloat = 8) throws {
        try capture(view.padding(pad).background(Card27RenderTests.Desktop(dark: dark).blur(radius: 9)), dark: dark, lang: lang, name: name)
    }

    // MARK: 近似：系统通知 / 系统菜单

    private struct NoticeMock: View {
        let notice: ReminderNotice
        var retune: Int = 90
        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.turn.down.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(ZapthenStyle.text2)
                        Text("Zapthen").font(.system(size: 11, weight: .medium)).foregroundStyle(ZapthenStyle.text2)
                        Spacer()
                        Text(L("刚刚")).font(.system(size: 11)).foregroundStyle(ZapthenStyle.text3)
                    }
                    Text(notice.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(ZapthenStyle.text1)
                    Text(notice.body).font(.system(size: 12)).foregroundStyle(ZapthenStyle.text2)
                }
                HStack(spacing: 6) {
                    ForEach(ReminderNotice.buttons(notice.category, retuneMinutes: retune), id: \.id) { b in
                        Text(b.title).font(.system(size: 11.5)).foregroundStyle(ZapthenStyle.text1)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(Capsule().fill(ZapthenStyle.hoverFill))
                    }
                }
                Text(notice.sound ? L("轻提示音") : L("默认不出声")).font(.system(size: 10)).foregroundStyle(ZapthenStyle.text3)
            }
            .padding(12).frame(width: 340, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.regularMaterial))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ZapthenStyle.hairline, lineWidth: 0.5))
        }
    }

    private struct MenuMock: View {
        let lines: [(String, Bool)]
        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                    Text(l.0).font(.system(size: 13)).foregroundStyle(l.1 ? ZapthenStyle.text3 : ZapthenStyle.text1)
                        .padding(.horizontal, 12).padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.vertical, 6).frame(width: 300)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.regularMaterial))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(ZapthenStyle.hairline, lineWidth: 0.5))
        }
    }

    private func captioned<V: View>(_ v: V, _ lang: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            v
            Text(lang == "zh-Hans" ? "近似图：系统通知 / 菜单不能离屏渲染，这里按等比样式重画" : "Approximation: system notifications and menus can’t be rendered offscreen")
                .font(.system(size: 10)).foregroundStyle(ZapthenStyle.text3)
        }
    }

    // MARK: 世界

    private func tempCenter() -> ReminderCenter {
        let c = ReminderCenter(store: HealthStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("c31r-\(UUID().uuidString)")), now: { self.now }, calendar: cal)
        c.isWorkday = { _ in true }
        return c
    }

    private func snapshot(cups: Int = 3, full: Bool = false, sit: Bool = false) -> HealthSnapshot {
        var h = HealthSnapshot()
        h.waterEnabled = true; h.sitEnabled = sit; h.cups = full ? 8 : cups; h.goal = 8; h.waterFull = full
        h.sitRests = 4
        h.nextDue = full ? nil : cal.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: 14, minute: 20))
        return h
    }

    private func panelHome(_ lang: String, health: HealthSnapshot? = nil, paused: Bool = false, pending: [LaterReminder] = [], query: String = "") -> PanelHomeModel {
        let zh = lang == "zh-Hans"
        var inputs = EntryInputs(clipboard: .init(text: zh ? "下周三下午三点和示例公司的产品评审会" : "Product review with Example Co. next Wednesday at 3 pm", changedAt: now.addingTimeInterval(-40)),
                                 clipActions: [.translate, .copy], pinned: [])
        if let h = health { inputs.healthLine = HealthHomeLine.make(h, paused: paused, showHomeLine: true, now: now, calendar: cal) }
        var src = PanelSearchSources(now: now, toolContext: ToolContext(now: now, timeZone: cal.timeZone, language: lang, enabled: [.timer, .health]))
        src.calendar = cal
        src.health = health; src.healthPaused = paused; src.laterPending = pending
        let home = PanelHomeModel(entry: EntryModel(inputs, now: now), chips: [], sources: src)
        home.scheduler = { _, _ in }
        home.pinService = PinService(store: PinnedEntryStore(defaults: UserDefaults(suiteName: "c31r.\(UUID().uuidString)")!))
        if !query.isEmpty { home.query = query }
        return home
    }

    private func panel(_ home: PanelHomeModel) -> PanelRootView {
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = home.entry; model.home = home; model.mode = .home
        return PanelRootView(model: model)
    }

    private func later(_ zh: Bool, _ n: Int) -> [LaterReminder] {
        let texts = zh ? ["关火", "开会", "交报告", "取快递", "给示例客户回电话", "喝药", "接孩子"] : ["Turn off the stove", "Team meeting", "Send the report", "Pick up parcel", "Call Example client", "Take medicine", "Pick up kids"]
        return (0..<n).map { LaterReminder(id: "r\($0)", text: texts[$0], due: now.addingTimeInterval(Double($0 + 1) * 1800), created: now) }
    }

    // MARK: 出图

    func testRenderSettingsHealthGroup() throws {
        let shared = ReminderCenter.shared
        defer { shared.setRuleEnabled(.water, false); shared.setRuleEnabled(.sit, false) }
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let d = UserDefaults(suiteName: "c31r.\(UUID().uuidString)")!
            let off = ToolPluginsModel(store: ToolPluginStore(defaults: d))
            let on = ToolPluginsModel(store: ToolPluginStore(defaults: d))
            on.set(.health, true)
            for dark in [false, true] {
                shared.setRuleEnabled(.water, false); shared.setRuleEnabled(.sit, false)
                try capture(ToolsSettingsPage(plugins: off, tryPanel: { _ in }, filter: ToolFilter(category: .health)).frame(width: 640, height: 430).background(ZapthenStyle.pageBackground),
                            dark: dark, lang: lang, name: "01a-设置-健康-未加载")
                shared.setRuleEnabled(.water, true); shared.setRuleEnabled(.sit, true)
                try capture(ToolsSettingsPage(plugins: on, tryPanel: { _ in }, filter: ToolFilter(category: .health)).frame(width: 640, height: 1480).background(ZapthenStyle.pageBackground),
                            dark: dark, lang: lang, name: "01b-设置-健康-已加载两条都开")
            }
        }
    }

    func testRenderNotices() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let s = HealthSettings()
            let water = ReminderCenter.notice(for: Nudge(id: "a", kinds: [.water], sitMinutes: 45, cups: 3, goal: 8, at: now), settings: s)
            let sit = ReminderCenter.notice(for: Nudge(id: "b", kinds: [.sit], sitMinutes: 45, cups: 3, goal: 8, at: now), settings: s)
            let merged = ReminderCenter.notice(for: Nudge(id: "c", kinds: [.sit, .water], sitMinutes: 45, cups: 3, goal: 8, at: now), settings: s)
            let laterN = ReminderNotice(id: "d", category: .later, title: L("提醒"), body: zh ? "关火" : "Turn off the stove", sound: false, info: [:])
            let missed = ReminderNotice(id: "e", category: .later, title: L("提醒"), body: L("错过了：%1$@（%2$@）", zh ? "关火" : "Turn off the stove", "15:30"), sound: false, info: [:])
            let retune = ReminderNotice(id: "f", category: .retune, title: L("要不要改成每 %lld 分钟？", 90), body: L("提醒来得有点勤的话，可以放宽一点。"), sound: false, info: [:])
            for dark in [false, true] {
                try onDesktop(captioned(NoticeMock(notice: water), lang), dark: dark, lang: lang, name: "02a-通知-喝水")
                try onDesktop(captioned(NoticeMock(notice: sit), lang), dark: dark, lang: lang, name: "02b-通知-久坐")
                try onDesktop(captioned(NoticeMock(notice: merged), lang), dark: dark, lang: lang, name: "02c-通知-合并")
                try onDesktop(captioned(NoticeMock(notice: laterN), lang), dark: dark, lang: lang, name: "02d-通知-稍后提醒我")
                try onDesktop(captioned(NoticeMock(notice: missed), lang), dark: dark, lang: lang, name: "02e-通知-错过了")
                try onDesktop(captioned(NoticeMock(notice: retune), lang), dark: dark, lang: lang, name: "07-要不要改成每N分钟")
            }
        }
    }

    func testRenderPanelHomeLineListAndCupRow() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            for dark in [false, true] {
                try onDesktop(panel(panelHome(lang, health: snapshot())), dark: dark, lang: lang, name: "03a-面板首页-今天3杯")
                try onDesktop(panel(panelHome(lang, health: snapshot(full: true))), dark: dark, lang: lang, name: "03b-面板首页-喝够了")
                var paused = snapshot(); paused.resumeAt = now.addingTimeInterval(3600)
                try onDesktop(panel(panelHome(lang, health: paused, paused: true)), dark: dark, lang: lang, name: "03c-面板首页-已暂停")
                try onDesktop(panel(panelHome(lang, health: snapshot(), pending: later(zh, 3), query: zh ? "提醒" : "reminders")), dark: dark, lang: lang, name: "04a-面板-提醒列表")
                try onDesktop(panel(panelHome(lang, health: snapshot(), pending: later(zh, 7), query: zh ? "提醒" : "reminders")), dark: dark, lang: lang, name: "04b-面板-提醒列表-折叠")
                try onDesktop(panel(panelHome(lang, health: snapshot(), query: zh ? "30分钟后提醒我关火" : "remind me in 30 minutes to turn off the stove")), dark: dark, lang: lang, name: "04c-面板-稍后提醒我-建一条")
                try onDesktop(panel(panelHome(lang, health: snapshot(), query: zh ? "喝水" : "drink water")), dark: dark, lang: lang, name: "05a-面板-喝水结果行")
                try onDesktop(panel(panelHome(lang, health: snapshot(), query: zh ? "今天喝水" : "water today")), dark: dark, lang: lang, name: "05b-面板-今天喝水")
            }
        }
    }

    func testRenderMenuSection() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let h = snapshot()
            let status = HealthText.line(h, paused: false, now: now, calendar: cal)
            var paused = snapshot(); paused.resumeAt = now.addingTimeInterval(3600)
            let pausedLine = HealthText.line(paused, paused: true, now: now, calendar: cal)
            for dark in [false, true] {
                try onDesktop(captioned(MenuMock(lines: [(L("随手面板"), false), (L("粘贴列表"), false), (L("小工具"), false), ("—", true), (status, true), (L("暂停提醒 1 小时"), false), (L("健康提醒设置…"), false), ("—", true), (L("设置…"), false)]), lang),
                              dark: dark, lang: lang, name: "06a-菜单栏下拉-健康一节")
                try onDesktop(captioned(MenuMock(lines: [(L("随手面板"), false), (L("粘贴列表"), false), (L("小工具"), false), ("—", true), (pausedLine, true), (L("恢复提醒"), false), (L("健康提醒设置…"), false), ("—", true), (L("设置…"), false)]), lang),
                              dark: dark, lang: lang, name: "06b-菜单栏下拉-已暂停")
            }
        }
    }
}
