import Foundation

// 卡 19：云盘里"还没下载到本机"的文件。读它会卡住（要等下载）或读到空，所以先识别出来：触发下载、这一轮跳过、下一轮再读。

enum SyncPlaceholder {
    /// macOS 的 SF_DATALESS 标记：文件在云端、本机只有一个占位
    private static let sfDataless: UInt32 = 0x4000_0000

    static func isDataless(_ url: URL) -> Bool {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return false }
        return st.st_flags & sfDataless != 0
    }

    /// 旧式 iCloud 占位：`.名字.icloud`。返回真实文件名；不是占位返回 nil
    static func realName(ofStub name: String) -> String? {
        guard name.hasPrefix("."), name.hasSuffix(".icloud"), name.count > 8 else { return nil }
        return String(name.dropFirst().dropLast(7))
    }

    /// 触发下载，不等结果。iCloud 云盘用系统接口；其他云盘（文件提供程序）读一个字节就会让它下载。
    static func startDownload(_ url: URL) {
        if (try? FileManager.default.startDownloadingUbiquitousItem(at: url)) != nil { return }
        DispatchQueue.global(qos: .utility).async {
            if let h = try? FileHandle(forReadingFrom: url) { _ = try? h.read(upToCount: 1); try? h.close() }
        }
    }
}
