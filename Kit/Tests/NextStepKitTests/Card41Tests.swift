import XCTest
import AppKit
import SwiftUI
@testable import NextStepKit

// 0.41.0 卡 41：文本变换（繁简 / 拼音 / 密码）、取色、钉在屏幕上。
// 全部不碰系统剪贴板（假剪贴板）、不拉起放大镜（假取色器）、不让窗口上屏（OverlayHost 的 .offscreen 呈现）、不联网、不写云盘（临时目录）。

// MARK: - 繁简、拼音、密码（纯函数）

final class Card41TextFunctionTests: XCTestCase {
    func testTraditionalAndSimplifiedSamples() {
        // 样例是通用对照：ICU 只转字形，不换用词（软件 / 軟體 的差异不做）
        let pairs: [(String, String)] = [("软件开发", "軟件開發"), ("头发", "頭髮"), ("你好，世界", "你好，世界"), ("绿色的发展", "綠色的發展"), ("重庆", "重慶"), ("中国银行", "中國銀行")]
        for (hans, hant) in pairs {
            XCTAssertEqual(ChineseText.toTraditional(hans), hant, hans)
            XCTAssertEqual(ChineseText.toSimplified(hant), hans, hant)
        }
        XCTAssertEqual(ChineseText.toTraditional("abc 123 软件!"), "abc 123 軟件!", "非汉字原样保留")
        XCTAssertEqual(ChineseText.toTraditional(""), "")
    }

    func testPinyinSamples() {
        XCTAssertEqual(PinyinText.withTones("你好"), "nǐ hǎo")
        XCTAssertEqual(PinyinText.plain("你好"), "ni hao")
        XCTAssertEqual(PinyinText.initials("你好"), "nh")
        XCTAssertEqual(PinyinText.initials("你好世界"), "nhsj")
        XCTAssertEqual(PinyinText.withTones("中国"), "zhōng guó")
        XCTAssertEqual(PinyinText.plain("中国"), "zhong guo")
        XCTAssertEqual(PinyinText.withTones("绿"), "lǜ")
        XCTAssertEqual(PinyinText.plain("绿"), "lu")
        XCTAssertEqual(PinyinText.initials("绿"), "l")
        XCTAssertEqual(PinyinText.initials("你好 world 123"), "nh world 123", "英文、数字原样保留，汉字取首字母")
        XCTAssertNil(PinyinText.withTones("hello"), "没有汉字没有可转的")
        XCTAssertNil(PinyinText.plain("12345"))
        XCTAssertNil(PinyinText.initials("!!!"))
        XCTAssertTrue(PinyinText.withTones("你好, world")!.hasSuffix("world"))
    }

    func testPasswordOptionsParse() {
        XCTAssertEqual(PasswordOptions.parse(""), PasswordOptions(length: 16, symbols: true))
        XCTAssertEqual(PasswordOptions.parse("20"), PasswordOptions(length: 20, symbols: true))
        XCTAssertEqual(PasswordOptions.parse("20 无符号"), PasswordOptions(length: 20, symbols: false))
        XCTAssertEqual(PasswordOptions.parse("无符号"), PasswordOptions(length: 16, symbols: false))
        XCTAssertEqual(PasswordOptions.parse("plain 12"), PasswordOptions(length: 12, symbols: false))
        XCTAssertEqual(PasswordOptions.parse("1").length, 4, "太短夹到下限")
        XCTAssertEqual(PasswordOptions.parse("999").length, 64, "太长夹到上限")
        XCTAssertEqual(PasswordOptions.parse("abc").length, 16, "不认识的词忽略")
    }

    func testPasswordClassesLengthAndSymbols() {
        for _ in 0..<300 {
            let p = PasswordGenerator.generate(PasswordOptions(length: 16, symbols: true))!
            XCTAssertEqual(p.count, 16)
            XCTAssertTrue(p.contains { PasswordGenerator.lower.contains($0) } && p.contains { PasswordGenerator.upper.contains($0) }
                          && p.contains { PasswordGenerator.digits.contains($0) } && p.contains { PasswordGenerator.symbols.contains($0) }, "每类至少一个：\(p)")
        }
        for _ in 0..<100 {
            let p = PasswordGenerator.generate(PasswordOptions(length: 8, symbols: false))!
            XCTAssertEqual(p.count, 8)
            XCTAssertFalse(p.contains { PasswordGenerator.symbols.contains($0) }, "无符号就没有符号")
        }
        XCTAssertNotEqual(PasswordGenerator.generate(), PasswordGenerator.generate(), "两次生成不一样")
        XCTAssertEqual(PasswordGenerator.generate(PasswordOptions(length: 4, symbols: true))?.count, 4, "下限 4 位也每类各一个")
    }

    func testPasswordRejectionSamplingHasNoModuloBias() {
        // 把 0...255 每个字节恰好喂一遍，从 10 个候选里取：250～255 被拒绝，0～9 各恰好 25 次
        var source = PasswordGenerator.ByteSource({ _ in nil })
        source.buffer = Array((0...255).map { UInt8($0) }.reversed())          // removeLast 取出的顺序是 0, 1, 2 …
        var counts = [Int](repeating: 0, count: 10)
        while let i = source.index(below: 10) { counts[i] += 1 }
        XCTAssertEqual(counts, [Int](repeating: 25, count: 10), "拒绝采样：每个候选等概率")
    }

    func testPasswordFailsWhenRandomIsUnavailable() {
        XCTAssertNil(PasswordGenerator.generate(PasswordOptions(), random: { _ in nil }), "随机数取不到就不出密码，不退回弱随机")
        XCTAssertEqual(PasswordGenerator.generate(PasswordOptions(length: 4, symbols: false), random: { _ in [UInt8](repeating: 7, count: 64) })?.count, 4)
    }
}

// MARK: - 注册一次，三处可见

@MainActor
final class Card41RegistryTests: XCTestCase {
    private let allText: Set<ToolPlugin> = [.chineseConvert, .pinyin, .password]
    private var registry: TextTransformRegistry!
    private var providers: PanelProviderRegistry!
    private var commands: CommandTable!
    private var written: [(text: String, secret: Bool)] = []
    private var tracked: [TelemetryEvent] = []
    private var messages: [String] = []

