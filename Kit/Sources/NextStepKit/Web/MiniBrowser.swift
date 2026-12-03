import SwiftUI
import AppKit
import Combine

// 0.47.0（卡 49）：小浏览器。网站面板原来只能开「已经添加的网站」，想随手看一个网页得先切去浏览器。
// 现在小窗顶栏有地址栏（⌘L）：打网址直接开，打别的词用设置里选的默认搜索引擎搜；空白页 = 新标签页（已加网站的图标格 + 添加网站 + 最近打开的 5 个网址）。
// 全部挂在 0.39～0.43 的网站面板底座上：同一个浮层底座（OverlayHost，临时浮层 + 图钉）、同一个会话池（WebSessionPool）、同一份命令表和口令提供者，
// 没造新窗口、新联网层。地址栏里打开的网页是临时的，不会自动变成「已加网站」；顶栏有「加到网站」。

// MARK: - 地址栏输入判定（纯函数，单测直接测）

public enum AddressInput {
    public enum Result: Equatable, Sendable {
        case empty
        case url(URL)
        case search(String)
    }

    /// 输入 → 网址 / 搜索词。
    /// 网址：带 https:// 的（http:// 升级成 https，App 不放开明文）；或没写协议但像域名的（`example.com`、`example.com/a?b=1`、`1.2.3.4:8080`）。
    /// 其余（含空格、没有点、顶级域不是字母、别的协议如 javascript: / file:）一律当搜索词。
    public static func classify(_ text: String) -> Result {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return .empty }
        if t.contains(where: { $0.isWhitespace }) { return .search(t) }
        var rest = t
        if let r = t.range(of: "://") {
            let scheme = t[..<r.lowerBound].lowercased()
            guard scheme == "https" || scheme == "http" else { return .search(t) }
            rest = String(t[r.upperBound...])
        } else if t.contains(":"), !looksLikeHostPort(t) {
            return .search(t)                       // javascript:alert(1)、mailto:x 之类
        }
        guard isHostLike(hostPart(of: rest)), let u = URL(string: "https://" + rest), u.host != nil else { return .search(t) }
        return .url(u)
    }

    private static func hostPart(of s: String) -> String {
        let end = s.firstIndex(where: { "/?#".contains($0) }) ?? s.endIndex
        var h = String(s[..<end])
        if let c = h.lastIndex(of: ":"), h[h.index(after: c)...].allSatisfy(\.isNumber), h.index(after: c) != h.endIndex { h = String(h[..<c]) }
        return h
    }

    private static func looksLikeHostPort(_ s: String) -> Bool {
        let end = s.firstIndex(where: { "/?#".contains($0) }) ?? s.endIndex
        let head = s[..<end]
        guard let c = head.lastIndex(of: ":") else { return false }
        let port = head[head.index(after: c)...]
        return !port.isEmpty && port.allSatisfy(\.isNumber)
    }

    /// 像域名：至少两段，每段只含字母数字和 -，不以 - 开头结尾；顶级域是 2 个以上的字母；或四段 0～255 的 IPv4
    static func isHostLike(_ h: String) -> Bool {
        let labels = h.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard labels.count >= 2, !labels.contains(where: \.isEmpty) else { return false }
        if labels.count == 4, labels.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) && (Int($0) ?? 256) <= 255 }) { return true }
        for l in labels {
            if l.hasPrefix("-") || l.hasSuffix("-") { return false }
            if !l.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) { return false }
        }
        guard let tld = labels.last, tld.count >= 2, tld.allSatisfy(\.isLetter) else { return false }
        return true
    }

    /// 输入 → 要载入的网址（搜索词用默认搜索引擎）；空输入 nil
    public static func destination(_ text: String, engine: SearchEngine) -> URL? {
        switch classify(text) {
        case .empty: return nil
        case .url(let u): return u
        case .search(let q): return engine.url(q)
        }
    }
}

/// 面板里输入的内容该不该出「在小浏览器里打开」：像网址的，或 `w 关键词`
public enum MiniBrowserQuery {
    public enum Parsed: Equatable, Sendable {
        case url(URL)
        case search(String)
    }

