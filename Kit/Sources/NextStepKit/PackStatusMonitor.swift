import Foundation
import SwiftUI

/// 系统翻译语言包「装好没」的实时状态。设置窗口是常驻的（关了也不销毁），只在页面出现时查一次会过期：
/// 用户在「下载语言包」窗口或系统设置里装完回来，页面还显示「没装」。所以这里持续轮询，
/// 回到 App 时也立即查一次；只在 App 处于前台时才真正去问系统（菜单栏 App 平时不活跃，零开销）。
@MainActor
public final class PackStatusMonitor: ObservableObject {
    @Published public private(set) var ready: Bool?
    private let check: () async -> Bool
    private let interval: Duration
    private let isActive: () -> Bool
    private var task: Task<Void, Never>?

    public init(initial: Bool? = nil, interval: Duration = .seconds(2),
                isActive: @escaping () -> Bool = { NSApp?.isActive ?? true },
                check: @escaping () async -> Bool) {
        self.ready = initial
        self.interval = interval
        self.isActive = isActive
        self.check = check
    }

    public func refresh() async {
        let value = await check()
        if ready != value { ready = value }
    }

    /// 重复调用安全：只保留一个轮询任务。
    public func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.isActive() || self.ready == nil { await self.refresh() }
                try? await Task.sleep(for: self.interval)
            }
        }
    }

    public func stop() { task?.cancel(); task = nil }

    deinit { task?.cancel() }
}
