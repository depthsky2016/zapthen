import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit
@testable import ItemsCore

/// 官网多语言素材：随手面板（刚复制的 / 当前页面 / 常用入口列表，另附新版首页）与「剪贴板与笔记」窗口（剪贴板标签、图片预览），
/// zh-Hant / ja / ko / de / fr / es × 浅深，示例文字为各语言的自然说法（虚构公司、example.com），系统 App 名取 macOS 该语言的官方叫法。
/// 构图与 PanelHomeRenderTests（h1）、Card15RenderTests（w1）一致；一律离屏，零窗口上屏、无声音。
/// 设置 NEXTSTEP_RENDER_DIR 时写到 `<dir>/<语言>/{panel-home,library}-{light,dark}.png`，否则写临时目录只做非空断言。
/// NEXTSTEP_WEBSITE_LANGS 可覆盖语言清单（逗号分隔，用来对照 zh-Hans / en 的现有官网图）。
@MainActor
final class WebsiteShotsRenderTests: XCTestCase {
    override func tearDown() { Localizer.languageOverride = "zh-Hans" }

    private struct Copy {
        let clipboard: String, pageTitle: String, board: String, tidy: String
        let notes: String, preview: String, safari: String
        let libMeeting: String, libQuote: String
        let sys: [String]   // 备忘录 日历 提醒事项 邮件 信息 地图 音乐 照片
    }

    private static let copy: [String: Copy] = [
        "zh-Hans": Copy(clipboard: "下周三下午三点和示例公司的产品评审会", pageTitle: "示例文章：如何写好一份周报", board: "示例看板", tidy: "整理桌面",
                        notes: "备忘录", preview: "预览", safari: "Safari浏览器",
                        libMeeting: "会议纪要：下周二上午评审，需要准备三页材料", libQuote: "示例公司的报价方案 v3，周五前给对方回复",
                        sys: ["备忘录", "日历", "提醒事项", "邮件", "信息", "地图", "音乐", "照片"]),
        "en": Copy(clipboard: "Product review with Example Co. next Wednesday at 3 pm", pageTitle: "Example article: writing a good weekly report", board: "Example board", tidy: "Tidy desktop",
                   notes: "Notes", preview: "Preview", safari: "Safari",
                   libMeeting: "Meeting notes: review next Tuesday morning, three pages needed", libQuote: "Example Co. pricing proposal v3 — reply before Friday",
                   sys: ["Notes", "Calendar", "Reminders", "Mail", "Messages", "Maps", "Music", "Photos"]),
        "zh-Hant": Copy(clipboard: "下週三下午三點和示例公司的產品評審會", pageTitle: "示例文章：如何寫好一份週報", board: "示例看板", tidy: "整理桌面",
                        notes: "備忘錄", preview: "預覽程式", safari: "Safari 瀏覽器",
                        libMeeting: "會議紀要：下週二上午評審，需要準備三頁資料", libQuote: "示例公司的報價方案 v3，週五前回覆對方",
                        sys: ["備忘錄", "日曆", "提醒事項", "郵件", "訊息", "地圖", "音樂", "照片"]),
        "ja": Copy(clipboard: "来週水曜の午後3時にサンプル株式会社と製品レビュー", pageTitle: "サンプル記事：週報の上手な書き方", board: "サンプルボード", tidy: "デスクトップを整理",
                   notes: "メモ", preview: "プレビュー", safari: "Safari",
                   libMeeting: "議事録：来週火曜の午前にレビュー、資料は3ページ必要", libQuote: "サンプル株式会社の見積案 v3、金曜までに返信",
                   sys: ["メモ", "カレンダー", "リマインダー", "メール", "メッセージ", "マップ", "ミュージック", "写真"]),
        "ko": Copy(clipboard: "다음 주 수요일 오후 3시 예시 회사와 제품 리뷰", pageTitle: "예시 글: 주간 보고를 잘 쓰는 방법", board: "예시 보드", tidy: "바탕화면 정리",
                   notes: "메모", preview: "미리보기", safari: "Safari",
                   libMeeting: "회의록: 다음 주 화요일 오전 리뷰, 자료 3쪽 필요", libQuote: "예시 회사 견적안 v3, 금요일까지 회신",
                   sys: ["메모", "캘린더", "미리 알림", "메일", "메시지", "지도", "음악", "사진"]),
        "de": Copy(clipboard: "Produktreview mit Beispiel GmbH, Mi. 15 Uhr", pageTitle: "Beispielartikel: So gelingt ein guter Wochenbericht", board: "Beispiel-Board", tidy: "Schreibtisch aufräumen",
                   notes: "Notizen", preview: "Vorschau", safari: "Safari",
                   libMeeting: "Besprechungsnotizen: Review Dienstagvormittag, drei Seiten nötig", libQuote: "Angebot v3 der Beispiel GmbH, bis Freitag antworten",
                   sys: ["Notizen", "Kalender", "Erinnerungen", "Mail", "Nachrichten", "Karten", "Musik", "Fotos"]),
        "fr": Copy(clipboard: "Revue produit avec Exemple SA, mer. 15 h", pageTitle: "Article d’exemple : bien rédiger un rapport hebdomadaire", board: "Tableau d’exemple", tidy: "Ranger le bureau",
                   notes: "Notes", preview: "Aperçu", safari: "Safari",
                   libMeeting: "Compte rendu : revue mardi matin, trois pages à préparer", libQuote: "Offre v3 d’Exemple SA, répondre avant vendredi",
                   sys: ["Notes", "Calendrier", "Rappels", "Mail", "Messages", "Plans", "Musique", "Photos"]),
        "es": Copy(clipboard: "Revisión con Empresa Ejemplo, mié. 15:00", pageTitle: "Artículo de ejemplo: cómo escribir un buen informe semanal", board: "Tablero de ejemplo", tidy: "Ordenar el escritorio",
                   notes: "Notas", preview: "Vista Previa", safari: "Safari",
                   libMeeting: "Acta de reunión: revisión el martes por la mañana, tres páginas", libQuote: "Propuesta v3 de Empresa Ejemplo, responder antes del viernes",
                   sys: ["Notas", "Calendario", "Recordatorios", "Mail", "Mensajes", "Mapas", "Música", "Fotos"]),
    ]

