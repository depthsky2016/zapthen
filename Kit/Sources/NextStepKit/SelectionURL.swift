import Foundation

/// 解析 zapthen://select（nextstep:// 兼容）?text=&app=&url=&dry=1&src=
public enum SelectionURL {
    public enum ParseError: Error, Equatable {
        case wrongScheme
        case unknownHost(String)
        case emptyText
    }

    /// 选中文本的长度上限（URL scheme 本身也撑不了太长）
    public static let maxTextLength = 20_000

    public static func parse(_ url: URL) -> Result<SelectRequest, ParseError> {
        guard let scheme = url.scheme?.lowercased(), AppIdentity.urlSchemes.contains(scheme) else { return .failure(.wrongScheme) }
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return .failure(.wrongScheme) }
        let host = (comps.host ?? "").lowercased()
        guard host == "select" else { return .failure(.unknownHost(host)) }

        func value(_ name: String) -> String? {
            comps.queryItems?.first(where: { $0.name == name })?.value
        }
        var text = (value("text") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .failure(.emptyText) }
        if text.count > maxTextLength { text = String(text.prefix(maxTextLength)) }

        let app = nonEmpty(value("app"))
        let pageURL = nonEmpty(value("url"))
        let dry = ["1", "true", "yes"].contains((value("dry") ?? "").lowercased())
        let source = nonEmpty(value("src")) ?? "popclip"
        return .success(SelectRequest(text: text, app: app, url: pageURL, dry: dry, source: source))
    }

    private static func nonEmpty(_ s: String?) -> String? {
        guard let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return s
    }
}
