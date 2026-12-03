import AppKit
import CoreAudio
import IOBluetooth
import Darwin
import NextStepKit

// 0.40.0（卡 40）系统包的真实现：音频设备（CoreAudio，零权限）、外观（经系统事件）、访达设置（defaults）、锁屏 / 屏保 / 显示器休眠、
// 蓝牙（IOBluetooth）、测速（/usr/bin/networkQuality）、网速 / CPU / 内存读数。Kit 里没有任何系统调用，单测永远注入假的端口。
// 这个文件里的每个动作都只在用户点了对应命令时才执行（读取类的只读）。

final class SystemLive: SystemPort {
    // MARK: 音频

    private func addr(_ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ el: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: el)
    }

    private func get<T>(_ obj: AudioObjectID, _ a: AudioObjectPropertyAddress, _ initial: T) -> T? {
        var a = a, v = initial, size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &v) == noErr ? v : nil
    }
    private func set<T>(_ obj: AudioObjectID, _ a: AudioObjectPropertyAddress, _ v: T) -> Bool {
        var a = a, v = v
        return AudioObjectSetPropertyData(obj, &a, 0, nil, UInt32(MemoryLayout<T>.size), &v) == noErr
    }
    private func settable(_ obj: AudioObjectID, _ a: AudioObjectPropertyAddress) -> Bool {
        var a = a, ok = DarwinBoolean(false)
        return AudioObjectHasProperty(obj, &a) && AudioObjectIsPropertySettable(obj, &a, &ok) == noErr && ok.boolValue
    }

    private func channels(_ id: AudioObjectID, input: Bool) -> Int {
        var a = addr(kAudioDevicePropertyStreamConfiguration, input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private func string(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
        var a = addr(sel), size = UInt32(MemoryLayout<CFString?>.size)
        var s: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &s) == noErr, let s else { return nil }
        return s.takeRetainedValue() as String
    }

    func audioDevices() -> [AudioDevice] {
        var a = addr(kAudioHardwarePropertyDevices), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id -> AudioDevice? in
            let input = channels(id, input: true) > 0, output = channels(id, input: false) > 0
            guard input || output, let name = string(id, kAudioObjectPropertyName), let uid = string(id, kAudioDevicePropertyDeviceUID) else { return nil }
            let t: AudioDevice.Transport
            switch get(id, addr(kAudioDevicePropertyTransportType), UInt32(0)) {
            case kAudioDeviceTransportTypeBuiltIn: t = .builtIn
            case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: t = .bluetooth
            case kAudioDeviceTransportTypeUSB: t = .usb
            case kAudioDeviceTransportTypeAirPlay: t = .airplay
            case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate: t = .virtual
            default: t = .other
            }
            return AudioDevice(id: id, uid: uid, name: name, transport: t, isInput: input, isOutput: output)
        }
    }

    func defaultDevice(input: Bool) -> UInt32? {
        get(AudioObjectID(kAudioObjectSystemObject), addr(input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice), AudioDeviceID(0)).flatMap { $0 == 0 ? nil : $0 }
    }

    func setDefaultDevice(_ id: UInt32, input: Bool) -> Bool {
        let sys = AudioObjectID(kAudioObjectSystemObject)
        if input { return set(sys, addr(kAudioHardwarePropertyDefaultInputDevice), id) }
        // 输出同时改「系统提示音」的输出，和系统声音设置里点一台设备的效果一致
        let ok = set(sys, addr(kAudioHardwarePropertyDefaultOutputDevice), id)
        _ = set(sys, addr(kAudioHardwarePropertyDefaultSystemOutputDevice), id)
        return ok
    }

    private func inputAddr(_ sel: AudioObjectPropertySelector, _ dev: UInt32) -> AudioObjectPropertyAddress? {
        for el in [kAudioObjectPropertyElementMain, 1] as [AudioObjectPropertyElement] {
            let a = addr(sel, kAudioDevicePropertyScopeInput, el)
            if settable(dev, a) { return a }
        }
        return nil
    }
    func micMute(_ device: UInt32) -> Bool? {
        guard let a = inputAddr(kAudioDevicePropertyMute, device) else { return nil }
        return get(device, a, UInt32(0)).map { $0 != 0 }
    }
    func setMicMute(_ device: UInt32, _ muted: Bool) -> Bool {
        guard let a = inputAddr(kAudioDevicePropertyMute, device) else { return false }
        return set(device, a, UInt32(muted ? 1 : 0))
    }
    func micVolume(_ device: UInt32) -> Float? {
        guard let a = inputAddr(kAudioDevicePropertyVolumeScalar, device) else { return nil }
        return get(device, a, Float32(0))
    }
    func setMicVolume(_ device: UInt32, _ volume: Float) -> Bool {
        // 立体声输入的每个声道都要设
        var ok = false
        for el in [kAudioObjectPropertyElementMain, 1, 2] as [AudioObjectPropertyElement] {
            let a = addr(kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeInput, el)
            if settable(device, a) { ok = set(device, a, Float32(volume)) || ok }
        }
        return ok
    }

    // MARK: 外观（经「系统事件」，自动化授权由调用方先过 OptionalPermissions）

    func isDark() -> Bool { UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark" }

    func setDark(_ dark: Bool, done: @escaping (Bool) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let src = "tell application \"System Events\" to tell appearance preferences to set dark mode to \(dark ? "true" : "false")"
            var err: NSDictionary?
            let ok = NSAppleScript(source: src)?.executeAndReturnError(&err) != nil
            DispatchQueue.main.async { done(ok) }
        }
    }

    // MARK: 访达设置

    @discardableResult
    private func run(_ path: String, _ args: [String]) -> (status: Int32, out: String) {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: path); p.arguments = args; p.standardOutput = pipe; p.standardError = Pipe()
        do { try p.run() } catch { return (-1, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func readDefault(domain: String, key: String) -> String? {
        let r = run("/usr/bin/defaults", ["read", domain, key])
        return r.status == 0 ? r.out : nil
    }
    func writeBool(domain: String, key: String, _ value: Bool) { run("/usr/bin/defaults", ["write", domain, key, "-bool", value ? "true" : "false"]) }
    func deleteDefault(domain: String, key: String) { run("/usr/bin/defaults", ["delete", domain, key]) }
    func restartFinder() { run("/usr/bin/killall", ["Finder"]) }

    // MARK: 锁屏 / 屏保 / 显示器休眠

    func lockScreen() {
        // 登录框架里的「立刻锁屏」；取不到就让显示器睡下去（多数机器设了「睡眠后立刻要求密码」）
        if let h = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY), let sym = dlsym(h, "SACLockScreenImmediate") {
            typealias Lock = @convention(c) () -> Int32
            _ = unsafeBitCast(sym, to: Lock.self)()
        } else { sleepDisplay() }
    }
    func startScreenSaver() {
        let c = NSWorkspace.OpenConfiguration(); c.activates = false
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app"), configuration: c)
    }
    func sleepDisplay() { run("/usr/bin/pmset", ["displaysleepnow"]) }

    // MARK: 蓝牙

    func pairedBluetooth() -> [BluetoothDevice] {
        (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []).compactMap { d in
            guard let addr = d.addressString else { return nil }
            return BluetoothDevice(address: addr, name: d.name ?? addr, isConnected: d.isConnected())
        }
    }
    func setBluetooth(_ address: String, connected: Bool, done: @escaping (Bool) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard let d = IOBluetoothDevice(addressString: address) else { DispatchQueue.main.async { done(false) }; return }
            let r = connected ? d.openConnection() : d.closeConnection()
            DispatchQueue.main.async { done(r == kIOReturnSuccess) }
        }
    }

    // MARK: 测速

    func runNetworkQuality(timeout: TimeInterval, done: @escaping (Data?) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/networkQuality")
            p.arguments = ["-c", "-M", String(Int(max(10, timeout - 10)))]       // 让工具自己在超时前收尾
            p.standardOutput = pipe; p.standardError = Pipe()
            do { try p.run() } catch { DispatchQueue.main.async { done(nil) }; return }
            let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            killer.cancel()
            DispatchQueue.main.async { done(p.terminationStatus == 0 ? data : nil) }
        }
    }
}

