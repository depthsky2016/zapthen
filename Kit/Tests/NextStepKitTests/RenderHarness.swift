import XCTest
import SwiftUI
import AppKit
@testable import NextStepKit

/// 0.34.0（卡 34）：离屏出图公共件。此前约 25 个测试文件各抄一份 `capture()`，这里收成一份。
/// 一律离屏：`NSHostingView` 放进一扇不 `orderFront` 的 borderless `NSWindow`，量好尺寸后 `cacheDisplay` 成 2× PNG，零窗口上屏。
/// 系统材质离屏画不出来，`ZapthenStyle.offscreenMaterial` 在单测里自动为 true，面板外壳改画近似层。
///
/// 用法：
/// - `RenderHarness.eachVariant { lang, dark in try RenderHarness.onDesktop(view, dark: dark, lang: lang, name: "x") }`：中英 × 深浅各一张；
/// - `RenderHarness.capture(...)`：不垫桌面；`onDesktop`：垫 `Desktop`（渐变 + 远处的窗口 + 光斑）；
/// - `RenderHarness.overlay(...)`：浮层三种形态（可交互小窗 / 穿透浮层 / 整屏遮罩）垫在桌面上；
/// - `RenderHarness.pixelDiff(a, b)`：两张 PNG 逐像素对比。
/// 设置环境变量 `NEXTSTEP_RENDER_DIR` 时写到 `<dir>/<语言>/`，否则写临时目录，只做非空断言。
@MainActor
enum RenderHarness {
    static let languages = ["zh-Hans", "en"]

