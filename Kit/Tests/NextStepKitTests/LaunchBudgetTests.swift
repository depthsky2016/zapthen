import XCTest
@testable import NextStepKit

/// 卡 60：启动与面板上三个乘数的时延账（性能单测，纯 Kit，不起界面、不碰真实数据）。
/// 场景照设计文档：18 个小工具 + 在线工具包加载、10 个常驻快捷方式、命令表里 80 条登记的命令（标题 / 分组走 `L()`，和真实的 11 个模块同量级）。
/// 每项取 5 轮里最快的一轮（机器忙时最快一轮才接近代码本身的成本）；断言只卡「缓存有没有生效」的量级，宽松到不会因机器负载误报。
/// 打印的 `BENCH` 行是前后对照用的原始数字。
@MainActor
final class LaunchBudgetTests: XCTestCase {
    private var registered: [String] = []
    private let samplePlugins: Set<ToolPlugin> = [.cutout, .fx, .health, .holiday, .image, .kill, .network, .ocr, .pdf, .pdfImage, .qr, .quotes, .rename, .spark, .timer, .timezone, .web, .webShortcut, .packs]

    override func setUp() {
        super.setUp()
        Localizer.languageOverride = "zh-Hans"
        // 80 条登记命令：标题用真实目录里的键，和模块登记的命令同一类调用
        let keys = Self.catalogKeys().prefix(80)
        for (i, key) in keys.enumerated() {
            let id = "bench.cmd.\(i)"
            CommandTable.shared.register(CommandSpec(id: id, title: { L(key) }, symbol: "star", plugin: ([.fx, .health, .timer, .quotes, .web, .network, nil] as [ToolPlugin?])[i % 7], group: i % 3 == 0 ? { L("搜索") } : nil) { _ in })
            registered.append(id)
        }
    }

    override func tearDown() {
        for id in registered { CommandTable.shared.unregister(id) }
        registered = []
        Localizer.languageOverride = "zh-Hans"
        super.tearDown()
    }

    static func catalogKeys() -> [String] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/NextStepKit/Resources/Localizable.xcstrings")
        guard let data = try? Data(contentsOf: url), let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let strings = obj["strings"] as? [String: Any] else { return [] }
        return strings.keys.sorted().filter { !$0.contains("%") && !$0.isEmpty }
    }

    static func catalogKeysWithPlaceholders() -> [String] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/NextStepKit/Resources/Localizable.xcstrings")
        guard let data = try? Data(contentsOf: url), let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let strings = obj["strings"] as? [String: Any] else { return [] }
        return strings.keys.sorted().filter { $0.contains("%lld") || $0.contains("%@") }
    }

    private func suite() -> UserDefaults { UserDefaults(suiteName: "card60-\(UUID().uuidString)")! }

    private func pinnedTen() -> [PinnedEntry] {
        [ShortcutID.newNote, ShortcutID.openNotes, ShortcutID.clip, ShortcutID.shelf, ShortcutID.openTools, ShortcutID.openSettings, ShortcutID.ocr,
         ShortcutID.timerStart, ShortcutID.keepAwake, ShortcutID.healthCup].enumerated().map { PinnedEntry(id: "p\($0.offset)", kind: .feature, name: "x", value: $0.element) }
    }

    /// 5 轮取最快，单位毫秒
    private func best(_ name: String, rounds: Int = 5, _ body: () -> Void) -> Double {
        var times: [Double] = []
        for _ in 0..<rounds {
            let t0 = DispatchTime.now().uptimeNanoseconds
            body()
            times.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000)
        }
        let m = times.min() ?? 0
        print(String(format: "BENCH %@ min_ms=%.3f", name, m))
        return m
    }

    private func center(_ d: UserDefaults) -> ShortcutCenter {
        let store = PinnedEntryStore(defaults: d)
        store.saveAll(pinnedTen())
        return ShortcutCenter(defaults: d, plugins: { self.samplePlugins }, pinned: { store.load() }, system: { [] })
    }

    /// 乘数 2：1000 次 `L()`（以前每次现读偏好、现找资源包、现查字符串）
    func testLocalizationLookupIsFast() {
        let keys = Array(Self.catalogKeys().prefix(100))
        XCTAssertEqual(keys.count, 100)
        for lang in ["zh-Hans", "en"] {
            Localizer.languageOverride = lang
            let ms = best("L x1000 \(lang)") { for i in 0..<1000 { _ = L(keys[i % keys.count]) } }
            XCTAssertLessThan(ms, 12, "1000 次 L() 缓存后约 2 ms（设计线 5 ms，机器忙时放宽到 12）；改前约 19 ms")
        }
    }

    /// 乘数 1：一次「命令表 + 常驻条目 + 组合键」快照（`board()` = 启动时重建约 12 次的那张表）
    func testBoardRebuildIsFast() {
        let c = center(suite())
        _ = c.board()
        let ms = best("ShortcutCenter.board x1") { _ = c.board() }
        XCTAssertLessThan(ms, 15, "一次 board() 缓存后约 1～2 ms；改前约 100 ms")
        let startup = best("startup 12 x board") { for _ in 0..<12 { _ = c.board() } }
        XCTAssertLessThan(startup, 120, "启动时重建约 12 次：缓存后约 20 ms；改前约 1200 ms")
    }

    /// 100 次 `ShortcutCenter.spec`（登记面板快捷键、保留键清理每次都走它）
    func testShortcutSpecLookupIsFast() {
        let c = center(suite())
        let ms = best("ShortcutCenter.spec x100") { for _ in 0..<100 { _ = c.spec(ShortcutID.panel) } }
        XCTAssertLessThan(ms, 25, "100 次 spec（设计线 10 ms，机器忙时放宽）；改前约 10000 ms")
    }

    /// 面板路径：每次叫出面板，`presentEntry` 里有 2 处 `PinnedFeature.visible(PinnedEntryStore().load(), ctx: context())`
    func testPanelPathPinnedVisibleIsFast() {
        let d = suite(), c = center(d)
        let ms = best("panel 2 x PinnedFeature.visible(load, context)") {
            for _ in 0..<2 { _ = PinnedFeature.visible(PinnedEntryStore(defaults: d).load(), ctx: c.context()) }
        }
        XCTAssertLessThan(ms, 30, "面板路径 2 处 visible：缓存后约 4 ms；改前约 350 ms")
    }
}
