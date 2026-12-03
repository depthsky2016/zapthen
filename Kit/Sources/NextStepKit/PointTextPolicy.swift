import Foundation

/// 卡 13（0.14.0）：长按时「鼠标下有没有字」的判断。
/// 0.13.0 之前对任何元素都读 `AXValue / AXTitle / AXDescription`，桌面这类容器的描述是「桌面」两个字，被当成选不中的字，
/// 桌面上长按出的是「复制这段字」而不是面板。改成白名单：只有文字类角色才把标题、描述当成字；
/// 其余角色（容器、列表、表格、网页区域、分栏…以及没列出的未知角色）只认 `AXValue` 字符串，没有就当「没有字」。
/// 纯函数，输入角色和三个属性，不碰辅助功能接口，方便单测与自检用假元素跑。
public enum PointTextPolicy {
    public enum Decision: Equatable { case text(String), nothing }

    /// 单段文字的长度上限（整篇文档不是「这段字」）
    public static let maxLength = 20_000

    /// 这些角色的标题、描述就是用户看到的字
    public static let labelRoles: Set<String> = [
        "AXStaticText", "AXHeading", "AXCell", "AXButton", "AXCheckBox", "AXRadioButton",
        "AXPopUpButton", "AXMenuButton", "AXLink", "AXTextArea",
    ]
    /// 图片：描述（图片的替代文字 / 文件名）算字，标题、值不算
    public static let descriptionOnlyRoles: Set<String> = ["AXImage"]

    public static func decide(role: String?, value: String?, title: String?, description: String?) -> Decision {
        let candidates: [String?]
        if let role, labelRoles.contains(role) {
            candidates = [value, title, description]
        } else if let role, descriptionOnlyRoles.contains(role) {
            candidates = [description]
        } else {
            candidates = [value]
        }
        for c in candidates {
            guard let c else { continue }
            let t = c.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty, t.count <= maxLength { return .text(t) }
        }
        return .nothing
    }
}
