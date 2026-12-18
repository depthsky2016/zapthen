import AppKit
import Sparkle
import NextStepKit

/// Sparkle 2 自动更新。
///
/// - 必须在 `applicationDidFinishLaunching` 里碰一下 `Updater.shared`（mac-release 第 8 条硬闸）：
///   只在菜单动作里才创建的话，后台定时检查根本不会跑（Filewise 2026-09 事故）。
/// - 后台定时检查发现新版本时**不弹窗、不抢前台**（作者 不想被打断）：只在菜单栏图标上挂一个标记，
///   菜单顶部多一行「有新版本 x.y.z，点此更新」，点了才出 Sparkle 的标准更新窗口。
/// - 用户主动点「检查更新…」走 Sparkle 标准流程。
/// - 2026-11-18：后台自动下载（Info.plist `SUAutomaticallyUpdate`），下好后等用户离开电脑 10 分钟、且没有面板 / 对话开着时
///   静默装好并重启，不弹任何窗。依据：外部 8 台全停在 0.52～0.58.9，菜单栏标记几乎没人点，两周的修复一个都没到他们手上。
///   用户在设置里关掉「自动检查更新」后，Sparkle 不再检查，也就不会走到这里。
@MainActor
final class Updater: NSObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    static let shared = Updater()

    private(set) var controller: SPUStandardUpdaterController!
    /// 后台检查发现、用户还没处理的新版本号
    private(set) var pendingVersion: String?
    var onPendingChanged: (() -> Void)?
    /// 有面板 / 对话 / 小工具窗口开着时返回 true：这时不重启
    var isBusy: (() -> Bool)?
    /// 离开电脑多久之后才装（秒）
    static let idleBeforeInstall: TimeInterval = 600
    private var installNow: (() -> Void)?
    private var idleTimer: Timer?

    /// 只有 Info.plist 里同时有 SUFeedURL 和 SUPublicEDKey 才启动更新器。
    /// 自行构建默认两个都没有（见 build.sh），此时不启动 Sparkle，菜单和设置里也没有「检查更新」。
    static var isConfigured: Bool {
        func nonEmpty(_ key: String) -> Bool { BuildConfig.string(key) != nil }
        return nonEmpty("SUFeedURL") && nonEmpty("SUPublicEDKey")
    }

    private override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: Updater.isConfigured, updaterDelegate: self, userDriverDelegate: self)
    }

    var updater: SPUUpdater { controller.updater }

    /// 当前版本号（Info.plist）
    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    var automaticallyChecks: Bool {
        get { updater.automaticallyChecksForUpdates }
        set { updater.automaticallyChecksForUpdates = newValue }
    }

    func checkNow() { controller.checkForUpdates(nil) }

    /// 菜单「有新版本，点此更新」：后台已下好就当场装并重启；还没下好才走标准检查窗口。
    /// 2026-12-09 修：下好后 Sparkle 的会话一直挂着等我们决定安装时机，此时再 checkForUpdates 会被
    /// 「sessionInProgress == YES」直接拒掉，点了没反应（0.70.7 → 0.70.8 时 作者 撞到）。
    func updateFromMenu() {
        if let install = installNow {
            Log.info("update", "用户点菜单更新，立即安装 \(pendingVersion ?? "?")")
            idleTimer?.invalidate(); idleTimer = nil
            installNow = nil
            install()
        } else {
            checkNow()
        }
    }

    /// 仅供 `--updater-only` 自检：n 秒后退出，期间只有更新器在跑
    func exit(afterSeconds n: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + n) { Darwin.exit(0) }
    }

    // MARK: SPUUpdaterDelegate（只记日志，不含任何用户内容）

    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        Log.info("update", "更新检查 发现新版本 \(item.displayVersionString) (build \(item.versionString))")
        Telemetry.shared.track(.updateCheck(result: .found, to: item.displayVersionString))
    }

    nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        Log.info("update", "更新检查 已是最新")
        Telemetry.shared.track(.updateCheck(result: .none, to: nil))
    }

    nonisolated func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        Log.error("update", "更新检查 失败 \((error as NSError).localizedDescription)")
        Telemetry.shared.track(.updateCheck(result: .error, to: nil, reason: TelemetryEvent.UpdateFailReason(error)))
    }

    nonisolated func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        Log.info("update", "更新周期结束 check=\(updateCheck.rawValue) error=\(error.map { ($0 as NSError).localizedDescription } ?? "无")")
    }

    /// 后台已下好：接管安装时机（返回 true），空闲时再装；退出时 Sparkle 也会照常装
    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                             immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        let version = item.displayVersionString
        Log.info("update", "后台已下好 \(version)，等空闲 \(Int(Self.idleBeforeInstall)) 秒后安装")
        Task { @MainActor in self.armIdleInstall(version: version, immediateInstallHandler) }
        return true
    }

    private func armIdleInstall(version: String, _ install: @escaping () -> Void) {
        installNow = install
        pendingVersion = version            // 菜单里照旧有「有新版本，点此更新」，想马上装的人可以自己点
        onPendingChanged?()
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.installIfIdle() }
        }
    }

    private func installIfIdle() {
        guard let install = installNow else { idleTimer?.invalidate(); idleTimer = nil; return }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        guard idle >= Self.idleBeforeInstall, isBusy?() != true else { return }
        Log.info("update", "空闲 \(Int(idle)) 秒，静默安装并重启")
        idleTimer?.invalidate(); idleTimer = nil
        installNow = nil
        install()
    }

    // MARK: SPUStandardUserDriverDelegate（温和提醒）

    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        immediateFocus        // 我们是菜单栏 App，几乎总是 false：不弹窗，交给菜单栏标记
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard !handleShowingUpdate else { return }
        let version = update.displayVersionString
        Task { @MainActor in
            self.pendingVersion = version
            self.onPendingChanged?()
        }
    }

    nonisolated func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        Task { @MainActor in
            self.pendingVersion = nil
            self.onPendingChanged?()
        }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        Task { @MainActor in
            self.pendingVersion = nil
            self.onPendingChanged?()
        }
    }
}
