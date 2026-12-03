import SwiftUI
import AppKit
import ItemsCore

// 卡 14：笔记小窗。搜到一条笔记（或摘录）回车，在面板的位置打开：可编辑正文（失焦即存）、复制、删除（二次确认）、
// 显示出处与时间；附件显示缩略图，点开用系统默认 App。用现有 FloatingPanel 的风格，不激活前台 App。

@MainActor
public final class ItemWindowModel: ObservableObject {
    public let item: ItemRecord
    @Published public var text: String
    @Published public var confirmingDelete = false
    private var savedText: String
    /// 失焦 / 关闭时正文有改动才回调：条目 id、新正文
    public var onSave: ((String, String) -> Void)?
    public var onDelete: ((String) -> Void)?
    public var onCopy: ((String) -> Void)?
    public var onOpenAttachment: ((ItemAttachment) -> Void)?
    /// 附件的绝对路径（缩略图和点开用）
    public var attachmentURL: (ItemAttachment) -> URL = { URL(fileURLWithPath: $0.path) }

    public init(item: ItemRecord) {
        self.item = item
        self.text = item.text
        self.savedText = item.text
    }

    /// 失焦即存：正文没变就什么都不做
    public func commit() {
        guard text != savedText else { return }
        savedText = text
        onSave?(item.id, text)
    }

    public var isDirty: Bool { text != savedText }

    /// 卡 17：正文里的 `- [ ]` 待办行
    public var todoLines: [TodoLine] { TodoLines.parse(text) }

    /// 勾 / 取消勾一行，正文改完立刻保存
    public func toggleTodo(line: Int) {
        text = TodoLines.toggle(text, line: line)
        commit()
    }

    public func copy() { onCopy?(text) }

    /// 第一次点只进入确认态，第二次才真删
    public func requestDelete() {
        if confirmingDelete { onDelete?(item.id) } else { confirmingDelete = true }
    }

    public func cancelDelete() { confirmingDelete = false }

    // MARK: 展示

    public var kindLabel: String { item.kind == .excerpt ? L("摘录") : L("笔记") }

    public var sourceLine: String? {
        let parts = [item.appName.flatMap { $0.isEmpty ? nil : $0 }, item.site].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    public var timeLine: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: Localizer.effectiveLanguage)
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: item.created)
    }
}

public struct ItemWindowView: View {
    @ObservedObject var model: ItemWindowModel
    @ObservedObject private var lang = LanguageStore.shared
    @FocusState private var focused: Bool
    public init(model: ItemWindowModel) { self.model = model }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().opacity(0.6)
            TextEditor(text: $model.text)
                .font(.system(size: ZSize.body))
                .scrollContentBackground(.hidden)
                .focused($focused)
                .frame(minHeight: 96, maxHeight: 240)
                .padding(.horizontal, ZSpace.s3).padding(.vertical, ZSpace.s2)
                .onChange(of: focused) { _, now in if !now { model.commit() } }
                .onAppear { DispatchQueue.main.async { focused = true } }
            if !model.todoLines.isEmpty { todoList }
            if !model.item.attachments.isEmpty {
                attachments
            }
            Divider().opacity(0.6)
            footer
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: ZSpace.s1) {
            HStack(spacing: ZSpace.s2) {
                Image(systemName: model.item.kind == .excerpt ? "quote.opening" : "note.text").font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2)
                Text(model.kindLabel).font(.system(size: ZSize.label, weight: .medium)).foregroundStyle(ZapthenStyle.text2)
                Text(model.timeLine).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3)
                Spacer(minLength: 0)
            }
            if let title = model.item.title, !title.isEmpty {
                Text(title).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2).lineLimit(1).truncationMode(.tail)
            }
            if let source = model.sourceLine {
                Text(source).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2).lineLimit(1).truncationMode(.tail)
            }
        }
        .padding(.horizontal, ZSpace.s4).padding(.top, ZSpace.s3).padding(.bottom, ZSpace.s2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 卡 17：待办行（`- [ ]`）显示成可勾选的一列
    private var todoList: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(L("待办")).font(.system(size: ZSize.label, weight: .medium)).foregroundStyle(ZapthenStyle.text2)
            ForEach(model.todoLines) { line in
                Button { model.toggleTodo(line: line.id) } label: {
                    HStack(spacing: ZSpace.s2) {
                        Image(systemName: line.done ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: ZSize.row)).foregroundStyle(line.done ? ZapthenStyle.switchOn : ZapthenStyle.text2)
                        Text(line.text.isEmpty ? " " : line.text)
                            .font(.system(size: ZSize.body)).strikethrough(line.done).foregroundStyle(line.done ? Color.secondary : Color.primary)
                            .lineLimit(2).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .quaternarySystemFill).opacity(0.5))
    }

    private var attachments: some View {
        HStack(spacing: ZSpace.s2) {
            ForEach(Array(model.item.attachments.enumerated()), id: \.offset) { _, a in
                let url = model.attachmentURL(a)
                Group {
                    if let img = NSImage(contentsOf: url) {
                        Image(nsImage: img).resizable().scaledToFill()
                    } else {
                        Image(systemName: "doc").font(.system(size: ZSize.query)).foregroundStyle(ZapthenStyle.text2)
                    }
                }
                .frame(width: 72, height: 72)
                .background(Color(nsColor: .quaternarySystemFill))
                .clipShape(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous))
                .contentShape(Rectangle())
                .onTapGesture { model.onOpenAttachment?(a) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, ZSpace.s4).padding(.bottom, ZSpace.s3)
    }

    private var footer: some View {
        HStack(spacing: ZSpace.s3) {
            if model.confirmingDelete {
                Text(L("确定删除这条？")).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2)
                Button(L("删除")) { model.requestDelete() }
                    .buttonStyle(.plain).foregroundStyle(.red).font(.system(size: ZSize.meta, weight: .medium))
                Button(L("取消")) { model.cancelDelete() }
                    .buttonStyle(.plain).foregroundStyle(ZapthenStyle.text2).font(.system(size: ZSize.meta))
            } else {
                Button { model.copy() } label: { Label(L("复制"), systemImage: "doc.on.doc") }
                    .buttonStyle(.plain).foregroundStyle(ZapthenStyle.accent).font(.system(size: ZSize.meta, weight: .medium))
                Button { model.requestDelete() } label: { Label(L("删除"), systemImage: "trash") }
                    .buttonStyle(.plain).foregroundStyle(ZapthenStyle.text2).font(.system(size: ZSize.meta))
            }
            Spacer(minLength: 0)
            Text(L("改完直接关，自动保存 · Esc 关闭")).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2)
        }
        .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s2)
    }
}
