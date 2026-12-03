import SwiftUI
import AppKit
import ItemsCore

// 卡 14：设置 →「AI」页。总开关、两段可复制的接入配置、每日导出文件夹、各类条目计数与清空。

@MainActor
public final class AIAccessModel: ObservableObject {
    @Published public private(set) var enabled: Bool
    @Published public private(set) var counts: [ItemKind: Int] = [:]
    @Published public private(set) var total = 0
    @Published public var note = ""
    public let helperPath: String
    private let store: Store
    /// 复制文字到剪贴板（App 层注入；单测和离屏渲染不碰通用剪贴板）
    public var copyToPasteboard: (String) -> Void = { _ in }
    public var openExportFolder: () -> Void = {}
    /// 总开关变了（遥测 ai_access）
    public var onToggled: ((Bool) -> Void)?

    public init(store: Store, helperPath: String) {
        self.store = store
        self.helperPath = helperPath
        self.enabled = store.items.aiAccessEnabled
        reload()
    }

    public func reload() {
        counts = (try? store.items.counts()) ?? [:]
        total = (try? store.items.total()) ?? 0
        enabled = store.items.aiAccessEnabled
    }

    public func setEnabled(_ on: Bool) {
        try? store.items.setAIAccess(on)
        enabled = store.items.aiAccessEnabled
        onToggled?(enabled)
    }

    public func count(_ kind: ItemKind) -> Int { counts[kind] ?? 0 }

    public func clear(_ kind: ItemKind) {
        guard kind != .clip else { return }
        store.clearItems(kind: kind)
        reload()
        note = L("已清空")
    }

    /// 命令行里要加引号的路径（含空格时）
    private var quotedPath: String { helperPath.contains(" ") ? "\"\(helperPath)\"" : helperPath }

    /// Claude Code：一行命令，注册成用户级 MCP 服务
    public var claudeCodeCommand: String { "claude mcp add --scope user zapthen -- \(quotedPath)" }

    /// Claude 桌面版：加进 claude_desktop_config.json 的 mcpServers
    public var claudeDesktopJSON: String {
        let escaped = helperPath.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return """
        {
          "mcpServers": {
            "zapthen": {
              "command": "\(escaped)"
            }
          }
        }
        """
    }
}

/// 「AI 与翻译」页下半：允许本机 AI 读取 + 折叠的接入配置
struct AIAccessGroups: View {
    @ObservedObject var model: AIAccessModel
    @Binding var configOpen: Bool
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        SettingsGroup(L("让 AI 读到你记下的东西"),
                      footer: L("笔记、摘录、复制过的文字和选中后用过的动作，连同出处，只存在这台 Mac 上；只有你在本机接入的 AI 能读到。")) {
            SettingsRow(L("允许本机 AI 读取"), symbol: "sparkles", detail: L("AI 只能新增一类内容：它替你「记成笔记」的笔记。")) {
                Toggle("", isOn: Binding(get: { model.enabled }, set: { model.setEnabled($0) }))
                    .labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
            }
            Button { withAnimation(.easeOut(duration: 0.15)) { configOpen.toggle() } } label: {
                SettingsRow(L("接入 Claude Code / Claude 桌面版"), symbol: "terminal") {
                    Image(systemName: "chevron.right").font(.system(size: ZSize.label, weight: .semibold)).foregroundStyle(ZapthenStyle.text3)
                        .rotationEffect(.degrees(configOpen ? 90 : 0))
                }
            }
            .buttonStyle(.plain)
            if configOpen {
                configRow(symbol: "terminal", title: L("接入 Claude Code"), detail: L("在终端里运行这一行，之后新开的 Claude Code 会话就能用。"), text: model.claudeCodeCommand)
                configRow(symbol: "macwindow", title: L("接入 Claude 桌面版"), detail: L("加进它的配置文件（设置 → 开发者 → 编辑配置），然后重启 Claude。"), text: model.claudeDesktopJSON)
            }
        }
        .onAppear { model.reload() }
    }

    private func configRow(symbol: String, title: String, detail: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: ZSpace.s2) {
            SettingsRow(title, symbol: symbol, detail: detail) {
                Button(L("复制")) { model.copyToPasteboard(text) }
            }
            Text(text)
                .font(.system(size: ZSize.label, design: .monospaced)).foregroundStyle(ZapthenStyle.text2)
                .textSelection(.enabled)
                .padding(ZSpace.s3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(Color(nsColor: .quaternarySystemFill)))
                .padding(.horizontal, ZSpace.s4).padding(.bottom, ZSpace.s3)
        }
    }
}
