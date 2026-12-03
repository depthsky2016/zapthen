import XCTest
import AppKit
@testable import NextStepKit

/// 0.22.0 卡 22（下）：截图入口与小条、文字识别插件、窗口键盘流、遥测白名单。不碰通用剪贴板、不起截图进程、不弹任何窗口。
@MainActor
final class Card22BTests: XCTestCase {
    let tz = TimeZone(identifier: "Asia/Shanghai")!
    func ctx(_ enabled: Set<ToolPlugin> = Set(ToolPlugin.allCases)) -> ToolContext {
        var c = Calendar(identifier: .gregorian); c.timeZone = tz
        return ToolContext(now: c.date(from: DateComponents(year: 2026, month: 10, day: 29, hour: 12))!, timeZone: tz, rates: .bundled, holidays: .bundled, language: "zh-Hans", enabled: enabled)
    }

    // MARK: 截图

    func testCaptureOutcome() {
        XCTAssertEqual(ScreenshotCapture.outcome(exitStatus: 0, changeCountBefore: 5, changeCountAfter: 6), .captured)
        XCTAssertEqual(ScreenshotCapture.outcome(exitStatus: 0, changeCountBefore: 5, changeCountAfter: 5), .cancelled, "Esc：剪贴板没变")
        XCTAssertEqual(ScreenshotCapture.outcome(exitStatus: 1, changeCountBefore: 5, changeCountAfter: 6), .failed)
        XCTAssertEqual(ScreenshotCapture.arguments, ["-i", "-c", "-x"], "交互框选 + 进剪贴板 + 不出声")
        XCTAssertEqual(ScreenshotCapture.executable, "/usr/sbin/screencapture")
    }

    func testScreenshotFileName() {
        let dir = URL(fileURLWithPath: "/tmp/zapthen-shot-test", isDirectory: true)
        let now = Date(timeIntervalSince1970: 1_793_277_000)
        let a = ScreenshotCapture.fileURL(in: dir, now: now, exists: { _ in false })
        XCTAssertTrue(a.lastPathComponent.hasPrefix("Zapthen-截图-") && a.pathExtension == "png", a.lastPathComponent)
        let b = ScreenshotCapture.fileURL(in: dir, now: now, exists: { $0 == a })
        XCTAssertNotEqual(a, b); XCTAssertTrue(b.lastPathComponent.contains(" 2."), "重名加序号，不覆盖")
    }

    func testScreenshotBarActions() {
        XCTAssertEqual(ScreenshotBarAction.available(ocrLoaded: true), [.recognizeText, .saveNote, .saveFile])
        XCTAssertEqual(ScreenshotBarAction.available(ocrLoaded: false), [.saveNote, .saveFile], "没加载文字识别：小条上只有两个动作")
        XCTAssertEqual(ScreenshotBarAction.recognizeText.label, "识别文字"); XCTAssertEqual(ScreenshotBarAction.saveNote.label, "记成笔记"); XCTAssertEqual(ScreenshotBarAction.saveFile.label, "存成文件")
        XCTAssertEqual(Set(ScreenshotBarAction.allCases.map(\.rawValue)).count, 3)
    }

    func testScreenshotSettingsDefaultOff() {
        let name = "zapthen.c22.shot.\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: name)!
        defer { suite.removePersistentDomain(forName: name) }
        let bar = BarSettings(defaults: suite)
        XCTAssertFalse(bar.screenshotEnabled, "默认关"); XCTAssertNil(bar.screenshotHotkey, "快捷键默认不占用")
        bar.screenshotEnabled = true
        bar.screenshotHotkey = HotKeySpec(keyCode: 0, modifiers: HotKeySpec.option | HotKeySpec.shift)
        XCTAssertEqual(BarSettings(defaults: suite).screenshotHotkey?.display, "⌥⇧A")
        bar.screenshotHotkey = nil
        XCTAssertNil(BarSettings(defaults: suite).screenshotHotkey)
        XCTAssertTrue(PermissionsModel.needed(config: ActionConfig.default, expandOn: false, screenshotOn: true).contains(.screenRecording))
        XCTAssertFalse(PermissionsModel.needed(config: ActionConfig.default, expandOn: false).contains(.screenRecording))
    }

    func testPasteListFirstRow() {
        let off = ClipListModel(historyEnabled: true, currentPreview: "hi")
        XCTAssertFalse(off.rows.contains { $0.kind == .screenshot })
        let on = ClipListModel(historyEnabled: true, currentPreview: "hi", screenshotEnabled: true)
        XCTAssertEqual(on.rows.first?.kind, .screenshot); XCTAssertEqual(on.rows.first?.title, "截一张贴进来")
        XCTAssertEqual(on.rows[on.highlighted].kind, .current, "默认高亮仍是「粘贴」，直接回车的人还是贴剪贴板")
        XCTAssertNil(on.rows.first?.digit)
        var chosen: [ClipRow.Kind] = []
        on.onChoose = { r, _ in chosen.append(r.kind) }
        on.choose(index: 0)
        XCTAssertEqual(chosen, [.screenshot])
    }

