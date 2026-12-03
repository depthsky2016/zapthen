import Foundation
import CryptoKit

// 0.53.0（卡 56）工具包分发：取目录 → 验签 → 下载 → 验哈希 → 原子换目录；种子包兜底。
// 信任链：目录（index.json）用 Ed25519 验签，公钥写在 App 里；包 zip 只认目录里写的 sha256 和大小。任一不过，这一整次作废，继续用上一份。
// 只取不报：请求里没有任何用户信息（DataSourceClient 的请求头只有 UA = 产品名 + 版本）。
// 缓存：~/Library/Application Support/Zapthen/Packs/<id>/<version>/，原子换目录，保留上一版当回退。

public enum PackKeys {
    /// 可信的签名公钥（Ed25519 原始 32 字节的 base64）。换钥时先发一版同时带新旧两把的 App，再换签名
    public static let publicKeys: [String] = ["CLBtXXXS2w0q6s/lpRZY1vj3il1nQLR6tAWgZkMo+2I="]
}

public enum PackSignature {
    /// 签名是 base64（可带换行 / 空白）。任何一把可信公钥验过就算过
    public static func verify(_ data: Data, signature: Data, keys: [String] = PackKeys.publicKeys) -> Bool {
        let cleaned = String(decoding: signature, as: UTF8.self).filter { !$0.isWhitespace }
        guard let sig = Data(base64Encoded: cleaned), sig.count == 64 else { return false }
        for k in keys {
            guard let raw = Data(base64Encoded: k), let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else { continue }
            if pub.isValidSignature(sig, for: data) { return true }
        }
        return false
    }
    public static func sha256Hex(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}

/// 目录里的一项
public struct PackIndexEntry: Equatable, Sendable {
    public var id: String
    public var version: String
    public var sha256: String
    public var size: Int
    public var minApp: String
    public var api: Int
    public var defaultOn: Bool
    public var revoked: Bool
    public var notes: String
}

public struct PackIndex: Equatable, Sendable {
    public var entries: [PackIndexEntry]
    /// 容错：形状不对返回 nil；单项缺 id / version 跳过
    public init?(data: Data) {
        guard let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let arr = d["packs"] as? [Any] else { return nil }
        entries = arr.compactMap { item in
            guard let e = item as? [String: Any], let id = e["id"] as? String, PackManifest.validID(id), let v = e["version"] as? String, PackManifest.validVersion(v) else { return nil }
            return PackIndexEntry(id: id, version: v, sha256: ((e["sha256"] as? String) ?? "").lowercased(), size: (e["size"] as? Int) ?? 0,
                                  minApp: (e["minApp"] as? String) ?? "0", api: (e["api"] as? Int) ?? 1,
                                  defaultOn: (e["defaultOn"] as? Bool) ?? false, revoked: (e["revoked"] as? Bool) ?? false,
                                  notes: String(((e["notes"] as? String) ?? "").prefix(300)))
        }
    }
}

public struct LoadedPack: Sendable {
    public enum Origin: Equatable, Sendable { case seed, installed }
    public var manifest: PackManifest
    public var source: String
    public var origin: Origin
    public var directory: URL
    /// 目录里这一项的 defaultOn 覆盖清单（线上目录说了算）；nil = 用清单
    public var catalogDefaultOn: Bool?
    public var effectiveDefaultOn: Bool { catalogDefaultOn ?? manifest.defaultOn }
}

public enum PackInstallError: Error, Equatable, Sendable { case size, hash, unzip, layout, manifest, incompatible }

/// 磁盘上的包库：已安装的版本 + 随 App 的种子包
public final class PackLibrary: @unchecked Sendable {
    public static let maxSource = 256 * 1024
    public static let allowedFiles: Set<String> = ["pack.json", "main.js", "tests.json"]

    public let root: URL
    public let seedDirectory: URL?
    public let appVersion: String
    private let keys: [String]
    private let lock = NSLock()
    /// 本次运行里试过、加载失败的版本，下次 scan 跳过（回退到上一版）
    private var bad: Set<String> = []