    public static func parse(_ query: String) -> Parsed? {
        let t = Norm.halfWidth(query).trimmingCharacters(in: .whitespacesAndNewlines)
        if t.count >= 3, t.first == "w" || t.first == "W", t.dropFirst().first == " " {
            let rest = t.dropFirst(2).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rest.isEmpty else { return nil }
            switch AddressInput.classify(rest) {
            case .url(let u): return .url(u)
            case .search(let q): return .search(q)
            case .empty: return nil
            }
        }
        if case .url(let u) = AddressInput.classify(t) { return .url(u) }
        return nil
    }

    /// `w 关键词` → `关键词`；没有 `w ` 前缀（或光有 w）原样返回
    public static func strippingPrefix(_ query: String) -> String {
        let t = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let n = Norm.halfWidth(t)
        guard n.count >= 3, n.first == "w" || n.first == "W", n.dropFirst().first == " " else { return t }
        let rest = t.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
        return rest.isEmpty ? t : rest
    }

    /// 结果行第二行：网址写域名，搜索写搜什么
    public static func detail(_ p: Parsed) -> String {
        switch p {
        case .url(let u): return (u.host ?? u.absoluteString) + (u.path.count > 1 ? u.path : "")
        case .search(let q): return L("搜索「%@」", q)
        }
    }
}

// MARK: - 最近打开的网址（只存本机）

public struct MiniBrowserRecents {
    public static let key = "web.mini.recents"
    public static let limit = 5
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func load() -> [String] { Array((defaults.stringArray(forKey: Self.key) ?? []).prefix(Self.limit)) }

    /// 记一个网址：只记 https；同一个网址挪到最前；最多 5 个
    public func add(_ url: URL) {
        guard url.scheme?.lowercased() == "https", url.host != nil else { return }
        let s = url.absoluteString
        var list = load().filter { $0 != s }
        list.insert(s, at: 0)
        // view-guard-ok: 最近网址的保存方法，由地址栏回车触发，不在视图 body 里
        defaults.set(Array(list.prefix(Self.limit)), forKey: Self.key)
    }

    public func clear() { defaults.removeObject(forKey: Self.key) }
}

// MARK: - 模型

@MainActor
public final class MiniBrowserModel: ObservableObject {
    public static let shared = MiniBrowserModel()
    /// 小浏览器自己的"网站"：不在名单里，不占 12 个名额，登录存储固定一份
    public static let siteID = "mini"
    public static var site: WebSite { WebSite(id: siteID, name: L("小浏览器"), urlString: "", mobile: true, storeID: UUID(uuidString: "6D1A0000-0000-4000-8000-0000000000A1")!, blockTrackers: true, hintDismissed: true) }

    @Published public var address = ""
    /// 当前显示的网页会话；nil = 空白页
    @Published public private(set) var session: WebSession?
    @Published public private(set) var recents: [String] = []
    @Published public var keepsOpen = false
    /// 每 +1 让地址栏重新取得焦点（⌘L、打开空白页）
    @Published public private(set) var focusToken = 0
    public var isEditing = false

