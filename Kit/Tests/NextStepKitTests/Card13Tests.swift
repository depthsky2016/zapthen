import XCTest
@testable import NextStepKit

/// 卡 13（0.14.0）：鼠标下「有没有字」的白名单、⌥空格叫出面板的状态逻辑、位置、选中文字区、遥测白名单。纯逻辑，不读写系统通用剪贴板。
@MainActor
final class Card13Tests: XCTestCase {
    // MARK: 白名单

    func testDesktopContainerWithDescriptionIsNotText() {
        // 0.13.0 的现场：访达桌面是 AXScrollArea，描述「桌面」
        XCTAssertEqual(PointTextPolicy.decide(role: "AXScrollArea", value: nil, title: nil, description: "桌面"), .nothing)
        XCTAssertEqual(PointTextPolicy.decide(role: "AXGroup", value: nil, title: "分组标题", description: "说明"), .nothing)
        for role in ["AXList", "AXOutline", "AXTable", "AXBrowser", "AXSplitGroup", "AXLayoutArea", "AXWebArea", "AXTabGroup", "AXSheet", "AXRow"] {
            XCTAssertEqual(PointTextPolicy.decide(role: role, value: nil, title: "标题", description: "描述"), .nothing, role)
        }
        XCTAssertEqual(PointTextPolicy.decide(role: "AXSomethingNew", value: nil, title: nil, description: "说明文字"), .nothing, "没列出的未知角色只认 AXValue")
        XCTAssertEqual(PointTextPolicy.decide(role: nil, value: nil, title: "标题", description: "描述"), .nothing)
    }

    func testContainersStillAcceptStringValue() {
        XCTAssertEqual(PointTextPolicy.decide(role: "AXWebArea", value: "  网页正文 ", title: "网页标题", description: nil), .text("网页正文"))
        XCTAssertEqual(PointTextPolicy.decide(role: "AXGroup", value: "有值的分组", title: nil, description: nil), .text("有值的分组"))
    }

    func testLabelRolesUseValueThenTitleThenDescription() {
        XCTAssertEqual(PointTextPolicy.decide(role: "AXStaticText", value: "一段文字", title: "t", description: "d"), .text("一段文字"))
        XCTAssertEqual(PointTextPolicy.decide(role: "AXButton", value: nil, title: "按钮名", description: "d"), .text("按钮名"))
        XCTAssertEqual(PointTextPolicy.decide(role: "AXLink", value: nil, title: nil, description: "链接描述"), .text("链接描述"))
        for role in ["AXHeading", "AXCell", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXTextArea"] {
            XCTAssertEqual(PointTextPolicy.decide(role: role, value: nil, title: "名字", description: nil), .text("名字"), role)
        }
    }

    func testImageOnlyTrustsDescription() {
        XCTAssertEqual(PointTextPolicy.decide(role: "AXImage", value: "忽略", title: "忽略", description: "图片说明"), .text("图片说明"))
        XCTAssertEqual(PointTextPolicy.decide(role: "AXImage", value: "忽略", title: "忽略", description: nil), .nothing)
    }

    func testBlankAndOverlongAreNothing() {
        XCTAssertEqual(PointTextPolicy.decide(role: "AXStaticText", value: "  \n ", title: " ", description: ""), .nothing)
        XCTAssertEqual(PointTextPolicy.decide(role: "AXStaticText", value: String(repeating: "字", count: 20_001), title: nil, description: nil), .nothing)
        XCTAssertEqual(PointTextPolicy.decide(role: "AXStaticText", value: String(repeating: "字", count: 20_000), title: nil, description: nil),
                       .text(String(repeating: "字", count: 20_000)))
        XCTAssertEqual(PointTextPolicy.decide(role: "AXStaticText", value: String(repeating: "字", count: 20_001), title: "短标题", description: nil), .text("短标题"),
                       "过长的值不挡后面的标题")
    }

    // MARK: 快捷键状态