    override func setUp() {
        registry = TextTransformRegistry(); providers = PanelProviderRegistry(); commands = CommandTable()
        written = []; tracked = []; messages = []
        TextToolsModule.writeText = { [unowned self] t, s in written.append((t, s)) }
        TextToolsModule.showMessage = { [unowned self] in messages.append($0) }
        TextToolsModule.track = { [unowned self] in tracked.append($0) }
        TextToolsModule.install(registry: registry, providers: providers, commands: commands)
    }

    override func tearDown() {
        TextToolsModule.writeText = { _, _ in }
        TextToolsModule.showMessage = { _ in }
        TextToolsModule.track = { Telemetry.shared.track($0) }
    }

    private func rows(_ q: String, loaded: Set<ToolPlugin>? = nil) -> [ProviderRow] {
        providers.hits(for: q, loaded: loaded ?? allText).flatMap { hit -> [ProviderRow] in
            if case .rows(let r) = hit.answer { return r }
            return []
        }
    }

    /// 退出标准 1：变换注册一次，三处出口都能看见
    func testEveryInputTransformIsVisibleInAllThreePlaces() {
        let inputs = registry.specs.filter(\.needsInput)
        XCTAssertEqual(Set(inputs.map(\.id)), ["hant", "hans", "pinyin.tone", "pinyin.plain", "pinyin.initials"])
        let bar = Set(registry.barPresets(loaded: allText).compactMap(\.transformID))
        let send = Set(registry.sendOptions(loaded: allText).compactMap { o -> String? in if case .extra(let e) = o.route { return String(e.dropFirst(TextTransformSpec.sendPrefix.count)) } else { return nil } })
        for s in inputs {
            XCTAssertTrue(bar.contains(s.id), "\(s.id) 在小条的「添加更多动作」里")
            XCTAssertTrue(send.contains(s.id), "\(s.id) 在粘贴列表的 → 展开里")
            let sample = s.prefixes[0] + " 你好"
            XCTAssertTrue(providers.ids.contains("text." + s.id), "\(s.id) 有面板口令提供者")
            XCTAssertFalse(rows(sample).filter { $0.commandID == s.commandID }.isEmpty, "\(s.id) 在面板里打「\(sample)」出行")
            XCTAssertNotNil(commands.spec(s.commandID), "\(s.id) 回车复制的命令登记在命令表里")
        }
    }

    func testPasswordOnlyHasPanelAndNoInputPlaces() {
        let pwd = registry.spec("password")!
        XCTAssertFalse(pwd.needsInput)
        XCTAssertFalse(registry.barPresets(loaded: allText).contains { $0.transformID == "password" }, "没有输入文字可转，小条上没有")
        XCTAssertFalse(registry.sendOptions(loaded: allText).contains { if case .extra(let e) = $0.route { return e == pwd.sendID }; return false }, "粘贴列表里也没有")
        XCTAssertEqual(rows("密码 16").count, 1)
        XCTAssertEqual(rows("密码").count, 1, "只打「密码」也出一个默认 16 位的")
        XCTAssertTrue(rows("密码管理器").isEmpty, "前缀后面不空格不算口令")
    }

    /// 再登记一个新变换，不改任何别的地方，三处自动多一项：这就是「注册一次」
    func testRegisteringOnceAddsToAllThreePlaces() {
        registry.register(TextTransformSpec(id: "demo", kind: .hant, plugin: .chineseConvert, titleKey: "演示变换", summaryKey: "演示", symbol: "star", prefixes: ["演示"]) { s in
            TextTransformOutput(text: s.uppercased())
        })
        providers.register(registry.panelProviders().first { $0.id == "text.demo" }!)
        XCTAssertTrue(registry.barPresets(loaded: allText).contains { $0.transformID == "demo" })
        XCTAssertTrue(registry.sendOptions(loaded: allText).contains { $0.route == .extra("text.demo") })
        XCTAssertEqual(rows("演示 abc").first?.title, "ABC")
    }

    func testPanelRowsAndCopyCommand() {
        let r = rows("繁 软件开发")
        XCTAssertEqual(r.map(\.title), ["軟件開發"])
        XCTAssertEqual(r.first?.payload, "軟件開發")
        XCTAssertEqual(rows("简 軟件開發").first?.title, "软件开发")
        XCTAssertEqual(rows("traditional 软件").first?.title, "軟件", "英文口令也认")
        let py = rows("拼音 你好")
        XCTAssertEqual(py.map(\.title), ["nǐ hǎo", "ni hao", "nh"], "带声调 / 无声调 / 首字母三行")
        XCTAssertTrue(py.allSatisfy { $0.detail.contains(L("多音字可能不准")) }, "每一行旁边注明多音字可能不准")
        XCTAssertTrue(rows("拼音 hello").isEmpty, "没有汉字不出行")
        XCTAssertTrue(rows("繁").isEmpty && rows("繁 ").isEmpty, "没有内容不出行")
        // 回车 = 命令表里的复制命令，带随行文字
        commands.run(commandID: "text.run.hant", via: .home, payload: "軟件開發")
        XCTAssertEqual(written.map(\.text), ["軟件開發"])
        XCTAssertEqual(written.map(\.secret), [false])
        XCTAssertEqual(tracked.map(\.name), ["text_transform"])
        XCTAssertEqual(tracked.first?.properties["kind"] as? String, "hant")
    }