    private static var languages: [String] {
        if let v = ProcessInfo.processInfo.environment["NEXTSTEP_WEBSITE_LANGS"] { return v.split(separator: ",").map(String.init) }
        return ["zh-Hant", "ja", "ko", "de", "fr", "es"]
    }

    private var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-website-shots-\(ProcessInfo.processInfo.processIdentifier)")
    }

    private static let installIcon: Void = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("App/Assets.xcassets/AppIcon.appiconset/icon_256x256@2x.png")
        if let img = NSImage(contentsOf: url) { img.setName("AppIcon") }
    }()

    /// 离屏取像：size 为 nil 时按内容大小并垫 10pt 底色（面板），否则固定尺寸不垫（窗口）
    private func render<V: View>(_ view: V, size: CGSize? = nil, dark: Bool, lang: String, name: String) throws {
        try autoreleasepool {
            let backdrop = dark ? Color(red: 0.11, green: 0.12, blue: 0.14) : Color(red: 0.93, green: 0.94, blue: 0.95)
            let content = view.environment(\.colorScheme, dark ? .dark : .light)
            let host: NSHostingView<AnyView>
            if let size { host = NSHostingView(rootView: AnyView(content.frame(width: size.width, height: size.height))) }
            else { host = NSHostingView(rootView: AnyView(content.padding(10).background(backdrop))) }
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)   // 不 orderFront
            window.appearance = host.appearance
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            let fit = size ?? host.fittingSize
            host.frame = NSRect(origin: .zero, size: fit)
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.35))
            host.layoutSubtreeIfNeeded()
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(fit.width) * 2, pixelsHigh: Int(fit.height) * 2,
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = fit
            host.cacheDisplay(in: host.bounds, to: rep)
            defer { host.rootView = AnyView(EmptyView()); window.contentView = nil }
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            XCTAssertGreaterThan(png.count, 2_500, "\(lang)/\(name) 渲染结果过小，疑似空白")
            let dir = outDir.appendingPathComponent(lang, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try png.write(to: dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
    }

    // MARK: 随手面板（刚复制的 / 当前页面 / 常用入口列表，另附新版首页）

    private let now = Date()
    private static let sysFiles = ["Notes", "Calendar", "Reminders", "Mail", "Messages", "Maps", "Music", "Photos"]

    private func homeModel(_ c: Copy) -> PanelHomeModel {
        let chips = zip(Self.sysFiles, c.sys).map { file, name in AppChip(id: "com.apple.\(file)", name: name, path: "/System/Applications/\(file).app") }
        let entries = zip(Self.sysFiles, c.sys).map { file, name in
            AppEntry(path: "/System/Applications/\(file).app", bundleID: "com.apple.\(file)", names: [name])
        }
        let inputs = EntryInputs(
            clipboard: .init(text: c.clipboard, changedAt: now.addingTimeInterval(-40)),
            clipActions: [.translate, .ask, .flomo, .copy, .google],
            page: EntryPage(target: .web(url: "https://example.com/articles/42", title: c.pageTitle), source: .current, app: "com.apple.Safari"),
            installedBrowsers: BrowserCatalog.all,
            pinned: [PinnedEntry(kind: .url, name: c.board, value: "https://example.com/board"),
                     PinnedEntry(kind: .shortcut, name: c.tidy, value: c.tidy)])
        let entry = EntryModel(inputs, now: now)
        let sources = PanelSearchSources(apps: entries, appBonus: [:], entryRows: entry.rows, clips: [], now: now)
        return PanelHomeModel(entry: entry, chips: chips, sources: sources)
    }

    func testRenderWebsitePanelHome() throws {
        _ = Self.installIcon
        defer { Localizer.languageOverride = "zh-Hans" }
        for lang in Self.languages {
            Localizer.languageOverride = lang
            let c = try XCTUnwrap(Self.copy[lang], lang)
            for dark in [false, true] {
                let home = homeModel(c)
                // 官网现用图是「搜索 + 动作列表」的竖版构图：对应 .entry 模式（刚复制的 / 当前页面 / 常用入口三段列表）
                let entryModel = PanelModel(selection: "", sourceApp: nil, ranking: [])
                entryModel.entry = home.entry; entryModel.mode = .entry
                try render(PanelRootView(model: entryModel), dark: dark, lang: lang, name: "panel-home")
                // 0.26.0 起的新版随手面板首页（640pt 宽：搜索框 + 常驻大图标网格 + 此刻）
                let homeModelRoot = PanelModel(selection: "", sourceApp: nil, ranking: [])
                homeModelRoot.entry = home.entry; homeModelRoot.home = home; homeModelRoot.mode = .home
                try render(PanelRootView(model: homeModelRoot), dark: dark, lang: lang, name: "panel-home-new")
            }
        }
    }

    // MARK: 剪贴板与笔记窗口（剪贴板标签，选中图片）

    private func sample(_ w: Int, _ h: Int, _ a: NSColor, _ b: NSColor) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGradient(starting: a, ending: b)?.draw(in: NSRect(x: 0, y: 0, width: w, height: h), angle: 35)
        NSColor.white.withAlphaComponent(0.55).setFill()
        NSBezierPath(roundedRect: NSRect(x: CGFloat(w) * 0.18, y: CGFloat(h) * 0.30, width: CGFloat(w) * 0.64, height: CGFloat(h) * 0.40), xRadius: 18, yRadius: 18).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    func testRenderWebsiteLibrary() throws {
        _ = Self.installIcon
        defer { Localizer.languageOverride = "zh-Hans" }
        for lang in Self.languages {
            Localizer.languageOverride = lang
            let c = try XCTUnwrap(Self.copy[lang], lang)
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-website-fixture-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
            store.excludedApps = { [] }
            var clock = now.addingTimeInterval(-3_600 * 5)
            let pb = FakeClipPasteboard()
            var front: String? = "com.apple.Safari"
            let rec = ClipRecorder(pasteboard: pb, store: store, frontApp: { front }, excludedApps: { [] }, now: { clock })
            rec.baseline()
            func text(_ t: String, _ app: String, ago: TimeInterval) { front = app; clock = now.addingTimeInterval(-ago); pb.set(t, types: [ClipMarkers.plainText]); rec.poll() }
            func image(_ d: Data, _ app: String, ago: TimeInterval) { front = app; clock = now.addingTimeInterval(-ago); pb.setImage(d); rec.poll() }
            text(c.libQuote, "com.apple.Notes", ago: 9_000)
            image(sample(900, 560, NSColor(calibratedRed: 0.95, green: 0.55, blue: 0.40, alpha: 1), NSColor(calibratedRed: 0.40, green: 0.35, blue: 0.75, alpha: 1)), "com.apple.Safari", ago: 5_400)
            text("https://www.example.com/products/zapthen", "com.apple.Safari", ago: 3_000)
            image(sample(640, 640, NSColor(calibratedRed: 0.25, green: 0.70, blue: 0.60, alpha: 1), NSColor(calibratedRed: 0.95, green: 0.85, blue: 0.40, alpha: 1)), "com.apple.Preview", ago: 1_200)
            text(c.libMeeting, "com.apple.Notes", ago: 300)
            // 来源 App 名：录入时取的是本机系统语言的叫法，这里改成该语言的 macOS 官方叫法
            let names = ["com.apple.Notes": c.notes, "com.apple.Preview": c.preview, "com.apple.Safari": c.safari]
            for var r in try store.items.all(kinds: [.clip]) {
                if let app = r.app, let n = names[app] { r.appName = n; try store.items.put(r) }
            }
            let suite = UserDefaults(suiteName: "zapthen.website.render.\(UUID().uuidString)")!
            suite.set(true, forKey: BarSettings.clipHistoryKey)
            let model = LibraryModel(store: store, vault: MemoryVault(), defaults: suite, now: { [now] in now }, tab: .clipboard)
            model.reload()
            model.selection = [try XCTUnwrap(model.rows.first { $0.shape == .image }).id]
            XCTAssertEqual(model.rows.count, 5)
            for dark in [false, true] {
                try render(LibraryView(model: model), size: CGSize(width: 900, height: 620), dark: dark, lang: lang, name: "library")
            }
        }
    }
}
