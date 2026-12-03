import SwiftUI
import AppKit

/// 「问一下」「翻译」：流式输出，可追问，可复制 / 存档
struct AskView: View {
    @ObservedObject var model: AskModel
    let selection: String
    let close: () -> Void
    @FocusState private var followUpFocused: Bool
    @State private var copied = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.6)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: ZSpace.s3) {
                        Text(selection)
                            .font(.system(size: ZSize.meta))
                            .foregroundStyle(ZapthenStyle.text2)
                            .lineLimit(3)
                            .padding(ZSpace.s3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(Color(nsColor: .quaternarySystemFill)))
                        ForEach(model.turns) { turn in
                            if turn.role == "user" {
                                Text(turn.text).font(.system(size: ZSize.meta, weight: .medium))
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                            } else {
                                Text(turn.text.isEmpty && model.isStreaming ? "…" : turn.text)
                                    .font(.system(size: ZSize.body))
                                    .lineSpacing(3)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        if let err = model.errorText {
                            Label(err, systemImage: "exclamationmark.triangle")
                                .font(.system(size: ZSize.meta))
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(ZSpace.s4)
                }
                .onChange(of: model.turns) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
            }
            Divider().opacity(0.6)
            footer
        }
        .onAppear { followUpFocused = true }
    }

    private var header: some View {
        HStack(spacing: ZSpace.s2) {
            Image(systemName: model.kind == .ask ? "sparkles" : "character.bubble")
                .foregroundStyle(ZapthenStyle.accent)
            Text(model.kind.title).font(.system(size: ZSize.body, weight: .semibold))
            if model.isStreaming { ProgressView().controlSize(.small).scaleEffect(0.7) }
            Spacer()
            if let badge = model.modelBadge {
                Text(badge).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2)
                    .padding(.horizontal, ZSpace.s2).frame(height: 18)
                    .overlay(Capsule().stroke(ZapthenStyle.text3.opacity(0.5), lineWidth: 0.5))
                    .help(L("用的是 Mac 自带的 Apple 模型：免费、不出这台 Mac，答得浅时可以在 设置 → AI 与翻译 换成自己的模型"))
            }
            Button(action: close) {
                Image(systemName: "xmark.circle.fill").foregroundStyle(ZapthenStyle.text3)
            }
            .buttonStyle(.plain)
            .help(L("关闭（Esc）"))
        }
        .padding(.horizontal, ZSpace.s4)
        .padding(.vertical, ZSpace.s3)
    }

    private var footer: some View {
        HStack(spacing: ZSpace.s2) {
            TextField(L("追问，回车发送"), text: $model.followUp)
                .textFieldStyle(.plain)
                .font(.system(size: ZSize.body))
                .focused($followUpFocused)
                .onSubmit { model.sendFollowUp() }
                .padding(.horizontal, ZSpace.s3).padding(.vertical, ZSpace.s2)
                .background(RoundedRectangle(cornerRadius: ZRadius.control, style: .continuous).fill(Color(nsColor: .quaternarySystemFill)))
            Button(copied ? L("已复制") : L("复制")) {
                let text = model.lastAnswer
                guard !text.isEmpty else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copied = true
            }
            Button(model.archived ? L("已存档") : L("存档")) { model.archive() }
                .disabled(model.archived || model.turns.isEmpty)
        }
        .controlSize(.small)
        .padding(ZSpace.s3)
    }
}