    func testPressTogglesOnlyTheHomePanel() {
        XCTAssertEqual(PanelHotkey.pressAction(panelVisible: false, homePanel: false), .show)
        XCTAssertEqual(PanelHotkey.pressAction(panelVisible: true, homePanel: true), .dismiss, "面板已显示再按 = 收起")
        XCTAssertEqual(PanelHotkey.pressAction(panelVisible: true, homePanel: false), .show, "开着的是别的面板（粘贴列表等）：换成随手面板")
    }

    func testRegistrationPlanAndResult() {
        let spec = HotKeySpec.panelDefault
        XCTAssertTrue(PanelHotkey.shouldRegister(enabled: true, spec: spec, others: [.default, .clipDefault]))
        XCTAssertFalse(PanelHotkey.shouldRegister(enabled: false, spec: spec, others: []))
        XCTAssertFalse(PanelHotkey.shouldRegister(enabled: true, spec: spec, others: [spec]), "和另外两个快捷键撞了不登记")
        XCTAssertFalse(PanelHotkey.shouldRegister(enabled: true, spec: HotKeySpec(keyCode: 49, modifiers: 0), others: []), "不带修饰键会吃掉正常打字")
        XCTAssertEqual(PanelHotkey.result(enabled: false, attempted: false, succeeded: false), .off)
        XCTAssertEqual(PanelHotkey.result(enabled: true, attempted: true, succeeded: true), .registered)
        XCTAssertEqual(PanelHotkey.result(enabled: true, attempted: true, succeeded: false), .failed)
        XCTAssertEqual(PanelHotkey.result(enabled: true, attempted: false, succeeded: false), .failed)
    }

    func testNoteIsNeutralAndOnlyOnFailure() {
        Localizer.languageOverride = "zh-Hans"
        defer { Localizer.languageOverride = "zh-Hans" }
        XCTAssertEqual(HotKeySpec.panelDefault.display, "⌥空格")
        XCTAssertNil(PanelHotkey.note(result: .off))
        XCTAssertNil(PanelHotkey.note(result: .registered))
        let failed = PanelHotkey.note(result: .failed)
        XCTAssertEqual(failed, "快捷键未生效，换一个试试")
        XCTAssertFalse(failed?.contains("uTools") ?? true, "不提别的 App")
        Localizer.languageOverride = "en"
        XCTAssertEqual(PanelHotkey.note(result: .failed), "The shortcut didn’t take effect. Try a different one.")
    }

    func testBarSettingsDefaultsAndRoundTrip() {
        let name = "nextstep-card13-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        let s = BarSettings(defaults: d)
        XCTAssertTrue(s.panelHotkeyEnabled, "默认开")
        XCTAssertEqual(s.panelHotkey, .panelDefault)
        XCTAssertEqual(s.panelHotkey.keyCode, 49)
        XCTAssertEqual(s.panelHotkey.modifiers, HotKeySpec.option)
        s.panelHotkeyEnabled = false
        s.panelHotkey = HotKeySpec(keyCode: 49, modifiers: HotKeySpec.control | HotKeySpec.option)
        let again = BarSettings(defaults: d)
        XCTAssertFalse(again.panelHotkeyEnabled)
        XCTAssertEqual(again.panelHotkey.display, "⌃⌥空格")
        XCTAssertEqual(PanelHotkey.comboBucket(.panelDefault), "default")
        XCTAssertEqual(PanelHotkey.comboBucket(again.panelHotkey), "custom")
    }

    // MARK: 位置

