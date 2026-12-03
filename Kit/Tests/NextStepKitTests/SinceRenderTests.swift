import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 「装上以来」离屏出图：真实设置窗口里的那一页（中英 × 深浅）、三周 / 一年的示例、不到 20 次不显示入口、分享图浅深、和方向稿的对照图。
/// 数字来源：
/// - 设了 ZAPTHEN_SINCE_DB（一份库副本）时用它算（只读数字和动作 ID）；ZAPTHEN_SINCE_ACTIONS 给动作名（actions.json 副本）；
/// - 没设就用代码里造的示例数据。
/// 图写到 NEXTSTEP_RENDER_DIR（没设写临时目录，只做非空断言）。ZAPTHEN_SINCE_REF_DIR 给方向稿目录时多出一张对照图。
@MainActor
final class SinceRenderTests: XCTestCase {
    private var tmp: URL!
    private let env = ProcessInfo.processInfo.environment
    private var cal: Calendar { .current }

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-since-render-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        SinceCenter.shared.defaults = UserDefaults(suiteName: "zapthen.since.render.\(UUID().uuidString)")!
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
        Localizer.languageOverride = "zh-Hans"
        SinceCenter.shared.set(nil)
    }

    private var outDir: URL { URL(fileURLWithPath: env["NEXTSTEP_RENDER_DIR"] ?? tmp.path, isDirectory: true) }

    private func write<V: View>(_ v: V, _ name: String, dark: Bool) throws {
        let data = try RenderHarness.png(v, dark: dark)
        XCTAssertGreaterThan(data.count, 5_000, name)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        try data.write(to: outDir.appendingPathComponent("\(name).png"))
    }

    private var appIcon: NSImage? {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("App/Assets.xcassets/AppIcon.appiconset/icon_256x256@2x.png")
        return NSImage(contentsOf: url)
    }

    // MARK: 数据

    private func step(_ s: Store, _ a: ActionID, _ at: Date) throws {
        let id = try s.insert(request: SelectRequest(text: "x", app: nil, url: nil, dry: false), profile: ContentClassifier.classify("x"), ranking: [a], at: at)
        try s.markChosen(id: id, action: a, rank: 1)
    }

    /// 造一段示例：从 start 到 now，每天 perDay 步（按日期起伏），动作按 copy / translate / google 轮着
    private func synthetic(from start: Date, to now: Date, perDay: Int) throws -> Yearbook {
        let s = try Store(path: tmp.appendingPathComponent("\(UUID().uuidString).sqlite").path)
        s.clipRetention = { .forever }; s.excludedApps = { [] }
        var d = start, i = 0
        let acts: [ActionID] = [.copy, .copy, .copy, .translate, .translate, .google]
        while d < now {
            let n = max(0, perDay + (i * 7 % 5) - 2)
            for k in 0..<n { try step(s, acts[(i + k) % acts.count], d.addingTimeInterval(Double(k) * 1_800 + 9 * 3_600)) }
            if i % 2 == 0 { try s.logBar(event: "shown", app: nil, at: d.addingTimeInterval(9 * 3_600)) }
            try s.logBar(event: "shown", app: nil, at: d.addingTimeInterval(10 * 3_600))
            try s.recordClip(text: "clip \(i)", app: nil, at: d.addingTimeInterval(11 * 3_600))
            d = cal.date(byAdding: .day, value: 1, to: d)!; i += 1
        }
        return Yearbook.build(sources: try s.yearbookSources(), now: now, calendar: cal)
    }

    private func realOrFixture() throws -> (Yearbook, ActionConfig) {
        if let db = env["ZAPTHEN_SINCE_DB"] {
            let s = try Store(path: db)
            let y = Yearbook.build(sources: try s.yearbookSources(), now: Date(), calendar: cal)
            let cfg = env["ZAPTHEN_SINCE_ACTIONS"].map { ActionConfigStore(url: URL(fileURLWithPath: $0)).load() } ?? .default
            return (y, cfg)
        }
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 22))!
        return (try synthetic(from: cal.date(from: DateComponents(year: 2026, month: 10, day: 19))!, to: now, perDay: 18), .default)
    }

    // MARK: 设置窗口

    private func settingsWindow(_ y: Yearbook?, config: ActionConfig, page: SettingsRootView.Page, steps: Int, height: CGFloat) throws -> SettingsRootView {
        let center = SinceCenter.shared
        center.load = nil
        center.set(y)
        center.stepCount = { steps }
        let cfgURL = tmp.appendingPathComponent("actions-\(UUID().uuidString).json")
        try JSONEncoder().encode(config).write(to: cfgURL)
        let defaults = UserDefaults(suiteName: "zapthen.since.root.\(UUID().uuidString)")!
        let all: [PermissionItem: PermissionStatus] = [.accessibility: .granted, .reminders: .granted, .notes: .granted, .fullDisk: .granted]
        return SettingsRootView(model: ActionsSettingsModel(store: ActionConfigStore(url: cfgURL), defaults: defaults), page: page, height: height,
                                permissions: PermissionsModel(initial: all, system: SystemSnapshot(), autoRefresh: false))
    }

    private func shell<V: View>(_ v: V, dark: Bool) -> some View {
        v.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ZapthenStyle.stroke, lineWidth: 0.5))
            .shadow(color: .black.opacity(0.22), radius: 24, y: 10)
            .padding(40)
            .background(Card27RenderTests.Desktop(dark: dark).blur(radius: 9))
    }

    func testRenderSince() throws {
        let (y, cfg) = try realOrFixture()
        XCTAssertFalse(y.isEmpty)
        let pageHeight: CGFloat = 800

        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let tag = lang == "en" ? "en" : "zh"
            for dark in [false, true] {
                try write(shell(try settingsWindow(y, config: cfg, page: .since, steps: y.count(.steps), height: pageHeight), dark: dark),
                          "页面-\(tag)-\(dark ? "深" : "浅")", dark: dark)
            }
        }
        Localizer.languageOverride = "zh-Hans"

        // 分享图：浅深各一版（中文），英文浅色一版
        let content = SinceContent(yearbook: y, catalog: ActionCatalog(config: cfg))
        for dark in [false, true] {
            try write(SinceShareCard(content: content, dark: dark, icon: appIcon), "分享图-\(dark ? "深" : "浅")", dark: dark)
        }
        Localizer.languageOverride = "en"
        try write(SinceShareCard(content: content, dark: false, icon: appIcon), "分享图-en-浅", dark: false)
        Localizer.languageOverride = "zh-Hans"

        // 产品里实际走的出图路径（ImageRenderer）也画得出来
        let png = try XCTUnwrap(SinceShareCard.png(content: content, dark: false))
        let rep = try XCTUnwrap(NSBitmapImageRep(data: png))
        XCTAssertEqual(rep.pixelsWide, 1080); XCTAssertEqual(rep.pixelsHigh, 1440)
        try png.write(to: outDir.appendingPathComponent("分享图-产品出图路径.png"))

        // 只有三周记录：不画柱子
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 21, hour: 21))!
        let three = try synthetic(from: cal.date(from: DateComponents(year: 2026, month: 11, day: 1))!, to: now, perDay: 5)
        XCTAssertEqual(three.months, [])
        try write(shell(try settingsWindow(three, config: .default, page: .since, steps: three.count(.steps), height: 820), dark: false), "示例-只有三周", dark: false)

        // 用了一年：13 个月里画最近 12 个
        let yearNow = cal.date(from: DateComponents(year: 2027, month: 10, day: 30, hour: 21))!
        let year = try synthetic(from: cal.date(from: DateComponents(year: 2026, month: 10, day: 19))!, to: yearNow, perDay: 9)
        XCTAssertEqual(year.months.count, 12)
        try write(shell(try settingsWindow(year, config: .default, page: .since, steps: year.count(.steps), height: pageHeight), dark: false), "示例-用了一年", dark: false)

        // 入口：不到 20 次侧栏里没有这一行；20 次以上有
        try write(shell(try settingsWindow(nil, config: .default, page: .general, steps: 12, height: 680), dark: false), "入口-12次-不显示", dark: false)
        try write(shell(try settingsWindow(y, config: cfg, page: .general, steps: y.count(.steps), height: 680), dark: false), "入口-20次以上-显示", dark: false)

        if let ref = env["ZAPTHEN_SINCE_REF_DIR"] { try writeCompare(refDir: URL(fileURLWithPath: ref, isDirectory: true)) }
    }

    // MARK: 对照图

    private func img(_ url: URL, width: CGFloat) -> some View {
        let im = NSImage(contentsOf: url) ?? NSImage()
        let h = im.size.width > 0 ? width * im.size.height / im.size.width : 10
        return Image(nsImage: im).resizable().interpolation(.high).frame(width: width, height: h)
    }

    private func writeCompare(refDir: URL) throws {
        let cols: [(String, URL, URL)] = [
            ("方向稿 B（12-02）", refDir.appendingPathComponent("B-你的小条-页面.png"), refDir.appendingPathComponent("B-你的小条-分享图.png")),
            ("实装", outDir.appendingPathComponent("页面-zh-浅.png"), outDir.appendingPathComponent("分享图-浅.png")),
        ]
        let board = HStack(alignment: .top, spacing: 48) {
            ForEach(cols, id: \.0) { c in
                VStack(alignment: .leading, spacing: ZSpace.s4) {
                    Text(verbatim: c.0).font(.system(size: 26, weight: .semibold)).foregroundStyle(Color.black)
                    self.img(c.1, width: 620)
                    self.img(c.2, width: 360)
                }
            }
        }
        .padding(48)
        .background(Color.white)
        try write(board, "对照-方向稿与实装", dark: false)
    }
}