    /// 退出标准 2：密码不进历史
    func testPasswordCopyIsMarkedOwnSoClipboardHistoryNeverRecordsIt() throws {
        let r = try XCTUnwrap(rows("密码 20 无符号").first)
        XCTAssertEqual(r.payload.count, 20)
        XCTAssertFalse(r.payload.contains { PasswordGenerator.symbols.contains($0) })
        commands.run(commandID: "text.run.password", via: .home, payload: r.payload)
        XCTAssertEqual(written.count, 1)
        XCTAssertTrue(written[0].secret, "密码以自有标记写进剪贴板")
        XCTAssertEqual(tracked.first?.properties["kind"] as? String, "password")
        XCTAssertFalse(tracked.contains { ($0.properties.values.contains { ($0 as? String) == r.payload }) }, "遥测里没有密码")
        // 真的走一遍剪贴板记录器：自有标记的写入不进历史
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("card41-clip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
        let pb = FakeClipPasteboard()
        let recorder = ClipRecorder(pasteboard: pb, store: store, frontApp: { "com.apple.Notes" }, excludedApps: { [] }, now: { Date(timeIntervalSince1970: 1_800_000_000) })
        _ = recorder.poll()
        pb.writeText(r.payload, own: written[0].secret)
        _ = recorder.poll()
        XCTAssertTrue(try store.recentClips().isEmpty, "密码没有进剪贴板历史")
        pb.writeText("軟件開發", own: false)
        _ = recorder.poll()
        XCTAssertEqual(try store.recentClips().map(\.text), ["軟件開發"], "对照：普通复制会进历史")
        // 也不进「最近算过」：面板口令这条路不碰 ToolHistoryStore
        let defaults = UserDefaults(suiteName: "card41-\(UUID().uuidString)")!
        XCTAssertTrue(ToolHistoryStore(defaults: defaults).history().isEmpty)
    }

    func testUnloadedPluginsAreInvisibleEverywhere() {
        XCTAssertTrue(registry.barPresets(loaded: []).isEmpty)
        XCTAssertTrue(registry.sendOptions(loaded: []).isEmpty)
        XCTAssertTrue(ClipSendExtras.options(loaded: [], registry: registry).isEmpty)
        XCTAssertTrue(providers.hits(for: "繁 软件", loaded: []).isEmpty)
        XCTAssertTrue(providers.hits(for: "拼音 你好", loaded: []).isEmpty)
        XCTAssertTrue(providers.hits(for: "密码 16", loaded: []).isEmpty)
        XCTAssertTrue(commands.panelEntries(plugins: []).isEmpty)
        XCTAssertNil(TextToolsModule.run("hant", text: "软件", loaded: [], registry: registry), "插件没加载，小条上的动作也不执行")
        // 只加载繁简：别的两个插件的口令和卡都不出
        XCTAssertEqual(Set(registry.barPresets(loaded: [.chineseConvert]).compactMap(\.transformID)), ["hant", "hans"])
        XCTAssertTrue(providers.hits(for: "拼音 你好", loaded: [.chineseConvert]).isEmpty)
    }

    func testRunForBarAndClipList() throws {
        let r = try XCTUnwrap(TextToolsModule.run("pinyin.initials", text: "  你好世界 \n", loaded: allText, registry: registry))
        XCTAssertEqual(r.output.text, "nhsj")
        XCTAssertEqual(r.spec.kind, .pinyinInitials)
        XCTAssertNil(TextToolsModule.run("hant", text: "   ", loaded: allText, registry: registry))
        XCTAssertNil(TextToolsModule.run("pinyin.tone", text: "hello", loaded: allText, registry: registry), "没法这样处理返回 nil")
        XCTAssertNil(TextToolsModule.run("password", text: "x", loaded: allText, registry: registry), "不需要输入的不走这条路")
        XCTAssertNil(TextToolsModule.run("hant", text: String(repeating: "软", count: TextToolsModule.maxInput + 1), loaded: allText, registry: registry), "超长不处理")
    }
}

// MARK: - 小条：添加更多动作

@MainActor
final class Card41BarTests: XCTestCase {
    private func store() -> (ActionConfigStore, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("card41-bar-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (ActionConfigStore(url: dir.appendingPathComponent("actions.json")), dir)
    }

    private func registry() -> TextTransformRegistry {
        let r = TextTransformRegistry()
        for s in TextToolsModule.builtinSpecs() { r.register(s) }
        return r
    }

    func testDefaultBarGainsNoButtons() {
        let r = registry()
        let ranked = Ranker.rank(profile: ContentClassifier.classify("软件开发"), app: nil, config: .default).map(\.action)
        XCTAssertFalse(ranked.contains { $0.isCustom }, "默认小条不新增任何按钮")
        XCTAssertEqual(ActionConfig.default.custom.count, 0)
        XCTAssertEqual(r.barPresets(loaded: [.chineseConvert, .pinyin]).count, 5, "但「添加更多动作」里有 5 张卡")
    }

    func testAddingFromLibraryMakesATransformActionAndBarShowsIt() throws {
        let (st, dir) = store(); defer { try? FileManager.default.removeItem(at: dir) }
        let r = registry()
        let model = ActionsSettingsModel(store: st, defaults: UserDefaults(suiteName: "card41-\(UUID().uuidString)")!)
        let preset = try XCTUnwrap(r.barPresets(loaded: [.chineseConvert]).first { $0.transformID == "hant" })
        XCTAssertNil(preset.validationError)
        XCTAssertFalse(model.isAdded(preset))
        XCTAssertTrue(model.add(preset))
        XCTAssertTrue(model.isAdded(preset))
        XCTAssertFalse(model.add(preset), "已添加的不重复")
        let action = try XCTUnwrap(model.config.custom.first)
        XCTAssertTrue(action.isTransform)
        XCTAssertEqual(action.transform, "hant")
        XCTAssertEqual(action.presetID, "transform:hant")
        XCTAssertNil(action.validationError)
        XCTAssertEqual(action.name, L("转繁体"))
        // 写盘再读回
        let back = st.load()
        XCTAssertEqual(back.custom.first, action)
        // 小条排序里有它
        let ranked = Ranker.rank(profile: ContentClassifier.classify("软件开发"), app: nil, config: back).map(\.action)
        XCTAssertTrue(ranked.contains(action.actionID))
        // 插件卸载后：临时当作隐藏，小条和面板里不出现；配置本身不动
        let gated = back.gatingTransforms(loaded: [], registry: r)
        XCTAssertFalse(Ranker.rank(profile: ContentClassifier.classify("软件开发"), app: nil, config: gated).map(\.action).contains(action.actionID))
        XCTAssertEqual(back.custom, gated.custom)
        let kept = back.gatingTransforms(loaded: [.chineseConvert], registry: r)
        XCTAssertFalse(kept.isHidden(action.actionID))
        // 删除后能再加回来
        model.delete(action.actionID)
        XCTAssertFalse(model.isAdded(preset))
    }

    func testOldActionsJSONWithoutTransformFieldStillLoads() throws {
        let old = #"{"version":1,"order":["copy"],"hidden":[],"smartRanking":true,"barCount":4,"custom":[{"id":"custom:x","name":"A","symbol":"link","urlTemplate":"https://e.com/?q={text}"}]}"#
        let cfg = try JSONDecoder().decode(ActionConfig.self, from: Data(old.utf8))
        XCTAssertEqual(cfg.custom.first?.kind, .url)
        XCTAssertNil(cfg.custom.first?.transform)
        // 未来的种类在这一版里：当作网址读出来，不崩
        let future = #"{"id":"custom:y","name":"B","symbol":"link","kind":"hologram"}"#
        XCTAssertEqual(try JSONDecoder().decode(CustomAction.self, from: Data(future.utf8)).kind, .url)
    }

    func testCatalogMergesOnlyLoadedPluginCards() {
        let r = registry()
        let with = ExtensionCatalog.builtin.withBuiltinActions(BuiltinActionCards.presets + r.barPresets(loaded: [.pinyin]))
        XCTAssertEqual(with.items.filter { $0.transformID != nil }.count, 3)
        let without = ExtensionCatalog.builtin.withBuiltinActions(BuiltinActionCards.presets + r.barPresets(loaded: []))
        XCTAssertTrue(without.items.allSatisfy { $0.transformID == nil })
        XCTAssertTrue(with.search("拼音").contains { $0.transformID == "pinyin.tone" }, "扩展库里搜「拼音」找得到")
        XCTAssertTrue(with.search("首字母").contains { $0.transformID == "pinyin.initials" })
    }
}

// MARK: - 粘贴列表 / 面板剪贴板行：换格式

@MainActor
final class Card41ClipListTests: XCTestCase {
    func testSendOptionsGainTransformsForTextAndPinForBoth() {
        let r = TextTransformRegistry()
        for s in TextToolsModule.builtinSpecs() { r.register(s) }
        let extras = ClipSendExtras.options(loaded: [.chineseConvert, .pinyin, .pinScreen], registry: r)
        XCTAssertEqual(extras.count, 6)
        let text = SendOptions.build(payload: .history(ids: [1], kind: .text), chats: [], qrEnabled: false, extras: extras)
        XCTAssertEqual(text.filter { if case .extra = $0.route { return true } else { return false } }.count, 6)
        let image = SendOptions.build(payload: .history(ids: [1], kind: .image), chats: [], qrEnabled: false, extras: extras)
        XCTAssertEqual(image.compactMap { o -> String? in if case .extra(let e) = o.route { return e } else { return nil } }, ["pin"], "图片上只有钉在屏幕上")
        let multi = SendOptions.build(payload: .history(ids: [1, 2], kind: .text), chats: [], qrEnabled: false, extras: extras)
        XCTAssertFalse(multi.contains { if case .extra = $0.route { return true } else { return false } }, "多选时不给")
        // 老调用不传 extras：和以前完全一样
        XCTAssertEqual(SendOptions.build(payload: .history(ids: [1], kind: .text), chats: [], qrEnabled: false).map(\.id), ["share"])
    }

