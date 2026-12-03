import AppKit
import UserNotifications
import NextStepKit

// 0.31.0 提醒：把 Kit 的 ReminderCenter 接到系统上——15 秒一次的 tick、空闲秒数、睡眠 / 锁屏 / 屏保状态、通知（带按钮、默认不出声）。
// 判断全在 Kit（有单测）；这里只管：每 15 秒调一次 `tick()`，把要发的通知真的发出去，把通知上的按钮点击交回去。
// 空闲秒数只读「距上次输入多少秒」（CGEventSource.secondsSinceLastEventType），不监听任何按键内容。
// 通知中心的 delegate 只在这里设一次（计时器不再自己设，免得互相顶掉）。

@MainActor
final class ReminderController: NSObject, UNUserNotificationCenterDelegate {
    private let center = ReminderCenter.shared
    private var started = false
    private var tickCount = 0

    func start() {
        guard !started else { return }
        started = true
        center.idle = { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) }
        center.isWorkday = { ToolsDataService.shared.holidays.isWorkday($0, calendar: .current) }
        // 通知先过打扰策略（NotificationGate），再由 NotificationOutlet 交给系统；这里只在出门前补注册「要不要改成每 N 分钟」这类按钮文字随内容变的类别
        center.deliver = { [weak self] n in
            self?.registerCategoriesIfNeeded(for: n)
            NotificationGate.shared.send(OutgoingNotification(n))
        }
        center.requestAuthorization = { [weak self] in OptionalPermissions.shared.use(.notifications) { _ in self?.refreshAuthorizationState() } }
        NotificationOutlet.install()
        NudgeStagePresenter.shared.install(center: center)       // 0.54.0：到点的健康提醒走屏幕上沿的胶囊
        NotificationGate.shared.state = { ReminderCenter.shared.disturbState() }
        OptionalPermissions.shared.backend = OptionalPermissionBackend()

        let nc = UNUserNotificationCenter.current()
        nc.delegate = self
        let initial = Self.categories(retuneMinutes: 90)
        nc.setNotificationCategories(initial)
        registeredCategoryIDs = Set(initial.map(\.identifier))
        refreshAuthorizationState()

        // 睡眠 / 锁屏 / 屏保 / 前台 App 等系统信号：唯一的观察者在 SystemSignalObserver，提醒中心读总线
        SystemSignalObserver.shared.start()

        if CommandLine.arguments.contains("--stage-probe") { runStageProbe() }
        // 自检：拉起后依次放护眼、久坐，和真到点一样（胶囊 + 柔光），不记账，50 秒后收
        if CommandLine.arguments.contains("--eye-probe") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [center] in center.previewStage(.eye) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 27) { [center] in center.previewStage(.sit) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 52) { [center] in center.stage.clear(); center.stageSync() }
        }
        // 每 15 秒一次的 tick 由统一调度（reminder.tick）管；这里只在启动时判断一次
        tick()           // 启动时就判断一次：退出期间错过的一次性提醒马上补一条「错过了」
        Log.info("reminder", "提醒引擎已启动 待提醒=\(center.pending.count) 健康提醒=\(ToolPluginStore().isEnabled(.health) ? "已加载" : "未加载")")
    }

    /// 自检：放一条「试一下」，只读窗口状态写日志，第 20 秒点掉。不抢焦点、不动鼠标键盘
    private func runStageProbe() {
        for second in stride(from: 1, through: 24, by: 3) {
            DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(second)) { [center] in
                if second == 1 { center.previewStage() }
                if second == 19 { center.stageButton("done") }
                let wins = (OverlayHost.shared.windows("nudge.pill") + OverlayHost.shared.windows("nudge.chip")).map { "\($0.frame) visible=\($0.isVisible) level=\($0.level.rawValue) key=\($0.isKeyWindow)" }
                Log.info("reminder", "舞台探针 \(second)s 显示=\(center.stage.display) 窗口=\(wins) 屏幕=\(NSScreen.main?.frame ?? .zero) 可见区=\(NSScreen.main?.visibleFrame ?? .zero) 前台=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-")")
            }
        }
    }

    /// 统一调度每 15 秒调一次（订阅 reminder.tick）
    func tick() {
        center.tick()
        tickCount += 1
        if tickCount % 20 == 0 { refreshAuthorizationState() }       // 每 5 分钟看一眼通知有没有被关掉
    }

    // MARK: 权限（统一走可选授权组件）

    private func refreshAuthorizationState() {
        OptionalPermissions.shared.refresh([.notifications]) { _, s in ReminderCenter.shared.notificationsDenied = (s == .denied) }
    }

    // MARK: 通知类别

    private var registeredCategoryIDs = Set<String>()

    static func categories(retuneMinutes: Int) -> Set<UNNotificationCategory> {
        Set(ReminderKindRegistry.shared.categorySpecs().map { spec in
            let actions = spec.items(retuneMinutes).map { UNNotificationAction(identifier: $0.button.id, title: $0.button.title, options: []) }
            return UNNotificationCategory(identifier: spec.category.rawValue, actions: actions, intentIdentifiers: [], options: [])
        })
    }

    private func registerCategoriesIfNeeded(for n: ReminderNotice) {
        let isRetune = n.category == .retune
        guard isRetune || !registeredCategoryIDs.contains(n.category.rawValue) else { return }
        let minutes = isRetune ? (n.info["minutes"].flatMap(Int.init) ?? 90) : 90
        let cats = Self.categories(retuneMinutes: minutes)
        UNUserNotificationCenter.current().setNotificationCategories(cats)
        registeredCategoryIDs = Set(cats.map(\.identifier))
    }

    // MARK: 通知中心回调

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])              // App 在前台也显示横幅；有没有声音由通知自己决定
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let category = response.notification.request.content.categoryIdentifier
        let action = response.actionIdentifier
        let info = (response.notification.request.content.userInfo as? [String: String]) ?? [:]
        Task { @MainActor in
            // 点横幅本身 / 划掉都不算响应；只有点按钮才记账，而且不打开任何窗口
            if action != UNNotificationDefaultActionIdentifier, action != UNNotificationDismissActionIdentifier {
                ReminderCenter.shared.handleResponse(category: ReminderNotice.Category(rawValue: category), actionID: action, info: info)
            }
            completionHandler()
        }
    }
}
