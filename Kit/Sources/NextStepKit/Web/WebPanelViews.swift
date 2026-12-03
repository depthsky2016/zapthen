import SwiftUI
import AppKit
import WebKit

// 0.39.0（卡 39）：网站面板的界面——小窗（顶栏 + 网页）、打不开的友好页、站点图标，和设置里的网站列表。

// MARK: - 网站管理器（环境值：真 App 用全局的那个，离屏出图 / 单测换成自己的，不碰真实数据）

private struct WebManagerKey: EnvironmentKey {
    nonisolated(unsafe) static var defaultValue: WebSiteManager = MainActor.assumeIsolated { WebSiteManager.shared }
}

extension EnvironmentValues {
    var webSiteManager: WebSiteManager {
        get { self[WebManagerKey.self] }
        set { self[WebManagerKey.self] = newValue }
    }
}

// MARK: - 站点图标

/// 站点图标：添加网站时请求回来存在本机的那一张；没有就按域名向站点取（走 `SiteIconStore`）；再取不到画首字图标
struct WebSiteIcon: View {
    let siteID: String
    var size: CGFloat = 28
    @Environment(\.webSiteManager) private var env
    var body: some View { WebSiteIconBody(manager: env, siteID: siteID, size: size) }
}

private struct WebSiteIconBody: View {
    @ObservedObject var manager: WebSiteManager
    let siteID: String
    let size: CGFloat
    @State private var image: NSImage?

    var body: some View {
        let site = manager.site(id: siteID)
        Group {
            if let image {
                SiteImageTile(image: image, size: size)
            } else if let host = site.flatMap({ SiteIconStore.host(of: $0.urlString) }) {
                SiteIcon(host: host, name: site?.name ?? "", size: size)
            } else {
                MonogramIcon(name: site?.name ?? "", size: size)
            }
        }
        .onAppear { image = manager.icon(for: siteID) }
        .onReceive(NotificationCenter.default.publisher(for: .zapthenWebIconDidChange)) { _ in image = manager.icon(for: siteID) }
    }
}

// MARK: - 网页视图的宿主

final class WebHostView: NSView {
    weak var web: WKWebView?
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // 小窗一出现，键盘（含输入法）就进网页；小窗是不抢前台的面板，不需要激活 App
        DispatchQueue.main.async { [weak self] in
            guard let self, let w = self.window, let web = self.web else { return }
            w.makeFirstResponder(web)
        }
    }
}

struct WebViewHost: NSViewRepresentable {
    @ObservedObject var session: WebSession

    func makeNSView(context: Context) -> WebHostView {
        let host = WebHostView()
        attach(session.ensureWebView(), to: host)
        return host
    }

    func updateNSView(_ host: WebHostView, context: Context) {
        let w = session.ensureWebView()
        if host.web !== w { host.subviews.forEach { $0.removeFromSuperview() }; attach(w, to: host) }
    }

    static func dismantleNSView(_ host: WebHostView, coordinator: ()) { host.subviews.forEach { $0.removeFromSuperview() } }

    private func attach(_ w: WKWebView, to host: WebHostView) {
        w.removeFromSuperview()
        w.frame = host.bounds
        w.autoresizingMask = [.width, .height]
        host.addSubview(w)
        host.web = w
    }
}

// MARK: - 打不开的友好页