    public init(root: URL? = nil, seedDirectory: URL?, appVersion: String, keys: [String] = PackKeys.publicKeys) {
        self.root = root ?? AppIdentity.supportDirectory().appendingPathComponent("Packs", isDirectory: true)
        self.seedDirectory = seedDirectory; self.appVersion = appVersion; self.keys = keys
        try? FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
    }

    private var catalogFile: URL { root.appendingPathComponent("catalog.json") }
    private var sigFile: URL { root.appendingPathComponent("catalog.sig") }

    // MARK: 目录缓存（离线启动也要认得「撤下」）

    /// 上一次验过签的目录；磁盘上的文件被改过（验不过）就当没有
    public func cachedIndex() -> PackIndex? {
        guard let d = try? Data(contentsOf: catalogFile), let s = try? Data(contentsOf: sigFile), PackSignature.verify(d, signature: s, keys: keys) else { return nil }
        return PackIndex(data: d)
    }

    func saveIndex(_ data: Data, signature: Data) {
        try? data.write(to: catalogFile, options: .atomic)
        try? signature.write(to: sigFile, options: .atomic)
    }

    public func markBad(id: String, version: String) { lock.lock(); bad.insert("\(id)@\(version)"); lock.unlock() }
    public func clearBad(id: String) { lock.lock(); bad = bad.filter { !$0.hasPrefix(id + "@") }; lock.unlock() }
    private func isBad(_ id: String, _ v: String) -> Bool { lock.lock(); defer { lock.unlock() }; return bad.contains("\(id)@\(v)") }

    // MARK: 扫描

    public struct Scan: Sendable {
        public var packs: [LoadedPack]
        public var revoked: Set<String>
    }