    private let recentsStore: MiniBrowserRecents
    private let defaults: UserDefaults
    private var bag = Set<AnyCancellable>()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.recentsStore = MiniBrowserRecents(defaults: defaults)
        self.recents = recentsStore.load()
    }

    public var isBlank: Bool { session == nil }
    public var canGoBack: Bool { session?.canGoBack ?? false }
    public var isLoading: Bool { session?.isLoading ?? false }
    public var progress: Double { session?.progress ?? 0 }
    public var failed: Bool { session?.failed ?? false }
    public var pageTitle: String { session?.title ?? "" }
    public var currentURL: URL? { (session?.currentURL ?? URL(string: session?.urlString ?? "")).flatMap { $0.scheme?.lowercased() == "https" ? $0 : nil } }
    public var activeSessionID: String? { session?.site.id }

    public func focusAddress() { focusToken += 1 }

    private func attach(_ s: WebSession?) {
        bag.removeAll()
        session = s
        guard let s else { address = ""; return }
        s.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        s.$urlString.removeDuplicates().sink { [weak self] u in
            guard let self, !self.isEditing else { return }
            self.address = Self.display(u)
        }.store(in: &bag)
        address = Self.display(s.urlString)
    }

    /// 地址栏里显示的写法：去掉 https:// 和末尾的斜杠
    public static func display(_ urlString: String) -> String {
        var s = urlString
        if s.hasPrefix("https://") { s.removeFirst(8) }
        if s.hasSuffix("/") { s.removeLast() }
        return s
    }

    /// 回到空白页（新标签页）
    public func goBlank() {
        attach(nil)
        recents = recentsStore.load()
        focusAddress()
    }

    /// 地址栏回车 / 面板「在小浏览器里打开」
    public func submit(_ text: String, using pool: WebSessionPool, engine: SearchEngine = .current()) {
        guard let url = AddressInput.destination(text, engine: engine) else { return }
        if case .url = AddressInput.classify(text) { recentsStore.add(url); recents = recentsStore.load() }
        open(url, using: pool)
    }

    public func open(_ url: URL, using pool: WebSessionPool) {
        let s = pool.open(Self.site)
        attach(s)
        s.load(url)
    }

    /// 空白页上点了一个已加的网站：在同一个小窗里打开（用它自己的登录存储）
    public func openSite(_ site: WebSite, using pool: WebSessionPool) {
        let s = pool.open(site)
        attach(s)
        if s.currentURL == nil { s.load(site.url ?? URL(string: "about:blank")!) }
    }

    public func clearRecents() { recentsStore.clear(); recents = [] }

    public func displays(_ siteID: String) -> Bool { session?.site.id == siteID }
}

// MARK: - 界面

struct MiniBrowserFrame<Web: View>: View {
    @Binding var address: String
    var focus: Binding<Bool> = .constant(false)
    var canGoBack = false
    var blank = true
    var loading = false
    var progress: Double = 0
    var failed = false
    var keepOpen = false
    var canAddSite = false
    let submit: () -> Void
    let back: () -> Void
    let reload: () -> Void
    let openInBrowser: () -> Void
    let addSite: () -> Void
    var toggleKeepOpen: (() -> Void)?
    let close: () -> Void
    @ViewBuilder var web: () -> Web
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Rectangle().fill(ZapthenStyle.hairline).frame(height: 0.5)
            ZStack(alignment: .top) {
                web()
                if failed && !blank { WebFailedView(retry: reload, openInBrowser: openInBrowser) }
                if loading && !failed && !blank {
                    GeometryReader { g in
                        Rectangle().fill(ZapthenStyle.accent).frame(width: g.size.width * max(0.04, progress), height: 2)
                    }
                    .frame(height: 2)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 240, maxWidth: .infinity, minHeight: 160, maxHeight: .infinity)
    }

    private var topBar: some View {
        HStack(spacing: ZSpace.s1) {
            barButton("chevron.left", help: L("后退"), enabled: canGoBack || !blank, action: back)
            AddressField(text: $address, focus: focus, submit: submit)
            if canAddSite { barButton("plus.circle", help: L("加到网站"), action: addSite) }
            if let toggleKeepOpen {
                barButton(keepOpen ? "pin.fill" : "pin", help: keepOpen ? L("已设为不收起，点一下恢复点外面收起") : L("别收起：这次打开期间，点外面也不收起"), tint: keepOpen ? ZapthenStyle.text1 : nil, action: toggleKeepOpen)
            }
            barButton("arrow.clockwise", help: L("刷新"), enabled: !blank, action: reload)
            barButton("safari", help: L("用默认浏览器打开"), enabled: !blank, action: openInBrowser)
            barButton("xmark", help: L("收起"), action: close)
        }
        .padding(.horizontal, ZSpace.s2)
        .frame(height: 36)
    }

    private func barButton(_ symbol: String, help: String, enabled: Bool = true, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: ZSize.meta, weight: .medium))
                .foregroundStyle(enabled ? (tint ?? ZapthenStyle.text2) : ZapthenStyle.text3.opacity(0.6))
                .frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!enabled).help(help).accessibilityLabel(help)
    }
}

