import AppKit
import ScreenCaptureKit
import os
import NextStepKit

/// 长按右键按在「没有字」的地方：看鼠标下是不是一张图 / 一个气泡，是就截下来识别文字。
/// 任何 App 都走这一条（微信、飞书的聊天区读不到辅助功能信息，网页和预览里的图也是如此）。
/// 只在已经有屏幕录制权限时才试（不弹系统框）；没权限、按在空白上、识别不出字 → 交回入口面板。
/// 图片只在内存里，识别完就丢；日志只记尺寸和字数，不记文字。
enum PressImageText {
    struct Hit { let text: String; let prominent: [String]; let pixels: CGSize; let ms: Int; let captureMs: Int }
    enum Miss: String { case noPermission = "no-permission", noWindow = "no-window", captureFailed = "capture-failed",
                            blank, tooSmall = "too-small", unbounded, noText = "no-text" }

    /// 截图范围：鼠标所在窗口 ∩ 鼠标四周这么大一块（点）
    static let reach: CGFloat = 640
    /// 小于这个尺寸（点）不当图片（图标、头像、单个字）
    static let minPoints = CGSize(width: 40, height: 24)
    /// 识别出的字少于这个数就不算
    static let minChars = 2

    /// - Parameter cgPoint: 按下点，屏幕坐标（左上角原点，和 CGWindow 一样）
    static func recognize(at cgPoint: CGPoint) async -> Result<Hit, MissError> {
        let start = Date()
        guard CGPreflightScreenCaptureAccess() else { return .failure(.init(.noPermission)) }
        guard let window = windowFrame(at: cgPoint) else { return .failure(.init(.noWindow)) }
        let area = window.intersection(CGRect(x: cgPoint.x - reach, y: cgPoint.y - reach, width: reach * 2, height: reach * 2)).integral
        guard !area.isEmpty else { return .failure(.init(.noWindow)) }
        guard let shot = try? await SCScreenshotManager.captureImage(in: area) else { return .failure(.init(.captureFailed)) }
        let captureMs = Int(Date().timeIntervalSince(start) * 1000)
        let scale = CGFloat(shot.width) / area.width
        let local = (x: Int((cgPoint.x - area.minX) * scale), y: Int((cgPoint.y - area.minY) * scale))
        let minSize = (width: Int(minPoints.width * scale), height: Int(minPoints.height * scale))
        let (crop, outcome) = await Task.detached(priority: .userInitiated) { ImageRegion.crop(shot, at: local, minSize: minSize) }.value
        guard let crop else {
            switch outcome {
            case .blank: return .failure(.init(.blank))
            case .tooSmall: return .failure(.init(.tooSmall))
            default: return .failure(.init(.unbounded))
            }
        }
        let reading = await ImageText.read(crop)
        let text = reading.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= minChars else { return .failure(.init(.noText)) }
        return .success(Hit(text: String(text.prefix(4000)), prominent: reading.prominent, pixels: CGSize(width: crop.width, height: crop.height),
                            ms: Int(Date().timeIntervalSince(start) * 1000), captureMs: captureMs))
    }

    /// 11-16 试过「切到聊天 App 就预热」已撤（每次切微信都读回约 100 MB，不划算）。
    /// 11-20 查清慢的真因：不是换页，是系统给神经网络引擎重新编译识别模型（17～21 秒，`ANECompilerService`）。
    /// 编译结果不留在磁盘上：新进程隔 10 分钟再用就要重编；同一进程闲置 10 分钟仍是热的（0.38 秒），隔两小时会冷。
    /// 所以改成定时保温：启动 30 秒后一次（新版本装上后的那次编译挪到后台），之后用户在用电脑时每 10 分钟一次，
    /// 识别一张画了几个字的小图（热的时候约 0.1～0.4 秒）。只在长按右键开着、且已有屏幕录制权限（真会用到识别）时做。
    /// 日志记每次用时：超过 2 秒说明那次是冷的，用来判断间隔还能不能放宽。
    static let keepWarmInterval: TimeInterval = 600
    /// 2026-12-22：只给近两周用过长按识图的人保温。遥测里外部用户 60 天 0 次长按识图，而保温每 10 分钟一次、本机 28 次里 13 次是冷的
    ///（重编模型 2～142 秒，吃 CPU 和内存）。没有记录时从装上这一版起算两周，老用户不会因为升级突然变冷。
    static let lastUsedKey = "pressImageTextLastAt"
    static let keepWarmWindow: TimeInterval = 14 * 24 * 3600
    static func noteUsed(now: Date = Date()) { UserDefaults.standard.set(now.timeIntervalSince1970, forKey: lastUsedKey) }
    static func usedRecently(now: Date = Date()) -> Bool {
        let d = UserDefaults.standard
        if d.object(forKey: lastUsedKey) == nil { noteUsed(now: now); return true }
        return now.timeIntervalSince1970 - d.double(forKey: lastUsedKey) <= keepWarmWindow
    }

    @MainActor private static var keepWarmTimer: Timer?

    /// - Parameter enabled: 每次触发时问一遍长按右键是不是开着
    @MainActor static func startKeepWarm(enabled: @escaping @MainActor () -> Bool) {
        keepWarmTimer?.invalidate()
        let fire: @MainActor () -> Void = {
            guard enabled(), usedRecently() else { return }
            Task.detached(priority: .utility) { await keepWarm() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { MainActor.assumeIsolated { fire() } }
        let timer = Timer.scheduledTimer(withTimeInterval: keepWarmInterval, repeats: true) { _ in MainActor.assumeIsolated { fire() } }
        timer.tolerance = 60
        keepWarmTimer = timer
    }

    static func keepWarm() async {
        guard CGPreflightScreenCaptureAccess() else { return }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        guard idle < keepWarmInterval else { return }          // 人不在电脑前就不做，回来后的第一次长按可能冷一次
        guard !inFlight.withLock({ $0 }) else { return }       // 正在识别：这次就是保温
        let start = Date()
        let reading = await ImageText.read(ImageText.canary)     // 读不出字会自己清缓存重编（12-02 事故）
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        Log.info("gesture", "识别保温 用时=\(ms)ms\(ms > 2000 ? "（冷，已重新编译）" : "") 读出=\(reading.text.count)字")
    }

    /// 正在识别时再长按：不再开第二个，只提示（11-16 实测连按三次，三个识别一起卡住）
    static let inFlight = OSAllocatedUnfairLock(initialState: false)
    /// 正在显示的等待提示（识别中再长按时照这句再提示一次）
    @MainActor static var waitingHint = ""

    struct MissError: Error { let reason: Miss; init(_ r: Miss) { reason = r } }

    /// 鼠标下最上面那个普通窗口（第 0 层、不是自己）的范围；桌面上没有窗口返回 nil
    private static func windowFrame(at p: CGPoint) -> CGRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        let own = getpid()
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowOwnerPID as String] as? pid_t) != own,
                  let dict = info[kCGWindowBounds as String] as! CFDictionary?,
                  let rect = CGRect(dictionaryRepresentation: dict), rect.contains(p) else { continue }
            return rect
        }
        return nil
    }
}
