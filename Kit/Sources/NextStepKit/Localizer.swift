import Foundation

/// 本地化入口。键就是中文字面量（源语言 zh-Hans），译文在 `Resources/Localizable.xcstrings`。
/// 语言来源优先级：`languageOverride`（测试 / 离屏出图 / `ZAPTHEN_FORCE_LANG`）> 用户在设置里选的界面语言 > 系统语言。
/// 用户选择存在 UserDefaults 的 `uiLanguage`，缺省或 `system` 表示跟随系统；切换见 `setPreference`，立即生效、不用重启。
public enum Localizer {
    /// 产品支持的 8 种界面语言（`_playbook/本地化.md` 默认语言集）。
    public static let supported = ["zh-Hans", "zh-Hant", "en", "ja", "ko", "de", "fr", "es"]

    /// 默认：环境变量 `ZAPTHEN_FORCE_LANG`；跑单元测试时（XCTest 注入的环境变量）默认简体中文，
    /// 这样断言中文文案的老测试不随开发机语言变化；要测别的语言的测试自己改这个值。
    nonisolated(unsafe) public static var languageOverride: String? = {
        let env = ProcessInfo.processInfo.environment
        if let forced = env["ZAPTHEN_FORCE_LANG"] { return forced }
        return env["XCTestConfigurationFilePath"] != nil ? "zh-Hans" : nil
    }()

    /// 用户选择的界面语言存在哪个 defaults（测试注入）。
    nonisolated(unsafe) public static var preferenceDefaults: UserDefaults = .standard
    public static let preferenceKey = "uiLanguage"
    /// 「跟随系统」的取值
    public static let followSystem = "system"

    /// 8 种语言各自用本语言写的名字（不翻译：不管界面现在是什么语言，用户都认得出自己的语言）
    public static let nativeNames: [(code: String, name: String)] = [
        ("zh-Hans", "简体中文"), ("zh-Hant", "繁體中文"), ("en", "English"), ("ja", "日本語"),
        ("ko", "한국어"), ("de", "Deutsch"), ("fr", "Français"), ("es", "Español"),
    ]

    /// 用户的选择：`system` 或 `supported` 之一；存了不认识的值按 `system` 处理。
    public static var preference: String {
        let v = preferenceDefaults.string(forKey: preferenceKey) ?? followSystem
        return supported.contains(v) ? v : followSystem
    }

    /// 系统语言折算到 8 种之一（不在其中落英文）。
    /// 卡 60：折算要走 `Bundle.preferredLocalizations`，每次都现算很贵；缓存起来，系统语言 / 地区变了（`NSLocale.currentLocaleDidChangeNotification`）再清。
    public static var systemLanguage: String { LocalizerCache.shared.systemLanguage() }

    /// 当前生效的语言（8 种之一）。
    public static var effectiveLanguage: String {
        if let o = languageOverride { return o }
        let p = preference
        return p == followSystem ? systemLanguage : p
    }

    /// 设置里切换界面语言：写入偏好，通知所有正在显示的界面立即重画。
    /// 菜单栏、窗口标题等 AppKit 文案由 App 层监听 `.zapthenLanguageDidChange` 重建。
    @MainActor public static func setPreference(_ value: String) {
        let v = supported.contains(value) ? value : followSystem
        guard v != preference else { return }
        if v == followSystem { preferenceDefaults.removeObject(forKey: preferenceKey) }
        else { preferenceDefaults.set(v, forKey: preferenceKey) }
        LanguageStore.shared.bump()
        NotificationCenter.default.post(name: .zapthenLanguageDidChange, object: nil)
    }

    /// 供单测核对资源包的语言清单与开发区域。
    static var resourceBundle: Bundle { .module }

    static var bundle: Bundle { LocalizerCache.shared.table(for: effectiveLanguage).bundle }

    /// 查表；缺键时原样返回键（中文字面量），漏翻由 `scripts/l10n_check.py` 与单测兜底。
    /// 卡 60：不再每次现找资源包、现查字符串——按语言缓存（语言一变就是另一张表，没有失效钩子可漏）。
    static func lookup(_ key: String) -> String { LocalizerCache.shared.table(for: effectiveLanguage).string(key) }

