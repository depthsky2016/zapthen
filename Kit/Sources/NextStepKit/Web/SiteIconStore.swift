import Foundation
import AppKit

// 0.46.0（卡 48）：网页行的网站图标。从网站自己取（页面 <link rel=icon> 或 /favicon.ico），不经第三方图标服务。
// 联网一律走 DataSourceClient（foundation_guard：不自己 new URLSession）；缓存放磁盘：取到的 7 天，取不到的记负缓存 1 天，每个站一个进程内只取一次。
// 默认 `isEnabled = false`：单测与离屏渲染永不联网；主 App 启动时打开。

public final class SiteIconStore: @unchecked Sendable {
    public nonisolated(unsafe) static var shared = SiteIconStore()
    public static let freshFor: TimeInterval = 7 * 86_400
    public static let negativeFor: TimeInterval = 86_400

    public var isEnabled = false
    private let dir: URL
    private let client: DataSourceClient
    private let clock: @Sendable () -> Date
    private let lock = NSLock()
    private var attempted = Set<String>()
    private var memory: [String: NSImage] = [:]

    public init(dir: URL? = nil, client: DataSourceClient = .shared, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.dir = dir ?? (FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Zapthen/siteicons", isDirectory: true))
        self.client = client; self.clock = clock
    }

    // MARK: 主机名

    /// 网址 → 可以取图标的主机名；IP、localhost、.local 等内网地址一律不取（nil）
    public static func host(of urlString: String) -> String? {
        guard let u = URL(string: urlString), let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let h = u.host?.lowercased(), h.contains("."), !h.hasSuffix(".local"), !h.hasSuffix(".localhost"), !h.hasSuffix(".internal"),
              h.range(of: #"^[0-9.]+$"#, options: .regularExpression) == nil, !h.contains(":") else { return nil }
        return h
    }

    // MARK: 缓存

    private func file(_ host: String, _ ext: String) -> URL { dir.appendingPathComponent(host + "." + ext) }
    private func mtime(_ u: URL) -> Date? { (try? FileManager.default.attributesOfItem(atPath: u.path)[.modificationDate]) as? Date }

    /// 新鲜（7 天内）的缓存图标；没有 / 过期 = nil
    public func cachedIcon(host: String) -> NSImage? {
        lock.lock(); if let m = memory[host] { lock.unlock(); return m }; lock.unlock()
        let f = file(host, "img")
        guard let t = mtime(f), clock().timeIntervalSince(t) < Self.freshFor, let d = try? Data(contentsOf: f), let img = NSImage(data: d) else { return nil }
        lock.lock(); memory[host] = img; lock.unlock()
        return img
    }

    /// 负缓存是否还有效（1 天内取过且失败）
    public func isNegative(host: String) -> Bool {
        guard let t = mtime(file(host, "none")) else { return false }
        return clock().timeIntervalSince(t) < Self.negativeFor
    }

    private func store(_ data: Data, host: String) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: file(host, "img"), options: .atomic)
        try? FileManager.default.removeItem(at: file(host, "none"))
    }

    private func storeNegative(host: String) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? Data().write(to: file(host, "none"), options: .atomic)
    }

    // MARK: 取

    /// 缓存 → 负缓存 → 联网（每站每进程只联网一次）。关着（isEnabled == false）只读缓存
    public func icon(host: String) async -> NSImage? {
        if let c = cachedIcon(host: host) { return c }
        guard isEnabled, !isNegative(host: host) else { return nil }
        lock.lock()
        let first = attempted.insert(host).inserted
        lock.unlock()
        guard first else { return nil }
        guard let data = await fetch(host: host), let img = NSImage(data: data) else { storeNegative(host: host); return nil }
        store(data, host: host)
        lock.lock(); memory[host] = img; lock.unlock()
        return img
    }

    private func fetch(host: String) async -> Data? {
        guard let home = URL(string: "https://\(host)/") else { return nil }
        let pageSpec = DataSourceSpec<[String]>(id: "siteicon.page.\(host)", endpoints: [DataSourceEndpoint(name: "page", url: home, headers: ["Accept": "text/html"], timeout: 8)]) { _, text, ep in
            Self.iconLinks(html: text ?? "", base: ep.url)
        }
        var candidates = (await client.fetch(pageSpec).value ?? []).compactMap(URL.init(string:))
        if let fav = URL(string: "https://\(host)/favicon.ico"), !candidates.contains(fav) { candidates.append(fav) }
        let endpoints = candidates.prefix(3).enumerated().map { DataSourceEndpoint(name: "icon\($0.offset)", url: $0.element, timeout: 8) }
        let imgSpec = DataSourceSpec<Data>(id: "siteicon.img.\(host)", endpoints: endpoints) { data, _, _ in
            Self.validImage(data) ? data : nil
        }
        return await client.fetch(imgSpec).value
    }

    // MARK: 解析（纯函数，单测直接测）

    static func validImage(_ d: Data) -> Bool {
        guard d.count > 60, d.count < 600_000, let img = NSImage(data: d) else { return false }
        return img.size.width >= 8 && img.size.height >= 8
    }

    /// 页面里的图标链接，按偏好排序：apple-touch-icon（图大）> icon / shortcut icon；相对路径按 base 补全；只留 http(s)
    static func iconLinks(html: String, base: URL) -> [String]? {
        let head = String(html.prefix(200_000))
        guard let rx = try? NSRegularExpression(pattern: #"<link\b[^>]*>"#, options: [.caseInsensitive]) else { return nil }
        func attr(_ tag: String, _ name: String) -> String? {
            guard let r = try? NSRegularExpression(pattern: name + #"\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#, options: [.caseInsensitive]),
                  let m = r.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)) else { return nil }
            for i in 1...3 { if let rg = Range(m.range(at: i), in: tag) { return String(tag[rg]) } }
            return nil
        }
        var touch: [String] = [], plain: [String] = []
        for m in rx.matches(in: head, range: NSRange(head.startIndex..., in: head)) {
            guard let r = Range(m.range, in: head) else { continue }
            let tag = String(head[r])
            guard let rel = attr(tag, "rel")?.lowercased(), rel.contains("icon"), let href = attr(tag, "href"),
                  let u = URL(string: href.trimmingCharacters(in: .whitespaces), relativeTo: base)?.absoluteURL, ["http", "https"].contains(u.scheme?.lowercased() ?? "") else { continue }
            if rel.contains("apple-touch-icon") { touch.append(u.absoluteString) } else if !rel.contains("mask-icon") { plain.append(u.absoluteString) }
        }
        let out = touch + plain
        return out.isEmpty ? nil : out
    }
}
