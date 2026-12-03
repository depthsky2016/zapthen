import AppKit
import WebKit
import Combine

// 0.39.0（卡 39）：网站列表的增删改，和每次增删背后的清理（登录存储、图标、固定、快捷键、窗口位置）。
// 列表放在底座的列表容器里（`UserListStore`，~/Library/Application Support/Zapthen/web-panel-sites.json，只存本机）；
// 站点图标走底座的数据源（添加网站时请求一次，缓存在本机；取不到就画首字母方块）。

/// 线程安全的网站名单快照：面板口令的匹配闭包不在主线程，从这里读
public final class WebSiteSnapshot: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [WebSite] = []
    public static let shared = WebSiteSnapshot()
    public init() {}
    public var sites: [WebSite] { lock.lock(); defer { lock.unlock() }; return list }
    func set(_ s: [WebSite]) { lock.lock(); list = s; lock.unlock() }
}

@MainActor
public final class WebSiteManager: ObservableObject {
    public static let shared = WebSiteManager(snapshot: WebSiteSnapshot.shared)
    public static let maxSites = 12

    public enum Problem: Error, Equatable, Sendable { case name, url, full }

    @Published public private(set) var sites: [WebSite] = []
    public let snapshot: WebSiteSnapshot
    public let list: UserListStore<WebSite>
    public let iconDirectory: URL
    private let pinned: PinnedEntryStore
    private let shortcuts: ShortcutStore
    private let frames: OverlayFrameStore
    private let overlay: () -> OverlayHost
    private let client: DataSourceClient
    public var pool: WebSessionPool
    /// 名单变了（命令、快捷键、固定要跟着重登记）
    public var onChange: () -> Void = {}
    public var track: (TelemetryEvent) -> Void = { Telemetry.shared.track($0) }

    public init(directory: URL? = nil, pinned: PinnedEntryStore = PinnedEntryStore(), shortcuts: ShortcutStore = ShortcutStore(),
                frames: OverlayFrameStore = OverlayFrameStore(), overlay: @escaping () -> OverlayHost = { .shared },
                client: DataSourceClient = .shared, pool: WebSessionPool? = nil, snapshot: WebSiteSnapshot = WebSiteSnapshot()) {
        self.snapshot = snapshot
        let dir = directory ?? AppIdentity.supportDirectory()
        self.list = UserListStore<WebSite>(name: "web-panel-sites", version: 1, directory: dir)
        self.iconDirectory = dir.appendingPathComponent("web-panel-icons", isDirectory: true)
        self.pinned = pinned; self.shortcuts = shortcuts; self.frames = frames; self.overlay = overlay; self.client = client
        self.pool = pool ?? WebSessionPool(isShown: { id in overlay().isShown("web." + id) })
    }

    // MARK: 读

    /// 从磁盘读一遍（启动时、插件刚加载时）。文件不存在就是空，不建任何文件
    @discardableResult
    public func reload() -> [WebSite] {
        let s = list.load().filter { $0.url != nil }
        sites = s
        snapshot.set(s)
        return s
    }

    public func site(id: String) -> WebSite? { sites.first { $0.id == id } }

    /// 这个网站固定在常驻快捷方式里了吗
    public func isPinned(_ siteID: String) -> Bool { pinned.loadAll().contains { $0.kind == .feature && $0.value == ShortcutID.site(siteID) } }

    // MARK: 增

    /// 添加一个网站。名字空 / 网址不对 / 已满 12 个返回问题；同一个网址可以加多次（各用各的登录存储，比如两个账号）
    @discardableResult
    public func add(name: String, urlText: String, mobile: Bool, from: TelemetryEvent.WebAddFrom) -> Result<WebSite, Problem> {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, n.count <= 40 else { return .failure(.name) }
        guard let u = WebURL.normalize(urlText) else { return .failure(.url) }
        guard list.load().count < Self.maxSites else { return .failure(.full) }
        let site = WebSite(name: n, urlString: u.absoluteString, mobile: mobile)
        list.update { $0.append(site) }
        reload()
        track(.webPanelAdd(from: from))
        fetchIcon(for: site)
        onChange()
        return .success(site)
    }

    // MARK: 改

    private func change(_ id: String, _ edit: (inout WebSite) -> Void) -> WebSite? {
        var result: WebSite?
        list.update { items in
            guard let i = items.firstIndex(where: { $0.id == id }) else { return }
            edit(&items[i]); result = items[i]
        }
        reload()
        if let r = result { pool.sessions[id]?.apply(r) }
        return result
    }

