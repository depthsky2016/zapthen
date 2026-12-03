import XCTest
import SwiftUI
@testable import NextStepKit

/// 假的系统：记录每一次「写」，单测永远不会碰 作者 的设备、访达设置、外观、蓝牙或网络
final class FakeSystem: SystemPort, SystemMetersPort {
    var devices: [AudioDevice] = []
    var defaultOut: UInt32?, defaultIn: UInt32?
    var muteSupported: [UInt32: Bool] = [:]          // 设备 → 当前静音值（没有 = 不支持属性）
    var volumes: [UInt32: Float] = [:]
    var dark = false
    var defaultsStore: [String: String] = [:]
    var bluetooth: [BluetoothDevice] = []
    var writes: [String] = []
    var finderRestarts = 0
    var locks = 0, savers = 0, displaySleeps = 0
    var speedCompletion: ((Data?) -> Void)?
    var speedTimeout: TimeInterval?
    var net = NetCounters(rx: 0, tx: 0), cpu = CPUTicks(busy: 0, total: 0), mem = MemoryInfo(usedBytes: 8 << 30, totalBytes: 16 << 30)
    var netCalls = 0, cpuCalls = 0, memCalls = 0

    func audioDevices() -> [AudioDevice] { devices }
    func defaultDevice(input: Bool) -> UInt32? { input ? defaultIn : defaultOut }
    func setDefaultDevice(_ id: UInt32, input: Bool) -> Bool { writes.append("default \(input ? "in" : "out") \(id)"); if input { defaultIn = id } else { defaultOut = id }; return true }
    func micMute(_ device: UInt32) -> Bool? { muteSupported[device] }
    func setMicMute(_ device: UInt32, _ muted: Bool) -> Bool { writes.append("mute \(device) \(muted)"); muteSupported[device] = muted; return true }
    func micVolume(_ device: UInt32) -> Float? { volumes[device] }
    func setMicVolume(_ device: UInt32, _ volume: Float) -> Bool { writes.append("volume \(device) \(volume)"); volumes[device] = volume; return true }
    func isDark() -> Bool { dark }
    func setDark(_ dark: Bool, done: @escaping (Bool) -> Void) { writes.append("dark \(dark)"); self.dark = dark; done(true) }
    func readDefault(domain: String, key: String) -> String? { defaultsStore[domain + "." + key] }
    func writeBool(domain: String, key: String, _ value: Bool) { writes.append("defaults write \(key) \(value)"); defaultsStore[domain + "." + key] = value ? "1" : "0" }
    func deleteDefault(domain: String, key: String) { writes.append("defaults delete \(key)"); defaultsStore[domain + "." + key] = nil }
    func restartFinder() { finderRestarts += 1 }
    func lockScreen() { locks += 1 }
    func startScreenSaver() { savers += 1 }
    func sleepDisplay() { displaySleeps += 1 }
    func pairedBluetooth() -> [BluetoothDevice] { bluetooth }
    func setBluetooth(_ address: String, connected: Bool, done: @escaping (Bool) -> Void) {
        writes.append("bt \(address) \(connected)")
        if let i = bluetooth.firstIndex(where: { $0.address == address }) { bluetooth[i].isConnected = connected }
        done(true)
    }
    func runNetworkQuality(timeout: TimeInterval, done: @escaping (Data?) -> Void) { speedTimeout = timeout; speedCompletion = done; writes.append("networkQuality") }
    func netCounters() -> NetCounters? { netCalls += 1; return net }
    func cpuTicks() -> CPUTicks? { cpuCalls += 1; return cpu }
    func memory() -> MemoryInfo? { memCalls += 1; return mem }
    var meterCalls: Int { netCalls + cpuCalls + memCalls }
    var systemWrites: [String] { writes }
}

enum Dev {
    static let speaker = AudioDevice(id: 1, uid: "spk", name: "示例扬声器", transport: .builtIn, isInput: false, isOutput: true)
    static let builtinMic = AudioDevice(id: 2, uid: "mic", name: "示例内置麦克风", transport: .builtIn, isInput: true, isOutput: false)
    static let buds = AudioDevice(id: 3, uid: "buds", name: "示例 AirPods", transport: .bluetooth, isInput: true, isOutput: true)
    static let usbMic = AudioDevice(id: 4, uid: "usb", name: "Example USB Mic", transport: .usb, isInput: true, isOutput: false)
    static let virtual = AudioDevice(id: 5, uid: "virt", name: "Example Virtual", transport: .virtual, isInput: true, isOutput: true)
    static let all = [speaker, builtinMic, buds, usbMic, virtual]
}

private func isolatedDefaults() -> UserDefaults { UserDefaults(suiteName: "card40-\(UUID().uuidString)")! }

// MARK: - A. 设备匹配、麦克风静音、访达可还原、测速

@MainActor
final class Card40SwitchTests: XCTestCase {
    func testHeadphonesSpeakersAndNames() {
        XCTAssertEqual(AudioMatcher.matches("耳机", devices: Dev.all).map(\.device.uid), ["buds"], "「耳机」= 蓝牙或名字带耳机类词的输出设备，不含扬声器和虚拟设备")
        XCTAssertEqual(AudioMatcher.matches("扬声器", devices: Dev.all).map(\.device.uid), ["spk"])
        XCTAssertEqual(AudioMatcher.matches("headphones", devices: Dev.all).map(\.device.uid), ["buds"])
        XCTAssertEqual(AudioMatcher.matches("切到耳机", devices: Dev.all).map(\.device.uid), ["buds"], "「切到」前缀剥掉")
        XCTAssertEqual(AudioMatcher.matches("麦克风", devices: Dev.all).filter(\.asInput).map(\.device.uid).sorted(), ["buds", "mic", "usb", "virt"])
        let byName = AudioMatcher.matches("airpods", devices: Dev.all)
        XCTAssertEqual(byName.map { "\($0.device.uid)-\($0.asInput)" }, ["buds-false"], "按名字匹配：输出一台（同一台的输入不重复列）")
        XCTAssertEqual(AudioMatcher.matches("usb", devices: Dev.all).map { "\($0.device.uid)-\($0.asInput)" }, ["usb-true"])
        XCTAssertTrue(AudioMatcher.matches("天气", devices: Dev.all).isEmpty, "不像设备的话一行都不出")
        XCTAssertTrue(AudioMatcher.matches("a", devices: Dev.all).isEmpty, "单个字符不按名字匹配")
        XCTAssertTrue(AudioMatcher.matches("耳机", devices: []).isEmpty)
    }

    func testCycleSkipsVirtualAndWraps() {
        XCTAssertEqual(AudioMatcher.next(after: 1, in: Dev.all, input: false)?.uid, "buds")
        XCTAssertEqual(AudioMatcher.next(after: 3, in: Dev.all, input: false)?.uid, "spk", "虚拟设备跳过，回到第一台")
        XCTAssertEqual(AudioMatcher.next(after: nil, in: Dev.all, input: true)?.uid, "mic")
        XCTAssertNil(AudioMatcher.next(after: 1, in: [], input: false))
    }

