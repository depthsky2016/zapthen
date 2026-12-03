import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 离屏渲染：不创建上屏窗口，只出 PNG。设置 NEXTSTEP_RENDER_DIR 时把图写到该目录，否则写临时目录只做非空断言。
@MainActor
final class RenderTests: XCTestCase {
    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("nextstep-render-\(ProcessInfo.processInfo.processIdentifier)")
    }

    private func render<V: View>(_ view: V, dark: Bool, name: String) throws {
        let backdrop = dark ? Color(red: 0.11, green: 0.12, blue: 0.14) : Color(red: 0.86, green: 0.88, blue: 0.91)
        let root = view
            .environment(\.colorScheme, dark ? .dark : .light)
            .padding(10)
            .background(backdrop)
        let host = NSHostingView(rootView: root)
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)   // 不 orderFront，不上屏
        window.appearance = host.appearance
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()

        let scale = 2
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(png.count, 4_000, "\(name) 渲染结果过小，疑似空白")
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        try png.write(to: outDir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }

    private func listModel(_ text: String, app: String?) -> PanelModel {
        let ranking = Ranker.rank(profile: ContentClassifier.classify(text), app: app).map(\.action)
        return PanelModel(selection: text, sourceApp: app, ranking: ranking)
    }

    func testRenderListPanels() throws {
        for dark in [false, true] {
            try render(PanelRootView(model: listModel("serendipity", app: "com.apple.Safari")), dark: dark, name: "01-list-英文单词-Safari")
            try render(PanelRootView(model: listModel("记得周五下午3点前把报销单交给财务", app: "com.apple.mail")), dark: dark, name: "02-list-待办日期-Mail")
            try render(PanelRootView(model: listModel("https://www.apple.com/macos/", app: "com.apple.Safari")), dark: dark, name: "03-list-网址-Safari")
        }
    }

    func testRenderAskPanel() async throws {
        let answer = "serendipity（名词）指意外发现美好事物的运气，常指在寻找别的东西时偶然撞见有价值的东西。\n\n词源：1754 年由 Horace Walpole 根据波斯童话《锡兰三王子》造出。\n\n例句：Finding that book was pure serendipity."
        let ask = AskModel(kind: .ask, client: FakeStreamer(pieces: [answer]), initialMessages: [])
        ask.start()
        for _ in 0..<100 where ask.isStreaming { try await Task.sleep(nanoseconds: 10_000_000) }
        let model = listModel("serendipity", app: "com.apple.Safari")
        model.ask = ask
        model.mode = .ask(.ask)
        for dark in [false, true] {
            try render(PanelRootView(model: model), dark: dark, name: "04-ask-问一下")
        }
    }

    func testRenderNotice() throws {
        let model = listModel("x", app: nil)
        model.mode = .notice("已记到 flomo")
        for dark in [false, true] { try render(PanelRootView(model: model), dark: dark, name: "05-notice") }
    }

    // MARK: 设置页（卡 03）

    private func actionsModel(smart: Bool, hidden: [String] = [], barCount: Int = 4) -> ActionsSettingsModel {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nextstep-render-cfg-\(UUID().uuidString)")
        let model = ActionsSettingsModel(store: ActionConfigStore(url: dir.appendingPathComponent("actions.json")))
        let p = CustomAction(name: "Perplexity", symbol: "questionmark.bubble", urlTemplate: "https://www.perplexity.ai/search?q={text}")
        model.upsert(p)
        // 拖几下：翻译提到第一位，Perplexity 提到第三位
        model.move(from: IndexSet(integer: model.actions.firstIndex(of: .translate)!), to: 0)
        model.move(from: IndexSet(integer: model.actions.firstIndex(of: p.actionID)!), to: 2)
        for h in hidden { model.setHidden(ActionID(rawValue: h), true) }
        model.setSmart(smart)
        model.setBarCount(barCount)
        return model
    }

    func testRenderActionsSettingsPage() throws {
        for dark in [false, true] {
            try render(SelectionSettingsPage.preview(model: actionsModel(smart: true, hidden: ["dayOne"], barCount: 4))
                .frame(width: 540, height: 600), dark: dark, name: "06-设置-动作页-智能排序开")
            try render(SelectionSettingsPage.preview(model: actionsModel(smart: false, hidden: ["dayOne", "kagi"], barCount: 5))
                .frame(width: 540, height: 600), dark: dark, name: "07-设置-动作页-智能排序关")
        }
    }

    func testRenderCustomActionEditor() throws {
        for dark in [false, true] {
            try render(CustomActionEditor(draft: CustomAction(name: "Perplexity", symbol: "questionmark.bubble",
                                                              urlTemplate: "https://www.perplexity.ai/search?q={text}"),
                                          isNew: false, save: { _ in }, delete: { _ in }, cancel: {}), dark: dark, name: "08-设置-自定义动作编辑")
            try render(CustomActionEditor(draft: CustomAction(name: "", symbol: "nope.nope", urlTemplate: "perplexity.ai/?q={text}"),
                                          isNew: true, save: { _ in }, delete: { _ in }, cancel: {}), dark: dark, name: "09-设置-自定义动作新建-校验提示")
        }
    }

    func testRenderGeneralSettingsPage() throws {
        let suite = UserDefaults(suiteName: "nextstep.render.\(UUID().uuidString)")!
        let hook = SettingsView.UpdateHook(autoCheck: { true }, setAutoCheck: { _ in }, lastCheck: { Date().addingTimeInterval(-3600 * 5) },
                                           checkNow: {}, version: "0.3.0")
        let login = SettingsView.LoginItemHook(isEnabled: { false }, set: { _ in true })
        for dark in [false, true] {
            for (sec, name) in [(SettingsSection.general, "10-设置-通用页"), (.translate, "10b-设置-翻译与模型页"), (.apps, "10c-设置-应用与连接页")] {
                try render(SettingsView(section: sec, defaults: suite, login: login, update: hook, hasCredential: { _ in true })
                    .frame(width: 560, height: 640), dark: dark, name: name)
            }
        }
    }

    /// 空状态：没装语言包、没填 key、没添加 App
    func testRenderSettingsEmptyStates() throws {
        let suite = UserDefaults(suiteName: "nextstep.render.\(UUID().uuidString)")!
        suite.set([String](), forKey: "barExcludedApps")
        for dark in [false, true] {
            try render(SettingsView(section: .translate, defaults: suite, hasCredential: { _ in false }, packReady: false).frame(width: 560, height: 640),
                       dark: dark, name: "10b2-设置-翻译与模型页-空状态（没装语言包没填key）")
            try render(SettingsView(section: .translate, defaults: suite, hasCredential: { $0 == Credentials.llmAccount ? false : true }, packReady: true).frame(width: 560, height: 640),
                       dark: dark, name: "10b3-设置-翻译与模型页-语言包已就绪")
            try render(SettingsView(section: .apps, defaults: suite, hasCredential: { _ in false }).frame(width: 560, height: 640),
                       dark: dark, name: "10c2-设置-应用与连接页-空状态")
        }
    }

    /// 回归：自定义动作编辑表单不能比它声明的宽度更宽（图标网格曾把内容撑出 sheet，左右被裁）
    @MainActor func testCustomActionEditorFitsItsWidth() {
        let v = CustomActionEditor(draft: CustomAction(name: "", symbol: "link", urlTemplate: ""), isNew: true, save: { _ in }, delete: { _ in }, cancel: {})
        let host = NSHostingView(rootView: v)
        XCTAssertLessThanOrEqual(host.fittingSize.width, 480.5)
    }

    func testRenderExtensionLibrary() throws {
        let m = actionsModel(smart: true)
        for id in ["tianyancha", "bilibili"] { m.add(ExtensionCatalog.builtin.items.first { $0.id == id }!) }
        for dark in [false, true] {
            try render(ExtensionLibraryContent(model: m, catalog: ExtensionCatalog.builtin).frame(width: 624, height: 760), dark: dark, name: "11-设置-扩展库")
            try render(SelectionSettingsPage.preview(model: m).frame(width: 540, height: 640), dark: dark, name: "12-设置-动作页-含扩展入口与已添加")
        }
    }

    func testRenderBarWithSixIconsAndCustomAction() throws {
        let p = CustomAction(name: "Perplexity", symbol: "questionmark.bubble", urlTemplate: "https://www.perplexity.ai/search?q={text}")
        var cfg = ActionConfig.default
        cfg.custom = [p]; cfg.order = [p.id] + cfg.order; cfg.barCount = 6
        let ranking = Ranker.rank(profile: ContentClassifier.classify("loose coupling"), app: "com.apple.Safari", config: cfg).map(\.action)
        for dark in [false, true] {
            try render(BarView(model: BarModel(ranking: ranking, count: 6, catalog: ActionCatalog(config: cfg))), dark: dark, name: "11-小条-6图标含自定义")
            try render(BarView(model: BarModel(ranking: ranking, count: 3, catalog: ActionCatalog(config: cfg))), dark: dark, name: "12-小条-3图标")
        }
    }

    func testRenderBarInEditableField() throws {
        let ranking = Ranker.rank(profile: ContentClassifier.classify("这是输入框里选中的一句话。"), app: "com.apple.Notes", config: .default, editable: true).map(\.action)
        for dark in [false, true] {
            try render(BarView(model: BarModel(ranking: ranking, count: 4)), dark: dark, name: "13-小条-可编辑输入框-剪切复制粘贴")
            try render(PanelRootView(model: PanelModel(selection: "这是输入框里选中的一句话。", sourceApp: "com.apple.Notes", ranking: ranking)), dark: dark, name: "14-面板-可编辑输入框-全部动作")
        }
    }
}
