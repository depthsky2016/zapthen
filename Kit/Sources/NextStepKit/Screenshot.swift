import Foundation

// 0.22.0：截图——只做「把屏幕上的一块放进剪贴板」的入口，不做截图工具（决策：docs/research/2026-10-29-截图只做剪贴板入口.md）。
// 框选界面是系统自带的交互截图（拖框、空格切整个窗口、Esc 取消，多屏与 Retina 都对），图直接进剪贴板，剪贴板历史照常记。
// 这里放纯逻辑：命令参数、结果判定、存文件的名字、截完小条上的三个动作。App 层负责起进程、弹小条。

public enum ScreenshotCapture {
    public static let executable = "/usr/sbin/screencapture"
    /// -i 交互框选，-c 结果进剪贴板，-x 不出快门声
    public static let arguments = ["-i", "-c", "-x"]

    public enum Outcome: Equatable, Sendable {
        /// 图进了剪贴板
        case captured
        /// 用户按了 Esc / 没框选
        case cancelled
        /// 进程没跑起来或异常退出
        case failed
    }

    /// 命令退出后怎么判定：非 0 退出 = 失败；剪贴板变化次数没变 = 用户取消；变了 = 截到了
    public static func outcome(exitStatus: Int32, changeCountBefore: Int, changeCountAfter: Int) -> Outcome {
        guard exitStatus == 0 else { return .failed }
        return changeCountAfter != changeCountBefore ? .captured : .cancelled
    }

    /// 存成文件：`Zapthen-截图-20261030-003015.png`；重名加序号（`exists` 可注入，单测不碰磁盘）
    public static func fileURL(in directory: URL, now: Date, exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let base = "Zapthen-" + L("截图") + "-" + f.string(from: now)
        var url = directory.appendingPathComponent(base).appendingPathExtension("png")
        var n = 2
        while exists(url) {
            url = directory.appendingPathComponent("\(base) \(n)").appendingPathExtension("png")
            n += 1
        }
        return url
    }
}

/// 截完之后鼠标旁边的小条：三个动作。不点就自动消失（图已经在剪贴板里）
public enum ScreenshotBarAction: String, CaseIterable, Sendable {
    case recognizeText = "shot-ocr", saveNote = "shot-note", saveFile = "shot-file"

    public var label: String {
        switch self {
        case .recognizeText: L("识别文字")
        case .saveNote: L("记成笔记")
        case .saveFile: L("存成文件")
        }
    }
    public var symbol: String {
        switch self {
        case .recognizeText: "text.viewfinder"
        case .saveNote: "note.text"
        case .saveFile: "arrow.down.doc"
        }
    }

    /// 小条上有哪几项：「识别文字」要加载了「文字识别」小工具才有
    public static func available(ocrLoaded: Bool) -> [ScreenshotBarAction] {
        allCases.filter { $0 != .recognizeText || ocrLoaded }
    }

    /// 小条显示多久（秒）
    public static let lifetime: TimeInterval = 8
}