    func testPanelRowsForScreenshotAndOCR() {
        func rows(_ q: String, shot: Bool, enabled: Set<ToolPlugin>, hasImage: Bool = false) -> [SearchRow] {
            var s = PanelSearchSources(toolContext: ctx(enabled)); s.screenshotEnabled = shot; s.clipboardHasImage = hasImage
            return PanelSearch.run(query: q, sources: s)
        }
        XCTAssertTrue(rows("截图", shot: true, enabled: []).contains { $0.command == .screenshot })
        XCTAssertFalse(rows("截图", shot: false, enabled: []).contains { $0.command == .screenshot }, "设置里没打开：不出现")
        XCTAssertTrue(rows("screenshot", shot: true, enabled: []).contains { $0.command == .screenshot })
        let ocr = rows("识别文字", shot: false, enabled: [.ocr], hasImage: true).first { $0.command == .recognizeClipboardText }
        XCTAssertEqual(ocr?.detail, "识别剪贴板里那张图上的字")
        XCTAssertEqual(rows("识别文字", shot: false, enabled: [.ocr]).first { $0.command == .recognizeClipboardText }?.detail, "剪贴板里还没有图片，先截一张或复制一张")
        XCTAssertFalse(rows("识别文字", shot: false, enabled: []).contains { $0.command == .recognizeClipboardText }, "没加载插件：以任何形式都不出现")
        XCTAssertFalse(rows("文字识别", shot: true, enabled: [.fx]).contains { $0.command == .recognizeClipboardText })
    }

    func testEntryRowsForFinderImages() {
        func rows(ocr: Bool, tools: Bool) -> [EntryRow.Command] {
            var i = EntryInputs(imagePaths: ["/tmp/a.png"]); i.ocrEnabled = ocr; i.imageToolsEnabled = tools
            return EntryModel(i).sections.flatMap(\.rows).map(\.command)
        }
        XCTAssertTrue(rows(ocr: true, tools: false).contains(.imageText)); XCTAssertFalse(rows(ocr: true, tools: false).contains(.imageTool(.compress)), "只加载文字识别：没有压缩那几行")
        XCTAssertTrue(rows(ocr: false, tools: true).contains(.imageTool(.compress))); XCTAssertFalse(rows(ocr: false, tools: true).contains(.imageText))
        XCTAssertTrue(rows(ocr: true, tools: true).contains(.imageText) && rows(ocr: true, tools: true).contains(.imageResizeCustom))
    }

    func testOCRPluginIsOptInAndDiscoverable() {
        XCTAssertEqual(ToolPlugin.ocr.title, "文字识别"); XCTAssertNil(ToolPlugin.ocr.tool)
        XCTAssertTrue(ToolPlugin.imageGroup.contains(.ocr)); XCTAssertFalse(ToolPlugin.developer.contains(.ocr))
        XCTAssertFalse(ToolPluginStore(defaults: UserDefaults(suiteName: "zapthen.c22.ocr.\(UUID().uuidString)")!).isEnabled(.ocr), "默认不加载")
        XCTAssertTrue(ZapthenSettingsIndex.items.contains { $0.title == "文字识别" && $0.focus == "ocr" }, "设置搜索里能找到")
        XCTAssertTrue(ZapthenSettingsIndex.items.contains { $0.title == "截图" && $0.page == .clipboard })
        XCTAssertEqual(ToolPlugin.ocr.tryQuery, "识别文字", "「小工具」页里文字识别那行有「试试」")
    }

