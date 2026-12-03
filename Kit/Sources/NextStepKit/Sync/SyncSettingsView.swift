import SwiftUI
import AppKit

// 卡 19：设置 → 通用 → 同步。开关 + 选位置（自动列出本机找到的云盘）+ 状态。
// 文案原则：说清"靠你选的云盘同步，Zapthen 不经手"，不出现 iCloud 账号、服务器、上传之类让人以为要注册的词。

struct SyncGroups: View {
    @ObservedObject var service: SyncService
    @ObservedObject private var lang = LanguageStore.shared
    @State private var changing = false

    var body: some View {
        VStack(alignment: .leading, spacing: ZSpace.s6) {
            SettingsGroup(L("存到云盘"), footer: L("笔记、摘录、片段和常用入口会存成人能直接读的文件，放在你选的云盘文件夹里的「Zapthen」文件夹：换电脑、重装不丢，手机「文件」App 和 Obsidian 里都能看。数据只走你自己的云盘，Zapthen 没有服务器，也不要账号；有第二台 Mac 时会自动保持一致。剪贴板历史、快捷键、权限和各种密钥不会存。在这些文件里改字不会回到 Zapthen。")) {
                SettingsRow(L("把笔记和片段存到云盘"), symbol: "icloud.and.arrow.up",
                            detail: service.locationPath == nil ? L("先在下面选一个云盘位置") : nil) {
                    Toggle("", isOn: Binding(get: { service.enabled }, set: { service.setEnabled($0); if !$0 { changing = false } }))
                        .labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
                        .disabled(service.locationPath == nil)
                }
                if service.enabled, let path = service.locationPath {
                    SettingsRow(service.provider.title, symbol: service.provider.symbol, detail: SyncLocations.display(path)) {
                        HStack(spacing: ZSpace.s3) {
                            Button(L("打开文件夹")) { service.revealFolder() }
                            Button(L("更换…")) { changing.toggle(); service.refreshCandidates() }
                        }
                    }
                    SettingsRow(L("上次存入"), symbol: "clock") {
                        HStack(spacing: ZSpace.s3) {
                            Text(service.running ? L("正在存入…") : (service.lastSync.map(Self.format) ?? L("还没存过")))
                                .font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
                            Button(L("立即存入")) { service.syncNow() }.disabled(service.running)
                        }
                    }
                    if let f = service.failure {
                        noteRow(Self.failureText(f), symbol: "exclamationmark.triangle.fill", tint: .orange)
                    } else if !service.otherDeviceNames.isEmpty {
                        noteRow(L("已和 %@ 保持一致", ListFormatter.localizedString(byJoining: service.otherDeviceNames)), symbol: "checkmark.circle.fill", tint: .green)
                    }
                    if let m = service.lastMerge, m.snippets + m.notes > 0 {
                        noteRow(L("已从云盘里恢复 %lld 个片段、%lld 条笔记", m.snippets, m.notes), symbol: "arrow.down.circle.fill", tint: .green)
                    }
                    if service.waiting > 0 {
                        noteRow(L("有 %lld 个文件还在云盘里下载，下载完会自动继续", service.waiting), symbol: "icloud.and.arrow.down", tint: .secondary)
                    }
                }
            }
            if !service.enabled || changing {
                SettingsGroup(L("存到哪个云盘"), footer: L("Zapthen 会在你选的位置下建一个「Zapthen」文件夹，只往里面写自己的文件。")) {
                    if let b = service.existingBackup {
                        SettingsRow(L("找到你之前存的 %lld 条笔记、%lld 个片段", b.notes, b.snippets), symbol: "arrow.down.circle", detail: SyncLocations.display(b.location.path)) {
                            Button(L("恢复数据")) { service.use(location: b.location.path, trigger: .restore); changing = false }
                        }
                    }
                    ForEach(service.candidates) { c in
                        SettingsRow(c.provider.title, symbol: c.provider.symbol, detail: SyncLocations.display(c.path)) {
                            Button(L("使用")) { service.use(location: c.path, trigger: .settings); changing = false }
                        }
                    }
                    SettingsRow(L("选择文件夹…"), symbol: "folder.badge.plus",
                                detail: service.candidates.isEmpty ? L("没有找到常见的云盘，可以选任何会被同步盘同步的文件夹") : L("放在别的同步盘里也可以")) {
                        Button(L("选择…")) { if let p = SyncGroups.chooseFolder() { service.use(location: p, trigger: .settings); changing = false } }
                    }
                }
            }
        }
    }

    private func noteRow(_ text: String, symbol: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: ZSpace.s2) {
            Image(systemName: symbol).foregroundStyle(tint).font(.system(size: ZSize.meta))
            Text(text).font(.system(size: ZSize.meta)).foregroundStyle(tint == .secondary ? Color.secondary : tint)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func failureText(_ f: SyncFailure) -> String {
        switch f {
        case .folderMissing: L("找不到云盘里的文件夹，可能被移走了，或者云盘还没挂载好")
        case .notWritable: L("云盘里的文件夹现在写不进去：请看看云盘有没有在线、文件夹有没有被移走")
        case .other: L("这一轮没有存成功，稍后会自动再试")
        }
    }

    static func format(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: Localizer.effectiveLanguage); f.setLocalizedDateFormatFromTemplate("MMMdHHmm")
        return f.string(from: d)
    }

    static func chooseFolder() -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = L("选一个会被云盘同步的文件夹")
        panel.prompt = L("使用这个文件夹")
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}
