import Foundation

// 卡 19：本机上能放同步文件夹的云盘位置。只探测"这个目录在不在"，不进去读里面的东西。

public enum SyncProvider: String, Sendable, CaseIterable {
    case icloud, dropbox, onedrive, gdrive, nutstore, other

    public var title: String {
        switch self {
        case .icloud: L("iCloud 云盘")
        case .dropbox: "Dropbox"
        case .onedrive: "OneDrive"
        case .gdrive: "Google Drive"
        case .nutstore: L("坚果云")
        case .other: L("其他位置")
        }
    }

    public var symbol: String {
        switch self {
        case .icloud: "icloud"
        case .dropbox, .onedrive, .gdrive, .nutstore: "externaldrive.badge.icloud"
        case .other: "folder"
        }
    }
}

public struct SyncLocation: Identifiable, Equatable, Sendable {
    public var path: String
    public var provider: SyncProvider
    public var id: String { path }
    public init(path: String, provider: SyncProvider) { self.path = path; self.provider = provider }
}

/// 云盘里已经有的一份 Zapthen 数据（只有条数，没有内容）
public struct ExistingBackup: Equatable, Sendable {
    public var location: SyncLocation
    public var notes: Int
    public var snippets: Int
    public var deviceName: String
}

public enum SyncLocations {
    /// 按路径猜云盘类型（遥测只记这个枚举，不记路径）
    public static func provider(for path: String) -> SyncProvider {
        let p = path.lowercased()
        if p.contains("com~apple~clouddocs") || p.contains("/icloud") { return .icloud }
        if p.contains("/dropbox") { return .dropbox }
        if p.contains("/onedrive") { return .onedrive }
        if p.contains("/googledrive") || p.contains("/google drive") { return .gdrive }
        if p.contains("nutstore") || p.contains("坚果云") { return .nutstore }
        return .other
    }

    /// 本机上找得到的云盘位置。`home` 供测试注入。
    public static func detect(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [SyncLocation] {
        let fm = FileManager.default
        var out: [SyncLocation] = []
        func isDir(_ u: URL) -> Bool { var d: ObjCBool = false; return fm.fileExists(atPath: u.path, isDirectory: &d) && d.boolValue }
        func add(_ u: URL, _ p: SyncProvider) { if isDir(u), !out.contains(where: { $0.path == u.path }) { out.append(SyncLocation(path: u.path, provider: p)) } }

        add(home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs"), .icloud)
        // 新版 macOS 的云盘都挂在 ~/Library/CloudStorage 下（Dropbox / OneDrive / Google Drive / Box …）
        let storage = home.appendingPathComponent("Library/CloudStorage")
        for name in ((try? fm.contentsOfDirectory(atPath: storage.path)) ?? []).sorted() where !name.hasPrefix(".") {
            let u = storage.appendingPathComponent(name)
            guard isDir(u) else { continue }
            let provider = provider(for: u.path)
            if provider == .gdrive {                          // Google Drive 的根不能直接写，要放进"我的云端硬盘"
                for sub in ["My Drive", "我的云端硬盘"] where isDir(u.appendingPathComponent(sub)) { add(u.appendingPathComponent(sub), .gdrive) }
            } else if provider != .other { add(u, provider) }
        }
        for (name, p) in [("Dropbox", SyncProvider.dropbox), ("OneDrive", .onedrive), ("Nutstore Files", .nutstore), ("坚果云", .nutstore), ("Google Drive", .gdrive)] {
            add(home.appendingPathComponent(name), p)
        }
        return out
    }

    /// 在这些位置里找之前存过的 `Zapthen/.zapthen/`：新装 / 重装时「找到你之前存的 N 条笔记、M 个片段」用。
    /// 只读各台 Mac 的 device.json（里面有条数），不读任何内容；多台时取条数最多的那台。
    public static func existingBackup(in locations: [SyncLocation]) -> ExistingBackup? {
        let fm = FileManager.default
        var best: ExistingBackup?
        for loc in locations {
            let devices = SyncEngine.dataRoot(of: URL(fileURLWithPath: loc.path)).appendingPathComponent("devices", isDirectory: true)
            for dev in (try? fm.contentsOfDirectory(atPath: devices.path)) ?? [] {
                guard let d = try? Data(contentsOf: devices.appendingPathComponent(dev).appendingPathComponent("device.json")),
                      let card = try? JSONDecoder().decode(SyncDeviceCard.self, from: d) else { continue }
                let b = ExistingBackup(location: loc, notes: (card.notes ?? 0) + (card.excerpts ?? 0), snippets: card.snippets ?? 0, deviceName: card.name)
                if b.notes + b.snippets > (best.map { $0.notes + $0.snippets } ?? -1) { best = b }
            }
        }
        return best
    }

    /// 界面上显示的路径：家目录缩成 ~
    public static func display(_ path: String, home: String = NSHomeDirectory()) -> String {
        path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }
}