    @discardableResult
    public func rename(id: String, to name: String) -> Bool {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, n.count <= 40, change(id, { $0.name = n }) != nil else { return false }
        onChange()
        return true
    }

    /// 切手机版 / 电脑版：窗口大小回到那一版的默认值；在用的网页立刻按新的版本重新加载
    @discardableResult
    public func setMobile(id: String, _ mobile: Bool) -> Bool {
        guard let cur = site(id: id), cur.mobile != mobile, change(id, { $0.mobile = mobile }) != nil else { return false }
        frames.forget(cur.overlayID)
        onChange()
        return true
    }

    @discardableResult
    public func setBlockTrackers(id: String, _ on: Bool) -> Bool {
        guard let cur = site(id: id), cur.blockTrackers != on else { return false }
        return change(id, { $0.blockTrackers = on }) != nil
    }

    @discardableResult
    public func dismissHint(id: String) -> Bool { change(id) { $0.hintDismissed = true } != nil }

    // MARK: 清除登录数据、删除

    /// 清掉这个网站的登录数据（cookie、本地存储、缓存），保留网站条目；下次打开从首页开始
    public func clearLoginData(id: String) async {
        guard let s = site(id: id) else { return }
        pool.sessions[id]?.release()
        pool.sessions[id]?.forgetSavedState()
        overlay().hide(s.overlayID)
        let store = WKWebsiteDataStore(forIdentifier: s.storeID)
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }

    /// 删除网站：连同登录数据、图标、固定的快捷方式、录过的快捷键、窗口位置一起清掉
    public func remove(id: String) async {
        guard let s = site(id: id) else { return }
        overlay().hide(s.overlayID)
        pool.drop(id)
        list.update { $0.removeAll { $0.id == id } }
        try? FileManager.default.removeItem(at: iconURL(id))
        frames.forget(s.overlayID)
        shortcuts.forget(id: s.commandID)
        let kept = pinned.loadAll().filter { !($0.kind == .feature && $0.value == s.commandID) }
        if kept.count != pinned.loadAll().count { pinned.saveAll(kept) }
        reload()
        onChange()
        await Self.eraseStore(s.storeID)
    }

    /// 整个存储删掉：先造出这个存储（保证网页组件已就绪，没打开过的网站也一样）并把里面的东西清空，再按标识删掉存储本身；
    /// 系统说它还在用时删不掉存储，但里面的东西已经清空了
    static func eraseStore(_ id: UUID) async {
        let store = WKWebsiteDataStore(forIdentifier: id)
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        try? await WKWebsiteDataStore.remove(forIdentifier: id)
    }

    // MARK: 图标

    public func iconURL(_ siteID: String) -> URL { iconDirectory.appendingPathComponent(siteID + ".png") }

    /// 本机缓存的站点图标；没有就是 nil（界面画首字母方块）
    public func icon(for siteID: String) -> NSImage? {
        let u = iconURL(siteID)
        return FileManager.default.fileExists(atPath: u.path) ? NSImage(contentsOf: u) : nil
    }

    /// 向站点请求一次它的图标（站点根目录的 favicon.ico），规整成 64×64 PNG 存在本机。取不到就没有文件，不重试
    public func fetchIcon(for site: WebSite) {
        guard let url = WebIconRequest.faviconURL(for: site.urlString) else { return }
        let target = iconURL(site.id), dir = iconDirectory
        let spec = DataSourceSpec<Data>(id: "web.icon." + site.id, endpoints: [DataSourceEndpoint(name: "favicon", url: url, timeout: 8)]) { data, _, _ in
            WebIconImage.png(from: data)
        }
        let client = self.client
        Task.detached {
            let r = await client.fetch(spec)
            guard let png = r.value else { return }
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? png.write(to: target, options: .atomic)
            await MainActor.run { NotificationCenter.default.post(name: .zapthenWebIconDidChange, object: nil) }
        }
    }
}

extension Notification.Name {
    public static let zapthenWebIconDidChange = Notification.Name("dev.local.zapthen.webIconDidChange")
}

enum WebIconImage {
    /// 请求回来的字节 → 64×64 PNG；太大、不是图片都当取不到
    static func png(from data: Data) -> Data? {
        guard data.count > 0, data.count <= WebIconRequest.maxBytes, let img = NSImage(data: data), img.isValid, img.size.width > 0 else { return nil }
        let side = 64
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        img.draw(in: NSRect(x: 0, y: 0, width: side, height: side), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}
