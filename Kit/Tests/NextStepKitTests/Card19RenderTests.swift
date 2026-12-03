import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit
@testable import ItemsCore

/// 卡 19（0.19.0）离屏出图：设置 → 通用 → 同步的几种状态、片段编辑新标签、「不出现 Zapthen」名单新样式，中英 × 深浅，零窗口上屏。
/// 全部是示例内容与示例路径。设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`，否则写临时目录只做非空断言。
@MainActor
final class Card19RenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card19-render-\(ProcessInfo.processInfo.processIdentifier)")
    }

    private func render<V: View>(_ view: V, dark: Bool, lang: String, name: String) throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)   // 不 orderFront
        window.appearance = host.appearance
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
        host.layoutSubtreeIfNeeded()
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(png.count, 4_000, "\(lang)/\(name) 渲染结果过小，疑似空白")
        let dir = outDir.appendingPathComponent(lang, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try png.write(to: dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }

    private func page<V: View>(_ v: V) -> some View {
        v.padding(28).frame(width: 640, alignment: .topLeading).background(ZapthenStyle.pageBackground).tint(ZapthenStyle.controlTint)
    }

    func testRenderSyncSettingsStates() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-c19-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        let defaults = UserDefaults(suiteName: "zapthen.c19.\(UUID().uuidString)")!
        let example = "/Users/example"
        let candidates = [SyncLocation(path: example + "/Library/Mobile Documents/com~apple~CloudDocs", provider: .icloud),
                          SyncLocation(path: example + "/Library/CloudStorage/Dropbox", provider: .dropbox),
                          SyncLocation(path: example + "/Library/CloudStorage/OneDrive-Personal", provider: .onedrive)]
        let service = SyncService(store: store, defaults: defaults, vault: MemoryVault(), actionStore: ActionConfigStore(url: dir.appendingPathComponent("a.json")),
                                  deviceName: "Example MacBook", appVersion: "0.19.0")
        let synced = Date().addingTimeInterval(-90)
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            for dark in [false, true] {
                service.setPreview(enabled: false, location: nil, lastSync: nil, failure: nil, devices: 0, merge: nil, candidates: candidates)
                try render(page(SyncGroups(service: service)), dark: dark, lang: lang, name: "09a-存到云盘-未开-选位置")
                service.setPreview(enabled: false, location: nil, lastSync: nil, failure: nil, devices: 0, merge: nil, candidates: candidates,
                                   backup: ExistingBackup(location: candidates[0], notes: 42, snippets: 9, deviceName: "Example MacBook Pro"))
                try render(page(SyncGroups(service: service)), dark: dark, lang: lang, name: "09g-存到云盘-找到之前存的-恢复")
                let card = OnboardingCard(accessibility: .granted, right: .constant(true), clip: .constant(true), login: .constant(true),
                                          restore: (42, 9, {}), cloud: .constant(false), start: {}, dismiss: {})
                try render(page(card), dark: dark, lang: lang, name: "12-开始卡-恢复与存到iCloud云盘")
                service.setPreview(enabled: false, location: nil, lastSync: nil, failure: nil, devices: 0, merge: nil, candidates: [])
                try render(page(SyncGroups(service: service)), dark: dark, lang: lang, name: "09b-存到云盘-未开-没找到云盘")
                service.setPreview(enabled: true, location: example + "/Library/CloudStorage/Dropbox", lastSync: synced, failure: nil, devices: 1, merge: nil, candidates: candidates, names: ["Example MacBook Pro"])
                try render(page(SyncGroups(service: service)), dark: dark, lang: lang, name: "09c-存到云盘-已开-与另一台Mac一致")
                service.setPreview(enabled: true, location: example + "/Library/CloudStorage/Dropbox", lastSync: synced, failure: nil, devices: 1, merge: (12, 5), candidates: candidates)
                try render(page(SyncGroups(service: service)), dark: dark, lang: lang, name: "09d-存到云盘-恢复结果")
                service.setPreview(enabled: true, location: example + "/Library/CloudStorage/Dropbox", lastSync: synced, failure: .notWritable, devices: 1, merge: nil, candidates: candidates)
                try render(page(SyncGroups(service: service)), dark: dark, lang: lang, name: "09e-存到云盘-文件夹不可写提示")
                service.setPreview(enabled: true, location: example + "/Library/CloudStorage/Dropbox", lastSync: synced, failure: .folderMissing, devices: 1, merge: nil, candidates: candidates)
                try render(page(SyncGroups(service: service)), dark: dark, lang: lang, name: "09f-存到云盘-找不到文件夹提示")
            }
        }
        XCTAssertFalse(service.running)
    }

    func testRenderLibraryNudgeRow() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-c19n-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let store = try Store(path: dir.appendingPathComponent("t-\(lang).sqlite").path)
            let suite = UserDefaults(suiteName: "zapthen.c19n.\(UUID().uuidString)")!
            let model = LibraryModel(store: store, vault: MemoryVault(), defaults: suite, tab: .notes)
            for i in 0..<12 { try store.items.insert(ItemRecord(kind: .note, text: (zh ? "示例笔记 " : "Example note ") + "\(i)", created: Date().addingTimeInterval(Double(-i) * 3600))) }
            model.reload()
            let service = SyncService(store: store, defaults: suite, vault: MemoryVault(), actionStore: ActionConfigStore(url: dir.appendingPathComponent("a-\(lang).json")), deviceName: "Example MacBook")
            let nudge = CloudNudgeModel(store: store, sync: service, defaults: suite)
            nudge.setPreview(text: L("你已经记了 %lld 条笔记。存一份到 %@，换电脑不丢，手机上也能看", 12, "iCloud"), buttonTitle: L("存到 %@", "iCloud"))
            model.nudge = nudge
            for dark in [false, true] { try render(LibraryView(model: model).frame(width: 900, height: 520), dark: dark, lang: lang, name: "13-窗口顶部-存到云盘提示") }
        }
    }

    func testRenderSnippetEditorLabelsAndPlaceholders() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-c19s-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let zh = lang == "zh-Hans"
            let store = try Store(path: dir.appendingPathComponent("t-\(lang).sqlite").path)
            let suite = UserDefaults(suiteName: "zapthen.c19s.\(UUID().uuidString)")!
            let model = LibraryModel(store: store, vault: MemoryVault(), defaults: suite, tab: .snippets)
            for (t, b, a) in [(zh ? "今天的日期" : "Today’s date", "{date}", ";dd"),
                              (zh ? "回复模板" : "Reply template", zh ? "你好，{cursor}\n\n谢谢" : "Hello, {cursor}\n\nThanks", ";hi")] {
                _ = model.service.add(title: t, body: b, isSecret: false, pinned: true, abbr: a)
            }
            model.reload()
            model.selection = [try XCTUnwrap(model.snippets.first { $0.abbr == ";hi" }).id]
            for dark in [false, true] { try render(LibraryView(model: model).frame(width: 900, height: 620), dark: dark, lang: lang, name: "10-片段编辑-名称缩写标签与占位符") }
            let before = model.draft.body
            model.draft.body += "{date}"
            XCTAssertEqual(model.draft.body, before + "{date}")
        }
    }

    func testRenderExcludedAppsList() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            for dark in [false, true] {
                let view = page(AppListGroup(title: L("这些 App 里不出现 Zapthen"),
                                             footer: L("在这些 App 里选中文字不会弹出小条，按住右键和缩写展开也不起作用。密码管理类 App 默认已在其中。"),
                                             apps: .constant(BarSettings.defaultExcluded), emptyText: L("还没有 App：在所有 App 里选中文字都会弹出小条")) { _ in })
                try render(view, dark: dark, lang: lang, name: "11-不出现名单-无BundleID")
            }
        }
        XCTAssertEqual(AppNames.knownName("com.agilebits.onepassword7"), "1Password 7")
        XCTAssertNil(AppNames.knownName("com.example.nothing"))
    }
}
