import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 0.50.0 卡 52 离屏出图：网格不悬停 / 悬停已固定格（无按钮）/ 悬停自动补格（＋）/ 移除后的撤销提示。中英 × 深浅，零窗口上屏。
/// 设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录。示例只用系统自带 App 与虚构内容。
@MainActor
final class Card52RenderTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    override func setUp() { NewMarkCenter.shared.autoView = false }
    override func tearDown() { Localizer.languageOverride = "zh-Hans"; NewMarkCenter.shared.autoView = true; NewMarkCenter.shared.state = nil }

    private static let installIcon: Void = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("App/Assets.xcassets/AppIcon.appiconset/icon_256x256@2x.png")
        if let img = NSImage(contentsOf: url) { img.setName("AppIcon") }
    }()

    private func path(_ n: String) -> String { "/System/Applications/\(n).app" }

    private func chips(_ lang: String) -> [AppChip] {
        [("Mail", "邮件"), ("Maps", "地图"), ("Music", "音乐"), ("Photos", "照片"), ("Weather", "天气"), ("Reminders", "提醒事项"), ("Stocks", "股市"), ("Books", "图书")].compactMap { a -> AppChip? in
            guard FileManager.default.fileExists(atPath: path(a.0)) else { return nil }
            return AppChip(id: "com.apple.\(a.0)", name: lang == "zh-Hans" ? a.1 : a.0, path: path(a.0))
        }
    }

    private func home(_ lang: String) -> PanelHomeModel {
        let zh = lang == "zh-Hans"
        let d = UserDefaults(suiteName: "zapthen.c52.\(UUID().uuidString)")!
        let store = PinnedEntryStore(defaults: d)
        let seeds = [PinnedEntry(kind: .app, name: zh ? "日历" : "Calendar", value: "com.apple.iCal"),
                     PinnedEntry(kind: .app, name: zh ? "备忘录" : "Notes", value: "com.apple.Notes"),
                     PinnedEntry(kind: .url, name: zh ? "示例看板" : "Example board", value: "https://example.com/board"),
                     PinnedEntry(kind: .app, name: zh ? "访达" : "Finder", value: "com.apple.finder")]
        store.saveAll(seeds)
        let h = PanelHomeModel(entry: EntryModel(EntryInputs(pinned: store.load()), now: now), chips: chips(lang), sources: PanelSearchSources(now: now))
        h.pinService = PinService(store: store)
        h.scheduler = { _, _ in }
        h.appIconPath = { id in
            let map = ["com.apple.iCal": "Calendar", "com.apple.Notes": "Notes", "com.apple.finder": "Finder"]
            if let n = map[id] { return id == "com.apple.finder" ? "/System/Library/CoreServices/Finder.app" : self.path(n) }
            return id.hasPrefix("com.apple.") ? self.path(String(id.dropFirst("com.apple.".count))) : nil
        }
        return h
    }

    private func panel(_ home: PanelHomeModel) -> PanelRootView {
        let model = PanelModel(selection: "", sourceApp: nil, ranking: [])
        model.entry = home.entry; model.home = home; model.mode = .home
        return PanelRootView(model: model)
    }

    private func shot<V: View>(_ v: V, dark: Bool, lang: String, name: String) throws {
        try RenderHarness.capture(v.padding(8).background(Card27RenderTests.Desktop(dark: dark).blur(radius: 9)), dark: dark, lang: lang, name: name)
    }

    func testRenderGridPinStates() throws {
        _ = Self.installIcon
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            for dark in [false, true] {
                try shot(panel(home(lang)), dark: dark, lang: lang, name: "01-不悬停")
                let a = home(lang); a.gridHoverPreview = 1
                XCTAssertTrue(a.grid[1].isPinned)
                try shot(panel(a), dark: dark, lang: lang, name: "02-悬停已固定格-无按钮")
                let b = home(lang); b.gridHoverPreview = 5
                XCTAssertFalse(b.grid[5].isPinned)
                try shot(panel(b), dark: dark, lang: lang, name: "03-悬停自动补格-出加号")
                let c = home(lang); c.unpinGrid(index: 2)
                XCTAssertEqual(c.pinToast?.canUndo, true)
                try shot(panel(c), dark: dark, lang: lang, name: "04-移除后的撤销提示")
            }
        }
    }
}
