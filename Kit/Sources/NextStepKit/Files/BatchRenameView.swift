import SwiftUI

// 0.24.0 批量重命名窗口：规则 + 预览 + 改名 / 撤销。预览随规则实时变；改完之后收起预览，只留结果和「撤销上次改名」。

public struct BatchRenameView: View {
    @ObservedObject var model: BatchRenameModel
    @ObservedObject private var lang = LanguageStore.shared
    public init(model: BatchRenameModel) { self.model = model }

    public var body: some View {
        VStack(alignment: .leading, spacing: ZSpace.s3) {
            HStack(spacing: ZSpace.s2) {
                Image(systemName: "pencil.and.list.clipboard").font(.system(size: ZSize.row)).foregroundStyle(ZapthenStyle.accent)
                Text(L("批量重命名")).font(.system(size: ZSize.row, weight: .semibold))
                Text(L("%lld 个文件", model.urls.count)).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                Spacer(minLength: 0)
            }
            Picker("", selection: $model.rule.mode) {
                Text(L("加序号")).tag(RenameRule.Mode.sequence)
                Text(L("替换文字")).tag(RenameRule.Mode.replace)
                Text(L("加前缀")).tag(RenameRule.Mode.prefix)
                Text(L("加后缀")).tag(RenameRule.Mode.suffix)
            }
            .pickerStyle(.segmented).labelsHidden()
            .disabled(model.applied)
            rules.disabled(model.applied)
            if model.applied {
                Spacer(minLength: 0)
            } else {
                preview
            }
            if let m = model.message {
                Label(m, systemImage: "checkmark.circle.fill").font(.system(size: ZSize.meta)).foregroundStyle(.green.opacity(0.85))
            }
            HStack(spacing: ZSpace.s2) {
                Button { model.apply() } label: { Label(L("改名（%lld 个）", model.changeCount), systemImage: "checkmark") }
                    .buttonStyle(.borderedProminent).tint(ZapthenStyle.accent)
                    .disabled(model.applied || model.changeCount == 0)
                    .keyboardShortcut(.defaultAction)
                Button { model.undo() } label: { Label(L("撤销上次改名"), systemImage: "arrow.uturn.backward") }
                    .disabled(!model.canUndo)
                Spacer(minLength: 0)
                Button(L("关闭")) { model.onClose?() }
            }
        }
        .padding(ZSpace.s4)
        .frame(minWidth: 560, minHeight: 440)
    }

    @ViewBuilder private var rules: some View {
        VStack(alignment: .leading, spacing: ZSpace.s2) {
            switch model.rule.mode {
            case .sequence:
                row(L("名字"), L("留空 = 保留原名"), $model.rule.base)
                HStack(spacing: ZSpace.s3) {
                    Stepper(L("从 %lld 开始", model.rule.start), value: $model.rule.start, in: 0...99_999).fixedSize()
                    Stepper(L("补零到 %lld 位", model.rule.digits), value: $model.rule.digits, in: 1...6).fixedSize()
                    Spacer(minLength: 0)
                }
                row(L("名字和序号之间"), "-", $model.rule.separator).frame(maxWidth: 260)
            case .replace:
                row(L("把"), L("要找的文字"), $model.rule.find)
                row(L("换成"), L("留空 = 删掉"), $model.rule.replacement)
            case .prefix: row(L("前缀"), "", $model.rule.prefix)
            case .suffix: row(L("后缀"), L("加在扩展名前面"), $model.rule.suffix)
            }
        }
    }

    private func row(_ label: String, _ prompt: String, _ text: Binding<String>) -> some View {
        HStack(spacing: ZSpace.s3) {
            Text(label).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2).frame(width: 96, alignment: .trailing)
            TextField("", text: text, prompt: Text(prompt)).textFieldStyle(.roundedBorder)
        }
    }

    private var preview: some View {
        let items = model.items
        return ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(items) { it in
                    HStack(alignment: .firstTextBaseline, spacing: ZSpace.s2) {
                        Text(it.oldName).font(.system(size: ZSize.meta, design: .monospaced)).foregroundStyle(ZapthenStyle.text2).lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "arrow.right").font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3)
                        VStack(alignment: .leading, spacing: 1) {
                            switch it.status {
                            case .ok:
                                Text(it.newName).font(.system(size: ZSize.meta, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                                if it.adjusted { Text(L("重名，已自动加序号")).font(.system(size: ZSize.label)).foregroundStyle(.orange) }
                            case .unchanged:
                                Text(L("不变")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text3)
                            case .invalid(let why):
                                Text(why).font(.system(size: ZSize.meta)).foregroundStyle(Color.red.opacity(0.85))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, ZSpace.s3).padding(.vertical, ZSpace.s1)
                    Divider().opacity(0.4)
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(Color(nsColor: .quaternarySystemFill).opacity(0.7)))
        .frame(maxHeight: .infinity)
    }
}