    func testMicMuteUsesPropertyAndRestores() {
        let f = FakeSystem(); f.devices = Dev.all; f.defaultIn = 2; f.muteSupported[2] = false
        let m = MicMuteEngine(port: f, defaults: isolatedDefaults())
        XCTAssertFalse(m.isMuted()); XCTAssertTrue(m.canMute())
        XCTAssertEqual(m.toggle(), true); XCTAssertTrue(m.isMuted()); XCTAssertEqual(f.muteSupported[2], true)
        XCTAssertEqual(m.toggle(), false); XCTAssertFalse(m.isMuted()); XCTAssertEqual(f.muteSupported[2], false)
    }

    func testMicMuteFallsBackToVolumeZeroAndRemembersOriginal() {
        let f = FakeSystem(); f.devices = Dev.all; f.defaultIn = 4; f.volumes[4] = 0.62
        let m = MicMuteEngine(port: f, defaults: isolatedDefaults())
        XCTAssertTrue(m.mute()); XCTAssertEqual(f.volumes[4], 0); XCTAssertTrue(m.isMuted())
        XCTAssertTrue(m.mute(), "已经静音时再静音：不覆盖记下的原音量"); XCTAssertEqual(f.writes.filter { $0.hasPrefix("volume") }.count, 2)
        XCTAssertTrue(m.unmute()); XCTAssertEqual(f.volumes[4], 0.62, "恢复到静音前的音量"); XCTAssertFalse(m.isMuted())
    }

    func testVolumeZeroSetByTheUserIsNotAMute() {
        let f = FakeSystem(); f.devices = Dev.all; f.defaultIn = 4; f.volumes[4] = 0
        let m = MicMuteEngine(port: f, defaults: isolatedDefaults())
        XCTAssertFalse(m.isMuted(), "用户自己把音量拉到 0 不算静音：不出红点、不当成在开会")
        XCTAssertTrue(m.mute()); XCTAssertEqual(f.volumes[4], 0, "原本就是 0 时记一个合理的恢复值")
        XCTAssertTrue(m.unmute()); XCTAssertEqual(f.volumes[4], 0.75)
    }

    func testMicThatCannotBeMutedSaysSo() {
        let f = FakeSystem(); f.devices = Dev.all; f.defaultIn = 2
        let m = MicMuteEngine(port: f, defaults: isolatedDefaults())
        XCTAssertFalse(m.canMute()); XCTAssertNil(m.toggle()); XCTAssertTrue(f.writes.isEmpty)
        let none = FakeSystem(); XCTAssertFalse(MicMuteEngine(port: none, defaults: isolatedDefaults()).mute())
    }

    // 藏桌面可还原（退出标准 2）
    func testHideDesktopRestoresAbsentOriginal() {
        let f = FakeSystem(); let d = isolatedDefaults()
        let t = FinderToggler(port: f, defaults: d)
        XCTAssertFalse(t.isActive(.hideDesktop))
        XCTAssertTrue(t.toggle(.hideDesktop)); XCTAssertTrue(t.isActive(.hideDesktop)); XCTAssertEqual(t.savedOriginal(.hideDesktop), "<absent>")
        XCTAssertEqual(f.defaultsStore["com.apple.finder.CreateDesktop"], "0")
        XCTAssertFalse(t.toggle(.hideDesktop)); XCTAssertFalse(t.isActive(.hideDesktop))
        XCTAssertNil(f.defaultsStore["com.apple.finder.CreateDesktop"], "原来没设过：恢复 = 删掉这一项，回到系统默认")
        XCTAssertNil(t.savedOriginal(.hideDesktop)); XCTAssertEqual(f.finderRestarts, 2)
    }

    func testHideDesktopRestoresExplicitTrueOriginal() {
        let f = FakeSystem(); f.defaultsStore["com.apple.finder.CreateDesktop"] = "1"
        let t = FinderToggler(port: f, defaults: isolatedDefaults())
        XCTAssertTrue(t.toggle(.hideDesktop)); XCTAssertEqual(t.savedOriginal(.hideDesktop), "1")
        XCTAssertFalse(t.toggle(.hideDesktop)); XCTAssertEqual(f.defaultsStore["com.apple.finder.CreateDesktop"], "1", "恢复成原来明确写着的值")
    }

    func testShowHiddenFilesRoundTripAndUserSetState() {
        let f = FakeSystem(); f.defaultsStore["com.apple.finder.AppleShowAllFiles"] = "0"
        let t = FinderToggler(port: f, defaults: isolatedDefaults())
        XCTAssertTrue(t.toggle(.hiddenFiles)); XCTAssertEqual(f.defaultsStore["com.apple.finder.AppleShowAllFiles"], "1")
        XCTAssertFalse(t.toggle(.hiddenFiles)); XCTAssertEqual(f.defaultsStore["com.apple.finder.AppleShowAllFiles"], "0")
        // 用户自己在系统里改成了显示：没有记过原值，关掉 = 回到默认（删掉）
        f.defaultsStore["com.apple.finder.AppleShowAllFiles"] = "1"
        XCTAssertTrue(t.isActive(.hiddenFiles)); XCTAssertFalse(t.toggle(.hiddenFiles)); XCTAssertNil(f.defaultsStore["com.apple.finder.AppleShowAllFiles"])
    }

    func testSpeedParserAndFormat() {
        let json = #"{"dl_throughput": 245600000, "ul_throughput": 38100000, "responsiveness": 1200, "base_rtt": 18.5, "interface_name": "en0"}"#
        let r = SpeedTestParser.parse(Data(json.utf8), at: Date(timeIntervalSince1970: 0))!
        XCTAssertEqual(r.downMbps, 245.6, accuracy: 0.001); XCTAssertEqual(r.upMbps, 38.1, accuracy: 0.001)
        XCTAssertEqual(SpeedTestParser.line(r), "↓ 246 Mbps  ↑ 38.1 Mbps")
        XCTAssertEqual(SpeedTestParser.mbps(1300), "1.3 Gbps"); XCTAssertEqual(SpeedTestParser.mbps(8.04), "8.0 Mbps")
        XCTAssertNil(SpeedTestParser.parse(Data("not json".utf8), at: Date())); XCTAssertNil(SpeedTestParser.parse(Data("{}".utf8), at: Date()))
    }

