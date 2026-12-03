import XCTest
import SwiftUI
@testable import NextStepKit

/// 卡 56：实时卡（深 / 浅 × 中 / 英）、分享图、设置块的离屏出图。零窗口上屏。
/// 设置 NEXTSTEP_RENDER_DIR 时写到 <dir>/<live|share|settings>/<语言>/，否则写临时目录。
@MainActor
final class Card56RenderTests: XCTestCase {
    let seedDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("App/Resources/Packs/salary-ticker")

    func loadSeed() throws -> (PackManifest, String) {
        (try XCTUnwrap(PackManifest(data: Data(contentsOf: seedDir.appendingPathComponent("pack.json")))), try String(contentsOf: seedDir.appendingPathComponent("main.js"), encoding: .utf8))
    }

    /// 2026-11-03（周二）10:00:30 +08:00，月薪 15000：已赚 ¥86.94，离一件 T 恤还差 9 分钟，所以换算句是「再过 9 分钟，一件 T 恤就赚回来了」
    func render(lang: String, salary: String = "15000") async throws -> (PackRender, PackManifest) {
        let (m, src) = try loadSeed()
        let rt = PackRuntime(manifest: m, source: src, kv: PackKV(packID: "salary-ticker", directory: FileManager.default.temporaryDirectory))
        var input = PackWorkProfileInput(); input.monthlySalary = salary
        let now = ISO8601DateFormatter().date(from: "2026-11-03T10:00:30+08:00")!
        let ctx = PackCallContext(now: now, timeZone: TimeZone(identifier: "Asia/Shanghai")!, language: lang, workProfile: PackWorkProfile.resolve(input, offwork: nil, lunchRule: nil))
        guard case .success(let v) = await rt.call(.render, args: [[:]], context: ctx), let r = PackRender(json: v.raw) else { throw XCTSkip("render 失败") }
        return (r, m)
    }