    /// 每个包选一个最合适的版本：版本最高、能解码、`api` / `minApp` 满足、没被撤下、没被标成坏的
    public func scan() -> Scan {
        let index = cachedIndex()
        let revoked = Set((index?.entries ?? []).filter(\.revoked).map(\.id))
        let defaults = Dictionary((index?.entries ?? []).map { ($0.id, $0.defaultOn) }, uniquingKeysWith: { a, _ in a })
        var best: [String: LoadedPack] = [:]
        func consider(_ p: LoadedPack) {
            let m = p.manifest
            guard !revoked.contains(m.id), m.api <= PackManifest.supportedAPI, m.unknownCapabilities.isEmpty,
                  PackVersion.compare(appVersion, m.minApp) != .orderedAscending, !isBad(m.id, m.version) else { return }
            if let cur = best[m.id] {
                let c = PackVersion.compare(m.version, cur.manifest.version)
                if c == .orderedAscending || (c == .orderedSame && p.origin == .seed) { return }
            }
            var q = p; q.catalogDefaultOn = defaults[m.id]
            best[m.id] = q
        }
        let fm = FileManager.default
        for idDir in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])) ?? [] where !idDir.lastPathComponent.hasPrefix(".") {
            guard (try? idDir.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
            for verDir in (try? fm.contentsOfDirectory(at: idDir, includingPropertiesForKeys: nil)) ?? [] {
                if let p = load(verDir, origin: .installed), p.manifest.id == idDir.lastPathComponent, p.manifest.version == verDir.lastPathComponent { consider(p) }
            }
        }
        if let seed = seedDirectory {
            for dir in (try? fm.contentsOfDirectory(at: seed, includingPropertiesForKeys: nil)) ?? [] {
                if let p = load(dir, origin: .seed) { consider(p) }
            }
        }
        return Scan(packs: best.values.sorted { $0.manifest.id < $1.manifest.id }, revoked: revoked)
    }

    func load(_ dir: URL, origin: LoadedPack.Origin) -> LoadedPack? {
        guard let md = try? Data(contentsOf: dir.appendingPathComponent("pack.json")), md.count <= Self.maxSource, let m = PackManifest(data: md),
              let sd = try? Data(contentsOf: dir.appendingPathComponent("main.js")), sd.count <= Self.maxSource, let src = String(data: sd, encoding: .utf8) else { return nil }
        return LoadedPack(manifest: m, source: src, origin: origin, directory: dir)
    }

    /// 本机已安装（磁盘上）的所有版本，新的在前
    public func installedVersions(_ id: String) -> [String] {
        let dir = root.appendingPathComponent(id, isDirectory: true)
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter(PackManifest.validVersion).sorted { PackVersion.isNewer($0, than: $1) }
    }

    // MARK: 安装

    /// 验大小与哈希 → 解压到暂存目录 → 检查只含 pack.json / main.js / tests.json 且清单与目录一致。返回暂存目录
    func stage(zip: Data, entry: PackIndexEntry) throws -> URL {
        guard zip.count == entry.size, zip.count <= 512 * 1024 else { throw PackInstallError.size }
        guard PackSignature.sha256Hex(zip) == entry.sha256 else { throw PackInstallError.hash }
        let fm = FileManager.default
        let staging = root.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        let zipFile = staging.appendingPathExtension("zip")
        defer { try? fm.removeItem(at: zipFile) }
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            try zip.write(to: zipFile)
            try Self.unzip(zipFile, into: staging)
            let names = ((try? fm.contentsOfDirectory(atPath: staging.path)) ?? [])
            guard Set(names).isSubset(of: Self.allowedFiles), names.contains("pack.json"), names.contains("main.js") else { throw PackInstallError.layout }
            for n in names {
                let u = staging.appendingPathComponent(n)
                let v = try u.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard v.isRegularFile == true, v.isSymbolicLink != true, (v.fileSize ?? 0) <= Self.maxSource else { throw PackInstallError.layout }
            }
            guard let m = PackManifest(data: try Data(contentsOf: staging.appendingPathComponent("pack.json"))), m.id == entry.id, m.version == entry.version else { throw PackInstallError.manifest }
            guard m.api <= PackManifest.supportedAPI, m.unknownCapabilities.isEmpty, PackVersion.compare(appVersion, m.minApp) != .orderedAscending else { throw PackInstallError.incompatible }
            return staging
        } catch {
            try? fm.removeItem(at: staging)
            throw (error as? PackInstallError) ?? PackInstallError.unzip
        }
    }

    /// 原子换目录：先挪到位，再清理更老的版本（保留最新两版，上一版当回退）
    func commit(staging: URL, id: String, version: String) throws {
        let fm = FileManager.default
        let idDir = root.appendingPathComponent(id, isDirectory: true)
        try fm.createDirectory(at: idDir, withIntermediateDirectories: true)
        let target = idDir.appendingPathComponent(version, isDirectory: true)
        if fm.fileExists(atPath: target.path) {
            _ = try fm.replaceItemAt(target, withItemAt: staging)
        } else {
            try fm.moveItem(at: staging, to: target)
        }
        for old in installedVersions(id).dropFirst(2) { try? fm.removeItem(at: idDir.appendingPathComponent(old)) }
    }

    func discard(_ staging: URL) { try? FileManager.default.removeItem(at: staging) }

    /// 清掉上次崩溃留下的暂存目录
    public func cleanStaging() {
        for u in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] where u.lastPathComponent.hasPrefix(".staging-") {
            try? FileManager.default.removeItem(at: u)
        }
    }

    /// 系统自带的 ditto 解压（只解到暂存目录；解完再逐个检查文件名与类型）
    static func unzip(_ zip: URL, into dir: URL) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-x", "-k", zip.path, dir.path]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { throw PackInstallError.unzip }
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw PackInstallError.unzip }
    }
}

// MARK: 取数

public protocol PackFetching: Sendable {
    /// 取不到（断网、非 200、熔断）返回 nil
    func fetch(_ url: URL, timeout: TimeInterval) async -> Data?
}

/// 真实现：走 DataSourceClient（单飞、熔断、限流退避），每次强制取新的
public struct DataSourcePackFetcher: PackFetching {
    private let client: DataSourceClient
    public init(client: DataSourceClient = .shared) { self.client = client }
    public func fetch(_ url: URL, timeout: TimeInterval) async -> Data? {
        let ua = "Zapthen/\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0")"
        let ep = DataSourceEndpoint(name: "dl", url: url, headers: ["User-Agent": ua], timeout: timeout)
        let spec = DataSourceSpec<Data>(id: "pack.fetch.\(url.lastPathComponent)", endpoints: [ep]) { data, _, _ in data.isEmpty ? nil : data }
        let r = await client.fetch(spec, force: true)
        return r.ok ? r.value : nil
    }
}