    func testSpeedRunnerOnlyRunsOnStartAndTimesOutAt60() {
        let f = FakeSystem(); var t = Date(timeIntervalSince1970: 1000)
        let r = SpeedTestRunner(now: { t })
        XCTAssertEqual(r.state, .idle); XCTAssertEqual(r.runCount, 0); XCTAssertTrue(f.writes.isEmpty, "没点之前一个请求都没有")
        var finished: [SpeedResult?] = []
        XCTAssertTrue(r.start(port: f) { finished.append($0) })
        XCTAssertEqual(f.speedTimeout, 60); XCTAssertTrue(r.isRunning)
        XCTAssertFalse(r.start(port: f), "跑着的时候再点：不重复开始"); XCTAssertEqual(r.runCount, 1)
        t = t.addingTimeInterval(12); XCTAssertEqual(r.text(at: t), L("测速中… %lld 秒", 12))
        f.speedCompletion?(Data(#"{"dl_throughput": 100000000, "ul_throughput": 20000000}"#.utf8))
        let exp = expectation(description: "done"); DispatchQueue.main.async { exp.fulfill() }; wait(for: [exp], timeout: 2)
        XCTAssertEqual(r.lastResult?.downMbps, 100); XCTAssertEqual(finished.count, 1)
        XCTAssertTrue(r.start(port: f)); f.speedCompletion?(nil)
        let exp2 = expectation(description: "failed"); DispatchQueue.main.async { exp2.fulfill() }; wait(for: [exp2], timeout: 2)
        if case .failed = r.state {} else { XCTFail("超时 / 失败：状态是 failed") }
        XCTAssertEqual(r.text(at: t), L("测速没有完成，过会再试"))
    }
}

// MARK: - B. 读数：零采样、网速换算、进度、节气

@MainActor
final class Card40ReadoutTests: XCTestCase {
    func testNetSpeedFromCounterDelta() {
        let f = FakeSystem(); let hub = SystemMeterHub(); hub.port = f
        let t0 = Date(timeIntervalSince1970: 1000)
        f.net = NetCounters(rx: 1_000_000, tx: 100_000); hub.sample(now: t0, kinds: [.net]); XCTAssertNil(hub.netSpeed, "第一次只做基线")
        f.net = NetCounters(rx: 1_000_000 + 2_097_152, tx: 100_000 + 204_800); hub.sample(now: t0.addingTimeInterval(2), kinds: [.net])
        XCTAssertEqual(hub.netSpeed!.down, 1_048_576, accuracy: 0.5); XCTAssertEqual(hub.netSpeed!.up, 102_400, accuracy: 0.5)
        XCTAssertEqual(MeterFormat.rate(1_048_576), "1.0 MB/s"); XCTAssertEqual(MeterFormat.rate(102_400), "100 KB/s")
        XCTAssertEqual(MeterFormat.rate(1023), "1023 B/s"); XCTAssertEqual(MeterFormat.rate(51_200), "50.0 KB/s")
        XCTAssertEqual(MeterFormat.compact(1_048_576), "1.0M"); XCTAssertEqual(MeterFormat.compact(87_040), "85K")
        // 计数回退（接口重置）或隔太久：不出速率
        f.net = NetCounters(rx: 5, tx: 5); hub.sample(now: t0.addingTimeInterval(4), kinds: [.net]); XCTAssertNil(hub.netSpeed)
        f.net = NetCounters(rx: 9_999_999, tx: 9); hub.sample(now: t0.addingTimeInterval(64), kinds: [.net]); XCTAssertNil(hub.netSpeed, "隔了 60 秒：不把一分钟的流量平均成速率")
    }

    func testCPUAndMemory() {
        let f = FakeSystem(); let hub = SystemMeterHub(); hub.port = f
        let t0 = Date(timeIntervalSince1970: 0)
        f.cpu = CPUTicks(busy: 100, total: 1000); hub.sample(now: t0, kinds: [.cpu, .memory])
        f.cpu = CPUTicks(busy: 400, total: 2000); hub.sample(now: t0.addingTimeInterval(2), kinds: [.cpu, .memory])
        XCTAssertEqual(hub.cpu!, 0.3, accuracy: 1e-9)
        XCTAssertEqual(hub.cpuReadout(now: t0).value, L("CPU %lld%%", 30))
        XCTAssertEqual(hub.memoryReadout(now: t0).bar, L("内存 %lld%%", 50)); XCTAssertEqual(hub.memoryReadout(now: t0).value, L("内存 %@ / %@ GB", "8.0", "16.0"))
    }

    func testOnlyPhysicalInterfacesCount() {
        for n in ["en0", "en5"] { XCTAssertTrue(NetInterfacePolicy.counts(n), n) }
        for n in ["lo0", "utun3", "awdl0", "llw0", "bridge0", "gif0", "ap1", "anpi0"] { XCTAssertFalse(NetInterfacePolicy.counts(n), "\(n)：隧道、回环、AirDrop、网桥不重复算流量") }
    }

    // 退出标准 1：读数不可见时零采样
    func testZeroSamplingWhenNothingIsVisibleOrSelected() async {
        let h = ModuleHarness()
        h.loaded = [.systemReadout, .systemSwitch, .timeProgress]
        h.advance(by: 120)
        XCTAssertEqual(h.fake.meterCalls, 0, "没有任何读数可见、菜单栏读数关着：零采样")
        XCTAssertEqual(h.sched.wakeCount, 0, "调度器零唤醒（订阅没活就不排计划）")
        h.module.settings.setInMenu("net", true)
        h.advance(by: 120)
        XCTAssertEqual(h.fake.meterCalls, 0, "勾了「进下拉」但菜单没打开：仍然零采样")
        h.sched.setVisible(true, source: "menu")
        h.advance(by: 10)
        XCTAssertGreaterThan(h.fake.netCalls, 0, "菜单打开着：采网速"); XCTAssertEqual(h.fake.cpuCalls, 0, "只采勾了的那一项"); XCTAssertEqual(h.fake.memCalls, 0)
        h.sched.setVisible(false, source: "menu")
        let n = h.fake.meterCalls
        h.advance(by: 120)
        XCTAssertEqual(h.fake.meterCalls, n, "菜单关上：马上停")
    }

    func testBarReadoutSelectionSamplesEvenWhenHiddenAndStopsWhenUnloaded() {
        let h = ModuleHarness()
        h.loaded = [.systemReadout]
        h.module.settings.barEnabled = true; h.module.settings.barSelection = "cpu"
        h.advance(by: 10)
        XCTAssertGreaterThan(h.fake.cpuCalls, 0, "菜单栏读数选中了 CPU：不可见也采"); XCTAssertEqual(h.fake.netCalls, 0)
        h.loaded = []; h.sched.pluginsChanged()
        let n = h.fake.meterCalls; h.advance(by: 60)
        XCTAssertEqual(h.fake.meterCalls, n, "插件卸载：自动停")
        h.loaded = [.systemReadout]; h.module.settings.barSelection = "worldclock"; h.sched.poke()
        let m = h.fake.meterCalls; h.advance(by: 60)
        XCTAssertEqual(h.fake.meterCalls, m, "选的不是实时量（世界时钟）：不采样")
    }

    // 退出标准 3：节气和香港天文台一致（Python 独立复算见 scripts/verify_system_pack.py）
    static let hko: [Int: [String]] = [
        2026: ["01-05", "01-20", "02-04", "02-18", "03-05", "03-20", "04-05", "04-20", "05-05", "05-21", "06-05", "06-21", "07-07", "07-23", "08-07", "08-23", "09-07", "09-23", "10-08", "10-23", "11-07", "11-22", "12-07", "12-22"],
        2027: ["01-05", "01-20", "02-04", "02-19", "03-06", "03-21", "04-05", "04-20", "05-06", "05-21", "06-06", "06-21", "07-07", "07-23", "08-08", "08-23", "09-08", "09-23", "10-08", "10-23", "11-07", "11-22", "12-07", "12-22"],
    ]

    func testSolarTermsMatchHongKongObservatoryFor2026And2027() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        for (year, want) in Self.hko {
            let inst = SolarTerms.instants(year: year)
            XCTAssertEqual(inst.count, 24)
            let got = inst.map { d -> String in let c = cal.dateComponents([.month, .day], from: d); return String(format: "%02d-%02d", c.month!, c.day!) }
            XCTAssertEqual(got, want, "\(year)")
            XCTAssertEqual(inst, inst.sorted(), "按时间升序")
        }
        XCTAssertEqual(SolarTerms.names[3], "雨水"); XCTAssertEqual(SolarTerms.names.count, 24)
    }

    func testDayNamesToday() {
        let tz = TimeZone(identifier: "Asia/Shanghai")!
        func day(_ s: String) -> Date { ISO8601DateFormatter().date(from: s + "T12:00:00+08:00")! }
        XCTAssertTrue(DayNames.names(on: day("2026-11-07"), tz: tz, language: "zh-Hans").contains("立冬"))
        XCTAssertEqual(DayNames.names(on: day("2026-10-30"), tz: tz, language: "zh-Hans"), [], "平常的一天：什么都不出")
        XCTAssertTrue(DayNames.names(on: day("2026-10-01"), tz: tz, language: "zh-Hans").contains("国庆节"))
        XCTAssertEqual(DayNames.text(["立冬"]), L("今天是%@", "立冬")); XCTAssertNil(DayNames.text([]))
        XCTAssertFalse(DayNames.names(on: day("2026-06-18"), tz: tz, language: "zh-Hans").contains("618"), "购物节不当作今天的日子")
        Localizer.languageOverride = "en"; defer { Localizer.languageOverride = "zh-Hans" }
        XCTAssertEqual(SolarTerms.localizedName(20), "Start of Winter")
    }

    func testTimeProgressMatchesPython() {
        let cal = TimeProgress.calendar(TimeZone(identifier: "Asia/Shanghai")!)
        func at(_ s: String) -> Date { ISO8601DateFormatter().date(from: s + "+08:00")! }
        let a = at("2026-10-31T12:00:00")                     // Python：年 83.1507 月 98.3871 周 78.5714 人生 46.0387
        XCTAssertEqual(TimeProgress.year(a, cal) * 100, 83.1507, accuracy: 0.001); XCTAssertEqual(TimeProgress.percent(TimeProgress.year(a, cal)), 83)
        XCTAssertEqual(TimeProgress.month(a, cal) * 100, 98.3871, accuracy: 0.001); XCTAssertEqual(TimeProgress.week(a, cal) * 100, 78.5714, accuracy: 0.001)
        XCTAssertEqual(TimeProgress.life(birthYear: 1990, now: a, cal) * 100, 46.0387, accuracy: 0.001)
        let jan1 = at("2026-01-01T00:00:00")                  // 年 0 月 0 周 42.8571（周四）
        XCTAssertEqual(TimeProgress.year(jan1, cal), 0); XCTAssertEqual(TimeProgress.week(jan1, cal) * 100, 42.8571, accuracy: 0.001)
        let end = at("2026-12-31T23:59:00")                   // 年 99.9998：没走完不显示 100
        XCTAssertEqual(TimeProgress.percent(TimeProgress.year(end, cal)), 99); XCTAssertEqual(TimeProgress.percent(1.0), 100)
        let leap = at("2028-02-29T12:00:00")                  // 年 16.2568 月 98.2759 周 21.4286
        XCTAssertEqual(TimeProgress.year(leap, cal) * 100, 16.2568, accuracy: 0.001); XCTAssertEqual(TimeProgress.month(leap, cal) * 100, 98.2759, accuracy: 0.001); XCTAssertEqual(TimeProgress.week(leap, cal) * 100, 21.4286, accuracy: 0.001)
        XCTAssertNil(TimeProgress.value(.life, now: a, birthYear: nil, cal), "没填出生年：没有人生进度")
        XCTAssertEqual(TimeProgress.text(.year, percent: 83), L("今年已过 %lld%%", 83))
    }

    func testWorldClock() {
        let t = ISO8601DateFormatter().date(from: "2026-10-31T04:05:00Z")!       // 纽约 00:05（夏令时 UTC-4），东京 13:05
        XCTAssertEqual(WorldClock.entry(zoneID: "America/New_York", now: t, language: "zh-Hans")?.time, "00:05")
        XCTAssertEqual(WorldClock.entry(zoneID: "Asia/Tokyo", now: t, language: "en")?.time, "13:05")
        XCTAssertEqual(WorldClock.text(zoneIDs: ["Asia/Tokyo", "America/New_York", "Europe/London"], now: t, language: "en")?.components(separatedBy: " · ").count, 2, "最多两座城市")
        XCTAssertNil(WorldClock.text(zoneIDs: [], now: t, language: "en")); XCTAssertNil(WorldClock.entry(zoneID: "Nowhere/City", now: t, language: "en"))
        XCTAssertFalse(WorldClock.choices.isEmpty); XCTAssertEqual(Set(WorldClock.choices.map(\.id)).count, WorldClock.choices.count, "按时区去重")
    }

    func testTodayLineFallbackNeverLandsOnAnUnloadedCountdown() {
        XCTAssertEqual(ScheduleModule.fallbackCommand(for: [.timeProgress]), "system.timesettings", "只有时间进度：回车去时间进度设置")
        XCTAssertEqual(ScheduleModule.fallbackCommand(for: [.dayName, .timeProgress]), "system.timesettings")
        XCTAssertEqual(ScheduleModule.fallbackCommand(for: [.countdown, .timeProgress]), ScheduleModule.countdownManageID, "有倒数日：照旧")
        XCTAssertEqual(ScheduleModule.fallbackCommand(for: [.nextMeeting, .timeProgress]), ScheduleModule.meetingSettingsID)
        XCTAssertEqual(ScheduleModule.fallbackCommand(for: []), ScheduleModule.countdownManageID, "原行为不变")
    }

    func testTodayLineOrderAndMaxThreeSegments() {
        let t = Date()
        func r(_ id: String, _ slot: Readout.TodaySlot) -> Readout { Readout(id: id, title: id, value: id, updatedAt: t, today: slot) }
        let line = TodayLine.make([r("progress", .timeProgress), r("dayname", .dayName), r("countdown", .countdown), r("meeting", .nextMeeting), r("health", .health)], paused: false, hasWater: false, showHomeLine: true)
        XCTAssertEqual(line?.text, ["meeting", "health", "countdown"].joined(separator: TodayLine.separator), "优先级：下一场会 → 健康 → 倒数日 → 今天的日子 → 时间进度；最多 3 段")
        let only = TodayLine.make([r("progress", .timeProgress), r("dayname", .dayName)], paused: false, hasWater: false, showHomeLine: true)
        XCTAssertEqual(only?.text, "dayname" + TodayLine.separator + "progress")
        XCTAssertLessThan(Readout.TodaySlot.countdown, Readout.TodaySlot.dayName)
    }
}

// MARK: - C. 菜单栏读数：合并规则与长度上限

@MainActor
final class Card40BarTests: XCTestCase {
    func testDisabledMeansNoMergeAndOriginalIconsStay() {
        XCTAssertNil(BarComposer.layout(enabled: false, timer: "24:10", keepAwake: "1:58:00", selected: "↓1M"))
    }

