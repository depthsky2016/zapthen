import Foundation

// 0.26.0：按住右键之后，按「鼠标下是什么」分路的纯逻辑。
// 访达把选中文件的名字当成「选中文字」报出来，旧判定先走文字分支，只弹「复制这段字」；所以前台是访达、读到了选中的文件时，
// 文件优先，只有焦点在可编辑文字（改名中的文件名框、搜索框、路径栏）时才按文字处理。输入全是已读好的事实，没有 AppKit，单测直接覆盖。

/// 鼠标按下点下面的元素是什么（`SelectionReader.PointTarget` 去掉附带的文字和网址后的样子）
public enum PressTargetKind: Equatable, Sendable { case secure, ownWindow, editable, text, link, nothing }

/// 按住右键之后走哪条路
public enum PressRoute: Equatable, Sendable {
    /// 密码框、Zapthen 自己的窗口：什么都不弹
    case ignored
    /// 访达里选中的文件：入口面板的「文件」模式
    case files
    /// 选着字：面板里的那一排动作
    case selectionActions
    /// 输入框：粘贴列表
    case editableList
    /// 不可编辑但有字：「复制这段字」
    case copyText
    case link
    /// 什么都没有：入口面板
    case entryPanel
}

public struct PressContext: Equatable, Sendable {
    public var frontApp: String?
    public var target: PressTargetKind
    /// 焦点在可编辑的文字上（改名中的文件名框、搜索框、路径栏、普通输入框）
    public var focusEditable: Bool
    /// 访达里选中（或鼠标正压着）的文件个数；前台不是访达时为 0
    public var fileCount: Int
    /// 读到的选中文字个数（读不到为 0）
    public var selectedTextCount: Int

    public init(frontApp: String?, target: PressTargetKind, focusEditable: Bool = false, fileCount: Int = 0, selectedTextCount: Int = 0) {
        self.frontApp = frontApp; self.target = target; self.focusEditable = focusEditable
        self.fileCount = fileCount; self.selectedTextCount = selectedTextCount
    }
}

public enum PressRouter {
    public static let finderID = "com.apple.finder"

    public static func route(_ c: PressContext) -> PressRoute {
        if c.target == .secure || c.target == .ownWindow { return .ignored }
        // 访达：有文件就走文件；改名框 / 搜索框 / 路径栏里按住才按文字处理
        if c.frontApp == finderID, c.fileCount > 0, !c.focusEditable, c.target != .editable { return .files }
        if c.selectedTextCount > 0, c.target == .text || c.target == .nothing { return .selectionActions }
        switch c.target {
        case .editable: return .editableList
        case .text: return .copyText
        case .link: return .link
        case .nothing: return .entryPanel
        case .secure, .ownWindow: return .ignored
        }
    }
}

/// 一组文件是什么种类（写进日志「类型=」，不记文件名）
public enum FinderFileKind: String, Equatable, Sendable {
    case none, pdf, image, mixed, other

    public static func of(_ paths: [String]) -> FinderFileKind {
        guard !paths.isEmpty else { return .none }
        let urls = paths.map { URL(fileURLWithPath: $0) }
        let pdfs = urls.filter(PDFTools.isPDF).count, images = urls.filter(ImageTools.isImage).count
        if pdfs == urls.count { return .pdf }
        if images == urls.count { return .image }
        if pdfs == 0, images == 0 { return .other }
        return .mixed
    }
}

public enum FinderFilePick {
    /// 按住右键时，访达没有收到那次按下（被拦下来了），所以选区可能不含鼠标压着的那个文件。
    /// 鼠标压着的文件在选区里：用整个选区（和访达右键菜单一样）；不在选区里：只对它一个；读不到鼠标下的文件：用选区。
    public static func resolve(selection: [String], underMouse: String?) -> [String] {
        guard let hit = underMouse else { return selection }
        return selection.contains(hit) ? selection : [hit]
    }
}
