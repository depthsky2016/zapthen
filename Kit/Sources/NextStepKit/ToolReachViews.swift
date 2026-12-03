import SwiftUI

// 0.45.0（卡 47）：设置「小工具」页顶部的能力地图 +「你可能用得上」，通用页品牌下面的一行入口。

struct ToolReachCard: View {
    let reach: ToolReach
    @Binding var category: ToolCategory?
    var open: (ToolPlugin) -> Void = { _ in }
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: ZSpace.s3) {
            Text(L("Zapthen 能做 %lld 件事 · 你用过 %lld 件", reach.total, reach.used))
                .font(.system(size: ZSize.row, weight: .semibold)).foregroundStyle(ZapthenStyle.text1)
            FlowLayout(spacing: ZSpace.s2, lineSpacing: ZSpace.s2) {
                ForEach(reach.categories, id: \.category) { stat in
                    let on = category == stat.category
                    Button { category = on ? nil : stat.category } label: {
                        HStack(spacing: ZSpace.s2) {
                            RowIcon(category: stat.category, size: 26)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(stat.category.title).font(.system(size: ZSize.meta, weight: .medium)).foregroundStyle(ZapthenStyle.text1)
                                Text(L("用过 %lld / 共 %lld", stat.used, stat.total)).font(.system(size: ZSize.label).monospacedDigit()).foregroundStyle(ZapthenStyle.text3)
                            }
                        }
                        .padding(.horizontal, ZSpace.s2).padding(.vertical, ZSpace.s1 + 1)
                        .background(RoundedRectangle(cornerRadius: ZRadius.row, style: .continuous).fill(on ? ZapthenStyle.selFill : ZapthenStyle.chipFill))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(stat.category.title)
                }
            }
            if !reach.suggestions.isEmpty {
                VStack(alignment: .leading, spacing: ZSpace.s1) {
                    Text(L("你可能用得上")).font(.system(size: ZSize.label, weight: .semibold)).foregroundStyle(ZapthenStyle.text2)
                    ForEach(reach.suggestions, id: \.plugin) { sg in
                        HStack(spacing: ZSpace.s3) {
                            RowIcon(plugin: sg.plugin, size: 24)
                            Text(sg.text).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text1).lineLimit(1).truncationMode(.tail)
                            Spacer(minLength: ZSpace.s2)
                            Button(L("打开并试试")) { open(sg.plugin) }
                        }
                    }
                }
            }
        }
        .padding(ZSpace.s4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: ZapthenStyle.cardRadius, style: .continuous).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: ZapthenStyle.cardRadius, style: .continuous).strokeBorder(ZapthenStyle.hairline, lineWidth: 0.5))
    }
}

/// 通用页：「能做 N 件事，你用过 M 件　看看 ›」，点了到小工具页
struct ToolReachLine: View {
    let reach: ToolReach
    var go: () -> Void = { SettingsNavigator.shared.page = .tools }
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        Button(action: go) {
            HStack(spacing: ZSpace.s3) {
                RowIcon(id: "cat.calc", kind: .tool(.calc), symbol: "wrench.and.screwdriver", size: 28)
                Text(L("能做 %lld 件事，你用过 %lld 件", reach.total, reach.used)).font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text1)
                Spacer(minLength: ZSpace.s2)
                Text(L("看看") + " ›").font(.system(size: ZSize.meta, weight: .medium)).foregroundStyle(ZapthenStyle.accent)
            }
            .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: ZapthenStyle.cardRadius, style: .continuous).fill(ZapthenStyle.brandFill))
            .overlay(RoundedRectangle(cornerRadius: ZapthenStyle.cardRadius, style: .continuous).strokeBorder(ZapthenStyle.brandStroke, lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

extension ToolReach {
    /// 此刻本机的能力地图
    @MainActor static func current(enabled: Set<ToolPlugin>) -> ToolReach {
        build(enabled: enabled, uses: ToolUseLedger().counts(), misses: ToolMissLedger().counts())
    }
}