    func testMergeOrderAndSymbol() {
        let l = BarComposer.layout(enabled: true, timer: "24:10", keepAwake: "1:58", selected: "83%")!
        XCTAssertEqual(l.text, "24:10 · ☕︎ 1:58 · 83%"); XCTAssertTrue(l.mergesTimer); XCTAssertTrue(l.mergesKeepAwake); XCTAssertEqual(l.symbol, "timer")
        let a = BarComposer.layout(enabled: true, timer: nil, keepAwake: "0:30", selected: nil)!
        XCTAssertEqual(a.symbol, "cup.and.saucer.fill"); XCTAssertFalse(a.mergesTimer); XCTAssertTrue(a.mergesKeepAwake); XCTAssertEqual(a.text, "0:30", "只有防休眠：图标已经是杯子，不再重复标记")
        let s = BarComposer.layout(enabled: true, timer: nil, keepAwake: nil, selected: "今年 83%", selectedSymbol: "hourglass")!
        XCTAssertEqual(s.text, "今年 83%"); XCTAssertEqual(s.symbol, "hourglass"); XCTAssertFalse(s.mergesTimer)
    }

    func testWidthLimitDropsSelectedFirstThenClips() {
        XCTAssertEqual(BarComposer.columns("今年 83%"), 8); XCTAssertEqual(BarComposer.columns("abc"), 3)
        let long = BarComposer.layout(enabled: true, timer: "59:59", keepAwake: "12:59:59", selected: "↓999.9M ↑999.9M")!
        XCTAssertLessThanOrEqual(BarComposer.columns(long.text), BarComposer.maxColumns)
        XCTAssertEqual(long.text, "59:59 · ☕︎ 12:59:59", "放不下时先丢选中的读数，计时器和防休眠保留")
        let solo = BarComposer.layout(enabled: true, timer: nil, keepAwake: nil, selected: String(repeating: "宽", count: 20))!
        XCTAssertLessThanOrEqual(BarComposer.columns(solo.text), BarComposer.maxSelectedColumns); XCTAssertTrue(solo.text.hasSuffix("…"))
        XCTAssertEqual(BarComposer.clip("hello", columns: 5), "hello"); XCTAssertEqual(BarComposer.clip("hello world", columns: 5), "hell…")
    }

