import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit
@testable import ItemsCore

/// 0.54.0 离屏出图：提醒胶囊三种样子 + 设置 11 页，中英 × 深浅。设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`。
@MainActor
final class Card61RenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-card61-render-\(ProcessInfo.processInfo.processIdentifier)")
    }

    private func render<V: View>(_ view: V, dark: Bool, lang: String, name: String) throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        window.appearance = host.appearance
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25))
        host.layoutSubtreeIfNeeded()
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(png.count, 1_500, name)
        let dir = outDir.appendingPathComponent(lang, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try png.write(to: dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }

    private func stageItem(_ kinds: [ReminderKind], details: [String: NudgeDetail]) -> StageItem {
        let n = ReminderCenter.notice(for: Nudge(id: "x", kinds: kinds, details: details, at: Date()), settings: HealthSettings())
        return StageItem(id: "x", kinds: kinds, details: details, notice: n, buttons: ReminderNotice.buttons(n.category))
    }

    func testRenderPills() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let water = stageItem([.water], details: ["water": NudgeDetail(done: 3, goal: 8)])
            let sit = stageItem([.sit], details: ["sit": NudgeDetail(minutes: 45)])
            let merged = stageItem([.sit, .water], details: ["sit": NudgeDetail(minutes: 45), "water": NudgeDetail(done: 3, goal: 8)])
            for dark in [false, true] {
                let bg = dark ? Color(white: 0.16) : Color(white: 0.92)
                try render(NudgePillView(item: water, still: true).background(bg), dark: dark, lang: lang, name: "pill-喝水")
                try render(NudgePillView(item: sit, still: true).background(bg), dark: dark, lang: lang, name: "pill-久坐")
                try render(NudgePillView(item: merged, still: true).background(bg), dark: dark, lang: lang, name: "pill-合并")
                try render(NudgeChipView(item: water).padding(6).background(bg), dark: dark, lang: lang, name: "chip-喝水")
                try render(NudgeChipView(item: merged).padding(6).background(bg), dark: dark, lang: lang, name: "chip-合并")
                try render(NudgeAckView(text: L("今天 %1$lld / %2$lld 杯", 4, 8)).background(bg), dark: dark, lang: lang, name: "ack")
            }
        }
    }

    func testRenderSettingsPages() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-c61-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        let login = SettingsView.LoginItemHook(isEnabled: { true }, set: { _ in true })
        let update = SettingsView.UpdateHook(autoCheck: { true }, setAutoCheck: { _ in }, lastCheck: { Date() }, checkNow: {}, version: "0.54.0")
        let diagnostics = SettingsView.DiagnosticsHook(summary: { "" }, revealData: {})
        let all: [PermissionItem: PermissionStatus] = [.accessibility: .granted, .reminders: .granted, .notes: .granted, .fullDisk: .missing]
        let plugins = ToolPluginsModel(store: ToolPluginStore(defaults: UserDefaults(suiteName: "zapthen.c61.p.\(UUID().uuidString)")!))
        plugins.set(.health, true); plugins.set(.fx, true); plugins.set(.timer, true); plugins.set(.menuBarTidy, true)
        let center = ReminderCenter(store: HealthStore(directory: dir.appendingPathComponent("h", isDirectory: true)))
        center.modify { s in for k in [ReminderKind.water, .sit, .eye] { var r = s.rule(k); r.enabled = true; s.setRule(r) } }

        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let used = UserDefaults(suiteName: "zapthen.c61.used.\(UUID().uuidString)")!
            used.set(true, forKey: BarSettings.clipHistoryKey)
            let clip = ClipboardSettingsModel(store: store, vault: MemoryVault(), defaults: used)
            let cfg = dir.appendingPathComponent("\(lang)-actions.json")
            func root(_ p: SettingsRootView.Page) -> SettingsRootView {
                let ai = AIAccessModel(store: store, helperPath: "/Applications/Zapthen.app/Contents/Helpers/zapthen-mcp")
                return SettingsRootView(make: { SettingsView(section: $0, defaults: used, login: login, update: update, hasCredential: { _ in true }, packReady: true, packStatus: { true }, clipboard: clip,
                                                             rightTapConflicts: { [] }, onboarding: false) },
                                        model: ActionsSettingsModel(store: ActionConfigStore(url: cfg), defaults: used), library: nil, ai: ai, page: p,
                                        permissions: PermissionsModel(initial: all, system: SystemSnapshot(), autoRefresh: false), diagnostics: diagnostics, plugins: plugins)
            }
            for dark in [false, true] {
                for p in SettingsRootView.Page.allCases where p != .health { try render(root(p), dark: dark, lang: lang, name: "设置-\(p.rawValue)") }
                for (name, tab) in [("提醒", HealthSettingsGroups.Part.reminders), ("时段", .hours), ("暂停", .pause)] {
                    try render(HealthSettingsPage(plugins: plugins, center: center, tab: tab).frame(width: 594, height: SettingsRootView.size.height).background(ZapthenStyle.pageBackground), dark: dark, lang: lang, name: "设置-health-\(name)")
                }
            }
        }
    }
}