struct WebFailedView: View {
    let retry: () -> Void
    let openInBrowser: () -> Void
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        VStack(spacing: ZSpace.s3) {
            RowIcon(id: "obj.web", size: 48)
            Text(L("打不开，可能需要代理")).font(.system(size: ZSize.row, weight: .semibold)).foregroundStyle(ZapthenStyle.text1)
            Text(L("这个网站在你现在的网络下没有加载出来。可以重试，或者用默认浏览器打开。"))
                .font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: ZSpace.s2) {
                Button(L("重试"), action: retry)
                Button(L("用默认浏览器打开"), action: openInBrowser)
            }
            .padding(.top, ZSpace.s1)
        }
        .padding(ZSpace.s6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - 小窗

/// 小窗的外观：顶栏（网站名、后退、刷新、用默认浏览器打开、收起）+ 登录提示 + 网页区。网页区是参数，真窗口放网页视图，离屏出图放一张本地示例页的截图
/// 切换器里的一项
struct WebSwitcherItem: Identifiable, Equatable {
    let id: String
    let name: String
}

struct WebPanelFrame<Web: View>: View {
    let name: String
    /// 0.43.0：顶栏的网站名是切换器——列出全部网站（⌘1～⌘9 直接切）和「添加网站…」
    var sites: [WebSwitcherItem] = []
    var currentID: String?
    var switcherOpen: Binding<Bool> = .constant(false)
    var switchTo: (String) -> Void = { _ in }
    var addSite: (() -> Void)?
    /// 「别收起」图钉：本次打开期间改成常驻
    var keepOpen = false
    var toggleKeepOpen: (() -> Void)?
    /// 齿轮：打开网站面板的设置详情页
    var openSettings: (() -> Void)?
    var canGoBack = false
    var loading = false
    var progress: Double = 0
    var showHint = false
    var failed = false
    let back: () -> Void
    let reload: () -> Void
    let openInBrowser: () -> Void
    let close: () -> Void
    let dismissHint: () -> Void
    @ViewBuilder var web: () -> Web
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Rectangle().fill(ZapthenStyle.hairline).frame(height: 0.5)
            if showHint { hintBar }
            ZStack(alignment: .top) {
                web()
                if failed { WebFailedView(retry: reload, openInBrowser: openInBrowser) }
                if loading && !failed {
                    GeometryReader { g in
                        Rectangle().fill(ZapthenStyle.accent).frame(width: g.size.width * max(0.04, progress), height: 2)
                    }
                    .frame(height: 2)
                }
                if switcherOpen.wrappedValue { switcherList }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 240, maxWidth: .infinity, minHeight: 160, maxHeight: .infinity)
    }

    private var topBar: some View {
        HStack(spacing: ZSpace.s1) {
            barButton("chevron.left", help: L("后退"), enabled: canGoBack, action: back)
            Button { withAnimation(.easeOut(duration: 0.12)) { switcherOpen.wrappedValue.toggle() } } label: {
                HStack(spacing: ZSpace.s1) {
                    Text(name).font(.system(size: ZSize.row, weight: .semibold)).foregroundStyle(ZapthenStyle.text1).lineLimit(1).truncationMode(.tail)
                    Image(systemName: "chevron.down").font(.system(size: ZSize.label, weight: .semibold)).foregroundStyle(ZapthenStyle.text3)
                }
                .padding(.horizontal, ZSpace.s1).frame(height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(L("切换网站")).accessibilityLabel(L("切换网站"))
            Spacer(minLength: ZSpace.s2)
            if let openSettings { barButton("gearshape", help: L("这个小工具的设置"), action: openSettings) }
            if let toggleKeepOpen {
                barButton(keepOpen ? "pin.fill" : "pin", help: keepOpen ? L("已设为不收起，点一下恢复点外面收起") : L("别收起：这次打开期间，点外面也不收起"), tint: keepOpen ? ZapthenStyle.text1 : nil, action: toggleKeepOpen)
            }
            barButton("arrow.clockwise", help: L("刷新"), action: reload)
            barButton("safari", help: L("用默认浏览器打开"), action: openInBrowser)
            barButton("xmark", help: L("收起"), action: close)
        }
        .padding(.horizontal, ZSpace.s2)
        .frame(height: 36)
    }

    /// 切换器展开的列表：盖在网页上面，点列表外面收回去
    private var switcherList: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.001).contentShape(Rectangle()).onTapGesture { switcherOpen.wrappedValue = false }
            VStack(spacing: 0) {
                ForEach(Array(sites.enumerated()), id: \.element.id) { i, site in
                    Button { switcherOpen.wrappedValue = false; if site.id != currentID { switchTo(site.id) } } label: {
                        HStack(spacing: ZSpace.s3) {
                            WebSiteIcon(siteID: site.id, size: 22)
                            Text(site.name).font(.system(size: ZSize.row)).foregroundStyle(ZapthenStyle.text1).lineLimit(1)
                            Spacer(minLength: ZSpace.s2)
                            if site.id == currentID { Image(systemName: "checkmark").font(.system(size: ZSize.meta, weight: .semibold)).foregroundStyle(ZapthenStyle.text2) }
                            else if i < 9 { Keycap(text: "⌘\(i + 1)") }
                        }
                        .padding(.horizontal, ZSpace.s3).frame(height: ZRow.panel - 8).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if let addSite {
                    Rectangle().fill(ZapthenStyle.hairline).frame(height: 0.5)
                    Button { switcherOpen.wrappedValue = false; addSite() } label: {
                        HStack(spacing: ZSpace.s3) {
                            Image(systemName: "plus").font(.system(size: ZSize.meta, weight: .medium)).foregroundStyle(ZapthenStyle.text2).frame(width: 22)
                            Text(L("添加网站")).font(.system(size: ZSize.row)).foregroundStyle(ZapthenStyle.text1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, ZSpace.s3).frame(height: ZRow.panel - 8).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, ZSpace.s1)
            .frame(width: 230)
            .panelSurface()
            .padding(.leading, ZSpace.s2).padding(.top, 2)
        }
    }

    private func barButton(_ symbol: String, help: String, enabled: Bool = true, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: ZSize.meta, weight: .medium))
                .foregroundStyle(enabled ? (tint ?? ZapthenStyle.text2) : ZapthenStyle.text3.opacity(0.6))
                .frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!enabled).help(help).accessibilityLabel(help)
    }

    private var hintBar: some View {
        HStack(spacing: ZSpace.s2) {
            Image(systemName: "info.circle").font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3)
            Text(L("只能用其他账号一键登录的网站，这里不一定登得上。")).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text2).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: ZSpace.s1)
            Button(L("知道了"), action: dismissHint).buttonStyle(.plain).font(.system(size: ZSize.label, weight: .medium)).foregroundStyle(ZapthenStyle.accent)
        }
        .padding(.horizontal, ZSpace.s3).padding(.vertical, ZSpace.s2)
        .background(ZapthenStyle.hoverFill)
    }
}