    /// 8 种界面语言下，菜单栏读数候选的最长写法都不超过上限（不靠截断）
    func testEveryLanguageFitsTheBarLimit() {
        defer { Localizer.languageOverride = "zh-Hans" }
        let langs = ["zh-Hans", "zh-Hant", "en", "ja", "ko", "de", "fr", "es"]
        for lang in langs {
            Localizer.languageOverride = lang
            var texts: [String] = TimeProgress.Kind.allCases.map { TimeProgress.barText($0, percent: 99) }
            texts += [L("CPU %lld%%", 100), L("内存 %lld%%", 100), "↓1.2M ↑85K", "CPU …", L("内存") + " …"]
            let hub = SystemMeterHub(); let t = Date()
            texts.append(hub.cpuReadout(now: t).barText); texts.append(hub.memoryReadout(now: t).barText)
            for s in texts { XCTAssertLessThanOrEqual(BarComposer.columns(s), BarComposer.maxSelectedColumns, "\(lang): \(s)") }
            // 节气名在菜单栏上只放今天一个，放不下的由 BarComposer 截断，不撑宽菜单栏
            for i in 0..<24 {
                let name = SolarTerms.localizedName(i)
                XCTAssertNotEqual(name, SolarTerms.names[i].isEmpty ? "" : "\u{0}", lang)
                XCTAssertLessThanOrEqual(BarComposer.columns(BarComposer.clip(name, columns: BarComposer.maxSelectedColumns)), BarComposer.maxSelectedColumns, "\(lang): \(name)")
            }
            let full = BarComposer.layout(enabled: true, timer: "24:10", keepAwake: nil, selected: TimeProgress.barText(.life, percent: 99))!
            XCTAssertLessThanOrEqual(BarComposer.columns(full.text), BarComposer.maxColumns, lang)
            XCTAssertTrue(full.text.contains(TimeProgress.barText(.life, percent: 99)), "\(lang)：计时器 + 一个进度读数放得下")
        }
    }

    func testModuleMergesOnlyWhenEnabledAndLoaded() {
        let h = ModuleHarness()
        h.module.timerText = { "24:10" }; h.module.keepAwakeText = { "1:58:00" }
        h.loaded = [.systemReadout]
        XCTAssertNil(h.module.barLayout(), "默认关"); XCTAssertFalse(h.module.barIsMerging)
        h.module.settings.barEnabled = true; h.module.settings.barSelection = "worldclock"
        h.module.settings.worldClocks = ["Asia/Tokyo"]
        let l = h.module.barLayout()!
        XCTAssertTrue(l.mergesTimer && l.mergesKeepAwake); XCTAssertTrue(h.module.barIsMerging); XCTAssertTrue(l.text.hasPrefix("24:10 · ☕︎ 1:58:00"))
        h.loaded = []
        XCTAssertNil(h.module.barLayout(), "系统读数没加载：不合并，计时器和防休眠恢复各自的图标"); XCTAssertFalse(h.module.barIsMerging)
        h.loaded = [.systemReadout]; h.module.settings.barEnabled = false
        XCTAssertNil(h.module.barLayout(), "关掉就恢复原样")
    }

