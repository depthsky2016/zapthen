import Foundation

/// zapthen-mcp 是独立进程，没有遥测通道：每次调用往数据库旁边的 `mcp-calls.tsv` 追加一行「时间 \t 工具 \t 结果」，
/// 主 App 启动 / 定时取走（改名再读，读完删），转成 `mcp_call` 事件。文件里只有工具名和结果类别，没有任何内容。
public enum McpCallLog {
    public static let fileName = "mcp-calls.tsv"

    public static func append(directory: URL, tool: String, result: String, at date: Date = Date()) {
        let file = directory.appendingPathComponent(fileName)
        let line = "\(Int(date.timeIntervalSince1970))\t\(tool)\t\(result)\n"
        guard let data = line.data(using: .utf8) else { return }
        if let h = try? FileHandle(forWritingTo: file) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: data)
        } else {
            try? data.write(to: file)
        }
    }

    /// 取走已有记录。先原子改名，helper 之后的追加会落进新文件，不会丢也不会重复。
    public static func drain(directory: URL) -> [(tool: String, result: String)] {
        let file = directory.appendingPathComponent(fileName)
        let taken = directory.appendingPathComponent(fileName + ".processing")
        let fm = FileManager.default
        guard fm.fileExists(atPath: file.path) else { return [] }
        try? fm.removeItem(at: taken)
        guard (try? fm.moveItem(at: file, to: taken)) != nil else { return [] }
        defer { try? fm.removeItem(at: taken) }
        guard let text = try? String(contentsOf: taken, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count == 3 else { return nil }
            return (String(parts[1]), String(parts[2]))
        }
    }
}