    func testClipListExpandShowsExtrasOnTheHighlightedRow() throws {
        let r = TextTransformRegistry()
        for s in TextToolsModule.builtinSpecs() { r.register(s) }
        let extras = ClipSendExtras.options(loaded: [.chineseConvert], registry: r)
        let clip = ClipItem(id: 1, text: "软件开发", app: "com.apple.Safari", timestamp: Date(timeIntervalSince1970: 1_800_000_000), useCount: 1)
        let list = ClipListModel(historyEnabled: true, currentPreview: nil, clips: [clip], now: Date(timeIntervalSince1970: 1_800_000_010), sendExtras: extras)
        list.highlighted = try XCTUnwrap(list.rows.firstIndex { if case .history = $0.kind { return true } else { return false } })
        XCTAssertTrue(list.openSend())
        let titles = try XCTUnwrap(list.sending).options.map(\.title)
        XCTAssertTrue(titles.contains(L("转繁体")) && titles.contains(L("转简体")))
        // 选中它：App 层收到的路线是 .extra("text.hant") 和这条历史的引用
        var got: (SendRoute, ClipPayload)?
        list.onSend = { got = ($0, $1) }
        let i = try XCTUnwrap(list.sending).options.firstIndex { $0.route == .extra("text.hant") }!
        list.chooseSend(option: i)
        XCTAssertEqual(got?.0, .extra("text.hant"))
        XCTAssertEqual(got?.1, .history(ids: [1], kind: .text))
    }

    func testExtraRouteIsNotMistakenForShelfOrChatTelemetry() {
        XCTAssertEqual(SendOptions.shelfMethod(.extra("pin")), .share)
        XCTAssertEqual(SendOption(route: .extra("pin"), title: "t", symbol: "pin").id, "extra-pin")
    }
}

// MARK: - 取色

@MainActor
final class Card41ColorTests: XCTestCase {
    final class FakeSampler: ColorSampling {
        var next: RGB8?
        var shown = 0
        func pick(_ completion: @escaping @MainActor (RGB8?) -> Void) { shown += 1; completion(next) }
    }

    private var dir: URL!
    private var sampler: FakeSampler!
    private var copied: [String] = []
    private var tracked: [TelemetryEvent] = []
    private var presented: [ToolResultModel] = []
    private var messages: [String] = []

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("card41-color-\(UUID().uuidString)")
        sampler = FakeSampler(); copied = []; tracked = []; presented = []; messages = []
        ColorToolModule.sampler = sampler
        ColorToolModule.recent = RecentColorStore(directory: dir)
        ColorToolModule.copyText = { [unowned self] in copied.append($0) }
        ColorToolModule.present = { [unowned self] in presented.append($0) }
        ColorToolModule.track = { [unowned self] in tracked.append($0) }
        ColorToolModule.showMessage = { [unowned self] in messages.append($0) }
    }

