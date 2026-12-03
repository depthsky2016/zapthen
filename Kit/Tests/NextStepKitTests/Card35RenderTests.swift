import XCTest
import SwiftUI
@testable import NextStepKit

/// 0.35.0（卡 35）离屏出图：设置「自动暂停」一组、菜单栏健康节「已暂停：正在通话」（近似图）、授权降级状态行（日历被拒的示例）。
/// 全部走 `RenderHarness`，零窗口上屏。示例内容全是虚构 App，没有真实目录名。
@MainActor
final class Card35RenderTests: XCTestCase {
    private let cal = Card35RulesTests.cal
    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: 10, minute: 30))! }
    private let sub = "底座二"

    private func tempCenter() -> ReminderCenter {
        let c = ReminderCenter(store: HealthStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("c35r-\(UUID().uuidString)")), now: { self.now }, calendar: cal)
        c.isWorkday = { _ in true }
        return c
    }

    private struct MenuMock: View {
        let lines: [(String, Bool)]
        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                    Text(l.0).font(.system(size: ZSize.row)).foregroundStyle(l.1 ? ZapthenStyle.text3 : ZapthenStyle.text1)
                        .padding(.horizontal, 12).padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.vertical, 6).frame(width: 330)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.regularMaterial))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(ZapthenStyle.hairline, lineWidth: 0.5))
        }
    }

    private func captioned<V: View>(_ v: V, _ lang: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            v
            Text(lang == "zh-Hans" ? "近似图：系统菜单不能离屏渲染，这里按等比样式重画" : "Approximation: system menus can’t be rendered offscreen")
                .font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3)
        }
    }

    func testRenderAutoPauseGroup() throws {
        let center = tempCenter()
        center.modify { $0.water.enabled = true; $0.autoPause.meetingApps = ["us.zoom.xos", "com.apple.iWork.Keynote", "com.example.demo"]; $0.autoPause.focus = true }
        RenderHarness.eachVariant { lang, dark in
            try? RenderHarness.capture(VStack(alignment: .leading, spacing: 0) { AutoPauseGroups(center: center) }.frame(width: 640).padding(.vertical, 12).background(ZapthenStyle.pageBackground),
                                       dark: dark, lang: lang, name: "01-设置-自动暂停")
        }
    }

    func testRenderMenuSectionPaused() throws {
        RenderHarness.eachVariant { lang, dark in
            var snap = HealthSnapshot(); snap.waterEnabled = true; snap.cups = 3; snap.goal = 8; snap.pausedReason = .call
            snap.resumeAt = nil
            let status = HealthMenuSection.statusTitle(snap, manuallyPaused: false, now: now, calendar: cal)
            XCTAssertTrue(status.hasPrefix(L("已暂停：正在通话")), status)
            try? RenderHarness.onDesktop(captioned(MenuMock(lines: [(L("随手面板"), false), (L("粘贴列表"), false), (L("小工具"), false), ("—", true), (status, true), (L("暂停提醒 1 小时"), false), (L("健康提醒设置…"), false), ("—", true), (L("设置…"), false)]), lang),
                                         dark: dark, lang: lang, name: "02-菜单栏-健康节-已暂停正在通话", pad: 8)
            // 其余几种开会类原因的文字
            for (i, r) in [PauseReason.mirror, .fullscreen, .displayAssertion, .meetingApp, .focus].enumerated() {
                var s = snap; s.pausedReason = r
                XCTAssertTrue(HealthMenuSection.statusTitle(s, manuallyPaused: false, now: now, calendar: cal).hasPrefix(SignalCatalog.label(r)), "\(i)")
            }
        }
    }

    func testRenderAuthDegradedRow() throws {
        let p = OptionalPermissions(defaults: UserDefaults(suiteName: "c35r.\(UUID().uuidString)")!)
        RenderHarness.eachVariant { lang, dark in
            guard let row = p.statusRow(.calendarRead, state: .denied) else { return XCTFail("拒绝时应有状态行") }
            try? RenderHarness.capture(VStack(alignment: .leading, spacing: 0) {
                SettingsGroup(L("自动暂停")) { AuthStatusRowView(row: row) }
            }.frame(width: 640).padding(.vertical, 12).background(ZapthenStyle.pageBackground), dark: dark, lang: lang, name: "03-授权降级-日历被拒")
        }
    }
}