/// 真小窗里放的内容
struct WebPanelWindowView: View {
    @ObservedObject var session: WebSession
    @ObservedObject var manager: WebSiteManager
    let siteID: String
    let close: () -> Void
    let openInBrowser: () -> Void
    var switchTo: (String) -> Void = { _ in }
    var addSite: (() -> Void)?
    var toggleKeepOpen: (() -> Void)?
    var openSettings: (() -> Void)?
    @State private var switcherOpen = false

    var body: some View {
        let site = manager.site(id: siteID)
        WebPanelFrame(name: site?.name ?? session.title,
                      sites: manager.sites.map { WebSwitcherItem(id: $0.id, name: $0.name) }, currentID: siteID, switcherOpen: $switcherOpen,
                      switchTo: switchTo, addSite: addSite, keepOpen: session.keepsOpen, toggleKeepOpen: toggleKeepOpen, openSettings: openSettings,
                      canGoBack: session.canGoBack, loading: session.isLoading, progress: session.progress,
                      showHint: !(site?.hintDismissed ?? true), failed: session.failed,
                      back: { session.goBack() }, reload: { session.reload() }, openInBrowser: openInBrowser, close: close,
                      dismissHint: { manager.dismissHint(id: siteID) }) {
            WebViewHost(session: session)
        }
    }
}

// MARK: - 设置：网站列表

struct WebPanelSettingsRows: View {
    @Environment(\.webSiteManager) private var env
    var body: some View { WebPanelSettingsList(manager: env) }
}

struct WebPanelSettingsList: View {
    @ObservedObject var manager: WebSiteManager
    @ObservedObject private var lang = LanguageStore.shared
    @State private var expanded: String?
    @State private var adding: Bool
    @State private var confirm: Confirm?

    init(manager: WebSiteManager, expanded: String? = nil, adding: Bool = false, confirm: Confirm? = nil) {
        self.manager = manager
        _expanded = State(initialValue: expanded); _adding = State(initialValue: adding); _confirm = State(initialValue: confirm)
    }

    struct Confirm: Equatable { var siteID: String; var kind: Kind; enum Kind { case clear, remove } }

