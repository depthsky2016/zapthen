import AppKit
import Vision

/// 剪贴板里的图片 → 文字（名片、截图、聊天里的图）。本机 Vision 识别，图片不离开这台电脑；
/// 识别出的文字进入和选中文字完全相同的管线（排序、动作、AI 指令）。
public enum ImageText {
    /// 从剪贴板取一张图。优先真正的图片数据（微信「复制」、截图到剪贴板），其次是复制的图片文件。
    public static func image(from pasteboard: NSPasteboard = .general) -> CGImage? {
        if let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff), let img = cgImage(from: data) { return img }
        let urls = (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        for url in urls where ["png", "jpg", "jpeg", "heic", "tiff", "gif", "bmp"].contains(url.pathExtension.lowercased()) {
            if let data = try? Data(contentsOf: url), let img = cgImage(from: data) { return img }
        }
        return nil
    }

    public static func hasImage(in pasteboard: NSPasteboard = .general) -> Bool {
        let types = pasteboard.types ?? []
        if types.contains(.png) || types.contains(.tiff) { return true }
        return image(from: pasteboard) != nil
    }

    /// 0.22.0：访达里选中的图片文件 → CGImage（识别文字用）
    public static func image(at url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(src) > 0 else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// 0.22.0：一张图的识别结果。ok = 识别过程没出错（识别不出字时 ok、text 为空）
    public struct Result: Equatable, Sendable {
        public var text: String
        public var ok: Bool
        public init(text: String, ok: Bool) { self.text = text; self.ok = ok }
    }

    /// 异步识别并区分「没识别出字」和「识别失败」，给遥测与提示用。
    /// 0.65.0：用 macOS 26 的 `RecognizeTextRequest`（新 Swift API），出错或读不出字再退回旧的 `VNRecognizeTextRequest`。
    /// 11-16 三张名片对照：旧 API（带繁体）漏掉竖排的「王小明」；文档识别 `RecognizeDocumentsRequest` 把蓝色细字「孙箫笛」读成「FA」；
    /// 新 `RecognizeTextRequest` 两个都读对。短边不到 900 像素先放大一倍（聊天缩略图、截屏上的小字）。
    public static func recognizeResult(_ image: CGImage) async -> Result {
        let r = await read(image)
        return Result(text: r.text, ok: r.ok)
    }

    /// 识别结果 + 字号明显大的几行（名片上的品牌 / 产品名、姓名）。prominent 只在新引擎读出来时才有
    public struct Reading: Equatable, Sendable {
        public var text: String
        public var ok: Bool
        public var prominent: [String]
    }

    /// 识别一张图。读不出字时先拿已知有字的小图（canary）确认引擎还好使：小图也读不出 = 引擎坏了，
    /// 清掉本 App 的模型编译缓存再识别一次（要现编，约 20 秒）。
    /// 12-02 事故：系统磁盘满时清缓存（`deleted` 14:13 purge）删掉了编译好的模型文件、只留空文件夹，
    /// 之后同一进程里每次识别都报 `E5RT Error Code 13` 秒回空结果，不会自己重编，长按名片一律「没有字」（14:21～17:28）。
    /// 实测删掉 `Caches/<Bundle ID>/com.apple.e5rt.e5bundlecache` 后，同一进程下一次识别现编 22 秒、读字正常。
    public static func read(_ image: CGImage) async -> Reading {
        let first = await readOnce(image)
        guard first.text.isEmpty else { return first }
        let canaryChars = image === canary ? 0 : (await readOnce(canary)).text.count
        guard canaryChars < canaryMinChars else { return first }        // 引擎好使，这张图就是没有字
        guard let cleared = clearCompiledModelCache() else { return first }
        Log.error("ocr", "识别引擎读不出已知文字，已清模型编译缓存（\(cleared)）重试")
        let start = Date()
        let retry = await readOnce(image)
        Log.info("ocr", "清缓存后重试 用时=\(Int(Date().timeIntervalSince(start) * 1000))ms 读出=\(retry.text.count)字")
        return retry
    }

    /// 已知文字的小图（白底黑字「名片 Card 123」，正常读出 11 字）：判断引擎好不好使、保温都用它
    public static let canary: CGImage = {
        let w = 480, h = 120
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let font = CTFontCreateWithName("PingFang SC" as CFString, 40, nil)
        let attr = NSAttributedString(string: "名片 Card 123", attributes: [.font: font])          // 不给颜色 = 黑字
        ctx.textPosition = CGPoint(x: 20, y: 40)
        CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        return ctx.makeImage()!
    }()
    static let canaryMinChars = 4

    /// 同一时刻只清一次（几处同时发现引擎坏了时不重复删）
    private static let clearing = NSLock()
    private static var lastCleared = Date.distantPast

    /// 删掉本 App 的模型编译缓存（系统会重新编译）。返回删掉的文件夹名；没有可删的、或 30 秒内刚删过返回 nil
    @discardableResult
    static func clearCompiledModelCache(fileManager: FileManager = .default, now: Date = Date()) -> String? {
        clearing.lock(); defer { clearing.unlock() }
        guard now.timeIntervalSince(lastCleared) > 30 else { return nil }
        guard let dir = compiledModelCacheURL(fileManager: fileManager), fileManager.fileExists(atPath: dir.path) else { return nil }
        guard (try? fileManager.removeItem(at: dir)) != nil else { return nil }
        lastCleared = now
        return dir.lastPathComponent
    }

    /// `~/Library/Caches/<Bundle ID>/com.apple.e5rt.e5bundlecache`（识别框架把编译好的模型放这里）
    static func compiledModelCacheURL(fileManager: FileManager = .default, bundleID: String? = Bundle.main.bundleIdentifier) -> URL? {
        guard let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let owner = bundleID ?? ProcessInfo.processInfo.processName
        return caches.appendingPathComponent(owner, isDirectory: true).appendingPathComponent("com.apple.e5rt.e5bundlecache", isDirectory: true)
    }

    static func readOnce(_ image: CGImage) async -> Reading {
        let input = upscaledIfSmall(image)
        if let lines = try? await recognizeTextLines(input), !lines.isEmpty {
            return Reading(text: lines.map(\.text).joined(separator: "\n"), ok: true, prominent: prominent(lines))
        }
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                do { cont.resume(returning: Reading(text: try recognize(input), ok: true, prominent: [])) }
                catch { cont.resume(returning: Reading(text: "", ok: false, prominent: [])) }
            }
        }
    }

    /// 一行字和它的字高（相对整张图的高度）
    public struct Line: Equatable, Sendable {
        public var text: String
        public var height: Double
        public init(text: String, height: Double) { self.text = text; self.height = height }
    }

    static func recognizeTextLines(_ image: CGImage) async throws -> [Line] {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = [Locale.Language(identifier: "zh-Hans"), Locale.Language(identifier: "en-US")]
        let observations = try await request.perform(on: image)
        return observations.compactMap { obs -> Line? in
            guard let t = obs.topCandidates(1).first?.string.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
            return Line(text: t, height: Double(obs.boundingBox.height))
        }
    }

    /// 字高至少是中位数的 1.6 倍的行，按字高从大到小最多 3 行；太长的（标语、地址）不算
    public static func prominent(_ lines: [Line]) -> [String] {
        let candidates = lines.filter { $0.text.count <= 24 }
        guard candidates.count >= 3 else { return [] }
        let heights = lines.map(\.height).sorted()
        let median = heights[heights.count / 2]
        guard median > 0 else { return [] }
        var seen = Set<String>()
        return candidates.filter { $0.height >= median * 1.6 }
            .sorted { $0.height > $1.height }
            .map(\.text).filter { seen.insert($0).inserted }
            .prefix(3).map { $0 }
    }

    /// 短边不到 900 像素就放大一倍（Vision 对小字更准）
    static func upscaledIfSmall(_ image: CGImage) -> CGImage {
        guard min(image.width, image.height) < 900 else { return image }
        let w = image.width * 2, h = image.height * 2
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }

    /// 多张图（访达里选了几张）的识别结果拼在一起：只有一张就原样；多张每张前面写文件名
    public static func combine(_ parts: [(name: String, text: String)]) -> String {
        let nonEmpty = parts.filter { !$0.text.isEmpty }
        if nonEmpty.count == 1 { return nonEmpty[0].text }
        return nonEmpty.map { $0.name + "\n" + $0.text }.joined(separator: "\n\n")
    }

    static func cgImage(from data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// 识别文字，按阅读顺序一行一行拼起来。没识别出东西返回空串。后台线程调用。
    public static func recognize(_ image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespaces) }
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// 异步版：不卡主线程（同 `recognizeResult`，只要文字）
    public static func recognizeAsync(_ image: CGImage) async -> String {
        await recognizeResult(image).text
    }
}