    func testCandidatesOnlyFromLoadedPlugins() {
        XCTAssertEqual(BarCandidate.all(loaded: []).count, 0)
        let ids = BarCandidate.all(loaded: [.systemReadout, .timeProgress, .quotes, .countdown]).map(\.id)
        XCTAssertEqual(ids, ["net", "cpu", "memory", "worldclock", "progress.year", "progress.month", "progress.week", "progress.life", "quote", "countdown"])
        let q = BarCandidate.all(loaded: [.quotes]).first!
        XCTAssertEqual(q.pick(from: [Readout(id: "quote.sh600519", title: "q", value: "1", updatedAt: Date()), Readout(id: "net", title: "n", value: "2", updatedAt: Date())])?.id, "quote.sh600519")
        XCTAssertEqual(BarCandidate.all(loaded: [.systemReadout]).first { $0.id == "net" }?.meter, .net)
    }
}

// MARK: - 装配用的小台架：独立的注册表、调度器、设置，不碰全局单例

@MainActor
final class ModuleHarness {
    var loaded: Set<ToolPlugin> = [.systemSwitch, .systemReadout, .timeProgress]
    let fake = FakeSystem()
    let clock = FakeClock()
    let driver = ManualDriver()
    var sched: TickScheduler!
    var module: SystemModule!
    let commands = CommandTable()
    let registry = PanelProviderRegistry()
    var menus: MenuSectionRegistry!
    var readouts: ReadoutCenter!
    var hooks: PluginHooks!
    let dots = StatusDotCenter()
    let bus = SystemSignalBus()
    var permissions: OptionalPermissions!
    let backend = FakeAuthBackend()
    var messages: [String] = []
    var dotChanges = 0
    let defaults = isolatedDefaults()

    init() {
        MicMutedFlag.shared.value = false
        sched = TickScheduler(driver: driver, plugins: { [unowned self] in loaded }, now: { [unowned self] in clock.now })
        menus = MenuSectionRegistry(plugins: { [unowned self] in loaded })
        readouts = ReadoutCenter(plugins: { [unowned self] in loaded })
        hooks = PluginHooks(plugins: { [unowned self] in loaded }, center: NotificationCenter(), scheduler: { [unowned self] in sched })
        permissions = OptionalPermissions(defaults: isolatedDefaults(), backend: backend)
        permissions.track = { _ in }
        let settings = SystemSettings(defaults: defaults)
        settings.finderHintShown = true
        module = SystemModule(settings: settings, hub: SystemMeterHub(), runner: SpeedTestRunner(now: { [unowned self] in clock.now }), commands: commands, registry: registry, menus: menus, scheduler: sched,
                              hooks: hooks, readouts: readouts, permissions: permissions, dots: dots, bus: bus, plugins: { [unowned self] in loaded }, defaults: defaults)
        module.message = { [unowned self] in messages.append($0) }
        module.dotChanged = { [unowned self] in dotChanges += 1 }
        module.track = { _ in }
        module.now = { [unowned self] in clock.now }
        module.timeZone = { TimeZone(identifier: "Asia/Shanghai")! }
        module.language = { "zh-Hans" }
        module.install(port: fake, meters: fake)
    }

    func advance(by seconds: TimeInterval) {
        let target = clock.now.addingTimeInterval(seconds)
        while let at = driver.armed, at <= target { clock.now = max(clock.now, at); driver.fireNow() }
        clock.now = target
    }

    func answer(_ q: String) -> [ProviderRow] {
        registry.hits(for: q, loaded: loaded).flatMap { h -> [ProviderRow] in
            if case .rows(let r) = h.answer { return r }
            if case .pending(let p, _, _) = h.answer { return [p] }
            return []
        }
    }
    func settle() async { for _ in 0..<8 { await Task.yield() } }
}

final class FakeAuthBackend: AuthBackend {
    var status: [OptionalAuthKind: AuthState] = [:]
    var afterRequest: AuthState = .granted
    var requests: [OptionalAuthKind] = []
    func fetchStatus(_ kind: OptionalAuthKind, _ done: @escaping (AuthState) -> Void) { done(status[kind] ?? .notDetermined) }
    func request(_ kind: OptionalAuthKind, _ done: @escaping (AuthState) -> Void) { requests.append(kind); status[kind] = afterRequest; done(afterRequest) }
}

// MARK: - D. 模块装配：命令、口令、菜单、红点、授权、卸载

@MainActor
final class Card40ModuleTests: XCTestCase {
    func devices(_ h: ModuleHarness) { h.fake.devices = Dev.all; h.fake.defaultOut = 1; h.fake.defaultIn = 2; h.module.refreshDevices() }

    func testElevenCommandsRegisteredAndPluginGated() {
        let h = ModuleHarness()
        for k in SystemToggleKind.allCases { XCTAssertNotNil(h.commands.spec(k.commandID), k.rawValue) }
        XCTAssertTrue(h.commands.panelEntries(plugins: [.systemSwitch]).contains { $0.keywords.contains("静音") })
        XCTAssertTrue(h.commands.panelEntries(plugins: []).isEmpty, "插件没加载：面板里不以任何形式出现")
        XCTAssertTrue(h.commands.spec("system.mic_mute")!.canBind && h.commands.spec("system.mic_mute")!.canPin)
        h.module.settings.setOn(.lock, false)
        XCTAssertNil(h.commands.spec("system.lock"), "单项关掉：从命令表里消失（面板、快捷键、菜单都没了）")
        h.module.settings.setOn(.lock, true)
        XCTAssertNotNil(h.commands.spec("system.lock"))
        XCTAssertTrue(h.registry.hits(for: "耳机", loaded: []).isEmpty); XCTAssertTrue(h.registry.hits(for: "测速", loaded: []).isEmpty)
    }

    func testPanelHeadphonesRowSwitchesOutput() {
        let h = ModuleHarness(); devices(h)
        let rows = h.answer("耳机")
        XCTAssertEqual(rows.count, 1); XCTAssertTrue(rows[0].title.contains("AirPods")); XCTAssertEqual(rows[0].commandID, "system.output.set"); XCTAssertEqual(rows[0].payload, "buds")
        XCTAssertTrue(h.commands.run(commandID: rows[0].commandID!, via: .home, payload: rows[0].payload))
        XCTAssertEqual(h.fake.defaultOut, 3); XCTAssertEqual(h.fake.writes, ["default out 3"]); XCTAssertTrue(h.messages.last!.contains("AirPods"))
        XCTAssertEqual(h.answer("耳机").first?.detail, L("正在使用"), "已经在用：回车不再切")
        XCTAssertNil(h.answer("耳机").first?.commandID)
        XCTAssertTrue(h.answer("天气").isEmpty)
    }

    func testCycleOutputByHotkeyCommand() {
        let h = ModuleHarness(); devices(h)
        h.commands.run(commandID: "system.output", via: .hotkey)
        XCTAssertEqual(h.fake.defaultOut, 3)
        h.commands.run(commandID: "system.output", via: .hotkey)
        XCTAssertEqual(h.fake.defaultOut, 1, "虚拟设备跳过，循环回扬声器")
    }