    override func tearDown() {
        ColorToolModule.sampler = nil
        ColorToolModule.recent = RecentColorStore()
        ColorToolModule.copyText = { _ in }; ColorToolModule.present = { _ in }; ColorToolModule.showMessage = { _ in }
        ColorToolModule.track = { Telemetry.shared.track($0) }
        try? FileManager.default.removeItem(at: dir)
    }

    /// 对照 scripts/verify_card41_color.py（Python colorsys 独立复算）
    func testFormatsMatchPythonRecompute() {
        let table: [((Int, Int, Int), [String])] = [
            ((30, 144, 255), ["#1E90FF", "rgb(30, 144, 255)", "hsl(210, 100%, 56%)", "color: #1e90ff;", "Color(red: 0.118, green: 0.565, blue: 1.000)"]),
            ((0, 0, 0), ["#000000", "rgb(0, 0, 0)", "hsl(0, 0%, 0%)", "color: #000000;", "Color(red: 0.000, green: 0.000, blue: 0.000)"]),
            ((255, 255, 255), ["#FFFFFF", "rgb(255, 255, 255)", "hsl(0, 0%, 100%)", "color: #ffffff;", "Color(red: 1.000, green: 1.000, blue: 1.000)"]),
            ((255, 0, 0), ["#FF0000", "rgb(255, 0, 0)", "hsl(0, 100%, 50%)", "color: #ff0000;", "Color(red: 1.000, green: 0.000, blue: 0.000)"]),
            ((0, 255, 0), ["#00FF00", "rgb(0, 255, 0)", "hsl(120, 100%, 50%)", "color: #00ff00;", "Color(red: 0.000, green: 1.000, blue: 0.000)"]),
            ((0, 0, 255), ["#0000FF", "rgb(0, 0, 255)", "hsl(240, 100%, 50%)", "color: #0000ff;", "Color(red: 0.000, green: 0.000, blue: 1.000)"]),
            ((128, 128, 128), ["#808080", "rgb(128, 128, 128)", "hsl(0, 0%, 50%)", "color: #808080;", "Color(red: 0.502, green: 0.502, blue: 0.502)"]),
            ((18, 52, 86), ["#123456", "rgb(18, 52, 86)", "hsl(210, 65%, 20%)", "color: #123456;", "Color(red: 0.071, green: 0.204, blue: 0.337)"]),
            ((255, 254, 1), ["#FFFE01", "rgb(255, 254, 1)", "hsl(60, 100%, 50%)", "color: #fffe01;", "Color(red: 1.000, green: 0.996, blue: 0.004)"]),
            ((1, 2, 3), ["#010203", "rgb(1, 2, 3)", "hsl(210, 50%, 1%)", "color: #010203;", "Color(red: 0.004, green: 0.008, blue: 0.012)"]),
            ((250, 128, 114), ["#FA8072", "rgb(250, 128, 114)", "hsl(6, 93%, 71%)", "color: #fa8072;", "Color(red: 0.980, green: 0.502, blue: 0.447)"]),
            ((127, 127, 128), ["#7F7F80", "rgb(127, 127, 128)", "hsl(240, 0%, 50%)", "color: #7f7f80;", "Color(red: 0.498, green: 0.498, blue: 0.502)"]),
        ]
        for ((r, g, b), expected) in table {
            let c = RGB8(r: r, g: g, b: b)
            XCTAssertEqual(ColorFormat.allCases.map { c.string($0) }, expected, "\(r),\(g),\(b)")
            XCTAssertEqual(RGB8(hex: c.string(.hex)), c, "HEX 往返")
        }
        XCTAssertEqual(RGB8(red: 0.5, green: 1.2, blue: -1), RGB8(r: 128, g: 255, b: 0), "分量夹在 0～1")
        XCTAssertNil(RGB8(hex: "12345")); XCTAssertNil(RGB8(hex: "GGGGGG"))
        XCTAssertEqual(RGB8(hex: "#1e90ff")?.hexDigits, "1E90FF")
    }

