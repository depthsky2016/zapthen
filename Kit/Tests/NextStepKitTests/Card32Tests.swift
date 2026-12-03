import XCTest
@testable import NextStepKit
@testable import ItemsCore

/// 0.32.0（卡 32）：剪贴板随处可达 + 发送。纯逻辑：路由、首页剪贴板行、发送选项、聊天 App 候选、发送步骤（没有回车）、
/// 合并、多选、拖出、遥测、场景提示、两个顺手修（提醒列表、设置路径）、出处修复（G）。
/// 不碰系统剪贴板，不真的发给任何 App。
@MainActor
final class Card32Tests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let a = ChatTarget(bundleID: "test.chat.a", name: "示例聊天 A")
    private let b = ChatTarget(bundleID: "test.chat.b", name: "示例聊天 B")
    private let c = ChatTarget(bundleID: "test.chat.c", name: "示例聊天 C")
    private let d = ChatTarget(bundleID: "test.chat.d", name: "示例聊天 D")

    override func setUp() { Localizer.languageOverride = "zh-Hans" }

    // MARK: 在不在输入框：长按路由与面板用同一个结果

    func testAllowsPasteOnlyForTheEditableRoute() {
        for r in [PressRoute.ignored, .files, .selectionActions, .copyText, .link, .entryPanel] { XCTAssertFalse(PressRouter.allowsPaste(r), "\(r)") }
        XCTAssertTrue(PressRouter.allowsPaste(.editableList))
        // 长按：输入框 → 粘贴列表 → 能贴；没字的空白处 → 随手面板 → 不能贴
        XCTAssertTrue(PressRouter.allowsPaste(PressRouter.route(PressContext(frontApp: "x", target: .editable))))
        XCTAssertFalse(PressRouter.allowsPaste(PressRouter.route(PressContext(frontApp: "x", target: .nothing))))
        // 快捷键叫出时折算成同一套路线
        XCTAssertTrue(PressRouter.allowsPaste(PressRouter.routeForHotkey(frontApp: "x", focusEditable: true)))
        XCTAssertFalse(PressRouter.allowsPaste(PressRouter.routeForHotkey(frontApp: "x", focusEditable: false)))
        XCTAssertFalse(PressRouter.allowsPaste(PressRouter.routeForHotkey(frontApp: PressRouter.finderID, focusEditable: false, fileCount: 2)))
    }

    // MARK: 首页剪贴板那一行

    private func entry(text: String? = "示例文字", image: EntryInputs.Clipboard.Image? = nil, inField: Bool?, recent: Int = 3, chats: [ChatTarget]? = nil, qr: Bool = true) -> EntryModel {
        var inputs = EntryInputs(clipboard: .init(text: text, changedAt: now, image: image), clipActions: [.translate, .ask, .flomo, .copy, .google], pinned: [])
        if let inField {
            inputs.clipSend = ClipSendConfig(inField: inField, chats: chats ?? [a, b, c], qrEnabled: qr,
                                             recent: (0..<recent).map { RecentClipItem(id: Int64($0 + 1), title: "第 \($0 + 1) 条", detail: "刚刚", isImage: false) })
        }
        return EntryModel(inputs, now: now)
    }

    func testOutsideFieldTextDefaultsToSendThenCopy() {
        let m = entry(inField: false)
        let acts = m.lines[0].actions
        XCTAssertEqual(acts[0].command, .clipSend(.current(.text)))
        XCTAssertEqual(acts[1].command, .clipCopy(.current(.text)))
        XCTAssertEqual(m.lines[0].actionName, L("发送…"))
        XCTAssertFalse(acts.contains { $0.command == .clipAction(.copy) }, "「复制」不重复出现")
        XCTAssertTrue(acts.contains { $0.command == .clipAction(.translate) }, "其余动作照旧")
        XCTAssertFalse(acts.contains { $0.command == .pasteClipImage })
    }

    func testInFieldTextKeepsItsDefaultAndGainsSend() {
        let m = entry(inField: true)
        XCTAssertEqual(m.lines[0].primary.command, .clipAction(.translate), "输入框里默认动作不变")
        XCTAssertTrue(m.lines[0].actions.contains { $0.command == .clipSend(.current(.text)) })
        XCTAssertEqual(m.rows.prefix(4).map(\.command), [.clipAction(.translate), .clipAction(.ask), .clipAction(.flomo), .clipAction(.copy)], "前四个动作位置不动")
    }

    func testImageClipDefaultsAndDragRow() {
        let img = EntryInputs.Clipboard.Image(thumbPath: nil, size: "640×480", filePath: "/tmp/none.png")
        let out = entry(text: nil, image: img, inField: false)
        XCTAssertEqual(out.lines[0].actions.prefix(2).map(\.command), [.clipSend(.current(.image)), .clipDrag(.current(.image))], "别处：默认发送，次选拖出，没有「粘贴这张图」")
        XCTAssertFalse(out.lines[0].actions.contains { $0.command == .pasteClipImage })
        let inField = entry(text: nil, image: img, inField: true)
        XCTAssertEqual(inField.lines[0].primary.command, .pasteClipImage, "输入框里仍是粘贴这张图")
        XCTAssertEqual(inField.lines[0].actions.prefix(3).map(\.command), [.pasteClipImage, .clipSend(.current(.image)), .clipDrag(.current(.image))])
        // 原图文件没了就不给「拖出」
        let noFile = entry(text: nil, image: .init(thumbPath: nil, size: "1×1"), inField: false)
        XCTAssertFalse(noFile.lines[0].actions.contains { if case .clipDrag = $0.command { true } else { false } })
    }

    func testLegacyBehaviourWithoutSendConfig() {
        let m = entry(inField: nil)
        XCTAssertEqual(m.lines[0].primary.command, .clipAction(.translate))
        XCTAssertFalse(m.lines[0].actions.contains { if case .clipSend = $0.command { true } else { false } })
        XCTAssertEqual(m.rows.count, 5, "没有发送材料时一行不多")
    }

    func testExpandedLineHasRecentNineAndOpenListAndStaysWithinSixLines() {
        let m = entry(inField: false, recent: 12)
        let recents = m.lines[0].actions.filter { if case .clipRecent = $0.command { true } else { false } }
        XCTAssertEqual(recents.count, 9, "最近 9 条")
        XCTAssertEqual(m.lines[0].actions.last?.command, .clipOpenList)
        XCTAssertEqual(m.lines[0].actions.last?.title, L("打开粘贴列表"))
        XCTAssertLessThanOrEqual(m.lines.count, HomeLayout.lineLimit, "首页行数预算不变")
        XCTAssertTrue(m.rows.allSatisfy { if case .clipRecent = $0.command { false } else { true } }, "最近 9 条只在首页展开里，不进搜索用的 rows")
    }

    // MARK: 「发送…」展开

    func testSendExpandsToChatsShareAndQR() {
        let m = entry(inField: false)
        var chosen: [EntryRow] = []
        m.onChoose = { r, _ in chosen.append(r) }
        m.homeChooseHighlighted()                        // 回车 = 发送…
        XCTAssertTrue(chosen.isEmpty, "「发送…」在模型里展开，不转给 App")
        XCTAssertEqual(m.expanded, 0)
        let opts = m.actions(of: m.lines[0])
        XCTAssertEqual(opts.map(\.title), [L("发到 %@", a.name), L("发到 %@", b.name), L("发到 %@", c.name), L("系统共享…"), L("生成二维码，手机扫")])
        XCTAssertEqual(opts[0].appBundleID, a.bundleID)
        XCTAssertEqual(m.cursor, .action(line: 0, index: 0))
        m.homeMove(1)
        m.homeChooseHighlighted()
        XCTAssertEqual(chosen.last?.command, .clipSendTo(.chat(bundleID: b.bundleID), .current(.text)))
        // ← / Esc：先退回动作列表，再收起
        XCTAssertTrue(m.homeCollapse())
        XCTAssertNotNil(m.expanded)
        XCTAssertNil(m.sending)
        XCTAssertTrue(m.homeCollapse())
        XCTAssertNil(m.expanded)
    }

    func testSendOptionsRules() {
        let text = SendOptions.build(payload: .current(.text), chats: [a, b, c, d], qrEnabled: true)
        XCTAssertEqual(text.count, 5, "聊天 App 最多 3 个 + 系统共享 + 二维码")
        XCTAssertEqual(text.map(\.route).suffix(2), [.share, .qr])
        XCTAssertFalse(SendOptions.build(payload: .current(.text), chats: [a], qrEnabled: false).contains { $0.route == .qr }, "二维码小工具没加载就不出现")
        XCTAssertFalse(SendOptions.build(payload: .current(.image), chats: [a], qrEnabled: true).contains { $0.route == .qr }, "图片不出二维码")
        XCTAssertTrue(SendOptions.build(payload: .current(.url), chats: [a], qrEnabled: true).contains { $0.route == .qr })
        XCTAssertFalse(SendOptions.build(payload: .history(ids: [1, 2], kind: .text), chats: [a], qrEnabled: true).contains { $0.route == .qr }, "多条不出二维码")
        let multiImages = SendOptions.build(payload: .history(ids: [1, 2], kind: .image), chats: [a, b], qrEnabled: true)
        XCTAssertEqual(multiImages.map(\.route), [.share], "多张图剪贴板放不下：不给聊天 App，只给系统共享")
        XCTAssertEqual(SendOptions.build(payload: .current(.text), chats: [], qrEnabled: false).map(\.route), [.share], "没有最近用过的聊天 App 也有系统共享")
    }

    func testRecentRowEnterInFieldPastesOutsideFieldOpensSend() {
        var seen: [EntryRow] = []
        let field = entry(inField: true)
        field.onChoose = { r, _ in seen.append(r) }
        field.homeExpand()
        let idx = field.lines[0].actions.firstIndex { if case .clipRecent = $0.command { true } else { false } }!
        field.cursor = .action(line: 0, index: idx)
        field.homeChooseHighlighted()
        XCTAssertEqual(seen.last?.command, .clipRecent(id: 1, isImage: false), "输入框里回车 = 贴这一条")
        let out = entry(inField: false)
        var outSeen: [EntryRow] = []
        out.onChoose = { r, _ in outSeen.append(r) }
        out.homeExpand()
        let idx2 = out.lines[0].actions.firstIndex { if case .clipRecent = $0.command { true } else { false } }!
        out.cursor = .action(line: 0, index: idx2)
        out.homeChooseHighlighted()
        XCTAssertTrue(outSeen.isEmpty)
        XCTAssertEqual(out.sending?.payload, .history(ids: [1], kind: .text), "别处回车 = 展开这一条的发送…")
    }

    func testOpenClipSendCommand() {
        let m = entry(inField: false)
        XCTAssertTrue(m.openClipSend())
        XCTAssertNotNil(m.sending)
        XCTAssertFalse(EntryModel(EntryInputs(), now: now).openClipSend(), "没有剪贴板那一行就不展开")
        var s = PanelSearchSources()
        s.clipSendAvailable = true
        let rows = PanelSearch.run(query: "发给", sources: s)
        XCTAssertTrue(rows.contains { $0.command == .clipSendOpen })
        XCTAssertTrue(PanelSearch.run(query: "send", sources: s).contains { $0.command == .clipSendOpen })
        s.clipSendAvailable = false
        XCTAssertFalse(PanelSearch.run(query: "发送", sources: s).contains { $0.command == .clipSendOpen }, "没有可发送的东西就不出现")
    }

    // MARK: 最近用过的聊天 App

    func testChatAppCatalogDataFile() {
        let ids = ChatAppCatalog.bundleIDs
        XCTAssertGreaterThanOrEqual(ids.count, 9)
        XCTAssertEqual(Set(ids).count, ids.count)
        for id in ids { XCTAssertTrue(id.contains(".") && !id.contains(" "), "数据文件里只放 bundle id：\(id)") }
    }

    func testChatTargetsAreRecentInstalledAndCappedAtThree() {
        let catalog = ["t.a", "t.b", "t.c", "t.d", "t.e"]
        func ev(_ b: String, _ ago: TimeInterval, kind: AppUsageEvent.Kind = .front) -> AppUsageEvent { AppUsageEvent(bundle: b, kind: kind, at: now.addingTimeInterval(-ago)) }
        let events = [ev("t.a", 5000), ev("t.b", 100), ev("t.c", 4000), ev("t.d", 10), ev("t.e", 20), ev("t.x", 1), ev("t.a", 3000), ev("t.b", 60, kind: .panelOpen)]
        let got = ChatAppCatalog.targets(events: events, catalog: catalog, now: now, isInstalled: { $0 != "t.e" }, displayName: { "名-\($0)" })
        XCTAssertEqual(got.map(\.bundleID), ["t.d", "t.b", "t.a"], "最近的在前、没装的跳过、不在名单里的不要、最多 3 个；panelOpen 不算")
        XCTAssertEqual(got.first?.name, "名-t.d", "名字来自运行时读到的 App 名")
        XCTAssertTrue(ChatAppCatalog.targets(events: [], catalog: catalog, now: now, isInstalled: { _ in true }, displayName: { $0 }).isEmpty)
        let old = [ev("t.a", RecentAppRanker.window + 10)]
        XCTAssertTrue(ChatAppCatalog.targets(events: old, catalog: catalog, now: now, isInstalled: { _ in true }, displayName: { $0 }).isEmpty, "太久以前的不算")
        XCTAssertTrue(ChatAppCatalog.targets(events: [ev("t.a", 1)], catalog: catalog, now: now, isInstalled: { _ in true }, displayName: { _ in nil }).isEmpty, "读不到名字就不列")
    }

    // MARK: 发到聊天 App：只粘贴，不按回车

    @MainActor
    private final class FakeEnv: ChatSendEnvironment {
        var log: [String] = []
        var writeOK = true, activateOK = true
        var menu: PasteMenuResult = .done
        func writeClipboard() -> Bool { log.append("write"); return writeOK }
        func activate(bundleID: String) async -> Bool { log.append("activate:\(bundleID)"); return activateOK }
        func pasteViaMenu(bundleID: String) async -> PasteMenuResult { log.append("pasteMenu:\(bundleID)"); return menu }
    }

    func testChatSendIsWriteActivatePasteMenuAndNothingElse() async {
        let env = FakeEnv()
        let out = await ChatSender.send(to: "test.chat.a", env: env)
        XCTAssertEqual(out, .pasted)
        XCTAssertEqual(env.log, ["write", "activate:test.chat.a", "pasteMenu:test.chat.a"], "写剪贴板 → 带到前台 → 按粘贴菜单；没有第四步")
        XCTAssertFalse(env.log.contains { $0.lowercased().contains("return") || $0.lowercased().contains("enter") || $0.lowercased().contains("key") }, "发送路径里没有回车 / 按键")
    }

    func testChatSendFallsBackToCopiedWithoutSilentFailure() async {
        let e1 = FakeEnv(); e1.writeOK = false
        let o1 = await ChatSender.send(to: "x", env: e1)
        XCTAssertEqual(o1, .copiedOnly); XCTAssertEqual(e1.log, ["write"])
        let e2 = FakeEnv(); e2.activateOK = false
        let o2 = await ChatSender.send(to: "x", env: e2)
        XCTAssertEqual(o2, .copiedOnly); XCTAssertFalse(e2.log.contains { $0.hasPrefix("pasteMenu") })
        for menu in [PasteMenuResult.disabled, .notFound] {
            let e = FakeEnv(); e.menu = menu
            let o = await ChatSender.send(to: "x", env: e)
            XCTAssertEqual(o, .copiedOnly, "菜单不可用 / 没聚焦输入框：留在剪贴板")
        }
        XCTAssertEqual(ChatSender.copiedOnlyMessage, "已复制，切到对话里按 ⌘V")
    }

    /// 源码层面再锁一道：发送相关的文件里不许出现任何合成按键 / 回车的写法
    func testSendSourcesContainNoKeyEvents() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()      // …/Kit
        let files = [root.appendingPathComponent("Sources/NextStepKit/ClipSend.swift"),
                     root.deletingLastPathComponent().appendingPathComponent("App/ClipSendSupport.swift")]
        let forbidden = ["CGEvent", "keyboardEvent", "NSEvent.keyEvent", "postEvent", "kVK_Return", "kVK_ANSI_KeypadEnter", "keyCode: 36", "keyCode: 76", "performKeyEquivalent", "sendEvent"]
        for f in files {
            let text = try String(contentsOf: f, encoding: .utf8)
            // 注释里写「绝不按回车」不算，只看代码行
            let code = text.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("///") }.joined(separator: "\n")
            for token in forbidden { XCTAssertFalse(code.contains(token), "\(f.lastPathComponent) 里不该出现 \(token)") }
        }
    }

    // MARK: 合并

    func testMergeJoinsWithNewlineAndDropsEmpty() {
        XCTAssertEqual(ClipMerge.separator, "\n")
        XCTAssertEqual(ClipMerge.join(["第一段", "第二段\n", "\n第三段"]), "第一段\n第二段\n第三段")
        XCTAssertEqual(ClipMerge.join(["甲", "  ", "", "乙"]), "甲\n乙")
        XCTAssertEqual(ClipMerge.join(["甲", "乙"], separator: "，"), "甲，乙")
        XCTAssertEqual(ClipMerge.join([]), "")
    }

    // MARK: 粘贴列表：多选、拖出、发送、顶部提示

    private func clips() -> [ClipItem] {
        let img = ClipImage(path: "clips/2026-10/a.png", thumb: nil, width: 100, height: 80, bytes: 10, hash: "h")
        return [ClipItem(id: 5, text: "第五条", app: nil, timestamp: now, useCount: 0),
                ClipItem(id: 4, text: "第四条", app: nil, timestamp: now, useCount: 0),
                ClipItem(id: 3, text: "", app: nil, timestamp: now, useCount: 0, image: img),
                ClipItem(id: 2, text: "https://example.com/a", app: nil, timestamp: now, useCount: 0),
                ClipItem(id: 1, text: "第一条", app: nil, timestamp: now, useCount: 0)]
    }

    private func list(target: String? = "备忘录") -> ClipListModel {
        let snippets = [SnippetRecord(id: "s1", title: "常用回复", body: "收到", isSecret: false, pinned: true, order: 0),
                        SnippetRecord(id: "s2", title: "令牌", body: "", isSecret: true, pinned: true, order: 1)]
        return ClipListModel(historyEnabled: true, currentPreview: "当前这段", clips: clips(), snippets: snippets, now: now,
                             imageRoot: URL(fileURLWithPath: "/tmp/root"), pasteTargetName: target, chats: [a, b], qrEnabled: true)
    }

    private func key(_ code: UInt16, shift: Bool = false, command: Bool = false) -> HomeKey { HomeKey(keyCode: code, characters: nil, command: command, shift: shift) }

    private func rowIndex(_ m: ClipListModel, historyID id: Int64) -> Int { m.rows.firstIndex { if case .history(let x) = $0.kind { x == id } else { false } }! }

    func testPasteListHeaderNamesTheTargetApp() {
        XCTAssertEqual(list().pasteTargetName, "备忘录")
        XCTAssertEqual(L("贴到：%@ 的输入框", "备忘录"), "贴到：备忘录 的输入框")
        XCTAssertNil(list(target: nil).pasteTargetName)
    }

    func testPayloadsPerRow() {
        let m = list()
        XCTAssertEqual(m.payload(forRow: 0), .current(.text), "粘贴那一行 = 此刻剪贴板")
        XCTAssertEqual(m.payload(forRow: rowIndex(m, historyID: 5)), .history(ids: [5], kind: .text))
        XCTAssertEqual(m.payload(forRow: rowIndex(m, historyID: 3)), .history(ids: [3], kind: .image))
        XCTAssertEqual(m.payload(forRow: rowIndex(m, historyID: 2)), .history(ids: [2], kind: .url))
        let snippet = m.rows.firstIndex { if case .snippet(let id, _) = $0.kind { id == "s1" } else { false } }!
        XCTAssertEqual(m.payload(forRow: snippet), .snippet(id: "s1"))
        let secret = m.rows.firstIndex { if case .snippet(let id, _) = $0.kind { id == "s2" } else { false } }!
        XCTAssertNil(m.payload(forRow: secret), "密钥片段永远不发送、不拖出")
        let hidden = ClipListModel(historyEnabled: false, currentPreview: nil, currentHidden: true)
        XCTAssertNil(hidden.payload(forRow: 0), "隐藏的内容不发送")
    }

    func testShiftArrowsSelectRangeAndEscExitsMultiFirst() {
        let m = list()
        m.highlighted = rowIndex(m, historyID: 5)
        XCTAssertTrue(m.handle(key(125, shift: true)))
        XCTAssertEqual(m.selected.count, 2, "⇧↓ 从高亮行起连选")
        XCTAssertTrue(m.handle(key(125, shift: true)))
        XCTAssertEqual(m.selected.count, 2, "第 3 条是图片：同一种才连选，图片不混进文字")
        XCTAssertTrue(m.isMultiSelecting)
        XCTAssertEqual(m.selectedClipIDs, [4, 5], "按复制先后排（旧的在前）")
        XCTAssertTrue(m.handle(key(53)), "Esc 先退出多选")
        XCTAssertFalse(m.isMultiSelecting)
        XCTAssertFalse(m.handle(key(53)), "再按 Esc 才交给外面关窗")
    }

    func testCommandClickTogglesAndKindsDoNotMix() {
        let m = list()
        let t5 = rowIndex(m, historyID: 5), t1 = rowIndex(m, historyID: 1), im = rowIndex(m, historyID: 3)
        m.click(index: t5, command: true, shift: false)
        m.click(index: t1, command: true, shift: false)
        XCTAssertEqual(m.selected.count, 2)
        XCTAssertEqual(m.selectedClipIDs, [1, 5])
        m.click(index: t5, command: true, shift: false)
        XCTAssertEqual(m.selectedClipIDs, [1], "再点一次取消")
        m.click(index: im, command: true, shift: false)
        XCTAssertEqual(m.selectedClipIDs, [3], "点了另一种就重新开始，文字和图片不混选")
        XCTAssertTrue(m.selectionIsImages)
        // 多选中普通点击 = 加进 / 移出
        m.clearSelection()
        m.click(index: t5, command: true, shift: false)
        m.click(index: t1, command: false, shift: false)
        XCTAssertEqual(m.selected.count, 2)
        // 「粘贴」行与片段行不能选
        m.clearSelection()
        m.click(index: 0, command: true, shift: false)
        XCTAssertFalse(m.isMultiSelecting)
    }

    func testMergeEnterPastesJoinedTextOldestFirst() {
        let m = list()
        var merged: [String] = []
        var chosen = 0
        m.onMerge = { merged.append($0) }
        m.onChoose = { _, _ in chosen += 1 }
        m.click(index: rowIndex(m, historyID: 5), command: true, shift: false)
        m.click(index: rowIndex(m, historyID: 4), command: true, shift: false)
        m.click(index: rowIndex(m, historyID: 1), command: true, shift: false)
        XCTAssertEqual(m.mergedText, "第一条\n第四条\n第五条")
        XCTAssertTrue(m.handle(key(36)))
        XCTAssertEqual(merged, ["第一条\n第四条\n第五条"])
        XCTAssertEqual(chosen, 0, "多选时回车不是粘贴单条")
    }

    func testMultiImagesEnterOpensSendWithShareOnlyAndDragCarriesAll() {
        let m = list()
        let img = rowIndex(m, historyID: 3)
        m.click(index: img, command: true, shift: false)
        XCTAssertTrue(m.handle(key(36)))
        XCTAssertEqual(m.sending?.payload, .history(ids: [3], kind: .image))
        m.clearSelection()
        // 拖这一行：不在多选里只带自己；在多选里带走全部
        let t5 = rowIndex(m, historyID: 5), t4 = rowIndex(m, historyID: 4), t1 = rowIndex(m, historyID: 1)
        XCTAssertEqual(m.dragItems(forRow: t5), [.text("第五条")])
        m.click(index: t5, command: true, shift: false); m.click(index: t4, command: true, shift: false)
        XCTAssertEqual(m.dragItems(forRow: t5), [.text("第四条"), .text("第五条")])
        XCTAssertEqual(m.dragItems(forRow: t1), [.text("第一条")], "没选中的那一行只带自己")
        let image = rowIndex(m, historyID: 3)
        XCTAssertEqual(m.dragItems(forRow: image), [.file(URL(fileURLWithPath: "/tmp/root/clips/2026-10/a.png"))], "图片拖出的是图片文件")
        XCTAssertEqual(m.dragPayload(forRow: t5), .history(ids: [4, 5], kind: .text))
    }

    func testRightArrowOpensSendAndEnterSelectsRoute() {
        let m = list()
        var sent: [(SendRoute, ClipPayload)] = []
        m.onSend = { sent.append(($0, $1)) }
        m.highlighted = rowIndex(m, historyID: 4)
        XCTAssertTrue(m.handle(key(124)))
        XCTAssertEqual(m.sending?.options.map(\.route), [.chat(bundleID: a.bundleID), .chat(bundleID: b.bundleID), .share, .qr])
        XCTAssertTrue(m.handle(key(125)))
        XCTAssertTrue(m.handle(key(36)))
        XCTAssertEqual(sent.last?.0, .chat(bundleID: b.bundleID))
        XCTAssertEqual(sent.last?.1, .history(ids: [4], kind: .text))
        XCTAssertTrue(m.handle(key(53)), "Esc 先收起发送选项")
        XCTAssertNil(m.sending)
        // 不能发送的行（刚才看的那页 / 开关行 / 密钥）按 → 什么也不展开
        m.highlighted = m.rows.firstIndex { if case .snippet(_, true) = $0.kind { true } else { false } }!
        XCTAssertTrue(m.handle(key(124)))
        XCTAssertNil(m.sending)
    }

    func testPlainKeysStillWork() {
        let m = list()
        var chosen: [Int] = []
        m.onChoose = { _, i in chosen.append(i) }
        let start = m.highlighted
        XCTAssertTrue(m.handle(key(125)))
        XCTAssertEqual(m.highlighted, start + 1)
        XCTAssertTrue(m.handle(key(36)))
        XCTAssertEqual(chosen, [start + 1])
        XCTAssertTrue(m.handle(HomeKey(keyCode: 18, characters: "1")))
        XCTAssertEqual(chosen.count, 2, "数字直选照旧")
        XCTAssertFalse(m.handle(key(8, command: true)), "带 ⌘ 的别的键不吞")
    }

    // MARK: 遥测

    func testClipSendTelemetryWhitelist() {
        var seen = Set<String>()
        for method in TelemetryEvent.ClipSendMethod.allCases {
            for target in TelemetryEvent.ClipSendTarget.allCases {
                let e = TelemetryEvent.clipSend(method: method, target: target)
                XCTAssertEqual(e.name, "clip_send")
                XCTAssertEqual(Set(e.properties.keys), ["method", "target_kind"])
                XCTAssertTrue(Set(e.properties.keys).isSubset(of: TelemetryEvent.allowedKeys["clip_send"]!))
                for (_, v) in e.properties { XCTAssertTrue(v is String); seen.insert("\(v)") }
            }
        }
        XCTAssertEqual(Set(TelemetryEvent.ClipSendMethod.allCases.map(\.rawValue)), ["chat", "share", "qr", "drag", "merge"])
        XCTAssertEqual(Set(TelemetryEvent.ClipSendTarget.allCases.map(\.rawValue)), ["chat", "system", "none"])
        XCTAssertTrue(SendOptions.telemetry(.chat(bundleID: "x")) == (.chat, .chat))
        XCTAssertTrue(SendOptions.telemetry(.share) == (.share, .system))
        XCTAssertTrue(SendOptions.telemetry(.qr) == (.qr, .none))
        // 不含 App 名、内容
        let e = TelemetryEvent.clipSend(method: .chat, target: .chat)
        XCTAssertFalse("\(e.properties)".contains("test.chat"))
    }

    func testFeatureUseKeysForClipSend() {
        XCTAssertEqual(FeatureUse.key(for: .clipSend(method: .chat, target: .chat)), .clipSend)
        XCTAssertEqual(FeatureUse.key(for: .clipSend(method: .drag, target: .none)), .clipMulti)
        XCTAssertEqual(FeatureUse.key(for: .clipSend(method: .merge, target: .none)), .clipMulti)
    }

    // MARK: 新功能清单与场景提示

    func testManifestEntriesForThisCard() {
        let e1 = FeatureManifest.entry("clip-send")!, e2 = FeatureManifest.entry("clip-multi-drag")!
        XCTAssertEqual(e1.version, "0.32.0"); XCTAssertEqual(e1.tryAction, .clipRow); XCTAssertEqual(e1.text, "复制的东西点一下就能发给别人")
        XCTAssertEqual(e2.tryAction, .clipList); XCTAssertEqual(e2.text, "粘贴列表可以多选、直接拖出")
        XCTAssertEqual(FeatureManifest.pending(after: "0.31.0", upTo: "0.32.0").map(\.id).sorted(), ["clip-multi-drag", "clip-send"], "场景提示不进「这次更新」")
        XCTAssertEqual(FeatureManifest.pendingCount(after: "0.31.0", upTo: "0.32.0"), 2)
        XCTAssertTrue(FeatureManifest.all.filter(\.tipOnly).allSatisfy { $0.trigger == .clipNoInput })
        XCTAssertEqual(FeatureTry.clipRow.buttonLabel, L("试试"))
        XCTAssertEqual(FeatureTry.pinClip.buttonLabel, L("固定"))
    }

    private func suite() -> UserDefaults { UserDefaults(suiteName: "card32-\(UUID().uuidString)")! }

    private func tipState(_ d: UserDefaults, day: Int) -> WhatsNewState {
        WhatsNewState(defaults: d, current: "0.32.0", now: { self.now.addingTimeInterval(Double(day) * 86_400) })
    }

    func testNoInputTipShowsOncePerDayThenSuggestsPinningUnlessPinned() {
        let d = suite()
        tipState(d, day: 0).bootstrap(lastVersion: "0.31.0", existingUser: true)
        let ctx = BannerContext(clipNoInput: true)
        let day0 = tipState(d, day: 0).pickBanner(ctx)
        XCTAssertEqual(day0?.featureID, "tip-paste-in-field")
        XCTAssertEqual(day0?.text, "在输入框里按住右键可以直接贴")
        XCTAssertEqual(day0?.kind, .tip)
        XCTAssertEqual(day0?.actionName, L("知道了"))
        // 同一天不再提；提过的不再提（"只提一次，提过记住"）
        XCTAssertNil(tipState(d, day: 0).pickBanner(ctx).flatMap { $0.kind == .tip ? $0 : nil })
        // 第二天：建议固定「剪贴板」（只是建议）
        let day1 = tipState(d, day: 1).pickBanner(ctx)
        XCTAssertEqual(day1?.featureID, FeatureManifest.pinClipTipID)
        XCTAssertEqual(day1?.tryAction, .pinClip)
        // 之后再不提
        XCTAssertNil(tipState(d, day: 2).pickBanner(ctx).flatMap { $0.kind == .tip ? $0 : nil })
        // 已经固定的不再建议
        let d2 = suite()
        tipState(d2, day: 0).bootstrap(lastVersion: "0.31.0", existingUser: true)
        _ = tipState(d2, day: 0).pickBanner(BannerContext(clipNoInput: true, clipPinned: true))
        let next = tipState(d2, day: 1).pickBanner(BannerContext(clipNoInput: true, clipPinned: true))
        XCTAssertNotEqual(next?.featureID, FeatureManifest.pinClipTipID)
        // 输入框里（没有 clipNoInput）不提示
        let d3 = suite()
        tipState(d3, day: 0).bootstrap(lastVersion: "0.31.0", existingUser: true)
        XCTAssertNotEqual(tipState(d3, day: 0).pickBanner(BannerContext(clipNoInput: false))?.featureID, "tip-paste-in-field")
    }

    func testTipsAreSkippedForPeopleWhoAlreadyUsedThePasteList() {
        let d = suite()
        tipState(d, day: 0).bootstrap(lastVersion: "0.31.0", existingUser: true)
        tipState(d, day: 0).markUsed(.clipList)
        XCTAssertNotEqual(tipState(d, day: 0).pickBanner(BannerContext(clipNoInput: true))?.featureID, "tip-paste-in-field")
    }

    func testPanelHomeTryActions() {
        let m = entry(inField: false)
        let home = PanelHomeModel(entry: m)
        var opened = 0
        home.onOpenClipList = { opened += 1 }
        home.perform(.clipList)
        XCTAssertEqual(opened, 1)
        m.cursor = .line(0)
        home.perform(.clipRow)
        XCTAssertEqual(m.cursor, .line(0))
        let empty = PanelHomeModel(entry: EntryModel(EntryInputs(), now: now))
        empty.perform(.clipRow)
        XCTAssertEqual(empty.pinToast?.message, L("先复制点什么，这一行才会出现"), "没有剪贴板那一行时说清原因")
    }

    func testClipChoiceDoesNotSpreadIntoTextSearchWhenTyping() {
        // 展开才有的行不进 PanelSearch 的 entryRows，打字搜索不会冒出 9 条剪贴板正文
        let m = entry(inField: false, recent: 9)
        XCTAssertFalse(m.rows.contains { $0.title.hasPrefix("第 ") })
    }

    // MARK: E. 顺手修

    func testReminderListRowSaysWhatEnterDoes() {
        var s = PanelSearchSources(now: now, toolContext: ToolContext(now: now, language: "zh-Hans", enabled: [.timer]))
        s.laterPending = [LaterReminder(id: "r1", text: "关火", due: now.addingTimeInterval(1800), created: now)]
        let rows = PanelSearch.run(query: "提醒", sources: s)
        let row = rows.first { if case .laterCancel = $0.command { true } else { false } }
        XCTAssertNotNil(row)
        XCTAssertTrue(row?.detail.hasSuffix(L("回车取消（再确认一次）")) == true, row?.detail ?? "")
        XCTAssertFalse(row?.detail.contains("回车后再确认一次") == true)
    }

    func testSettingsSearchPathDoesNotRepeatToolsPage() {
        let items = ZapthenSettingsIndex.items
        let water = items.first { $0.title == L("夜间静默") }!
        XCTAssertEqual(water.pathText, "Zapthen 设置 · 小工具 · 健康", "页名「小工具」+ 分类「健康」，各写一次")
        XCTAssertFalse(water.pathText.contains("小工具 · 小工具"))
        let general = items.first { $0.title == L("界面语言") }!
        XCTAssertEqual(general.pathText, "Zapthen 设置 · 通用")
        for it in items { XCTAssertFalse(it.pathText.contains("小工具 · 小工具"), it.title) }
        // 页名和分类名相同时只写一次
        let same = ZapthenSettingsItem(title: "x", aliases: [], page: .tools, symbol: "gear", focus: nil)
        XCTAssertEqual(same.pathText, "Zapthen 设置 · 小工具")
        let tool = items.first { $0.focus == ToolPlugin.qr.rawValue && $0.title == ToolPlugin.qr.title }!
        XCTAssertEqual(tool.pathText, "Zapthen 设置 · 小工具 · " + ToolPlugin.qr.category.title)
    }

    // MARK: G. 出处

    func testProvenancePlaceholderTitlesAreDropped() {
        for t in ["新标签页", "新建标签页", "New Tab", "new tab", "起始页", "Start Page", "无标题", "Untitled", "about:blank", "收藏夹", "  新标签页  ", "新标签页 - Microsoft Edge", "New Tab - Google Chrome"] {
            XCTAssertNil(Provenance.cleanTitle(t), t)
        }
        XCTAssertEqual(Provenance.cleanTitle("一篇文章 - Microsoft Edge"), "一篇文章")
        XCTAssertEqual(Provenance.cleanTitle("新标签页的设计指南"), "新标签页的设计指南", "整句相等才算占位")
    }

    func testTitleOnlyWithoutURLOrAppProducesNoLine() {
        let s = Provenance.Source(title: "某个标题", url: nil, app: nil)
        XCTAssertNil(s.plainLine); XCTAssertNil(s.markdownLine); XCTAssertNil(s.htmlLine)
        XCTAssertEqual(s.completeness, .none)
        let withApp = Provenance.Source(title: "某个标题", url: nil, app: "微信")
        XCTAssertEqual(withApp.plainLine, "🔗 《某个标题》· 微信")
        XCTAssertEqual(withApp.markdownLine, "《某个标题》· 微信")
        XCTAssertEqual(withApp.completeness, .titleOnly)
        XCTAssertEqual(Provenance.Source(title: "标题", url: "https://a.com/x", app: nil).plainLine, "🔗 《标题》https://a.com/x", "选中网页文字照旧带标题和网址")
    }

    func testTypedPanelTextDoesNotReadFrontWindowProvenance() {
        XCTAssertFalse(Provenance.readsPage(source: "entry", app: nil), "面板里打的字不取出处")
        XCTAssertFalse(Provenance.readsPage(source: "entry", app: "com.microsoft.edgemac"))
        XCTAssertFalse(Provenance.readsPage(source: "rightpress", app: nil), "不知道来源 App 就不读")
        XCTAssertFalse(Provenance.readsPage(source: "popclip", app: ""))
        XCTAssertTrue(Provenance.readsPage(source: "rightpress", app: "com.apple.Safari"), "选中网页文字照旧读")
        // 面板打字 → flomo / 日历 / 备忘录：没有标题、网址、App，三处都不出出处
        XCTAssertEqual(ActionLinks.flomoContent(text: "我自己的话", app: nil, url: nil, title: nil), "我自己的话\n\n#zapthen")
        XCTAssertEqual(ActionLinks.flomoContent(text: "我自己的话", app: nil, url: nil, title: "新标签页"), "我自己的话\n\n#zapthen", "即使读到了占位标题也被丢弃")
        XCTAssertNil(ActionLinks.sourceLine(app: nil, url: nil), "日历备注 / Day One 不带出处")
        XCTAssertNil(Provenance.Source(title: nil, url: nil, app: nil).plainLine, "备忘录不带出处")
        // 选中网页文字 flomo 仍带出处
        XCTAssertEqual(ActionLinks.flomoContent(text: "原文", app: "微信", url: "https://a.com/p", title: "文章标题"), "原文\n\n🔗 《文章标题》https://a.com/p\n\n#zapthen")
    }
}