public struct PackRefreshReport: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable { case ok, offline, badSignature, badIndex, badPackage(String) }
    public var outcome: Outcome
    /// 目录里的包数（只有成功才有意义）
    public var count: Int = 0
    /// 这一次新装 / 升级的包
    public var changed: [String] = []
    public var revoked: [String] = []
    public var ok: Bool { outcome == .ok }
    /// 遥测 pack_error 的错误类
    public var errorKind: String? {
        switch outcome {
        case .ok, .offline: nil
        case .badSignature: "signature"
        case .badIndex: "index"
        case .badPackage: "hash"
        }
    }
}

public final class PackCatalog: @unchecked Sendable {
    /// 在线工具包目录地址：构建时写进 Info.plist 的 ZapthenPackCatalogURL（https，以 / 结尾）；没配置时 scheme 不是 https，refresh() 直接不请求
    public static var baseURL: URL { BuildConfig.httpsURL(BuildConfig.packCatalogKey) ?? BuildConfig.unconfigured }

    private let library: PackLibrary
    private let fetcher: PackFetching
    private let base: URL
    private let keys: [String]

    public init(library: PackLibrary, fetcher: PackFetching = DataSourcePackFetcher(), base: URL = PackCatalog.baseURL, keys: [String] = PackKeys.publicKeys) {
        self.library = library; self.fetcher = fetcher; self.base = base; self.keys = keys
    }

    /// 取一次目录。全部通过才落盘；任一步失败 = 整次作废，磁盘上的内容原样不动
    public func refresh() async -> PackRefreshReport {
        guard base.scheme == "https" else { return PackRefreshReport(outcome: .offline) }      // 没配置目录地址：不联网
        guard let indexData = await fetcher.fetch(base.appendingPathComponent("index.json"), timeout: 15),
              let sig = await fetcher.fetch(base.appendingPathComponent("index.json.sig"), timeout: 15) else { return PackRefreshReport(outcome: .offline) }
        guard PackSignature.verify(indexData, signature: sig, keys: keys) else { return PackRefreshReport(outcome: .badSignature) }
        guard let index = PackIndex(data: indexData) else { return PackRefreshReport(outcome: .badIndex) }

        // 要下的：没撤下、App 兼容、比本机现有的更新
        let current = library.scan()
        let have = Dictionary(current.packs.map { ($0.manifest.id, $0.manifest.version) }, uniquingKeysWith: { a, _ in a })
        var staged: [(PackIndexEntry, URL)] = []
        func abort(_ why: PackRefreshReport.Outcome) -> PackRefreshReport {
            for (_, u) in staged { library.discard(u) }
            return PackRefreshReport(outcome: why)
        }
        for e in index.entries where !e.revoked {
            guard e.api <= PackManifest.supportedAPI, PackVersion.compare(library.appVersion, e.minApp) != .orderedAscending else { continue }
            if let v = have[e.id], !PackVersion.isNewer(e.version, than: v) { continue }
            if library.installedVersions(e.id).contains(e.version), have[e.id] == nil { continue }      // 装过但被标成坏的版本，不反复下
            guard let zip = await fetcher.fetch(base.appendingPathComponent("\(e.id)-\(e.version).zip"), timeout: 60) else { return abort(.offline) }
            do { staged.append((e, try library.stage(zip: zip, entry: e))) } catch { return abort(.badPackage(e.id)) }
        }
        var changed: [String] = []
        for (e, dir) in staged {
            do { try library.commit(staging: dir, id: e.id, version: e.version); changed.append(e.id) } catch { library.discard(dir) }
        }
        library.saveIndex(indexData, signature: sig)
        return PackRefreshReport(outcome: .ok, count: index.entries.count, changed: changed, revoked: index.entries.filter(\.revoked).map(\.id))
    }
}