    func testMuteCommandRedDotAndMeetingSignal() {
        let h = ModuleHarness(); devices(h); h.fake.muteSupported[2] = false
        h.dots.register(.micMuted) { MicMutedFlag.shared.value }
        XCTAssertNil(h.dots.top())
        h.commands.run(commandID: "system.mic_mute", via: .hotkey)
        XCTAssertTrue(MicMutedFlag.shared.value); XCTAssertEqual(h.dots.top()?.kind, .micMuted); XCTAssertTrue(h.dots.top()!.isRed); XCTAssertEqual(h.dotChanges, 1)
        XCTAssertEqual(h.messages.last, L("麦克风已静音"))
        // 静音中也算「正在通话」：设备没有被任何 App 占用，开会信号照样成立（取舍写在任务卡）
        let bus = SystemSignalBus(); var r = SignalReaders(); r.micInUse = { false || MicMutedFlag.shared.value }; bus.readers = r
        bus.poll(now: Date(), settings: AutoPauseSettings())
        XCTAssertTrue(bus.isActive(.call, at: Date()), "静音中 = 在会")
        h.commands.run(commandID: "system.mic_mute", via: .hotkey)
        XCTAssertFalse(MicMutedFlag.shared.value); XCTAssertNil(h.dots.top()); XCTAssertEqual(h.dotChanges, 2)
        bus.poll(now: Date().addingTimeInterval(120), settings: AutoPauseSettings())
        XCTAssertFalse(bus.isActive(.call, at: Date().addingTimeInterval(120)))
    }

    func testRedDotOutranksReminderDot() {
        let d = StatusDotCenter(); d.register(.reminderDue) { true }
        XCTAssertEqual(d.top()?.kind, .reminderDue)
        d.register(.micMuted) { true }
        XCTAssertEqual(d.top()?.kind, .micMuted, "红点（麦克风已静音）优先级最高")
    }

    func testUnloadingTheToolUnmutesSoNothingStaysMutedSilently() {
        let h = ModuleHarness(); devices(h); h.fake.muteSupported[2] = false
        h.hooks.start()
        h.commands.run(commandID: "system.mic_mute", via: .hotkey)
        XCTAssertEqual(h.fake.muteSupported[2], true)
        h.loaded = []; h.hooks.pluginsDidChange()
        XCTAssertEqual(h.fake.muteSupported[2], false, "卸载时放开静音：卸载后没有红点，不能悄悄一直静音")
        XCTAssertFalse(MicMutedFlag.shared.value)
    }

    func testDarkModeNeedsAutomationOnlyWhenUsed() async {
        let h = ModuleHarness()
        XCTAssertTrue(h.backend.requests.isEmpty, "装载 / 面板里出现都不请求授权")
        var row = h.answer("深色")[0]
        XCTAssertEqual(row.commandID, "system.dark"); XCTAssertTrue(h.backend.requests.isEmpty, "只列一行，不请求")
        h.commands.run(commandID: "system.dark", via: .home); await h.settle()
        XCTAssertEqual(h.backend.requests, [.automation], "第一次用才请求"); XCTAssertEqual(h.fake.writes, ["dark true"])
        h.commands.run(commandID: "system.dark", via: .home); await h.settle()
        XCTAssertEqual(h.backend.requests.count, 1, "只请求一次"); XCTAssertEqual(h.fake.writes, ["dark true", "dark false"])
        // 拒绝：灰显（说明 + 去系统设置），不再改外观
        let d = ModuleHarness(); d.backend.afterRequest = .denied
        d.commands.run(commandID: "system.dark", via: .home); await d.settle()
        XCTAssertTrue(d.fake.writes.isEmpty)
        row = d.answer("深色")[0]
        XCTAssertEqual(row.detail, AuthTable.spec(.automation).degradedText()); XCTAssertEqual(row.commandID, "system.authsettings"); XCTAssertEqual(row.payload, "automation")
        let line = d.module.switchLines().first { $0.symbol == "circle.lefthalf.filled" }
        XCTAssertEqual(line?.dimmed, true, "菜单里这一项灰显")
    }

    func testBluetoothNeverTouchedUntilAsked() async {
        let h = ModuleHarness(); h.fake.bluetooth = [BluetoothDevice(address: "aa-bb", name: "示例耳机", isConnected: false)]
        XCTAssertTrue(h.answer("天气").isEmpty)
        var rows = h.answer("连 示例")
        XCTAssertEqual(rows.first?.commandID, "system.bluetooth.allow", "没授权：只给一行「允许蓝牙」，不读已配对设备")
        XCTAssertTrue(h.backend.requests.isEmpty)
        h.commands.run(commandID: "system.bluetooth.allow", via: .home); await h.settle()
        XCTAssertEqual(h.backend.requests, [.bluetooth])
        h.module.refreshBluetooth()
        rows = h.answer("连 示例")
        XCTAssertEqual(rows.first?.commandID, "system.bluetooth.set"); XCTAssertEqual(rows.first?.payload, "1|aa-bb")
        h.commands.run(commandID: "system.bluetooth.set", via: .home, payload: "1|aa-bb"); await h.settle()
        XCTAssertEqual(h.fake.writes.last, "bt aa-bb true"); XCTAssertEqual(h.answer("断开 示例").first?.payload, "0|aa-bb")
    }