    func testRecentColorsKeepTenNewestFirstAndDedupe() {
        let store = ColorToolModule.recent
        for i in 0..<12 { store.add(RGB8(r: i, g: 0, b: 0)) }
        XCTAssertEqual(store.list().count, 10)
        XCTAssertEqual(store.list().first, RGB8(r: 11, g: 0, b: 0), "新的在前")
        XCTAssertFalse(store.list().contains(RGB8(r: 0, g: 0, b: 0)), "最老的被挤掉")
        store.add(RGB8(r: 5, g: 0, b: 0))
        XCTAssertEqual(store.list().first, RGB8(r: 5, g: 0, b: 0), "再取一次挪到最前")
        XCTAssertEqual(store.list().filter { $0 == RGB8(r: 5, g: 0, b: 0) }.count, 1, "不重复")
        XCTAssertEqual(store.list().count, 10)
        // 只存本机、在指定目录，不碰别处
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("recent-colors.json").path))
        XCTAssertFalse(FileManager.default.contents(atPath: dir.appendingPathComponent("recent-colors.json").path).map { String(decoding: $0, as: UTF8.self).contains("\"cloud\"") } ?? true)
    }

    func testPickCopiesHexByDefaultAndShowsCard() throws {
        sampler.next = RGB8(r: 30, g: 144, b: 255)
        ColorToolModule.pick()
        XCTAssertEqual(sampler.shown, 1)
        XCTAssertEqual(copied, ["#1E90FF"], "默认复制 HEX")
        XCTAssertEqual(ColorToolModule.recent.list(), [RGB8(r: 30, g: 144, b: 255)])
        XCTAssertEqual(tracked.map(\.name), ["color_pick"])
        XCTAssertEqual(tracked.first?.properties["format"] as? String, "hex")
        let card = try XCTUnwrap(presented.first)
        guard case .color(let c) = card.body else { return XCTFail("结果卡的正文是色块 + 格式行") }
        XCTAssertEqual(c.rgb.allFormats.map(\.format), ColorFormat.allCases)
        // 结果卡里切别的格式复制
        card.onCopyFormat?(.hsl)
        XCTAssertEqual(copied.last, "hsl(210, 100%, 56%)")
        XCTAssertEqual(tracked.last?.properties["format"] as? String, "hsl")
        // 再取一个
        let again = try XCTUnwrap(card.buttons.first { $0.id == "again" })
        sampler.next = RGB8(r: 0, g: 0, b: 0)
        again.run()
        XCTAssertEqual(sampler.shown, 2)
        XCTAssertEqual(presented.count, 2)
    }

    func testCancelledPickDoesNothing() {
        sampler.next = nil
        ColorToolModule.pick()
        XCTAssertEqual(sampler.shown, 1)
        XCTAssertTrue(copied.isEmpty && presented.isEmpty && tracked.isEmpty && ColorToolModule.recent.list().isEmpty)
    }

    func testPanelListsPickRowThenRecentColors() {
        let commands = CommandTable(), providers = PanelProviderRegistry()
        ColorToolModule.install(commands: commands, providers: providers)
        XCTAssertNotNil(commands.spec(ColorToolModule.pickCommandID))
        XCTAssertTrue(commands.spec(ColorToolModule.pickCommandID)!.canPin && commands.spec(ColorToolModule.pickCommandID)!.canBind, "取色命令可固定、可绑键")
        for i in 1...3 { ColorToolModule.recent.add(RGB8(r: i * 10, g: 0, b: 0)) }
        for q in ["取色", "Color Picker", "pipette"] {
            let hits = providers.hits(for: q, loaded: [.colorPick])
            guard case .rows(let rows)? = hits.first?.answer else { return XCTFail("「\(q)」应当出取色行") }
            XCTAssertEqual(rows.count, 4)
            XCTAssertEqual(rows[0].commandID, ColorToolModule.pickCommandID)
            XCTAssertEqual(rows[1].title, "#1E0000", "最近的在前")
            XCTAssertEqual(rows[1].actions.count, 4, "→ 展开 RGB / HSL / CSS / Swift")
            XCTAssertEqual(ColorSwatch.hex(inSymbol: rows[1].symbol), "1E0000")
        }
        XCTAssertTrue(providers.hits(for: "取色", loaded: []).isEmpty, "没加载：口令不出现")
        // 回车复制 HEX、展开动作复制别的格式
        let row = (providers.hits(for: "取色", loaded: [.colorPick]).first.flatMap { hit -> [ProviderRow]? in if case .rows(let r) = hit.answer { return r } else { return nil } })![1]
        commands.run(commandID: ColorToolModule.copyCommandID, via: .home, payload: row.payload)
        XCTAssertEqual(copied.last, "#1E0000")
        commands.run(commandID: ColorToolModule.copyCommandID, via: .home, payload: row.actions.first { $0.title == L("复制 %@", "RGB") }!.payload)
        XCTAssertEqual(copied.last, "rgb(30, 0, 0)")
    }

    func testNoSystemSamplerInTests() throws {
        // 单测永远不真的调 NSColorSampler（要人手点）：只有 ColorTools/ 里的系统取色器用它
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/NextStepKit")
        let hits = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)!.compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" && ((try? String(contentsOf: $0, encoding: .utf8))?.contains("NSColorSampler()") ?? false) }
        XCTAssertEqual(hits.map(\.lastPathComponent), ["ColorToolModule.swift"])
    }
}

// MARK: - 钉在屏幕上

