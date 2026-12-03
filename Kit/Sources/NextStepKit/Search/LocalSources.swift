import Foundation

// 0.44.0（卡 45）三个搜索来源：本机文件、最近项目、邮件。都是 `SearchSource`，只给「材料」，快慢分层 / 排序学习 / 范围前缀 / 开关 / 统一文件动作由底座管。

private func tierFor(_ q: SearchQuery, names: [String]) -> Double {
    NameMatch.best(query: q.normalized, names: names) ?? 45
}

private func recency(_ i: FileIndexItem) -> Date? { i.lastUsed ?? i.modified }

// MARK: - 本机文件

public struct LocalFileSource: SearchSource {
    public let id = "file"
    public var category: SearchSourceCategory { .file }
    public var title: String { L("本机文件") }
    public var detailText: String { L("普通搜索里出现文件汇总行。") }
    /// 0.49.0（卡 51）：首页网格里默认有一格「搜文件」，点一下进入文件范围；搜索框本身不放按钮，平时搜索里也不再列一串文件
    public var scopeEntry: SearchScopeEntry? { SearchScopeEntry(iconID: "cat.file", name: L("文件"), commandID: SearchModule.scopeCommandID) }
    public let symbol = "doc.text.magnifyingglass"
    public var prefixes: [String] { ["f", "文件", "内容", "content"] }
    public var scopeNames: [String] { ["文件", "file", "files", "内容", "content"] }
    public var defaultEnabled: Bool { true }
    public var hasSlow: Bool { true }

    static let contentPrefixes: Set<String> = ["内容", "content"]
    /// 先用 Spotlight 取多少条再自己排：名字太短时系统能给出上万条，多了也只是白读
    static let candidateCap = 1500
    static let keepTop = 120

    let backend: FileIndexBackend
    let home: String
    let extraExcluded: @Sendable () -> [String]
    let isAuthorized: @Sendable () -> Bool
    let scopesProvider: @Sendable () -> [String]
    public static let authorizeCommand = "search.authorize"

    public init(backend: FileIndexBackend, home: String = NSHomeDirectory(), extraExcluded: @escaping @Sendable () -> [String] = { [] },
                isAuthorized: @escaping @Sendable () -> Bool = { true }, scopes: @escaping @Sendable () -> [String]? = { nil }) {
        self.backend = backend; self.home = home; self.extraExcluded = extraExcluded; self.isAuthorized = isAuthorized
        self.scopesProvider = { scopes() ?? FileSearchRules.scopes(home: home) }
    }

    public func availability() -> SearchAvailability {
        isAuthorized() ? .ready : .needsSetup(SearchSetupPrompt(title: L("开启文件搜索"), detail: L("回车开启，系统会问一次"), symbol: "doc.text.magnifyingglass", commandID: Self.authorizeCommand))
    }

    public func placeholderTitle(_ q: SearchQuery) -> String { Self.contentPrefixes.contains(q.prefix) ? L("文件内容") : L("文件") }
    public func emptyNotice(_ q: SearchQuery) -> String {
        Self.contentPrefixes.contains(q.prefix) ? L("没有文件内容里有「%@」", q.text) : L("没有找到名字里有「%@」的文件", q.text)
    }

    public func slow(_ q: SearchQuery, budget: TimeInterval) async -> [SearchHit] {
        let term = q.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        let content = Self.contentPrefixes.contains(q.prefix)
        let items = await backend.search(content ? .content(term) : .name(term), scopes: scopesProvider(), budget: budget, cap: Self.candidateCap)
        if Task.isCancelled { return [] }
        let extra = extraExcluded()
        var hits: [SearchHit] = []
        for i in items where !FileSearchRules.isExcluded(i.path, home: home, extra: extra) {
            let stem = (i.name as NSString).deletingPathExtension
            let tier = content ? 40 : tierFor(q, names: [stem, i.name])
            hits.append(SearchHit(key: i.path, title: i.name, detail: FileSearchRules.parentText(i.path, home: home), symbol: i.isDirectory ? "folder" : "doc", iconPath: i.path,
                                  tier: tier, recency: recency(i), commandID: "search.open", payload: i.path, filePath: i.path))
        }
        // 名字命中优先，最近用过的再提前；只留前面这些交给底座按学习重排
        return Array(hits.enumerated().sorted {
            if $0.element.tier != $1.element.tier { return $0.element.tier > $1.element.tier }
            let a = $0.element.recency ?? .distantPast, b = $1.element.recency ?? .distantPast
            return a != b ? a > b : $0.offset < $1.offset
        }.prefix(Self.keepTop).map(\.element))
    }
}

// MARK: - 最近项目

public struct RecentProjectSource: SearchSource {
    public let id = "project"
    public var category: SearchSourceCategory { .project }
    public var title: String { L("最近项目") }
    public var detailText: String { L("打「最近」或「项目」，列出最近打开过的代码文件夹。") }
    public let symbol = "folder.badge.gearshape"
    public var prefixes: [String] { ["p", "项目"] }
    public var scopeNames: [String] { ["项目", "project", "projects", "最近项目"] }
    public var defaultEnabled: Bool { true }
    public var listsWhenEmpty: Bool { true }

    /// 「最近」「项目」这类整句才出，免得每次打字都带一组项目
    static let triggers: Set<String> = ["最近", "项目", "最近项目", "recent", "project", "projects", "recent projects"]
    static let markers = [".git", "Package.swift", "package.json", "pyproject.toml", "Cargo.toml", "go.mod", "pom.xml", "build.gradle", "Makefile", "CMakeLists.txt"]
    static let days = 90.0