    func testSpeedTestPanelRowStatesAndOnlyRunsOnEnter() async {
        let h = ModuleHarness()
        XCTAssertEqual(h.answer("测速")[0].title, L("测网速")); XCTAssertEqual(h.fake.writes.count, 0, "打出口令只列状态，不联网")
        h.commands.run(commandID: "system.speedtest", via: .home)
        XCTAssertEqual(h.fake.writes, ["networkQuality"]); XCTAssertEqual(h.fake.speedTimeout, 60)
        XCTAssertEqual(h.answer("测速")[0].title, L("测速中…"), "跑的时候：结果行显示进度")
        h.commands.run(commandID: "system.speedtest", via: .home); XCTAssertEqual(h.fake.writes.count, 1, "跑着时再点不重复开始")
        h.fake.speedCompletion?(Data(#"{"dl_throughput": 300000000, "ul_throughput": 50000000}"#.utf8)); await h.settle()
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(h.answer("测速")[0].title, "↓ 300 Mbps  ↑ 50.0 Mbps"); XCTAssertEqual(h.answer("测速")[0].commandID, "system.speedtest")
    }

    func testFinderCommandsAndHintOnce() async {
        let h = ModuleHarness(); h.module.settings.finderHintShown = false
        h.commands.run(commandID: "system.hide_desktop", via: .hotkey)
        XCTAssertEqual(h.messages, [L("访达会闪一下")]); XCTAssertEqual(h.fake.finderRestarts, 0, "先提示，稍等一下再动手")
        try? await Task.sleep(nanoseconds: 1_100_000_000)
        XCTAssertEqual(h.fake.finderRestarts, 1); XCTAssertEqual(h.fake.defaultsStore["com.apple.finder.CreateDesktop"], "0")
        h.commands.run(commandID: "system.hide_desktop", via: .hotkey)
        XCTAssertEqual(h.fake.finderRestarts, 2, "第二次不再提示、立即执行"); XCTAssertNil(h.fake.defaultsStore["com.apple.finder.CreateDesktop"], "再按一次恢复")
        XCTAssertEqual(h.messages.filter { $0 == L("访达会闪一下") }.count, 1)
    }

    func testLockScreensaverAndDisplaySleepOnlyWhenCommanded() {
        let h = ModuleHarness()
        XCTAssertEqual(h.fake.locks + h.fake.savers + h.fake.displaySleeps, 0)
        h.commands.run(commandID: "system.lock", via: .home); h.commands.run(commandID: "system.screensaver", via: .home); h.commands.run(commandID: "system.display_sleep", via: .home)
        XCTAssertEqual([h.fake.locks, h.fake.savers, h.fake.displaySleeps], [1, 1, 1])
    }

    func testMenuSectionHasOutputSubmenuMuteDarkAndHideDesktop() {
        let h = ModuleHarness(); devices(h); h.fake.muteSupported[2] = false
        let sections = h.menus.resolve()
        let sys = sections.first { $0.id == "system-switches" }!
        XCTAssertEqual(sys.slot, .system)
        XCTAssertEqual(sys.lines.map(\.title), [L("输出设备"), L("麦克风静音"), L("切到深色模式"), L("隐藏桌面图标")])
        let sub = sys.lines[0].submenu
        XCTAssertEqual(sub.map(\.title), ["示例扬声器", "示例 AirPods", "Example Virtual"]); XCTAssertEqual(sub.map(\.checked), [true, false, false], "当前在用的那台打勾")
        h.loaded = []
        XCTAssertTrue(h.menus.resolve().isEmpty, "插件没加载：整节不出现")
    }

    func testReadoutProvidersFeedTodayLineOnlyWhenLoaded() {
        let h = ModuleHarness()
        let now = ISO8601DateFormatter().date(from: "2026-11-07T12:00:00+08:00")!       // 立冬
        h.clock.now = now
        let rs = h.readouts.readouts(now: now)
        XCTAssertTrue(rs.contains { $0.id == "dayname" && $0.value == L("今天是%@", "立冬") })
        XCTAssertEqual(rs.filter { $0.today == .timeProgress }.map(\.id), ["progress.year"], "「今天」一行只放设置里选的那一种")
        XCTAssertNil(rs.first { $0.id == "progress.life" }, "没填出生年：没有人生进度")
        h.module.settings.todayProgress = .week
        XCTAssertEqual(h.readouts.readouts(now: now).filter { $0.today == .timeProgress }.map(\.id), ["progress.week"])
        h.module.settings.todayProgress = .none
        XCTAssertTrue(h.readouts.readouts(now: now).filter { $0.today == .timeProgress }.isEmpty)
        h.module.settings.birthYear = 1990
        XCTAssertTrue(h.readouts.readouts(now: now).contains { $0.id == "progress.life" })
        h.loaded = [.systemSwitch]
        XCTAssertTrue(h.readouts.readouts(now: now).isEmpty, "插件没加载：读数提供者不被调用")
    }

    func testSettingsStayLocalAndBirthYearValidated() {
        let h = ModuleHarness()
        h.module.settings.birthYear = 1990; XCTAssertEqual(h.module.settings.birthYear, 1990)
        h.module.settings.birthYear = 1850; XCTAssertNil(h.module.settings.birthYear, "不合理的出生年不接受")
        h.module.settings.worldClocks = ["Asia/Tokyo", "Europe/London", "America/New_York"]
        XCTAssertEqual(h.module.settings.worldClocks.count, 2, "世界时钟最多 2 个城市")
        XCTAssertFalse(h.module.settings.barEnabled, "菜单栏读数默认关")
        XCTAssertEqual(h.module.settings.disabledSwitches, [], "系统开关默认全开（插件默认不加载）")
    }

    func testPanelRowsForTimeAndWorldClock() {
        let h = ModuleHarness()
        h.clock.now = ISO8601DateFormatter().date(from: "2026-10-31T12:00:00+08:00")!
        let p = h.answer("年进度")
        XCTAssertTrue(p.contains { $0.title == L("今年已过 %lld%%", 83) })
        XCTAssertTrue(p.contains { $0.commandID == "system.timesettings" }, "没填出生年：多一行去设置")
        XCTAssertTrue(h.answer("世界时钟")[0].commandID == "system.readoutsettings", "没选城市：提示去设置")
        h.module.settings.worldClocks = ["Asia/Tokyo"]
        XCTAssertTrue(h.answer("世界时钟")[0].title.contains("13:00") || h.answer("世界时钟")[0].title.contains("东京"))
        XCTAssertFalse(h.answer("节气").isEmpty, "平常的一天：给下一个节气")
    }
}

// MARK: - E. 遥测与源码约束

@MainActor
final class Card40TelemetryAndGuardTests: XCTestCase {
    func testTelemetryOnlyCategories() {
        XCTAssertEqual(TelemetryEvent.systemToggle(kind: "output").properties["kind"] as? String, "output")
        for junk in ["示例 AirPods", "我的设备", "纽约", "1990", String(repeating: "a", count: 50), ""] {
            XCTAssertEqual(TelemetryEvent.systemToggle(kind: junk).properties["kind"] as? String, "other", junk)
            XCTAssertEqual(TelemetryEvent.readoutShown(kind: junk).properties["kind"] as? String, "other", junk)
        }
        for k in SystemToggleKind.allCases { XCTAssertEqual(TelemetryEvent.systemToggle(kind: k.rawValue).properties["kind"] as? String, k.rawValue) }
        XCTAssertEqual(TelemetryEvent.speedtestRun.properties.count, 0); XCTAssertEqual(TelemetryEvent.speedtestRun.name, "speedtest_run")
        XCTAssertEqual(TelemetryEvent.allowedKeys["system_toggle"], ["kind"]); XCTAssertEqual(TelemetryEvent.allowedKeys["readout_shown"], ["kind"])
        XCTAssertEqual(TelemetryEvent.allowedKeys["speedtest_run"], [])
    }

    func testNewFeatureManifestEntries() {
        let e = FeatureManifest.all.filter { $0.version == "0.40.0" }
        XCTAssertEqual(e.map(\.id), ["system-switches", "system-readouts"])
        XCTAssertEqual(e[0].text, L("一个键切耳机、静音麦克风、藏桌面"))
        XCTAssertEqual(e[1].text, L("网速、时间进度一瞥就有"))
    }

    func testNoDirectSystemCallsInKitSystemFolder() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/NextStepKit/System")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThanOrEqual(files.count, 8)
        for f in files {
            let src = try String(contentsOf: f, encoding: .utf8)
            for bad in ["NSPanel(", "Timer.scheduledTimer", "URLSession", "NSApp.activate", "NSPasteboard.general", "AudioObjectSetPropertyData", "IOBluetooth", "Process()", "killall", "CGEvent", "addObserver(forName: NSWorkspace"] {
                XCTAssertFalse(src.contains(bad), "\(f.lastPathComponent) 里不许直接出现 \(bad)：系统调用只在 App/SystemLive.swift，Kit 里全走端口")
            }
        }
    }
}