@MainActor
final class Card41PinTests: XCTestCase {
    private var defaults: UserDefaults!
    private var overlay: OverlayHost!
    private var messages: [String] = []
    private var tracked: [TelemetryEvent] = []
    private let screen = OverlayScreen(id: 0, frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875))

    override func setUp() {
        defaults = UserDefaults(suiteName: "card41-pin-\(UUID().uuidString)")!
        overlay = OverlayHost(store: OverlayFrameStore(defaults: defaults), presenter: .offscreen, screens: { [screen] in [screen] }, mouse: { CGPoint(x: 100, y: 100) }, reduceMotion: { true })
        messages = []; tracked = []
        PinModule.showMessage = { [unowned self] in messages.append($0) }
        PinModule.track = { [unowned self] in tracked.append($0) }
        PinModule.closeAll(overlay: overlay)
    }

    override func tearDown() {
        PinModule.closeAll(overlay: overlay)
        PinModule.latestClip = { nil }
        PinModule.showMessage = { _ in }
        PinModule.track = { Telemetry.shared.track($0) }
    }

    private func pngData(_ w: Int, _ h: Int) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return rep.representation(using: .png, properties: [:])!
    }

    func testGeometryTextAndImageSizes() {
        let short = PinGeometry.size(for: .text("你好"))
        XCTAssertEqual(short.width, PinGeometry.narrowTextWidth)
        let long = PinGeometry.size(for: .text(String(repeating: "很长的一段话。", count: 80)))
        XCTAssertEqual(long.width, PinGeometry.textWidth)
        XCTAssertLessThanOrEqual(long.height, 340)
        XCTAssertGreaterThanOrEqual(short.height, 76)
        // 图片等比缩进 360 框，不放大
        let big = PinGeometry.size(for: .image(Data()), imageSize: CGSize(width: 1800, height: 900))
        XCTAssertEqual(big.width, 360 + 16); XCTAssertEqual(big.height, 180 + 16)
        let small = PinGeometry.size(for: .image(Data()), imageSize: CGSize(width: 100, height: 100))
        XCTAssertEqual(small.width, 100 + 16, "小图不放大")
        XCTAssertEqual(Double(big.width - 16) / Double(big.height - 16), 2.0, accuracy: 0.02, "等比")
    }

    func testCornerFrameStaggersAndStaysOnScreen() {
        let v = screen.visibleFrame, size = CGSize(width: 340, height: 200)
        let a = PinGeometry.cornerFrame(in: v, windowSize: size, index: 0, inset: 10)
        let b = PinGeometry.cornerFrame(in: v, windowSize: size, index: 1, inset: 10)
        XCTAssertEqual(a.maxX, v.maxX - 24 + 10); XCTAssertEqual(a.maxY, v.maxY - 24 + 10)
        XCTAssertEqual(a.minX - b.minX, 28); XCTAssertEqual(a.minY - b.minY, 28)
        for i in 0..<20 { XCTAssertTrue(v.insetBy(dx: -10, dy: -10).contains(PinGeometry.cornerFrame(in: v, windowSize: size, index: i, inset: 10))) }
    }

    func testPinnedWindowsCoexistAndLeaveNoData() throws {
        let a = try XCTUnwrap(PinModule.pin(.text("第一段"), overlay: overlay))
        let b = try XCTUnwrap(PinModule.pin(.text("第二段"), overlay: overlay))
        let c = try XCTUnwrap(PinModule.pin(.image(pngData(60, 40)), overlay: overlay))
        XCTAssertEqual(Set(overlay.shownIDs), [a, b, c], "多个并存")
        XCTAssertEqual(tracked.compactMap { $0.properties["kind"] as? String }, ["text", "text", "image"])
        // 窗口在右上角、错开
        let wa = try XCTUnwrap(overlay.windows(a).first), wb = try XCTUnwrap(overlay.windows(b).first)
        XCTAssertNotEqual(wa.frame.origin, wb.frame.origin)
        XCTAssertGreaterThan(wa.frame.midX, screen.visibleFrame.midX); XCTAssertGreaterThan(wa.frame.midY, screen.visibleFrame.midY)
        // 拖动、缩放不记位置：按 id 记位置的存档里没有 pin
        wa.setFrameOrigin(CGPoint(x: 300, y: 300))
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: wa)
        NotificationCenter.default.post(name: NSWindow.didEndLiveResizeNotification, object: wa)
        let store = OverlayFrameStore(defaults: defaults)
        for id in [a, b, c] { XCTAssertNil(store.load(id), "\(id) 不记位置") }
        XCTAssertTrue(defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("overlay.frame.") }.isEmpty)
        // 关一个，别的还在；关掉不留内容
        PinModule.close(b, overlay: overlay)
        XCTAssertEqual(Set(overlay.shownIDs), [a, c])
        XCTAssertNil(PinModule.pinned[b])
        PinModule.closeAll(overlay: overlay)
        XCTAssertTrue(overlay.shownIDs.isEmpty && PinModule.pinned.isEmpty, "重启不恢复：没有任何持久化")
    }

    func testLimitsAndBadInputsExplainThemselves() throws {
        for i in 0..<PinGeometry.maxPins { XCTAssertNotNil(PinModule.pin(.text("第 \(i) 个"), overlay: overlay)) }
        XCTAssertNil(PinModule.pin(.text("多一个"), overlay: overlay))
        XCTAssertEqual(messages.last, L("最多同时钉 %lld 个，先关掉几个", PinGeometry.maxPins))
        PinModule.closeAll(overlay: overlay)
        XCTAssertNil(PinModule.pin(.text("   \n "), overlay: overlay)); XCTAssertEqual(messages.last, L("剪贴板里没有可钉的文字或图片"))
        XCTAssertNil(PinModule.pin(.image(Data("不是图片".utf8)), overlay: overlay)); XCTAssertEqual(messages.last, L("这张图太大或打不开，没法钉"))
        let id = try XCTUnwrap(PinModule.pin(.text(String(repeating: "长", count: PinGeometry.maxText + 500)), overlay: overlay))
        guard case .text(let t)? = PinModule.pinned[id] else { return XCTFail() }
        XCTAssertEqual(t.count, PinGeometry.maxText, "超长的只钉前面一段")
    }

    func testCommandPinsLatestClipOrExplains() {
        let commands = CommandTable()
        PinModule.install(commands: commands)
        let spec = commands.spec(PinModule.commandID)
        XCTAssertNotNil(spec)
        XCTAssertTrue(spec!.canPin && spec!.canBind && spec!.plugin == .pinScreen, "命令可固定、可绑键，属于「钉在屏幕上」插件")
        XCTAssertTrue(commands.panelEntries(plugins: [.pinScreen]).contains { $0.id == PinModule.commandID })
        XCTAssertTrue(commands.panelEntries(plugins: []).isEmpty, "没加载：面板里不出现")
        PinModule.latestClip = { nil }
        PinModule.pinLatest(overlay: overlay)
        XCTAssertEqual(messages.last, L("剪贴板里没有可钉的文字或图片"))
        XCTAssertTrue(overlay.shownIDs.isEmpty)
        PinModule.latestClip = { .text("刚复制的") }
        PinModule.pinLatest(overlay: overlay)
        XCTAssertEqual(overlay.shownIDs.count, 1)
    }

    func testSourceDoesNotStealFocusNorRememberFrames() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/NextStepKit")
        let pin = try String(contentsOf: root.appendingPathComponent("Pins/PinModule.swift"), encoding: .utf8)
        XCTAssertTrue(pin.contains("spec.takesKey = false") && pin.contains("spec.remembersFrame = false"), "不抢焦点、不记位置")
        for banned in ["NSApp.activate", "NSPanel(", "NSPasteboard.general", "Timer.scheduledTimer"] { XCTAssertFalse(pin.contains(banned), banned) }
        let host = try String(contentsOf: root.appendingPathComponent("Foundation/OverlayHost.swift"), encoding: .utf8)
        XCTAssertTrue(host.contains("spec.kind != .passthrough, spec.takesKey") && host.contains("spec.remembersFrame"), "底座里补了 takesKey / remembersFrame")
        // 默认值不变：网站面板等老模块照旧
        let spec = OverlaySpec(id: "x", kind: .interactive, dismissal: .persistent) { EmptyView() }
        XCTAssertTrue(spec.takesKey && spec.remembersFrame && spec.initialFrame == nil)
    }

    func testClipExtrasIncludePinOnlyWhenLoaded() {
        XCTAssertEqual(PinModule.sendOption(loaded: [.pinScreen]).map(\.route), [.extra("pin")])
        XCTAssertTrue(PinModule.sendOption(loaded: []).isEmpty)
    }
}

// MARK: - 插件、新功能清单、遥测、设置搜索