    func testTopThirdPlacement() {
        let v = NSRect(x: 100, y: 50, width: 1500, height: 900)          // 可见区域（Cocoa，原点左下）
        let size = NSSize(width: 420, height: 300)
        let p = PanelPlacement.topThirdOrigin(size: size, visibleFrame: v)
        XCTAssertEqual(p.x + size.width / 2, v.midX, accuracy: 0.5, "水平居中")
        // 内容顶边（去掉阴影边距）在可见区域自上往下三分之一处
        XCTAssertEqual(p.y + size.height - PanelMetrics.shadowInset, v.maxY - v.height / 3, accuracy: 0.5)
        // 很矮的屏幕：不掉出可见区域底边
        let tiny = PanelPlacement.topThirdOrigin(size: NSSize(width: 420, height: 800), visibleFrame: NSRect(x: 0, y: 0, width: 1000, height: 600))
        XCTAssertGreaterThanOrEqual(tiny.y, -PanelMetrics.shadowInset + 4)
    }

    // MARK: 选中的文字区

    private func model(selection: String?, actions: [ActionID] = [.translate, .ask, .flomo, .copy, .google],
                       clip: EntryInputs.Clipboard? = nil) -> EntryModel {
        EntryModel(EntryInputs(clipboard: clip, clipActions: [.copy], selection: selection, selectionActions: actions), now: Date(timeIntervalSince1970: 1_800_000_000))
    }

    func testSelectionSectionComesFirstWithSameActionsAsBar() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let m = model(selection: "示例选中的一段文字", clip: .init(text: "刚复制的", changedAt: now))
        XCTAssertEqual(m.sections.first?.label, L("选中的文字"))
        XCTAssertEqual(m.sections.first?.preview, "示例选中的一段文字")
        XCTAssertEqual(m.rows.prefix(4).map(\.command), [.selectionAction(.translate), .selectionAction(.ask), .selectionAction(.flomo), .selectionAction(.copy)])
        XCTAssertEqual(m.rows[4].command, .selectionMore, "超过 4 个收进「更多动作」")
        XCTAssertTrue(m.rows.dropFirst(5).first?.zone == .clip, "刚复制的排在选中的文字之后")
        XCTAssertTrue(m.hasSelection)
        XCTAssertEqual(m.rows.compactMap(\.digit).prefix(3), [1, 2, 3], "数字直选从选中区开始编号")
    }

    func testNoSelectionMeansNoSection() {
        XCTAssertFalse(model(selection: nil).hasSelection)
        XCTAssertFalse(model(selection: "  \n ").hasSelection)
        XCTAssertTrue(model(selection: nil).rows.isEmpty)
    }

    // MARK: 遥测

    func testHotkeyTelemetryIsEnumsOnly() {
        for r in [PanelHotkey.Registration.registered, .failed, .off] {
            let p = TelemetryEvent.hotkey(result: r, combo: "default").properties
            XCTAssertEqual(Set(p.keys), ["result", "combo"])
            XCTAssertEqual(p["result"] as? String, r.rawValue)
        }
        XCTAssertEqual(TelemetryEvent.hotkey(result: .registered, combo: "⌃⌥N").properties["combo"] as? String, "other", "具体组合键不进遥测")
        XCTAssertEqual(TelemetryEvent.allowedKeys["hotkey"], ["result", "combo"])
        XCTAssertEqual(TelemetryEvent.entryShown(via: .hotkey, clip: true, page: .web, pinned: 0).properties["via"] as? String, "hotkey")
        XCTAssertEqual(TelemetryEvent.panelSearch(inputLength: 3, kind: .app, rank: 1, commandDigit: false, via: .hotkey).properties["via"] as? String, "hotkey")
        XCTAssertEqual(TelemetryEvent.panelSearch(inputLength: 3, kind: .app, rank: 1, commandDigit: false).properties["via"] as? String, "right")
        XCTAssertEqual(TelemetryEvent.settingChange(field: .panelHotkey, value: "off").properties["value"] as? String, "off")
        XCTAssertEqual(TelemetryEvent.settingChange(field: .panelHotkey, value: "⌥空格").properties["value"] as? String, "other")
        XCTAssertEqual(TelemetryEvent.entryChosen(zone: .selection, rank: 2).properties["zone"] as? String, "selection")
    }
}
