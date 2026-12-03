import Foundation
import SwiftUI
import Combine

// 0.33.0（卡 33）：设置 →「剪贴板与笔记」→「文件架」这一组背后的数据。
// 常用跟随「存到云盘」只读那边的开关，这里不另设开关；临时放满几天提示存一个数字，默认 7。

@MainActor
public final class ShelfSettingsModel: ObservableObject {
    @Published public var oldDays: Int
    @Published public private(set) var followsCloud = false
    @Published public private(set) var oldCount = 0
    private let defaults: UserDefaults
    /// 在访达中打开文件架 / 清掉旧的：App 层接（清掉返回清了几个）
    public var onOpenFolder: (() -> Void)?
    public var onClean: (() -> Int)?
    /// 刷新「几个已放满」「是否跟随云盘」：App 层接，读文件架索引
    public var onRefresh: (() -> (followsCloud: Bool, oldCount: Int))?

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        oldDays = ShelfConfig.oldDays(defaults)
    }

    public func reload() {
        oldDays = ShelfConfig.oldDays(defaults)
        if let r = onRefresh?() { followsCloud = r.followsCloud; oldCount = r.oldCount }
    }

    public func setOldDays(_ n: Int) {
        let v = min(max(n, ShelfConfig.oldDaysRange.lowerBound), ShelfConfig.oldDaysRange.upperBound)
        oldDays = v
        // view-guard-ok: 设置模型的保存方法，用户点步进器触发，不在视图 body 里
        defaults.set(v, forKey: ShelfConfig.oldDaysKey)
        if let r = onRefresh?() { followsCloud = r.followsCloud; oldCount = r.oldCount }
    }

    public func clean() {
        _ = onClean?()
        if let r = onRefresh?() { followsCloud = r.followsCloud; oldCount = r.oldCount }
    }
}

/// 「文件架」这一组设置（嵌在「剪贴板与笔记」页里）
struct ShelfSettingsGroup: View {
    @ObservedObject var model: ShelfSettingsModel
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        SettingsGroup(L("文件架")) {
            SettingsRow(L("常用文件跟随「存到云盘」"), symbol: "icloud",
                        detail: model.followsCloud ? L("现在放在云盘里，两台 Mac 共用。") : L("没开云盘，常用文件只存在这台 Mac。"),
                        help: L("临时只存在这台 Mac，不进云盘。单个超过 100 MB 的常用文件也只存本机。"),
                        newID: SettingsFocus.shelfGroup) {
                Button(L("去设置")) { SettingsNavigator.shared.open(.notes, focus: nil) }
            }
            .settingsFocus(SettingsFocus.shelfGroup)
            SettingsRow(L("临时放满几天提示"), symbol: "clock") {
                Stepper(L("%lld 天", model.oldDays), value: Binding(get: { model.oldDays }, set: { model.setOldDays($0) }), in: ShelfConfig.oldDaysRange).fixedSize()
            }
            ShortcutRecorderRow(id: ShortcutID.shelf, title: L("打开文件架快捷键"), detail: L("在任何 App 里按下，直接打开文件架。"))
            SettingsRow(L("在访达中打开文件架"), symbol: "folder") {
                Button(L("打开")) { model.onOpenFolder?() }
            }
            SettingsRow(L("清掉旧的"), symbol: "trash",
                        detail: model.oldCount > 0 ? L("临时里有 %lld 个放满了 %lld 天，移到废纸篓。", model.oldCount, model.oldDays) : L("临时里没有放满的文件。")) {
                Button(L("清掉旧的")) { model.clean() }.disabled(model.oldCount == 0)
            }
        }
        .onAppear { model.reload() }
    }
}