// MARK: 网速 / CPU / 内存

final class MetersLive: SystemMetersPort {
    /// 累计字节用 64 位计数（sysctl NET_RT_IFLIST2）：`getifaddrs` 的计数只有 32 位，满 4 GB 就回绕（本机探针里 en 网卡累计已到 3.85 GB）
    func netCounters() -> NetCounters? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &len, nil, 0) == 0, len > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: len)
        guard sysctl(&mib, UInt32(mib.count), &buf, &len, nil, 0) == 0 else { return nil }
        var rx: UInt64 = 0, tx: UInt64 = 0
        buf.withUnsafeBytes { raw in
            var off = 0
            while off + MemoryLayout<if_msghdr>.size <= len {
                let hdr = raw.baseAddress!.advanced(by: off).assumingMemoryBound(to: if_msghdr.self).pointee
                let msgLen = Int(hdr.ifm_msglen)
                if msgLen <= 0 { break }
                if Int32(hdr.ifm_type) == RTM_IFINFO2 {
                    let m = raw.baseAddress!.advanced(by: off).assumingMemoryBound(to: if_msghdr2.self).pointee
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    if if_indextoname(UInt32(m.ifm_index), &name) != nil, NetInterfacePolicy.counts(String(cString: name)), (Int32(m.ifm_flags) & IFF_UP) != 0 {
                        rx += m.ifm_data.ifi_ibytes; tx += m.ifm_data.ifi_obytes
                    }
                }
                off += msgLen
            }
        }
        return NetCounters(rx: rx, tx: tx)
    }

    func cpuTicks() -> CPUTicks? {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS, let info else { return nil }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.size)) }
        var busy: UInt64 = 0, total: UInt64 = 0
        for c in 0..<Int(count) {
            let b = c * Int(CPU_STATE_MAX)
            let user = UInt64(info[b + Int(CPU_STATE_USER)]), sys = UInt64(info[b + Int(CPU_STATE_SYSTEM)]), nice = UInt64(info[b + Int(CPU_STATE_NICE)]), idle = UInt64(info[b + Int(CPU_STATE_IDLE)])
            busy += user + sys + nice; total += user + sys + nice + idle
        }
        return CPUTicks(busy: busy, total: total)
    }

    func memory() -> MemoryInfo? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &stats) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) } }
        guard r == KERN_SUCCESS else { return nil }
        let page = UInt64(vm_kernel_page_size)
        // 和活动监视器的「已使用的内存」同口径：活跃 + 常驻（wired）+ 被压缩的
        let used = (UInt64(stats.active_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
        return MemoryInfo(usedBytes: used, totalBytes: ProcessInfo.processInfo.physicalMemory)
    }
}