    var body: some View {
        VStack(spacing: 0) {
            miniRow
            ForEach(manager.sites) { site in
                siteRow(site)
                if expanded == site.id { WebSiteDetail(manager: manager, site: site, confirm: $confirm) }
                Rectangle().fill(ZapthenStyle.hairline).frame(height: 0.5).padding(.leading, ZSpace.s8)
            }
            addRow.settingsFocus(ToolLifecycle.anchorKey(.web, "add"))
            if adding { WebAddSiteView(manager: manager, done: { adding = false }) }
        }
        // 0.43.0：从总入口「没有网站」或切换器的「添加网站…」过来：直接把添加表单展开
        .onReceive(SettingsNavigator.shared.$focusRow.compactMap { $0 }) { key in
            if key == ToolLifecycle.anchorKey(.web, "add"), manager.sites.count < WebSiteManager.maxSites { withAnimation(.easeOut(duration: 0.15)) { adding = true } }
        }
    }

    private func siteRow(_ site: WebSite) -> some View {
        HStack(spacing: ZSpace.s3) {
            WebSiteIcon(siteID: site.id, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(site.name).font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text1).lineLimit(1)
                Text(site.mobile ? L("手机版") : L("电脑版")).font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text2)
            }
            Spacer(minLength: ZSpace.s2)
            Button(L("打开")) { WebPanelModule.open(site.id, via: .entry, manager: manager) }
            Button {
                withAnimation(.easeOut(duration: 0.15)) { expanded = expanded == site.id ? nil : site.id }
            } label: {
                Image(systemName: expanded == site.id ? "chevron.up" : "chevron.down").font(.system(size: ZSize.meta)).foregroundStyle(ZapthenStyle.text3).frame(width: 20, height: 20)
            }
            .buttonStyle(.plain).help(L("这个网站的设置"))
        }
        .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s2)
        .frame(minHeight: ZRow.settingsWithDetail)
        .padding(.leading, ZSpace.s4)
        .contentShape(Rectangle())
    }

    /// 0.47.0：顶上一行「小浏览器」——不用先添加网站，直接打网址或搜索
    private var miniRow: some View {
        SettingsRow(L("小浏览器"), detail: L("不用先添加网站：打网址直接开，打别的词就搜。"), help: L("面板里输入网址，或「w 关键词」，也能在小浏览器里打开。")) {
            Button(L("打开空白页")) { WebPanelModule.openMini(via: .entry, manager: manager) }
        }
        .padding(.leading, ZSpace.s4)
    }

    private var addRow: some View {
        SettingsRow(L("添加网站"), detail: manager.sites.count >= WebSiteManager.maxSites ? L("最多添加 %lld 个网站", WebSiteManager.maxSites) : nil,
                    help: L("网站由你添加，只在你打开时加载。登录信息每个网站一份，只存这台 Mac，不上传。")) {
            Button(adding ? L("收起") : L("添加")) { withAnimation(.easeOut(duration: 0.15)) { adding.toggle() } }
                .disabled(manager.sites.count >= WebSiteManager.maxSites)
        }
        .padding(.leading, ZSpace.s4)
    }
}

/// 一个网站展开后的设置：改名、手机 / 电脑版、拦截跟踪、快捷键、清除登录数据、删除
struct WebSiteDetail: View {
    @ObservedObject var manager: WebSiteManager
    let site: WebSite
    @Binding var confirm: WebPanelSettingsList.Confirm?
    @State private var name = ""
    @ObservedObject private var lang = LanguageStore.shared

    var body: some View {
        VStack(spacing: 0) {
            SettingsRow(L("名字")) {
                TextField("", text: $name, prompt: Text(L("名字"))).textFieldStyle(.roundedBorder).frame(width: 160)
                    .onSubmit { _ = manager.rename(id: site.id, to: name) }
                Button(L("保存")) { _ = manager.rename(id: site.id, to: name) }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name == site.name)
            }
            SettingsRow(L("版本")) {
                Picker("", selection: Binding(get: { site.mobile }, set: { _ = manager.setMobile(id: site.id, $0) })) {
                    Text(L("手机版")).tag(true)
                    Text(L("电脑版")).tag(false)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 160)
            }
            SettingsRow(L("拦截广告和跟踪"), help: L("只拦第三方的广告和统计请求，不碰网站自己的内容。")) {
                Toggle("", isOn: Binding(get: { site.blockTrackers }, set: { _ = manager.setBlockTrackers(id: site.id, $0) }))
                    .labelsHidden().toggleStyle(.switch).tint(ZapthenStyle.switchOn)
            }
            ShortcutRecorderRow(id: site.commandID, title: L("这个网站的快捷键"), detail: L("按一下打开小窗，再按一下收起。"))
            actionRow
        }
        .padding(.leading, ZSpace.s8)
        .onAppear { name = site.name }
    }

    @ViewBuilder private var actionRow: some View {
        if let c = confirm, c.siteID == site.id {
            SettingsRow(c.kind == .clear ? L("清除后这个网站需要重新登录，网站本身保留。") : L("删除后，这个网站和它的登录数据都会清掉。")) {
                Button(c.kind == .clear ? L("确定清除") : L("确定删除"), role: .destructive) {
                    confirm = nil
                    Task { c.kind == .clear ? await manager.clearLoginData(id: site.id) : await manager.remove(id: site.id) }
                }
                Button(L("取消")) { confirm = nil }
            }
        } else {
            SettingsRow(L("登录数据"), help: L("登录信息每个网站一份，只存这台 Mac，不上传。")) {
                Button(L("清除登录数据")) { confirm = .init(siteID: site.id, kind: .clear) }
                Button(L("删除网站"), role: .destructive) { confirm = .init(siteID: site.id, kind: .remove) }
            }
        }
    }
}