    /// 改前的实现原样保留，只给单测对照「缓存前后逐键一致」用。
    static func uncachedLookup(_ key: String, language: String) -> String {
        let bundle: Bundle
        if let path = Bundle.module.path(forResource: language, ofType: "lproj"), let b = Bundle(path: path) { bundle = b } else { bundle = .module }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }
}

/// 卡 60：`L()` 的缓存。全工程 3621 处调用，以前每次都现读偏好、现算系统语言、现找 .lproj、现查字符串（启动时命令表重建一轮约 25～40 ms）。
/// 一种语言一张 `LocalizerTable`（资源包 + 格式化用的 Locale + key → 译文字典）；表按语言放，所以切换界面语言不需要通知谁：`effectiveLanguage` 变了，取到的就是另一张表。
final class LocalizerCache: @unchecked Sendable {
    static let shared = LocalizerCache()

    private let lock = NSLock()
    private var tables: [String: LocalizerTable] = [:]
    private var system: String?
    private var localeObserver: NSObjectProtocol?

    init() {
        localeObserver = NotificationCenter.default.addObserver(forName: NSLocale.currentLocaleDidChangeNotification, object: nil, queue: nil) { [weak self] _ in
            self?.lock.lock(); self?.system = nil; self?.lock.unlock()
        }
    }

    func systemLanguage() -> String {
        lock.lock(); defer { lock.unlock() }
        if let s = system { return s }
        let s = Bundle.preferredLocalizations(from: Localizer.supported, forPreferences: Locale.preferredLanguages).first ?? "en"
        system = s
        return s
    }

    func table(for language: String) -> LocalizerTable {
        lock.lock(); defer { lock.unlock() }
        if let t = tables[language] { return t }
        let t = LocalizerTable(language: language)
        tables[language] = t
        return t
    }

    /// 单测用：清空所有缓存（等于刚启动）
    func reset() {
        lock.lock(); tables = [:]; system = nil; lock.unlock()
    }
}

final class LocalizerTable: @unchecked Sendable {
    /// 字典封顶：目录里只有两千多个键，封顶只是防「键由变量拼出来」的调用点把字典撑大
    static let capacity = 20_000

    let bundle: Bundle
    let locale: Locale
    private let lock = NSLock()
    private var strings: [String: String] = [:]

    init(language: String) {
        if let path = Bundle.module.path(forResource: language, ofType: "lproj"), let b = Bundle(path: path) { bundle = b } else { bundle = .module }
        locale = Locale(identifier: language)
    }

    func string(_ key: String) -> String {
        lock.lock()
        if let hit = strings[key] { lock.unlock(); return hit }
        lock.unlock()
        let value = bundle.localizedString(forKey: key, value: key, table: nil)
        lock.lock()
        if strings.count < Self.capacity { strings[key] = value }
        lock.unlock()
        return value
    }

    var cachedCount: Int { lock.lock(); defer { lock.unlock() }; return strings.count }
}

/// `L("共 %lld 个", n)`：本地化 + 格式化。键里的占位符写 `%@`（字符串）或 `%lld`（整数），与 catalog 一致。
public func L(_ key: String, _ args: CVarArg...) -> String {
    let format = Localizer.lookup(key)
    guard !args.isEmpty else { return format }
    let language = Localizer.effectiveLanguage
    return String(format: format, locale: LocalizerCache.shared.table(for: language).locale, arguments: args)
}

public extension Notification.Name {
    /// 界面语言变了（设置里切换）。App 层据此重建菜单栏与窗口标题。
    static let zapthenLanguageDidChange = Notification.Name("dev.local.zapthen.languageDidChange")
}

/// 界面语言版本号：每个文案里用了 `L()` 的 SwiftUI 视图持有它（`@ObservedObject`），语言一变就重新求值 body，
/// 不丢视图里没保存的输入。
@MainActor
public final class LanguageStore: ObservableObject {
    public static let shared = LanguageStore()
    @Published public private(set) var revision = 0
    func bump() { revision += 1 }
}
