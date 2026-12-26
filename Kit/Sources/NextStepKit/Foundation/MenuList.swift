import AppKit
import SwiftUI

// 0.71.0 菜单栏下拉里「能点的那几行」由用户自己排：放哪些、什么顺序、哪里画分隔线。
// 一行 = 命令表里的一条命令（和面板、快捷键同一个执行闭包）、一个 App、一个网址、一条快捷指令，或一条分隔线。
// 默认那几行和以前一样、顺序也一样；读数、健康这些「看的」仍走 MenuSectionRegistry，固定在上面；设置、更新、退出固定在下面。
// 名单只存本机。

public struct MenuEntry: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case feature, app, url, shortcut, separator }
    public var id: String
    public var kind: Kind
    public var name: String
    /// 同 `PinnedEntry.value`：命令 id / bundle id / 网址 / 快捷指令名
    public var value: String
    public var on: Bool

    public init(id: String = UUID().uuidString, kind: Kind, name: String = "", value: String = "", on: Bool = true) {
        self.id = id; self.kind = kind; self.name = name; self.value = value; self.on = on
    }
    public init(_ p: PinnedEntry) {
        self.init(id: p.id, kind: Kind(rawValue: p.kind.rawValue) ?? .url, name: p.name.trimmingCharacters(in: .whitespacesAndNewlines), value: p.value.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    public var pinned: PinnedEntry? { PinnedEntry.Kind(rawValue: kind.rawValue).map { PinnedEntry(id: id, kind: $0, name: name, value: value) } }

    static func builtin(_ value: String) -> MenuEntry { MenuEntry(id: "menu." + value, kind: .feature, value: value) }
    static func line(_ n: Int) -> MenuEntry { MenuEntry(id: "menu.line\(n)", kind: .separator) }
    /// 自带的行只能关，不能删；自己加的和分隔线能删
    public var isBuiltin: Bool { MenuListStore.builtins.contains { $0.id == id && $0.kind == .feature } }

    /// 设置里叫它的名字（自带功能跟着界面语言走）
    @MainActor public var displayName: String {
        switch kind {
        case .separator: return L("分隔线")
        case .feature:
            switch value {
            case MenuListStore.barToggle: return L("选中后自动弹出小条")
            case MenuListStore.barPause: return L("暂停小条 1 小时")
            case ShortcutID.panel: return L("随手面板")
            case ShortcutID.clip: return L("粘贴列表")
            case SystemToggleKind.output.commandID: return L("输出设备")
            default:
                // 系统开关关着「系统开关」小工具时不在命令表里，名字直接按种类取
                if let k = SystemToggleKind.allCases.first(where: { $0.commandID == value }) { return k.title }
                return PinnedFeature.liveName(value) ?? name
            }
        default: return name
        }
    }

    var iconID: String {
        if kind == .feature {
            switch value {
            case MenuListStore.barToggle, MenuListStore.barPause: return "sidebar.selection"
            case ShortcutID.panel: return "sidebar.panel"
            default: return value.hasPrefix("system.") ? "tool.systemSwitch" : PinnedFeature.iconID(for: value)
            }
        }
        return pinned?.iconID ?? ""
    }
}

public final class MenuListStore: @unchecked Sendable {
    public static let shared = MenuListStore()
    public static let barToggle = "bar.toggle", barPause = "bar.pause"
    public static let limit = 40

    /// 出厂的样子 = 0.70 及以前写死的那几行，顺序一致
    public static let defaults: [MenuEntry] =
        [SystemToggleKind.output, .micMute, .dark, .hideDesktop].map { .builtin($0.commandID) } + [.line(1)]
        + [ShortcutID.panel, ShortcutID.clip, ShortcutID.newNote, ShortcutID.openTools, ShortcutID.screenshot, ShortcutID.keepAwake].map(MenuEntry.builtin) + [.line(2)]
        + [barToggle, barPause].map(MenuEntry.builtin)
    static let builtins = defaults.filter { $0.kind == .feature }

    private let list: UserListStore<MenuEntry>
    private let lock = NSLock()
    private var cached: [MenuEntry]?

    public init(directory: URL? = nil) { list = UserListStore(name: "menu-items", directory: directory) }

    static func normalized(_ items: [MenuEntry]) -> [MenuEntry] {
        var seen = Set<String>(), out: [MenuEntry] = []
        for i in items where i.kind == .separator || i.pinned?.isValid == true || i.isBuiltin { if seen.insert(i.id).inserted { out.append(i) } }
        for b in builtins where !seen.contains(b.id) { out.append(b) }
        return out
    }

    public var items: [MenuEntry] {
        lock.lock(); defer { lock.unlock() }
        if let cached { return cached }
        let raw = list.load()
        let v = raw.isEmpty ? Self.defaults : Self.normalized(raw)
        cached = v
        return v
    }

    public func save(_ items: [MenuEntry]) {
        let v = Self.normalized(items)
        lock.lock(); list.save(v); cached = v; lock.unlock()
    }
}

/// 把名单变成菜单项。`special` 给出有自己样子的那几行（输出设备子菜单、小条的打勾…），返回 `.hidden` = 此刻不该出现
@MainActor
public final class MenuListHost {
    public enum Special { case item(NSMenuItem), line(MenuLine), hidden, none }

    private let store: MenuListStore
    private let special: (String) -> Special
    private let feature: (String) -> MenuLine?
    private let open: (PinnedEntry) -> Void
    private var inserted: [NSMenuItem] = []

    /// feature：普通功能那一行（没加载返回 nil）；open：打开 App / 网址 / 快捷指令
    public init(store: MenuListStore = .shared, special: @escaping (String) -> Special, feature: @escaping (String) -> MenuLine? = MenuListHost.commandLine,
                open: @escaping (PinnedEntry) -> Void) {
        self.store = store; self.special = special; self.feature = feature; self.open = open
    }

    /// 命令表里的一条命令 → 一行：名字后面带上它的快捷键
    public static func commandLine(_ id: String) -> MenuLine? {
        let center = ShortcutCenter.shared
        guard let c = PinnedFeature.command(id: id, ctx: center.context()) else { return nil }
        let name = PinnedFeature.name(c)
        return .command(id, title: center.spec(id).map { name + "\u{3000}" + $0.display } ?? name)
    }

    /// 此刻要出现的项。开头、结尾和连着的分隔线不画
    func resolve() -> [NSMenuItem] {
        var out: [NSMenuItem] = [], pendingLine = false
        func add(_ i: NSMenuItem) {
            if pendingLine, !out.isEmpty { out.append(.separator()) }
            pendingLine = false
            out.append(i)
        }
        for e in store.items where e.on {
            if e.kind == .separator { pendingLine = true; continue }
            guard e.kind == .feature else {
                if let p = e.pinned { add(MenuLineItem(MenuLine(title: e.name) { [open] in open(p) })) }
                continue
            }
            switch special(e.value) {
            case .item(let i): add(i)
            case .line(let l): add(MenuLineItem(l))
            case .hidden: break
            case .none: if let l = feature(e.value) { add(MenuLineItem(l)) }
            }
        }
        return out
    }

    /// 名单里排在最后的开着的那行是不是小条的两项（它们和下面固定的「辅助功能」是一组，中间不画线）
    private var endsWithBar: Bool {
        store.items.last { $0.on }.map { $0.kind == .feature && [MenuListStore.barToggle, MenuListStore.barPause].contains($0.value) } ?? false
    }

    /// 每次展开前整段重来，插在 `anchor` 后面
    public func refresh(in menu: NSMenu, after anchor: NSMenuItem) {
        for i in inserted where i.menu === menu { menu.removeItem(i) }
        inserted = resolve()
        if !inserted.isEmpty, !endsWithBar { inserted.append(.separator()) }
        var index = menu.index(of: anchor)
        guard index >= 0 else { inserted = []; return }
        for i in inserted { index += 1; menu.insertItem(i, at: index) }
    }
}

// MARK: 设置

@MainActor
public final class MenuListModel: ObservableObject {
    @Published public private(set) var items: [MenuEntry]
    private let store: MenuListStore
    private let track: (String) -> Void

    public init(store: MenuListStore = .shared, track: @escaping (String) -> Void = { Telemetry.shared.track(.settingChange(field: .menuList, value: $0)) }) {
        self.store = store; self.track = track; items = store.items
    }

    private func commit(_ l: [MenuEntry], _ what: String) { store.save(l); items = store.items; track(what) }

    public var canAdd: Bool { items.count < MenuListStore.limit }
    public var takenFeatures: Set<String> { Set(items.filter { $0.kind == .feature && $0.on }.map(\.value)) }

    public func move(from: IndexSet, to: Int) {
        var l = items; l.move(fromOffsets: from, toOffset: to)
        if l != items { commit(l, "sorted") }
    }
    public func move(id: String, by delta: Int) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        let j = min(max(i + delta, 0), items.count - 1)
        guard i != j else { return }
        var l = items; l.insert(l.remove(at: i), at: j)
        commit(l, "sorted")
    }
    public func moveToTop(id: String) { move(id: id, by: -items.count) }
    public func setOn(_ id: String, _ on: Bool) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].on != on else { return }
        var l = items; l[i].on = on
        commit(l, on ? "on" : "off")
    }
    /// 加一项。名单里已经有、只是关着的 Zapthen 功能：打开它，不重复加
    @discardableResult
    public func add(_ e: MenuEntry) -> Bool {
        if e.kind == .feature, let i = items.firstIndex(where: { $0.kind == .feature && $0.value == e.value }) { setOn(items[i].id, true); return true }
        guard canAdd, e.kind == .separator || e.pinned?.isValid == true else { return false }
        commit([e] + items, "added")       // 新加的放最上面，一打开菜单就看得到
        return true
    }
    public func remove(_ id: String) {
        guard let e = items.first(where: { $0.id == id }), !e.isBuiltin else { return }
        commit(items.filter { $0.id != id }, "removed")
    }
    public func reset() { commit(MenuListStore.defaults, "reset") }
}

