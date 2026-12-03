import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// AI 指令的离屏出图：结果小条的四种状态、编辑表单、扩展库里的「微信备注」卡片。设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/`。
@MainActor
final class AIRenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-ai-render-\(ProcessInfo.processInfo.processIdentifier)")
    }

    private func render<V: View>(_ view: V, dark: Bool, lang: String, name: String) throws {
        let backdrop = dark ? Color(red: 0.11, green: 0.12, blue: 0.14) : Color(red: 0.93, green: 0.94, blue: 0.95)
        let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light).padding(10).background(backdrop))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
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

    private func panel(_ state: AIResultModel.State, expanded: Bool = false) -> some View {
        let r = AIResultModel(title: L("微信备注"), symbol: "person.text.rectangle", state: state)
        r.expanded = expanded
        let m = PanelModel(selection: "", sourceApp: nil, ranking: [])
        m.aiResult = r
        m.mode = .ai
        return PanelRootView(model: m)
    }

    func testRenderAIStates() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            for dark in [false, true] {
                try render(panel(.generating), dark: dark, lang: lang, name: "a1-生成中")
                try render(panel(.copied(text: "张伟丨字节跳动丨高级产品经理", note: nil)), dark: dark, lang: lang, name: "a2-已复制")
                try render(panel(.copied(text: "张伟丨字节跳动丨资深产品经理资深产品经理资深产品…", note: L("备注太长，已截短（微信备注有长度上限）"))), dark: dark, lang: lang, name: "a3-已复制-截短提示")
                try render(panel(.copied(text: "第一条：对方是字节跳动的高级产品经理\n第二条：负责商业化方向\n第三条：手机和邮箱已隐去", note: nil), expanded: true), dark: dark, lang: lang, name: "a4-已复制-展开全文")
                try render(panel(.noModel), dark: dark, lang: lang, name: "a5-没配模型")
                try render(panel(.failed(AIFailure.timeout.message)), dark: dark, lang: lang, name: "a6-失败-超时")
                try render(panel(.failed(AIFailure.apiError("模型接口返回 401：invalid key").message)), dark: dark, lang: lang, name: "a7-失败-接口出错")
            }
        }
    }

    func testRenderEditorsAndLibraryCard() throws {
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-ai-cfg-\(UUID().uuidString)/actions.json")
            let m = ActionsSettingsModel(store: ActionConfigStore(url: tmp))
            for dark in [false, true] {
                // 新建：切到「AI 指令」后预填默认模板
                var draft = CustomAction(name: "", symbol: "link", urlTemplate: "")
                draft.kind = .ai; draft.prompt = AIPrompt.defaultTemplate; draft.symbol = "sparkles"
                try render(CustomActionEditor(draft: draft, isNew: true, save: { _ in }, delete: { _ in }, cancel: {}), dark: dark, lang: lang, name: "e1-新建-AI指令")
                try render(CustomActionEditor(draft: CustomAction(name: "", symbol: "link", urlTemplate: ""), isNew: true, save: { _ in }, delete: { _ in }, cancel: {}), dark: dark, lang: lang, name: "e2-新建-网址")
                let remark = AIPresets.action(forPreset: AIPresets.wechatRemarkID)!
                try render(CustomActionEditor(draft: remark, isNew: false, save: { _ in }, delete: { _ in }, cancel: {}), dark: dark, lang: lang, name: "e3-编辑-微信备注")
                try render(ExtensionLibraryContent(model: m, catalog: ExtensionCatalog.builtin.withBuiltinActions(), tab: .category("邮件与通信"))
                    .frame(width: 624, height: 560).background(ZapthenStyle.pageBackground), dark: dark, lang: lang, name: "e4-扩展库-微信备注卡片")
            }
            m.add(AIPresets.cards[0])
            try render(SelectionSettingsPage.preview(model: m).frame(width: 624, height: 1040).background(ZapthenStyle.pageBackground), dark: false, lang: lang, name: "e5-动作页-已添加")
        }
    }
}
