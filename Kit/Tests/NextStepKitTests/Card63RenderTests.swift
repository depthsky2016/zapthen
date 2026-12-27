import XCTest
import SwiftUI
@testable import NextStepKit

/// 菜单栏下拉「防休眠」一排时长：离屏效果图。菜单外框和其他几行是照系统菜单画的示意，防休眠那一行是真组件。
@MainActor
final class Card63RenderTests: XCTestCase {
    private struct FakeMenu: View {
        var current: KeepAwakeChoice?
        var remaining: String?
        private func row(_ t: String, _ key: String = "", check: Bool = false) -> some View {
            HStack(spacing: 0) {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).opacity(check ? 1 : 0).frame(width: 24)
                Text(key.isEmpty ? t : t + "\u{3000}" + key); Spacer()
            }.font(.system(size: 13)).frame(height: 24)
        }
        private var line: some View { Divider().padding(.horizontal, 14).padding(.vertical, 5) }
        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                row(L("随手面板"), "⌥Space"); row(L("粘贴列表"), "⌥V"); row(L("新建笔记")); row(L("小工具"))
                KeepAwakeRow(current: current, remaining: remaining) { _ in }
                line
                row(L("选中后自动弹出小条"), check: true); row(L("暂停小条 1 小时"))
            }
            .padding(.vertical, 6).frame(width: 330)
            .background(ZapthenStyle.dynamic(0xF6F6F8, 0x2A2A2D), in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color.primary.opacity(0.12)))
            .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
        }
    }
    func testRenderKeepAwakeRow() throws {
        try RenderHarness.eachVariant { lang, dark in
            let pair = HStack(alignment: .top, spacing: 30) {
                FakeMenu(); FakeMenu(current: .hours4, remaining: "3:42:10")
            }
            try RenderHarness.onDesktop(pair, dark: dark, lang: lang, name: "菜单-防休眠一排")
        }
    }
}