struct MenuListGroup: View {
    @StateObject private var model: MenuListModel
    @State private var adding = false
    @ObservedObject private var center = ShortcutCenter.shared
    @ObservedObject private var lang = LanguageStore.shared

    init(model: MenuListModel? = nil) { _model = StateObject(wrappedValue: model ?? MenuListModel()) }

    /// 开着但此刻出不来的原因（对应的小工具没加载、截图没打开）
    private func note(_ e: MenuEntry) -> String? {
        guard e.on, e.kind == .feature, ![MenuListStore.barToggle, MenuListStore.barPause, ShortcutID.panel].contains(e.value) else { return nil }
        if PinnedFeature.command(id: e.value, ctx: center.context()) != nil { return nil }
        return e.value == ShortcutID.screenshot ? L("先在「剪贴板」里打开截图") : L("先在「小工具」里加载")
    }

    var body: some View {
        SettingsGroup(L("下拉菜单"), footer: L("点菜单栏上的 Zapthen 图标看到的那一列。拖动调整顺序；设置、更新和退出总在最下面。"), accessory: { NewBadge(id: SettingsFocus.menuGroup) }) {
            ReorderList(items: model.items, move: { model.move(from: $0, to: $1) }) { e, last in
                row(e, last: last).contextMenu {
                    ReorderMenu(toTop: { model.moveToTop(id: e.id) }, up: { model.move(id: e.id, by: -1) }, down: { model.move(id: e.id, by: 1) })
                    if !e.isBuiltin { Divider(); Button(L("删除"), role: .destructive) { model.remove(e.id) } }
                }
            }
            if model.canAdd {
                AddRow(symbol: "plus", title: L("添加到下拉菜单…"), subtitle: L("Zapthen 的功能、App、网址或快捷指令")) { adding = true }
            }
            SettingsRow(L("分隔线"), detail: L("加在最上面，再拖到要分开的地方。")) {
                Button(L("加一条")) { model.add(MenuEntry(kind: .separator)) }.disabled(!model.canAdd)
            }
            SettingsRow(L("恢复成刚装上时的样子")) { Button(L("恢复默认")) { model.reset() } }
        }
        .id(SettingsFocus.menuGroup)
        .sheet(isPresented: $adding) {
            PinnedEntryEditor(startKind: .feature, title: L("加进下拉菜单"), allowsHotkey: false, taken: model.takenFeatures, takenLabel: L("已在菜单里"),
                              save: { e, _ in if model.add(MenuEntry(e)) { adding = false } }, cancel: { adding = false })
                .tint(ZapthenStyle.controlTint)
        }
    }

