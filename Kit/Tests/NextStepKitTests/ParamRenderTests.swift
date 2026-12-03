import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 参数表单、带参数的扩展卡片、动作编辑页的参数区、设置页「备忘录」区的离屏出图（不上屏）。
/// 设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`；不设就写临时目录，只做非空断言。
@MainActor
final class ParamRenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-param-render-\(ProcessInfo.processInfo.processIdentifier)")
    }

    private func render<V: View>(_ view: V, dark: Bool, lang: String, name: String) throws {
        let backdrop = dark ? Color(red: 0.11, green: 0.12, blue: 0.14) : Color(red: 0.93, green: 0.94, blue: 0.95)
        let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light).padding(10).background(backdrop))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)   // 不 orderFront
        window.appearance = host.appearance
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(png.count, 2_500, "\(lang)/\(name) 渲染结果过小，疑似空白")
        let dir = outDir.appendingPathComponent(lang, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try png.write(to: dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }

    private func preset(_ id: String) -> ExtensionPreset { ExtensionCatalog.builtin.items.first { $0.id == id }! }

    private func actions() -> ActionsSettingsModel {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-param-cfg-\(UUID().uuidString)")
        let m = ActionsSettingsModel(store: ActionConfigStore(url: d.appendingPathComponent("actions.json")))
        m.add(preset("obsidian-inbox"))
        return m
    }

    func testRenderParamUI() throws {
        for lang in ["zh-Hans", "en", "ja", "de"] {
            Localizer.languageOverride = lang
            let m = actions()
            for dark in [false, true] {
                // 1. 笔记收集分类：带参数的卡片 + 新增的几张，名称不被截断
                try render(ExtensionLibraryContent(model: m, catalog: ExtensionCatalog.builtin.withBuiltinActions(), tab: .category("笔记与收藏"))
                    .frame(width: 624, height: 880).background(ZapthenStyle.pageBackground), dark: dark, lang: lang, name: "p1-扩展库-笔记收集")
                try render(ExtensionLibraryContent(model: m, catalog: ExtensionCatalog.builtin.withBuiltinActions(), tab: .category("任务与日程"))
                    .frame(width: 624, height: 520).background(ZapthenStyle.pageBackground), dark: dark, lang: lang, name: "p2-扩展库-任务日程")
                // 2. 添加时的参数表单
                for id in ["obsidian-inbox", "bear-append", "shortcuts-notes", "mail-self"] {
                    try render(ExtensionParamForm(preset: preset(id), confirm: { _ in }, cancel: {}), dark: dark, lang: lang, name: "p3-参数表单-\(id)")
                }
                // 3. 已添加动作的编辑页（参数区）
                let a = CustomAction(name: L("Obsidian 收集"), symbol: "square.and.pencil", urlTemplate: preset("obsidian-inbox").urlTemplate, presetID: "obsidian-inbox",
                                     params: preset("obsidian-inbox").makeAction(values: ["vault": "工作"]).params)
                try render(CustomActionEditor(draft: a, isNew: false, save: { _ in }, delete: { _ in }, cancel: {}), dark: dark, lang: lang, name: "p4-编辑页-参数区")
                // 4. 扩展库里「记到备忘录」卡片的三种状态（未连接 / 已连接 / 权限被拒）
                for (state, name) in [(NotesAutomation.State.notConnected, "未连接"), (.connected, "已连接"), (.denied, "被拒绝")] {
                    let perms = PermissionsModel(system: SystemSnapshot(notes: state), autoRefresh: false)
                    try render(ExtensionLibraryContent(model: m, catalog: ExtensionCatalog.builtin.withBuiltinActions(), tab: .category("笔记与收藏"), permissions: perms)
                        .frame(width: 624, height: 520).background(ZapthenStyle.pageBackground), dark: dark, lang: lang, name: "p5-扩展库-备忘录-\(name)")
                }
            }
        }
    }
}