@MainActor
final class Card41WiringTests: XCTestCase {
    func testFivePluginsAreInTheRightCategoriesAndNotDeveloper() {
        for p in ToolPlugin.textGroup { XCTAssertEqual(p.category, .text, p.rawValue) }
        for p in ToolPlugin.screenGroup { XCTAssertEqual(p.category, .image, p.rawValue) }
        for p in ToolPlugin.textGroup + ToolPlugin.screenGroup { XCTAssertFalse(ToolPlugin.developer.contains(p), "\(p.rawValue) 不是开发者小工具"); XCTAssertNil(p.tool) }
        XCTAssertTrue(ToolCategory.populated.contains(.text))
    }

    func testPluginsAreSearchableInSettings() {
        for (word, plugin) in [("繁体", ToolPlugin.chineseConvert), ("拼音", .pinyin), ("密码", .password), ("取色", .colorPick), ("钉住", .pinScreen)] {
            XCTAssertTrue(ToolFilter(query: word).matches(plugin), "小工具页搜「\(word)」找得到 \(plugin.rawValue)")
            XCTAssertTrue(ZapthenSettingsIndex.items.contains { $0.focus == plugin.rawValue && $0.page == .tools && ([$0.title] + $0.aliases).contains { $0.contains(word) } }, "设置搜索里有「\(word)」")
        }
        for (en, plugin) in [("traditional", ToolPlugin.chineseConvert), ("pinyin", .pinyin), ("password", .password), ("eyedropper", .colorPick), ("pin", .pinScreen)] {
            XCTAssertTrue(ToolFilter(query: en).matches(plugin), en)
        }
    }

    func testNewFeatureEntries() {
        let mine = FeatureManifest.all.filter { $0.version == "0.41.0" }
        XCTAssertEqual(Set(mine.map(\.id)), ["text-transform", "color-pick", "pin-screen"])
        XCTAssertEqual(mine.first { $0.id == "text-transform" }?.tryAction, .panel("繁 你好"))
        XCTAssertEqual(mine.first { $0.id == "color-pick" }?.tryAction, .setting(.tools, focus: ToolPlugin.colorPick.rawValue))
        XCTAssertEqual(mine.first { $0.id == "pin-screen" }?.tryAction, .clipList)
        for lang in Localizer.supported {
            Localizer.languageOverride = lang
            for e in FeatureManifest.all.filter({ $0.version == "0.41.0" }) { XCTAssertLessThanOrEqual(e.text.count, lang.hasPrefix("zh") ? 36 : 64, "\(lang) \(e.id)：\(e.text)") }
        }
        Localizer.languageOverride = "zh-Hans"
        XCTAssertTrue(FeatureManifest.markedIDs.isSuperset(of: [ToolPlugin.chineseConvert.rawValue, ToolPlugin.colorPick.rawValue, ToolPlugin.pinScreen.rawValue]))
    }

    func testTelemetryWhitelistAndNoContent() {
        let events: [TelemetryEvent] = TextTransformKind.allCases.map { .textTransform(kind: $0) } + ColorFormat.allCases.map { .colorPick(format: $0) } + PinKind.allCases.map { .pinScreen(kind: $0) }
        for e in events {
            let allowed = TelemetryEvent.allowedKeys[e.name]
            XCTAssertNotNil(allowed, e.name)
            XCTAssertTrue(Set(e.properties.keys).isSubset(of: allowed!), e.name)
        }
        XCTAssertEqual(TelemetryEvent.allowedKeys["text_transform"], ["kind"])
        XCTAssertEqual(TelemetryEvent.allowedKeys["color_pick"], ["format"])
        XCTAssertEqual(TelemetryEvent.allowedKeys["pin_screen"], ["kind"])
        XCTAssertEqual(Set(TextTransformKind.allCases.map(\.rawValue)), ["hant", "hans", "password", "pinyin_tone", "pinyin_plain", "pinyin_initials"])
        XCTAssertEqual(Set(ColorFormat.allCases.map(\.rawValue)), ["hex", "rgb", "hsl", "css", "swift"])
        // 值只可能是上面这些固定词，不会出现文字、颜色值、密码
        for e in events { for v in e.properties.values { XCTAssertTrue(["hant", "hans", "password", "pinyin_tone", "pinyin_plain", "pinyin_initials", "hex", "rgb", "hsl", "css", "swift", "text", "image"].contains(v as? String ?? "")) } }
    }

    func testUsageLinesForEveryPlugin() {
        for p in ToolPlugin.textGroup + ToolPlugin.screenGroup {
            let lines = ToolUsage.lines(for: p)
            XCTAssertFalse(lines.isEmpty, p.rawValue)
            XCTAssertTrue(lines.allSatisfy { !$0.title.isEmpty && !$0.detail.isEmpty })
        }
        XCTAssertEqual(ToolUsage.lines(for: .colorPick).first?.action, .pickColor)
        XCTAssertEqual(ToolUsage.lines(for: .pinScreen).first?.action, .pinClipboard)
        XCTAssertTrue(SettingsBlockRegistry.shared.registeredIDs.contains { $0.hasPrefix("colorPick") }, "设置里登记了展开块")
        XCTAssertEqual(SettingsBlockRegistry.shared.blocks(for: .pinyin, placement: .belowRow, loaded: false).count, 0, "没加载不展开")
        XCTAssertEqual(SettingsBlockRegistry.shared.blocks(for: .pinyin, placement: .belowRow, loaded: true).count, 1)
    }

    func testPrivacyStatementPlacesNothingNew() throws {
        // 全部本机、离线：本卡的三个模块目录里不联网、不开定时器
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/NextStepKit")
        for dir in ["TextTools", "ColorTools", "Pins"] {
            for f in try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent(dir), includingPropertiesForKeys: nil) where f.pathExtension == "swift" {
                let src = try String(contentsOf: f, encoding: .utf8)
                for banned in ["URLSession", "Timer.", "NSPasteboard.general", "NSApp.activate", "CGEvent", "afplay"] { XCTAssertFalse(src.contains(banned), "\(f.lastPathComponent) 不该出现 \(banned)") }
            }
        }
    }
}