    private func row(_ e: MenuEntry, last: Bool) -> some View {
        let hint = note(e)
        return HStack(spacing: ZSpace.s3) {
            Image(systemName: "line.3.horizontal").font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3).frame(width: 14)
            if e.kind == .separator {
                Rectangle().fill(ZapthenStyle.text3.opacity(0.5)).frame(height: 1).frame(maxWidth: .infinity).accessibilityLabel(L("分隔线"))
            } else {
                Group {
                    if e.kind == .app { AppIconView(bundleID: e.value) }
                    else if let sid = e.pinned?.siteID { WebSiteIcon(siteID: sid, size: 28) }
                    else { RowIcon(id: e.iconID, size: 28, host: e.pinned?.iconHost, name: e.displayName) }
                }
                .opacity(e.on && hint == nil ? 1 : 0.45)
                Text(e.displayName).font(.system(size: ZSize.body)).lineLimit(1).foregroundStyle(e.on && hint == nil ? ZapthenStyle.text1 : ZapthenStyle.text2)
                if let hint {
                    // 点一下直接去能打开它的那一页
                    Button(hint) {
                        if e.value == ShortcutID.screenshot { SettingsNavigator.shared.open(.clipboard, focus: nil) }
                        else { SettingsNavigator.shared.open(.tools, focus: (e.value.hasPrefix("system.") ? ToolPlugin.systemSwitch : PinnedFeature.command(id: e.value, ctx: PinnedFeature.everything)?.owner)?.rawValue) }
                    }
                    .buttonStyle(.plain).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.accent).lineLimit(1)
                }
                Spacer(minLength: ZSpace.s2)
            }
            if !e.isBuiltin {
                Button { model.remove(e.id) } label: { Image(systemName: "trash").font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2) }
                    .buttonStyle(.borderless).help(L("删除")).accessibilityLabel(L("删除"))
            }
            if e.kind != .separator {
                Toggle("", isOn: Binding(get: { e.on }, set: { model.setOn(e.id, $0) })).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(ZapthenStyle.switchOn)
                    .accessibilityLabel(e.displayName)
            }
        }
        .padding(.horizontal, ZSpace.s4)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .bottom) { if !last { Divider().padding(.leading, ZSpace.s4) } }
        .contentShape(Rectangle())
    }
}
