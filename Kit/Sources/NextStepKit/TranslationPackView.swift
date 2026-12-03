import SwiftUI
import Translation

public extension Notification.Name {
    /// 设置页点「下载翻译语言包…」时发出，App 收到后打开 `TranslationPackView` 的窗口
    static let nextStepOpenTranslationPack = Notification.Name("dev.local.zapthen.openTranslationPack")
}

/// 系统翻译的语言包下载引导：系统只在 `.translationTask` 给的会话里弹「下载」授权，所以要一个真窗口。
/// 只在用户主动点「下载」时才请求；下载的是英语与简体中文两个方向，之后离线翻译。
public struct TranslationPackView: View {
    enum Phase: Equatable { case checking, ready, needsDownload, downloading, failed(String) }

    @State private var phase: Phase = .checking
    @State private var config: TranslationSession.Configuration?
    @State private var secondLeg = false
    @ObservedObject private var lang = LanguageStore.shared

    public init() {}

    private static let en = Locale.Language(identifier: "en")
    private static let zh = Locale.Language(identifier: "zh-Hans")

    public var body: some View {
        VStack(alignment: .leading, spacing: ZSpace.s4) {
            HStack(spacing: ZSpace.s3) {
                RowIcon(id: "action.translate", size: 28)
                Text(L("系统翻译语言包")).font(.system(size: ZSize.row, weight: .semibold))
            }
            Text(message).font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text2).fixedSize(horizontal: false, vertical: true)
            HStack {
                if phase == .downloading { ProgressView().controlSize(.small) }
                Spacer()
                switch phase {
                case .needsDownload, .failed:
                    Button(L("下载英语与简体中文")) { start() }.buttonStyle(.borderedProminent).tint(ZapthenStyle.accent).keyboardShortcut(.defaultAction)
                case .ready:
                    Button(L("完成")) { NSApp.keyWindow?.close() }.buttonStyle(.borderedProminent).tint(ZapthenStyle.accent).keyboardShortcut(.defaultAction)
                default: EmptyView()
                }
            }
        }
        .padding(ZSpace.s6)
        .frame(width: 440)
        .background(ZapthenStyle.pageBackground)
        .tint(ZapthenStyle.controlTint)
        .task { await refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in Task { await refresh() } }
        .translationTask(config) { session in
            do {
                try await session.prepareTranslation()
                if !secondLeg {
                    secondLeg = true
                    config = TranslationSession.Configuration(source: Self.zh, target: Self.en)
                } else {
                    secondLeg = false
                    config = nil
                    await refresh()
                }
            } catch {
                secondLeg = false
                config = nil
                phase = .failed(L("没有下载成功：%@。也可以到「系统设置 → 通用 → 语言与地区 → 翻译语言」手动下载。", error.localizedDescription))
            }
        }
    }

    private var message: String {
        switch phase {
        case .checking: L("正在检查…")
        case .ready: L("已就绪。选中文字点「翻译」会直接在本机翻译，不联网、不要密钥。")
        case .needsDownload: L("翻译默认用 macOS 自带的翻译，在你的 Mac 上完成，选中的文字不会发到任何服务器。需要先下载一次英语与简体中文（系统会弹出授权，约几百 MB）。")
        case .downloading: L("正在请求下载，请在系统弹出的提示里点「下载」。")
        case .failed(let m): m
        }
    }

    private func start() {
        phase = .downloading
        secondLeg = false
        config = TranslationSession.Configuration(source: Self.en, target: Self.zh)
    }

    private func refresh() async {
        if await SystemTranslationChannel.packInstalled([(Self.en, Self.zh), (Self.zh, Self.en)]) { phase = .ready; return }
        switch phase {            // 下载中 / 失败提示不被轮询覆盖
        case .downloading, .failed, .needsDownload: break
        default: phase = .needsDownload
        }
    }
}