/// 地址栏：圆角浅底输入框，回车提交，焦点由外面控制（⌘L）
struct AddressField: View {
    @Binding var text: String
    var focus: Binding<Bool>
    let submit: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: ZSpace.s1) {
            Image(systemName: "magnifyingglass").font(.system(size: ZSize.label, weight: .medium)).foregroundStyle(ZapthenStyle.text3)
            TextField("", text: $text, prompt: Text(L("输入网址或搜索")).foregroundStyle(ZapthenStyle.text3))
                .textFieldStyle(.plain).font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text1)
                .focused($focused).onSubmit(submit)
                .autocorrectionDisabled()
        }
        .padding(.horizontal, ZSpace.s2).frame(height: 26)
        .background(RoundedRectangle(cornerRadius: ZRadius.control, style: .continuous).fill(ZapthenStyle.chipFill))
        .onChange(of: focused) { _, v in focus.wrappedValue = v }
        .onChange(of: focus.wrappedValue) { _, v in if v != focused { focused = v } }
    }
}

/// 空白页 = 新标签页：已加网站的图标格 + 「添加网站」+ 最近打开的网址
struct MiniNewTabView: View {
    let sites: [WebSite]
    let recents: [String]
    let canAdd: Bool
    let openSite: (WebSite) -> Void
    let openRecent: (String) -> Void
    let addSite: () -> Void
    let clearRecents: () -> Void
    @Environment(\.webSiteManager) private var env
    @ObservedObject private var lang = LanguageStore.shared
    private let columns = [GridItem(.adaptive(minimum: 72, maximum: 96), spacing: ZSpace.s2)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ZSpace.s5) {
                LazyVGrid(columns: columns, alignment: .leading, spacing: ZSpace.s2) {
                    ForEach(sites) { site in
                        cell(name: site.name, action: { openSite(site) }) { WebSiteIcon(siteID: site.id, size: 48) }
                    }
                    if canAdd {
                        cell(name: L("添加网站"), action: addSite) { addTile }
                    }
                }
                if !recents.isEmpty {
                    VStack(alignment: .leading, spacing: ZSpace.s1) {
                        HStack {
                            Text(L("最近打开")).font(.system(size: ZSize.label, weight: .semibold)).foregroundStyle(ZapthenStyle.text3)
                            Spacer()
                            Button(L("清除"), action: clearRecents).buttonStyle(.plain).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3)
                        }
                        ForEach(recents, id: \.self) { u in recentRow(u) }
                    }
                }
            }
            .padding(ZSpace.s4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var addTile: some View {
        let s: CGFloat = 48 * 0.82
        return Image(systemName: "plus").font(.system(size: s * 0.4, weight: .medium)).foregroundStyle(ZapthenStyle.text2)
            .frame(width: s, height: s)
            .background(RoundedRectangle(cornerRadius: s * 0.2266, style: .continuous).strokeBorder(ZapthenStyle.text3.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
            .frame(width: 48, height: 48)
    }

    private func cell<Icon: View>(name: String, action: @escaping () -> Void, @ViewBuilder icon: () -> Icon) -> some View {
        Button(action: action) {
            VStack(spacing: ZSpace.s1) {
                icon()
                Text(name).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2).lineLimit(1).truncationMode(.tail).frame(maxWidth: 80)
            }
            .frame(maxWidth: .infinity).padding(.vertical, ZSpace.s1).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(name)
    }

    private func recentRow(_ u: String) -> some View {
        let url = URL(string: u)
        let host = url?.host ?? u
        return Button { openRecent(u) } label: {
            HStack(spacing: ZSpace.s3) {
                SiteIcon(host: host, name: host, size: 24)
                Text(MiniBrowserModel.display(u)).font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text1).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 2).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 真小窗里放的内容
struct MiniBrowserWindowView: View {
    @ObservedObject var model: MiniBrowserModel
    @ObservedObject var manager: WebSiteManager
    let pool: WebSessionPool
    let close: () -> Void
    let openInBrowser: () -> Void
    let addSiteSettings: () -> Void
    let addCurrent: () -> Void
    var toggleKeepOpen: (() -> Void)?
    @State private var focus = false

    var body: some View {
        MiniBrowserFrame(address: $model.address, focus: Binding(get: { focus }, set: { focus = $0; model.isEditing = $0 }),
                         canGoBack: model.canGoBack, blank: model.isBlank, loading: model.isLoading, progress: model.progress, failed: model.failed,
                         keepOpen: model.keepsOpen, canAddSite: canAddCurrent,
                         submit: { model.submit(model.address, using: pool) },
                         back: { if let s = model.session, s.canGoBack { s.goBack() } else { model.goBlank() } },
                         reload: { model.session?.reload() }, openInBrowser: openInBrowser, addSite: addCurrent,
                         toggleKeepOpen: toggleKeepOpen, close: close) {
            if let s = model.session {
                WebViewHost(session: s).id(s.site.id)
            } else {
                MiniNewTabView(sites: manager.sites, recents: model.recents, canAdd: manager.sites.count < WebSiteManager.maxSites,
                               openSite: { model.openSite($0, using: pool) }, openRecent: { model.submit($0, using: pool) },
                               addSite: addSiteSettings, clearRecents: { model.clearRecents() })
                    .environment(\.webSiteManager, manager)
            }
        }
        .onAppear { focus = model.isBlank }
        .onChange(of: model.focusToken) { _, _ in focus = false; DispatchQueue.main.async { focus = true } }
    }

    /// 临时网页（不是已加的网站，也不是名单里已有的域名）才出「加到网站」
    private var canAddCurrent: Bool {
        guard model.activeSessionID == MiniBrowserModel.siteID, let u = model.currentURL, let h = u.host else { return false }
        return !manager.sites.contains { WebNavigationPolicy.sameSite($0.host, h) }
    }
}

// MARK: - 模块接线（网站面板模块的一部分）

extension WebPanelModule {
    nonisolated public static let miniCommandID = "web.mini"
    nonisolated public static let miniOpenCommandID = "web.mini.open"
    public static let miniProviderID = "web.mini.query"
    public static let miniTileSeededKey = "web.miniTileSeeded"
    /// 卡 53：丢了之后补回过一次
    public static let miniTileRepairedKey = "web.miniTileRepaired"
    public static let miniOverlayID = "web." + MiniBrowserModel.siteID
    public static let miniPanelKeywords = ["小浏览器", "浏览器", "browser", "mini browser", "minibrowser"]

    /// 插件此刻是否加载（面板里 ⌘↩ 直达小浏览器要先看这个）
    public nonisolated(unsafe) static var miniAvailable = false

    /// 打开小浏览器。query 为 nil = 空白页；否则按地址栏的规则载入（网址直开，其余搜索）。快捷键在小窗已开着时是收起
    public static func openMini(query: String? = nil, via: CommandVia, manager: WebSiteManager = .shared, overlay: OverlayHost = .shared, model: MiniBrowserModel = .shared) {
        if via == .hotkey, query == nil, overlay.isShown(miniOverlayID) { hideMini(manager: manager, overlay: overlay, model: model); return }
        if let query, let parsed = MiniBrowserQuery.parse(query) {
            switch parsed {
            case .url(let u): model.submit(u.absoluteString, using: manager.pool)
            case .search(let q): model.submit(q, using: manager.pool)
            }
        } else if let query, !query.isEmpty {
            model.submit(query, using: manager.pool)
        } else {
            model.goBlank()
        }
        if !overlay.isShown(miniOverlayID) { model.keepsOpen = false }
        var spec = OverlaySpec(id: miniOverlayID, kind: .interactive, dismissal: model.keepsOpen ? .persistent : .transient) {
            MiniBrowserWindowView(model: model, manager: manager, pool: manager.pool,
                                  close: { hideMini(manager: manager, overlay: overlay, model: model, reason: .close) },
                                  openInBrowser: { if let u = model.currentURL { openExternal(u) } },
                                  addSiteSettings: { ToolSettingsRoute.open(.web, via: .window, anchor: "add") },
                                  addCurrent: { addCurrentToSites(manager: manager, model: model) },
                                  toggleKeepOpen: {
                                      model.keepsOpen.toggle()
                                      overlay.setDismissal(miniOverlayID, model.keepsOpen ? .persistent : .transient)
                                  })
        }
        spec.defaultSize = WebWindowSize.defaultSize(mobile: true)
        spec.minSize = WebWindowSize.minSize
        spec.maxSize = WebWindowSize.maxSize
        spec.onDismiss = { markMiniHidden(manager: manager, model: model) }
        spec.onKeyEquivalent = { event in
            let f = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard event.type == .keyDown, f == [.command], event.charactersIgnoringModifiers?.lowercased() == "l" else { return false }
            model.focusAddress()
            return true
        }
        overlay.show(spec)
        Telemetry.shared.track(.webPanelOpen(via: openVia(via)))
        TickScheduler.shared.poke()
    }

    static func hideMini(manager: WebSiteManager, overlay: OverlayHost, model: MiniBrowserModel, reason: OverlayDismissReason? = nil) {
        overlay.hide(miniOverlayID, reason: reason)
        markMiniHidden(manager: manager, model: model)
    }

    static func markMiniHidden(manager: WebSiteManager, model: MiniBrowserModel) {
        if let id = model.activeSessionID { manager.pool.markHidden(id) }
        manager.pool.markHidden(MiniBrowserModel.siteID)
        model.keepsOpen = false
        TickScheduler.shared.poke()
    }

    /// 顶栏「加到网站」：把当前临时网页存成已加的网站
    static func addCurrentToSites(manager: WebSiteManager, model: MiniBrowserModel) {
        guard let u = model.currentURL else { return }
        let title = model.pageTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = String((title.isEmpty ? (u.host ?? "") : title).prefix(40))
        switch manager.add(name: name, urlText: u.absoluteString, mobile: true, from: .custom) {
        case .success(let s): showMessage(L("已加到网站：%@", s.name))
        case .failure(.full): showMessage(L("最多添加 %lld 个网站", WebSiteManager.maxSites))
        case .failure: showMessage(L("加不进去，换个名字或网址再试"))
        }
    }

    // MARK: 面板口令：网址 / `w 关键词` → 「在小浏览器里打开」

    static func registerMiniProvider(manager: WebSiteManager, providers: PanelProviderRegistry) {
        providers.register(PanelProvider(id: miniProviderID, plugin: .web, match: .custom { q in MiniBrowserQuery.parse(q) == nil ? nil : q }) { _, query in
            guard let p = MiniBrowserQuery.parse(query) else { return nil }
            return .rows([ProviderRow(title: L("在小浏览器里打开"), detail: MiniBrowserQuery.detail(p), symbol: "globe", score: 985, commandID: miniOpenCommandID, payload: query)])
        })
    }

    // MARK: 常驻快捷方式里的「小浏览器」格

    /// 第一次加载时在常驻快捷方式末尾放一个「小浏览器」格；只放一次（用户移走后不再放回）。
    /// 已经有 0.43 放的「网站」格的，原地改名「小浏览器」并指向空白页，不出现两格。返回这次有没有动过名单
    @discardableResult
    public static func seedMiniTile(pinned: PinnedEntryStore = PinnedEntryStore(), defaults: UserDefaults = .standard) -> Bool {
        guard !defaults.bool(forKey: miniTileSeededKey) else {
            // 卡 53：放过但丢了、用户没亲手移走 → 补回一次
            return pinned.restoreLostSeed(PinnedEntry(kind: .feature, name: L("小浏览器"), value: miniCommandID),
                                          seededKey: miniTileSeededKey, repairedKey: miniTileRepairedKey)
        }
        // view-guard-ok: 插件加载时调用的一次性种子，不在视图 body 里
        defaults.set(true, forKey: miniTileSeededKey)
        let hadOldSeed = defaults.bool(forKey: tileSeededKey)
        // view-guard-ok: 同上
        defaults.set(true, forKey: tileSeededKey)
        var all = pinned.loadAll()
        if all.contains(where: { $0.kind == .feature && $0.value == miniCommandID }) { return false }
        if let i = all.firstIndex(where: { $0.kind == .feature && $0.value == openCommandID }) {
            all[i].name = L("小浏览器"); all[i].value = miniCommandID
            pinned.saveAll(all)
            return true
        }
        if hadOldSeed { return false }                      // 老用户已经把「网站」格移走了：不放回
        return pinned.add(PinnedEntry(kind: .feature, name: L("小浏览器"), value: miniCommandID))
    }
}