// MARK: - 添加网站：模板列表 + 自己填

struct WebAddSiteView: View {
    @ObservedObject var manager: WebSiteManager
    var initialProblem: String? = nil
    let done: () -> Void
    @ObservedObject private var lang = LanguageStore.shared
    @State private var name = ""
    @State private var url = ""
    @State private var mobile = true
    @State private var problem: String?
    private let templates = WebTemplates.all

    var body: some View {
        VStack(alignment: .leading, spacing: ZSpace.s3) {
            Text(L("从模板选")).font(.system(size: ZSize.label, weight: .semibold)).foregroundStyle(ZapthenStyle.text3)
            VStack(spacing: 0) {
                ForEach(templates) { t in
                    HStack(spacing: ZSpace.s3) {
                        RowIcon(id: "", size: 24, host: SiteIconStore.host(of: t.url), name: t.displayName)
                        Text(t.displayName).font(.system(size: ZSize.body)).foregroundStyle(ZapthenStyle.text1)
                        if t.needsProxy { Text(L("可能需要代理")).font(.system(size: ZSize.label)).foregroundStyle(ZapthenStyle.text3) }
                        Spacer(minLength: ZSpace.s2)
                        Button(L("添加")) { addTemplate(t) }
                    }
                    .padding(.vertical, ZSpace.s1 + 1)
                    if t.id != templates.last?.id { Rectangle().fill(ZapthenStyle.hairline).frame(height: 0.5) }
                }
            }
            Text(L("自己填")).font(.system(size: ZSize.label, weight: .semibold)).foregroundStyle(ZapthenStyle.text3).padding(.top, ZSpace.s1)
            HStack(spacing: ZSpace.s2) {
                TextField("", text: $name, prompt: Text(L("名字"))).textFieldStyle(.roundedBorder).frame(width: 110)
                TextField("", text: $url, prompt: Text(verbatim: "https://example.com")).textFieldStyle(.roundedBorder).onSubmit(addCustom)
            }
            HStack(spacing: ZSpace.s2) {
                Picker("", selection: $mobile) {
                    Text(L("手机版")).tag(true)
                    Text(L("电脑版")).tag(false)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 140)
                Spacer(minLength: 0)
                Button(L("添加"), action: addCustom)
            }
            if let problem { Text(problem).font(.system(size: ZSize.label)).foregroundStyle(Color.red.opacity(0.85)) }
        }
        .padding(.horizontal, ZSpace.s4).padding(.vertical, ZSpace.s3)
        .padding(.leading, ZSpace.s8)
        .onAppear { if problem == nil { problem = initialProblem } }
    }

    private func addTemplate(_ t: WebTemplate) {
        report(manager.add(name: t.displayName, urlText: t.url, mobile: t.mobile, from: .template))
    }

    private func addCustom() {
        report(manager.add(name: name, urlText: url, mobile: mobile, from: .custom))
    }

    private func report(_ r: Result<WebSite, WebSiteManager.Problem>) {
        switch r {
        case .success: problem = nil; name = ""; url = ""; done()
        case .failure(.name): problem = L("给它起个名字")
        case .failure(.url): problem = L("网址要以 https:// 开头")
        case .failure(.full): problem = L("最多添加 %lld 个网站", WebSiteManager.maxSites)
        }
    }
}
