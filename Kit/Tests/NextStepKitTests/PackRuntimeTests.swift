import XCTest
import CryptoKit
@testable import NextStepKit

/// 卡 56：在线工具包运行时与分发。定向单测——清单容错、能力闸、超时熔断、存储额度、验签作废、撤下、工作档案、meetings、有状态动作、遥测白名单，
/// 外加把种子包 tests.json 的 28 条向量（Python 独立复算）逐条跑过真实的 PackRuntime。
final class PackRuntimeTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("card56-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    // MARK: 造包

    func manifest(_ id: String = "t-pack", version: String = "1.0.0", caps: [String] = [], extra: [String: Any] = [:]) -> PackManifest {
        var d: [String: Any] = ["id": id, "version": version, "title": "T", "capabilities": caps, "surfaces": ["row", "live"], "refresh": 1,
                                "triggers": ["keyword": ["tpack"]]]
        for (k, v) in extra { d[k] = v }
        return PackManifest(json: d)!
    }

    func runtime(_ js: String, caps: [String] = [], id: String = "t-pack", limits: PackRuntime.Limits = .init()) -> PackRuntime {
        PackRuntime(manifest: manifest(id, caps: caps), source: js, kv: PackKV(packID: id, directory: tmp), limits: limits)
    }

    func profile(monthly: String = "15000", offwork: Int? = nil, lunch: (Int, Int)? = nil, extra: [String: String] = [:]) -> PackWorkProfile? {
        var i = PackWorkProfileInput(); i.monthlySalary = monthly
        for (k, v) in extra { i[k] = v }
        return PackWorkProfile.resolve(i, offwork: offwork, lunchRule: lunch.map { (start: $0.0, end: $0.1) })
    }

    // MARK: 清单与块

    func testManifestTolerantDecode() {
        let json = """
        {"id":"ok-pack","version":"2.1","title":"Hi","icon":{"path":"M0 0 L1 1"},"mystery":{"a":1},"api":"not-a-number","refresh":0.2,"capabilities":["store",7,"nope"],
         "settings":[{"id":"x","kind":"weird"},{"label":"no id"},{"id":"bad id!"}],"triggers":{"keyword":["a",3,"b"]},"surfaces":["live","bogus"],"defaultOn":"yes"}
        """.data(using: .utf8)!
        let m = PackManifest(data: json)
        XCTAssertNotNil(m)
        XCTAssertEqual(m?.id, "ok-pack")
        XCTAssertEqual(m?.api, 1, "api 类型不对按默认")
        XCTAssertEqual(m?.refresh, 1, "实时卡刷新间隔最短 1 秒")
        XCTAssertEqual(m?.settings.map(\.id), ["x"], "没有合格 id 的字段被丢掉，kind 不认的按文字框")
        XCTAssertEqual(m?.triggers.keyword, ["a", "b"])
        XCTAssertEqual(m?.surfaces, ["live"])
        XCTAssertEqual(m?.defaultOn, false, "类型不对按默认")
        XCTAssertEqual(m?.unknownCapabilities, ["nope"])
        XCTAssertNil(PackManifest(data: "{\"id\":\"Bad Id\",\"version\":\"1.0.0\"}".data(using: .utf8)!), "id 不合格整份作废")
        XCTAssertNil(PackManifest(data: "[1,2]".data(using: .utf8)!))
        XCTAssertEqual(m?.title.resolve("ja"), "Hi")
    }

    func testBlocksDecodeDropsUnknownAndClamps() {
        let any: [Any] = [["type": "hero", "text": "1"], ["type": "evil", "text": "x"], ["type": "progress", "value": 7], ["type": "button", "name": "go", "text": "Go"],
                          ["type": "row", "label": String(repeating: "a", count: 900), "text": "v", "tone": "red"]]
        let b = PackBlock.decode(any)
        XCTAssertEqual(b.map(\.kind), [.hero, .progress, .button, .row])
        XCTAssertEqual(b[1].fraction, 1, "进度夹到 0...1")
        XCTAssertEqual(b[2].action, .call, "有名字的按钮 = 调包里的 action")
        XCTAssertEqual(b[3].label.count, PackBlock.maxText)
        XCTAssertEqual(b[3].tone, .neutral, "不认的颜色回到中性（只收语义色）")
    }

    // MARK: 能力闸

    func testUndeclaredCapabilityIsRejected() async {
        let js = "function answer(q, ctx) { return [{ title: String(ctx.store.get('a')) }]; }"
        let denied = await runtime(js).call(.answer, args: ["x"], context: PackCallContext())
        guard case .failure(.exception(let msg)) = denied else { return XCTFail("没声明 store 却读到了：\(denied)") }
        XCTAssertTrue(msg.contains("not declared"), msg)
        let ok = await runtime(js, caps: ["store"]).call(.answer, args: ["x"], context: PackCallContext())
        guard case .success(let v) = ok else { return XCTFail("声明了 store 应该能读") }
        XCTAssertEqual(PackAnswerRow.decode(v.raw).first?.title, "null")
        for (cap, call) in [("calendar", "isWorkday(0)"), ("workProfile", "get()"), ("meetings", "today()"), ("rates", "get('USD')"), ("fetch", "get('https://a.b')"), ("store", "keys()")] {
            let r = await runtime("function render(v, ctx) { return { blocks: [{type:'note', text: String(ctx.\(cap).\(call))}] }; }").call(.render, args: [[:]], context: PackCallContext())
            guard case .failure(.exception) = r else { return XCTFail("\(cap) 没声明也能碰：\(r)") }
        }
    }

    func testNoFileOrNetworkGlobals() async {
        let js = "function render(v, ctx) { return { blocks: [{type:'note', text: [typeof require, typeof process, typeof XMLHttpRequest, typeof fetch, typeof console, typeof __zp_native].join(',')}] }; }"
        let r = await runtime(js).call(.render, args: [[:]], context: PackCallContext())
        guard case .success(let v) = r, let text = PackRender(json: v.raw)?.blocks.first?.text else { return XCTFail("\(r)") }
        XCTAssertEqual(text, "undefined,undefined,undefined,undefined,undefined,undefined")
    }

    // MARK: 超时熔断

    func testDeadLoopTripsWithin2sAndNeverBlocksMain() async {
        let rt = runtime("function render(v, ctx) { while (true) {} }")
        var mainTicked = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { mainTicked = true }
        let t0 = Date()
        let r = await rt.call(.render, args: [[:]], context: PackCallContext())
        let dt = Date().timeIntervalSince(t0)
        XCTAssertEqual(r.failureValue, .timeout)
        XCTAssertLessThan(dt, 2.6, "死循环 2 秒内停用")
        XCTAssertEqual(rt.state, .disabled("timeout"))
        XCTAssertTrue(mainTicked, "等的时候主线程照常转（0.3 秒的定时器在调用返回前已触发）")
        let again = await rt.call(.render, args: [[:]], context: PackCallContext())
        XCTAssertEqual(again.failureValue, .disabled, "停用后不再执行")
    }

    func testThreeSlowCallsTrip() async {
        var l = PackRuntime.Limits(); l.slow = 0.05
        let rt = runtime("function render(v, ctx) { var t = Date.now(); while (Date.now() - t < 80) {} return { blocks: [] }; }", limits: l)
        var kinds: [String] = []
        rt.onTrip = { _, k in kinds.append(k) }
        for _ in 0..<3 { _ = await rt.call(.render, args: [[:]], context: PackCallContext()) }
        XCTAssertEqual(rt.state, .disabled("timeout"))
        XCTAssertEqual(kinds, ["timeout"])
    }

    func testOneSlowCallDoesNotTrip() async {
        var l = PackRuntime.Limits(); l.slow = 0.05
        let rt = runtime("var n = 0; function render(v, ctx) { n++; if (n === 1) { var t = Date.now(); while (Date.now() - t < 80) {} } return { blocks: [] }; }", limits: l)
        for _ in 0..<5 { _ = await rt.call(.render, args: [[:]], context: PackCallContext()) }
        XCTAssertEqual(rt.state, .ok, "慢一次、中间有正常的，不连续就不停用")
    }

    func testRepeatedExceptionsTripAndResetRebuilds() async {
        let rt = runtime("function render(v, ctx) { throw new Error('boom'); }")
        for _ in 0..<5 { _ = await rt.call(.render, args: [[:]], context: PackCallContext()) }
        XCTAssertEqual(rt.state, .disabled("exception"))
        rt.reset()
        XCTAssertEqual(rt.state, .ok)
        let r = await rt.call(.render, args: [[:]], context: PackCallContext())
        XCTAssertEqual(r.failureValue, .exception("Error: boom"))
    }

    func testSyntaxErrorIsLoadFailure() async {
        let rt = runtime("function render( {")
        let r = await rt.call(.render, args: [[:]], context: PackCallContext())
        guard case .failure(.loadFailed) = r else { return XCTFail("\(r)") }
        XCTAssertEqual(rt.state, .disabled("load"))
    }

    // MARK: 存储额度

    func testStoreOver64KBRejected() async {
        let js = """
        function render(v, ctx) {
          var big = new Array(40001).join('x');
          var a = ctx.store.set('a', big), b = ctx.store.set('b', big), c = ctx.store.set('c', 'small');
          return { blocks: [{ type: 'note', text: [a, b, c, ctx.store.keys().join('+')].join('|') }] };
        }
        """
        let rt = runtime(js, caps: ["store"])
        let r = await rt.call(.render, args: [[:]], context: PackCallContext())
        guard case .success(let v) = r else { return XCTFail("\(r)") }
        XCTAssertEqual(PackRender(json: v.raw)?.blocks.first?.text, "true|false|true|a+c", "第二个 40KB 超过 64KB 被拒，不写；小的照写")
        XCTAssertLessThanOrEqual(rt.kv.usedBytes, PackKV.quota)
        XCTAssertFalse(PackKV(packID: "x-pack", directory: tmp).set("k", String(repeating: "y", count: PackKV.quota + 1)))
    }

    func testStoreIsPerPack() {
        let a = PackKV(packID: "pack-a", directory: tmp), b = PackKV(packID: "pack-b", directory: tmp)
        a.set("k", "1")
        XCTAssertNil(b.get("k"))
        XCTAssertEqual(PackKV(packID: "pack-a", directory: tmp).get("k"), "1", "落盘")
    }

    // MARK: 工作档案

    func testWorkProfileResolveDefaults() {
        XCTAssertNil(profile(monthly: ""), "月薪时薪都没填 = nil")
        XCTAssertNil(profile(monthly: "0"))
        let p = profile()!
        XCTAssertEqual(p.startMinute, 540); XCTAssertEqual(p.endMinute, 1080); XCTAssertEqual(p.workdaysPerMonth, 21.75)
        XCTAssertEqual(p.lunch?.start, 720); XCTAssertEqual(p.lunch?.end, 780); XCTAssertEqual(p.currency, "\u{00A5}")
        let r = profile(offwork: 1020, lunch: (690, 750))!
        XCTAssertEqual(r.endMinute, 1020, "下班没填：取「健康提醒」里的下班规则")
        XCTAssertEqual(r.lunch?.start, 690)
        let u = profile(offwork: 1020, lunch: (690, 750), extra: ["endTime": "19:30", "startTime": "8:30", "lunch": "no", "workdaysPerMonth": "22", "currency": "$"])!
        XCTAssertEqual(u.endMinute, 1170, "自己填的压过规则"); XCTAssertEqual(u.startMinute, 510); XCTAssertNil(u.lunch); XCTAssertEqual(u.workdaysPerMonth, 22); XCTAssertEqual(u.currency, "$")
        XCTAssertEqual(profile(extra: ["endTime": "08:00"])!.endMinute, 540 + 480, "下班早于上班：按 8 小时")
        XCTAssertNil(profile(extra: ["lunch": "yes", "startTime": "13:00", "endTime": "13:30"])!.lunch, "午休落在工作时间外 = 不扣")
        XCTAssertEqual(PackWorkProfile.parseClock("9"), 540); XCTAssertEqual(PackWorkProfile.parseClock("09.30"), 570); XCTAssertNil(PackWorkProfile.parseClock("25:99"))
        XCTAssertNil(profile(monthly: "-5"))
        XCTAssertEqual(profile(monthly: "", extra: ["hourlyWage": "100"])?.hourlyWage, 100)
    }

    func testWorkProfileCapabilityGate() async {
        let js = "function render(v, ctx) { var p = ctx.workProfile.get(); return { blocks: [{ type: 'note', text: p ? p.currency + p.startMinute + '-' + p.endMinute : 'null' }] }; }"
        let rt = runtime(js, caps: ["workProfile"])
        var ctx = PackCallContext()
        var r = await rt.call(.render, args: [[:]], context: ctx)
        guard case .success(let v0) = r else { return XCTFail() }
        XCTAssertEqual(PackRender(json: v0.raw)?.blocks.first?.text, "null", "没填月薪包拿到 null")
        ctx.workProfile = profile()
        r = await rt.call(.render, args: [[:]], context: ctx)
        guard case .success(let v1) = r else { return XCTFail() }
        XCTAssertEqual(PackRender(json: v1.raw)?.blocks.first?.text, "\u{00A5}540-1080")
    }

    func testWorkProfileStoredLocallyAndNeverInTelemetry() {
        let suite = UserDefaults(suiteName: "card56-\(UUID().uuidString)")!
        let store = PackStore(defaults: suite, directory: tmp)
        store.setWorkProfile(key: "monthlySalary", value: "31415")
        store.setWorkProfile(key: "bogus", value: "1")
        XCTAssertEqual(store.workProfileInput().monthlySalary, "31415")
        // 所有包遥测事件的属性：键在白名单内，且任何值里都没有档案里的数
        let events: [TelemetryEvent] = [.packOpen(id: "salary-ticker", version: "1.0.0", via: .query), .packShare(id: "salary-ticker"),
                                         .packError(id: "salary-ticker", version: "1.0.0", kind: "timeout"), .packCatalog(ok: true, count: 3)]
        for e in events {
            let p = e.properties
            XCTAssertTrue(Set(p.keys).isSubset(of: TelemetryEvent.allowedKeys[e.name] ?? []), "\(e.name) 的属性键超出白名单")
            XCTAssertFalse(String(describing: p).contains("31415"), "设置值不进遥测")
        }
        XCTAssertEqual(TelemetryEvent.allowedKeys["pack_open"], ["id", "ver", "via"])
        XCTAssertEqual(TelemetryEvent.allowedKeys["pack_share"], ["id"])
        XCTAssertEqual(TelemetryEvent.allowedKeys["pack_error"], ["id", "ver", "kind"])
        XCTAssertEqual(TelemetryEvent.allowedKeys["pack_catalog"], ["ok", "count"])
        // 包 id / 版本 / 错误类只放行合格格式，其余记 other
        XCTAssertEqual(TelemetryEvent.packError(id: "../x 15000", version: "v9", kind: "月薪 15000").properties["id"] as? String, "other")
        XCTAssertEqual(TelemetryEvent.packError(id: "ok", version: "1.2.3", kind: "月薪 15000").properties["kind"] as? String, "other")
        XCTAssertEqual(TelemetryEvent.packError(id: "ok", version: "bad", kind: "load").properties["ver"] as? String, "0")
        XCTAssertEqual(TelemetryEvent.packCatalog(ok: false, count: 5000).properties["count"] as? Int, 99)
    }

    // MARK: meetings

    func testMeetingsOnlyStartEndAttendeesAndNilWithoutPermission() async {
        let js = "function render(v, ctx) { var m = ctx.meetings.today(); return { blocks: [{ type: 'note', text: m === null ? 'null' : JSON.stringify(m) }] }; }"
        let rt = runtime(js, caps: ["meetings"])
        var ctx = PackCallContext()
        var r = await rt.call(.render, args: [[:]], context: ctx)
        guard case .success(let v0) = r else { return XCTFail() }
        XCTAssertEqual(PackRender(json: v0.raw)?.blocks.first?.text, "null", "日历权限没给过：null，包不触发授权")
        let s = Date(timeIntervalSince1970: 1_800_000_000)
        ctx.meetings = [PackMeeting(start: s, end: s.addingTimeInterval(3600), attendees: 5)]
        r = await rt.call(.render, args: [[:]], context: ctx)
        guard case .success(let v1) = r, let text = PackRender(json: v1.raw)?.blocks.first?.text, let d = text.data(using: .utf8),
              let arr = (try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]] else { return XCTFail() }
        XCTAssertEqual(arr.count, 1)
        XCTAssertEqual(Set(arr[0].keys), ["start", "end", "attendees"], "只给开始、结束、人数——没有标题、人名、地点")
        XCTAssertEqual(arr[0]["attendees"] as? Int, 5)
        XCTAssertEqual(arr[0]["end"] as? Double, 1_800_003_600_000)
    }

    @MainActor
    func testAgendaServiceMeetingsTodayNeedsExistingAuthorizationAndHidesTitles() {
        struct Src: AgendaSource {
            func events(from: Date, to: Date) -> [AgendaEvent] {
                [AgendaEvent(id: "1", title: "秘密项目会", start: from.addingTimeInterval(36000), end: from.addingTimeInterval(39600), hasOtherAttendees: true, attendeeCount: 4),
                 AgendaEvent(id: "2", title: "自己的提醒", start: from.addingTimeInterval(40000), end: from.addingTimeInterval(41000)),
                 AgendaEvent(id: "3", title: "全天", start: from, end: to, isAllDay: true, hasOtherAttendees: true, attendeeCount: 2)]
            }
        }
        let svc = CalendarAgendaService(source: Src(), now: { Date(timeIntervalSince1970: 1_800_000_000) })
        svc.isAuthorized = { false }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        XCTAssertNil(svc.meetingsToday(calendar: cal), "没授权 = nil，不请求")
        svc.isAuthorized = { true }
        let list = svc.meetingsToday(calendar: cal)
        XCTAssertEqual(list?.count, 1, "只算有别人参加或带链接的会，全天事件不算")
        XCTAssertEqual(list?.first?.attendeeCount, 4)
    }

    // MARK: 分享图打码（sensitive）

    func testSensitiveBlocksAreMaskedInShareByDefault() {
        let blocks = PackBlock.decode([
            ["type": "hero", "text": "\u{00A5}86.2069", "caption": "今天已赚 12", "sensitive": true],
            ["type": "note", "text": "再过 9 分钟，一件 T 恤就赚回来了", "tone": "accent"],
            ["type": "row", "label": "时薪 3", "text": "\u{00A5}1,086.21 / 小时", "sensitive": true],
            ["type": "row", "label": "每秒", "text": "08:00:00"],
            ["type": "list", "items": ["第 1 名 \u{00A5}99", "x"], "sensitive": true],
            ["type": "button", "text": "复制", "payload": "\u{00A5}86.21"],
        ])
        let masked = PackShareCard.shown(blocks, reveal: false)
        XCTAssertEqual(masked.map(\.kind), [.hero, .note, .row, .row, .list], "按钮不上分享图")
        XCTAssertEqual(masked[0].text, "\u{00A5}\u{2022}\u{2022}.\u{2022}\u{2022}\u{2022}\u{2022}", "货币符号与小数点留着，数字全部打成点")
        XCTAssertEqual(masked[0].caption, "今天已赚 12", "说明文字不动")
        XCTAssertEqual(masked[1].text, blocks[1].text, "换算句不是金额，照常露出")
        XCTAssertEqual(masked[2].text, "\u{00A5}\u{2022},\u{2022}\u{2022}\u{2022}.\u{2022}\u{2022} / 小时")
        XCTAssertEqual(masked[2].label, "时薪 3")
        XCTAssertEqual(masked[3].text, "08:00:00", "没标 sensitive 的（距下班）不动")
        XCTAssertEqual(masked[4].items, ["第 \u{2022} 名 \u{00A5}\u{2022}\u{2022}", "x"])
        for b in masked where b.sensitive { XCTAssertFalse((b.text + b.items.joined()).contains(where: { "0123456789".contains($0) }), "打码后不剩任何数字") }
        XCTAssertEqual(PackShareCard.shown(blocks, reveal: true)[0].text, "\u{00A5}86.2069", "用户打开「分享图显示金额」才露")
        XCTAssertEqual(blocks[0].text, "\u{00A5}86.2069", "打码只在渲染层：实时卡用的原块不变")
    }

    @MainActor
    func testShareAmountsSettingDefaultsOffAndIsPerPack() async throws {
        let key = Curve25519.Signing.PrivateKey()
        let withSetting: [String: Any] = ["settings": [["id": "showAmountsInShare", "kind": "choice", "default": "no", "choices": [["value": "no"], ["value": "yes"]]]]]
        let z1 = try makeZip(id: "money-pack", version: "1.0.0", extra: withSetting), z2 = try makeZip(id: "plain-pack", version: "1.0.0")
        let i = indexJSON([("money-pack", "1.0.0", z1, false), ("plain-pack", "1.0.0", z2, false)])
        let (module, _, _, _) = moduleFixture(key, files: ["index.json": i, "index.json.sig": sign(i, with: key), "money-pack-1.0.0.zip": z1, "plain-pack-1.0.0.zip": z2])
        await module.performRefresh()
        let money = try XCTUnwrap(module.entry("money-pack")), plain = try XCTUnwrap(module.entry("plain-pack"))
        XCTAssertFalse(module.showsAmountsInShare(money), "默认打码")
        XCTAssertFalse(module.showsAmountsInShare(plain), "没声明开关的包永远打码")
        module.setSetting("money-pack", key: PackModule.showAmountsKey, value: "yes")
        XCTAssertTrue(module.showsAmountsInShare(money))
        XCTAssertFalse(module.showsAmountsInShare(plain), "开关是每包自己的")
        module.setSetting("plain-pack", key: PackModule.showAmountsKey, value: "yes")
        XCTAssertTrue(module.showsAmountsInShare(plain), "声明与否只决定设置页有没有这个开关；存了 yes 就按 yes")
        module.setSetting("money-pack", key: PackModule.showAmountsKey, value: "")
        XCTAssertFalse(module.showsAmountsInShare(money), "清掉回到默认关")
    }

    // MARK: 有状态的动作

    func testActionWritesStoreAndRenderReadsIt() async {
        let js = """
        function action(name, values, ctx) {
          if (name === 'start') { ctx.store.set('t0', String(ctx.now)); return { blocks: [{ type: 'note', text: 'started' }, { type: 'button', name: 'stop', text: 'Stop' }] }; }
          if (name === 'stop') { var t0 = parseFloat(ctx.store.get('t0')); ctx.store.remove('t0'); return { blocks: [{ type: 'note', text: 'took ' + (ctx.now - t0) / 1000 }] }; }
          return null;
        }
        function render(values, ctx) {
          var t0 = ctx.store.get('t0');
          return { blocks: [{ type: 'note', text: t0 === null ? 'idle' : 'running ' + (ctx.now - parseFloat(t0)) / 1000 }] };
        }
        """
        let rt = runtime(js, caps: ["store"])
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        func render(_ at: TimeInterval) async -> String? {
            if case .success(let v) = await rt.call(.render, args: [[:]], context: PackCallContext(now: t.addingTimeInterval(at))) { return PackRender(json: v.raw)?.blocks.first?.text }
            return nil
        }
        func act(_ name: String, _ at: TimeInterval) async -> PackRender? {
            if case .success(let v) = await rt.call(.action, args: [name, [:]], context: PackCallContext(now: t.addingTimeInterval(at))) { return PackRender(json: v.raw) }
            return nil
        }
        let r0 = await render(0)
        XCTAssertEqual(r0, "idle")
        let started = await act("start", 0)
        XCTAssertEqual(started?.blocks.map(\.kind), [.note, .button])
        XCTAssertEqual(started?.blocks.last?.name, "stop", "按钮带名字，点下去调 action('stop')")
        let r90 = await render(90)
        XCTAssertEqual(r90, "running 90", "实时卡刷新时 render 读得到 store 里的开始时间")
        let stopped = await act("stop", 125)
        XCTAssertEqual(stopped?.blocks.first?.text, "took 125")
        let r130 = await render(130)
        XCTAssertEqual(r130, "idle")
        let none = await rt.call(.action, args: ["unknown", [:]], context: PackCallContext(now: t))
        guard case .success(let nv) = none else { return XCTFail() }
        XCTAssertNil(nv.raw, "返回 null：宿主改为重新算一次 render")
        let noAction = await runtime("function render(){ return {blocks:[]} }").call(.action, args: ["x", [:]], context: PackCallContext())
        XCTAssertEqual(noAction.failureValue, .missingFunction)
    }

    // MARK: 分发：验签 / 哈希 / 撤下 / 回退

    struct FakeFetcher: PackFetching {
        var files: [String: Data]
        func fetch(_ url: URL, timeout: TimeInterval) async -> Data? { files[url.lastPathComponent] }
    }

    func makeZip(id: String, version: String, js: String = "function answer(q, ctx) { return [{ title: 'hi' }]; }", minApp: String = "0", extra: [String: Any] = [:]) throws -> Data {
        let dir = tmp.appendingPathComponent("zipsrc-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var m: [String: Any] = ["id": id, "version": version, "title": id, "minApp": minApp, "surfaces": ["row"], "triggers": ["keyword": [id]], "defaultOn": true]
        for (k, v) in extra { m[k] = v }
        try JSONSerialization.data(withJSONObject: m).write(to: dir.appendingPathComponent("pack.json"))
        try js.write(to: dir.appendingPathComponent("main.js"), atomically: true, encoding: .utf8)
        let out = tmp.appendingPathComponent("\(UUID().uuidString).zip")
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto"); p.arguments = ["-c", "-k", dir.path, out.path]
        try p.run(); p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0)
        return try Data(contentsOf: out)
    }

    func indexJSON(_ entries: [(id: String, version: String, zip: Data, revoked: Bool)], tamperHash: Bool = false) -> Data {
        let packs: [[String: Any]] = entries.map { ["id": $0.id, "version": $0.version, "sha256": tamperHash ? String(repeating: "0", count: 64) : PackSignature.sha256Hex($0.zip),
                                                     "size": $0.zip.count, "minApp": "0", "api": 1, "defaultOn": true, "revoked": $0.revoked] }
        return try! JSONSerialization.data(withJSONObject: ["version": 1, "packs": packs], options: [.sortedKeys])
    }

    func sign(_ data: Data, with key: Curve25519.Signing.PrivateKey) -> Data { Data(try! key.signature(for: data).base64EncodedString().utf8) }

    func library(_ key: Curve25519.Signing.PrivateKey, seed: URL? = nil, app: String = "0.53.0") -> PackLibrary {
        PackLibrary(root: tmp.appendingPathComponent("Packs"), seedDirectory: seed, appVersion: app, keys: [key.publicKey.rawRepresentation.base64EncodedString()])
    }

    func catalog(_ lib: PackLibrary, _ key: Curve25519.Signing.PrivateKey, _ files: [String: Data]) -> PackCatalog {
        PackCatalog(library: lib, fetcher: FakeFetcher(files: files), base: URL(string: "https://example.test/packs/")!, keys: [key.publicKey.rawRepresentation.base64EncodedString()])
    }

    func testRefreshInstallsVerifiedPackAndUpgrades() async throws {
        let key = Curve25519.Signing.PrivateKey()
        let lib = library(key)
        let z1 = try makeZip(id: "alpha", version: "1.0.0")
        let i1 = indexJSON([("alpha", "1.0.0", z1, false)])
        var rep = await catalog(lib, key, ["index.json": i1, "index.json.sig": sign(i1, with: key), "alpha-1.0.0.zip": z1]).refresh()
        XCTAssertTrue(rep.ok); XCTAssertEqual(rep.changed, ["alpha"]); XCTAssertEqual(rep.count, 1)
        XCTAssertEqual(lib.scan().packs.map(\.manifest.version), ["1.0.0"])
        let z2 = try makeZip(id: "alpha", version: "1.1.0")
        let i2 = indexJSON([("alpha", "1.1.0", z2, false)])
        rep = await catalog(lib, key, ["index.json": i2, "index.json.sig": sign(i2, with: key), "alpha-1.1.0.zip": z2]).refresh()
        XCTAssertEqual(rep.changed, ["alpha"])
        XCTAssertEqual(lib.scan().packs.map(\.manifest.version), ["1.1.0"])
        XCTAssertEqual(lib.installedVersions("alpha"), ["1.1.0", "1.0.0"], "留上一版当回退")
    }

    func testBadSignatureVoidsWholeRefreshKeepsPrevious() async throws {
        let key = Curve25519.Signing.PrivateKey(), evil = Curve25519.Signing.PrivateKey()
        let lib = library(key)
        let z1 = try makeZip(id: "alpha", version: "1.0.0")
        let i1 = indexJSON([("alpha", "1.0.0", z1, false)])
        _ = await catalog(lib, key, ["index.json": i1, "index.json.sig": sign(i1, with: key), "alpha-1.0.0.zip": z1]).refresh()
        let z2 = try makeZip(id: "alpha", version: "2.0.0"), zb = try makeZip(id: "beta", version: "1.0.0")
        let i2 = indexJSON([("alpha", "2.0.0", z2, false), ("beta", "1.0.0", zb, false)])
        let rep = await catalog(lib, key, ["index.json": i2, "index.json.sig": sign(i2, with: evil), "alpha-2.0.0.zip": z2, "beta-1.0.0.zip": zb]).refresh()
        XCTAssertEqual(rep.outcome, .badSignature)
        XCTAssertEqual(rep.errorKind, "signature")
        XCTAssertEqual(lib.scan().packs.map { "\($0.manifest.id)@\($0.manifest.version)" }, ["alpha@1.0.0"], "整次作废：沿用上一份，别的包也没装")
        // 签名被截断 / 乱码同样不过
        XCTAssertFalse(PackSignature.verify(i2, signature: Data("AAAA".utf8), keys: [key.publicKey.rawRepresentation.base64EncodedString()]))
    }

    func testHashMismatchVoidsWholeRefresh() async throws {
        let key = Curve25519.Signing.PrivateKey()
        let lib = library(key)
        let za = try makeZip(id: "alpha", version: "1.0.0"), zb = try makeZip(id: "beta", version: "1.0.0")
        let i = indexJSON([("alpha", "1.0.0", za, false), ("beta", "1.0.0", zb, false)])
        var tampered = zb; tampered.append(0)
        let rep = await catalog(lib, key, ["index.json": i, "index.json.sig": sign(i, with: key), "alpha-1.0.0.zip": za, "beta-1.0.0.zip": tampered]).refresh()
        XCTAssertEqual(rep.outcome, .badPackage("beta"))
        XCTAssertEqual(rep.errorKind, "hash")
        XCTAssertTrue(lib.scan().packs.isEmpty, "一个包验不过，整次作废，连验得过的 alpha 也不装")
        XCTAssertNil(lib.cachedIndex(), "目录也不落盘")
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: lib.root.path))?.filter { $0.hasPrefix(".staging") } ?? []
        XCTAssertTrue(leftovers.isEmpty, "暂存目录清干净")
    }

    func testIncompatibleMinAppNotLoaded() async throws {
        let key = Curve25519.Signing.PrivateKey()
        let lib = library(key, app: "0.52.1")
        let z = try makeZip(id: "alpha", version: "1.0.0", minApp: "0.53.0")
        var i = indexJSON([("alpha", "1.0.0", z, false)])
        var d = try JSONSerialization.jsonObject(with: i) as! [String: Any]
        var packs = d["packs"] as! [[String: Any]]; packs[0]["minApp"] = "0.53.0"; d["packs"] = packs
        i = try JSONSerialization.data(withJSONObject: d, options: [.sortedKeys])
        let rep = await catalog(lib, key, ["index.json": i, "index.json.sig": sign(i, with: key), "alpha-1.0.0.zip": z]).refresh()
        XCTAssertTrue(rep.ok); XCTAssertTrue(rep.changed.isEmpty)
        XCTAssertTrue(lib.scan().packs.isEmpty, "minApp 不满足不加载")
    }

    func testSeedUsedOfflineAndOnlineWinsWhenNewer() async throws {
        let key = Curve25519.Signing.PrivateKey()
        let seed = tmp.appendingPathComponent("seed")
        let sd = seed.appendingPathComponent("alpha"); try FileManager.default.createDirectory(at: sd, withIntermediateDirectories: true)
        try #"{"id":"alpha","version":"1.0.0","title":"seed","surfaces":["row"],"triggers":{"keyword":["a"]}}"#.write(to: sd.appendingPathComponent("pack.json"), atomically: true, encoding: .utf8)
        try "function answer(){return []}".write(to: sd.appendingPathComponent("main.js"), atomically: true, encoding: .utf8)
        let lib = library(key, seed: seed)
        XCTAssertEqual(lib.scan().packs.first?.origin, .seed, "断网 / 首次启动用种子包")
        let off = await catalog(lib, key, [:]).refresh()
        XCTAssertEqual(off.outcome, .offline)
        XCTAssertEqual(lib.scan().packs.first?.origin, .seed)
        let z = try makeZip(id: "alpha", version: "1.0.1")
        let i = indexJSON([("alpha", "1.0.1", z, false)])
        _ = await catalog(lib, key, ["index.json": i, "index.json.sig": sign(i, with: key), "alpha-1.0.1.zip": z]).refresh()
        XCTAssertEqual(lib.scan().packs.first?.manifest.version, "1.0.1"); XCTAssertEqual(lib.scan().packs.first?.origin, .installed)
        let zOld = try makeZip(id: "alpha", version: "0.9.0")
        let iOld = indexJSON([("alpha", "0.9.0", zOld, false)])
        _ = await catalog(lib, key, ["index.json": iOld, "index.json.sig": sign(iOld, with: key), "alpha-0.9.0.zip": zOld]).refresh()
        XCTAssertEqual(lib.scan().packs.first?.manifest.version, "1.0.1", "目录里版本更低不降级")
    }

    func testZipWithExtraFilesRejected() async throws {
        let key = Curve25519.Signing.PrivateKey()
        let lib = library(key)
        let dir = tmp.appendingPathComponent("evil"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try #"{"id":"alpha","version":"1.0.0"}"#.write(to: dir.appendingPathComponent("pack.json"), atomically: true, encoding: .utf8)
        try "".write(to: dir.appendingPathComponent("main.js"), atomically: true, encoding: .utf8)
        try "#!/bin/sh".write(to: dir.appendingPathComponent("run.sh"), atomically: true, encoding: .utf8)
        let out = tmp.appendingPathComponent("evil.zip")
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto"); p.arguments = ["-c", "-k", dir.path, out.path]; try p.run(); p.waitUntilExit()
        let z = try Data(contentsOf: out)
        let i = indexJSON([("alpha", "1.0.0", z, false)])
        let rep = await catalog(lib, key, ["index.json": i, "index.json.sig": sign(i, with: key), "alpha-1.0.0.zip": z]).refresh()
        XCTAssertEqual(rep.outcome, .badPackage("alpha"), "包里只许 pack.json / main.js / tests.json")
    }

    var lastScheduler: TickScheduler!

    @MainActor
    func moduleFixture(_ key: Curve25519.Signing.PrivateKey, files: [String: Data]) -> (PackModule, PanelProviderRegistry, CommandTable, PackLibrary) {
        let suite = UserDefaults(suiteName: "card56-\(UUID().uuidString)")!
        let providers = PanelProviderRegistry(), commands = CommandTable()
        let sched = TickScheduler(driver: ManualDriver(), plugins: { Set(ToolPlugin.allCases) })
        lastScheduler = sched
        let module = PackModule(store: PackStore(defaults: suite, directory: tmp), providers: providers, commands: commands, readouts: ReadoutCenter(plugins: { Set(ToolPlugin.allCases) }),
                                menus: MenuSectionRegistry(plugins: { Set(ToolPlugin.allCases) }), scheduler: sched,
                                overlay: OverlayHost(store: OverlayFrameStore(defaults: suite), presenter: .offscreen, screens: { [OverlayScreen(id: 0, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))] }),
                                hooks: PluginHooks(plugins: { Set(ToolPlugin.allCases) }, center: NotificationCenter(), scheduler: { sched }), defaults: suite, pluginLoaded: { true })
        let lib = library(key)
        module.install(library: lib, fetcher: FakeFetcher(files: files), base: URL(string: "https://example.test/packs/")!, keys: [key.publicKey.rawRepresentation.base64EncodedString()])
        module.workdayClock = { (nil, nil) }
        module.track = { _ in }
        return (module, providers, commands, lib)
    }

    @MainActor
    func testRevokedPackIsUnloadedAndUnregistered() async throws {
        let key = Curve25519.Signing.PrivateKey()
        let z = try makeZip(id: "hello-test", version: "1.0.0")
        let i1 = indexJSON([("hello-test", "1.0.0", z, false)])
        var files: [String: Data] = ["index.json": i1, "index.json.sig": sign(i1, with: key), "hello-test-1.0.0.zip": z]
        let (module, providers, _, _) = moduleFixture(key, files: files)
        await module.performRefresh()
        XCTAssertEqual(module.entries.map(\.id), ["hello-test"])
        XCTAssertTrue(providers.ids.contains("pack.hello-test"), "不更新 App：下一次取目录后口令就在面板里了")
        let hits = providers.hits(for: "hello-test", loaded: Set(ToolPlugin.allCases))
        XCTAssertEqual(hits.count, 1)
        // 撤下
        let i2 = indexJSON([("hello-test", "1.0.0", z, true)])
        files = ["index.json": i2, "index.json.sig": sign(i2, with: key), "hello-test-1.0.0.zip": z]
        let (module2, providers2, commands2, lib2) = moduleFixture(key, files: files)
        // 先把旧版装上，再用撤下的目录刷新
        _ = await PackCatalog(library: lib2, fetcher: FakeFetcher(files: ["index.json": i1, "index.json.sig": sign(i1, with: key), "hello-test-1.0.0.zip": z]), base: URL(string: "https://example.test/packs/")!,
                              keys: [key.publicKey.rawRepresentation.base64EncodedString()]).refresh()
        module2.reload()
        XCTAssertTrue(providers2.ids.contains("pack.hello-test"))
        await module2.performRefresh()
        XCTAssertTrue(module2.entries.isEmpty, "撤下：卸载")
        XCTAssertFalse(providers2.ids.contains("pack.hello-test"), "口令 unregister")
        XCTAssertNil(commands2.spec("pack.hello-test.open"), "命令也从表里移走")
        XCTAssertNil(module2.lastReport?.errorKind, "撤下不报错")
        // 目录说「又不撤了」，磁盘上还有这一版，下次取目录就回来
        let i3 = indexJSON([("hello-test", "1.0.0", z, false)])
        let back = PackCatalog(library: lib2, fetcher: FakeFetcher(files: ["index.json": i3, "index.json.sig": sign(i3, with: key), "hello-test-1.0.0.zip": z]), base: URL(string: "https://example.test/packs/")!,
                               keys: [key.publicKey.rawRepresentation.base64EncodedString()])
        _ = await back.refresh()
        module2.reload()
        XCTAssertEqual(module2.entries.map(\.id), ["hello-test"])
        _ = (module, providers)
    }

    @MainActor
    func testOfflineCatalogRetriesSoonThreeTimesThenWaitsForNextTick() async {
        let key = Curve25519.Signing.PrivateKey()
        let (module, _, _, _) = moduleFixture(key, files: [:])
        XCTAssertTrue(lastScheduler.subscriptionIDs.contains("packs.catalog"), "之后每 6 小时")
        XCTAssertTrue(lastScheduler.subscriptionIDs.contains("packs.catalog.boot"), "启动后 30 秒一次")
        for round in 1...4 {
            await module.performRefresh()
            XCTAssertEqual(lastScheduler.subscriptionIDs.contains("packs.catalog.retry"), round <= 3, "断网：1 分钟后再试，最多连试 3 次（第 \(round) 次）")
            lastScheduler.unsubscribe("packs.catalog.retry")
        }
    }

    @MainActor
    func testPluginUnloadedHidesPackFromPanel() async throws {
        let key = Curve25519.Signing.PrivateKey()
        let z = try makeZip(id: "hello-test", version: "1.0.0")
        let i = indexJSON([("hello-test", "1.0.0", z, false)])
        let (module, providers, _, _) = moduleFixture(key, files: ["index.json": i, "index.json.sig": sign(i, with: key), "hello-test-1.0.0.zip": z])
        await module.performRefresh()
        XCTAssertEqual(providers.hits(for: "hello-test", loaded: Set(ToolPlugin.allCases)).count, 1)
        XCTAssertEqual(providers.hits(for: "hello-test", loaded: Set(ToolPlugin.allCases).subtracting([.packs])).count, 0, "「趣味与在线小工具」没加载：面板里不以任何形式出现")
        module.setOn("hello-test", false)
        XCTAssertFalse(providers.ids.contains("pack.hello-test"), "单个包关掉：口令注销")
        XCTAssertTrue(module.activeEntries.isEmpty)
    }

    func testPacksPluginDefaultsOnAndCanBeTurnedOff() {
        let suite = UserDefaults(suiteName: "card56-\(UUID().uuidString)")!
        let store = ToolPluginStore(defaults: suite)
        XCTAssertTrue(store.isEnabled(.packs), "默认加载")
        XCTAssertFalse(store.isEnabled(.fx), "别的小工具仍然默认不加载")
        store.set(.packs, false)
        XCTAssertFalse(store.isEnabled(.packs))
        store.set(.packs, true)
        XCTAssertTrue(store.isEnabled(.packs))
    }

    // MARK: 种子包向量（Python 独立复算）逐条跑过真实运行时

    func testSalaryTickerVectorsThroughRealRuntime() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let dir = root.appendingPathComponent("packs/salary-ticker")
        let m = try XCTUnwrap(PackManifest(data: Data(contentsOf: dir.appendingPathComponent("pack.json"))))
        let src = try String(contentsOf: dir.appendingPathComponent("main.js"), encoding: .utf8)
        let doc = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("tests.json"))) as? [String: Any])
        let cases = try XCTUnwrap(doc["cases"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(cases.count, 15)
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let iso2 = ISO8601DateFormatter(); iso2.formatOptions = [.withInternetDateTime]
        var failures: [String] = []
        for c in cases {
            let name = c["name"] as? String ?? "?"
            let rt = PackRuntime(manifest: m, source: src, kv: PackKV(packID: "salary-ticker", directory: tmp))
            let nowS = c["now"] as! String
            let now = iso.date(from: nowS) ?? iso2.date(from: nowS)!
            var days: [String: HolidayTable.Day] = [:]
            for (k, v) in (c["calendar"] as? [String: String]) ?? [:] { days[k] = HolidayTable.Day(name: "x", date: k, isOff: v == "off") }
            let wd = c["workday"] as? [String: Any] ?? [:]
            var input = PackWorkProfileInput()
            for (k, v) in (c["profile"] as? [String: String]) ?? [:] { input[k] = v }
            let lunch = (wd["lunch"] as? [Int]).map { (start: $0[0], end: $0[1]) }
            let ctx = PackCallContext(now: now, timeZone: TimeZone(identifier: c["tz"] as? String ?? "UTC")!, language: c["language"] as? String ?? "zh-Hans",
                                      holidays: HolidayTable(days: days, years: [2026]), workProfile: PackWorkProfile.resolve(input, offwork: wd["offwork"] as? Int, lunchRule: lunch))
            let fn = PackRuntime.Fn(rawValue: c["fn"] as! String)!
            let r = await rt.call(fn, args: (c["args"] as? [Any]) ?? [[String: Any]()], context: ctx)
            guard case .success(let v) = r else { failures.append("\(name): \(r)"); continue }
            for (path, want) in c["expect"] as! [String: Any] {
                var got: Any? = v.raw
                if !path.isEmpty { for part in path.split(separator: ".") { if let a = got as? [Any], let i = Int(part), i < a.count { got = a[i] } else { got = (got as? [String: Any])?[String(part)] } } }
                if let w = want as? [String: Any], let approx = w["approx"] as? Double {
                    if abs(((got as? NSNumber)?.doubleValue ?? .nan) - approx) > (w["tol"] as? Double ?? 1e-9) { failures.append("\(name) \(path): \(String(describing: got)) ≠ \(approx)") }
                } else if want is NSNull {
                    if got != nil, !(got is NSNull) { failures.append("\(name) \(path): 期望 null，实际 \(String(describing: got))") }
                } else if "\(got ?? "nil")" != "\(want)" {
                    failures.append("\(name) \(path): \(String(describing: got)) ≠ \(want)")
                }
            }
        }
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: "\n"))
    }
}

extension Result {
    var failureValue: Failure? { if case .failure(let f) = self { return f } else { return nil } }
}