    let backend: FileIndexBackend
    let home: String
    let now: @Sendable () -> Date
    let extraExcluded: @Sendable () -> [String]
    let isProject: @Sendable (String) -> Bool
    let isAuthorized: @Sendable () -> Bool
    let scopesProvider: @Sendable () -> [String]

    public init(backend: FileIndexBackend, home: String = NSHomeDirectory(), now: @escaping @Sendable () -> Date = { Date() },
                extraExcluded: @escaping @Sendable () -> [String] = { [] }, isAuthorized: @escaping @Sendable () -> Bool = { true },
                scopes: @escaping @Sendable () -> [String]? = { nil }, isProject: @escaping @Sendable (String) -> Bool = RecentProjectSource.looksLikeProject) {
        self.backend = backend; self.home = home; self.now = now; self.extraExcluded = extraExcluded; self.isProject = isProject; self.isAuthorized = isAuthorized
        self.scopesProvider = { scopes() ?? FileSearchRules.scopes(home: home) }
    }

    public func unscopedText(_ raw: String) -> String? { Self.triggers.contains(raw.lowercased()) ? "" : nil }

    public func availability() -> SearchAvailability {
        isAuthorized() ? .ready : .needsSetup(SearchSetupPrompt(title: L("开启文件搜索"), detail: L("回车开启，系统会问一次"), symbol: "doc.text.magnifyingglass", commandID: LocalFileSource.authorizeCommand))
    }

    public func emptyNotice(_ q: SearchQuery) -> String { q.text.isEmpty ? L("最近没有打开过代码文件夹") : L("没有找到名字里有「%@」的项目", q.text) }

    /// 文件夹里有版本库或常见的工程文件，就当它是项目
    public static func looksLikeProject(_ path: String) -> Bool {
        let fm = FileManager.default
        if markers.contains(where: { fm.fileExists(atPath: path + "/" + $0) }) { return true }
        return ((try? fm.contentsOfDirectory(atPath: path)) ?? []).contains { $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".xcworkspace") }
    }

    public func slow(_ q: SearchQuery, budget: TimeInterval) async -> [SearchHit] {
        let since = now().addingTimeInterval(-Self.days * 86_400)
        let items = await backend.search(.recentFolders(since: since), scopes: scopesProvider(), budget: budget, cap: 600)
        if Task.isCancelled { return [] }
        let extra = extraExcluded()
        let wanted = q.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : q.normalized
        var out: [SearchHit] = []
        // 最近的先查工程标记，够 30 个就停（每个要碰几次磁盘）
        for i in items.sorted(by: { ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast) }) where out.count < 30 {
            if FileSearchRules.isExcluded(i.path, home: home, extra: extra) { continue }
            var tier = 100.0           // 没写要找的字 = 用户就是要看最近项目：名字档给满，高亮落在最近的一个上
            if let wanted { guard let t = NameMatch.best(query: wanted, names: [i.name]) else { continue }; tier = t }
            guard isProject(i.path) else { continue }
            out.append(SearchHit(key: i.path, title: i.name, detail: FileSearchRules.parentText(i.path, home: home), symbol: "folder", iconPath: i.path, tier: tier,
                                 recency: i.lastUsed, commandID: "search.openProject", payload: i.path, filePath: i.path))
        }
        return out
    }
}

// MARK: - 邮件

public struct MailSource: SearchSource {
    public let id = "mail"
    public var category: SearchSourceCategory { .mail }
    public var title: String { L("邮件") }
    public var detailText: String { L("搜系统邮件里的主题和发件人；需要「完全磁盘访问」。") }
    public let symbol = "envelope"
    public var prefixes: [String] { ["m", "邮件", "mail"] }
    public var scopeNames: [String] { ["邮件", "mail", "email"] }
    public var defaultEnabled: Bool { false }
    public static let fullDiskCommand = "search.fullDisk"

    let backend: FileIndexBackend
    let home: String
    let fullDiskGranted: @Sendable () -> Bool

    public init(backend: FileIndexBackend, home: String = NSHomeDirectory(), fullDiskGranted: @escaping @Sendable () -> Bool) {
        self.backend = backend; self.home = home; self.fullDiskGranted = fullDiskGranted
    }

    public func availability() -> SearchAvailability {
        fullDiskGranted() ? .ready : .needsSetup(SearchSetupPrompt(title: L("邮件搜索需要完全磁盘访问"), detail: L("回车打开系统设置，开好再回来"), symbol: "envelope", commandID: Self.fullDiskCommand))
    }

    public func slow(_ q: SearchQuery, budget: TimeInterval) async -> [SearchHit] {
        let term = q.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        let items = await backend.search(.mail(term), scopes: [home + "/Library/Mail"], budget: budget, cap: 400)
        if Task.isCancelled { return [] }
        let f = DateFormatter()
        f.dateStyle = .medium; f.timeStyle = .none; f.locale = Locale(identifier: Localizer.effectiveLanguage)
        return items.sorted { ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) }.prefix(60).map { i in
            let subject = (i.subject?.isEmpty == false ? i.subject : nil) ?? i.name
            let when = i.modified.map { f.string(from: $0) }
            return SearchHit(key: i.path, title: subject, detail: [i.sender, when].compactMap { $0 }.joined(separator: " · "), symbol: "envelope",
                             tier: tierFor(q, names: [subject, i.sender ?? ""]), recency: i.modified, commandID: "search.open", payload: i.path)
        }
    }
}