    static var outDir: URL {
        if let d = ProcessInfo.processInfo.environment["NEXTSTEP_RENDER_DIR"] { return URL(fileURLWithPath: d, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("zapthen-render-\(ProcessInfo.processInfo.processIdentifier)")
    }

    /// 中英 × 深浅各跑一遍；跑完把界面语言复位为 zh-Hans
    static func eachVariant(languages: [String] = RenderHarness.languages, _ body: (_ lang: String, _ dark: Bool) throws -> Void) rethrows {
        defer { Localizer.languageOverride = "zh-Hans" }
        for lang in languages {
            Localizer.languageOverride = lang
            for dark in [false, true] { try body(lang, dark) }
        }
    }

    // MARK: 出图

    /// 渲染成 2× PNG 数据（不落盘）。size 为 nil 时按内容的合适大小
    static func png<V: View>(_ view: V, dark: Bool, size: CGSize? = nil, scale: CGFloat = 2) throws -> Data {
        try autoreleasepool {
            let content: AnyView = size.map { AnyView(view.frame(width: $0.width, height: $0.height)) } ?? AnyView(view)
            let host = NSHostingView(rootView: AnyView(content.environment(\.colorScheme, dark ? .dark : .light).environment(\.controlActiveState, .key)))
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)   // 不 orderFront
            window.appearance = host.appearance
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            let fit = host.fittingSize
            host.frame = NSRect(origin: .zero, size: fit)
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25))
            host.layoutSubtreeIfNeeded()
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(fit.width * scale), pixelsHigh: Int(fit.height * scale),
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = fit
            host.cacheDisplay(in: host.bounds, to: rep)
            defer { host.rootView = AnyView(EmptyView()); window.contentView = nil }
            return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        }
    }

    /// 出图并写盘：`<dir>/<subdir?>/<语言>/<name>-<light|dark>.png`；返回文件地址
    @discardableResult
    static func capture<V: View>(_ view: V, dark: Bool, lang: String, name: String, size: CGSize? = nil, scale: CGFloat = 2, subdir: String? = nil,
                                 file: StaticString = #filePath, line: UInt = #line) throws -> URL {
        let data = try png(view, dark: dark, size: size, scale: scale)
        XCTAssertGreaterThan(data.count, 2_500, "\(lang)/\(name) 渲染结果过小，疑似空白", file: file, line: line)
        var dir = outDir
        if let subdir { dir = dir.appendingPathComponent(subdir, isDirectory: true) }
        dir = dir.appendingPathComponent(lang, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png")
        try data.write(to: url)
        return url
    }

    /// 垫一张桌面：近似系统材质「透出来的是模糊后的背景」
    @discardableResult
    static func onDesktop<V: View>(_ view: V, dark: Bool, lang: String, name: String, pad: CGFloat = 36, subdir: String? = nil,
                                   file: StaticString = #filePath, line: UInt = #line) throws -> URL {
        try capture(view.padding(pad).background(Card27RenderTests.Desktop(dark: dark).blur(radius: 9)), dark: dark, lang: lang, name: name, subdir: subdir, file: file, line: line)
    }

    // MARK: 浮层三种形态

    /// 浮层形态的示意图：和 `OverlayHost` 真正放进窗口的是同一份根视图（`OverlayChrome`），垫在一块「屏幕」大小的桌面上
    @discardableResult
    static func overlay<C: View>(_ kind: OverlayKind, content: C, dark: Bool, lang: String, name: String, screen: CGSize = CGSize(width: 640, height: 400),
                                 subdir: String? = nil, file: StaticString = #filePath, line: UInt = #line) throws -> URL {
        let chrome = OverlayChrome(kind: kind, content: AnyView(content))
        let stage = ZStack {
            Card27RenderTests.Desktop(dark: dark).blur(radius: 9)
            switch kind {
            case .interactive: chrome
            case .passthrough: chrome.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).padding(.top, 24)
            case .scrim: chrome
            }
        }.frame(width: screen.width, height: screen.height).clipped()
        return try capture(stage, dark: dark, lang: lang, name: name, subdir: subdir, file: file, line: line)
    }

    // MARK: 像素对比

    struct Diff: Equatable {
        var sameSize: Bool
        /// 通道差大于 tolerance 的像素个数
        var differing: Int
        var total: Int
        var isIdentical: Bool { sameSize && differing == 0 }
    }

    /// 逐像素对比两张 PNG（RGBA 四个通道逐个比较；tolerance 为 0 表示一位都不许差）
    static func pixelDiff(_ a: Data, _ b: Data, tolerance: Int = 0) -> Diff {
        guard let ra = NSBitmapImageRep(data: a), let rb = NSBitmapImageRep(data: b) else { return Diff(sameSize: false, differing: -1, total: 0) }
        guard ra.pixelsWide == rb.pixelsWide, ra.pixelsHigh == rb.pixelsHigh else { return Diff(sameSize: false, differing: -1, total: ra.pixelsWide * ra.pixelsHigh) }
        var differing = 0
        if let pa = ra.bitmapData, let pb = rb.bitmapData, ra.samplesPerPixel == rb.samplesPerPixel, ra.bitsPerSample == 8, rb.bitsPerSample == 8 {
            // 快路径：逐字节比（4 个通道），一个像素里任一通道超出容差就算这个像素不同
            let spp = ra.samplesPerPixel
            for y in 0..<ra.pixelsHigh {
                let rowA = pa + y * ra.bytesPerRow, rowB = pb + y * rb.bytesPerRow
                for x in 0..<ra.pixelsWide {
                    var bad = false
                    for c in 0..<spp where abs(Int(rowA[x * spp + c]) - Int(rowB[x * spp + c])) > tolerance { bad = true; break }
                    if bad { differing += 1 }
                }
            }
            return Diff(sameSize: true, differing: differing, total: ra.pixelsWide * ra.pixelsHigh)
        }
        for y in 0..<ra.pixelsHigh {
            for x in 0..<ra.pixelsWide {
                guard let ca = ra.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), let cb = rb.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { differing += 1; continue }
                let d = [abs(ca.redComponent - cb.redComponent), abs(ca.greenComponent - cb.greenComponent),
                         abs(ca.blueComponent - cb.blueComponent), abs(ca.alphaComponent - cb.alphaComponent)].max() ?? 0
                if Int((d * 255).rounded()) > tolerance { differing += 1 }
            }
        }
        return Diff(sameSize: true, differing: differing, total: ra.pixelsWide * ra.pixelsHigh)
    }
}

/// 假菜单栏下拉的一节：只画「标题 + 是否可点」，迁移前后用同一块画布对比菜单行的文字与状态
struct MenuSectionMock: View {
    struct Row: Equatable { var title: String; var enabled: Bool; var separator = false }
    let rows: [Row]
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                if r.separator {
                    Rectangle().fill(Color.primary.opacity(0.15)).frame(height: 1).padding(.vertical, 4)
                } else {
                    Text(r.title).font(.system(size: 13)).foregroundStyle(r.enabled ? Color.primary : Color.secondary)
                        .padding(.horizontal, 12).frame(height: 22, alignment: .leading)
                }
            }
        }
        .frame(width: 280, alignment: .leading).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .windowBackgroundColor)))
    }
}

/// 假菜单栏图标 + 读数：计时器 / 防休眠各自的菜单栏图标，图标在左、等宽数字在右
struct StatusReadoutMock: View {
    let symbol: String
    let text: String
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 13))
            Text(text).font(.system(size: 13, weight: .regular).monospacedDigit())
        }
        .padding(.horizontal, 10).frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)))
        .padding(8)
    }
}