    /// 把英文和中文画进一张图，再走 Vision 识别（离线、本机）
    func testRecognizeRenderedText() async throws {
        let size = NSSize(width: 640, height: 160)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill(); NSRect(origin: .zero, size: size).fill()
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 48), .foregroundColor: NSColor.black]
        NSAttributedString(string: "Hello Zapthen", attributes: attrs).draw(at: NSPoint(x: 20, y: 90))
        NSAttributedString(string: "文字识别测试", attributes: attrs).draw(at: NSPoint(x: 20, y: 20))
        NSGraphicsContext.restoreGraphicsState()
        let cg = try XCTUnwrap(rep.cgImage)
        let r = await ImageText.recognizeResult(cg)
        XCTAssertTrue(r.ok)
        XCTAssertTrue(r.text.contains("Hello"), r.text)
        XCTAssertTrue(r.text.contains("识别") || r.text.contains("测试"), r.text)
        XCTAssertEqual(ImageText.combine([("a.png", "一"), ("b.png", "")]), "一", "只有一张有字：原样")
        XCTAssertEqual(ImageText.combine([("a.png", "一"), ("b.png", "二")]), "a.png\n一\n\nb.png\n二")
    }

    // MARK: H6 窗口键盘流

    func testWindowKeyMap() {
        func a(_ code: UInt16, _ ch: String? = nil, cmd: Bool = false, shift: Bool = false, sel: Bool = false, composing: Bool = false) -> ToolsWindowKey? {
            ToolsWindowKeys.action(keyCode: code, characters: ch, command: cmd, option: false, control: false, shift: shift, textSelection: sel, composing: composing)
        }
        XCTAssertEqual(a(53), .close); XCTAssertEqual(a(8, "c", cmd: true), .copy); XCTAssertNil(a(8, "c", cmd: true, sel: true), "文本里有选区：⌘C 还给系统")
        XCTAssertEqual(a(36, cmd: true), .pasteBack); XCTAssertEqual(a(3, "f", cmd: true), .focusFilter)
        XCTAssertEqual(a(18, "1", cmd: true), .select(0)); XCTAssertEqual(a(25, "9", cmd: true), .select(8)); XCTAssertNil(a(29, "0", cmd: true))
        XCTAssertNil(a(8, "c", cmd: false)); XCTAssertNil(a(36)); XCTAssertNil(a(53, composing: true), "输入法组字中不处理")
        XCTAssertNil(a(18, "1", cmd: true, shift: true))
    }

    func testWindowModelKeyActions() {
        let name = "zapthen.c22.keys.\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: name)!
        defer { suite.removePersistentDomain(forName: name) }
        let ps = ToolPluginStore(defaults: suite); ps.set(.fx, true); ps.set(.mortgage, true); ps.set(.rmb, true)
        let m = ToolsWindowModel(store: ToolsPrefsStore(defaults: suite), calc: CalcPadModel(store: CalcPadStore(defaults: suite), initialText: ""), plugins: ToolPluginsModel(store: ps), context: { self.ctx() })
        var copied: [String] = [], pasted: [String] = [], closed = 0
        m.onCopy = { copied.append($0) }; m.onPasteBack = { pasted.append($0) }; m.onClose = { closed += 1 }
        XCTAssertTrue(m.perform(.select(1))); XCTAssertEqual(m.selected, .mortgage)
        XCTAssertFalse(m.perform(.select(7)), "没有第 8 个")
        XCTAssertTrue(m.perform(.select(0))); XCTAssertEqual(m.selected, .fx)
        XCTAssertTrue(m.perform(.copy)); XCTAssertEqual(copied.count, 1); XCTAssertFalse(copied[0].contains("CNY"), "⌘C：纯数字")
        XCTAssertTrue(m.perform(.pasteBack)); XCTAssertEqual(pasted, copied)
        m.select(.calc)
        XCTAssertFalse(m.perform(.copy), "自由计算没有答案，⌘C 不吞")
        // 过滤
        m.filter = "汇率"; XCTAssertEqual(m.filteredOrder, [.fx])
        m.filter = "fd"; XCTAssertEqual(m.filteredOrder, [.mortgage], "拼音首字母")
        m.filter = "zzzz"; XCTAssertTrue(m.filteredOrder.isEmpty)
        m.filter = ""; XCTAssertEqual(m.filteredOrder, m.visibleOrder)
        let tick = m.focusFilterTick; XCTAssertTrue(m.perform(.focusFilter)); XCTAssertEqual(m.focusFilterTick, tick + 1)
        m.filter = "汇"; XCTAssertTrue(m.perform(.close)); XCTAssertEqual(m.filter, "", "Esc 先清过滤"); XCTAssertEqual(closed, 0)
        XCTAssertTrue(m.perform(.close)); XCTAssertEqual(closed, 1)
        // 复制整张表
        m.select(.mortgage)
        XCTAssertTrue(m.hasTable); m.copyTable()
        XCTAssertTrue(copied.last?.hasPrefix("期数\t还款") == true)
    }

    // MARK: 遥测

    func testNewTelemetryCarriesNoText() {
        let miss = TelemetryEvent.toolParseMiss(tool: .mortgage, shape: ToolParser.shape(of: "房贷 300 30年"))
        XCTAssertEqual(miss.name, "tool_parse_miss"); XCTAssertEqual(miss.properties as? [String: String], ["tool": "mortgage", "shape": "keyword_number"])
        XCTAssertEqual(ToolParser.shape(of: "300 30"), .bareNumber); XCTAssertEqual(ToolParser.shape(of: "房贷"), .keywordOnly)
        XCTAssertEqual(ToolParser.shape(of: "帮我算一下我这套房子首付三成剩下的贷款三十年月供大概是多少钱"), .sentence)
        let shot = TelemetryEvent.screenshotTaken(via: .pasteList)
        XCTAssertEqual(shot.name, "screenshot_taken"); XCTAssertEqual(shot.properties as? [String: String], ["via": "paste_list"])
        let ocr = TelemetryEvent.ocrRun(source: .finder, result: .fail)
        XCTAssertEqual(ocr.name, "ocr_run"); XCTAssertEqual(ocr.properties as? [String: String], ["source": "finder", "result": "fail"])
        for e in [miss, shot, ocr] { XCTAssertTrue(Set(e.properties.keys).isSubset(of: TelemetryEvent.allowedKeys[e.name]!)) }
        // 原文不会出现在任何属性里
        let raw = "房贷 3456789 30年"
        for v in TelemetryEvent.toolParseMiss(tool: .mortgage, shape: ToolParser.shape(of: raw)).properties.values { XCTAssertFalse("\(v)".contains("3456789")) }
        XCTAssertEqual(TelemetryEvent.settingChange(field: .screenshot, value: "on").properties["value"] as? String, "on")
    }
}