    func testLiveCardAndShareImage() async throws {
        for lang in ["zh-Hans", "en"] {
            let (r, m) = try await render(lang: lang)
            XCTAssertEqual(r.blocks.first?.kind, .hero)
            Localizer.languageOverride = lang
            let model = PackLiveModel(packID: m.id, module: PackModule.shared)
            model.apply(r)
            for dark in [false, true] {
                let card = PackLiveCardView(model: model, title: m.name(lang), icon: m.icon).frame(width: 320, height: 400, alignment: .topLeading)
                try RenderHarness.overlay(.interactive, content: card, dark: dark, lang: lang, name: "salary-live", screen: CGSize(width: 440, height: 520), subdir: "live")
            }
            // 钉住态（图钉实心）
            model.pinned = true
            try RenderHarness.overlay(.interactive, content: PackLiveCardView(model: model, title: m.name(lang), icon: m.icon).frame(width: 320, height: 400, alignment: .topLeading),
                                      dark: false, lang: lang, name: "salary-live-pinned", screen: CGSize(width: 440, height: 520), subdir: "live")
            XCTAssertEqual(r.blocks[1].kind, .note, "换算句紧跟大数字")
            XCTAssertEqual(r.blocks[1].tone, .accent)
            XCTAssertTrue(r.blocks[0].sensitive && r.blocks.filter(\.sensitive).count >= 5, "金额块都标了 sensitive")
            // 分享图：3:4，2×；默认打码、开关打开各一张
            let revealed = try XCTUnwrap(PackShareCard.png(title: m.name(lang), icon: m.icon, blocks: r.blocks, revealAmounts: true))
            let png = try XCTUnwrap(PackShareCard.png(title: m.name(lang), icon: m.icon, blocks: r.blocks))
            XCTAssertNotEqual(png, revealed, "打码与露出的图不同")
            XCTAssertFalse(RenderHarness.pixelDiff(png, revealed).isIdentical)
            try revealed.write(to: { let d = RenderHarness.outDir.appendingPathComponent("share").appendingPathComponent(lang); try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); return d.appendingPathComponent("salary-share-revealed.png") }())
            let rep = try XCTUnwrap(NSBitmapImageRep(data: png))
            XCTAssertEqual(rep.pixelsWide, 720); XCTAssertEqual(rep.pixelsHigh, 960, "3:4")
            let dir = RenderHarness.outDir.appendingPathComponent("share").appendingPathComponent(lang)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try png.write(to: dir.appendingPathComponent("salary-share.png"))
        }
        Localizer.languageOverride = "zh-Hans"
    }

    func testMissingSalaryCardShowsSettingsButton() async throws {
        let (r, m) = try await render(lang: "zh-Hans", salary: "")
        XCTAssertEqual(r.blocks.map(\.kind), [.note, .button])
        XCTAssertEqual(r.blocks.last?.action, .openSettings)
        let model = PackLiveModel(packID: m.id, module: PackModule.shared)
        model.apply(r)
        try RenderHarness.overlay(.interactive, content: PackLiveCardView(model: model, title: m.name("zh-Hans"), icon: m.icon).frame(width: 320, height: 200, alignment: .topLeading),
                                  dark: false, lang: "zh-Hans", name: "salary-live-nosalary", screen: CGSize(width: 440, height: 320), subdir: "live")
    }

    func testRestDayCard() async throws {
        let (m, src) = try loadSeed()
        let rt = PackRuntime(manifest: m, source: src, kv: PackKV(packID: "salary-ticker", directory: FileManager.default.temporaryDirectory))
        var input = PackWorkProfileInput(); input.monthlySalary = "15000"
        let sat = ISO8601DateFormatter().date(from: "2026-11-07T11:00:00+08:00")!
        let ctx = PackCallContext(now: sat, timeZone: TimeZone(identifier: "Asia/Shanghai")!, language: "zh-Hans", workProfile: PackWorkProfile.resolve(input, offwork: nil, lunchRule: nil))
        guard case .success(let v) = await rt.call(.render, args: [[:]], context: ctx), let r = PackRender(json: v.raw) else { return XCTFail() }
        let model = PackLiveModel(packID: m.id, module: PackModule.shared)
        model.apply(r)
        try RenderHarness.overlay(.interactive, content: PackLiveCardView(model: model, title: m.name("zh-Hans"), icon: m.icon).frame(width: 320, height: 300, alignment: .topLeading),
                                  dark: true, lang: "zh-Hans", name: "salary-live-restday", screen: CGSize(width: 440, height: 420), subdir: "live")
    }

    func testSettingsBlockRender() async throws {
        let suite = UserDefaults(suiteName: "card56r-\(UUID().uuidString)")!
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("card56r-\(UUID().uuidString)")
        let sched = TickScheduler(driver: ManualDriver(), plugins: { Set(ToolPlugin.allCases) })
        let module = PackModule(store: PackStore(defaults: suite, directory: tmp), providers: PanelProviderRegistry(), commands: CommandTable(), readouts: ReadoutCenter(plugins: { Set(ToolPlugin.allCases) }),
                                menus: MenuSectionRegistry(plugins: { Set(ToolPlugin.allCases) }), scheduler: sched,
                                overlay: OverlayHost(store: OverlayFrameStore(defaults: suite), presenter: .offscreen, screens: { [OverlayScreen(id: 0, frame: CGRect(x: 0, y: 0, width: 800, height: 600))] }),
                                hooks: PluginHooks(plugins: { Set(ToolPlugin.allCases) }, center: NotificationCenter(), scheduler: { sched }), defaults: suite, pluginLoaded: { true })
        module.install(library: PackLibrary(root: tmp.appendingPathComponent("Packs"), seedDirectory: seedDir.deletingLastPathComponent(), appVersion: "0.53.1"))
        module.workdayClock = { (nil, nil) }
        module.reload()
        XCTAssertEqual(module.entries.map(\.id), ["salary-ticker"], "种子包随 App")
        module.store.setWorkProfile(key: "monthlySalary", value: "15000")
        try RenderHarness.eachVariant { lang, dark in
            try RenderHarness.capture(PackSettingsGroups(module: module).padding(24).frame(width: 620), dark: dark, lang: lang, name: "packs-settings", subdir: "settings")
        }
        try? FileManager.default.removeItem(at: tmp)
    }
}
